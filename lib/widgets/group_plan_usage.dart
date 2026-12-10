import 'package:flutter/material.dart';

import '../services/course_groups_service.dart';
import '../theme/app_theme.dart';

/// مؤشرات استخدام شريحة المجموعة: شريط التخزين وشريط الطلاب.
///
/// كل الأرقام من `getGroupPlanUsage` زي ما هي — مفيش أي حد ثابت في التطبيق.
/// بتتحدّث بعد رفع/حذف محتوى، إضافة/إزالة طالب، وتغيير الشريحة (groupUsageRevision).
class GroupPlanUsageBars extends StatefulWidget {
  final String groupId;
  final EdgeInsetsGeometry margin;
  const GroupPlanUsageBars({
    super.key,
    required this.groupId,
    this.margin = const EdgeInsets.fromLTRB(12, 6, 12, 0),
  });

  @override
  State<GroupPlanUsageBars> createState() => _GroupPlanUsageBarsState();
}

class _GroupPlanUsageBarsState extends State<GroupPlanUsageBars> {
  GroupPlanUsage? _usage;
  bool _loading = true;
  String? _error;
  int _seenRevision = 0;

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
    if (mounted) setState(() => _error = null);
    try {
      final u = await CourseGroupsService.instance.planUsage(widget.groupId);
      if (!mounted) return;
      setState(() {
        _usage = u;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'تعذر تحميل مؤشرات الاستخدام';
      });
    }
  }

  static String _gb(double v) {
    if (v == v.roundToDouble()) return v.toStringAsFixed(0);
    return v.toStringAsFixed(1);
  }

  Widget _bar(double percent, {required bool full}) {
    final value = (percent / 100).clamp(0.0, 1.0);
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: LinearProgressIndicator(
        value: value,
        minHeight: 8,
        backgroundColor: const Color(0xFFE5E7EB),
        valueColor: AlwaysStoppedAnimation<Color>(full ? const Color(0xFFDC2626) : AppColors.primary),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Padding(
        padding: widget.margin,
        child: const LinearProgressIndicator(minHeight: 3),
      );
    }
    final u = _usage;
    if (u == null) {
      return Padding(
        padding: widget.margin,
        child: Row(children: [
          Expanded(child: Text(_error ?? 'تعذر تحميل مؤشرات الاستخدام', style: const TextStyle(color: AppColors.muted, fontSize: 12))),
          TextButton(onPressed: _load, child: const Text('إعادة المحاولة')),
        ]),
      );
    }

    final storage = u.storage;
    final students = u.students;

    return Padding(
      padding: widget.margin,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (storage.unlimited)
          const Text('مساحة التخزين: بلا حد لهذه المجموعة', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700))
        else ...[
          Text(
            'مساحة التخزين المستخدمة: ${_gb(storage.usedGb)} من ${_gb(storage.limitGb ?? 0)} جيجابايت',
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          _bar(storage.percent, full: storage.full),
          const SizedBox(height: 3),
          Text(
            storage.full ? 'تم الوصول إلى الحد الأقصى' : 'المساحة المتبقية: ${_gb(storage.remainingGb ?? 0)} جيجابايت',
            style: TextStyle(fontSize: 11.5, color: storage.full ? const Color(0xFFDC2626) : AppColors.muted, fontWeight: storage.full ? FontWeight.w800 : FontWeight.w400),
          ),
        ],
        const SizedBox(height: 8),
        if (students.unlimited)
          const Text('عدد الطلاب: بلا حد لهذه المجموعة', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700))
        else ...[
          Text(
            'عدد الطلاب: ${students.used} من ${students.limit}',
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          _bar(students.percent, full: students.full),
          const SizedBox(height: 3),
          Text(
            students.full ? 'تم الوصول إلى الحد الأقصى' : 'الأماكن المتبقية: ${students.remaining ?? 0}',
            style: TextStyle(fontSize: 11.5, color: students.full ? const Color(0xFFDC2626) : AppColors.muted, fontWeight: students.full ? FontWeight.w800 : FontWeight.w400),
          ),
        ],
      ]),
    );
  }
}
