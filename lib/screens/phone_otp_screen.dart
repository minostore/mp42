import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/api_functions.dart';
import '../services/otp_result.dart';
import '../services/wa_otp_link.dart';
import '../theme/app_theme.dart';

/// التحقق من رقم الواتساب عند التسجيل. يرجع (عبر Navigator.pop) نص الإثبات proof عند النجاح، أو null عند الإلغاء.
class PhoneOtpScreen extends StatefulWidget {
  /// رقم دولي كامل بدون + وبدون صفر محلي، مثال 201012345678
  final String phone;
  const PhoneOtpScreen({super.key, required this.phone});
  @override
  State<PhoneOtpScreen> createState() => _PhoneOtpScreenState();
}

class _PhoneOtpScreenState extends State<PhoneOtpScreen> {
  final _code = TextEditingController();
  String _bot = '';
  bool _busy = false;
  bool _asked = false;
  bool _exists = false;
  String? _error;
  String? _info;
  int _cool = 0;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    _code.dispose();
    super.dispose();
  }

  String _msg(Object e) {
    if (e is FirebaseFunctionsException) {
      if (e.code == 'resource-exhausted') {
        final w = parseWaitSeconds(details: e.details, message: e.message);
        return w != null ? 'محاولات كثيرة. جرّب تاني بعد $w ثانية.' : (e.message ?? 'محاولات كثيرة، انتظر قليلًا ثم أعد المحاولة.');
      }
      return e.message ?? e.code;
    }
    return e.toString();
  }

  /// السيرفر بيفرض 60 ثانية بين الإرسالات.
  static const int _resendGap = kOtpResendSeconds;
  String _lastMode = 'inbound';

  void _startCooldown([int? seconds]) {
    _timer?.cancel();
    setState(() => _cool = seconds ?? _resendGap);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) { t.cancel(); return; }
      setState(() => _cool = _cool > 0 ? _cool - 1 : 0);
      if (_cool == 0) t.cancel();
    });
  }

  String _waLink = '';
  DateTime? _waLinkExpires;

  /// المسار الأساسي: رابط واتساب جاهز فيه توكن (wa-otp/start)، وfallback على sendWhatsappOtp inbound.
  Future<void> _openWhatsapp() async {
    if (_busy) return;
    setState(() { _busy = true; _error = null; _info = null; });
    try {
      var link = (_waLink.isNotEmpty && _waLinkExpires != null && DateTime.now().isBefore(_waLinkExpires!)) ? _waLink : '';
      if (link.isEmpty) {
        final r = await startWaOtp(phone: widget.phone, purpose: 'register');
        if (r.ok) {
          link = r.link;
          _waLink = r.link;
          _waLinkExpires = DateTime.now().add(Duration(seconds: r.expiresInSeconds - 15));
          _info = 'ابعت الرسالة الجاهزة في واتساب والبوت يرد بكود من 6 أرقام. الكود صالح ${(r.expiresInSeconds / 60).round()} دقائق.';
        } else if (r.rateLimited) {
          if (mounted) setState(() => _error = r.error ?? 'طلبت روابط كتير في آخر ساعة. جرّب بعد شوية.');
          return;
        } else {
          final f = await FirebaseFunctions.instanceFor(region: 'us-central1')
              .httpsCallable('sendWhatsappOtp')
              .call<Map<String, dynamic>>({'phone': widget.phone, 'purpose': 'register', 'mode': 'inbound'});
          final res = interpretOtpSend(Map<String, dynamic>.from(f.data), kind: OtpKind.whatsapp);
          if (res.outcome == OtpOutcome.notConfirmed) throw Exception('تعذر تجهيز الكود. أعد المحاولة بعد دقيقة.');
          _exists = f.data['exists'] == true;
          final bot = (f.data['bot'] ?? '').toString();
          _bot = bot.isNotEmpty ? bot : '201203867635';
          link = 'https://wa.me/$_bot?text=${Uri.encodeComponent('كود التحقق')}';
          _info = res.message;
        }
      }
      _asked = true;
      final ok = await launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication);
      if (!ok && mounted) setState(() => _error = 'تعذر فتح واتساب. افتح هذا الرابط يدويًا: $link');
    } catch (e) {
      if (mounted) setState(() => _error = _msg(e));
      _syncWait(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// مسار بديل: البوت يرسل الكود إلى الرقم مباشرة.
  Future<void> _sendCode() async {
    if (_busy || _cool > 0) return;
    setState(() { _busy = true; _error = null; _info = null; });
    try {
      final r = await FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('sendWhatsappOtp')
          .call<Map<String, dynamic>>({'phone': widget.phone, 'purpose': 'register', 'mode': 'send'});
      final res = interpretOtpSend(Map<String, dynamic>.from(r.data), kind: OtpKind.whatsapp);
      _lastMode = 'send';
      _exists = r.data['exists'] == true;
      if (res.confirmed) {
        _asked = true;
        _startCooldown();
        if (mounted) setState(() => _info = res.message);
      } else if (mounted) {
        setState(() { _info = null; _error = res.message; });
      }
    } catch (e) {
      if (mounted) setState(() => _error = '${_msg(e)}\nجرّب زر «افتح واتساب وأرسل الرسالة».');
      _syncWait(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _syncWait(Object e) {
    if (e is FirebaseFunctionsException && e.code == 'resource-exhausted') {
      final w = parseWaitSeconds(details: e.details, message: e.message);
      if (w != null && w > 0 && mounted) _startCooldown(w);
    }
  }

  Future<void> _verify() async {
    final code = _code.text.trim();
    if (code.length != 6) { setState(() => _error = 'اكتب الكود المكوّن من 6 أرقام'); return; }
    setState(() { _busy = true; _error = null; });
    try {
      final r = await FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('verifyWhatsappOtp')
          .call<Map<String, dynamic>>({'phone': widget.phone, 'code': code});
      final d = r.data;
      if (d['uid'] != null && d['uid'].toString().isNotEmpty) {
        if (mounted) setState(() => _error = 'هذا الرقم مسجّل بحساب موجود بالفعل. سجّل الدخول بدل إنشاء حساب جديد.');
        return;
      }
      final proof = (d['proof'] ?? '').toString();
      if (proof.isEmpty) throw Exception('لم يصل إثبات التحقق من الخادم');
      if (mounted) Navigator.of(context).pop(proof);
    } catch (e) {
      if (mounted) setState(() => _error = _msg(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('التحقق من رقم الواتساب')),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(20), children: [
          const Icon(Icons.sms_outlined, size: 56, color: AppColors.primaryDark),
          const SizedBox(height: 12),
          Text('للتأكد أن الرقم +${widget.phone} لك، سنتحقق منه عبر واتساب.', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800, height: 1.6)),
          const SizedBox(height: 18),
          ElevatedButton.icon(
            onPressed: (_busy || _cool > 0) ? null : _openWhatsapp,
            icon: const Icon(Icons.chat),
            label: Text(_cool > 0 ? 'أعد المحاولة بعد $_cool ث' : 'افتح واتساب وابعت كود تحقق'),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: (_busy || _cool > 0) ? null : _sendCode,
            child: Text(_cool > 0
                ? 'إعادة إرسال الكود بعد $_cool ثانية'
                : (_asked ? 'إعادة إرسال الكود على واتساب' : 'جرّب إرسال الكود مباشرة (ممكن ما يوصلش)')),
          ),
          if (_info != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_info!, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.muted, height: 1.6))),
          if (_exists)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('الرقم ده مسجّل بالفعل على فهمت. لو هو حسابك ارجع وسجّل الدخول بدل إنشاء حساب جديد.',
                  textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFB45309), fontWeight: FontWeight.w700, height: 1.6)),
            ),
          if (_asked) ...[
            const SizedBox(height: 14),
            TextField(
              controller: _code,
              keyboardType: TextInputType.number,
              textAlign: TextAlign.center,
              maxLength: 6,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              style: const TextStyle(fontSize: 24, letterSpacing: 8, fontWeight: FontWeight.w900),
              decoration: const InputDecoration(labelText: 'كود التحقق'),
            ),
            const SizedBox(height: 8),
            ElevatedButton(
              onPressed: _busy ? null : _verify,
              child: _busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Text('تأكيد'),
            ),
          ],
          if (_error != null)
            Container(
              margin: const EdgeInsets.only(top: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: const Color(0xFFFEF2F2), borderRadius: BorderRadius.circular(12)),
              child: Text(_error!, style: const TextStyle(color: Color(0xFFB91C1C), fontWeight: FontWeight.w700)),
            ),
          const SizedBox(height: 8),
          TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(), child: const Text('رجوع')),
        ]),
      ),
    );
  }
}
