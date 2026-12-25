import 'package:flutter/material.dart';

/// Yohaku color tokens.
/// Two quiet, paper-like themes only: warm paper Light and soft ink Dark.
@immutable
class YohakuColors extends ThemeExtension<YohakuColors> {
  const YohakuColors({
    required this.background,
    required this.surface,
    required this.primaryText,
    required this.secondaryText,
    required this.mutedText,
    required this.divider,
    required this.accent,
    required this.accentSoft,
    required this.danger,
    required this.heatmapLevels,
    required this.heatmapUnobservedBorder,
  });

  final Color background;
  final Color surface;
  final Color primaryText;
  final Color secondaryText;
  final Color mutedText;
  final Color divider;
  final Color accent;
  final Color accentSoft;
  final Color danger;

  /// 6 levels: [0 min, 1-15m, 16-30m, 31-60m, 61-120m, >120m].
  final List<Color> heatmapLevels;
  final Color heatmapUnobservedBorder;

  static const YohakuColors light = YohakuColors(
    background: Color(0xFFFAF9F6),
    surface: Color(0xFFFFFFFF),
    primaryText: Color(0xFF242424),
    secondaryText: Color(0xFF737373),
    mutedText: Color(0xFF9A9790),
    divider: Color(0xFFE4E2DD),
    accent: Color(0xFF526B89),
    accentSoft: Color(0xFFEAF0F5),
    danger: Color(0xFFA64B4B),
    heatmapLevels: <Color>[
      Color(0xFFEFEDE8), // 0 min
      Color(0xFFD5E0EA), // 1-15 min
      Color(0xFFAEC3D6), // 16-30 min
      Color(0xFF819FB9), // 31-60 min
      Color(0xFF5A7B99), // 61-120 min
      Color(0xFF395672), // >120 min
    ],
    heatmapUnobservedBorder: Color(0xFFD8D5CE),
  );

  static const YohakuColors dark = YohakuColors(
    background: Color(0xFF171819),
    surface: Color(0xFF1E2022),
    primaryText: Color(0xFFE5E4E0),
    secondaryText: Color(0xFFA0A0A0),
    mutedText: Color(0xFF707377),
    divider: Color(0xFF333639),
    accent: Color(0xFF91A8C4),
    accentSoft: Color(0xFF242C36),
    danger: Color(0xFFD47A7A),
    heatmapLevels: <Color>[
      Color(0xFF232528), // 0 min
      Color(0xFF2B3846), // 1-15 min
      Color(0xFF3B5168), // 16-30 min
      Color(0xFF53708E), // 31-60 min
      Color(0xFF7393B3), // 61-120 min
      Color(0xFF9AB7D4), // >120 min
    ],
    heatmapUnobservedBorder: Color(0xFF3A3E42),
  );

  static YohakuColors of(BuildContext context) {
    final ext = Theme.of(context).extension<YohakuColors>();
    if (ext != null) return ext;
    return Theme.of(context).brightness == Brightness.dark ? dark : light;
  }

  @override
  YohakuColors copyWith({
    Color? background,
    Color? surface,
    Color? primaryText,
    Color? secondaryText,
    Color? mutedText,
    Color? divider,
    Color? accent,
    Color? accentSoft,
    Color? danger,
    List<Color>? heatmapLevels,
    Color? heatmapUnobservedBorder,
  }) {
    return YohakuColors(
      background: background ?? this.background,
      surface: surface ?? this.surface,
      primaryText: primaryText ?? this.primaryText,
      secondaryText: secondaryText ?? this.secondaryText,
      mutedText: mutedText ?? this.mutedText,
      divider: divider ?? this.divider,
      accent: accent ?? this.accent,
      accentSoft: accentSoft ?? this.accentSoft,
      danger: danger ?? this.danger,
      heatmapLevels: heatmapLevels ?? this.heatmapLevels,
      heatmapUnobservedBorder:
          heatmapUnobservedBorder ?? this.heatmapUnobservedBorder,
    );
  }

  @override
  YohakuColors lerp(ThemeExtension<YohakuColors>? other, double t) {
    if (other is! YohakuColors) return this;
    return YohakuColors(
      background: Color.lerp(background, other.background, t) ?? background,
      surface: Color.lerp(surface, other.surface, t) ?? surface,
      primaryText: Color.lerp(primaryText, other.primaryText, t) ?? primaryText,
      secondaryText:
          Color.lerp(secondaryText, other.secondaryText, t) ?? secondaryText,
      mutedText: Color.lerp(mutedText, other.mutedText, t) ?? mutedText,
      divider: Color.lerp(divider, other.divider, t) ?? divider,
      accent: Color.lerp(accent, other.accent, t) ?? accent,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t) ?? accentSoft,
      danger: Color.lerp(danger, other.danger, t) ?? danger,
      heatmapLevels: List<Color>.generate(
        heatmapLevels.length,
        (i) =>
            Color.lerp(heatmapLevels[i], other.heatmapLevels[i], t) ??
            heatmapLevels[i],
      ),
      heatmapUnobservedBorder:
          Color.lerp(
            heatmapUnobservedBorder,
            other.heatmapUnobservedBorder,
            t,
          ) ??
          heatmapUnobservedBorder,
    );
  }
}
