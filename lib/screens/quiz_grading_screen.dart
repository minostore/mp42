import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/api_functions.dart' show FirebaseFunctionsException;
import '../services/course_extras_service.dart';
import '../theme/app_theme.dart';

/// تصحيح المقالي لمحاولات الطلاب — لصاحب الكورس.
/// الأسئلة الاختياري تُصحَّح تلقائيًا؛ هنا تُعطى درجة كل سؤال مقالي ثم تُحسب النتيجة النهائية.
class QuizGradingScreen extends StatefulWidget {
  final String courseId;
  const QuizGradingScreen({super.key, required this.courseId});

  @override
  State<QuizGradingScreen> createState() => _QuizGradingScreenState();
}

class _QuizGradingScreenState extends State<QuizGradingScreen> {
  late Future<List<Map<String, dynamic>>> _future = CourseExtrasService.instance.listQuizAttempts(widget.courseId);
  final Map<String, TextEditingController> _scores = {};
  final Map<String, bool> _saving = {};

  @override
  void dispose() {
    for (final c in _scores.values) {
      c.dispose();
    }
    super.dispose();
  }

  String _key(Map<String, dynamic> a, int index) => '${a['quizId']}|${a['uid']}|${a['attemptNumber']}|$index';

  TextEditingController _ctrl(Map<String, dynamic> a, int index) => _scores.putIfAbsent(_key(a, index), () => TextEditingController());

  Future<void> _save(Map<String, dynamic> a) async {
    final questions = (a['questions'] is List) ? (a['questions'] as List).whereType<Map>().toList() : const [];
    final scores = <String, num>{};
    for (final q in questions) {
      final idx = (q['index'] is num) ? (q['index'] as num).toInt() : 0;
      final txt = _ctrl(a, idx).text.trim();
      if (txt.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('اكتب درجة السؤال ${idx + 1}')));
        return;
      }
      scores['$idx'] = num.tryParse(txt) ?? 0;
    }
    final id = '${a['quizId']}|${a['uid']}|${a['attemptNumber']}';
    setState(() => _saving[id] = true);
    try {
      final r = await CourseExtrasService.instance.gradeQuizAttempt(
        courseId: widget.courseId,
        quizId: (a['quizId'] ?? '').toString(),
        uid: (a['uid'] ?? '').toString(),
        attemptNumber: (a['attemptNumber'] is num) ? (a['attemptNumber'] as num).toInt() : 0,
        essayScores: scores,
      );
      if (!mounted) return;
      final percent = (r['percent'] is num) ? (r['percent'] as num).toDouble() : 0;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('تم التصحيح — النتيجة ${percent.toStringAsFixed(0)}%${r['passed'] == true ? ' (ناجح)' : ''}'),
      ));
      setState(() => _future = CourseExtrasService.instance.listQuizAttempts(widget.courseId));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('تعذر حفظ التصحيح: ${e is FirebaseFunctionsException ? (e.message ?? e.code) : e}'),
        ));
      }
    } finally {
      if (mounted) setState(() => _saving[id] = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('تصحيح المقالي')),
      body: RefreshIndicator(
        onRefresh: () async {
          setState(() => _future = CourseExtrasService.instance.listQuizAttempts(widget.courseId));
          await _future.catchError((_) => <Map<String, dynamic>>[]);
        },
        child: FutureBuilder<List<Map<String, dynamic>>>(
          future: _future,
          builder: (context, s) {
            if (s.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
            if (s.hasError) {
              final e = s.error;
              return ListView(children: [
                Padding(
                  padding: const EdgeInsets.all(28),
                  child: Text(
                    'تعذر تحميل المحاولات.\n${e is FirebaseFunctionsException ? (e.message ?? e.code) : ''}',
                    textAlign: TextAlign.center,
                  ),
                ),
              ]);
            }
            final list = s.data ?? const [];
            if (list.isEmpty) {
              return ListView(children: const [
                Padding(padding: EdgeInsets.all(32), child: Center(child: Text('مفيش محاولات مستنية تصحيح حاليًا.', textAlign: TextAlign.center))),
              ]);
            }
            return ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: list.length,
              itemBuilder: (context, i) => _attemptCard(list[i]),
            );
          },
        ),
      ),
    );
  }

  Widget _attemptCard(Map<String, dynamic> a) {
    final questions = (a['questions'] is List) ? (a['questions'] as List).whereType<Map>().toList() : const [];
    final id = '${a['quizId']}|${a['uid']}|${a['attemptNumber']}';
    final saving = _saving[id] == true;
    final autoScore = (a['autoScore'] is num) ? (a['autoScore'] as num) : 0;
    final autoMax = (a['autoMax'] is num) ? (a['autoMax'] as num) : 0;
    final essayMax = (a['essayMax'] is num) ? (a['essayMax'] as num) : 0;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${a['quizTitle'] ?? 'اختبار'}', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
          const SizedBox(height: 4),
          Text('${a['name'] ?? a['uid'] ?? ''} • المحاولة ${a['attemptNumber'] ?? ''}',
              style: const TextStyle(color: AppColors.muted, fontWeight: FontWeight.w700, fontSize: 12.5)),
          Text('الاختياري: $autoScore / $autoMax • المقالي: $essayMax درجة',
              style: const TextStyle(color: AppColors.muted, fontSize: 12)),
          const Divider(height: 20),
          for (final q in questions) ...[
            Text('س${(q['index'] is num) ? (q['index'] as num).toInt() + 1 : ''}: ${q['text'] ?? ''}',
                style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: AppColors.paperDim, borderRadius: BorderRadius.circular(10)),
              child: Text('${q['answer'] ?? ''}', style: const TextStyle(height: 1.4)),
            ),
            const SizedBox(height: 8),
            Row(children: [
              SizedBox(
                width: 110,
                child: TextField(
                  controller: _ctrl(a, (q['index'] is num) ? (q['index'] as num).toInt() : 0),
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                  decoration: InputDecoration(
                    labelText: 'الدرجة',
                    helperText: 'من ${q['points'] ?? 1}',
                    isDense: true,
                  ),
                ),
              ),
            ]),
            const SizedBox(height: 12),
          ],
          ElevatedButton(
            onPressed: saving || questions.isEmpty ? null : () => _save(a),
            child: saving
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Text('حفظ التصحيح'),
          ),
        ]),
      ),
    );
  }
}
