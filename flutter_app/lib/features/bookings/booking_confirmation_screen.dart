import 'package:flutter/material.dart';
import '../../config/api_client.dart';
import '../../config/app_state.dart';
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
import '../../services/tts_service.dart';
import '../../core/widgets/weather_widgets.dart';
import '../../models/calendar_weather.dart';
import 'booking_success_view.dart';
import 'calendar_picker_sheet.dart';

/// Screen 4 — Booking confirmation. Lets the farmer adjust date / time /
/// field size within what the provider actually offers, shows a transparent
/// price breakdown, then creates the booking via POST /api/bookings.
///
/// Pops with the created [BookingModel] (null if the farmer went back).
class BookingConfirmationScreen extends StatefulWidget {
  const BookingConfirmationScreen({
    super.key,
    required this.provider,
    required this.equipmentType,
    this.date,
    this.time,
    this.fieldSize,
    this.location,
    this.replacing,
  });

  final ProviderModel provider;
  final String equipmentType;
  final String? date;
  final String? time;
  final double? fieldSize;
  final String? location;

  /// When rescheduling: the booking that is cancelled after the new one is
  /// created successfully.
  final BookingModel? replacing;

  @override
  State<BookingConfirmationScreen> createState() => _BookingConfirmationScreenState();
}

class _BookingConfirmationScreenState extends State<BookingConfirmationScreen> {
  late String _equipment = widget.equipmentType;
  late final List<String> _slots = orderedSlots(widget.provider);
  late String? _date;
  late String _time;
  late double _acres = widget.fieldSize ?? 0;
  bool _submitting = false;
  String? _error;
  BookingModel? _booked;

  /// Real availability for the next 60 days (date -> slots), from the server.
  Map<String, CalendarDay> _calendar = {};
  WeatherAdvice? _weather;
  bool _weatherLoading = false;
  int _weatherToken = 0;

  String get _district => widget.location ?? AppState.instance.defaultLocation;

  /// Dates suggested by the server after a 409 (ISO), shown as extra chips.
  List<String> _suggestedDates = [];
  List<Map<String, dynamic>> _otherProviders = [];

  static const _slotStartHour = {'morning': 6, 'afternoon': 10, 'evening': 14};

  /// A slot can be booked until 2 h after it starts (same rule as the
  /// server's LATE_BOOKING_MINUTES); "any" needs at least one open slot.
  bool _slotOpen(String? date, String slot) {
    final day = _calendar[isoForDateKey(date)];
    if (day != null && day.slots.isNotEmpty) {
      if (slot == 'any') {
        final remaining = day.slots.values.where((x) => !x.passed);
        return remaining.isNotEmpty && remaining.every((x) => x.free > 0);
      }
      final info = day.slots[slot];
      if (info != null && !info.bookable) return false;
    }
    return _slotNotOver(date, slot);
  }

  /// Time-only check (ignores bookings): false once today's slot is over.
  bool _slotNotOver(String? date, String slot) {
    if (date != 'today' && date != _todayIso) return true;
    final now = DateTime.now();
    bool open(String s) => now.isBefore(DateTime(now.year, now.month, now.day, _slotStartHour[s]! + 2));
    return slot == 'any' ? _slotStartHour.keys.any(open) : open(slot);
  }

  String get _todayIso {
    final n = DateTime.now();
    return '${n.year}-${n.month.toString().padLeft(2, '0')}-${n.day.toString().padLeft(2, '0')}';
  }

  /// Keep the chosen time if it's still open, otherwise move to the first
  /// open slot of that day.
  String _openTimeFor(String? date, String preferred) {
    if (_slotOpen(date, preferred)) return preferred;
    for (final t in const ['morning', 'afternoon', 'evening']) {
      if (_slotOpen(date, t)) return t;
    }
    return preferred;
  }

  @override
  void initState() {
    super.initState();
    final preferred = widget.time ?? 'morning';
    String? date = _slots.contains(widget.date) ? widget.date : (_slots.isEmpty ? null : _slots.first);
    // A specific date the farmer asked for (e.g. "25 December") that isn't
    // among the next-week chips: keep it selected; the server validates it.
    final asked = widget.date;
    if (asked != null && !_slots.contains(asked) && DateTime.tryParse(asked) != null) {
      _suggestedDates = [asked];
      date = asked;
    }
    // Nothing left today? Start on the next open day instead.
    if (date == 'today' && !_slotOpen(date, 'any')) {
      date = _slots.firstWhere((s) => s != 'today', orElse: () => 'today');
    }
    _date = date;
    _time = _openTimeFor(date, preferred);
    _loadCalendar();
    _refreshWeather();
  }

  Future<void> _loadCalendar() async {
    try {
      final now = DateTime.now();
      final days = await AppState.instance.api.providerCalendar(widget.provider.id, _equipment,
          from: isoForDateKey('today', now: now)!,
          to: isoForDateKey('today', now: now.add(const Duration(days: 60)))!);
      if (!mounted) return;
      setState(() {
        _calendar = {for (final d in days) d.date: d};
        _time = _openTimeFor(_date, _time);
      });
    } catch (_) {
      // Calendar is a convenience; the server still validates the booking.
    }
  }

  Future<void> _refreshWeather() async {
    final iso = isoForDateKey(_date);
    if (iso == null) return;
    final token = ++_weatherToken;
    setState(() => _weatherLoading = true);
    WeatherAdvice? advice;
    try {
      advice = await AppState.instance.api.weatherAdvice(
          date: iso, district: _district, equipment: _equipment, providerId: widget.provider.id, time: _time);
    } catch (_) {
      advice = null;
    }
    if (!mounted || token != _weatherToken) return;
    setState(() {
      _weather = advice;
      _weatherLoading = false;
    });
  }

  Future<void> _openCalendar() async {
    final picked = await showCalendarPicker(context,
        provider: widget.provider, equipment: _equipment, district: _district, selected: isoForDateKey(_date));
    if (picked == null || !mounted) return;
    if (!_slots.contains(picked) && !_suggestedDates.contains(picked)) {
      setState(() => _suggestedDates = [..._suggestedDates, picked]);
    }
    _pickDate(picked);
  }

  void _pickDate(String d) {
    setState(() {
      _date = d;
      _time = _openTimeFor(d, _time);
    });
    _refreshWeather();
  }

  String _dateLabel(String d) => dateName(d);

  EquipmentModel get _eq => widget.provider.equipmentOfType(_equipment);
  int get _estimate => _eq.priceFor(fieldSize: _acres);

  Future<void> _confirm() async {
    if (!AppState.instance.online) {
      setState(() => _error = tr('ഓഫ്‌ലൈൻ ആണ്. ഓൺലൈനായ ശേഷം ശ്രമിക്കുക.', 'You are offline. Please reconnect and try again.'));
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    final api = AppState.instance.api;
    try {
      // Rescheduling is one atomic server call: the booking moves only if the
      // new slot is secured, so a failure can never leave two bookings.
      final b = widget.replacing != null
          ? await api.rescheduleBooking(widget.replacing!.id, date: _date!, time: _time, fieldSize: _acres)
          : await api.createBooking(BookingCreate(
              farmerName: AppState.instance.farmerName.isEmpty ? null : AppState.instance.farmerName,
              equipment: _equipment,
              providerId: widget.provider.id,
              date: _date,
              time: _time,
              fieldSize: _acres,
              location: widget.location ?? AppState.instance.defaultLocation,
            ));
      setState(() => _booked = b);
      TtsService(api).speak(b.isPending
          ? tr('അഭ്യർത്ഥന അയച്ചു. ദാതാവ് സ്വീകരിക്കുമ്പോൾ അറിയിക്കാം. നമ്പർ ${b.id}.',
              'Request sent. We will tell you when the provider accepts. Reference ${b.id}.')
          : tr('ബുക്കിങ് ഉറപ്പായി. നമ്പർ ${b.id}.', 'Your booking is confirmed. Reference ${b.id}.'));
    } on BookingConflictException catch (e) {
      setState(() {
        final ml = e.messageMl ?? e.messageEn;
        final en = e.messageEn ?? e.messageMl;
        _error = (ml != null && en != null) ? tr(ml, en) : _friendly('409');
        if (e.code == 'already_booked' && e.existingBookingId != null) {
          _error = '$_error (${e.existingBookingId}) ${tr('"എന്റെ ബുക്കിങ്ങുകൾ"-ൽ കാണാം.', 'See My Bookings.')}';
        }
        _suggestedDates = {
          ..._suggestedDates,
          ...e.otherDates.where((d) => !_slots.contains(d)),
        }.toList();
        _otherProviders = e.otherProviders;
      });
    } catch (e) {
      setState(() => _error = _friendly('$e'));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  String _friendly(String raw) {
    if (raw.contains('409')) {
      return tr('ഈ തീയതിയിൽ ദാതാവ് ലഭ്യമല്ല. മറ്റൊരു തീയതി തിരഞ്ഞെടുക്കുക.',
          'The provider is not available on this date. Please pick another date.');
    }
    if (raw.contains('SocketException') || raw.contains('Connection') || raw.contains('ClientException')) {
      return tr('സെർവറുമായി ബന്ധിപ്പിക്കാനായില്ല.', "Couldn't reach the server. Please try again.");
    }
    return tr('ബുക്കിങ് പരാജയപ്പെട്ടു: $raw', 'Booking failed: $raw');
  }

  @override
  Widget build(BuildContext context) {
    if (_booked != null) {
      return BookingSuccessView(booking: _booked!, warning: _error, onDone: () => Navigator.pop(context, _booked));
    }
    final p = widget.provider;
    final rescheduling = widget.replacing != null;

    return Scaffold(
      appBar: AppBar(
        title: Text(rescheduling ? tr('തീയതി മാറ്റുക', 'Reschedule booking') : tr('ബുക്കിങ് സ്ഥിരീകരിക്കുക', 'Confirm booking')),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.xs, AppSpacing.md, AppSpacing.xl),
        children: [
          // Equipment + provider
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    EquipmentVisual(type: _equipment, size: 72),
                    AppSpacing.gapMd,
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(equipmentName(_equipment), style: AppTypography.h2),
                          Text(
                            '${rupees(_eq.pricePerHour)} ${tr('/മണിക്കൂർ', '/hour')} · ${rupees(_eq.pricePerAcre)} ${tr('/ഏക്കർ', '/acre')}',
                            style: AppTypography.supporting,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                // A reschedule keeps the same machine; only date/time/acres move.
                if (p.equipment.length > 1 && widget.replacing == null) ...[
                  AppSpacing.gapMd,
                  Wrap(
                    spacing: AppSpacing.xs,
                    runSpacing: AppSpacing.xs,
                    children: [
                      for (final e in p.equipment)
                        AppChip(
                          label: equipmentName(e.type),
                          selected: e.type == _equipment,
                          onTap: () => setState(() => _equipment = e.type),
                        ),
                    ],
                  ),
                ],
                AppSpacing.gapMd,
                const Divider(),
                AppSpacing.gapXs,
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: const BoxDecoration(color: AppColors.primaryLight, shape: BoxShape.circle),
                      alignment: Alignment.center,
                      child: Text(p.nameEn.characters.first,
                          style: AppTypography.h3.copyWith(color: AppColors.primary)),
                    ),
                    AppSpacing.gapSm,
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(providerDisplayName(p), style: AppTypography.label),
                          Row(children: [
                            Flexible(
                              child: Text('${p.location} · ${p.distanceKm.toStringAsFixed(1)} km · ',
                                  style: AppTypography.supporting),
                            ),
                            const Icon(Icons.star_rounded, size: 16, color: AppColors.accent),
                            Text(p.rating.toStringAsFixed(1), style: AppTypography.supporting),
                          ]),
                        ],
                      ),
                    ),
                  ],
                ),
                AppSpacing.gapSm,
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
              ],
            ),
          ),
          AppSpacing.gapLg,
          _label(Icons.event_rounded, tr('തീയതി', 'Date')),
          if (_slots.isEmpty && _suggestedDates.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.xs),
              child: Text(tr('അടുത്ത ആഴ്ച ഒഴിവില്ല. കലണ്ടറിൽ മറ്റൊരു തീയതി നോക്കുക.',
                  'No free days this week. Pick a later date from the calendar.'), style: AppTypography.supporting),
            ),
          Wrap(spacing: AppSpacing.xs, runSpacing: AppSpacing.xs, children: [
            for (final s in [..._slots, ..._suggestedDates])
              AppChip(
                label: _dateLabel(s),
                selected: _date == s,
                icon: _suggestedDates.contains(s) ? Icons.auto_awesome_outlined : null,
                onTap: () => _pickDate(s),
              ),
            AppChip(
              label: tr('കലണ്ടർ', 'Pick a date'),
              icon: Icons.calendar_month_rounded,
              onTap: _openCalendar,
            ),
          ]),
          AppSpacing.gapLg,
          _label(Icons.schedule_rounded, tr('സമയം', 'Time')),
          Wrap(spacing: AppSpacing.xs, runSpacing: AppSpacing.xs, children: [
            for (final t in const ['morning', 'afternoon', 'evening', 'any'])
              _slotOpen(_date, t)
                  ? AppChip(
                      label: timeName(t),
                      selected: _time == t,
                      onTap: () {
                        setState(() => _time = t);
                        _refreshWeather();
                      })
                  : Opacity(
                      opacity: 0.45,
                      child: AppChip(
                        label: '${timeName(t)} · ${_slotNotOver(_date, t) ? tr('ഫുൾ', 'full') : tr('കഴിഞ്ഞു', 'over')}',
                        icon: Icons.block),
                    ),
          ]),
          AppSpacing.gapLg,
          WeatherAdviceCard(
            advice: _weather,
            loading: _weatherLoading,
            suggestedLabel: _weather?.suggestedDate == null ? null : dateName(_weather!.suggestedDate),
            onUseSuggested: _weather?.suggestedDate == null
                ? null
                : () {
                    final alt = _weather!.suggestedDate!;
                    if (!_slots.contains(alt) && !_suggestedDates.contains(alt)) {
                      setState(() => _suggestedDates = [..._suggestedDates, alt]);
                    }
                    _pickDate(alt);
                  },
          ),
          AppSpacing.gapLg,
          _label(Icons.crop_square_rounded, tr('വയലിന്റെ വലിപ്പം', 'Field size')),
          _AcreStepper(value: _acres, onChanged: (v) => setState(() => _acres = v)),
          AppSpacing.gapLg,
          // Price breakdown
          AppCard(
            child: Column(
              children: [
                DetailRow(
                  label: tr('വാടക നിരക്ക്', 'Rental rate'),
                  value: _acres > 0
                      ? '${rupees(_eq.pricePerAcre)} × ${acresLabel(_acres)}'
                      : '${rupees(_eq.pricePerHour)} × 1 ${tr('മണിക്കൂർ', 'hour')}',
                ),
                DetailRow(
                  label: tr('ഗതാഗത ചാർജ്', 'Transport charges'),
                  value: p.transportAvailable
                      ? tr('ദാതാവ് അറിയിക്കും', 'Confirmed by provider')
                      : tr('ലഭ്യമല്ല', 'Not offered'),
                  valueColor: AppColors.textSecondary,
                ),
                const Divider(),
                DetailRow(
                  label: tr('ഏകദേശ ആകെ', 'Estimated total'),
                  value: rupees(_estimate),
                  emphasize: true,
                  valueColor: AppColors.primary,
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _acres > 0
                        ? tr('അന്തിമ തുക ദാതാവ് സ്ഥിരീകരിക്കും.', 'The final amount is confirmed by the provider.')
                        : tr('വയലിന്റെ വലിപ്പം ചേർത്താൽ കൃത്യമായ കണക്ക് ലഭിക്കും. ഇത് 1 മണിക്കൂർ നിരക്കാണ്.',
                            'Add your field size for a better estimate. This shows a 1-hour rate.'),
                    style: AppTypography.caption,
                  ),
                ),
              ],
            ),
          ),
          if (_error != null) ...[
            AppSpacing.gapMd,
            InfoBanner(message: _error!, tone: AppColors.error, icon: Icons.error_outline_rounded),
            if (_suggestedDates.isNotEmpty) ...[
              AppSpacing.gapXs,
              Text(
                tr('മുകളിൽ ✦ അടയാളമുള്ള തീയതികൾ ഈ ദാതാവിന് ഒഴിവുണ്ട്.',
                    'The dates marked ✦ above are free with this provider.'),
                style: AppTypography.caption,
              ),
            ],
            if (_otherProviders.isNotEmpty) ...[
              AppSpacing.gapXs,
              Text(
                '${tr('അന്ന് ഒഴിവുള്ള മറ്റ് ദാതാക്കൾ', 'Also free that day')}: '
                '${_otherProviders.map((p) => '${p['name_en']} (${p['distance_km']} km)').join(', ')}',
                style: AppTypography.caption,
              ),
            ],
          ],
          AppSpacing.gapLg,
          AppButton(
            label: rescheduling
                ? tr('പുതിയ തീയതി ഉറപ്പാക്കുക', 'Confirm new date')
                : tr('ബുക്കിങ് ഉറപ്പാക്കുക · ${rupees(_estimate)}', 'Confirm Booking · ${rupees(_estimate)}'),
            icon: Icons.check_circle_rounded,
            loading: _submitting,
            onPressed: _date == null ? null : _confirm,
          ),
          AppSpacing.gapSm,
          AppButton.secondary(
            label: tr('തിരികെ', 'Go back'),
            icon: Icons.arrow_back_rounded,
            onPressed: _submitting ? null : () => Navigator.pop(context),
          ),
          AppSpacing.gapMd,
          InfoBanner(
            message: tr('പ്രദർശന ദാതാവ് — യഥാർത്ഥ സേവനം നടക്കില്ല.',
                'Demo provider — the booking is saved, but no real service is delivered.'),
          ),
        ],
      ),
    );
  }

  Widget _label(IconData icon, String text) => Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.xs),
        child: Row(children: [
          Icon(icon, size: 20, color: AppColors.primary),
          AppSpacing.gapXs,
          Text(text, style: AppTypography.label),
        ]),
      );
}

class _AcreStepper extends StatelessWidget {
  const _AcreStepper({required this.value, required this.onChanged});
  final double value;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: AppSpacing.controlHeight + 4,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadius.mediumAll,
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: tr('കുറയ്ക്കുക', 'Decrease'),
            iconSize: 28,
            onPressed: value > 0 ? () => onChanged((value - 0.5).clamp(0, 1000).toDouble()) : null,
            icon: const Icon(Icons.remove_circle_outline_rounded),
            color: AppColors.primary,
          ),
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(
                value == 0
                    ? tr('അറിയില്ല / മണിക്കൂറിന്', 'Not sure · hourly')
                    : acresLabel(value),
                textAlign: TextAlign.center,
                style: AppTypography.label,
              ),
            ),
          ),
          IconButton(
            tooltip: tr('കൂട്ടുക', 'Increase'),
            iconSize: 28,
            onPressed: value < 1000 ? () => onChanged(value + 0.5) : null,
            icon: const Icon(Icons.add_circle_outline_rounded),
            color: AppColors.primary,
          ),
        ],
      ),
    );
  }
}
