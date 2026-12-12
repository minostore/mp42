import 'api_functions.dart';

/// طلب دفع على بوابة المنصة: المعرّف ورابط التحويل كما يرجّعهما السيرفر.
/// أسماء الحقول بتتقرأ باحتياطي لأن عقد البوابة الجديد لسه مش موثّق عندي بالحرف.
class GroupPlanOrder {
  final String orderId;
  final String redirectUrl;
  final Map<String, dynamic> raw;
  const GroupPlanOrder({this.orderId = '', this.redirectUrl = '', this.raw = const <String, dynamic>{}});
  bool get hasUrl => redirectUrl.startsWith('http');
}

/// نتيجة تحصيل اشتراك المجموعة: كل الأرقام من رد السيرفر زي ما هي.
class GroupPlanCharge {
  final double? price;
  final String periodEnd;
  final Map<String, dynamic> raw;
  const GroupPlanCharge({this.price, this.periodEnd = '', this.raw = const <String, dynamic>{}});
}

/// اشتراك المجموعة: الحالة الحالية، جدول الشرائح، والتجديد أو التغيير.
///
/// الدفع حاليًا من محفظة المستخدم فقط، والمبلغ النهائي بيحدده السيرفر.
/// **مكان بوابة التحقق بالتحويل:** لما السيرفر يضيف callable إنشاء طلب الدفع
/// (الاسم والمدخلات هتيجي من مطوّر السيرفر)، بتتضاف هنا كـ `createTransferOrder`
/// وترجّع بيانات التحويل، والكارت بيتصرف عليها في `_act` بدل النداء المباشر.
/// مفيش أي مسار بطاقة في التطبيق ومش هيبقى فيه.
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

  /// إنشاء طلب دفع على بوابة المنصة (بطاقة/محفظة إلكترونية) — السيرفر بيرجّع رابط التحويل.
  Future<GroupPlanOrder> createOrder({required String groupId, required String planId}) async {
    if (groupId.trim().isEmpty || planId.trim().isEmpty) {
      throw ArgumentError('createGroupSubscriptionOrder محتاج groupId و planId');
    }
    final res = await _fn
        .httpsCallable('createGroupSubscriptionOrder')
        .call<Map<String, dynamic>>({'groupId': groupId, 'planId': planId});
    final d = Map<String, dynamic>.from(res.data);
    String pick(List<String> keys) {
      for (final k in keys) {
        final v = (d[k] ?? '').toString().trim();
        if (v.isNotEmpty) return v;
      }
      return '';
    }

    return GroupPlanOrder(
      orderId: pick(['orderId', 'id', 'paymentId', 'order_id']),
      redirectUrl: pick(['redirectUrl', 'paymentUrl', 'checkoutUrl', 'invoiceUrl', 'gatewayUrl', 'url']),
      raw: d,
    );
  }

  /// اشتراك جديد أو تجديد نفس الشريحة.
  Future<GroupPlanCharge> subscribe({required String groupId, required String planId}) =>
      _charge('subscribeGroup', groupId: groupId, planId: planId);

  /// تغيير الشريحة (ترقية أو تخفيض) — بيلغي الأيام المتبقية من الشريحة الحالية.
  Future<GroupPlanCharge> upgrade({required String groupId, required String planId}) =>
      _charge('upgradeGroupPlan', groupId: groupId, planId: planId);

  Future<GroupPlanCharge> _charge(String fn, {required String groupId, required String planId}) async {
    if (groupId.trim().isEmpty || planId.trim().isEmpty) {
      throw ArgumentError('$fn محتاج groupId و planId');
    }
    final res = await _fn.httpsCallable(fn).call<Map<String, dynamic>>({'groupId': groupId, 'planId': planId});
    final d = Map<String, dynamic>.from(res.data);
    final p = d['price'] ?? d['charged'];
    return GroupPlanCharge(
      price: p is num ? p.toDouble() : null,
      periodEnd: (d['periodEnd'] ?? '').toString(),
      raw: d,
    );
  }
}
