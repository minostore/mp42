import 'package:fahmani/services/identity_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('نوعين توثيق بس: رقم قومي وجواز سفر', () {
    expect(IdentityService.docTypes, ['national_id', 'passport']);
    expect(IdentityService.docTypeLabels.keys.toSet(), {'national_id', 'passport'});
    expect(IdentityService.backRequired('national_id'), isTrue);
    expect(IdentityService.backRequired('passport'), isFalse);
  });

  test('الرقم القومي 14 رقم بالظبط', () {
    expect(IdentityService.validateDocNumber('national_id', '30101011234567'), isNull);
    expect(IdentityService.validateDocNumber('national_id', '3010101123456'), isNotNull);
    expect(IdentityService.validateDocNumber('national_id', '301010112345678'), isNotNull);
    expect(IdentityService.validateDocNumber('national_id', '3010101123456a'), isNotNull);
    expect(IdentityService.validateDocNumber('national_id', ''), isNotNull);
  });

  test('رقم الجواز حروف وأرقام من 5 لـ20', () {
    expect(IdentityService.validateDocNumber('passport', 'A12345678'), isNull);
    expect(IdentityService.validateDocNumber('passport', 'a1234'), isNull);
    expect(IdentityService.validateDocNumber('passport', 'A12'), isNotNull);
    expect(IdentityService.validateDocNumber('passport', 'A12-45678'), isNotNull);
    expect(IdentityService.validateDocNumber('passport', 'A123456789012345678901'), isNotNull);
  });

  test('المسافات بتتشال قبل التحقق', () {
    expect(IdentityService.validateDocNumber('national_id', '301 0101 1234567'), isNull);
  });
}
