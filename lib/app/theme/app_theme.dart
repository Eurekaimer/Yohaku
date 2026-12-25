import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../engine/app_palette.dart';
import 'app_colors.dart';
import 'app_spacing.dart';
import 'app_typography.dart';

/// Builds the flat, quiet Material 3 theme for Yohaku (Light & Dark only).
ThemeData buildYohakuTheme(Brightness brightness) {
  final isDark = brightness == Brightness.dark;
  final colors = isDark ? YohakuColors.dark : YohakuColors.light;

  final colorScheme = ColorScheme(
    brightness: brightness,
    primary: colors.accent,
    onPrimary: isDark ? const Color(0xFF10151B) : const Color(0xFFFFFFFF),
    primaryContainer: colors.accentSoft,
    onPrimaryContainer: colors.accent,
    secondary: colors.accent,
    onSecondary: isDark ? const Color(0xFF10151B) : const Color(0xFFFFFFFF),
    secondaryContainer: colors.accentSoft,
    onSecondaryContainer: colors.primaryText,
    tertiary: colors.secondaryText,
    onTertiary: colors.surface,
    error: colors.danger,
    onError: const Color(0xFFFFFFFF),
    surface: colors.background,
    onSurface: colors.primaryText,
    surfaceContainerLowest: colors.surface,
    surfaceContainerLow: colors.background,
    surfaceContainer: colors.surface,
    surfaceContainerHigh: colors.surface,
    surfaceContainerHighest: colors.accentSoft,
    onSurfaceVariant: colors.secondaryText,
    outline: colors.divider,
    outlineVariant: colors.divider,
    shadow: Colors.transparent,
    scrim: Colors.black.withValues(alpha: isDark ? 0.62 : 0.34),
    inverseSurface: colors.primaryText,
    onInverseSurface: colors.background,
    inversePrimary: colors.accent,
  );

  final textTheme = TextTheme(
    displaySmall: YohakuTypography.pageTitleEn(colors.primaryText),
    headlineSmall: YohakuTypography.pageTitleZh(colors.primaryText),
    titleLarge: YohakuTypography.pageTitleZh(colors.primaryText),
    titleMedium: YohakuTypography.bookTitle(colors.primaryText),
    titleSmall: YohakuTypography.body(colors.primaryText, size: 15),
    bodyLarge: YohakuTypography.body(colors.primaryText, size: 16),
    bodyMedium: YohakuTypography.body(colors.primaryText, size: 14.5),
    bodySmall: YohakuTypography.caption(colors.secondaryText),
    labelLarge: YohakuTypography.body(colors.primaryText, size: 14),
    labelMedium: YohakuTypography.caption(colors.secondaryText),
    labelSmall: YohakuTypography.monoSmall(colors.secondaryText, size: 11.5),
  );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: colors.background,
    canvasColor: colors.background,
    cardColor: colors.surface,
    dividerColor: colors.divider,
    fontFamily: YohakuTypography.bodyCjk,
    fontFamilyFallback: YohakuTypography.cjkFallback,
    textTheme: textTheme,
    splashFactory: NoSplash.splashFactory,
    highlightColor: colors.accent.withValues(alpha: 0.06),
    hoverColor: colors.accent.withValues(alpha: 0.04),
    appBarTheme: AppBarTheme(
      backgroundColor: colors.background,
      foregroundColor: colors.primaryText,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleSpacing: YohakuSpacing.pageHorizontal,
      titleTextStyle: YohakuTypography.pageTitleZh(colors.primaryText),
      systemOverlayStyle: yohakuSystemUiStyle(brightness),
    ),
    dividerTheme: DividerThemeData(
      color: colors.divider,
      thickness: YohakuSpacing.hairline,
      space: YohakuSpacing.hairline,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: colors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(YohakuSpacing.radiusSubtle * 2),
        side: BorderSide(color: colors.divider, width: YohakuSpacing.hairline),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: colors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
        side: BorderSide(color: colors.divider, width: YohakuSpacing.hairline),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: colors.primaryText,
      contentTextStyle: YohakuTypography.body(colors.background, size: 13.5),
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(YohakuSpacing.radiusSubtle),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: false,
      isDense: true,
      border: UnderlineInputBorder(
        borderSide: BorderSide(color: colors.divider, width: 1),
      ),
      enabledBorder: UnderlineInputBorder(
        borderSide: BorderSide(color: colors.divider, width: 1),
      ),
      focusedBorder: UnderlineInputBorder(
        borderSide: BorderSide(color: colors.accent, width: 1.25),
      ),
      hintStyle: YohakuTypography.body(colors.mutedText, size: 15),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: colors.accent,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(YohakuSpacing.radiusSubtle),
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: colors.primaryText,
        side: BorderSide(color: colors.divider, width: 1),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(YohakuSpacing.radiusSubtle),
        ),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: colors.accent,
        foregroundColor: isDark ? const Color(0xFF10151B) : Colors.white,
        elevation: 0,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(YohakuSpacing.radiusSubtle),
        ),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return colors.surface;
        return colors.secondaryText;
      }),
      trackColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return colors.accent;
        return colors.divider;
      }),
      trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
    ),
    extensions: <ThemeExtension<dynamic>>[
      colors,
      AppTonalColors.forScheme(colorScheme, original: true),
    ],
  );
}

SystemUiOverlayStyle yohakuSystemUiStyle(Brightness brightness) {
  final isDark = brightness == Brightness.dark;
  return SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
    statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarDividerColor: Colors.transparent,
    systemNavigationBarIconBrightness: isDark
        ? Brightness.light
        : Brightness.dark,
  );
}
