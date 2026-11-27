import 'dart:async';
import 'package:flutter/foundation.dart';
import '../../config/app_state.dart';
import '../../l10n/strings.dart';
import '../../config/api_client.dart';
import '../../models/intent.dart';
import '../../services/audio_service.dart';
import '../../services/stt_service.dart';
import '../../services/tts_service.dart';
import '../widgets/voice_button.dart';

/// Thrown by [VoiceController.startListening] with a user-facing message.
class VoiceUnavailable implements Exception {
  VoiceUnavailable(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Owns the microphone / speaker lifecycle and exposes a single [state] so
/// every screen renders the voice interaction identically.
///
/// Uses the real backend: audio is uploaded to `/api/stt`, replies are
/// synthesised by `/api/tts`.
class VoiceController extends ChangeNotifier {
  VoiceController() {
    final api = AppState.instance.api;
    _stt = SttService(api);
    _tts = TtsService(api);
  }

  late final SttService _stt;
  late final TtsService _tts;
  StreamSubscription? _ampSub;
  bool _disposed = false;

  VoiceState _state = VoiceState.idle;
  VoiceState get state => _state;

  /// Live microphone level (0..1) while listening.
  double level = 0;

  bool get isListening => _stt.isRecording;
  bool get isBusy => _state == VoiceState.processing || _state == VoiceState.listening;

  void setState(VoiceState s) {
    _state = s;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> startListening() async {
    if (!AppState.instance.online) {
      throw VoiceUnavailable(tr('ഓഫ്‌ലൈൻ ആണ്. ടൈപ്പ് ചെയ്യാം.', 'You are offline. You can type instead.'));
    }
    await _tts.stop();
    if (!await _serverCanTranscribe()) throw VoiceUnavailable(speechNotSetUpMessage);
    final granted = await _stt.ensurePermission();
    if (!granted) {
      throw VoiceUnavailable(tr('മൈക്രോഫോൺ അനുമതി വേണം.', 'Microphone permission is needed.'));
    }
    await _stt.start();
    level = 0;
    _ampSub?.cancel();
    _ampSub = AudioService.instance.amplitudeStream().listen((a) {
      // dBFS (-160..0) → 0..1, with a usable speech window of ~-50..0 dB.
      level = ((a.current + 50) / 50).clamp(0.0, 1.0);
      _notify();
    });
    setState(VoiceState.listening);
  }

  /// Stops recording and returns the transcript (null if nothing captured).
  /// Throws [VoiceUnavailable] if the server has no speech-to-text provider.
  Future<SttResult?> stopListening() async {
    await _ampSub?.cancel();
    _ampSub = null;
    level = 0;
    setState(VoiceState.processing);
    try {
      return await _stt.stopAndTranscribe();
    } on SpeechUnavailableException {
      _sttAvailable = false;
      throw VoiceUnavailable(speechNotSetUpMessage);
    }
  }

  /// Cached answer from GET /api/capabilities. If the check itself fails
  /// (old server, flaky network) we let recording proceed; the 503 from
  /// /api/stt is still caught in [stopListening].
  bool? _sttAvailable;

  Future<bool> _serverCanTranscribe() async {
    if (_sttAvailable != null) return _sttAvailable!;
    try {
      _sttAvailable = (await AppState.instance.api.capabilities()).sttAvailable;
    } catch (_) {
      return true;
    }
    return _sttAvailable!;
  }

  static String get speechNotSetUpMessage => tr(
        'ശബ്ദം തിരിച്ചറിയൽ സെർവറിൽ ഇനിയും സജ്ജമാക്കിയിട്ടില്ല. ദയവായി ടൈപ്പ് ചെയ്യുക.',
        "Voice input isn't set up on the server yet. Please type your request instead.",
        'Voice input server-il set up cheythittilla. Type cheyyu.',
      );

  Future<void> cancelListening() async {
    await _ampSub?.cancel();
    _ampSub = null;
    await _stt.cancel();
    setState(VoiceState.idle);
  }

  /// Speaks [text] (if voice replies are on), showing the speaking state,
  /// then settles into [after].
  Future<void> speak(String text, {VoiceState after = VoiceState.idle}) async {
    if (_tts.willSpeak && text.trim().isNotEmpty) {
      setState(VoiceState.speaking);
      await _tts.speak(text);
    }
    if (_state == VoiceState.speaking || _state == VoiceState.processing || _state == VoiceState.idle) {
      setState(after);
    }
  }

  Future<void> stopSpeaking() async {
    await _tts.stop();
    if (_state == VoiceState.speaking) setState(VoiceState.idle);
  }

  @override
  void dispose() {
    _disposed = true;
    _ampSub?.cancel();
    _stt.cancel();
    super.dispose();
  }
}
