import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api_functions.dart';
import 'otp_result.dart';
import 'wa_otp_link.dart';

/// رقم بوت واتساب المعتمد للمنصة (يُستخدم فقط لو السيرفر ما رجّعش bot).
const String kWaBotNumber = '201203867635';

/// الكلمة الجاهزة في رسالة واتساب: «كود» لمسار كلمة المرور، «كود تحقق» لتوثيق الرقم.
const String kWaWordPassword = 'كود';
const String kWaWordVerify = 'كود تحقق';

class WaLaunchResult {
  final bool launched;
  final String? error;
  final int expiresInSeconds;
  final String maskedPhone;
  const WaLaunchResult({required this.launched, this.error, this.expiresInSeconds = 600, this.maskedPhone = ''});
}

class _Cached {
  final String link;
  final DateTime expires;
  final int expiresInSeconds;
  final String masked;
  _Cached(this.link, this.expires, this.expiresInSeconds, this.masked);
}

final Map<String, _Cached> _cache = {};

/// أرقام فقط بكود الدولة وبدون + وبدون صفر البداية (نفس صيغة السيرفر). مصر افتراضي.
String normalizePhoneDigits(String raw) {
  var d = raw.replaceAll(RegExp(r'[^\d]'), '');
  if (d.startsWith('00')) d = d.substring(2);
  if (d.isEmpty) return '';
  if (d.startsWith('0')) return '20${d.replaceFirst(RegExp(r'^0+'), '')}';
  if (d.length == 10 && d.startsWith('1')) return '20$d';
  return d;
}

/// رقم المستخدم الحالي من users/{uid} (phone أو phoneNumber) أو من حساب Firebase.
Future<String> currentUserPhoneDigits() async {
  final user = FirebaseAuth.instance.currentUser;
  if (user == null) return '';
  var raw = user.phoneNumber ?? '';
  try {
    final snap = await FirebaseFirestore.instance.collection('users').doc(user.uid).get().timeout(const Duration(seconds: 6));
    final d = snap.data() ?? const <String, dynamic>{};
    final p = (d['phone'] ?? d['phoneNumber'] ?? '').toString();
    if (p.trim().isNotEmpty) raw = p;
  } catch (_) {}
  return normalizePhoneDigits(raw);
}

String fallbackWaLink(String bot, String word) => 'https://wa.me/$bot?text=${Uri.encodeComponent(word)}';

/// يفتح واتساب برسالة جاهزة: رابط wa-otp/start (فيه توكن) أولًا، وfallback على sendWhatsappOtp inbound
/// ثم wa.me/<bot>?text=<word>. مفيش «إرسال كود» على الموبايل: المستخدم هو اللي يبعت الرسالة والبوت يرد.
Future<WaLaunchResult> launchWhatsappVerify({required String phone, required String purpose, required String word}) async {
  final key = '$phone|$purpose';
  var c = _cache[key];
  if (c != null && DateTime.now().isAfter(c.expires)) c = null;
  String link = c?.link ?? '';
  var exp = c?.expiresInSeconds ?? 600;
  var masked = c?.masked ?? '';
  if (link.isEmpty) {
    final r = await startWaOtp(phone: phone, purpose: purpose);
    if (r.ok) {
      link = r.link;
      exp = r.expiresInSeconds;
      masked = r.maskedPhone;
      _cache[key] = _Cached(link, DateTime.now().add(Duration(seconds: exp - 15)), exp, masked);
    } else if (r.rateLimited) {
      return WaLaunchResult(launched: false, error: r.error ?? 'طلبت روابط كتير في آخر ساعة. جرّب بعد شوية.');
    } else {
      // fallback: sendWhatsappOtp (inbound) ثم رابط بنبنيه بنفسنا بالكلمة الجاهزة.
      var bot = kWaBotNumber;
      try {
        final f = await HttpsCallable('sendWhatsappOtp').call<Map<String, dynamic>>({'phone': phone, 'purpose': purpose == 'register' ? 'register' : 'verify', 'mode': 'inbound'});
        final res = interpretOtpSend(Map<String, dynamic>.from(f.data), kind: OtpKind.whatsapp);
        if (res.outcome == OtpOutcome.notConfirmed) {
          return const WaLaunchResult(launched: false, error: 'تعذر تجهيز الكود. أعد المحاولة بعد دقيقة.');
        }
        final b = (f.data['bot'] ?? '').toString();
        if (b.isNotEmpty) bot = b;
        exp = f.data['expiresInSeconds'] is num ? (f.data['expiresInSeconds'] as num).toInt() : 300;
      } on FirebaseFunctionsException catch (e) {
        final w = parseWaitSeconds(details: e.details, message: e.message);
        return WaLaunchResult(launched: false, error: w != null ? 'استنى $w ثانية وجرّب تاني.' : (e.message ?? 'تعذر تجهيز الكود.'));
      } catch (e) {
        return WaLaunchResult(launched: false, error: 'تعذر تجهيز الكود: $e');
      }
      link = fallbackWaLink(bot, word);
    }
  }
  final ok = await launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication);
  if (!ok) return WaLaunchResult(launched: false, error: 'تعذر فتح واتساب. افتح هذا الرابط يدويًا: $link');
  return WaLaunchResult(launched: true, expiresInSeconds: exp, maskedPhone: masked);
}
