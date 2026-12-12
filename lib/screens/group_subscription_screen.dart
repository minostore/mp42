import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/api_functions.dart';
import '../services/course_groups_service.dart';
import '../services/group_plan_service.dart';
import '../services/payment_receipt_service.dart';
import '../theme/app_theme.dart';
import '../widgets/group_plan_usage.dart';
import '../widgets/identity_gate.dart';
import '../widgets/payment_method_picker.dart';

/// صفحة اشتراك المجموعة للمالك: الحالة الحالية، شريطا الاستخدام، جدول الشرائح،
/// ودفع الشريحة إما عبر بوابة الدفع (طريقة دفع + رقم + حساب تحويل + إيصال)
/// أو من رصيد المحفظة.
///
/// كل الأسعار والسعات من `getGroupPricing`، والحالة من `getGroupSubscription`،
/// والمبلغ النهائي من رد السيرفر. التطبيق لا يحسب أي رقم ولا يفعّل أي شيء.
class GroupSubscriptionScreen extends StatefulWidget {
  final String groupId;
  const GroupSubscriptionScreen({super.key, required this.groupId});

  @override
  State<GroupSubscriptionScreen> createState() => _GroupSubscriptionScreenState();
}

class _GroupSubscriptionScreenState extends State<GroupSubscriptionScreen> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _sub = const <String, dynamic>{};
  List<Map<String, dynamic>> _tiers = const <Map<String, dynamic>>[];
  int _discountPct = 0;
  String _walletBusyPlanId = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (widget.groupId.trim().isEmpty) {
      setState(() {
        _loading = false;
        _error = 'تعذر تحديد المجموعة. افتح الصفحة من داخل المجموعة.';
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final sub = await GroupPlanService.instance.subscription(widget.groupId);
      final pricing = await GroupPlanService.instance.pricing();
      final p = pricing?['pricing'];
      final tiers = (p is Map && p['tiers'] is List)
          ? (p['tiers'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : <Map<String, dynamic>>[];
      final disc = (pricing != null && pricing['nextGroupDiscountPct'] is num) ? (pricing['nextGroupDiscountPct'] as num).toInt() : 0;
      if (!mounted) return;
      setState(() {
        _sub = sub;
        _tiers = tiers;
        _discountPct = disc;
        _loading = false;
      });
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = (e.message ?? '').trim().isEmpty ? 'تعذر تحميل اشتراك المجموعة (الرمز: ${e.code})' : e.message!.trim();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'تعذر تحميل اشتراك المجموعة.\n$e';
      });
    }
  }

  Map<String, dynamic> get _subMap {
    final s = _sub['subscription'];
    return s is Map ? Map<String, dynamic>.from(s) : const <String, dynamic>{};
  }

  String get _state => (_sub['state'] ?? '').toString();
  bool get _isTrial => _subMap['trial'] == true || (_subMap['planId'] ?? '').toString() == 'trial';
  String get _currentPlanId => _isTrial ? '' : (_subMap['planId'] ?? '').toString();
  String get _renewPlanId => (_subMap['renewPlanId'] ?? '').toString();
  bool get _isWarningState => _state == 'grace' || _state == 'readonly' || _state == 'suspended';

  static double _price(Map<String, dynamic> t) => (t['price'] is num) ? (t['price'] as num).toDouble() : 0;
  static int _students(Map<String, dynamic> t) => (t['students'] is num) ? (t['students'] as num).toInt() : (int.tryParse('${t['students'] ?? ''}') ?? 0);
  static double _gb(Map<String, dynamic> t) => (t['gb'] is num) ? (t['gb'] as num).toDouble() : (double.tryParse('${t['gb'] ?? ''}') ?? 0);
  static String _money(num v) => v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(2);
  static String _gbLabel(double v) => v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(1);

  Map<String, dynamic>? _tierById(String id) {
    if (id.isEmpty) return null;
    for (final t in _tiers) {
      if ((t['id'] ?? '').toString() == id) return t;
    }
    return null;
  }

  String _periodEndLabel() {
    final ms = _subMap['periodEnd'];
    final v = ms is num ? ms.toInt() : 0;
    if (v <= 0) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(v);
    return '${d.year}/${d.month.toString().padLeft(2, '0')}/${d.day.toString().padLeft(2, '0')}';
  }

  bool _isCurrentTier(Map<String, dynamic> t) {
    final id = (t['id'] ?? '').toString();
    return id.isNotEmpty && id == _currentPlanId;
  }

  /// زر المحفظة: «تجديد من رصيد المحفظة (السعر)» أو «اشتراك من رصيد المحفظة (السعر)»،
  /// وللشريحة المختلفة «تغيير الشريحة من رصيد المحفظة (السعر)».
  String _walletLabel(Map<String, dynamic> t) {
    final price = '${_money(_price(t))} ج.م';
    if (_currentPlanId.isEmpty) return 'اشتراك من رصيد المحفظة ($price)';
    if (_isCurrentTier(t)) return 'تجديد من رصيد المحفظة ($price)';
    return 'تغيير الشريحة من رصيد المحفظة ($price)';
  }

  Future<void> _payWallet(Map<String, dynamic> t) async {
    final planId = (t['id'] ?? '').toString();
    if (planId.isEmpty || _walletBusyPlanId.isNotEmpty) return;
    setState(() => _walletBusyPlanId = planId);
    try {
      final sameOrNew = _currentPlanId.isEmpty || _isCurrentTier(t);
      final r = sameOrNew
          ? await GroupPlanService.instance.subscribe(groupId: widget.groupId, planId: planId)
          : await GroupPlanService.instance.upgrade(groupId: widget.groupId, planId: planId);
      if (!mounted) return;
      final price = r.price == null ? '' : ' بمبلغ ${_money(r.price!)} ج.م';
      final end = r.periodEnd.trim();
      setState(() => _walletBusyPlanId = '');
      bumpGroupUsage();
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('تم الخصم من المحفظة$price${end.isEmpty ? '' : '، والفترة الجديدة تنتهي $end'}'),
      ));
    } catch (e) {
      if (!mounted) return;
      setState(() => _walletBusyPlanId = '');
      if (await showIdentityRequiredIfNeeded(context, e)) return;
      if (!mounted) return;
      final msg = e is FirebaseFunctionsException
          ? ((e.message ?? '').trim().isEmpty ? 'تعذر الخصم من المحفظة (الرمز: ${e.code})' : e.message!.trim())
          : '$e';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  Future<void> _openGateway(Map<String, dynamic> t) async {
    final paid = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (c) => _GatewayDialog(groupId: widget.groupId, tier: t),
    );
    if (paid == true && mounted) {
      bumpGroupUsage();
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم تفعيل الاشتراك.')));
      }
    }
  }

  Widget _notice(String text, Color bg, Color fg) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
        child: Text(text, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: fg, height: 1.6)),
      );

  List<Widget> _statusWidgets() {
    final out = <Widget>[];
    final end = _periodEndLabel();
    if (_isWarningState) {
      final msg = _state == 'grace'
          ? 'انتهت فترة الاشتراك${end.isEmpty ? '' : ' ($end)'} — المجموعة في فترة سماح. جدّد الآن لتفادي الإيقاف.'
          : _state == 'readonly'
              ? 'المجموعة في وضع القراءة فقط — جدّد الاشتراك لاستعادة الرفع والإضافة.'
              : 'المجموعة موقوفة — جدّد الاشتراك لاستعادتها.';
      out.add(_notice(msg, const Color(0xFFFFF4E5), const Color(0xFF6B4E00)));
    }
    if (_isTrial) {
      out.add(_notice('أنت في الأسبوع المجاني للمجموعة. اختر شريحة وابدأ الاشتراك الشهري.', const Color(0xFFEAF3FF), const Color(0xFF1D4E89)));
    } else {
      final t = _tierById(_currentPlanId);
      if (t != null) {
        out.add(Text(
          'شريحتك الحالية: ${_students(t)} طالب • ${_gbLabel(_gb(t))} جيجا تخزين — ${_money(_price(t))} جنيه / شهر',
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, height: 1.6),
        ));
        if (end.isNotEmpty) {
          out.add(Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('الفترة الحالية تنتهي: $end', style: const TextStyle(fontSize: 12, color: AppColors.muted)),
          ));
        }
        final r = _tierById(_renewPlanId);
        if (r != null && _renewPlanId != _currentPlanId) {
          out.add(Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('التجديد التلقائي على: ${_students(r)} طالب • ${_gbLabel(_gb(r))} جيجا',
                style: const TextStyle(fontSize: 12, color: AppColors.muted)),
          ));
        }
      } else if (!_isWarningState) {
        out.add(_notice('مفيش شريحة مدفوعة على المجموعة. اختر شريحة وابدأ الاشتراك.', const Color(0xFFEAF3FF), const Color(0xFF1D4E89)));
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('اشتراك المجموعة')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 28),
          children: [
            if (_loading) const Padding(padding: EdgeInsets.symmetric(vertical: 24), child: Center(child: CircularProgressIndicator())),
            if (_error != null) ...[
              Text(_error!, style: const TextStyle(fontSize: 13, color: Color(0xFFDC2626), height: 1.6)),
              const SizedBox(height: 8),
              OutlinedButton(onPressed: _load, child: const Text('إعادة المحاولة')),
            ],
            if (!_loading && _error == null) ...[
              ..._statusWidgets(),
              const SizedBox(height: 6),
              GroupPlanUsageBars(groupId: widget.groupId, margin: EdgeInsets.zero),
              const SizedBox(height: 14),
              const Text('الشرائح المتاحة', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
              if (_discountPct > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text('خصم تعدد المجموعات الحالي: $_discountPct% — بيطبقه السيرفر على المبلغ المخصوم.',
                      style: const TextStyle(fontSize: 11.5, color: AppColors.muted)),
                ),
              const SizedBox(height: 8),
              if (_tiers.isEmpty)
                const Text('تعذر تحميل الشرائح من السيرفر. اسحب للتحديث.', style: TextStyle(fontSize: 12.5, color: AppColors.muted))
              else
                for (final t in _tiers) _tierCard(t),
              const SizedBox(height: 10),
              const Text('المبلغ النهائي بيحدده السيرفر على فاتورة الشريحة وأي إضافات سارية.',
                  style: TextStyle(fontSize: 11.5, color: AppColors.muted, height: 1.6)),
            ],
          ],
        ),
      ),
    );
  }

  Widget _tierCard(Map<String, dynamic> t) {
    final isCurrent = _isCurrentTier(t);
    final planId = (t['id'] ?? '').toString();
    final busy = _walletBusyPlanId == planId && planId.isNotEmpty;
    final anyBusy = _walletBusyPlanId.isNotEmpty;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: AppColors.white,
        border: Border.all(color: isCurrent ? AppColors.primary : AppColors.line, width: isCurrent ? 1.6 : 1),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Text('${_money(_price(t))} جنيه / شهر', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
            ),
            if (isCurrent)
              const Chip(
                label: Text('الحالية', style: TextStyle(fontSize: 11)),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
          ]),
          const SizedBox(height: 2),
          Text('${_students(t)} طالب • ${_gbLabel(_gb(t))} جيجا تخزين', style: const TextStyle(fontSize: 12.5, color: AppColors.muted)),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: anyBusy ? null : () => _openGateway(t),
              child: Text('ادفع عبر بوابة الدفع (${_money(_price(t))} ج.م + إضافات)'),
            ),
          ),
          const SizedBox(height: 6),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: anyBusy ? null : () => _payWallet(t),
              child: busy
                  ? const SizedBox(height: 16, width: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(_walletLabel(t)),
            ),
          ),
        ]),
      ),
    );
  }
}

/// حوار بوابة الدفع لشريحة واحدة: طريقة الدفع (مجموعات المنصة) ورقم الحساب/الهاتف،
/// ثم طلب على السيرفر بحساب التحويل ورقم الطلب، ومتابعة الحالة ورفع الإيصال.
/// مفيش أي نداء للسيرفر قبل ما المستخدم يختار ويضغط «تأكيد طلب الدفع».
class _GatewayDialog extends StatefulWidget {
  final String groupId;
  final Map<String, dynamic> tier;
  const _GatewayDialog({required this.groupId, required this.tier});

  @override
  State<_GatewayDialog> createState() => _GatewayDialogState();
}

enum _Step { pick, busy, order }

class _GatewayDialogState extends State<_GatewayDialog> {
  _Step _step = _Step.pick;
  final TextEditingController _phone = TextEditingController();
  List<Map<String, dynamic>> _methods = const <Map<String, dynamic>>[];
  bool _loadingMethods = true;
  String? _methodsError;
  String _methodId = '';
  String? _error;
  GroupPlanOrder? _order;
  bool _checking = false;
  bool _uploading = false;
  int _uploads = 0;
  String? _status;
  bool _activated = false;
  bool _rejected = false;
  bool _expired = false;

  String get _planId => (widget.tier['id'] ?? '').toString();
  static String _money(num v) => v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(2);
  static int _students(Map<String, dynamic> t) => (t['students'] is num) ? (t['students'] as num).toInt() : (int.tryParse('${t['students'] ?? ''}') ?? 0);
  static double _gb(Map<String, dynamic> t) => (t['gb'] is num) ? (t['gb'] as num).toDouble() : (double.tryParse('${t['gb'] ?? ''}') ?? 0);
  static String _gbLabel(double v) => v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(1);

  String get _digits => _phone.text.replaceAll(RegExp(r'[^0-9]'), '');
  bool get _phoneOk => _digits.length >= 8;

  @override
  void initState() {
    super.initState();
    _loadMethods();
  }

  @override
  void dispose() {
    _phone.dispose();
    super.dispose();
  }

  Future<void> _loadMethods() async {
    try {
      final snap = await FirebaseFirestore.instance
          .collection('paymentMethods')
          .where('active', isEqualTo: true)
          .get();
      final list = snap.docs.map((d) => <String, dynamic>{'id': d.id, ...d.data()}).toList();
      if (!mounted) return;
      setState(() {
        _methods = list;
        _loadingMethods = false;
        _methodsError = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingMethods = false;
        _methodsError = 'تعذر تحميل طرق الدفع.\n$e';
      });
    }
  }

  Future<void> _confirm() async {
    if (_methodId.isEmpty) {
      setState(() => _error = 'اختر طريقة الدفع');
      return;
    }
    if (!_phoneOk) {
      setState(() => _error = 'اكتب رقم الحساب/الهاتف الذي سيتم التحويل منه');
      return;
    }
    setState(() {
      _step = _Step.busy;
      _error = null;
    });
    try {
      final order = await GroupPlanService.instance.createOrder(
        groupId: widget.groupId,
        planId: _planId,
        paymentMethod: _methodId,
        phone: _phone.text.trim(),
      );
      if (!mounted) return;
      if (order.paymentId.isEmpty) {
        setState(() {
          _step = _Step.pick;
          _error = 'السيرفر أنشأ الطلب من غير رقم دفع. كلّم الدعم.';
        });
        return;
      }
      setState(() {
        _order = order;
        _step = _Step.order;
        _status = null;
      });
    } catch (e) {
      if (!mounted) return;
      if (await showIdentityRequiredIfNeeded(context, e)) {
        if (mounted) setState(() => _step = _Step.pick);
        return;
      }
      if (!mounted) return;
      setState(() {
        _step = _Step.pick;
        _error = e is FirebaseFunctionsException
            ? ((e.message ?? '').trim().isEmpty ? 'تعذر إنشاء طلب الدفع (الرمز: ${e.code})' : e.message!.trim())
            : '$e';
      });
    }
  }

  Future<void> _check() async {
    final order = _order;
    if (order == null || _checking || _activated || _expired) return;
    setState(() {
      _checking = true;
      _status = 'بنتحقق من التحويل...';
    });
    for (var i = 0; i < 24; i++) {
      try {
        final st = await GroupPlanService.instance.checkStatus(order.paymentId);
        if (!mounted) return;
        if (st.activated) {
          setState(() {
            _activated = true;
            _checking = false;
            _status = 'تم تأكيد الدفع وتفعيل الاشتراك.';
          });
          return;
        }
        if (st.status.toLowerCase().contains('expired')) {
          setState(() {
            _expired = true;
            _checking = false;
            _status = 'انتهت صلاحية الطلب (180 دقيقة). اعمل طلب جديد.';
          });
          return;
        }
        if (st.rejected) {
          setState(() {
            _rejected = true;
            _checking = false;
            final why = [st.rejectReason, st.rejectNote].where((e) => e.trim().isNotEmpty).join(' — ');
            _status = why.isEmpty ? 'الدفع مرفوض. راجع بيانات التحويل.' : 'الدفع مرفوض: $why';
          });
          return;
        }
        setState(() {
          _status = st.needsReceipt
              ? 'التحويل وصل ومحتاج إيصال. ارفع صورة الإيصال.'
              : 'لسه مفيش تأكيد من السيرفر... (${i + 1}/24)';
        });
      } catch (e) {
        if (!mounted) return;
        setState(() => _status = e is FirebaseFunctionsException
            ? ((e.message ?? '').trim().isEmpty ? 'تعذر التحقق (الرمز: ${e.code})' : e.message!.trim())
            : 'تعذر التحقق: $e');
      }
      await Future<void>.delayed(const Duration(seconds: 5));
      if (!mounted) return;
    }
    if (mounted) {
      setState(() {
        _checking = false;
        _status = 'لسه مفيش تأكيد. لو حوّلت، اضغط «تحقق من الدفع» تاني بعد شوية.';
      });
    }
  }

  Future<void> _uploadReceipt() async {
    final order = _order;
    if (order == null || _uploading || _activated || _expired) return;
    if (_uploads >= 3) {
      setState(() => _status = 'الحد الأقصى 3 إيصالات للطلب الواحد.');
      return;
    }
    PickedReceipt? picked;
    try {
      picked = await PaymentReceiptService.instance.pick();
    } catch (e) {
      setState(() => _status = '$e');
      return;
    }
    if (picked == null) return;
    final ct = picked.contentType.toLowerCase();
    if (ct != 'image/jpeg' && ct != 'image/png' && ct != 'image/webp') {
      setState(() => _status = 'الإيصال لازم يكون صورة JPG أو PNG أو WEBP.');
      return;
    }
    setState(() {
      _uploading = true;
      _status = 'بنرفع الإيصال...';
    });
    final r = await PaymentReceiptService.instance.upload(order.paymentId, picked);
    if (!mounted) return;
    setState(() {
      _uploading = false;
      if (r.uploaded) {
        _uploads++;
        _status = 'الإيصال وصل، بنتحقق من التحويل.';
      } else {
        _status = r.error ?? 'تعذر رفع الإيصال. جرّب تاني.';
      }
    });
    if (r.uploaded) await _check();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('دفع الاشتراك عبر بوابة الدفع'),
      content: SingleChildScrollView(child: _body()),
      actions: _actions(),
    );
  }

  Widget _body() {
    if (_step == _Step.busy) {
      return Column(mainAxisSize: MainAxisSize.min, children: [
        const Padding(padding: EdgeInsets.symmetric(vertical: 16), child: CircularProgressIndicator()),
        Text(_status ?? 'بننشئ طلب الدفع...', style: const TextStyle(height: 1.6)),
      ]);
    }
    if (_step == _Step.order) return _orderBody();
    return _pickBody();
  }

  Widget _pickBody() {
    final t = widget.tier;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(
        'الشريحة: ${_students(t)} طالب / ${_gbLabel(_gb(t))} جيجا. المبلغ النهائي من فاتورة السيرفر ويشمل أي إضافات سارية على المجموعة.',
        style: const TextStyle(height: 1.7, fontSize: 13),
      ),
      const SizedBox(height: 12),
      const Text('طريقة الدفع', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
      const SizedBox(height: 8),
      if (_loadingMethods)
        const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Center(child: CircularProgressIndicator()))
      else if (_methodsError != null) ...[
        Text(_methodsError!, style: const TextStyle(fontSize: 12.5, color: Color(0xFFDC2626), height: 1.6)),
        const SizedBox(height: 6),
        OutlinedButton(onPressed: _loadMethods, child: const Text('إعادة المحاولة')),
      ] else
        PaymentMethodPicker(
          methods: _methods,
          value: _methodId,
          onChanged: (id) => setState(() => _methodId = id),
        ),
      const SizedBox(height: 4),
      TextField(
        controller: _phone,
        keyboardType: TextInputType.phone,
        textDirection: TextDirection.ltr,
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9+\s-]'))],
        decoration: const InputDecoration(
          labelText: 'رقم الحساب/الهاتف الذي سيتم التحويل منه *',
          hintText: '01xxxxxxxxx',
        ),
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
      ),
      if (_error != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(_error!, style: const TextStyle(color: Color(0xFFDC2626), height: 1.6, fontWeight: FontWeight.w700)),
        ),
      const SizedBox(height: 10),
      const Text(
        'اضغط «تأكيد» أولًا ثم حوّل المبلغ بالضبط. رقم العملية لا يُقبل مرتين، والاشتراك يتفعل مرة واحدة.',
        style: TextStyle(fontSize: 12, height: 1.6, color: Color(0xFF15803D), fontWeight: FontWeight.w700),
      ),
    ]);
  }

  Widget _orderBody() {
    final order = _order;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (order != null && order.amount != null)
        Text('المبلغ: ${_money(order.amount!)} ج.م', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
      if (order != null && order.orderNumber.isNotEmpty)
        Row(children: [
          Expanded(child: Text('رقم الطلب: ${order.orderNumber}', textDirection: TextDirection.ltr)),
          IconButton(
            tooltip: 'نسخ رقم الطلب',
            icon: const Icon(Icons.copy, size: 18),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: order.orderNumber));
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم نسخ رقم الطلب')));
            },
          ),
        ]),
      if (order != null && order.paymentMethodName.isNotEmpty)
        Text('طريقة الدفع: ${order.paymentMethodName}', style: const TextStyle(fontWeight: FontWeight.w700)),
      const SizedBox(height: 8),
      if (order != null && order.accounts.isEmpty)
        const Text('مفيش حساب تحويل في الرد. كلّم الدعم.', style: TextStyle(color: Color(0xFFDC2626)))
      else if (order != null) ...[
        const Text('حوّل المبلغ على الحساب ده:', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        for (final a in order.accounts)
          Container(
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(color: AppColors.paperDim, borderRadius: BorderRadius.circular(10)),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (a.label.isNotEmpty) Text(a.label, style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                  Text(a.number, textDirection: TextDirection.ltr, style: const TextStyle(fontWeight: FontWeight.w800)),
                ]),
              ),
              IconButton(
                tooltip: 'نسخ',
                icon: const Icon(Icons.copy, size: 18),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: a.number));
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم نسخ الحساب')));
                },
              ),
            ]),
          ),
      ],
      const SizedBox(height: 6),
      const Text('بعد التحويل ارفع صورة الإيصال واضغط «تحقق من الدفع». التفعيل بيتم على السيرفر بعد مطابقة التحويل.',
          style: TextStyle(fontSize: 12, color: AppColors.muted, height: 1.6)),
      if (_status != null)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Text(_status!,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.6,
                fontWeight: FontWeight.w700,
                color: _activated ? const Color(0xFF15803D) : (_rejected ? const Color(0xFFDC2626) : AppColors.muted),
              )),
        ),
      if (_checking || _uploading) const Padding(padding: EdgeInsets.only(top: 10), child: LinearProgressIndicator(minHeight: 3)),
    ]);
  }

  List<Widget> _actions() {
    if (_step == _Step.busy) return const [SizedBox.shrink()];
    if (_step == _Step.pick) {
      return [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
        FilledButton(
          onPressed: (_loadingMethods || _methods.isEmpty) ? null : _confirm,
          child: const Text('تأكيد طلب الدفع'),
        ),
      ];
    }
    if (_activated) {
      return [FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('تمام'))];
    }
    if (_expired) {
      return [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إغلاق')),
        FilledButton(
          onPressed: () {
            setState(() {
              _expired = false;
              _rejected = false;
              _order = null;
              _uploads = 0;
              _status = null;
              _step = _Step.pick;
            });
          },
          child: const Text('إنشاء طلب جديد'),
        ),
      ];
    }
    return [
      TextButton(onPressed: _checking ? null : () => Navigator.pop(context, false), child: const Text('إغلاق')),
      OutlinedButton(
        onPressed: (_checking || _uploading) ? null : _uploadReceipt,
        child: Text(_uploads == 0 ? 'ارفع الإيصال' : 'إيصال تاني (${_uploads}/3)'),
      ),
      FilledButton(onPressed: _checking ? null : _check, child: Text(_rejected ? 'تحقق تاني' : 'تحقق من الدفع')),
    ];
  }
}
