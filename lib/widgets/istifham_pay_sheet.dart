import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../services/api_functions.dart';
import '../services/payment_receipt_service.dart';
import '../theme/app_theme.dart';
import 'identity_gate.dart';
import 'payment_method_picker.dart';

/// ورقة دفع الاستفهام: رصيد المحفظة أو بوابة الدفع بنفس قائمة طرق الدفع
/// المستخدمة في الكورسات واشتراك المجموعات (paymentMethods النشطة مرتبة بـsortOrder).
///
/// المسار القديم (المحفظة) زي ما هو: `payIstifham({requestId, offerId})`،
/// ومسار البوابة بيبعت `paymentMethod` و`phone` مع `source: 'app'`.
/// التطبيق مبيحسبش أي مبلغ ولا بيفعّل أي حاجة: السيرفر هو المرجع.
Future<bool> showIstifhamPaySheet(
  BuildContext context, {
  required String requestId,
  required String offerId,
  required Map<String, dynamic> offer,
}) async {
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.white,
    builder: (_) => _IstifhamPaySheet(requestId: requestId, offerId: offerId, offer: offer),
  );
  return ok == true;
}

class _IstifhamPaySheet extends StatefulWidget {
  final String requestId;
  final String offerId;
  final Map<String, dynamic> offer;
  const _IstifhamPaySheet({required this.requestId, required this.offerId, required this.offer});

  @override
  State<_IstifhamPaySheet> createState() => _IstifhamPaySheetState();
}

class _IstifhamPaySheetState extends State<_IstifhamPaySheet> {
  final _phone = TextEditingController();
  List<Map<String, dynamic>> _methods = const <Map<String, dynamic>>[];
  String _method = 'balance';
  double _balance = 0;
  bool _loading = true;
  bool _busy = false;
  String? _msg;
  String? _info;
  PickedReceipt? _receipt;
  List<Map<String, String>> _accounts = const <Map<String, String>>[];

  num get _price => (widget.offer['amount'] is num) ? (widget.offer['amount'] as num) : 0;
  bool get _isBalance => _method == 'balance';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _phone.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final ms = await FirebaseFirestore.instance.collection('paymentMethods').where('active', isEqualTo: true).get();
      _methods = ms.docs.map((d) => <String, dynamic>{'id': d.id, ...d.data()}).toList();
    } catch (_) {}
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid != null) {
      try {
        final w = await FirebaseFirestore.instance.collection('wallets').doc(uid).get();
        final b = w.data()?['balance'];
        if (b is num) _balance = b.toDouble();
      } catch (_) {}
    }
    if (mounted) setState(() => _loading = false);
  }

  List<Map<String, String>> _accountsOf(Map<String, dynamic> d) {
    final list = d['accounts'];
    final out = <Map<String, String>>[];
    if (list is List) {
      for (final a in list) {
        if (a is Map && (a['number'] ?? '').toString().isNotEmpty) {
          out.add({'label': (a['label'] ?? '').toString(), 'number': a['number'].toString()});
        }
      }
    }
    return out;
  }

  Future<Map<String, dynamic>> _pay({required bool approvedSession}) async {
    final res = await FirebaseFunctions.instanceFor(region: 'us-central1').httpsCallable('payIstifham').call<Map<String, dynamic>>({
      'requestId': widget.requestId,
      'offerId': widget.offerId,
      if (!_isBalance) 'paymentMethod': _method,
      if (!_isBalance) 'phone': _phone.text.trim(),
      if (!_isBalance) 'source': 'app',
      if (approvedSession) 'approvedSession': true,
    });
    return Map<String, dynamic>.from(res.data);
  }

  /// يكرر النداء لو السيرفر طلب موافقة صريحة على اختلاف نوع الجلسة أو مدتها.
  Future<Map<String, dynamic>?> _payWithApproval() async {
    try {
      return await _pay(approvedSession: false);
    } on FirebaseFunctionsException catch (e) {
      final d = e.details is Map ? Map<String, dynamic>.from(e.details as Map) : const <String, dynamic>{};
      if ((d['code'] ?? '').toString() != 'asker_approval_required') rethrow;
      if (!mounted) return null;
      final agree = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('تأكيد اختلاف نوع الجلسة أو مدتها'),
          content: const Text('نوع الجلسة أو مدتها في هذا العرض يختلف عن طلبك. راجعهما ووافق عليهما قبل الدفع.', style: TextStyle(height: 1.7)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('أوافق وأكمل الدفع')),
          ],
        ),
      );
      if (agree != true) return null;
      return await _pay(approvedSession: true);
    }
  }

  Future<void> _confirm() async {
    if (!_isBalance) {
      if (_method.isEmpty) {
        setState(() => _msg = 'اختر طريقة الدفع');
        return;
      }
      if (_phone.text.replaceAll(RegExp(r'[^0-9]'), '').length < 8) {
        setState(() => _msg = 'اكتب رقم الحساب/الهاتف الذي سيتم التحويل منه');
        return;
      }
      if (_receipt == null) {
        setState(() => _msg = 'لازم ترفع صورة إيصال الدفع قبل إتمام الطلب');
        return;
      }
    }
    setState(() {
      _busy = true;
      _msg = null;
      _info = null;
    });
    try {
      final data = await _payWithApproval();
      if (!mounted) return;
      if (data == null) {
        setState(() => _busy = false);
        return;
      }
      final pid = (data['paymentId'] ?? data['id'] ?? data['orderId'] ?? '').toString();
      final accounts = _accountsOf(data);
      final charged = data['totalCharged'];
      if (_isBalance) {
        setState(() {
          _busy = false;
          _info = charged is num ? 'تم الدفع وتأكيد الجلسة. المبلغ المخصوم: $charged ج.م (شامل رسوم المنصة)' : 'تم الدفع وتأكيد الجلسة.';
        });
        return;
      }
      setState(() {
        _accounts = accounts;
        _info = 'تم إنشاء طلب الدفع${pid.isEmpty ? '' : ' رقمه $pid'}.';
      });
      if (pid.isNotEmpty) {
        final r = await PaymentReceiptService.instance.upload(pid, _receipt!);
        if (!mounted) return;
        setState(() {
          _info = r.uploaded
              ? 'الإيصال وصل، بنتحقق من التحويل. التفعيل بيتم على السيرفر بعد المطابقة.'
              : (r.error ?? r.display);
          _busy = false;
        });
        return;
      }
      setState(() => _busy = false);
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      if (await showIdentityRequiredIfNeeded(context, e)) return;
      if (!mounted) return;
      setState(() => _msg = (e.message ?? '').trim().isEmpty ? 'تعذر الدفع (الرمز: ${e.code})' : e.message!.trim());
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _msg = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: SafeArea(
        child: _loading
            ? const SizedBox(height: 180, child: Center(child: CircularProgressIndicator()))
            : SingleChildScrollView(
                padding: const EdgeInsets.all(18),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  const Text('دفع الاستفهام', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 4),
                  Text('سعر الاستفهام: ${_price == _price.roundToDouble() ? _price.toInt() : _price} ج.م + رسوم المنصة',
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 4),
                  const Text('المبلغ النهائي بيحسبه السيرفر ويشمل رسوم المنصة.', style: TextStyle(fontSize: 12, color: AppColors.muted)),
                  const SizedBox(height: 12),
                  RadioListTile<String>(
                    contentPadding: EdgeInsets.zero,
                    value: 'balance',
                    groupValue: _method,
                    onChanged: _busy ? null : (v) => setState(() { _method = v!; _msg = null; }),
                    title: const Text('رصيد المحفظة'),
                    subtitle: Text('رصيدك: ${_balance.toStringAsFixed(2)} جنيه'),
                  ),
                  const SizedBox(height: 4),
                  const Text('أو ادفع عبر بوابة الدفع', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                  const SizedBox(height: 8),
                  if (_methods.isEmpty)
                    const Text('لا توجد وسائل دفع مفعّلة حاليًا.', style: TextStyle(fontSize: 13, height: 1.6))
                  else
                    AbsorbPointer(
                      absorbing: _busy,
                      child: PaymentMethodPicker(
                        methods: _methods,
                        value: _isBalance ? '' : _method,
                        onChanged: (id) => setState(() { _method = id; _msg = null; }),
                      ),
                    ),
                  if (!_isBalance) ...[
                    TextField(
                      controller: _phone,
                      keyboardType: TextInputType.phone,
                      textDirection: TextDirection.ltr,
                      decoration: const InputDecoration(
                        labelText: 'رقم الحساب/الهاتف الذي سيتم التحويل منه *',
                        hintText: '01xxxxxxxxx',
                      ),
                    ),
                    const SizedBox(height: 10),
                    ReceiptPickerField(value: _receipt, onChanged: (v) => setState(() => _receipt = v)),
                  ],
                  if (_accounts.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    const Text('حوّل المبلغ على:', style: TextStyle(fontWeight: FontWeight.w700)),
                    for (final a in _accounts)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(a['number']!, textDirection: TextDirection.ltr, style: const TextStyle(fontWeight: FontWeight.w800)),
                        subtitle: a['label']!.isEmpty ? null : Text(a['label']!),
                      ),
                  ],
                  if (_msg != null)
                    Padding(padding: const EdgeInsets.only(top: 10), child: Text(_msg!, style: const TextStyle(color: Color(0xFFDC2626), height: 1.6))),
                  if (_info != null)
                    Padding(padding: const EdgeInsets.only(top: 10), child: Text(_info!, style: const TextStyle(color: Color(0xFF0F766E), fontWeight: FontWeight.w700, height: 1.6))),
                  const SizedBox(height: 14),
                  Row(children: [
                    TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: const Text('إلغاء')),
                    const Spacer(),
                    FilledButton(
                      onPressed: _busy ? null : _confirm,
                      child: _busy
                          ? const SizedBox(height: 16, width: 16, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Text('تأكيد الدفع'),
                    ),
                  ]),
                ]),
              ),
      ),
    );
  }
}
