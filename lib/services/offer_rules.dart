/// قواعد سعر العرض (تقديم المفهم على الاستفهام).
/// الحد الأدنى = max(ميزانية المستفهم, 50 جنيه).
/// الميزانية بتيجي من مستند الاستفهام نفسه (قيمة السيرفر)، مش محسوبة في التطبيق.

/// أقل سعر مسموح لأي عرض.
const double kMinOfferPrice = 50;

/// الميزانية المحفوظة في الاستفهام لو أعلى من 50، وإلا 50.
double minOfferPrice(num? budget) {
  final b = (budget ?? 0).toDouble();
  return b > kMinOfferPrice ? b : kMinOfferPrice;
}

/// سبب رفض سعر العرض، أو null لو السعر مقبول.
String? offerPriceError(num? price, num? budget) {
  if (price == null || price <= 0) return 'اكتب سعر عرضك';
  if (price < kMinOfferPrice) return 'الحد الأدنى 50 جنيه';
  if (budget != null && price < budget) return 'العرض لازم يكون مساوي أو أعلى من ميزانية المستفهم';
  return null;
}

/// تنسيق المبلغ: من غير كسور لو رقم صحيح.
String moneyText(num v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);
