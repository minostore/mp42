/// مسار مؤجَّل: لو المستخدم ضغط إشعارًا أو فتح ديب لينك وهو لسه مش مسجّل،
/// بنحفظ الوجهة هنا ونروح لها بعد تسجيل الدخول بدل ما نرميه على الرئيسية.
class PendingRoute {
  PendingRoute._();

  static String? _value;

  static void set(String route) {
    final r = route.trim();
    if (r.isEmpty) return;
    _value = r;
  }

  static String? peek() => _value;

  static String? take() {
    final v = _value;
    _value = null;
    return v;
  }

  static void clear() => _value = null;
}
