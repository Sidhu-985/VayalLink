import 'package:http/http.dart' as http;

/// The browser recorder ignores the path and returns a blob: URL on stop.
Future<String> newRecordingPath() async => '';

Future<List<int>> readRecordingBytes(String path) async {
  if (path.isEmpty) return [];
  final res = await http.get(Uri.parse(path));
  return res.statusCode == 200 ? res.bodyBytes : [];
}
