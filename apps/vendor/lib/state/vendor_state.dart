import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:design_system/design_system.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_models/shared_models.dart';
import 'package:api_client/api_client.dart';
import 'vendor_session_store.dart';

class VendorAppState extends ChangeNotifier {
  final GBApiClient apiClient;
  final VendorSessionStore sessionStore;
  final bool skipHostProbe;

  VendorAppState({
    GBApiClient? apiClient,
    VendorSessionStore? sessionStore,
    this.skipHostProbe = false,
  })  : apiClient = apiClient ?? GBApiClient(),
        sessionStore = sessionStore ?? VendorSessionStore() {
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
  static const MethodChannel _appInfoChannel = MethodChannel('com.gaonbazaar.vendor/app_info');
  String appVersion = '1.0.6';
  int appBuildNumber = 9006;
  final List<String> _recentAddedProductIds = <String>[];

  List<GBProduct> get recentAddedProducts {
    final byId = {for (final p in myProducts) p.id: p};
    final out = <GBProduct>[];
    for (final id in _recentAddedProductIds) {
      final p = byId[id];
      if (p != null && !out.any((e) => e.id == p.id)) out.add(p);
      if (out.length >= 5) break;
    }
    if (out.length < 5) {
      for (final p in myProducts.reversed) {
        if (!out.any((e) => e.id == p.id)) out.add(p);
        if (out.length >= 5) break;
      }
    }
    return out;
  }

  final Map<String, bool> _notificationPrefs = <String, bool>{
    'newOrders': true,
    'cancellations': true,
    'returns': true,
    'handover': true,
    'settlements': true,
    'sound': true,
    'vibration': true,
  };

  bool getNotificationPref(String key) => _notificationPrefs[key] ?? true;

  String get _notifScopeId {
    final uid = currentUser?.id.trim();
    if (uid != null && uid.isNotEmpty) return uid;
    final phone = currentUser?.phone.trim();
    if (phone != null && phone.isNotEmpty) return phone;
    return 'default';
  }

  Future<void> _loadNotificationPrefs(SharedPreferences prefs) async {
    final scope = _notifScopeId;
    for (final key in _notificationPrefs.keys.toList()) {
      final saved = prefs.getBool('gb_vendor_notif_${scope}_$key');
      if (saved != null) {
        _notificationPrefs[key] = saved;
      }
    }
  }

  Future<void> setNotificationPref(String key, bool value) async {
    _notificationPrefs[key] = value;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('gb_vendor_notif_${_notifScopeId}_$key', value);
    } catch (_) {}
  }

  Future<void> loadAppVersionInfo() async {
    try {
      final res = await _appInfoChannel.invokeMapMethod<String, dynamic>('getAppVersion');
      if (res != null) {
        final vName = (res['versionName'] ?? '').toString().trim();
        final vCode = int.tryParse((res['versionCode'] ?? '').toString());
        if (vName.isNotEmpty) appVersion = vName;
        if (vCode != null && vCode > 0) appBuildNumber = vCode;
        notifyListeners();
      }
    } catch (_) {
      // Fallback to pubspec defaults in widget tests / non-Android hosts
    }
  }

  bool isStoreOnline = false;
  bool isStoreApproved = false;
  bool isAccountSuspended = false;
  String? suspensionReason;
  String? lastOnboardingError;
  bool hasSavedLocale = false;
  bool isInitialized = false;
  bool isLoadingOrders = false;
  bool isLoadingProducts = false;
  bool isLoadingReturns = false;

  GBStore? myStore;

  List<GBProduct> myProducts = [];
  List<GBCategory> categories = [];
  List<GBOrder> storeOrders = [];
  List<GBReturnRequest> vendorReturns = [];
  Map<String, dynamic>? finances;
  static const MethodChannel _vendorNotifChannel =
      MethodChannel('com.gaonbazaar.vendor/notifications');
  static const String _vendorShownNotifKey = 'gb_vendor_shown_notif_ids';
  static const String _vendorSeededNotifKey = 'gb_vendor_notif_seeded';
  List<GBNotification> notifications = [];
  int get unreadNotificationCount => notifications.where((n) => !n.isRead).length;
  final Set<String> _shownSystemNotifIds = <String>{};
  bool _notifBaselineSeeded = false;
  bool _notifPermissionRequested = false;

  bool get isHindi => currentLocale == 'hi';

  bool get isSuspended =>
      isAccountSuspended ||
      (myStore?.isSuspended ?? false) ||
      (currentUser != null && !currentUser!.isActive);

  bool get isRejected => myStore != null && myStore!.isRejected;

  String? get rejectionReason => myStore?.rejectionReason;

  bool get isAadhaarVerified =>
      (currentUser?.aadhaarVerified ?? false) || (myStore?.aadhaarVerified ?? false);

  bool get isManualKycSubmitted =>
      !isAadhaarVerified &&
      ((currentUser?.manualKycSubmitted ?? false) ||
          (myStore?.manualKycSubmitted ?? false) ||
          currentUser?.kycStatus == 'manual_review_pending' ||
          myStore?.kycStatus == 'manual_review_pending');

  String? get verifiedIdentityName => currentUser?.verifiedIdentityName;

  String? get submittedIdentityName {
    final v = verifiedIdentityName?.trim();
    if (v != null && v.isNotEmpty) return v;
    final n = currentUser?.name?.trim();
    if (n != null && n.isNotEmpty) return n;
    final o = myStore?.ownerName.trim();
    if (o != null && o.isNotEmpty) return o;
    return null;
  }

  bool get hasSubmittedOnboarding =>
      myStore != null &&
      (myStore!.onboardingSubmitted ||
          (myStore!.shopName.trim().isNotEmpty &&
              myStore!.village.trim().isNotEmpty &&
              myStore!.latitude != 0.0));

  String get linkedUpiId {
    final upi = myStore?.upiId;
    if (upi == null ||
        upi.trim().isEmpty ||
        upi.trim() == 'vendor@upi' ||
        upi.trim() == 'NOT_CONFIGURED' ||
        upi.startsWith('A/C:')) {
      return '';
    }
    return upi.trim();
  }

  String get payoutSummaryText {
    final summary = myStore?.payoutAccountSummary;
    if (summary != null && summary.trim().isNotEmpty) return summary.trim();
    if (linkedUpiId.isNotEmpty) return linkedUpiId;
    return isHindi ? 'कोई पेआउट विवरण दर्ज नहीं' : 'No payout method configured';
  }

  String get payoutVerificationStatus => myStore?.payoutVerificationStatus ?? 'NOT_CONFIGURED';

  bool get hasPayoutConfigured => myStore?.hasPayoutConfigured ?? linkedUpiId.isNotEmpty;

  int get profileCompletionPercentage {
    if (myStore == null) return isAadhaarVerified ? 35 : 20;
    int score = 30;
    if (myStore!.village.isNotEmpty && myStore!.latitude != 0.0) score += 20;
    if (isAadhaarVerified) score += 20;
    if (hasPayoutConfigured) score += 15;
    if (myStore!.isApproved) score += 15;
    return score.clamp(0, 100);
  }

  Future<void> _persistStoreCache(GBStore? store) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (store == null) {
        await prefs.remove('gb_vendor_store');
      } else {
        await prefs.setString('gb_vendor_store', jsonEncode(store.toJson()));
      }
    } catch (_) {}
  }

  Future<void> _clearSessionPrefs() async {
    await sessionStore.clearTokens();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('gb_vendor_user');
      await prefs.remove('gb_vendor_store');
    } catch (_) {}
  }

  Future<bool> _handleUnauthorizedRefresh() async {
    final (refreshed, terminal) = await _tryRefreshTokens();
    if (!refreshed && terminal) {
      await logout(notifyBackend: false);
    }
    return refreshed;
  }

  /// Attempts one deduplicated refresh using the stored refresh token.
  /// Returns `true` if a fresh session was obtained; returns `false` on terminal rejection
  /// or when transient errors should preserve the existing session.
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
              await prefs.setString('gb_vendor_user', jsonEncode(currentUser!.toJson()));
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
        isStoreOnline = false;
        notifyListeners();
      }
    } catch (_) {
      // Transient network errors preserve existing tokens cleanly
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
      isStoreOnline = false;
      notifyListeners();
      return;
    }
    if (meRes.isSuccess && meRes.data != null) {
      currentUser = meRes.data!;
      if (!currentUser!.isActive) {
        isAccountSuspended = true;
        isStoreOnline = false;
      } else {
        isAccountSuspended = false;
      }
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('gb_vendor_user', jsonEncode(currentUser!.toJson()));
      } catch (_) {}
    }
    await fetchStoreProfile();
    if (authToken != null && currentUser != null && !isSuspended) {
      fetchOrders();
      fetchVendorReturns();
      fetchFinances();
      fetchNotifications();
    }
  }

  Future<void> refreshAndValidateSession() async {
    await _validateAndHydrateSession();
  }

  Future<void> init() async {
    try {
      GBProductImage.mediaBaseHost = apiClient.baseUrl.replaceAll('/api/v1', '');
      final prefs = await SharedPreferences.getInstance();

      final savedLang = prefs.getString('gb_vendor_locale');
      if (savedLang != null && savedLang.isNotEmpty) {
        currentLocale = savedLang;
        hasSavedLocale = true;
      }
      apiClient.setLanguage(currentLocale);

      final savedTheme = prefs.getString('gb_vendor_theme');
      if (savedTheme == 'dark') {
        themeMode = ThemeMode.dark;
      } else if (savedTheme == 'system') {
        themeMode = ThemeMode.system;
      } else {
        themeMode = ThemeMode.light;
      }
      await _loadNotificationPrefs(prefs);
      unawaited(loadAppVersionInfo());

      final tokens = await sessionStore.readTokens();
      final token = tokens.accessToken;
      final storedRefresh = tokens.refreshToken;
      final userJson = prefs.getString('gb_vendor_user');
      final storeJson = prefs.getString('gb_vendor_store');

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
        if (storeJson != null && storeJson.isNotEmpty) {
          try {
            myStore = GBStore.fromJson(jsonDecode(storeJson) as Map<String, dynamic>);
            isStoreOnline = myStore!.isOnline;
            isStoreApproved = myStore!.isApproved;
          } catch (_) {
            myStore = null;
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
          GBProductImage.mediaBaseHost = apiClient.baseUrl.replaceAll('/api/v1', '');
          fetchCategories();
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
      await prefs.setString('gb_vendor_locale', lang);
    } catch (_) {}
    if (authToken != null && currentUser != null) {
      try {
        final res = await apiClient.updateProfile(preferredLanguage: lang);
        if (res.isSuccess && res.data != null) {
          currentUser = res.data!;
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('gb_vendor_user', jsonEncode(currentUser!.toJson()));
        }
      } catch (_) {}
    }
  }

  void setTheme(ThemeMode mode) async {
    themeMode = mode;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      final serialized = switch (mode) {
        ThemeMode.dark => 'dark',
        ThemeMode.system => 'system',
        ThemeMode.light => 'light',
      };
      await prefs.setString('gb_vendor_theme', serialized);
    } catch (_) {}
  }

  Future<void> setAuth(GBUser user, String token, {String? refreshToken}) async {
    currentUser = user;
    authToken = token;
    this.refreshToken = refreshToken;
    _lastRefreshTerminallyRejected = false;
    myStore = null;
    isStoreOnline = false;
    isStoreApproved = false;
    isAccountSuspended = !user.isActive;
    suspensionReason = null;
    apiClient.setAuthToken(token);
    notifyListeners();

    await sessionStore.saveTokens(accessToken: token, refreshToken: refreshToken);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('gb_vendor_user', jsonEncode(user.toJson()));
      await prefs.remove('gb_vendor_store');
    } catch (_) {}

    await fetchStoreProfile();
    if (authToken != null && !isSuspended) {
      fetchOrders();
      fetchVendorReturns();
      fetchFinances();
      fetchNotifications();
    }
  }

  void updateStore(GBStore updated) {
    myStore = updated;
    isStoreOnline = updated.isOnline && !updated.isSuspended;
    isStoreApproved = updated.isApproved;
    if (updated.isSuspended) {
      isAccountSuspended = true;
    }
    _persistStoreCache(updated);
    notifyListeners();
  }

  Future<void> logout({bool notifyBackend = true}) async {
    final oldRefresh = refreshToken;
    if (notifyBackend && authToken != null) {
      // Trigger backend JWT revocation while the current Authorization header is set.
      apiClient
          .logoutSession(refreshToken: oldRefresh)
          .catchError((_) => ApiResponse<bool>(isSuccess: false, statusCode: 500));
    }
    currentUser = null;
    authToken = null;
    refreshToken = null;
    apiClient.clearAuthToken();
    myStore = null;
    isStoreApproved = false;
    isStoreOnline = false;
    isAccountSuspended = false;
    suspensionReason = null;
    storeOrders = [];
    myProducts = [];
    vendorReturns = [];
    finances = null;
    notifications = [];
    _shownSystemNotifIds.clear();
    _notifBaselineSeeded = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_vendorShownNotifKey);
      await prefs.remove(_vendorSeededNotifKey);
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
        await prefs.remove('gb_vendor_token');
        await prefs.remove('gb_vendor_user');
      } catch (_) {}
      await logout(notifyBackend: false);
      return {'success': true};
    } else {
      return {
        'success': false,
        'message': res.errorMessage ??
            (isHindi ? 'विक्रेता खाता हटाने में त्रुटि हुई' : 'Failed to delete vendor account'),
      };
    }
  }

  Future<void> fetchStoreProfile() async {
    final res = await apiClient.getMyStore();
    if (res.isSuccess && res.data != null) {
      myStore = res.data!;
      isStoreOnline = myStore!.isOnline && !myStore!.isSuspended;
      isStoreApproved = myStore!.isApproved;
      if (myStore!.isSuspended) {
        isAccountSuspended = true;
      }
      await _persistStoreCache(myStore);
      notifyListeners();
      if (!isSuspended) {
        fetchProducts();
      }
    } else if (res.statusCode == 401) {
      final (refreshed, terminal) = await _tryRefreshTokens();
      if (refreshed) {
        final retryRes = await apiClient.getMyStore();
        if (retryRes.isSuccess && retryRes.data != null) {
          myStore = retryRes.data!;
          isStoreOnline = myStore!.isOnline && !myStore!.isSuspended;
          isStoreApproved = myStore!.isApproved;
          if (myStore!.isSuspended) isAccountSuspended = true;
          await _persistStoreCache(myStore);
          notifyListeners();
          if (!isSuspended) fetchProducts();
          return;
        }
        if (retryRes.statusCode == 404) {
          myStore = null;
          isStoreOnline = false;
          isStoreApproved = false;
          await _persistStoreCache(null);
          notifyListeners();
          return;
        }
      } else if (terminal) {
        await logout(notifyBackend: false);
      }
    } else if (res.statusCode == 403) {
      isAccountSuspended = true;
      suspensionReason = res.errorMessage;
      isStoreOnline = false;
      notifyListeners();
    } else if (res.statusCode == 404) {
      myStore = null;
      isStoreOnline = false;
      isStoreApproved = false;
      await _persistStoreCache(null);
      notifyListeners();
    } else {
      notifyListeners();
    }
  }

  Future<bool> onboardStore(Map<String, dynamic> storeData) async {
    lastOnboardingError = null;
    var res = await apiClient.onboardStore(storeData);
    if (res.statusCode == 401) {
      final (refreshed, terminal) = await _tryRefreshTokens();
      if (refreshed) {
        res = await apiClient.onboardStore(storeData);
      } else if (terminal) {
        await logout(notifyBackend: false);
        lastOnboardingError = isHindi
            ? 'आपका सत्र समाप्त हो गया है। कृपया पुनः साइन इन करें।'
            : 'Session expired. Please sign in again to continue onboarding.';
        return false;
      }
    }
    if (res.isSuccess && res.data != null) {
      myStore = res.data!;
      isStoreOnline = myStore!.isOnline && !myStore!.isSuspended;
      isStoreApproved = myStore!.isApproved;
      await _persistStoreCache(myStore);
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
      role: 'vendor',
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
          role: 'vendor',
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
        // Transient network/server issue during token refresh: preserve session.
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
          await prefs.setString('gb_vendor_user', jsonEncode(currentUser!.toJson()));
        } catch (_) {}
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
      role: 'vendor',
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
          role: 'vendor',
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
          await prefs.setString('gb_vendor_user', jsonEncode(currentUser!.toJson()));
        } catch (_) {}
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

  Future<Map<String, dynamic>> updateStoreLocation({
    required double latitude,
    required double longitude,
    required String village,
    String? panchayat,
    String? landmark,
    String? block,
    String? district,
    String? stateName,
    String? pinCode,
  }) async {
    final res = await apiClient.updateStoreLocation(
      latitude: latitude,
      longitude: longitude,
      village: village,
      panchayat: panchayat,
      landmark: landmark,
      block: block,
      district: district,
      state: stateName,
      pinCode: pinCode,
    );
    if (res.isSuccess && res.data != null) {
      myStore = GBStore.fromJson(res.data!);
      isStoreOnline = myStore!.isOnline && !myStore!.isSuspended;
      isStoreApproved = myStore!.isApproved;
      await _persistStoreCache(myStore);
      notifyListeners();
      return {'success': true, 'store': myStore};
    }
    return {
      'success': false,
      'error': res.errorMessage ??
          (isHindi ? 'स्थान अपडेट करने में विफल' : 'Failed to update store location'),
    };
  }

  Future<Map<String, dynamic>> setupPayout({
    required String payoutMethod,
    required String accountHolderName,
    String? shopName,
    String? accountNumber,
    String? confirmAccountNumber,
    String? ifscCode,
    String? upiId,
  }) async {
    final res = await apiClient.setupPartnerPayout(
      role: 'vendor',
      payoutMethod: payoutMethod,
      accountHolderName: accountHolderName,
      shopName: shopName ?? myStore?.shopName,
      accountNumber: accountNumber,
      confirmAccountNumber: confirmAccountNumber,
      ifscCode: ifscCode,
      upiId: upiId,
    );
    if (res.isSuccess && res.data != null) {
      await fetchStoreProfile();
      return {'success': true, 'data': res.data};
    }
    return {
      'success': false,
      'error': res.errorMessage ??
          (isHindi ? 'पेआउट विवरण सहेजने में विफल' : 'Failed to save payout details'),
    };
  }

  Future<bool> updateStoreProfile(Map<String, dynamic> storeData) async {
    return await onboardStore(storeData);
  }

  Future<String?> toggleStoreOnline() async {
    if (!isStoreApproved) {
      return isHindi
          ? 'दुकान सुपर एडमिन के सत्यापन के अधीन है। अनुमोदन के बाद ऑनलाइन हो सकेंगे।'
          : 'Store is pending Admin approval. You cannot go online until approved.';
    }

    final newStatus = !isStoreOnline;
    final res = await apiClient.updateStoreStatus(newStatus);
    if (res.isSuccess) {
      isStoreOnline = newStatus;
      if (myStore != null) {
        myStore = myStore!.copyWith(isOnline: isStoreOnline);
      }
      notifyListeners();
      return null;
    }
    return res.errorMessage ?? (isHindi ? 'स्थिति बदलने में विफल' : 'Failed to update store status');
  }

  Future<void> fetchOrders() async {
    isLoadingOrders = true;
    notifyListeners();

    final res = await apiClient.getVendorOrders();
    isLoadingOrders = false;
    if (res.isSuccess && res.data != null) {
      storeOrders = res.data!;
    }
    notifyListeners();
  }

  Future<void> fetchProducts() async {
    isLoadingProducts = true;
    notifyListeners();

    final res = await apiClient.getVendorProducts(myStore?.id);
    isLoadingProducts = false;
    if (res.isSuccess && res.data != null) {
      myProducts = res.data!;
    }
    notifyListeners();
  }

  Future<void> fetchCategories() async {
    final res = await apiClient.getCategories();
    if (res.isSuccess && res.data != null && res.data!.isNotEmpty) {
      categories = res.data!;
      notifyListeners();
    }
  }

  Future<List<Map<String, dynamic>>> searchMasterCatalog(String query, {String? category}) async {
    final res = await apiClient.getGlobalCatalog(query: query, category: category);
    if (res.isSuccess && res.data != null) {
      return res.data!;
    }
    return [];
  }

  Future<ApiResponse<Map<String, dynamic>>> uploadProductImage(
    Uint8List bytes,
    String filename, {
    int rotateDegrees = 0,
    List<double>? cropBox,
  }) {
    return apiClient.uploadVendorProductImage(
      bytes,
      filename,
      rotateDegrees: rotateDegrees,
      cropBox: cropBox,
    );
  }

  Future<Map<String, dynamic>> lookupBarcode(String barcode) async {
    final res = await apiClient.lookupCatalogByBarcode(barcode);
    if (res.isSuccess && res.data != null) {
      return res.data!;
    }
    return {'found': false, 'in_store': false};
  }

  Future<Map<String, String>> autoTranslateName(String text, {String? sourceLang}) async {
    final res = await apiClient.translateProductName(text, sourceLang: sourceLang);
    if (res.isSuccess && res.data != null) {
      return {
        'name_en': (res.data!['name_en'] ?? '').toString(),
        'name_hi': (res.data!['name_hi'] ?? '').toString(),
      };
    }
    return {};
  }

  
  Future<void> fetchVendorReturns() async {
    isLoadingReturns = true;
    notifyListeners();
    final res = await apiClient.getVendorReturns();
    isLoadingReturns = false;
    if (res.isSuccess && res.data != null) {
      vendorReturns = res.data!;
    }
    notifyListeners();
  }

  Future<Map<String, dynamic>> reviewReturnRequest({
    required String returnId,
    required String decision,
    String? notes,
  }) async {
    final res = await apiClient.vendorReviewReturn(
      returnId: returnId,
      decision: decision,
      notes: notes,
    );
    if (res.isSuccess) {
      await fetchVendorReturns();
      await fetchFinances();
      return {'success': true, 'data': res.data};
    }
    return {'success': false, 'error': res.errorMessage ?? 'Return review failed'};
  }

  Future<bool> handleOrderAction(
    String orderId,
    String action, {
    String? foodPrepStatus,
    int? estimatedPrepMinutes,
    Map<String, String>? itemSerials,
  }) async {
    final res = await updateOrderStatus(
      orderId,
      action,
      foodPrepStatus: foodPrepStatus,
      estimatedPrepMinutes: estimatedPrepMinutes,
      itemSerials: itemSerials,
    );
    return res['success'] == true;
  }

  Future<bool> addProduct(Map<String, dynamic> data) async {
    final res = await addCustomProduct(data);
    return res['success'] == true;
  }

  Future<void> fetchFinances() async {
    final res = await apiClient.getVendorFinances();
    if (res.isSuccess && res.data != null) {
      finances = res.data!;
      notifyListeners();
    }
  }

  Future<Map<String, dynamic>> updateOrderStatus(
    String orderId,
    String status, {
    String? foodPrepStatus,
    int? estimatedPrepMinutes,
    Map<String, String>? itemSerials,
  }) async {
    final res = await apiClient.vendorOrderAction(
      orderId,
      status,
      foodPrepStatus: foodPrepStatus,
      estimatedPrepMinutes: estimatedPrepMinutes,
      itemSerials: itemSerials,
    );
    if (res.isSuccess) {
      await fetchOrders();
      fetchFinances();
      return {'success': true, 'message': res.data?['message']};
    }
    return {'success': false, 'error': res.errorMessage ?? 'Action failed'};
  }

  Future<Map<String, dynamic>> toggleProductStock(String productId, [bool? inStock]) async {
    final idx = myProducts.indexWhere((p) => p.id == productId);
    if (idx == -1) {
      return {'success': false, 'error': 'Product not found'};
    }
    final current = myProducts[idx];
    final targetStock = inStock ?? !current.inStock;
    final res = await apiClient.toggleProductStock(productId, targetStock);
    if (res.isSuccess) {
      myProducts[idx] = myProducts[idx].copyWith(inStock: targetStock);
      notifyListeners();
      return {'success': true};
    }
    return {'success': false, 'error': res.errorMessage};
  }

  Future<Map<String, dynamic>> updateProductPrice(String productId, double price, int stock) async {
    final res = await apiClient.updateProductInventory(productId, price, stock);
    if (res.isSuccess) {
      await fetchProducts();
      return {'success': true};
    }
    return {'success': false, 'error': res.errorMessage};
  }

  Future<Map<String, dynamic>> updateFullProduct(String productId, Map<String, dynamic> updates) async {
    final res = await apiClient.updateVendorProduct(productId, updates);
    if (res.isSuccess) {
      await fetchProducts();
      return {'success': true, 'product': res.data};
    }
    return {'success': false, 'error': res.errorMessage};
  }

  Future<Map<String, dynamic>> deleteProduct(String productId) async {
    final res = await apiClient.deleteVendorProduct(productId);
    if (res.isSuccess) {
      await fetchProducts();
      return {'success': true, 'message': res.data?['message']};
    }
    return {'success': false, 'error': res.errorMessage};
  }

  Future<Map<String, dynamic>> updateStoreProfileSettings(Map<String, dynamic> data) async {
    final res = await apiClient.updateStoreProfile(data);
    if (res.isSuccess && res.data != null) {
      myStore = res.data;
      isStoreOnline = res.data!.isOnline;
      isStoreApproved = res.data!.isApproved;
      notifyListeners();
      return {'success': true, 'store': res.data};
    }
    return {'success': false, 'error': res.errorMessage ?? 'Update failed'};
  }

  Future<Map<String, dynamic>> adjustStockDelta(GBProduct product, int delta) async {
    final nextQty = (product.stockQuantity + delta).clamp(0, 999999);
    final res = await apiClient.updateVendorProduct(product.id, {
      'stock_quantity': nextQty,
      'in_stock': nextQty > 0,
    });
    if (res.isSuccess && res.data != null) {
      final idx = myProducts.indexWhere((p) => p.id == product.id);
      if (idx != -1) {
        myProducts[idx] = res.data!;
        notifyListeners();
      }
      return {'success': true};
    }
    return {'success': false, 'error': res.errorMessage};
  }

  Future<List<Map<String, dynamic>>> fetchSupportTickets() async {
    final res = await apiClient.getCustomerTickets();
    if (res.isSuccess && res.data != null) return res.data!;
    return [];
  }

  Future<Map<String, dynamic>?> fetchTicketDetail(String ticketId) async {
    final res = await apiClient.getTicketDetails(ticketId);
    if (res.isSuccess) return res.data;
    return null;
  }

  Future<Map<String, dynamic>> submitSupportTicket({
    String? orderId,
    required String category,
    required String subject,
    required String message,
    String? attachmentUrl,
  }) async {
    final res = await apiClient.createSupportTicket(
      orderId: orderId,
      category: category,
      subject: subject,
      message: message,
      attachmentUrl: attachmentUrl,
    );
    if (res.isSuccess && res.data != null) {
      return {'success': true, 'ticket': res.data};
    }
    return {'success': false, 'error': res.errorMessage ?? 'Failed to create ticket'};
  }

  Future<bool> replySupportTicket(String ticketId, String message, {String? attachmentUrl}) async {
    final res = await apiClient.replyToTicket(ticketId, message, attachmentUrl: attachmentUrl);
    return res.isSuccess;
  }

  Future<String?> uploadSupportScreenshot(Uint8List bytes, String filename) async {
    final lower = filename.toLowerCase();
    final mime = lower.endsWith('.png')
        ? 'image/png'
        : (lower.endsWith('.webp') ? 'image/webp' : 'image/jpeg');
    final b64 = 'data:$mime;base64,${base64Encode(bytes)}';
    final res = await apiClient.uploadSupportEvidence(dataUrl: b64, fileName: filename);
    if (res.isSuccess && res.data != null) {
      return res.data!['attachment_url']?.toString();
    }
    return null;
  }

  Future<Map<String, dynamic>> addCustomProduct(Map<String, dynamic> productData) async {
    final res = await apiClient.createVendorProduct(productData);
    if (res.isSuccess) {
      final createdId = res.data?.id;
      if (createdId != null && createdId.isNotEmpty) {
        _recentAddedProductIds.remove(createdId);
        _recentAddedProductIds.insert(0, createdId);
      }
      await fetchProducts();
      return {'success': true};
    }
    return {'success': false, 'error': res.errorMessage};
  }

  Future<void> requestNotificationPermissionIfNeeded() async {
    if (_notifPermissionRequested) return;
    _notifPermissionRequested = true;
    try {
      await _vendorNotifChannel.invokeMethod('requestPermission');
    } catch (_) {}
  }

  Future<void> _dispatchNewSystemNotifications(List<GBNotification> fetched) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!_notifBaselineSeeded) {
        final persistedSeeded = prefs.getBool(_vendorSeededNotifKey) ?? false;
        final savedIds = prefs.getStringList(_vendorShownNotifKey) ?? const <String>[];
        _shownSystemNotifIds.addAll(savedIds);
        if (!persistedSeeded) {
          for (final n in fetched) {
            _shownSystemNotifIds.add(n.id);
          }
          _notifBaselineSeeded = true;
          await prefs.setBool(_vendorSeededNotifKey, true);
          await prefs.setStringList(
            _vendorShownNotifKey,
            _shownSystemNotifIds.toList().reversed.take(200).toList(),
          );
          return;
        }
        _notifBaselineSeeded = true;
      }

      var changed = false;
      final allowSound = getNotificationPref('sound');
      final allowVibrate = getNotificationPref('vibration');
      for (final n in fetched) {
        if (!n.isRead && !_shownSystemNotifIds.contains(n.id)) {
          _shownSystemNotifIds.add(n.id);
          changed = true;
          try {
            await _vendorNotifChannel.invokeMethod('showNotification', {
              'id': n.id,
              'title': isHindi ? ((n.titleHi ?? '').isNotEmpty ? n.titleHi! : n.title) : n.title,
              'body': isHindi ? ((n.bodyHi ?? '').isNotEmpty ? n.bodyHi! : n.body) : n.body,
              'channelId': 'gb_vendor_orders',
              'channelName': isHindi ? 'दुकान ऑर्डर अलर्ट' : 'Store Orders',
              'sound': allowSound,
              'vibrate': allowVibrate,
            });
          } catch (_) {}
        }
      }
      if (changed) {
        await prefs.setStringList(
          _vendorShownNotifKey,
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
    String? upiId,
  }) async {
    final res = await apiClient.verifyPennyDrop(
      accountHolderName: accountHolderName,
      accountNumber: accountNumber,
      ifscCode: ifscCode,
      upiId: upiId,
    );
    if (res.isSuccess && res.data != null) {
      return {'success': true, 'data': res.data};
    }
    return {'success': false, 'error': res.errorMessage ?? 'Verification failed'};
  }

  Future<Map<String, dynamic>> sendPayoutVerificationOtp() async {
    final phone = (currentUser?.phone ?? '').trim();
    if (phone.isEmpty) {
      return {'success': false, 'error': isHindi ? 'पंजीकृत मोबाइल नंबर उपलब्ध नहीं है' : 'Registered mobile number not available'};
    }
    final res = await apiClient.sendOtp(phone: phone, role: 'vendor');
    if (res.isSuccess) {
      return {'success': true, 'message': res.data?['message']};
    }
    return {'success': false, 'error': res.errorMessage ?? 'Failed to send OTP'};
  }

  Future<Map<String, dynamic>> updateStorePayoutWithOtp({
    required String payoutMethod,
    required String accountHolderName,
    String accountNumber = '',
    String ifscCode = '',
    String? upiId,
    required String otp,
  }) async {
    final res = await apiClient.updateStoreBank(
      payoutMethod: payoutMethod,
      accountHolderName: accountHolderName,
      accountNumber: accountNumber,
      ifscCode: ifscCode,
      upiId: upiId,
      otp: otp,
    );
    if (res.isSuccess) {
      await fetchStoreProfile();
      return {'success': true, 'message': res.data?['message'], 'cooldown_hours': res.data?['cooldown_hours']};
    }
    return {'success': false, 'error': res.errorMessage ?? 'Payout update failed'};
  }

  Future<Map<String, dynamic>> updateBankDetails({
    required String accountHolderName,
    required String accountNumber,
    required String ifscCode,
    required String otp,
  }) async {
    return updateStorePayoutWithOtp(
      payoutMethod: 'bank',
      accountHolderName: accountHolderName,
      accountNumber: accountNumber,
      ifscCode: ifscCode,
      otp: otp,
    );
  }

  Future<Map<String, dynamic>> handoffOrder(String orderId, String handoverCode) async {
    final res = await apiClient.vendorHandoffOrder(orderId, handoverCode);
    if (res.isSuccess) {
      await fetchOrders();
      return {'success': true, 'message': res.data?['message']};
    }
    return {'success': false, 'error': res.errorMessage ?? 'Handover failed'};
  }
}


class VendorStateProvider extends InheritedNotifier<VendorAppState> {
  const VendorStateProvider({
    super.key,
    required VendorAppState notifier,
    required super.child,
  }) : super(notifier: notifier);

  static VendorAppState of(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<VendorStateProvider>()!
        .notifier!;
  }
}
