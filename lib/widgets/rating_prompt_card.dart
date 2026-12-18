import 'package:flutter/material.dart';

import '../services/ratings_service.dart';
import '../theme/app_theme.dart';

/// بطاقة «قيّم الجلسة/الكورس» الاختيارية (بنود 45-48):
/// تظهر بعد انتهاء الجلسة أو إتمام الكورس، وبعد التقييم تتحول لشكر + نجوم التقييم.
class RatingPromptCard extends StatefulWidget {
  /// 'session' أو 'course'
  final String kind;
  final String? istifhamId;
  final String? courseId;
  final String? mufhemId;
  final String mufhemName;
  const RatingPromptCard({
    super.key,
    required this.kind,
    this.istifhamId,
    this.courseId,
    this.mufhemId,
    this.mufhemName = '',
  });

  @override
  State<RatingPromptCard> createState() => _RatingPromptCardState();
}

class _RatingPromptCardState extends State<RatingPromptCard> {
  bool _rated = false;
  bool _eligible = false;
  bool _loading = true;
  bool _saving = false;

  String get _label => widget.kind == 'course' ? 'الكورس' : 'الجلسة';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final st = await RatingsService.myStatus(
      kind: widget.kind,
      istifhamId: widget.istifhamId,
      courseId: widget.courseId,
    );
    if (!mounted) return;
    setState(() {
      _rated = st.rated;
      _eligible = st.eligible;
      _loading = false;
    });
  }

  Future<void> _open() async {
    final ok = await showRatingSheet(
      context,
      kind: widget.kind,
      istifhamId: widget.istifhamId,
      courseId: widget.courseId,
      mufhemId: widget.mufhemId,
      mufhemName: widget.mufhemName,
    );
    if (ok == true) _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading || !_eligible) return const SizedBox.shrink();
    if (_rated) {
      return Container(
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: AppColors.paperDim, borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          const Icon(Icons.check_circle, color: AppColors.emerald, size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text('شكرًا لتقييمك $_label', style: const TextStyle(fontWeight: FontWeight.w800))),
        ]),
      );
    }
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: AppColors.accentLight, borderRadius: BorderRadius.circular(14)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.star_border_rounded, color: AppColors.accent, size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text('قيّم $_label (اختياري)', style: const TextStyle(fontWeight: FontWeight.w800))),
        ]),
        const SizedBox(height: 6),
        const Text('رأيك يساعد المستفهمين التانيين يختاروا الأفضل.', style: TextStyle(fontSize: 12, color: AppColors.muted)),
        const SizedBox(height: 10),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: FilledButton.icon(
            onPressed: _saving ? null : _open,
            icon: const Icon(Icons.rate_review_outlined, size: 18),
            label: Text('قيّم $_label'),
          ),
        ),
      ]),
    );
  }
}

/// شيت التقييم: نجوم للجودة + نجوم للمفهم + تعليقين اختياريين، مع تخطي.
/// يرجّع true لو تم الإرسال.
Future<bool?> showRatingSheet(
  BuildContext context, {
  required String kind,
  String? istifhamId,
  String? courseId,
  String? mufhemId,
  String mufhemName = '',
}) {
  var quality = 0;
  var mufhem = 0;
  final qualityComment = TextEditingController();
  final mufhemComment = TextEditingController();
  var saving = false;
  var hideName = false;
  final isCourse = kind == 'course';
  final label = isCourse ? 'الكورس' : 'الجلسة';

  Widget starsRow(int value, void Function(int) set, StateSetter setLocal) => Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var i = 1; i <= 5; i++)
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: () => setLocal(() => set(i)),
              icon: Icon(i <= value ? Icons.star_rounded : Icons.star_border_rounded, color: AppColors.gold, size: 34),
            ),
        ],
      );

  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useRootNavigator: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Center(child: Text('قيّم $label', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900))),
            const SizedBox(height: 14),
            Text('جودة $label', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800)),
            starsRow(quality, (v) => quality = v, setLocal),
            const SizedBox(height: 4),
            TextField(
              controller: qualityComment,
              maxLines: 2,
              maxLength: 300,
              decoration: InputDecoration(labelText: 'تعليق على $label (اختياري)', border: const OutlineInputBorder()),
            ),
            const SizedBox(height: 8),
            Text('تقييم المفهم${mufhemName.isEmpty ? '' : ' $mufhemName'}', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800)),
            starsRow(mufhem, (v) => mufhem = v, setLocal),
            const SizedBox(height: 4),
            TextField(
              controller: mufhemComment,
              maxLines: 2,
              maxLength: 300,
              decoration: const InputDecoration(labelText: 'تعليق على المفهم (اختياري)', border: OutlineInputBorder()),
            ),
            CheckboxListTile(
              value: hideName,
              onChanged: saving ? null : (v) => setLocal(() => hideName = v ?? false),
              controlAffinity: ListTileControlAffinity.leading,
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text('اخفى اسمي من التعليق'),
            ),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: saving ? null : () => Navigator.pop(ctx, false),
                  child: const Text('تخطي'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  onPressed: (saving || (quality == 0 && mufhem == 0))
                      ? null
                      : () async {
                          setLocal(() => saving = true);
                          try {
                            await RatingsService.submit(
                              kind: kind,
                              istifhamId: istifhamId,
                              courseId: courseId,
                              qualityStars: quality,
                              mufhemStars: mufhem,
                              qualityComment: qualityComment.text,
                              mufhemComment: mufhemComment.text,
                              hideName: hideName,
                            );
                            if (ctx.mounted) Navigator.pop(ctx, true);
                          } catch (e) {
                            setLocal(() => saving = false);
                            if (ctx.mounted) {
                              ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text('تعذر إرسال التقييم: $e')));
                            }
                          }
                        },
                  child: Text(saving ? 'جارٍ الإرسال...' : 'إرسال'),
                ),
              ),
            ]),
          ]),
        ),
      ),
    ),
  );
}
