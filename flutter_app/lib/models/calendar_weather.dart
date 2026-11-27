// Provider calendar and weather models — mirror backend api_marketplace
// (GET /api/providers/{id}/calendar) and api_weather.

class SlotInfo {
  SlotInfo({required this.free, required this.total, required this.passed});
  final int free;
  final int total;
  final bool passed;

  bool get bookable => free > 0 && !passed;

  factory SlotInfo.fromJson(Map<String, dynamic> j) => SlotInfo(
        free: (j['free'] as num).toInt(),
        total: (j['total'] as num).toInt(),
        passed: j['passed'] == true,
      );
}

class CalendarDay {
  CalendarDay({required this.date, required this.status, required this.slots});

  /// ISO date.
  final String date;

  /// available | partial | full | blocked | closed | past | beyond_horizon | no_units
  final String status;
  final Map<String, SlotInfo> slots;

  bool get selectable => status == 'available' || status == 'partial';

  factory CalendarDay.fromJson(Map<String, dynamic> j) => CalendarDay(
        date: j['date'] as String,
        status: j['status'] as String,
        slots: ((j['slots'] as Map?) ?? {}).map(
          (k, v) => MapEntry(k as String, SlotInfo.fromJson(Map<String, dynamic>.from(v as Map))),
        ),
      );
}

class DayForecast {
  DayForecast({
    required this.date,
    required this.icon,
    required this.labelMl,
    required this.labelEn,
    required this.rainMm,
    required this.rainProbability,
    required this.tempMaxC,
    required this.risk,
  });

  final String date;

  /// sunny | cloudy | fog | drizzle | rain | storm | unknown
  final String icon;
  final String labelMl;
  final String labelEn;
  final double rainMm;
  final int rainProbability;
  final double tempMaxC;

  /// low | moderate | high
  final String risk;

  factory DayForecast.fromJson(Map<String, dynamic> j) => DayForecast(
        date: j['date'] as String,
        icon: (j['icon'] as String?) ?? 'unknown',
        labelMl: (j['label_ml'] as String?) ?? '',
        labelEn: (j['label_en'] as String?) ?? '',
        rainMm: ((j['rain_mm'] as num?) ?? 0).toDouble(),
        rainProbability: ((j['rain_probability'] as num?) ?? 0).toInt(),
        tempMaxC: ((j['temp_max_c'] as num?) ?? 0).toDouble(),
        risk: (j['risk'] as String?) ?? 'low',
      );
}

class WeatherAdvice {
  WeatherAdvice({
    required this.risk,
    this.forecast,
    this.messageMl,
    this.messageEn,
    this.suggestedDate,
  });

  /// low | moderate | high | unknown
  final String risk;
  final DayForecast? forecast;
  final String? messageMl;
  final String? messageEn;

  /// ISO date of a nearby dry day the provider can take, if any.
  final String? suggestedDate;

  bool get isWarning => risk == 'moderate' || risk == 'high';

  factory WeatherAdvice.fromJson(Map<String, dynamic> j) => WeatherAdvice(
        risk: (j['risk'] as String?) ?? 'unknown',
        forecast: j['forecast'] is Map ? DayForecast.fromJson(Map<String, dynamic>.from(j['forecast'] as Map)) : null,
        messageMl: j['message_ml'] as String?,
        messageEn: j['message_en'] as String?,
        suggestedDate: j['suggested_date'] as String?,
      );
}

/// Resolve a date key the way the server does: ISO dates pass through;
/// today / tomorrow / day_after_tomorrow; weekday names = next occurrence
/// strictly after today.
String? isoForDateKey(String? key, {DateTime? now}) {
  if (key == null) return null;
  if (DateTime.tryParse(key) != null && key.length == 10) return key;
  final today = DateTime((now ?? DateTime.now()).year, (now ?? DateTime.now()).month, (now ?? DateTime.now()).day);
  const weekdays = ['monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday'];
  DateTime? d;
  switch (key) {
    case 'today':
      d = today;
    case 'tomorrow':
      d = today.add(const Duration(days: 1));
    case 'day_after_tomorrow':
      d = today.add(const Duration(days: 2));
    default:
      final i = weekdays.indexOf(key);
      if (i >= 0) {
        var ahead = (i - (today.weekday - 1)) % 7;
        if (ahead == 0) ahead = 7;
        d = today.add(Duration(days: ahead));
      }
  }
  if (d == null) return null;
  return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}
