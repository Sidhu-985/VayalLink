import 'package:flutter/widgets.dart';
import '../config/app_state.dart';
import '../config/constants.dart';

/// Bilingual / trilingual UI strings.
///
/// Get the current set with `Strings.of(context)` (respects the user's selected
/// language). Malayalam is the default; every user-facing message also has an
/// English and a Manglish variant so the app stays Malayalam-first but readable
/// for code-switching users.
class Strings {
  const Strings({
    required this.appTitle, required this.appSub, required this.greet, required this.greetSub,
    required this.micIdle, required this.micListen, required this.micProc,
    required this.askEquipment, required this.askDate, required this.askTime,
    required this.askSize, required this.askLocation, required this.askRepeat,
    required this.lowConfidence, required this.searching, required this.noResults,
    required this.noResultsAlt, required this.confirmBooking, required this.bookedOk,
    required this.cancelled, required this.cancelConfirm, required this.noBookings,
    required this.offlineBlocked, required this.detailsTitle, required this.confirm,
    required this.edit, required this.speakAgain, required this.missing,
    required this.simulatedNote, required this.homeTitle, required this.voiceTitle,
    required this.providersTitle, required this.bookingsTitle, required this.providerTitle,
  });

  /// Returns the strings for the app's currently-selected language.
  static Strings of(BuildContext context) => current;

  /// Context-free access (safe across async gaps).
  static Strings get current => _all[AppState.instance.lang] ?? _all[Lang.ml]!;

  final String appTitle, appSub, greet, greetSub, micIdle, micListen, micProc,
      askEquipment, askDate, askTime, askSize, askLocation, askRepeat,
      lowConfidence, searching, noResults, noResultsAlt, confirmBooking,
      bookedOk, cancelled, cancelConfirm, noBookings, offlineBlocked,
      detailsTitle, confirm, edit, speakAgain, missing, simulatedNote,
      homeTitle, voiceTitle, providersTitle, bookingsTitle, providerTitle;

  static const _all = <Lang, Strings>{
    Lang.ml: Strings(
      appTitle: 'വയൽലിങ്ക്',
      appSub: 'VayalLink · കാർഷിക സേവന ഏകോപനം',
      greet: 'Namaskaram! VayalLinkilekku swagatham. Ningalkku enthu sahayam venam?',
      greetSub: 'നമസ്കാരം! വയൽലിങ്കിലേക്ക് സ്വാഗതം. നിങ്ങൾക്ക് എന്ത് സഹായം വേണം?',
      micIdle: 'സംസാരിക്കാൻ അമർത്തുക',
      micListen: 'ഞാൻ കേൾക്കുന്നു...',
      micProc: 'മനസ്സിലാക്കുന്നു...',
      askEquipment: 'ഏത് യന്ത്രം വേണം? ട്രാക്ടർ, പവർ ടില്ലർ, ഹാർവെസ്റ്റർ, പമ്പ്?',
      askDate: 'എപ്പോൾ വേണം? ഇന്നോ നാളെയോ?',
      askTime: 'ഏത് സമയം? രാവിലെ, ഉച്ചയ്ക്ക്, വൈകുന്നേരം?',
      askSize: 'എത്ര ഏക്കർ വയലാണ്?',
      askLocation: 'നിങ്ങളുടെ സ്ഥലം ഏത്? (Palakkad, Malappuram...)',
      askRepeat: 'ക്ഷമിക്കണം, മനസ്സിലായില്ല. ദയവായി വീണ്ടും പറയുക അല്ലെങ്കിൽ ടൈപ്പ് ചെയ്യുക.',
      lowConfidence: 'ശബ്ദം വ്യക്തമല്ല. മൈക്കിനോട് അടുത്ത് നിന്ന് വീണ്ടും പറയുക.',
      searching: 'സമീപത്തുള്ള യന്ത്രങ്ങൾ തിരയുന്നു...',
      noResults: 'ഈ തീയതിയിൽ യന്ത്രങ്ങളൊന്നുമില്ല. മറ്റൊരു തീയതി ശ്രമിക്കുക.',
      noResultsAlt: 'മറ്റ് സ്ഥലങ്ങളിലെ ദാതാക്കൾ:',
      confirmBooking: 'ബുക്കിങ് ഉറപ്പാക്കണോ? വില',
      bookedOk: 'ബുക്കിങ് വിജയിച്ചു! ബുക്കിങ് ID:',
      cancelled: 'ബുക്കിങ് റദ്ദാക്കി.',
      cancelConfirm: 'ഈ ബുക്കിങ് റദ്ദാക്കണോ? ഉറപ്പാക്കുക.',
      noBookings: 'നിങ്ങൾക്ക് ബുക്കിങ്ങുകളൊന്നുമില്ല.',
      offlineBlocked: 'ഓഫ്ലൈൻ ആണ് — ഓൺലൈൻ ആകുമ്പോൾ വീണ്ടും ശ്രമിക്കുക.',
      detailsTitle: 'ശേഖരിച്ച വിവരങ്ങൾ',
      confirm: 'ഉറപ്പാക്കുക', edit: 'തിരുത്തുക', speakAgain: 'വീണ്ടും പറയുക',
      missing: 'ലഭ്യമല്ല',
      simulatedNote: 'ഈ ലഭ്യത പ്രദർശന ഡാറ്റയാണ് (simulated). യഥാർത്ഥ ബുക്കിങ് നടക്കില്ല.',
      homeTitle: 'വീട്', voiceTitle: 'ശബ്ദസഹായി',
      providersTitle: 'യന്ത്രങ്ങൾ', bookingsTitle: 'എന്റെ ബുക്കിങ്ങുകൾ',
      providerTitle: 'യന്ത്ര ദാതാവ്',
    ),
    Lang.en: Strings(
      appTitle: 'VayalLink',
      appSub: 'Agricultural Service Coordination',
      greet: 'Welcome to VayalLink! How can I help you today?',
      greetSub: 'Tell me what equipment you need, when, and where.',
      micIdle: 'Tap to speak',
      micListen: 'Listening to you...',
      micProc: 'Understanding your request...',
      askEquipment: 'Which equipment do you need? Tractor, power tiller, harvester, or pump?',
      askDate: 'When do you need it? Today or tomorrow?',
      askTime: 'What time? Morning, afternoon or evening?',
      askSize: 'How many acres is your field?',
      askLocation: 'What is your location? (Palakkad, Malappuram...)',
      askRepeat: "Sorry, I couldn't understand. Please try again.",
      lowConfidence: 'Speech was unclear. Please move closer to the mic and try again.',
      searching: 'Searching nearby equipment...',
      noResults: 'No equipment available on this date. Try another date.',
      noResultsAlt: 'Providers in nearby locations:',
      confirmBooking: 'Confirm booking? Estimated price',
      bookedOk: 'Booking successful! Booking ID:',
      cancelled: 'Booking cancelled.',
      cancelConfirm: 'Cancel this booking? Please confirm.',
      noBookings: 'You have no bookings yet.',
      offlineBlocked: 'Offline — please reconnect and try again.',
      detailsTitle: 'Extracted Details',
      confirm: 'Confirm', edit: 'Edit', speakAgain: 'Speak Again',
      missing: 'missing',
      simulatedNote: 'This availability is simulated demo data. No real booking occurs.',
      homeTitle: 'Home', voiceTitle: 'Voice Assistant',
      providersTitle: 'Equipment', bookingsTitle: 'My Bookings',
      providerTitle: 'Provider Mode',
    ),
    Lang.manglish: Strings(
      appTitle: 'VayalLink',
      appSub: 'Kaarshika sevana coordination',
      greet: 'Namaskaram! VayalLinkilekku swagatham. Ningalkku enthu sahayam venam?',
      greetSub: 'Enthu yantram venam, eppol, evide ennu parayu.',
      micIdle: 'Speak cheyyan amarthuka',
      micListen: 'Kelkkunnu... speak cheyyu',
      micProc: 'Manassilakkunnu...',
      askEquipment: 'Enthu yantram venam? Tractor, power tiller, harvester, pump?',
      askDate: 'Eppol venam? Inno naleyo?',
      askTime: 'Ethu samayam? Ravile, uchaykk, vaikkunneram?',
      askSize: 'Ethra acre vayal aanu?',
      askLocation: 'Ningalude sthalam ethu? (Palakkad, Malappuram...)',
      askRepeat: 'Kshamicheyam, manassilayilla. Dayavayi veendum parayu.',
      lowConfidence: 'Shabdam vyaktamalla. Mike-ottu aduthu ninnu veendum parayu.',
      searching: 'Sameepathulla yantrangal thirayunnu...',
      noResults: 'Ee date-il yantrangal onnumilla. Vere date shramicchu.',
      noResultsAlt: 'Vere sthalangalile providers:',
      confirmBooking: 'Booking confirm cheyyano? Price',
      bookedOk: 'Booking vijayicchu! Booking ID:',
      cancelled: 'Booking raddaakki.',
      cancelConfirm: 'Ee booking cancel cheyyano? Confirm cheyyu.',
      noBookings: 'Ningalkku booking onnum illa.',
      offlineBlocked: 'Offline aanu — online aakumbozh veendum shramicchu.',
      detailsTitle: 'Shesharicca vivarangal',
      confirm: 'Confirm', edit: 'Edit', speakAgain: 'Veendum parayu',
      missing: 'illatha',
      simulatedNote: 'Ith demonstration data aanu. Real booking nadakkilla.',
      homeTitle: 'Home', voiceTitle: 'Voice Assistant',
      providersTitle: 'Yantrangal', bookingsTitle: 'Ente Bookings',
      providerTitle: 'Provider Mode',
    ),
  };
}

/// Inline translation for UI labels: `tr('മലയാളം', 'English', 'Manglish')`.
/// Manglish falls back to English when not given.
String tr(String ml, String en, [String? manglish]) =>
    switch (AppState.instance.lang) {
      Lang.ml => ml,
      Lang.en => en,
      Lang.manglish => manglish ?? en,
    };
