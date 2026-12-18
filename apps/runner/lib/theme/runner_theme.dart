import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';

class RunnerPalette {
  static const Color navyDeep = Color(0xFF0A1D45);
  static const Color navyHeader = Color(0xFF132E6B);
  static const Color navyMid = Color(0xFF1A3A82);
  static const Color royalBlue = Color(0xFF1D4ED8);
  static const Color royalBlueDark = Color(0xFF1E3A8A);
  static const Color royalTint = Color(0xFFEFF4FF);
  static const Color royalTintBorder = Color(0xFFBFDBFE);

  static const Color pageWhite = Color(0xFFFFFFFF);
  static const Color cardSurface = Color(0xFFF8FAFC);
  static const Color cardBorder = Color(0xFFE2E8F0);
  static const Color textPrimary = Color(0xFF0F172A);
  static const Color textSecondary = Color(0xFF475569);

  static const Color codAmberBg = Color(0xFFFEF3C7);
  static const Color codAmberBorder = Color(0xFFF59E0B);
  static const Color codAmberText = Color(0xFF92400E);

  static const Color goldAccent = Color(0xFFEAB308);
  static const Color dutyTeal = Color(0xFF0F766E);
  static const Color offDutySlate = Color(0xFF334155);

  static const Color darkScaffold = Color(0xFF090F1E);
  static const Color darkCard = Color(0xFF131C31);
  static const Color darkSurfaceAlt = Color(0xFF1B2742);
  static const Color darkBorder = Color(0xFF283757);
  static const Color darkTextPrimary = Color(0xFFF8FAFC);
  static const Color darkTextSecondary = Color(0xFFCBD5E1);
}

class RunnerTheme {
  static ThemeData get lightTheme {
    final base = GBTheme.lightTheme;
    return base.copyWith(
      scaffoldBackgroundColor: RunnerPalette.pageWhite,
      cardColor: RunnerPalette.pageWhite,
      colorScheme: base.colorScheme.copyWith(
        primary: RunnerPalette.royalBlue,
        onPrimary: Colors.white,
        secondary: RunnerPalette.navyHeader,
        onSecondary: Colors.white,
        surface: RunnerPalette.pageWhite,
        onSurface: RunnerPalette.textPrimary,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: RunnerPalette.navyDeep,
        foregroundColor: Colors.white,
        elevation: 0,
        iconTheme: IconThemeData(color: Colors.white),
        titleTextStyle: TextStyle(
          color: Colors.white,
          fontSize: 18,
          fontWeight: FontWeight.w800,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: RunnerPalette.royalBlue,
          foregroundColor: Colors.white,
          disabledBackgroundColor: RunnerPalette.royalBlue.withValues(alpha: 0.45),
          disabledForegroundColor: Colors.white70,
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: RunnerPalette.royalBlueDark,
          side: const BorderSide(color: RunnerPalette.royalBlue, width: 1.3),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: RunnerPalette.pageWhite,
        surfaceTintColor: Colors.transparent,
        indicatorColor: RunnerPalette.royalTint,
        elevation: 6,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 11.5,
            fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
            color: selected ? RunnerPalette.royalBlueDark : RunnerPalette.textSecondary,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected ? RunnerPalette.royalBlueDark : RunnerPalette.textSecondary,
          );
        }),
      ),
    );
  }

  static ThemeData get darkTheme {
    final base = GBTheme.darkTheme;
    return base.copyWith(
      scaffoldBackgroundColor: RunnerPalette.darkScaffold,
      cardColor: RunnerPalette.darkCard,
      colorScheme: base.colorScheme.copyWith(
        primary: const Color(0xFF60A5FA),
        onPrimary: RunnerPalette.navyDeep,
        secondary: const Color(0xFF93C5FD),
        surface: RunnerPalette.darkCard,
        onSurface: RunnerPalette.darkTextPrimary,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: RunnerPalette.navyDeep,
        foregroundColor: Colors.white,
        elevation: 0,
        iconTheme: IconThemeData(color: Colors.white),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: RunnerPalette.royalBlue,
          foregroundColor: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: RunnerPalette.darkCard,
        surfaceTintColor: Colors.transparent,
        indicatorColor: RunnerPalette.royalBlueDark.withValues(alpha: 0.65),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 11.5,
            fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
            color: selected ? const Color(0xFF93C5FD) : RunnerPalette.darkTextSecondary,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected ? const Color(0xFF93C5FD) : RunnerPalette.darkTextSecondary,
          );
        }),
      ),
    );
  }
}
