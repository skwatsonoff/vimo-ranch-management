part of 'main.dart';

/// Only real recognizer results reach this viewport. It has no parser callback.
class LiveTranscriptView extends StatefulWidget {
  const LiveTranscriptView({
    super.key,
    required this.words,
    required this.finalWords,
    required this.mode,
  });

  final String words, mode;
  final bool finalWords;

  @override
  State<LiveTranscriptView> createState() => _LiveTranscriptViewState();
}

class _LiveTranscriptViewState extends State<LiveTranscriptView> {
  static const _hold = Duration(milliseconds: 2500);
  final _spaces = RegExp(r'\s+');
  String _normal(String value) => value.trim().replaceAll(_spaces, ' ');
  String get words => _normal(widget.words);

  String prefix = '', previous = '';
  Timer? release;
  Duration? finalizedAt;
  bool clipped = false;

  @override
  void initState() {
    super.initState();
    if (widget.finalWords) {
      finalizedAt = SchedulerBinding.instance.currentFrameTimeStamp;
    }
  }

  @override
  void didUpdateWidget(LiveTranscriptView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = _normal(oldWidget.words);
    final next = words;
    if (old == next && oldWidget.finalWords == widget.finalWords) return;
    final now = SchedulerBinding.instance.currentFrameTimeStamp;
    if (oldWidget.finalWords && old.isNotEmpty && old != next) {
      // Do not delay the next partial. Both turns can share this viewport.
      final remaining = _hold - (now - (finalizedAt ?? now));
      release?.cancel();
      previous = '';
      if (remaining > Duration.zero) {
        previous = old;
        release = Timer(remaining, () {
          if (mounted) setState(() => previous = '');
        });
      }
    }
    if (widget.finalWords) finalizedAt = now;
    final before = old.split(' ');
    final after = next.split(' ');
    var i = 0;
    if (!oldWidget.finalWords) {
      while (i < before.length && i < after.length && before[i] == after[i]) {
        i++;
      }
    }
    prefix = after.take(i).join(' ');
  }

  @override
  void dispose() {
    release?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.textScalerOf(context).scale(17) * 1.45 * 3 + 2;
    final text = words;
    final style = TextStyle(
      fontFamilyFallback: const ['NotoSansTamil'],
      fontSize: 17,
      height: 1.45,
      fontWeight: widget.finalWords ? FontWeight.w600 : FontWeight.w400,
    );
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Semantics(
        liveRegion: true,
        excludeSemantics: true,
        label: text,
        child: SizedBox(
          height: height,
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: (event) {
              final overflow = event.metrics.maxScrollExtent > .5;
              if (overflow != clipped && mounted) {
                setState(() => clipped = overflow);
              }
              return false;
            },
            child: ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (bounds) => LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [if (clipped) Colors.transparent else Colors.white, Colors.white],
                stops: [0, (12 / height).clamp(0.0, 1.0)],
              ).createShader(bounds),
              child: SingleChildScrollView(
                reverse: true,
                physics: const NeverScrollableScrollPhysics(),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  if (previous.isNotEmpty && text != previous)
                    Text(previous, style: style.copyWith(color: Ink.navy, fontWeight: FontWeight.w600),
                        textAlign: TextAlign.center),
                  TweenAnimationBuilder<double>(
                    key: ValueKey((text, widget.finalWords)),
                    tween: Tween(begin: 0.0, end: 1.0),
                    duration: Duration(milliseconds: widget.finalWords ? 160 : 120),
                    builder: (context, t, child) {
                      final color = widget.finalWords ? Color.lerp(Ink.muted, Ink.navy, t)! : Ink.muted;
                      return Text.rich(TextSpan(style: style.copyWith(color: color), children: [
                        TextSpan(text: prefix),
                        TextSpan(text: text.substring(prefix.length),
                            style: TextStyle(color: color.withValues(alpha: .45 + t * .55))),
                      ]), textAlign: TextAlign.center);
                    },
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
      Text(widget.mode, style: TextStyle(fontSize: 11, fontFamilyFallback: const ['NotoSansTamil'], color: Ink.muted)),
    ]);
  }
}
