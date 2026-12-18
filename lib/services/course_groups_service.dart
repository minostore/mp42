import 'package:flutter/foundation.dart';

import 'api_functions.dart';

/// خدمة «عرض الصحاب» ومؤشرات شريحة المجموعة.
///
/// كل الأرقام (السعر، الحدود، النسب) بتيجي من السيرفر زي ما هي؛ التطبيق مبيعملش
/// أي حساب لسعر أو حد، ومبيعرضش أي حد ثابت من عنده.
class CourseGroupsService {
  CourseGroupsService._();
  static final CourseGroupsService instance = CourseGroupsService._();

  Future<Map<String, dynamic>> _call(String name, [Map<String, dynamic> data = const {}]) async {
    final r = await FirebaseFunctions.instanceFor(region: 'us-central1')
        .httpsCallable(name)
        .call<Map<String, dynamic>>(data);
    return Map<String, dynamic>.from(r.data);
  }

  // ============================ عرض الصحاب ============================

  /// معاينة كود: { ok, code, memberCount, totalPrice, unitPrice, individualTotal, savings }
  Future<CourseGroupPreview> previewCode({required String courseId, required String code}) async {
    final d = await _call('previewCourseGroupCode', {'courseId': courseId, 'code': code});
    return CourseGroupPreview.fromMap(d);
  }

  /// التحقق من أرقام الأعضاء: { ok, buyerPublicId, slots: [...], members: [...] }
  Future<CourseGroupValidation> validateMembers({
    required String courseId,
    required String code,
    required List<String> memberPublicIds,
  }) async {
    final d = await _call('validateCourseGroupMembers', {
      'courseId': courseId,
      'code': code,
      'memberPublicIds': memberPublicIds,
    });
    return CourseGroupValidation.fromMap(d);
  }

  /// الشراء: نفس شكل purchaseCourse. مبنبعتش الرقم التعريفي للمشتري — السيرفر بياخده من حسابه.
  Future<Map<String, dynamic>> purchase({
    required String courseId,
    required String code,
    required List<String> memberPublicIds,
    required String paymentMethod,
    String? phone,
  }) {
    return _call('purchaseCourseGroup', {
      'courseId': courseId,
      'code': code,
      'memberPublicIds': memberPublicIds,
      'paymentMethod': paymentMethod,
      if (phone != null && phone.trim().isNotEmpty) 'phone': phone.trim(),
      'source': 'app',
    });
  }

  /// أكواد الكورس (لصاحب الكورس): { ok, unitPrice, codes: [...] }
  Future<CourseGroupCodesList> listCodes(String courseId) async {
    final d = await _call('listCourseGroupCodes', {'courseId': courseId});
    return CourseGroupCodesList.fromMap(d);
  }

  /// إنشاء كود: { ok, code, memberCount, totalPrice, unitPrice, individualTotal, savings }
  Future<CourseGroupPreview> createCode({
    required String courseId,
    required int memberCount,
    required double totalPrice,
    String? code,
  }) async {
    final d = await _call('createCourseGroupCode', {
      'courseId': courseId,
      'memberCount': memberCount,
      'totalPrice': totalPrice,
      if (code != null && code.trim().isNotEmpty) 'code': code.trim(),
    });
    return CourseGroupPreview.fromMap(d);
  }

  Future<bool> setCodeActive({required String code, required bool active}) async {
    final d = await _call('setCourseGroupCodeActive', {'code': code, 'active': active});
    return d['active'] == true;
  }

  /// طلباتي: { ok, orders: [...] }
  Future<List<CourseGroupOrder>> myOrders() async {
    final d = await _call('listMyCourseGroupOrders');
    final raw = d['orders'];
    if (raw is! List) return const [];
    return raw.whereType<Map>().map((m) => CourseGroupOrder.fromMap(Map<String, dynamic>.from(m))).toList();
  }

  /// طلب إلغاء الطلب واسترداد المبلغ: من حساب المشتري الذي دفع فقط.
  /// دالة الاسترداد الموجودة، ومفتاحها الكورس (`purchases/{buyerUid}_{courseId}`).
  Future<bool> requestRefund({required String courseId, String? reason}) async {
    final d = await _call('requestCourseRefund', {
      'courseId': courseId,
      if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
    });
    return d['ok'] != false;
  }

  // ============================ شريحة المجموعة ============================

  /// { ok, state, planId, trial, legacy, storage: {...}, students: {...} }
  Future<GroupPlanUsage> planUsage(String groupId) async {
    final d = await _call('getGroupPlanUsage', {'groupId': groupId});
    return GroupPlanUsage.fromMap(d);
  }
}

/// أي عملية بتغيّر استخدام الشريحة (رفع/حذف محتوى، إضافة/إزالة طالب، تغيير شريحة)
/// بتزوّد الرقم ده، وواجهة المؤشرات بتسمعه وتعيد القراءة من السيرفر.
final ValueNotifier<int> groupUsageRevision = ValueNotifier<int>(0);

void bumpGroupUsage() => groupUsageRevision.value++;

// ============================ نماذج ============================

double _d(dynamic v) {
  if (v is num) return v.toDouble();
  return double.tryParse('${v ?? ''}') ?? 0;
}

int _i(dynamic v) {
  if (v is num) return v.toInt();
  return int.tryParse('${v ?? ''}') ?? 0;
}

String _s(dynamic v) => (v ?? '').toString();

bool? _b(dynamic v) {
  if (v == null) return null;
  if (v is bool) return v;
  final t = v.toString().toLowerCase();
  if (t == 'true') return true;
  if (t == 'false') return false;
  return null;
}

class CourseGroupPreview {
  final String code;
  final int memberCount;
  final double totalPrice;
  final double unitPrice;
  final double individualTotal;
  final double savings;
  const CourseGroupPreview({
    required this.code,
    required this.memberCount,
    required this.totalPrice,
    required this.unitPrice,
    required this.individualTotal,
    required this.savings,
  });

  factory CourseGroupPreview.fromMap(Map<String, dynamic> m) => CourseGroupPreview(
        code: _s(m['code']),
        memberCount: _i(m['memberCount']),
        totalPrice: _d(m['totalPrice']),
        unitPrice: _d(m['unitPrice']),
        individualTotal: _d(m['individualTotal']),
        savings: _d(m['savings']),
      );
}

class CourseGroupCode {
  final String code;
  final int memberCount;
  final double totalPrice;
  final bool active;
  final double individualTotal;
  final double savings;
  final bool stillCheaper;
  final int usesCount;
  final int createdAtMs;
  const CourseGroupCode({
    required this.code,
    required this.memberCount,
    required this.totalPrice,
    required this.active,
    required this.individualTotal,
    required this.savings,
    required this.stillCheaper,
    required this.usesCount,
    required this.createdAtMs,
  });

  factory CourseGroupCode.fromMap(Map<String, dynamic> m) => CourseGroupCode(
        code: _s(m['code']),
        memberCount: _i(m['memberCount']),
        totalPrice: _d(m['totalPrice']),
        active: m['active'] != false,
        individualTotal: _d(m['individualTotal']),
        savings: _d(m['savings']),
        stillCheaper: m['stillCheaper'] != false,
        usesCount: _i(m['usesCount']),
        createdAtMs: _i(m['createdAtMs']),
      );
}

class CourseGroupCodesList {
  final double unitPrice;
  final List<CourseGroupCode> codes;
  const CourseGroupCodesList({required this.unitPrice, required this.codes});

  factory CourseGroupCodesList.fromMap(Map<String, dynamic> m) {
    final raw = m['codes'];
    return CourseGroupCodesList(
      unitPrice: _d(m['unitPrice']),
      codes: raw is List
          ? raw.whereType<Map>().map((e) => CourseGroupCode.fromMap(Map<String, dynamic>.from(e))).toList()
          : const [],
    );
  }
}

class CourseGroupSlot {
  final int index;
  final String message;
  const CourseGroupSlot({required this.index, required this.message});
  bool get ok => message.isEmpty;
}

class CourseGroupMember {
  final String publicId;
  final String name;
  final bool isBuyer;
  const CourseGroupMember({required this.publicId, required this.name, required this.isBuyer});

  factory CourseGroupMember.fromMap(Map<String, dynamic> m) => CourseGroupMember(
        publicId: _s(m['publicId']),
        name: _s(m['name']),
        isBuyer: m['isBuyer'] == true,
      );
}

class CourseGroupValidation {
  final String buyerPublicId;
  final List<CourseGroupSlot> slots;
  final List<CourseGroupMember> members;
  const CourseGroupValidation({required this.buyerPublicId, required this.slots, required this.members});

  factory CourseGroupValidation.fromMap(Map<String, dynamic> m) {
    final rawSlots = m['slots'];
    final rawMembers = m['members'];
    return CourseGroupValidation(
      buyerPublicId: _s(m['buyerPublicId']),
      slots: rawSlots is List
          ? rawSlots.whereType<Map>().map((e) => CourseGroupSlot(index: _i(e['index']), message: _s(e['message']))).toList()
          : const [],
      members: rawMembers is List
          ? rawMembers.whereType<Map>().map((e) => CourseGroupMember.fromMap(Map<String, dynamic>.from(e))).toList()
          : const [],
    );
  }

  bool get allOk => slots.every((s) => s.ok);
}

class CourseGroupOrder {
  final String orderId;
  final String orderNumber;
  final String code;
  final String courseId;
  final String courseTitle;
  final String buyerUid;
  final int memberCount;
  final double unitPrice;
  final double individualTotal;
  final double totalPrice;
  final double savings;
  final String status;
  final String activationStatus;
  final String activationError;
  final int createdMs;
  final List<CourseGroupMember> members;
  const CourseGroupOrder({
    required this.orderId,
    required this.orderNumber,
    required this.code,
    required this.courseId,
    required this.courseTitle,
    required this.buyerUid,
    required this.memberCount,
    required this.unitPrice,
    required this.individualTotal,
    required this.totalPrice,
    required this.savings,
    required this.status,
    required this.activationStatus,
    required this.activationError,
    required this.createdMs,
    required this.members,
  });

  factory CourseGroupOrder.fromMap(Map<String, dynamic> m) {
    final raw = m['members'];
    return CourseGroupOrder(
      orderId: _s(m['orderId'] ?? m['id']),
      orderNumber: _s(m['orderNumber']),
      code: _s(m['code']),
      courseId: _s(m['courseId']),
      courseTitle: _s(m['courseTitle']),
      buyerUid: _s(m['buyerUid']),
      memberCount: _i(m['memberCount']),
      unitPrice: _d(m['unitPrice']),
      individualTotal: _d(m['individualTotal']),
      totalPrice: _d(m['totalPrice']),
      savings: _d(m['savings']),
      status: _s(m['status']),
      activationStatus: _s(m['activationStatus']),
      activationError: _s(m['activationError']),
      createdMs: _i(m['createdMs']),
      members: raw is List
          ? raw.whereType<Map>().map((e) => CourseGroupMember.fromMap(Map<String, dynamic>.from(e))).toList()
          : const [],
    );
  }
}

class GroupStorageUsage {
  final int used;
  final int? limit;
  final int? remaining;
  final bool full;
  final double percent;
  final double usedGb;
  final double? limitGb;
  final double? remainingGb;
  const GroupStorageUsage({
    required this.used,
    required this.limit,
    required this.remaining,
    required this.full,
    required this.percent,
    required this.usedGb,
    required this.limitGb,
    required this.remainingGb,
  });

  factory GroupStorageUsage.fromMap(Map<String, dynamic>? m) {
    final map = m ?? const {};
    return GroupStorageUsage(
      used: _i(map['used']),
      limit: map['limit'] == null ? null : _i(map['limit']),
      remaining: map['remaining'] == null ? null : _i(map['remaining']),
      full: map['full'] == true,
      percent: _d(map['percent']),
      usedGb: _d(map['usedGb']),
      limitGb: map['limitGb'] == null ? null : _d(map['limitGb']),
      remainingGb: map['remainingGb'] == null ? null : _d(map['remainingGb']),
    );
  }

  bool get unlimited => limit == null;
}

class GroupStudentsUsage {
  final int used;
  final int? limit;
  final int? remaining;
  final bool full;
  final double percent;
  const GroupStudentsUsage({
    required this.used,
    required this.limit,
    required this.remaining,
    required this.full,
    required this.percent,
  });

  factory GroupStudentsUsage.fromMap(Map<String, dynamic>? m) {
    final map = m ?? const {};
    return GroupStudentsUsage(
      used: _i(map['used']),
      limit: map['limit'] == null ? null : _i(map['limit']),
      remaining: map['remaining'] == null ? null : _i(map['remaining']),
      full: map['full'] == true,
      percent: _d(map['percent']),
    );
  }

  bool get unlimited => limit == null;
}

class GroupPlanUsage {
  final String state;
  final String planId;
  final bool trial;
  final bool legacy;
  final GroupStorageUsage storage;
  final GroupStudentsUsage students;
  const GroupPlanUsage({
    required this.state,
    required this.planId,
    required this.trial,
    required this.legacy,
    required this.storage,
    required this.students,
  });

  factory GroupPlanUsage.fromMap(Map<String, dynamic> m) {
    final storage = m['storage'];
    final students = m['students'];
    return GroupPlanUsage(
      state: _s(m['state']),
      planId: _s(m['planId']),
      trial: m['trial'] == true,
      legacy: m['legacy'] == true || _b(m['legacy']) == true,
      storage: GroupStorageUsage.fromMap(storage is Map ? Map<String, dynamic>.from(storage) : null),
      students: GroupStudentsUsage.fromMap(students is Map ? Map<String, dynamic>.from(students) : null),
    );
  }
}
