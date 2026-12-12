import 'api_functions.dart';

/// عروض المفهم: التقديم والتعديل من خلال دالة السيرفر `submitOffer`،
/// وقراءة كل العروض من `listMyOffers`. مفيش كتابة مباشرة على Firestore.
class OffersService {
  OffersService._();
  static final OffersService instance = OffersService._();

  Future<Map<String, dynamic>> _call(String name, [Map<String, dynamic> data = const {}]) async {
    final r = await FirebaseFunctions.instanceFor(region: 'us-central1').httpsCallable(name).call<Map<String, dynamic>>(data);
    return Map<String, dynamic>.from(r.data);
  }

  /// تقديم عرض أو تحديث عرض موجود لنفس المفهم (السيرفر بيعمل upsert بمفتاح requestId + mufhemId).
  Future<SubmitOfferResult> submit({
    required String requestId,
    required num amount,
    required String readyAt,
    required String sessionType,
    required int sessionDuration,
    String? details,
  }) async {
    // sessionFloor مش بتتبعت: السيرفر هو اللي بيحسبها.
    final d = await _call('submitOffer', {
      'requestId': requestId,
      'amount': amount,
      'sessionType': sessionType,
      'sessionDuration': sessionDuration,
      'readyAt': readyAt,
      'source': 'app',
      if (details != null && details.trim().isNotEmpty) 'details': details.trim(),
    });
    return SubmitOfferResult(
      offerId: (d['offerId'] ?? '').toString(),
      updated: d['updated'] == true,
      offersCount: (d['offersCount'] is num) ? (d['offersCount'] as num).toInt() : 0,
    );
  }

  /// كل عروض المفهم في كل الاستفهامات، مرتّبة تنازليًا من السيرفر.
  Future<List<MyOffer>> listMine() async {
    final d = await _call('listMyOffers');
    final raw = d['offers'];
    if (raw is! List) return const [];
    return raw.whereType<Map>().map((e) => MyOffer.fromMap(Map<String, dynamic>.from(e))).toList();
  }
}

class SubmitOfferResult {
  final String offerId;
  final bool updated;
  final int offersCount;
  const SubmitOfferResult({required this.offerId, required this.updated, required this.offersCount});
}

class MyOffer {
  final String offerId;
  final String requestId;
  final String requestTitle;
  final double amount;
  final String status;
  final String readyAt;
  final String createdAt;
  final String details;
  final String requestStatus;
  const MyOffer({
    required this.offerId,
    required this.requestId,
    required this.requestTitle,
    required this.amount,
    required this.status,
    required this.readyAt,
    required this.createdAt,
    required this.details,
    required this.requestStatus,
  });

  factory MyOffer.fromMap(Map<String, dynamic> m) {
    double amount = 0;
    final a = m['amount'];
    if (a is num) {
      amount = a.toDouble();
    } else {
      amount = double.tryParse('${a ?? ''}') ?? 0;
    }
    return MyOffer(
      offerId: (m['offerId'] ?? '').toString(),
      requestId: (m['requestId'] ?? '').toString(),
      requestTitle: (m['requestTitle'] ?? '').toString(),
      amount: amount,
      status: (m['status'] ?? '').toString(),
      readyAt: (m['readyAt'] ?? '').toString(),
      createdAt: (m['createdAt'] ?? '').toString(),
      details: (m['details'] ?? '').toString(),
      requestStatus: (m['requestStatus'] ?? '').toString(),
    );
  }
}
