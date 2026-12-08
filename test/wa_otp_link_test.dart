import 'package:flutter_test/flutter_test.dart';
import 'package:fahmani/services/wa_otp_link.dart';

void main() {
  test('parses a good start reply', () {
    final r = parseWaOtpStart(200, '{"ok":true,"link":"https://wa.me/201203867635?text=%D9%83%D9%88%D8%AF%20abc","token":"abc","maskedPhone":"*******5262","purpose":"register","expiresInSeconds":600}');
    expect(r.ok, isTrue);
    expect(r.expiresInSeconds, 600);
  });
  test('rejects non wa.me links', () {
    final r = parseWaOtpStart(200, '{"ok":true,"link":"https://evil.example/x"}');
    expect(r.ok, isFalse);
  });
  test('429 is rate limited with message', () {
    final r = parseWaOtpStart(429, '{"error":{"message":"كتير"}}');
    expect(r.ok, isFalse);
    expect(r.rateLimited, isTrue);
    expect(r.error, 'كتير');
  });
  test('email suggestion from details', () {
    expect(emailSuggestionFrom({'reason': 'typo', 'suggestion': 'a@gmail.com'}), 'a@gmail.com');
    expect(emailSuggestionFrom({'reason': 'typo'}), isNull);
    expect(emailSuggestionFrom(null), isNull);
  });
}
