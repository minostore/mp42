import 'package:flutter/material.dart';

import '../services/api_functions.dart' show FirebaseFunctionsException;
import '../services/course_extras_service.dart';
import '../theme/app_theme.dart';

/// اختبار كورس (نصفي أو نهائي) — بند 12.
/// الأسئلة الاختيارية تُصحَّح فورًا؛ المقالية تنتظر مراجعة المُفهم.
/// آخر محاولة فاشلة تقفل الاختبار (exhausted) ثم تتجدد المحاولات بعد lockDays.
class CourseQuizScreen extends StatefulWidget {
  final String courseId;
  final String quizId;
  const CourseQuizScreen({super.key, required this.courseId, required this.quizId});

  @override
  State<CourseQuizScreen> createState() => _CourseQuizScreenState();
}

class _CourseQuizScreenState extends State<CourseQuizScreen> {
  CourseQuizItem? _quiz;
  String? _error;
  List<dynamic> _answers = [];
  final List<TextEditingController> _ctrls = [];
  bool _busy = false;
  Map<String, dynamic>? _result;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in _ctrls) { c.dispose(); }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await CourseExtrasService.instance.getCourseQuizzes(widget.courseId);
      CourseQuizItem? q;
      for (final it in r.items) {
        if (it.id == widget.quizId) q = it;
      }
      if (q == null) throw Exception('quiz-missing');
      _answers = List<dynamic>.filled(q.questions.length, null);
      _ctrls
        ..clear()
        ..addAll(List.generate(q.questions.length, (_) => TextEditingController()));
      if (mounted) setState(() => _quiz = q);
    } on FirebaseFunctionsException catch (e) {
      if (mounted) setState(() => _error = e.message ?? 'تعذر تحميل الاختبار');
    } catch (_) {
      if (mounted) setState(() => _error = 'تعذر تحميل الاختبار');
    }
  }

  String _fmtDate(int ms) {
    if (ms <= 0) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${d.year}/${d.month.toString().padLeft(2, '0')}/${d.day.toString().padLeft(2, '0')}';
  }

  Future<void> _submit() async {
    final q = _quiz!;
    final out = <dynamic>[];
    for (var i = 0; i < q.questions.length; i++) {
      if (q.questions[i].type == 'essay') {
        if (_ctrls[i].text.trim().isEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('أجب عن السؤال ${i + 1}')));
          return;
        }
        out.add(_ctrls[i].text.trim());
      } else {
        if (_answers[i] == null) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('أجب عن السؤال ${i + 1}')));
          return;
        }
        out.add(_answers[i]);
      }
    }
    setState(() => _busy = true);
    try {
      final r = await CourseExtrasService.instance.submitCourseQuiz(courseId: widget.courseId, quizId: widget.quizId, answers: out);
      if (mounted) setState(() => _result = r);
    } on FirebaseFunctionsException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message ?? 'تعذر إرسال الاختبار')));
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تعذر إرسال الاختبار')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _quiz;
    return Scaffold(
      appBar: AppBar(title: Text(q?.title ?? 'اختبار')),
      body: _error != null
          ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!, textAlign: TextAlign.center)))
          : q == null
              ? const Center(child: CircularProgressIndicator())
              : _result != null
                  ? _resultView(_result!)
                  : ListView(
                      padding: const EdgeInsets.all(14),
                      children: [
                        if (!q.state.canAttempt) _lockedBanner(q.state),
                        Text('النجاح من ${q.passPercent.toStringAsFixed(0)}% • المحاولات المتبقية: ${q.state.remainingAttempts} من ${q.attemptsAllowed}',
                            style: const TextStyle(color: AppColors.muted, fontSize: 13, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 10),
                        for (var i = 0; i < q.questions.length; i++) _question(i, q.questions[i]),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: (_busy || !q.state.canAttempt) ? null : _submit,
                          child: _busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('إرسال الاختبار'),
                        ),
                      ],
                    ),
    );
  }

  Widget _lockedBanner(CourseQuizState s) {
    final msg = s.passed
        ? 'نجحت في هذا الاختبار بنسبة ${s.bestPercent.toStringAsFixed(0)}%'
        : s.lockedUntilMs > DateTime.now().millisecondsSinceEpoch
            ? 'الاختبار مقفل حتى ${_fmtDate(s.lockedUntilMs)} بعد استنفاد المحاولات'
            : 'انتهت محاولات هذا الاختبار';
    return Card(
      color: AppColors.primaryLight,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(children: [
          Icon(s.passed ? Icons.check_circle : Icons.lock_outline, color: AppColors.primaryDark),
          const SizedBox(width: 10),
          Expanded(child: Text(msg, style: const TextStyle(fontWeight: FontWeight.w700))),
        ]),
      ),
    );
  }

  Widget _resultView(Map<String, dynamic> r) {
    final passed = r['passed'] == true;
    final pending = r['pendingReview'] == true;
    final percent = (r['percent'] is num) ? (r['percent'] as num).toDouble() : 0.0;
    final attempt = (r['attemptNumber'] is num) ? (r['attemptNumber'] as num).toInt() : 0;
    final remaining = (r['remainingAttempts'] is num) ? (r['remainingAttempts'] as num).toInt() : 0;
    final exhausted = r['exhausted'] == true;
    final lockedUntil = (r['lockedUntilMs'] is num) ? (r['lockedUntilMs'] as num).toInt() : 0;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(passed ? Icons.check_circle : Icons.cancel, size: 72, color: passed ? Colors.green : Colors.redAccent),
          const SizedBox(height: 12),
          Text(passed ? 'نجحت في الاختبار' : 'لم تصل لدرجة النجاح', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Text('النتيجة: ${percent.toStringAsFixed(0)}% • المحاولة $attempt', style: const TextStyle(fontWeight: FontWeight.w700)),
          if (pending) const Padding(padding: EdgeInsets.only(top: 8), child: Text('الأسئلة المقالية بانتظار مراجعة المُفهم، وستُحتسب النتيجة النهائية بعدها.', textAlign: TextAlign.center)),
          if (!passed && remaining > 0) Padding(padding: const EdgeInsets.only(top: 8), child: Text('المحاولات المتبقية: $remaining')),
          if (exhausted && lockedUntil > 0) Padding(padding: const EdgeInsets.only(top: 8), child: Text('انتهت المحاولات ويُفتح الاختبار مجددًا بعد ${_fmtDate(lockedUntil)}', textAlign: TextAlign.center)),
          const SizedBox(height: 16),
          // نرجّع نتيجة النجاح للشاشة اللي فتحت الاختبار (بوابة الدرس التالي).
          FilledButton(onPressed: () => Navigator.of(context).pop({'passed': passed, 'percent': percent}), child: const Text('رجوع')),
          if (!passed && remaining > 0 && !exhausted)
            TextButton(
              onPressed: () {
                setState(() {
                  _result = null;
                  _answers = List<dynamic>.filled(_quiz!.questions.length, null);
                  for (final c in _ctrls) { c.clear(); }
                  _quiz = _quiz;
                });
                _load();
              },
              child: const Text('إعادة المحاولة'),
            ),
        ]),
      ),
    );
  }

  Widget _question(int i, CourseQuizQuestion q) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${i + 1}. ${q.text}  (${q.points.toStringAsFixed(q.points % 1 == 0 ? 0 : 1)} درجة)', style: const TextStyle(fontWeight: FontWeight.bold)),
          if (q.imageUrl.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.network(
                  q.imageUrl,
                  height: 180,
                  width: double.infinity,
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              ),
            ),
          const SizedBox(height: 8),
          if (q.type == 'essay')
            TextField(controller: _ctrls[i], maxLines: 5, decoration: const InputDecoration(border: OutlineInputBorder(), hintText: 'اكتب إجابتك هنا'))
          else
            for (var o = 0; o < q.options.length; o++)
              RadioListTile<int>(
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: o,
                groupValue: _answers[i] as int?,
                onChanged: (_quiz?.state.canAttempt ?? false) ? (v) => setState(() => _answers[i] = v) : null,
                title: Text(q.options[o]),
              ),
        ]),
      ),
    );
  }
}
