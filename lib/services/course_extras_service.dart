import 'api_functions.dart';

/// دوال السيرفر لبنود 8 (تسعيرة المجموعات) و10 (الكابشن) و12 (الاختبارات وملفات الكورس).
/// كلها Callable عبر /api/fn على us-central1، والأخطاء HttpsError برسالة عربية جاهزة للعرض.
class CourseQuizQuestion {
  final String type; // mcq | essay
  final String text;
  final double points;
  final List<String> options;
  /// صورة داخل السؤال (رابط موقّع من السيرفر) — تُعرض قبل الاختيارات.
  final String imageUrl;
  const CourseQuizQuestion({required this.type, required this.text, required this.points, required this.options, this.imageUrl = ''});

  factory CourseQuizQuestion.fromMap(Map m) => CourseQuizQuestion(
        type: (m['type'] ?? 'mcq').toString(),
        text: (m['text'] ?? '').toString(),
        points: (m['points'] is num) ? (m['points'] as num).toDouble() : 0,
        options: (m['options'] is List) ? (m['options'] as List).map((e) => e.toString()).toList() : const [],
        imageUrl: (m['imageUrl'] ?? '').toString(),
      );
}

class CourseQuizState {
  final int attemptsUsed;
  final int attemptsAllowed;
  final int remainingAttempts;
  final double bestPercent;
  final bool passed;
  final int passedAttempt;
  final int passedAtMs;
  final int lockedUntilMs;
  final bool canAttempt;
  const CourseQuizState({
    this.attemptsUsed = 0,
    this.attemptsAllowed = 0,
    this.remainingAttempts = 0,
    this.bestPercent = 0,
    this.passed = false,
    this.passedAttempt = 0,
    this.passedAtMs = 0,
    this.lockedUntilMs = 0,
    this.canAttempt = false,
  });

  factory CourseQuizState.fromMap(Map m) {
    int i(dynamic v) => v is num ? v.toInt() : 0;
    double d(dynamic v) => v is num ? v.toDouble() : 0;
    return CourseQuizState(
      attemptsUsed: i(m['attemptsUsed']),
      attemptsAllowed: i(m['attemptsAllowed']),
      remainingAttempts: i(m['remainingAttempts']),
      bestPercent: d(m['bestPercent']),
      passed: m['passed'] == true,
      passedAttempt: i(m['passedAttempt']),
      passedAtMs: i(m['passedAtMs']),
      lockedUntilMs: i(m['lockedUntilMs']),
      canAttempt: m['canAttempt'] == true,
    );
  }
}

class CourseQuizItem {
  final String id;
  final String title;
  final String placement; // mid | final
  final String afterLessonId;
  final double passPercent;
  final int attemptsAllowed;
  final int lockDays;
  final bool hasEssay;
  final int questionCount;
  final List<CourseQuizQuestion> questions;
  final CourseQuizState state;
  const CourseQuizItem({
    required this.id,
    required this.title,
    required this.placement,
    required this.afterLessonId,
    required this.passPercent,
    required this.attemptsAllowed,
    required this.lockDays,
    required this.hasEssay,
    required this.questionCount,
    required this.questions,
    required this.state,
  });

  factory CourseQuizItem.fromMap(Map m) {
    double d(dynamic v) => v is num ? v.toDouble() : 0;
    int i(dynamic v) => v is num ? v.toInt() : 0;
    return CourseQuizItem(
      id: (m['id'] ?? '').toString(),
      title: (m['title'] ?? 'اختبار').toString(),
      placement: (m['placement'] ?? 'mid').toString(),
      afterLessonId: (m['afterLessonId'] ?? '').toString(),
      passPercent: d(m['passPercent']),
      attemptsAllowed: i(m['attemptsAllowed']),
      lockDays: i(m['lockDays']),
      hasEssay: m['hasEssay'] == true,
      questionCount: i(m['questionCount']),
      questions: (m['questions'] is List) ? (m['questions'] as List).whereType<Map>().map(CourseQuizQuestion.fromMap).toList() : const [],
      state: m['state'] is Map ? CourseQuizState.fromMap(m['state'] as Map) : const CourseQuizState(),
    );
  }
}

class CourseFinalExam {
  final String quizId;
  final bool passed;
  final double passPercent;
  const CourseFinalExam({required this.quizId, required this.passed, required this.passPercent});
}

class CourseQuizzesResult {
  final String access;
  final List<CourseQuizItem> items;
  final CourseFinalExam? finalExam;
  const CourseQuizzesResult({required this.access, required this.items, this.finalExam});
}

class CourseFileItem {
  final String id;
  final String title;
  final int size;
  final String contentType;
  final int createdAtMs;
  /// معرّف الدرس المرتبط بالملف (فاضي = ملف على مستوى الكورس)
  final String lessonId;
  const CourseFileItem({required this.id, required this.title, required this.size, required this.contentType, required this.createdAtMs, this.lessonId = ''});

  factory CourseFileItem.fromMap(Map m) => CourseFileItem(
        id: (m['id'] ?? '').toString(),
        title: (m['title'] ?? 'ملف').toString(),
        size: (m['size'] is num) ? (m['size'] as num).toInt() : 0,
        contentType: (m['contentType'] ?? '').toString(),
        createdAtMs: (m['createdAtMs'] is num) ? (m['createdAtMs'] as num).toInt() : 0,
        lessonId: (m['lessonId'] ?? '').toString(),
      );

  String get sizeLabel {
    if (size <= 0) return '';
    final mb = size / (1024 * 1024);
    return mb >= 1 ? '${mb.toStringAsFixed(1)} ميجا' : '${(size / 1024).toStringAsFixed(0)} كيلو';
  }
}

class CourseFileMedia {
  final String url;
  final int expiresSeconds;
  final String title;
  final int size;
  final String wmUid;
  final String wmName;
  final String wmPublicId;
  const CourseFileMedia({required this.url, required this.expiresSeconds, required this.title, required this.size, required this.wmUid, required this.wmName, required this.wmPublicId});
}

class LessonCaptions {
  final String vtt;
  final String lang;
  final int updatedAtMs;
  const LessonCaptions({required this.vtt, required this.lang, required this.updatedAtMs});
}

class CourseExtrasService {
  CourseExtrasService._();
  static final CourseExtrasService instance = CourseExtrasService._();

  FirebaseFunctions get _fn => FirebaseFunctions.instanceFor(region: 'us-central1');

  /// اختبارات الكورس مع حالة الطالب في كل اختبار (canAttempt=false = مقفول/خلص المحاولات/نجح).
  Future<CourseQuizzesResult> getCourseQuizzes(String courseId) async {
    final res = await _fn.httpsCallable('getCourseQuizzes').call<Map<String, dynamic>>({'courseId': courseId});
    final d = res.data;
    final items = (d['items'] is List) ? (d['items'] as List).whereType<Map>().map(CourseQuizItem.fromMap).toList() : <CourseQuizItem>[];
    CourseFinalExam? fe;
    if (d['finalExam'] is Map) {
      final m = d['finalExam'] as Map;
      fe = CourseFinalExam(
        quizId: (m['quizId'] ?? '').toString(),
        passed: m['passed'] == true,
        passPercent: (m['passPercent'] is num) ? (m['passPercent'] as num).toDouble() : 0,
      );
    }
    return CourseQuizzesResult(access: (d['access'] ?? '').toString(), items: items, finalExam: fe);
  }

  /// إرسال إجابات الاختبار بنفس ترتيب الأسئلة (mcq رقم 0-based، essay نص).
  /// يرجع {percent, passed, pendingReview, attemptNumber, attemptsUsed, attemptsAllowed, remainingAttempts, bestPercent, passPercent, lockedUntilMs, exhausted}.
  Future<Map<String, dynamic>> submitCourseQuiz({required String courseId, required String quizId, required List<dynamic> answers}) async {
    final res = await _fn.httpsCallable('submitCourseQuiz').call<Map<String, dynamic>>({'courseId': courseId, 'quizId': quizId, 'answers': answers});
    return res.data;
  }

  /// محاولات الطلاب المستنية تصحيح المقالي (لصاحب الكورس).
  Future<List<Map<String, dynamic>>> listQuizAttempts(String courseId, {String quizId = ''}) async {
    final res = await _fn.httpsCallable('listCourseQuizAttempts').call<Map<String, dynamic>>({
      'courseId': courseId,
      if (quizId.isNotEmpty) 'quizId': quizId,
    });
    final raw = res.data['items'] ?? res.data['attempts'] ?? res.data;
    if (raw is List) return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    return const [];
  }

  /// تصحيح المقالي لمحاولة: essayScores مفتاحها ترتيب السؤال (index) وقيمتها الدرجة.
  Future<Map<String, dynamic>> gradeQuizAttempt({
    required String courseId,
    required String quizId,
    required String uid,
    required int attemptNumber,
    required Map<String, num> essayScores,
  }) async {
    final res = await _fn.httpsCallable('gradeCourseQuizAttempt').call<Map<String, dynamic>>({
      'courseId': courseId,
      'quizId': quizId,
      'uid': uid,
      'attemptNumber': attemptNumber,
      'essayScores': essayScores,
    });
    return res.data;
  }

  /// ملفات الكورس المرفقة (PDF) وهل يُسمح بتنزيلها.
  Future<({List<CourseFileItem> items, bool canDownload})> listCourseFiles(String courseId) async {
    final res = await _fn.httpsCallable('listCourseFiles').call<Map<String, dynamic>>({'courseId': courseId});
    final d = res.data;
    final items = (d['items'] is List) ? (d['items'] as List).whereType<Map>().map(CourseFileItem.fromMap).toList() : <CourseFileItem>[];
    return (items: items, canDownload: d['canDownload'] == true);
  }

  /// رابط مشاهدة مؤقت لملف كورس (يفتح فورًا) + بيانات العلامة المائية.
  Future<CourseFileMedia> getCourseFileUrl({required String courseId, required String fileId}) async {
    final res = await _fn.httpsCallable('getCourseFileUrl').call<Map<String, dynamic>>({'courseId': courseId, 'fileId': fileId});
    final d = res.data;
    final wm = d['watermark'] is Map ? d['watermark'] as Map : const {};
    return CourseFileMedia(
      url: (d['url'] ?? '').toString(),
      expiresSeconds: (d['expiresSeconds'] is num) ? (d['expiresSeconds'] as num).toInt() : 600,
      title: (d['title'] ?? '').toString(),
      size: (d['size'] is num) ? (d['size'] as num).toInt() : 0,
      wmUid: (wm['uid'] ?? '').toString(),
      wmName: (wm['name'] ?? '').toString(),
      wmPublicId: (wm['publicId'] ?? '').toString(),
    );
  }

  /// كابشن الدرس (WebVTT) — يظهر زر CC فقط عندما lesson.captionsEnabled=true.
  Future<LessonCaptions?> getLessonCaptions({required String courseId, required String lessonId}) async {
    final res = await _fn.httpsCallable('getLessonCaptions').call<Map<String, dynamic>>({'courseId': courseId, 'lessonId': lessonId});
    final c = res.data['captions'];
    if (c is! Map) return null;
    return LessonCaptions(
      vtt: (c['vtt'] ?? '').toString(),
      lang: (c['lang'] ?? 'ar').toString(),
      updatedAtMs: (c['updatedAtMs'] is num) ? (c['updatedAtMs'] as num).toInt() : 0,
    );
  }

  /// اشتراك المجموعة (للمالك): state: legacy|trial|active|grace|readonly|suspended.
  Future<Map<String, dynamic>?> getGroupSubscription(String groupId) async {
    try {
      final res = await _fn.httpsCallable('getGroupSubscription').call<Map<String, dynamic>>({'groupId': groupId});
      return res.data;
    } catch (_) {
      return null;
    }
  }

  /// تسعيرة المجموعات: الشرائح والخصومات والتجربة المجانية + هل استُخدمت وعدد المجموعات النشطة.
  Future<Map<String, dynamic>?> getGroupPricing() async {
    try {
      final res = await _fn.httpsCallable('getGroupPricing').call<Map<String, dynamic>>({});
      return res.data;
    } catch (_) {
      return null;
    }
  }
}
