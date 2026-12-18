import 'api_functions.dart';

/// جدول أسعار الجلسات من السيرفر (getSessionPricing).
/// التطبيق بيعرض الأرقام زي ما جت، ومبيحسبش أرضية ولا سعر بنفسه.
class SessionTypeOption {
  final String id;
  final String label;
  const SessionTypeOption({required this.id, required this.label});
}

class SessionDurationOption {
  final int minutes;
  final String label;
  const SessionDurationOption({required this.minutes, required this.label});
}

class SessionPricing {
  final String version;
  final String currencyInSentence;
  final String currencyInTable;
  final List<SessionTypeOption> types;
  final List<SessionDurationOption> durations;
  /// floors[typeId][minutes] = أقل سعر مسموح
  final Map<String, Map<String, int>> floors;
  final Map<String, String> texts;
  final Map<String, dynamic> consent;

  const SessionPricing({
    required this.version,
    required this.currencyInSentence,
    required this.currencyInTable,
    required this.types,
    required this.durations,
    required this.floors,
    required this.texts,
    required this.consent,
  });

  int? floorFor(String typeId, int minutes) {
    final row = floors[typeId];
    if (row == null) return null;
    final v = row['$minutes'];
    return v;
  }

  String text(String key, {String fallback = ''}) => texts[key] ?? fallback;

  /// النص الجاهز من السيرفر مع تعويض {price} بأرضية الاختيار.
  String lineWithPrice(String key, int floor) => text(key).replaceAll('{price}', '$floor');

  String get typeTitle => text('typeTitle', fallback: 'نوع الجلسة');
  String get durationTitle => text('durationTitle', fallback: 'مدة الجلسة');
  String get chatLine => text('chatLine');
  String get twoPeopleLine => text('twoPeopleLine');
  String get chooseBoth => text('chooseBoth');
  String get durationTooLong => text('durationTooLong');

  /// نص إقرار التسجيل حسب نوع الجلسة (consent.byType[type] وإلا consent.text).
  String consentTextFor(String typeId) {
    final byType = consent['byType'];
    if (byType is Map && byType[typeId] is String) return byType[typeId] as String;
    return (consent['text'] ?? '').toString();
  }

  String get consentButton => (consent['button'] ?? 'أوافق وأبدأ الجلسة').toString();

  static SessionPricing fromMap(Map<String, dynamic> m) {
    final types = <SessionTypeOption>[];
    for (final t in (m['types'] as List? ?? const [])) {
      if (t is Map) types.add(SessionTypeOption(id: (t['id'] ?? '').toString(), label: (t['label'] ?? '').toString()));
    }
    final durations = <SessionDurationOption>[];
    for (final d in (m['durations'] as List? ?? const [])) {
      if (d is Map) durations.add(SessionDurationOption(minutes: (d['minutes'] is num) ? (d['minutes'] as num).toInt() : 0, label: (d['label'] ?? '').toString()));
    }
    final floors = <String, Map<String, int>>{};
    final rawFloors = m['floors'];
    if (rawFloors is Map) {
      rawFloors.forEach((k, v) {
        if (v is Map) {
          floors['$k'] = v.map((mk, mv) => MapEntry('$mk', mv is num ? mv.toInt() : int.tryParse('$mv') ?? 0));
        }
      });
    }
    final texts = <String, String>{};
    final rawTexts = m['texts'];
    if (rawTexts is Map) rawTexts.forEach((k, v) => texts['$k'] = '$v');
    return SessionPricing(
      version: (m['version'] ?? '').toString(),
      currencyInSentence: (m['currencyInSentence'] ?? 'جنيها').toString(),
      currencyInTable: (m['currencyInTable'] ?? 'ج.م').toString(),
      types: types,
      durations: durations,
      floors: floors,
      texts: texts,
      consent: Map<String, dynamic>.from(m['consent'] is Map ? m['consent'] as Map : const {}),
    );
  }
}

/// شريحة سعة محتوى الكورس من getCoursePricing.
class CourseTier {
  final String id;
  final int gb;
  final String label;
  final int floor;
  final int friendsFloor;
  final String floorLine;
  final String friendsLine;
  const CourseTier({
    required this.id,
    required this.gb,
    required this.label,
    required this.floor,
    required this.friendsFloor,
    required this.floorLine,
    required this.friendsLine,
  });
}

class CoursePricing {
  final String version;
  final List<CourseTier> tiers;
  final Map<String, String> texts;
  final String commissionLine;

  const CoursePricing({required this.version, required this.tiers, required this.texts, required this.commissionLine});

  String text(String key, {String fallback = ''}) => texts[key] ?? fallback;
  String get sectionTitle => text('sectionTitle', fallback: 'سعة محتوى الكورس بالكامل');
  String get tierRequired => text('tierRequired', fallback: 'اختر سعة محتوى الكورس أولا.');
  String get belowFloorText => text('belowFloor');

  CourseTier? tierById(String id) {
    for (final t in tiers) {
      if (t.id == id) return t;
    }
    return null;
  }

  static CoursePricing fromMap(Map<String, dynamic> m) {
    final tiers = <CourseTier>[];
    for (final t in (m['tiers'] as List? ?? const [])) {
      if (t is Map) {
        tiers.add(CourseTier(
          id: (t['id'] ?? '').toString(),
          gb: (t['gb'] is num) ? (t['gb'] as num).toInt() : 0,
          label: (t['label'] ?? '').toString(),
          floor: (t['floor'] is num) ? (t['floor'] as num).toInt() : 0,
          friendsFloor: (t['friendsFloor'] is num) ? (t['friendsFloor'] as num).toInt() : 0,
          floorLine: (t['floorLine'] ?? '').toString(),
          friendsLine: (t['friendsLine'] ?? '').toString(),
        ));
      }
    }
    final texts = <String, String>{};
    final rawTexts = m['texts'];
    if (rawTexts is Map) rawTexts.forEach((k, v) => texts['$k'] = '$v');
    return CoursePricing(
      version: (m['version'] ?? '').toString(),
      tiers: tiers,
      texts: texts,
      commissionLine: texts['commissionLine'] ?? '',
    );
  }
}

/// تحميل جداول الأسعار من السيرفر مع كاش قصير (10 دقايق) — نفس النداء لكل شاشة.
class PricingService {
  PricingService._();
  static final PricingService instance = PricingService._();

  static const Duration _ttl = Duration(minutes: 10);
  SessionPricing? _session;
  DateTime? _sessionAt;
  CoursePricing? _course;
  DateTime? _courseAt;

  Future<SessionPricing> sessionPricing({bool force = false}) async {
    final cached = _session;
    if (!force && cached != null && _sessionAt != null && DateTime.now().difference(_sessionAt!) < _ttl) return cached;
    final res = await HttpsCallable('getSessionPricing').call<Map<String, dynamic>>({});
    final data = SessionPricing.fromMap(Map<String, dynamic>.from(res.data));
    _session = data;
    _sessionAt = DateTime.now();
    return data;
  }

  Future<CoursePricing> coursePricing({bool force = false}) async {
    final cached = _course;
    if (!force && cached != null && _courseAt != null && DateTime.now().difference(_courseAt!) < _ttl) return cached;
    final res = await HttpsCallable('getCoursePricing').call<Map<String, dynamic>>({});
    final data = CoursePricing.fromMap(Map<String, dynamic>.from(res.data));
    _course = data;
    _courseAt = DateTime.now();
    return data;
  }
}
