import 'dart:async';
import 'package:flutter/material.dart';
import '../state/vendor_state.dart';
import 'vendor_auth_screen.dart';
import 'vendor_dashboard_screen.dart';
import 'vendor_language_selection_screen.dart';
import 'vendor_onboarding_wizard.dart';
import 'vendor_pending_approval_screen.dart';

/// Determines the exact startup destination after the Vendor splash screen.
Widget resolveVendorStartScreen(VendorAppState state) {
  final hasSession = state.currentUser != null &&
      ((state.authToken ?? '').trim().isNotEmpty ||
          (state.refreshToken ?? '').trim().isNotEmpty);
  if (hasSession) {
    if (state.isSuspended) {
      return const VendorPendingApprovalScreen();
    }
    if (state.myStore == null || !state.hasSubmittedOnboarding) {
      return const VendorOnboardingWizard();
    }
    if (state.isStoreApproved && !state.isRejected) {
      return const VendorDashboardScreen();
    }
    return const VendorPendingApprovalScreen();
  }
  if (!state.hasSavedLocale) {
    return const VendorLanguageSelectionScreen();
  }
  return const VendorAuthScreen();
}

class VendorSplashScreen extends StatefulWidget {
  const VendorSplashScreen({super.key});

  @override
  State<VendorSplashScreen> createState() => _VendorSplashScreenState();
}

class _VendorSplashScreenState extends State<VendorSplashScreen> {
  static const Color _vendorSplashColor = Color(0xFFB45309); // Deep Terracotta Amber (Gaon Dukaan)
  static const Duration _minSplashDuration = Duration(milliseconds: 2500);
  static const int _maxInitWaitMs = 5000;
  late final Future<void> _minDelay;
  bool _hasStartedNavigation = false;
  bool _hasNavigated = false;

  @override
  void initState() {
    super.initState();
    _minDelay = Future<void>.delayed(_minSplashDuration);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_hasStartedNavigation) {
      _hasStartedNavigation = true;
      _navigateAfterInit();
    }
  }

  Future<void> _waitForInit(VendorAppState state) async {
    var waitedMs = 0;
    while (!state.isInitialized && waitedMs < _maxInitWaitMs) {
      await Future.delayed(const Duration(milliseconds: 50));
      if (!mounted || _hasNavigated) return;
      waitedMs += 50;
    }
  }

  Future<void> _navigateAfterInit() async {
    final state = VendorStateProvider.of(context);
    await Future.wait([_minDelay, _waitForInit(state)]);

    if (!mounted || _hasNavigated) return;
    _hasNavigated = true;
    final target = resolveVendorStartScreen(state);
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => target),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _vendorSplashColor,
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.2),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: const Icon(
                Icons.storefront_rounded,
                size: 60,
                color: _vendorSplashColor,
              ),
            ),
            const SizedBox(height: 24),
            const Text(
              'गाँव दुकान',
              style: TextStyle(
                color: Colors.white,
                fontSize: 30,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Gaon Dukaan',
              style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.4,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'GaonBazaar Shopkeeper Partner',
              style: TextStyle(
                color: Colors.white.withOpacity(0.88),
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.2),
                borderRadius: BorderRadius.circular(20),
              ),
              child: const Text(
                '0% कमीशन • तुरंत डिलीवरी • स्थानीय बाज़ार',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(height: 48),
            const SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.5),
            ),
          ],
        ),
      ),
    );
  }
}
