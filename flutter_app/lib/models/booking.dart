// Booking model + create request — mirror backend/app/schemas.py.
import '../config/app_state.dart';
import '../config/constants.dart';

class BookingModel {
  BookingModel({
    required this.id,
    required this.farmerName,
    required this.equipmentType,
    required this.equipmentLabel,
    required this.providerId,
    this.providerName,
    this.providerNameEn,
    this.date,
    required this.dateLabel,
    this.time,
    required this.timeLabel,
    required this.fieldSize,
    this.location,
    required this.price,
    required this.status,
    required this.statusLabel,
    this.createdAt,
    this.serviceDate,
    this.providerResponseDue,
    this.unitLabel,
  });

  final String id;
  final String farmerName;
  final String equipmentType;
  final String equipmentLabel;
  final String providerId;
  final String? providerName;

  /// English/transliterated provider name (e.g. "Suresh").
  final String? providerNameEn;

  /// Provider name in the app's current language: Malayalam script for
  /// മലയാളം, the English spelling for English and Manglish.
  String? get providerDisplay => AppState.instance.lang == Lang.ml
      ? (providerName ?? providerNameEn)
      : (providerNameEn ?? providerName);
  final String? date;
  final String dateLabel;
  final String? time;
  final String timeLabel;
  final double fieldSize;
  final String? location;
  final int price;
  final String status;
  final String statusLabel;
  final String? createdAt;

  /// ISO service date (the `date` field may be a word like "tomorrow").
  final String? serviceDate;

  /// When a pending request is auto-declined if the provider doesn't answer.
  final String? providerResponseDue;

  /// Which physical machine, e.g. "Tractor #2".
  final String? unitLabel;

  factory BookingModel.fromJson(Map<String, dynamic> j) => BookingModel(
        id: j['id'] as String,
        farmerName: j['farmer_name'] as String,
        equipmentType: j['equipment_type'] as String,
        equipmentLabel: j['equipment_label'] as String,
        providerId: j['provider_id'] as String,
        providerName: j['provider_name'] as String?,
        providerNameEn: j['provider_name_en'] as String?,
        date: j['date'] as String?,
        dateLabel: j['date_label'] as String,
        time: j['time'] as String?,
        timeLabel: j['time_label'] as String,
        fieldSize: ((j['field_size'] as num?) ?? 0).toDouble(),
        location: j['location'] as String?,
        price: (j['price'] as num).toInt(),
        status: j['status'] as String,
        statusLabel: j['status_label'] as String,
        createdAt: j['created_at'] as String?,
        serviceDate: j['service_date'] as String?,
        providerResponseDue: j['provider_response_due'] as String?,
        unitLabel: j['unit_label'] as String?,
      );

  bool get isPending => status == 'pending';

  bool get isActive => status == 'confirmed' || status == 'pending' || status == 'in_progress';
}

/// Request body for POST /api/bookings.
class BookingCreate {
  BookingCreate({
    this.farmerName,
    required this.equipment,
    required this.providerId,
    this.date,
    this.time = 'any',
    this.fieldSize = 0,
    this.location,
  });

  final String? farmerName;
  final String equipment;
  final String providerId;
  final String? date;
  final String? time;
  final double fieldSize;
  final String? location;

  Map<String, dynamic> toJson() => {
        'farmer_name': farmerName ?? 'അതിഥി',
        'equipment': equipment,
        'provider_id': providerId,
        if (date != null) 'date': date,
        'time': time ?? 'any',
        'field_size': fieldSize,
        if (location != null) 'location': location,
      };
}
