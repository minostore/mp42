import 'package:flutter/material.dart';

import '../services/api_functions.dart';
import '../services/course_extras_service.dart';
import '../theme/app_theme.dart';
import 'identity_gate.dart';

/// تغيير شريحة اشتراك المجموعة (ترقية أو تخفيض) بنفس منطق الويب:
/// تحذير بإلغاء الأيام المتبقية → تأكيد السعر الكامل → الدفع من المحفظة عبر upgradeGroupPlan.
/// السعر والخصم من السيرفر؛ التطبيق لا يحسب فلوس.
Future<bool> showGroupPlanChangeSheet(BuildContext context, {required String groupId, String currentPlanId = '', String renewPlanId = ''}) async {
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _PlanChangeSheet(groupId: groupId, currentPlanId: currentPlanId, renewPlanId: renewPlanId),
  );
  return ok == true;
}

class _PlanChangeSheet extends StatefulWidget {
  final String groupId;
  final String currentPlanId;
  final String renewPlanId;
  const _PlanChangeSheet({required this.groupId, required this.currentPlanId, this.renewPlanId = ''});
  @override
  State<_PlanChangeSheet> createState() => _PlanChangeSheetState();
}

class _PlanChangeSheetState extends State<_PlanChangeSheet> {
  bool _loading = true;
  bool _busy = false;
  String? _msg;
  List<Map> _tiers = const [];
  int _discountPct = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final pricing = await CourseExtrasService.instance.getGroupPricing();
      final p = pricing?['pricing'];
      final tiers = (p is Map && p['tiers'] is List) ? p['tiers'] as List : const [];
      final disc = (pricing != null && pricing['nextGroupDiscountPct'] is num) ? (pricing['nextGroupDiscountPct'] as num).toInt() : 0;
      if (mounted) setState(() { _tiers = tiers.whereType<Map>().toList(); _discountPct = disc; });
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  static String _money(num v) => v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  Map? _tierById(String id) {
    if (id.isEmpty) return null;
    for (final t in _tiers) {
      if ((t['id'] ?? '').toString() == id) return t;
    }
    return null;
  }

  String _tierLabel(Map t) => '${t['students'] ?? ''} طالب / ${t['gb'] ?? ''} جيجا';

  /// خطوة 1: تحذير إلغاء الأيام المتبقية.
  Future<bool> _stepOne() async {
    final r = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('تأكيد تغيير الشريحة'),
        content: const Text('يرجى العلم بأنه سيتم إيقاف العمل بالشريحة الحالية مع إلغاء الأيام المتبقية منها، وسيتم احتساب الشهر الجديد بداية من اليوم. هل أنت متأكد من الاستمرار؟'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('الاستمرار')),
        ],
      ),
    );
    return r == true;
  }

  /// خطوة 2: الشريحة الجديدة والسعر الكامل والدفع.
  Future<bool> _stepTwo(Map t, double price) async {
    final label = _money(price);
    final r = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('الشريحة الجديدة'),
        content: Text(
          'الشريحة: ${t['students'] ?? ''} طالب / ${t['gb'] ?? ''} جيجا — السعر الكامل لشهر جديد: $label ج.م — '
          'الأيام المتبقية من الشريحة الحالية تُلغى ولا تُسترد قيمتها، ويبدأ الشهر الجديد من اليوم. '
          'يُخصم المبلغ من رصيد محفظتك الآن.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text('ادفع $label ج.م')),
        ],
      ),
    );
    return r == true;
  }

  Future<void> _pick(Map t) async {
    final planId = (t['id'] ?? '').toString();
    if (planId.isEmpty || _busy) return;
    if (widget.currentPlanId.isNotEmpty && planId == widget.currentPlanId) {
      // نفس الشريحة = تجديد اشتراك، مش تغيير شريحة.
      await _renew(planId);
      return;
    }
    final price = (t['price'] is num) ? (t['price'] as num).toDouble() : 0.0;
    if (!await _stepOne()) return;
    if (!mounted) return;
    if (!await _stepTwo(t, price)) return;
    if (!mounted) return;
    setState(() { _busy = true; _msg = null; });
    try {
      final res = await FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('upgradeGroupPlan')
          .call<Map<String, dynamic>>({'groupId': widget.groupId, 'planId': planId});
      final charged = res.data['charged'];
      final chargedLabel = charged is num ? _money(charged) : _money(price);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تم تغيير الشريحة. المبلغ المخصوم: $chargedLabel ج.م')));
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      if (await showIdentityRequiredIfNeeded(context, e)) return;
      // أخطاء السيرفر (رصيد غير كافٍ / شريحة حالية / اشتراك غير ساري) تظهر بنصها
      setState(() => _msg = (e is FirebaseFunctionsException ? (e.message ?? e.code) : e.toString()));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// تجديد الاشتراك على نفس الشريحة عبر subscribeGroup (نفس دالة الويب):
  /// السعر وفترة الانتهاء من رد السيرفر، والاشتراك الساري بيكمل من periodEnd الحالي.
  Future<void> _renew(String planId) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('تجديد الاشتراك'),
        content: const Text('هيتجدد نفس الشريحة. لو الاشتراك ساري، الشهر الجديد يبدأ بعد نهاية الفترة الحالية؛ ولو منتهي أو في فترة سماح يبدأ من الآن. المبلغ بيحدده السيرفر ويتخصم من محفظتك الآن.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('تجديد')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _busy = true;
      _msg = null;
    });
    try {
      final res = await FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('subscribeGroup')
          .call<Map<String, dynamic>>({'groupId': widget.groupId, 'planId': planId});
      final price = res.data['price'];
      final periodEnd = (res.data['periodEnd'] ?? '').toString().trim();
      final label = price is num ? '${_money(price)} ج.م' : '';
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('تم تجديد الاشتراك${label.isEmpty ? '' : ' بمبلغ $label'}${periodEnd.isEmpty ? '' : '، والفترة الجديدة تنتهي $periodEnd'}'),
      ));
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      if (await showIdentityRequiredIfNeeded(context, e)) return;
      setState(() => _msg = (e is FirebaseFunctionsException ? (e.message ?? e.code) : e.toString()));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: _loading
            ? const SizedBox(height: 160, child: Center(child: CircularProgressIndicator()))
            : SingleChildScrollView(
                padding: const EdgeInsets.all(18),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  const Text('تغيير شريحة الاشتراك', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 4),
                  const Text(
                    'الشهر الجديد يبدأ من اليوم، والأيام المتبقية من الشريحة الحالية تُلغى ولا تُسترد قيمتها.',
                    style: TextStyle(fontSize: 12.5, color: AppColors.muted),
                  ),
                  if (_tierById(widget.currentPlanId) != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text('شريحتك الحالية: ${_tierLabel(_tierById(widget.currentPlanId)!)}',
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                    ),
                  if (_tierById(widget.renewPlanId) != null && widget.renewPlanId != widget.currentPlanId)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text('التجديد التلقائي حالياً على: ${_tierLabel(_tierById(widget.renewPlanId)!)}',
                          style: const TextStyle(fontSize: 12.5, color: AppColors.muted)),
                    ),
                  if (_discountPct > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text('خصم تعدد المجموعات الحالي: $_discountPct% (بيطبقه السيرفر على المبلغ المخصوم)',
                          style: const TextStyle(fontSize: 12.5, color: AppColors.muted)),
                    ),
                  const SizedBox(height: 10),
                  if (_tiers.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Text('تعذر تحميل الشرائح. تأكد من الاتصال وحاول مرة أخرى.', style: TextStyle(color: AppColors.muted)),
                    ),
                  for (final t in _tiers)
                    Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        title: Text(
                          '${_money((t['price'] is num) ? (t['price'] as num) : 0)} جنيه / شهر',
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        subtitle: Text('${t['students'] ?? ''} طالب • ${t['gb'] ?? ''} جيجا تخزين'),
                        trailing: (t['id'] ?? '').toString() == widget.currentPlanId
                            ? const Chip(label: Text('الحالية', style: TextStyle(fontSize: 11)))
                            : (t['id'] ?? '').toString() == widget.renewPlanId && widget.renewPlanId != widget.currentPlanId
                                ? const Chip(label: Text('التجديد التلقائي', style: TextStyle(fontSize: 11)))
                                : const Icon(Icons.chevron_left),
                        onTap: _busy ? null : () => _pick(t),
                      ),
                    ),
                  if (_msg != null)
                    Padding(padding: const EdgeInsets.only(top: 8), child: Text(_msg!, style: const TextStyle(color: Color(0xFFDC2626)))),
                  if (_busy) const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
                ]),
              ),
      ),
    );
  }
}
