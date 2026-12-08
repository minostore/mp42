import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../services/api_functions.dart';
import '../services/auth_service.dart';
import '../services/otp_result.dart';
import '../services/wa_verify.dart';

/// تغيير كلمة المرور:
///  1) الطريقة العادية: كلمة المرور الحالية ثم الجديدة وتأكيدها.
///  2) لو نسي الحالية: كود تأكيد يُرسل على الإيميل أو رقم الهاتف (حسب اختياره) ثم كلمة جديدة.
class ChangePasswordScreen extends StatefulWidget {
  const ChangePasswordScreen({super.key});
  @override
  State<ChangePasswordScreen> createState() => _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends State<ChangePasswordScreen> {
  final _oldPass = TextEditingController();
  final _newPass = TextEditingController();
  final _confirm = TextEditingController();
  final _code = TextEditingController();
  bool _loading = false;
  bool _obscure = true;

  bool _forgot = false; // وضع «نسيت كلمة المرور الحالية»
  String _channel = 'email'; // email | phone
  bool _codeSent = false;
  String _sentTo = '';
  /// السيرفر بيفرض دقيقة بين طلبين.
  int _cool = 0;
  String _sentMessage = '';
  String? _sendError;
  /// رقم المستخدم اللي اتفتح عليه واتساب (مسار الهاتف).
  String _phoneDigits = '';
  /// رد الخادم جه بشكل مختلف عن المتفق عليه: منأكدش النجاح ومنعرضش شاشة مكسورة.
  bool _notConfirmed = false;
  Timer? _coolTimer;

  @override
  void dispose() {
    _oldPass.dispose();
    _newPass.dispose();
    _confirm.dispose();
    _code.dispose();
    _coolTimer?.cancel();
    super.dispose();
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  String? _validateNew() {
    if (_newPass.text.length < 6) return 'كلمة المرور يجب أن تكون 6 أحرف على الأقل';
    if (_newPass.text != _confirm.text) return 'كلمتا المرور غير متطابقتين';
    return null;
  }

  Future<void> _saveWithOld() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || (user.email ?? '').isEmpty) { _snack('يجب تسجيل الدخول أولاً'); return; }
    if (_oldPass.text.isEmpty) { _snack('اكتب كلمة المرور الحالية'); return; }
    final err = _validateNew();
    if (err != null) { _snack(err); return; }
    if (_newPass.text == _oldPass.text) { _snack('كلمة المرور الجديدة مطابقة للحالية'); return; }
    setState(() => _loading = true);
    try {
      // نتأكد من كلمة المرور الحالية أولًا
      await user.reauthenticateWithCredential(EmailAuthProvider.credential(email: user.email!, password: _oldPass.text));
      await AuthService().updatePassword(_newPass.text);
      if (!mounted) return;
      _snack('تم تغيير كلمة المرور بنجاح');
      Navigator.pop(context);
    } on FirebaseAuthException catch (e) {
      final wrong = e.code == 'wrong-password' || e.code == 'invalid-credential' || e.code == 'invalid-login-credentials';
      _snack(wrong ? 'كلمة المرور الحالية غير صحيحة' : (e.code == 'too-many-requests' ? 'محاولات كثيرة، حاول بعد قليل' : (e.message ?? 'تعذر تغيير كلمة المرور')));
    } catch (e) {
      _snack('تعذر تغيير كلمة المرور: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _startCooldown([int seconds = kOtpResendSeconds]) {
    _coolTimer?.cancel();
    setState(() => _cool = seconds);
    _coolTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) { t.cancel(); return; }
      setState(() => _cool = _cool > 0 ? _cool - 1 : 0);
      if (_cool == 0) t.cancel();
    });
  }

  /// مسار الهاتف: مفيش «إرسال كود». نفتح واتساب برسالة «كود» جاهزة والبوت يرد بالكود.
  Future<void> _openPhoneVerify() async {
    if (_loading) return;
    setState(() { _loading = true; _sendError = null; });
    try {
      final phone = await currentUserPhoneDigits();
      if (phone.isEmpty) {
        if (mounted) setState(() => _sendError = 'مفيش رقم موبايل على حسابك. استخدم البريد الإلكتروني.');
        return;
      }
      final r = await launchWhatsappVerify(phone: phone, purpose: 'password', word: kWaWordPassword);
      if (!mounted) return;
      if (r.launched) {
        setState(() {
          _phoneDigits = phone;
          _codeSent = true;
          _sentMessage = 'ابعت الرسالة الجاهزة في واتساب والبوت يرد بكود من 6 أرقام، اكتبه هنا. الكود صالح ${(r.expiresInSeconds / 60).round()} دقائق.';
        });
      } else {
        setState(() => _sendError = r.error ?? 'تعذر فتح واتساب.');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _sendCode() async {
    if (_loading || _cool > 0) return;
    setState(() { _loading = true; _sendError = null; });
    try {
      final r = await FirebaseFunctions.instanceFor(region: 'us-central1').httpsCallable('requestPasswordChangeCode').call<Map<String, dynamic>>({'channel': _channel});
      if (!mounted) return;
      // النص بيتحدد من رد السيرفر (ok + channel) مش من اختيار المستخدم.
      final res = interpretOtpSend(Map<String, dynamic>.from(r.data), kind: OtpKind.account);
      if (res.confirmed) {
        setState(() {
          _codeSent = true;
          _sentTo = res.sentTo;
          _sentMessage = res.message;
        });
        _startCooldown();
      } else {
        setState(() { _sendError = res.message; });
        _snack(res.message);
      }
    } on FirebaseFunctionsException catch (e) {
      final w = e.code == 'resource-exhausted' ? parseWaitSeconds(details: e.details, message: e.message) : null;
      if (w != null && w > 0) _startCooldown(w);
      final m = w != null ? 'استنى $w ثانية قبل ما تطلب كود جديد.' : (e.message ?? 'تعذر إرسال الكود');
      setState(() => _sendError = m);
      _snack(m);
    } catch (e) {
      _snack('تعذر إرسال الكود: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _confirmWithCode() async {
    if (_code.text.trim().length != 6) { _snack('اكتب الكود المكوّن من 6 أرقام'); return; }
    final err = _validateNew();
    if (err != null) { _snack(err); return; }
    final email = FirebaseAuth.instance.currentUser?.email ?? '';
    setState(() { _loading = true; _notConfirmed = false; });
    try {
      final Map<String, dynamic> payload;
      if (_channel == 'phone') {
        // مسار الهاتف (العقد المتفق عليه مع web):
        //   verifyWhatsappOtp {phone, code} → {ok, proof, phone}
        //   confirmPasswordChangeWithCode {newPassword, channel:'phone', phone, proof}
        final phone = _phoneDigits.isNotEmpty ? _phoneDigits : await currentUserPhoneDigits();
        if (phone.isEmpty) throw const _NotConfirmed();
        final v = await FirebaseFunctions.instanceFor(region: 'us-central1')
            .httpsCallable('verifyWhatsappOtp')
            .call<Map<String, dynamic>>({'phone': phone, 'code': _code.text.trim()});
        final p = parseWaProof(v.data);
        if (!p.ok) throw const _NotConfirmed();
        payload = <String, dynamic>{
          'newPassword': _newPass.text,
          'channel': 'phone',
          'phone': p.phone.isNotEmpty ? p.phone : phone,
          'proof': p.proof,
        };
      } else {
        payload = <String, dynamic>{'code': _code.text.trim(), 'newPassword': _newPass.text, 'channel': 'email'};
      }
      final c = await FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('confirmPasswordChangeWithCode')
          .call<Map<String, dynamic>>(payload);
      // ok:false أو رد مش واضح = مش متأكدين إن كلمة المرور اتغيرت.
      if (c.data['ok'] == false) throw const _NotConfirmed();
      // التوكن استخدام واحد: بنبطّل الكاش بعد أي محاولة تحقق.
      clearWaOtpCache(phone: _phoneDigits, purpose: 'password');
      // تغيير الباسورد من الخادم قد يُنهي الجلسة الحالية: ندخل بالكلمة الجديدة لنبقى مسجلين
      if (email.isNotEmpty) {
        try { await FirebaseAuth.instance.signInWithEmailAndPassword(email: email, password: _newPass.text); } catch (_) {}
      }
      if (!mounted) return;
      _snack('تم تغيير كلمة المرور بنجاح');
      Navigator.pop(context);
    } on _NotConfirmed {
      if (!mounted) return;
      setState(() => _notConfirmed = true);
      _snack(_channel == 'phone'
          ? 'لم يتأكد التحقق من الرقم. جرّب بالبريد الإلكتروني.'
          : 'لم يتأكد تغيير كلمة المرور. جرّب تاني.');
    } on FirebaseFunctionsException catch (e) {
      if (_channel == 'phone') {
        final mapped = _phoneErrorText(e.code);
        if (mapped != null) {
          clearWaOtpCache(phone: _phoneDigits, purpose: 'password');
          if (mounted) setState(() => _notConfirmed = true);
          _snack(mapped);
          return;
        }
      }
      _snack(e.message ?? 'تعذر تغيير كلمة المرور');
    } catch (e) {
      _snack('تعذر تغيير كلمة المرور: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _switchToEmail() {
    setState(() {
      _channel = 'email';
      _codeSent = false;
      _notConfirmed = false;
      _sendError = null;
      _sentMessage = '';
      _code.clear();
    });
  }

  /// أخطاء مسار الهاتف المعروفة من العقد (web):
  /// invalid-argument / permission-denied / failed-precondition.
  String? _phoneErrorText(String code) {
    switch (code) {
      case 'invalid-argument':
        return 'البيانات مش مقبولة: كلمة المرور 6 أحرف على الأقل والرقم لازم يكون صحيح.';
      case 'permission-denied':
        return 'الإثبات غلط أو منتهي. اطلب كود جديد من «التحقق من الرقم».';
      case 'failed-precondition':
        return 'الرقم مختلف عن المسجل في حسابك. كمّل بالبريد الإلكتروني.';
      default:
        return null;
    }
  }

  Widget _newFields() => Column(children: [
        TextField(
          controller: _newPass,
          obscureText: _obscure,
          decoration: InputDecoration(
            labelText: 'كلمة المرور الجديدة',
            suffixIcon: IconButton(onPressed: () => setState(() => _obscure = !_obscure), icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off)),
          ),
        ),
        const SizedBox(height: 14),
        TextField(controller: _confirm, obscureText: _obscure, decoration: const InputDecoration(labelText: 'تأكيد كلمة المرور الجديدة')),
      ]);

  Widget _spinner() => const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2));

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('تغيير كلمة المرور')),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: _forgot ? _forgotBody() : _normalBody(),
        ),
      );

  List<Widget> _normalBody() => [
        const Text('اكتب كلمة المرور الحالية ثم كلمة المرور الجديدة.', style: TextStyle(color: Colors.grey)),
        const SizedBox(height: 20),
        TextField(controller: _oldPass, obscureText: _obscure, decoration: const InputDecoration(labelText: 'كلمة المرور الحالية')),
        const SizedBox(height: 14),
        _newFields(),
        const SizedBox(height: 24),
        ElevatedButton(onPressed: _loading ? null : _saveWithOld, child: _loading ? _spinner() : const Text('تغيير كلمة المرور')),
        const SizedBox(height: 8),
        TextButton(
          onPressed: _loading ? null : () => setState(() => _forgot = true),
          child: const Text('لا أتذكر كلمة المرور الحالية'),
        ),
      ];

  List<Widget> _forgotBody() => [
        const Text('هنبعتلك كود تأكيد لتأكيد أنك صاحب الحساب، ثم تكتب كلمة مرور جديدة.', style: TextStyle(color: Colors.grey)),
        const SizedBox(height: 16),
        const Text('أرسل الكود على:', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'email', icon: Icon(Icons.email_outlined), label: Text('البريد الإلكتروني')),
            ButtonSegment(value: 'phone', icon: Icon(Icons.phone_outlined), label: Text('رقم الهاتف')),
          ],
          selected: {_channel},
          onSelectionChanged: _loading ? null : (v) => setState(() { _channel = v.first; _codeSent = false; _sendError = null; _notConfirmed = false; }),
        ),
        const SizedBox(height: 14),
        if (_channel == 'phone')
          ElevatedButton.icon(
            onPressed: _loading ? null : _openPhoneVerify,
            icon: const Icon(Icons.chat),
            label: _loading && !_codeSent ? _spinner() : const Text('التحقق من الرقم'),
          )
        else
          OutlinedButton(
            onPressed: (_loading || _cool > 0) ? null : _sendCode,
            child: _loading && !_codeSent
                ? _spinner()
                : Text(_cool > 0
                    ? 'إعادة إرسال الكود بعد $_cool ثانية'
                    : (_codeSent ? 'إعادة إرسال الكود' : 'إرسال الكود')),
          ),
        if (_sendError != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(_sendError!, style: const TextStyle(color: Color(0xFFB91C1C), fontWeight: FontWeight.w700, height: 1.6)),
          ),
        if (_codeSent) ...[
          const SizedBox(height: 10),
          Text(_sentMessage, style: const TextStyle(color: Colors.green, fontWeight: FontWeight.w700)),
          const SizedBox(height: 14),
          TextField(controller: _code, keyboardType: TextInputType.number, maxLength: 6, textDirection: TextDirection.ltr, decoration: const InputDecoration(labelText: 'كود التأكيد (6 أرقام)', counterText: '')),
          const SizedBox(height: 10),
          _newFields(),
          const SizedBox(height: 24),
          ElevatedButton(onPressed: _loading ? null : _confirmWithCode, child: _loading ? _spinner() : const Text('تأكيد وتغيير كلمة المرور')),
        ],
        if (_notConfirmed) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: const Color(0xFFFEF2F2), borderRadius: BorderRadius.circular(12)),
            child: Text(
              _channel == 'phone'
                  ? 'لم يتأكد التحقق من رقمك. جرّب نفس الكود تاني، ولو استمرت المشكلة غيّر الطريقة للبريد الإلكتروني وكمّل من هناك.'
                  : 'لم يتأكد تغيير كلمة المرور. جرّب تاني بعد شوية.',
              style: const TextStyle(color: Color(0xFFB91C1C), fontWeight: FontWeight.w700, height: 1.6),
            ),
          ),
          if (_channel == 'phone')
            TextButton(
              onPressed: _loading ? null : _switchToEmail,
              child: const Text('استخدم البريد الإلكتروني'),
            ),
        ],
        const SizedBox(height: 8),
        TextButton(onPressed: _loading ? null : () => setState(() { _forgot = false; _codeSent = false; _notConfirmed = false; }), child: const Text('رجوع، أتذكر كلمة المرور الحالية')),
      ];
}

/// رد الخادم جه بشكل مختلف عن المتفق عليه: منأكدش النجاح، ومنكسرش الشاشة.
class _NotConfirmed implements Exception {
  const _NotConfirmed();
}
