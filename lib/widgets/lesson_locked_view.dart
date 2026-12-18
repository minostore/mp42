import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// «الدرس مقفول»: بتظهر لما يكون في اختبار نصفي لازم الطالب ينجح فيه قبل الدرس ده.
/// الدرس اللي بعده مايفتحش غير بعد النجاح، والزر بيفتح الاختبار مباشرة.
class LessonLockedView extends StatelessWidget {
  final String quizTitle;
  final double passPercent;
  final int? remainingAttempts;
  final VoidCallback onSolve;
  const LessonLockedView({
    super.key,
    required this.quizTitle,
    required this.passPercent,
    required this.remainingAttempts,
    required this.onSolve,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.lock_outline, size: 56, color: AppColors.gold),
            const SizedBox(height: 14),
            Text(
              'لازم تحل اختبار «$quizTitle» الأول',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Text(
              remainingAttempts == null
                  ? 'النجاح من ${passPercent.toStringAsFixed(0)}%'
                  : 'النجاح من ${passPercent.toStringAsFixed(0)}% • المحاولات المتبقية: $remainingAttempts',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Color(0xFF8FA0A8), fontSize: 12.5),
            ),
            const SizedBox(height: 18),
            FilledButton(onPressed: onSolve, child: const Text('حل الاختبار')),
          ],
        ),
      ),
    );
  }
}
