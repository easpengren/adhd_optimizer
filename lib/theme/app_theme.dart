import 'package:flutter/material.dart';

// Ink-and-jade inspired dark theme: warm charcoal, muted green accent, soft borders.

/// App-wide dark theme: calm green accent on warm dark surfaces.
final ThemeData gaishanDarkTheme = ThemeData(
  useMaterial3: true,
  brightness: Brightness.dark,
  visualDensity: VisualDensity.standard,
  colorScheme: ColorScheme.fromSeed(
    seedColor: const Color(0xFF5E8F82),
    brightness: Brightness.dark,
    surface: const Color(0xFF131210),
    surfaceContainerLowest: const Color(0xFF0C0B0A),
  ),
  scaffoldBackgroundColor: const Color(0xFF0F0E0D),
  splashFactory: InkRipple.splashFactory,
  appBarTheme: AppBarTheme(
    elevation: 0,
    scrolledUnderElevation: 0.5,
    centerTitle: false,
    backgroundColor: const Color(0xFF1B1A17),
    foregroundColor: const Color(0xFFE8E4DC),
    surfaceTintColor: Colors.transparent,
    titleTextStyle: const TextStyle(
      fontSize: 20,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.2,
      color: Color(0xFFE8E4DC),
    ),
  ),
  cardTheme: CardThemeData(
    elevation: 0,
    clipBehavior: Clip.antiAlias,
    color: const Color(0xFF1E1D1A),
    margin: EdgeInsets.zero,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: BorderSide(
        color: const Color(0xFF5E8F82).withValues(alpha: 0.12),
      ),
    ),
  ),
  navigationBarTheme: NavigationBarThemeData(
    elevation: 0,
    height: 72,
    backgroundColor: const Color(0xFF181714),
    surfaceTintColor: Colors.transparent,
    indicatorColor: const Color(0xFF5E8F82).withValues(alpha: 0.24),
    labelTextStyle: WidgetStateProperty.resolveWith((Set<WidgetState> states) {
      return const TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w500,
        letterSpacing: 0.15,
      );
    }),
    iconTheme: WidgetStateProperty.resolveWith((Set<WidgetState> states) {
      if (states.contains(WidgetState.selected)) {
        return const IconThemeData(size: 24);
      }
      return IconThemeData(
        size: 24,
        color: const Color(0xFFE8E4DC).withValues(alpha: 0.62),
      );
    }),
  ),
  filledButtonTheme: FilledButtonThemeData(
    style: FilledButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
  ),
  outlinedButtonTheme: OutlinedButtonThemeData(
    style: OutlinedButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
  ),
  inputDecorationTheme: InputDecorationTheme(
    filled: true,
    fillColor: const Color(0xFF242220),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: const Color(0xFFE8E4DC).withValues(alpha: 0.08)),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: Color(0xFF7CB0A3), width: 1.5),
    ),
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
  ),
  dialogTheme: DialogThemeData(
    elevation: 2,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    backgroundColor: const Color(0xFF2A2825),
  ),
  snackBarTheme: SnackBarThemeData(
    behavior: SnackBarBehavior.floating,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    elevation: 4,
  ),
  popupMenuTheme: PopupMenuThemeData(
    elevation: 3,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    color: const Color(0xFF2C2A27),
  ),
  listTileTheme: const ListTileThemeData(
    contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    minVerticalPadding: 8,
  ),
  dividerTheme: DividerThemeData(
    color: const Color(0xFFE8E4DC).withValues(alpha: 0.06),
    thickness: 1,
  ),
  progressIndicatorTheme: const ProgressIndicatorThemeData(
    linearMinHeight: 8,
    linearTrackColor: Color(0xFF3D3A36),
    refreshBackgroundColor: Color(0xFF2A2825),
  ),
  textTheme: const TextTheme(
    headlineMedium: TextStyle(
      fontWeight: FontWeight.w600,
      height: 1.25,
      letterSpacing: -0.15,
    ),
    titleLarge: TextStyle(
      fontWeight: FontWeight.w600,
      letterSpacing: 0.2,
    ),
    titleMedium: TextStyle(
      fontWeight: FontWeight.w500,
      letterSpacing: 0.12,
    ),
    bodyLarge: TextStyle(height: 1.45, letterSpacing: 0.2),
    bodyMedium: TextStyle(height: 1.45, letterSpacing: 0.22),
    bodySmall: TextStyle(height: 1.38, letterSpacing: 0.28),
    labelLarge: TextStyle(fontWeight: FontWeight.w600, letterSpacing: 0.35),
  ),
);
