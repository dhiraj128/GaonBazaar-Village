import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_models/shared_models.dart';
import 'package:api_client/api_client.dart';
import 'runner_session_store.dart';

const MethodChannel _runnerAppInfoChannel = MethodChannel('com.gaonbazaar.runner/app_info');
const MethodChannel _runnerAlertChannel = MethodChannel('com.gaonbazaar.runner/alert_feedback');
const MethodChannel _runnerNotifChannel = MethodChannel('com.gaonbazaar.runner/notifications');
const String _runnerShownNotifKey = 'gb_runner_shown_notif_ids';
const String _runnerSeededNotifKey = 'gb_runner_notif_seeded';

class RunnerAppState extends ChangeNotifier {
  final GBApiClient apiClient;
  final RunnerSessionStore sessionStore;
  final bool skipHostProbe;

  RunnerAppState({
    GBApiClient? apiClient,
    RunnerSessionStore? sessionStore,
    this.skipHostProbe = false,
  })  : apiClient = apiClient ?? GBApiClient(),
        sessionStore = sessionStore ?? RunnerSessionStore() {
    this.apiClient.onUnauthorizedRefresh = _handleUnauthorizedRefresh;
  }

  GBUser? currentUser;
  String? authToken;
  String? refreshToken;
  Completer<bool>? _refreshCompleter;
  Future<void>? _validationInFlight;
  bool _lastRefreshTerminallyRejected = false;
  String currentLocale = 'hi';
  ThemeMode themeMode = ThemeMode.light;

  bool isOnline = false;
  bool isApproved = false;
  bool isAccountSuspended = false;
  String? suspensionReason;
  String? lastOnboardingError;
  bool isInitialized = false;
  bool hasSavedLocale = false;
  bool isLoadingJobs = false;
  bool isLoadingReturns = false;

  String appVersion = '1.0.6';
  String appBuildNumber = '9007';

  bool notifNewDelivery = true;
  bool notifOrderUpdates = true;
  bool notifReturnPickups = true;
  bool notifSettlements = true;
  bool notifSound = true;
  bool notifVibration = true;

  DateTime? lastLocationUpdatedAt;
  String? _reverseGeocodedLocationLabel;
  double? _lastGeocodedLat;
  double? _lastGeocodedLng;
  bool _isGeocodingLocation = false;
  final Set<String> _knownAvailableJobIds = <String>{};
  int newlyArrivedMissionsCount = 0;

  Map<String, dynamic>? runnerProfile;

  double todayEarnings = 0.0;
  int completedTrips = 0;
  double cashCollectedToRemit = 0.0;

  List<GBOrder> activeJobs = [];
  List<GBReturnRequest> runnerReturns = [];
  Map<String, dynamic>? finances;
  List<GBNotification> notifications = [];
  int get unreadNotificationCount => notifications.where((n) => !n.isRead).length;
  final Set<String> _shownSystemNotifIds = <String>{};
  bool _notifBaselineSeeded = false;
  bool _notifPermissionRequested = false;

  bool get isHindi => currentLocale == 'hi';

  bool get isSuspended =>
      isAccountSuspended ||
      (runnerProfile?['is_suspended'] == true) ||
      (currentUser != null && !currentUser!.isActive);

  String? get rejectionReason => runnerProfile?['rejection_reason']?.toString().trim().isNotEmpty == true
      ? runnerProfile!['rejection_reason'].toString().trim()
      : null;

  bool get isRejected => !isApproved && rejectionReason != null;

  bool get isAadhaarVerified =>
      (currentUser?.aadhaarVerified ?? false) || (runnerProfile?['aadhaar_verified'] == true);

  bool get isManualKycSubmitted =>
      !isAadhaarVerified &&
      ((currentUser?.manualKycSubmitted ?? false) ||
          currentUser?.kycStatus == 'manual_review_pending' ||
          runnerProfile?['manual_kyc_submitted'] == true ||
          runnerProfile?['kyc_status'] == 'manual_review_pending');

  String? get verifiedIdentityName {
    final pName = runnerProfile?['verified_identity_name']?.toString().trim();
    if (pName != null && pName.isNotEmpty) return pName;
    return currentUser?.verifiedIdentityName;
  }

  String? get submittedIdentityName {
    final v = verifiedIdentityName?.trim();
    if (v != null && v.isNotEmpty) return v;
    final n = currentUser?.name?.trim();
    if (n != null && n.isNotEmpty) return n;
    final p = runnerProfile?['name']?.toString().trim();
    if (p != null && p.isNotEmpty) return p;
    return null;
  }

  double? get serviceAreaLatitude {
    final raw = (runnerProfile?['service_area_latitude'] as num?)?.toDouble();
    final lng = serviceAreaLongitude;
    return hasValidCoordinates(raw, lng) ? raw : null;
  }

  double? get serviceAreaLongitude =>
      (runnerProfile?['service_area_longitude'] as num?)?.toDouble();

  String get serviceAreaVillage =>
      (runnerProfile?['service_area_village'] ?? '').toString().trim();

  String get serviceAreaDistrict =>
      (runnerProfile?['service_area_district'] ?? '').toString().trim();

  double get serviceAreaRadiusKm =>
      (runnerProfile?['service_radius_km'] as num?)?.toDouble() ?? 8.0;

  String get payoutVerificationStatus =>
      (runnerProfile?['payout_verification_status'] ?? 'NOT_CONFIGURED').toString();

  bool get hasPayoutConfigured =>
      runnerProfile?['has_payout_account'] == true ||
      runnerProfile?['bank_account_configured'] == true ||
      linkedUpiId.isNotEmpty;

  String get payoutSummaryText {
    final summary = runnerProfile?['payout_account_summary']?.toString().trim();
    if (summary != null && summary.isNotEmpty) return summary;
    if (linkedUpiId.isNotEmpty) return linkedUpiId;
    return isHindi ? 'कोई पेआउट विवरण दर्ज नहीं' : 'Not Configured';
  }

  double? get currentLatitude {
    final raw = (runnerProfile?['current_latitude'] as num?)?.toDouble() ??
        (runnerProfile?['latitude'] as num?)?.toDouble();
    return hasValidCoordinates(raw, currentLongitudeRaw) ? raw : null;
  }

  double? get currentLongitudeRaw =>
      (runnerProfile?['current_longitude'] as num?)?.toDouble() ??
      (runnerProfile?['longitude'] as num?)?.toDouble();

  double? get currentLongitude {
    final lat = (runnerProfile?['current_latitude'] as num?)?.toDouble() ??
        (runnerProfile?['latitude'] as num?)?.toDouble();
    final lng = currentLongitudeRaw;
    return hasValidCoordinates(lat, lng) ? lng : null;
  }

  double get totalDeliveryEarnings => (finances?['total_delivery_earnings'] as num?)?.toDouble() ?? todayEarnings;
  double get todayEarningsTotal => (finances?['today_earnings'] as num?)?.toDouble() ?? todayEarnings;
  double get weeklyEarnings => (finances?['weekly_earnings'] as num?)?.toDouble() ?? 0.0;
  List<Map<String, dynamic>> get trips => (finances?['trips'] as List<dynamic>?)?.cast<Map<String, dynamic>>() ?? [];

  String get linkedUpiId {
    final upi = (finances?['upi_id'] as String?) ?? (runnerProfile?['upi_id'] as String?);
    if (upi == null || upi.trim().isEmpty || upi.trim() == 'runner@upi' || upi.trim() == 'NOT_CONFIGURED') {
      return '';
    }
    return upi.trim();
  }

  bool get hasAuthorizedLocation =>
      hasValidCoordinates(currentLatitude, currentLongitude) ||
      hasValidCoordinates(serviceAreaLatitude, serviceAreaLongitude);

  String get locationDisplayLabel {
    final liveLabel = _reverseGeocodedLocationLabel?.trim() ?? '';
    if (liveLabel.isNotEmpty && !isGpsStale) {
      return liveLabel;
    }
    final village = serviceAreaVillage;
    final district = serviceAreaDistrict;
    if (village.isNotEmpty && district.isNotEmpty && village.toLowerCase() != district.toLowerCase()) {
      return '$village, $district';
    }
    if (village.isNotEmpty) return village;
    if (district.isNotEmpty) return district;
    if (liveLabel.isNotEmpty) return liveLabel;
    if (!isGpsStale && hasValidCoordinates(currentLatitude, currentLongitude)) {
      return '${currentLatitude!.toStringAsFixed(4)}, ${currentLongitude!.toStringAsFixed(4)}';
    }
    if (hasValidCoordinates(serviceAreaLatitude, serviceAreaLongitude)) {
      return '${serviceAreaLatitude!.toStringAsFixed(4)}, ${serviceAreaLongitude!.toStringAsFixed(4)}';
    }
    return isHindi ? 'लोकेशन अनुमति या कार्य क्षेत्र चुनें' : 'Enable GPS or set delivery area';
  }

  bool get isGpsStale {
    if (!hasValidCoordinates(currentLatitude, currentLongitude)) return true;
    final ts = lastLocationUpdatedAt;
    if (ts == null) return true;
    return DateTime.now().difference(ts).inSeconds > 120;
  }

  String _notifPrefKey(String field) {
    final uid = (currentUser?.id ?? runnerProfile?['user_id'] ?? 'anon').toString();
    return 'gb_runner_notif_${uid}_$field';
  }

  Future<void> _loadNotificationPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      notifNewDelivery = prefs.getBool(_notifPrefKey('new_delivery')) ?? true;
      notifOrderUpdates = prefs.getBool(_notifPrefKey('order_updates')) ?? true;
      notifReturnPickups = prefs.getBool(_notifPrefKey('return_pickups')) ?? true;
      notifSettlements = prefs.getBool(_notifPrefKey('settlements')) ?? true;
      notifSound = prefs.getBool(_notifPrefKey('sound')) ?? true;
      notifVibration = prefs.getBool(_notifPrefKey('vibration')) ?? true;
    } catch (_) {}
  }

  Future<void> setNotificationPreference(String field, bool value) async {
    switch (field) {
      case 'new_delivery':
        notifNewDelivery = value;
        break;
      case 'order_updates':
        notifOrderUpdates = value;
        break;
      case 'return_pickups':
        notifReturnPickups = value;
        break;
      case 'settlements':
        notifSettlements = value;
        break;
      case 'sound':
        notifSound = value;
        break;
      case 'vibration':
        notifVibration = value;
        break;
    }
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_notifPrefKey(field), value);
    } catch (_) {}
  }

  Future<void> playIncomingAlertCue() async {
    if (!notifSound && !notifVibration) return;
    try {
      await _runnerAlertChannel.invokeMethod('playAlertCue', {
        'sound': notifSound,
        'vibrate': notifVibration,
      });
    } catch (_) {}
  }

  void dismissNewMissionBanner() {
    if (newlyArrivedMissionsCount != 0) {
      newlyArrivedMissionsCount = 0;
      notifyListeners();
    }
  }

  int get profileCompletionPercentage {
    if (runnerProfile == null) return 20;
    int score = 40; // Initial registration
    if (runnerProfile!['vehicle_number'] != null && runnerProfile!['vehicle_number'].toString().isNotEmpty) score += 20;
    if (isApproved) score += 20;
    if (linkedUpiId.isNotEmpty) score += 20;
    return score.clamp(0, 100);
  }

  GBOrder? get activeMission {
    final runnerId = runnerProfile?['id'] as String? ?? currentUser?.id;
    const activeStatuses = ['RUNNER_ASSIGNED', 'PICKED_UP', 'OUT_FOR_DELIVERY'];
    try {
      return activeJobs.firstWhere((o) =>
          (o.runnerId == runnerId || (o.runnerId != null && o.runnerId!.isNotEmpty)) &&
          activeStatuses.contains(o.status));
    } catch (_) {
      try {
        return activeJobs.firstWhere((o) => activeStatuses.contains(o.status));
      } catch (_) {
        return null;
      }
    }
  }

  List<GBOrder> get availableJobs {
    const activeStatuses = ['RUNNER_ASSIGNED', 'PICKED_UP', 'OUT_FOR_DELIVERY'];
    return activeJobs.where((o) => !activeStatuses.contains(o.status) || o.runnerId == null || o.runnerId!.isEmpty).toList();
  }

  bool get hasCompletedOnboarding {
    final profile = runnerProfile;
    if (profile == null) return false;
    if (profile['onboarding_submitted'] == true) return true;
    final upi = profile['upi_id']?.toString().trim();
    final hasBank = profile['bank_account_configured'] == true ||
        profile['has_payout_account'] == true;
    return hasBank || (upi != null && upi.isNotEmpty && upi != 'NOT_CONFIGURED');
  }

  Future<void> _persistProfileCache(Map<String, dynamic>? profile) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (profile == null) {
        await prefs.remove('gb_runner_profile');
      } else {
        await prefs.setString('gb_runner_profile', jsonEncode(profile));
      }
    } catch (_) {}
  }

  Future<void> _clearSessionPrefs() async {
    await sessionStore.clearTokens();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('gb_runner_user');
      await prefs.remove('gb_runner_profile');
    } catch (_) {}
  }

  Future<bool> _handleUnauthorizedRefresh() async {
    final (refreshed, terminal) = await _tryRefreshTokens();
    if (!refreshed && terminal) {
      await logout(notifyBackend: false);
    }
    return refreshed;
  }

  Future<(bool refreshed, bool terminalRejected)> _tryRefreshTokens() async {
    final existing = _refreshCompleter;
    if (existing != null) {
      final ok = await existing.future;
      return (ok, !ok && _lastRefreshTerminallyRejected);
    }

    final currentRefresh = refreshToken?.trim();
    if (currentRefresh == null || currentRefresh.isEmpty) {
      _lastRefreshTerminallyRejected = true;
      return (false, true);
    }

    final completer = Completer<bool>();
    _refreshCompleter = completer;
    var terminal = false;
    var ok = false;

    try {
      final res = await apiClient.refreshSessionToken(currentRefresh);
      if (res.isSuccess && res.data != null) {
        final data = res.data!;
        final newAccess = (data['access_token'] ?? '').toString().trim();
        final newRefresh = (data['refresh_token'] ?? currentRefresh).toString().trim();
        if (newAccess.isNotEmpty) {
          authToken = newAccess;
          refreshToken = newRefresh.isNotEmpty ? newRefresh : currentRefresh;
          apiClient.setAuthToken(newAccess);
          _lastRefreshTerminallyRejected = false;
          if (data['user'] is Map<String, dynamic>) {
            currentUser = GBUser.fromJson(data['user'] as Map<String, dynamic>);
            isAccountSuspended = !currentUser!.isActive;
          }
          await sessionStore.saveTokens(accessToken: newAccess, refreshToken: refreshToken);
          try {
            if (currentUser != null) {
              final prefs = await SharedPreferences.getInstance();
              await prefs.setString('gb_runner_user', jsonEncode(currentUser!.toJson()));
            }
          } catch (_) {}
          ok = true;
        }
      } else if (res.statusCode == 401 || res.statusCode == 404) {
        _lastRefreshTerminallyRejected = true;
        terminal = true;
      } else if (res.statusCode == 403) {
        isAccountSuspended = true;
        suspensionReason = res.errorMessage;
        isOnline = false;
        notifyListeners();
      }
    } catch (_) {
    } finally {
      _refreshCompleter = null;
      if (!completer.isCompleted) {
        completer.complete(ok);
      }
    }
    return (ok, terminal);
  }

  Future<void> _validateAndHydrateSession() {
    if (_validationInFlight != null) return _validationInFlight!;
    late final Future<void> future;
    future = _performValidateAndHydrateSession().whenComplete(() {
      if (identical(_validationInFlight, future)) {
        _validationInFlight = null;
      }
    });
    _validationInFlight = future;
    return future;
  }

  Future<void> _performValidateAndHydrateSession() async {
    if ((authToken == null || authToken!.isEmpty) && (refreshToken == null || refreshToken!.isEmpty)) {
      return;
    }

    _lastRefreshTerminallyRejected = false;

    if ((authToken == null || authToken!.isEmpty) && refreshToken != null && refreshToken!.isNotEmpty) {
      final (refreshed, terminal) = await _tryRefreshTokens();
      if (!refreshed) {
        if (terminal) {
          await logout(notifyBackend: false);
        }
        return;
      }
    }

    var meRes = await apiClient.getCurrentUser();
    if (meRes.statusCode == 401) {
      if (_lastRefreshTerminallyRejected) {
        await logout(notifyBackend: false);
        return;
      }
      final (refreshed, terminal) = await _tryRefreshTokens();
      if (refreshed) {
        meRes = await apiClient.getCurrentUser();
      } else {
        if (terminal) {
          await logout(notifyBackend: false);
        }
        return;
      }
    }

    if (meRes.statusCode == 401 || meRes.statusCode == 404) {
      await logout(notifyBackend: false);
      return;
    }
    if (meRes.statusCode == 403) {
      isAccountSuspended = true;
      suspensionReason = meRes.errorMessage;
      isOnline = false;
      notifyListeners();
      return;
    }
    if (meRes.isSuccess && meRes.data != null) {
      currentUser = meRes.data!;
      if (!currentUser!.isActive) {
        isAccountSuspended = true;
        isOnline = false;
      } else {
        isAccountSuspended = false;
      }
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('gb_runner_user', jsonEncode(currentUser!.toJson()));
      } catch (_) {}
    }
    await fetchProfile();
    if (authToken != null && currentUser != null && !isSuspended) {
      fetchJobs();
      fetchRunnerReturns();
      fetchFinances();
      fetchNotifications();
    }
  }

  Future<void> refreshAndValidateSession() async {
    await _validateAndHydrateSession();
  }

  Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      final savedLang = prefs.getString('gb_runner_locale');
      if (savedLang != null && savedLang.isNotEmpty) {
        currentLocale = savedLang;
        hasSavedLocale = true;
      }
      apiClient.setLanguage(currentLocale);

      final savedTheme = prefs.getString('gb_runner_theme');
      if (savedTheme == 'dark') {
        themeMode = ThemeMode.dark;
      } else if (savedTheme == 'system') {
        themeMode = ThemeMode.system;
      } else {
        themeMode = ThemeMode.light;
      }

      try {
        final vInfo = await _runnerAppInfoChannel
            .invokeMapMethod<String, dynamic>('getAppVersion')
            .timeout(const Duration(seconds: 2));
        if (vInfo != null) {
          final vn = vInfo['versionName']?.toString().trim();
          final vc = vInfo['versionCode']?.toString().trim();
          if (vn != null && vn.isNotEmpty) appVersion = vn;
          if (vc != null && vc.isNotEmpty) appBuildNumber = vc;
        }
      } catch (_) {}

      await _loadNotificationPreferences();

      final tokens = await sessionStore.readTokens();
      final token = tokens.accessToken;
      final storedRefresh = tokens.refreshToken;
      final userJson = prefs.getString('gb_runner_user');
      final profileJson = prefs.getString('gb_runner_profile');
      if ((token != null && token.isNotEmpty) || (storedRefresh != null && storedRefresh.isNotEmpty)) {
        authToken = token;
        refreshToken = storedRefresh;
        if (token != null && token.isNotEmpty) {
          apiClient.setAuthToken(token);
        }
        if (userJson != null && userJson.isNotEmpty) {
          try {
            currentUser = GBUser.fromJson(jsonDecode(userJson) as Map<String, dynamic>);
          } catch (_) {
            currentUser = null;
          }
        }
        if (profileJson != null && profileJson.isNotEmpty) {
          try {
            runnerProfile = jsonDecode(profileJson) as Map<String, dynamic>;
            isApproved = (runnerProfile!['is_approved'] as bool?) ?? false;
            isOnline = (runnerProfile!['is_online'] as bool?) ?? false;
          } catch (_) {
            runnerProfile = null;
          }
        }
      }

      if ((authToken != null && authToken!.isNotEmpty) || (refreshToken != null && refreshToken!.isNotEmpty)) {
        await _validateAndHydrateSession().timeout(
          const Duration(seconds: 5),
          onTimeout: () {},
        );
      }

      if (!skipHostProbe) {
        apiClient.probeAndSelectHost().then((_) {
          if ((authToken != null && authToken!.isNotEmpty) ||
              (refreshToken != null && refreshToken!.isNotEmpty)) {
            _validateAndHydrateSession();
          }
        }).catchError((_) {});
      }
    } catch (_) {
    } finally {
      isInitialized = true;
      notifyListeners();
    }
  }

  Future<void> setLocale(String lang) async {
    currentLocale = lang;
    hasSavedLocale = true;
    apiClient.setLanguage(lang);
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('gb_runner_locale', lang);
    } catch (_) {}
    if (authToken != null && currentUser != null) {
      try {
        final res = await apiClient.updateProfile(preferredLanguage: lang);
        if (res.isSuccess && res.data != null) {
          currentUser = res.data!;
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('gb_runner_user', jsonEncode(currentUser!.toJson()));
        }
      } catch (_) {}
    }
  }

  void setTheme(ThemeMode mode) async {
    themeMode = mode;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      final val = mode == ThemeMode.dark
          ? 'dark'
          : (mode == ThemeMode.system ? 'system' : 'light');
      await prefs.setString('gb_runner_theme', val);
    } catch (_) {}
  }

  Future<void> setAuth(GBUser user, String token, {String? refreshToken}) async {
    currentUser = user;
    authToken = token;
    this.refreshToken = refreshToken;
    _lastRefreshTerminallyRejected = false;
    runnerProfile = null;
    isApproved = false;
    isOnline = false;
    isAccountSuspended = !user.isActive;
    suspensionReason = null;
    apiClient.setAuthToken(token);
    notifyListeners();

    await sessionStore.saveTokens(accessToken: token, refreshToken: refreshToken);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('gb_runner_user', jsonEncode(user.toJson()));
      await prefs.remove('gb_runner_profile');
    } catch (_) {}

    await fetchProfile();
    if (authToken != null && !isSuspended) {
      fetchJobs();
      fetchNotifications();
      fetchFinances();
    }
  }

  Future<void> logout({bool notifyBackend = true}) async {
    final oldRefresh = refreshToken;
    if (notifyBackend && authToken != null) {
      apiClient
          .logoutSession(refreshToken: oldRefresh)
          .catchError((_) => ApiResponse<bool>(isSuccess: false, statusCode: 500));
    }
    currentUser = null;
    authToken = null;
    refreshToken = null;
    apiClient.clearAuthToken();
    runnerProfile = null;
    isApproved = false;
    isOnline = false;
    isAccountSuspended = false;
    suspensionReason = null;
    activeJobs = [];
    runnerReturns = [];
    finances = null;
    notifications = [];
    _shownSystemNotifIds.clear();
    _notifBaselineSeeded = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_runnerShownNotifKey);
      await prefs.remove(_runnerSeededNotifKey);
    } catch (_) {}
    notifyListeners();

    await _clearSessionPrefs();
  }

  Future<Map<String, dynamic>> deleteAccount() async {
    if (authToken == null) {
      await logout(notifyBackend: false);
      return {'success': true};
    }
    final res = await apiClient.deleteAccount();
    if (res.isSuccess) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('gb_runner_token');
        await prefs.remove('gb_runner_user');
      } catch (_) {}
      await logout(notifyBackend: false);
      return {'success': true};
    } else {
      return {
        'success': false,
        'message': res.errorMessage ??
            (isHindi ? 'डिलीवरी पार्टनर खाता हटाने में त्रुटि हुई' : 'Failed to delete delivery partner account'),
      };
    }
  }

  Future<void> fetchProfile() async {
    final res = await apiClient.getRunnerMe();
    if (res.isSuccess && res.data != null) {
      runnerProfile = res.data!;
      isApproved = (res.data!['is_approved'] as bool?) ?? false;
      isOnline = (res.data!['is_online'] as bool?) ?? false;
      if (res.data!['is_suspended'] == true) {
        isAccountSuspended = true;
        isOnline = false;
      }
      todayEarnings = (res.data!['today_earnings'] as num?)?.toDouble() ?? 0.0;
      completedTrips = (res.data!['completed_trips'] as int?) ?? 0;
      final rawTs = res.data!['last_location_updated_at']?.toString();
      if (rawTs != null && rawTs.isNotEmpty) {
        lastLocationUpdatedAt = DateTime.tryParse(rawTs)?.toLocal();
      }
      await _loadNotificationPreferences();
      await _persistProfileCache(runnerProfile);
      notifyListeners();
    } else if (res.statusCode == 401) {
      final (refreshed, terminal) = await _tryRefreshTokens();
      if (refreshed) {
        final retryRes = await apiClient.getRunnerMe();
        if (retryRes.isSuccess && retryRes.data != null) {
          runnerProfile = retryRes.data!;
          isApproved = (retryRes.data!['is_approved'] as bool?) ?? false;
          isOnline = (retryRes.data!['is_online'] as bool?) ?? false;
          if (retryRes.data!['is_suspended'] == true) {
            isAccountSuspended = true;
            isOnline = false;
          }
          todayEarnings = (retryRes.data!['today_earnings'] as num?)?.toDouble() ?? 0.0;
          completedTrips = (retryRes.data!['completed_trips'] as int?) ?? 0;
          await _persistProfileCache(runnerProfile);
          notifyListeners();
          return;
        }
        if (retryRes.statusCode == 404) {
          runnerProfile = null;
          isApproved = false;
          isOnline = false;
          await _persistProfileCache(null);
          notifyListeners();
          return;
        }
      } else if (terminal) {
        await logout(notifyBackend: false);
      }
    } else if (res.statusCode == 403) {
      isAccountSuspended = true;
      suspensionReason = res.errorMessage;
      isOnline = false;
      notifyListeners();
    } else if (res.statusCode == 404) {
      runnerProfile = null;
      isApproved = false;
      isOnline = false;
      await _persistProfileCache(null);
      notifyListeners();
    } else {
      notifyListeners();
    }
  }

  Future<String?> toggleDutyOnline() async {
    if (!isApproved) {
      return isHindi
          ? 'आपका प्रोफ़ाइल अभी एडमिन जाँच में है। मंज़ूरी मिलने के बाद ही आप ऑनलाइन ड्यूटी शुरू कर पाएंगे।'
          : 'Your profile is pending admin approval. You cannot go on duty until approved.';
    }

    final newStatus = !isOnline;
    final res = await apiClient.updateRunnerStatus(newStatus);
    if (res.isSuccess) {
      isOnline = newStatus;
      if (runnerProfile != null) {
        runnerProfile!['is_online'] = isOnline;
      }
      notifyListeners();
      return null;
    }
    return res.errorMessage ?? (isHindi ? 'स्थिति बदलने में विफल' : 'Failed to update duty status');
  }

  Future<void> fetchJobs() async {
    isLoadingJobs = true;
    notifyListeners();

    final res = await apiClient.getRunnerJobs();
    isLoadingJobs = false;
    if (res.isSuccess && res.data != null) {
      final nextJobs = res.data!;
      final nextAvailIds = nextJobs
          .where((o) => o.runnerId == null || o.runnerId!.isEmpty)
          .map((o) => o.id)
          .toSet();
      if (_knownAvailableJobIds.isNotEmpty && isOnline) {
        final added = nextAvailIds.difference(_knownAvailableJobIds);
        if (added.isNotEmpty && notifNewDelivery) {
          newlyArrivedMissionsCount = added.length;
          playIncomingAlertCue();
        }
      }
      _knownAvailableJobIds
        ..clear()
        ..addAll(nextAvailIds);
      activeJobs = nextJobs;
    }
    notifyListeners();
  }

  Future<void> fetchRunnerReturns() async {
    isLoadingReturns = true;
    notifyListeners();

    final res = await apiClient.getRunnerReturns();
    isLoadingReturns = false;
    if (res.isSuccess && res.data != null) {
      runnerReturns = res.data!;
    }
    notifyListeners();
  }

  Future<Map<String, dynamic>> performReturnAction({
    required String returnId,
    required String action,
    String? otp,
    String? notes,
  }) async {
    final res = await apiClient.runnerReturnAction(
      returnId: returnId,
      action: action,
      otp: otp,
      notes: notes,
    );
    if (res.isSuccess) {
      await fetchRunnerReturns();
      fetchFinances();
      return {'success': true, 'data': res.data};
    }
    return {'success': false, 'error': res.errorMessage ?? 'Return action failed'};
  }

  Future<void> fetchFinances() async {
    final res = await apiClient.getRunnerFinances();
    if (res.isSuccess && res.data != null) {
      finances = res.data!;
      todayEarnings = (res.data!['today_earnings'] as num?)?.toDouble() ??
          (res.data!['total_delivery_earnings'] as num?)?.toDouble() ??
          todayEarnings;
      completedTrips = (res.data!['total_deliveries_count'] as int?) ?? completedTrips;
      cashCollectedToRemit = (res.data!['cash_collected_to_remit'] as num?)?.toDouble() ?? 0.0;
      notifyListeners();
    }
  }

  Future<Map<String, dynamic>> handleJobAction(
    String orderId,
    String action, {
    String? deliveryOtp,
    bool? cashCollected,
    String? collectionMode,
  }) async {
    final normalizedMode = collectionMode?.trim().toUpperCase();
    final isAdminQr = normalizedMode == 'ADMIN_QR';
    final effectiveCashCollected = isAdminQr
        ? (cashCollected ?? false)
        : (cashCollected ?? (action.toUpperCase() == 'DELIVER'));
    final res = await apiClient.runnerJobAction(
      orderId,
      action,
      deliveryOtp: deliveryOtp,
      cashCollected: effectiveCashCollected,
      collectionMode: (normalizedMode != null && normalizedMode.isNotEmpty) ? normalizedMode : null,
    );
    if (res.isSuccess) {
      await fetchJobs();
      fetchFinances();
      return {'success': true, 'message': res.data?['message']};
    }
    return {'success': false, 'error': res.errorMessage ?? 'Action failed'};
  }

  Future<bool> onboardRunner(Map<String, dynamic> runnerData) async {
    lastOnboardingError = null;
    var res = await apiClient.onboardRunner(runnerData);
    if (res.statusCode == 401) {
      final (refreshed, terminal) = await _tryRefreshTokens();
      if (refreshed) {
        res = await apiClient.onboardRunner(runnerData);
      } else if (terminal) {
        await logout(notifyBackend: false);
        lastOnboardingError = isHindi
            ? 'आपका सत्र समाप्त हो गया है। कृपया पुनः साइन इन करें।'
            : 'Session expired. Please sign in again to continue onboarding.';
        return false;
      }
    }
    if (res.isSuccess && res.data != null) {
      runnerProfile = res.data!;
      isApproved = (res.data!['is_approved'] as bool?) ?? false;
      isOnline = (res.data!['is_online'] as bool?) ?? false;
      await _persistProfileCache(runnerProfile);
      notifyListeners();
      return true;
    }
    lastOnboardingError = res.errorMessage;
    return false;
  }

  Future<Map<String, dynamic>> verifyAadhaarQr({
    String? qrData,
    Uint8List? fileBytes,
    String? fileName,
    String? pdfPassword,
    String? shareCode,
    bool consentAccepted = true,
  }) async {
    if ((authToken ?? '').trim().isEmpty) {
      await logout(notifyBackend: false);
      return {
        'success': false,
        'error': 'SESSION_EXPIRED',
        'sessionExpired': true,
        'statusCode': 401,
      };
    }
    apiClient.setAuthToken(authToken!.trim());
    final encodedFile = fileBytes != null ? base64Encode(fileBytes) : null;
    var res = await apiClient.verifyAadhaarQr(
      qrData: qrData,
      fileBase64: encodedFile,
      fileName: fileName,
      pdfPassword: pdfPassword,
      shareCode: shareCode,
      role: 'runner',
      consentAccepted: consentAccepted,
      retryOnUnauthorized: false,
    );
    if (res.statusCode == 401) {
      final (refreshed, terminal) = await _tryRefreshTokens();
      if (refreshed) {
        res = await apiClient.verifyAadhaarQr(
          qrData: qrData,
          fileBase64: encodedFile,
          fileName: fileName,
          pdfPassword: pdfPassword,
          shareCode: shareCode,
          role: 'runner',
          consentAccepted: consentAccepted,
          retryOnUnauthorized: false,
        );
        if (res.statusCode == 401) {
          await logout(notifyBackend: false);
          return {
            'success': false,
            'error': 'SESSION_EXPIRED',
            'sessionExpired': true,
            'statusCode': 401,
          };
        }
      } else if (terminal) {
        await logout(notifyBackend: false);
        return {
          'success': false,
          'error': 'SESSION_EXPIRED',
          'sessionExpired': true,
          'statusCode': 401,
        };
      } else {
        return {
          'success': false,
          'error': 'NETWORK_ERROR',
          'sessionExpired': false,
          'statusCode': 503,
        };
      }
    }
    if (res.isSuccess && res.data != null) {
      final data = res.data!;
      final extracted = data['extracted_details'] as Map<String, dynamic>? ?? {};
      final verifiedName = (data['verified_identity_name'] ?? data['name'] ?? extracted['name'] ?? '')
          .toString()
          .trim();
      final dobStr = (data['dob'] ?? extracted['dob'] ?? '').toString().trim();
      if (currentUser != null) {
        currentUser = currentUser!.copyWith(
          name: verifiedName.isNotEmpty ? verifiedName : currentUser!.name,
          kycStatus: 'aadhaar_qr_verified',
          aadhaarVerified: true,
          manualKycSubmitted: false,
          aadhaarDob: dobStr.isNotEmpty ? dobStr : currentUser!.aadhaarDob,
          verifiedIdentityName: verifiedName.isNotEmpty ? verifiedName : currentUser!.verifiedIdentityName,
        );
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('gb_runner_user', jsonEncode(currentUser!.toJson()));
        } catch (_) {}
      }
      if (runnerProfile != null && verifiedName.isNotEmpty) {
        runnerProfile = {
          ...runnerProfile!,
          'aadhaar_verified': true,
          'manual_kyc_submitted': false,
          'verified_identity_name': verifiedName,
          'kyc_status': 'aadhaar_qr_verified',
        };
      }
      notifyListeners();
      return {'success': true, 'data': data};
    }
    return {
      'success': false,
      'error': res.errorMessage ??
          (isHindi ? 'आधार क्यूआर सत्यापन विफल रहा' : 'Aadhaar Secure QR verification failed'),
      'statusCode': res.statusCode,
    };
  }

  Future<Map<String, dynamic>> submitManualAadhaarKyc({
    required String fullName,
    String? dob,
    String? last4Digits,
    required Uint8List frontBytes,
    String? frontFileName,
    required Uint8List backBytes,
    String? backFileName,
    Uint8List? selfieBytes,
    String? selfieFileName,
    bool consentAccepted = true,
  }) async {
    if ((authToken ?? '').trim().isEmpty) {
      await logout(notifyBackend: false);
      return {
        'success': false,
        'error': 'SESSION_EXPIRED',
        'sessionExpired': true,
        'statusCode': 401,
      };
    }
    apiClient.setAuthToken(authToken!.trim());
    final frontB64 = base64Encode(frontBytes);
    final backB64 = base64Encode(backBytes);
    final selfieB64 = selfieBytes != null ? base64Encode(selfieBytes) : null;
    var res = await apiClient.submitManualAadhaarKyc(
      fullName: fullName,
      dob: dob,
      last4Digits: last4Digits,
      aadhaarFrontBase64: frontB64,
      aadhaarFrontFileName: frontFileName,
      aadhaarBackBase64: backB64,
      aadhaarBackFileName: backFileName,
      selfieBase64: selfieB64,
      selfieFileName: selfieFileName,
      role: 'runner',
      consentAccepted: consentAccepted,
      retryOnUnauthorized: false,
    );
    if (res.statusCode == 401) {
      final (refreshed, terminal) = await _tryRefreshTokens();
      if (refreshed) {
        res = await apiClient.submitManualAadhaarKyc(
          fullName: fullName,
          dob: dob,
          last4Digits: last4Digits,
          aadhaarFrontBase64: frontB64,
          aadhaarFrontFileName: frontFileName,
          aadhaarBackBase64: backB64,
          aadhaarBackFileName: backFileName,
          selfieBase64: selfieB64,
          selfieFileName: selfieFileName,
          role: 'runner',
          consentAccepted: consentAccepted,
          retryOnUnauthorized: false,
        );
        if (res.statusCode == 401) {
          await logout(notifyBackend: false);
          return {
            'success': false,
            'error': 'SESSION_EXPIRED',
            'sessionExpired': true,
            'statusCode': 401,
          };
        }
      } else if (terminal) {
        await logout(notifyBackend: false);
        return {
          'success': false,
          'error': 'SESSION_EXPIRED',
          'sessionExpired': true,
          'statusCode': 401,
        };
      } else {
        return {
          'success': false,
          'error': 'NETWORK_ERROR',
          'sessionExpired': false,
          'statusCode': 503,
        };
      }
    }
    if (res.isSuccess && res.data != null) {
      final data = res.data!;
      final submittedName = (data['name'] ?? fullName).toString().trim();
      final dobStr = (data['dob'] ?? dob ?? '').toString().trim();
      if (currentUser != null) {
        currentUser = currentUser!.copyWith(
          name: submittedName.isNotEmpty ? submittedName : currentUser!.name,
          kycStatus: 'manual_review_pending',
          aadhaarVerified: false,
          manualKycSubmitted: true,
          aadhaarDob: dobStr.isNotEmpty ? dobStr : currentUser!.aadhaarDob,
        );
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('gb_runner_user', jsonEncode(currentUser!.toJson()));
        } catch (_) {}
      }
      if (runnerProfile != null) {
        runnerProfile = {
          ...runnerProfile!,
          'aadhaar_verified': false,
          'manual_kyc_submitted': true,
          'kyc_status': 'manual_review_pending',
        };
      }
      notifyListeners();
      return {'success': true, 'data': data};
    }
    return {
      'success': false,
      'error': res.errorMessage ??
          (isHindi ? 'मैनुअल आधार दस्तावेज़ जमा करने में समस्या हुई' : 'Manual Aadhaar document submission failed'),
      'statusCode': res.statusCode,
    };
  }

  Future<Map<String, dynamic>> updateServiceArea({
    required double latitude,
    required double longitude,
    String? village,
    String? panchayat,
    String? block,
    String? district,
    String? stateName,
    String? pinCode,
  }) async {
    final res = await apiClient.updateRunnerServiceArea(
      latitude: latitude,
      longitude: longitude,
      village: village,
      panchayat: panchayat,
      block: block,
      district: district,
      state: stateName,
      pinCode: pinCode,
    );
    if (res.isSuccess && res.data != null) {
      runnerProfile = res.data!;
      isApproved = (res.data!['is_approved'] as bool?) ?? isApproved;
      isOnline = (res.data!['is_online'] as bool?) ?? isOnline;
      await _persistProfileCache(runnerProfile);
      notifyListeners();
      return {'success': true, 'profile': runnerProfile};
    }
    return {
      'success': false,
      'error': res.errorMessage ??
          (isHindi ? 'डिलीवरी क्षेत्र अपडेट करने में विफल' : 'Failed to update delivery service area'),
    };
  }

  Future<Map<String, dynamic>> setupPayout({
    required String payoutMethod,
    required String accountHolderName,
    String? accountNumber,
    String? confirmAccountNumber,
    String? ifscCode,
    String? upiId,
  }) async {
    final res = await apiClient.setupPartnerPayout(
      role: 'runner',
      payoutMethod: payoutMethod,
      accountHolderName: accountHolderName,
      accountNumber: accountNumber,
      confirmAccountNumber: confirmAccountNumber,
      ifscCode: ifscCode,
      upiId: upiId,
    );
    if (res.isSuccess && res.data != null) {
      await fetchProfile();
      return {'success': true, 'data': res.data};
    }
    return {
      'success': false,
      'error': res.errorMessage ??
          (isHindi ? 'पेआउट विवरण सहेजने में विफल' : 'Failed to save payout details'),
    };
  }

  Future<bool> updateRunnerProfile(Map<String, dynamic> runnerData) async {
    return await onboardRunner(runnerData);
  }

  Future<Map<String, dynamic>> updatePersonalAccountDetails({
    required String fullName,
    String? email,
  }) async {
    final userRes = await apiClient.updateProfile(
      name: fullName.trim(),
      email: (email != null && email.trim().isNotEmpty) ? email.trim() : null,
    );
    if (!userRes.isSuccess) {
      return {
        'success': false,
        'error': userRes.errorMessage ??
            (isHindi ? 'प्रोफ़ाइल अपडेट करने में विफल' : 'Failed to update profile'),
      };
    }
    if (userRes.data != null) {
      currentUser = userRes.data!;
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('gb_runner_user', jsonEncode(currentUser!.toJson()));
      } catch (_) {}
    }
    await onboardRunner({'full_name': fullName.trim()});
    await fetchProfile();
    return {'success': true};
  }

  Future<void> requestNotificationPermissionIfNeeded() async {
    if (_notifPermissionRequested) return;
    _notifPermissionRequested = true;
    try {
      await _runnerNotifChannel.invokeMethod('requestPermission');
    } catch (_) {}
  }

  Future<void> _dispatchNewSystemNotifications(List<GBNotification> fetched) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!_notifBaselineSeeded) {
        final persistedSeeded = prefs.getBool(_runnerSeededNotifKey) ?? false;
        final savedIds = prefs.getStringList(_runnerShownNotifKey) ?? const <String>[];
        _shownSystemNotifIds.addAll(savedIds);
        if (!persistedSeeded) {
          for (final n in fetched) {
            _shownSystemNotifIds.add(n.id);
          }
          _notifBaselineSeeded = true;
          await prefs.setBool(_runnerSeededNotifKey, true);
          await prefs.setStringList(
            _runnerShownNotifKey,
            _shownSystemNotifIds.toList().reversed.take(200).toList(),
          );
          return;
        }
        _notifBaselineSeeded = true;
      }

      var changed = false;
      for (final n in fetched) {
        if (!n.isRead && !_shownSystemNotifIds.contains(n.id)) {
          _shownSystemNotifIds.add(n.id);
          changed = true;
          try {
            await _runnerNotifChannel.invokeMethod('showNotification', {
              'id': n.id,
              'title': isHindi ? ((n.titleHi ?? '').isNotEmpty ? n.titleHi! : n.title) : n.title,
              'body': isHindi ? ((n.bodyHi ?? '').isNotEmpty ? n.bodyHi! : n.body) : n.body,
              'channelId': 'gb_runner_missions',
              'channelName': isHindi ? 'डिलीवरी मिशन अलर्ट' : 'Delivery Missions',
              'sound': notifSound,
              'vibrate': notifVibration,
            });
          } catch (_) {}
        }
      }
      if (changed) {
        await prefs.setStringList(
          _runnerShownNotifKey,
          _shownSystemNotifIds.toList().reversed.take(200).toList(),
        );
      }
    } catch (_) {}
  }

  Future<void> fetchNotifications() async {
    if (authToken == null) return;
    try {
      final res = await apiClient.getNotifications();
      if (res.isSuccess && res.data != null) {
        notifications = res.data!;
        await _dispatchNewSystemNotifications(notifications);
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> markAllNotificationsRead() async {
    notifications = notifications.map((n) => n.copyWith(isRead: true)).toList();
    notifyListeners();
    try {
      await apiClient.markAllNotificationsRead();
    } catch (_) {}
  }

  Future<void> markNotificationRead(String notificationId) async {
    notifications = notifications
        .map((n) => n.id == notificationId ? n.copyWith(isRead: true) : n)
        .toList();
    notifyListeners();
    try {
      await apiClient.markNotificationRead(notificationId);
    } catch (_) {}
  }

  Future<Map<String, dynamic>> verifyPennyDrop({
    required String accountHolderName,
    String? accountNumber,
    String? ifscCode,
  }) async {
    final res = await apiClient.verifyPennyDrop(
      accountHolderName: accountHolderName,
      accountNumber: accountNumber,
      ifscCode: ifscCode,
    );
    if (res.isSuccess && res.data != null) {
      return {'success': true, 'data': res.data};
    }
    return {'success': false, 'error': res.errorMessage ?? 'Verification failed'};
  }

  Future<Map<String, dynamic>> updateBankDetails({
    required String accountHolderName,
    required String accountNumber,
    required String ifscCode,
    required String otp,
  }) async {
    final res = await apiClient.updateRunnerBank(
      accountHolderName: accountHolderName,
      accountNumber: accountNumber,
      ifscCode: ifscCode,
      otp: otp,
    );
    if (res.isSuccess) {
      await fetchProfile();
      return {'success': true, 'message': res.data?['message'], 'cooldown_hours': res.data?['cooldown_hours']};
    }
    return {'success': false, 'error': res.errorMessage ?? 'Bank update failed'};
  }

  Future<Map<String, dynamic>> updateVehicle({
    required String vehicleType,
    String? vehicleNumber,
  }) async {
    final res = await apiClient.updateRunnerVehicle(
      vehicleType: vehicleType,
      vehicleNumber: vehicleNumber,
    );
    if (res.isSuccess) {
      await fetchProfile();
      return {'success': true, 'message': res.data?['message']};
    }
    return {'success': false, 'error': res.errorMessage ?? 'Vehicle update failed'};
  }

  Future<void> _maybeReverseGeocodeLocation(double lat, double lng) async {
    if (_isGeocodingLocation) return;
    if (hasValidCoordinates(_lastGeocodedLat, _lastGeocodedLng)) {
      final movedKm = calculateHaversineKm(_lastGeocodedLat!, _lastGeocodedLng!, lat, lng);
      if (movedKm < 0.15 && (_reverseGeocodedLocationLabel ?? '').isNotEmpty) return;
    }
    _isGeocodingLocation = true;
    try {
      final geo = await apiClient.reverseGeocodeCoordinates(lat, lng);
      if (geo.isSuccess && geo.data != null) {
        final d = geo.data!;
        final parts = <String>[];
        for (final key in ['road', 'street', 'locality', 'village', 'block', 'district']) {
          final v = (d[key] ?? '').toString().trim();
          if (v.isNotEmpty && !parts.any((p) => p.toLowerCase() == v.toLowerCase())) {
            parts.add(v);
          }
          if (parts.length >= 2) break;
        }
        final fallback = (d['display_name'] ?? '').toString().split(',').take(2).map((s) => s.trim()).where((s) => s.isNotEmpty).join(', ');
        final resolved = parts.isNotEmpty ? parts.join(', ') : fallback;
        if (resolved.isNotEmpty) {
          _reverseGeocodedLocationLabel = resolved;
          _lastGeocodedLat = lat;
          _lastGeocodedLng = lng;
          notifyListeners();
        }
      }
    } catch (_) {
    } finally {
      _isGeocodingLocation = false;
    }
  }

  Future<void> sendLocationUpdate(
    double lat,
    double lng, {
    double? heading,
    double? speed,
    DateTime? updatedAt,
  }) async {
    if (!hasValidCoordinates(lat, lng)) return;
    final updated = Map<String, dynamic>.from(runnerProfile ?? <String, dynamic>{});
    updated['current_latitude'] = lat;
    updated['current_longitude'] = lng;
    updated['latitude'] = lat;
    updated['longitude'] = lng;
    if (heading != null && heading.isFinite) updated['heading'] = heading;
    if (speed != null && speed.isFinite) updated['speed'] = speed;
    lastLocationUpdatedAt = updatedAt ?? DateTime.now();
    runnerProfile = updated;
    notifyListeners();
    await apiClient.updateRunnerLocation(
      latitude: lat,
      longitude: lng,
      heading: heading,
      speed: speed,
      updatedAt: updatedAt ?? DateTime.now(),
    );
    unawaited(_maybeReverseGeocodeLocation(lat, lng));
  }
}


class RunnerStateProvider extends InheritedNotifier<RunnerAppState> {
  const RunnerStateProvider({
    super.key,
    required RunnerAppState notifier,
    required super.child,
  }) : super(notifier: notifier);

  static RunnerAppState of(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<RunnerStateProvider>()!
        .notifier!;
  }
}
