import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Where to write the next recording on a phone.
Future<String> newRecordingPath() async {
  final dir = await getTemporaryDirectory();
  return '${dir.path}/vl_recording_${DateTime.now().millisecondsSinceEpoch}.wav';
}

Future<List<int>> readRecordingBytes(String path) async {
  final file = File(path);
  if (!await file.exists()) return [];
  return file.readAsBytes();
}
