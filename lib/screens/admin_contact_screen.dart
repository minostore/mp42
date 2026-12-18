import 'dart:async';

import 'package:flutter/material.dart';

import '../services/admin_contact_service.dart';
import '../services/api_functions.dart';
import '../theme/app_theme.dart';

/// توثيق حساب الإدارة: ربط الإيميل والرقم مرة واحدة، وتغييرهما بخطوتين
/// (كود على القناة القديمة، ثم كود على القيمة الجديدة).
/// الخطوة المعروضة تأتي من السيرفر (nextStep) ولا تُحسب في التطبيق.
class AdminContactScreen extends StatefulWidget {
  const AdminContactScreen({super.key});
  @override
  State<AdminContactScreen> createState() => _AdminContactScreenState();
}

class _AdminContactScreenState extends State<AdminContactScreen> {
  final _svc = AdminContactService();
  final _valueCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();

  AdminContactState? _state;
  AdminContactStep? _step;
  AdminOtpSent? _sent;
  bool _loading = true;
  bool _busy = false;
  bool _sentPhase = false;
  String? _error;
  Timer? _timer;
  int _resendIn = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _valueCtrl.dispose();
    _codeCtrl.dispose();
    super.dispose();
  }

  String _friendly(Object e) {
    if (e is FirebaseFunctionsException) {
      final m = (e.message ?? '').trim();
      return m.isEmpty ? 'تعذر تنفيذ الطلب' : m;
    }
    return 'تعذر تنفيذ الطلب: $e';
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  void _startCountdown(int seconds) {
    _timer?.cancel();
    setState(() => _resendIn = seconds < 0 ? 0 : seconds);
    if (_resendIn <= 0) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(() => _resendIn = _resendIn - 1);
      if (_resendIn <= 0) t.cancel();
    });
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final s = await _svc.state();
      if (!mounted) return;
      setState(() {
        _state = s;
        _step = s.nextStep;
        _sentPhase = false;
        _sent = null;
        _valueCtrl.clear();
        _codeCtrl.clear();
      });
    } catch (e) {
      if (mounted) setState(() => _error = _friendly(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  bool _validEmail(String v) => RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(v.trim());
  bool _validPhone(String v) {
    final t = v.trim();
    if (!t.startsWith('+')) return false;
    final digits = t.replaceAll(RegExp(r'[^0-9]'), '');
    return digits.length >= 8 && digits.length <= 15;
  }

  String? _validateNewValue(AdminContactStep step, String v) {
    if (step.isEmailTarget) return _validEmail(v) ? null : 'أدخل إيميلًا صحيحًا';
    return _validPhone(v) ? null : 'اكتب الرقم بالصيغة الدولية، مثل +201234567890';
  }

  /// بدء تغيير قيمة مسجّلة: أول خطوة كود على القناة القديمة (بدون target).
  Future<void> _startChange(String action) async {
    setState(() => _busy = true);
    try {
      final sent = await _svc.requestOtp(action: action);
      if (!mounted) return;
      setState(() {
        _step = AdminContactStep(action: action, step: sent.step, channel: sent.channel);
        _sent = sent;
        _sentPhase = true;
        _codeCtrl.clear();
      });
      _startCountdown(sent.nextSendAllowedInSeconds);
      _snack('اتبعت الكود');
    } catch (e) {
      if (e is FirebaseFunctionsException && e.code == 'resource-exhausted') {
        final r = otpRetryAfterSeconds(e);
        _snack(r == null ? 'تعذر إرسال الكود' : 'استنى $r ثانية قبل ما تبعت تاني');
        if (r != null) _startCountdown(r);
      } else {
        _snack('تعذر إرسال الكود');
        if (e is FirebaseFunctionsException && (e.message ?? '').isNotEmpty) _snack(e.message!);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// بدء ربط لأول مرة أو خطوة القيمة الجديدة: محتاج القيمة أولًا.
  void _beginValueStep(AdminContactStep step) {
    setState(() {
      _step = step;
      _sentPhase = false;
      _sent = null;
      _valueCtrl.clear();
      _codeCtrl.clear();
    });
  }

  Future<void> _send() async {
    final step = _step;
    if (step == null) return;
    String? target;
    if (step.isNewValue) {
      final err = _validateNewValue(step, _valueCtrl.text);
      if (err != null) {
        _snack(err);
        return;
      }
      target = _valueCtrl.text.trim();
    }
    setState(() => _busy = true);
    try {
      final sent = await _svc.requestOtp(action: step.action, target: target);
      if (!mounted) return;
      setState(() {
        _sent = sent;
        _sentPhase = true;
        _step = AdminContactStep(action: step.action, step: sent.step.isEmpty ? step.step : sent.step, channel: sent.channel.isEmpty ? step.channel : sent.channel, targetKind: step.targetKind);
        _codeCtrl.clear();
      });
      _startCountdown(sent.nextSendAllowedInSeconds);
      _snack('اتبعت الكود');
    } catch (e) {
      if (e is FirebaseFunctionsException && e.code == 'resource-exhausted') {
        final r = otpRetryAfterSeconds(e);
        _snack(r == null ? 'تعذر إرسال الكود' : 'استنى $r ثانية قبل ما تبعت تاني');
        if (r != null) _startCountdown(r);
      } else {
        _snack('تعذر إرسال الكود');
        if (e is FirebaseFunctionsException && (e.message ?? '').isNotEmpty) _snack(e.message!);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verify() async {
    final step = _step;
    if (step == null) return;
    final code = _codeCtrl.text.replaceAll(RegExp(r'[^0-9]'), '');
    if (code.length < 4) {
      _snack('اكتب الكود كاملًا');
      return;
    }
    setState(() => _busy = true);
    try {
      final res = await _svc.verifyOtp(
        action: step.action,
        code: code,
        target: step.isNewValue ? _valueCtrl.text.trim() : null,
      );
      if (!mounted) return;
      if (res.done) {
        _snack('تم التوثيق');
        await _load();
        return;
      }
      // خطوة تانية: القيمة الجديدة.
      final next = res.nextStep;
      final nextAction = next != null && next.action.isNotEmpty ? next.action : step.action;
      final wantsEmail = next != null && next.targetKind.isNotEmpty
          ? next.targetKind == 'new_email'
          : !step.isEmailTarget;
      if (step.step == 'old' || next != null) _snack('خطوة أولى تمام');
      setState(() {
        _sentPhase = false;
        _sent = null;
        _codeCtrl.clear();
        _valueCtrl.clear();
        _step = AdminContactStep(
          action: nextAction,
          step: 'new',
          channel: next?.channel ?? '',
          targetKind: wantsEmail ? 'new_email' : 'new_phone',
        );
      });
    } catch (e) {
      if (e is FirebaseFunctionsException) {
        if (e.code == 'invalid-argument') {
          _snack('الكود مش صحيح');
          if ((e.message ?? '').isNotEmpty) _snack(e.message!);
        } else if (e.code == 'deadline-exceeded' || e.code == 'resource-exhausted') {
          _snack((e.message ?? '').trim().isEmpty ? 'تعذر التحقق' : e.message!);
          if (e.code == 'resource-exhausted') {
            await _load();
          }
        } else {
          _snack(_friendly(e));
        }
      } else {
        _snack(_friendly(e));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String? _stepLine(AdminContactStep? s) {
    if (s == null) return null;
    switch (s.action) {
      case 'bind_email':
        return 'اربط إيميلك مرة واحدة بكود يوصلك على الإيميل.';
      case 'bind_phone':
        return 'اربط رقمك مرة واحدة بكود يوصلك على واتساب.';
      case 'change_email':
        return s.step == 'new'
            ? 'تاني خطوة: كود على الإيميل الجديد — اكتب الإيميل الجديد مع الكود.'
            : 'أول خطوة: كود على الرقم المسجل (واتساب).';
      case 'change_phone':
        return s.step == 'new'
            ? 'تاني خطوة: كود على الرقم الجديد — اكتب الرقم الجديد مع الكود.'
            : 'أول خطوة: كود على الإيميل المسجل.';
      default:
        return null;
    }
  }

  Widget _boundRow(String label, String value, bool bound) {
    final color = bound ? AppColors.primaryDark : AppColors.accent;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(children: [
        SizedBox(width: 64, child: Text(label, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5))),
        Expanded(
          child: Text(
            bound && value.isNotEmpty ? value : '—',
            textDirection: TextDirection.ltr,
            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: bound ? AppColors.ink : AppColors.muted),
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(color: color.withOpacity(.12), borderRadius: BorderRadius.circular(20)),
          child: Text(bound ? 'موثّق' : 'مش موثّق', style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 11.5)),
        ),
      ]),
    );
  }

  Widget _stepPanel(AdminContactState s) {
    final step = _step;
    final line = _stepLine(step);
    if (step == null || line == null) {
      // مفيش خطوة جارية: أزرار البدء أو التغيير.
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (!s.emailBound)
          OutlinedButton.icon(
            onPressed: _busy ? null : () => _beginValueStep(const AdminContactStep(action: 'bind_email', step: 'only', channel: 'email', targetKind: 'new_email')),
            icon: const Icon(Icons.alternate_email, size: 18),
            label: const Text('ربط الإيميل'),
          ),
        if (!s.phoneBound)
          OutlinedButton.icon(
            onPressed: _busy ? null : () => _beginValueStep(const AdminContactStep(action: 'bind_phone', step: 'only', channel: 'whatsapp', targetKind: 'new_phone')),
            icon: const Icon(Icons.phone_iphone, size: 18),
            label: const Text('ربط الرقم'),
          ),
        if (s.emailBound)
          OutlinedButton.icon(
            onPressed: _busy ? null : () => _startChange('change_email'),
            icon: const Icon(Icons.sync_alt, size: 18),
            label: const Text('تغيير الإيميل'),
          ),
        if (s.phoneBound)
          OutlinedButton.icon(
            onPressed: _busy ? null : () => _startChange('change_phone'),
            icon: const Icon(Icons.sync_alt, size: 18),
            label: const Text('تغيير الرقم'),
          ),
      ]);
    }

    final needsValue = step.isNewValue && !_sentPhase;
    final hint = step.isEmailTarget ? 'الإيميل الجديد' : '+201234567890';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: AppColors.primaryLight, borderRadius: BorderRadius.circular(12)),
        child: Text(line, style: const TextStyle(height: 1.8, fontSize: 13, color: AppColors.ink, fontWeight: FontWeight.w700)),
      ),
      const SizedBox(height: 12),
      if (needsValue || _sentPhase) ...[
        if (step.isNewValue)
          TextField(
            controller: _valueCtrl,
            enabled: !_sentPhase,
            keyboardType: step.isEmailTarget ? TextInputType.emailAddress : TextInputType.phone,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(hintText: hint, border: const OutlineInputBorder(), isDense: true),
          ),
        const SizedBox(height: 10),
      ],
      if (_sentPhase) ...[
        if ((_sent?.maskedTarget ?? '').isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text('اتبعت على ${_sent!.maskedTarget}', style: const TextStyle(fontSize: 12.5, color: AppColors.muted, fontWeight: FontWeight.w700)),
          ),
        TextField(
          controller: _codeCtrl,
          keyboardType: TextInputType.number,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 20, letterSpacing: 6, fontWeight: FontWeight.w800),
          decoration: const InputDecoration(hintText: 'الكود (6 أرقام)', border: OutlineInputBorder(), isDense: true),
        ),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
            child: FilledButton(
              onPressed: _busy ? null : _verify,
              child: const Text('تأكيد'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: OutlinedButton(
              onPressed: (_busy || _resendIn > 0) ? null : _send,
              child: Text(_resendIn > 0 ? 'ابعت كود تاني ($_resendIn)' : 'ابعت كود تاني'),
            ),
          ),
        ]),
      ] else
        FilledButton(
          onPressed: _busy ? null : _send,
          child: const Text('ابعت الكود'),
        ),
      const SizedBox(height: 6),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton(
          onPressed: _busy ? null : _load,
          child: const Text('إلغاء والبدء من جديد'),
        ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final s = _state;
    return Scaffold(
      appBar: AppBar(title: const Text('توثيق حسابي (إيميل + رقم)')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_loading || _busy) const LinearProgressIndicator(minHeight: 2),
            if (_error != null)
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: AppColors.accentLight, borderRadius: BorderRadius.circular(12)),
                child: Row(children: [
                  const Icon(Icons.error_outline, color: AppColors.accent, size: 20),
                  const SizedBox(width: 8),
                  Expanded(child: Text(_error!, style: const TextStyle(color: AppColors.accent, fontWeight: FontWeight.w700, height: 1.6))),
                  TextButton(onPressed: _load, child: const Text('إعادة')),
                ]),
              ),
            if (s != null)
              Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    const Text('توثيق حسابي (إيميل + رقم)', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
                    const SizedBox(height: 10),
                    _boundRow('الإيميل:', s.emailBoundValue, s.emailBound),
                    _boundRow('الرقم:', s.phoneBoundValue, s.phoneBound),
                    const Divider(height: 24),
                    _stepPanel(s),
                    const SizedBox(height: 6),
                    const Text(
                      'الربط مرة واحدة. أي تغيير بعد كده لازم يعدّي على القناتين: القديمة الأول وبعدها الجديدة.',
                      style: TextStyle(height: 1.8, fontSize: 12.5, color: AppColors.muted),
                    ),
                  ]),
                ),
              )
            else if (!_loading && _error == null)
              const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator())),
          ],
        ),
      ),
    );
  }
}
