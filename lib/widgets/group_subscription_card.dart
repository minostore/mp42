import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/api_functions.dart';
import '../services/course_groups_service.dart';
import '../services/group_plan_service.dart';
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

class _GroupSubscriptionCardState extends State<GroupSubscriptionCard> with WidgetsBindingObserver {
  bool _loading = true;
  bool _busy = false;
  String? _error;
  String? _msg;
  Map<String, dynamic> _sub = const <String, dynamic>{};
  List<Map<String, dynamic>> _tiers = const <Map<String, dynamic>>[];
  int _discountPct = 0;
  int _seenRevision = 0;

  /// بوابة الدفع: بعد ما المستخدم يرجع للتطبيق بنجدد الحالة لحد ما الاشتراك يتفعّل.
  bool _awaitingGateway = false;
  String _pendingPlanId = '';

  @override
  void initState() {
    super.initState();
    _seenRevision = groupUsageRevision.value;
    groupUsageRevision.addListener(_onRevision);
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    groupUsageRevision.removeListener(_onRevision);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // رجع من صفحة البوابة: نحدّث الكارت ونستمر في المتابعة لحد ما التفعيل يوصل.
    if (state == AppLifecycleState.resumed && _awaitingGateway) {
      _awaitGatewayResult();
    }
  }

  /// متابعة نتيجة الدفع: قراءة الحالة من السيرفر كل 5 ثواني لحد دقيقتين،
  /// والتفعيل بيتحقق على السيرفر (مفيش أي تفعيل محلي).
  Future<void> _awaitGatewayResult() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _msg = null;
    });
    final wanted = _pendingPlanId;
    var activated = false;
    for (var i = 0; i < 24; i++) {
      await Future<void>.delayed(const Duration(seconds: 5));
      if (!mounted) return;
      try {
        final sub = await GroupPlanService.instance.subscription(widget.groupId);
        if (!mounted) return;
        setState(() => _sub = sub);
        final planNow = _isTrial ? '' : (_subMap['planId'] ?? '').toString();
        if (planNow.isNotEmpty && (wanted.isEmpty || planNow == wanted)) {
          activated = true;
          break;
        }
      } catch (_) {
        // نكمل المحاولات؛ ممكن السيرفر لسه بيأكد الدفعة.
      }
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _awaitingGateway = false;
      if (activated) _pendingPlanId = '';
    });
    if (activated) {
      bumpGroupUsage();
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم تفعيل الاشتراك بعد الدفع.')));
    } else {
      setState(() => _msg = 'لسه مفيش تأكيد للدفع من السيرفر. لو الدفع تم، اضغط «تحديث» بعد شوية.');
    }
  }

  /// فتح بوابة المنصة لطلب اشتراك: إنشاء الطلب على السيرفر ثم فتح رابط التحويل.
  Future<void> _payWithGateway(Map<String, dynamic> t) async {
    final planId = (t['id'] ?? '').toString();
    if (planId.isEmpty) return;
    setState(() {
      _busy = true;
      _msg = null;
    });
    try {
      final order = await GroupPlanService.instance.createOrder(groupId: widget.groupId, planId: planId);
      if (!mounted) return;
      if (!order.hasUrl) {
        setState(() {
          _busy = false;
          _msg = order.raw['message'] != null
              ? order.raw['message'].toString()
              : 'السيرفر أنشأ الطلب لكن مفيش رابط دفع في الرد. كلّم الدعم.';
        });
        return;
      }
      _pendingPlanId = planId;
      _awaitingGateway = true;
      setState(() => _busy = false);
      final ok = await launchUrl(Uri.parse(order.redirectUrl), mode: LaunchMode.inAppBrowserView);
      if (!mounted) return;
      if (!ok) {
        setState(() {
          _awaitingGateway = false;
          _msg = 'تعذر فتح صفحة الدفع. جرّب تاني.';
        });
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('كمّل الدفع في الصفحة. لما ترجع للتطبيق هنجدد حالة الاشتراك تلقائيًا.'),
      ));
    } catch (e) {
      if (!mounted) return;
      if (await showIdentityRequiredIfNeeded(context, e)) return;
      setState(() {
        _busy = false;
        _awaitingGateway = false;
        _msg = e is FirebaseFunctionsException
            ? ((e.message ?? '').trim().isEmpty ? 'تعذر إنشاء طلب الدفع (الرمز: ${e.code})' : e.message!.trim())
            : '$e';
      });
    }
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
