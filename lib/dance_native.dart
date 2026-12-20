import 'package:flutter/widgets.dart';

/// Native builds use Flutter's streaming animated WebP decoder.
class VimoDance extends StatelessWidget {
  final Widget fallback;
  const VimoDance({super.key, required this.fallback});
  @override
  Widget build(BuildContext context) => fallback;
}
