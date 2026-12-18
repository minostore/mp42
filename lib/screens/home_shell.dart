import '../services/session_recorder.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../services/device_lock_service.dart';
import '../services/admin_view_mode.dart';
import '../services/api_functions.dart';

import 'hub_tabs.dart';
import 'groups_tab.dart';
import '../theme/app_theme.dart';
import '../hub/app_drawer.dart';
import '../hub/hub_common.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int _index = 0;
  int _refreshNonce = 0;
  final _scaffoldKey = GlobalKey<ScaffoldState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _syncRole();
    _checkAccountLock();
    _checkDeviceLock();
    SessionRecorder.uploadPending(); // استكمال رفع تسجيلات لم تكتمل (انقطاع نت/إغلاق التطبيق)
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// الرتبة مصدرها السيرفر: بنقراها عند الدخول وكل مرة التطبيق يرجع من الخلفية،
  /// عشان أي تبديل من المنصة يظهر هنا فورًا.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _syncRole();
  }

  Future<void> _syncRole() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    await refreshWebRole(uid);
  }

  /// حساب عليه طلب حذف: السيرفر بيرفض كل الدوال، فنعرض شاشة القفل وزر إلغاء الطلب بس.
  Future<void> _checkAccountLock() async {
    if (FirebaseAuth.instance.currentUser == null) return;
    try {
      final r = await FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('getDeletionStatus')
          .call<Map<String, dynamic>>({});
      final st = (r.data['status'] ?? 'none').toString();
      if ((st == 'pending' || st == 'blocked') && mounted) context.go('/account-locked');
    } catch (_) {
      // مشكلة شبكة أو الدالة مش متاحة: مش هنقفل المستخدم برّه التطبيق.
    }
  }

  /// جلسة محفوظة على جهاز غير الجهاز المسجّل: شاشة طلب اعتماد الجهاز.
  Future<void> _checkDeviceLock() async {
    final lock = await DeviceLockService.claim();
    if (!lock.locked || !mounted) return;
    context.go('/device-locked');
  }

  final List<Widget> _tabs = const [
    CoursesHubTab(),
    GroupsTab(),
    IstifhamatHubTab(),
    MufhemsHubTab(),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: _scaffoldKey,
      drawer: const AppDrawer(),
      body: AnimatedBuilder(
        animation: AdminViewModeService.instance,
        builder: (context, _) {
          final vm = AdminViewModeService.instance;
          final tabs = IndexedStack(
            index: _index,
            children: _tabs.map((tab) => KeyedSubtree(
              key: ValueKey('$_refreshNonce-${tab.runtimeType}'),
              child: tab,
            )).toList(),
          );
          if (!vm.isActive) return tabs;
          return Column(children: [
            _AdminViewBanner(mode: vm),
            Expanded(child: tabs),
          ]);
        },
      ),
      floatingActionButton: FloatingActionButton.small(
        heroTag: 'support-fab',
        tooltip: 'خدمة العملاء',
        onPressed: () => context.push('/support-chat'),
        child: const Icon(Icons.support_agent, size: 20),
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.startFloat,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (index) {
          // آخر زر "المزيد" يفتح القائمة الجانبية بدون تغيير التبويب
          if (index == _tabs.length) {
            _scaffoldKey.currentState?.openDrawer();
            return;
          }
          setState(() => _index = index);
        },
        backgroundColor: AppColors.white,
        indicatorColor: AppColors.emeraldLight,
        destinations: const [
          NavigationDestination(icon: Icon(Icons.school_outlined), selectedIcon: Icon(Icons.school), label: 'الكورسات'),
          NavigationDestination(icon: Icon(Icons.groups_outlined), selectedIcon: Icon(Icons.groups), label: 'المجموعات'),
          NavigationDestination(icon: Icon(Icons.help_outline), selectedIcon: Icon(Icons.help), label: 'الاستفهامات'),
          NavigationDestination(icon: Icon(Icons.people_outline), selectedIcon: Icon(Icons.people), label: 'المفهمين'),
          NavigationDestination(icon: Icon(Icons.menu), selectedIcon: Icon(Icons.menu_open), label: 'المزيد'),
        ],
      ),
    );
  }
}

/// شريط ثابت أعلى الشاشة في وضع رؤية حساب الإدارة: يوضح الوضع، وفيه طريق رجوع للوحة التحكم.
class _AdminViewBanner extends StatelessWidget {
  final AdminViewModeService mode;
  const _AdminViewBanner({required this.mode});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.primaryDark,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(14, 8, 6, 8),
          child: Row(children: [
            const Icon(Icons.visibility_outlined, size: 18, color: AppColors.paper),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'وضع الرؤية: ${mode.label} — التصفح فقط بدون تنفيذ',
                style: const TextStyle(color: AppColors.paper, fontSize: 12.5, fontWeight: FontWeight.w700),
              ),
            ),
            TextButton(
              style: TextButton.styleFrom(foregroundColor: AppColors.paper, padding: const EdgeInsets.symmetric(horizontal: 10)),
              onPressed: () async {
                await AdminViewModeService.instance.clear();
                if (context.mounted) context.go('/admin-control');
              },
              child: const Text('رجوع للوحة التحكم', style: TextStyle(fontWeight: FontWeight.w800)),
            ),
          ]),
        ),
      ),
    );
  }
}
