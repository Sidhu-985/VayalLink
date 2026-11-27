import '../config/app_state.dart';
import '../config/api_client.dart';
import 'audio_service.dart';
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
    try {
      final bytes = await client.synthesize(text, s.lang.code);
      await _audio.playBytes(bytes);
    } catch (_) {
      // TTS failures are non-fatal — the text is already shown on screen.
    }
  }

  Future<void> stop() => _audio.stopPlayback();
}
