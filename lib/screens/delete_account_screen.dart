import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/api_functions.dart';
import '../services/otp_result.dart';
import '../theme/app_theme.dart';

/// حذف الحساب من داخل التطبيق (شرط آبل وجوجل بلاي).
/// نفس مسار الويب: طلب مؤكد بكلمة السر + كود تحقق، والحساب بيتقفل فورًا
/// ويبدأ عدّاد 14 يوم يقدر المستخدم يلغي الطلب خلالها.
/// صفحة الويب: https://www.fahemt.online/delete-account
class DeleteAccountScreen extends StatefulWidget {
  const DeleteAccountScreen({super.key});
  @override
  State<DeleteAccountScreen> createState() => _DeleteAccountScreenState();
}

class _DeleteAccountScreenState extends State<DeleteAccountScreen> {
  static const String webPage = 'https://www.fahemt.online/delete-account';

  bool _loading = true;
  String? _error;
  bool _canDelete = false;
  List<Map<String, dynamic>> _blockers = const [];
  List<String> _warnings = const [];
  double _balance = 0;

  // طلب حذف قائم بالفعل
  bool _pending = false;
  int _scheduledForMs = 0;
  bool _canCancel = true;
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  FirebaseFunctionsException? _asFn(Object e) => e is FirebaseFunctionsException ? e : null;

  String _msg(Object e) {
    final f = _asFn(e);
    if (f == null) return 'تعذر تنفيذ الطلب. تأكد من الإنترنت وحاول تاني.';
    if (f.code == 'unauthenticated') return 'انتهت الجلسة. سجّل الدخول من جديد.';
    if (f.code == 'unavailable' || f.code == 'deadline-exceeded') return 'تعذر الاتصال بالخادم. تأكد من الإنترنت وحاول تاني.';
    if (f.code == 'reauth-required') return 'لأمان حسابك، سجّل الدخول من جديد بكلمة السر وحاول تاني.';
    if (f.code == 'already-requested') return 'عندك طلب حذف مسجّل بالفعل.';
    return f.message ?? f.code;
  }

  Future<Map<String, dynamic>> _call(String name, [Map<String, dynamic>? data]) async {
    final r = await FirebaseFunctions.instanceFor(region: 'us-central1')
        .httpsCallable(name)
        .call<Map<String, dynamic>>(data ?? <String, dynamic>{});
    return Map<String, dynamic>.from(r.data);
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // 1) لو في طلب حذف قائم، نعرضه بالعدّاد وزر الإلغاء.
      try {
        final st = await _call('getDeletionStatus');
        final status = (st['status'] ?? 'none').toString();
        if (status == 'pending' || status == 'blocked') {
          _pending = true;
          _scheduledForMs = _toInt(st['scheduledForMs']);
          _canCancel = st['canCancel'] != false;
          _startTicker();
          if (mounted) setState(() => _loading = false);
          return;
        }
      } catch (e) {
        // دالة الحالة لسه مش منشورة أو وقعت: نكمل بالفحص المسبق.
        final f = _asFn(e);
        final code = f?.code ?? '';
        if (code == 'unauthenticated') rethrow;
        if (!(code == 'not-found' || code == 'unimplemented' || code == 'internal' || code == 'invalid-argument')) {
          // خطأ شبكة واضح: نعرضه بدل ما نكدب على المستخدم
          if (code == 'unavailable' || code == 'deadline-exceeded') rethrow;
        }
      }
      // 2) الفحص المسبق: الموانع والتحذيرات.
      final p = await _call('getDeletionPreflight');
      final blockers = (p['blockers'] is List) ? (p['blockers'] as List) : const [];
      _blockers = blockers
          .whereType<Map>()
          .map((m) => <String, dynamic>{'code': '${m['code'] ?? ''}', 'message': '${m['message'] ?? ''}'})
          .where((m) => (m['message'] as String).trim().isNotEmpty)
          .toList();
      _warnings = (p['warnings'] is List) ? (p['warnings'] as List).map((e) => e.toString()).toList() : const [];
      _balance = _toDouble(p['balance']);
      _canDelete = p['canDelete'] == true && _blockers.isEmpty;
      _pending = false;
    } catch (e) {
      _error = _msg(e);
    }
    if (mounted) setState(() => _loading = false);
  }

  static int _toInt(dynamic v) {
    if (v is num) return v.toInt();
    return int.tryParse('${v ?? ''}') ?? 0;
  }

  static double _toDouble(dynamic v) {
    if (v is num) return v.toDouble();
    return double.tryParse('${v ?? ''}') ?? 0;
  }

  void _startTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  String _dateText(int ms) {
    if (ms <= 0) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.day)}/${two(d.month)}/${d.year}';
  }

  int get _daysLeft {
    if (_scheduledForMs <= 0) return 0;
    final diff = _scheduledForMs - DateTime.now().millisecondsSinceEpoch;
    if (diff <= 0) return 0;
    return (diff / Duration.millisecondsPerDay).ceil();
  }

  Future<void> _openWeb() async {
    final uri = Uri.parse(webPage);
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('افتح الرابط من المتصفح: $webPage')));
    }
  }

  Future<void> _cancelRequest() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('إلغاء طلب الحذف'),
        content: const Text('هيتم إلغاء طلب حذف الحساب ويرجع حسابك طبيعي زي الأول. تحب تكمل؟', textAlign: TextAlign.center, style: TextStyle(height: 1.7)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('رجوع')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('إلغاء الطلب')),
        ],
      ),
    );
    if (sure != true) return;
    setState(() => _loading = true);
    try {
      await _call('cancelDeletionRequest');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم إلغاء طلب الحذف وحسابك شغال زي ما هو')));
      await _load();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _msg(e);
      });
    }
  }

  /// شاشة التأكيد: كلمة السر + كود تحقق (إيميل أو واتساب) + تحذير الحذف النهائي.
  Future<void> _startRequest() async {
    final done = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const _DeleteConfirmScreen()),
    );
    if (done == true) await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('حذف حسابي')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
                children: [
                  if (_pending) ..._pendingView() else ..._formView(),
                  if (_error != null) ...[
                    const SizedBox(height: 14),
                    _errorBox(_error!),
                  ],
                  const SizedBox(height: 20),
                  Center(
                    child: TextButton.icon(
                      onPressed: _openWeb,
                      icon: const Icon(Icons.open_in_browser, size: 18),
                      label: const Text('فتح صفحة حذف الحساب على الموقع'),
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  List<Widget> _pendingView() {
    return [
      Card(
        color: const Color(0xFFFFF7ED),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: const [
              Icon(Icons.hourglass_bottom, color: Color(0xFFB45309), size: 30),
              SizedBox(width: 10),
              Expanded(child: Text('طلب حذف الحساب مسجّل', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16))),
            ]),
            const SizedBox(height: 10),
            Text(
              _scheduledForMs > 0
                  ? 'حسابك مقفول، وهيتحذف نهائيًا يوم ${_dateText(_scheduledForMs)} (باقي $_daysLeft يوم تقريبًا).'
                  : 'حسابك مقفول، والطلب في انتظار تنفيذ الحذف.',
              style: const TextStyle(height: 1.7),
            ),
            const SizedBox(height: 6),
            const Text('تقدر تلغي الطلب في أي وقت قبل الميعاد، والحساب يرجع زي ما هو.',
                style: TextStyle(height: 1.7, color: AppColors.muted)),
          ]),
        ),
      ),
      const SizedBox(height: 16),
      if (_canCancel)
        ElevatedButton.icon(
          onPressed: _cancelRequest,
          icon: const Icon(Icons.undo),
          label: const Text('إلغاء طلب الحذف'),
        ),
      const SizedBox(height: 10),
      OutlinedButton.icon(
        onPressed: () async {
          await FirebaseAuth.instance.signOut();
          if (context.mounted) Navigator.of(context).popUntil((r) => r.isFirst);
        },
        icon: const Icon(Icons.logout),
        label: const Text('تسجيل الخروج'),
      ),
    ];
  }

  List<Widget> _formView() {
    final user = FirebaseAuth.instance.currentUser;
    return [
      Card(
        color: const Color(0xFFFEF2F2),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(children: [
            const Icon(Icons.warning_amber_rounded, color: Color(0xFFB91C1C), size: 32),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'الحذف نهائي بعد 14 يوم ولن تتمكن من استعادة الحساب.',
                style: const TextStyle(height: 1.7, fontWeight: FontWeight.w800, color: Color(0xFF7F1D1D)),
              ),
            ),
          ]),
        ),
      ),
      const SizedBox(height: 16),
      _section('قبل ما تحذف', const [
        '• لازم رصيد المحفظة يكون صفر، ومفيش طلب سحب أو شحن قيد التنفيذ.',
        '• لازم تسدد أي مديونية أو مستحقات عليك للمنصة أو للمُفَهِّمين، ويتفصل في أي طلب استرداد معلّق قبل الحذف.',
        '• لازم تقفل مجموعاتك النشطة، وتنهي أي استفهام أو جلسة شغالة، ومفيش كورس منشور عليه مشتريات أو شكوى مفتوحة.',
        '• بعد الحذف مفيش استرداد للكورسات أو الاشتراكات اللي اشتريتها، ومفيش رجوع للحساب ولا لبياناته.',
      ]),
      if (_blockers.isNotEmpty) ...[
        const SizedBox(height: 14),
        Card(
          color: const Color(0xFFFEF2F2),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('موانع لازم تتسوّى الأول', style: TextStyle(fontWeight: FontWeight.w900, color: Color(0xFF7F1D1D))),
              const SizedBox(height: 8),
              for (final b in _blockers)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text('• ${b['message']}', style: const TextStyle(height: 1.7, color: Color(0xFF7F1D1D))),
                ),
            ]),
          ),
        ),
      ],
      if (_balance > 0) ...[
        const SizedBox(height: 10),
        Text('رصيد المحفظة الحالي: ${_balance.toStringAsFixed(2)} جنيه', style: const TextStyle(fontWeight: FontWeight.w700)),
      ],
      if (_warnings.isNotEmpty) ...[
        const SizedBox(height: 12),
        Card(
          color: const Color(0xFFFFFBEB),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('خد بالك', style: TextStyle(fontWeight: FontWeight.w900)),
              const SizedBox(height: 6),
              for (final w in _warnings) Padding(padding: const EdgeInsets.only(bottom: 4), child: Text('• $w', style: const TextStyle(height: 1.7))),
            ]),
          ),
        ),
      ],
      const SizedBox(height: 16),
      _section('إزاي بيتم الحذف؟', const [
        '١. بتأكد الطلب بكلمة السر و كود تحقق (OTP) على موبايلك أو إيميلك.',
        '٢. الحساب بيتقفل فورًا وبيبدأ عدّاد 14 يوم، وتقدر تلغي الطلب في أي وقت خلال المدة دي من نفس الصفحة أو من لينك في إيميل التأكيد.',
        '٣. بعد الـ14 يوم بنحذف نهائيًا بياناتك الشخصية ووثائق التوثيق والإشعارات وحساب الدخول.',
        '٤. لو عندك رصيد أو مديونية أو مجموعة نشطة أو طلب استرداد معلّق، الطلب بيتوقف لحد ما تتسوّى، وبنبلغك بالسبب.',
      ]),
      const SizedBox(height: 16),
      _section('إيه اللي بيتحفظ؟', const [
        '• السجلات المالية والقانونية (المعاملات، المدفوعات، المشتريات، طلبات السحب والاسترداد) كما يلزم قانونًا ولحل أي نزاع، بدون اسمك وبياناتك الشخصية.',
        '• سجل منع الاحتيال: بصمة مشفّرة غير قابلة للعكس (hash) لرقم بطاقة الهوية أو جواز السفر، وبصمات لرقم الموبايل والإيميل. الرقم نفسه مش بيتحفظ، والبصمة بتُستخدم لغرض منع الاحتيال والاستفادة بالعروض أكثر من مرة، وفق قانون حماية البيانات الشخصية رقم 151 لسنة 2020.',
        '• تسجيلات الجلسات المرتبطة بنزاع أو شكوى مفتوحة لحين انتهائها، وفق سياسة الخصوصية.',
      ]),
      const SizedBox(height: 22),
      ElevatedButton.icon(
        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFB91C1C)),
        onPressed: (user == null || !_canDelete) ? null : _startRequest,
        icon: const Icon(Icons.person_off_outlined),
        label: const Text('طلب حذف حسابي'),
      ),
      if (!_canDelete && _blockers.isEmpty)
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text('مش متاح دلوقتي. اسحب لتحت لتحديث الحالة.', style: TextStyle(color: AppColors.muted)),
        ),
    ];
  }

  Widget _section(String title, List<String> lines) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15.5)),
        const SizedBox(height: 8),
        for (final l in lines) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(l, style: const TextStyle(height: 1.75, fontSize: 13.5))),
      ],
    );
  }

  Widget _errorBox(String text) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: const Color(0xFFFEF2F2), borderRadius: BorderRadius.circular(12)),
      child: Text(text, style: const TextStyle(color: Color(0xFFB91C1C), fontWeight: FontWeight.w700, height: 1.6)),
    );
  }
}

/// شاشة تأكيد طلب الحذف: كلمة السر (reauth) + كود تحقق على الإيميل أو الواتساب.
class _DeleteConfirmScreen extends StatefulWidget {
  const _DeleteConfirmScreen();
  @override
  State<_DeleteConfirmScreen> createState() => _DeleteConfirmScreenState();
}

class _DeleteConfirmScreenState extends State<_DeleteConfirmScreen> {
  final _pass = TextEditingController();
  final _code = TextEditingController();
  String _channel = 'email';
  bool _otpSent = false;
  bool _busy = false;
  bool _obscure = true;
  String? _error;
  String _sentTo = '';
  String _sentMessage = '';
  int _cool = 0;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    _pass.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<Map<String, dynamic>> _call(String name, [Map<String, dynamic>? data]) async {
    final r = await FirebaseFunctions.instanceFor(region: 'us-central1')
        .httpsCallable(name)
        .call<Map<String, dynamic>>(data ?? <String, dynamic>{});
    return Map<String, dynamic>.from(r.data);
  }

  String _msg(Object e) {
    if (e is FirebaseFunctionsException) {
      if (e.code == 'wrong-password' || e.code == 'invalid-credential') return 'كلمة السر غير صحيحة';
      if (e.code == 'reauth-required') return 'لأمان حسابك، اكتب كلمة السر من جديد واطلب كود تحقق جديد.';
      if (e.code == 'deletion-blocked') return e.message ?? 'في موانع لازم تتسوّى الأول.';
      if (e.code == 'already-requested') return 'عندك طلب حذف مسجّل بالفعل.';
      if (e.code == 'permission-denied') return e.message ?? 'الكود غير صحيح';
      if (e.code == 'resource-exhausted') return e.message ?? 'محاولات كثيرة، استنى شوية وحاول تاني';
      if (e.code == 'deadline-exceeded') return e.message ?? 'انتهت صلاحية الكود، اطلب كود جديد';
      return e.message ?? e.code;
    }
    return 'تعذر تنفيذ الطلب. تأكد من الإنترنت وحاول تاني.';
  }

  void _startCool([int seconds = kOtpResendSeconds]) {
    _timer?.cancel();
    setState(() => _cool = seconds);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(() => _cool = _cool > 0 ? _cool - 1 : 0);
      if (_cool == 0) t.cancel();
    });
  }

  /// خطوة 1: نتأكد من كلمة السر محليًا (reauth) وبعدها نطلب كود التحقق من السيرفر.
  Future<void> _sendCode() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      setState(() => _error = 'انتهت الجلسة. سجّل الدخول من جديد.');
      return;
    }
    final email = (user.email ?? '').trim();
    if (email.isEmpty) {
      setState(() => _error = 'الحساب مش مربوط بإيميل. اطلب الحذف من صفحة الموقع.');
      return;
    }
    if (_pass.text.isEmpty) {
      setState(() => _error = 'اكتب كلمة السر الأول');
      return;
    }
    if (_busy || _cool > 0) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await user.reauthenticateWithCredential(EmailAuthProvider.credential(email: email, password: _pass.text));
      // السيرفر بيرفض أي جلسة أقدم من 10 دقايق: نجيب توكن جديد بعد التأكيد.
      await user.getIdToken(true);
      final r = await _call('requestDeletionOtp', {'channel': _channel});
      if (!mounted) return;
      // النص من رد السيرفر (ok + channel) مش من اختيار المستخدم.
      final res = interpretOtpSend(r, kind: OtpKind.account);
      if (res.confirmed) {
        setState(() {
          _otpSent = true;
          _sentTo = res.sentTo;
          _sentMessage = res.message;
          _error = null;
        });
        _startCool();
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(res.message)));
      } else {
        setState(() => _error = res.message);
      }
    } catch (e) {
      if (mounted) setState(() => _error = _msg(e));
      if (e is FirebaseFunctionsException && e.code == 'resource-exhausted') {
        final w = parseWaitSeconds(details: e.details, message: e.message);
        if (w != null && w > 0 && mounted) {
          _startCool(w);
          setState(() => _error = 'استنى $w ثانية قبل ما تطلب كود جديد.');
        }
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// خطوة 2: تأكيد الطلب بالكود.
  Future<void> _confirm() async {
    if (_code.text.trim().length < 4) {
      setState(() => _error = 'اكتب كود التحقق');
      return;
    }
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await _call('confirmDeletionRequest', {'code': _code.text.trim()});
      if (!mounted) return;
      final ms = r['scheduledForMs'] is num ? (r['scheduledForMs'] as num).toInt() : 0;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          icon: const Icon(Icons.check_circle_outline, color: Color(0xFF15803D), size: 40),
          title: const Text('تم تسجيل طلب الحذف'),
          content: Text(
            ms > 0
                ? 'الحساب اتقفل، وهيتحذف نهائيًا يوم ${_fmt(ms)}. تقدر تلغي الطلب قبل الميعاد من نفس الشاشة.'
                : 'الحساب اتقفل، والطلب في انتظار تنفيذ الحذف.',
            textAlign: TextAlign.center,
            style: const TextStyle(height: 1.7),
          ),
          actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('تمام'))],
        ),
      );
      if (mounted) {
        Navigator.of(context).pop(true);
        context.go('/account-locked');
      }
    } catch (e) {
      if (mounted) setState(() => _error = _msg(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _fmt(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.day)}/${two(d.month)}/${d.year}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('تأكيد طلب الحذف')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Card(
          color: const Color(0xFFFEF2F2),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Text(
              'الحذف نهائي بعد 14 يوم ولن تتمكن من استعادة الحساب.',
              style: const TextStyle(height: 1.7, fontWeight: FontWeight.w800, color: Color(0xFF7F1D1D)),
            ),
          ),
        ),
        const SizedBox(height: 18),
        const Text('كلمة السر', style: TextStyle(fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        TextField(
          controller: _pass,
          obscureText: _obscure,
          enabled: !_busy,
          decoration: InputDecoration(
            hintText: 'كلمة سر حسابك',
            suffixIcon: IconButton(
              onPressed: () => setState(() => _obscure = !_obscure),
              icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
            ),
          ),
        ),
        const SizedBox(height: 16),
        const Text('كود التحقق يوصلك على', style: TextStyle(fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, children: [
          ChoiceChip(
            label: const Text('الإيميل'),
            selected: _channel == 'email',
            onSelected: _busy ? null : (_) => setState(() => _channel = 'email'),
          ),
          ChoiceChip(
            label: const Text('الواتساب / الموبايل'),
            selected: _channel == 'phone',
            onSelected: _busy ? null : (_) => setState(() => _channel = 'phone'),
          ),
        ]),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: (_busy || _cool > 0) ? null : _sendCode,
          icon: const Icon(Icons.send_outlined, size: 18),
          label: Text(_cool > 0 ? 'أعد الطلب بعد $_cool ثانية' : (_otpSent ? 'إرسال كود جديد' : 'إرسال كود التحقق')),
        ),
        if (_otpSent) ...[
          if (_sentMessage.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(_sentMessage, style: const TextStyle(color: Color(0xFF16A34A), fontWeight: FontWeight.w700, height: 1.6)),
          ],
          const SizedBox(height: 16),
          const Text('كود التحقق', style: TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          TextField(
            controller: _code,
            keyboardType: TextInputType.number,
            enabled: !_busy,
            decoration: const InputDecoration(hintText: 'الكود المكوّن من 6 أرقام'),
          ),
        ],
        if (_error != null) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: const Color(0xFFFEF2F2), borderRadius: BorderRadius.circular(12)),
            child: Text(_error!, style: const TextStyle(color: Color(0xFFB91C1C), fontWeight: FontWeight.w700, height: 1.6)),
          ),
        ],
        const SizedBox(height: 20),
        ElevatedButton(
          style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFB91C1C)),
          onPressed: (_busy || !_otpSent) ? null : _confirm,
          child: _busy
              ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Text('تأكيد طلب الحذف'),
        ),
        const SizedBox(height: 10),
        const Text(
          'مش هيتم حذف حاجة قبل ما تأكد الكود. ولو غيّرت رأيك بعد التأكيد، تقدر تلغي الطلب خلال 14 يوم.',
          textAlign: TextAlign.center,
          style: TextStyle(color: AppColors.muted, height: 1.7, fontSize: 12.5),
        ),
      ]),
    );
  }
}
