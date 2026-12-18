import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'pending_route.dart';

/// الاستفهام الحالي اللي المستخدم طرف فيه (مدفوع أو مقبول)،
/// عشان بعد الدخول/الفتح نروح عليه بدل الرئيسية.
class ActiveIstifham {
  ActiveIstifham._();

  static const _statuses = <String>['paid', 'accepted'];

  static Future<String?> currentId([String? uid]) async {
    final id = uid ?? FirebaseAuth.instance.currentUser?.uid;
    if (id == null || id.isEmpty) return null;

    final found = <String, Map<String, dynamic>>{};
    final col = FirebaseFirestore.instance.collection('istifhams');
    for (final field in const ['mustafhemId', 'mufhemId']) {
      try {
        final snap = await col
            .where(field, isEqualTo: id)
            .where('status', whereIn: _statuses)
            .limit(10)
            .get()
            .timeout(const Duration(seconds: 6));
        for (final d in snap.docs) {
          found[d.id] = d.data();
        }
      } catch (_) {
        // قاعدة أو شبكة أو صلاحيات: منكسرش الدخول بسببها.
      }
    }
    if (found.isEmpty) return null;

    DateTime? when(Map<String, dynamic> m) {
      for (final k in const ['meetingTime', 'acceptedAt', 'paidAt', 'createdAt']) {
        final v = m[k];
        final d = v is Timestamp ? v.toDate() : DateTime.tryParse('$v');
        if (d != null) return d;
      }
      return null;
    }

    final entries = found.entries.toList()
      ..sort((a, b) {
        final da = when(a.value);
        final db = when(b.value);
        if (da == null && db == null) return 0;
        if (da == null) return 1;
        if (db == null) return -1;
        return db.compareTo(da);
      });
    return entries.first.key;
  }

  /// الوجهة بعد تسجيل الدخول: الإشعار/الديب لينك المعلّق، وإلا الاستفهام الحالي، وإلا الرئيسية.
  static Future<String> routeAfterAuth() async {
    final pending = PendingRoute.take();
    if (pending != null && pending.isNotEmpty) return pending;
    try {
      final id = await currentId();
      if (id != null && id.isNotEmpty) return '/requests/$id';
    } catch (_) {}
    return '/home';
  }
}
