import 'package:flutter/material.dart';
import '../../config/app_state.dart';
import '../../config/constants.dart';
import '../../l10n/strings.dart';
import '../../models/provider.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import 'app_card.dart';
import 'equipment_visual.dart';
import 'primary_button.dart';
import 'status_chip.dart';

/// Display name for a provider in the current language.
String providerDisplayName(ProviderModel p) =>
    AppState.instance.lang == Lang.ml ? p.name : p.nameEn;

/// Formats rupees with Indian digit grouping, e.g. 12,500 / 1,25,000.
String rupees(int v) {
  final s = v.abs().toString();
  if (s.length <= 3) return '₹${v < 0 ? '-' : ''}$s';
  final last3 = s.substring(s.length - 3);
  var rest = s.substring(0, s.length - 3);
  final parts = <String>[];
  while (rest.length > 2) {
    parts.insert(0, rest.substring(rest.length - 2));
    rest = rest.substring(0, rest.length - 2);
  }
  if (rest.isNotEmpty) parts.insert(0, rest);
  return '₹${v < 0 ? '-' : ''}${parts.join(',')},$last3';
}

/// Ordered, human-readable list of the provider's open date slots, exactly
/// as reported by the backend (never invented).
List<String> orderedSlots(ProviderModel p) {
  final slots = [...p.availableSlots];
  slots.sort((a, b) {
    final ia = dateSlotOrder.indexOf(a), ib = dateSlotOrder.indexOf(b);
    return (ia < 0 ? 99 : ia).compareTo(ib < 0 ? 99 : ib);
  });
  return slots;
}

/// Machinery provider card used on Find Services, Home and in the voice flow.
class ServiceCard extends StatelessWidget {
  const ServiceCard({
    super.key,
    required this.provider,
    this.equipmentType,
    this.onDetails,
    this.onBook,
    this.selected = false,
    this.fieldSize,
  });

  final ProviderModel provider;
  final String? equipmentType;
  final VoidCallback? onDetails;
  final VoidCallback? onBook;
  final bool selected;
  final double? fieldSize;

  @override
  Widget build(BuildContext context) {
    final p = provider;
    final eq = p.equipment.isEmpty
        ? null
        : (equipmentType != null ? p.equipmentOfType(equipmentType!) : p.equipment.first);
    final slots = orderedSlots(p);
    final moreEquipment = p.equipment.length - 1;

    return AppCard(
      selected: selected,
      onTap: onDetails,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              EquipmentVisual(type: eq?.type),
              AppSpacing.gapSm,
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(equipmentName(eq?.type), style: AppTypography.h3),
                    Text(
                      AppState.instance.lang == Lang.ml ? '${p.name} · ${p.nameEn}' : p.nameEn,
                      style: AppTypography.body.copyWith(color: AppColors.textPrimary),
                    ),
                    AppSpacing.gapXxs,
                    Wrap(
                      spacing: AppSpacing.sm,
                      runSpacing: AppSpacing.xxs,
                      children: [
                        _meta(Icons.place_outlined,
                            '${p.distanceKm.toStringAsFixed(1)} km · ${p.location}'),
                        _meta(Icons.star_rounded, p.rating.toStringAsFixed(1), iconColor: AppColors.accent),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          AppSpacing.gapMd,
          // Price block
          if (eq != null)
            Container(
              padding: const EdgeInsets.all(AppSpacing.sm),
              decoration: BoxDecoration(color: AppColors.background, borderRadius: AppRadius.mediumAll),
              child: Row(
                children: [
                  Expanded(child: _price(rupees(eq.pricePerHour), tr('മണിക്കൂറിന്', 'per hour', 'per hour'))),
                  Container(width: 1, height: 36, color: AppColors.border),
                  AppSpacing.gapSm,
                  Expanded(child: _price(rupees(eq.pricePerAcre), tr('ഏക്കറിന്', 'per acre', 'per acre'))),
                  if (fieldSize != null && fieldSize! > 0) ...[
                    Container(width: 1, height: 36, color: AppColors.border),
                    AppSpacing.gapSm,
                    Expanded(
                      child: _price(rupees(eq.priceFor(fieldSize: fieldSize)),
                          tr('${formatAcres(fieldSize!)} ഏക്കർ ആകെ', '${formatAcres(fieldSize!)} acre total'),
                          highlight: true),
                    ),
                  ],
                ],
              ),
            ),
          AppSpacing.gapSm,
          // Availability (from backend slots only)
          Row(
            children: [
              Icon(
                slots.isEmpty ? Icons.event_busy_rounded : Icons.event_available_rounded,
                size: 20,
                color: slots.isEmpty ? AppColors.warning : AppColors.success,
              ),
              AppSpacing.gapXs,
              Expanded(
                child: Text(
                  slots.isEmpty
                      ? tr('ലഭ്യമായ തീയതികൾ രേഖപ്പെടുത്തിയിട്ടില്ല', 'No open dates listed')
                      : '${tr('ലഭ്യം', 'Available')}: ${slots.map(dateName).join(', ')}',
                  style: AppTypography.labelSmall,
                ),
              ),
            ],
          ),
          AppSpacing.gapSm,
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: [
              InfoTag(
                icon: p.operatorAvailable ? Icons.person_rounded : Icons.person_off_outlined,
                label: p.operatorAvailable
                    ? tr('ഓപ്പറേറ്റർ ഉണ്ട്', 'Operator available')
                    : tr('ഓപ്പറേറ്റർ ഇല്ല', 'No operator'),
                positive: p.operatorAvailable,
              ),
              InfoTag(
                icon: p.transportAvailable ? Icons.local_shipping_rounded : Icons.no_transfer_outlined,
                label: p.transportAvailable
                    ? tr('ഗതാഗതം ഉണ്ട്', 'Transport available')
                    : tr('ഗതാഗതം ഇല്ല', 'No transport'),
                positive: p.transportAvailable,
              ),
              if (moreEquipment > 0 && equipmentType == null)
                InfoTag(
                  icon: Icons.add_rounded,
                  label: tr('$moreEquipment യന്ത്രം കൂടി', '$moreEquipment more machine${moreEquipment > 1 ? 's' : ''}'),
                ),
            ],
          ),
          if (onDetails != null || onBook != null) ...[
            AppSpacing.gapMd,
            Row(
              children: [
                if (onDetails != null)
                  Expanded(
                    child: AppButton.secondary(
                      label: tr('വിവരങ്ങൾ', 'View Details'),
                      icon: Icons.info_outline_rounded,
                      compact: true,
                      onPressed: onDetails,
                    ),
                  ),
                if (onDetails != null && onBook != null) AppSpacing.gapSm,
                if (onBook != null)
                  Expanded(
                    child: AppButton(
                      label: tr('ബുക്ക് ചെയ്യുക', 'Book'),
                      icon: Icons.event_available_rounded,
                      compact: true,
                      onPressed: slots.isEmpty ? null : onBook,
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _meta(IconData icon, String text, {Color iconColor = AppColors.textSecondary}) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: iconColor),
          const SizedBox(width: 2),
          Text(text, style: AppTypography.supporting),
        ],
      );

  Widget _price(String value, String unit, {bool highlight = false}) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value,
              style: AppTypography.h3.copyWith(color: highlight ? AppColors.primary : AppColors.textPrimary)),
          Text(unit, style: AppTypography.caption),
        ],
      );
}
