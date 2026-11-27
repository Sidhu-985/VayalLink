import 'package:flutter/material.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';

enum AppButtonVariant { primary, secondary, destructive, destructiveOutline, tonal }

/// The single button component used across VayalLink.
///
/// * 52px minimum height, 20px horizontal padding, medium radius.
/// * Pressed state: gentle scale-down. Disabled: muted. Loading: spinner
///   replaces the icon and taps are ignored.
class AppButton extends StatefulWidget {
  const AppButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.variant = AppButtonVariant.primary,
    this.loading = false,
    this.expand = true,
    this.compact = false,
  });

  const AppButton.secondary({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.loading = false,
    this.expand = true,
    this.compact = false,
  }) : variant = AppButtonVariant.secondary;

  const AppButton.destructive({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.loading = false,
    this.expand = true,
    this.compact = false,
  }) : variant = AppButtonVariant.destructive;

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final AppButtonVariant variant;
  final bool loading;
  final bool expand;

  /// 48px tall variant for dense rows (still meets touch-target minimum).
  final bool compact;

  @override
  State<AppButton> createState() => _AppButtonState();
}

class _AppButtonState extends State<AppButton> {
  bool _pressed = false;

  bool get _enabled => widget.onPressed != null && !widget.loading;

  ({Color bg, Color fg, Color border}) get _colors {
    switch (widget.variant) {
      case AppButtonVariant.primary:
        return (bg: AppColors.primary, fg: AppColors.onPrimary, border: AppColors.primary);
      case AppButtonVariant.secondary:
        return (bg: AppColors.surface, fg: AppColors.primary, border: AppColors.primary);
      case AppButtonVariant.tonal:
        return (bg: AppColors.primaryLight, fg: AppColors.primary, border: AppColors.primaryLight);
      case AppButtonVariant.destructive:
        return (bg: AppColors.error, fg: AppColors.surface, border: AppColors.error);
      case AppButtonVariant.destructiveOutline:
        return (bg: AppColors.surface, fg: AppColors.error, border: AppColors.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _colors;
    final disabled = widget.onPressed == null;
    final bg = disabled ? AppColors.border : c.bg;
    final fg = disabled ? AppColors.textSecondary : c.fg;
    final border = disabled ? AppColors.border : c.border;
    final height = widget.compact ? AppSpacing.minTouch : AppSpacing.controlHeight;

    final content = Row(
      mainAxisSize: widget.expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (widget.loading)
          SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2.4, color: fg),
          )
        else if (widget.icon != null)
          Icon(widget.icon, size: 20, color: fg),
        if (widget.loading || widget.icon != null) AppSpacing.gapXs,
        Flexible(
          child: Text(
            widget.label,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AppTypography.label.copyWith(color: fg),
          ),
        ),
      ],
    );

    return Semantics(
      button: true,
      enabled: _enabled,
      label: widget.label,
      excludeSemantics: true,
      child: AnimatedScale(
        scale: _pressed ? 0.97 : 1,
        duration: AppMotion.fast,
        curve: AppMotion.curve,
        child: Material(
          color: bg,
          shape: RoundedRectangleBorder(
            borderRadius: AppRadius.mediumAll,
            side: BorderSide(color: border, width: 1.5),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: _enabled ? widget.onPressed : null,
            onHighlightChanged: (v) => setState(() => _pressed = v && _enabled),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: height),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: AppSpacing.xs),
                child: Center(widthFactor: widget.expand ? null : 1, child: content),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
