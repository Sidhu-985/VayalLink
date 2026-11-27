/// Provider + Equipment models — mirror backend/app/schemas.py.
class EquipmentModel {
  EquipmentModel({
    required this.type,
    required this.labelMl,
    required this.labelEn,
    required this.pricePerHour,
    required this.pricePerAcre,
  });

  final String type;
  final String labelMl;
  final String labelEn;
  final int pricePerHour;
  final int pricePerAcre;

  factory EquipmentModel.fromJson(Map<String, dynamic> j) => EquipmentModel(
        type: j['type'] as String,
        labelMl: j['label_ml'] as String,
        labelEn: j['label_en'] as String,
        pricePerHour: (j['price_per_hour'] as num).toInt(),
        pricePerAcre: (j['price_per_acre'] as num).toInt(),
      );

  String get label => '$labelMl · $labelEn';

  /// Estimated price for a booking: per-acre if field size is known, else per-hour.
  /// Exact area: 2.5 acres is priced as 2.5 (rounded to whole rupees).
  int priceFor({double? fieldSize}) =>
      (fieldSize != null && fieldSize > 0) ? (pricePerAcre * fieldSize).round() : pricePerHour;
}

class ProviderModel {
  ProviderModel({
    required this.id,
    required this.name,
    required this.nameEn,
    required this.location,
    this.lat,
    this.lng,
    required this.operatorAvailable,
    required this.transportAvailable,
    required this.distanceKm,
    required this.rating,
    required this.equipment,
    required this.availableSlots,
  });

  final String id;
  final String name;
  final String nameEn;
  final String location;
  final double? lat;
  final double? lng;
  final bool operatorAvailable;
  final bool transportAvailable;
  final double distanceKm;
  final double rating;
  final List<EquipmentModel> equipment;
  final List<String> availableSlots;

  factory ProviderModel.fromJson(Map<String, dynamic> j) => ProviderModel(
        id: j['id'] as String,
        name: j['name'] as String,
        nameEn: j['name_en'] as String,
        location: j['location'] as String,
        lat: (j['lat'] as num?)?.toDouble(),
        lng: (j['lng'] as num?)?.toDouble(),
        operatorAvailable: j['operator_available'] as bool,
        transportAvailable: j['transport_available'] as bool,
        distanceKm: (j['distance_km'] as num).toDouble(),
        rating: (j['rating'] as num).toDouble(),
        equipment: ((j['equipment'] as List?) ?? [])
            .map((e) => EquipmentModel.fromJson(e as Map<String, dynamic>))
            .toList(),
        availableSlots:
            (j['available_slots'] as List? ?? []).map((e) => e as String).toList(),
      );

  EquipmentModel equipmentOfType(String type) =>
      equipment.firstWhere((e) => e.type == type, orElse: () => equipment.first);

  bool isAvailableOn(String? date) =>
      date == null || availableSlots.contains(date);
}

/// Request body for POST /api/providers/{id}/availability (provider mode).
class AvailabilityReq {
  AvailabilityReq({
    required this.equipment,
    required this.date,
    this.pricePerHour,
  });
  final String equipment;
  final String date;
  final int? pricePerHour;

  Map<String, dynamic> toJson() => {
        'equipment': equipment,
        'date': date,
        if (pricePerHour != null) 'price_per_hour': pricePerHour,
      };
}
