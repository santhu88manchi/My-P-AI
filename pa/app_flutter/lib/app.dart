import 'package:flutter/material.dart';

import 'profiles/profile_controller.dart';
import 'routes.dart';

ThemeData _buildPaTheme() {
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

  final textTheme = ThemeData(brightness: Brightness.light).textTheme.apply(
    fontFamily: 'SpaceGrotesk',
    bodyColor: const Color(0xFF123050),
    displayColor: const Color(0xFF123050),
  ).copyWith(
    titleLarge: const TextStyle(
      fontFamily: 'Orbitron',
      fontWeight: FontWeight.w700,
      letterSpacing: 0.4,
    ),
    titleMedium: const TextStyle(
      fontFamily: 'Orbitron',
      fontWeight: FontWeight.w600,
      letterSpacing: 0.25,
    ),
    labelLarge: const TextStyle(
      fontFamily: 'SpaceGrotesk',
      fontWeight: FontWeight.w600,
      letterSpacing: 0.1,
    ),
    bodyMedium: const TextStyle(
      fontFamily: 'SpaceGrotesk',
      height: 1.35,
      letterSpacing: 0.1,
    ),
  );

  return ThemeData(
    useMaterial3: true,
    fontFamily: 'SpaceGrotesk',
    colorScheme: colorScheme,
    scaffoldBackgroundColor: pageBg,
    textTheme: textTheme,
    appBarTheme: AppBarTheme(
      elevation: 0,
      centerTitle: false,
      backgroundColor: Colors.transparent,
      foregroundColor: const Color(0xFF123050),
      titleTextStyle: textTheme.titleLarge?.copyWith(fontSize: 20),
    ),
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
        borderSide: BorderSide(color: colorScheme.outline.withValues(alpha: 0.35)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: BorderSide(color: colorScheme.outline.withValues(alpha: 0.35)),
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

class PaApp extends StatelessWidget {
  const PaApp({super.key});

  @override
  Widget build(BuildContext context) {
    final hasProfile = PaProfileController.instance.hasProfile;
    return MaterialApp(
      title: 'PA',
      debugShowCheckedModeBanner: false,
      theme: _buildPaTheme(),
      initialRoute: hasProfile ? PaRoutes.chat : PaRoutes.onboarding,
      routes: buildRoutes(),
    );
  }
}
