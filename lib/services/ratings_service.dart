import 'package:firebase_auth/firebase_auth.dart';

import 'api_functions.dart';

/// تقييمات الجلسات والكورسات (بنود 45-48): تقييم اختياري بعد انتهاء الجلسة أو إتمام الكورس.
/// كل الدوال على السيرفر عبر /api/fn/<name> (نفس نمط باقي التطبيق):
/// - submitRating { istifhamId? | courseId?, courseStars?, mufhemStars?, courseComment?, mufhemComment? } → { ok, ratingId }
///   للجلسة: courseStars/courseComment هما تقييم الجلسة نفسه.
/// - getMyRatingStatus { kind: 'session'|'course', requestId? | courseId? } → { rated, eligible }
/// - getRatings { mufhemId? | courseId? } → { average, count, comments[], commentsTotal }
class RatingsService {
  static FirebaseFunctions get _fn => FirebaseFunctions.instanceFor(region: 'us-central1');

  /// هل أنا قيّمت الهدف ده قبل كده، وهل أنا مستحق أصلًا (جلسة منتهية/كورس بشهادة)؟
  static Future<({bool rated, bool eligible})> myStatus({
    required String kind,
    String? istifhamId,
    String? courseId,
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return (rated: false, eligible: false);
    try {
      final res = await _fn.httpsCallable('getMyRatingStatus').call<Map<String, dynamic>>({
        'kind': kind,
        if (istifhamId != null && istifhamId.isNotEmpty) 'requestId': istifhamId,
        if (courseId != null && courseId.isNotEmpty) 'courseId': courseId,
      });
      final d = res.data;
      return (rated: d['rated'] == true, eligible: d['eligible'] == true);
    } catch (_) {
      return (rated: false, eligible: false);
    }
  }

  /// إرسال تقييم. [kind] = 'session' أو 'course'.
  /// [qualityStars] نجوم جودة الجلسة/الكورس، [mufhemStars] نجوم المفهم.
  static Future<void> submit({
    required String kind,
    String? istifhamId,
    String? courseId,
    int qualityStars = 0,
    int mufhemStars = 0,
    String qualityComment = '',
    String mufhemComment = '',
    bool hideName = false,
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw Exception('يجب تسجيل الدخول أولاً');
    final payload = <String, dynamic>{
      if (istifhamId != null && istifhamId.isNotEmpty) 'istifhamId': istifhamId,
      if (courseId != null && courseId.isNotEmpty) 'courseId': courseId,
      if (qualityStars > 0) 'courseStars': qualityStars,
      if (mufhemStars > 0) 'mufhemStars': mufhemStars,
      if (qualityComment.trim().isNotEmpty) 'courseComment': qualityComment.trim(),
      if (mufhemComment.trim().isNotEmpty) 'mufhemComment': mufhemComment.trim(),
      if (hideName) 'hideName': true,
    };
    await _fn.httpsCallable('submitRating').call<Map<String, dynamic>>(payload);
  }

  /// تقييمات هدف معيّن (منشورة فقط) مع المتوسط والعدد.
  static Future<Map<String, dynamic>> forTarget({String? mufhemId, String? courseId}) async {
    final res = await _fn.httpsCallable('getRatings').call<Map<String, dynamic>>({
      if (mufhemId != null && mufhemId.isNotEmpty) 'mufhemId': mufhemId,
      if (courseId != null && courseId.isNotEmpty) 'courseId': courseId,
    });
    return res.data;
  }
}
