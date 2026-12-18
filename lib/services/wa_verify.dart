import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api_functions.dart';
import 'otp_result.dart';
import 'wa_otp_link.dart';

/// رقم بوت واتساب المعتمد للمنصة (يُستخدم فقط لو السيرفر ما رجّعش bot).
const String kWaBotNumber = '201203867635';

/// الكلمة الجاهزة في رسالة واتساب: «كود» في كل المسارات (كلمة المرور والتوثيق والتسجيل).
/// البوت بيرد على أي رسالة تبدأ بـ«كود»/code/otp، والرابط اللي جاي من wa-otp/start فيه «كود <token>».
/// ممنوع «كود التحقق» بالـ«ال»: البوت بيرد بيها بالكود القديم بدل ما يولّد جديد.
const String kWaWordPassword = 'كود';
const String kWaWordVerify = 'كود';

/// نتيجة verifyWhatsappOtp بالشكل المتفق عليه: {ok, proof, phone}.
/// لو الرد جاي بشكل مختلف (مفيش proof) بنرجّع ok=false بدل ما نكسر الشاشة،
/// والشاشة بتعرض «لم يتأكد» + الطريق البديل (البريد).
class WaProof {
  final bool ok;
  final String proof;
  final String phone;
  const WaProof({required this.ok, this.proof = '', this.phone = ''});
}

WaProof parseWaProof(Map<String, dynamic>? data) {
  final m = data ?? const <String, dynamic>{};
  final proof = (m['proof'] ?? '').toString().trim();
  final confirmed = proof.isNotEmpty && m['ok'] != false;
  return WaProof(
    ok: confirmed,
    proof: confirmed ? proof : '',
    phone: confirmed ? normalizePhoneDigits((m['phone'] ?? '').toString()) : '',
  );
}

class WaLaunchResult {
  final bool launched;
  final String? error;
  final int expiresInSeconds;
  final String maskedPhone;
  const WaLaunchResult({required this.launched, this.error, this.expiresInSeconds = 600, this.maskedPhone = ''});
}

class _Cached {
  final String link;
  final DateTime created;
  final DateTime expires;
  final int expiresInSeconds;
  final String masked;
  _Cached(this.link, this.created, this.expires, this.expiresInSeconds, this.masked);
}

final Map<String, _Cached> _cache = {};

/// توكن wa-otp/start استخدام واحد: بنعيد استخدام الرابط فقط لمدة قصيرة (ضغطة مكررة)،
/// وبعد أي محاولة تحقق (ناجحة أو فاشلة) بنبطّل الكاش علشان الضغطة الجديدة تجيب توكن جديد.
const Duration kWaOtpReuseWindow = Duration(seconds: 90);

void clearWaOtpCache({String? phone, String? purpose}) {
  if (phone == null && purpose == null) { _cache.clear(); return; }
  final keys = _cache.keys
      .where((k) => (phone == null || k.startsWith('$phone|')) && (purpose == null || k.endsWith('|$purpose')))
      .toList();
  for (final k in keys) { _cache.remove(k); }
}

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

/// purpose المعتمد: «password» لمسار كلمة المرور، «verify» لتوثيق الرقم، «register» للتسجيل.
/// لو السيرفر رفض «password» كأنه purpose مش مدعوم، بنجرّب «login» (زي ما web طلب).
Future<WaOtpLink> _startOtpWithFallback({required String phone, required String purpose}) async {
  final r = await startWaOtp(phone: phone, purpose: purpose);
  if (r.ok || r.rateLimited) return r;
  if (purpose == 'password' && _looksUnsupportedPurpose(r.error)) {
    return startWaOtp(phone: phone, purpose: 'login');
  }
  return r;
}

bool _looksUnsupportedPurpose(String? error) {
  final s = (error ?? '').toLowerCase();
  if (s.isEmpty) return false;
  return s.contains('purpose') ||
      s.contains('unsupported') ||
      s.contains('invalid-argument') ||
      s.contains('غير مدعوم');
}

/// يفتح واتساب برسالة جاهزة: رابط wa-otp/start (فيه توكن) أولًا، وfallback على sendWhatsappOtp inbound
/// ثم wa.me/<bot>?text=<word>. مفيش «إرسال كود» على الموبايل: المستخدم هو اللي يبعت الرسالة والبوت يرد.
Future<WaLaunchResult> launchWhatsappVerify({required String phone, required String purpose, required String word}) async {
  final key = '$phone|$purpose';
  var c = _cache[key];
  if (c != null && (DateTime.now().isAfter(c.expires) || DateTime.now().difference(c.created) > kWaOtpReuseWindow)) c = null;
  String link = c?.link ?? '';
  var exp = c?.expiresInSeconds ?? 600;
  var masked = c?.masked ?? '';
  if (link.isEmpty) {
    final r = await _startOtpWithFallback(phone: phone, purpose: purpose);
    if (r.ok) {
      link = r.link;
      exp = r.expiresInSeconds;
      masked = r.maskedPhone;
      _cache[key] = _Cached(link, DateTime.now(), DateTime.now().add(Duration(seconds: exp - 15)), exp, masked);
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
