import 'api_functions.dart';

/// بيانات الدخول للجلسة كما يرجّعها السيرفر (getAgoraMeetingToken).
/// كل حاجة عن المدة والإقرار بتيجي من هنا، مش من ساعة الجهاز.
class SessionJoin {
  final Map<String, dynamic> raw;
  final String appId;
  final String channel;
  final String token;
  final int uid;
  final String sessionType;
  final int? sessionDuration;
  final int? sessionEndsAtMs;
  final int? remainingMs;
  final bool fiveMinuteWarning;
  final int? serverNowMs;
  final String consentText;
  final String consentButton;

  const SessionJoin({
    required this.raw,
    required this.appId,
    required this.channel,
    required this.token,
    required this.uid,
    required this.sessionType,
    required this.sessionDuration,
    required this.sessionEndsAtMs,
    required this.remainingMs,
    required this.fiveMinuteWarning,
    required this.serverNowMs,
    required this.consentText,
    required this.consentButton,
  });

  static int? _int(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}');

  static SessionJoin fromMap(Map<String, dynamic> m) {
    final consent = m['consent'] is Map ? Map<String, dynamic>.from(m['consent'] as Map) : const <String, dynamic>{};
    return SessionJoin(
      raw: m,
      appId: (m['appId'] ?? '').toString().trim(),
      channel: (m['channel'] ?? '').toString().trim(),
      token: (m['token'] ?? '').toString().trim(),
      uid: _int(m['uid']) ?? 0,
      sessionType: (m['sessionType'] ?? '').toString(),
      sessionDuration: _int(m['sessionDuration']),
      sessionEndsAtMs: _int(m['sessionEndsAtMs']),
      remainingMs: _int(m['remainingMs']),
      fiveMinuteWarning: m['fiveMinuteWarning'] == true,
      serverNowMs: _int(m['serverNow']),
      consentText: (consent['text'] ?? '').toString(),
      consentButton: (consent['button'] ?? 'أوافق وأبدأ الجلسة').toString(),
    );
  }
}

/// ساعة الجلسة كما يرجّعها getIstifhamSessionClock.
class SessionClock {
  final bool ended;
  final bool warning;
  final int? remainingMs;
  final int? endsAtMs;
  final int? serverNowMs;
  final bool consentRequired;
  final String consentText;
  final String consentButton;
  final Map<String, dynamic> raw;

  const SessionClock({
    required this.ended,
    required this.warning,
    required this.remainingMs,
    required this.endsAtMs,
    required this.serverNowMs,
    required this.consentRequired,
    required this.consentText,
    required this.consentButton,
    required this.raw,
  });

  static int? _int(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}');

  static SessionClock fromMap(Map<String, dynamic> m) => SessionClock(
        ended: m['ended'] == true,
        warning: m['warning'] == true,
        remainingMs: _int(m['remainingMs']),
        endsAtMs: _int(m['endsAtMs']),
        serverNowMs: _int(m['serverNow']),
        consentRequired: m['consentRequired'] == true,
        consentText: (m['consentText'] ?? '').toString(),
        consentButton: (m['consentButton'] ?? 'أوافق وأبدأ الجلسة').toString(),
        raw: m,
      );
}

/// كل نداءات الجلسة على السيرفر: الدخول، الإقرار، وساعة الجلسة.
class IstifhamSessionService {
  IstifhamSessionService._();
  static final IstifhamSessionService instance = IstifhamSessionService._();

  Future<SessionJoin> joinToken(String requestId) async {
    final res = await HttpsCallable('getAgoraMeetingToken').call<Map<String, dynamic>>({'requestId': requestId});
    return SessionJoin.fromMap(Map<String, dynamic>.from(res.data));
  }

  Future<void> agreeConsent(String requestId) async {
    await HttpsCallable('consentIstifhamSession').call<Map<String, dynamic>>({'requestId': requestId, 'agreed': true});
  }

  Future<SessionClock> clock(String requestId) async {
    final res = await HttpsCallable('getIstifhamSessionClock').call<Map<String, dynamic>>({'requestId': requestId});
    return SessionClock.fromMap(Map<String, dynamic>.from(res.data));
  }
}
