import '../models/lesson.dart';
import 'course_extras_service.dart';
import 'course_lessons_service.dart';
import 'firestore_service.dart';

/// سبب قفل درس: الاختبار اللي لازم ينجح فيه الطالب الأول.
class LessonLock {
  final String quizId;
  final String title;
  final double passPercent;
  final int? remainingAttempts;
  const LessonLock({required this.quizId, required this.title, required this.passPercent, this.remainingAttempts});
}

/// بوابة تقدم الكورس: الاختبار النصفي الموضوع بعد درس لازم ينجح فيه الطالب
/// قبل ما يفتح أي درس بعده (نفس قاعدة السيرفر في assertCanCompleteLesson).
class CourseGate {
  CourseGate._();

  static final Map<String, ({int at, Map<String, CourseQuizItem> blocked})> _cache = {};
  static final Map<String, ({int at, Map<String, LessonLock> locks})> _lockCache = {};

  /// أقفال الدروس: بنسأل السيرفر الأول (getCourseLessons.blockedBy)، ولو مش متاح
  /// بنحسبها محليًا من الاختبارات (نفس قاعدة السيرفر).
  static Future<Map<String, LessonLock>> locks(String courseId, {List<Lesson>? lessons, bool refresh = false}) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final cached = _lockCache[courseId];
    if (!refresh && cached != null && now - cached.at < 60 * 1000) return cached.locks;

    final items = await CourseLessonsService.instance.fetch(courseId);
    if (items != null) {
      final out = <String, LessonLock>{};
      for (final it in items) {
        final b = it.blockedBy;
        if (b != null) out[it.id] = LessonLock(quizId: b.quizId, title: b.title, passPercent: b.passPercent);
      }
      _lockCache[courseId] = (at: now, locks: out);
      return out;
    }

    final blocked = await blockedLessons(courseId, lessons: lessons, refresh: refresh);
    final out = <String, LessonLock>{
      for (final e in blocked.entries)
        e.key: LessonLock(
          quizId: e.value.id,
          title: e.value.title,
          passPercent: e.value.passPercent,
          remainingAttempts: e.value.state.remainingAttempts,
        ),
    };
    _lockCache[courseId] = (at: now, locks: out);
    return out;
  }

  /// حساب الحجب بدون شبكة (نقي وقابل للاختبار):
  /// درس (order = o) مقفول لو فيه اختبار نصفي غير مُجتاز موضوع بعد درس order أقل من o.
  /// بنختار أول اختبار غير مُجتاز بالترتيب، زي السيرفر.
  static Map<String, CourseQuizItem> computeBlocked({
    required List<Lesson> lessons,
    required List<CourseQuizItem> quizzes,
  }) {
    final ordered = lessons.toList()..sort((a, b) => a.order.compareTo(b.order));
    final orderOf = <String, int>{for (final l in ordered) l.id: l.order};
    final open = quizzes
        .where((q) => q.placement != 'final' && !q.state.passed && q.afterLessonId.isNotEmpty)
        .where((q) => (orderOf[q.afterLessonId] ?? 0) > 0)
        .toList()
      ..sort((a, b) => (orderOf[a.afterLessonId] ?? 0).compareTo(orderOf[b.afterLessonId] ?? 0));

    final blocked = <String, CourseQuizItem>{};
    if (open.isEmpty) return blocked;
    for (final l in ordered) {
      for (final q in open) {
        if ((orderOf[q.afterLessonId] ?? 0) < l.order) {
          blocked[l.id] = q;
          break;
        }
      }
    }
    return blocked;
  }

  /// خريطة lessonId → الاختبار اللي بيمنع فتحه. كاش دقيقة واحدة عشان التنقل يبقى سريع.
  static Future<Map<String, CourseQuizItem>> blockedLessons(
    String courseId, {
    List<Lesson>? lessons,
    bool refresh = false,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final cached = _cache[courseId];
    if (!refresh && cached != null && now - cached.at < 60 * 1000) return cached.blocked;

    var list = lessons;
    if (list == null) {
      try {
        list = await FirestoreService().getLessons(courseId);
      } catch (_) {
        return cached?.blocked ?? const {};
      }
    }
    CourseQuizzesResult res;
    try {
      res = await CourseExtrasService.instance.getCourseQuizzes(courseId);
    } catch (_) {
      // فشل الشبكة مش سبب نقفل الكورس على الطالب.
      return cached?.blocked ?? const {};
    }
    final blocked = computeBlocked(lessons: list, quizzes: res.items);
    _cache[courseId] = (at: now, blocked: blocked);
    return blocked;
  }

  static void clear([String? courseId]) {
    if (courseId == null) {
      _cache.clear();
      _lockCache.clear();
    } else {
      _cache.remove(courseId);
      _lockCache.remove(courseId);
    }
  }
}
