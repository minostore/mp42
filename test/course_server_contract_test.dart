import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:fahmani/services/course_annotations_service.dart';
import 'package:fahmani/services/course_lessons_service.dart';

void main() {
  group('getCourseLessons', () {
    test('درس مقفول باختبار: blockedBy = {quizId, title, passPercent}', () {
      final item = CourseLessonItem.fromMap({
        'id': 'l2',
        'title': 'الدرس الثاني',
        'durationMinutes': 12,
        'isFreePreview': false,
        'blockedBy': {'quizId': 'q1', 'title': 'اختبار نصف الكورس', 'passPercent': 60},
      }, fallbackOrder: 2);
      expect(item.id, 'l2');
      expect(item.order, 2);
      expect(item.durationMinutes, 12);
      expect(item.isFreePreview, isFalse);
      expect(item.blockedBy!.quizId, 'q1');
      expect(item.blockedBy!.title, 'اختبار نصف الكورس');
      expect(item.blockedBy!.passPercent, 60);
    });

    test('درس مفتوح: blockedBy = null', () {
      final item = CourseLessonItem.fromMap({'id': 'l1', 'title': 'الأول', 'durationMinutes': 5, 'blockedBy': null});
      expect(item.blockedBy, isNull);
    });

    test('الحقول البديلة (lessonId/durationSeconds/isPreview/order نصي)', () {
      final item = CourseLessonItem.fromMap({'lessonId': 'x', 'durationSeconds': 180, 'isPreview': true, 'order': '3'}, fallbackOrder: 1);
      expect(item.id, 'x');
      expect(item.order, 3);
      expect(item.durationMinutes, 3);
      expect(item.isFreePreview, isTrue);
    });
  });

  group('تعليقات ملف الكورس', () {
    test('شكل السطر زي الويب: page/tool/color/width/points', () {
      final s = CourseAnnotationStroke(page: 2, tool: 'highlighter', color: '#f59e0b', width: 16, points: const [Offset(0.1, 0.2), Offset(0.3, 0.4)]);
      final m = s.toMap();
      expect(m['page'], 2);
      expect(m['tool'], 'highlighter');
      expect(m['color'], '#f59e0b');
      expect(m['width'], 16);
      expect(m['points'], [[0.1, 0.2], [0.3, 0.4]]);
    });

    test('قراءة سطر جاي من الويب', () {
      final s = CourseAnnotationStroke.fromMap({
        'page': 1,
        'tool': 'pen',
        'color': '#e11d48',
        'width': 2.5,
        'points': [[0.25, 0.5], [0.5, 0.75]],
      });
      expect(s, isNotNull);
      expect(s!.page, 1);
      expect(s.tool, 'pen');
      expect(s.points.length, 2);
      expect(s.points.first, const Offset(0.25, 0.5));
    });

    test('سطر تالف (بدون نقاط أو صفحة) بيترمي', () {
      expect(CourseAnnotationStroke.fromMap({'page': 1, 'points': []}), isNull);
      expect(CourseAnnotationStroke.fromMap({'points': [[0.1, 0.1]]}), isNull);
    });

    test('دورة كاملة: toMap ثم fromMap ترجع نفس النقاط', () {
      final s = CourseAnnotationStroke(page: 3, tool: 'pen', color: '#111827', width: 2.5, points: const [Offset(0.1234, 0.5678)]);
      final back = CourseAnnotationStroke.fromMap(s.toMap())!;
      expect(back.page, 3);
      expect(back.color, '#111827');
      expect(back.points.first.dx, closeTo(0.1234, 0.0001));
      expect(back.points.first.dy, closeTo(0.5678, 0.0001));
    });
  });
}
