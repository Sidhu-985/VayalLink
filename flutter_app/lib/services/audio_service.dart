import 'dart:async';
import 'dart:typed_data';
import 'package:audioplayers/audioplayers.dart';
import 'package:record/record.dart';

import 'platform/recording_bytes.dart';

/// Wraps microphone recording (`record` package) and audio playback
/// (`audioplayers`).
///
/// Recording writes a 16 kHz mono WAV (LINEAR16) file to the app's temp dir.
/// WAV is chosen over m4a/AAC so the same audio is accepted directly by BOTH
/// the z-ai ASR (sandbox) and Google Cloud Speech-to-Text (production) with no
/// transcoding. The STT service reads the bytes back and uploads them to
/// /api/stt as multipart/form-data.
class AudioService {
  AudioService._();
  static final AudioService instance = AudioService._();

  final AudioRecorder _recorder = AudioRecorder();
  final AudioPlayer _player = AudioPlayer();
  String? _currentPath;

  /// Request microphone permission. Returns true if granted.
  Future<bool> requestMicPermission() async {
    return await _recorder.hasPermission();
  }

  /// Start recording to a temp .wav file. Returns the path.
  Future<String> startRecording() async {
    final path = await newRecordingPath();
    await _recorder.start(
      const RecordConfig(
        encoder: AudioEncoder.wav,   // LINEAR16 WAV — universal for z-ai + Google
        bitRate: 256000,
        sampleRate: 16000,
        numChannels: 1,
      ),
      path: path,
    );
    _currentPath = path;
    return path;
  }

  /// Stop recording and return the path to the saved file.
  Future<String?> stopRecording() async {
    final path = await _recorder.stop();
    _currentPath = path ?? _currentPath;
    return _currentPath;
  }

  /// Read the last recording's bytes (for upload to /api/stt).
  Future<List<int>> readLastRecordingBytes() async {
    if (_currentPath == null) return [];
    return readRecordingBytes(_currentPath!);
  }

  String? get lastRecordingPath => _currentPath;

  /// Play a WAV byte array (returned by /api/tts). Completes when playback
  /// finishes (or is stopped), so callers can show a "speaking" state.
  Future<void> playBytes(List<int> wavBytes) async {
    await _player.stop();
    final done = Completer<void>();
    late final StreamSubscription<void> sub;
    late final StreamSubscription<PlayerState> stateSub;
    void finish() {
      if (!done.isCompleted) done.complete();
    }
    sub = _player.onPlayerComplete.listen((_) => finish());
    stateSub = _player.onPlayerStateChanged.listen((s) {
      if (s == PlayerState.stopped || s == PlayerState.disposed) finish();
    });
    try {
      await _player.play(BytesSource(Uint8List.fromList(wavBytes)));
      // Safety net: never leave the UI stuck in "speaking".
      await done.future.timeout(const Duration(seconds: 45), onTimeout: () {});
    } finally {
      await sub.cancel();
      await stateSub.cancel();
    }
  }

  Future<void> stopPlayback() async {
    await _player.stop();
  }

  /// Amplitude stream for the pulsing mic animation while listening.
  Stream<Amplitude> amplitudeStream() => _recorder.onAmplitudeChanged(const Duration(milliseconds: 200));

  void dispose() {
    _recorder.dispose();
    _player.dispose();
  }
}
