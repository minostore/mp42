import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../services/owner_profile_service.dart';
import '../theme/app_theme.dart';

/// تعديل اسم المالك: تظهر للمالك بس، وبتطلب كلمة المرور الأول (زي تسجيل الخروج من كل الأجهزة)،
/// وبعد كده بتنادي updateOwnerName على السيرفر.
class EditOwnerNameScreen extends StatefulWidget {
  const EditOwnerNameScreen({super.key, this.currentName = ''});

  final String currentName;

  @override
  State<EditOwnerNameScreen> createState() => _EditOwnerNameScreenState();
}

class _EditOwnerNameScreenState extends State<EditOwnerNameScreen> {
  late final TextEditingController _name = TextEditingController(text: widget.currentName);
  bool _saving = false;
  String _saved = '';

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  /// تأكيد كلمة المرور قبل التعديل: إعادة تسجيل دخول بسيطة بتحدّث auth_time.
  Future<bool> _confirmPassword() async {
    final user = FirebaseAuth.instance.currentUser;
    final email = (user?.email ?? '').trim();
    if (user == null || email.isEmpty) {
      _snack('الحساب غير مربوط ببريد إلكتروني، فلا يمكن تأكيد كلمة المرور.');
      return false;
    }
    final pass = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تأكيد كلمة المرور'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('تغيير اسم المالك بيتطلب كلمة المرور. اكتبها لتأكيد الطلب.'),
          const SizedBox(height: 12),
          TextField(
            controller: pass,
            obscureText: true,
            autofocus: true,
            textDirection: TextDirection.ltr,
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
    if (confirmed != true) return false;
    if (password.isEmpty) {
      _snack('اكتب كلمة المرور أولاً.');
      return false;
    }
    try {
      await user.reauthenticateWithCredential(EmailAuthProvider.credential(email: email, password: password));
      return true;
    } on FirebaseAuthException catch (e) {
      _snack(e.message ?? 'تعذر تأكيد كلمة المرور.');
      return false;
    } catch (_) {
      _snack('تعذر تأكيد كلمة المرور.');
      return false;
    }
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      _snack('اكتب الاسم أولاً.');
      return;
    }
    if (name == widget.currentName.trim()) {
      _snack('الاسم لم يتغير.');
      return;
    }
    final ok = await _confirmPassword();
    if (!ok) return;
    setState(() => _saving = true);
    try {
      final saved = await OwnerProfileService.updateName(name);
      if (!mounted) return;
      setState(() => _saved = saved);
      _snack('تم تحديث الاسم.');
      Navigator.pop(context, saved);
    } on OwnerNameException catch (e) {
      _snack(e.message);
    } catch (_) {
      _snack('تعذر حفظ الاسم. جرب تاني.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('تعديل اسمي')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          TextField(
            controller: _name,
            decoration: const InputDecoration(labelText: 'الاسم'),
          ),
          const SizedBox(height: 8),
          const Text(
            'الاسم بيظهر للطلاب والمفهمين في المنصة وفي التطبيق. التعديل بيتطلب كلمة المرور، وبيتم على السيرفر.',
            style: TextStyle(fontSize: 11.5, color: AppColors.muted, height: 1.6),
          ),
          if (_saved.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('آخر اسم محفوظ: $_saved', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
          ],
          const SizedBox(height: 20),
          ElevatedButton(
            onPressed: _saving ? null : _save,
            child: _saving ? const CircularProgressIndicator(strokeWidth: 2) : const Text('حفظ الاسم'),
          ),
        ],
      ),
    );
  }
}
