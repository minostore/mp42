import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'wa_verify.dart' show kWaBotNumber;

/// رقم خدمة العملاء على واتساب = رقم بوت المنصة المعتمد (201203867635).
/// التغيير في بيانات الحساب (الاسم/الهاتف/السن) بيتم عن طريقه بعد التأكد من صاحب الرقم.
const String kSupportWhatsApp = kWaBotNumber;

/// الرسالة الافتراضية اللي بتتفتح في واتساب.
const String kSupportDefaultMessage = 'مرحبًا، محتاج مساعدة في حسابي على فهمت.';

/// يفتح واتساب على رقم خدمة العملاء برسالة جاهزة.
Future<bool> openSupportWhatsApp(BuildContext context, {String message = kSupportDefaultMessage}) async {
  final uri = Uri.parse('https://wa.me/$kSupportWhatsApp?text=${Uri.encodeComponent(message)}');
  var ok = false;
  try {
    ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    ok = false;
  }
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('تعذر فتح واتساب على الجهاز. جرّب تفتحه وتبعت رسالة على رقم الدعم $kSupportWhatsApp.')),
    );
  }
  return ok;
}

/// زر موحّد: «التغيير عن طريق خدمة العملاء على واتساب».
class SupportWhatsAppButton extends StatelessWidget {
  final String message;
  final String label;
  const SupportWhatsAppButton({
    super.key,
    this.message = kSupportDefaultMessage,
    this.label = 'التغيير عن طريق خدمة العملاء على واتساب',
  });

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: () => openSupportWhatsApp(context, message: message),
      icon: const Icon(Icons.chat_bubble_outline, size: 18),
      label: Text(label, textAlign: TextAlign.center),
    );
  }
}
