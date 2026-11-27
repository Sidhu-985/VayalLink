import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:vayallink/features/bookings/booking_success_view.dart';
import 'package:vayallink/models/booking.dart';

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  testWidgets('booking success view renders and animates', (tester) async {
    final b = BookingModel.fromJson({
      'id': 'VLABC123', 'farmer_name': 'Test', 'equipment_type': 'tractor',
      'equipment_label': 'ട്രാക്ടർ · Tractor', 'provider_id': 'P001', 'provider_name': 'Ramesh',
      'date': 'tomorrow', 'date_label': 'x', 'time': 'morning', 'time_label': 'x',
      'field_size': 2, 'location': 'Palakkad', 'price': 3600, 'status': 'confirmed', 'status_label': 'x',
    });
    await tester.pumpWidget(MaterialApp(home: BookingSuccessView(booking: b, onDone: () {})));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(tester.takeException(), isNull);
    expect(find.text('VLABC123'), findsOneWidget);
  });
}
