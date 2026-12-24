import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../voice_session.dart';
import 'companion_moves.dart';
import 'lip_sync.dart';

const _folder = 'assets/mascot/moves';

/// The pictures of tools/mascot_moves/build_moves.py, loaded once.
class CompanionArt {
  final Size size;
  final int fps;
  final Map<String, ui.Image> poses, faces;
  final Map<String, Rect> places;
  final Map<String, int> plays;
  const CompanionArt._(
    this.size,
    this.fps,
    this.poses,
    this.faces,
    this.places,
    this.plays,
  );

  static CompanionArt? _loaded;
  static Future<CompanionArt>? _loading;

  static CompanionArt? get ready => _loaded;

  static Future<CompanionArt> load() => _loading ??= _load().then(
    (art) => _loaded = art,
    onError: (Object error, StackTrace stack) {
      _loading = null;
      Error.throwWithStackTrace(error, stack);
    },
  );

  static Future<CompanionArt> _load() async {
    final told = Map<String, dynamic>.from(
      jsonDecode(await rootBundle.loadString('$_folder/moves.json')) as Map,
    );
    Future<MapEntry<String, ui.Image>> picture(String key, String file) async {
      final codec = await open(file);
      final frame = await codec.getNextFrame();
      codec.dispose();
      return MapEntry(key, frame.image);
    }

    final faces = Map<String, dynamic>.from(told['faces'] as Map);
    final loaded = await Future.wait([
      for (final name in told['poses'] as List) picture('$name', '$name'),
      for (final name in faces.keys) picture('face $name', 'face_$name'),
    ]);
    final all = Map.fromEntries(loaded);
    return CompanionArt._(
      Size((told['width'] as num).toDouble(), (told['height'] as num).toDouble()),
      (told['fps'] as num).toInt(),
      {for (final name in told['poses'] as List) '$name': all['$name']!},
      {for (final name in faces.keys) name: all['face $name']!},
      {
        for (final MapEntry(:key, :value) in faces.entries)
          key: Rect.fromLTWH(
            (value[0] as num).toDouble(),
            (value[1] as num).toDouble(),
            (value[2] as num).toDouble(),
            (value[3] as num).toDouble(),
          ),
      },
      {
        for (final MapEntry(:key, :value) in (told['plays'] as Map).entries)
          '$key': (value as num).toInt(),
      },
    );
  }

  static final Map<String, Future<ByteData>> _files = {};

  /// Brings a short move onto the phone before it is needed.
  static Future<void> prepare(CompanionPlay play) async {
    final file = 'play_${play.name}';
    try {
      await (_files[file] ??= rootBundle.load('$_folder/$file.webp'));
    } catch (_) {
      _files.remove(file);
    }
  }

  static Future<ui.Codec> open(String file) async {
    final data = await (_files[file] ?? rootBundle.load('$_folder/$file.webp'));
    return ui.instantiateImageCodec(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
  }
}

/// VIMO, the girl and her calf, in the original art. She holds the pose that
/// belongs to what is going on, and makes one short move when something
/// happened: a wave on opening, a jump for an entry, a hug when it is saved.
class CompanionStage extends StatefulWidget {
  final VoiceState state;
  final ValueListenable<VoiceEventKind?>? events;
  final LipSync? lips;

  /// Played once, as soon as the pictures are there.
  final CompanionPlay? first;

  /// False while nobody can see it: nothing runs.
  final bool live;

  /// Reduce Motion: poses change softly, nothing moves by itself.
  final bool reduced;

  /// A slow phone: poses, mouth and blinking, without breathing and clips.
  final bool light;

  /// Shown until the pictures are there.
  final Widget fallback;

  const CompanionStage({
    super.key,
    required this.state,
    required this.fallback,
    this.events,
    this.lips,
    this.first,
    this.live = true,
    this.reduced = false,
    this.light = false,
  });

  @override
  State<CompanionStage> createState() => CompanionStageState();
}

/// Milliseconds of the soft changes.
const _poseFade = 150.0, _mouthFade = 50.0, _playFade = 110.0;

class CompanionStageState extends State<CompanionStage>
    with SingleTickerProviderStateMixin {
  final _scene = _Scene();
  final _random = math.Random();
  late final Ticker _ticker = createTicker(_tick);
  CompanionArt? _art;
  Timer? _slow;

  /// Time of the stage in ms. Goes on over pauses of the ticker.
  double _now = 0, _base = 0;

  CompanionPose _pose = CompanionPose.calm;
  double _poseSince = 0, _curiousUntil = 0;
  bool _curious = false;
  double _nextBlink = 2600, _nextCalf = 4200, _calfUntil = 0;
  int _calfTurn = 0;
  double _mouthSince = 0, _breath = 0;

  _Clip? _clip;
  int _clipEpoch = 0;

  /// The pose, the short move and the face now, for tests and the lab.
  @visibleForTesting
  CompanionPose get pose => _pose;
  @visibleForTesting
  CompanionPlay? get playing => _clip?.play;
  @visibleForTesting
  String? get mouth => _scene.mouth;
  @visibleForTesting
  String get picture => _scene.name;

  @override
  void initState() {
    super.initState();
    widget.events?.addListener(_happened);
    _pose = companionPose(widget.state);
    _art = CompanionArt.ready;
    if (_art != null) {
      _begin();
    } else {
      unawaited(
        CompanionArt.load().then((art) {
          if (!mounted) return;
          setState(() => _art = art);
          _begin();
        }, onError: (Object _) {/* The fallback picture stays. */}),
      );
    }
  }

  void _begin() {
    _scene.art = _art;
    _scene.show(_wanted(), 0, 0);
    final first = widget.first;
    if (first != null) _start(first);
    _run();
    if (widget.live && !_calmClock) {
      unawaited(
        CompanionArt.prepare(CompanionPlay.joy)
            .then((_) => CompanionArt.prepare(CompanionPlay.hug)),
      );
    }
  }

  @override
  void didUpdateWidget(CompanionStage old) {
    super.didUpdateWidget(old);
    if (old.events != widget.events) {
      old.events?.removeListener(_happened);
      widget.events?.addListener(_happened);
    }
    if (_clip != null && companionYields(widget.state)) _endClip();
    _run();
  }

  @override
  void dispose() {
    widget.events?.removeListener(_happened);
    _clipEpoch++;
    _clip?.dispose();
    _slow?.cancel();
    _ticker.dispose();
    _scene.dispose();
    super.dispose();
  }

  void _happened() {
    final event = widget.events?.value;
    if (event == null || !mounted) return;
    if (companionCurious(event)) {
      _curious = true;
      _curiousUntil = _now + 3200;
    }
    final play = companionPlay(event);
    if (play != null) {
      _curious = false;
      _start(play);
    }
    _run();
  }

  // --- time -----------------------------------------------------------------

  /// A slow phone or Reduce Motion needs a picture only when something
  /// changes; otherwise every frame of the display is used.
  bool get _calmClock => widget.reduced || widget.light;

  void _run() {
    if (!mounted || _art == null) return;
    if (!widget.live) {
      _slow?.cancel();
      _slow = null;
      if (_ticker.isActive) {
        _ticker.stop();
        _base = _now;
      }
      // Nobody sees it, or a test: the right picture, without any clock.
      _endClip(soft: false);
      _pose = companionPose(widget.state);
      _scene.show(_wanted(), _now, 0);
      _scene.lids = _pose == CompanionPose.rest ? 'shut' : null;
      _scene.done();
      return;
    }
    _slow?.cancel();
    _slow = null;
    if (!_ticker.isActive) {
      _base = _now;
      unawaited(_ticker.start());
    }
  }

  void _tick(Duration elapsed) {
    _now = _base + elapsed.inMicroseconds / 1000;
    _step();
    if (_calmClock && _clip == null && !_scene.changing(_now)) {
      _ticker.stop();
      _base = _now;
      _sleepUntilNext();
    }
  }

  void _sleepUntilNext() {
    final next = [
      if (_pose == CompanionPose.talk) _now + 66,
      if (companionPose(widget.state) != _pose) _poseSince + 320,
      if (!widget.reduced) ...[_nextBlink, _nextCalf],
      if (_calfUntil > _now) _calfUntil,
      if (_curious) _curiousUntil,
    ];
    _slow?.cancel();
    // The stage's time stands still while it sleeps: the next pose need not
    // wait for this one to have been seen.
    if (companionPose(widget.state) == _pose) _poseSince = _now - 320;
    if (next.isEmpty) return; // Nothing changes until something happens.
    final wait = (next.reduce(math.min) - _now).clamp(33.0, 6000.0);
    _slow = Timer(Duration(milliseconds: wait.round()), () {
      if (!mounted || !widget.live) return;
      _now += wait;
      _base = _now;
      if (!_ticker.isActive) unawaited(_ticker.start());
    });
  }

  void _step() {
    final wanted = companionPose(widget.state);
    // A pose stands long enough to be seen; only the voice may cut in.
    if (wanted != _pose &&
        (wanted == CompanionPose.talk || _now - _poseSince >= 320)) {
      if (_curious && wanted == CompanionPose.calm) _curiousUntil = _now + 3200;
      if (wanted == CompanionPose.hear || wanted == CompanionPose.think) {
        _curious = false;
      }
      _pose = wanted;
      _poseSince = _now;
      _calfUntil = 0;
      _nextCalf = _now + 900 + 900 * _random.nextDouble();
    }
    if (_curious && _pose == CompanionPose.calm && _now >= _curiousUntil) {
      _curious = false;
    }
    _moveCalf();
    _advanceClip();
    if (_clip == null || !_clip!.showing) {
      _scene.show(_wanted(), _now, _poseFade);
    }
    _moveFace();
    if (!_calmClock) {
      _breath += (_now - _scene.now).clamp(0, 100) /
          (_pose == CompanionPose.rest ? 4200 : 3000);
      _scene.breath = .5 - .5 * math.cos(_breath * 2 * math.pi);
    }
    _scene.now = _now;
    _scene.done();
  }

  String _wanted() {
    final calf = _calfUntil > _now;
    final clip = _clip;
    if (clip != null && clip.held) return clip.play.name;
    if (_curious && _pose == CompanionPose.calm) return calf ? 'ask_near' : 'ask';
    return switch (_pose) {
      CompanionPose.hear => calf ? (_calfTurn.isEven ? 'hear_smile' : 'hear_hoof') : 'hear',
      CompanionPose.ask => calf ? 'ask_near' : 'ask',
      CompanionPose.calm => calf ? 'calm_smile' : 'calm',
      _ => 'calm',
    };
  }

  /// The calf is glad now and then, so nobody stands like a photograph.
  void _moveCalf() {
    if (widget.reduced || _now < _nextCalf) return;
    _calfTurn++;
    final calm = _pose == CompanionPose.calm;
    _calfUntil = _now + (calm ? 1000 : 1400);
    _nextCalf = _calfUntil + (calm ? 4200 : 1700) + 2400 * _random.nextDouble();
  }

  void _moveFace() {
    final onCalm = _scene.name.startsWith('calm') && (_clip == null || !_clip!.showing);
    // Eyes.
    String? lids;
    if (onCalm) {
      if (_pose == CompanionPose.rest) {
        lids = 'shut';
        _nextBlink = _now + 2400;
      } else if (!widget.reduced) {
        final t = _now - _nextBlink;
        if (t >= 170) {
          _nextBlink = _now + 2400 + 3200 * _random.nextDouble();
        } else if (t >= 0) {
          lids = t < 40 || t >= 125 ? 'half' : 'shut';
        }
      }
    } else if (_now >= _nextBlink) {
      _nextBlink = _now + 1200;
    }
    _scene.lids = lids;
    // Mouth.
    String? mouth;
    final lips = widget.lips;
    if (onCalm && _pose == CompanionPose.talk && lips != null && lips.playing) {
      lips.sample(lips.position);
      mouth = companionMouth(lips.current, lips.jaw);
    }
    if (mouth != _scene.mouth && (_now - _mouthSince >= 60 || !onCalm)) {
      _scene.speak(mouth, _now, onCalm ? _mouthFade : 0);
      _mouthSince = _now;
    }
  }

  // --- short moves ------------------------------------------------------------

  void _start(CompanionPlay play) {
    if (!widget.live || _art == null || companionYields(widget.state)) return;
    _endClip(soft: false);
    final epoch = ++_clipEpoch;
    if (_calmClock) {
      _clip = _Clip.still(play, _now + 1100);
      return;
    }
    final clip = _clip = _Clip(play, _art!.plays[play.name] ?? 0, 1000 / _art!.fps)
      ..asked = _now;
    unawaited(
      CompanionArt.open('play_${play.name}').then((codec) {
        if (!mounted || epoch != _clipEpoch) {
          codec.dispose();
          return;
        }
        clip.codec = codec;
        _decode(clip, epoch);
      }, onError: (Object _) {
        if (mounted && epoch == _clipEpoch) _endClip();
      }),
    );
  }

  /// Keeps one picture ready ahead, so the display never waits for it.
  void _decode(_Clip clip, int epoch) {
    if (clip.decoding || clip.next >= clip.count) return;
    clip.decoding = true;
    unawaited(
      clip.codec!.getNextFrame().then((frame) {
        clip.decoding = false;
        if (!mounted || epoch != _clipEpoch) {
          frame.image.dispose();
          clip.disposeCodec();
          return;
        }
        clip.ahead = frame.image;
        clip.next++;
      }, onError: (Object _) {
        clip.decoding = false;
        if (mounted && epoch == _clipEpoch) _endClip();
      }),
    );
  }

  void _advanceClip() {
    final clip = _clip;
    if (clip == null) return;
    if (clip.held) {
      if (_now >= clip.until) _clip = null;
      return;
    }
    final begun = clip.begun;
    if (begun != null && _now > begun + clip.count * clip.step + 400) {
      // A slow phone: pictures come late one by one. A jump that goes on and
      // on would no longer belong to the entry it was for.
      _endClip();
      return;
    }
    final ahead = clip.ahead;
    if (ahead != null) {
      clip.begun ??= _now;
      if (_now >= clip.begun! + (clip.next - 1) * clip.step) {
        if (clip.next == 1) {
          _scene.enter(ahead, clip.play.name, _now, _playFade);
        } else {
          _scene.follow(ahead);
        }
        clip.ahead = null;
        clip.shown = _now;
        _decode(clip, _clipEpoch);
      }
      return;
    }
    final last = clip.next >= clip.count && !clip.decoding;
    if (last && _now >= clip.shown + clip.step) {
      _endClip();
    } else if (clip.showing ? !last && _now - clip.shown > 700 : _now - clip.asked > 1600) {
      // The phone cannot keep up, or the picture would come too late to
      // belong to what happened: back to the pose.
      _endClip();
    }
  }

  void _endClip({bool soft = true}) {
    final clip = _clip;
    if (clip == null) return;
    _clipEpoch++;
    _clip = null;
    clip.dispose();
    if (clip.showing && _art != null) {
      _scene.show(_wanted(), _now, soft ? _poseFade : 0);
    }
  }

  @override
  Widget build(BuildContext context) => _art == null
      ? widget.fallback
      : RepaintBoundary(
          child: CustomPaint(
            size: Size.infinite,
            isComplex: true,
            painter: _StagePainter(_scene),
          ),
        );
}

class _Clip {
  final CompanionPlay play;
  final int count;
  final double step;

  /// One picture for a moment, where nothing may move or the phone is slow.
  final bool held;
  final double until;
  ui.Codec? codec;
  ui.Image? ahead;
  int next = 0;
  bool decoding = false;
  double? begun;
  double shown = -1, asked = 0;

  _Clip(this.play, this.count, this.step) : held = false, until = 0;
  _Clip.still(this.play, this.until) : held = true, count = 0, step = 0;

  bool get showing => !held && shown >= 0;

  void disposeCodec() {
    codec?.dispose();
    codec = null;
  }

  void dispose() {
    ahead?.dispose();
    ahead = null;
    // A picture still being decoded lets go of the codec when it is done.
    if (!decoding) disposeCodec();
  }
}

/// What is on the picture now.
class _Scene extends ChangeNotifier {
  CompanionArt? art;
  double now = 0, breath = 0;

  /// The picture shown, and the one it grows out of.
  ui.Image? image, before;
  String name = '';
  bool _own = false, _ownBefore = false;
  double _since = 0, _fade = 0;

  String? lids, mouth, mouthBefore;
  double _mouthSince = 0, _mouthFade = 0;

  bool changing(double now) =>
      now - _since < _fade || now - _mouthSince < _mouthFade || lids != null && lids != 'shut';

  double get blend => _fade <= 0 ? 1 : Curves.easeInOut.transform(((now - _since) / _fade).clamp(0, 1));
  double get mouthBlend => _mouthFade <= 0 ? 1 : ((now - _mouthSince) / _mouthFade).clamp(0, 1);

  void _to(ui.Image? next, String called, bool own, double at, double fade) {
    if (_ownBefore) before?.dispose();
    before = image;
    _ownBefore = _own;
    image = next;
    name = called;
    _own = own;
    _since = at;
    _fade = before == null ? 0 : fade;
  }

  void show(String pose, double at, double fade) {
    if (name == pose && !_own) return;
    final next = art?.poses[pose];
    if (next != null) _to(next, pose, false, at, fade);
  }

  void enter(ui.Image frame, String called, double at, double fade) =>
      _to(frame, called, true, at, fade);

  /// The next picture of the same move.
  void follow(ui.Image frame) {
    if (_own) image?.dispose();
    image = frame;
    _own = true;
  }

  void speak(String? shape, double at, double fade) {
    mouthBefore = mouth;
    mouth = shape;
    _mouthSince = at;
    _mouthFade = fade;
  }

  void done() => notifyListeners();

  @override
  void dispose() {
    if (_own) image?.dispose();
    if (_ownBefore) before?.dispose();
    super.dispose();
  }
}

class _StagePainter extends CustomPainter {
  final _Scene scene;
  _StagePainter(this.scene) : super(repaint: scene);

  @override
  void paint(Canvas canvas, Size size) {
    final art = scene.art;
    final image = scene.image;
    if (art == null || image == null || size.isEmpty) return;
    canvas.save();
    // Breathing: from the feet up, never more than the eye just feels.
    canvas.translate(size.width / 2, size.height);
    canvas.scale(1 + .0022 * scene.breath, 1 + .0055 * scene.breath);
    canvas.translate(-size.width / 2, -size.height);
    canvas.scale(size.width / art.size.width, size.height / art.size.height);
    final whole = Offset.zero & art.size;
    void draw(ui.Image picture, Rect to, double opacity) {
      if (opacity <= 0) return;
      canvas.drawImageRect(
        picture,
        Offset.zero & Size(picture.width.toDouble(), picture.height.toDouble()),
        to,
        Paint()
          ..filterQuality = FilterQuality.high
          ..color = Color.fromRGBO(0, 0, 0, opacity),
      );
    }

    final blend = scene.blend;
    if (blend < 1 && scene.before != null) draw(scene.before!, whole, 1);
    draw(image, whole, blend);
    if (scene.name.startsWith('calm')) {
      void face(String? shape, double opacity) {
        final picture = art.faces[shape];
        if (picture != null) draw(picture, art.places[shape]!, opacity * blend);
      }

      final t = scene.mouthBlend;
      if (t < 1) face(scene.mouthBefore, scene.mouth == null ? 1 - t : 1);
      face(scene.mouth, t);
      face(scene.lids, 1);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_StagePainter old) => old.scene != scene;
}
