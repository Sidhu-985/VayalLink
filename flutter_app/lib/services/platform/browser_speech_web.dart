import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import '../../models/intent.dart';

/// Thrown when the browser refuses or cannot run speech recognition.
class BrowserSpeechError implements Exception {
  BrowserSpeechError(this.code);
  final String code; // not-allowed, network, language-not-supported, ...
  @override
  String toString() => 'speech recognition error: $code';
}

class BrowserSpeech {
  BrowserSpeech._();
  static final BrowserSpeech instance = BrowserSpeech._();

  JSObject? _rec;
  Completer<SttResult?>? _done;
  String _text = '';
  double _confidence = 0;
  String? _error;

  JSFunction? get _ctor {
    for (final name in const ['SpeechRecognition', 'webkitSpeechRecognition']) {
      if (globalContext.has(name)) return globalContext[name] as JSFunction;
    }
    return null;
  }

  /// Chrome and Edge have it; Firefox does not.
  bool get canListen => _ctor != null;
  bool get isListening => _rec != null;

  /// Starts listening. Keeps going until [stop] (or the browser ends it after
  /// a long silence); the transcript so far is passed to [onPartial].
  Future<void> start(String locale, {void Function(String partial)? onPartial}) async {
    await cancel();
    final ctor = _ctor;
    if (ctor == null) throw BrowserSpeechError('not-supported');
    final rec = ctor.callAsConstructor<JSObject>();
    rec['lang'] = locale.toJS;
    rec['continuous'] = true.toJS;
    rec['interimResults'] = true.toJS;
    rec['maxAlternatives'] = 1.toJS;
    _text = '';
    _confidence = 0;
    _error = null;
    final done = Completer<SttResult?>();
    _done = done;
    final started = Completer<void>();

    rec['onstart'] = (() {
      if (!started.isCompleted) started.complete();
    }).toJS;
    rec['onresult'] = ((JSObject e) {
      final results = e['results'] as JSObject;
      final n = (results['length'] as JSNumber).toDartInt;
      final parts = <String>[];
      final conf = <double>[];
      for (var i = 0; i < n; i++) {
        final r = results.callMethod<JSObject>('item'.toJS, i.toJS);
        final best = r.callMethod<JSObject>('item'.toJS, 0.toJS);
        parts.add((best['transcript'] as JSString).toDart.trim());
        if ((r['isFinal'] as JSBoolean).toDart) {
          conf.add((best['confidence'] as JSNumber).toDartDouble);
        }
      }
      _text = parts.where((p) => p.isNotEmpty).join(' ');
      // Some browsers report 0 for confident results; don't read that as "unclear".
      final avg = conf.isEmpty ? 0.0 : conf.reduce((a, b) => a + b) / conf.length;
      _confidence = avg > 0 ? avg : 0.85;
      onPartial?.call(_text);
    }).toJS;
    rec['onerror'] = ((JSObject e) {
      _error = (e['error'] as JSString?)?.toDart ?? 'unknown';
      if (!started.isCompleted) started.completeError(BrowserSpeechError(_error!));
    }).toJS;
    rec['onend'] = (() {
      if (identical(_rec, rec)) _rec = null;
      if (!started.isCompleted) {
        started.completeError(BrowserSpeechError(_error ?? 'ended'));
      }
      if (!done.isCompleted) {
        done.complete(_text.isEmpty
            ? (_error == null || _error == 'no-speech' || _error == 'aborted'
                ? null
                : SttResult(text: '', confidence: 0, error: _error))
            : SttResult(text: _text, confidence: _confidence));
      }
    }).toJS;

    _rec = rec;
    rec.callMethod('start'.toJS);
    // Surfaces "microphone blocked" right away instead of on stop.
    await started.future.timeout(const Duration(seconds: 8), onTimeout: () {});
  }

  /// Stops listening and returns what was heard (null if nothing).
  Future<SttResult?> stop() async {
    final done = _done;
    if (done == null) return null;
    _rec?.callMethod('stop'.toJS);
    final r = await done.future.timeout(const Duration(seconds: 6),
        onTimeout: () => _text.isEmpty ? null : SttResult(text: _text, confidence: _confidence));
    _done = null;
    return r;
  }

  Future<void> cancel() async {
    final rec = _rec;
    _rec = null;
    _done = null;
    rec?.callMethod('abort'.toJS);
  }

  // ---- spoken replies -------------------------------------------------------

  JSObject? get _synth =>
      globalContext.has('speechSynthesis') ? globalContext['speechSynthesis'] as JSObject : null;

  Future<List<JSObject>> _voices() async {
    final synth = _synth;
    if (synth == null) return const [];
    for (var i = 0; i < 6; i++) {
      final v = (synth.callMethod<JSArray<JSObject>>('getVoices'.toJS)).toDart;
      if (v.isNotEmpty) return v;
      await Future<void>.delayed(const Duration(milliseconds: 150)); // voices load lazily
    }
    return const [];
  }

  /// Speaks [text] with a browser voice for [locale]. Returns false when the
  /// browser has no fitting voice (many desktops have no Malayalam voice),
  /// so the caller just shows the text.
  Future<bool> speak(String text, String locale) async {
    final synth = _synth;
    if (synth == null || text.trim().isEmpty) return false;
    final voices = await _voices();
    String langOf(JSObject v) => ((v['lang'] as JSString?)?.toDart ?? '').replaceAll('_', '-').toLowerCase();
    final want = locale.toLowerCase();
    final base = want.split('-').first;
    JSObject? voice;
    for (final v in voices) {
      if (langOf(v) == want) {
        voice = v;
        break;
      }
    }
    voice ??= voices.cast<JSObject?>().firstWhere((v) => langOf(v!).startsWith(base), orElse: () => null);
    if (voice == null) return false;

    final ctor = globalContext['SpeechSynthesisUtterance'] as JSFunction;
    final u = ctor.callAsConstructor<JSObject>(text.toJS);
    u['voice'] = voice;
    u['lang'] = (voice['lang'] as JSString);
    u['rate'] = 0.95.toJS;
    final done = Completer<void>();
    u['onend'] = (() {
      if (!done.isCompleted) done.complete();
    }).toJS;
    u['onerror'] = ((JSObject _) {
      if (!done.isCompleted) done.complete();
    }).toJS;
    synth.callMethod('cancel'.toJS);
    synth.callMethod('speak'.toJS, u);
    await done.future.timeout(const Duration(seconds: 45), onTimeout: () {});
    return true;
  }

  void stopSpeaking() => _synth?.callMethod('cancel'.toJS);
}
