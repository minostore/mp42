import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../services/api_functions.dart';

/// أمان الحساب والأجهزة: البريد، الأجهزة المسجلة، تغيير كلمة المرور،
/// وتسجيل الخروج من كل الأجهزة التانية بعد تأكيد كلمة المرور.
class AccountSecurityScreen extends StatefulWidget {
  const AccountSecurityScreen({super.key});

  @override
  State<AccountSecurityScreen> createState() => _AccountSecurityScreenState();
}

class _AccountSecurityScreenState extends State<AccountSecurityScreen> {
  bool _busy = false;

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _signOutOtherDevices() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    final email = (user.email ?? '').trim();
    if (email.isEmpty) {
      _snack('الحساب غير مربوط ببريد إلكتروني، فلا يمكن تأكيد كلمة المرور.');
      return;
    }
    final pass = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تسجيل الخروج من كل الأجهزة'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('اكتب كلمة المرور لتأكيد الطلب. هتفضل داخل على الجهاز ده، وكل الأجهزة التانية هتخرج.'),
          const SizedBox(height: 12),
          TextField(
            controller: pass,
            obscureText: true,
            textDirection: TextDirection.ltr,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'كلمة المرور'),
            onSubmitted: (_) => Navigator.pop(ctx, true),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('تأكيد')),
        ],
      ),
    );
    final password = pass.text;
    pass.dispose();
    if (confirmed != true) return;
    if (password.isEmpty) {
      _snack('اكتب كلمة المرور أولاً.');
      return;
    }
    setState(() => _busy = true);
    try {
      await user.reauthenticateWithCredential(EmailAuthProvider.credential(email: email, password: password));
      final res = await FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('revokeOtherSessions')
          .call<Map<String, dynamic>>();
      final data = Map<String, dynamic>.from(res.data);
      if (data['revoked'] != true) {
        _snack('لم يؤكد السيرفر إنهاء الجلسات. أعد المحاولة.');
        return;
      }
      _snack('تم تسجيل الخروج من كل الأجهزة التانية.');
    } on FirebaseAuthException catch (e) {
      _snack(e.message ?? 'تعذر تأكيد كلمة المرور.');
    } on FirebaseFunctionsException catch (e) {
      final msg = (e.message ?? '').trim();
      if (msg.contains('REAUTH_REQUIRED')) {
        _snack('انتهت صلاحية تأكيد كلمة المرور. سجّل الدخول من جديد ثم أعد المحاولة.');
      } else {
        _snack(msg.isEmpty ? 'تعذر إنهاء الجلسات.' : msg);
      }
    } catch (_) {
      _snack('تعذر إنهاء الجلسات.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return const Scaffold(body: Center(child: Text('يجب تسجيل الدخول')));
    final devices = FirebaseFirestore.instance.collection('devices').where('uid', isEqualTo: user.uid).orderBy('lastSeenAt', descending: true);
    return Scaffold(
      appBar: AppBar(title: const Text('أمان الحساب والأجهزة')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(child: ListTile(leading: const Icon(Icons.email_outlined), title: const Text('البريد الإلكتروني'), subtitle: Text(user.email ?? ''))),
          const SizedBox(height: 12),
          const Text('الأجهزة المسجلة', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
          const SizedBox(height: 8),
          StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: devices.snapshots(),
            builder: (context, snap) {
              if (snap.hasError) return const ListTile(title: Text('تعذر تحميل الأجهزة'));
              if (!snap.hasData) return const Center(child: CircularProgressIndicator());
              if (snap.data!.docs.isEmpty) return const ListTile(title: Text('لا توجد أجهزة مسجلة بعد.'));
              return Column(children: snap.data!.docs.map((d) {
                final x = d.data();
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    leading: const Icon(Icons.phone_android),
                    title: Text(x['platform']?.toString() ?? 'جهاز'),
                    subtitle: Text('آخر ظهور: ${_date(x['lastSeenAt'])}'),
                    trailing: const Icon(Icons.check_circle_outline),
                  ),
                );
              }).toList());
            },
          ),
          const SizedBox(height: 12),
          ListTile(
            leading: const Icon(Icons.lock_outline),
            title: const Text('تغيير كلمة المرور'),
            trailing: const Icon(Icons.chevron_left),
            onTap: () => context.push('/change-password'),
          ),
          ListTile(
            leading: const Icon(Icons.logout),
            title: const Text('تسجيل الخروج من كل الأجهزة التانية'),
            subtitle: const Text('يفضل الجهاز الحالي داخل، وكل الأجهزة الأخرى تخرج فورًا.'),
            trailing: _busy
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.chevron_left),
            onTap: _busy ? null : _signOutOtherDevices,
          ),
        ],
      ),
    );
  }

  static String _date(dynamic value) {
    if (value is Timestamp) return value.toDate().toLocal().toString().split('.')[0];
    return 'غير معروف';
  }
}
