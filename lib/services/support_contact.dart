import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'wa_verify.dart' show kWaBotNumber;

/// رقم خدمة العملاء على واتساب بيتقرأ من إعداد السيرفر (settings/app) وبيتغيّر من مكان واحد
/// من غير إعادة بناء التطبيق. لو الإعداد مش موجود، بنرجع لرقم بوت المنصة المعتمد.
/// الحقول المقروءة بالترتيب: supportWhatsApp ثم supportPhone ثم whatsappNumber.
const String kSupportFallbackWhatsApp = kWaBotNumber;

/// الرسالة الافتراضية اللي بتتفتح في واتساب.
const String kSupportDefaultMessage = 'مرحبًا، محتاج مساعدة في حسابي على فهمت.';

class SupportContact {
  SupportContact._();

  static String _cached = '';
  static DateTime? _cachedAt;
  static const Duration _ttl = Duration(minutes: 10);

  /// الرقم بصيغة دولية أرقام فقط (مثال: 201011068542).
  static String normalize(String raw) {
    var digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return '';
    if (digits.startsWith('00')) digits = digits.substring(2);
    if (digits.startsWith('0')) {
      digits = '20${digits.substring(1)}';
    } else if (digits.length == 10 && digits.startsWith('1')) {
      // رقم مصري محلي من غير صفر بادئ
      digits = '20$digits';
    }
    return digits;
  }

  /// رقم الدعم الحالي. الكاش 10 دقايق عشان تغيير الإعداد يوصل من غير إعادة تثبيت.
  static Future<String> number({bool force = false}) async {
    final now = DateTime.now();
    if (!force && _cached.isNotEmpty && _cachedAt != null && now.difference(_cachedAt!) < _ttl) return _cached;
    var fromServer = '';
    try {
      final snap = await FirebaseFirestore.instance
          .collection('settings')
          .doc('app')
          .get()
          .timeout(const Duration(seconds: 5));
      final data = snap.data() ?? const <String, dynamic>{};
      final raw = (data['supportWhatsApp'] ?? data['supportPhone'] ?? data['whatsappNumber'] ?? '').toString();
      fromServer = normalize(raw);
    } catch (_) {
      fromServer = '';
    }
    _cached = fromServer.isEmpty ? kWaBotNumber : fromServer;
    _cachedAt = now;
    return _cached;
  }
}

/// يفتح واتساب على رقم خدمة العملاء برسالة جاهزة.
Future<bool> openSupportWhatsApp(BuildContext context, {String message = kSupportDefaultMessage}) async {
  final number = await SupportContact.number();
  final uri = Uri.parse('https://wa.me/$number?text=${Uri.encodeComponent(message)}');
  var ok = false;
  try {
    ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    ok = false;
  }
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('تعذر فتح واتساب على الجهاز. جرّب تفتحه وتبعت رسالة على رقم الدعم $number.')),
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
