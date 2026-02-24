import 'package:flutter/material.dart';

import 'profiles/profile_controller.dart';
import 'profiles/profile_settings.dart';
import 'routes.dart';

ThemeData _buildPaTheme({
  required String uiScalePreset,
}) {
  final textScale = PaProfileSettings.textScaleFactor(uiScalePreset);
  final iconScale = PaProfileSettings.iconScaleFactor(uiScalePreset);
  const primaryBlue = Color(0xFF0F8CFF);
  const accentCyan = Color(0xFF12E3D2);
  const pageBg = Color(0xFFF1F6FF);

  final colorScheme = ColorScheme.fromSeed(
    seedColor: primaryBlue,
    brightness: Brightness.light,
  ).copyWith(
    primary: primaryBlue,
    secondary: accentCyan,
    surface: Colors.white,
    surfaceContainerHigh: const Color(0xFFEAF1FF),
    surfaceContainerHighest: const Color(0xFFDDE8FF),
    outline: const Color(0xFFB6C7E6),
  );

  const textColor = Color(0xFF123050);
  final baseTextTheme = _applyBaseTypography(
    ThemeData(brightness: Brightness.light).textTheme,
    baseFontFamily: 'SpaceGrotesk',
    color: textColor,
  );
  final textTheme = baseTextTheme.copyWith(
    titleLarge: baseTextTheme.titleLarge?.copyWith(
      fontFamily: 'Orbitron',
      fontWeight: FontWeight.w700,
      letterSpacing: 0.4,
    ),
    titleMedium: baseTextTheme.titleMedium?.copyWith(
      fontFamily: 'Orbitron',
      fontWeight: FontWeight.w600,
      letterSpacing: 0.25,
    ),
    labelLarge: baseTextTheme.labelLarge?.copyWith(
      fontFamily: 'SpaceGrotesk',
      fontWeight: FontWeight.w600,
      letterSpacing: 0.1,
    ),
    bodyMedium: baseTextTheme.bodyMedium?.copyWith(
      fontFamily: 'SpaceGrotesk',
      height: 1.35,
      letterSpacing: 0.1,
    ),
  );
  final scaledTextTheme = _scaleTextTheme(textTheme, textScale);

  return ThemeData(
    useMaterial3: true,
    fontFamily: 'SpaceGrotesk',
    colorScheme: colorScheme,
    scaffoldBackgroundColor: pageBg,
    textTheme: scaledTextTheme,
    appBarTheme: AppBarTheme(
      elevation: 0,
      centerTitle: false,
      backgroundColor: Colors.transparent,
      foregroundColor: const Color(0xFF123050),
      titleTextStyle:
          scaledTextTheme.titleLarge?.copyWith(fontSize: 20 * textScale),
      iconTheme: IconThemeData(
        size: 22 * iconScale,
        color: const Color(0xFF123050),
      ),
    ),
    iconTheme: IconThemeData(size: 20 * iconScale),
    listTileTheme: ListTileThemeData(iconColor: colorScheme.onSurface),
    cardTheme: CardThemeData(
      color: Colors.white.withValues(alpha: 0.84),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: colorScheme.outline.withValues(alpha: 0.28)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white.withValues(alpha: 0.88),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide:
            BorderSide(color: colorScheme.outline.withValues(alpha: 0.35)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide:
            BorderSide(color: colorScheme.outline.withValues(alpha: 0.35)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: BorderSide(color: colorScheme.primary, width: 1.5),
      ),
      hintStyle: TextStyle(
        color: colorScheme.onSurface.withValues(alpha: 0.55),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: const Color(0xFF132B4A),
      contentTextStyle: const TextStyle(
        fontFamily: 'SpaceGrotesk',
        color: Colors.white,
        fontWeight: FontWeight.w500,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
  );
}

TextTheme _scaleTextTheme(TextTheme theme, double factor) {
  if ((factor - 1.0).abs() < 0.001) {
    return theme;
  }

  TextStyle? scale(TextStyle? style) {
    if (style == null || style.fontSize == null) {
      return style;
    }
    return style.copyWith(fontSize: style.fontSize! * factor);
  }

  return theme.copyWith(
    displayLarge: scale(theme.displayLarge),
    displayMedium: scale(theme.displayMedium),
    displaySmall: scale(theme.displaySmall),
    headlineLarge: scale(theme.headlineLarge),
    headlineMedium: scale(theme.headlineMedium),
    headlineSmall: scale(theme.headlineSmall),
    titleLarge: scale(theme.titleLarge),
    titleMedium: scale(theme.titleMedium),
    titleSmall: scale(theme.titleSmall),
    bodyLarge: scale(theme.bodyLarge),
    bodyMedium: scale(theme.bodyMedium),
    bodySmall: scale(theme.bodySmall),
    labelLarge: scale(theme.labelLarge),
    labelMedium: scale(theme.labelMedium),
    labelSmall: scale(theme.labelSmall),
  );
}

TextTheme _applyBaseTypography(
  TextTheme theme, {
  required String baseFontFamily,
  required Color color,
}) {
  TextStyle? withBase(TextStyle? style) {
    if (style == null) {
      return null;
    }
    return style.copyWith(
      fontFamily: baseFontFamily,
      color: color,
    );
  }

  return theme.copyWith(
    displayLarge: withBase(theme.displayLarge),
    displayMedium: withBase(theme.displayMedium),
    displaySmall: withBase(theme.displaySmall),
    headlineLarge: withBase(theme.headlineLarge),
    headlineMedium: withBase(theme.headlineMedium),
    headlineSmall: withBase(theme.headlineSmall),
    titleLarge: withBase(theme.titleLarge),
    titleMedium: withBase(theme.titleMedium),
    titleSmall: withBase(theme.titleSmall),
    bodyLarge: withBase(theme.bodyLarge),
    bodyMedium: withBase(theme.bodyMedium),
    bodySmall: withBase(theme.bodySmall),
    labelLarge: withBase(theme.labelLarge),
    labelMedium: withBase(theme.labelMedium),
    labelSmall: withBase(theme.labelSmall),
  );
}

class PaApp extends StatelessWidget {
  const PaApp({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = PaProfileController.instance;
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final hasProfile = controller.hasProfile;
        final uiScalePreset = controller.activeProfile?.uiScalePreset ??
            PaProfileSettings.defaultUiScalePreset;
        return MaterialApp(
          title: 'PA',
          debugShowCheckedModeBanner: false,
          theme: _buildPaTheme(uiScalePreset: uiScalePreset),
          initialRoute: hasProfile ? PaRoutes.chat : PaRoutes.onboarding,
          routes: buildRoutes(),
        );
      },
    );
  }
}
