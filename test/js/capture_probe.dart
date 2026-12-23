// Compiled to JS by test/js/capture_interop_test.cjs: drives the real
// WebCaptureBackend + VoiceCaptureController against web/vimo_mic.js.
import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:ranch_management/voice_capture.dart';
import 'package:ranch_management/voice_capture_web.dart';
import 'package:ranch_management/voice_speaker.dart';
import 'package:ranch_management/voice_speaker_web.dart';

@JS('probeLog')
external void probeLog(String line);

class EchoAsr implements SpeechToTextService {
  int calls = 0;
  int lastBytes = 0;
  @override
  String get name => 'echo';
  @override
  bool get configured => true;
  @override
  Future<String?> transcribe(
    Uint8List wav, {
    required String locale,
    List<String> hints = const [],
  }) async {
    calls++;
    lastBytes = wav.length;
    final riff = String.fromCharCodes(wav.sublist(0, 4));
    return 'heard $riff ${wav.length}';
  }
}

/// Live words in the probe: on only when the page sets probeLiveOn = true.
@JS('probeLiveOn')
external bool? get _probeLiveOn;

class ProbeLive implements LiveWords {
  @override
  bool get enabled => _probeLiveOn == true;
  @override
  Future<LiveTicket> ticket({
    List<String> hints = const [],
  }) async => const LiveTicket(
    'wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContentConstrained',
    'probe-token',
    '{"model":"models/gemini-transcribe-live-1"}',
  );
}

@JS('probeStart')
external set _probeStart(JSFunction f);
@JS('probeReopen')
external set _probeReopen(JSFunction f);
@JS('probeInterrupt')
external set _probeInterrupt(JSFunction f);

/// One VIMO turn, as the milk screen takes it: tap, pause, speak, listen.
@JS('probeUnlock')
external set _probeUnlock(JSFunction f);
@JS('probeReply')
external set _probeReply(JSFunction f);

late VoiceCaptureController controller;
final VoiceSpeaker speaker = webSpeaker()!;

Future<void> reply(String text) async {
  controller.pause();
  probeLog('tamil:${await speaker.speaks('ta-IN')}');
  final outcome = await speaker.speak(
    text,
    language: 'ta-IN',
    voice: const {'name': 'Vani', 'locale': 'ta-IN'},
    onStart: () => probeLog('voice:heard'),
  );
  probeLog('voice:${outcome.name}');
  controller.endSpeaking();
}

void main() {
  final backend = webCaptureBackend()!;
  final asr = EchoAsr();
  controller = VoiceCaptureController(
    backend: backend,
    speechToText: asr,
    locale: 'ta-IN',
    live: ProbeLive(),
    keepClip: (text, wav) => probeLog('clip:${wav.length > 44}'),
  );
  controller.phases.listen(
    (p) => probeLog(
      'phase:${p.name}${controller.error != null ? ':${controller.error!.name}' : ''}${controller.interruption != null && p == CapturePhase.interrupted ? ':${controller.interruption!.reason}' : ''}',
    ),
  );
  controller.transcripts.listen((t) => probeLog('text:$t'));
  controller.partials.listen((t) => probeLog('partial:$t'));
  controller.missed.listen((e) => probeLog('missed:${e.name}'));
  controller.recoveries.listen((on) => probeLog('recovering:$on'));
  _probeUnlock = (() => speaker.arm()).toJS;
  _probeReply = ((JSString text) {
    unawaited(reply(text.toDart));
  }).toJS;
  _probeReopen = (() {
    unawaited(controller.dispose());
    main();
    controller.startFromTap();
  }).toJS;
  _probeStart = (() {
    probeLog('gen:${controller.startFromTap()}');
  }).toJS;
  _probeInterrupt = (() {
    controller.interrupt(const CaptureInterruption('lifecycle-paused'));
  }).toJS;
  probeLog('supported:${backend.supported}');
}
