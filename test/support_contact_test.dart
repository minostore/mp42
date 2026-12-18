import 'package:fahmani/services/support_contact.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('رقم الدعم بيتحول لصيغة دولية أرقام فقط', () {
    expect(SupportContact.normalize('01011068542'), '201011068542');
    expect(SupportContact.normalize('+20 101 106 8542'), '201011068542');
    expect(SupportContact.normalize('201011068542'), '201011068542');
    expect(SupportContact.normalize('00201011068542'), '201011068542');
    expect(SupportContact.normalize('1011068542'), '201011068542');
    expect(SupportContact.normalize('201203867635'), '201203867635');
  });

  test('رقم فاضي أو غير رقمي بيرجع فاضي عشان نستخدم الرقم الاحتياطي', () {
    expect(SupportContact.normalize(''), '');
    expect(SupportContact.normalize('غير متاح'), '');
  });
}
