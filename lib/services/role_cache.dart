import 'package:shared_preferences/shared_preferences.dart';

/// آخر دور معروف للحساب (mufhem / mustafhem / admin) محفوظ على الجهاز.
///
/// الهدف: التطبيق يفتح على الدور اللي المستخدم اختاره آخر مرة، حتى لو قراءة
/// مستند `users/{uid}` اتأخرت أو فشلت (شبكة، صلاحيات، أول تشغيل). قبل كده
/// كان الدور بييجي من مستند المستخدم بس، وأي تعطيل في القراءة كان بيخلي
/// التطبيق يعرض «مستفهم» ويخفي المجموعات و«عروضي» لحد ما القراءة تنجح.
class RoleCache {
  RoleCache._();
  static final RoleCache instance = RoleCache._();

  static const String _prefix = 'web_role_';

  static bool _valid(String? r) => r == 'mufhem' || r == 'mustafhem' || r == 'admin';

  Future<String?> read(String uid) async {
    if (uid.isEmpty) return null;
    try {
      final sp = await SharedPreferences.getInstance();
      final v = sp.getString('$_prefix$uid');
      return _valid(v) ? v : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> write(String uid, String role) async {
    if (uid.isEmpty || !_valid(role)) return;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString('$_prefix$uid', role);
    } catch (_) {}
  }

  /// يمسح الدور المحفوظ لحساب واحد (بيستخدم عند تسجيل الخروج الاختياري).
  Future<void> clear(String uid) async {
    if (uid.isEmpty) return;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.remove('$_prefix$uid');
    } catch (_) {}
  }
}
