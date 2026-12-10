import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../services/notifications_service.dart';

/// جرس الإشعارات بعدّاد غير المقروء.
/// العدّاد من `users/{uid}.unreadNotifications`، ولو الحقل مش موجود بنقرأه من السيرفر مرة.
class NotificationsBell extends StatefulWidget {
  const NotificationsBell({super.key});

  @override
  State<NotificationsBell> createState() => _NotificationsBellState();
}

class _NotificationsBellState extends State<NotificationsBell> {
  int? _fallback;

  @override
  void initState() {
    super.initState();
    _loadFallback();
  }

  Future<void> _loadFallback() async {
    if (FirebaseAuth.instance.currentUser == null) return;
    try {
      final c = await NotificationsService.instance.unreadCount();
      if (mounted) setState(() => _fallback = c);
    } catch (_) {
      // مشكلة شبكة: منعرضش عدّاد غلط، الجرس بيفضل شغال.
    }
  }

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return const SizedBox.shrink();
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance.collection('users').doc(uid).snapshots(),
      builder: (context, snap) {
        final raw = snap.data?.data()?['unreadNotifications'];
        final count = raw is num ? raw.toInt() : (_fallback ?? 0);
        return IconButton(
          tooltip: 'الإشعارات',
          onPressed: () => context.push('/notifications'),
          icon: Badge(
            isLabelVisible: count > 0,
            label: Text(count > 99 ? '99+' : count.toString()),
            child: const Icon(Icons.notifications_none),
          ),
        );
      },
    );
  }
}
