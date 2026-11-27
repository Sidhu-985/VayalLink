import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:vayallink/core/widgets/status_chip.dart';
import 'package:vayallink/core/widgets/voice_button.dart';
import 'package:vayallink/core/widgets/service_card.dart' show rupees;

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  test('rupees uses Indian digit grouping', () {
    expect(rupees(600), '₹600');
    expect(rupees(4500), '₹4,500');
    expect(rupees(125000), '₹1,25,000');
  });

  testWidgets('voice button communicates state with text', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: VoiceButton(state: VoiceState.listening, onTap: () {})),
    ));
    expect(find.text('സംസാരിക്കാൻ അമർത്തുക'), findsNothing);
    expect(find.textContaining('കേൾക്കുന്നു'), findsOneWidget);
  });

  testWidgets('status chip shows icon and label', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: StatusChip(status: 'confirmed'))));
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
    expect(find.textContaining('ഉറപ്പാക്കി'), findsOneWidget);
  });
}
