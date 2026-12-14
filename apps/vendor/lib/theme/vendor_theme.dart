import 'package:flutter/material.dart';

/// Gaon Dukaan Vendor-specific rural ledger visual system (distinct from Customer & Runner).
class VendorPalette {
  const VendorPalette._();

  static const Color forestDeep = Color(0xFF0D3829);
  static const Color forestHeader = Color(0xFF134B37);
  static const Color forestMid = Color(0xFF1D654B);
  static const Color wheatBg = Color(0xFFF6EFE0);
  static const Color creamPanel = Color(0xFFFFFCF5);
  static const Color mintPanel = Color(0xFFE6F3EB);
  static const Color tealAction = Color(0xFF0E5A52);
  static const Color goldAccent = Color(0xFFD49A1A);
  static const Color goldSoft = Color(0xFFFAF0D4);
  static const Color wheatBorder = Color(0xFFE0D5BC);
  static const Color inkDark = Color(0xFF13241C);
  static const Color inkMuted = Color(0xFF52635A);

  // Dark Mode equivalents with high contrast
  static const Color darkScaffold = Color(0xFF0A1712);
  static const Color darkSurface = Color(0xFF12241C);
  static const Color darkMintPanel = Color(0xFF193227);
  static const Color darkBorder = Color(0xFF284B3C);
  static const Color darkInk = Color(0xFFF4EFE4);
  static const Color darkMuted = Color(0xFFB3C3B9);
  static const Color tealDarkBtn = Color(0xFF13796E);

  // Stock Status Indicators
  static const Color stockAvailable = Color(0xFF15803D);
  static const Color stockAvailableBg = Color(0xFFDCFCE7);
  static const Color stockLow = Color(0xFFB45309);
  static const Color stockLowBg = Color(0xFFFEF3C7);
  static const Color stockOut = Color(0xFFB91C1C);
  static const Color stockOutBg = Color(0xFFFEE2E2);

  static bool isDark(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark;

  static Color pageBg(BuildContext context) =>
      isDark(context) ? darkScaffold : wheatBg;

  static Color panelBg(BuildContext context) =>
      isDark(context) ? darkSurface : creamPanel;

  static Color mintBg(BuildContext context) =>
      isDark(context) ? darkMintPanel : mintPanel;

  static Color border(BuildContext context) =>
      isDark(context) ? darkBorder : wheatBorder;

  static Color textPrimary(BuildContext context) =>
      isDark(context) ? darkInk : inkDark;

  static Color textSecondary(BuildContext context) =>
      isDark(context) ? darkMuted : inkMuted;

  static Color primaryAction(BuildContext context) =>
      isDark(context) ? tealDarkBtn : tealAction;
}

class VendorTheme {
  const VendorTheme._();

  static ThemeData get lightTheme => ThemeData(
        useMaterial3: true,
        brightness: Brightness.light,
        colorScheme: ColorScheme.fromSeed(
          seedColor: VendorPalette.forestHeader,
          brightness: Brightness.light,
          primary: VendorPalette.tealAction,
          secondary: VendorPalette.goldAccent,
          surface: VendorPalette.creamPanel,
          onPrimary: Colors.white,
          onSurface: VendorPalette.inkDark,
        ),
        scaffoldBackgroundColor: VendorPalette.wheatBg,
        cardColor: VendorPalette.creamPanel,
        appBarTheme: const AppBarTheme(
          backgroundColor: VendorPalette.forestHeader,
          foregroundColor: Colors.white,
          elevation: 0,
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: VendorPalette.tealAction,
            foregroundColor: Colors.white,
            elevation: 0,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: VendorPalette.tealAction,
            side: const BorderSide(color: VendorPalette.wheatBorder),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: VendorPalette.wheatBorder),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: VendorPalette.wheatBorder),
          ),
        ),
        dividerColor: VendorPalette.wheatBorder,
      );

  static ThemeData get darkTheme => ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: VendorPalette.forestHeader,
          brightness: Brightness.dark,
          primary: VendorPalette.tealDarkBtn,
          secondary: VendorPalette.goldAccent,
          surface: VendorPalette.darkSurface,
          onPrimary: Colors.white,
          onSurface: VendorPalette.darkInk,
        ),
        scaffoldBackgroundColor: VendorPalette.darkScaffold,
        cardColor: VendorPalette.darkSurface,
        appBarTheme: const AppBarTheme(
          backgroundColor: VendorPalette.forestDeep,
          foregroundColor: Colors.white,
          elevation: 0,
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: VendorPalette.tealDarkBtn,
            foregroundColor: Colors.white,
            elevation: 0,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: VendorPalette.goldAccent,
            side: const BorderSide(color: VendorPalette.darkBorder),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: VendorPalette.darkMintPanel,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: VendorPalette.darkBorder),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: VendorPalette.darkBorder),
          ),
        ),
        dividerColor: VendorPalette.darkBorder,
      );
}
