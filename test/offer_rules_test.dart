import 'package:flutter_test/flutter_test.dart';
import 'package:fahmani/services/offer_rules.dart';

void main() {
  test('min offer price is max(budget, 50)', () {
    expect(minOfferPrice(null), 50);
    expect(minOfferPrice(0), 50);
    expect(minOfferPrice(30), 50);
    expect(minOfferPrice(50), 50);
    expect(minOfferPrice(120), 120);
  });

  test('price below the floor is rejected with the right reason', () {
    expect(offerPriceError(49, null), 'الحد الأدنى 50 جنيه');
    expect(offerPriceError(80, 120), 'العرض لازم يكون مساوي أو أعلى من ميزانية المستفهم');
    expect(offerPriceError(120, 120), isNull);
    expect(offerPriceError(200, 120), isNull);
    expect(offerPriceError(50, null), isNull);
    expect(offerPriceError(null, 120), 'اكتب سعر عرضك');
    expect(offerPriceError(0, null), 'اكتب سعر عرضك');
  });

  test('money text drops decimals for whole numbers', () {
    expect(moneyText(50), '50');
    expect(moneyText(99.5), '99.50');
  });
}
