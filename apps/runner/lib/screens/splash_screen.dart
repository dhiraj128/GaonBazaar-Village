import 'dart:async';
import 'package:flutter/material.dart';
import '../state/runner_state.dart';
import 'runner_auth_screen.dart';
import 'runner_dashboard_screen.dart';
import 'runner_language_selection_screen.dart';
import 'runner_onboarding_wizard.dart';
import 'runner_pending_approval_screen.dart';

/// Determines the exact startup destination after the Runner splash screen.
Widget resolveRunnerStartScreen(RunnerAppState state) {
  final hasSession = state.currentUser != null &&
      ((state.authToken ?? '').trim().isNotEmpty ||
          (state.refreshToken ?? '').trim().isNotEmpty);
  if (hasSession) {
    if (state.isSuspended) {
      return const RunnerPendingApprovalScreen();
    }
    if (state.runnerProfile == null || !state.hasCompletedOnboarding) {
      return const RunnerOnboardingWizard();
    }
    if (state.isApproved && !state.isRejected) {
      return const RunnerDashboardScreen();
    }
    return const RunnerPendingApprovalScreen();
  }
  if (!state.hasSavedLocale) {
    return const RunnerLanguageSelectionScreen();
  }
  return const RunnerAuthScreen();
}

class RunnerSplashScreen extends StatefulWidget {
  const RunnerSplashScreen({super.key});

  @override
  State<RunnerSplashScreen> createState() => _RunnerSplashScreenState();
}

class _RunnerSplashScreenState extends State<RunnerSplashScreen> {
  static const Color _runnerSplashColor = Color(0xFF1E3A8A); // Deep Royal Blue (Gaon Mitra)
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

  Future<void> _waitForInit(RunnerAppState state) async {
    var waitedMs = 0;
    while (!state.isInitialized && waitedMs < _maxInitWaitMs) {
      await Future.delayed(const Duration(milliseconds: 50));
      if (!mounted || _hasNavigated) return;
      waitedMs += 50;
    }
  }

  Future<void> _navigateAfterInit() async {
    final state = RunnerStateProvider.of(context);
    await Future.wait([_minDelay, _waitForInit(state)]);

    if (!mounted || _hasNavigated) return;
    _hasNavigated = true;
    final target = resolveRunnerStartScreen(state);
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => target),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _runnerSplashColor,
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
                  BoxShadow(color: Colors.black.withOpacity(0.2), blurRadius: 16, offset: const Offset(0, 6)),
                ],
              ),
              child: const Icon(
                Icons.two_wheeler_rounded,
                size: 64,
                color: _runnerSplashColor,
              ),
            ),
            const SizedBox(height: 24),
            const Text(
              'गाँव मित्र',
              style: TextStyle(
                color: Colors.white,
                fontSize: 30,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Gaon Mitra',
              style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.4,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'GaonBazaar Delivery Partner',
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
                '8 किमी क्षेत्र • तुरंत भुगतान • स्थानीय डिलीवरी',
                style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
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
