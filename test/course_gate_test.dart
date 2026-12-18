import 'package:flutter_test/flutter_test.dart';
import 'package:fahmani/models/lesson.dart';
import 'package:fahmani/services/course_extras_service.dart';
import 'package:fahmani/services/course_gate.dart';

Lesson lesson(String id, int order) => Lesson(
      id: id,
      courseId: 'c1',
      title: 'درس $order',
      order: order,
      durationSeconds: 60,
      isPreview: false,
      storagePath: 'p/$id',
    );

CourseQuizItem quiz(String id, {required String afterLessonId, bool passed = false, String placement = 'mid'}) => CourseQuizItem(
      id: id,
      title: 'اختبار $id',
      placement: placement,
      afterLessonId: afterLessonId,
      passPercent: 60,
      attemptsAllowed: 3,
      lockDays: 7,
      hasEssay: false,
      questionCount: 3,
      questions: const [],
      state: CourseQuizState(passed: passed, remainingAttempts: 3, canAttempt: !passed),
    );

void main() {
  final lessons = [lesson('l1', 1), lesson('l2', 2), lesson('l3', 3)];

  test('اختبار بعد الدرس الأول غير مُجتاز يقفل الدرس الثاني والثالث', () {
    final blocked = CourseGate.computeBlocked(lessons: lessons, quizzes: [quiz('q1', afterLessonId: 'l1')]);
    expect(blocked.keys.toSet(), {'l2', 'l3'});
    expect(blocked['l2']!.id, 'q1');
    expect(blocked['l3']!.id, 'q1');
    expect(blocked.containsKey('l1'), isFalse);
  });

  test('بعد النجاح مفيش أي درس مقفول', () {
    final blocked = CourseGate.computeBlocked(lessons: lessons, quizzes: [quiz('q1', afterLessonId: 'l1', passed: true)]);
    expect(blocked, isEmpty);
  });

  test('اختبار بعد الدرس الثاني يقفل الثالث بس', () {
    final blocked = CourseGate.computeBlocked(lessons: lessons, quizzes: [quiz('q2', afterLessonId: 'l2')]);
    expect(blocked.keys.toSet(), {'l3'});
  });

  test('الاختبار النهائي مش بيقفل دروس', () {
    final blocked = CourseGate.computeBlocked(lessons: lessons, quizzes: [quiz('qf', afterLessonId: 'l1', placement: 'final')]);
    expect(blocked, isEmpty);
  });

  test('اختبار مرتبط بدرس مش موجود في الكورس مايقفلش حاجة', () {
    final blocked = CourseGate.computeBlocked(lessons: lessons, quizzes: [quiz('qx', afterLessonId: 'deleted-lesson')]);
    expect(blocked, isEmpty);
  });

  test('اختبارين غير مُجتازين: أول اختبار هو اللي بيظهر كسبب القفل', () {
    final blocked = CourseGate.computeBlocked(lessons: lessons, quizzes: [
      quiz('q2', afterLessonId: 'l2'),
      quiz('q1', afterLessonId: 'l1'),
    ]);
    expect(blocked['l2']!.id, 'q1');
    expect(blocked['l3']!.id, 'q1');
  });

  test('الترتيب بيتحسب بالـ order مش بترتيب القائمة', () {
    final shuffled = [lesson('l3', 3), lesson('l1', 1), lesson('l2', 2)];
    final blocked = CourseGate.computeBlocked(lessons: shuffled, quizzes: [quiz('q1', afterLessonId: 'l1')]);
    expect(blocked.keys.toSet(), {'l2', 'l3'});
  });
}
