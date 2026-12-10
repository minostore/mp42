import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../services/api_functions.dart';
import '../services/course_groups_service.dart';
import '../theme/app_theme.dart';

/// طلبات «عرض الصحاب» الخاصة بالمستخدم الحالي.
///
/// الإلغاء من حساب المشتري الذي دفع فقط، عبر دالة الاسترداد الموجودة
/// `requestCourseRefund` بمفتاح الكورس؛ رسائل السيرفر تظهر كما هي.
class CourseGroupOrdersScreen extends StatefulWidget {
  const CourseGroupOrdersScreen({super.key});

  @override
  State<CourseGroupOrdersScreen> createState() => _CourseGroupOrdersScreenState();
}

class _CourseGroupOrdersScreenState extends State<CourseGroupOrdersScreen> {
  List<CourseGroupOrder> _orders = const [];
  bool _loading = true;
  String? _error;
  String? _busyOrderId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await CourseGroupsService.instance.myOrders();
      if (!mounted) return;
      setState(() {
        _orders = list;
        _loading = false;
      });
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.message ?? 'تعذر تحميل الطلبات';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'تعذر تحميل الطلبات';
      });
    }
  }

  String _money(double v) => '${v.toStringAsFixed(v % 1 == 0 ? 0 : 2)} ج.م';

  String _statusLabel(CourseGroupOrder o) {
    switch (o.status) {
      case 'pending_payment':
        return 'بانتظار الدفع';
      case 'completed':
        return 'مكتمل';
      case 'refunding':
        return 'قيد الاسترداد';
      case 'refunded':
        return 'تم الاسترداد';
      default:
        return o.status.isEmpty ? 'غير محدد' : o.status;
    }
  }

  String _activationLabel(CourseGroupOrder o) {
    switch (o.activationStatus) {
      case 'active':
        return 'تم تفعيل الكورس';
      case 'pending':
        return 'بانتظار التفعيل';
      case 'failed':
        return 'قيد المراجعة';
      default:
        return '';
    }
  }

  Future<void> _requestCancel(CourseGroupOrder o) async {
    final c = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('طلب إلغاء الطلب واسترداد المبلغ'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('سيُغلق الطلب بالكامل ويُسترد المبلغ مرة واحدة إلى المشتري.', style: TextStyle(fontSize: 13, color: AppColors.muted)),
          const SizedBox(height: 8),
          TextField(controller: c, maxLines: 3, decoration: const InputDecoration(labelText: 'السبب (اختياري)')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('رجوع')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('إرسال الطلب')),
        ],
      ),
    );
    final reason = c.text.trim();
    c.dispose();
    if (ok != true) return;
    setState(() => _busyOrderId = o.orderId);
    try {
      await CourseGroupsService.instance.requestRefund(courseId: o.courseId, reason: reason);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم إرسال طلب الاسترداد')));
      await _load();
    } on FirebaseFunctionsException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message ?? 'تعذر إرسال الطلب')));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تعذر إرسال الطلب')));
      }
    } finally {
      if (mounted) setState(() => _busyOrderId = null);
    }
  }

  Widget _actions(CourseGroupOrder o, String? uid) {
    final isBuyer = uid != null && o.buyerUid.isNotEmpty && o.buyerUid == uid;
    final closed = o.status == 'refunding' || o.status == 'refunded';
    if (closed) return const SizedBox.shrink();
    if (!isBuyer) {
      return const Text('طلب الإلغاء متاح من حساب المشتري الذي دفع فقط', style: TextStyle(fontSize: 12, color: AppColors.muted));
    }
    final busy = _busyOrderId == o.orderId;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: OutlinedButton.icon(
        onPressed: busy ? null : () => _requestCancel(o),
        icon: const Icon(Icons.undo, size: 18),
        label: Text(busy ? 'جارٍ الإرسال...' : 'طلب إلغاء الطلب واسترداد المبلغ'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    return Scaffold(
      appBar: AppBar(title: const Text('طلبات عرض الصحاب')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(_error!, style: const TextStyle(color: Color(0xFFDC2626))),
                    const SizedBox(height: 8),
                    OutlinedButton(onPressed: _load, child: const Text('إعادة المحاولة')),
                  ]),
                )
              : _orders.isEmpty
                  ? const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('لا توجد طلبات بعد', style: TextStyle(color: AppColors.muted))))
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.builder(
                        padding: const EdgeInsets.all(12),
                        itemCount: _orders.length,
                        itemBuilder: (context, i) {
                          final o = _orders[i];
                          return Card(
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text(o.courseTitle.isEmpty ? 'كورس' : o.courseTitle, style: const TextStyle(fontWeight: FontWeight.w900)),
                                const SizedBox(height: 6),
                                if (o.orderNumber.isNotEmpty) Text('رقم الطلب: ${o.orderNumber}', textDirection: TextDirection.ltr),
                                if (o.code.isNotEmpty) Text('الكود: ${o.code}', textDirection: TextDirection.ltr),
                                const SizedBox(height: 4),
                                Text('عدد الأفراد: ${o.memberCount} — المدفوع: ${_money(o.totalPrice)}'),
                                Text('التوفير: ${_money(o.savings)}'),
                                const SizedBox(height: 6),
                                Text('حالة الطلب: ${_statusLabel(o)}', style: const TextStyle(fontWeight: FontWeight.w700)),
                                if (_activationLabel(o).isNotEmpty) Text('حالة التفعيل: ${_activationLabel(o)}', style: const TextStyle(fontWeight: FontWeight.w700)),
                                if (o.members.isNotEmpty) ...[
                                  const SizedBox(height: 6),
                                  for (final m in o.members)
                                    Text('• ${m.name.isEmpty ? m.publicId : m.name}${m.isBuyer ? ' — المشتري' : ''}'),
                                ],
                                const SizedBox(height: 8),
                                _actions(o, uid),
                              ]),
                            ),
                          );
                        },
                      ),
                    ),
    );
  }
}
