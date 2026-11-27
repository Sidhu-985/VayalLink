/// Intent extraction result — mirrors backend/app/schemas.py IntentResponse.
class IntentResult {
  IntentResult({
    this.action,
    this.equipment,
    this.date,
    this.time,
    this.fieldSize,
    this.location,
    this.pricePerHour,
    this.unsupportedEquipment,
    this.dateIso,
    this.bookingDate,
    this.providerId,
    this.rangeStart,
    this.rangeEnd,
    this.fallbackReason,
    required this.confidence,
    required this.missingFields,
    required this.rawText,
    required this.engine,
  });

  final String? action;
  final String? equipment;
  final String? date;
  final String? time;
  final double? fieldSize;
  final String? location;
  final int? pricePerHour;

  /// Machine asked for that VayalLink doesn't offer yet (jcb, drone, ...).
  final String? unsupportedEquipment;

  /// The date resolved to YYYY-MM-DD by the server.
  final String? dateIso;

  /// Reschedule: the date of the existing booking being moved (ISO).
  final String? bookingDate;

  /// Provider the farmer named ("Ramesh", "രമേഷിന്റെ ട്രാക്ടർ").
  final String? providerId;

  /// find_dates: the range of days to search (ISO), if the farmer said one.
  final String? rangeStart;
  final String? rangeEnd;

  /// Set when the AI engine couldn't be used and the rule engine answered.
  final String? fallbackReason;
  final double confidence;
  final List<String> missingFields;
  final String rawText;
  final String engine;

  factory IntentResult.fromJson(Map<String, dynamic> j) => IntentResult(
        action: j['action'] as String?,
        equipment: j['equipment'] as String?,
        date: j['date'] as String?,
        time: j['time'] as String?,
        fieldSize: (j['field_size'] as num?)?.toDouble(),
        location: j['location'] as String?,
        pricePerHour: (j['price_per_hour'] as num?)?.toInt(),
        unsupportedEquipment: j['unsupported_equipment'] as String?,
        dateIso: j['date_iso'] as String?,
        bookingDate: j['booking_date'] as String?,
        providerId: j['provider_id'] as String?,
        rangeStart: j['range_start'] as String?,
        rangeEnd: j['range_end'] as String?,
        fallbackReason: j['fallback_reason'] as String?,
        confidence: ((j['confidence'] as num?) ?? 0).toDouble(),
        missingFields: (j['missing_fields'] as List? ?? [])
            .map((e) => e as String)
            .toList(),
        rawText: (j['raw_text'] as String?) ?? '',
        engine: (j['engine'] as String?) ?? 'rule',
      );

  IntentResult copyWith({
    String? action,
    String? equipment,
    String? date,
    String? time,
    double? fieldSize,
    String? location,
    String? providerId,
    List<String>? missingFields,
  }) =>
      IntentResult(
        action: action ?? this.action,
        equipment: equipment ?? this.equipment,
        date: date ?? this.date,
        dateIso: date != null ? null : dateIso,
        time: time ?? this.time,
        fieldSize: fieldSize ?? this.fieldSize,
        location: location ?? this.location,
        providerId: providerId ?? this.providerId,
        pricePerHour: pricePerHour,
        confidence: confidence,
        missingFields: missingFields ?? this.missingFields,
        rawText: rawText,
        engine: engine,
      );

  /// Fills this draft's gaps with values from a follow-up answer.
  IntentResult mergedWith(IntentResult next) => IntentResult(
        action: action ?? next.action,
        equipment: next.equipment ?? equipment,
        date: next.date ?? date,
        dateIso: next.date != null ? next.dateIso : dateIso,
        time: next.time ?? time,
        providerId: next.providerId ?? providerId,
        fieldSize: next.fieldSize ?? fieldSize,
        location: next.location ?? location,
        pricePerHour: next.pricePerHour ?? pricePerHour,
        confidence: next.confidence,
        missingFields: next.missingFields,
        rawText: next.rawText,
        engine: next.engine,
      );

  bool get isBook => action == 'book';
  bool get isCancel => action == 'cancel';
  bool get isReschedule => action == 'reschedule';
  bool get isStatus => action == 'status';
  bool get isChat => action == 'chat';
  bool get isFindDates => action == 'find_dates';
  bool get isProviderInfo => action == 'provider_info';
  bool get isAddAvailability => action == 'add_availability';
  bool get isComplete => missingFields.isEmpty;
}

/// Speech-to-text result.
class SttResult {
  SttResult({required this.text, required this.confidence, this.error});
  final String text;
  final double confidence;
  final String? error;
  bool get isUnclear => confidence < 0.45;
}
