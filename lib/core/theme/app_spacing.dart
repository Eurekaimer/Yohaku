import 'package:flutter/widgets.dart';

/// Yohaku spacing, divider, and radius constants.
/// Deliberate whitespace and crisp hairlines instead of heavy cards.
abstract final class YohakuSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 28;
  static const double sectionGap = 32;

  static const double pageHorizontal = 20;
  static const double hairline = 0.75;
  static const double radiusSubtle = 4;
  static const double radiusCover = 3;

  static const EdgeInsets pagePadding = EdgeInsets.symmetric(
    horizontal: pageHorizontal,
  );
}
