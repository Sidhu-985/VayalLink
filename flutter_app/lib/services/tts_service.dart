import '../config/app_state.dart';
import '../config/api_client.dart';
import 'audio_service.dart';
import 'platform/browser_speech.dart';
import '../config/constants.dart';

/// Text-to-speech: calls /api/tts and plays the returned WAV bytes.
/// Respects the user's ttsEnabled setting; no-op if disabled or offline.
class TtsService {
  TtsService(this.client);
  final ApiClient client;
  final AudioService _audio = AudioService.instance;

  /// Whether a spoken reply will actually be produced right now.
  bool get willSpeak => AppState.instance.ttsEnabled && AppState.instance.online;

  /// Speaks [text]; completes when playback ends.
  Future<void> speak(String text) async {
    final s = AppState.instance;
    if (!willSpeak || text.trim().isEmpty) return;
    if (_serverTts == false &&
        (_ttsCheckedAt == null || DateTime.now().difference(_ttsCheckedAt!) > const Duration(seconds: 60))) {
      _serverTts = null; // ask the server again
    }
    if (_serverTts != false) {
      try {
        final bytes = await client.synthesize(text, s.lang.code);
        _serverTts = true;
        await _audio.playBytes(bytes);
        return;
      } on ApiException catch (e) {
        // 503 = no speech key on the server; stop asking it.
        if ('$e'.contains('503')) {
          _serverTts = false;
          _ttsCheckedAt = DateTime.now();
        }
      } catch (_) {
        // Network hiccup: fall through to the browser voice below.
      }
    }
    // Web build without a key: the browser's own voice, if it has one for
    // this language. Failures are non-fatal; the text is on screen anyway.
    await BrowserSpeech.instance.speak(text, s.lang.sttLocale);
  }

  /// null = not known yet; false = the server has no text-to-speech.
  static bool? _serverTts;
  static DateTime? _ttsCheckedAt;

  Future<void> stop() async {
    BrowserSpeech.instance.stopSpeaking();
    await _audio.stopPlayback();
  }
}
