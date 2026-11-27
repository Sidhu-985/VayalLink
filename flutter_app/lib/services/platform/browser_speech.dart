// Speech built into the browser (Chrome / Edge): recognition through the Web
// Speech API and spoken replies through speechSynthesis. Needs no API key, so
// the Docker/web build can talk even when the server has no Google key.
// On phones this is a stub and the server's Google speech is used.
export 'browser_speech_stub.dart' if (dart.library.js_interop) 'browser_speech_web.dart';
