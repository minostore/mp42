import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/api_functions.dart';
import '../theme/app_theme.dart';

/// بيانات نموذج التسجيل التي تُجمع قبل التوثيق. لا يُكتب أي حساب في قاعدة البيانات
/// قبل توثيق الهاتف والإيميل معًا.
class SignupDraft {
  final String firstName;
  final String lastName;
  final String email;
  /// الرقم بصيغة دولية بدون + وبدون صفر محلي (مثال: 201012345678)
  final String phoneDigits;
  final String phoneDisplay;
  final String password;
  final String role;
  final String gender;
  final String birthDate;

  const SignupDraft({
    required this.firstName,
    required this.lastName,
    required this.email,
    required this.phoneDigits,
    required this.phoneDisplay,
    required this.password,
    required this.role,
    required this.gender,
    required this.birthDate,
  });

  String get fullName => '$firstName $lastName'.trim();
}

/// صفحة توثيق الحساب: كود الهاتف (واتساب) + كود الإيميل.
/// الحساب لا يُنشأ إلا بعد توثيق الاثنين، وبعدها يظهر «تم انشاء الحساب بنجاح» ويدخل المستخدم حسابه.
class SignupVerifyScreen extends StatefulWidget {
  final SignupDraft draft;

  /// تُعطَّل في الاختبارات حتى لا تُرسل أكواد حقيقية.
  final bool autoSend;

  const SignupVerifyScreen({super.key, required this.draft, this.autoSend = true});

  @override
  State<SignupVerifyScreen> createState() => _SignupVerifyScreenState();
}

class _SignupVerifyScreenState extends State<SignupVerifyScreen> {
  final _phoneCode = TextEditingController();
  final _emailCode = TextEditingController();

  String _bot = '';
  String _phoneProof = '';
  String _emailProof = '';
  bool _phoneVerified = false;
  bool _emailVerified = false;

  bool _sendingPhone = false;
  bool _sendingEmail = false;
  bool _phoneBusy = false;
  bool _emailBusy = false;
  int _phoneCool = 0;
  int _emailCool = 0;
  Timer? _phoneTimer;
  Timer? _emailTimer;

  String? _phoneInfo;
  String? _emailInfo;
  String? _phoneError;
  String? _emailError;

  bool _creating = false;
  bool _done = false;
  String? _createError;

  @override
  void initState() {
    super.initState();
    if (widget.autoSend) {
      _sendPhoneCode();
      _sendEmailCode();
    }
  }

  @override
  void dispose() {
    _phoneTimer?.cancel();
    _emailTimer?.cancel();
    _phoneCode.dispose();
    _emailCode.dispose();
    super.dispose();
  }

  HttpsCallable _fn(String name) => FirebaseFunctions.instanceFor(region: 'us-central1').httpsCallable(name);

  String _msg(Object e) {
    if (e is FirebaseFunctionsException) {
      if (e.code == 'resource-exhausted') return 'محاولات كثيرة، انتظر قليلًا ثم أعد المحاولة.';
      return e.message ?? e.code;
    }
    return e.toString();
  }

  void _startCooldown({required bool phone}) {
    final timer = phone ? _phoneTimer : _emailTimer;
    timer?.cancel();
    setState(() => phone ? _phoneCool = 60 : _emailCool = 60);
    final t = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(() => phone ? _phoneCool = _phoneCool > 0 ? _phoneCool - 1 : 0 : _emailCool = _emailCool > 0 ? _emailCool - 1 : 0);
      final left = phone ? _phoneCool : _emailCool;
      if (left == 0) t.cancel();
    });
    if (phone) {
      _phoneTimer = t;
    } else {
      _emailTimer = t;
    }
  }

  // ---------------- الهاتف ----------------

  /// يجهّز كود الهاتف عبر واتساب: البوت يرد بالكود عندما يرسل المستخدم «كود التحقق».
  Future<void> _sendPhoneCode() async {
    if (_sendingPhone || _phoneCool > 0 || _phoneVerified) return;
    setState(() {
      _sendingPhone = true;
      _phoneError = null;
      _phoneInfo = null;
    });
    try {
      final r = await _fn('sendWhatsappOtp').call<Map<String, dynamic>>({
        'phone': widget.draft.phoneDigits,
        'purpose': 'register',
        'mode': 'inbound',
      });
      final bot = (r.data['bot'] ?? '').toString();
      _bot = bot;
      _startCooldown(phone: true);
      if (mounted) {
        setState(() => _phoneInfo = bot.isEmpty
            ? 'اضغط «إرسال الكود على واتساب» ليصلك كود من 6 أرقام.'
            : 'اضغط «افتح واتساب وأرسل كود التحقق» من نفس الرقم، وسيرد عليك البوت بكود من 6 أرقام.');
      }
    } catch (e) {
      if (mounted) setState(() => _phoneError = _msg(e));
    } finally {
      if (mounted) setState(() => _sendingPhone = false);
    }
  }

  /// مسار بديل: البوت يرسل الكود إلى الرقم مباشرة.
  Future<void> _sendPhoneCodeDirect() async {
    if (_sendingPhone || _phoneCool > 0 || _phoneVerified) return;
    setState(() {
      _sendingPhone = true;
      _phoneError = null;
      _phoneInfo = null;
    });
    try {
      await _fn('sendWhatsappOtp').call<Map<String, dynamic>>({
        'phone': widget.draft.phoneDigits,
        'purpose': 'register',
        'mode': 'send',
      });
      _startCooldown(phone: true);
      if (mounted) setState(() => _phoneInfo = 'أرسلنا كودًا من 6 أرقام على واتساب. اكتبه في الحقل.');
    } catch (e) {
      if (mounted) setState(() => _phoneError = '${_msg(e)}\nجرّب «افتح واتساب وأرسل كود التحقق».');
    } finally {
      if (mounted) setState(() => _sendingPhone = false);
    }
  }

  Future<void> _openWhatsapp() async {
    if (_bot.isEmpty) {
      await _sendPhoneCodeDirect();
      return;
    }
    final uri = Uri.parse('https://wa.me/$_bot?text=${Uri.encodeComponent('كود التحقق')}');
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && mounted) {
      setState(() => _phoneError = 'تعذر فتح واتساب. أرسل «كود التحقق» إلى الرقم $_bot يدويًا.');
    }
  }

  Future<void> _verifyPhone() async {
    final code = _phoneCode.text.trim();
    if (code.length != 6) {
      setState(() => _phoneError = 'اكتب الكود المكوّن من 6 أرقام');
      return;
    }
    setState(() {
      _phoneBusy = true;
      _phoneError = null;
    });
    try {
      final r = await _fn('verifyWhatsappOtp').call<Map<String, dynamic>>({
        'phone': widget.draft.phoneDigits,
        'code': code,
      });
      final d = r.data;
      final uid = (d['uid'] ?? '').toString();
      if (uid.isNotEmpty) {
        if (mounted) setState(() => _phoneError = 'هذا الرقم مسجّل بحساب موجود بالفعل. سجّل الدخول بدل إنشاء حساب جديد.');
        return;
      }
      final proof = (d['proof'] ?? '').toString();
      if (proof.isEmpty) throw Exception('لم يصل إثبات التحقق من الخادم');
      _phoneProof = proof;
      if (mounted) {
        setState(() {
          _phoneVerified = true;
          _phoneInfo = 'تم توثيق رقم الهاتف.';
        });
      }
      _maybeCreateAccount();
    } catch (e) {
      if (mounted) setState(() => _phoneError = _msg(e));
    } finally {
      if (mounted) setState(() => _phoneBusy = false);
    }
  }

  // ---------------- الإيميل ----------------

  Future<void> _sendEmailCode() async {
    if (_sendingEmail || _emailCool > 0 || _emailVerified) return;
    setState(() {
      _sendingEmail = true;
      _emailError = null;
      _emailInfo = null;
    });
    try {
      await _fn('sendSignupEmailOtp').call<Map<String, dynamic>>({'email': widget.draft.email});
      _startCooldown(phone: false);
      if (mounted) {
        setState(() => _emailInfo = 'أرسلنا كودًا من 6 أرقام إلى ${widget.draft.email}. لو مش لاقيه بص في مجلد الرسائل غير المرغوب فيها.');
      }
    } catch (e) {
      if (mounted) setState(() => _emailError = _msg(e));
    } finally {
      if (mounted) setState(() => _sendingEmail = false);
    }
  }

  Future<void> _verifyEmail() async {
    final code = _emailCode.text.trim();
    if (code.length != 6) {
      setState(() => _emailError = 'اكتب الكود المكوّن من 6 أرقام');
      return;
    }
    setState(() {
      _emailBusy = true;
      _emailError = null;
    });
    try {
      final r = await _fn('verifySignupEmailOtp').call<Map<String, dynamic>>({
        'email': widget.draft.email,
        'code': code,
      });
      _emailProof = (r.data['proof'] ?? '').toString();
      if (mounted) {
        setState(() {
          _emailVerified = true;
          _emailInfo = 'تم توثيق البريد الإلكتروني.';
        });
      }
      _maybeCreateAccount();
    } catch (e) {
      if (mounted) setState(() => _emailError = _msg(e));
    } finally {
      if (mounted) setState(() => _emailBusy = false);
    }
  }

  // ---------------- إنشاء الحساب ----------------

  void _maybeCreateAccount() {
    if (_phoneVerified && _emailVerified && !_creating && !_done) _createAccount();
  }

  /// ينشئ الحساب بعد توثيق الهاتف والإيميل معًا فقط.
  /// الأولوية لدالة السيرفر completeSignup (تحقق كامل من الإثباتين).
  /// لو لم تكن منشورة بعد، يُنشأ الحساب محليًا بعد التحققين — نفس السلوك الحالي للتطبيق.
  Future<void> _createAccount() async {
    setState(() {
      _creating = true;
      _createError = null;
    });
    final d = widget.draft;
    try {
      var createdOnServer = false;
      try {
        final r = await _fn('completeSignup').call<Map<String, dynamic>>({
          'email': d.email,
          'password': d.password,
          'phone': d.phoneDigits,
          'phoneProof': _phoneProof,
          'emailProof': _emailProof,
          'firstName': d.firstName,
          'lastName': d.lastName,
          'fullName': d.fullName,
          'role': d.role,
          'gender': d.gender,
          'birthDate': d.birthDate,
        });
        createdOnServer = true;
        final token = (r.data['customToken'] ?? '').toString();
        if (token.isNotEmpty) {
          await FirebaseAuth.instance.signInWithCustomToken(token);
        } else if (FirebaseAuth.instance.currentUser == null) {
          throw Exception('لم يصل رمز الدخول من الخادم');
        }
      } on FirebaseFunctionsException catch (e) {
        final missing = e.code == 'not-found' ||
            e.code == 'unimplemented' ||
            (e.message ?? '').contains('غير موجودة على السيرفر');
        if (!missing) rethrow;
        await _createAccountLocally();
      }
      if (!mounted) return;
      setState(() {
        _creating = false;
        _done = true;
        if (createdOnServer) _createError = null;
      });
      await Future<void>.delayed(const Duration(milliseconds: 1600));
      if (mounted) context.go('/home');
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        setState(() => _createError = switch (e.code) {
              'email-already-in-use' => 'هذا البريد مسجّل بالفعل، جرّب تسجيل الدخول',
              'weak-password' => 'كلمة المرور ضعيفة',
              'invalid-email' => 'البريد الإلكتروني غير صحيح',
              _ => 'تعذر إنشاء الحساب: ${e.message ?? e.code}',
            });
      }
    } catch (e) {
      if (mounted) setState(() => _createError = 'تعذر إنشاء الحساب: ${_msg(e)}');
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  Future<void> _createAccountLocally() async {
    final d = widget.draft;
    final cred = await FirebaseAuth.instance.createUserWithEmailAndPassword(email: d.email, password: d.password);
    final user = cred.user!;
    await user.updateDisplayName(d.fullName);
    // كلمة المرور لا تُخزَّن أبدًا في Firestore (تُدار بواسطة Firebase Auth فقط)
    await FirebaseFirestore.instance.collection('users').doc(user.uid).set({
      'id': user.uid,
      'firstName': d.firstName,
      'lastName': d.lastName,
      'fullName': d.fullName,
      'name': d.fullName,
      'email': d.email,
      'phoneNumber': d.phoneDisplay,
      'phone': d.phoneDisplay,
      'role': d.role,
      'mode': d.role == 'mufhem' ? 'mofahhem' : 'mostafhem',
      'gender': d.gender,
      'birthDate': d.birthDate,
      'phoneVerified': true,
      'emailVerified': true,
      'phoneVerifiedAt': DateTime.now().toIso8601String(),
      'emailVerifiedAt': DateTime.now().toIso8601String(),
      'isProfileApproved': false,
      'status': 'active',
      'needsProfileCompletion': true,
      'createdAt': DateTime.now().toIso8601String(),
      'joinedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    if (_phoneProof.isNotEmpty) {
      try {
        await _fn('markPhoneVerified').call<Map<String, dynamic>>({'phone': d.phoneDigits, 'proof': _phoneProof});
      } catch (_) {/* يمكن توثيق الرقم لاحقًا */}
    }
  }

  // ---------------- الواجهة ----------------

  @override
  Widget build(BuildContext context) {
    if (_done) return _successView();
    final both = _phoneVerified && _emailVerified;
    return Scaffold(
      appBar: AppBar(title: const Text('توثيق الحساب')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Text(
              'لإنشاء حسابك لازم توثّق رقم الهاتف والإيميل. مش هننشئ الحساب غير بعد ما الاتنين يتوثقوا.',
              style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.ink),
            ),
            const SizedBox(height: 16),
            _otpCard(
              title: 'توثيق الهاتف',
              subtitle: widget.draft.phoneDisplay,
              icon: Icons.chat_outlined,
              controller: _phoneCode,
              verified: _phoneVerified,
              busy: _phoneBusy,
              sending: _sendingPhone,
              cool: _phoneCool,
              info: _phoneInfo,
              error: _phoneError,
              buttonLabel: 'توثيق الهاتف',
              onVerify: _verifyPhone,
              onResend: _sendPhoneCode,
              extraAction: _phoneVerified
                  ? null
                  : TextButton.icon(
                      onPressed: _sendingPhone ? null : _openWhatsapp,
                      icon: const Icon(Icons.open_in_new, size: 18),
                      label: const Text('افتح واتساب وأرسل كود التحقق'),
                    ),
              fallbackAction: _phoneVerified
                  ? null
                  : TextButton(
                      onPressed: _sendingPhone || _phoneCool > 0 ? null : _sendPhoneCodeDirect,
                      child: const Text('إرسال الكود على واتساب'),
                    ),
            ),
            const SizedBox(height: 16),
            _otpCard(
              title: 'توثيق الإيميل',
              subtitle: widget.draft.email,
              icon: Icons.alternate_email,
              controller: _emailCode,
              verified: _emailVerified,
              busy: _emailBusy,
              sending: _sendingEmail,
              cool: _emailCool,
              info: _emailInfo,
              error: _emailError,
              buttonLabel: 'توثيق الإيميل',
              onVerify: _verifyEmail,
              onResend: _sendEmailCode,
            ),
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: AppColors.paperDim, borderRadius: BorderRadius.circular(14)),
              child: Row(children: [
                Icon(both ? Icons.check_circle : Icons.lock_clock, color: both ? AppColors.primaryDark : AppColors.muted),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    both
                        ? 'تم توثيق الهاتف والإيميل، جاري إنشاء الحساب…'
                        : 'الحساب مش هيتعمل غير لما الاتنين يتوثقوا، وبعدها هيتعمل تلقائيًا وتدخل حسابك على طول.',
                    style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.ink),
                  ),
                ),
              ]),
            ),
            if (_creating) ...[
              const SizedBox(height: 18),
              const Center(child: CircularProgressIndicator()),
              const SizedBox(height: 10),
              const Center(child: Text('جاري إنشاء الحساب…', style: TextStyle(fontWeight: FontWeight.w800))),
            ],
            if (_createError != null) ...[
              const SizedBox(height: 14),
              _errorBox(_createError!),
            ],
          ],
        ),
      ),
    );
  }

  Widget _successView() {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.check_circle, size: 92, color: Color(0xFF16A34A)),
            const SizedBox(height: 16),
            const Text('تم انشاء الحساب بنجاح', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
            const SizedBox(height: 8),
            Text(widget.draft.fullName, style: const TextStyle(color: AppColors.muted, fontWeight: FontWeight.w700)),
            const SizedBox(height: 24),
            const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(height: 10),
            const Text('جاري الدخول إلى حسابك…', style: TextStyle(color: AppColors.muted)),
          ]),
        ),
      ),
    );
  }

  Widget _errorBox(String text) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: const Color(0xFFFEF2F2), borderRadius: BorderRadius.circular(12)),
        child: Text(text, style: const TextStyle(color: Color(0xFFB91C1C), fontWeight: FontWeight.w700)),
      );

  Widget _otpCard({
    required String title,
    required String subtitle,
    required IconData icon,
    required TextEditingController controller,
    required bool verified,
    required bool busy,
    required bool sending,
    required int cool,
    required String? info,
    required String? error,
    required String buttonLabel,
    required Future<void> Function() onVerify,
    required Future<void> Function() onResend,
    Widget? extraAction,
    Widget? fallbackAction,
  }) {
    final enabled = !verified && !busy && controller.text.trim().length == 6;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: verified ? AppColors.primary : AppColors.line, width: verified ? 2 : 1),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(icon, color: verified ? AppColors.primaryDark : AppColors.muted),
          const SizedBox(width: 8),
          Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16))),
          if (verified)
            const Row(children: [
              Icon(Icons.verified, size: 18, color: Color(0xFF16A34A)),
              SizedBox(width: 4),
              Text('موثّق', style: TextStyle(color: Color(0xFF16A34A), fontWeight: FontWeight.w800)),
            ]),
        ]),
        const SizedBox(height: 4),
        Text(subtitle, style: const TextStyle(color: AppColors.muted, fontWeight: FontWeight.w700), textDirection: TextDirection.ltr),
        const SizedBox(height: 12),
        TextField(
          controller: controller,
          enabled: !verified,
          keyboardType: TextInputType.number,
          textAlign: TextAlign.center,
          textDirection: TextDirection.ltr,
          style: const TextStyle(fontSize: 20, letterSpacing: 8, fontWeight: FontWeight.w800),
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: 'كود من 6 أرقام',
            counterText: '',
            suffixIcon: verified ? const Icon(Icons.check, color: Color(0xFF16A34A)) : null,
          ),
          maxLength: 6,
        ),
        const SizedBox(height: 10),
        ElevatedButton(
          onPressed: enabled ? onVerify : null,
          style: ElevatedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          child: busy
              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : Text(buttonLabel),
        ),
        if (!verified)
          Row(children: [
            TextButton(
              onPressed: sending || cool > 0 ? null : onResend,
              child: Text(cool > 0 ? 'إعادة الإرسال بعد $cool ثانية' : 'إرسال كود جديد'),
            ),
            if (extraAction != null) extraAction,
          ]),
        if (fallbackAction != null) fallbackAction,
        if (info != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(info, style: const TextStyle(color: AppColors.primaryDark, fontWeight: FontWeight.w700)),
          ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: _errorBox(error),
          ),
      ]),
    );
  }
}
