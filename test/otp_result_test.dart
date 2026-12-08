import 'package:flutter_test/flutter_test.dart';
import 'package:fahmani/services/otp_result.dart';

void main() {
  test('email confirmed names the email channel', () {
    final r = interpretOtpSend({'ok': true, 'channel': 'email', 'sentTo': 'mo***@x.com', 'expiresInSeconds': 600}, kind: OtpKind.account);
    expect(r.confirmed, isTrue);
    expect(r.channel, 'email');
    expect(r.message, contains('بريدك'));
    expect(r.message, isNot(contains('واتساب (')));
  });
  test('phone channel from server reply, not from request', () {
    final r = interpretOtpSend({'ok': true, 'channel': 'phone', 'sentTo': '*******5262'}, kind: OtpKind.account);
    expect(r.channel, 'whatsapp');
    expect(r.message, contains('واتساب'));
  });
  test('missing ok is not confirmed', () {
    final r = interpretOtpSend({'channel': 'email'}, kind: OtpKind.account);
    expect(r.confirmed, isFalse);
    expect(r.message, contains('لم يتأكد الإرسال'));
  });
  test('warning means not confirmed', () {
    final r = interpretOtpSend({'ok': true, 'channel': 'text', 'warning': 'x'}, kind: OtpKind.whatsapp);
    expect(r.outcome, OtpOutcome.notConfirmed);
    expect(r.message, contains('كود التحقق'));
  });
  test('inbound is awaiting user, never sent', () {
    final r = interpretOtpSend({'ok': true, 'mode': 'inbound', 'bot': '201000000000', 'expiresInSeconds': 300}, kind: OtpKind.whatsapp);
    expect(r.outcome, OtpOutcome.awaitingUser);
    expect(r.message, contains('لسه ماتبعتش'));
    expect(r.message, contains('5 دقائق'));
  });
  test('wait parsing', () {
    expect(parseWaitSeconds(message: 'استنى 42 ثانية قبل ما تطلب كود جديد.'), 42);
    expect(parseWaitSeconds(details: {'retryAfterSeconds': 17}), 17);
    expect(parseWaitSeconds(message: 'انتظر دقيقة قبل طلب كود جديد'), 60);
    expect(parseWaitSeconds(message: 'خطأ'), isNull);
  });
  test('signup email reply from server', () {
    final r = interpretOtpSend({'ok': true, 'exists': false, 'sentTo': 'm***@x.com', 'expiresInSeconds': 600, 'provider': 'resend'}, kind: OtpKind.signupEmail);
    expect(r.confirmed, isTrue);
    expect(r.message, contains('بريدك'));
    expect(r.message, contains('10 دقائق'));
  });
}
