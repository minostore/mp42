import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/api_functions.dart';
import '../services/payment_receipt_service.dart';
import '../theme/app_theme.dart';
import 'identity_gate.dart';
import 'payment_method_picker.dart';

/// ورقة دفع الاستفهام: رصيد المحفظة أو بوابة الدفع بنفس قائمة طرق الدفع
/// المستخدمة في الكورسات واشتراك المجموعات (paymentMethods النشطة مرتبة بـsortOrder).
///
/// المحفظة: `payIstifham({requestId, offerId})` وبيرجع amount/studentFee/
/// totalCharged/platformFee ومفيش paymentId.
/// البوابة: `payIstifham({requestId, offerId, paymentMethod, phone, source:'app'})`
/// وبترجع paymentId وorderNumber وamount وaccounts وneedsReceipt، وبعدها
/// الإيصال بيتربط على نفس الـpaymentId ويتم متابعة `checkPaymentStatus`.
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

  // حالة طلب البوابة بعد إنشائه.
  String _paymentId = '';
  String _orderNumber = '';
  String _methodName = '';
  num? _orderAmount;
  List<Map<String, String>> _accounts = const <Map<String, String>>[];
  bool _checking = false;
  int _uploads = 0;
  String? _status;
  bool _activated = false;
  bool _rejected = false;
  bool _expired = false;

  num get _price => (widget.offer['amount'] is num) ? (widget.offer['amount'] as num) : 0;
  bool get _isBalance => _method == 'balance';
  bool get _hasOrder => _paymentId.isNotEmpty;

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

  static String _money(num v) => v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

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
      final pid = (data['paymentId'] ?? '').toString();
      final pending = data['pending'] == true;
      // التفريع على pending/paymentId مش على status.
      if (_isBalance || (!pending && pid.isEmpty)) {
        final charged = data['totalCharged'];
        setState(() {
          _busy = false;
          _info = charged is num
              ? 'تم الدفع وتأكيد الجلسة. المبلغ المخصوم: ${_money(charged)} ج.م (شامل رسوم المنصة).'
              : 'تم الدفع وتأكيد الجلسة.';
        });
        return;
      }
      final amount = data['amount'];
      setState(() {
        _busy = false;
        _paymentId = pid;
        _orderNumber = (data['orderNumber'] ?? '').toString();
        _methodName = (data['paymentMethodName'] ?? '').toString();
        _orderAmount = amount is num ? amount : num.tryParse('${amount ?? ''}');
        _accounts = _accountsOf(data);
        _uploads = 0;
        _status = data['needsReceipt'] == true ? 'حوّل المبلغ ثم ارفع صورة الإيصال.' : 'حوّل المبلغ على الحساب.';
        _activated = false;
        _rejected = false;
        _expired = false;
      });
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

  Future<void> _uploadReceipt() async {
    if (!_hasOrder || _busy || _activated || _expired) return;
    if (_uploads >= 3) {
      setState(() => _status = 'الحد الأقصى 3 إيصالات للطلب الواحد.');
      return;
    }
    PickedReceipt? picked = _receipt;
    if (picked == null) {
      try {
        picked = await PaymentReceiptService.instance.pick();
      } catch (e) {
        setState(() => _status = '$e');
        return;
      }
      if (picked == null) return;
      setState(() => _receipt = picked);
    }
    final ct = picked.contentType.toLowerCase();
    if (ct != 'image/jpeg' && ct != 'image/png' && ct != 'image/webp') {
      setState(() => _status = 'الإيصال لازم يكون صورة JPG أو PNG أو WEBP.');
      return;
    }
    setState(() {
      _busy = true;
      _status = 'بنرفع الإيصال...';
    });
    final r = await PaymentReceiptService.instance.upload(_paymentId, picked);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (r.uploaded) {
        _uploads++;
        _status = 'الإيصال وصل، بنتحقق من التحويل.';
      } else {
        _status = r.error ?? r.display;
      }
    });
    if (r.uploaded) await _check();
  }

  Future<void> _check() async {
    if (!_hasOrder || _checking || _activated || _expired) return;
    setState(() {
      _checking = true;
      _status = 'بنتحقق من التحويل...';
    });
    for (var i = 0; i < 12; i++) {
      try {
        final res = await FirebaseFunctions.instanceFor(region: 'us-central1')
            .httpsCallable('checkPaymentStatus')
            .call<Map<String, dynamic>>({'paymentId': _paymentId});
        final d = Map<String, dynamic>.from(res.data);
        final status = (d['status'] ?? '').toString().toLowerCase();
        if (!mounted) return;
        if (status == 'active' || status == 'paid' || status == 'completed' || status == 'confirmed' || status == 'success') {
          setState(() {
            _activated = true;
            _checking = false;
            _status = 'تم تأكيد الدفع وتفعيل الاستفهام.';
          });
          return;
        }
        if (status.contains('expired')) {
          setState(() {
            _expired = true;
            _checking = false;
            _status = 'انتهت صلاحية الطلب. اعمل طلب دفع جديد.';
          });
          return;
        }
        if (status == 'rejected' || (d['rejectReason'] ?? '').toString().trim().isNotEmpty) {
          final why = [d['rejectReason'], d['rejectNote']].where((e) => (e ?? '').toString().trim().isNotEmpty).join(' — ');
          setState(() {
            _rejected = true;
            _checking = false;
            _status = why.isEmpty ? 'الدفع مرفوض. راجع بيانات التحويل.' : 'الدفع مرفوض: $why';
          });
          return;
        }
        setState(() {
          _status = d['needsReceipt'] == true ? 'محتاج إيصال. ارفع صورة الإيصال.' : 'لسه مفيش تأكيد من السيرفر... (${i + 1}/12)';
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
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: _hasOrder ? _orderBody() : _pickBody()),
              ),
      ),
    );
  }

  List<Widget> _pickBody() {
    return [
      const Text('دفع الاستفهام', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
      const SizedBox(height: 4),
      Text('سعر الاستفهام: ${_money(_price)} ج.م + رسوم المنصة', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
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
        const SizedBox(height: 8),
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
            if (_msg != null) setState(() => _msg = null);
          },
        ),
      ],
      if (_msg != null)
        Padding(padding: const EdgeInsets.only(top: 10), child: Text(_msg!, style: const TextStyle(color: Color(0xFFDC2626), height: 1.6))),
      if (_info != null)
        Padding(padding: const EdgeInsets.only(top: 10), child: Text(_info!, style: const TextStyle(color: Color(0xFF0F766E), fontWeight: FontWeight.w700, height: 1.6))),
      const SizedBox(height: 14),
      Row(children: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context, _info != null), child: Text(_info != null ? 'تم' : 'إلغاء')),
        const Spacer(),
        FilledButton(
          onPressed: _busy ? null : _confirm,
          child: _busy
              ? const SizedBox(height: 16, width: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('تأكيد الدفع'),
        ),
      ]),
    ];
  }

  List<Widget> _orderBody() {
    return [
      const Text('تم إنشاء طلب الدفع', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
      const SizedBox(height: 6),
      if (_orderAmount != null) Text('المبلغ: ${_money(_orderAmount!)} ج.م', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
      if (_orderNumber.isNotEmpty)
        Row(children: [
          Expanded(child: Text('رقم الطلب: $_orderNumber', textDirection: TextDirection.ltr)),
          IconButton(
            tooltip: 'نسخ رقم الطلب',
            icon: const Icon(Icons.copy, size: 18),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: _orderNumber));
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم نسخ رقم الطلب')));
            },
          ),
        ]),
      if (_methodName.isNotEmpty) Text('طريقة الدفع: $_methodName', style: const TextStyle(fontWeight: FontWeight.w700)),
      const SizedBox(height: 8),
      if (_accounts.isEmpty)
        const Text('مفيش حساب تحويل في الرد. كلّم الدعم.', style: TextStyle(color: Color(0xFFDC2626)))
      else ...[
        const Text('حوّل المبلغ على الحساب ده:', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        for (final a in _accounts)
          Container(
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(color: AppColors.paperDim, borderRadius: BorderRadius.circular(10)),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (a['label']!.isNotEmpty) Text(a['label']!, style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                  Text(a['number']!, textDirection: TextDirection.ltr, style: const TextStyle(fontWeight: FontWeight.w800)),
                ]),
              ),
              IconButton(
                tooltip: 'نسخ',
                icon: const Icon(Icons.copy, size: 18),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: a['number']!));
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
      if (_checking || _busy) const Padding(padding: EdgeInsets.only(top: 10), child: LinearProgressIndicator(minHeight: 3)),
      const SizedBox(height: 14),
      if (_activated)
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('تمام')),
        )
      else if (_expired)
        Row(children: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إغلاق')),
          const Spacer(),
          FilledButton(
            onPressed: () => setState(() {
              _paymentId = '';
              _orderNumber = '';
              _accounts = const <Map<String, String>>[];
              _status = null;
              _expired = false;
              _rejected = false;
              _uploads = 0;
            }),
            child: const Text('طلب جديد'),
          ),
        ])
      else
        Wrap(spacing: 8, alignment: WrapAlignment.end, children: [
          TextButton(onPressed: (_checking || _busy) ? null : () => Navigator.pop(context, false), child: const Text('إغلاق')),
          OutlinedButton(
            onPressed: (_checking || _busy) ? null : _uploadReceipt,
            child: Text(_uploads == 0 ? 'ارفع الإيصال' : 'إيصال تاني ($_uploads/3)'),
          ),
          FilledButton(onPressed: _checking ? null : _check, child: Text(_rejected ? 'تحقق تاني' : 'تحقق من الدفع')),
        ]),
    ];
  }
}
