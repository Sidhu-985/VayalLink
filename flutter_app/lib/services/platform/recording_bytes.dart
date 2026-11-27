// Reads the bytes of a finished recording. On phones the recorder writes a
// file; in the browser it returns a blob: URL. Pick the right reader per
// platform so the web build never imports dart:io.
export 'recording_bytes_io.dart' if (dart.library.js_interop) 'recording_bytes_web.dart';
