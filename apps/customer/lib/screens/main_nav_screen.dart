import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import '../state/app_state.dart';
import '../widgets/customer_catalog_helpers.dart';
import 'home_tab.dart';
import 'categories_tab.dart';
import 'ai_assistant_tab.dart';
import 'cart_tab.dart';
import 'account_tab.dart';
import 'phone_auth_screen.dart';

class MainNavScreen extends StatefulWidget {
  const MainNavScreen({super.key});

  @override
  State<MainNavScreen> createState() => _MainNavScreenState();
}

class _MainNavScreenState extends State<MainNavScreen> {
  int _currentIndex = 0;
  bool _redirectingToAuth = false;
  bool _boloActive = false;
  bool _boloListening = false;
  bool _boloSpeaking = false;
  bool _boloBusy = false;
  String _boloStatusLabel = '';
  VoidCallback? _boloEndCallback;

  void _onTabChange(int index) {
    setState(() {
      _currentIndex = index;
    });
  }

  void _handleBoloVoiceSessionChanged({
    required bool active,
    required bool listening,
    required bool speaking,
    required bool busy,
    required String statusLabel,
    VoidCallback? onEnd,
  }) {
    if (!mounted) return;
    setState(() {
      _boloActive = active;
      _boloListening = listening;
      _boloSpeaking = speaking;
      _boloBusy = busy;
      _boloStatusLabel = statusLabel;
      _boloEndCallback = onEnd;
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = AppStateProvider.of(context);
    if (state.isInitialized &&
        state.currentUser == null &&
        (state.authToken ?? '').trim().isEmpty &&
        (state.refreshToken ?? '').trim().isEmpty &&
        !_redirectingToAuth) {
      _redirectingToAuth = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const PhoneAuthScreen()),
          (_) => false,
        );
      });
    }
    final loc = GBLocalizations.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final tabs = [
      HomeTab(onTabChange: _onTabChange),
      CategoriesTab(onTabChange: _onTabChange),
      AiAssistantTab(
        active: _currentIndex == 2,
        onTabChange: (idx) => _onTabChange(idx == 2 ? 3 : idx),
        onVoiceSessionChanged: _handleBoloVoiceSessionChanged,
      ),
      CartTab(onTabChange: _onTabChange),
      AccountTab(onTabChange: _onTabChange),
    ];

    return WillPopScope(
      onWillPop: () async {
        if (_currentIndex != 0) {
          setState(() => _currentIndex = 0);
          return false;
        }
        return true;
      },
      child: Scaffold(
        body: Column(
          children: [
            Expanded(
              child: IndexedStack(
                index: _currentIndex,
                children: tabs,
              ),
            ),
            if (_boloActive && _currentIndex != 2)
              Material(
                color: _boloListening
                    ? GBColors.error.withValues(alpha: isDark ? 0.22 : 0.1)
                    : CustomerPalette.primaryGreen.withValues(alpha: isDark ? 0.22 : 0.1),
                child: Container(
                  key: const Key('bolo_persistent_voice_bar'),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    border: Border(
                      top: BorderSide(
                        color: (_boloListening ? GBColors.error : CustomerPalette.primaryGreen)
                            .withValues(alpha: 0.35),
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: InkWell(
                          onTap: () => _onTabChange(2),
                          borderRadius: BorderRadius.circular(8),
                          child: Row(
                            children: [
                              Container(
                                width: 32,
                                height: 32,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: _boloListening
                                      ? GBColors.error
                                      : (_boloSpeaking || _boloBusy
                                          ? CustomerPalette.primaryGreen
                                          : GBColors.primary),
                                ),
                                child: const Icon(
                                  Icons.mic_rounded,
                                  color: Colors.white,
                                  size: 18,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      _boloStatusLabel.isNotEmpty
                                          ? _boloStatusLabel
                                          : (loc.isHindi ? 'बोलो • सुन रहे हैं…' : 'Bolo • Listening'),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w800,
                                        color: _boloListening
                                            ? GBColors.error
                                            : (isDark
                                                ? GBColors.primaryLight
                                                : CustomerPalette.primaryGreen),
                                      ),
                                    ),
                                    Text(
                                      loc.isHindi ? 'खोलने के लिए टैप करें' : 'Tap to return to Bolo',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: isDark
                                            ? GBColors.textMutedDark
                                            : GBColors.textMutedLight,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      TextButton.icon(
                        key: const Key('bolo_persistent_end'),
                        onPressed: _boloEndCallback,
                        style: TextButton.styleFrom(
                          foregroundColor: GBColors.error,
                          backgroundColor: isDark ? GBColors.cardDark : Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                            side: BorderSide(color: GBColors.error.withValues(alpha: 0.4)),
                          ),
                        ),
                        icon: const Icon(Icons.call_end_rounded, size: 16),
                        label: Text(
                          loc.isHindi ? 'समाप्त' : 'End',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
        bottomNavigationBar: BottomNavigationBar(
          currentIndex: _currentIndex,
          onTap: _onTabChange,
          type: BottomNavigationBarType.fixed,
          backgroundColor: isDark ? GBColors.surfaceDark : CustomerPalette.cardWhite,
          selectedItemColor: isDark ? GBColors.primaryLight : CustomerPalette.primaryGreen,
          unselectedItemColor: isDark ? GBColors.textMutedDark : GBColors.textMutedLight,
          selectedFontSize: 12,
          unselectedFontSize: 11,
          items: [
            BottomNavigationBarItem(
              icon: const Icon(Icons.home_outlined),
              activeIcon: const Icon(Icons.home_filled),
              label: loc.tr('tab_home'),
            ),
            BottomNavigationBarItem(
              icon: const Icon(Icons.grid_view_outlined),
              activeIcon: const Icon(Icons.grid_view_rounded),
              label: loc.isHindi ? 'श्रेणियाँ' : 'Categories',
            ),
            BottomNavigationBarItem(
              icon: Stack(
                clipBehavior: Clip.none,
                children: [
                  const Icon(Icons.mic_none_rounded),
                  if (_boloActive)
                    Positioned(
                      top: -2,
                      right: -4,
                      child: Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                          color: _boloListening ? GBColors.error : CustomerPalette.primaryGreen,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                ],
              ),
              activeIcon: Stack(
                clipBehavior: Clip.none,
                children: [
                  const Icon(Icons.mic_rounded),
                  if (_boloActive)
                    Positioned(
                      top: -2,
                      right: -4,
                      child: Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                          color: _boloListening ? GBColors.error : CustomerPalette.primaryGreen,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                ],
              ),
              label: loc.tr('tab_ai'),
            ),
            BottomNavigationBarItem(
              icon: Stack(
                clipBehavior: Clip.none,
                children: [
                  const Icon(Icons.shopping_cart_outlined),
                  if (state.cartCount > 0)
                    Positioned(
                      top: -4,
                      right: -8,
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: const BoxDecoration(
                          color: GBColors.error,
                          shape: BoxShape.circle,
                        ),
                        child: Text(
                          '${state.cartCount}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              activeIcon: Stack(
                clipBehavior: Clip.none,
                children: [
                  const Icon(Icons.shopping_cart),
                  if (state.cartCount > 0)
                    Positioned(
                      top: -4,
                      right: -8,
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: const BoxDecoration(
                          color: GBColors.error,
                          shape: BoxShape.circle,
                        ),
                        child: Text(
                          '${state.cartCount}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              label: loc.tr('tab_cart'),
            ),
            BottomNavigationBarItem(
              icon: const Icon(Icons.person_outline),
              activeIcon: const Icon(Icons.person),
              label: loc.tr('tab_account'),
            ),
          ],
        ),
      ),
    );
  }
}
