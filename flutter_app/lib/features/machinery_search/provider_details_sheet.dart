import 'package:flutter/material.dart';
import '../../app.dart';
import '../../config/constants.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/equipment_visual.dart';
import '../../core/widgets/primary_button.dart';
import '../../core/widgets/service_card.dart';
import '../../core/widgets/status_chip.dart';
import '../../l10n/strings.dart';
import '../../models/booking.dart';
import '../../models/provider.dart';
import '../bookings/booking_confirmation_screen.dart';

/// Opens the booking confirmation for [provider] / [equipmentType].
/// Returns the created booking, or null if the farmer went back.
Future<BookingModel?> startBooking(
  BuildContext context,
  ProviderModel provider, {
  String? equipmentType,
  String? date,
  String? time,
  double? fieldSize,
  String? location,
  MainShellState? shell,
}) async {
  final booked = await Navigator.of(context).push<BookingModel>(MaterialPageRoute(
    builder: (_) => BookingConfirmationScreen(
      provider: provider,
      equipmentType: equipmentType ?? provider.equipment.first.type,
      date: date,
      time: time,
      fieldSize: fieldSize,
      location: location,
    ),
  ));
  if (booked != null && context.mounted) (shell ?? MainShell.of(context))?.bookingsChanged();
  return booked;
}

/// Bottom sheet with a provider's complete, backend-reported details.
Future<void> showProviderDetails(BuildContext context, ProviderModel p,
    {String? equipmentType, MainShellState? shell}) {
  final slots = orderedSlots(p);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (sheetCtx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.75,
      maxChildSize: 0.95,
      builder: (_, scroll) => ListView(
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(AppSpacing.md, 0, AppSpacing.md, AppSpacing.xl),
        children: [
          Row(
            children: [
              EquipmentVisual(type: equipmentType ?? p.equipment.firstOrNull?.type, size: 72),
              AppSpacing.gapMd,
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(providerDisplayName(p), style: AppTypography.h2),
                    if (providerDisplayName(p) != p.nameEn) Text(p.nameEn, style: AppTypography.supporting),
                    AppSpacing.gapXxs,
                    Row(children: [
                      const Icon(Icons.star_rounded, size: 18, color: AppColors.accent),
                      AppSpacing.gapXxs,
                      Text(p.rating.toStringAsFixed(1), style: AppTypography.labelSmall),
                      AppSpacing.gapSm,
                      const Icon(Icons.place_outlined, size: 18, color: AppColors.textSecondary),
                      AppSpacing.gapXxs,
                      Flexible(
                        child: Text('${p.location} · ${p.distanceKm.toStringAsFixed(1)} km',
                            style: AppTypography.supporting),
                      ),
                    ]),
                  ],
                ),
              ),
            ],
          ),
          AppSpacing.gapLg,
          Text(tr('ലഭ്യമായ തീയതികൾ', 'Open dates'), style: AppTypography.label),
          AppSpacing.gapXs,
          if (slots.isEmpty)
            Text(tr('ദാതാവ് തീയതികൾ രേഖപ്പെടുത്തിയിട്ടില്ല.', 'The provider has not listed any open dates.'),
                style: AppTypography.supporting)
          else
            Wrap(
              spacing: AppSpacing.xs,
              runSpacing: AppSpacing.xs,
              children: [
                for (final s in slots) InfoTag(label: dateName(s), icon: Icons.event_available_rounded),
              ],
            ),
          AppSpacing.gapLg,
          Text(tr('സേവനങ്ങൾ', 'Services included'), style: AppTypography.label),
          AppSpacing.gapXs,
          Wrap(spacing: AppSpacing.xs, runSpacing: AppSpacing.xs, children: [
            InfoTag(
              icon: p.operatorAvailable ? Icons.person_rounded : Icons.person_off_outlined,
              label: p.operatorAvailable ? tr('ഓപ്പറേറ്റർ ഉണ്ട്', 'Operator available') : tr('ഓപ്പറേറ്റർ ഇല്ല', 'No operator'),
              positive: p.operatorAvailable,
            ),
            InfoTag(
              icon: p.transportAvailable ? Icons.local_shipping_rounded : Icons.no_transfer_outlined,
              label: p.transportAvailable ? tr('ഗതാഗതം ഉണ്ട്', 'Transport available') : tr('ഗതാഗതം ഇല്ല', 'No transport'),
              positive: p.transportAvailable,
            ),
          ]),
          AppSpacing.gapLg,
          Text(tr('യന്ത്രങ്ങളും വാടകയും', 'Machinery & rental rates'), style: AppTypography.label),
          AppSpacing.gapXs,
          for (final e in p.equipment)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: AppCard(
                selected: e.type == equipmentType,
                child: Column(
                  children: [
                    Row(children: [
                      EquipmentVisual(type: e.type, size: 44),
                      AppSpacing.gapSm,
                      Expanded(child: Text(equipmentName(e.type), style: AppTypography.label)),
                    ]),
                    DetailRow(label: tr('മണിക്കൂറിന്', 'Per hour'), value: rupees(e.pricePerHour)),
                    DetailRow(label: tr('ഏക്കറിന്', 'Per acre'), value: rupees(e.pricePerAcre)),
                    AppSpacing.gapXs,
                    AppButton(
                      label: tr('${equipmentName(e.type)} ബുക്ക് ചെയ്യുക', 'Book ${equipmentName(e.type)}'),
                      icon: Icons.event_available_rounded,
                      onPressed: slots.isEmpty
                          ? null
                          : () {
                              Navigator.pop(sheetCtx);
                              startBooking(context, p, equipmentType: e.type, shell: shell);
                            },
                    ),
                  ],
                ),
              ),
            ),
          InfoBanner(
            message: tr('പ്രദർശന ഡാറ്റ — യഥാർത്ഥ ദാതാവല്ല.', 'Demo provider data — not a real business listing.'),
          ),
        ],
      ),
    ),
  );
}
