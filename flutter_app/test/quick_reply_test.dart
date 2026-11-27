import 'package:flutter_test/flutter_test.dart';
import 'package:vayallink/features/voice_assistant/quick_reply.dart';

void main() {
  test('yes in all three languages', () {
    for (final t in ['yes', 'Ok.', 'ശരി', 'അതെ', 'sheri', 'haan']) {
      expect(classifyQuickReply(t), QuickReply.yes, reason: t);
    }
  });

  test('no in all three languages, and negative wins', () {
    for (final t in ['no', 'No!', 'വേണ്ട', 'അല്ല', 'venda', "don't", 'no, ok']) {
      expect(classifyQuickReply(t), QuickReply.no, reason: t);
    }
  });

  test('anything else is not a quick reply', () {
    for (final t in ['', 'tomorrow', 'നാളെ ട്രാക്ടർ വേണം', 'yes I need a tractor tomorrow morning in Palakkad']) {
      expect(classifyQuickReply(t), QuickReply.other, reason: t);
    }
  });
}
