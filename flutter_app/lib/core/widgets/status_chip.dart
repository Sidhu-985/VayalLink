import 'package:flutter/material.dart';
import '../../config/constants.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';

/// Booking status badge. Always pairs an icon + text with the colour, so the
/// status is never communicated by colour alone.
class StatusChip extends StatelessWidget {
  const StatusChip({super.key, required this.status});

  /// Backend status key: pending | confirmed | in_progress | completed |
  /// cancelled | rejected.
  final String status;

  static ({Color color, IconData icon}) styleFor(String status) => switch (status) {
        'pending' => (color: AppColors.warning, icon: Icons.schedule_rounded),
        'confirmed' => (color: AppColors.success, icon: Icons.check_circle_rounded),
        'in_progress' => (color: AppColors.info, icon: Icons.autorenew_rounded),
        'completed' => (color: AppColors.primary, icon: Icons.task_alt_rounded),
        'cancelled' || 'rejected' => (color: AppColors.error, icon: Icons.cancel_rounded),
        _ => (color: AppColors.textSecondary, icon: Icons.info_outline_rounded),
      };

  @override
  Widget build(BuildContext context) {
    final st = styleFor(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs + 2, vertical: AppSpacing.xxs + 1),
      decoration: BoxDecoration(
        color: AppColors.tint(st.color),
        borderRadius: AppRadius.smallAll,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(st.icon, size: 16, color: st.color),
          AppSpacing.gapXxs,
          Text(
            statusName(status),
            style: AppTypography.caption.copyWith(
              color: st.color == AppColors.warning ? AppColors.textPrimary : st.color,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

/// Compact rounded selectable chip for categories, filters and languages.
class AppChip extends StatelessWidget {
  const AppChip({
    super.key,
    required this.label,
    this.selected = false,
    this.onTap,
    this.icon,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: onTap != null,
      selected: selected,
      child: Material(
        color: selected ? AppColors.primary : AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.smallAll,
          side: BorderSide(color: selected ? AppColors.primary : AppColors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: AnimatedContainer(
            duration: AppMotion.fast,
            constraints: const BoxConstraints(minHeight: AppSpacing.minTouch),
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (selected)
                  const Padding(
                    padding: EdgeInsets.only(right: AppSpacing.xxs),
                    child: Icon(Icons.check_rounded, size: 18, color: AppColors.onPrimary),
                  )
                else if (icon != null)
                  Padding(
                    padding: const EdgeInsets.only(right: AppSpacing.xxs),
                    child: Icon(icon, size: 18, color: AppColors.primary),
                  ),
                Text(
                  label,
                  style: AppTypography.labelSmall.copyWith(
                    color: selected ? AppColors.onPrimary : AppColors.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Small non-interactive fact tag (e.g. "Operator included").
class InfoTag extends StatelessWidget {
  const InfoTag({super.key, required this.label, required this.icon, this.positive = true});

  final String label;
  final IconData icon;

  /// false renders a neutral "not included" style (with a crossed icon).
  final bool positive;

  @override
  Widget build(BuildContext context) {
    final fg = positive ? AppColors.primary : AppColors.textSecondary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs, vertical: AppSpacing.xxs),
      decoration: BoxDecoration(
        color: positive ? AppColors.primaryLight : AppColors.background,
        borderRadius: AppRadius.smallAll,
        border: Border.all(color: positive ? AppColors.primaryLight : AppColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: fg),
          AppSpacing.gapXxs,
          Text(label, style: AppTypography.caption.copyWith(color: fg, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}
