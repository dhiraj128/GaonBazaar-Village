import 'dart:async';
import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:geolocator/geolocator.dart';
import 'package:localization/localization.dart';
import '../state/app_state.dart';
import '../widgets/customer_catalog_helpers.dart';
import '../widgets/service_checking_view.dart';
import 'home_tab.dart';
import 'categories_tab.dart';
import 'ai_assistant_tab.dart';
import 'cart_tab.dart';
import 'account_tab.dart';
import 'map_picker_screen.dart';
import 'phone_auth_screen.dart';

enum _StartupServiceStatus {
  checkingLocation,
  checkingStores,
  ready,
  unreachable,
  locationCancelled,
  networkError,
}

class MainNavScreen extends StatefulWidget {
  final bool startWithServiceCheck;

  const MainNavScreen({
    super.key,
    this.startWithServiceCheck = false,
  });

  @override
  State<MainNavScreen> createState() => _MainNavScreenState();
}

class _MainNavScreenState extends State<MainNavScreen> {
  int _currentIndex = 0;
  bool _redirectingToAuth = false;
  bool _didInitServiceGate = false;
  bool _checkInFlight = false;
  bool _isMapPickerOpen = false;
  bool _notificationsStarted = false;
  _StartupServiceStatus _serviceStatus = _StartupServiceStatus.checkingLocation;
  double? _resolvedLat;
  double? _resolvedLng;
  bool _boloActive = false;
  String _boloStatusLabel = '';
  VoidCallback? _boloEndCallback;
  Timer? _notifPollTimer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_didInitServiceGate) return;
    _didInitServiceGate = true;

    final state = AppStateProvider.of(context);
    final hasSession = !state.isInitialized ||
        state.currentUser != null ||
        (state.authToken ?? '').trim().isNotEmpty ||
        (state.refreshToken ?? '').trim().isNotEmpty;
    if (!hasSession) {
      return;
    }

    final cachedOnlineStores = state.browseStores
        .where((s) => s.isApproved && s.isOnline)
        .toList();
    if (!widget.startWithServiceCheck &&
        state.hasCurrentBrowseCatalog &&
        cachedOnlineStores.isNotEmpty) {
      _resolvedLat = state.selectedAddress.latitude;
      _resolvedLng = state.selectedAddress.longitude;
      _serviceStatus = _StartupServiceStatus.ready;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _ensureNotificationsStarted(state);
      });
      return;
    }

    _serviceStatus = state.hasConfirmedAddress
        ? _StartupServiceStatus.checkingStores
        : _StartupServiceStatus.checkingLocation;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _runServiceCheck(
          force: widget.startWithServiceCheck,
          trySavedAddressesFirst: true,
        );
      }
    });
  }

  @override
  void dispose() {
    _notifPollTimer?.cancel();
    super.dispose();
  }

  void _ensureNotificationsStarted(CustomerAppState state) {
    if (_notificationsStarted) return;
    _notificationsStarted = true;
    state.requestNotificationPermissionIfNeeded();
    state.fetchNotifications();
    _notifPollTimer?.cancel();
    _notifPollTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!mounted || !state.isAuthenticated) return;
      state.fetchNotifications();
    });
  }

  Future<({double lat, double lng})?> _resolveCurrentGpsPosition() async {
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled()
          .timeout(const Duration(seconds: 3), onTimeout: () => false);
      if (!serviceEnabled) return null;

      var permission = await Geolocator.checkPermission()
          .timeout(const Duration(seconds: 3), onTimeout: () => LocationPermission.denied);
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission()
            .timeout(const Duration(seconds: 12), onTimeout: () => LocationPermission.denied);
      }
      if (permission != LocationPermission.whileInUse &&
          permission != LocationPermission.always) {
        return null;
      }

      Position? pos;
      try {
        pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.medium,
            timeLimit: Duration(seconds: 7),
          ),
        );
      } catch (_) {
        try {
          pos = await Geolocator.getLastKnownPosition()
              .timeout(const Duration(seconds: 2), onTimeout: () => null);
        } catch (_) {
          pos = null;
        }
      }

      if (pos == null) return null;
      if ((pos.latitude == 0.0 && pos.longitude == 0.0) ||
          pos.latitude.isNaN ||
          pos.longitude.isNaN) {
        return null;
      }
      return (lat: pos.latitude, lng: pos.longitude);
    } catch (_) {
      return null;
    }
  }

  Future<void> _openMapPickerFallback({required bool keepCurrentOnCancel}) async {
    if (_isMapPickerOpen || !mounted) return;
    _isMapPickerOpen = true;
    final state = AppStateProvider.of(context);
    final prevLat = state.hasConfirmedAddress ? state.selectedAddress.latitude : null;
    final prevLng = state.hasConfirmedAddress ? state.selectedAddress.longitude : null;
    bool? picked;
    try {
      picked = await Navigator.of(context).push<bool>(
        MaterialPageRoute(builder: (_) => const MapPickerScreen()),
      );
    } finally {
      _isMapPickerOpen = false;
    }
    if (!mounted) return;

    final nowHasAddress = state.hasConfirmedAddress;
    final addressChanged = nowHasAddress &&
        (prevLat != state.selectedAddress.latitude ||
            prevLng != state.selectedAddress.longitude);

    if (picked == true || addressChanged || (!keepCurrentOnCancel && nowHasAddress)) {
      await _runServiceCheck(force: true, trySavedAddressesFirst: false);
    } else if (!keepCurrentOnCancel) {
      setState(() => _serviceStatus = _StartupServiceStatus.locationCancelled);
    }
  }

  Future<void> _runServiceCheck({
    bool force = false,
    bool trySavedAddressesFirst = false,
  }) async {
    if (_checkInFlight || !mounted) return;
    final state = AppStateProvider.of(context);
    final hasSession = !state.isInitialized ||
        state.currentUser != null ||
        (state.authToken ?? '').trim().isNotEmpty ||
        (state.refreshToken ?? '').trim().isNotEmpty;
    if (!hasSession) return;

    _checkInFlight = true;
    try {
      double? lat;
      double? lng;

      if (state.hasConfirmedAddress) {
        lat = state.selectedAddress.latitude;
        lng = state.selectedAddress.longitude;
      } else {
        if (mounted && _serviceStatus != _StartupServiceStatus.checkingLocation) {
          setState(() => _serviceStatus = _StartupServiceStatus.checkingLocation);
        }

        if (trySavedAddressesFirst && (state.authToken ?? '').trim().isNotEmpty) {
          try {
            await state.fetchAddresses().timeout(
                  const Duration(seconds: 3),
                  onTimeout: () {},
                );
          } catch (_) {}
          if (!mounted) return;
          if (state.hasConfirmedAddress) {
            lat = state.selectedAddress.latitude;
            lng = state.selectedAddress.longitude;
          }
        }

        if (lat == null || lng == null) {
          final gps = await _resolveCurrentGpsPosition();
          if (!mounted) return;
          if (gps == null) {
            _checkInFlight = false;
            await _openMapPickerFallback(keepCurrentOnCancel: false);
            return;
          }
          lat = gps.lat;
          lng = gps.lng;
        }
      }

      if (!mounted) return;
      _resolvedLat = lat;
      _resolvedLng = lng;
      setState(() => _serviceStatus = _StartupServiceStatus.checkingStores);

      if (force || !state.launchOfferActive) {
        state.fetchAppConfig();
      }

      await state.refreshBrowseCatalogIfNeeded(
        force: force,
        overrideLatitude: lat,
        overrideLongitude: lng,
      );
      if (!mounted) return;

      if (!state.lastBrowseFetchSucceeded) {
        setState(() => _serviceStatus = _StartupServiceStatus.networkError);
      } else {
        final onlineStores = state.browseStores
            .where((s) => s.isApproved && s.isOnline)
            .toList();
        setState(() {
          _serviceStatus = onlineStores.isNotEmpty
              ? _StartupServiceStatus.ready
              : _StartupServiceStatus.unreachable;
        });
      }
      _ensureNotificationsStarted(state);
    } finally {
      _checkInFlight = false;
    }
  }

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

    if (_serviceStatus == _StartupServiceStatus.checkingLocation ||
        _serviceStatus == _StartupServiceStatus.checkingStores) {
      return ServiceCheckingView(
        phase: _serviceStatus == _StartupServiceStatus.checkingStores
            ? ServiceCheckPhase.checkingStores
            : ServiceCheckPhase.checkingLocation,
      );
    }

    if (_serviceStatus == _StartupServiceStatus.locationCancelled) {
      return ServiceLocationPromptView(
        onSelectOnMap: () => _openMapPickerFallback(keepCurrentOnCancel: false),
        onRetryGps: () => _runServiceCheck(force: true, trySavedAddressesFirst: false),
      );
    }

    if (_serviceStatus == _StartupServiceStatus.networkError) {
      return ServiceLocationPromptView(
        isNetworkError: true,
        onSelectOnMap: () => _openMapPickerFallback(keepCurrentOnCancel: true),
        onRetryGps: () => _runServiceCheck(force: true, trySavedAddressesFirst: false),
      );
    }

    final loc = GBLocalizations.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final tabs = [
      HomeTab(
        onTabChange: _onTabChange,
        initialServiceCheckDone: true,
        initialResolvedLat: _resolvedLat,
        initialResolvedLng: _resolvedLng,
        onRequestAddressChange: () =>
            _openMapPickerFallback(keepCurrentOnCancel: true),
      ),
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
                color: CustomerPalette.primaryGreen.withValues(alpha: isDark ? 0.22 : 0.1),
                child: Container(
                  key: const Key('bolo_persistent_voice_bar'),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    border: Border(
                      top: BorderSide(
                        color: CustomerPalette.primaryGreen.withValues(alpha: 0.35),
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
                                decoration: const BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: CustomerPalette.primaryGreen,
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
                                        color: isDark
                                            ? GBColors.primaryLight
                                            : CustomerPalette.primaryGreen,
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
                          color: CustomerPalette.primaryGreen,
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
                          color: CustomerPalette.primaryGreen,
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
