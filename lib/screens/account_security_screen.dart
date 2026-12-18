import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../services/api_functions.dart';
import '../services/support_contact.dart';
import '../theme/app_theme.dart';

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
          _AccountDataCard(uid: user.uid),
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: const Icon(Icons.badge_outlined),
              title: const Text('توثيق الهوية'),
              subtitle: const Text('رفع البطاقة وجه وضهر وصورة سيلفي، والمراجعة من فريق المنصة'),
              trailing: const Icon(Icons.chevron_left),
              onTap: () => context.push('/identity-verification'),
            ),
          ),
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

/// بيانات الحساب المقفولة: الاسم ورقم الهاتف وتاريخ الميلاد (السن) للعرض فقط،
/// وأي تغيير بيتم عن طريق خدمة العملاء على واتساب بعد التأكد من صاحب الرقم.
class _AccountDataCard extends StatelessWidget {
  final String uid;
  const _AccountDataCard({required this.uid});

  static String _age(String birthDate) {
    final parts = birthDate.split('-');
    if (parts.length < 3) return '';
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2]);
    if (y == null || m == null || d == null) return '';
    final now = DateTime.now();
    var age = now.year - y;
    if (now.month < m || (now.month == m && now.day < d)) age--;
    return age > 0 ? '$age سنة' : '';
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance.collection('users').doc(uid).snapshots(),
      builder: (context, snap) {
        final data = snap.data?.data() ?? const <String, dynamic>{};
        final name = (data['name'] ?? '').toString().trim();
        final phone = (data['phone'] ?? '').toString().trim();
        final birth = (data['birthDate'] ?? '').toString().trim();
        final age = _age(birth);
        return Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: const [
                Icon(Icons.lock_outline, size: 18, color: AppColors.muted),
                SizedBox(width: 8),
                Text('بيانات الحساب', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
              ]),
              const SizedBox(height: 10),
              _row('الاسم', name.isEmpty ? 'غير مسجل' : name),
              _row('رقم الهاتف', phone.isEmpty ? 'غير مسجل' : phone, ltr: true),
              _row('السن', age.isEmpty ? 'غير مسجل' : age),
              const SizedBox(height: 10),
              const Text(
                'لا يمكن تغيير الاسم أو رقم الهاتف أو السن من التطبيق. التغيير عن طريق خدمة العملاء على واتساب بعد التأكد من صاحب الرقم.',
                style: TextStyle(fontSize: 12, color: AppColors.muted, height: 1.7),
              ),
              const SizedBox(height: 10),
              const SupportWhatsAppButton(
                message: 'مرحبًا، عايز أغيّر الاسم أو رقم الهاتف أو السن في حسابي على فهمت.',
              ),
            ]),
          ),
        );
      },
    );
  }

  Widget _row(String label, String value, {bool ltr = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(children: [
        SizedBox(
          width: 92,
          child: Text(label, style: const TextStyle(fontSize: 12.5, color: AppColors.muted, fontWeight: FontWeight.w700)),
        ),
        Expanded(
          child: Text(
            value,
            textDirection: ltr ? TextDirection.ltr : null,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
          ),
        ),
        const Icon(Icons.lock_outline, size: 15, color: AppColors.muted),
      ]),
    );
  }
}
