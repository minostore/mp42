/// تنسيق المبلغ: من غير كسور لو رقم صحيح.
/// قواعد السعر نفسها (الأرضية والحد الأدنى) بقت على السيرفر: getSessionPricing وsubmitOffer.
/// مفيش أي حد أدنى مكتوب في التطبيق.
String moneyText(num v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);
