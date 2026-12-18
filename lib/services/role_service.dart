import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import 'api_functions.dart';
import 'role_cache.dart';

/// الدور الموحّد للحساب بين المنصة والتطبيق — مصدره السيرفر، مش تخزين محلي.
///
/// - القراءة: مستند `users/{uid}.role` على Firestore (نفس اللي الويب بيكتبه).
/// - الكتابة: دالة السيرفر `switchAccountMode` (نفس اللي الويب بينادي عليها)
///   اللي بتحدّث `role` و`mode` و`accountType` مع بعض.
/// - الكاش المحلي (`RoleCache`) للعرض السريع وقت الفتح بس: مايغطّيش على قيمة
///   جاية من السيرفر، وبيتمسح/يتحدّث مع كل قراءة ناجحة.
///
/// لو وكيل الويب غيّر اسم الدالة أو شكل الطلب/الرد، التعديل مكانه هنا وبس
/// (readRole/writeRole) — باقي التطبيق بيتعامل مع [RoleService.instance].
class RoleService {
  RoleService._();
  static final RoleService instance = RoleService._();

  /// الدور الحالي المعروض ('' = لسه مش معروف).
  final ValueNotifier<String> role = ValueNotifier<String>('');

  String _uid = '';
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _sub;
  DateTime _lastRead = DateTime.fromMillisecondsSinceEpoch(0);

  /// أقل مدة بين قراءتين صريحتين من السيرفر، عشان فتح الشاشات المتكرر مايعملش
  /// سيل قراءات على نفس المستند.
  static const Duration _minReadGap = Duration(seconds: 15);

  static const _valid = {'mufhem', 'mustafhem', 'admin'};
  static bool isValid(String? r) => r != null && _valid.contains(r);

  /// دور الحساب من مستند المستخدم: `role` هو المرجع، وللحسابات القديمة `mode`/`accountType`.
  static String roleOf(Map<String, dynamic> m) {
    final r = (m['role'] ?? '').toString();
    if (_valid.contains(r)) return r;
    if (m['mode'] == 'mofahhem' || m['accountType'] == 'mofahhem') return 'mufhem';
    return 'mustafhem';
  }

  String get current => role.value;

  /// ربط الخدمة بحساب: كاش للعرض فورًا + متابعة مباشرة لمستند السيرفر + قراءة صريحة منه.
  Future<void> attach(String uid, {bool force = false}) async {
    if (uid.isEmpty) return;
    if (_uid != uid) {
      await _sub?.cancel();
      _sub = null;
      _uid = uid;
      role.value = '';
    }
    if (_sub == null) {
      _sub = FirebaseFirestore.instance.collection('users').doc(uid).snapshots().listen(
        (d) {
          if (!d.exists) return;
          final r = roleOf(d.data() ?? const <String, dynamic>{});
          role.value = r;
          RoleCache.instance.write(uid, r);
        },
        onError: (Object _) {
          // فشل قراءة (شبكة/صلاحيات): منمسحش الدور المعروف ومنعرضش دور غلط.
        },
        cancelOnError: false,
      );
    }
    if (role.value.isEmpty) {
      final cached = await RoleCache.instance.read(uid);
      if (role.value.isEmpty && isValid(cached)) role.value = cached!;
    }
    // قراءة صريحة من السيرفر (مش من كاش Firestore) عشان لو الدور اتغيّر من المنصة نلحقه فورًا.
    if (force || DateTime.now().difference(_lastRead) >= _minReadGap) await refresh();
  }

  /// قراءة الدور من السيرفر مباشرة — دي مصدر الحقيقة.
  Future<String?> readRole() async {
    final uid = _uid;
    if (uid.isEmpty) return null;
    try {
      final d = await FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .get(const GetOptions(source: Source.server));
      _lastRead = DateTime.now();
      if (!d.exists) return role.value.isEmpty ? null : role.value;
      final r = roleOf(d.data() ?? const <String, dynamic>{});
      role.value = r;
      await RoleCache.instance.write(uid, r);
      return r;
    } catch (_) {
      // فشل قراءة: بنرجّع آخر دور معروف بدل ما نعرض «مستفهم» غلط.
      return role.value.isEmpty ? null : role.value;
    }
  }

  /// نفس [readRole] باسم أوضح لبقية التطبيق (عند الدخول/فتح الشاشة/الرجوع من الخلفية).
  Future<String?> refresh() => readRole();

  /// كتابة الدور على السيرفر، وبعدها نتأكد إن السيرفر حفظه فعلًا.
  Future<void> writeRole(String newRole) async {
    if (!isValid(newRole)) throw ArgumentError('دور غير معروف: $newRole');
    final uid = _uid;
    if (uid.isEmpty) throw StateError('مفيش حساب مربوط بالخدمة');
    await FirebaseFunctions.instanceFor(region: 'us-central1')
        .httpsCallable('switchAccountMode')
        .call<Map<String, dynamic>>({'role': newRole});
    // عرض فوري، والكاش للعرض بس — القراءة اللي بعدها هي اللي تأكّد القيمة الحقيقية.
    role.value = newRole;
    await RoleCache.instance.write(uid, newRole);
    await refresh();
  }

  /// فصل الحساب (تسجيل خروج): بنوقف المتابعة ونمسح المعروض.
  Future<void> detach({bool clearCache = true}) async {
    final uid = _uid;
    await _sub?.cancel();
    _sub = null;
    _uid = '';
    role.value = '';
    if (clearCache && uid.isNotEmpty) await RoleCache.instance.clear(uid);
  }
}
