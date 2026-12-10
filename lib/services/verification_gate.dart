import 'package:flutter/material.dart';

import '../screens/identity_verification_screen.dart';
import '../screens/verify_phone_screen.dart';
import '../theme/app_theme.dart';
import 'api_functions.dart';
import 'app_navigator.dart';

/// بوابة التحقق: السيرفر بيرفض أي خدمة خاصة بالحساب لما الرقم أو الهوية مش موثقين،
/// وبيرجّع رسالة عربية واضحة. هنا بنوقف العملية ونوجّه المستخدم للتوثيق.
class VerificationGate {
  static bool _showing = false;

  /// يعرض حوار التوثيق لو الخطأ من بوابة التحقق. يرجع true لو اتعالج.
  static Future<bool> handle(FirebaseFunctionsException e) async {
    final kind = verificationGateKind(e);
    if (kind == null) return false;
    final nav = appNavigatorKey.currentState;
    if (nav == null) return true;
    if (_showing) return true;
    _showing = true;
    final isPhone = kind == 'phone';
    final message = (e.message ?? '').trim();
    try {
      final go = await showDialog<bool>(
        context: nav.context,
        builder: (ctx) => AlertDialog(
          title: Text(isPhone ? 'توثيق رقم الهاتف مطلوب' : 'توثيق الهوية مطلوب'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                message.isEmpty
                    ? (isPhone
                        ? 'لازم توثّق رقم هاتفك الأول عشان تقدر تستخدم خدمات الحساب.'
                        : 'لازم توثّق هويتك الأول عشان تقدر تستخدم خدمات الحساب.')
                    : message,
                style: const TextStyle(height: 1.7),
              ),
              const SizedBox(height: 10),
              Text(
                isPhone
                    ? 'التوثيق بيتم من نفس الرقم عن طريق كود واتساب.'
                    : 'التوثيق برفع صورة البطاقة (وجه وضهر) وصورة سيلفي، وبيراجعها فريق المنصة.',
                style: const TextStyle(fontSize: 12, color: AppColors.muted, height: 1.6),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('لاحقًا')),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(isPhone ? 'توثيق الرقم' : 'توثيق الهوية')),
          ],
        ),
      );
      if (go == true) {
        nav.push(MaterialPageRoute(builder: (_) => isPhone ? const VerifyPhoneScreen() : const IdentityVerificationScreen()));
      }
    } finally {
      _showing = false;
    }
    return true;
  }

  /// يربط البوابة بكل استدعاءات السيرفر (بيتنادى من main).
  static void install() {
    HttpsCallable.onVerificationRequired = (e) {
      handle(e);
    };
  }
}
