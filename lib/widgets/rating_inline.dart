import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// النص الموحّد لأي مفهم/كورس بدون تقييمات (بند 44).
const String kNoRatingText = 'لم يتم تقييمه بعد';

/// يعرض متوسط التقييم الحقيقي، أو «لم يتم تقييمه بعد» لو مفيش تقييمات.
class RatingInline extends StatelessWidget {
  final double rating;
  final int count;
  final double iconSize;
  final TextStyle? style;
  const RatingInline({super.key, required this.rating, this.count = 0, this.iconSize = 14, this.style});

  /// المتوسط بيظهر فقط لما يكون فيه تقييمات حقيقية (ratingCount > 0)،
  /// لأن بعض الكورسات القديمة فيها rating مخزّن مش حقيقي (5.0 ثابتة).
  bool get hasRating => count > 0;

  @override
  Widget build(BuildContext context) {
    final effective = style ?? const TextStyle(fontSize: 11.5, color: AppColors.muted);
    if (!hasRating) return Text(kNoRatingText, style: effective);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.star, color: AppColors.gold, size: iconSize),
      const SizedBox(width: 3),
      Text(rating.toStringAsFixed(1), style: effective),
    ]);
  }
}
