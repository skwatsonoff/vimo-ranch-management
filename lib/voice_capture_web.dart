// Dart side of web/vimo_mic.js.
import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'voice_capture.dart';

@JS('vimoMic')
external _Mic? get _mic;

@JS('vimoLegacyModels')
external _Legacy? get _legacy;

extension type _Mic(JSObject _) implements JSObject {
  external JSPromise<JSString> start(
    int generation,
    JSFunction onEvent,
    JSFunction onSegment,
  );
  external JSPromise<JSString> resumeAudio(int generation);
  external void gate(int generation, bool on);
  external void stop(int generation, String reason);
  external String capabilities();
  external int generation();
  external bool expectLive(int generation);
  external bool connectLive(
    int generation,
    String url,
    String token,
    String setupJson,
  );
  external void cancelLive(int generation, String reason);
  external void endSilence(int generation, int ms);
}

extension type _Legacy(JSObject _) implements JSObject {
  external JSPromise<JSString> list();
  external JSPromise<JSNumber> remove();
}

CaptureBackend? webCaptureBackend() =>
    _mic == null ? null : WebCaptureBackend();

class WebCaptureBackend implements CaptureBackend {
  // The JS mic lives for a page, but each Flutter route starts at 1.
  // Translate both ways. A disposed route cannot stop its successor.
  int _local = -1;
  int _page = -1;

  final _events = StreamController<CaptureEvent>.broadcast(sync: true);

  @override
  bool get supported {
    try {
      final caps = jsonDecode(_mic!.capabilities()) as Map<String, dynamic>;
      return caps['mediaDevices'] == true && caps['audioContext'] == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Stream<CaptureEvent> get events => _events.stream;

  void _onEvent(JSString raw) {
    try {
      final m = jsonDecode(raw.toDart) as Map<String, dynamic>;
      if (m['gen'] != _page) return;
      final gen = _local;
      switch (m['type']) {
        case 'phase':
          _events.add(
            CapturePhaseEvent(
              gen,
              '${m['phase']}',
              reason: m['reason'] as String?,
              code: m['code'] as String?,
            ),
          );
        case 'speech':
          if (m['on'] == true) {
            _events.add(CapturePhaseEvent(gen, 'speech-start'));
          } else {
            _events.add(CapturePhaseEvent(gen,'speech-end'));
          }
        case 'level':
          _events.add(CaptureLevelEvent(gen, (m['level'] as num).toDouble()));
        case 'live':
          _events.add(
            CaptureLiveEvent(
              gen,
              '${m['kind']}',
              utterance: (m['utt'] as num?)?.toInt() ?? 0,
              text: m['text'] is String ? m['text'] as String : '',
              state: m['state'] as String?,
              reason: m['reason'] as String?,
            ),
          );
        case 'diag':
          // Only steps, flags and error names: never audio or words.
          _events.add(
            CaptureDiagEvent(gen, {
              for (final e in m.entries)
                if (e.key != 'type' && e.key != 'gen') e.key: e.value,
            }),
          );
      }
    } catch (_) {}
  }

  void _onSegment(
    JSNumber gen,
    JSUint8Array wav,
    JSNumber seconds,
    JSNumber? utterance,
    JSBoolean? live,
  ) {
    if (gen.toDartInt != _page) return;
    _events.add(
      CaptureSpeechEvent(
        CapturedSpeech(
          _local,
          wav.toDart,
          seconds.toDartDouble,
          utterance: utterance?.toDartInt ?? 0,
          live: live?.toDart ?? false,
        ),
      ),
    );
  }

  Future<void> _wrap(JSPromise<JSString> promise) async {
    try {
      await promise.toDart;
    } catch (error) {
      throw CaptureFailure(_code(error));
    }
  }

  static String _code(Object error) {
    final text = '$error';
    final match = RegExp(
      r'(not-allowed(?::blocked)?|audio-busy|no-microphone|audio-capture|no-frames|muted|unsupported|insecure|policy-blocked|audio-context|no-track|needs-gesture|interruption-active|cancelled|stale-generation|audio-suspended|error)',
    ).firstMatch(text);
    return match?.group(1) ?? 'audio-capture';
  }

  @override
  Future<void> start(int generation) {
    final mic = _mic;
    if (mic == null) return Future.error(const CaptureFailure('unsupported'));
    // Called synchronously from the tap: the JS opens the mic right here.
    _local = generation;
    _page = mic.generation() + 1;
    final promise = mic.start(_page, _onEvent.toJS, _onSegment.toJS);
    return _wrap(promise);
  }

  @override
  Future<void> resumeAudio(int generation) {
    final mic = _mic;
    if (mic == null) return Future.error(const CaptureFailure('unsupported'));
    if (generation != _local) return Future.error(const CaptureFailure('cancelled'));
    return _wrap(mic.resumeAudio(_page));
  }

  @override
  void gate(int generation, bool on) {
    try {
      if (generation != _local) return;
      _mic?.gate(_page, on);
    } catch (_) {}
  }

  @override
  void stop(int generation, String reason) {
    try {
      if (generation != _local) return;
      _mic?.stop(_page, reason);
    } catch (_) {}
  }

  @override
  void expectLive(int generation) {
    try {
      if (generation != _local) return;
      _mic?.expectLive(_page);
    } catch (_) {}
  }

  @override
  void connectLive(int generation, LiveTicket ticket) {
    try {
      if (generation != _local) return;
      _mic?.connectLive(_page, ticket.url, ticket.token, ticket.setupJson);
    } catch (_) {
      cancelLive(generation, 'connect');
    }
  }

  @override
  void cancelLive(int generation, String reason) {
    try {
      if (generation != _local) return;
      _mic?.cancelLive(_page, reason);
    } catch (_) {}
  }

  @override
  void endSilence(int generation, int ms) {
    try {
      if (generation != _local) return;
      _mic?.endSilence(_page, ms);
    } catch (_) {}
  }
}

Future<List<String>> legacyEarCaches() async {
  try {
    final raw = await _legacy!.list().toDart;
    return [for (final n in jsonDecode(raw.toDart) as List) '$n'];
  } catch (_) {
    return const [];
  }
}

Future<int> removeLegacyEarCaches() async {
  try {
    return (await _legacy!.remove().toDart).toDartInt;
  } catch (_) {
    return 0;
  }
}

/// Inside the tap that plays a voice sample in Settings.
@JS('vimoMic.openPreview')
external void openPreview();
@JS('vimoMic.stopClip')
external void stopReplyClip();
@JS('vimoMic.closePreview')
external void closePreview();
@JS('vimoMic.playClip')
external JSPromise<JSString> _playClip(
    JSUint8Array bytes, JSFunction started, bool preview);

/// Plays a recorded reply. 'ended' only when it was really heard to the end;
/// [started] gives its length when the sound begins.
Future<String> playReplyClip(Uint8List wav, void Function(int ms) started,
    {bool preview = false}) async {
  final result = await _playClip(wav.toJS,
      ((JSNumber ms) => started(ms.toDartInt)).toJS, preview).toDart;
  return result.toDart;
}

@JS('vimoMic.configureCapture')
external void configureCapture(bool live);
@JS('vimoMic.softSleep')
external bool captureSoftSleep(bool enable);

@JS('vimoMic.ownsAudio')
external bool micOwnsAudio();
@JS('vimoMic.feedback')
external void webFeedback(int pattern);
@JS('vimoMic.cue')
external void _cue(JSUint8Array data,double volume);
void playCaptureCue(Uint8List bytes,double volume)=>_cue(bytes.toJS,volume);

@JS('vimoMic.frameProbe')
external void frameProbe(String state, bool reset);
@JS('vimoMic.finishFrameProbe')
external String finishFrameProbe();
