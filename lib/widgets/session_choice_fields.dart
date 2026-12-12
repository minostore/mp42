import 'package:flutter/material.dart';

import '../services/pricing_service.dart';
import '../theme/app_theme.dart';

/// اختيار نوع الجلسة ومدتها + سطر الأرضية، كل الأرقام من getSessionPricing.
/// مستخدمة في شاشة طرح الاستفهام وفي شاشة تقديم العرض.
class SessionChoiceFields extends StatelessWidget {
  const SessionChoiceFields({
    super.key,
    required this.pricing,
    required this.typeId,
    required this.duration,
    required this.onTypeChanged,
    required this.onDurationChanged,
    this.floorLineKey = 'requestFloorLine',
    this.maxDuration,
    this.showHints = true,
    this.showFloorLine = true,
  });

  final SessionPricing pricing;
  final String typeId;
  final int? duration;
  final ValueChanged<String> onTypeChanged;
  final ValueChanged<int> onDurationChanged;

  /// requestFloorLine لشاشة الطلب، offerFloorLine لشاشة العرض.
  final String floorLineKey;

  /// أقصى مدة مسموحة (مدة الاستفهام في شاشة العرض).
  final int? maxDuration;
  final bool showHints;
  /// في شاشة العرض سطر الأرضية بيتعرض تحت خانة السعر، فبنقفل نسخة الاختيار.
  final bool showFloorLine;

  int? get _floor => (typeId.isEmpty || duration == null) ? null : pricing.floorFor(typeId, duration!);

  @override
  Widget build(BuildContext context) {
    final durations = maxDuration == null
        ? pricing.durations
        : pricing.durations.where((d) => d.minutes <= maxDuration!).toList();
    final floor = _floor;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(pricing.typeTitle, style: const TextStyle(fontWeight: FontWeight.w800)),
      const SizedBox(height: 6),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final t in pricing.types)
          ChoiceChip(
            label: Text(t.label, style: const TextStyle(fontSize: 12)),
            selected: typeId == t.id,
            onSelected: (_) => onTypeChanged(t.id),
          ),
      ]),
      const SizedBox(height: 14),
      Text(pricing.durationTitle, style: const TextStyle(fontWeight: FontWeight.w800)),
      const SizedBox(height: 6),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final d in durations)
          ChoiceChip(
            label: Text(d.label),
            selected: duration == d.minutes,
            onSelected: (_) => onDurationChanged(d.minutes),
          ),
      ]),
      if (showHints) ...[
        const SizedBox(height: 8),
        if (pricing.chatLine.isNotEmpty) Text(pricing.chatLine, style: const TextStyle(fontSize: 11.5, color: AppColors.muted)),
        if (pricing.twoPeopleLine.isNotEmpty) Text(pricing.twoPeopleLine, style: const TextStyle(fontSize: 11.5, color: AppColors.muted)),
      ],
      if (floor != null && showFloorLine) ...[
        const SizedBox(height: 8),
        Text(
          pricing.lineWithPrice(floorLineKey, floor),
          style: const TextStyle(color: AppColors.primary, fontWeight: FontWeight.w800, fontSize: 12.5),
        ),
      ],
    ]);
  }
}
