import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/api_functions.dart';
import '../services/course_groups_service.dart';
import '../services/group_plan_service.dart';
import '../services/payment_receipt_service.dart';
import '../theme/app_theme.dart';
import '../widgets/group_plan_usage.dart';
import '../widgets/identity_gate.dart';

/// صفحة اشتراك المجموعة للمالك: الحالة الحالية، شريطا الاستخدام، جدول الشرائح،
/// ودفع الشريحة بالتحويل (حساب + رقم طلب + إيصال) أو من المحفظة.
///
/// كل الأسعار والسعات من `getGroupPricing`، والحالة من `getGroupSubscription`،
/// والمبلغ المخصوم من رد السيرفر. التطبيق لا يحسب أي رقم ولا يفعّل أي شيء.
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

  Future<void> _openTier(Map<String, dynamic> t) async {
    final paid = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (c) => _PayDialog(groupId: widget.groupId, tier: t, action: _actionLabel(t), currentPlanId: _currentPlanId),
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
              const Text('الدفع بالتحويل على حساب المنصة أو من رصيد محفظتك، والمبلغ النهائي بيحدده السيرفر.',
                  style: TextStyle(fontSize: 11.5, color: AppColors.muted, height: 1.6)),
            ],
          ],
        ),
      ),
    );
  }

  Widget _tierCard(Map<String, dynamic> t) {
    final id = (t['id'] ?? '').toString();
    final isCurrent = id.isNotEmpty && id == _currentPlanId;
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
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: FilledButton(
              onPressed: () => _openTier(t),
              child: Text(_actionLabel(t)),
            ),
          ),
        ]),
      ),
    );
  }
}

/// حوار الدفع لشريحة واحدة: اختيار الطريقة، ثم تحويل (حساب + إيصال + متابعة)
/// أو خصم من المحفظة. كل الأخطاء بتظهر جوه الحوار نفسه.
class _PayDialog extends StatefulWidget {
  final String groupId;
  final Map<String, dynamic> tier;
  final String action;
  final String currentPlanId;
  const _PayDialog({required this.groupId, required this.tier, required this.action, required this.currentPlanId});

  @override
  State<_PayDialog> createState() => _PayDialogState();
}

enum _Step { choose, walletBusy, transfer }

class _PayDialogState extends State<_PayDialog> {
  _Step _step = _Step.choose;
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
  bool get _isCurrent => _planId.isNotEmpty && _planId == widget.currentPlanId;
  bool get _hasCurrent => widget.currentPlanId.isNotEmpty;
  static String _money(num v) => v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  String get _label => '${widget.tier['students'] ?? ''} طالب / ${widget.tier['gb'] ?? ''} جيجا';

  Future<void> _payWallet() async {
    setState(() {
      _step = _Step.walletBusy;
      _error = null;
    });
    try {
      final r = (_isCurrent || !_hasCurrent)
          ? await GroupPlanService.instance.subscribe(groupId: widget.groupId, planId: _planId)
          : await GroupPlanService.instance.upgrade(groupId: widget.groupId, planId: _planId);
      if (!mounted) return;
      final price = r.price == null ? '' : ' بمبلغ ${_money(r.price!)} ج.م';
      final end = r.periodEnd.trim();
      setState(() => _status = 'تم الخصم من المحفظة$price${end.isEmpty ? '' : '، والفترة الجديدة تنتهي $end'}');
      await Future<void>.delayed(const Duration(milliseconds: 600));
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      if (await showIdentityRequiredIfNeeded(context, e)) return;
      setState(() {
        _step = _Step.choose;
        _error = e is FirebaseFunctionsException
            ? ((e.message ?? '').trim().isEmpty ? 'تعذر الخصم من المحفظة (الرمز: ${e.code})' : e.message!.trim())
            : '$e';
      });
    }
  }

  Future<void> _createOrder() async {
    setState(() {
      _error = null;
      _status = 'بننشئ طلب الدفع...';
    });
    try {
      final order = await GroupPlanService.instance.createOrder(groupId: widget.groupId, planId: _planId);
      if (!mounted) return;
      if (order.paymentId.isEmpty) {
        setState(() => _error = 'السيرفر أنشأ الطلب من غير رقم دفع. كلّم الدعم.');
        return;
      }
      setState(() {
        _order = order;
        _step = _Step.transfer;
        _status = null;
      });
    } catch (e) {
      if (!mounted) return;
      if (await showIdentityRequiredIfNeeded(context, e)) return;
      setState(() {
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
      title: Text('${widget.action} — $_label'),
      content: SingleChildScrollView(child: _body()),
      actions: _actions(),
    );
  }

  Widget _body() {
    final order = _order;
    if (_step == _Step.choose) {
      return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
          _isCurrent || !_hasCurrent
              ? 'الشريحة: $_label — ${_money((widget.tier['price'] is num) ? (widget.tier['price'] as num) : 0)} جنيه / شهر. المبلغ النهائي بيحدده السيرفر.'
              : 'الشريحة الجديدة: $_label. سيتم إيقاف العمل بالشريحة الحالية مع إلغاء الأيام المتبقية منها، ويبدأ الشهر الجديد من اليوم.',
          style: const TextStyle(height: 1.7),
        ),
        const SizedBox(height: 10),
        if (_error != null)
          Text(_error!, style: const TextStyle(color: Color(0xFFDC2626), height: 1.6, fontWeight: FontWeight.w700)),
      ]);
    }
    if (_step == _Step.walletBusy) {
      return Column(mainAxisSize: MainAxisSize.min, children: [
        const Padding(padding: EdgeInsets.symmetric(vertical: 16), child: CircularProgressIndicator()),
        Text(_status ?? 'بنخصم من المحفظة...', style: const TextStyle(height: 1.6)),
      ]);
    }
    // transfer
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
    if (_step == _Step.choose) {
      return [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
        OutlinedButton(onPressed: _payWallet, child: const Text('الدفع من المحفظة')),
        FilledButton(onPressed: _createOrder, child: const Text('الدفع بالتحويل')),
      ];
    }
    if (_step == _Step.walletBusy) {
      return const [SizedBox.shrink()];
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
              _step = _Step.choose;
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
