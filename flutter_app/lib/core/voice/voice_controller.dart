import 'dart:async';
import 'package:flutter/foundation.dart';
import '../../config/app_state.dart';
import '../../config/constants.dart';
import '../../l10n/strings.dart';
import '../../config/api_client.dart';
import '../../models/intent.dart';
import '../../services/audio_service.dart';
import '../../services/platform/browser_speech.dart';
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

  bool get isListening => _stt.isRecording || _browserListening;

  /// True while the browser's own recogniser is listening (web build with no
  /// speech key on the server).
  bool _browserListening = false;

  /// What has been heard so far: from the browser recogniser, or (while the
  /// server transcribes) from a caption-only browser recogniser.
  String partialText = '';

  /// True while a caption-only browser recogniser runs next to the server
  /// recording. Its text is only shown; the server's transcript is used.
  bool _captioning = false;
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
    if (!await _serverCanTranscribe()) return _startBrowserListening();
    final granted = await _stt.ensurePermission();
    if (!granted) {
      throw VoiceUnavailable(tr('മൈക്രോഫോൺ അനുമതി വേണം.', 'Microphone permission is needed.'));
    }
    await _stt.start();
    _startCaption();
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
    if (_browserListening) {
      _browserListening = false;
      return BrowserSpeech.instance.stop();
    }
    _stopCaption();
    try {
      return await _stt.stopAndTranscribe();
    } on SpeechUnavailableException {
      // The voice server didn't answer (asleep or busy). Next tap uses the
      // browser's recogniser where there is one; the server is asked again later.
      _sttAvailable = false;
      _checkedAt = DateTime.now();
      throw VoiceUnavailable(BrowserSpeech.instance.canListen
          ? tr('ശബ്ദ സെർവർ മറുപടി നൽകിയില്ല. ദയവായി വീണ്ടും പറയൂ.',
              "The voice server didn't answer. Please say it again.")
          : speechNotSetUpMessage);
    }
  }

  /// Cached answer from GET /api/capabilities. If the check itself fails
  /// (old server, flaky network) we let recording proceed; the 503 from
  /// /api/stt is still caught in [stopListening].
  bool? _sttAvailable;
  DateTime? _checkedAt;

  Future<bool> _serverCanTranscribe() async {
    // A "no" is re-checked after a while: a hosted voice server may just
    // have been waking up.
    final stale = _sttAvailable == false &&
        (_checkedAt == null || DateTime.now().difference(_checkedAt!) > const Duration(seconds: 45));
    if (_sttAvailable != null && !stale) return _sttAvailable!;
    try {
      _sttAvailable = (await AppState.instance.api.capabilities()).sttAvailable;
      _checkedAt = DateTime.now();
    } catch (_) {
      return true;
    }
    return _sttAvailable!;
  }

  /// No speech key on the server: use the recogniser built into Chrome/Edge.
  Future<void> _startBrowserListening() async {
    final b = BrowserSpeech.instance;
    if (!b.canListen) throw VoiceUnavailable(speechNotSetUpMessage);
    partialText = '';
    try {
      await b.start(AppState.instance.lang.sttLocale, onPartial: (t) {
        partialText = t;
        level = 0.5 + (t.length % 5) / 10; // gentle pulse while words arrive
        _notify();
      });
    } catch (e) {
      final denied = '$e'.contains('not-allowed') || '$e'.contains('service-not-allowed');
      throw VoiceUnavailable(denied
          ? tr('മൈക്രോഫോൺ അനുമതി വേണം. ബ്രൗസറിൽ അനുവദിക്കുക.',
              'Microphone permission is needed. Allow it in the browser.')
          : tr('ബ്രൗസറിൽ ശബ്ദം തുടങ്ങാനായില്ല. ടൈപ്പ് ചെയ്യാം.',
              "Couldn't start voice in this browser. You can type instead."));
    }
    _browserListening = true;
    setState(VoiceState.listening);
  }

  static String get speechNotSetUpMessage => tr(
        'ശബ്ദം തിരിച്ചറിയൽ സെർവറിൽ ഇനിയും സജ്ജമാക്കിയിട്ടില്ല. ദയവായി ടൈപ്പ് ചെയ്യുക.',
        "Voice input isn't set up on the server, and this browser has no speech recognition. Use Chrome or Edge, or type your request.",
        'Voice input server-il set up cheythittilla. Type cheyyu.',
      );

  /// Live caption while the server records: Chrome/Edge on a computer only.
  /// On phones two recognisers can fight over the microphone, so we skip it.
  void _startCaption() {
    partialText = '';
    final b = BrowserSpeech.instance;
    if (!kIsWeb || !b.canListen) return;
    if (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS) {
      return;
    }
    _captioning = true;
    b.start(AppState.instance.lang.sttLocale, onPartial: (t) {
      if (!_captioning) return;
      partialText = t;
      _notify();
    }).catchError((Object _) {}); // a caption failure never affects recording
  }

  void _stopCaption() {
    if (!_captioning) return;
    _captioning = false;
    BrowserSpeech.instance.cancel();
  }

  Future<void> cancelListening() async {
    await _ampSub?.cancel();
    _ampSub = null;
    _stopCaption();
    if (_browserListening) {
      _browserListening = false;
      await BrowserSpeech.instance.cancel();
    }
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
    _stopCaption();
    if (_browserListening) BrowserSpeech.instance.cancel();
    super.dispose();
  }
}
