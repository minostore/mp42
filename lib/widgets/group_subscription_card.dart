import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/api_functions.dart';
import '../services/course_groups_service.dart';
import '../services/group_plan_service.dart';
import '../services/payment_receipt_service.dart';
import '../theme/app_theme.dart';
import 'identity_gate.dart';

/// كارت اشتراك المجموعة للمالك: الحالة الحالية، الشريحة وسعرها وسعتها، انتهاء الفترة،
/// جدول الشرائح من السيرفر، والحالية معلّمة، وتجديد أو ترقية أو تخفيض.
///
/// كل الأسعار والسعات من `getGroupPricing`، والحالة من `getGroupSubscription`،
/// والمبلغ المخصوم من رد السيرفر. التطبيق لا يحسب أي رقم.
/// الدفع من المحفظة فقط حاليًا، ورسالة السيرفر بتظهر بنصها.
class GroupSubscriptionCard extends StatefulWidget {
  final String groupId;

  /// بيانات جاهزة للاختبارات واللقطات بدل الشبكة (زي previewCredit في شاشة رصيد الجلسات).
  final Map<String, dynamic>? previewSubscription;
  final List<Map<String, dynamic>>? previewTiers;
  const GroupSubscriptionCard({super.key, required this.groupId, this.previewSubscription, this.previewTiers});

  @override
  State<GroupSubscriptionCard> createState() => _GroupSubscriptionCardState();
}

class _GroupSubscriptionCardState extends State<GroupSubscriptionCard> {
  bool _loading = true;
  bool _busy = false;
  String? _error;
  String? _msg;
  Map<String, dynamic> _sub = const <String, dynamic>{};
  List<Map<String, dynamic>> _tiers = const <Map<String, dynamic>>[];
  int _discountPct = 0;
  int _seenRevision = 0;

  /// دفع الاشتراك بالتحويل: طلب على السيرفر، عرض حساب التحويل ورقم الطلب والمبلغ،
  /// ثم متابعة checkPaymentStatus لحد ما السيرفر نفسه يفعّل الاشتراك.
  Future<void> _payWithGateway(Map<String, dynamic> t) async {
    final planId = (t['id'] ?? '').toString();
    if (planId.isEmpty) return;
    setState(() {
      _busy = true;
      _msg = null;
    });
    GroupPlanOrder order;
    try {
      order = await GroupPlanService.instance.createOrder(groupId: widget.groupId, planId: planId);
    } catch (e) {
      if (!mounted) return;
      if (await showIdentityRequiredIfNeeded(context, e)) return;
      setState(() {
        _busy = false;
        _msg = e is FirebaseFunctionsException
            ? ((e.message ?? '').trim().isEmpty ? 'تعذر إنشاء طلب الدفع (الرمز: ${e.code})' : e.message!.trim())
            : '$e';
      });
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (order.paymentId.isEmpty) {
      setState(() => _msg = 'السيرفر أنشأ الطلب من غير رقم دفع. كلّم الدعم.');
      return;
    }
    final result = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (c) => _TransferDialog(order: order, planId: planId),
    );
    if (!mounted) return;
    if (result == 'activated') {
      bumpGroupUsage();
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم تفعيل الاشتراك.')));
      await _load();
    } else if (result == 'expired') {
      // الطلب انتهت صلاحيته (180 دقيقة): طلب جديد بنفس الشريحة.
      await _payWithGateway(t);
    }
  }

  @override
  void initState() {
    super.initState();
    _seenRevision = groupUsageRevision.value;
    groupUsageRevision.addListener(_onRevision);
    _load();
  }

  @override
  void dispose() {
    groupUsageRevision.removeListener(_onRevision);
    super.dispose();
  }

  void _onRevision() {
    if (groupUsageRevision.value == _seenRevision) return;
    _seenRevision = groupUsageRevision.value;
    _load();
  }

  Future<void> _load() async {
    if (widget.previewSubscription == null && widget.groupId.trim().isEmpty) {
      setState(() {
        _loading = false;
        _error = 'تعذر تحديد المجموعة. افتح الكارت من داخل المجموعة.';
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final sub = widget.previewSubscription ?? await GroupPlanService.instance.subscription(widget.groupId);
      final pricing = widget.previewTiers != null ? null : await GroupPlanService.instance.pricing();
      final p = pricing?['pricing'];
      final tiers = widget.previewTiers ??
          ((p is Map && p['tiers'] is List)
              ? (p['tiers'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
              : <Map<String, dynamic>>[]);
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

  String _actionLabel(Map<String, dynamic> t) {
    final id = (t['id'] ?? '').toString();
    if (_currentPlanId.isEmpty) return 'اشترك';
    if (id == _currentPlanId) return 'تجديد';
    final cur = _tierById(_currentPlanId);
    if (cur == null) return 'اختيار';
    final a = _students(t), b = _students(cur);
    if (a > b) return 'ترقية';
    if (a < b) return 'تخفيض';
    return 'تغيير';
  }

  Future<void> _act(Map<String, dynamic> t) async {
    if (_busy) return;
    final planId = (t['id'] ?? '').toString();
    if (planId.isEmpty) return;
    final isCurrent = planId == _currentPlanId;
    final hasCurrent = _currentPlanId.isNotEmpty;
    final label = '${_students(t)} طالب / ${_gbLabel(_gb(t))} جيجا';
    final priceLabel = '${_money(_price(t))} جنيه';
    final body = !hasCurrent
        ? 'هيبدأ اشتراك شهري على شريحة $label بسعر $priceLabel. المبلغ النهائي بيحدده السيرفر.'
        : isCurrent
            ? 'هيتجدد نفس الشريحة ($label). لو الاشتراك ساري، الشهر الجديد يبدأ بعد نهاية الفترة الحالية؛ ولو منتهي أو في فترة سماح يبدأ من الآن. المبلغ بيحدده السيرفر.'
            : 'الشريحة الجديدة: $label بسعر $priceLabel. سيتم إيقاف العمل بالشريحة الحالية مع إلغاء الأيام المتبقية منها، ويبدأ الشهر الجديد من اليوم. المبلغ بيحدده السيرفر.';
    final choice = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(!hasCurrent ? 'بدء الاشتراك' : isCurrent ? 'تجديد الاشتراك' : 'تغيير الشريحة'),
        content: Text('$body\n\nاختار طريقة الدفع: البطاقة عبر بوابة المنصة، أو رصيد محفظتك.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('إلغاء')),
          OutlinedButton(onPressed: () => Navigator.pop(c, 'wallet'), child: const Text('الدفع من المحفظة')),
          FilledButton(onPressed: () => Navigator.pop(c, 'gateway'), child: const Text('الدفع بالبطاقة')),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'gateway') {
      await _payWithGateway(t);
      return;
    }
    setState(() {
      _busy = true;
      _msg = null;
    });
    try {
      final r = (isCurrent || !hasCurrent)
          ? await GroupPlanService.instance.subscribe(groupId: widget.groupId, planId: planId)
          : await GroupPlanService.instance.upgrade(groupId: widget.groupId, planId: planId);
      if (!mounted) return;
      final price = r.price == null ? '' : ' بمبلغ ${_money(r.price!)} ج.م';
      final end = r.periodEnd.trim();
      final head = isCurrent ? 'تم تجديد الاشتراك' : hasCurrent ? 'تم تغيير الشريحة' : 'تم بدء الاشتراك';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$head$price${end.isEmpty ? '' : '، والفترة الجديدة تنتهي $end'}')));
      bumpGroupUsage();
      await _load();
    } catch (e) {
      if (!mounted) return;
      if (await showIdentityRequiredIfNeeded(context, e)) return;
      setState(() => _msg = e is FirebaseFunctionsException
          ? ((e.message ?? '').trim().isEmpty ? 'تعذر تنفيذ العملية (الرمز: ${e.code})' : e.message!.trim())
          : '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _notice(String text, Color bg, Color fg) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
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
      out.add(_notice('أنت في الأسبوع المجاني للمجموعة. اختر شريحة وابدأ الاشتراك الشهري — الدفع من محفظتك.', const Color(0xFFEAF3FF), const Color(0xFF1D4E89)));
    } else {
      final t = _tierById(_currentPlanId);
      if (t != null) {
        out.add(Text(
          'شريحتك الحالية: ${_students(t)} طالب • ${_gbLabel(_gb(t))} جيجا تخزين — ${_money(_price(t))} جنيه / شهر',
          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
        ));
        if (end.isNotEmpty) {
          out.add(Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text('الفترة الحالية تنتهي: $end', style: const TextStyle(fontSize: 12, color: AppColors.muted)),
          ));
        }
        final r = _tierById(_renewPlanId);
        if (r != null && _renewPlanId != _currentPlanId) {
          out.add(Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text('التجديد التلقائي على: ${_students(r)} طالب • ${_gbLabel(_gb(r))} جيجا',
                style: const TextStyle(fontSize: 12, color: AppColors.muted)),
          ));
        }
      } else if (!_isWarningState) {
        out.add(_notice('مفيش شريحة مدفوعة على المجموعة. اختر شريحة وابدأ الاشتراك — الدفع من محفظتك.', const Color(0xFFEAF3FF), const Color(0xFF1D4E89)));
      }
    }
    return out;
  }

  Widget _tierTile(Map<String, dynamic> t) {
    final id = (t['id'] ?? '').toString();
    final isCurrent = id.isNotEmpty && id == _currentPlanId;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        border: Border.all(color: isCurrent ? AppColors.primary : AppColors.line, width: isCurrent ? 1.6 : 1),
        borderRadius: BorderRadius.circular(12),
      ),
      child: ListTile(
        dense: true,
        title: Row(children: [
          Expanded(
            child: Text('${_money(_price(t))} جنيه / شهر', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
          ),
          if (isCurrent)
            const Chip(
              label: Text('الحالية', style: TextStyle(fontSize: 10.5)),
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
        ]),
        subtitle: Text('${_students(t)} طالب • ${_gbLabel(_gb(t))} جيجا تخزين', style: const TextStyle(fontSize: 12)),
        trailing: Text(
          _actionLabel(t),
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5, color: _busy ? AppColors.muted : AppColors.primary),
        ),
        onTap: _busy ? null : () => _act(t),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(Icons.workspace_premium_outlined, size: 18, color: AppColors.accent),
            const SizedBox(width: 6),
            const Expanded(
              child: Text('اشتراك المجموعة', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
            ),
            if (!_loading)
              TextButton(onPressed: _busy ? null : _load, child: const Text('تحديث')),
          ]),
          if (_loading)
            const Padding(padding: EdgeInsets.symmetric(vertical: 10), child: LinearProgressIndicator(minHeight: 3)),
          if (_error != null) ...[
            Text(_error!, style: const TextStyle(fontSize: 12.5, color: Color(0xFFDC2626), height: 1.6)),
            const SizedBox(height: 6),
            OutlinedButton(onPressed: _load, child: const Text('إعادة المحاولة')),
          ],
          if (!_loading && _error == null) ...[
            ..._statusWidgets(),
            const SizedBox(height: 8),
            const Text('الشرائح المتاحة', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
            if (_discountPct > 0)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text('خصم تعدد المجموعات الحالي: $_discountPct% — بيطبقه السيرفر على المبلغ المخصوم.',
                    style: const TextStyle(fontSize: 11.5, color: AppColors.muted)),
              ),
            const SizedBox(height: 6),
            if (_tiers.isEmpty)
              const Text('تعذر تحميل الشرائح من السيرفر. اضغط تحديث.', style: TextStyle(fontSize: 12.5, color: AppColors.muted))
            else
              for (final t in _tiers) _tierTile(t),
            const SizedBox(height: 2),
            const Text('الدفع من رصيد محفظتك، والمبلغ النهائي بيحدده السيرفر.', style: TextStyle(fontSize: 11.5, color: AppColors.muted)),
            if (_msg != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_msg!, style: const TextStyle(fontSize: 12.5, color: Color(0xFFDC2626), height: 1.6)),
              ),
            if (_busy) const Padding(padding: EdgeInsets.only(top: 10), child: LinearProgressIndicator(minHeight: 3)),
          ],
        ]),
      ),
    );
  }
}

/// حوار التحويل: المبلغ ورقم الطلب وحساب التحويل، ثم متابعة حالة الدفع من السيرفر.
class _TransferDialog extends StatefulWidget {
  final GroupPlanOrder order;
  final String planId;
  const _TransferDialog({required this.order, required this.planId});

  @override
  State<_TransferDialog> createState() => _TransferDialogState();
}

class _TransferDialogState extends State<_TransferDialog> {
  bool _checking = false;
  bool _uploading = false;
  int _uploads = 0;
  String? _status;
  bool _activated = false;
  bool _rejected = false;
  bool _expired = false;

  static String _money(num v) => v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  Future<void> _check() async {
    if (_checking || _activated) return;
    setState(() {
      _checking = true;
      _status = 'بنتحقق من التحويل...';
    });
    for (var i = 0; i < 24; i++) {
      try {
        final st = await GroupPlanService.instance.checkStatus(widget.order.paymentId);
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
            _status = 'انتهت صلاحية الطلب (180 دقيقة). اعمل طلب جديد بنفس الشريحة.';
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
              ? 'التحويل وصل ومحتاج إيصال. ارفع صورة الإيصال من صفحة المنصة ثم اضغط تحقق من الدفع.'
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
        _status = 'لسه مفيش تأكيد. لو حوّلت، جرّب «تحقق من الدفع» تاني بعد شوية.';
      });
    }
  }

  /// رفع صورة الإيصال لنفس الطلب: createPaymentReceiptUploadUrl ثم PUT ثم attachPaymentReceipt.
  /// الرفع مش بيفعّل حاجة — التفعيل بعد مطابقة التحويل على السيرفر.
  Future<void> _uploadReceipt() async {
    if (_uploading || _activated || _expired) return;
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
    final r = await PaymentReceiptService.instance.upload(widget.order.paymentId, picked);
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
    final o = widget.order;
    return AlertDialog(
      title: const Text('الدفع بالتحويل'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (o.amount != null)
            Text('المبلغ: ${_money(o.amount!)} ج.م', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          if (o.orderNumber.isNotEmpty) ...[
            const SizedBox(height: 6),
            Row(children: [
              Expanded(child: Text('رقم الطلب: ${o.orderNumber}', textDirection: TextDirection.ltr)),
              IconButton(
                tooltip: 'نسخ رقم الطلب',
                icon: const Icon(Icons.copy, size: 18),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: o.orderNumber));
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم نسخ رقم الطلب')));
                },
              ),
            ]),
          ],
          if (o.paymentMethodName.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text('طريقة الدفع: ${o.paymentMethodName}', style: const TextStyle(fontWeight: FontWeight.w700)),
          ],
          const SizedBox(height: 10),
          if (o.accounts.isEmpty)
            const Text('مفيش حساب تحويل في الرد. كلّم الدعم.', style: TextStyle(color: Color(0xFFDC2626)))
          else ...[
            const Text('حوّل المبلغ على الحساب ده:', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            for (final a in o.accounts)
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
          const Text('بعد التحويل اضغط «تحقق من الدفع». التفعيل بيتم على السيرفر بعد مطابقة التحويل.',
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
        ]),
      ),
      actions: [
        TextButton(
          onPressed: _checking ? null : () => Navigator.pop(context, _activated ? 'activated' : null),
          child: Text(_activated ? 'تمام' : 'إغلاق'),
        ),
        if (_expired)
          FilledButton(onPressed: () => Navigator.pop(context, 'expired'), child: const Text('إنشاء طلب جديد'))
        else if (!_activated) ...[
          OutlinedButton(
            onPressed: (_checking || _uploading) ? null : _uploadReceipt,
            child: Text(_uploads == 0 ? 'ارفع صورة الإيصال' : 'إيصال تاني (${_uploads}/3)'),
          ),
          FilledButton(onPressed: _checking ? null : _check, child: Text(_rejected ? 'تحقق تاني' : 'تحقق من الدفع')),
        ],
      ],
    );
  }
}
