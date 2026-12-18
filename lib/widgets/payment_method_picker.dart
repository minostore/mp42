import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'smart_image.dart';

/// مجموعات طرق الدفع بنفس ترتيب المنصة: محفظة إلكترونية، إنستا باي، تيلدا،
/// بطاقة بنكية، تحويل بنكي، ووسائل أخرى لما تكون مجموعة غير معروفة.
const List<({String key, String title})> kPaymentGroups = [
  (key: 'wallet', title: 'محفظة إلكترونية'),
  (key: 'instapay', title: 'إنستا باي'),
  (key: 'telda', title: 'تيلدا'),
  (key: 'card', title: 'بطاقة بنكية'),
  (key: 'bank', title: 'تحويل بنكي'),
  (key: 'other', title: 'وسائل أخرى'),
];

String paymentGroupOf(Map<String, dynamic> m) {
  final g = (m['group'] ?? '').toString();
  return kPaymentGroups.any((e) => e.key == g) ? g : 'other';
}

double paymentSortOrder(Map<String, dynamic> m) {
  final v = m['sortOrder'];
  if (v is num) return v.toDouble();
  return double.tryParse('${v ?? ''}') ?? 1;
}

/// شعار المزود (مرفوع من لوحة التحكم، ممكن يكون data: أو رابط)، أو أول حرف من الاسم.
class PaymentLogo extends StatelessWidget {
  final Map<String, dynamic> method;
  final double size;
  const PaymentLogo({super.key, required this.method, this.size = 40});

  @override
  Widget build(BuildContext context) {
    final url = (method['logoUrl'] ?? '').toString().trim();
    final name = (method['name'] ?? '').toString().trim();
    final box = BorderRadius.circular(12);
    if (url.isNotEmpty) {
      return ClipRRect(
        borderRadius: box,
        child: Container(
          width: size,
          height: size,
          color: AppColors.white,
          child: SmartImage(
            url,
            width: size,
            height: size,
            fit: BoxFit.contain,
            error: _letter(name, box),
          ),
        ),
      );
    }
    return _letter(name, box);
  }

  Widget _letter(String name, BorderRadius box) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: AppColors.paperDim, borderRadius: box),
        child: Text(
          name.isEmpty ? '?' : name.substring(0, 1),
          style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: AppColors.primary),
        ),
      );
}

/// اختيار طريقة الدفع: مجموعات قابلة للطي بنفس ترتيب المنصة، وداخل كل مجموعة
/// الخدمات مرتبة بـsortOrder. القيمة المتختارة هي معرّف مستند paymentMethods.
class PaymentMethodPicker extends StatefulWidget {
  final List<Map<String, dynamic>> methods;
  final String value;
  final ValueChanged<String> onChanged;
  const PaymentMethodPicker({super.key, required this.methods, required this.value, required this.onChanged});

  @override
  State<PaymentMethodPicker> createState() => _PaymentMethodPickerState();
}

class _PaymentMethodPickerState extends State<PaymentMethodPicker> {
  String? _open;

  @override
  void initState() {
    super.initState();
    _open = _groupOfSelected();
  }

  @override
  void didUpdateWidget(covariant PaymentMethodPicker old) {
    super.didUpdateWidget(old);
    final g = _groupOfSelected();
    if (g != null && _open == null) _open = g;
  }

  String? _groupOfSelected() {
    for (final m in widget.methods) {
      if ((m['id'] ?? '').toString() == widget.value) return paymentGroupOf(m);
    }
    return null;
  }

  List<Map<String, dynamic>> _items(String key) {
    final list = widget.methods.where((m) => paymentGroupOf(m) == key).toList();
    final indexed = <MapEntry<int, Map<String, dynamic>>>[
      for (var i = 0; i < list.length; i++) MapEntry(i, list[i]),
    ];
    indexed.sort((a, b) {
      final c = paymentSortOrder(a.value).compareTo(paymentSortOrder(b.value));
      return c != 0 ? c : a.key.compareTo(b.key);
    });
    return indexed.map((e) => e.value).toList();
  }

  @override
  Widget build(BuildContext context) {
    final selectedGroup = _groupOfSelected();
    final groups = kPaymentGroups.where((g) => _items(g.key).isNotEmpty).toList();
    if (groups.isEmpty) {
      return const Text('لا توجد وسائل دفع مفعّلة حاليًا.', style: TextStyle(fontSize: 13, height: 1.6));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final g in groups) _groupCard(g.key, g.title, selectedGroup == g.key),
      ],
    );
  }

  Widget _groupCard(String key, String title, bool chosen) {
    final expanded = _open == key;
    final items = _items(key);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: AppColors.white,
        border: Border.all(color: chosen ? AppColors.primary : AppColors.line, width: chosen ? 1.6 : 1),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => setState(() => _open = expanded ? null : key),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5)),
                  ),
                  if (chosen)
                    const Padding(
                      padding: EdgeInsetsDirectional.only(end: 6),
                      child: Icon(Icons.check_circle, size: 18, color: AppColors.primary),
                    ),
                  Icon(expanded ? Icons.expand_less : Icons.expand_more, size: 20, color: AppColors.muted),
                ],
              ),
            ),
          ),
          if (expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
              child: Column(
                children: [
                  for (final m in items)
                    InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => widget.onChanged((m['id'] ?? '').toString()),
                      child: Container(
                        margin: const EdgeInsets.only(top: 8),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(
                          color: AppColors.white,
                          border: Border.all(
                            color: widget.value == (m['id'] ?? '').toString() ? AppColors.primary : AppColors.line,
                          ),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            PaymentLogo(method: m),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                (m['name'] ?? '').toString(),
                                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                              ),
                            ),
                            Icon(
                              widget.value == (m['id'] ?? '').toString()
                                  ? Icons.radio_button_checked
                                  : Icons.radio_button_unchecked,
                              size: 18,
                              color: widget.value == (m['id'] ?? '').toString() ? AppColors.primary : AppColors.muted,
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
