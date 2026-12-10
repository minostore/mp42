import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../services/api_functions.dart';
import '../services/notification_router.dart';
import '../services/notifications_service.dart';
import '../theme/app_theme.dart';

/// شاشة الإشعارات: بتعرض كل الإشعارات (مقروء وغير مقروء) من `users/{uid}/notifications`
/// مرتّبة `createdAt` تنازليًا، صفحة 50. التحديد بيتم عبر دوال السيرفر، ومفيش أي حذف أو كتابة.
class NotificationsTab extends StatefulWidget {
  const NotificationsTab({super.key});

  @override
  State<NotificationsTab> createState() => _NotificationsTabState();
}

class _NotificationsTabState extends State<NotificationsTab> {
  static const int _pageSize = 50;
  bool _markingAll = false;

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
    if (route != null && route.isNotEmpty && route != '/notifications') {
      context.push(route);
    }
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
          if (docs.isEmpty) return const _EmptyNotifications();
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
              return Card(
                color: read ? null : AppColors.emeraldLight,
                child: ListTile(
                  leading: CircleAvatar(child: Icon(_icon((data['type'] ?? '').toString()))),
                  title: Text(title, style: TextStyle(fontWeight: read ? FontWeight.w600 : FontWeight.w900)),
                  subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    if (body.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(body)),
                    if (when.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(when, style: const TextStyle(fontSize: 11.5, color: AppColors.muted))),
                  ]),
                  trailing: (route != null && route.isNotEmpty && route != '/notifications')
                      ? const Icon(Icons.open_in_new, size: 18, color: AppColors.muted)
                      : null,
                  onTap: () => _open(doc.id, data),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _EmptyNotifications extends StatelessWidget {
  const _EmptyNotifications();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.notifications_none, size: 72, color: AppColors.muted),
        const SizedBox(height: 16),
        const Text('لا توجد إشعارات', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        const SizedBox(height: 6),
        Text('كل إشعاراتك هتفضل محفوظة هنا ومش بتتمسح.', textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: AppColors.muted)),
      ]),
    );
  }
}
