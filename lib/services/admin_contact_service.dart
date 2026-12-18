import 'api_functions.dart';

/// خطوة تالية كما يحددها السيرفر (لا نحسبها في التطبيق).
/// action: bind_email | bind_phone | change_email | change_phone
/// step: only | old | new
/// channel: email | whatsapp
/// targetKind: new_email | new_phone | registered_email | registered_phone
class AdminContactStep {
  final String action;
  final String step;
  final String channel;
  final String targetKind;
  final String expiresAt;

  const AdminContactStep({
    this.action = '',
    this.step = '',
    this.channel = '',
    this.targetKind = '',
    this.expiresAt = '',
  });

  bool get isNewValue => targetKind == 'new_email' || targetKind == 'new_phone';
  bool get isEmailTarget => targetKind == 'new_email' || targetKind == 'registered_email';
  bool get wantsWhatsapp => channel == 'whatsapp';
  bool get isEmpty => action.isEmpty;

  static AdminContactStep? fromMap(dynamic raw) {
    if (raw is! Map) return null;
    final m = Map<String, dynamic>.from(raw);
    final action = (m['action'] ?? '').toString().trim();
    if (action.isEmpty) return null;
    return AdminContactStep(
      action: action,
      step: (m['step'] ?? '').toString().trim(),
      channel: (m['channel'] ?? '').toString().trim(),
      targetKind: (m['targetKind'] ?? '').toString().trim(),
      expiresAt: (m['expiresAt'] ?? '').toString().trim(),
    );
  }
}

/// حالة توثيق بيانات حساب الإدارة (getAdminContactState).
class AdminContactState {
  final bool emailBound;
  final String emailBoundValue;
  final bool phoneBound;
  final String phoneBoundValue;
  final String phoneOnFile;
  final AdminContactStep? pending;
  final AdminContactStep? nextStep;

  const AdminContactState({
    this.emailBound = false,
    this.emailBoundValue = '',
    this.phoneBound = false,
    this.phoneBoundValue = '',
    this.phoneOnFile = '',
    this.pending,
    this.nextStep,
  });

  static AdminContactState fromMap(Map<String, dynamic> raw) {
    Map<String, dynamic> m = raw;
    final inner = raw['state'];
    if (inner is Map) m = Map<String, dynamic>.from(inner);
    return AdminContactState(
      emailBound: m['emailBound'] == true,
      emailBoundValue: (m['emailBoundValue'] ?? '').toString().trim(),
      phoneBound: m['phoneBound'] == true,
      phoneBoundValue: (m['phoneBoundValue'] ?? '').toString().trim(),
      phoneOnFile: (m['phoneOnFile'] ?? '').toString().trim(),
      pending: AdminContactStep.fromMap(m['pending']),
      nextStep: AdminContactStep.fromMap(m['nextStep']),
    );
  }
}

/// رد إرسال الرمز (requestAdminContactOtp).
class AdminOtpSent {
  final String channel;
  final String step;
  final String maskedTarget;
  final String nextTargetKind;
  final int codeLength;
  final int expiresInSeconds;
  final int nextSendAllowedInSeconds;

  const AdminOtpSent({
    this.channel = '',
    this.step = '',
    this.maskedTarget = '',
    this.nextTargetKind = '',
    this.codeLength = 6,
    this.expiresInSeconds = 0,
    this.nextSendAllowedInSeconds = 30,
  });

  static AdminOtpSent fromMap(Map<String, dynamic> m) => AdminOtpSent(
        channel: (m['channel'] ?? '').toString(),
        step: (m['step'] ?? '').toString(),
        maskedTarget: (m['target'] ?? '').toString(),
        nextTargetKind: (m['nextTargetKind'] ?? '').toString(),
        codeLength: int.tryParse('${m['codeLength'] ?? 6}') ?? 6,
        expiresInSeconds: int.tryParse('${m['expiresInSeconds'] ?? 0}') ?? 0,
        nextSendAllowedInSeconds: int.tryParse('${m['nextSendAllowedInSeconds'] ?? 30}') ?? 30,
      );
}

/// رد التحقق (verifyAdminContactOtp): انتهى أو فيه خطوة كمان.
class AdminOtpVerify {
  final bool done;
  final String message;
  final AdminContactStep? nextStep;
  final AdminContactState? state;

  const AdminOtpVerify({this.done = false, this.message = '', this.nextStep, this.state});

  static AdminOtpVerify fromMap(Map<String, dynamic> m) {
    final st = m['state'];
    return AdminOtpVerify(
      done: m['done'] == true,
      message: (m['message'] ?? '').toString(),
      nextStep: AdminContactStep.fromMap(m['nextStep']),
      state: st is Map ? AdminContactState.fromMap(Map<String, dynamic>.from(st)) : null,
    );
  }
}

/// دوال توثيق بيانات حساب الإدارة على السيرفر. كلها على حساب المُتصِل نفسه (لا uid).
class AdminContactService {
  static HttpsCallable _fn(String name) =>
      FirebaseFunctions.instanceFor(region: 'us-central1').httpsCallable(name);

  static Map<String, dynamic> _data(dynamic d) => d is Map ? Map<String, dynamic>.from(d) : const <String, dynamic>{};

  Future<AdminContactState> state() async {
    final r = await _fn('getAdminContactState').call<Map<String, dynamic>>(<String, dynamic>{});
    return AdminContactState.fromMap(_data(r.data));
  }

  Future<AdminOtpSent> requestOtp({required String action, String? target}) async {
    final r = await _fn('requestAdminContactOtp').call<Map<String, dynamic>>(<String, dynamic>{
      'action': action,
      if (target != null && target.trim().isNotEmpty) 'target': target.trim(),
    });
    return AdminOtpSent.fromMap(_data(r.data));
  }

  Future<AdminOtpVerify> verifyOtp({required String action, required String code, String? target}) async {
    final r = await _fn('verifyAdminContactOtp').call<Map<String, dynamic>>(<String, dynamic>{
      'action': action,
      'code': code.trim(),
      if (target != null && target.trim().isNotEmpty) 'target': target.trim(),
    });
    return AdminOtpVerify.fromMap(_data(r.data));
  }
}

/// تفاصيل خطأ السيرفر المهمة للشاشة.
String? otpErrorCause(FirebaseFunctionsException e) {
  final d = e.details;
  if (d is Map) {
    final c = (d['cause'] ?? '').toString().trim();
    if (c.isNotEmpty) return c;
  }
  return null;
}

int? otpRetryAfterSeconds(FirebaseFunctionsException e) {
  final d = e.details;
  if (d is Map) {
    final v = d['retryAfterSeconds'];
    final n = v is num ? v.toInt() : int.tryParse('${v ?? ''}');
    if (n != null) return n;
  }
  return null;
}
