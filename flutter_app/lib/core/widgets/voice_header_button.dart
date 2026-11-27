import 'package:flutter/material.dart';
import '../../l10n/strings.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';

/// Compact, labelled "Speak" entry point placed in screen headers so voice
/// is one tap away from every screen.
class VoiceHeaderButton extends StatelessWidget {
  const VoiceHeaderButton({super.key, required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: tr('സംസാരിക്കുക', 'Speak'),
      excludeSemantics: true,
      child: Material(
        color: AppColors.primary,
        borderRadius: AppRadius.fullAll,
        child: InkWell(
          onTap: onTap,
          borderRadius: AppRadius.fullAll,
          child: Container(
            constraints: const BoxConstraints(minHeight: AppSpacing.minTouch),
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.mic_rounded, color: AppColors.onPrimary, size: 22),
                AppSpacing.gapXs,
                Text(tr('സംസാരിക്കുക', 'Speak'),
                    style: AppTypography.labelSmall.copyWith(color: AppColors.onPrimary)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
