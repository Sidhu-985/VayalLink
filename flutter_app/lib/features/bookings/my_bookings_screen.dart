import 'dart:async';

import 'package:flutter/material.dart';
import '../../app.dart';
import '../../config/app_state.dart';
import '../../config/constants.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/booking_card.dart';
import '../../core/widgets/primary_button.dart';
import '../../core/widgets/service_card.dart' show rupees;
import '../../core/widgets/skeleton.dart';
import '../../core/widgets/voice_header_button.dart';
import '../../l10n/strings.dart';
import '../../models/booking.dart';
import '../../services/tts_service.dart';
import 'booking_confirmation_screen.dart';

/// Screen 5 — My Bookings: Upcoming / Completed / Cancelled.
class MyBookingsScreen extends StatefulWidget {
  const MyBookingsScreen({super.key});

  @override
  State<MyBookingsScreen> createState() => _MyBookingsScreenState();
}

class _MyBookingsScreenState extends State<MyBookingsScreen> {
  MainShellState? _shell;
  List<BookingModel> _all = [];
  bool _loading = true;
  String? _error;

  static const _upcoming = {'pending', 'confirmed', 'in_progress'};
  static const _done = {'completed'};
  static const _cancelled = {'cancelled', 'rejected'};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_shell == null) {
      _shell = MainShell.of(context);
      _shell?.bookingsVersion.addListener(_load);
      _shell?.tab.addListener(_onTab);
      _load();
    }
  }

  /// While this tab is visible, quietly re-check every 20 s so a provider's
  /// accept/decline shows up (and is spoken) without push notifications.
  Timer? _poll;
  final Map<String, String> _lastStatus = {};

  void _onTab() {
    _poll?.cancel();
    if (_shell?.tab.value == MainShellState.bookings) {
      _load();
      _poll = Timer.periodic(const Duration(seconds: 20), (_) => _load(silent: true));
    }
  }

  void _announceChanges(List<BookingModel> fresh) {
    for (final b in fresh) {
      if (_lastStatus[b.id] != 'pending') continue;
      final provider = b.providerDisplay ?? tr('ദാതാവ്', 'The provider');
      String? msg;
      if (b.status == 'confirmed') {
        msg = tr('$provider ബുക്കിങ് സ്വീകരിച്ചു! ${dateName(b.date)} ${equipmentName(b.equipmentType)} ഉറപ്പായി.',
            '$provider accepted! Your ${equipmentName(b.equipmentType)} for ${dateName(b.date)} is confirmed.');
      } else if (b.status == 'rejected') {
        msg = tr('$provider ഈ അഭ്യർത്ഥന സ്വീകരിച്ചില്ല. മറ്റൊരു ദാതാവിനെ നോക്കാം.',
            "$provider couldn't take this request. Let's find another provider.");
      }
      if (msg != null) {
        _snack(msg);
        TtsService(AppState.instance.api).speak(msg);
      }
    }
    _lastStatus
      ..clear()
      ..addEntries(fresh.map((b) => MapEntry(b.id, b.status)));
  }

  @override
  void dispose() {
    _poll?.cancel();
    _shell?.bookingsVersion.removeListener(_load);
    _shell?.tab.removeListener(_onTab);
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (!mounted) return;
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final fresh = await AppState.instance.api.listBookings(farmerName: AppState.instance.farmerName);
      _announceChanges(fresh);
      _all = fresh;
      _error = null;
    } catch (e) {
      if (!silent) _error = '$e';
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<BookingModel> _where(Set<String> s) => _all.where((b) => s.contains(b.status)).toList();

  Future<void> _cancel(BookingModel b) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.event_busy_rounded, color: AppColors.error, size: 32),
        title: Text(tr('ബുക്കിങ് റദ്ദാക്കണോ?', 'Cancel this booking?')),
        content: Text(
          '${equipmentName(b.equipmentType)} · ${dateName(b.date)}\n${tr('നമ്പർ', 'Reference')}: ${b.id}\n\n'
          '${tr('ഇത് തിരിച്ചെടുക്കാനാവില്ല.', 'This cannot be undone.')}',
        ),
        actionsPadding: const EdgeInsets.fromLTRB(AppSpacing.md, 0, AppSpacing.md, AppSpacing.md),
        actions: [
          Column(
            children: [
              AppButton.destructive(
                label: tr('അതെ, റദ്ദാക്കുക', 'Yes, cancel booking'),
                icon: Icons.event_busy_rounded,
                onPressed: () => Navigator.pop(ctx, true),
              ),
              AppSpacing.gapXs,
              AppButton.secondary(
                label: tr('വേണ്ട, നിലനിർത്തുക', 'No, keep it'),
                onPressed: () => Navigator.pop(ctx, false),
              ),
            ],
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await AppState.instance.api.cancelBooking(b.id);
      _snack(tr('ബുക്കിങ് റദ്ദാക്കി.', 'Booking cancelled.'));
      TtsService(AppState.instance.api).speak(tr('ബുക്കിങ് റദ്ദാക്കി.', 'Your booking has been cancelled.'));
      _shell?.bookingsChanged();
    } catch (e) {
      _snack(tr('റദ്ദാക്കാനായില്ല: $e', 'Could not cancel: $e'));
    }
  }

  /// Reschedule = create the new slot first, then cancel the old booking
  /// (the backend has no in-place reschedule endpoint).
  Future<void> _rebook(BookingModel b, {required bool reschedule}) async {
    try {
      final provider = await AppState.instance.api.getProvider(b.providerId);
      if (!mounted) return;
      final booked = await Navigator.of(context).push<BookingModel>(MaterialPageRoute(
        builder: (_) => BookingConfirmationScreen(
          provider: provider,
          equipmentType: b.equipmentType,
          date: reschedule ? null : b.date,
          time: b.time,
          fieldSize: b.fieldSize,
          location: b.location,
          replacing: reschedule ? b : null,
        ),
      ));
      if (booked != null) _shell?.bookingsChanged();
    } catch (e) {
      _snack(tr('ദാതാവിന്റെ വിവരം ലഭിച്ചില്ല: $e', 'Could not load provider: $e'));
    }
  }

  void _listen(BookingModel b) {
    _snack(tr('വായിച്ചു കേൾപ്പിക്കുന്നു...', 'Reading booking aloud...'));
    TtsService(AppState.instance.api).speak(tr(
      'ബുക്കിങ് ${b.id}. ${equipmentName(b.equipmentType)}, ദാതാവ് ${b.providerDisplay}, ${dateName(b.date)} ${timeName(b.time)}. തുക ${b.price} രൂപ. നില: ${statusName(b.status)}.',
      'Booking ${b.id}. ${equipmentName(b.equipmentType)} from ${b.providerDisplay}, ${dateName(b.date)}, ${timeName(b.time)}. Estimated ${b.price} rupees. Status: ${statusName(b.status)}.',
    ));
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  @override
  Widget build(BuildContext context) {
    final up = _where(_upcoming), done = _where(_done), cancelled = _where(_cancelled);
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.md, 0),
                child: Row(children: [
                  Expanded(child: Text(tr('എന്റെ ബുക്കിങ്ങുകൾ', 'My Bookings'), style: AppTypography.h1)),
                  VoiceHeaderButton(onTap: () => _shell?.openVoice()),
                ]),
              ),
              if (!_loading && _error == null && up.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.xxs, AppSpacing.md, 0),
                  child: Text(
                    tr('${up.length} വരാനിരിക്കുന്നു · ആകെ ${rupees(up.fold(0, (a, b) => a + b.price))}',
                        '${up.length} upcoming · ${rupees(up.fold(0, (a, b) => a + b.price))} estimated'),
                    style: AppTypography.supporting,
                  ),
                ),
              AppSpacing.gapXs,
              TabBar(
                tabs: [
                  Tab(text: '${tr('വരാനുള്ളവ', 'Upcoming')} (${up.length})'),
                  Tab(text: '${tr('പൂർത്തിയായവ', 'Completed')} (${done.length})'),
                  Tab(text: '${tr('റദ്ദാക്കിയവ', 'Cancelled')} (${cancelled.length})'),
                ],
              ),
              Expanded(
                child: TabBarView(children: [
                  _list(up, 'upcoming'),
                  _list(done, 'completed'),
                  _list(cancelled, 'cancelled'),
                ]),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _list(List<BookingModel> items, String kind) {
    Widget child;
    if (_loading) {
      child = const SkeletonList();
    } else if (_error != null) {
      child = EmptyState(
        icon: Icons.cloud_off_rounded,
        title: tr('സെർവറുമായി ബന്ധമില്ല', "Couldn't reach the server"),
        message: tr('പ്രൊഫൈലിൽ സെർവർ വിലാസം പരിശോധിക്കുക.', 'Check the server address in Profile.'),
        actionLabel: tr('വീണ്ടും ശ്രമിക്കുക', 'Try again'),
        onAction: _load,
      );
    } else if (items.isEmpty) {
      child = EmptyState(
        icon: kind == 'upcoming' ? Icons.event_available_outlined : Icons.history_rounded,
        title: switch (kind) {
          'upcoming' => tr('വരാനിരിക്കുന്ന ബുക്കിങ്ങുകളില്ല', 'No upcoming bookings'),
          'completed' => tr('പൂർത്തിയായ ബുക്കിങ്ങുകളില്ല', 'No completed bookings yet'),
          _ => tr('റദ്ദാക്കിയ ബുക്കിങ്ങുകളില്ല', 'No cancelled bookings'),
        },
        message: kind == 'upcoming'
            ? tr('മൈക്കിൽ അമർത്തി ഒരു യന്ത്രം ബുക്ക് ചെയ്യാം.', 'Tap Speak to book machinery by voice.')
            : null,
        actionLabel: kind == 'upcoming' ? tr('സംസാരിച്ച് ബുക്ക് ചെയ്യുക', 'Book by voice') : null,
        actionIcon: Icons.mic_rounded,
        onAction: kind == 'upcoming' ? () => _shell?.openVoice() : null,
      );
    } else {
      return RefreshIndicator(
        color: AppColors.primary,
        onRefresh: _load,
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.md, AppSpacing.xl),
          itemCount: items.length,
          itemBuilder: (_, i) {
            final b = items[i];
            final active = _upcoming.contains(b.status);
            return BookingCard(
              key: ValueKey(b.id),
              booking: b,
              initiallyExpanded: i == 0 && kind == 'upcoming',
              onCancel: active ? () => _cancel(b) : null,
              onReschedule: active ? () => _rebook(b, reschedule: true) : null,
              onListen: () => _listen(b),
            );
          },
        ),
      );
    }
    return RefreshIndicator(
      color: AppColors.primary,
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(AppSpacing.md),
        children: [child],
      ),
    );
  }
}
