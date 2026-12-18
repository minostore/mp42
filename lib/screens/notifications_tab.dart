import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../hub/hub_common.dart';
import '../services/api_functions.dart';
import '../services/app_update_service.dart';
import '../services/connectivity_service.dart';
import '../services/notification_router.dart';
import '../services/notifications_service.dart';
import '../theme/app_theme.dart';

/// شاشة الإشعارات:
/// - تبويب «الكل»: الإشعارات غير المؤرشفة، والمقروء منها واضح عن غير المقروء.
/// - تبويب «المؤرشف»: الإشعارات المؤرشفة فقط.
/// - سحب لليمين: حذف (من عند المستخدم فقط) بعد تأكيد.
/// - سحب للشمال: أرشفة، وفي تبويب المؤرشف: استرجاع للقائمة.
/// - إشعار «فيه تحديث جديد» ما يظهرش لو الجهاز على آخر إصدار.
class NotificationsTab extends StatefulWidget {
  const NotificationsTab({super.key});

  @override
  State<NotificationsTab> createState() => _NotificationsTabState();
}

class _NotificationsTabState extends State<NotificationsTab> with SingleTickerProviderStateMixin {
  static const int _pageSize = 50;
  late final TabController _tabs = TabController(length: 2, vsync: this);
  bool _markingAll = false;
  bool _hasUpdate = true;

  @override
  void initState() {
    super.initState();
    _refreshUpdateState();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  /// إشعارات «فيه تحديث جديد» تظهر بس لو فيه إصدار أحدث فعلاً من اللي على الجهاز.
  Future<void> _refreshUpdateState() async {
    if (ConnectivityService.instance.offline.value) return;
    try {
      final u = await AppUpdateService.instance.check().timeout(const Duration(seconds: 15));
      if (!mounted) return;
      setState(() => _hasUpdate = u != null);
    } catch (_) {
      // لو الفحص فشل بنسيب الإشعارات زي ما هي.
    }
  }

  String _body(Map<String, dynamic> d) {
    final body = (d['body'] ?? '').toString().trim();
    if (body.isNotEmpty) return body;
    return (d['message'] ?? '').toString().trim();
  }

  String _when(Map<String, dynamic> d) {
    final ms = d['createdAtMs'];
    if (ms is num && ms > 0) {
      return DateFormat('d/M/yyyy  h:mm a').format(DateTime.fromMillisecondsSinceEpoch(ms.toInt()).toLocal());
    }
    final ts = d['createdAt'];
    if (ts is Timestamp) return DateFormat('d/M/yyyy  h:mm a').format(ts.toDate().toLocal());
    if (ts is String && ts.isNotEmpty) {
      final parsed = DateTime.tryParse(ts);
      if (parsed != null) return DateFormat('d/M/yyyy  h:mm a').format(parsed.toLocal());
    }
    return '';
  }

  IconData _icon(String type) {
    if (type.startsWith('offer_')) return Icons.bolt;
    if (type.startsWith('istifham_')) return Icons.help_outline;
    if (type.startsWith('session_')) return Icons.videocam_outlined;
    if (type.startsWith('group_')) return Icons.groups_outlined;
    if (type.startsWith('portfolio_') || type.startsWith('work_')) return Icons.video_library_outlined;
    if (type == 'course_published' || type == 'course_unpublished') return Icons.school_outlined;
    if (type == 'certificate_issued') return Icons.workspace_premium_outlined;
    if (type == 'quiz_graded') return Icons.quiz_outlined;
    if (type == 'group_deleted') return Icons.groups_outlined;
    if (type == 'deletion_request_decision') return Icons.person_off_outlined;
    if (type == 'position_changed') return Icons.badge_outlined;
    if (type == 'admin_review_request') return Icons.fact_check_outlined;
    if (type.startsWith('course_')) return Icons.school_outlined;
    if (type.startsWith('wallet_')) return Icons.account_balance_wallet_outlined;
    if (type.startsWith('refund_') || type == 'purchase_completed') return Icons.currency_exchange;
    if (type.startsWith('account_')) return Icons.verified_user_outlined;
    if (type.startsWith('admin_')) return Icons.campaign_outlined;
    return Icons.notifications_none;
  }

  Future<void> _markAll() async {
    setState(() => _markingAll = true);
    try {
      final marked = await NotificationsService.instance.markRead();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(marked > 0 ? 'تم تحديد $marked إشعارًا كمقروء' : 'كل الإشعارات مقروءة بالفعل')));
    } on FirebaseFunctionsException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message ?? 'تعذر تحديد الإشعارات')));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تعذر تحديد الإشعارات')));
      }
    } finally {
      if (mounted) setState(() => _markingAll = false);
    }
  }

  /// يبني وجهة الإشعار من مستنده: `link` أولًا، وبعدها `refType`/`refId`، وبعدها `data`.
  String? _routeFor(Map<String, dynamic> d) {
    final payload = <String, dynamic>{
      'link': (d['link'] ?? '').toString(),
      'type': (d['type'] ?? '').toString(),
      'refId': (d['refId'] ?? '').toString(),
      'refType': (d['refType'] ?? '').toString(),
    };
    final extra = d['data'];
    if (extra is Map) {
      for (final e in extra.entries) {
        payload.putIfAbsent(e.key.toString(), () => e.value);
      }
    }
    return NotificationRouter.routeFor(payload);
  }

  Future<void> _open(String id, Map<String, dynamic> d) async {
    if (d['read'] != true) {
      try {
        await NotificationsService.instance.markRead(ids: [id]);
      } catch (_) {
        // التحديد مش شرط لفتح الإشعار؛ السيرفر هو المرجع.
      }
    }
    final route = _routeFor(d);
    if (!mounted) return;
    if (route == null || route.isEmpty || route == '/notifications') return;
    // صفحات الويب (المحفظة مثلًا) بتفتح داخل التطبيق في متصفح مدمج.
    if (NotificationRouter.isWebPath(route)) {
      await openWebPage(context, route);
      return;
    }
    context.push(route);
  }

  Future<bool> _confirmDelete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف الإشعار'),
        content: const Text('هيتحذف من عندك أنت بس، ومش هيرجع تاني. تحب تكمل؟'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف')),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _delete(String id) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await NotificationsService.instance.delete(id);
      messenger.showSnackBar(const SnackBar(content: Text('تم حذف الإشعار')));
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('تعذر حذف الإشعار')));
    }
  }

  Future<void> _archive(String id, {required bool archived}) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      if (archived) {
        await NotificationsService.instance.archive(id);
      } else {
        await NotificationsService.instance.unarchive(id);
      }
      messenger.showSnackBar(SnackBar(content: Text(archived ? 'تمت أرشفة الإشعار' : 'تم استرجاع الإشعار')));
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(archived ? 'تعذر أرشفة الإشعار' : 'تعذر استرجاع الإشعار')));
    }
  }

  bool _visible(Map<String, dynamic> d, {required bool archivedTab}) {
    if (d['deleted'] == true) return false;
    final type = (d['type'] ?? '').toString();
    if (type == 'app_update' && !_hasUpdate) return false;
    final archived = d['archived'] == true;
    return archivedTab ? archived : !archived;
  }

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) {
      return const Scaffold(body: Center(child: Text('يجب تسجيل الدخول أولاً')));
    }
    final stream = FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('notifications')
        .orderBy('createdAt', descending: true)
        .limit(_pageSize)
        .snapshots();
    return Scaffold(
      appBar: AppBar(
        title: const Text('الإشعارات'),
        centerTitle: true,
        actions: [
          TextButton(
            onPressed: _markingAll ? null : _markAll,
            child: Text(_markingAll ? 'جارٍ التحديد...' : 'تحديد الكل كمقروء'),
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          tabs: const [Tab(text: 'الكل'), Tab(text: 'المؤرشف')],
        ),
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: stream,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return const Center(child: Text('حدث خطأ أثناء تحميل الإشعارات'));
          }
          final docs = snapshot.data?.docs ?? [];
          return TabBarView(
            controller: _tabs,
            children: [
              _list(docs, archivedTab: false),
              _list(docs, archivedTab: true),
            ],
          );
        },
      ),
    );
  }

  Widget _list(List<QueryDocumentSnapshot<Map<String, dynamic>>> all, {required bool archivedTab}) {
    final docs = all.where((doc) => _visible(doc.data(), archivedTab: archivedTab)).toList();
    if (docs.isEmpty) return _EmptyNotifications(archived: archivedTab);
    return ListView.separated(
      padding: const EdgeInsets.all(12),
      itemCount: docs.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final doc = docs[index];
        final data = doc.data();
        final title = (data['title'] ?? '').toString().trim().isEmpty ? 'إشعار جديد' : data['title'].toString();
        final body = _body(data);
        final read = data['read'] == true;
        final when = _when(data);
        final route = _routeFor(data);
        return Dismissible(
          key: ValueKey<String>('${doc.id}-$archivedTab'),
          direction: DismissDirection.horizontal,
          background: Container(
            alignment: Alignment.centerRight,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            decoration: BoxDecoration(color: const Color(0xFFDC2626), borderRadius: BorderRadius.circular(12)),
            child: const Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.delete_outline, color: Colors.white),
              SizedBox(width: 8),
              Text('حذف', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
            ]),
          ),
          secondaryBackground: Container(
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            decoration: BoxDecoration(color: AppColors.primaryDark, borderRadius: BorderRadius.circular(12)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(archivedTab ? Icons.unarchive_outlined : Icons.archive_outlined, color: Colors.white),
              const SizedBox(width: 8),
              Text(archivedTab ? 'استرجاع' : 'أرشفة', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
            ]),
          ),
          confirmDismiss: (direction) async {
            if (direction == DismissDirection.startToEnd) {
              if (!await _confirmDelete()) return false;
              await _delete(doc.id);
              return false;
            }
            await _archive(doc.id, archived: !archivedTab);
            return false;
          },
          child: Card(
            color: read ? null : AppColors.emeraldLight,
            child: ListTile(
              leading: Stack(clipBehavior: Clip.none, children: [
                CircleAvatar(child: Icon(_icon((data['type'] ?? '').toString()))),
                if (!read)
                  Positioned(
                    right: -2,
                    top: -2,
                    child: Container(width: 12, height: 12, decoration: const BoxDecoration(color: Color(0xFF2563EB), shape: BoxShape.circle)),
                  ),
              ]),
              title: Text(
                title,
                style: TextStyle(fontWeight: read ? FontWeight.w600 : FontWeight.w900, color: read ? AppColors.muted : null),
              ),
              subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (body.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(body)),
                if (when.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(when, style: const TextStyle(fontSize: 11.5, color: AppColors.muted))),
              ]),
              trailing: (route != null && route.isNotEmpty && route != '/notifications')
                  ? const Icon(Icons.open_in_new, size: 18, color: AppColors.muted)
                  : null,
              onTap: () => _open(doc.id, data),
            ),
          ),
        );
      },
    );
  }
}

class _EmptyNotifications extends StatelessWidget {
  const _EmptyNotifications({this.archived = false});

  final bool archived;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(archived ? Icons.archive_outlined : Icons.notifications_none, size: 72, color: AppColors.muted),
        const SizedBox(height: 16),
        Text(archived ? 'لا توجد إشعارات مؤرشفة' : 'لا توجد إشعارات', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        const SizedBox(height: 6),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Text(
            archived ? 'اسحب أي إشعار للشمال في قائمة «الكل» وهيظهر هنا.' : 'اسحب الإشعار لليمين لحذفه، أو للشمال لأرشفته.',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12.5, color: AppColors.muted),
          ),
        ),
      ]),
    );
  }
}
