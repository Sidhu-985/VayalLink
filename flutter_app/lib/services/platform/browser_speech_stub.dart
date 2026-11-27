import '../../models/intent.dart';

class BrowserSpeech {
  BrowserSpeech._();
  static final BrowserSpeech instance = BrowserSpeech._();

  bool get canListen => false;
  bool get isListening => false;
  Future<void> start(String locale, {void Function(String partial)? onPartial}) async {}
  Future<SttResult?> stop() async => null;
  Future<void> cancel() async {}

  Future<bool> speak(String text, String locale) async => false;
  void stopSpeaking() {}
}
