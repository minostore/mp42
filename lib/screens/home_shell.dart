import '../services/session_recorder.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../services/device_lock_service.dart';
import '../services/api_functions.dart';

import 'hub_tabs.dart';
import 'groups_tab.dart';
import '../theme/app_theme.dart';
import '../hub/app_drawer.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;
  int _refreshNonce = 0;
  final _scaffoldKey = GlobalKey<ScaffoldState>();

  @override
  void initState() {
    super.initState();
    _checkAccountLock();
    _checkDeviceLock();
    SessionRecorder.uploadPending(); // استكمال رفع تسجيلات لم تكتمل (انقطاع نت/إغلاق التطبيق)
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
      body: IndexedStack(
        index: _index,
        children: _tabs.map((tab) => KeyedSubtree(
          key: ValueKey('$_refreshNonce-${tab.runtimeType}'),
          child: tab,
        )).toList(),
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
