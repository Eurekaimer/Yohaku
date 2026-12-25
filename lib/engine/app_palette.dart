import 'dart:convert';
import 'package:flutter/material.dart';

import '../app/theme/app_colors.dart';

enum AppPaletteSource { original, system, custom }

@immutable
class AppPalettePreferences {
  const AppPalettePreferences({
    this.source = AppPaletteSource.original,
    this.seed = 0xFF526B89,
    this.themedIcon = true,
  });

  static const key = 'appPalette';
  final AppPaletteSource source;
  final int seed;
  final bool themedIcon;

  Color get color => Color(seed);

  AppPalettePreferences copyWith({
    AppPaletteSource? source,
    int? seed,
    bool? themedIcon,
  }) => AppPalettePreferences(
    source: source ?? this.source,
    seed: seed ?? this.seed,
    themedIcon: themedIcon ?? this.themedIcon,
  );

  Map<String, Object> toJson() => {
    'source': source.name,
    'seed': seed,
    'themedIcon': themedIcon,
  };

  String encode() => jsonEncode(toJson());

  static AppPalettePreferences decode(Object? record) {
    if (record == null) return const AppPalettePreferences();
    if (record is! String || record.length > 512) {
      throw const FormatException('配色记录有误');
    }
    final raw = jsonDecode(record);
    if (raw is! Map ||
        raw['source'] is! String ||
        !AppPaletteSource.values.any((s) => s.name == raw['source']) ||
        raw['seed'] is! int ||
        raw['seed'] < 0xff000000 ||
        raw['seed'] > 0xffffffff ||
        raw['themedIcon'] is! bool) {
      throw const FormatException('配色记录有误');
    }
    return AppPalettePreferences(
      source: AppPaletteSource.values.byName(raw['source']),
      seed: raw['seed'],
      themedIcon: raw['themedIcon'],
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AppPalettePreferences &&
      other.source == source &&
      other.seed == seed &&
      other.themedIcon == themedIcon;

  @override
  int get hashCode => Object.hash(source, seed, themedIcon);
}

@immutable
class SystemTonalColors {
  SystemTonalColors(List<List<int>> colors)
    : palettes = List.unmodifiable(
        colors.map((p) => List<int>.unmodifiable(p)),
      );
  final List<List<int>> palettes;
  late final String signature = palettes.expand((p) => p).join(',');
  static SystemTonalColors? fromMap(Object? raw) => null;
}

/// Quiet tonal colors aligned with Yohaku Light/Dark paper palette.
@immutable
class AppTonalColors extends ThemeExtension<AppTonalColors> {
  const AppTonalColors({
    required this.pageStart,
    required this.pageEnd,
    required this.milk,
    required this.darkMilk,
    required this.glassSurface,
    required this.active,
    required this.track,
    required this.thumb,
    required this.action,
  });

  final Color pageStart,
      pageEnd,
      milk,
      darkMilk,
      glassSurface,
      active,
      track,
      thumb,
      action;

  factory AppTonalColors.forScheme(ColorScheme s, {required bool original}) {
    final dark = s.brightness == Brightness.dark;
    final palette = dark ? YohakuColors.dark : YohakuColors.light;
    return AppTonalColors(
      pageStart: palette.background,
      pageEnd: palette.surface,
      milk: palette.surface,
      darkMilk: palette.primaryText,
      glassSurface: palette.surface,
      active: palette.accent,
      track: palette.divider,
      thumb: palette.surface,
      action: palette.accent,
    );
  }

  Color tint(Brightness brightness, double opacity) =>
      brightness == Brightness.dark ? glassSurface : milk;

  @override
  AppTonalColors copyWith({
    Color? pageStart,
    Color? pageEnd,
    Color? milk,
    Color? darkMilk,
    Color? glassSurface,
    Color? active,
    Color? track,
    Color? thumb,
    Color? action,
  }) => AppTonalColors(
    pageStart: pageStart ?? this.pageStart,
    pageEnd: pageEnd ?? this.pageEnd,
    milk: milk ?? this.milk,
    darkMilk: darkMilk ?? this.darkMilk,
    glassSurface: glassSurface ?? this.glassSurface,
    active: active ?? this.active,
    track: track ?? this.track,
    thumb: thumb ?? this.thumb,
    action: action ?? this.action,
  );

  @override
  AppTonalColors lerp(AppTonalColors? other, double t) {
    if (other == null) return this;
    Color c(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppTonalColors(
      pageStart: c(pageStart, other.pageStart),
      pageEnd: c(pageEnd, other.pageEnd),
      milk: c(milk, other.milk),
      darkMilk: c(darkMilk, other.darkMilk),
      glassSurface: c(glassSurface, other.glassSurface),
      active: c(active, other.active),
      track: c(track, other.track),
      thumb: c(thumb, other.thumb),
      action: c(action, other.action),
    );
  }
}
