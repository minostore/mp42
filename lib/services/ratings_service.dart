import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'api_functions.dart';

/// تقييمات الجلسات والكورسات (بنود 45-48): تقييم اختياري بعد انتهاء الجلسة أو إتمام الكورس.
/// - مجموعة ratings: { kind: 'session'|'course', istifhamId, courseId, mufhemId, authorId, authorName,
///   courseStars, mufhemStars, courseComment, mufhemComment, published, createdAt }
/// - الإرسال عبر callable submitRating (التحقق من الاستحقاق على السيرفر).
class RatingsService {
  static final _db = FirebaseFirestore.instance;
  static FirebaseFunctions get _fn => FirebaseFunctions.instanceFor(region: 'us-central1');

  /// تقييمي أنا لهدف معيّن، أو null لو لسه ما قيّمتش.
  static Future<Map<String, dynamic>?> myRating({String? istifhamId, String? courseId}) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return null;
    var q = _db.collection('ratings').where('authorId', isEqualTo: uid);
    if (istifhamId != null && istifhamId.isNotEmpty) q = q.where('istifhamId', isEqualTo: istifhamId);
    if (courseId != null && courseId.isNotEmpty) q = q.where('courseId', isEqualTo: courseId);
    final snap = await q.limit(1).get();
    if (snap.docs.isEmpty) return null;
    return {'id': snap.docs.first.id, ...snap.docs.first.data()};
  }

  /// إرسال تقييم. [kind] = 'session' أو 'course'.
  static Future<void> submit({
    required String kind,
    String? istifhamId,
    String? courseId,
    String? mufhemId,
    int? courseStars,
    int? mufhemStars,
    String courseComment = '',
    String mufhemComment = '',
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw Exception('يجب تسجيل الدخول أولاً');
    final payload = <String, dynamic>{
      'kind': kind,
      if (istifhamId != null && istifhamId.isNotEmpty) 'istifhamId': istifhamId,
      if (courseId != null && courseId.isNotEmpty) 'courseId': courseId,
      if (mufhemId != null && mufhemId.isNotEmpty) 'mufhemId': mufhemId,
      if (courseStars != null && courseStars > 0) 'courseStars': courseStars,
      if (mufhemStars != null && mufhemStars > 0) 'mufhemStars': mufhemStars,
      if (courseComment.trim().isNotEmpty) 'courseComment': courseComment.trim(),
      if (mufhemComment.trim().isNotEmpty) 'mufhemComment': mufhemComment.trim(),
      'authorName': user.displayName ?? '',
    };
    await _fn.httpsCallable('submitRating').call<Map<String, dynamic>>(payload);
  }

  /// تقييمات هدف معيّن (منشورة فقط) مع المتوسط والعدد.
  static Future<Map<String, dynamic>> forTarget({String? mufhemId, String? courseId, int limit = 20}) async {
    final res = await _fn.httpsCallable('getRatings').call<Map<String, dynamic>>({
      if (mufhemId != null && mufhemId.isNotEmpty) 'mufhemId': mufhemId,
      if (courseId != null && courseId.isNotEmpty) 'courseId': courseId,
      'limit': limit,
    });
    return res.data;
  }
}
