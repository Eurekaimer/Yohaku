import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';

/// Yohaku unified typography tokens.
/// - Kalam: handwritten English primary section titles only.
/// - MonaspaceXenon: tabular reading numbers, percentages, dates, technical info.
/// - LXGWWenKaiScreen: Chinese/Japanese titles, UI text, and default reader body.
abstract final class YohakuTypography {
  static const String displayHandwritten = 'Kalam';
  static const String monoMetrics = 'MonaspaceXenon';
  static const String bodyCjk = 'LXGWWenKaiScreen';

  /// Safe fallback chain covering SC, TC, Japanese kana/kanji, symbols, Emoji.
  static const List<String> cjkFallback = <String>[
    bodyCjk,
    'Noto Sans CJK SC',
    'Noto Sans CJK JP',
    'Noto Sans CJK TC',
    'Noto Color Emoji',
    'sans-serif',
  ];

  static const List<String> monoFallback = <String>[
    bodyCjk,
    'Noto Sans CJK SC',
    'monospace',
  ];

  static const List<FontFeature> tabularDigits = <FontFeature>[
    FontFeature.tabularFigures(),
  ];

  /// Handwritten English top-level header (Library / Statistics / Settings).
  static TextStyle pageTitleEn(Color color) => TextStyle(
    fontFamily: displayHandwritten,
    fontFamilyFallback: cjkFallback,
    fontSize: 30,
    fontWeight: FontWeight.w700,
    height: 1.15,
    letterSpacing: 0.2,
    color: color,
  );

  /// Chinese page / section title.
  static TextStyle pageTitleZh(Color color) => TextStyle(
    fontFamily: bodyCjk,
    fontFamilyFallback: cjkFallback,
    fontSize: 22,
    fontWeight: FontWeight.w600,
    height: 1.3,
    color: color,
  );

  /// Section label in Settings / Statistics (quiet uppercase or small handwritten).
  static TextStyle sectionLabel(Color color) => TextStyle(
    fontFamily: displayHandwritten,
    fontFamilyFallback: cjkFallback,
    fontSize: 16,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.4,
    height: 1.25,
    color: color,
  );

  /// Book title in library list.
  static TextStyle bookTitle(Color color) => TextStyle(
    fontFamily: bodyCjk,
    fontFamilyFallback: cjkFallback,
    fontSize: 17,
    fontWeight: FontWeight.w500,
    height: 1.35,
    color: color,
  );

  /// Book author / secondary line.
  static TextStyle bookAuthor(Color color) => TextStyle(
    fontFamily: bodyCjk,
    fontFamilyFallback: cjkFallback,
    fontSize: 13.5,
    fontWeight: FontWeight.w400,
    height: 1.35,
    color: color,
  );

  /// Body text (UI prose / notes).
  static TextStyle body(Color color, {double size = 15}) => TextStyle(
    fontFamily: bodyCjk,
    fontFamilyFallback: cjkFallback,
    fontSize: size,
    fontWeight: FontWeight.w400,
    height: 1.55,
    color: color,
  );

  /// Auxiliary caption / metadata in Chinese.
  static TextStyle caption(Color color) => TextStyle(
    fontFamily: bodyCjk,
    fontFamilyFallback: cjkFallback,
    fontSize: 12.5,
    fontWeight: FontWeight.w400,
    height: 1.35,
    color: color,
  );

  /// Small technical / progress number (Monaspace Xenon, 11–13).
  static TextStyle monoSmall(Color color, {double size = 12}) => TextStyle(
    fontFamily: monoMetrics,
    fontFamilyFallback: monoFallback,
    fontSize: size,
    fontWeight: FontWeight.w400,
    height: 1.3,
    fontFeatures: tabularDigits,
    color: color,
  );

  /// Prominent statistics figure (Monaspace Xenon, 20–28).
  static TextStyle statNumber(Color color, {double size = 24}) => TextStyle(
    fontFamily: monoMetrics,
    fontFamilyFallback: monoFallback,
    fontSize: size,
    fontWeight: FontWeight.w500,
    height: 1.15,
    letterSpacing: -0.4,
    fontFeatures: tabularDigits,
    color: color,
  );
}
