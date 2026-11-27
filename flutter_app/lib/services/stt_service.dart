import '../config/api_client.dart';
import '../config/app_state.dart';
import '../models/intent.dart';
import 'audio_service.dart';
import '../config/constants.dart';

/// High-level speech-to-text: records audio, uploads it, returns the transcript.
/// Falls back gracefully on permission denial or network errors so the UI can
/// prompt the user to retry or type instead.
class SttService {
  SttService(this.client);
  final ApiClient client;

  final AudioService _audio = AudioService.instance;
  bool _recording = false;
  bool get isRecording => _recording;

  Future<bool> ensurePermission() => _audio.requestMicPermission();

  Future<void> start() async {
    if (_recording) return;
    await _audio.startRecording();
    _recording = true;
  }

  /// Stop recording and transcribe. Returns null if no audio was captured.
  Future<SttResult?> stopAndTranscribe() async {
    if (!_recording) return null;
    _recording = false;
    final path = await _audio.stopRecording();
    if (path == null) return null;
    final bytes = await _audio.readLastRecordingBytes();
    if (bytes.isEmpty) return null;
    return client.transcribe(path, bytes, lang: AppState.instance.lang.sttLocale);
  }

  Future<void> cancel() async {
    if (!_recording) return;
    _recording = false;
    await _audio.stopRecording();
  }
}
