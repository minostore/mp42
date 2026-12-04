import 'package:flutter/material.dart';

import '../services/ratings_service.dart';
import '../theme/app_theme.dart';
import 'rating_inline.dart';
import 'smart_image.dart';

/// قسم التقييمات: المتوسط + عدد التقييمات + تعليقات المستفهمين (مع اسم صاحب التعليق authorName).
/// بيشتغل للمفهم (mufhemId) أو للكورس (courseId) عبر getRatings.
class RatingsSection extends StatefulWidget {
  final String? mufhemId;
  final String? courseId;
  final String title;
  final int maxComments;
  const RatingsSection({
    super.key,
    this.mufhemId,
    this.courseId,
    this.title = 'تقييمات المستفهمين',
    this.maxComments = 20,
  });

  @override
  State<RatingsSection> createState() => _RatingsSectionState();
}

class _RatingsSectionState extends State<RatingsSection> {
  late Future<Map<String, dynamic>> _f = _load();

  Future<Map<String, dynamic>> _load() =>
      RatingsService.forTarget(mufhemId: widget.mufhemId, courseId: widget.courseId);

  static String _date(dynamic v) {
    if (v == null) return '';
    DateTime? d;
    if (v is num) d = DateTime.fromMillisecondsSinceEpoch(v.toInt());
    if (d == null) d = DateTime.tryParse(v.toString());
    if (d == null) return '';
    return '${d.year}/${d.month.toString().padLeft(2, '0')}/${d.day.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>>(
      future: _f,
      builder: (context, snap) {
        final d = snap.data ?? const <String, dynamic>{};
        final avg = (d['average'] is num) ? (d['average'] as num).toDouble() : 0.0;
        final count = (d['count'] is num) ? (d['count'] as num).toInt() : 0;
        final rawComments = (d['comments'] is List)
            ? (d['comments'] as List).whereType<Map>().toList()
            : ((d['ratings'] is List) ? (d['ratings'] as List).whereType<Map>().toList() : <Map>[]);
        final comments = rawComments.where((c) => (c['comment'] ?? '').toString().trim().isNotEmpty).take(widget.maxComments).toList();
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const SizedBox(height: 20),
          Row(children: [
            Expanded(child: Text(widget.title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900))),
            if (snap.connectionState != ConnectionState.done)
              const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
            else
              RatingInline(rating: avg, count: count, iconSize: 16, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
          ]),
          const SizedBox(height: 8),
          if (snap.connectionState == ConnectionState.done && comments.isEmpty)
            EmptyRatingHint(text: count > 0 ? 'التقييمات بدون تعليقات' : kNoRatingText),
          for (final c in comments)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    if ((c['authorAvatar'] ?? '').toString().isNotEmpty) ...[
                      CircleAvatar(radius: 16, backgroundColor: AppColors.paperDim, backgroundImage: smartImageProvider(c['authorAvatar'].toString())),
                      const SizedBox(width: 8),
                    ],
                    for (var i = 1; i <= 5; i++)
                      Icon(
                        i <= ((c['stars'] is num) ? (c['stars'] as num).toInt() : 0) ? Icons.star_rounded : Icons.star_border_rounded,
                        color: AppColors.gold,
                        size: 17,
                      ),
                    const Spacer(),
                    if (_date(c['createdAt']).isNotEmpty)
                      Text(_date(c['createdAt']), style: const TextStyle(color: AppColors.muted, fontSize: 11)),
                  ]),
                  if ((c['authorName'] ?? '').toString().trim().isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text((c['authorName']).toString(), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800)),
                  ],
                  const SizedBox(height: 4),
                  Text((c['comment'] ?? '').toString(), style: const TextStyle(fontSize: 13, height: 1.6)),
                ]),
              ),
            ),
        ]);
      },
    );
  }
}

/// سطر بسيط لما مفيش تعليقات.
class EmptyRatingHint extends StatelessWidget {
  final String text;
  const EmptyRatingHint({super.key, required this.text});
  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: AppColors.paperDim, borderRadius: BorderRadius.circular(14)),
        child: Text(text, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.muted, fontSize: 12.5, fontWeight: FontWeight.w700)),
      );
}
