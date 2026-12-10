import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/course.dart';
import '../services/api_functions.dart';
import '../services/course_groups_service.dart';
import '../services/payment_receipt_service.dart';
import '../theme/app_theme.dart';

/// شاشة «عرض الصحاب»: تطبيق كود، كتابة الأرقام التعريفية للأعضاء، ثم دفع واحد
/// عن المجموعة كاملة. كل الأسعار والأعضاء والرسائل من السيرفر.
class CourseGroupPurchaseScreen extends StatefulWidget {
  final Course course;
  final String? initialCode;
  const CourseGroupPurchaseScreen({super.key, required this.course, this.initialCode});

  @override
  State<CourseGroupPurchaseScreen> createState() => _CourseGroupPurchaseScreenState();
}

class _CourseGroupPurchaseScreenState extends State<CourseGroupPurchaseScreen> {
  final _code = TextEditingController();
  final _phone = TextEditingController();
  final List<TextEditingController> _members = [];

  CourseGroupPreview? _preview;
  CourseGroupValidation? _validation;
  List<String> _slotErrors = const [];
  String? _codeError;
  String? _buyerPublicId;
  bool _applying = false;
  bool _validating = false;
  bool _validated = false;

  List<Map<String, dynamic>> _methods = [];
  String _method = 'balance';
  double _balance = 0;
  bool _loading = true;
  bool _busy = false;
  String? _msg;
  String? _info;
  PickedReceipt? _receipt;
  String? _paymentId;

  @override
  void initState() {
    super.initState();
    if (widget.initialCode != null && widget.initialCode!.trim().isNotEmpty) {
      _code.text = widget.initialCode!.trim().toUpperCase();
    }
    _load();
  }

  @override
  void dispose() {
    _code.dispose();
    _phone.dispose();
    for (final c in _members) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final db = FirebaseFirestore.instance;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid != null) {
      try {
        final u = await db.collection('users').doc(uid).get();
        final pid = (u.data()?['publicId'] ?? '').toString();
        if (pid.isNotEmpty) _buyerPublicId = pid;
        final w = await db.collection('wallets').doc(uid).get();
        final b = w.data()?['balance'];
        if (b is num) _balance = b.toDouble();
      } catch (_) {}
    }
    try {
      final ms = await db.collection('paymentMethods').where('active', isEqualTo: true).get();
      _methods = ms.docs.map((d) => {'id': d.id, ...d.data()}).toList();
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
    if (widget.initialCode != null && widget.initialCode!.trim().isNotEmpty) {
      await _applyCode();
    }
  }

  List<Map<String, String>> _accounts(Map<String, dynamic> m) {
    final list = m['accounts'];
    final out = <Map<String, String>>[];
    if (list is List) {
      for (final a in list) {
        if (a is Map && (a['number'] ?? '').toString().isNotEmpty) {
          out.add({'label': (a['label'] ?? '').toString(), 'number': a['number'].toString()});
        }
      }
    }
    if (out.isEmpty && (m['accountNumber'] ?? '').toString().isNotEmpty) {
      out.add({'label': (m['name'] ?? '').toString(), 'number': m['accountNumber'].toString()});
    }
    return out;
  }

  void _resizeMembers(int count) {
    final need = (count - 1).clamp(0, 200);
    while (_members.length < need) {
      _members.add(TextEditingController());
    }
    while (_members.length > need) {
      _members.removeLast().dispose();
    }
  }

  Future<void> _applyCode() async {
    final code = _code.text.trim();
    setState(() => _codeError = null);
    if (code.isEmpty) {
      setState(() => _codeError = 'اكتب كود عرض الصحاب');
      return;
    }
    setState(() => _applying = true);
    try {
      final p = await CourseGroupsService.instance.previewCode(courseId: widget.course.id, code: code);
      if (!mounted) return;
      _resizeMembers(p.memberCount);
      setState(() {
        _preview = p;
        _validation = null;
        _validated = false;
        _slotErrors = List<String>.filled(p.memberCount, '');
        _msg = null;
        _info = null;
        _paymentId = null;
        _receipt = null;
      });
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      setState(() {
        _preview = null;
        _validated = false;
        _codeError = e.message ?? 'تعذر تطبيق الكود';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _preview = null;
        _validated = false;
        _codeError = 'تعذر تطبيق الكود';
      });
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  Future<void> _validate() async {
    final p = _preview;
    if (p == null) return;
    final ids = _members.map((c) => c.text.trim().toLowerCase()).toList();
    setState(() {
      _validating = true;
      _validated = false;
      _msg = null;
    });
    try {
      final v = await CourseGroupsService.instance.validateMembers(
        courseId: widget.course.id,
        code: p.code.isEmpty ? _code.text.trim() : p.code,
        memberPublicIds: ids,
      );
      if (!mounted) return;
      final errors = List<String>.filled(p.memberCount, '');
      for (final s in v.slots) {
        if (s.index >= 0 && s.index < errors.length) errors[s.index] = s.message;
      }
      setState(() {
        _validation = v;
        _slotErrors = errors;
        _validated = v.allOk && errors.every((e) => e.isEmpty);
        if (v.buyerPublicId.isNotEmpty) _buyerPublicId = v.buyerPublicId;
      });
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      setState(() => _msg = e.message ?? 'تعذر التحقق من الأرقام التعريفية');
    } catch (_) {
      if (!mounted) return;
      setState(() => _msg = 'تعذر التحقق من الأرقام التعريفية');
    } finally {
      if (mounted) setState(() => _validating = false);
    }
  }

  String _money(double v) => '${v.toStringAsFixed(v % 1 == 0 ? 0 : 2)} ج.م';

  Future<void> _buy() async {
    final p = _preview;
    if (p == null || !_validated) return;
    if (_method != 'balance' && _phone.text.replaceAll(RegExp(r'[^\d+]'), '').length < 8) {
      setState(() => _msg = 'اكتب رقم الحساب/الهاتف الذي دفعت منه');
      return;
    }
    if (_method != 'balance' && _receipt == null) {
      setState(() => _msg = 'لازم ترفع صورة إيصال الدفع قبل إتمام الشراء');
      return;
    }
    setState(() {
      _busy = true;
      _msg = null;
      _info = null;
    });
    try {
      var pid = _paymentId ?? '';
      var needsReceipt = pid.isNotEmpty || _method != 'balance';
      var pending = false;
      if (pid.isEmpty) {
        final res = await CourseGroupsService.instance.purchase(
          courseId: widget.course.id,
          code: p.code.isEmpty ? _code.text.trim() : p.code,
          memberPublicIds: _members.map((c) => c.text.trim().toLowerCase()).toList(),
          paymentMethod: _method,
          phone: _method == 'balance' ? null : _phone.text,
        );
        pending = res['pending'] == true;
        pid = (res['paymentId'] ?? res['id'] ?? res['orderId'] ?? '').toString();
        needsReceipt = res.containsKey('needsReceipt') ? res['needsReceipt'] == true : _method != 'balance';
        if (needsReceipt) _paymentId = pid;
      }
      if (needsReceipt) {
        final rc = _receipt;
        if (pid.isEmpty || rc == null) {
          if (mounted) {
            setState(() => _msg = 'تم إنشاء طلب الدفع لكن لم يتم إرفاق الإيصال بعد. ارفع صورة الإيصال وأعد المحاولة (الكورس لن يُفعَّل قبل التحقق من الدفع).');
          }
          return;
        }
        final r = await PaymentReceiptService.instance.upload(pid, rc);
        if (!mounted) return;
        if (r.needsNewOrder) {
          setState(() {
            _msg = r.display;
            _paymentId = null;
            _receipt = null;
            _info = null;
          });
          return;
        }
        if (r.needsRetry) {
          setState(() {
            _msg = r.display;
            _receipt = null;
          });
          return;
        }
        if (r.paymentConfirmed) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(r.display)));
          Navigator.pop(context, true);
          return;
        }
        setState(() {
          _msg = null;
          _info = 'تم رفع الإيصال، بانتظار تأكيد الدفع...';
        });
        final st = await PaymentReceiptService.instance.awaitPaymentStatus(
          pid,
          onAttempt: (n) {
            if (mounted) setState(() => _info = 'تم رفع الإيصال، بانتظار تأكيد الدفع... ($n)');
          },
        );
        if (!mounted) return;
        if (st.completed) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم تأكيد الدفع')));
          Navigator.pop(context, true);
          return;
        }
        if (st.mismatch) {
          setState(() {
            _msg = st.display.isNotEmpty ? st.display : ReceiptResult.mismatchFallback;
            _paymentId = null;
            _receipt = null;
            _info = null;
          });
          return;
        }
        setState(() => _info = null);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('الإيصال اتسجل، والدفع قيد المراجعة. الكورس هيتفعّل بعد التأكيد.')));
        Navigator.pop(context, false);
        return;
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(pending ? 'تم استلام طلبك، وسيتم تفعيل الكورس في حسابات المجموعة بعد التحقق من الدفع' : 'تم شراء الكورس للمجموعة بنجاح')));
      Navigator.pop(context, true);
    } on FirebaseFunctionsException catch (e) {
      if (mounted) setState(() => _msg = e.message ?? 'تعذر إتمام الشراء');
    } catch (_) {
      if (mounted) setState(() => _msg = 'تعذر إتمام الشراء');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _fieldFor(int index) {
    final locked = _paymentId != null;
    if (index == 0) {
      return TextFormField(
        key: ValueKey('buyer-${_buyerPublicId ?? ''}'),
        initialValue: _buyerPublicId ?? '',
        readOnly: true,
        decoration: InputDecoration(
          labelText: 'رقمك التعريفي',
          helperText: 'يُقرأ من حسابك ولا يمكن تعديله',
          errorText: _slotErrors.isNotEmpty && _slotErrors[0].isNotEmpty ? _slotErrors[0] : null,
        ),
      );
    }
    final c = _members[index - 1];
    return TextFormField(
      controller: c,
      readOnly: locked,
      textDirection: TextDirection.ltr,
      textCapitalization: TextCapitalization.none,
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[a-zA-Z0-9]')), LengthLimitingTextInputFormatter(8)],
      decoration: InputDecoration(
        labelText: 'الرقم التعريفي للعضو $index',
        errorText: _slotErrors.length > index && _slotErrors[index].isNotEmpty ? _slotErrors[index] : null,
      ),
      onChanged: (_) {
        if (_validated) setState(() => _validated = false);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = _preview;
    Map<String, dynamic>? sel;
    for (final m in _methods) {
      if (m['id'] == _method) sel = m;
    }
    return Scaffold(
      appBar: AppBar(title: const Text('عرض الصحاب')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(widget.course.title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                Text('سعر الكورس الفردي: ${_money(widget.course.price)}', style: const TextStyle(color: AppColors.muted)),
                const SizedBox(height: 14),
                Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _code,
                      textCapitalization: TextCapitalization.characters,
                      textDirection: TextDirection.ltr,
                      decoration: InputDecoration(
                        labelText: 'كود عرض الصحاب',
                        errorText: _codeError,
                      ),
                      onChanged: (_) {
                        if (_preview != null) {
                          setState(() {
                            _preview = null;
                            _validated = false;
                            _slotErrors = const [];
                            _validation = null;
                          });
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _applying ? null : _applyCode,
                    child: _applying ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('تطبيق الكود'),
                  ),
                ]),
                if (p != null) ...[
                  const SizedBox(height: 16),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('عدد أفراد المجموعة: ${p.memberCount}', style: const TextStyle(fontWeight: FontWeight.w800)),
                        const SizedBox(height: 6),
                        Text('السعر الإجمالي للمجموعة: ${_money(p.totalPrice)}', style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.primaryDark)),
                        const SizedBox(height: 6),
                        Text('نصيب الفرد: ${_money(p.unitPrice)}'),
                        const SizedBox(height: 6),
                        Text('الإجمالي لو اشترى كل فرد بنفسه: ${_money(p.individualTotal)}'),
                        const SizedBox(height: 6),
                        Text('التوفير: ${_money(p.savings)}', style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF0F766E))),
                      ]),
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text('الأرقام التعريفية للمجموعة', style: TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  for (int i = 0; i < p.memberCount; i++) ...[
                    _fieldFor(i),
                    const SizedBox(height: 10),
                  ],
                  OutlinedButton.icon(
                    onPressed: _validating || _paymentId != null ? null : _validate,
                    icon: _validating ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.check_circle_outline),
                    label: const Text('التحقق من الأرقام التعريفية'),
                  ),
                  if (_validation != null && _validated) ...[
                    const SizedBox(height: 10),
                    for (final m in _validation!.members)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(m.isBuyer ? Icons.person : Icons.person_outline, size: 18),
                        title: Text(m.name.isEmpty ? m.publicId : m.name),
                        subtitle: Text('${m.publicId}${m.isBuyer ? ' — المشتري' : ''}', textDirection: TextDirection.ltr),
                      ),
                  ],
                  if (_validated) ...[
                    const SizedBox(height: 18),
                    const Divider(),
                    const SizedBox(height: 8),
                    const Text('ستدفع مرة واحدة عن المجموعة كاملة', style: TextStyle(fontWeight: FontWeight.w900)),
                    const SizedBox(height: 6),
                    Text('عدد أفراد المجموعة: ${p.memberCount}'),
                    const SizedBox(height: 4),
                    Text('السعر الإجمالي للمجموعة: ${_money(p.totalPrice)}', style: const TextStyle(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 12),
                    RadioListTile<String>(
                      contentPadding: EdgeInsets.zero,
                      value: 'balance',
                      groupValue: _method,
                      onChanged: _paymentId != null
                          ? null
                          : (v) => setState(() {
                                _method = v!;
                                _paymentId = null;
                                _receipt = null;
                                _msg = null;
                              }),
                      title: const Text('رصيد المحفظة'),
                      subtitle: Text('رصيدك: ${_balance.toStringAsFixed(2)} جنيه'),
                    ),
                    for (final m in _methods)
                      RadioListTile<String>(
                        contentPadding: EdgeInsets.zero,
                        value: m['id'].toString(),
                        groupValue: _method,
                        onChanged: _paymentId != null
                            ? null
                            : (v) => setState(() {
                                  _method = v!;
                                  _paymentId = null;
                                  _receipt = null;
                                  _msg = null;
                                }),
                        title: Text((m['name'] ?? m['id']).toString()),
                      ),
                    if (sel != null) ...[
                      const Text('حوّل المبلغ على:', style: TextStyle(fontWeight: FontWeight.w700)),
                      for (final a in _accounts(sel))
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(a['number']!, textDirection: TextDirection.ltr, style: const TextStyle(fontWeight: FontWeight.w800)),
                          subtitle: a['label']!.isEmpty ? null : Text(a['label']!),
                          trailing: IconButton(
                            icon: const Icon(Icons.copy, size: 18),
                            onPressed: () => Clipboard.setData(ClipboardData(text: a['number']!)),
                          ),
                        ),
                      TextField(
                        controller: _phone,
                        enabled: _paymentId == null,
                        keyboardType: TextInputType.phone,
                        textDirection: TextDirection.ltr,
                        decoration: const InputDecoration(labelText: 'الرقم الذي دفعت منه'),
                      ),
                      ReceiptPickerField(value: _receipt, onChanged: (v) => setState(() => _receipt = v)),
                    ],
                    if (_msg != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_msg!, style: const TextStyle(color: Color(0xFFDC2626)))),
                    if (_info != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_info!, style: const TextStyle(color: Color(0xFF0F766E), fontWeight: FontWeight.w700))),
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: _busy ? null : _buy,
                        child: _busy
                            ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                            : Text(_paymentId != null ? 'إعادة المحاولة' : 'تأكيد الشراء'),
                      ),
                    ),
                  ],
                ],
                if (p == null && _msg != null)
                  Padding(padding: const EdgeInsets.only(top: 10), child: Text(_msg!, style: const TextStyle(color: Color(0xFFDC2626)))),
                const SizedBox(height: 24),
              ],
            ),
    );
  }
}
