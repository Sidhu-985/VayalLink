import 'package:flutter/material.dart';
import '../../app.dart';
import '../../config/api_client.dart';
import '../../config/app_state.dart';
import '../../config/constants.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import '../../core/voice/voice_controller.dart';
import '../../core/widgets/booking_card.dart';
import '../../core/widgets/primary_button.dart';
import '../../core/widgets/service_card.dart';
import '../../core/widgets/status_chip.dart';
import '../../core/widgets/voice_button.dart';
import '../../core/widgets/weather_widgets.dart';
import '../../l10n/strings.dart';
import '../../models/booking.dart';
import '../../models/calendar_weather.dart';
import '../../models/intent.dart';
import '../../models/provider.dart';
import '../machinery_search/provider_details_sheet.dart';
import '../provider_dashboard/provider_dashboard_screen.dart';
import 'chat_widgets.dart';
import 'quick_reply.dart';
import 'request_editor_sheet.dart';

enum _Kind { text, summary, providers, cancelPrompt, statusList, booked, providerMode, weather, bookingChoice, reschedulePrompt, providerInfo, dateOptions }

/// "Which booking?" question: what we're choosing for, and the candidates.
class _ChoiceData {
  _ChoiceData(this.purpose, this.bookings, {this.newDate, this.newTime});
  final String purpose; // cancel | reschedule | status
  final List<BookingModel> bookings;
  final String? newDate; // reschedule: already-known target
  final String? newTime;
}

class _ReschedulePlan {
  _ReschedulePlan(this.booking, this.date, this.time);
  final BookingModel booking;
  final String date;
  final String? time;
}

class _Msg {
  _Msg.user(this.text, {this.confidence, this.typed = false})
      : user = true,
        kind = _Kind.text,
        data = null,
        tone = null;
  _Msg.assistant(this.text, {this.kind = _Kind.text, this.data, this.tone})
      : user = false,
        confidence = null,
        typed = false;

  final bool user;
  final String text;
  final double? confidence;
  final bool typed;
  final _Kind kind;
  final Object? data;
  final Color? tone;
}

/// Screen 2 — Voice Assistant. A conversation driven by the real backend:
/// `/api/stt` → `/api/intent` → `/api/providers/search` → `/api/bookings`.
/// Missing details are asked one at a time; nothing is booked without an
/// explicit confirmation.
class VoiceAssistantScreen extends StatefulWidget {
  const VoiceAssistantScreen({super.key, this.prefill, this.shell});
  final String? prefill;
  final MainShellState? shell;

  @override
  State<VoiceAssistantScreen> createState() => _VoiceAssistantScreenState();
}

class _VoiceAssistantScreenState extends State<VoiceAssistantScreen> {
  final _voice = VoiceController();
  final _scroll = ScrollController();
  final _textCtrl = TextEditingController();
  final _msgs = <_Msg>[];

  IntentResult? _draft; // booking request being assembled
  bool _awaitingConfirm = false;
  BookingModel? _pendingCancel;
  bool _thinking = false;

  /// Open "which booking?" question (several bookings matched).
  _ChoiceData? _choice;

  /// Reschedule: booking chosen, waiting for the new day.
  BookingModel? _rescheduleTarget;

  /// Reschedule: waiting for yes/no on "Move X to Y?".
  _ReschedulePlan? _pendingReschedule;

  /// Providers just offered; the farmer can pick one by voice.
  List<ProviderModel> _lastProviders = [];

  /// Free days just offered (ISO) after a day had nothing; picking one
  /// searches it directly, without another "is this correct?".
  List<String> _dateOptions = [];

  /// The field the assistant last asked for (sent to the AI as context).
  String? _lastAsked;
  bool _typing = false;


  @override
  void initState() {
    super.initState();
    _voice.addListener(_rebuild);
    _msgs.add(_Msg.assistant(tr(
      'നമസ്കാരം! ഏത് യന്ത്രം, എന്ന്, എവിടെ വേണം എന്ന് പറയൂ.',
      'Hello! Tell me which machine you need, when, and where.',
      'Namaskaram! Enthu yantram, eppol, evide venam ennu parayu.',
    )));
    if (widget.prefill != null && widget.prefill!.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _handleText(widget.prefill!.trim(), typed: true));
    }
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _voice.removeListener(_rebuild);
    _voice.stopSpeaking();
    _voice.dispose();
    _scroll.dispose();
    _textCtrl.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Conversation helpers
  // ---------------------------------------------------------------------------

  void _add(_Msg m) {
    setState(() => _msgs.add(m));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent + 200, duration: AppMotion.slow, curve: AppMotion.curve);
      }
    });
  }

  void _reply(String text,
      {_Kind kind = _Kind.text, Object? data, Color? tone, VoiceState after = VoiceState.idle, bool speak = true}) {
    _add(_Msg.assistant(text, kind: kind, data: data, tone: tone));
    if (speak) {
      _voice.speak(text, after: after);
    } else {
      _voice.setState(after);
    }
  }

  String get _location => _draft?.location ?? AppState.instance.defaultLocation;

  String _askFor(String field) {
    final s = Strings.current;
    return switch (field) {
      'equipment' => s.askEquipment,
      'date' => s.askDate,
      'time' => s.askTime,
      'field_size' || 'fieldSize' => s.askSize,
      'location' => s.askLocation,
      _ => s.askRepeat,
    };
  }

  String _readback(IntentResult d) => tr('ശരി. ', 'Got it. ') + _readbackCore(d);

  String _readbackCore(IntentResult d) {
    final size = (d.fieldSize ?? 0) > 0
        ? tr('${formatAcres(d.fieldSize!)} ഏക്കർ വയലിന് ', 'for ${acresLabel(d.fieldSize!)} ')
        : '';
    return tr(
      '${dateName(d.date)} ${timeName(d.time)} ${d.location}-ൽ $size${equipmentName(d.equipment)} വേണം. ഇത് ശരിയാണോ?',
      'You need a ${equipmentName(d.equipment).toLowerCase()} $size${_when(d)} in ${d.location}. Is this correct?',
    );
  }

  /// "tomorrow morning", "on Monday afternoon", "today".
  String _when(IntentResult d) {
    final relative = const {'today', 'tomorrow', 'day_after_tomorrow'}.contains(d.date);
    final day = relative ? dateName(d.date).toLowerCase() : 'on ${dateName(d.date)}';
    final t = d.time == null || d.time == 'any' ? '' : ' ${timeName(d.time).toLowerCase()}';
    return '$day$t';
  }

  /// Weather advice for the draft's date/place/machine; null if unknown or slow.
  Future<WeatherAdvice?> _weatherFor(IntentResult d) async {
    final iso = d.dateIso ?? isoForDateKey(d.date);
    if (iso == null) return null;
    try {
      return await AppState.instance.api
          .weatherAdvice(date: iso, district: d.location ?? AppState.instance.defaultLocation, equipment: d.equipment)
          .timeout(const Duration(seconds: 3));
    } catch (_) {
      return null;
    }
  }

  void _switchDate(String iso) {
    final d = _draft;
    if (d == null) return;
    final updated = IntentResult(
      action: d.action, equipment: d.equipment, date: iso, time: d.time, fieldSize: d.fieldSize,
      location: d.location, pricePerHour: d.pricePerHour, confidence: d.confidence,
      missingFields: d.missingFields, rawText: d.rawText, engine: d.engine, dateIso: iso,
    );
    setState(() {
      _draft = updated;
      _awaitingConfirm = true;
    });
    _reply(_readback(updated), kind: _Kind.summary, data: updated, after: VoiceState.confirmation);
  }

  // ---------------------------------------------------------------------------
  // Input
  // ---------------------------------------------------------------------------

  Future<void> _onMicTap() async {
    switch (_voice.state) {
      case VoiceState.listening:
        await _finishListening();
      case VoiceState.speaking:
        await _voice.stopSpeaking();
      case VoiceState.processing:
        return;
      default:
        try {
          setState(() => _typing = false);
          await _voice.startListening();
        } on VoiceUnavailable catch (e) {
          _reply(e.message, tone: AppColors.warning, after: VoiceState.idle, speak: false);
          setState(() => _typing = true); // offer the keyboard straight away
        } catch (e) {
          _reply(tr('മൈക്ക് തുടങ്ങാനായില്ല: $e', 'Could not start the microphone: $e'),
              tone: AppColors.error, after: VoiceState.error, speak: false);
        }
    }
  }

  Future<void> _finishListening() async {
    try {
      final r = await _voice.stopListening();
      if (r == null || r.text.trim().isEmpty || r.error != null) {
        _reply(Strings.current.askRepeat, tone: AppColors.error, after: VoiceState.error);
        return;
      }
      if (r.isUnclear) {
        _add(_Msg.user(r.text, confidence: r.confidence));
        _reply(Strings.current.lowConfidence, tone: AppColors.warning, after: VoiceState.error);
        return;
      }
      await _handleText(r.text, confidence: r.confidence);
    } on VoiceUnavailable catch (e) {
      _reply(e.message, tone: AppColors.warning, after: VoiceState.idle, speak: false);
      setState(() => _typing = true);
    } catch (e) {
      _reply(_networkError(e), tone: AppColors.error, after: VoiceState.error, speak: false);
    }
  }

  void _submitTyped() {
    final t = _textCtrl.text.trim();
    if (t.isEmpty) return;
    _textCtrl.clear();
    _handleText(t, typed: true);
  }

  String _networkError(Object e) => tr(
        'സെർവറുമായി ബന്ധിപ്പിക്കാനായില്ല. ഇന്റർനെറ്റ് പരിശോധിച്ച് വീണ്ടും ശ്രമിക്കുക.',
        "I couldn't reach the VayalLink server. Please check your connection and try again.",
      );

  Future<void> _handleText(String text, {double? confidence, bool typed = false}) async {
    _add(_Msg.user(text, confidence: confidence, typed: typed));

    // Quick yes / no answers to an open question.
    final quick = classifyQuickReply(text);
    if (_pendingCancel != null) {
      if (quick == QuickReply.yes) return _doCancel();
      // Anything else ends the cancel question, so a later unrelated "yes"
      // can never cancel this booking.
      final kept = _pendingCancel!;
      setState(() => _pendingCancel = null);
      if (quick == QuickReply.no) {
        _reply(tr('ശരി, ബുക്കിങ് ${kept.id} റദ്ദാക്കിയില്ല.', 'Okay, booking ${kept.id} is kept.'));
        return;
      }
    }
    if (_pendingReschedule != null) {
      if (quick == QuickReply.yes) return _doReschedule();
      final plan = _pendingReschedule!;
      setState(() => _pendingReschedule = null);
      if (quick == QuickReply.no) {
        _reply(tr('ശരി, ബുക്കിങ് ${plan.booking.id} മാറ്റിയില്ല.', 'Okay, booking ${plan.booking.id} stays as it is.'));
        return;
      }
    }
    if (_choice != null) {
      if (quick == QuickReply.no) {
        setState(() => _choice = null);
        _reply(tr('ശരി, ഒന്നും മാറ്റിയില്ല.', 'Okay, nothing was changed.'));
        return;
      }
      final picked = await _pickBooking(text, _choice!.bookings);
      if (picked != null) {
        final c = _choice!;
        setState(() => _choice = null);
        return _onBookingChosen(c, picked);
      }
      // Not a clear choice: it may be a new request; _dispatch decides.
    }
    if (_dateOptions.isNotEmpty && _draft != null && quick == QuickReply.other) {
      final picked = await _pickOfferedDate(text);
      if (picked != null) return _searchOfferedDate(picked);
    }
    if (_lastProviders.isNotEmpty && _draft != null && !_awaitingConfirm) {
      ProviderModel? chosen;
      if (quick == QuickReply.yes) {
        chosen = _lastProviders.first; // "yes" to the list = the nearest one
      } else if (quick == QuickReply.other) {
        chosen = await _pickProvider(text, _lastProviders);
      }
      if (chosen != null) return _book(chosen);
    }
    if (_awaitingConfirm && quick == QuickReply.yes) return _confirmRequest();
    if (_awaitingConfirm && quick == QuickReply.no) {
      _reply(tr('ശരി. എന്താണ് മാറ്റേണ്ടത്? വീണ്ടും പറയാം, അല്ലെങ്കിൽ "തിരുത്തുക" അമർത്താം.',
          'Okay. What should I change? Say it again, or tap Edit.'));
      return;
    }

    setState(() => _thinking = true);
    _voice.setState(VoiceState.processing);
    try {
      final d = _draft;
      final intent = await AppState.instance.api.extractIntent(
        text,
        AppState.instance.lang.code,
        context: d == null
            ? null
            : {
                'draft': {
                  'equipment': d.equipment,
                  'date': d.date,
                  'time': d.time,
                  'field_size': d.fieldSize,
                  'location': d.location,
                },
                if (_lastAsked != null) 'last_question': _lastAsked,
              },
      );
      await _dispatch(intent);
    } catch (e) {
      _reply(_networkError(e), tone: AppColors.error, after: VoiceState.error, speak: false);
    } finally {
      if (mounted) setState(() => _thinking = false);
    }
  }

  Future<void> _dispatch(IntentResult intent) async {
    final isManage = intent.isCancel || intent.isStatus || intent.isReschedule;
    if (_choice != null && !isManage && !intent.isBook && intent.equipment == null) {
      _reply(tr('ഏത് ബുക്കിങ് എന്ന് മനസ്സിലായില്ല. യന്ത്രമോ ദിവസമോ പറയൂ, അല്ലെങ്കിൽ ലിസ്റ്റിൽ തൊടൂ.',
          "I couldn't tell which booking you mean. Say the machine or the day, or tap it in the list."));
      return;
    }
    if (_choice != null) setState(() => _choice = null); // a new request replaces the question

    // Answer to "which day should I move it to?"
    if (_rescheduleTarget != null && !isManage && intent.equipment == null &&
        (intent.date != null || intent.time != null)) {
      final b = _rescheduleTarget!;
      setState(() => _rescheduleTarget = null);
      _lastAsked = null;
      final date = intent.dateIso ?? isoForDateKey(intent.date) ?? b.serviceDate!;
      return _askRescheduleConfirm(b, date, intent.time ?? b.time);
    }
    if (isManage) setState(() => _rescheduleTarget = null);

    if (intent.isStatus) return _showStatus(intent);
    if (intent.isCancel) return _startCancel(intent);
    if (intent.isReschedule) return _startReschedule(intent);
    if (intent.isProviderInfo && intent.providerId != null) return _showProvider(intent);
    if (intent.isFindDates) {
      final base = _draft;
      final d = (base == null ? intent : base.mergedWith(intent)).copyWith(
        action: 'book',
        location: (base?.location ?? intent.location) ?? AppState.instance.defaultLocation,
      );
      if (d.equipment == null) {
        setState(() => _draft = d);
        _lastAsked = 'equipment';
        _reply(Strings.current.askEquipment, kind: _Kind.summary, data: d);
        return;
      }
      setState(() => _draft = d);
      return _offerOtherDates(d, from: intent.rangeStart, to: intent.rangeEnd);
    }
    if (_dateOptions.isNotEmpty && _draft != null && !isManage && intent.date != null &&
        (intent.equipment == null || intent.equipment == _draft!.equipment)) {
      var iso = intent.dateIso ?? isoForDateKey(intent.date) ?? intent.date!;
      if (!_dateOptions.contains(iso)) {
        // "Tuesday" after offering a week means that week's Tuesday.
        final wd = DateTime.tryParse(iso)?.weekday;
        final same = _dateOptions.where((o) => DateTime.tryParse(o)?.weekday == wd);
        if (wd != null && same.isNotEmpty) iso = same.first;
      }
      return _searchOfferedDate(iso, time: intent.time);
    }
    if (intent.isChat) return _chat(intent.rawText);
    if (intent.isAddAvailability) {
      _reply(
        tr('ലഭ്യത അറിയിക്കുന്നത് ദാതാവ് മോഡിലാണ്.', 'Announcing availability is done in Provider mode.'),
        kind: _Kind.providerMode,
      );
      return;
    }

    if (intent.unsupportedEquipment != null && intent.equipment == null) {
      final name = intent.unsupportedEquipment!.toUpperCase();
      _reply(tr(
        '$name ഇപ്പോൾ വയൽലിങ്കിൽ ലഭ്യമല്ല. ട്രാക്ടർ, പവർ ടില്ലർ, ഹാർവെസ്റ്റർ, പമ്പ്, സ്പ്രേയർ എന്നിവ ബുക്ക് ചെയ്യാം.',
        '$name is not available on VayalLink yet. You can book a tractor, power tiller, harvester, pump or sprayer.',
      ));
      return;
    }

    final continuing = _draft != null && (intent.action == null || intent.isBook);
    if (intent.isBook || intent.equipment != null || continuing) {
      // Follow-up answers ("tomorrow", "Palakkad") fill the open draft's gaps.
      var d = continuing ? _draft!.mergedWith(intent) : intent;
      d = d.copyWith(action: 'book', location: d.location ?? AppState.instance.defaultLocation);
      // Answer to "Is this correct?" that changes nothing ("yes, just book
      // it, thanks"): that's a yes, not a reason to read the same summary again.
      if (_awaitingConfirm && continuing && _sameRequest(_draft!, d)) return _confirmRequest();
      setState(() {
        _draft = d;
        _awaitingConfirm = false;
        _pendingCancel = null;
        _lastProviders = [];
      });
      final missing = [if (d.equipment == null) 'equipment', if (d.date == null) 'date'];
      if (missing.isNotEmpty) {
        _lastAsked = missing.first;
        _reply(_askFor(missing.first), kind: _Kind.summary, data: d);
        return;
      }
      _lastAsked = null;
      setState(() => _awaitingConfirm = true);
      // Weather check before the read-back, so the warning is part of what's
      // spoken (one reply, not two overlapping ones). Never blocks for long.
      final advice = await _weatherFor(d);
      final warn = advice != null && advice.isWarning;
      final note = warn ? ' ${tr(advice.messageMl ?? advice.messageEn ?? '', advice.messageEn ?? advice.messageMl ?? '')}' : '';
      _reply(_readback(d) + note, kind: _Kind.summary, data: d, after: VoiceState.confirmation);
      if (warn) _add(_Msg.assistant('', kind: _Kind.weather, data: advice));
      return;
    }

    // Nothing actionable recognised: answer like a person would instead of
    // "I didn't understand".
    return _chat(intent.rawText);
  }

  // ---------------------------------------------------------------------------
  // Booking flow
  // ---------------------------------------------------------------------------

  Future<void> _edit() async {
    final d = _draft;
    if (d == null) return;
    final updated = await showRequestEditor(context, d);
    if (updated == null || !mounted) return;
    setState(() {
      _draft = updated;
      _awaitingConfirm = updated.equipment != null && updated.date != null;
    });
    _reply(
      _awaitingConfirm ? _readback(updated) : _askFor(updated.equipment == null ? 'equipment' : 'date'),
      kind: _Kind.summary,
      data: updated,
      after: _awaitingConfirm ? VoiceState.confirmation : VoiceState.idle,
    );
  }

  static bool _sameRequest(IntentResult a, IntentResult b) =>
      a.equipment == b.equipment &&
      (a.dateIso ?? a.date) == (b.dateIso ?? b.date) &&
      a.time == b.time &&
      a.fieldSize == b.fieldSize &&
      a.location == b.location;

  Future<void> _confirmRequest() async {
    final d = _draft;
    if (d == null || d.equipment == null) return;
    setState(() {
      _awaitingConfirm = false;
      _thinking = true;
    });
    _voice.setState(VoiceState.processing);
    final api = AppState.instance.api;
    if (d.providerId != null) {
      final handled = await _bookNamedProvider(d);
      if (mounted) setState(() => _thinking = false);
      if (handled) return;
    }
    try {
      // A specific time was asked for: only show providers free in that slot
      // (nearest first). No time given: anyone with a free slot that day.
      final slot = d.time;
      List<ProviderModel> results;
      if (slot != null) {
        results = await api.searchSlot(
            equipment: d.equipment!, date: d.dateIso ?? d.date!, time: slot,
            near: d.location, fieldSize: d.fieldSize, limit: 3);
      } else {
        results = await api.searchProviders(equipment: d.equipment, location: d.location, date: d.date, limit: 3);
        if (results.isEmpty) {
          results = await api.searchProviders(equipment: d.equipment, date: d.date, limit: 5);
        }
      }
      final widened = results.isNotEmpty && d.location != null && results.every((p) => p.location != d.location);
      if (!mounted) return;
      if (results.isEmpty) {
        setState(() => _awaitingConfirm = false);
        await _offerOtherDates(d, requestedEmpty: true);
        return;
      }
      final first = results.first;
      final price = first.equipmentOfType(d.equipment!).priceFor(fieldSize: d.fieldSize);
      final lead = widened
          ? tr('${d.location}-ൽ ഇല്ല, പക്ഷേ മറ്റ് ജില്ലകളിൽ ${results.length} എണ്ണം ലഭ്യമാണ്. ',
              'None in ${d.location}, but ${results.length} are available nearby. ')
          : '';
      _reply(
        lead +
            tr(
              'ഏറ്റവും അടുത്തത് ${first.distanceKm.toStringAsFixed(1)} കി.മീ. അകലെയാണ്, ഏകദേശം $price രൂപ. ദാതാവിന്റെ പേരോ "ആദ്യത്തേത്" എന്നോ പറയൂ, അല്ലെങ്കിൽ ബുക്ക് അമർത്തൂ.',
              'The nearest is ${first.distanceKm.toStringAsFixed(1)} km away, about ${rupees(price)}. Say the provider\'s name or "the first one", or tap Book.',
            ),
        kind: _Kind.providers,
        data: results,
      );
      setState(() => _lastProviders = results);
    } catch (e) {
      _reply(_networkError(e), tone: AppColors.error, after: VoiceState.error, speak: false);
    } finally {
      if (mounted) setState(() => _thinking = false);
    }
  }

  Future<void> _book(ProviderModel p) async {
    final d = _draft;
    if (d == null) return;
    await _voice.stopSpeaking();
    if (!mounted) return;
    final booked = await startBooking(
      context,
      p,
      equipmentType: d.equipment,
      date: d.date,
      time: d.time,
      fieldSize: d.fieldSize,
      location: d.location,
      shell: widget.shell,
    );
    if (booked != null && mounted) {
      setState(() {
        _draft = null;
        _lastProviders = [];
      });
      _reply(
        booked.isPending
            ? tr('അഭ്യർത്ഥന ${booked.providerDisplay ?? 'ദാതാവിന്'} അയച്ചു. അവർ സ്വീകരിക്കുമ്പോൾ "എന്റെ ബുക്കിങ്ങുകൾ"-ൽ കാണാം. മറ്റെന്തെങ്കിലും വേണോ?',
                'Request sent to ${booked.providerDisplay ?? 'the provider'}. You will see it in My Bookings once they accept. Anything else?')
            : tr('ബുക്കിങ് പൂർത്തിയായി! "എന്റെ ബുക്കിങ്ങുകൾ"-ൽ കാണാം. മറ്റെന്തെങ്കിലും വേണോ?',
                'Your booking is done! You can see it in My Bookings. Anything else?'),
        kind: _Kind.booked,
        speak: false,
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Status & cancel
  // ---------------------------------------------------------------------------

  // --- other dates ----------------------------------------------------------

  static String _isoOf(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// When the requested day has nothing (or the farmer asks for other days):
  /// say why if we can, then offer the free days of that week (or the range
  /// they asked for) as tappable chips with the nearest provider.
  Future<void> _offerOtherDates(IntentResult d, {String? from, String? to, bool requestedEmpty = false}) async {
    setState(() => _thinking = true);
    try {
      final api = AppState.instance.api;
      final today = DateTime.now();
      final todayD = DateTime(today.year, today.month, today.day);
      final requested = d.dateIso ?? isoForDateKey(d.date);
      final base = DateTime.tryParse(requested ?? '') ?? todayD;
      var start = DateTime.tryParse(from ?? '') ?? base.subtract(Duration(days: base.weekday - 1)); // Monday
      var end = DateTime.tryParse(to ?? '') ?? start.add(const Duration(days: 6));                  // Sunday
      if (start.isBefore(todayD)) start = todayD;
      if (end.isBefore(start)) end = start.add(const Duration(days: 6));

      Future<List<({String date, int free, String? nearestName, double? nearestKm, int? nearestPrice})>> look(
              DateTime a, DateTime b) async =>
          (await api.availableDates(
                  equipment: d.equipment!, from: _isoOf(a), to: _isoOf(b), time: d.time,
                  near: d.location, fieldSize: d.fieldSize))
              .where((x) => x.free > 0 && x.date != requested)
              .toList();

      var free = await look(start, end);
      var widened = false;
      if (free.isEmpty) {
        // Nothing that week: look at the next two weeks instead of giving up.
        final a = end.add(const Duration(days: 1));
        free = await look(a, a.add(const Duration(days: 13)));
        widened = true;
      }
      if (!mounted) return;

      final machine = equipmentName(d.equipment);
      var lead = '';
      if (requestedEmpty && requested != null) {
        final isSunday = DateTime.tryParse(requested)?.weekday == DateTime.sunday;
        lead = isSunday
            ? tr('${dateName(requested)} ഞായറാഴ്ചയാണ്; മിക്ക ഉടമകളും അന്ന് ജോലി ചെയ്യില്ല. ',
                '${dateName(requested)} is a Sunday, and most owners don\'t work that day. ')
            : tr('${dateName(requested)}${d.time != null ? ' ${timeName(d.time)}' : ''} $machine ഒഴിവില്ല. ',
                'No $machine is free on ${dateName(requested)}${d.time != null ? ', ${timeName(d.time).toLowerCase()}' : ''}. ');
      }
      if (free.isEmpty) {
        _reply(lead + tr('അടുത്ത മൂന്ന് ആഴ്ചയിലും ഒഴിവില്ല. മറ്റൊരു യന്ത്രമോ സ്ഥലമോ നോക്കട്ടെ?',
            "I couldn't find a free $machine in the next three weeks either. Shall I try another machine or place?"),
            tone: AppColors.warning);
        return;
      }
      final spoken = free.take(3).map((x) {
        final who = x.nearestName == null ? '' : tr(' (${x.nearestName})', ' (${x.nearestName})');
        return '${dateName(x.date)}$who';
      }).join(', ');
      final scope = widened
          ? tr('ആ ആഴ്ച ഒഴിവില്ല. അടുത്ത ആഴ്ചകളിൽ ഒഴിവുള്ളത്: ', 'Nothing that week. The next free days are ')
          : tr('ഒഴിവുള്ള ദിവസങ്ങൾ: ', 'Free days: ');
      _reply(
        '$lead$scope$spoken${free.length > 3 ? tr(', പിന്നെ മറ്റ് ദിവസങ്ങളും', ', and more') : ''}. '
        '${tr('ഏത് ദിവസം വേണം?', 'Which day suits you?')}',
        kind: _Kind.dateOptions,
        data: free,
      );
      setState(() => _dateOptions = [for (final x in free) x.date]);
      _lastAsked = 'date';
    } catch (e) {
      _reply(_networkError(e), tone: AppColors.error, after: VoiceState.error, speak: false);
    } finally {
      if (mounted) setState(() => _thinking = false);
    }
  }

  /// "Tuesday", "the 22nd", "the first one", "Christmas" -> one of the
  /// offered days (labels carry English and Malayalam weekday names).
  Future<String?> _pickOfferedDate(String text) async {
    const en = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
    const ml = ['തിങ്കൾ', 'ചൊവ്വ', 'ബുധൻ', 'വ്യാഴം', 'വെള്ളി', 'ശനി', 'ഞായർ'];
    const months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September',
        'October', 'November', 'December'];
    setState(() => _thinking = true);
    try {
      return await AppState.instance.api.pickOption(text, [
        for (final iso in _dateOptions)
          if (DateTime.tryParse(iso) case final d?)
            (id: iso, label: '${en[d.weekday - 1]} ${ml[d.weekday - 1]} ${d.day} ${months[d.month - 1]} $iso'),
      ], kind: 'date');
    } catch (_) {
      return null;
    } finally {
      if (mounted) setState(() => _thinking = false);
    }
  }

  /// The farmer picked one of the offered days: search it right away.
  Future<void> _searchOfferedDate(String iso, {String? time}) async {
    final d = _draft;
    if (d == null) return;
    setState(() {
      _draft = d.copyWith(date: iso, time: time);
      _dateOptions = [];
      _awaitingConfirm = false;
    });
    _lastAsked = null;
    await _confirmRequest();
  }

  // --- conversation ---------------------------------------------------------

  /// Recent turns for the AI, so replies follow the conversation.
  List<Map<String, String>> _history() => [
        for (final m in _msgs.where((m) => m.text.trim().isNotEmpty).toList().reversed.take(6).toList().reversed)
          {'role': m.user ? 'farmer' : 'assistant', 'text': m.text},
      ];

  Map<String, dynamic>? _draftJson() {
    final d = _draft;
    if (d == null) return null;
    return {
      'equipment': d.equipment,
      'date': d.dateIso ?? isoForDateKey(d.date) ?? d.date,
      'time': d.time,
      'field_size': d.fieldSize,
      'location': d.location,
    };
  }

  /// A natural, grounded reply for anything that isn't a booking action:
  /// discounts, "too expensive", thanks, questions about the app.
  Future<void> _chat(String text) async {
    setState(() => _thinking = true);
    try {
      final r = await AppState.instance.api.assistantReply(
        text: text,
        lang: AppState.instance.lang.code,
        district: _draft?.location ?? AppState.instance.defaultLocation,
        draft: _draftJson(),
        history: _history(),
      );
      if (!mounted) return;
      final reply = r.reply.trim().isEmpty ? Strings.current.askRepeat : r.reply;
      if (r.showProviderId != null) {
        try {
          final p = await AppState.instance.api.getProvider(r.showProviderId!);
          if (!mounted) return;
          _reply(reply, kind: _Kind.providerInfo, data: p);
          if (_draft != null) setState(() => _lastProviders = [p]);
          return;
        } catch (_) {/* fall through to a plain reply */}
      }
      _reply(reply);
    } catch (e) {
      _reply(tr('ക്ഷമിക്കണം, ഇപ്പോൾ മറുപടി നൽകാനായില്ല. യന്ത്രം, ദിവസം, സ്ഥലം എന്നിവ പറഞ്ഞാൽ ബുക്ക് ചെയ്യാൻ സഹായിക്കാം.',
          "Sorry, I couldn't answer that just now. Tell me the machine, the day and the place, and I'll help you book."));
    } finally {
      if (mounted) setState(() => _thinking = false);
    }
  }

  /// "Ramesh" / "what does Joy have?": that provider's machines, rates and
  /// free days, with Book on the card. Follow-ups ("Monday", "yes") book it.
  Future<void> _showProvider(IntentResult intent) async {
    setState(() => _thinking = true);
    try {
      final p = await AppState.instance.api.getProvider(intent.providerId!);
      if (!mounted) return;
      final machines = p.equipment;
      final asked = intent.equipment;
      final has = asked == null || machines.any((e) => e.type == asked);
      final eq = asked != null && has ? p.equipmentOfType(asked) : (machines.isNotEmpty ? machines.first : null);
      final free = orderedSlots(p).take(4).map(dateName).join(', ');
      final where = '${p.location}, ${p.distanceKm.toStringAsFixed(1)} km';
      final extras = [
        p.operatorAvailable ? tr('ഓപ്പറേറ്റർ ഉണ്ട്', 'operator included') : tr('ഓപ്പറേറ്റർ ഇല്ല', 'no operator'),
        p.transportAvailable ? tr('ഗതാഗതവും ഉണ്ട്', 'transport available') : tr('ഗതാഗതം ഇല്ല', 'no transport'),
      ].join(', ');
      final String text;
      if (!has) {
        text = tr(
          '${providerDisplayName(p)}-ന് ${equipmentName(asked)} ഇല്ല. അവരുടെ പക്കൽ ${machines.map((e) => equipmentName(e.type)).join(', ')} ഉണ്ട്. ${equipmentName(asked)} ഉള്ള മറ്റ് ദാതാക്കളെ കാണിക്കട്ടെ?',
          "${p.nameEn} doesn't have a ${equipmentName(asked).toLowerCase()}. They have ${machines.map((e) => equipmentName(e.type).toLowerCase()).join(', ')}. Shall I find someone else with a ${equipmentName(asked).toLowerCase()}?",
        );
      } else if (eq == null) {
        text = tr('${providerDisplayName(p)}-ന്റെ വിവരം ഇതാ.', "Here are ${p.nameEn}'s details.");
      } else {
        final more = machines.length > 1
            ? tr(' ${machines.length} തരം യന്ത്രങ്ങൾ ഉണ്ട്.', ' They have ${machines.length} kinds of machines.')
            : '';
        text = tr(
          '${providerDisplayName(p)} ($where): ${equipmentName(eq.type)} മണിക്കൂറിന് ${rupees(eq.pricePerHour)}, ഏക്കറിന് ${rupees(eq.pricePerAcre)}. $extras.$more ${free.isEmpty ? 'ഈ ആഴ്ച ഒഴിവില്ല.' : 'ഒഴിവുള്ള ദിവസങ്ങൾ: $free.'} ഏത് ദിവസം വേണം?',
          '${p.nameEn} ($where) has a ${equipmentName(eq.type).toLowerCase()} at ${rupees(eq.pricePerHour)} an hour or ${rupees(eq.pricePerAcre)} per acre, $extras.$more ${free.isEmpty ? 'No free days this week.' : 'Free on $free.'} Which day would you like?',
        );
      }
      _reply(text, kind: _Kind.providerInfo, data: p);
      if (has && eq != null) {
        // Start a draft with this provider so "Monday morning" or "yes" books it.
        setState(() {
          _draft = IntentResult(
            action: 'book', equipment: eq.type, providerId: p.id,
            location: intent.location ?? AppState.instance.defaultLocation,
            date: intent.date, dateIso: intent.dateIso, time: intent.time, fieldSize: intent.fieldSize,
            confidence: intent.confidence, missingFields: const [], rawText: intent.rawText, engine: intent.engine,
          );
          _lastProviders = [p];
          _awaitingConfirm = false;
        });
        _lastAsked = intent.date == null ? 'date' : null;
      } else if (!has) {
        setState(() => _draft = IntentResult(
              action: 'book', equipment: asked, location: AppState.instance.defaultLocation,
              confidence: intent.confidence, missingFields: const ['date'], rawText: intent.rawText, engine: intent.engine,
            ));
        _lastAsked = 'date';
      }
    } catch (e) {
      _reply(_networkError(e), tone: AppColors.error, after: VoiceState.error, speak: false);
    } finally {
      if (mounted) setState(() => _thinking = false);
    }
  }

  /// Booking request that names a provider: check that provider's day first.
  /// Returns false to fall back to the normal search (provider not free).
  Future<bool> _bookNamedProvider(IntentResult d) async {
    try {
      final api = AppState.instance.api;
      final p = await api.getProvider(d.providerId!);
      final offers = d.equipment == null || p.equipment.any((e) => e.type == d.equipment);
      final iso = d.dateIso ?? isoForDateKey(d.date);
      var freeThatDay = true;
      if (offers && iso != null) {
        final days = await api.providerCalendar(p.id, d.equipment ?? p.equipment.first.type, from: iso, to: iso);
        final day = days.isEmpty ? null : days.first;
        freeThatDay = day != null && day.selectable &&
            (d.time == null || d.time == 'any' || (day.slots[d.time]?.bookable ?? false));
      }
      if (!mounted) return true;
      if (offers && freeThatDay) {
        await _book(p);
        return true;
      }
      final next = orderedSlots(p).take(3).map(dateName).join(', ');
      _reply(
        offers
            ? tr('${providerDisplayName(p)} ആ സമയത്ത് ഒഴിവില്ല.${next.isEmpty ? '' : ' അവർക്ക് ഒഴിവുള്ളത്: $next.'} മറ്റ് ദാതാക്കളെ നോക്കാം.',
                "${p.nameEn} isn't free then.${next.isEmpty ? '' : ' They are free on $next.'} Here are other providers.")
            : tr('${providerDisplayName(p)}-ന് ${equipmentName(d.equipment)} ഇല്ല. മറ്റ് ദാതാക്കളെ നോക്കാം.',
                "${p.nameEn} doesn't have a ${equipmentName(d.equipment).toLowerCase()}. Here are other providers."),
        tone: AppColors.warning,
        kind: offers ? _Kind.providerInfo : _Kind.text,
        data: offers ? p : null,
      );
      setState(() => _draft = d.copyWith()); // keep the request, search everyone below
      return false;
    } catch (_) {
      return false;
    }
  }

  // --- finding the booking the farmer means ------------------------------------

  /// One line per booking, in both languages, so the AI picker can match
  /// "the harvester", "Monday's", "Ramesh" or the reference.
  String _bookingLabel(BookingModel b) {
    const en = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
    const ml = ['തിങ്കൾ', 'ചൊവ്വ', 'ബുധൻ', 'വ്യാഴം', 'വെള്ളി', 'ശനി', 'ഞായർ'];
    final d = DateTime.tryParse(b.serviceDate ?? '');
    final day = d == null ? '' : '${en[d.weekday - 1]} ${ml[d.weekday - 1]} ${b.serviceDate}';
    return [b.id, b.equipmentLabel, day, b.date ?? '', timeLabels[b.time ?? 'any'] ?? '', b.providerName ?? '', b.providerNameEn ?? '',
            statusLabels[b.status] ?? b.status]
        .where((x) => x.isNotEmpty)
        .join(' · ');
  }

  String _describe(BookingModel b) =>
      tr('${equipmentName(b.equipmentType)} (${dateName(b.date)} ${timeName(b.time)}, ${b.id})',
          '${equipmentName(b.equipmentType)} (${dateName(b.date)} ${timeName(b.time).toLowerCase()}, ${b.id})');

  Future<BookingModel?> _pickBooking(String text, List<BookingModel> options) async {
    setState(() => _thinking = true);
    try {
      final id = await AppState.instance.api.pickOption(
          text, [for (final b in options) (id: b.id, label: _bookingLabel(b))], kind: 'booking');
      return id == null ? null : options.firstWhere((b) => b.id == id);
    } catch (_) {
      return null;
    } finally {
      if (mounted) setState(() => _thinking = false);
    }
  }

  Future<ProviderModel?> _pickProvider(String text, List<ProviderModel> options) async {
    setState(() => _thinking = true);
    try {
      final id = await AppState.instance.api.pickOption(text, [
        for (final p in options)
          (id: p.id, label: '${p.name} · ${p.nameEn} · ${p.location} · ${p.distanceKm.toStringAsFixed(1)} km'),
      ], kind: 'provider');
      return id == null ? null : options.firstWhere((p) => p.id == id);
    } catch (_) {
      return null;
    } finally {
      if (mounted) setState(() => _thinking = false);
    }
  }

  /// The farmer's bookings narrowed down by what they said (machine, day,
  /// time). `filtered` says whether anything narrowed the list.
  Future<({List<BookingModel> all, List<BookingModel> matches, bool filtered})> _matching(
      IntentResult intent, {bool forReschedule = false}) async {
    final list = await AppState.instance.api.listBookings(farmerName: AppState.instance.farmerName);
    final all = list
        .where((b) => forReschedule ? (b.status == 'pending' || b.status == 'confirmed') : b.isActive)
        .toList()
      ..sort((a, b) => '${a.serviceDate}${a.time}'.compareTo('${b.serviceDate}${b.time}'));
    final wantDate = forReschedule ? intent.bookingDate : (intent.dateIso ?? isoForDateKey(intent.date));
    final wantTime = (!forReschedule && intent.time != null && intent.time != 'any') ? intent.time : null;
    final filtered = intent.equipment != null || wantDate != null || wantTime != null;
    final matches = all
        .where((b) =>
            (intent.equipment == null || b.equipmentType == intent.equipment) &&
            (wantDate == null || b.serviceDate == wantDate) &&
            (wantTime == null || b.time == wantTime))
        .toList();
    return (all: all, matches: matches, filtered: filtered);
  }

  void _askWhich(String purpose, List<BookingModel> list, {String lead = '', String? newDate, String? newTime}) {
    final c = _ChoiceData(purpose, list, newDate: newDate, newTime: newTime);
    setState(() => _choice = c);
    final verb = switch (purpose) {
      'cancel' => (tr('റദ്ദാക്കേണ്ടത്', 'cancel')),
      'reschedule' => (tr('മാറ്റേണ്ടത്', 'move')),
      _ => (tr('നോക്കേണ്ടത്', 'check')),
    };
    _reply(
      lead +
          tr('ഇവയിൽ ഏതാണ് $verb? യന്ത്രമോ ദിവസമോ പറയൂ (ഉദാ: "ഹാർവെസ്റ്റർ", "തിങ്കളാഴ്ചത്തേത്", "രണ്ടാമത്തേത്"), അല്ലെങ്കിൽ താഴെ തൊടൂ.',
              'Which of these should I $verb? Say the machine or the day ("the harvester", "Monday\'s", "the second one"), or tap it below.'),
      kind: _Kind.bookingChoice,
      data: c,
      after: VoiceState.confirmation,
    );
  }

  Future<void> _onBookingChosen(_ChoiceData c, BookingModel b) async {
    switch (c.purpose) {
      case 'cancel':
        return _askCancel(b);
      case 'reschedule':
        return _afterRescheduleTarget(b, c.newDate, c.newTime);
      default:
        return _speakStatus(b);
    }
  }

  void _chooseByTap(BookingModel b) {
    final c = _choice;
    if (c == null) return;
    setState(() => _choice = null);
    _onBookingChosen(c, b);
  }

  // --- status ---------------------------------------------------------------

  Future<void> _showStatus(IntentResult intent) async {
    try {
      final r = await _matching(intent);
      if (r.all.isEmpty) {
        _reply(Strings.current.noBookings, kind: _Kind.statusList, data: const <BookingModel>[]);
        return;
      }
      if (r.filtered && r.matches.length == 1) return _speakStatus(r.matches.first);
      final list = r.filtered && r.matches.isNotEmpty ? r.matches : r.all;
      final confirmed = list.where((b) => b.status == 'confirmed' || b.status == 'in_progress').length;
      final pending = list.where((b) => b.isPending).length;
      final next = list.first;
      final lead = r.filtered && r.matches.isEmpty
          ? tr('അങ്ങനെയൊരു ബുക്കിങ് കണ്ടില്ല. ', "I didn't find a booking like that. ")
          : '';
      _reply(
        lead +
            tr('നിങ്ങൾക്ക് ${list.length} ബുക്കിങ്: $confirmed ഉറപ്പായത്, $pending ദാതാവിന്റെ മറുപടി കാത്തിരിക്കുന്നു. അടുത്തത്: ${_describe(next)}.',
                'You have ${list.length} booking${list.length == 1 ? '' : 's'}: $confirmed confirmed, $pending waiting for the provider. Next: ${_describe(next)}.'),
        kind: _Kind.statusList,
        data: list,
      );
    } catch (e) {
      _reply(_networkError(e), tone: AppColors.error, after: VoiceState.error, speak: false);
    }
  }

  void _speakStatus(BookingModel b) {
    final who = b.providerDisplay ?? tr('ദാതാവ്', 'the provider');
    final state = switch (b.status) {
      'pending' => tr('$who-ന്റെ മറുപടി കാത്തിരിക്കുന്നു', 'waiting for $who to accept'),
      'confirmed' => tr('$who ഉറപ്പാക്കി', 'confirmed by $who'),
      'in_progress' => tr('ഇപ്പോൾ നടക്കുന്നു', 'in progress now'),
      _ => statusName(b.status),
    };
    _reply(tr('${_describe(b)}: $state.', 'Your ${_describe(b)} is $state.'),
        kind: _Kind.statusList, data: [b]);
  }

  // --- cancel ---------------------------------------------------------------

  Future<void> _startCancel(IntentResult intent) async {
    try {
      final r = await _matching(intent);
      if (r.all.isEmpty) {
        _reply(Strings.current.noBookings);
        return;
      }
      if (r.matches.length == 1 && (r.filtered || r.all.length == 1)) return _askCancel(r.matches.first);
      if (r.filtered && r.matches.isEmpty) {
        return _askWhich('cancel', r.all, lead: tr('അങ്ങനെയൊരു ബുക്കിങ് കണ്ടില്ല. ', "I didn't find a booking like that. "));
      }
      // Several candidates: never guess which booking to cancel.
      _askWhich('cancel', r.matches.isEmpty ? r.all : r.matches,
          lead: tr('നിങ്ങൾക്ക് ${r.matches.length} ബുക്കിങ്ങുകളുണ്ട്. ', 'You have ${r.matches.length} bookings. '));
    } catch (e) {
      _reply(_networkError(e), tone: AppColors.error, after: VoiceState.error, speak: false);
    }
  }

  void _askCancel(BookingModel b) {
    setState(() {
      _pendingCancel = b;
      _awaitingConfirm = false;
    });
    _reply(
      tr('${_describe(b)} റദ്ദാക്കണോ?', 'Cancel your ${_describe(b)}?'),
      kind: _Kind.cancelPrompt,
      data: b,
      after: VoiceState.confirmation,
    );
  }

  // --- reschedule -----------------------------------------------------------

  Future<void> _startReschedule(IntentResult intent) async {
    try {
      final r = await _matching(intent, forReschedule: true);
      final newDate = intent.dateIso ?? isoForDateKey(intent.date);
      final newTime = intent.time;
      if (r.all.isEmpty) {
        _reply(tr('മാറ്റാവുന്ന ബുക്കിങ്ങുകളൊന്നുമില്ല.', 'You have no bookings that can be moved.'));
        return;
      }
      if (r.matches.length == 1 && (r.filtered || r.all.length == 1)) {
        return _afterRescheduleTarget(r.matches.first, newDate, newTime);
      }
      _askWhich('reschedule', r.matches.isEmpty ? r.all : r.matches,
          newDate: newDate,
          newTime: newTime,
          lead: r.filtered && r.matches.isEmpty
              ? tr('അങ്ങനെയൊരു ബുക്കിങ് കണ്ടില്ല. ', "I didn't find a booking like that. ")
              : '');
    } catch (e) {
      _reply(_networkError(e), tone: AppColors.error, after: VoiceState.error, speak: false);
    }
  }

  void _afterRescheduleTarget(BookingModel b, String? newDate, String? newTime) {
    if (newDate == null && newTime == null) {
      setState(() => _rescheduleTarget = b);
      _lastAsked = 'date';
      _reply(tr('${_describe(b)} ഏത് ദിവസത്തേക്ക് മാറ്റണം?', 'Which day should I move your ${_describe(b)} to?'));
      return;
    }
    _askRescheduleConfirm(b, newDate ?? b.serviceDate!, newTime ?? b.time);
  }

  void _askRescheduleConfirm(BookingModel b, String date, String? time) {
    final plan = _ReschedulePlan(b, date, time);
    setState(() => _pendingReschedule = plan);
    _reply(
      tr('${_describe(b)} ${dateName(date)} ${timeName(time)}-ലേക്ക് മാറ്റണോ?',
          'Move your ${_describe(b)} to ${dateName(date)}, ${timeName(time).toLowerCase()}?'),
      kind: _Kind.reschedulePrompt,
      data: plan,
      after: VoiceState.confirmation,
    );
  }

  Future<void> _doReschedule() async {
    final plan = _pendingReschedule;
    if (plan == null) return;
    setState(() => _pendingReschedule = null);
    try {
      final nb = await AppState.instance.api.rescheduleBooking(plan.booking.id, date: plan.date, time: plan.time);
      widget.shell?.bookingsChanged();
      _reply(
        tr('മാറ്റി: ${equipmentName(nb.equipmentType)} ഇനി ${dateName(nb.date)} ${timeName(nb.time)} (${nb.id}).',
            'Done: your ${equipmentName(nb.equipmentType)} is now ${dateName(nb.date)}, ${timeName(nb.time).toLowerCase()} (${nb.id}).'),
        tone: AppColors.success,
      );
    } on BookingConflictException catch (e) {
      final msg = tr(e.messageMl ?? e.messageEn ?? '', e.messageEn ?? e.messageMl ?? '');
      final alts = e.otherDates.take(3).map(dateName).join(', ');
      setState(() => _rescheduleTarget = plan.booking);
      _lastAsked = 'date';
      _reply(
        msg +
            (alts.isEmpty
                ? tr(' മറ്റൊരു ദിവസം പറയൂ.', ' Tell me another day.')
                : tr(' ഈ ദാതാവിന് ഒഴിവുള്ള ദിവസങ്ങൾ: $alts. ഏത് ദിവസം വേണം?',
                    ' Free days with this provider: $alts. Which day would you like?')),
        tone: AppColors.warning,
      );
    } catch (e) {
      _reply(_networkError(e), tone: AppColors.error, after: VoiceState.error, speak: false);
    }
  }

  Future<void> _doCancel() async {
    final b = _pendingCancel;
    if (b == null) return;
    setState(() => _pendingCancel = null);
    try {
      await AppState.instance.api.cancelBooking(b.id);
      widget.shell?.bookingsChanged();
      _reply(tr('ബുക്കിങ് ${b.id} റദ്ദാക്കി.', 'Booking ${b.id} has been cancelled.'));
    } catch (e) {
      _reply(tr('റദ്ദാക്കാനായില്ല.', 'Sorry, the booking could not be cancelled.'),
          tone: AppColors.error, after: VoiceState.error);
    }
  }

  void _reset() {
    _voice.stopSpeaking();
    setState(() {
      _msgs
        ..clear()
        ..add(_Msg.assistant(tr('പുതിയ ആവശ്യം പറയൂ.', 'Okay, starting fresh. What do you need?')));
      _draft = null;
      _awaitingConfirm = false;
      _pendingCancel = null;
      _choice = null;
      _rescheduleTarget = null;
      _pendingReschedule = null;
      _lastProviders = [];
      _dateOptions = [];
    });
    _voice.setState(VoiceState.idle);
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  VoiceState get _displayState {
    final s = _voice.state;
    if (s == VoiceState.idle &&
        (_awaitingConfirm || _pendingCancel != null || _pendingReschedule != null || _choice != null)) {
      return VoiceState.confirmation;
    }
    return s;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: tr('തിരികെ', 'Back'),
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => Navigator.maybePop(context),
        ),
        title: Text(tr('ശബ്ദ സഹായി', 'Voice Assistant')),
        actions: [
          _LanguageIndicator(onChanged: () => setState(() {})),
          TextButton.icon(
            onPressed: _reset,
            icon: const Icon(Icons.refresh_rounded, size: 20),
            label: Text(tr('പുതിയത്', 'New')),
          ),
          AppSpacing.gapXxs,
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView.separated(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.xs, AppSpacing.md, AppSpacing.lg),
              itemCount: _msgs.length + (_thinking ? 1 : 0),
              separatorBuilder: (_, __) => AppSpacing.gapMd,
              itemBuilder: (_, i) {
                if (i == _msgs.length) return ThinkingBubble(label: VoiceState.processing.label);
                return _AnimatedIn(key: ObjectKey(_msgs[i]), child: _buildMsg(_msgs[i], i == _msgs.length - 1));
              },
            ),
          ),
          _controls(),
        ],
      ),
    );
  }

  Widget _buildMsg(_Msg m, bool isLast) {
    if (m.user) return UserBubble(text: m.text, confidence: m.confidence, typed: m.typed);
    switch (m.kind) {
      case _Kind.summary:
        return AssistantBubble(
          text: m.text,
          child: RequestSummaryCard(intent: m.data! as IntentResult, location: (m.data as IntentResult).location ?? _location),
        );
      case _Kind.providers:
        final list = m.data! as List<ProviderModel>;
        return AssistantBubble(
          text: m.text,
          child: Column(
            children: [
              for (final p in list)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                  child: ServiceCard(
                    provider: p,
                    equipmentType: _draft?.equipment,
                    fieldSize: _draft?.fieldSize,
                    onDetails: () => showProviderDetails(context, p, equipmentType: _draft?.equipment, shell: widget.shell),
                    onBook: _draft == null ? null : () => _book(p),
                  ),
                ),
              Text(tr('പ്രദർശന ഡാറ്റ', 'Demonstration data'), style: AppTypography.caption),
            ],
          ),
        );
      case _Kind.cancelPrompt:
        final b = m.data! as BookingModel;
        final live = _pendingCancel?.id == b.id;
        return AssistantBubble(
          text: m.text,
          tone: AppColors.error,
          child: live
              ? Column(children: [
                  AppButton.destructive(
                    label: tr('അതെ, റദ്ദാക്കുക', 'Yes, cancel it'),
                    icon: Icons.event_busy_rounded,
                    onPressed: _doCancel,
                  ),
                  AppSpacing.gapXs,
                  AppButton.secondary(
                    label: tr('വേണ്ട', 'No, keep it'),
                    onPressed: () {
                      setState(() => _pendingCancel = null);
                      _reply(tr('ശരി, ബുക്കിങ് നിലനിർത്തി.', 'Okay, your booking is kept.'));
                    },
                  ),
                ])
              : null,
        );
      case _Kind.dateOptions:
        final days = m.data! as List<({String date, int free, String? nearestName, double? nearestKm, int? nearestPrice})>;
        final live = _dateOptions.isNotEmpty && identical(m, _msgs.lastWhere((x) => x.kind == _Kind.dateOptions));
        return AssistantBubble(
          text: m.text,
          child: Wrap(spacing: AppSpacing.xs, runSpacing: AppSpacing.xs, children: [
            for (final x in days)
              Opacity(
                opacity: live ? 1 : 0.6,
                child: AppChip(
                  label: '${dateName(x.date)} · ${x.free == 1 ? tr('1 ദാതാവ്', '1 provider') : tr('${x.free} ദാതാക്കൾ', '${x.free} providers')}',
                  icon: Icons.event_available_rounded,
                  onTap: live ? () => _searchOfferedDate(x.date) : null,
                ),
              ),
          ]),
        );
      case _Kind.providerInfo:
        final p = m.data! as ProviderModel;
        final eqType = _draft?.providerId == p.id ? _draft?.equipment : null;
        return AssistantBubble(
          text: m.text,
          tone: m.tone,
          child: ServiceCard(
            provider: p,
            equipmentType: eqType,
            fieldSize: _draft?.fieldSize,
            onDetails: () => showProviderDetails(context, p, equipmentType: eqType, shell: widget.shell),
            onBook: () {
              _draft ??= IntentResult(
                action: 'book', equipment: p.equipment.first.type, providerId: p.id,
                location: AppState.instance.defaultLocation, confidence: 0.9, missingFields: const [],
                rawText: '', engine: 'tap',
              );
              _book(p);
            },
          ),
        );
      case _Kind.bookingChoice:
        final c = m.data! as _ChoiceData;
        final live = identical(_choice, c);
        return AssistantBubble(
          text: m.text,
          child: Column(children: [
            for (final b in c.bookings)
              BookingCard(
                booking: b,
                initiallyExpanded: live,
                onCancel: live && c.purpose == 'cancel' ? () => _chooseByTap(b) : null,
                onReschedule: live && c.purpose == 'reschedule' ? () => _chooseByTap(b) : null,
                onListen: live && c.purpose == 'status' ? () => _chooseByTap(b) : null,
              ),
          ]),
        );
      case _Kind.reschedulePrompt:
        final plan = m.data! as _ReschedulePlan;
        final live = identical(_pendingReschedule, plan);
        return AssistantBubble(
          text: m.text,
          child: live
              ? Column(children: [
                  AppButton(
                    label: tr('അതെ, മാറ്റുക', 'Yes, move it'),
                    icon: Icons.edit_calendar_rounded,
                    onPressed: _doReschedule,
                  ),
                  AppSpacing.gapXs,
                  AppButton.secondary(
                    label: tr('വേണ്ട', 'No, keep it'),
                    onPressed: () {
                      setState(() => _pendingReschedule = null);
                      _reply(tr('ശരി, ബുക്കിങ് മാറ്റിയില്ല.', 'Okay, the booking stays as it is.'));
                    },
                  ),
                ])
              : null,
        );
      case _Kind.statusList:
        final list = m.data! as List<BookingModel>;
        return AssistantBubble(
          text: m.text,
          child: Column(children: [
            for (final b in list) BookingCard(booking: b),
            AppButton.secondary(
              label: tr('എന്റെ ബുക്കിങ്ങുകൾ തുറക്കുക', 'Open My Bookings'),
              icon: Icons.event_note_rounded,
              onPressed: _openBookings,
            ),
          ]),
        );
      case _Kind.booked:
        return AssistantBubble(
          text: m.text,
          tone: AppColors.success,
          child: AppButton.secondary(
            label: tr('എന്റെ ബുക്കിങ്ങുകൾ', 'View My Bookings'),
            icon: Icons.event_note_rounded,
            onPressed: _openBookings,
          ),
        );
      case _Kind.providerMode:
        return AssistantBubble(
          text: m.text,
          child: AppButton.secondary(
            label: tr('ദാതാവ് മോഡ് തുറക്കുക', 'Open Provider mode'),
            icon: Icons.storefront_rounded,
            onPressed: () => Navigator.of(context).pushReplacement(
              MaterialPageRoute(builder: (_) => const ProviderDashboardScreen()),
            ),
          ),
        );
      case _Kind.weather:
        final advice = m.data! as WeatherAdvice;
        final live = isLast || _msgs.indexOf(m) == _msgs.length - 1;
        return Padding(
          padding: const EdgeInsets.only(left: 40),
          child: WeatherAdviceCard(
            advice: advice,
            loading: false,
            suggestedLabel: advice.suggestedDate == null ? null : dateName(advice.suggestedDate),
            onUseSuggested: advice.suggestedDate == null || !live ? null : () => _switchDate(advice.suggestedDate!),
          ),
        );
      case _Kind.text:
        return AssistantBubble(text: m.text, tone: m.tone);
    }
  }

  void _openBookings() {
    widget.shell?.goTo(MainShellState.bookings);
    Navigator.of(context).popUntil((r) => r.isFirst);
  }

  Widget _controls() {
    final state = _displayState;
    final confirming = _awaitingConfirm && state != VoiceState.listening && state != VoiceState.processing;

    return Container(
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xLarge)),
        boxShadow: AppShadows.strong,
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.md, AppSpacing.sm),
          child: AnimatedSize(
            duration: AppMotion.normal,
            curve: AppMotion.curve,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // What the browser recogniser has heard so far.
                if (state == VoiceState.listening && _voice.partialText.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                    child: Text(
                      _voice.partialText,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: AppColors.textSecondary),
                    ),
                  ),
                // Live listening waveform
                SizedBox(
                  height: 32,
                  child: AnimatedSwitcher(
                    duration: AppMotion.normal,
                    child: state == VoiceState.listening
                        ? VoiceWaveform(key: const ValueKey('live'), level: _voice.level, barCount: 15, height: 32)
                        : state == VoiceState.speaking
                            ? const VoiceWaveform(key: ValueKey('speak'), color: AppColors.secondary, barCount: 15, height: 24)
                            : const SizedBox.shrink(),
                  ),
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _SideAction(
                        icon: _typing ? Icons.keyboard_hide_outlined : Icons.keyboard_outlined,
                        label: _typing ? tr('മറയ്ക്കുക', 'Hide') : tr('ടൈപ്പ്', 'Type'),
                        onTap: () => setState(() => _typing = !_typing),
                      ),
                    ),
                    VoiceButton(
                      state: state,
                      level: _voice.level,
                      onTap: state == VoiceState.processing ? null : _onMicTap,
                      labelOverride: confirming || state == VoiceState.confirmation ? VoiceState.confirmation.label : null,
                    ),
                    Expanded(
                      child: _SideAction(
                        icon: Icons.edit_outlined,
                        label: tr('തിരുത്തുക', 'Edit'),
                        onTap: _draft == null ? null : _edit,
                      ),
                    ),
                  ],
                ),
                if (confirming) ...[
                  AppSpacing.gapSm,
                  Row(children: [
                    Expanded(
                      child: AppButton.secondary(
                        label: tr('വീണ്ടും പറയുക', 'Speak Again'),
                        icon: Icons.mic_rounded,
                        compact: true,
                        onPressed: _onMicTap,
                      ),
                    ),
                    AppSpacing.gapSm,
                    Expanded(
                      child: AppButton(
                        label: tr('ശരി, തിരയുക', 'Confirm'),
                        icon: Icons.check_rounded,
                        compact: true,
                        onPressed: _confirmRequest,
                      ),
                    ),
                  ]),
                ],
                if (_typing) ...[
                  AppSpacing.gapSm,
                  TextField(
                    controller: _textCtrl,
                    autofocus: true,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _submitTyped(),
                    decoration: InputDecoration(
                      hintText: tr('ഇവിടെ ടൈപ്പ് ചെയ്യുക...', 'Type your request...'),
                      suffixIcon: IconButton(
                        tooltip: tr('അയയ്ക്കുക', 'Send'),
                        icon: const Icon(Icons.send_rounded, color: AppColors.primary),
                        onPressed: _submitTyped,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SideAction extends StatelessWidget {
  const _SideAction({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final c = enabled ? AppColors.primary : AppColors.border;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.lg),
      child: Semantics(
        button: true,
        enabled: enabled,
        label: label,
        excludeSemantics: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: AppRadius.mediumAll,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.xs),
            child: Column(children: [
              Container(
                width: AppSpacing.xxxl,
                height: AppSpacing.xxxl,
                decoration: BoxDecoration(
                  color: enabled ? AppColors.primaryLight : AppColors.background,
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, color: c),
              ),
              AppSpacing.gapXxs,
              Text(label,
                  style: AppTypography.caption.copyWith(
                    color: enabled ? AppColors.textPrimary : AppColors.textSecondary,
                    fontWeight: FontWeight.w600,
                  )),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Current language with a quick switcher (affects recognition + replies).
class _LanguageIndicator extends StatelessWidget {
  const _LanguageIndicator({required this.onChanged});
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final lang = AppState.instance.lang;
    return PopupMenuButton<Lang>(
      tooltip: tr('ഭാഷ', 'Language'),
      initialValue: lang,
      onSelected: (l) async {
        await AppState.instance.setLang(l);
        onChanged();
      },
      itemBuilder: (_) => [
        for (final l in Lang.values) PopupMenuItem(value: l, child: Text(l.label, style: AppTypography.body)),
      ],
      child: Container(
        constraints: const BoxConstraints(minHeight: 40),
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
        decoration: BoxDecoration(color: AppColors.primaryLight, borderRadius: AppRadius.smallAll),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.translate_rounded, size: 18, color: AppColors.primary),
          AppSpacing.gapXxs,
          Text(lang.label, style: AppTypography.labelSmall.copyWith(color: AppColors.primary)),
        ]),
      ),
    );
  }
}

/// Gentle fade + rise for new chat messages.
class _AnimatedIn extends StatefulWidget {
  const _AnimatedIn({super.key, required this.child});
  final Widget child;

  @override
  State<_AnimatedIn> createState() => _AnimatedInState();
}

class _AnimatedInState extends State<_AnimatedIn> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: AppMotion.slow)..forward();
  late final Animation<double> _a = CurvedAnimation(parent: _c, curve: AppMotion.curve);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: _a,
        child: SlideTransition(
          position: Tween(begin: const Offset(0, 0.06), end: Offset.zero).animate(_a),
          child: widget.child,
        ),
      );
}
