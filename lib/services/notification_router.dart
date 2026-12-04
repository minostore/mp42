import 'dart:convert';

/// يحوّل بيانات الإشعار (FCM data أو data المحفوظة مع الإشعار داخل التطبيق)
/// إلى مسار داخل التطبيق يُفتح عند الضغط على الإشعار.
class NotificationRouter {
  NotificationRouter._();

  /// يرجع المسار المطلوب فتحه، أو null لو الإشعار لا يشير لشاشة محددة.
  static String? routeFor(Map<String, dynamic> data) {
    String s(String key) => (data[key] ?? '').toString().trim();

    // جلسة استفهام / ميتنج
    final requestId = s('requestId');
    if (requestId.isNotEmpty) return '/meeting/$requestId';

    // مجموعة (وجلسة مجموعة)
    final groupId = s('groupId');
    if (groupId.isNotEmpty) {
      final sessionId = s('sessionId');
      if (sessionId.isNotEmpty) return '/group/$groupId/session/$sessionId';
      return '/group/$groupId';
    }

    // كورس (شراء مكتمل، اعتماد كورس، محتوى جديد…)
    final courseId = s('courseId');
    if (courseId.isNotEmpty) {
      final lessonId = s('lessonId');
      if (lessonId.isNotEmpty) return '/course/$courseId/lesson/$lessonId';
      return '/course/$courseId';
    }

    // شهادة جديدة
    if (s('type') == 'certificate' || s('certNo').isNotEmpty) return '/certificates';

    // تحديث التطبيق: بوابة التحديث تظهر تلقائيًا فوق أي شاشة.
    if (s('type') == 'app_update') return null;

    // حملات الإدارة والإشعارات العامة بدون وجهة: شاشة الإشعارات.
    return '/notifications';
  }

  /// فك payload إشعار flutter_local_notifications (JSON مُرمَّز).
  static Map<String, dynamic>? decodePayload(String? payload) {
    if (payload == null || payload.isEmpty) return null;
    try {
      final v = jsonDecode(payload);
      if (v is Map) return Map<String, dynamic>.from(v.map((k, val) => MapEntry(k.toString(), val)));
    } catch (_) {}
    return null;
  }
}
