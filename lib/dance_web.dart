import 'dart:async';
import 'dart:js_interop';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:web/web.dart' as web;

/// Let the browser schedule the 120 Hz source on its hardware decoder.
/// A local blob also handles Safari byte-range requests when offline.
class VimoDance extends StatefulWidget {
  final Widget fallback;
  const VimoDance({super.key, required this.fallback});
  @override
  State<VimoDance> createState() => _VimoDanceState();
}

class _VimoDanceState extends State<VimoDance> {
  web.HTMLVideoElement? _video;
  String? _url;
  Timer? _guard;
  StreamSubscription<web.Event>? _error;
  bool _failed = false;

  void _release() {
    _guard?.cancel();
    _error?.cancel();
    _video?.pause();
    _video?.removeAttribute('src');
    _video?.load();
    _video = null;
    if (_url != null) web.URL.revokeObjectURL(_url!);
    _url = null;
  }

  void _fail() {
    if (!mounted || _failed) return;
    _release();
    setState(() => _failed = true);
  }

  Future<void> _create(Object element) async {
    if (!mounted || _failed) return;
    final v = element as web.HTMLVideoElement;
    _video = v;
    v
      ..muted = true
      ..autoplay = true
      ..setAttribute('playsinline', '')
      ..setAttribute('muted', '')
      ..setAttribute('aria-hidden', 'true');
    v.style.cssText = 'width:100%;height:100%;object-fit:contain;pointer-events:none';
    _guard = Timer(const Duration(seconds: 2), _fail);
    _error = v.onError.listen((_) => _fail());
    try {
      final data = await rootBundle.load('assets/images/vimo_dance.mp4');
      if (!mounted || _failed || _video != v) return;
      final parts = <JSAny>[data.buffer.asUint8List(
        data.offsetInBytes, data.lengthInBytes,
      ).toJS].toJS;
      _url = web.URL.createObjectURL(
        web.Blob(parts, web.BlobPropertyBag(type: 'video/mp4')),
      );
      v.src = _url!;
      await v.play().toDart;
      _guard?.cancel();
    } catch (_) {
      if (mounted && _video == v) _fail();
    }
  }

  @override
  void dispose() {
    _release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _failed
      ? widget.fallback
      : HtmlElementView.fromTagName(tagName: 'video', onElementCreated: _create);
}
