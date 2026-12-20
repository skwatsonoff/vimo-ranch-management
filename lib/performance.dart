part of 'main.dart';

/// Collect only frames the app would draw anyway. Persistent slow frames
/// select a lighter material and short transitions. The frame source stays
/// vsync, so ProMotion can deliver 120 Hz or drop to conserve power.
class DevicePerformance {
  const DevicePerformance._();
  static String get mode => 'auto';
  static bool get lowEnd => settingValue('lowEndDevice', false) == true;
  static bool get fast => lowEnd;

  static bool _measuring = false;
  static bool _webHook = false;
  static void Function(Duration)? _sample;
  static TimingsCallback? _native;

  static void stopMeasuring() {
    _sample = null;
    final callback = _native;
    if (callback != null) SchedulerBinding.instance.removeTimingsCallback(callback);
    _native = null;
    _measuring = false;
  }

  static void measure() {
    if (_measuring) return;
    _measuring = true;
    final limited = _browserRuntime.lowEndHint;
    final scheduler = SchedulerBinding.instance;
    final start = DateTime.now().add(const Duration(seconds: 4));
    final samples = <int>[];
    var slow = 0;
    var smooth = 0;
    var revision = 0;
    void change(bool compact) {
      final token = ++revision;
      scheduler.addPostFrameCallback((_) {
        if (!_measuring || revision != token || compact == lowEnd) return;
        // The app's settings listener rebuilds glass, routes and buttons.
        unawaited(setSetting('lowEndDevice', compact));
      });
    }

    if (limited) {
      change(true);
      return;
    }

    void observe(int micros, double hz) {
      if (micros <= 0 || DateTime.now().isBefore(start)) return;
      samples.add(micros);
      if (samples.length < 120) return;
      final next = frameStyle(samples, hz: hz, compact: lowEnd, web: kIsWeb);
      samples.clear();
      slow = next ? slow + 1 : 0;
      smooth = next ? 0 : smooth + 1;
      if (!lowEnd && slow == 2) change(true);
      if (lowEnd && smooth == 4) change(false);
    }

    if (kIsWeb) {
      // Browsers don't always expose raster timings. Observe adjacent frames
      // in animation bursts only. Don't mistake taps or an idle page for jank.
      Duration? last;
      _sample = (stamp) {
        final prior = last;
        last = scheduler.hasScheduledFrame ? stamp : null;
        if (prior == null) return;
        final dt = (stamp - prior).inMicroseconds;
        if (dt < 80000) observe(dt, 0);
      };
      if (!_webHook) {
        _webHook = true;
        scheduler.addPersistentFrameCallback((stamp) => _sample?.call(stamp));
      }
      return;
    }

    _native = (timings) {
      final views = WidgetsBinding.instance.platformDispatcher.views;
      final hz = views.isEmpty ? 60.0 : views.first.display.refreshRate;
      for (final timing in timings) {
        observe(math.max(timing.buildDuration.inMicroseconds,
            timing.rasterDuration.inMicroseconds), hz);
      }
    };
    scheduler.addTimingsCallback(_native!);
  }

  /// Fast displays get a smaller work budget. A browser capped at 60 Hz
  /// still has 16.7 ms even when the underlying panel can run at 120 Hz.
  static bool frameStyle(List<int> samples, {
    required double hz, required bool compact, required bool web,
  }) {
    if (samples.isEmpty) return compact;
    final sorted = samples.toList()..sort();
    final p75 = sorted[sorted.length * 3 ~/ 4];
    final interval = web
        ? (sorted[sorted.length ~/ 5] < 10000 ? 8333.0 : 16667.0)
        : 1000000.0 / (hz > 0 ? hz.clamp(60.0, 120.0) : 60.0);
    final threshold = web ? (compact ? 1.12 : 1.36) : (compact ? .78 : 1.03);
    return p75 > interval * threshold;
  }
}
