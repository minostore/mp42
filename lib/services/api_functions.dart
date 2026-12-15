import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

import 'admin_view_mode.dart';

/// بديل متوافق مع cloud_functions: بدل استدعاء Firebase Cloud Functions (تحتاج خطة Blaze)
/// نستدعي مسار المنصة على Vercel: POST {API_BASE_URL}/api/fn/<name> مع Firebase ID token.
/// لتغيير الدومين وقت البناء:  --dart-define=API_BASE_URL=https://your-domain.vercel.app
class FirebaseFunctionsException implements Exception {
  final String code;
  final String? message;
  /// السبب الأرجح والمطلوب للحل (يرسلها السيرفر أو تُحسب هنا للأخطاء الشبكية)
  final String? cause;
  final String? fix;
  final String? technical;
  final String? link;
  final String? functionName;
  /// تفاصيل إضافية من الخادم (مثل details.code = identity-required)
  final dynamic details;
  FirebaseFunctionsException({required this.code, this.message, this.cause, this.fix, this.technical, this.link, this.functionName, this.details});

  @override
  String toString() => message ?? code;
}

/// بوابة التحقق: السيرفر بيرفض الخدمات الخاصة بالحساب لما رقم الهاتف أو الهوية مش موثقين.
/// بيرجّع 'phone' أو 'identity' أو null لو الخطأ مش من البوابة.
/// الاعتماد الأول على details.code لو السيرفر رجّعه، وإلا على رسالة السيرفر العربية.
String? verificationGateKind(FirebaseFunctionsException e) {
  final d = e.details;
  if (d is Map) {
    final c = (d['code'] ?? d['reason'] ?? d['gate'] ?? '').toString().toLowerCase();
    if (const {'phone-required', 'phone-not-verified', 'phone-verification-required', 'phone-unverified'}.contains(c)) return 'phone';
    if (const {'identity-required', 'identity-pending', 'identity-rejected', 'verification-required'}.contains(c)) return 'identity';
  }
  if (e.code != 'failed-precondition' && e.code != 'permission-denied') return null;
  final m = (e.message ?? '').trim();
  if (m.isEmpty) return null;
  final aboutPhone = m.contains('رقم') && !m.contains('هوية');
  final aboutIdentity = m.contains('هوية') || m.contains('توثيق الهوية');
  if (aboutPhone) return 'phone';
  if (aboutIdentity) return 'identity';
  return null;
}

class HttpsCallableResult<T> {
  final T data;
  HttpsCallableResult(this.data);
}

class HttpsCallable {
  final String name;
  HttpsCallable(this.name);

  /// يُضبط من ErrorCenter.install(): أي خطأ تقني (له سبب/حل) يظهر فورًا للمستخدم.
  static void Function(FirebaseFunctionsException e)? onTechnicalError;

  /// يُضبط من VerificationGate.install(): أي خدمة اتوقفت بسبب توثيق ناقص توجّه المستخدم للتوثيق.
  static void Function(FirebaseFunctionsException e)? onVerificationRequired;

  // الدومين النهائي المعتمد للمنصة؛ لا نستخدم رابط Preview حتى لو وُجد dart-define قديم.
  static String get baseUrl => 'https://www.fahemt.online';

  // نسمح فقط بدوميني الإنتاج المعروفين. حسب إعداد Vercel الحالي، fahemt.online يحوّل 308 إلى www.fahemt.online؛ لذلك نستخدم www مباشرة لتفادي التحويل.
  static String? _remoteBase;

  static Future<String> _resolveBase({bool force = false}) async {
    if (force || _remoteBase == null) {
      try {
        final snap = await FirebaseFirestore.instance.collection('settings').doc('app').get().timeout(const Duration(seconds: 5));
        final raw = (snap.data()?['apiBaseUrl'] ?? '').toString().trim();
        final candidate = Uri.tryParse(raw);
        final allowedHosts = <String>{'fahemt.online', 'www.fahemt.online'};
        if (candidate != null && candidate.scheme == 'https' &&
            allowedHosts.contains(candidate.host.toLowerCase()) &&
            (candidate.path.isEmpty || candidate.path == '/')) {
          _remoteBase = candidate.replace(path: '', query: null, fragment: null).toString().replaceFirst(RegExp(r'/+$'), '');
        }
      } catch (_) {}
    }
    return _remoteBase ?? baseUrl;
  }

  Future<http.Response> _post(String base, String? token, dynamic parameters) {
    return http
        .post(
          Uri.parse('$base/api/fn/${Uri.encodeComponent(name)}'),
          headers: {
            'Content-Type': 'application/json',
            if (token != null) 'Authorization': 'Bearer $token',
          },
          body: jsonEncode({'data': parameters ?? <String, dynamic>{}}),
        )
        .timeout(const Duration(seconds: 60));
  }

  /// جلسة الدخول بترجع من التخزين بعد فتح التطبيق بشوية، والنداءات اللي بتشتغل بدري
  /// كانت بتطلع من غير توكن وترجع 401. بننتظر الجلسة لحد المدة دي قبل أي نداء.
  static const Duration authWait = Duration(seconds: 4);

  /// توكن المستخدم بعد انتظار الجلسة؛ null لو مفيش حساب مسجل دخول.
  Future<String?> _waitForToken() async {
    var user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      try {
        user = await FirebaseAuth.instance.authStateChanges().firstWhere((u) => u != null).timeout(authWait);
      } on TimeoutException {
        user = null;
      } catch (_) {
        user = null;
      }
    }
    if (user == null) return null;
    try {
      return await user.getIdToken();
    } catch (_) {
      return null;
    }
  }

  Future<HttpsCallableResult<T>> call<T>([dynamic parameters]) async {
    // وضع رؤية حساب الإدارة: التصفح فقط. أي دالة تنفيذية تترفض هنا قبل ما تتبعت للسيرفر.
    if (!AdminViewModeService.instance.allowsCallable(name)) {
      throw FirebaseFunctionsException(
        code: 'failed-precondition',
        message: AdminViewModeService.blockedMessage,
        cause: 'أنت في وضع رؤية «${AdminViewModeService.instance.label}»، والتنفيذ متوقف فيه.',
        fix: 'ارجع للوحة التحكم من شريط وضع الرؤية في أعلى الشاشة، ثم نفّذ العملية من هناك.',
        technical: 'admin-view-mode blocked POST /api/fn/$name',
        functionName: name,
        details: const {'code': 'admin-view-mode'},
      );
    }
    final token = await _waitForToken();
    http.Response response;
    try {
      final base = await _resolveBase();
      try {
        response = await _post(base, token, parameters);
        // اتبع 308 يدويًا مع الحفاظ على POST والـ body؛ بعض الدومينات تحول apex إلى www.
        // لا نرسل Firebase ID token إلا إلى دومين المنصة المعروف عبر HTTPS.
        if (response.statusCode == 308 || response.statusCode == 307) {
          final location = response.headers['location'];
          if (location != null && location.trim().isNotEmpty) {
            final parsedLocation = Uri.tryParse(location.trim());
            final redirected = parsedLocation == null ? null : Uri.parse(base).resolveUri(parsedLocation);
            final allowedHosts = <String>{
              Uri.parse(base).host,
              'fahemt.online',
              'www.fahemt.online',
            };
            if (redirected != null && redirected.scheme == 'https' && allowedHosts.contains(redirected.host)) {
              response = await http.post(redirected, headers: {
                'Content-Type': 'application/json',
                if (token != null) 'Authorization': 'Bearer $token',
              }, body: jsonEncode({'data': parameters ?? <String, dynamic>{}})).timeout(const Duration(seconds: 60));
            }
          }
        }
        // دومين قديم/متوقف: لا يرجع JSON صالح من الدوال → نحدّث الدومين من Firestore ونعيد مرة واحدة
        if (response.statusCode == 404 || response.statusCode >= 502) {
          final fresh = await _resolveBase(force: true);
          if (fresh != base) response = await _post(fresh, token, parameters);
        }
      } on TimeoutException {
        rethrow;
      } catch (_) {
        final fresh = await _resolveBase(force: true);
        if (fresh == base) rethrow;
        response = await _post(fresh, token, parameters);
      }
    } on TimeoutException {
      final e = FirebaseFunctionsException(
        code: 'deadline-exceeded',
        message: 'انتهت مهلة الاتصال بالخادم',
        cause: 'السيرفر لم يرد خلال 60 ثانية (إنترنت ضعيف، أو عملية ثقيلة تجاوزت حد Vercel).',
        fix: 'تأكد من الإنترنت وأعد المحاولة. لو تكرر افتح Vercel ← Logs لمسار /api/fn/$name.',
        technical: 'TimeoutException POST /api/fn/$name',
        functionName: name,
      );
      onTechnicalError?.call(e);
      throw e;
    } catch (err) {
      final base = _remoteBase ?? HttpsCallable.baseUrl;
      final e = FirebaseFunctionsException(
        code: 'unavailable',
        message: 'تعذر الاتصال بالخادم',
        cause: 'الجهاز لا يصل إلى $base (لا يوجد إنترنت، أو الدومين متوقف/تغيّر).',
        fix: 'تأكد من الإنترنت وافتح $base في المتصفح للتأكد أنه يعمل. لو الدومين تغيّر: حدّث settings/app ← apiBaseUrl في Firestore (أو ابنِ التطبيق بـ --dart-define=API_BASE_URL).',
        technical: 'POST $base/api/fn/$name failed: $err',
        functionName: name,
      );
      onTechnicalError?.call(e);
      throw e;
    }

    Map<String, dynamic> body = <String, dynamic>{};
    bool parsed = false;
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map<String, dynamic>) {
        body = decoded;
        parsed = true;
      }
    } catch (_) {}

    final error = body['error'];
    if (response.statusCode != 200 || error != null) {
      final map = error is Map ? error : const {};
      String code = (map['code'] ?? 'internal').toString();
      // رسالة السيرفر بتوصل زي ما هي؛ لو مش موجودة بنقول كده مع رمز الخطأ بدل كلمة إنجليزية عامة.
      String message = (map['message'] ?? '').toString().trim();
      if (message.isEmpty) message = 'السيرفر رجّع خطأ بدون رسالة (الرمز: $code)';
      String? cause = (map['cause'] ?? '').toString().isEmpty ? null : map['cause'].toString();
      String? fix = (map['fix'] ?? '').toString().isEmpty ? null : map['fix'].toString();
      if (!parsed) {
        // السيرفر رد بصفحة غير JSON: نشرح الحالة حسب رمز HTTP
        final s = response.statusCode;
        final base = _remoteBase ?? HttpsCallable.baseUrl;
        message = 'السيرفر رد بخطأ $s';
        if (s == 401 || s == 403) {
          cause = 'Vercel يحمي الموقع (Deployment Protection) أو الطلب مرفوض قبل أن يصل للدالة.';
          fix = 'Vercel ← Settings ← Deployment Protection ← أوقفها للإنتاج (Production)، ثم أعد المحاولة.';
        } else if (s == 404) {
          cause = 'المسار /api/fn/$name غير منشور على $base (نسخة المنصة قديمة أو الدومين خطأ).';
          fix = 'ارفع آخر نسخة من fahmni-platform إلى Vercel وتأكد أن النشر نجح، وأن الدومين في التطبيق صحيح.';
        } else if (s == 504 || s == 408) {
          cause = 'العملية تجاوزت حد الوقت في Vercel (60 ثانية في الخطة المجانية).';
          fix = 'أعد المحاولة، ولو تكرر افتح Vercel ← Logs لمعرفة الخطوة البطيئة.';
        } else if (s == 308) {
          cause = 'Vercel أعاد توجيه طلب POST بدل تشغيل الدالة؛ الدومين fahemt.online مضبوط على تحويل 308 إلى www.fahemt.online.';
          fix = 'التطبيق المحدّث يستخدم https://www.fahemt.online مباشرة. تأكد أن settings/app.apiBaseUrl = https://www.fahemt.online، ثم أعد بناء التطبيق وتثبيت النسخة الجديدة.';
        } else {
          cause = 'الدالة انهارت قبل أن ترد، أو آخر نشر فشل.';
          fix = 'Vercel ← Deployments (تأكد أن آخر نسخة Ready) ثم Logs لمسار /api/fn/$name.';
        }
      }
      final ex = FirebaseFunctionsException(
        code: code,
        message: message,
        cause: cause,
        fix: fix,
        technical: (map['technical'] ?? 'HTTP ${response.statusCode} /api/fn/$name').toString(),
        link: map['link']?.toString(),
        functionName: name,
        details: map['details'],
      );
      // الأخطاء التقنية (لها سبب/حل) تظهر فورًا؛ أخطاء المنطق العادية يعرضها المستدعي
      // «unauthenticated» بدون مستخدم مسجّل (مثل لحظة تسجيل الخروج) ليس عطلًا: لا نعرضه
      final loggedOutNoise = code == 'unauthenticated' && FirebaseAuth.instance.currentUser == null;
      if (!loggedOutNoise && (cause != null || fix != null)) onTechnicalError?.call(ex);
      // بوابة التحقق قبل أي معالجة تانية: العملية بتتوقف والمستخدم بيتوجّه للتوثيق.
      if (!loggedOutNoise && verificationGateKind(ex) != null) onVerificationRequired?.call(ex);
      throw ex;
    }

    Object? raw = body['data'];
    if (raw == null && null is! T) raw = <String, dynamic>{};
    return HttpsCallableResult<T>(raw as T);
  }
}

class FirebaseFunctions {
  FirebaseFunctions._();
  static final FirebaseFunctions instance = FirebaseFunctions._();
  static FirebaseFunctions instanceFor({String? region, dynamic app}) => instance;
  HttpsCallable httpsCallable(String name) => HttpsCallable(name);
}
