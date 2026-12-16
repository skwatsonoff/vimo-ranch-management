// VIMO Voice 2.0: live words while speaking. Checks the controller's
// routing rules (each sentence transcribed once, partials never acted on,
// fail-safe fallback) and the bridge ticket client.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_management/main.dart';
import 'package:ranch_management/voice_capture.dart';

class FakeAsr implements SpeechToTextService {
  final List<Completer<String?>> calls = [];
  @override
  String get name => 'fake';
  @override
  bool get configured => true;
  @override
  Future<String?> transcribe(
    Uint8List wav, {
    required String locale,
    List<String> hints = const [],
  }) {
    final c = Completer<String?>();
    calls.add(c);
    return c.future;
  }
}

class FakeLive implements LiveWords {
  bool on = true;
  final List<Completer<LiveTicket>> asks = [];
  List<String> lastHints = const [];
  @override
  bool get enabled => on;
  @override
  Future<LiveTicket> ticket({List<String> hints = const []}) {
    lastHints = hints;
    final c = Completer<LiveTicket>();
    asks.add(c);
    return c.future;
  }
}

const ticket = LiveTicket(
  'wss://generativelanguage.googleapis.com/ws/x.BidiGenerateContentConstrained',
  'auth_tokens/secret-token',
  '{"model":"models/gemini-transcribe-live-1"}',
);

void main() {
  late FakeCaptureBackend mic;
  late FakeAsr asr;
  late FakeLive live;
  late VoiceCaptureController voice;
  late List<String> heard;
  late List<String> partials;
  late List<CaptureError> missed;
  late List<Map<String, Object?>> logs;
  late List<String> clips;

  setUp(() {
    mic = FakeCaptureBackend();
    asr = FakeAsr();
    live = FakeLive();
    heard = [];
    partials = [];
    missed = [];
    logs = [];
    clips = [];
    voice = VoiceCaptureController(
      backend: mic,
      speechToText: asr,
      locale: 'ta-IN',
      hints: const ['கண்மணி'],
      live: live,
      keepClip: (text, wav) => clips.add('$text:${wav.length}'),
      log: (t, d) => logs.add({'type': t, ...d}),
    );
    voice.transcripts.listen(heard.add);
    voice.partials.listen(partials.add);
    voice.missed.listen(missed.add);
  });
  tearDown(() => voice.dispose());

  Future<int> listening() async {
    final gen = voice.startFromTap();
    mic.ready();
    await pumpEventQueue();
    return gen;
  }

  test(
    'tap: mic opens first, live expected in the same gesture, ticket then link',
    () async {
      final gen = voice.startFromTap();
      expect(mic.calls, ['start:$gen', 'expectLive:$gen']);
      expect(live.lastHints, ['கண்மணி']);
      live.asks.single.complete(ticket);
      await pumpEventQueue();
      expect(mic.calls.last, 'connectLive:$gen');
      expect(mic.ticket, same(ticket));
      expect(
        jsonEncode(logs),
        isNot(contains('secret-token')),
        reason: 'ticket never logged',
      );
      expect('$ticket', isNot(contains('secret')));
    },
  );

  test('live off: exactly the old sentence path, no live calls', () async {
    live.on = false;
    final gen = await listening();
    expect(mic.calls, ['start:$gen']);
    expect(live.asks, isEmpty);
    mic.speak(gen);
    expect(asr.calls.length, 1);
  });

  test(
    'partials are display only; the final words go on once, with the clip kept',
    () async {
      final gen = await listening();
      live.asks.single.complete(ticket);
      await pumpEventQueue();
      mic.liveWords(gen, 'partial', text: 'கண்மணி');
      mic.liveWords(gen, 'partial', text: 'கண்மணி அஞ்சு');
      await pumpEventQueue();
      expect(partials, ['கண்மணி', 'கண்மணி அஞ்சு']);
      expect(heard, isEmpty, reason: 'a partial never enters the dialogue');
      mic.speakLive(gen, 1);
      expect(voice.phase, CapturePhase.processing);
      expect(
        asr.calls,
        isEmpty,
        reason: 'a live sentence is never sent to the sentence path too',
      );
      mic.liveWords(gen, 'final', text: ' கண்மணி  அஞ்சு லிட்டர் ');
      await pumpEventQueue();
      expect(heard, ['கண்மணி அஞ்சு லிட்டர்']);
      expect(clips, ['கண்மணி அஞ்சு லிட்டர்:44']);
      expect(voice.phase, CapturePhase.listening);
      // Repeated or late events for the same sentence do nothing more.
      mic.liveWords(gen, 'final', text: 'கண்மணி அஞ்சு லிட்டர்');
      await pumpEventQueue();
      expect(clips.length, 1);
      expect(jsonEncode(logs), isNot(contains('கண்மணி')));
    },
  );

  test(
    'no ticket (billing, quota, off): link cancelled, waiting sentence goes batch once',
    () async {
      final gen = await listening();
      mic.speakLive(gen, 1);
      live.asks.single.completeError(const LiveUnavailable('billing'));
      await pumpEventQueue();
      expect(mic.calls, contains('cancelLive:$gen:billing'));
      expect(voice.liveState, 'off');
      mic.liveWords(gen, 'unsent', utt: 1);
      await pumpEventQueue();
      expect(asr.calls.length, 1);
      asr.calls.single.complete('கண்மணி அஞ்சு');
      await pumpEventQueue();
      expect(heard, ['கண்மணி அஞ்சு']);
    },
  );

  test(
    'lost on a failed link: asked again, never re-sent; three in a row stop',
    () async {
      final gen = await listening();
      live.asks.single.complete(ticket);
      await pumpEventQueue();
      mic.speakLive(gen, 1);
      mic.liveWords(gen, 'lost', utt: 1);
      await pumpEventQueue();
      expect(missed, [CaptureError.recognitionUnavailable]);
      expect(asr.calls, isEmpty);
      expect(voice.phase, CapturePhase.listening);
      for (var u = 2; u <= VoiceCaptureController.missedLimit; u++) {
        mic.speakLive(gen, u);
        mic.liveWords(gen, 'lost', utt: u);
      }
      await pumpEventQueue();
      expect(voice.phase, CapturePhase.error);
      expect(mic.calls.last, 'stop:$gen:asr-recognitionUnavailable');
    },
  );

  test(
    'stale generation: live words after stop or a new tap are ignored',
    () async {
      final gen = await listening();
      live.asks.single.complete(ticket);
      await pumpEventQueue();
      mic.speakLive(gen, 1);
      voice.stop();
      mic.liveWords(gen, 'final', text: 'கண்மணி அஞ்சு லிட்டர்');
      mic.liveWords(gen, 'partial', text: 'கண்மணி');
      await pumpEventQueue();
      expect(heard, isEmpty);
      expect(partials, isEmpty);
      // A late ticket for an older generation is not used either.
      final gen2 = voice.startFromTap();
      voice.stop();
      live.asks.last.complete(ticket);
      await pumpEventQueue();
      expect(mic.calls, isNot(contains('connectLive:$gen2')));
    },
  );

  test('idle close reopens with a new one-use ticket, at most twice', () async {
    final gen = await listening();
    live.asks.single.complete(ticket);
    await pumpEventQueue();
    for (var i = 0; i < 4; i++) {
      mic.liveWords(gen, 'state', state: 'closed');
      await pumpEventQueue();
      if (live.asks.length > i + 1) live.asks.last.complete(ticket);
      await pumpEventQueue();
    }
    expect(live.asks.length, 1 + VoiceCaptureController.liveReopenLimit);
  });

  test(
    'quickEnd asks the platform for a shorter pause only while listening',
    () async {
      final gen = await listening();
      voice.quickEnd();
      expect(mic.calls.last, 'endSilence:$gen:450');
      voice.pause();
      final before = mic.calls.length;
      voice.quickEnd();
      expect(mic.calls.length, before);
    },
  );

  test('an empty sentence returns to listening silently', () async {
    final gen = await listening();
    live.asks.single.complete(ticket);
    await pumpEventQueue();
    mic.speakLive(gen, 1);
    mic.liveWords(gen, 'empty', utt: 1);
    await pumpEventQueue();
    expect(voice.phase, CapturePhase.listening);
    expect(heard, isEmpty);
    expect(missed, isEmpty);
  });

  group('BridgeLiveWords', () {
    Map<String, dynamic> good() => {
      'ok': true,
      'schema': 'vimo.live.v1',
      'url':
          'wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContentConstrained',
      'token': 'auth_tokens/abc',
      'setup': {'model': 'models/gemini-transcribe-live-1'},
    };

    test(
      'asks op live with opt-in and clean hints; returns the locked setup',
      () async {
        late String op;
        late Map<String, Object?> sent;
        final w = BridgeLiveWords(
          ready: () => true,
          call: (o, f) async {
            op = o;
            sent = f;
            return good();
          },
        );
        final t = await w.ticket(hints: ['கண்மணி', ' ', 'x' * 41]);
        expect(op, 'live');
        expect(sent['geminiVoiceOptIn'], true);
        expect(sent['hints'], ['கண்மணி']);
        expect(t.token, 'auth_tokens/abc');
        expect(
          jsonDecode(t.setupJson)['model'],
          'models/gemini-transcribe-live-1',
        );
      },
    );

    test('refuses a reply that is not exactly a Google live ticket', () async {
      for (final change in <void Function(Map<String, dynamic>)>[
        (m) => m['schema'] = 'other',
        (m) => m['url'] = 'wss://evil.example.com/ws/x',
        (m) => m['url'] = 'ws://generativelanguage.googleapis.com/ws/x',
        (m) => m['token'] = '',
        (m) => m['token'] = 'a b',
        (m) => m['setup'] = 'x',
        (m) => m.remove('setup'),
      ]) {
        final reply = good();
        change(reply);
        final w = BridgeLiveWords(
          ready: () => true,
          call: (o, f) async => reply,
        );
        await expectLater(
          w.ticket(),
          throwsA(
            isA<LiveUnavailable>().having((e) => e.code, 'code', 'reply'),
          ),
        );
      }
    });

    test('bridge errors map to short codes', () async {
      for (final code in [
        'off',
        'quota',
        'billing',
        'consent',
        'access',
        'weird',
      ]) {
        final w = BridgeLiveWords(
          ready: () => true,
          call: (o, f) async => throw StateError(code),
        );
        await expectLater(
          w.ticket(),
          throwsA(
            isA<LiveUnavailable>().having(
              (e) => e.code,
              'code',
              code == 'weird' ? 'unavailable' : code,
            ),
          ),
        );
      }
    });

    test('off unless this phone chose it and the bridge allows it', () {
      VoiceDriveState.reset();
      expect(BridgeLiveWords().enabled, isFalse);
      expect(BridgeLiveWords(ready: () => false).enabled, isFalse);
    });
  });
}
