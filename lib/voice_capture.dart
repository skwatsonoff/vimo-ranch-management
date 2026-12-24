/// One owner for the microphone in VIMO's voice screens, with a real state
/// machine instead of "permission allowed means listening".
///
/// * [VoiceCaptureController.startFromTap] must be called synchronously from
///   the owner's tap: the platform capture (web/vimo_mic.js on the web) opens
///   the microphone and unlocks audio inside that gesture.
/// * Each start gets a new generation. Results, errors and speech replies that
///   belong to an older generation are ignored, so a late transcript, a late
///   Gemini answer or a late permission answer can never act after Stop, an
///   interruption or a restart.
/// * An interruption (audio session interrupted, track muted or ended, page
///   hidden, app paused, route change) stops capture, discards buffered audio
///   and pending transcripts, and waits for an explicit Resume tap. VIMO never
///   restarts the microphone by itself after an interruption.
/// * VIMO's own voice is not an interruption. Where the phone takes the
///   microphone away for it (Safari on iOS 27.0 to 27.3), the platform opens
///   it again in the same session once VIMO is quiet: [recovering] is true
///   for that moment, and the screen does not claim to listen.
/// * Microphone, speech-to-text and the spoken reply are separate: a missing
///   Tamil voice or speech service never blocks the microphone or the text
///   reply, and an unavailable speech-to-text service is reported as such.
/// * Live words (VIMO Voice 2.0, behind the owner's switch): when [LiveWords]
///   is enabled, the platform streams each sentence to a live speech-to-text
///   link while it is spoken. Interim words go to [partials] for display
///   only; only a sentence's final words reach [transcripts]. Each sentence
///   is transcribed exactly once: live, or (if the link could not take any of
///   its audio) by [speechToText]. A sentence whose audio left on a link that
///   then failed is "missed" and asked again, never sent a second time.
library;

import 'dart:async';
import 'dart:typed_data';

/// What the screen shows. Only [listening] means VIMO can hear.
enum CapturePhase {
  /// Nothing started yet: the screen offers "Start listening".
  idle,

  /// The microphone is being opened; the browser may be asking.
  connecting,

  /// Safari needs one more tap to start sound after the permission prompt.
  needsTap,

  /// A live microphone delivered real audio: VIMO is listening.
  listening,

  /// A sentence was heard and is being written down.
  processing,

  /// VIMO is speaking its reply (input is gated off meanwhile).
  speaking,

  /// The owner paused, or VIMO is waiting between turns.
  paused,

  /// The platform took the audio away (call, another app, page hidden).
  interrupted,

  /// Something failed: see [VoiceCaptureController.error].
  error,

  /// The owner stopped, or the screen closed.
  stopped,
}

/// Why capture cannot run, with what the screen should offer.
enum CaptureError {
  /// The owner refused the prompt (it can be asked again).
  denied,

  /// The site or app is blocked in settings; only settings can change it.
  blocked,

  /// Another app holds the microphone.
  busy,

  /// The microphone opened but delivered no audio frames.
  noFrames,

  /// The microphone opened but its track stayed muted.
  muted,

  /// No microphone, insecure page, no Web Audio, or a policy block.
  unsupported,

  /// The speech-to-text service is not set up or cannot be reached.
  recognitionUnavailable,

  /// No internet connection for the speech-to-text service.
  offline,

  /// The free speech-to-text quota is used up for now.
  quota,

  /// Starting took too long.
  timeout,

  /// Anything else.
  other,
}

/// Maps a capture failure code from the platform to [CaptureError].
CaptureError captureErrorFromCode(String code) {
  final base = code.split(':').first;
  if (base == 'not-allowed') {
    return code.endsWith(':blocked')
        ? CaptureError.blocked
        : CaptureError.denied;
  }
  return switch (base) {
    'audio-busy' => CaptureError.busy,
    'no-frames' => CaptureError.noFrames,
    'muted' => CaptureError.muted,
    'no-microphone' ||
    'unsupported' ||
    'insecure' ||
    'policy-blocked' ||
    'audio-context' ||
    'no-track' => CaptureError.unsupported,
    'timeout' => CaptureError.timeout,
    _ => CaptureError.other,
  };
}

/// Interruption reasons the platform can report. None of them identifies a
/// phone call: a browser cannot know that. Only a native signal that really
/// names a call sets [CaptureInterruption.isCall].
class CaptureInterruption {
  final String reason;
  final bool isCall;
  const CaptureInterruption(this.reason, {this.isCall = false});
}

/// One finished sentence from the microphone, held only in memory.
class CapturedSpeech {
  final int generation;
  final Uint8List wav;
  final double seconds;

  /// The sentence's id within its generation (0 when not numbered).
  final int utterance;

  /// The sentence went to the live link: this WAV is only its clip.
  final bool live;
  const CapturedSpeech(
    this.generation,
    this.wav,
    this.seconds, {
    this.utterance = 0,
    this.live = false,
  });
}

/// Events from the platform capture.
sealed class CaptureEvent {
  final int generation;
  const CaptureEvent(this.generation);
}

class CapturePhaseEvent extends CaptureEvent {
  final String phase;
  final String? reason;
  final String? code;
  const CapturePhaseEvent(
    super.generation,
    this.phase, {
    this.reason,
    this.code,
  });
}

class CaptureLevelEvent extends CaptureEvent {
  final double level;
  const CaptureLevelEvent(super.generation, this.level);
}

class CaptureSpeechEvent extends CaptureEvent {
  final CapturedSpeech speech;
  CaptureSpeechEvent(this.speech) : super(speech.generation);
}

/// Live words for one sentence, or the live link's state.
///
/// [kind]: 'partial' (interim words, display only), 'final' (the sentence's
/// words), 'unsent' (none of its audio left: transcribe its WAV instead),
/// 'lost' (its audio left but no words came: ask again), 'empty' (nothing
/// was said), 'state' ([state] is pending, connecting, open, closed, failed).
class CaptureLiveEvent extends CaptureEvent {
  final String kind;
  final int utterance;
  final String text;
  final String? state;
  final String? reason;
  const CaptureLiveEvent(
    super.generation,
    this.kind, {
    this.utterance = 0,
    this.text = '',
    this.state,
    this.reason,
  });
}

class CaptureDiagEvent extends CaptureEvent {
  final Map<String, Object?> details;
  const CaptureDiagEvent(super.generation, this.details);
}

/// The platform capture: web/vimo_mic.js on the web, a fake in tests.
abstract class CaptureBackend {
  /// Whether capture can run here at all.
  bool get supported;

  /// Opens the microphone for [generation]. Must start its work
  /// synchronously (inside the tap). Completes with 'ready', or throws a
  /// [CaptureFailure] with the platform's code.
  Future<void> start(int generation);

  /// The extra tap Safari may need after the permission prompt.
  Future<void> resumeAudio(int generation);

  /// Drops input while VIMO speaks.
  void gate(int generation, bool on);

  /// Releases the microphone and every buffer.
  void stop(int generation, String reason);

  /// Live words: sentences spoken from now on wait for a live link (call
  /// right after [start], inside the tap).
  void expectLive(int generation);

  /// Opens the live link with a short-lived ticket from the bridge.
  void connectLive(int generation, LiveTicket ticket);

  /// No live link this time: waiting sentences go to [SpeechToTextService].
  void cancelLive(int generation, String reason);

  /// The words so far already make a full entry: end the sentence after a
  /// shorter pause ([ms], clamped by the platform to a safe minimum).
  void endSilence(int generation, int ms);

  Stream<CaptureEvent> get events;
}

/// A short-lived, one-use permission to stream to the live speech-to-text
/// service, from the owner's bridge. Memory only; never logged or stored.
class LiveTicket {
  final String url;
  final String token;

  /// The exact setup the token is locked to (JSON).
  final String setupJson;
  const LiveTicket(this.url, this.token, this.setupJson);

  @override
  String toString() => 'LiveTicket(<redacted>)';
}

/// Why no live link could be made (the sentence path still works).
class LiveUnavailable implements Exception {
  final String code;
  const LiveUnavailable(this.code);
  @override
  String toString() => 'LiveUnavailable($code)';
}

/// Live words while speaking. [enabled] is checked at each tap.
abstract class LiveWords {
  bool get enabled;

  /// A fresh ticket for one live session. Throws [LiveUnavailable].
  Future<LiveTicket> ticket({List<String> hints = const []});
}

class CaptureFailure implements Exception {
  final String code;
  const CaptureFailure(this.code);
  @override
  String toString() => 'CaptureFailure($code)';
}

/// Speech-to-text for one sentence.
abstract class SpeechToTextService {
  /// Short name for the diagnostics log and the status panel.
  String get name;

  /// Whether the service is set up (it may still fail when called).
  bool get configured;

  /// Writes down [wav]. Returns null when nothing was understood. Throws
  /// [SpeechServiceFailure] when the service cannot help.
  Future<String?> transcribe(
    Uint8List wav, {
    required String locale,
    List<String> hints = const [],
  });
}

class SpeechServiceFailure implements Exception {
  final CaptureError error;
  const SpeechServiceFailure(this.error);
  @override
  String toString() => 'SpeechServiceFailure(${error.name})';
}

/// One sentence could not be written down this time (the service was busy,
/// slow or briefly unreachable). The microphone stays open: VIMO asks the
/// owner to say it again. Several in a row stop the session as [error].
class SpeechMissed implements Exception {
  final CaptureError error;
  const SpeechMissed(this.error);
  @override
  String toString() => 'SpeechMissed(${error.name})';
}

/// No speech-to-text service is set up: say so instead of pretending.
class UnavailableSpeechToText implements SpeechToTextService {
  const UnavailableSpeechToText();
  @override
  String get name => 'none';
  @override
  bool get configured => false;
  @override
  Future<String?> transcribe(
    Uint8List wav, {
    required String locale,
    List<String> hints = const [],
  }) async =>
      throw const SpeechServiceFailure(CaptureError.recognitionUnavailable);
}

/// How long the owner waited for the words of one sentence.
class SentenceTiming {
  final bool live;
  final int? firstWordsMs, wordsMs;
  const SentenceTiming({this.live = false, this.firstWordsMs, this.wordsMs});
}

/// Owns the microphone for one voice screen.
class VoiceCaptureController {
  VoiceCaptureController({
    required this.backend,
    required this.speechToText,
    required this.locale,
    this.hints = const [],
    this.log,
    this.live,
    this.keepClip,
    this.onDemand = false,
    this.startTimeout = const Duration(seconds: 45),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    _sub = backend.events.listen(_onEvent);
  }

  final CaptureBackend backend;
  SpeechToTextService speechToText;
  String locale;
  List<String> hints;

  /// Redacted diagnostics: phases, codes and timings, never audio or text.
  final void Function(String type, Map<String, Object?> details)? log;

  /// Live words while speaking (null or disabled: sentence by sentence).
  LiveWords? live;
  final bool onDemand;
  int _ticketEpoch = 0, _lastResolved = 0;

  DateTime? _speechAt, _speechEndedAt;
  int? _firstWordsMs;

  /// How quick the last sentence was: from the start of speech to its first
  /// words, and from its end to the full words.
  SentenceTiming timing = const SentenceTiming();

  void _measure({required bool live}) {
    final ended = _speechEndedAt;
    timing = SentenceTiming(
      live: live,
      firstWordsMs: _firstWordsMs,
      wordsMs: ended == null ? null : _clock().difference(ended).inMilliseconds,
    );
    _firstWordsMs = null;
  }

  /// Words came over the present link: worth opening again when it ends.
  bool _linkUsed = false;

  /// Receives each live sentence's final words with its audio (memory only),
  /// so a confirmed entry can become a VIMO AI training sample.
  final void Function(String text, Uint8List wav)? keepClip;

  /// How long the whole start (including an open permission prompt) may
  /// take before the screen offers to try again.
  final Duration startTimeout;
  final DateTime Function() _clock;
  late final StreamSubscription<CaptureEvent> _sub;

  final _phases = StreamController<CapturePhase>.broadcast();
  final _transcripts = StreamController<String>.broadcast();
  final _activity = StreamController<void>.broadcast();
  final _levels = StreamController<double>.broadcast();
  final _missed = StreamController<CaptureError>.broadcast();
  final _partials = StreamController<String>.broadcast();
  final _recoveries = StreamController<bool>.broadcast();
  bool _recovering = false;

  /// Clips of live sentences waiting for their words, by sentence id.
  final Map<int, CapturedSpeech> _liveClips = {};

  /// Live links reopened in this generation after an idle close.
  int _liveReopens = 0;
  static const liveReopenLimit = 2;

  /// Whether the live link of the current generation is wanted and alive.
  String _liveState = 'off';
  String get liveState => _liveState;

  /// Sentences in a row that could not be written down.
  int _missedInRow = 0;

  /// After this many misses in a row the session stops and says why.
  static const missedLimit = 3;

  int _generation = 0;
  CapturePhase _phase = CapturePhase.idle;
  CaptureError? _error;
  CaptureInterruption? _interruption;
  Timer? _watchdog;
  DateTime? _tapAt;
  bool _disposed = false;
  int _inFlight = 0;

  int get generation => _generation;
  CapturePhase get phase => _phase;
  CaptureError? get error => _error;
  CaptureInterruption? get interruption => _interruption;

  /// The microphone is open for this session (listening, thinking or
  /// speaking between turns).
  bool get open => const {
    CapturePhase.listening,
    CapturePhase.processing,
    CapturePhase.speaking,
    CapturePhase.paused,
  }.contains(_phase);

  Stream<CapturePhase> get phases => _phases.stream;

  /// Each sentence written down, for the current generation only.
  Stream<String> get transcripts => _transcripts.stream;
  Stream<void> get activity => _activity.stream;
  Stream<double> get levels => _levels.stream;

  /// A sentence was heard but could not be written down; still listening.
  Stream<CaptureError> get missed => _missed.stream;

  /// Interim words of the sentence being spoken (live words only). Display
  /// only: never acted on.
  Stream<String> get partials => _partials.stream;

  /// The microphone is coming back after VIMO's own voice took it.
  bool get recovering => _recovering;
  Stream<bool> get recoveries => _recoveries.stream;

  void _setRecovering(bool on) {
    if (_disposed || on == _recovering) return;
    _recovering = on;
    _log('capture_recovering', {'on': on});
    _recoveries.add(on);
  }

  /// Whether [generation] is still the live session.
  bool isCurrent(int generation) =>
      !_disposed && generation == _generation && open;

  void _set(CapturePhase next, {CaptureError? error}) {
    if (_disposed) return;
    _error = error;
    if (next == _phase && error == null) return;
    _phase = next;
    if (!open) _setRecovering(false);
    _log('capture_phase', {
      'phase': next.name,
      if (error != null) 'error': error.name,
      if (_interruption != null && next == CapturePhase.interrupted)
        'reason': _interruption!.reason,
    });
    _phases.add(next);
  }

  void _log(String type, Map<String, Object?> details) {
    try {
      log?.call(type, {
        'gen': _generation,
        if (_tapAt != null)
          'msSinceTap': _clock().difference(_tapAt!).inMilliseconds,
        ...details,
      });
    } catch (_) {}
  }

  /// Call synchronously from the owner's tap ("Start listening" or "Resume
  /// listening"). Returns the new generation.
  int startFromTap() {
    if (_disposed) return _generation;
    if (_phase == CapturePhase.needsTap) {
      final generation = _generation;
      _tapAt = _clock();
      _set(CapturePhase.connecting);
      unawaited(_await(backend.resumeAudio(generation), generation));
      return generation;
    }
    if (!backend.supported) {
      _set(CapturePhase.error, error: CaptureError.unsupported);
      return _generation;
    }
    if (!speechToText.configured) {
      // No point opening the microphone when nothing can write it down.
      _set(CapturePhase.error, error: CaptureError.recognitionUnavailable);
      return _generation;
    }
    final generation = ++_generation;
    _inFlight = 0;
    _interruption = null;
    _missedInRow = 0;
    _liveClips.clear();
    _liveReopens = 0;
    _lastResolved=0;
    _linkUsed = false;
    _liveState = 'off';
    _tapAt = _clock();
    _set(CapturePhase.connecting);
    // Synchronous: the platform opens the microphone inside this gesture.
    final started = backend.start(generation);
    // The link opens with the microphone, so the first sentence already
    // shows its words while it is spoken.
    final wantLive = _liveEnabled();
    if (wantLive) {
      _liveState = 'pending';
      backend.expectLive(generation);
    }
    unawaited(_await(started, generation));
    // The ticket comes while the microphone opens; speech waits for it.
    if (wantLive) unawaited(_openLive(generation));
    return generation;
  }

  bool _liveEnabled() {
    try {
      return live?.enabled == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _openLive(int generation) async {
    final epoch=++_ticketEpoch;
    final source = live;
    if (source == null) return;
    final asked = _clock();
    try {
      final ticket = await source.ticket(hints: hints);
      if (_disposed || generation != _generation || epoch!=_ticketEpoch) return;
      _log('live_ticket', {'ms': _clock().difference(asked).inMilliseconds});
      backend.connectLive(generation, ticket);
    } catch (error) {
      if (_disposed || generation != _generation) return;
      if (epoch!=_ticketEpoch) return;
      final code = error is LiveUnavailable ? error.code : 'error';
      _log('live_unavailable', {'error': code});
      _liveState = 'off';
      // Sentences already waiting go to the sentence path; nothing was sent.
      backend.cancelLive(generation, code);
    }
  }

  Future<void> _await(Future<void> started, int generation) async {
    _watchdog?.cancel();
    _watchdog = Timer(startTimeout, () {
      if (generation != _generation || _phase != CapturePhase.connecting) {
        return;
      }
      backend.stop(generation, 'timeout');
      _set(CapturePhase.error, error: CaptureError.timeout);
    });
    try {
      await started;
      if (generation != _generation || _phase != CapturePhase.connecting) {
        return;
      }
      _watchdog?.cancel();
      _log('capture_ready', const {});
      _set(CapturePhase.listening);
    } on CaptureFailure catch (failure) {
      if (generation != _generation) return;
      _watchdog?.cancel();
      if (failure.code == 'cancelled' || failure.code == 'stale-generation') {
        return;
      }
      if (failure.code == 'needs-gesture') {
        _set(CapturePhase.needsTap);
        return;
      }
      if (failure.code == 'interruption-active' ||
          failure.code == 'interrupted') {
        _interruption ??= const CaptureInterruption('active');
        _set(CapturePhase.interrupted);
        return;
      }
      _set(CapturePhase.error, error: captureErrorFromCode(failure.code));
    } catch (error) {
      if (generation != _generation) return;
      _watchdog?.cancel();
      _set(CapturePhase.error, error: CaptureError.other);
    }
  }

  void _onEvent(CaptureEvent event) {
    if (_disposed || event.generation != _generation) return;
    switch (event) {
      case CapturePhaseEvent(phase: 'interrupted', :final reason):
        interrupt(
          CaptureInterruption(reason ?? 'platform'),
          fromPlatform: true,
        );
      case CapturePhaseEvent(phase: 'error', :final code)
          when _phase != CapturePhase.connecting &&
              _phase != CapturePhase.error:
        _set(CapturePhase.error, error: captureErrorFromCode(code ?? 'other'));
      case CapturePhaseEvent(phase: 'recovering'):
        if (open) _setRecovering(true);
      case CapturePhaseEvent(phase: 'recovered'):
        _setRecovering(false);
      case CapturePhaseEvent(phase: 'speech-end'):
        _speechEndedAt = _clock();
      case CapturePhaseEvent(phase: 'speech-start'):
        _speechAt = _clock();
        _speechEndedAt = null;
        _firstWordsMs = null;
        if (_phase == CapturePhase.listening || _phase == CapturePhase.processing) {
          _activity.add(null);
        }
      case CapturePhaseEvent():
        break;
      case CaptureLevelEvent(:final level):
        if (_phase == CapturePhase.listening) _levels.add(level);
      case CaptureSpeechEvent(:final speech) when speech.live:
        _holdLiveClip(speech);
      case CaptureSpeechEvent(:final speech):
        unawaited(_transcribe(speech));
      case CaptureLiveEvent():
        _onLive(event);
      case CaptureDiagEvent(:final details):
        _log('capture_diag', details);
    }
  }

  /// A live sentence ended: keep its clip until its words arrive.
  void _holdLiveClip(CapturedSpeech speech) {
    if (!isCurrent(speech.generation)) return;
    if (_phase != CapturePhase.listening && _phase != CapturePhase.processing) {
      return;
    }
    while (_liveClips.length >= 6) {
      _liveClips.remove(_liveClips.keys.first);
    }
    _liveClips[speech.utterance] = speech;
    _set(CapturePhase.processing);
  }

  void _onLive(CaptureLiveEvent event) {
    if (!isCurrent(event.generation)) return;
    switch (event.kind) {
      case 'ticket':
        if (!onDemand) return;
        if (!_liveEnabled()) {
          backend.cancelLive(event.generation,'disabled');
        } else {
          unawaited(_openLive(event.generation));
        }
      case 'state':
        _liveState = event.state ?? _liveState;
        _log('live_state', {
          'state': _liveState,
          if (event.reason != null) 'reason': event.reason,
        });
        if (onDemand) {
          if (_liveState=='closed' || _liveState=='failed') _ticketEpoch++;
          _phases.add(_phase);
          if (_liveState == 'closed' && event.reason == 'socket-closed' &&
              _linkUsed && _liveEnabled()) {
            // Google closed a link that was in use (its time limit): open the
            // next one now, not when the owner is already speaking.
            _linkUsed = false;
            backend.expectLive(event.generation);
            unawaited(_openLive(event.generation));
          }
        }
        if (!onDemand && _liveState == 'closed' &&
            _liveReopens < liveReopenLimit &&
            _liveEnabled()) {
          // The link closed between sentences (time limit or idle): a new
          // one-use ticket opens a new link; meanwhile sentences go batch.
          _liveReopens++;
          unawaited(_openLive(event.generation));
        }
      case 'partial':
        if (_phase == CapturePhase.listening ||
            _phase == CapturePhase.processing) {
          final text = event.text.trim();
          if (text.isEmpty) return;
          final began = _speechAt;
          if (began != null) {
            _firstWordsMs ??= _clock().difference(began).inMilliseconds;
          }
          _partials.add(text);
        }
      case 'final':
        if (onDemand && (event.utterance <= _lastResolved || !_liveClips.containsKey(event.utterance))) return;
        _lastResolved=event.utterance;
        _linkUsed = true;
        final clip = _liveClips.remove(event.utterance);
        final text = event.text.replaceAll(RegExp(r'\s+'), ' ').trim();
        _log('asr_done', {
          'service': 'gemini-live',
          'seconds': clip?.seconds,
          'empty': text.isEmpty,
        });
        _missedInRow = 0;
        _backToListening();
        if (text.isEmpty) return;
        if (clip != null) {
          try {
            keepClip?.call(text, clip.wav);
          } catch (_) {}
        }
        _measure(live: true);
        _transcripts.add(text);
      case 'empty':
        _liveClips.remove(event.utterance);
        _backToListening();
      case 'lost':
      case 'unsent':
        if (event.kind == 'lost' && !onDemand) {
          _liveClips.remove(event.utterance);
          _log('asr_missed', {'error': 'live-lost', 'inRow': _missedInRow + 1});
          _miss(event.generation, CaptureError.recognitionUnavailable);
          return;
        }
        // Claim the WAV once. A late socket final has no clip and is ignored.
        // Never promote interim words or retry a quota failure here.
        final clip = _liveClips.remove(event.utterance);
        if (clip == null) {
          _backToListening();
          return;
        }
        if (_phase == CapturePhase.processing) _set(CapturePhase.listening);
        unawaited(
          _transcribe(CapturedSpeech(clip.generation, clip.wav, clip.seconds)),
        );
    }
  }

  void _backToListening() {
    if (_phase == CapturePhase.processing &&
        _inFlight == 0 &&
        _liveClips.isEmpty) {
      _set(CapturePhase.listening);
    }
  }

  /// One sentence could not be written down: ask again, or stop after
  /// [missedLimit] in a row.
  void _miss(int generation, CaptureError error) {
    _missedInRow++;
    if (_missedInRow >= missedLimit) {
      _missedInRow = 0;
      backend.stop(generation, 'asr-${error.name}');
      _generation++;
      _set(CapturePhase.error, error: error);
      return;
    }
    if (_phase == CapturePhase.processing && _inFlight <= 1) {
      _set(CapturePhase.listening);
    }
    _missed.add(error);
  }

  /// The words so far already make a full entry: end this sentence after a
  /// shorter pause (live words only; the platform keeps a safe minimum).
  void quickEnd([int ms = 450]) {
    if (_disposed || _phase != CapturePhase.listening) return;
    backend.endSilence(_generation, ms);
  }

  Future<void> _transcribe(CapturedSpeech speech) async {
    final generation = speech.generation;
    if (!isCurrent(generation) ||
        (_phase != CapturePhase.listening &&
            _phase != CapturePhase.processing)) {
      return;
    }
    _inFlight++;
    _set(CapturePhase.processing);
    final started = _clock();
    try {
      String? text;
      for (final chunk in splitMilkWav(speech.wav)) {
        if (!isCurrent(generation)) return;
        final words=await speechToText.transcribe(chunk,locale:locale,hints:hints);
        if (words==null || words.trim().isEmpty) {text=null; break;}
        text=joinMilkWords(text ?? '',words);
      }
      // A late answer for an older session never reaches the dialogue.
      if (!isCurrent(generation)) {
        _log('asr_late_dropped', const {});
        return;
      }
      _log('asr_done', {
        'service': speechToText.name,
        'ms': _clock().difference(started).inMilliseconds,
        'seconds': speech.seconds,
        'empty': text == null || text.trim().isEmpty,
      });
      _missedInRow = 0;
      if (_phase == CapturePhase.processing &&
          _inFlight <= 1 &&
          _liveClips.isEmpty) {
        _set(CapturePhase.listening);
      }
      if (text != null && text.trim().isNotEmpty) {
        _measure(live: false);
        _transcripts.add(text.trim());
      }
    } on SpeechMissed catch (miss) {
      if (!isCurrent(generation)) return;
      _log('asr_missed', {
        'error': miss.error.name,
        'inRow': _missedInRow + 1,
        'ms': _clock().difference(started).inMilliseconds,
      });
      _miss(generation, miss.error);
    } on SpeechServiceFailure catch (failure) {
      if (!isCurrent(generation)) return;
      backend.stop(generation, 'asr-${failure.error.name}');
      _generation++;
      _set(CapturePhase.error, error: failure.error);
    } catch (_) {
      if (!isCurrent(generation)) return;
      if (_phase == CapturePhase.processing) _set(CapturePhase.listening);
    } finally {
      // Previous sessions may still be waiting for a network reply.
      if (generation == _generation) {
        _inFlight--;
        _backToListening();
      }
    }
  }

  /// Number of sentences still being written down (for tests).
  int get inFlight => _inFlight;

  /// VIMO is about to speak: input off, half-heard speech dropped.
  void beginSpeaking() {
    if (!open) return;
    backend.gate(_generation, true);
    _set(CapturePhase.speaking);
  }

  /// VIMO finished speaking: listen again, only if the session is still
  /// the same, live, foreground one.
  void endSpeaking() {
    if (_phase != CapturePhase.speaking && _phase != CapturePhase.paused) {
      return;
    }
    backend.gate(_generation, false);
    _set(CapturePhase.listening);
  }

  /// Pause between turns without closing the microphone.
  void pause() {
    if (!open) return;
    backend.gate(_generation, true);
    _set(CapturePhase.paused);
  }

  /// The platform (or the app lifecycle) took the audio away. Everything
  /// in flight is dropped; only a new tap starts again.
  void interrupt(CaptureInterruption why, {bool fromPlatform = false}) {
    if (_disposed) return;
    if (_phase == CapturePhase.idle ||
        _phase == CapturePhase.stopped ||
        _phase == CapturePhase.interrupted) {
      return;
    }
    final old = _generation;
    if (!fromPlatform) backend.stop(old, 'interrupt-${why.reason}');
    _generation++;
    _liveClips.clear();
    _liveState = 'off';
    _watchdog?.cancel();
    _interruption = why;
    _set(CapturePhase.interrupted);
  }

  /// Stop, navigation, sign-out or session timeout.
  void stop([String reason = 'stop']) {
    if (_disposed) return;
    backend.stop(_generation, reason);
    _generation++;
    _liveClips.clear();
    _liveState = 'off';
    _watchdog?.cancel();
    if (_phase != CapturePhase.idle) _set(CapturePhase.stopped);
  }

  Future<void> dispose() async {
    if (_disposed) return;
    stop('dispose');
    _disposed = true;
    _watchdog?.cancel();
    await _sub.cancel();
    await _phases.close();
    await _transcripts.close();
    await _activity.close();
    await _levels.close();
    await _missed.close();
    await _partials.close();
    await _recoveries.close();
  }
}

/// A test backend: records calls and lets tests drive events.
class FakeCaptureBackend implements CaptureBackend {
  FakeCaptureBackend({this.supported = true});

  @override
  final bool supported;
  final _events = StreamController<CaptureEvent>.broadcast(sync: true);
  final List<String> calls = [];
  Completer<void>? pendingStart;
  bool gated = false;
  int? openGeneration;

  @override
  Stream<CaptureEvent> get events => _events.stream;

  @override
  Future<void> start(int generation) {
    calls.add('start:$generation');
    openGeneration = generation;
    pendingStart = Completer<void>();
    return pendingStart!.future;
  }

  @override
  Future<void> resumeAudio(int generation) {
    calls.add('resumeAudio:$generation');
    pendingStart = Completer<void>();
    return pendingStart!.future;
  }

  @override
  void gate(int generation, bool on) {
    calls.add('gate:$generation:$on');
    if (generation == openGeneration) gated = on;
  }

  @override
  void stop(int generation, String reason) {
    calls.add('stop:$generation:$reason');
    if (generation == openGeneration) openGeneration = null;
  }

  /// The last live ticket handed over (tests check it is never logged).
  LiveTicket? ticket;

  @override
  void expectLive(int generation) => calls.add('expectLive:$generation');

  @override
  void connectLive(int generation, LiveTicket ticket) {
    calls.add('connectLive:$generation');
    this.ticket = ticket;
  }

  @override
  void cancelLive(int generation, String reason) =>
      calls.add('cancelLive:$generation:$reason');

  @override
  void endSilence(int generation, int ms) =>
      calls.add('endSilence:$generation:$ms');

  /// Live words from the fake link.
  void liveWords(
    int generation,
    String kind, {
    int utt = 1,
    String text = '',
    String? state,
  }) => emit(
    CaptureLiveEvent(
      generation,
      kind,
      utterance: utt,
      text: text,
      state: state,
    ),
  );

  /// A live sentence ended: its clip arrives (words come separately).
  void speakLive(int generation, int utt, [double seconds = 1.2]) => emit(
    CaptureSpeechEvent(
      CapturedSpeech(
        generation,
        Uint8List.fromList(List.filled(44, 0)),
        seconds,
        utterance: utt,
        live: true,
      ),
    ),
  );

  void ready() => pendingStart?.complete();
  void fail(String code) => pendingStart?.completeError(CaptureFailure(code));
  void emit(CaptureEvent event) => _events.add(event);

  /// A sentence of fake audio for [generation].
  void speak(int generation, [double seconds = 1.2]) => emit(
    CaptureSpeechEvent(
      CapturedSpeech(
        generation,
        Uint8List.fromList(List.filled(44, 0)),
        seconds,
      ),
    ),
  );
}

// Canonical PCM16 mono WAV from vimo_mic.js. Keep the original bytes for
// ordinary sentences. Longer utterances enter the parser only after all
// parts have returned successfully.
Iterable<Uint8List> splitMilkWav(Uint8List wav) sync* {
  const rate=16000, limit=14*rate;
  if(wav.length<=44+limit*2){yield wav;return;}
  final data=ByteData.sublistView(wav);
  final n=(wav.length-44)~/2;
  int from=0;
  while(from<n){
    int end=n;
    if(n-from>limit){
      var best=double.infinity;
      for(int i=from+11*rate;i+3200<=from+limit;i+=800){
        double score=0;
        for(int j=i;j<i+3200;j++){
          final x=data.getInt16(44+j*2,Endian.little);
          score+=x*x;
        }
        if(score<best){best=score;end=i+1600;}
      }
    }
    final chunk=Uint8List(44+2*(end-from))..setRange(0,44,wav);
    chunk.setRange(44,chunk.length,wav,44+2*from);
    ByteData.sublistView(chunk)
      ..setUint32(4,chunk.length-8,Endian.little)
      ..setUint32(40,chunk.length-44,Endian.little);
    yield chunk;
    if(end==n)break;
    from=end-4000;
  }
}

String joinMilkWords(String first,String second) {
  if(first.isEmpty)return second.trim();
  final a=first.trim().split(RegExp(r'\s+')), b=second.trim().split(RegExp(r'\s+'));
  for(var i=4;i>0;i--){
    if(i<=a.length && i<=b.length && a.skip(a.length-i).join(' ')==b.take(i).join(' ')){
      return [...a,...b.skip(i)].join(' ');
    }
  }
  return [...a,...b].join(' ');
}
