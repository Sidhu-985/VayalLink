import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vayallink/app.dart';
import 'package:vayallink/config/app_state.dart';

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  testWidgets('app shell renders every tab without exceptions', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await AppState.instance.load();
    await tester.pumpWidget(const VayalLinkApp());
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    for (final label in ['സേവനങ്ങൾ', 'ബുക്കിങ്ങുകൾ', 'പ്രൊഫൈൽ']) {
      await tester.tap(find.text(label).last);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
    }
  });
}
