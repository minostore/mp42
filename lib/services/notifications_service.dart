import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'api_functions.dart';

/// إشعارات المستخدم: القراءة من `users/{uid}/notifications`، والتحديد عبر دوال السيرفر،
/// والأرشفة والحذف من عند المستخدم فقط (مفيش أي كتابة إشعارات جديدة من التطبيق).
class NotificationsService {
  NotificationsService._();
  static final NotificationsService instance = NotificationsService._();

  CollectionReference<Map<String, dynamic>>? _col() {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null || uid.isEmpty) return null;
    return FirebaseFirestore.instance.collection('users').doc(uid).collection('notifications');
  }

  Future<Map<String, dynamic>> _call(String name, [Map<String, dynamic> data = const {}]) async {
    final r = await FirebaseFunctions.instanceFor(region: 'us-central1').httpsCallable(name).call<Map<String, dynamic>>(data);
    return Map<String, dynamic>.from(r.data);
  }

  /// تحديد إشعارات كمقروءة. من غير [ids] يعني الكل. ترجع عدد اللي اتحدد.
  Future<int> markRead({List<String>? ids}) async {
    final d = await _call('markNotificationsRead', {
      if (ids != null && ids.isNotEmpty) 'ids': ids,
    });
    return (d['marked'] is num) ? (d['marked'] as num).toInt() : 0;
  }

  Future<int> unreadCount() async {
    final d = await _call('getUnreadNotificationCount');
    return (d['count'] is num) ? (d['count'] as num).toInt() : 0;
  }

  /// أرشفة إشعار: يختفي من القائمة ويفضل في تبويب «المؤرشف».
  Future<void> archive(String id) async {
    final c = _col();
    if (c == null) return;
    await c.doc(id).update({
      'archived': true,
      'archivedAtMs': DateTime.now().millisecondsSinceEpoch,
    });
  }

  /// استرجاع إشعار من الأرشيف للقائمة.
  Future<void> unarchive(String id) async {
    final c = _col();
    if (c == null) return;
    await c.doc(id).update({
      'archived': false,
      'archivedAtMs': FieldValue.delete(),
    });
  }

  /// حذف إشعار من عند المستخدم فقط.
  /// لو قواعد Firestore ما زالت تمنع الحذف المباشر (delete) بنعلّمه كمحذوف
  /// فيختفي من كل القوائم عند نفس المستخدم، وبرضه ما بيتمسحش لأي حد تاني.
  Future<void> delete(String id) async {
    final c = _col();
    if (c == null) return;
    try {
      await c.doc(id).delete();
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied') {
        await c.doc(id).update({
          'deleted': true,
          'deletedAtMs': DateTime.now().millisecondsSinceEpoch,
        });
        return;
      }
      rethrow;
    }
  }
}
