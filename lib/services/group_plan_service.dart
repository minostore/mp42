import 'api_functions.dart';

/// حساب تحويل بنكي/محفظة بيظهر للمستخدم في طلب الدفع (من السيرفر زي ما هو).
class PaymentAccount {
  final String label;
  final String number;
  const PaymentAccount({this.label = '', this.number = ''});
}

/// طلب دفع اشتراك مجموعة على بوابة المنصة (تحويل + إيصال)، كما يرجّعه
/// `createGroupSubscriptionOrder`: {ok, paymentId, orderNumber, amount, pending,
/// status, needsReceipt, accounts:[{label, number}], paymentMethodName}.
class GroupPlanOrder {
  final bool ok;
  final String paymentId;
  final String orderNumber;
  final num? amount;
  final bool pending;
  final String status;
  final bool needsReceipt;
  final String paymentMethodName;
  final List<PaymentAccount> accounts;
  final Map<String, dynamic> raw;
  const GroupPlanOrder({
    this.ok = false,
    this.paymentId = '',
    this.orderNumber = '',
    this.amount,
    this.pending = false,
    this.status = '',
    this.needsReceipt = false,
    this.paymentMethodName = '',
    this.accounts = const <PaymentAccount>[],
    this.raw = const <String, dynamic>{},
  });
}

/// نتيجة `checkPaymentStatus`: {ok, status, needsReceipt, receiptIssue, rejectReason, rejectNote}.
class GroupPaymentStatus {
  final bool ok;
  final String status;
  final bool needsReceipt;
  final String receiptIssue;
  final String rejectReason;
  final String rejectNote;
  final Map<String, dynamic> raw;
  const GroupPaymentStatus({
    this.ok = false,
    this.status = '',
    this.needsReceipt = false,
    this.receiptIssue = '',
    this.rejectReason = '',
    this.rejectNote = '',
    this.raw = const <String, dynamic>{},
  });

  bool get activated {
    final s = status.trim().toLowerCase();
    return ok && (s == 'active' || s == 'paid' || s == 'completed' || s == 'confirmed' || s == 'success');
  }

  bool get rejected => status.trim().toLowerCase() == 'rejected' || rejectReason.isNotEmpty;
}

/// نتيجة تحصيل اشتراك المجموعة من المحفظة: كل الأرقام من رد السيرفر زي ما هي.
class GroupPlanCharge {
  final double? price;
  final double? basePrice;
  final double? addonAmount;
  final String periodEnd;
  final String planId;
  final Map<String, dynamic> raw;
  const GroupPlanCharge({
    this.price,
    this.basePrice,
    this.addonAmount,
    this.periodEnd = '',
    this.planId = '',
    this.raw = const <String, dynamic>{},
  });
}

/// اشتراك المجموعة: الحالة الحالية، جدول الشرائح، الدفع بالتحويل عبر بوابة المنصة،
/// والتجديد أو التغيير من المحفظة.
///
/// مفيش أي رابط بوابة ولا WebView: السيرفر بيرجّع حساب التحويل ورقم الطلب،
/// والمستخدم بيحوّل، والتطبيق بيسأل `checkPaymentStatus` لحد ما السيرفر يفعّل.
/// مفيش أي تفعيل ولا رقم محسوب في التطبيق.
class GroupPlanService {
  GroupPlanService._();
  static final GroupPlanService instance = GroupPlanService._();

  FirebaseFunctions get _fn => FirebaseFunctions.instanceFor(region: 'us-central1');

  /// الحالة الحالية للمجموعة. بيرمي خطأ السيرفر بنصه بدل ما يبلعه.
  Future<Map<String, dynamic>> subscription(String groupId) async {
    if (groupId.trim().isEmpty) throw ArgumentError('getGroupSubscription محتاج groupId');
    final res = await _fn.httpsCallable('getGroupSubscription').call<Map<String, dynamic>>({'groupId': groupId});
    return Map<String, dynamic>.from(res.data);
  }

  /// جدول الشرائح والخصومات من السيرفر. بيرجع null لو النداء فشل.
  Future<Map<String, dynamic>?> pricing() async {
    try {
      final res = await _fn.httpsCallable('getGroupPricing').call<Map<String, dynamic>>({});
      return Map<String, dynamic>.from(res.data);
    } catch (_) {
      return null;
    }
  }

  /// إنشاء طلب دفع على بوابة المنصة لاشتراك المجموعة (اشتراك جديد أو تجديد أو
  /// تغيير شريحة). `paymentMethod` هو معرّف مستند paymentMethods زي ما هو،
  /// و`phone` رقم الحساب/الهاتف اللي هيتم التحويل منه. السيرفر بيرفض 'balance'
  /// (المحفظة لها زرها ونداء subscribeGroup/upgradeGroupPlan).
  Future<GroupPlanOrder> createOrder({
    required String groupId,
    required String planId,
    required String paymentMethod,
    required String phone,
  }) async {
    if (groupId.trim().isEmpty || planId.trim().isEmpty) {
      throw ArgumentError('createGroupSubscriptionOrder محتاج groupId و planId');
    }
    if (paymentMethod.trim().isEmpty) {
      throw ArgumentError('createGroupSubscriptionOrder محتاج paymentMethod');
    }
    final res = await _fn.httpsCallable('createGroupSubscriptionOrder').call<Map<String, dynamic>>({
      'groupId': groupId,
      'planId': planId,
      'paymentMethod': paymentMethod,
      'phone': phone.trim(),
      'source': 'app',
    });
    final d = Map<String, dynamic>.from(res.data);
    final accounts = <PaymentAccount>[];
    final rawAccounts = d['accounts'];
    if (rawAccounts is List) {
      for (final a in rawAccounts.whereType<Map>()) {
        final label = (a['label'] ?? '').toString();
        final number = (a['number'] ?? '').toString();
        if (label.isNotEmpty || number.isNotEmpty) accounts.add(PaymentAccount(label: label, number: number));
      }
    }
    final amount = d['amount'];
    return GroupPlanOrder(
      ok: d['ok'] != false,
      paymentId: (d['paymentId'] ?? '').toString(),
      orderNumber: (d['orderNumber'] ?? '').toString(),
      amount: amount is num ? amount : num.tryParse('${amount ?? ''}'),
      pending: d['pending'] == true,
      status: (d['status'] ?? '').toString(),
      needsReceipt: d['needsReceipt'] == true,
      paymentMethodName: (d['paymentMethodName'] ?? '').toString(),
      accounts: accounts,
      raw: d,
    );
  }

  /// حالة الدفع بعد التحويل: السيرفر هو اللي بيأكد التفعيل.
  Future<GroupPaymentStatus> checkStatus(String paymentId) async {
    if (paymentId.trim().isEmpty) throw ArgumentError('checkPaymentStatus محتاج paymentId');
    final res = await _fn.httpsCallable('checkPaymentStatus').call<Map<String, dynamic>>({'paymentId': paymentId});
    final d = Map<String, dynamic>.from(res.data);
    return GroupPaymentStatus(
      ok: d['ok'] != false,
      status: (d['status'] ?? '').toString(),
      needsReceipt: d['needsReceipt'] == true,
      receiptIssue: (d['receiptIssue'] ?? '').toString(),
      rejectReason: (d['rejectReason'] ?? '').toString(),
      rejectNote: (d['rejectNote'] ?? '').toString(),
      raw: d,
    );
  }

  /// اشتراك جديد أو تجديد نفس الشريحة من المحفظة.
  Future<GroupPlanCharge> subscribe({required String groupId, required String planId}) =>
      _charge('subscribeGroup', groupId: groupId, planId: planId);

  /// تغيير الشريحة (ترقية أو تخفيض) من المحفظة — بيلغي الأيام المتبقية من الشريحة الحالية.
  Future<GroupPlanCharge> upgrade({required String groupId, required String planId}) =>
      _charge('upgradeGroupPlan', groupId: groupId, planId: planId);

  Future<GroupPlanCharge> _charge(String fn, {required String groupId, required String planId}) async {
    if (groupId.trim().isEmpty || planId.trim().isEmpty) {
      throw ArgumentError('$fn محتاج groupId و planId');
    }
    final res = await _fn.httpsCallable(fn).call<Map<String, dynamic>>({'groupId': groupId, 'planId': planId});
    final d = Map<String, dynamic>.from(res.data);
    double? numOf(Object? v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}');
    return GroupPlanCharge(
      price: numOf(d['price'] ?? d['charged']),
      basePrice: numOf(d['basePrice']),
      addonAmount: numOf(d['addonAmount']),
      periodEnd: (d['periodEnd'] ?? '').toString(),
      planId: (d['planId'] ?? planId).toString(),
      raw: d,
    );
  }
}
