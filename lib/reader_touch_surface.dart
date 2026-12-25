import 'package:flutter/widgets.dart';

/// No-op passive wrapper in Yohaku (touch telemetry removed).
class ReaderTouchSurface extends StatelessWidget {
  const ReaderTouchSurface({
    super.key,
    required this.canRecord,
    required this.child,
  });

  final bool Function() canRecord;
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}
