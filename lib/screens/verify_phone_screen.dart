import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/api_functions.dart';
import '../services/otp_result.dart';
import '../services/wa_verify.dart';
import '../theme/app_theme.dart';

/// توثيق رقم الموبايل من إعدادات الحساب: «التحقق من الرقم» يفتح واتساب برسالة «كود تحقق» جاهزة،
/// والبوت يرد بالكود. بعد كتابته: verifyWhatsappOtp ثم markPhoneVerified.
class VerifyPhoneScreen extends StatefulWidget {
  const VerifyPhoneScreen({super.key});
  @override
  State<VerifyPhoneScreen> createState() => _VerifyPhoneScreenState();
}

class _VerifyPhoneScreenState extends State<VerifyPhoneScreen> {
  final _code = TextEditingController();
  String _phone = '';
  bool _loadingPhone = true;
  bool _busy = false;
  bool _asked = false;
  bool _done = false;
  String? _info;
  String? _error;

  @override
  void initState() {
    super.initState();
    currentUserPhoneDigits().then((p) {
      if (mounted) setState(() { _phone = p; _loadingPhone = false; });
    });
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  String _msg(Object e) {
    if (e is FirebaseFunctionsException) {
      if (e.code == 'resource-exhausted') {
        final w = parseWaitSeconds(details: e.details, message: e.message);
        return w != null ? 'محاولات كثيرة. جرّب تاني بعد $w ثانية.' : (e.message ?? 'محاولات كثيرة، انتظر قليلًا.');
      }
      return e.message ?? e.code;
    }
    return e.toString();
  }

  Future<void> _open() async {
    if (_busy || _phone.isEmpty) return;
    setState(() { _busy = true; _error = null; });
    final r = await launchWhatsappVerify(phone: _phone, purpose: 'verify', word: kWaWordVerify);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (r.launched) {
        _asked = true;
        _info = 'ابعت الرسالة الجاهزة في واتساب من نفس الرقم والبوت يرد بكود من 6 أرقام، اكتبه هنا. الكود صالح ${(r.expiresInSeconds / 60).round()} دقائق.';
      } else {
        _error = r.error ?? 'تعذر فتح واتساب.';
      }
    });
  }

  Future<void> _confirm() async {
    final code = _code.text.trim();
    if (code.length != 6) { setState(() => _error = 'اكتب الكود المكوّن من 6 أرقام'); return; }
    setState(() { _busy = true; _error = null; });
    try {
      final fn = (String n) => HttpsCallable(n);
      final v = await fn('verifyWhatsappOtp').call<Map<String, dynamic>>({'phone': _phone, 'code': code});
      final proof = (v.data['proof'] ?? '').toString();
      if (proof.isEmpty) throw Exception('لم يصل إثبات التحقق من الخادم');
      final m = await fn('markPhoneVerified').call<Map<String, dynamic>>({'phone': _phone, 'proof': proof});
      if (m.data['ok'] == false) throw Exception('لم يتم تسجيل التوثيق على حسابك. حاول تاني.');
      if (mounted) setState(() { _done = true; _info = 'تم توثيق رقم الموبايل.'; });
    } catch (e) {
      if (mounted) setState(() => _error = _msg(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('توثيق رقم الموبايل')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        const Icon(Icons.verified_user_outlined, size: 56, color: AppColors.primaryDark),
        const SizedBox(height: 12),
        if (_loadingPhone)
          const Center(child: CircularProgressIndicator())
        else if (_phone.isEmpty)
          const Text('مفيش رقم موبايل على حسابك. أضف رقمك من تعديل الملف الشخصي الأول.', textAlign: TextAlign.center, style: TextStyle(height: 1.6))
        else ...[
          Text('رقمك: +$_phone', textAlign: TextAlign.center, textDirection: TextDirection.ltr, style: const TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 16),
          if (!_done)
            ElevatedButton.icon(
              onPressed: _busy ? null : _open,
              icon: const Icon(Icons.chat),
              label: const Text('التحقق من الرقم'),
              style: ElevatedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
            ),
          if (_asked && !_done) ...[
            const SizedBox(height: 14),
            TextField(
              controller: _code,
              keyboardType: TextInputType.number,
              textAlign: TextAlign.center,
              maxLength: 6,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              style: const TextStyle(fontSize: 24, letterSpacing: 8, fontWeight: FontWeight.w900),
              decoration: const InputDecoration(labelText: 'كود التحقق', counterText: ''),
            ),
            const SizedBox(height: 8),
            ElevatedButton(
              onPressed: _busy ? null : _confirm,
              child: _busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Text('تأكيد'),
            ),
          ],
        ],
        if (_info != null)
          Padding(padding: const EdgeInsets.only(top: 12), child: Text(_info!, textAlign: TextAlign.center, style: TextStyle(color: _done ? const Color(0xFF16A34A) : AppColors.muted, fontWeight: _done ? FontWeight.w800 : FontWeight.w400, height: 1.6))),
        if (_error != null)
          Container(
            margin: const EdgeInsets.only(top: 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: const Color(0xFFFEF2F2), borderRadius: BorderRadius.circular(12)),
            child: Text(_error!, style: const TextStyle(color: Color(0xFFB91C1C), fontWeight: FontWeight.w700)),
          ),
      ]),
    );
  }
}
