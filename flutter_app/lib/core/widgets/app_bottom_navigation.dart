import 'package:flutter/material.dart';
import '../../l10n/strings.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';

class AppNavItem {
  const AppNavItem(this.icon, this.selectedIcon, this.label);
  final IconData icon;
  final IconData selectedIcon;
  final String label;
}

/// Farmer app destinations, in order.
List<AppNavItem> farmerNavItems() => [
      AppNavItem(Icons.home_outlined, Icons.home_rounded, tr('ഹോം', 'Home')),
      AppNavItem(Icons.search_rounded, Icons.manage_search_rounded, tr('സേവനങ്ങൾ', 'Find Services')),
      AppNavItem(Icons.event_note_outlined, Icons.event_note_rounded, tr('ബുക്കിങ്ങുകൾ', 'My Bookings')),
      AppNavItem(Icons.person_outline_rounded, Icons.person_rounded, tr('പ്രൊഫൈൽ', 'Profile')),
    ];

/// Clean bottom navigation: icon + always-visible label, an animated pill
/// indicator for the selected destination, 64px tall touch targets.
class AppBottomNavigation extends StatelessWidget {
  const AppBottomNavigation({
    super.key,
    required this.items,
    required this.currentIndex,
    required this.onSelected,
  });

  final List<AppNavItem> items;
  final int currentIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs, vertical: AppSpacing.xxs),
          child: Row(
            children: [
              for (var i = 0; i < items.length; i++)
                Expanded(child: _NavButton(item: items[i], selected: i == currentIndex, onTap: () => onSelected(i))),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavButton extends StatelessWidget {
  const _NavButton({required this.item, required this.selected, required this.onTap});
  final AppNavItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: item.label,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadius.mediumAll,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 64),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AnimatedContainer(
                duration: AppMotion.normal,
                curve: AppMotion.curve,
                width: selected ? 64 : 40,
                height: 32,
                decoration: BoxDecoration(
                  color: selected ? AppColors.primaryLight : AppColors.surface,
                  borderRadius: AppRadius.fullAll,
                ),
                child: AnimatedSwitcher(
                  duration: AppMotion.fast,
                  child: Icon(
                    selected ? item.selectedIcon : item.icon,
                    key: ValueKey(selected),
                    size: 24,
                    color: selected ? AppColors.primary : AppColors.textSecondary,
                  ),
                ),
              ),
              AppSpacing.gapXxs,
              Text(
                item.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.caption.copyWith(
                  color: selected ? AppColors.primary : AppColors.textSecondary,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
