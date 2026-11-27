import 'package:flutter/material.dart';
import '../../config/app_state.dart';
import '../../config/constants.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';

/// Segmented language switch. [compact] shows മലയാളം / English only (home
/// header); the full version also offers Manglish (mixed speech).
class LanguageSelector extends StatelessWidget {
  const LanguageSelector({super.key, this.compact = false});
  final bool compact;

  // Listens to AppState itself: as a const widget it is not rebuilt by its
  // parent, so without this the highlight stayed on the old language.
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: AppState.instance,
        builder: (context, _) => _build(),
      );

  Widget _build() {
    final state = AppState.instance;
    final langs = compact ? const [Lang.ml, Lang.en] : Lang.values;
    return Semantics(
      label: 'Language',
      child: Container(
        padding: const EdgeInsets.all(AppSpacing.xxs),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: AppRadius.mediumAll,
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
          children: [
            for (final l in langs)
              _segment(l, state.lang == l || (compact && l == Lang.en && state.lang == Lang.manglish), compact),
          ],
        ),
      ),
    );
  }

  Widget _segment(Lang l, bool selected, bool compact) {
    final child = Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? AppColors.primary : AppColors.surface,
        borderRadius: AppRadius.smallAll,
        child: InkWell(
          borderRadius: AppRadius.smallAll,
          onTap: () => AppState.instance.setLang(l),
          child: Container(
            constraints: const BoxConstraints(minHeight: 40, minWidth: AppSpacing.minTouch),
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
            alignment: Alignment.center,
            child: Text(
              l.label,
              style: AppTypography.labelSmall.copyWith(
                color: selected ? AppColors.onPrimary : AppColors.textPrimary,
              ),
            ),
          ),
        ),
      ),
    );
    return compact ? child : Expanded(child: child);
  }
}
