import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// تأكيد البريد الإلكتروني مطلوب في إجراءين بس في التطبيق:
/// استعادة كلمة المرور بالبريد، وحذف الحساب.
/// (تغيير بريد الحساب مش موجود في التطبيق أصلًا — البريد للعرض فقط؛ لو اتضاف
/// مسار لتغييره، البوابة بتتحط عليه وقتها بنفس الدالة.)
/// باقي التطبيق كله شغال من غير أي بوابة.
///
/// بيرجع true لو الإجراء مسموح، وfalse لو وقفناه (وبيعرض السبب وزر إعادة إرسال الرابط).
Future<bool> requireVerifiedEmail(BuildContext context, {required String action}) async {
  final user = FirebaseAuth.instance.currentUser;
  // مفيش جلسة: مفيش بريد نتحقق منه (استعادة كلمة المرور من شاشة الدخول مثلًا).
  if (user == null) return true;
  final email = (user.email ?? '').trim();
  if (email.isEmpty) {
    if (!context.mounted) return false;
    await _showBlocked(context, action: action, email: '', noEmail: true);
    return false;
  }
  try {
    await user.reload();
  } catch (_) {}
  final fresh = FirebaseAuth.instance.currentUser;
  if (fresh?.emailVerified == true) return true;
  if (!context.mounted) return false;
  await _showBlocked(context, action: action, email: email);
  return false;
}

/// استعادة كلمة المرور: البوابة بتتطبق بس لو الحساب المسجّل دخوله هو نفس البريد المطلوب
/// وكان بريده غير مؤكد. المستخدم المسجّل خارجه بيعمل استعادة عادي لأن رابط البريد نفسه
/// هو إثبات ملكية البريد.
Future<bool> requireVerifiedEmailForReset(BuildContext context, String email) async {
  final user = FirebaseAuth.instance.currentUser;
  if (user == null) return true;
  final mine = (user.email ?? '').trim().toLowerCase();
  final target = email.trim().toLowerCase();
  if (mine.isEmpty || mine != target) return true;
  return requireVerifiedEmail(context, action: 'استعادة كلمة المرور بالبريد');
}

Future<void> _showBlocked(BuildContext context, {required String action, required String email, bool noEmail = false}) async {
  final resend = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('تأكيد البريد الإلكتروني مطلوب'),
      content: Text(
        noEmail
            ? '$action بيتطلب بريد إلكتروني مؤكد، وحسابك مش مربوط ببريد.'
            : '$action بيتطلب بريد إلكتروني مؤكد. بريدك $email لسه مش متأكد.\n\n'
                'افتح رابط التأكيد اللي وصلك على البريد، وبعدها جرّب تاني. لو الرابط مش موجود، اضغط «إعادة إرسال رابط التأكيد».',
        style: const TextStyle(height: 1.7),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('حسنًا')),
        if (!noEmail) FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('إعادة إرسال رابط التأكيد')),
      ],
    ),
  );
  if (resend == true) {
    try {
      await FirebaseAuth.instance.currentUser?.sendEmailVerification();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('بعتنالك رابط تأكيد جديد. افتحه وبعدها جرّب تاني.')));
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر إرسال رابط التأكيد: $e')));
      }
    }
  }
}

/// سطر حالة للعرض في الشاشات التلاتة (اختياري): بيوضح إن البريد مؤكد أو لأ.
class EmailVerificationNotice extends StatelessWidget {
  const EmailVerificationNotice({super.key, required this.action});

  final String action;

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || user.emailVerified) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: const Color(0xFFFFF4E5), borderRadius: BorderRadius.circular(10)),
      child: Text(
        'بريدك مش مؤكد. $action محتاج بريد مؤكد — افتح رابط التأكيد اللي وصلك.',
        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF6B4E00), height: 1.6),
      ),
    );
  }
}

/// لون تحذيري موحد للحالات اللي فيها بوابة.
const Color kVerificationWarn = AppColors.accent;
