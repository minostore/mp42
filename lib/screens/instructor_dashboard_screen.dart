import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../models/user_profile.dart';
import '../services/firestore_service.dart';
import '../widgets/identity_gate.dart';
import '../widgets/ratings_section.dart';

class InstructorDashboardScreen extends StatelessWidget {
  final UserProfile profile;
  const InstructorDashboardScreen({super.key, required this.profile});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('لوحة التحكم')),
    body: ListView(
      padding: const EdgeInsets.all(18),
      children: [
        Card(
          child: ListTile(
            leading: const CircleAvatar(child: Icon(Icons.add)),
            title: const Text('نشر كورس جديد', style: TextStyle(fontWeight: FontWeight.w800)),
            subtitle: const Text('الكورس يذهب للمراجعة قبل نشره للطلاب'),
            trailing: const Icon(Icons.chevron_left),
            onTap: () async {
              if (!await ensureIdentityVerified(context, what: 'ترفع كورس')) return;
              if (context.mounted) context.push('/courses/new');
            },
          ),
        ),
        const SizedBox(height: 8),
        RatingsSection(mufhemId: profile.uid, title: 'تقييمات المستفهمين'),
        const SizedBox(height: 16),
        const Text('كورساتي', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: FirestoreService().watchMyCourses(FirebaseAuth.instance.currentUser?.uid ?? ''),
          builder: (context, snap) {
            if (!snap.hasData) return const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()));
            final docs = snap.data!.docs;
            if (docs.isEmpty) return const Padding(padding: EdgeInsets.all(20), child: Text('لم تنشر أي كورسات بعد.', textAlign: TextAlign.center));
            return Column(
              children: docs.map((d) {
                final data = d.data();
                final status = (data['status'] ?? 'pending').toString();
                final label = status == 'published' ? 'منشور' : status == 'rejected' ? 'مرفوض' : 'قيد المراجعة';
                return Card(
                  child: ListTile(
                    title: Text((data['title'] ?? 'بدون عنوان').toString()),
                    subtitle: Text(label),
                    trailing: Icon(status == 'published' ? Icons.check_circle : status == 'rejected' ? Icons.cancel : Icons.hourglass_top),
                  ),
                );
              }).toList(),
            );
          },
        ),
      ],
    ),
  );
}
