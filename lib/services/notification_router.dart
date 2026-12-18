import 'dart:convert';

/// يحوّل بيانات الإشعار (FCM data أو data المحفوظة مع الإشعار داخل التطبيق)
/// إلى مسار داخل التطبيق يُفتح عند الضغط على الإشعار.
class NotificationRouter {
  NotificationRouter._();

  /// يرجع المسار المطلوب فتحه، أو null لو الإشعار لا يشير لشاشة محددة.
  static String? routeFor(Map<String, dynamic> data) {
    String s(String key) => (data[key] ?? '').toString().trim();

    // لو السيرفر بعت الرابط نفسه (joinPath / deeplink / link) بنحترمه أولًا،
    // عشان الإشعار يفتح نفس الوجهة اللي في اللينك بالظبط.
    for (final key in const ['joinPath', 'join_path', 'deeplink', 'deepLink', 'deep_link', 'link', 'url']) {
      final raw = s(key);
      if (raw.isEmpty) continue;
      final r = routeForLink(raw);
      if (r != null && r.isNotEmpty) return r;
    }

    // أنواع الإشعارات المتفق عليها مع الويب (كل نوع له وجهته بالظبط).
    // بتتحط قبل refId/courseId عشان النوع ياخد الأولوية على الربط العام.
    final type0 = s('type').toLowerCase();
    if (type0 == 'quiz_graded') {
      // نتيجة اختبار: نحاول نفتح الاختبار نفسه (كورس أو مجموعة)، وإلا «كورساتي».
      final cid = s('courseId');
      final qid = s('quizId').isNotEmpty ? s('quizId') : (s('refType').toLowerCase() == 'quiz' ? s('refId') : '');
      final gid = s('groupId');
      if (cid.isNotEmpty && qid.isNotEmpty) return '/course/$cid/quiz/$qid';
      if (gid.isNotEmpty && qid.isNotEmpty) return '/group/$gid/quiz/$qid';
      if (cid.isNotEmpty) return '/course/$cid';
      if (gid.isNotEmpty) return '/group/$gid';
      return '/my-courses';
    }
    const exactTypes = <String, String>{
      'course_published': '/my-courses',
      'course_unpublished': '/my-courses',
      'certificate_issued': '/certificates',
      // المجموعة اتحذفت: صفحتها مش هتلاقي حاجة، فبنفتح قايمة المجموعات.
      'group_deleted': '/groups',
      'deletion_request_decision': '/delete-account',
      'position_changed': '/account',
      'admin_review_request': '/admin-control',
    };
    final exact = exactTypes[type0];
    if (exact != null) return exact;

    // ربط مباشر بالكائن: refType + refId (زي ما بييجي في الـpush وفي مستند الإشعار)
    final refId = s('refId');
    final refType = s('refType').toLowerCase();
    if (refId.isNotEmpty) {
      if (refType == 'istifham' || refType == 'istifhams' || refType == 'request' || refType == 'requests' || refType == 'offer' || refType == 'session') {
        return '/requests/$refId';
      }
      if (refType == 'course' || refType == 'courses') return '/course/$refId';
      if (refType == 'portfolio' || refType == 'portfolioItem' || refType == 'work') return '/portfolio/$refId';
      if (refType == 'group' || refType == 'groups') return '/group/$refId';
      if (refType == 'certificate') return '/certificates';
    }

    // جلسة استفهام / ميتنج
    final requestId = s('requestId');
    if (requestId.isNotEmpty) {
      final kind = s('type').toLowerCase();
      if (kind == 'istifham' || kind == 'request') return '/requests/$requestId';
      return '/meeting/$requestId';
    }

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

    // خرائط حسب نوع الإشعار لما الإشعار مش حامل refId ولا رابط:
    // كل نوع لازم يفتح الشاشة الخاصة بيه.
    final type = s('type').toLowerCase();
    if (type.isNotEmpty) {
      if (type == 'app_release_pending' || type.startsWith('admin_') || type == 'campaign') {
        return '/notifications';
      }
      if (type.startsWith('portfolio_') || type.startsWith('work_')) return '/portfolio/mine';
      if (type.startsWith('group_')) return '/groups';
      if (type.startsWith('offer_')) return '/offers/mine';
      if (type.startsWith('istifham_') || type.startsWith('request_') || type.startsWith('session_') || type.startsWith('meeting_')) {
        return '/requests/mine';
      }
      if (type.startsWith('course_') || type.startsWith('lesson_') || type == 'purchase_completed') {
        return '/home';
      }
      if (type == 'certificate' || type.startsWith('certificate_')) return '/certificates';
      if (type == 'device_revoked' || type.startsWith('account_') || type.startsWith('identity_')) {
        return '/account-security';
      }
      if (type.startsWith('wallet_') || type == 'deposit' || type == 'earning' || type == 'withdrawal' || type == 'refund' || type == 'payment' || type == 'commission_update') {
        return '/wallet';
      }
    }

    // حملات الإدارة والإشعارات العامة بدون وجهة: شاشة الإشعارات.
    return '/notifications';
  }

  /// يحوّل رابطًا (https أو fahmny://) إلى مسار داخل التطبيق.
  /// https://www.fahemt.online/requests/<id>  |  https://www.fahemt.online/meeting/<id>
  /// fahmny://meeting/<id>  |  fahmny://requests/<id>  |  fahmny://course/<id>  |  fahmny://group/<gid>
  static String? routeForLink(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return null;

    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.toLowerCase();
    final segs = uri.pathSegments;

    // الروابط المخصصة: fahmny://<host>/<segments...>
    if (scheme == 'fahmny') {
      if ((host == 'meeting' || host == 'meetings' || host == 'request' || host == 'requests' || host == 'istifham') &&
          segs.isNotEmpty) {
        return '/requests/${segs.first}';
      }
      if (host == 'course' && segs.isNotEmpty) return '/course/${segs.first}';
      if ((host == 'group' || host == 'groups') && segs.isNotEmpty) {
        if (segs.length >= 3 && segs[1] == 'session') return '/group/${segs.first}/session/${segs[2]}';
        return '/group/${segs.first}';
      }
      return null;
    }

    // روابط الويب: /requests/<id> و /meeting/<id> يفتحون شاشة الاستفهام
    final reqIdx = segs.indexWhere((x) => x == 'requests' || x == 'request' || x == 'istifham' || x == 'istifhams');
    if (reqIdx != -1 && reqIdx + 1 < segs.length) return '/requests/${segs[reqIdx + 1]}';
    final meetIdx = segs.indexWhere((x) => x == 'meeting' || x == 'meetings');
    if (meetIdx != -1 && meetIdx + 1 < segs.length) return '/requests/${segs[meetIdx + 1]}';
    final courseIdx = segs.indexWhere((x) => x == 'course' || x == 'courses');
    if (courseIdx != -1 && courseIdx + 1 < segs.length) return '/course/${segs[courseIdx + 1]}';
    return null;
  }

  /// مسارات بتفتح على صفحة ويب داخل التطبيق، مش شاشة أصلية.
  static bool isWebPath(String route) => route == '/wallet' || route.startsWith('/wallet/');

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
