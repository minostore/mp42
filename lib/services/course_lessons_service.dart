import 'api_functions.dart';
import 'video_service.dart';

/// قفل درس بسبب اختبار نصفي غير مُجتاز (بيجي من السيرفر في getCourseLessons.blockedBy).
class CourseLessonLock {
  final String quizId;
  final String title;
  final double passPercent;
  const CourseLessonLock({required this.quizId, required this.title, required this.passPercent});

  static CourseLessonLock? fromMap(Map m) {
    final quizId = (m['quizId'] ?? m['id'] ?? '').toString().trim();
    if (quizId.isEmpty) return null;
    final p = m['passPercent'];
    return CourseLessonLock(
      quizId: quizId,
      title: (m['title'] ?? 'اختبار').toString(),
      passPercent: p is num ? p.toDouble() : double.tryParse('$p') ?? 60,
    );
  }
}

/// درس كورس زي ما بيجي من getCourseLessons: من غير رابط فيديو، وبحالة القفل.
class CourseLessonItem {
  final String id;
  final String title;
  final int order;
  final int durationMinutes;
  final bool isFreePreview;
  final CourseLessonLock? blockedBy;
  const CourseLessonItem({
    required this.id,
    required this.title,
    required this.order,
    required this.durationMinutes,
    required this.isFreePreview,
    this.blockedBy,
  });

  factory CourseLessonItem.fromMap(Map m, {int fallbackOrder = 1}) {
    int i(dynamic v, int dflt) {
      if (v is num) return v.toInt();
      return int.tryParse('$v') ?? dflt;
    }

    final minutes = i(m['durationMinutes'], -1) >= 0
        ? i(m['durationMinutes'], 0)
        : (i(m['durationSeconds'], 0) / 60).round();
    final blocked = m['blockedBy'] is Map ? CourseLessonLock.fromMap(m['blockedBy'] as Map) : null;
    return CourseLessonItem(
      id: (m['id'] ?? m['lessonId'] ?? '').toString(),
      title: (m['title'] ?? 'درس').toString(),
      order: i(m['order'], fallbackOrder),
      durationMinutes: minutes,
      isFreePreview: m['isFreePreview'] == true || m['isPreview'] == true || m['freePreview'] == true,
      blockedBy: blocked,
    );
  }
}

/// دروس الكورس وتشغيل الدرس من السيرفر (getCourseLessons / getLessonPlayback).
/// ده المسار اللي بيحل محل قراءة مستندات الدروس من Firestore (اللي فيها videoUrl متاح للعامة).
class CourseLessonsService {
  CourseLessonsService._();
  static final CourseLessonsService instance = CourseLessonsService._();

  FirebaseFunctions get _fn => FirebaseFunctions.instanceFor(region: 'us-central1');

  /// null معناها إن الدالة مش متاحة/حصل خطأ: الشاشة ترجع لقراءة Firestore القديمة.
  Future<List<CourseLessonItem>?> fetch(String courseId) async {
    try {
      final res = await _fn.httpsCallable('getCourseLessons').call<Map<String, dynamic>>({'courseId': courseId});
      final raw = res.data['lessons'];
      if (raw is! List) return null;
      final out = <CourseLessonItem>[];
      for (var i = 0; i < raw.length; i++) {
        final m = raw[i];
        if (m is! Map) continue;
        final item = CourseLessonItem.fromMap(m, fallbackOrder: i + 1);
        if (item.id.isNotEmpty) out.add(item);
      }
      out.sort((a, b) => a.order.compareTo(b.order));
      return out;
    } catch (_) {
      return null;
    }
  }

  /// رابط تشغيل مؤقت. بيرمي failed-precondition لو في اختبار غير مُجتاز قبل الدرس.
  /// لو الدالة الجديدة مش موجودة على السيرفر نرجع لـ getSignedVideoUrl (من غير كسر التشغيل).
  Future<SignedVideoResult> playback({required String courseId, required String lessonId}) async {
    try {
      final res = await _fn.httpsCallable('getLessonPlayback').call<Map<String, dynamic>>({
        'courseId': courseId,
        'lessonId': lessonId,
      });
      final d = res.data;
      final url = (d['url'] ?? d['videoUrl'] ?? d['signedUrl'] ?? d['playbackUrl'] ?? '').toString();
      if (url.isEmpty) throw FirebaseFunctionsException(code: 'internal', message: 'رابط التشغيل غير متاح');
      return SignedVideoResult(url: url, expiresAt: _expiry(d));
    } on FirebaseFunctionsException catch (e) {
      // قفل باختبار: ممنوع أي fallback يتخطى البوابة.
      if (e.code == 'failed-precondition') rethrow;
      if (e.code == 'unauthenticated' || e.code == 'permission-denied') rethrow;
      return VideoService().getSignedVideoUrl(courseId: courseId, lessonId: lessonId);
    } catch (_) {
      return VideoService().getSignedVideoUrl(courseId: courseId, lessonId: lessonId);
    }
  }

  static DateTime _expiry(Map<String, dynamic> d) {
    final ms = d['expiresAtMs'];
    if (ms is num) return DateTime.fromMillisecondsSinceEpoch(ms.toInt());
    final at = d['expiresAt'];
    if (at is num) return DateTime.fromMillisecondsSinceEpoch(at.toInt());
    if (at is String && at.isNotEmpty) {
      final parsed = DateTime.tryParse(at);
      if (parsed != null) return parsed;
    }
    final inSec = d['expiresInSeconds'] ?? d['expiresIn'];
    if (inSec is num) return DateTime.now().add(Duration(seconds: inSec.toInt()));
    return DateTime.now().add(const Duration(minutes: 10));
  }
}
