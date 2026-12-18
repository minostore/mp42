import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

/// نتيجة POST /api/auth/wa-otp/start: رابط واتساب فيه التوكن جاهز (الرسالة تتبعت والبوت يرد بالكود).
class WaOtpLink {
  final bool ok;
  final String link;
  final int expiresInSeconds;
  final String maskedPhone;

  /// رسالة خطأ جاهزة للعرض (من السيرفر لو موجودة).
  final String? error;

  /// 429: السيرفر رفض لأن الحد (3 في الساعة للرقم) خلص، فمش هنعمل fallback ونعرض الرسالة.
  final bool rateLimited;
  const WaOtpLink({required this.ok, this.link = '', this.expiresInSeconds = 600, this.maskedPhone = '', this.error, this.rateLimited = false});
}

/// الرابط لازم يكون wa.me فقط (حماية من رابط غريب في الرد).
bool isSafeWaLink(String link) {
  final u = Uri.tryParse(link);
  return u != null && u.scheme == 'https' && u.host == 'wa.me' && u.pathSegments.isNotEmpty;
}

Future<WaOtpLink> startWaOtp({required String phone, required String purpose, http.Client? client}) async {
  final c = client ?? http.Client();
  try {
    final user = FirebaseAuth.instance.currentUser;
    String? token;
    try {
      token = user == null ? null : await user.getIdToken();
    } catch (_) {}
    final res = await c
        .post(
          Uri.parse('https://www.fahemt.online/api/auth/wa-otp/start'),
          headers: {'Content-Type': 'application/json', if (token != null) 'Authorization': 'Bearer $token'},
          body: jsonEncode({'phone': phone, 'purpose': purpose}),
        )
        .timeout(const Duration(seconds: 20));
    return parseWaOtpStart(res.statusCode, res.body);
  } catch (_) {
    return const WaOtpLink(ok: false);
  } finally {
    if (client == null) c.close();
  }
}

WaOtpLink parseWaOtpStart(int status, String body) {
  dynamic j;
  try {
    j = jsonDecode(body);
  } catch (_) {}
  final m = j is Map ? j : const {};
  String? err;
  final e = m['error'];
  if (e is Map && e['message'] != null) {
    err = e['message'].toString();
  } else if (e is String && e.isNotEmpty) {
    err = e;
  } else if (m['message'] != null) {
    err = m['message'].toString();
  }
  final link = (m['link'] ?? '').toString();
  if (status >= 200 && status < 300 && m['ok'] == true && isSafeWaLink(link)) {
    final exp = m['expiresInSeconds'] is num ? (m['expiresInSeconds'] as num).toInt() : 600;
    return WaOtpLink(ok: true, link: link, expiresInSeconds: exp, maskedPhone: (m['maskedPhone'] ?? '').toString());
  }
  return WaOtpLink(ok: false, error: err, rateLimited: status == 429);
}

/// أول اقتراح تصحيح إيميل من details خطأ sendSignupEmailOtp (reason/suggestion)، أو null.
String? emailSuggestionFrom(dynamic details) {
  if (details is Map) {
    final s = (details['suggestion'] ?? '').toString().trim();
    if (s.contains('@') && s.length < 120) return s;
  }
  return null;
}
