import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// سؤال داخل اختبار (نصي): اختياري بتصحيح تلقائي أو مقالي بتصحيح يدوي من صاحب الكورس.
class QuizQuestionDraft {
  String type; // mcq | essay
  final TextEditingController text = TextEditingController();
  final List<TextEditingController> options = [TextEditingController(), TextEditingController()];
  int correct = 0;
  int points = 1;
  File? image;
  String imageName = '';
  /// يُملأ بعد رفع الصورة على مسار الكورس قبل حفظ الاختبار
  String imageKey = '';

  QuizQuestionDraft({this.type = 'mcq'});

  QuizQuestionDraft.essay() : type = 'essay';

  void dispose() {
    text.dispose();
    for (final o in options) {
      o.dispose();
    }
  }

  Map<String, dynamic> toMap() => {
        'type': type,
        'text': text.text.trim(),
        'points': points,
        if (type == 'mcq') 'options': options.map((o) => o.text.trim()).where((t) => t.isNotEmpty).toList(),
        if (type == 'mcq') 'correct': correct,
        if (imageKey.isNotEmpty) 'imageKey': imageKey,
      };
}

/// مسودة اختبار: نصي بعد درس معيّن (mid) أو الاختبار النهائي (final).
class QuizDraft {
  final String placement; // mid | final
  String afterLessonId;
  final TextEditingController title = TextEditingController(text: 'اختبار قصير');
  final List<QuizQuestionDraft> questions = [QuizQuestionDraft()];
  double passPercent;
  int attemptsAllowed;
  int lockDays;

  QuizDraft({required this.placement, this.afterLessonId = '', this.passPercent = 50, this.attemptsAllowed = 3, this.lockDays = 7});

  bool get isFinal => placement == 'final';

  void dispose() {
    title.dispose();
    for (final q in questions) {
      q.dispose();
    }
  }

  Map<String, dynamic> toPayload(String courseId) => {
        'courseId': courseId,
        'title': title.text.trim().isEmpty ? (isFinal ? 'الاختبار النهائي' : 'اختبار قصير') : title.text.trim(),
        'placement': placement,
        if (!isFinal) 'afterLessonId': afterLessonId,
        'passPercent': passPercent.round(),
        'attemptsAllowed': attemptsAllowed,
        'lockDays': lockDays,
        'questions': questions.map((q) => q.toMap()).toList(),
      };
}

/// محرر الاختبار: إضافة/تعديل الأسئلة، اختياري بمفتاح إجابة أو مقالي، وحدود النجاح والمحاولات.
class QuizEditorScreen extends StatefulWidget {
  final QuizDraft draft;
  final String courseTitle;
  const QuizEditorScreen({super.key, required this.draft, this.courseTitle = ''});

  @override
  State<QuizEditorScreen> createState() => _QuizEditorScreenState();
}

class _QuizEditorScreenState extends State<QuizEditorScreen> {
  QuizDraft get d => widget.draft;

  @override
  void dispose() {
    // تُنظَّف المسودة عند صاحبها بعد الاستخدام
    super.dispose();
  }

  Future<void> _pickImage(QuizQuestionDraft q) async {
    final r = await FilePicker.platform.pickFiles(type: FileType.image);
    final f = r?.files.single;
    if (f?.path == null) return;
    final size = File(f!.path!).lengthSync();
    if (size > 5 * 1024 * 1024) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('الحد الأقصى لحجم صورة السؤال 5 ميجا')));
      return;
    }
    setState(() {
      q.image = File(f.path!);
      q.imageName = f.name;
    });
  }

  void _addQuestion({bool essay = false}) => setState(() => d.questions.add(essay ? QuizQuestionDraft.essay() : QuizQuestionDraft()));

  void _removeQuestion(int i) {
    if (d.questions.length == 1) return;
    setState(() {
      d.questions.removeAt(i).dispose();
    });
  }

  String? _validate() {
    for (var i = 0; i < d.questions.length; i++) {
      final q = d.questions[i];
      if (q.text.text.trim().isEmpty) return 'السؤال ${i + 1}: اكتب نص السؤال';
      if (q.type == 'mcq') {
        final opts = q.options.map((o) => o.text.trim()).where((t) => t.isNotEmpty).toList();
        if (opts.length < 2) return 'السؤال ${i + 1}: لازم اختيارين على الأقل';
        if (q.correct >= opts.length) return 'السؤال ${i + 1}: حدّد الإجابة الصحيحة';
      }
    }
    if (d.passPercent < 1 || d.passPercent > 100) return 'نسبة النجاح من 1 إلى 100';
    if (d.attemptsAllowed < 1 || d.attemptsAllowed > 10) return 'عدد المحاولات من 1 إلى 10';
    if (d.lockDays < 0 || d.lockDays > 60) return 'مدة القفل من 0 إلى 60 يوم';
    return null;
  }

  void _done() {
    final err = _validate();
    if (err != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
      return;
    }
    Navigator.of(context).pop(d);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(d.isFinal ? 'الاختبار النهائي' : 'اختبار خفيف')),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(16), children: [
          if (d.isFinal)
            Container(
              padding: const EdgeInsets.all(12),
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(color: AppColors.primaryLight, borderRadius: BorderRadius.circular(12)),
              child: const Text(
                'الاختبار النهائي إلزامي لإصدار الشهادة. الطالب لازم يجتاز بالنسبة المحددة هنا.',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          TextField(controller: d.title, decoration: const InputDecoration(labelText: 'عنوان الاختبار')),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: TextFormField(
                initialValue: d.passPercent.round().toString(),
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'نسبة النجاح %'),
                onChanged: (v) => d.passPercent = (double.tryParse(v) ?? 0),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextFormField(
                initialValue: d.attemptsAllowed.toString(),
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'المحاولات'),
                onChanged: (v) => d.attemptsAllowed = int.tryParse(v) ?? 3,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextFormField(
                initialValue: d.lockDays.toString(),
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'قفل بعدها (يوم)'),
                onChanged: (v) => d.lockDays = int.tryParse(v) ?? 7,
              ),
            ),
          ]),
          const SizedBox(height: 16),
          for (var i = 0; i < d.questions.length; i++) _questionCard(i),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _addQuestion(),
                icon: const Icon(Icons.add),
                label: const Text('سؤال اختياري'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _addQuestion(essay: true),
                icon: const Icon(Icons.edit_note),
                label: const Text('سؤال مقالي'),
              ),
            ),
          ]),
          const SizedBox(height: 16),
          ElevatedButton(onPressed: _done, child: const Text('حفظ الاختبار')),
        ]),
      ),
    );
  }

  Widget _questionCard(int i) {
    final q = d.questions[i];
    final isEssay = q.type == 'essay';
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Text('السؤال ${i + 1}', style: const TextStyle(fontWeight: FontWeight.w900)),
            const SizedBox(width: 8),
            Chip(label: Text(isEssay ? 'مقالي' : 'اختياري'), visualDensity: VisualDensity.compact),
            const Spacer(),
            if (d.questions.length > 1) IconButton(onPressed: () => _removeQuestion(i), icon: const Icon(Icons.delete_outline, color: Colors.red)),
          ]),
          TextField(controller: q.text, maxLines: 2, decoration: const InputDecoration(labelText: 'نص السؤال')),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _pickImage(q),
                icon: const Icon(Icons.image_outlined, size: 18),
                label: Text(q.image == null ? 'إضافة صورة للسؤال' : q.imageName, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
              ),
            ),
            if (q.image != null)
              IconButton(
                onPressed: () => setState(() {
                  q.image = null;
                  q.imageName = '';
                  q.imageKey = '';
                }),
                icon: const Icon(Icons.close, size: 18),
              ),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            const Text('الدرجة', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(width: 8),
            SizedBox(
              width: 80,
              child: TextFormField(
                initialValue: q.points.toString(),
                keyboardType: TextInputType.number,
                onChanged: (v) => q.points = int.tryParse(v) ?? 1,
                decoration: const InputDecoration(isDense: true),
              ),
            ),
          ]),
          if (!isEssay) ...[
            const SizedBox(height: 8),
            for (var o = 0; o < q.options.length; o++)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(children: [
                  Radio<int>(
                    value: o,
                    groupValue: q.correct,
                    onChanged: (v) => setState(() => q.correct = v ?? 0),
                  ),
                  Expanded(
                    child: TextField(
                      controller: q.options[o],
                      decoration: InputDecoration(labelText: 'الاختيار ${o + 1}', isDense: true),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  if (q.options.length > 2)
                    IconButton(
                      onPressed: () => setState(() {
                        q.options.removeAt(o).dispose();
                        if (q.correct >= q.options.length) q.correct = 0;
                      }),
                      icon: const Icon(Icons.close, size: 18),
                    ),
                ]),
              ),
            TextButton.icon(
              onPressed: q.options.length >= 6 ? null : () => setState(() => q.options.add(TextEditingController())),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('اختيار إضافي'),
            ),
            const Text('الدائرة جنب الاختيار = الإجابة الصحيحة (تُصحَّح تلقائيًا)', style: TextStyle(fontSize: 11.5, color: AppColors.muted)),
          ] else
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text('المقالي بيتصحح يدويًا من صاحب الكورس.', style: TextStyle(fontSize: 11.5, color: AppColors.muted)),
            ),
        ]),
      ),
    );
  }
}
