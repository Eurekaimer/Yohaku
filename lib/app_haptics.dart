import 'package:flutter/widgets.dart';

import 'haptic_preferences.dart';

enum HapticCue {
  selection,
  shelfStep,
  detent,
  pageTurn,
  action,
  longPress,
  boundary,
  success,
  warning,
  error,
}

abstract final class AppHaptics {
  static void play(BuildContext context, HapticCue? cue) {}

  static void preview(
    BuildContext context,
    HapticCue cue, {
    required HapticPreferences preferences,
  }) {}
}

class AppScrollHaptics extends StatelessWidget {
  const AppScrollHaptics({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}
