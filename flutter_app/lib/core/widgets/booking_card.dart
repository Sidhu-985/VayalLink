import 'package:flutter/material.dart';
import '../../config/constants.dart';
import '../../l10n/strings.dart';
import '../../models/booking.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import 'app_card.dart';
import 'equipment_visual.dart';
import 'primary_button.dart';
import 'service_card.dart' show rupees;
import 'status_chip.dart';

/// Expandable booking card shared by My Bookings (farmer) and the provider
/// dashboard. Collapsed: equipment, date, status, price. Expanded: full
/// details plus the actions that apply to the booking's status.
class BookingCard extends StatefulWidget {
  const BookingCard({
    super.key,
    required this.booking,
    this.onCancel,
    this.onReschedule,
    this.onListen,
    this.onAccept,
    this.onReject,
    this.onComplete,
    this.showFarmer = false,
    this.initiallyExpanded = false,
  });

  final BookingModel booking;
  final VoidCallback? onCancel;
  final VoidCallback? onReschedule;
  final VoidCallback? onListen;
  final VoidCallback? onAccept;
  final VoidCallback? onReject;
  final VoidCallback? onComplete;

  /// Provider view: show the farmer instead of the provider.
  final bool showFarmer;
  final bool initiallyExpanded;

  @override
  State<BookingCard> createState() => _BookingCardState();
}

class _BookingCardState extends State<BookingCard> {
  /// "2026-11-21T06:00:00" -> "21 Nov, 06:00".
  static String _dueLabel(String iso) {
    final d = DateTime.tryParse(iso);
    if (d == null) return iso;
    const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${d.day} ${m[d.month - 1]}, ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  late bool _expanded = widget.initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final b = widget.booking;
    final hasActions = widget.onCancel != null ||
        widget.onReschedule != null ||
        widget.onListen != null ||
        widget.onAccept != null ||
        widget.onReject != null ||
        widget.onComplete != null;

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: AppCard(
        onTap: () => setState(() => _expanded = !_expanded),
        child: AnimatedSize(
          duration: AppMotion.normal,
          curve: AppMotion.curve,
          alignment: Alignment.topCenter,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  EquipmentVisual(type: b.equipmentType, size: 52),
                  AppSpacing.gapSm,
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(equipmentName(b.equipmentType), style: AppTypography.label),
                        Text(
                          '${dateName(b.date)} · ${timeName(b.time)}',
                          style: AppTypography.supporting,
                        ),
                        AppSpacing.gapXs,
                        StatusChip(status: b.status),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(rupees(b.price), style: AppTypography.h3),
                      AnimatedRotation(
                        turns: _expanded ? 0.5 : 0,
                        duration: AppMotion.normal,
                        child: const Icon(Icons.expand_more_rounded, color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                ],
              ),
              if (_expanded) ...[
                AppSpacing.gapSm,
                const Divider(),
                AppSpacing.gapXs,
                DetailRow(
                  icon: widget.showFarmer ? Icons.person_outline_rounded : Icons.storefront_outlined,
                  label: widget.showFarmer ? tr('കർഷകൻ', 'Farmer') : tr('ദാതാവ്', 'Provider'),
                  value: widget.showFarmer ? b.farmerName : (b.providerDisplay ?? '—'),
                ),
                if (b.location != null)
                  DetailRow(icon: Icons.place_outlined, label: tr('സ്ഥലം', 'Location'), value: b.location!),
                if (b.fieldSize > 0)
                  DetailRow(
                    icon: Icons.crop_square_rounded,
                    label: tr('വയൽ', 'Field size'),
                    value: acresLabel(b.fieldSize),
                  ),
                if (b.isPending && b.providerResponseDue != null)
                  DetailRow(
                    icon: Icons.hourglass_top_rounded,
                    label: tr('ദാതാവ് മറുപടി നൽകേണ്ടത്', 'Provider replies by'),
                    value: _dueLabel(b.providerResponseDue!),
                  ),
                if (b.unitLabel != null)
                  DetailRow(icon: Icons.agriculture_outlined, label: tr('യന്ത്രം', 'Machine'), value: b.unitLabel!),
                DetailRow(
                  icon: Icons.confirmation_number_outlined,
                  label: tr('ബുക്കിങ് നമ്പർ', 'Reference'),
                  value: b.id,
                ),
                if (hasActions) ...[
                  AppSpacing.gapSm,
                  Wrap(
                    spacing: AppSpacing.xs,
                    runSpacing: AppSpacing.xs,
                    children: [
                      if (widget.onAccept != null)
                        AppButton(
                          label: tr('സ്വീകരിക്കുക', 'Accept'),
                          icon: Icons.check_rounded,
                          expand: false,
                          compact: true,
                          onPressed: widget.onAccept,
                        ),
                      if (widget.onReject != null)
                        AppButton(
                          label: tr('നിരസിക്കുക', 'Decline'),
                          icon: Icons.close_rounded,
                          variant: AppButtonVariant.destructiveOutline,
                          expand: false,
                          compact: true,
                          onPressed: widget.onReject,
                        ),
                      if (widget.onComplete != null)
                        AppButton(
                          label: tr('പൂർത്തിയായി', 'Mark completed'),
                          icon: Icons.task_alt_rounded,
                          variant: AppButtonVariant.tonal,
                          expand: false,
                          compact: true,
                          onPressed: widget.onComplete,
                        ),
                      if (widget.onReschedule != null)
                        AppButton.secondary(
                          label: tr('തീയതി മാറ്റുക', 'Reschedule'),
                          icon: Icons.edit_calendar_rounded,
                          expand: false,
                          compact: true,
                          onPressed: widget.onReschedule,
                        ),
                      if (widget.onCancel != null)
                        AppButton(
                          label: tr('റദ്ദാക്കുക', 'Cancel'),
                          icon: Icons.event_busy_rounded,
                          variant: AppButtonVariant.destructiveOutline,
                          expand: false,
                          compact: true,
                          onPressed: widget.onCancel,
                        ),
                      if (widget.onListen != null)
                        AppButton(
                          label: tr('കേൾക്കുക', 'Listen'),
                          icon: Icons.volume_up_rounded,
                          variant: AppButtonVariant.tonal,
                          expand: false,
                          compact: true,
                          onPressed: widget.onListen,
                        ),
                    ],
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}
