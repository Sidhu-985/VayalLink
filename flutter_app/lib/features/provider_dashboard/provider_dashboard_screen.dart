import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../config/app_state.dart';
import '../../config/constants.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import '../../core/voice/voice_controller.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/booking_card.dart';
import '../../core/widgets/brand_mark.dart';
import '../../core/widgets/equipment_visual.dart';
import '../../core/widgets/primary_button.dart';
import '../../core/widgets/service_card.dart';
import '../../core/widgets/skeleton.dart';
import '../../core/widgets/status_chip.dart';
import '../../core/widgets/voice_button.dart';
import '../../l10n/strings.dart';
import '../../models/booking.dart';
import '../../models/intent.dart';
import '../../models/provider.dart';

/// Screen 6 — Equipment Provider Dashboard (separate experience for
/// machinery owners). Uses: GET /api/providers, GET /api/providers/{id}/bookings,
/// PATCH /api/bookings/{id}/status, POST /api/providers/{id}/availability.
class ProviderDashboardScreen extends StatefulWidget {
  const ProviderDashboardScreen({super.key});

  @override
  State<ProviderDashboardScreen> createState() => _ProviderDashboardScreenState();
}

class _ProviderDashboardScreenState extends State<ProviderDashboardScreen> {
  List<ProviderModel> _providers = [];
  ProviderModel? _me;
  List<BookingModel> _bookings = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadProviders();
  }

  Future<void> _loadProviders() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      _providers = await AppState.instance.api.listProviders(limit: 50);
      final saved = AppState.instance.providerId;
      _me = _providers.where((p) => p.id == saved).firstOrNull;
      if (_me != null) await _loadBookings();
    } catch (e) {
      _error = '$e';
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _refreshMe() async {
    if (_me == null) return;
    try {
      final fresh = await AppState.instance.api.getProvider(_me!.id);
      if (mounted) setState(() => _me = fresh);
    } catch (_) {}
    await _loadBookings();
  }

  Future<void> _loadBookings() async {
    if (_me == null) return;
    try {
      final b = await AppState.instance.api.providerBookings(_me!.id);
      if (mounted) setState(() => _bookings = b);
    } catch (e) {
      _snack(tr('ബുക്കിങ്ങുകൾ ലഭിച്ചില്ല', 'Could not load bookings'));
    }
  }

  Future<void> _select(ProviderModel p) async {
    await AppState.instance.setProviderId(p.id);
    setState(() {
      _me = p;
      _bookings = [];
    });
    await _loadBookings();
  }

  Future<void> _setStatus(BookingModel b, String status) async {
    try {
      final api = AppState.instance.api;
      if (b.isPending && (status == 'confirmed' || status == 'rejected')) {
        await api.respondToBooking(b.id, accept: status == 'confirmed');
      } else {
        await api.setBookingStatus(b.id, status);
      }
      _snack(switch (status) {
        'confirmed' => tr('ബുക്കിങ് സ്വീകരിച്ചു', 'Booking accepted'),
        'rejected' => tr('ബുക്കിങ് നിരസിച്ചു', 'Booking declined'),
        'completed' => tr('പൂർത്തിയായി എന്ന് രേഖപ്പെടുത്തി', 'Marked as completed'),
        _ => tr('അപ്ഡേറ്റ് ചെയ്തു', 'Updated'),
      });
      HapticFeedback.selectionClick();
      await _loadBookings();
    } catch (e) {
      _snack(tr('അപ്ഡേറ്റ് പരാജയപ്പെട്ടു: $e', 'Update failed: $e'));
    }
  }

  Future<bool> _announce(String equipment, String date, {int? pricePerHour}) async {
    if (_me == null) return false;
    if (!AppState.instance.online) {
      _snack(tr('ഓഫ്‌ലൈൻ ആണ്', 'You are offline'));
      return false;
    }
    try {
      await AppState.instance.api.updateAvailability(
        _me!.id,
        AvailabilityReq(equipment: equipment, date: date, pricePerHour: pricePerHour),
      );
      await _refreshMe();
      return true;
    } catch (e) {
      _snack(tr('അപ്ഡേറ്റ് പരാജയപ്പെട്ടു: $e', 'Update failed: $e'));
      return false;
    }
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  @override
  Widget build(BuildContext context) {
    final pending = _bookings.where((b) => b.status == 'pending').toList();
    final upcoming = _bookings.where((b) => b.status == 'confirmed' || b.status == 'in_progress').toList();
    final past = _bookings.where((b) => !{'pending', 'confirmed', 'in_progress'}.contains(b.status)).toList();

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Row(children: [
            const BrandMark(size: 28, showWordmark: false),
            AppSpacing.gapXs,
            Flexible(child: Text(tr('ദാതാവ് ഡാഷ്ബോർഡ്', 'Provider Dashboard'), overflow: TextOverflow.ellipsis)),
          ]),
          actions: [
            TextButton.icon(
              onPressed: () => Navigator.maybePop(context),
              icon: const Icon(Icons.logout_rounded, size: 20),
              label: Text(tr('പുറത്ത്', 'Exit')),
            ),
          ],
          bottom: _me == null
              ? null
              : TabBar(tabs: [
                  Tab(text: '${tr('ബുക്കിങ്ങുകൾ', 'Bookings')} (${pending.length + upcoming.length})'),
                  Tab(text: tr('ലഭ്യത', 'Availability')),
                  Tab(text: '${tr('യന്ത്രങ്ങൾ', 'Machines')} (${_me!.equipment.length})'),
                ]),
        ),
        body: _loading
            ? const Padding(padding: EdgeInsets.all(AppSpacing.md), child: SkeletonList())
            : _error != null
                ? EmptyState(
                    icon: Icons.cloud_off_rounded,
                    title: tr('സെർവറുമായി ബന്ധമില്ല', "Couldn't reach the server"),
                    actionLabel: tr('വീണ്ടും ശ്രമിക്കുക', 'Try again'),
                    onAction: _loadProviders,
                  )
                : _me == null
                    ? _IdentityPicker(providers: _providers, onSelect: _select)
                    : TabBarView(children: [
                        _bookingsTab(pending, upcoming, past),
                        _AvailabilityTab(provider: _me!, onAnnounce: _announce),
                        _InventoryTab(provider: _me!, onAnnounce: _announce, onSwitch: () async {
                          await AppState.instance.setProviderId(null);
                          setState(() => _me = null);
                        }),
                      ]),
      ),
    );
  }

  Widget _bookingsTab(List<BookingModel> pending, List<BookingModel> upcoming, List<BookingModel> past) {
    return RefreshIndicator(
      color: AppColors.primary,
      onRefresh: _refreshMe,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.md, AppSpacing.xl),
        children: [
          _ProviderHeader(provider: _me!),
          AppSpacing.gapMd,
          Row(children: [
            Expanded(child: _Stat(value: '${pending.length}', label: tr('പുതിയ അഭ്യർത്ഥന', 'New requests'), icon: Icons.notifications_active_outlined, tone: AppColors.warning)),
            AppSpacing.gapSm,
            Expanded(child: _Stat(value: '${upcoming.length}', label: tr('വരാനുള്ളവ', 'Upcoming'), icon: Icons.event_available_rounded, tone: AppColors.success)),
            AppSpacing.gapSm,
            Expanded(
              child: _Stat(
                value: rupees(upcoming.fold(0, (a, b) => a + b.price)),
                label: tr('പ്രതീക്ഷിത വരുമാനം', 'Expected'),
                icon: Icons.payments_outlined,
                tone: AppColors.primary,
              ),
            ),
          ]),
          AppSpacing.gapLg,
          SectionHeader(title: tr('പുതിയ അഭ്യർത്ഥനകൾ', 'Incoming requests')),
          if (pending.isEmpty)
            _note(tr('തീരുമാനിക്കാനുള്ള അഭ്യർത്ഥനകളില്ല.', 'No requests waiting for your answer.'))
          else
            for (final b in pending)
              BookingCard(
                booking: b,
                showFarmer: true,
                initiallyExpanded: true,
                onAccept: () => _setStatus(b, 'confirmed'),
                onReject: () => _setStatus(b, 'rejected'),
              ),
          AppSpacing.gapMd,
          SectionHeader(title: tr('വരാനിരിക്കുന്ന ബുക്കിങ്ങുകൾ', 'Upcoming bookings')),
          if (upcoming.isEmpty)
            _note(tr('വരാനിരിക്കുന്ന ബുക്കിങ്ങുകളില്ല.', 'No upcoming bookings.'))
          else
            for (final b in upcoming)
              BookingCard(
                booking: b,
                showFarmer: true,
                onComplete: () => _setStatus(b, 'completed'),
                onReject: () => _setStatus(b, 'rejected'),
              ),
          if (past.isNotEmpty) ...[
            AppSpacing.gapMd,
            SectionHeader(title: tr('മുൻ ബുക്കിങ്ങുകൾ', 'Past bookings')),
            for (final b in past) BookingCard(booking: b, showFarmer: true),
          ],
        ],
      ),
    );
  }

  Widget _note(String t) => AppCard(child: Text(t, style: AppTypography.supporting));
}

// -----------------------------------------------------------------------------

class _IdentityPicker extends StatelessWidget {
  const _IdentityPicker({required this.providers, required this.onSelect});
  final List<ProviderModel> providers;
  final ValueChanged<ProviderModel> onSelect;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(AppSpacing.md),
      children: [
        Text(tr('നിങ്ങൾ ആരാണ്?', 'Who are you?'), style: AppTypography.h1),
        AppSpacing.gapXs,
        Text(tr('നിങ്ങളുടെ ദാതാവ് പ്രൊഫൈൽ തിരഞ്ഞെടുക്കുക.', 'Choose your provider profile to manage machines and bookings.'),
            style: AppTypography.supporting),
        AppSpacing.gapMd,
        InfoBanner(
          title: tr('പ്രദർശന ലോഗിൻ', 'Demo sign-in'),
          message: tr('ഇവ പ്രദർശന ദാതാക്കളാണ്. യഥാർത്ഥ ലോഗിൻ ഇനിയും ചേർത്തിട്ടില്ല.',
              'These are demonstration providers. Real provider sign-in is not implemented yet.'),
        ),
        AppSpacing.gapMd,
        for (final p in providers)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: AppCard(
              onTap: () => onSelect(p),
              child: Row(children: [
                EquipmentVisual(type: p.equipment.firstOrNull?.type, size: 48),
                AppSpacing.gapSm,
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(providerDisplayName(p), style: AppTypography.label),
                    Text('${p.location} · ${p.equipment.map((e) => equipmentName(e.type)).join(', ')}',
                        style: AppTypography.supporting),
                  ]),
                ),
                const Icon(Icons.chevron_right_rounded, color: AppColors.textSecondary),
              ]),
            ),
          ),
      ],
    );
  }
}

class _ProviderHeader extends StatelessWidget {
  const _ProviderHeader({required this.provider});
  final ProviderModel provider;

  @override
  Widget build(BuildContext context) {
    final p = provider;
    return Row(children: [
      Container(
        width: 52,
        height: 52,
        decoration: const BoxDecoration(color: AppColors.primary, shape: BoxShape.circle),
        alignment: Alignment.center,
        child: Text(p.nameEn.characters.first, style: AppTypography.h2.copyWith(color: AppColors.onPrimary)),
      ),
      AppSpacing.gapSm,
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${tr('നമസ്കാരം', 'Hello')}, ${providerDisplayName(p)}', style: AppTypography.h3),
          Row(children: [
            Text('${p.location} · ', style: AppTypography.supporting),
            const Icon(Icons.star_rounded, size: 16, color: AppColors.accent),
            Text(p.rating.toStringAsFixed(1), style: AppTypography.supporting),
          ]),
        ]),
      ),
    ]);
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.value, required this.label, required this.icon, required this.tone});
  final String value;
  final String label;
  final IconData icon;
  final Color tone;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: const EdgeInsets.all(AppSpacing.sm),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, color: tone, size: 22),
        AppSpacing.gapXs,
        FittedBox(fit: BoxFit.scaleDown, child: Text(value, style: AppTypography.h2)),
        Text(label, style: AppTypography.caption, maxLines: 2),
      ]),
    );
  }
}

// -----------------------------------------------------------------------------
// Availability: calendar + voice updates
// -----------------------------------------------------------------------------

typedef _Announce = Future<bool> Function(String equipment, String date, {int? pricePerHour});

class _AvailabilityTab extends StatefulWidget {
  const _AvailabilityTab({required this.provider, required this.onAnnounce});
  final ProviderModel provider;
  final _Announce onAnnounce;

  @override
  State<_AvailabilityTab> createState() => _AvailabilityTabState();
}

class _AvailabilityTabState extends State<_AvailabilityTab> {
  final _voice = VoiceController();
  final _text = TextEditingController();
  String? _heard;
  String? _reply;
  IntentResult? _intent;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _voice.addListener(_rebuild);
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _voice.removeListener(_rebuild);
    _voice.stopSpeaking();
    _voice.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _mic() async {
    switch (_voice.state) {
      case VoiceState.listening:
        try {
          final r = await _voice.stopListening();
          if (r == null || r.text.trim().isEmpty || r.isUnclear) {
            _say(Strings.current.lowConfidence, VoiceState.error);
            return;
          }
          await _process(r.text);
        } on VoiceUnavailable catch (e) {
          _say(e.message, VoiceState.idle, speak: false);
        } catch (e) {
          _say(tr('സെർവറുമായി ബന്ധിപ്പിക്കാനായില്ല.', "Couldn't reach the server."), VoiceState.error, speak: false);
        }
      case VoiceState.speaking:
        await _voice.stopSpeaking();
      case VoiceState.processing:
        return;
      default:
        try {
          await _voice.startListening();
          setState(() {
            _heard = null;
            _reply = null;
            _intent = null;
          });
        } on VoiceUnavailable catch (e) {
          _say(e.message, VoiceState.idle, speak: false);
        }
    }
  }

  void _say(String text, VoiceState after, {bool speak = true}) {
    setState(() => _reply = text);
    if (speak) {
      _voice.speak(text, after: after);
    } else {
      _voice.setState(after);
    }
  }

  Future<void> _process(String text) async {
    setState(() => _heard = text);
    _voice.setState(VoiceState.processing);
    try {
      final i = await AppState.instance.api.extractIntent(text, AppState.instance.lang.code);
      final eq = i.equipment ?? (widget.provider.equipment.length == 1 ? widget.provider.equipment.first.type : null);
      final resolved = i.copyWith(equipment: eq);
      setState(() => _intent = resolved);
      if (resolved.equipment == null) return _say(Strings.current.askEquipment, VoiceState.idle);
      if (resolved.date == null) return _say(Strings.current.askDate, VoiceState.idle);
      final price = resolved.pricePerHour != null
          ? tr(' മണിക്കൂറിന് ${resolved.pricePerHour} രൂപ.', ' at ${rupees(resolved.pricePerHour!)} per hour.')
          : '.';
      _say(
        tr('${dateName(resolved.date)} നിങ്ങളുടെ ${equipmentName(resolved.equipment)} ലഭ്യമാണ്$price ഉറപ്പാക്കണോ?',
            'Your ${equipmentName(resolved.equipment)} is available ${dateName(resolved.date).toLowerCase()}$price Shall I save this?'),
        VoiceState.confirmation,
      );
    } catch (e) {
      _say(tr('സെർവറുമായി ബന്ധിപ്പിക്കാനായില്ല.', "Couldn't reach the server."), VoiceState.error, speak: false);
    }
  }

  Future<void> _save() async {
    final i = _intent;
    if (i?.equipment == null || i?.date == null) return;
    setState(() => _saving = true);
    final ok = await widget.onAnnounce(i!.equipment!, i.date!, pricePerHour: i.pricePerHour);
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (ok) _intent = null;
    });
    if (ok) _say(tr('ലഭ്യത സേവ് ചെയ്തു.', 'Availability saved.'), VoiceState.idle);
  }

  Future<void> _openDate(String slot) async {
    final p = widget.provider;
    if (p.equipment.isEmpty) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('${dateName(slot)} ലഭ്യമാക്കണോ?', 'Open ${dateName(slot)} for bookings?')),
        content: Text(tr('കർഷകർക്ക് ഈ ദിവസം നിങ്ങളുടെ യന്ത്രങ്ങൾ ബുക്ക് ചെയ്യാം.',
            'Farmers will be able to book your machines on this day.')),
        actionsPadding: const EdgeInsets.fromLTRB(AppSpacing.md, 0, AppSpacing.md, AppSpacing.md),
        actions: [
          Column(children: [
            AppButton(label: tr('ലഭ്യമാക്കുക', 'Open date'), icon: Icons.event_available_rounded, onPressed: () => Navigator.pop(ctx, true)),
            AppSpacing.gapXs,
            AppButton.secondary(label: tr('വേണ്ട', 'Not now'), onPressed: () => Navigator.pop(ctx, false)),
          ]),
        ],
      ),
    );
    if (yes == true) {
      // The availability API is per equipment; opening a date for the first
      // machine makes the provider bookable on that slot.
      final ok = await widget.onAnnounce(p.equipment.first.type, slot);
      if (ok && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('തീയതി തുറന്നു', 'Date opened'))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.provider;
    final open = p.availableSlots.toSet();
    final state = (_voice.state == VoiceState.idle && _intent?.date != null && _intent?.equipment != null)
        ? VoiceState.confirmation
        : _voice.state;

    return ListView(
      padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.md, AppSpacing.xl),
      children: [
        // Voice-based availability update
        Container(
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: AppRadius.xLargeAll,
            border: Border.all(color: AppColors.border),
            boxShadow: AppShadows.medium,
          ),
          child: Column(children: [
            Text(tr('ശബ്ദം കൊണ്ട് ലഭ്യത അറിയിക്കുക', 'Update availability by voice'), style: AppTypography.h3, textAlign: TextAlign.center),
            AppSpacing.gapXxs,
            Text(
              tr('ഉദാ: "നാളെ രാവിലെ എന്റെ ട്രാക്ടർ ലഭ്യമാണ്, മണിക്കൂറിന് 700 രൂപ"',
                  'e.g. "My tractor is available tomorrow morning, 700 rupees per hour"'),
              style: AppTypography.supporting,
              textAlign: TextAlign.center,
            ),
            AppSpacing.gapSm,
            if (_voice.state == VoiceState.listening)
              VoiceWaveform(level: _voice.level, barCount: 13, height: 28)
            else
              const SizedBox(height: 28),
            VoiceButton(state: state, level: _voice.level, onTap: state == VoiceState.processing ? null : _mic),
            if (_heard != null) ...[
              AppSpacing.gapSm,
              Text('“$_heard”', style: AppTypography.bodyLarge, textAlign: TextAlign.center),
            ],
            if (_reply != null) ...[
              AppSpacing.gapSm,
              InfoBanner(message: _reply!, tone: _voice.state == VoiceState.error ? AppColors.error : AppColors.primary, icon: Icons.record_voice_over_outlined),
            ],
            if (state == VoiceState.confirmation) ...[
              AppSpacing.gapSm,
              Row(children: [
                Expanded(child: AppButton.secondary(label: tr('വീണ്ടും പറയുക', 'Speak Again'), icon: Icons.mic_rounded, compact: true, onPressed: _mic)),
                AppSpacing.gapSm,
                Expanded(child: AppButton(label: tr('സേവ് ചെയ്യുക', 'Confirm'), icon: Icons.check_rounded, compact: true, loading: _saving, onPressed: _save)),
              ]),
            ],
            AppSpacing.gapSm,
            TextField(
              controller: _text,
              textInputAction: TextInputAction.send,
              onSubmitted: (v) {
                if (v.trim().isEmpty) return;
                _text.clear();
                _process(v.trim());
              },
              decoration: InputDecoration(
                hintText: tr('അല്ലെങ്കിൽ ടൈപ്പ് ചെയ്യുക', 'Or type it'),
                prefixIcon: const Icon(Icons.keyboard_outlined, color: AppColors.textSecondary),
              ),
            ),
          ]),
        ),
        AppSpacing.gapLg,
        SectionHeader(
          title: tr('ലഭ്യത കലണ്ടർ', 'Availability calendar'),
          subtitle: tr('തുറന്ന ദിവസങ്ങളിൽ കർഷകർക്ക് ബുക്ക് ചെയ്യാം', 'Farmers can book you on open days'),
        ),
        GridView.count(
          crossAxisCount: 3,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: AppSpacing.xs,
          crossAxisSpacing: AppSpacing.xs,
          childAspectRatio: 1.3,
          children: [
            for (final slot in dateSlotOrder)
              _DayCell(
                label: dateName(slot),
                open: open.contains(slot),
                onTap: open.contains(slot)
                    ? () => ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                          content: Text(tr('ഈ ദിവസം തുറന്നതാണ്. അടയ്ക്കാനുള്ള സൗകര്യം സെർവറിൽ ഇല്ല.',
                              'This day is open. Closing a day is not supported by the server yet.')),
                        ))
                    : () => _openDate(slot),
              ),
          ],
        ),
        AppSpacing.gapSm,
        Wrap(spacing: AppSpacing.md, children: [
          _legend(AppColors.success, Icons.check_circle_rounded, tr('ലഭ്യം', 'Open')),
          _legend(AppColors.textSecondary, Icons.add_circle_outline_rounded, tr('തുറക്കാൻ അമർത്തുക', 'Tap to open')),
        ]),
      ],
    );
  }

  Widget _legend(Color c, IconData i, String t) => Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(i, size: 16, color: c),
        AppSpacing.gapXxs,
        Text(t, style: AppTypography.caption),
      ]);
}

class _DayCell extends StatelessWidget {
  const _DayCell({required this.label, required this.open, required this.onTap});
  final String label;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '$label, ${open ? 'open' : 'closed'}',
      excludeSemantics: true,
      child: Material(
        color: open ? AppColors.primaryLight : AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.mediumAll,
          side: BorderSide(color: open ? AppColors.success : AppColors.border, width: open ? 1.5 : 1),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: AppRadius.mediumAll,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.xs),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(open ? Icons.check_circle_rounded : Icons.add_circle_outline_rounded,
                  color: open ? AppColors.success : AppColors.textSecondary),
              AppSpacing.gapXxs,
              Text(label, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppTypography.labelSmall),
              Text(open ? tr('ലഭ്യം', 'Open') : tr('അടച്ചു', 'Closed'), style: AppTypography.caption),
            ]),
          ),
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Inventory + pricing + operator
// -----------------------------------------------------------------------------

class _InventoryTab extends StatelessWidget {
  const _InventoryTab({required this.provider, required this.onAnnounce, required this.onSwitch});
  final ProviderModel provider;
  final _Announce onAnnounce;
  final VoidCallback onSwitch;

  Future<void> _editPrice(BuildContext context, EquipmentModel e) async {
    final ctrl = TextEditingController(text: '${e.pricePerHour}');
    final slots = orderedSlots(provider);
    final value = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('${equipmentName(e.type)} വാടക', '${equipmentName(e.type)} rental price')),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextField(
            controller: ctrl,
            autofocus: true,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(labelText: tr('മണിക്കൂറിന് (₹)', 'Price per hour (₹)'), prefixText: '₹ '),
          ),
          AppSpacing.gapSm,
          Text(
            tr('ഏക്കർ നിരക്ക് സെർവർ മണിക്കൂർ നിരക്കിന്റെ 3 മടങ്ങായി കണക്കാക്കും.',
                'The server sets the per-acre rate to 3× the hourly rate.'),
            style: AppTypography.caption,
          ),
          if (slots.isEmpty) ...[
            AppSpacing.gapXs,
            Text(tr('ഇത് "ഇന്ന്" ലഭ്യവുമാക്കും.', 'Saving will also open "Today" for bookings.'), style: AppTypography.caption),
          ],
        ]),
        actionsPadding: const EdgeInsets.fromLTRB(AppSpacing.md, 0, AppSpacing.md, AppSpacing.md),
        actions: [
          Column(children: [
            AppButton(
              label: tr('സേവ് ചെയ്യുക', 'Save price'),
              icon: Icons.check_rounded,
              onPressed: () {
                final v = int.tryParse(ctrl.text);
                if (v != null && v > 0) Navigator.pop(ctx, v);
              },
            ),
            AppSpacing.gapXs,
            AppButton.secondary(label: tr('റദ്ദാക്കുക', 'Cancel'), onPressed: () => Navigator.pop(ctx)),
          ]),
        ],
      ),
    );
    if (value == null) return;
    // The availability endpoint is the backend's price-update contract.
    final ok = await onAnnounce(e.type, slots.isEmpty ? 'today' : slots.first, pricePerHour: value);
    if (ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('വില പുതുക്കി', 'Price updated'))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = provider;
    return ListView(
      padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.md, AppSpacing.xl),
      children: [
        SectionHeader(title: tr('എന്റെ യന്ത്രങ്ങൾ', 'Equipment inventory')),
        for (final e in p.equipment)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: AppCard(
              child: Column(children: [
                Row(children: [
                  EquipmentVisual(type: e.type, size: 56),
                  AppSpacing.gapSm,
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(equipmentName(e.type), style: AppTypography.h3),
                      Text(
                        p.availableSlots.isEmpty
                            ? tr('തുറന്ന ദിവസങ്ങളില്ല', 'No open days')
                            : '${tr('ലഭ്യം', 'Open')}: ${orderedSlots(p).map(dateName).join(', ')}',
                        style: AppTypography.supporting,
                      ),
                    ]),
                  ),
                ]),
                AppSpacing.gapSm,
                DetailRow(label: tr('മണിക്കൂറിന്', 'Per hour'), value: rupees(e.pricePerHour)),
                DetailRow(label: tr('ഏക്കറിന്', 'Per acre'), value: rupees(e.pricePerAcre)),
                AppSpacing.gapXs,
                AppButton.secondary(
                  label: tr('വില മാറ്റുക', 'Change price'),
                  icon: Icons.sell_outlined,
                  compact: true,
                  onPressed: () => _editPrice(context, e),
                ),
              ]),
            ),
          ),
        AppSpacing.gapMd,
        SectionHeader(title: tr('ഓപ്പറേറ്ററും ഗതാഗതവും', 'Operator & transport')),
        AppCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: AppSpacing.xs, runSpacing: AppSpacing.xs, children: [
              InfoTag(
                icon: p.operatorAvailable ? Icons.person_rounded : Icons.person_off_outlined,
                label: p.operatorAvailable ? tr('ഓപ്പറേറ്റർ ലഭ്യം', 'Operator available') : tr('ഓപ്പറേറ്റർ ഇല്ല', 'No operator'),
                positive: p.operatorAvailable,
              ),
              InfoTag(
                icon: p.transportAvailable ? Icons.local_shipping_rounded : Icons.no_transfer_outlined,
                label: p.transportAvailable ? tr('ഗതാഗതം ലഭ്യം', 'Transport available') : tr('ഗതാഗതം ഇല്ല', 'No transport'),
                positive: p.transportAvailable,
              ),
            ]),
            AppSpacing.gapSm,
            Text(
              tr('ഓപ്പറേറ്റർ / ഗതാഗത വിവരം മാറ്റാനുള്ള സൗകര്യം സെർവറിൽ ഇനിയും ഇല്ല.',
                  'Changing operator or transport status is not supported by the server yet.'),
              style: AppTypography.caption,
            ),
          ]),
        ),
        AppSpacing.gapLg,
        AppButton.secondary(label: tr('മറ്റൊരു ദാതാവായി മാറുക', 'Switch provider profile'), icon: Icons.swap_horiz_rounded, onPressed: onSwitch),
        AppSpacing.gapMd,
        InfoBanner(message: tr('പ്രദർശന ദാതാവ് ഡാറ്റ.', 'Demonstration provider data.')),
      ],
    );
  }
}
