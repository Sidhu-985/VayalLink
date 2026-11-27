import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import '../models/intent.dart';
import '../models/provider.dart';
import '../models/booking.dart';
import '../models/calendar_weather.dart';

/// Thin HTTP client wrapping every VayalLink backend endpoint.
///
/// Set [baseUrl] to point at your FastAPI instance. From the Android emulator
/// use http://10.0.2.2:8000 (maps to the host's 127.0.0.1); from a physical
/// device or iOS simulator use your machine's LAN IP, e.g.
/// http://192.168.1.50:8000.
class ApiClient {
  ApiClient({required this.baseUrl});
  final String baseUrl;

  Map<String, String> get _json => {'Content-Type': 'application/json'};

  /// GET /health — true when the backend responds.
  Future<bool> health() async {
    try {
      final res = await http.get(Uri.parse('$baseUrl/health')).timeout(const Duration(seconds: 5));
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// GET /api/capabilities — which speech services the server can use.
  Future<ServerCapabilities> capabilities() async {
    final res = await http.get(Uri.parse('$baseUrl/api/capabilities')).timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) {
      throw ApiException('capabilities failed: ${res.statusCode}');
    }
    return ServerCapabilities.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
  }

  // ---- AI: intent ----
  /// [context] lets the server's AI engine read short answers correctly:
  /// {'draft': {...request so far...}, 'last_question': 'date'}.
  Future<IntentResult> extractIntent(String text, String lang, {Map<String, dynamic>? context}) async {
    final res = await http.post(
      Uri.parse('$baseUrl/api/intent'),
      headers: _json,
      body: jsonEncode({'text': text, 'lang': lang, if (context != null) 'context': context}),
    );
    if (res.statusCode != 200) {
      throw ApiException('intent failed: ${res.statusCode} ${res.body}');
    }
    return IntentResult.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
  }

  // ---- AI: speech-to-text ----
  /// Uploads an audio file (path on device) and returns the transcript.
  Future<SttResult> transcribe(String audioPath, List<int> bytes, {String lang = 'ml-IN'}) async {
    final req = http.MultipartRequest('POST', Uri.parse('$baseUrl/api/stt'))
      ..fields['lang'] = lang
      ..files.add(http.MultipartFile.fromBytes('file', bytes,
          filename: audioPath.startsWith('blob:') || audioPath.isEmpty
              ? 'recording.wav'
              : audioPath.split('/').last));
    final streamed = await req.send();
    final res = await http.Response.fromStream(streamed);
    if (res.statusCode == 503) {
      throw SpeechUnavailableException();
    }
    if (res.statusCode != 200) {
      throw ApiException('stt failed: ${res.statusCode} ${res.body}');
    }
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    return SttResult(
      text: (body['text'] as String?) ?? '',
      confidence: ((body['confidence'] as num?) ?? 0.0).toDouble(),
      error: body['error'] as String?,
    );
  }

  // ---- AI: text-to-speech ----
  /// Synthesises speech and returns the WAV bytes; the caller plays them.
  Future<Uint8List> synthesize(String text, String lang) async {
    final res = await http.post(
      Uri.parse('$baseUrl/api/tts'),
      headers: _json,
      body: jsonEncode({'text': text, 'lang': lang}),
    );
    if (res.statusCode != 200) {
      throw ApiException('tts failed: ${res.statusCode} ${res.body}');
    }
    return res.bodyBytes;
  }

  // ---- Providers ----
  Future<List<ProviderModel>> searchProviders({
    String? equipment,
    String? location,
    String? date,
    int limit = 3,
  }) async {
    final res = await http.post(
      Uri.parse('$baseUrl/api/providers/search'),
      headers: _json,
      body: jsonEncode({
        if (equipment != null) 'equipment': equipment,
        if (location != null) 'location': location,
        if (date != null) 'date': date,
        'limit': limit,
      }),
    );
    if (res.statusCode != 200) {
      throw ApiException('search failed: ${res.statusCode} ${res.body}');
    }
    final list = jsonDecode(res.body) as List;
    return list
        .map((j) => ProviderModel.fromJson(j as Map<String, dynamic>))
        .toList();
  }

  /// GET /api/search — providers with a free machine in exactly this slot
  /// (morning / afternoon / evening, or "any" = whole day), nearest first
  /// from the farmer's district.
  Future<List<ProviderModel>> searchSlot({
    required String equipment,
    required String date,
    required String time,
    String? near,
    double? fieldSize,
    int limit = 3,
  }) async {
    final uri = Uri.parse('$baseUrl/api/search').replace(queryParameters: {
      'equipment': equipment,
      'date': date,
      'time': time,
      if (near != null) 'near': near,
      if (fieldSize != null && fieldSize > 0) 'field_size': '$fieldSize',
      'limit': '$limit',
    });
    final res = await http.get(uri);
    if (res.statusCode != 200) {
      throw ApiException('slot search failed: ${res.statusCode} ${res.body}');
    }
    return (jsonDecode(res.body) as List)
        .map((j) => ProviderModel.fromJson(j as Map<String, dynamic>))
        .toList();
  }

  Future<List<ProviderModel>> listProviders({
    String? equipment,
    String? location,
    String? date,
    int limit = 20,
  }) async {
    final uri = Uri.parse('$baseUrl/api/providers').replace(queryParameters: {
      if (equipment != null) 'equipment': equipment,
      if (location != null) 'location': location,
      if (date != null) 'date': date,
      'limit': '$limit',
    });
    final res = await http.get(uri);
    if (res.statusCode != 200) {
      throw ApiException('list providers failed: ${res.statusCode}');
    }
    final list = jsonDecode(res.body) as List;
    return list
        .map((j) => ProviderModel.fromJson(j as Map<String, dynamic>))
        .toList();
  }

  /// GET /api/providers/{id}
  Future<ProviderModel> getProvider(String providerId) async {
    final res = await http.get(Uri.parse('$baseUrl/api/providers/$providerId'));
    if (res.statusCode != 200) {
      throw ApiException('get provider failed: ${res.statusCode} ${res.body}');
    }
    return ProviderModel.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
  }

  Future<String> updateAvailability(
      String providerId, AvailabilityReq req) async {
    final res = await http.post(
      Uri.parse('$baseUrl/api/providers/$providerId/availability'),
      headers: _json,
      body: jsonEncode(req.toJson()),
    );
    if (res.statusCode != 200) {
      throw ApiException('availability failed: ${res.statusCode} ${res.body}');
    }
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    return (body['message'] as String?) ?? 'updated';
  }

  // ---- Bookings ----
  Future<BookingModel> createBooking(BookingCreate req) async {
    final res = await http.post(
      Uri.parse('$baseUrl/api/bookings'),
      headers: _json,
      body: jsonEncode(req.toJson()),
    );
    if (res.statusCode == 409) {
      throw BookingConflictException.fromBody(res.body);
    }
    if (res.statusCode != 201 && res.statusCode != 200) {
      throw ApiException('create booking failed: ${res.statusCode} ${res.body}');
    }
    return BookingModel.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
  }

  Future<List<BookingModel>> listBookings({String? farmerName}) async {
    final uri = Uri.parse('$baseUrl/api/bookings').replace(queryParameters: {
      if (farmerName != null && farmerName.isNotEmpty) 'farmer_name': farmerName,
    });
    final res = await http.get(uri);
    if (res.statusCode != 200) {
      throw ApiException('list bookings failed: ${res.statusCode}');
    }
    final list = jsonDecode(res.body) as List;
    return list
        .map((j) => BookingModel.fromJson(j as Map<String, dynamic>))
        .toList();
  }

  /// GET /api/availability/dates — for each day in a range, how many
  /// providers have this machine free, and the nearest one.
  Future<List<({String date, int free, String? nearestName, double? nearestKm, int? nearestPrice})>> availableDates({
    required String equipment,
    required String from,
    required String to,
    String? time,
    String? near,
    double? fieldSize,
  }) async {
    final uri = Uri.parse('$baseUrl/api/availability/dates').replace(queryParameters: {
      'equipment': equipment,
      'from': from,
      'to': to,
      if (time != null) 'time': time,
      if (near != null) 'near': near,
      if (fieldSize != null && fieldSize > 0) 'field_size': '$fieldSize',
    });
    final res = await http.get(uri).timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) {
      throw ApiException('available dates failed: ${res.statusCode} ${res.body}');
    }
    final days = (jsonDecode(res.body) as Map<String, dynamic>)['days'] as List;
    return [
      for (final d in days.cast<Map<String, dynamic>>())
        (
          date: d['date'] as String,
          free: (d['free_providers'] as num).toInt(),
          nearestName: (d['nearest'] as Map?)?['name_en'] as String?,
          nearestKm: ((d['nearest'] as Map?)?['distance_km'] as num?)?.toDouble(),
          nearestPrice: ((d['nearest'] as Map?)?['estimated_price'] as num?)?.toInt(),
        ),
    ];
  }

  /// POST /api/assistant/reply — a natural, grounded answer to a
  /// conversational turn ("I need a discount", "thanks"). Facts come from
  /// the server; the reply never books or promises anything.
  Future<({String reply, String? showProviderId})> assistantReply({
    required String text,
    required String lang,
    String? district,
    Map<String, dynamic>? draft,
    List<Map<String, String>> history = const [],
  }) async {
    final res = await http
        .post(
          Uri.parse('$baseUrl/api/assistant/reply'),
          headers: _json,
          body: jsonEncode({'text': text, 'lang': lang, 'district': district, 'draft': draft, 'history': history}),
        )
        .timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) {
      throw ApiException('reply failed: ${res.statusCode} ${res.body}');
    }
    final j = jsonDecode(res.body) as Map<String, dynamic>;
    return (reply: (j['reply'] as String?) ?? '', showProviderId: j['show_provider_id'] as String?);
  }

  /// POST /api/assistant/pick — which listed option did the farmer mean?
  /// Returns the option id, or null when it isn't clear.
  Future<String?> pickOption(String text, List<({String id, String label})> options, {String kind = 'item'}) async {
    final res = await http.post(
      Uri.parse('$baseUrl/api/assistant/pick'),
      headers: _json,
      body: jsonEncode({
        'text': text,
        'kind': kind,
        'options': [for (final o in options) {'id': o.id, 'label': o.label}],
      }),
    );
    if (res.statusCode != 200) {
      throw ApiException('pick failed: ${res.statusCode} ${res.body}');
    }
    return (jsonDecode(res.body) as Map<String, dynamic>)['choice'] as String?;
  }

  /// PATCH /api/bookings/{id}/reschedule — moves the booking atomically;
  /// on 409 the booking is unchanged and the conflict explains why.
  Future<BookingModel> rescheduleBooking(String id,
      {required String date, String? time, double? fieldSize}) async {
    final res = await http.patch(
      Uri.parse('$baseUrl/api/bookings/$id/reschedule'),
      headers: _json,
      body: jsonEncode({
        'date': date,
        if (time != null) 'time': time,
        if (fieldSize != null) 'field_size': fieldSize,
      }),
    );
    if (res.statusCode == 409) throw BookingConflictException.fromBody(res.body);
    if (res.statusCode != 200) {
      throw ApiException('reschedule failed: ${res.statusCode} ${res.body}');
    }
    return BookingModel.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
  }

  Future<BookingModel> cancelBooking(String id) async {
    final res = await http.patch(
      Uri.parse('$baseUrl/api/bookings/$id/cancel'),
      headers: _json,
    );
    if (res.statusCode != 200) {
      throw ApiException('cancel failed: ${res.statusCode} ${res.body}');
    }
    return BookingModel.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
  }

  /// GET /api/providers/{id}/calendar — per-day availability for a machine.
  Future<List<CalendarDay>> providerCalendar(String providerId, String equipment,
      {required String from, required String to}) async {
    final uri = Uri.parse('$baseUrl/api/providers/$providerId/calendar')
        .replace(queryParameters: {'equipment': equipment, 'from': from, 'to': to});
    final res = await http.get(uri).timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) {
      throw ApiException('calendar failed: ${res.statusCode}');
    }
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    return (body['days'] as List).map((d) => CalendarDay.fromJson(d as Map<String, dynamic>)).toList();
  }

  /// GET /api/weather/forecast — 16-day forecast with a risk per day.
  /// Returns an empty list when the forecast service is unavailable.
  Future<List<DayForecast>> weatherForecast({required String district, String? equipment}) async {
    final uri = Uri.parse('$baseUrl/api/weather/forecast').replace(queryParameters: {
      'district': district,
      if (equipment != null) 'equipment': equipment,
    });
    final res = await http.get(uri).timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) return [];
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    return ((body['days'] as List?) ?? []).map((d) => DayForecast.fromJson(d as Map<String, dynamic>)).toList();
  }

  /// GET /api/weather/advice — should the farmer book this day?
  Future<WeatherAdvice> weatherAdvice({
    required String date,
    required String district,
    String? equipment,
    String? providerId,
    String? time,
  }) async {
    final uri = Uri.parse('$baseUrl/api/weather/advice').replace(queryParameters: {
      'date': date,
      'district': district,
      if (equipment != null) 'equipment': equipment,
      if (providerId != null) 'provider_id': providerId,
      if (time != null) 'time': time,
    });
    final res = await http.get(uri).timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) {
      throw ApiException('weather advice failed: ${res.statusCode}');
    }
    return WeatherAdvice.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
  }

  /// Provider accepts or declines a pending request (PATCH /respond).
  Future<BookingModel> respondToBooking(String id, {required bool accept}) async {
    final res = await http.patch(
      Uri.parse('$baseUrl/api/bookings/$id/respond'),
      headers: _json,
      body: jsonEncode({'accept': accept}),
    );
    if (res.statusCode != 200) {
      throw ApiException('respond failed: ${res.statusCode} ${res.body}');
    }
    return BookingModel.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
  }

  Future<BookingModel> setBookingStatus(String id, String status) async {
    final res = await http.patch(
      Uri.parse('$baseUrl/api/bookings/$id/status'),
      headers: _json,
      body: jsonEncode({'status': status}),
    );
    if (res.statusCode != 200) {
      throw ApiException('status update failed: ${res.statusCode} ${res.body}');
    }
    return BookingModel.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
  }

  Future<List<BookingModel>> providerBookings(String providerId) async {
    final res = await http
        .get(Uri.parse('$baseUrl/api/providers/$providerId/bookings'));
    if (res.statusCode != 200) {
      throw ApiException('provider bookings failed: ${res.statusCode}');
    }
    final list = jsonDecode(res.body) as List;
    return list
        .map((j) => BookingModel.fromJson(j as Map<String, dynamic>))
        .toList();
  }
}

/// HTTP 409 from POST /api/bookings: the slot can't be booked. Carries the
/// server's reason (slot_full, slot_passed, closed, blocked, ...), its
/// bilingual message and suggested alternatives.
class BookingConflictException implements Exception {
  BookingConflictException({
    required this.code,
    this.messageMl,
    this.messageEn,
    this.otherDates = const [],
    this.otherProviders = const [],
    this.existingBookingId,
  });

  final String code;
  final String? messageMl;
  final String? messageEn;

  /// ISO dates when the same provider is free in the same slot.
  final List<String> otherDates;

  /// Other providers free on the same date: {provider_id, name, name_en, distance_km, ...}.
  final List<Map<String, dynamic>> otherProviders;

  /// For code "already_booked": the farmer's existing booking.
  final String? existingBookingId;

  factory BookingConflictException.fromBody(String body) {
    Map<String, dynamic> d = {};
    try {
      final j = jsonDecode(body);
      if (j is Map && j['detail'] is Map) d = Map<String, dynamic>.from(j['detail'] as Map);
    } catch (_) {}
    final alts = d['alternatives'] is Map ? Map<String, dynamic>.from(d['alternatives'] as Map) : const {};
    return BookingConflictException(
      code: (d['code'] as String?) ?? 'unavailable',
      messageMl: d['message_ml'] as String?,
      messageEn: d['message_en'] as String?,
      otherDates: ((alts['same_provider_dates'] as List?) ?? const []).cast<String>(),
      existingBookingId: alts['existing_booking_id'] as String?,
      otherProviders: ((alts['same_date_providers'] as List?) ?? const [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList(),
    );
  }

  @override
  String toString() => 'booking conflict: $code';
}

/// The server has no speech-to-text provider configured (HTTP 503).
class SpeechUnavailableException implements Exception {
  @override
  String toString() => 'speech-to-text is not configured on the server';
}

/// Result of GET /api/capabilities.
class ServerCapabilities {
  ServerCapabilities({required this.sttAvailable, required this.ttsAvailable, required this.intentEngine});
  final bool sttAvailable;
  final bool ttsAvailable;
  final String intentEngine;

  factory ServerCapabilities.fromJson(Map<String, dynamic> j) => ServerCapabilities(
        sttAvailable: (j['stt'] as Map?)?['available'] == true,
        ttsAvailable: (j['tts'] as Map?)?['available'] == true,
        intentEngine: (j['intent_engine'] as String?) ?? 'rule',
      );
}

class ApiException implements Exception {
  ApiException(this.message);
  final String message;
  @override
  String toString() => message;
}
