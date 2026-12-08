import 'dart:ui';

import 'api_functions.dart';

/// سطر رسم في ملف كورس — نفس شكل اللي الويب بيحفظه في course_annotations:
/// {page, tool: pen|highlighter, color: '#rrggbb', width, points: [[x,y], ...]} والنقاط 0..1.
class CourseAnnotationStroke {
  final int page;
  final String tool;
  final String color;
  final double width;
  final List<Offset> points;
  const CourseAnnotationStroke({
    required this.page,
    required this.tool,
    required this.color,
    required this.width,
    required this.points,
  });

  Map<String, dynamic> toMap() => {
        'page': page,
        'tool': tool,
        'color': color,
        'width': width,
        'points': [
          for (final p in points) [double.parse(p.dx.toStringAsFixed(4)), double.parse(p.dy.toStringAsFixed(4))],
        ],
      };

  static CourseAnnotationStroke? fromMap(Map m) {
    final pageRaw = m['page'];
    final page = pageRaw is num ? pageRaw.toInt() : int.tryParse('$pageRaw');
    if (page == null || page <= 0) return null;
    final pts = <Offset>[];
    final raw = m['points'];
    if (raw is List) {
      for (final p in raw) {
        if (p is List && p.length >= 2 && p[0] is num && p[1] is num) {
          pts.add(Offset((p[0] as num).toDouble().clamp(0.0, 1.0), (p[1] as num).toDouble().clamp(0.0, 1.0)));
        }
      }
    }
    if (pts.isEmpty) return null;
    final w = m['width'];
    return CourseAnnotationStroke(
      page: page,
      tool: (m['tool'] ?? 'pen').toString(),
      color: (m['color'] ?? '#e11d48').toString(),
      width: w is num ? w.toDouble() : 2.5,
      points: pts,
    );
  }
}

/// تعليقات ملفات الكورس على السيرفر (getCourseAnnotations / saveCourseAnnotations / clearCourseAnnotations).
/// كل مستخدم عنده نسخته: المفتاح جوه السيرفر course_annotations/{courseId}__{fileId}__{uid}.
class CourseAnnotationsService {
  CourseAnnotationsService._();
  static final CourseAnnotationsService instance = CourseAnnotationsService._();

  FirebaseFunctions get _fn => FirebaseFunctions.instanceFor(region: 'us-central1');

  Future<({List<CourseAnnotationStroke> strokes, int? updatedAtMs})> load({required String courseId, required String fileId}) async {
    final res = await _fn.httpsCallable('getCourseAnnotations').call<Map<String, dynamic>>({
      'courseId': courseId,
      'fileId': fileId,
    });
    final d = res.data;
    final out = <CourseAnnotationStroke>[];
    final raw = d['strokes'];
    if (raw is List) {
      for (final m in raw) {
        if (m is Map) {
          final s = CourseAnnotationStroke.fromMap(m);
          if (s != null) out.add(s);
        }
      }
    }
    final at = d['updatedAtMs'];
    return (strokes: out, updatedAtMs: at is num ? at.toInt() : int.tryParse('$at'));
  }

  Future<int?> save({
    required String courseId,
    required String fileId,
    required List<CourseAnnotationStroke> strokes,
  }) async {
    final res = await _fn.httpsCallable('saveCourseAnnotations').call<Map<String, dynamic>>({
      'courseId': courseId,
      'fileId': fileId,
      'strokes': strokes.map((s) => s.toMap()).toList(),
    });
    final at = res.data['updatedAtMs'];
    return at is num ? at.toInt() : int.tryParse('$at');
  }

  Future<void> clear({required String courseId, required String fileId}) async {
    await _fn.httpsCallable('clearCourseAnnotations').call<Map<String, dynamic>>({
      'courseId': courseId,
      'fileId': fileId,
    });
  }
}
