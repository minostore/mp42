import 'package:flutter_test/flutter_test.dart';
import 'package:fahmani/data/countries.dart';

void main() {
  test('egypt rules match server table', () {
    final eg = kCountries.firstWhere((c) => c.code == '20');
    expect(validatePhone(eg, '1208015262'), isNull);
    expect(validatePhone(eg, '1308015262'), isNotNull);
    expect(validatePhone(eg, '120801526'), isNotNull);
  });
}
