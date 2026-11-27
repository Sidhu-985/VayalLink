import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'api_client.dart';
import 'constants.dart';

/// Singleton holding user settings: selected language, farmer name, TTS toggle,
/// and the backend base URL. Persisted via SharedPreferences and exposed as a
/// [ChangeNotifier] so the whole app re-renders on change (e.g. language switch).
class AppState extends ChangeNotifier {
  AppState._();
  static final AppState instance = AppState._();

  Lang lang = Lang.ml;
  bool ttsEnabled = true;
  bool online = true;
  String farmerName = '';
  String defaultLocation = 'Palakkad';
  /// In the browser (Docker build) the page and the API share one origin:
  /// nginx forwards /api to the backend. On a phone, the emulator loopback.
  String baseUrl = kIsWeb ? Uri.base.origin : 'http://10.0.2.2:8000';
  /// Provider identity chosen in provider mode (demo login).
  String? providerId;

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    final code = p.getString('lang') ?? 'ml';
    lang = Lang.values.firstWhere((l) => l.code == code, orElse: () => Lang.ml);
    ttsEnabled = p.getBool('tts') ?? true;
    online = p.getBool('online') ?? true;
    farmerName = p.getString('farmerName') ?? '';
    defaultLocation = p.getString('defaultLocation') ?? 'Palakkad';
    baseUrl = p.getString('baseUrl') ?? baseUrl;
    // An old phone address saved in a browser would never work there.
    if (kIsWeb && baseUrl.contains('10.0.2.2')) baseUrl = Uri.base.origin;
    providerId = p.getString('providerId');
    notifyListeners();
  }

  Future<void> setLang(Lang l) async {
    lang = l;
    final p = await SharedPreferences.getInstance();
    await p.setString('lang', l.code);
    notifyListeners();
  }

  Future<void> setTts(bool v) async {
    ttsEnabled = v;
    final p = await SharedPreferences.getInstance();
    await p.setBool('tts', v);
    notifyListeners();
  }

  Future<void> setOnline(bool v) async {
    online = v;
    final p = await SharedPreferences.getInstance();
    await p.setBool('online', v);
    notifyListeners();
  }

  Future<void> setFarmerName(String v) async {
    farmerName = v;
    final p = await SharedPreferences.getInstance();
    await p.setString('farmerName', v);
    notifyListeners();
  }

  Future<void> setBaseUrl(String v) async {
    baseUrl = v;
    final p = await SharedPreferences.getInstance();
    await p.setString('baseUrl', v);
    notifyListeners();
  }

  Future<void> setDefaultLocation(String v) async {
    defaultLocation = v;
    final p = await SharedPreferences.getInstance();
    await p.setString('defaultLocation', v);
    notifyListeners();
  }

  Future<void> setProviderId(String? v) async {
    providerId = v;
    final p = await SharedPreferences.getInstance();
    if (v == null) {
      await p.remove('providerId');
    } else {
      await p.setString('providerId', v);
    }
    notifyListeners();
  }

  /// A fresh client for the currently-configured backend URL.
  ApiClient get api => ApiClient(baseUrl: baseUrl);

  String get farmerLabel => farmerName.isEmpty ? 'അതിഥി കർഷകൻ' : farmerName;
}
