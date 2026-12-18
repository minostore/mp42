import 'api_functions.dart';

/// رصيد الجلسات المباشرة كما يرجّعه السيرفر (getLiveSessionCredit).
/// كل الأرقام والنصوص بتتعرض زي ما جت؛ مفيش أي حساب في التطبيق.
class LiveSessionCredit {
  final int available;
  final int reserved;
  final int review;
  final int? total;
  final int? used;
  final String? monthLabel;
  final List<Map<String, dynamic>> movements;
  final Map<String, dynamic> prices;
  final Map<String, String> texts;
  final List<Map<String, dynamic>> bookings;
  final Map<String, dynamic> raw;

  const LiveSessionCredit({
    required this.available,
    required this.reserved,
    required this.review,
    required this.total,
    required this.used,
    required this.monthLabel,
    required this.movements,
    required this.prices,
    required this.texts,
    required this.bookings,
    required this.raw,
  });

  static int _i(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;
  static int? _in(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}');

  String text(String key, {String fallback = ''}) => texts[key] ?? fallback;

  static LiveSessionCredit fromMap(Map<String, dynamic> m) {
    final credit = m['credit'] is Map ? Map<String, dynamic>.from(m['credit'] as Map) : const <String, dynamic>{};
    final texts = <String, String>{};
    final rawTexts = m['texts'];
    if (rawTexts is Map) rawTexts.forEach((k, v) => texts['$k'] = '$v');
    final movements = <Map<String, dynamic>>[];
    for (final x in (m['movements'] as List? ?? m['history'] as List? ?? const [])) {
      if (x is Map) movements.add(Map<String, dynamic>.from(x));
    }
    final bookings = <Map<String, dynamic>>[];
    for (final x in (m['bookings'] as List? ?? const [])) {
      if (x is Map) bookings.add(Map<String, dynamic>.from(x));
    }
    return LiveSessionCredit(
      available: _i(credit['available'] ?? m['available']),
      reserved: _i(credit['reserved'] ?? m['reserved']),
      review: _i(credit['review'] ?? m['review']),
      total: _in(credit['total'] ?? m['total']),
      used: _in(credit['used'] ?? m['used']),
      monthLabel: (credit['month'] ?? m['month'] ?? '').toString(),
      movements: movements,
      prices: m['prices'] is Map ? Map<String, dynamic>.from(m['prices'] as Map) : const <String, dynamic>{},
      texts: texts,
      bookings: bookings,
      raw: m,
    );
  }
}

/// نتيجة الحجز: إما تكلفة ونص ما قبل البدء، أو رفض برسالة ورمز.
class LiveSessionBookingResult {
  final bool ok;
  final int? cost;
  final String beforeStartText;
  final String? code;
  final int? remainingMinutes;
  final String message;
  final Map<String, dynamic> raw;

  const LiveSessionBookingResult({
    required this.ok,
    required this.cost,
    required this.beforeStartText,
    required this.code,
    required this.remainingMinutes,
    required this.message,
    required this.raw,
  });
}

/// نتيجة الإنهاء: مبلغ الاسترداد والنص الجاهز. مفيش تراجع بعد الإنهاء:
/// `already = true` معناها إن الجلسة كانت اتسوّت قبل كده والسيرفر رجّع نفس التسوية.
class LiveSessionEndResult {
  final int? refund;
  final String earlyEndText;
  final bool already;
  final String reason;
  final Map<String, dynamic> raw;

  const LiveSessionEndResult({
    required this.refund,
    required this.earlyEndText,
    required this.already,
    required this.reason,
    required this.raw,
  });
}

/// كل نداءات الجلسات المباشرة على السيرفر.
class LiveSessionService {
  LiveSessionService._();
  static final LiveSessionService instance = LiveSessionService._();

  static int? _int(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}');

  /// رصيد المجموعة: السيرفر بيقرا groupId من الطلب، فممنوع نبعته فاضي.
  Future<LiveSessionCredit> credit({required String groupId}) async {
    if (groupId.trim().isEmpty) {
      throw ArgumentError('getLiveSessionCredit محتاج groupId');
    }
    final res = await HttpsCallable('getLiveSessionCredit').call<Map<String, dynamic>>({'groupId': groupId});
    return LiveSessionCredit.fromMap(Map<String, dynamic>.from(res.data));
  }

  /// الحجز: النوع (audio/video) والتسجيل والساعات. عدد الحاضرين السيرفر بيقراه من المجموعة.
  Future<LiveSessionBookingResult> book({
    required String groupId,
    required String type,
    required bool recording,
    required int hours,
  }) async {
    if (groupId.trim().isEmpty) {
      throw ArgumentError('bookLiveSession محتاج groupId');
    }
    try {
      final res = await HttpsCallable('bookLiveSession').call<Map<String, dynamic>>({
        'groupId': groupId,
        'type': type,
        'recording': recording,
        'hours': hours,
      });
      final d = Map<String, dynamic>.from(res.data);
      return LiveSessionBookingResult(
        ok: d['ok'] != false,
        cost: _int(d['cost']),
        beforeStartText: (d['beforeStartText'] ?? '').toString(),
        code: (d['code'] ?? '').toString().isEmpty ? null : d['code'].toString(),
        remainingMinutes: _int(d['remainingMinutes']),
        message: (d['message'] ?? '').toString(),
        raw: d,
      );
    } on FirebaseFunctionsException catch (e) {
      final det = e.details is Map ? Map<String, dynamic>.from(e.details as Map) : const <String, dynamic>{};
      return LiveSessionBookingResult(
        ok: false,
        cost: null,
        beforeStartText: '',
        code: (det['code'] ?? '').toString().isEmpty ? null : det['code'].toString(),
        remainingMinutes: _int(det['remainingMinutes']),
        message: (e.message ?? '').trim(),
        raw: det,
      );
    }
  }

  Future<LiveSessionEndResult> end({
    required String bookingId,
    required int attendeesActual,
    required bool endedEarly,
    required bool fullDuration,
  }) async {
    if (bookingId.trim().isEmpty) {
      throw ArgumentError('endLiveSession محتاج bookingId');
    }
    final res = await HttpsCallable('endLiveSession').call<Map<String, dynamic>>({
      'bookingId': bookingId,
      'attendeesActual': attendeesActual,
      'endedEarly': endedEarly,
      'fullDuration': fullDuration,
    });
    final d = Map<String, dynamic>.from(res.data);
    return LiveSessionEndResult(
      refund: _int(d['refund']),
      earlyEndText: (d['earlyEndText'] ?? '').toString(),
      already: d['already'] == true,
      reason: (d['reason'] ?? d['text'] ?? '').toString(),
      raw: d,
    );
  }

  /// تحويل الحجز لـ«قيد المراجعة» عند تأخر الدفع.
  Future<String> markInReview(String bookingId) async {
    if (bookingId.trim().isEmpty) {
      throw ArgumentError('markLiveSessionInReview محتاج bookingId');
    }
    final res = await HttpsCallable('markLiveSessionInReview').call<Map<String, dynamic>>({'bookingId': bookingId});
    final d = Map<String, dynamic>.from(res.data);
    return (d['text'] ?? d['message'] ?? '').toString();
  }
}
