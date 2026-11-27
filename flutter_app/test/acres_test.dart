import 'package:flutter_test/flutter_test.dart';
import 'package:vayallink/config/constants.dart';
import 'package:vayallink/models/provider.dart';

void main() {
  final tractor = EquipmentModel(
      type: 'tractor', labelMl: 'ട്രാക്ടർ', labelEn: 'Tractor', pricePerHour: 600, pricePerAcre: 1800);

  test('price uses the exact area (review: 2.5 acres was billed as 3)', () {
    expect(tractor.priceFor(fieldSize: 2.5), 4500);
    expect(tractor.priceFor(fieldSize: 0.5), 900);
    expect(tractor.priceFor(fieldSize: 2), 3600);
    expect(tractor.priceFor(fieldSize: 0), 600); // unknown area: one hour
    expect(tractor.priceFor(), 600);
  });

  test('acres format without trailing zeros', () {
    expect(formatAcres(2), '2');
    expect(formatAcres(2.5), '2.5');
    expect(formatAcres(0.25), '0.25');
    expect(formatAcres(1.0), '1');
  });
}
