import 'package:flutter/material.dart';
import 'app.dart';
import 'config/api_client.dart';
import 'config/app_state.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Load persisted settings (language, farmer name, TTS toggle) before first paint.
  await AppState.instance.load();
  runApp(const VayalLinkApp());
}

/// Quick smoke check: if you remove the Flutter import, this still compiles as a
/// plain Dart CLI to verify the API client. Not used at runtime.
// ignore: unused_element
Future<void> _smokeCheck() async {
  final client = ApiClient(baseUrl: 'http://127.0.0.1:8123');
  final intent = await client.extractIntent('എനിക്ക് നാളെ ഒരു ട്രാക്ടർ വേണം. Palakkad.', 'ml');
  print('intent: ${intent.action} / ${intent.equipment} / ${intent.date}');
}
