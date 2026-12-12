import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import 'state/app_state.dart';
import 'screens/splash_screen.dart';
import 'widgets/customer_catalog_helpers.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const GaonBazaarCustomerApp());
}

class GaonBazaarCustomerApp extends StatefulWidget {
  const GaonBazaarCustomerApp({super.key});

  @override
  State<GaonBazaarCustomerApp> createState() => _GaonBazaarCustomerAppState();
}

class _GaonBazaarCustomerAppState extends State<GaonBazaarCustomerApp> with WidgetsBindingObserver {
  final CustomerAppState _appState = CustomerAppState();

  @override
  void initState() {
    super.initState();
    GBProductImage.mediaBaseHost =
        _appState.apiClient.baseUrl.replaceAll(RegExp(r'/api/v1/?$'), '');
    WidgetsBinding.instance.addObserver(this);
    _appState.init();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _appState.refreshSessionIfNeeded();
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppStateProvider(
      notifier: _appState,
      child: AnimatedBuilder(
        animation: _appState,
        builder: (context, _) {
          final customerLightTheme = GBTheme.lightTheme.copyWith(
            primaryColor: CustomerPalette.primaryGreen,
            scaffoldBackgroundColor: CustomerPalette.warmPageBg,
            colorScheme: GBTheme.lightTheme.colorScheme.copyWith(
              primary: CustomerPalette.primaryGreen,
              surface: CustomerPalette.cardWhite,
            ),
            elevatedButtonTheme: ElevatedButtonThemeData(
              style: ElevatedButton.styleFrom(
                backgroundColor: CustomerPalette.primaryGreen,
                foregroundColor: Colors.white,
                minimumSize: const Size(64, 48),
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ),
            bottomNavigationBarTheme: GBTheme.lightTheme.bottomNavigationBarTheme.copyWith(
              selectedItemColor: CustomerPalette.primaryGreen,
            ),
          );
          return MaterialApp(
            title: 'GaonBazaar Customer',
            debugShowCheckedModeBanner: false,
            theme: customerLightTheme,
            darkTheme: GBTheme.darkTheme,
            themeMode: _appState.themeMode,
            locale: Locale(_appState.currentLocale),
            supportedLocales: const [
              Locale('hi'),
              Locale('en'),
            ],
            localizationsDelegates: const [
              GBLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            builder: (context, child) {
              if (kIsWeb) {
                return Container(
                  color: const Color(0xFF0F172A),
                  alignment: Alignment.center,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(28),
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 430, maxHeight: 900),
                      decoration: BoxDecoration(
                        color: Theme.of(context).scaffoldBackgroundColor,
                        border: Border.all(color: Colors.white24, width: 2),
                        boxShadow: const [
                          BoxShadow(
                            color: Colors.black54,
                            blurRadius: 30,
                            spreadRadius: 8,
                          ),
                        ],
                      ),
                      child: child,
                    ),
                  ),
                );
              }
              return child ?? const SizedBox();
            },
            home: const SplashScreen(),
          );
        },
      ),
    );
  }
}
