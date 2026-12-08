import 'package:flutter_test/flutter_test.dart';
import 'package:fahmani/services/wa_verify.dart';

void main() {
  test('normalizePhoneDigits matches server format', () {
    expect(normalizePhoneDigits('+20 120 801 5262'), '201208015262');
    expect(normalizePhoneDigits('01208015262'), '201208015262');
    expect(normalizePhoneDigits('00201208015262'), '201208015262');
    expect(normalizePhoneDigits('1208015262'), '201208015262');
    expect(normalizePhoneDigits('201208015262'), '201208015262');
    expect(normalizePhoneDigits(''), '');
  });
  test('fallback link uses the ready word', () {
    expect(fallbackWaLink('201203867635', kWaWordPassword), 'https://wa.me/201203867635?text=%D9%83%D9%88%D8%AF');
    expect(Uri.parse(fallbackWaLink('201203867635', kWaWordVerify)).queryParameters['text'], 'كود تحقق');
  });
}
