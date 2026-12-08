import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/active_istifham.dart';
import '../services/api_functions.dart';
import '../services/otp_result.dart';
import '../services/wa_otp_link.dart';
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
  /// الإيميل الحالي (ممكن يتصحح من اقتراح السيرفر بعد خطأ إملائي).
  late String _email = widget.draft.email;
  String? _emailSuggestion;
  /// رابط واتساب الجاهز (فيه التوكن) وصلاحيته، عشان ما نستهلكش حد الـ3 في الساعة.
  String _waLink = '';
  DateTime? _waLinkExpires;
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
  /// السيرفر بيرجّع exists: الرقم/الإيميل مسجّل بحساب قديم → نرشد المستخدم لتسجيل الدخول.
  bool _phoneExists = false;
  bool _emailExists = false;
  /// السيرفر بيفرض 60 ثانية بين الإرسالات (وبيرجّع الثواني الفعلية في رسالة الخطأ).
  static const int _resendGap = kOtpResendSeconds;
  /// آخر مسار استُخدم للهاتف: 'inbound' أو 'send'، وإعادة الإرسال بتكرر نفس المسار.
  String _lastPhoneMode = 'inbound';
  String? _createError;

  @override
  void initState() {
    super.initState();
    if (widget.autoSend) {
      // الهاتف: المستخدم هو اللي يبدأ من زرار واتساب (توكن جاهز)، فمفيش إرسال تلقائي.
      _phoneInfo = 'اضغط «افتح واتساب وابعت كود تحقق» وابعت الرسالة الجاهزة، والبوت يرد فورًا بكود من 6 أرقام.';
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
      if (e.code == 'resource-exhausted') {
        final wait = parseWaitSeconds(details: e.details, message: e.message);
        if (wait != null && wait > 0) return 'محاولات كثيرة. جرّب تاني بعد $wait ثانية.';
        return e.message ?? 'محاولات كثيرة، انتظر قليلًا ثم أعد المحاولة.';
      }
      return e.message ?? e.code;
    }
    return e.toString();
  }

  void _startCooldown({required bool phone, int seconds = _resendGap}) {
    final timer = phone ? _phoneTimer : _emailTimer;
    timer?.cancel();
    setState(() => phone ? _phoneCool = seconds : _emailCool = seconds);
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
      _lastPhoneMode = 'inbound';
      final res = interpretOtpSend(Map<String, dynamic>.from(r.data), kind: OtpKind.whatsapp);
      _bot = (r.data['bot'] ?? '').toString();
      if (mounted) {
        setState(() {
          _phoneExists = r.data['exists'] == true;
          if (res.outcome == OtpOutcome.notConfirmed) {
            _phoneInfo = null;
            _phoneError = res.message;
          } else {
            _phoneInfo = res.message;
          }
        });
      }
      if (res.outcome != OtpOutcome.notConfirmed) _startCooldown(phone: true);
    } catch (e) {
      if (mounted) setState(() => _phoneError = _msg(e));
      _syncWaitFromError(e, phone: true);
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
      final r = await _fn('sendWhatsappOtp').call<Map<String, dynamic>>({
        'phone': widget.draft.phoneDigits,
        'purpose': 'register',
        'mode': 'send',
      });
      _lastPhoneMode = 'send';
      final res = interpretOtpSend(Map<String, dynamic>.from(r.data), kind: OtpKind.whatsapp);
      if (mounted) {
        setState(() {
          _phoneExists = r.data['exists'] == true;
          if (res.confirmed) {
            _phoneInfo = res.message;
          } else {
            _phoneInfo = null;
            _phoneError = res.message;
          }
        });
      }
      if (res.confirmed) _startCooldown(phone: true);
    } catch (e) {
      if (mounted) setState(() => _phoneError = '${_msg(e)}\nجرّب «افتح واتساب وأرسل كود التحقق».');
      _syncWaitFromError(e, phone: true);
    } finally {
      if (mounted) setState(() => _sendingPhone = false);
    }
  }

  /// إعادة الإرسال تكرر آخر مسار استُخدم (واتساب مباشر أو inbound).
  Future<void> _resendPhone() => _lastPhoneMode == 'send' ? _sendPhoneCodeDirect() : _sendPhoneCode();

  /// لو السيرفر قال «استنى N ثانية» نظبط العدّاد على القيمة دي بدل رقم ثابت.
  void _syncWaitFromError(Object e, {required bool phone}) {
    if (e is FirebaseFunctionsException && e.code == 'resource-exhausted') {
      final w = parseWaitSeconds(details: e.details, message: e.message);
      if (w != null && w > 0 && mounted) _startCooldown(phone: phone, seconds: w);
    }
  }

  /// رقم البوت لو السيرفر ما رجّعوش (201203867635 هو رقم المنصة المعتمد).
  static const String _fallbackBot = '201203867635';

  Future<void> _openWhatsapp() async {
    if (_sendingPhone) return;
    // 1) رابط جاهز لسه صالح: نفتحه من غير طلب جديد (السيرفر بيحدّد 3 توكنات في الساعة للرقم).
    final cached = _waLink.isNotEmpty && _waLinkExpires != null && DateTime.now().isBefore(_waLinkExpires!);
    var link = cached ? _waLink : '';
    if (link.isEmpty) {
      setState(() { _sendingPhone = true; _phoneError = null; });
      final r = await startWaOtp(phone: widget.draft.phoneDigits, purpose: 'register');
      if (!mounted) return;
      setState(() => _sendingPhone = false);
      if (r.ok) {
        link = r.link;
        _waLink = r.link;
        _waLinkExpires = DateTime.now().add(Duration(seconds: r.expiresInSeconds - 15));
        setState(() => _phoneInfo = 'اتفتحت المحادثة. ابعت الرسالة الجاهزة والبوت يرد بكود من 6 أرقام، اكتبه هنا.${r.maskedPhone.isEmpty ? '' : ' (${r.maskedPhone})'} الكود صالح ${(r.expiresInSeconds / 60).round()} دقائق.');
      } else if (r.rateLimited) {
        setState(() => _phoneError = r.error ?? 'طلبت روابط كتير في آخر ساعة. جرّب بعد شوية.');
        return;
      } else {
        // 2) fallback: sendWhatsappOtp (inbound) وبنبني الرابط بنفسنا.
        await _sendPhoneCode();
        if (_phoneError != null) return;
        final bot = _bot.isNotEmpty ? _bot : _fallbackBot;
        link = 'https://wa.me/$bot?text=${Uri.encodeComponent('كود التحقق')}';
      }
    }
    final ok = await launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication);
    if (!ok && mounted) {
      setState(() => _phoneError = 'تعذر فتح واتساب. افتح هذا الرابط يدويًا: $link');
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
      final r = await _fn('sendSignupEmailOtp').call<Map<String, dynamic>>({'email': _email});
      _emailSuggestion = null;
      final data = Map<String, dynamic>.from(r.data);
      // لو السيرفر مرجعش ok صراحة بس رجّع sent=true نعتبره تأكيد (دالة التسجيل القديمة).
      if (data['ok'] == null && data['sent'] == true) data['ok'] = true;
      final res = interpretOtpSend(data, kind: OtpKind.signupEmail, target: _email);
      if (mounted) {
        setState(() {
          _emailExists = r.data['exists'] == true;
          if (res.confirmed) {
            _emailInfo = res.message;
          } else {
            _emailInfo = null;
            _emailError = res.message;
          }
        });
      }
      if (res.confirmed) _startCooldown(phone: false, seconds: kOtpEmailSignupResendSeconds);
    } catch (e) {
      final sug = e is FirebaseFunctionsException ? emailSuggestionFrom(e.details) : null;
      if (mounted) setState(() { _emailError = _msg(e); _emailSuggestion = sug; });
      _syncWaitFromError(e, phone: false);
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
        'email': _email,
        'code': code,
      });
      _emailProof = (r.data['emailProof'] ?? r.data['proof'] ?? '').toString();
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

  /// ينشئ الحساب بعد توثيق الهاتف والإيميل معًا فقط — عبر completeSignup على السيرفر،
  /// وهي تتحقق من الإثباتين معًا ولا تنشئ أي حساب بدونهما.
  Future<void> _createAccount() async {
    setState(() {
      _creating = true;
      _createError = null;
    });
    final d = widget.draft;
    try {
      final r = await _fn('completeSignup').call<Map<String, dynamic>>({
        'email': _email,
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
      final token = (r.data['customToken'] ?? '').toString();
      if (token.isEmpty) throw Exception('لم يصل رمز الدخول من الخادم');
      await FirebaseAuth.instance.signInWithCustomToken(token);
      if (!mounted) return;
      setState(() {
        _creating = false;
        _done = true;
      });
      await Future<void>.delayed(const Duration(milliseconds: 1600));
      if (!mounted) return;
      // بعد إنشاء الحساب: الإشعار/الديب لينك المعلّق، وإلا الاستفهام الحالي، وإلا الرئيسية.
      final next = await ActiveIstifham.routeAfterAuth();
      if (!mounted) return;
      context.go(next);
    } on FirebaseFunctionsException catch (e) {
      final msg = switch (e.code) {
        'already-exists' => 'هذا البريد مسجّل بالفعل، جرّب تسجيل الدخول',
        'failed-precondition' => 'يجب ألا يقل عمرك عن 16 سنة',
        'permission-denied' => 'انتهت صلاحية التحقق أو الإثبات غير صالح. أعد توثيق الهاتف والإيميل ثم حاول مرة أخرى.',
        'invalid-argument' => e.message ?? 'بيانات التسجيل غير صحيحة',
        _ => 'تعذر إنشاء الحساب: ${e.message ?? e.code}',
      };
      if (mounted) setState(() => _createError = msg);
    } on FirebaseAuthException catch (e) {
      if (mounted) setState(() => _createError = 'تعذر إنشاء الحساب: ${e.message ?? e.code}');
    } catch (e) {
      if (mounted) setState(() => _createError = 'تعذر إنشاء الحساب: ${_msg(e)}');
    } finally {
      if (mounted) setState(() => _creating = false);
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
              onResend: _resendPhone,
              primaryAction: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                ElevatedButton.icon(
                  onPressed: _sendingPhone ? null : _openWhatsapp,
                  icon: const Icon(Icons.chat),
                  label: const Text('افتح واتساب وابعت كود تحقق'),
                  style: ElevatedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                ),
                const SizedBox(height: 6),
                const Text(
                  'هيفتحلك المحادثة مع فهمت ورسالة «كود التحقق» جاهزة. ابعتها من نفس الرقم والبوت بيرد فورًا بكود من 6 أرقام، اكتبه هنا.',
                  style: TextStyle(color: AppColors.muted, height: 1.6, fontSize: 13),
                ),
              ]),
              fallbackAction: _phoneVerified
                  ? null
                  : TextButton(
                      onPressed: _sendingPhone || _phoneCool > 0 ? null : _sendPhoneCodeDirect,
                      child: const Text('جرّب إرسال الكود مباشرة (ممكن ما يوصلش)'),
                    ),
            ),
            const SizedBox(height: 16),
            _otpCard(
              title: 'توثيق الإيميل',
              subtitle: _email,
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
              fallbackAction: _emailSuggestion == null || _emailVerified
                  ? null
                  : FilledButton.tonal(
                      onPressed: _sendingEmail
                          ? null
                          : () {
                              setState(() {
                                _email = _emailSuggestion!;
                                _emailSuggestion = null;
                                _emailError = null;
                                _emailCool = 0;
                              });
                              _sendEmailCode();
                            },
                      child: Text('صحّح الإيميل إلى $_emailSuggestion وأعد الإرسال', textDirection: TextDirection.ltr),
                    ),
            ),
            if (!both && (_phoneExists || _emailExists)) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: const Color(0xFFFFF7E6), borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.gold)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('البيانات دي مسجّلة بالفعل على فهمت', style: TextStyle(fontWeight: FontWeight.w900)),
                  const SizedBox(height: 4),
                  Text(
                    _phoneExists && _emailExists
                        ? 'رقم الهاتف والإيميل مستخدمين في حساب موجود. لو الحساب ده بتاعك سجّل الدخول بدل ما تعمل حساب جديد.'
                        : _phoneExists
                            ? 'رقم الهاتف مستخدم في حساب موجود. لو الحساب ده بتاعك سجّل الدخول بدل ما تعمل حساب جديد.'
                            : 'الإيميل مستخدم في حساب موجود. لو الحساب ده بتاعك سجّل الدخول بدل ما تعمل حساب جديد.',
                    style: const TextStyle(height: 1.7),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () => context.go('/login'),
                    icon: const Icon(Icons.login),
                    label: const Text('تسجيل الدخول بحسابي'),
                  ),
                ]),
              ),
            ],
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
    Widget? primaryAction,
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
        if (primaryAction != null && !verified) ...[primaryAction, const SizedBox(height: 12)],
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
          // Wrap بدل Row: زرار إعادة الإرسال + زر واتساب أطول من عرض الشاشات الضيقة
          Wrap(
            spacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TextButton(
                onPressed: sending || cool > 0 ? null : onResend,
                child: Text(cool > 0 ? 'إعادة إرسال الكود بعد $cool ثانية' : 'إعادة إرسال الكود'),
              ),
              if (extraAction != null) extraAction,
            ],
          ),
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
