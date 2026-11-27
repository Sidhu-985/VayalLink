import 'package:flutter/material.dart';
import '../../config/constants.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/brand_mark.dart';
import '../../core/widgets/equipment_visual.dart';
import '../../l10n/strings.dart';
import '../../models/intent.dart';

/// Farmer's own words (right-aligned).
class UserBubble extends StatelessWidget {
  const UserBubble({super.key, required this.text, this.confidence, this.typed = false});
  final String text;
  final double? confidence;
  final bool typed;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerRight,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
              decoration: const BoxDecoration(
                color: AppColors.primary,
                borderRadius: BorderRadius.only(
                  topLeft: Radius.circular(AppRadius.large),
                  topRight: Radius.circular(AppRadius.large),
                  bottomLeft: Radius.circular(AppRadius.large),
                  bottomRight: Radius.circular(AppRadius.small),
                ),
              ),
              child: Text(text, style: AppTypography.bodyLarge.copyWith(color: AppColors.onPrimary)),
            ),
            AppSpacing.gapXxs,
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(typed ? Icons.keyboard_outlined : Icons.mic_none_rounded, size: 14, color: AppColors.textSecondary),
                AppSpacing.gapXxs,
                Text(
                  typed
                      ? tr('ടൈപ്പ് ചെയ്തത്', 'Typed')
                      : confidence == null
                          ? tr('നിങ്ങൾ പറഞ്ഞത്', 'You said')
                          : '${tr('നിങ്ങൾ പറഞ്ഞത്', 'You said')} · ${(confidence! * 100).round()}% ${tr('വ്യക്തത', 'clarity')}',
                  style: AppTypography.caption,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// VayalLink's reply (left-aligned) with an optional "speaking" indicator.
class AssistantBubble extends StatelessWidget {
  const AssistantBubble({super.key, required this.text, this.tone, this.child});
  final String text;

  /// Optional semantic tone (e.g. error) for the left accent.
  final Color? tone;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const BrandMark(size: 32, showWordmark: false),
          AppSpacing.gapXs,
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
              decoration: BoxDecoration(
                color: AppColors.surface,
                border: Border.all(color: tone != null ? AppColors.tint(tone!, 0.4) : AppColors.border),
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(AppRadius.small),
                  topRight: Radius.circular(AppRadius.large),
                  bottomLeft: Radius.circular(AppRadius.large),
                  bottomRight: Radius.circular(AppRadius.large),
                ),
                boxShadow: AppShadows.subtle,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(liveRegion: true, child: Text(text, style: AppTypography.bodyLarge)),
                  if (child != null) ...[AppSpacing.gapSm, child!],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// "Typing" style indicator while the assistant is working.
class ThinkingBubble extends StatefulWidget {
  const ThinkingBubble({super.key, required this.label});
  final String label;

  @override
  State<ThinkingBubble> createState() => _ThinkingBubbleState();
}

class _ThinkingBubbleState extends State<ThinkingBubble> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1200))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const BrandMark(size: 32, showWordmark: false),
        AppSpacing.gapXs,
        Container(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
          decoration: BoxDecoration(
            color: AppColors.surface,
            border: Border.all(color: AppColors.border),
            borderRadius: AppRadius.largeAll,
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            AnimatedBuilder(
              animation: _c,
              builder: (_, __) => Row(
                children: List.generate(3, (i) {
                  final t = ((_c.value * 3) - i).clamp(0.0, 1.0);
                  final o = t < 0.5 ? t * 2 : (1 - t) * 2;
                  return Container(
                    width: 8,
                    height: 8,
                    margin: const EdgeInsets.only(right: AppSpacing.xxs),
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.3 + 0.7 * o),
                      shape: BoxShape.circle,
                    ),
                  );
                }),
              ),
            ),
            AppSpacing.gapXs,
            Text(widget.label, style: AppTypography.supporting),
          ]),
        ),
      ],
    );
  }
}

/// Structured summary of what VayalLink understood from the request.
class RequestSummaryCard extends StatelessWidget {
  const RequestSummaryCard({super.key, required this.intent, required this.location});
  final IntentResult intent;
  final String location;

  @override
  Widget build(BuildContext context) {
    final i = intent;
    return AppCard(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            EquipmentVisual(type: i.equipment, size: 48),
            AppSpacing.gapSm,
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr('നിങ്ങളുടെ ആവശ്യം', 'Your request'), style: AppTypography.caption),
                  Text(
                    i.equipment == null ? tr('യന്ത്രം?', 'Machine?') : equipmentName(i.equipment),
                    style: AppTypography.h3,
                  ),
                ],
              ),
            ),
          ]),
          AppSpacing.gapSm,
          _row(Icons.event_rounded, tr('തീയതി', 'Date'), i.date == null ? null : dateName(i.date)),
          _row(Icons.schedule_rounded, tr('സമയം', 'Time'), timeName(i.time)),
          _row(Icons.crop_square_rounded, tr('വയൽ', 'Field size'),
              (i.fieldSize ?? 0) > 0 ? acresLabel(i.fieldSize!) : tr('പറഞ്ഞിട്ടില്ല', 'Not given')),
          _row(Icons.place_outlined, tr('സ്ഥലം', 'Location'), location),
        ],
      ),
    );
  }

  Widget _row(IconData icon, String label, String? value) {
    final missing = value == null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxs),
      child: Row(children: [
        Icon(icon, size: 18, color: AppColors.textSecondary),
        AppSpacing.gapXs,
        SizedBox(width: 96, child: Text(label, style: AppTypography.supporting)),
        Expanded(
          child: missing
              ? Row(children: [
                  const Icon(Icons.help_outline_rounded, size: 16, color: AppColors.warning),
                  AppSpacing.gapXxs,
                  Text(tr('ആവശ്യമാണ്', 'Needed'), style: AppTypography.labelSmall),
                ])
              : Text(value, style: AppTypography.labelSmall),
        ),
      ]),
    );
  }
}
