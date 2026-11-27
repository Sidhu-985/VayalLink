// Bilingual labels and canonical enums shared across the Flutter app.
// Mirrors backend/app/constants.py so client and server stay in sync.
import 'app_state.dart';
import '../l10n/strings.dart';

enum Lang { ml, manglish, en }

extension LangCode on Lang {
  String get code => switch (this) {
        Lang.ml => 'ml',
        Lang.manglish => 'manglish',
        Lang.en => 'en',
      };
  String get label => switch (this) {
        Lang.ml => 'മലയാളം',
        Lang.manglish => 'Manglish',
        Lang.en => 'English',
      };
  /// Locale used for speech recognition (ml-IN / en-IN). Manglish uses en-IN
  /// because the dominant technical vocabulary (tractor, pump, booking) is
  /// English and en-IN handles code-switched speech better than ml-IN on
  /// most recognisers.
  String get sttLocale => switch (this) {
        Lang.ml => 'ml-IN',
        _ => 'en-IN',
      };
}

const Map<String, String> equipmentLabels = {
  'tractor': 'ട്രാക്ടർ · Tractor',
  'power_tiller': 'പവർ ടില്ലർ · Power Tiller',
  'harvester': 'ഹാർവെസ്റ്റർ · Harvester',
  'irrigation_pump': 'ജല പമ്പ് · Pump',
  'sprayer': 'സ്പ്രേയർ · Sprayer',
};

const Map<String, String> dateLabels = {
  'today': 'ഇന്ന് · Today',
  'tomorrow': 'നാളെ · Tomorrow',
  'day_after_tomorrow': 'മറുനാളെ · Day after',
  'monday': 'തിങ്കൾ',
  'tuesday': 'ചൊവ്വ',
  'wednesday': 'ബുധൻ',
  'thursday': 'വ്യാഴം',
  'friday': 'വെള്ളി',
  'saturday': 'ശനി',
  'sunday': 'ഞായർ',
};

const Map<String, String> timeLabels = {
  'morning': 'രാവിലെ · Morning',
  'afternoon': 'ഉച്ചയ്ക്ക് · Afternoon',
  'evening': 'വൈകുന്നേരം · Evening',
  'any': 'ഏത് സമയവും · Any time',
};

const Map<String, String> statusLabels = {
  'pending': 'തീരുമാനിക്കാനുണ്ട് · Pending',
  'confirmed': 'ഉറപ്പാക്കി · Confirmed',
  'completed': 'പൂർത്തിയായി · Completed',
  'cancelled': 'റദ്ദാക്കി · Cancelled',
  'rejected': 'നിരസിച്ചു · Rejected',
  'in_progress': 'നടക്കുന്നു · In Progress',
};


const List<String> keralaLocations = [
  'Palakkad', 'Malappuram', 'Thrissur', 'Kozhikode', 'Wayanad', 'Kannur',
  'Ernakulam', 'Kottayam', 'Alappuzha', 'Pathanamthitta', 'Idukki', 'Kollam',
];

// ---------------------------------------------------------------------------
// Language-aware label helpers. Backend labels are "മലയാളം · English";
// these pick the half matching the user's language.
// ---------------------------------------------------------------------------

const Map<String, String> _weekdayEn = {
  'monday': 'Monday', 'tuesday': 'Tuesday', 'wednesday': 'Wednesday',
  'thursday': 'Thursday', 'friday': 'Friday', 'saturday': 'Saturday',
  'sunday': 'Sunday',
};

String _pick(String? bilingual, {String? fallback}) {
  if (bilingual == null || bilingual.isEmpty) return fallback ?? '';
  final parts = bilingual.split(' · ');
  if (parts.length < 2) return bilingual;
  return AppState.instance.lang == Lang.ml ? parts.first : parts.last;
}

/// Ordered equipment keys (quick categories, filters).
const List<String> equipmentKeys = [
  'tractor', 'power_tiller', 'harvester', 'irrigation_pump', 'sprayer',
];

String equipmentName(String? key) => _pick(equipmentLabels[key], fallback: key);
const _weekdayShortEn = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _weekdayMl = ['തിങ്കൾ', 'ചൊവ്വ', 'ബുധൻ', 'വ്യാഴം', 'വെള്ളി', 'ശനി', 'ഞായർ'];
const _monthsEn = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// Label for a date key: words (today, tomorrow, monday) or an ISO date
/// from the server ("2026-12-25" -> "Fri 25 Dec" / "വെള്ളി 25 Dec").
String dateName(String? key) {
  if (key == null) return '';
  final iso = RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(key) ? DateTime.tryParse(key) : null;
  if (iso != null) {
    final day = AppState.instance.lang == Lang.ml
        ? _weekdayMl[iso.weekday - 1]
        : _weekdayShortEn[iso.weekday - 1];
    final year = iso.year != DateTime.now().year ? ' ${iso.year}' : '';
    return '$day ${iso.day} ${_monthsEn[iso.month - 1]}$year';
  }
  if (AppState.instance.lang != Lang.ml && _weekdayEn.containsKey(key)) {
    return _weekdayEn[key]!;
  }
  return _pick(dateLabels[key], fallback: key);
}
/// 2 -> "2", 2.5 -> "2.5", 0.25 -> "0.25".
String formatAcres(num acres) {
  final v = (acres * 100).round() / 100;
  return v == v.roundToDouble() ? v.toInt().toString() : v.toString();
}

/// "2.5 ഏക്കർ" / "2.5 acres", "1 acre".
String acresLabel(num acres) =>
    tr('${formatAcres(acres)} ഏക്കർ', '${formatAcres(acres)} acre${acres == 1 ? '' : 's'}');

String timeName(String? key) => _pick(timeLabels[key ?? 'any'], fallback: key);
String statusName(String key) => _pick(statusLabels[key], fallback: key);

/// Date slots a provider can be booked for, in calendar order. Mirrors the
/// keys the backend intent engine and availability table use.
const List<String> dateSlotOrder = [
  'today', 'tomorrow', 'day_after_tomorrow',
  'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday',
];
