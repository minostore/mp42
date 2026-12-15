import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'api_functions.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// وضع رؤية حساب الإدارة.
/// الحساب الإداري يقدر يتصفح التطبيق كأنه حساب «مفهم» أو «مستفهم» لمجرد الرؤية:
/// كل شاشات العرض بتشتغل، وأي عملية تنفيذ (شراء، اشتراك، طلب، عرض، جلسة، حذف، تعديل)
/// بتترفض قبل ما تتبعت للسيرفر بالنص الثابت [blockedMessage]، ومعاها طريق رجوع للوحة التحكم.
enum AdminViewMode { none, mufhem, mustafhem }

class AdminViewModeService extends ChangeNotifier {
  AdminViewModeService._();
  static final AdminViewModeService instance = AdminViewModeService._();

  static const String _prefsKey = 'admin_view_mode';
  static const String blockedMessage = 'هذا حساب مخصص للإدارة';

  /// دوال قرائية مش بادئة بـget/list ومسموح بها في وضع الرؤية.
  static const Set<String> _readOnlyExtras = <String>{
    'checkCourseAccess',
    'checkPaymentStatus',
    'diagnoseMyContent',
    'whoAmI',
    'resolvePublicId',
    'lookupPublicId',
  };

  /// دوال بتغيّر الحالة لكن لازم تشتغل في وضع الرؤية: قراءة حالة الحساب والأجهزة،
  /// والتهيئة التلقائية اللي بتشتغل من غير ما المستخدم يضغط (المعرف العام، كود الإحالة، ربط الجهاز، تحليلات).
  static const Set<String> _stateSafeExtras = <String>{
    'getDeletionStatus',
    'getDeviceRequestStatus',
    'getIdentityStatus',
    'getAppUpdateDownloadUrl',
    'ensurePublicId',
    'ensureReferralCode',
    'claimDeviceSession',
    'logAnalyticsEvent',
    'markNotificationsRead',
  };

  AdminViewMode _mode = AdminViewMode.none;
  AdminViewMode get mode => _mode;
  bool get isActive => _mode != AdminViewMode.none;
  bool get isMufhem => _mode == AdminViewMode.mufhem;

  /// الدور المعروض في وضع الرؤية (نفس قيم users/{uid}.role).
  String get role => _mode == AdminViewMode.mufhem ? 'mufhem' : 'mustafhem';

  /// اسم الوضع كما يظهر للمستخدم.
  String get label => _mode == AdminViewMode.mufhem ? 'مفهم' : (_mode == AdminViewMode.mustafhem ? 'مستفهم' : '');

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey) ?? '';
      _mode = switch (raw) {
        'mufhem' => AdminViewMode.mufhem,
        'mustafhem' => AdminViewMode.mustafhem,
        _ => AdminViewMode.none,
      };
    } catch (_) {
      _mode = AdminViewMode.none;
    }
    notifyListeners();
  }

  Future<void> setMode(AdminViewMode m) async {
    _mode = m;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (m == AdminViewMode.none) {
        await prefs.remove(_prefsKey);
      } else {
        await prefs.setString(_prefsKey, m == AdminViewMode.mufhem ? 'mufhem' : 'mustafhem');
      }
    } catch (_) {}
  }

  Future<void> clear() => setMode(AdminViewMode.none);

  /// هل الدالة دي مسموح تنفيذها في الوضع الحالي؟
  /// في وضع الرؤية: القراءة فقط (get*/list* وبعض القرائيات)، وأي دالة تنفيذية تترفض.
  bool allowsCallable(String name) {
    if (!isActive) return true;
    if (_stateSafeExtras.contains(name)) return true;
    if (_readOnlyExtras.contains(name)) return true;
    if (name.startsWith('get') || name.startsWith('list')) return true;
    return false;
  }

  /// يرمي نفس خطأ المنع قبل أي كتابة مباشرة على Firestore في وضع الرؤية.
  /// (نفس النص والرمز اللي بترجعه بوابة الدوال، عشان كل الشاشات تعرض رسالة واحدة.)
  void assertExecution({String? detail}) {
    if (!isActive) return;
    throw FirebaseFunctionsException(
      code: 'failed-precondition',
      message: blockedMessage,
      cause: 'أنت في وضع رؤية «$label»، والتنفيذ متوقف فيه.',
      fix: 'ارجع للوحة التحكم من الشريط أعلى الشاشة، ثم نفّذ العملية من هناك.',
      technical: detail ?? 'admin-view-mode blocked direct Firestore write',
      details: const {'code': 'admin-view-mode'},
    );
  }

  /// حارس لعمليات التنفيذ اللي بتحصل على Firestore مباشرة (بدون دالة سيرفر).
  /// بيرجع true لو العملية مسموحة، ولو في وضع الرؤية بيعرض الرسالة الثابتة وطريق الرجوع.
  Future<bool> guard(BuildContext context, {String? detail}) async {
    if (!isActive) return true;
    if (!context.mounted) return false;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text(blockedMessage),
        content: Text(detail == null || detail.isEmpty ? 'أنت الآن في وضع رؤية «$label»: التصفح فقط بدون أي تنفيذ.' : '$detail\n\nأنت الآن في وضع رؤية «$label»: التصفح فقط بدون أي تنفيذ.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              AdminViewModeService.instance.clear();
              GoRouter.of(context).go('/admin-control');
            },
            child: const Text('رجوع للوحة التحكم'),
          ),
        ],
      ),
    );
    return false;
  }
}
