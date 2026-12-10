import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/course.dart';
import '../services/api_functions.dart';
import '../services/course_groups_service.dart';
import '../theme/app_theme.dart';

/// إدارة أكواد «عرض الصحاب» لصاحب الكورس: إنشاء كود، إيقافه وتشغيله، ومتابعة استخدامه.
class CourseGroupCodesScreen extends StatefulWidget {
  final Course course;
  const CourseGroupCodesScreen({super.key, required this.course});

  @override
  State<CourseGroupCodesScreen> createState() => _CourseGroupCodesScreenState();
}

class _CourseGroupCodesScreenState extends State<CourseGroupCodesScreen> {
  final _count = TextEditingController(text: '2');
  final _total = TextEditingController();
  final _code = TextEditingController();

  CourseGroupCodesList? _list;
  bool _loading = true;
  bool _busy = false;
  String? _error;
  String? _createError;
  String? _createInfo;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _count.dispose();
    _total.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final l = await CourseGroupsService.instance.listCodes(widget.course.id);
      if (!mounted) return;
      setState(() {
        _list = l;
        _loading = false;
      });
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.message ?? 'تعذر تحميل الأكواد';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'تعذر تحميل الأكواد';
      });
    }
  }

  String _money(double v) => '${v.toStringAsFixed(v % 1 == 0 ? 0 : 2)} ج.م';

  Future<void> _create() async {
    final count = int.tryParse(_count.text.trim()) ?? 0;
    final total = double.tryParse(_total.text.trim().replaceAll(',', '.')) ?? 0;
    setState(() {
      _createError = null;
      _createInfo = null;
    });
    if (count <= 0 || total <= 0) {
      setState(() => _createError = 'اكتب عدد أفراد المجموعة والسعر الإجمالي');
      return;
    }
    setState(() => _busy = true);
    try {
      final r = await CourseGroupsService.instance.createCode(
        courseId: widget.course.id,
        memberCount: count,
        totalPrice: total,
        code: _code.text,
      );
      if (!mounted) return;
      setState(() {
        _createInfo = 'تم إنشاء الكود ${r.code} — السعر الإجمالي ${_money(r.totalPrice)}، نصيب الفرد ${_money(r.unitPrice)}';
        _code.clear();
        _total.clear();
      });
      await _load();
    } on FirebaseFunctionsException catch (e) {
      if (mounted) setState(() => _createError = e.message ?? 'تعذر إنشاء الكود');
    } catch (_) {
      if (mounted) setState(() => _createError = 'تعذر إنشاء الكود');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggle(CourseGroupCode c, bool active) async {
    try {
      await CourseGroupsService.instance.setCodeActive(code: c.code, active: active);
      await _load();
    } on FirebaseFunctionsException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message ?? 'تعذر تحديث الكود')));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تعذر تحديث الكود')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final isOwner = uid != null && widget.course.instructorId == uid;
    return Scaffold(
      appBar: AppBar(title: const Text('أكواد عرض الصحاب')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : !isOwner
              ? const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('إنشاء أكواد عرض الصحاب متاح لصاحب الكورس فقط.')))
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Text(widget.course.title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    Text('سعر الكورس الفردي: ${_money(widget.course.price)}', style: const TextStyle(color: AppColors.muted)),
                    const SizedBox(height: 16),
                    const Text('كود جديد', style: TextStyle(fontWeight: FontWeight.w900)),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _count,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: const InputDecoration(labelText: 'عدد أفراد المجموعة (2 إلى 100)'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _total,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'السعر الإجمالي للمجموعة (ج.م)'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _code,
                      textCapitalization: TextCapitalization.characters,
                      textDirection: TextDirection.ltr,
                      decoration: const InputDecoration(labelText: 'الكود (اختياري)'),
                    ),
                    if (_createError != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_createError!, style: const TextStyle(color: Color(0xFFDC2626)))),
                    if (_createInfo != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_createInfo!, style: const TextStyle(color: Color(0xFF0F766E), fontWeight: FontWeight.w700))),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: _busy ? null : _create,
                        child: _busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('إنشاء الكود'),
                      ),
                    ),
                    const SizedBox(height: 22),
                    const Divider(),
                    const SizedBox(height: 8),
                    const Text('الأكواد', style: TextStyle(fontWeight: FontWeight.w900)),
                    const SizedBox(height: 8),
                    if (_error != null)
                      Row(children: [
                        Expanded(child: Text(_error!, style: const TextStyle(color: Color(0xFFDC2626)))),
                        TextButton(onPressed: _load, child: const Text('إعادة المحاولة')),
                      ])
                    else if ((_list?.codes ?? const []).isEmpty)
                      const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('لا توجد أكواد بعد', style: TextStyle(color: AppColors.muted)))
                    else
                      for (final c in _list!.codes)
                        Card(
                          child: ListTile(
                            title: Text(c.code, textDirection: TextDirection.ltr, style: const TextStyle(fontWeight: FontWeight.w900)),
                            subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              const SizedBox(height: 4),
                              Text('عدد الأفراد: ${c.memberCount} — السعر الإجمالي: ${_money(c.totalPrice)}'),
                              Text('نصيب الفرد: ${_money(c.individualTotal / (c.memberCount == 0 ? 1 : c.memberCount))} — التوفير: ${_money(c.savings)}'),
                              Text('مرات الاستخدام: ${c.usesCount}'),
                              if (!c.stillCheaper) const Text('سعر الكود لم يعد أقل من إجمالي الشراء الفردي بسعر الكورس الحالي', style: TextStyle(color: Color(0xFFB45309), fontSize: 12)),
                            ]),
                            trailing: Switch(value: c.active, onChanged: (v) => _toggle(c, v)),
                          ),
                        ),
                  ],
                ),
    );
  }
}
