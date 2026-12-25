import 'package:flutter/widgets.dart';

/// Lightweight page-turn transition clock retained for `ReaderPagedView` compatibility.
class ReaderPaperClock extends ChangeNotifier {
  ReaderPaperClock(this.animation) {
    animation.addListener(_tick);
  }
  final Animation<double> animation;
  double _touchY = 0.5;
  set touchY(double value) {
    final next = value.clamp(0.0, 1.0);
    if (_touchY == next) return;
    _touchY = next;
    _tick();
  }

  void _tick() => notifyListeners();

  @override
  void dispose() {
    animation.removeListener(_tick);
    super.dispose();
  }
}

/// Minimal flat slide/crossfade page transition.
class ReaderSpineTurn extends StatelessWidget {
  const ReaderSpineTurn({
    super.key,
    required this.animation,
    required this.active,
    required this.incoming,
    required this.left,
    required this.fromRight,
    required this.paper,
    required this.child,
    this.single = false,
    this.gap = 0,
    this.clock,
  });

  final Animation<double> animation;
  final ReaderPaperClock? clock;
  final bool active, incoming, left, fromRight, single;
  final double gap;
  final Color paper;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!active) return child;
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: animation,
        child: child,
        builder: (context, content) {
          final t = Curves.easeOutCubic.transform(animation.value.clamp(0.0, 1.0));
          final dir = fromRight ? -1.0 : 1.0;
          final dx = incoming ? dir * (1.0 - t) : dir * t;
          return FractionalTranslation(
            translation: Offset(dx * 0.25, 0),
            child: content,
          );
        },
      ),
    );
  }
}
