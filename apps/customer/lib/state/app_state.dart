import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_models/shared_models.dart';
import 'package:api_client/api_client.dart';

class CustomerAppState extends ChangeNotifier {
  final GBApiClient apiClient = GBApiClient();

  GBUser? currentUser;
  String? authToken;
  String? refreshToken;
  String currentLocale = 'hi'; // Default Hindi
  ThemeMode themeMode = ThemeMode.light; // Explicit Light / Dark (No system)
  bool isInitialized = false;
  bool hasSavedLocale = false;

  static GBAddress _emptyAddress() => GBAddress(
        id: 'addr_unset',
        userId: '',
        title: 'Home',
        recipientName: '',
        phone: '',
        latitude: 0.0,
        longitude: 0.0,
        village: '',
        landmark: null,
        block: '',
        district: '',
        state: '',
        isDefault: false,
      );

  // Selected Address (never defaults to fake demo location for new users)
  GBAddress selectedAddress = _emptyAddress();
  String? _preferredPaymentMethod;
  String? _savedUpiId;
  List<SavedUpiEntry> _savedUpiIds = [];

  List<GBAddress> savedAddresses = [];

  // Cart
  final Map<String, GBCartItem> _cartItems = {}; // productId -> GBCartItem
  final Map<String, GBStore> _knownStoresById = {};
  String? currentCartStoreId;
  String? currentCartStoreName;
  double? _cartStoreLat;
  double? _cartStoreLng;
  bool isResolvingStoreLocation = false;
  Future<bool>? _resolvingStoreFuture;
  String? _resolvingStoreId;

  // Categories (Data-driven from Admin/Backend)
  List<GBCategory> categories = [];

  // Orders
  List<GBOrder> myOrders = [];
  List<Map<String, dynamic>> pendingVerificationOrders = [];
  bool isLoadingOrders = false;
  List<GBOrder> get orders => myOrders;

  bool isOrderConfirmedForDisplay(GBOrder order) {
    final pm = order.paymentMethod.trim().toUpperCase();
    if (pm == 'COD') return true;
    final ps = order.paymentStatus.trim().toUpperCase();
    return ps == 'PAID' || ps == 'REFUNDED' || ps == 'PARTIALLY_REFUNDED';
  }

  // Notifications (Part 1 & Part 2.2)
  List<GBNotification> notifications = [];
  int get unreadNotificationCount => notifications.where((n) => !n.isRead).length;

  bool get isHindi => currentLocale == 'hi';
  String get preferredLanguage => currentLocale;
  bool get isAuthenticated => authToken != null && currentUser != null;
  bool get hasConfirmedAddress =>
      selectedAddress.id != 'addr_unset' &&
      hasValidCoordinates(selectedAddress.latitude, selectedAddress.longitude) &&
      (selectedAddress.village.trim().isNotEmpty ||
          selectedAddress.block.trim().isNotEmpty ||
          selectedAddress.district.trim().isNotEmpty ||
          (selectedAddress.panchayat ?? '').trim().isNotEmpty ||
          (selectedAddress.landmark ?? '').trim().isNotEmpty ||
          (selectedAddress.tola ?? '').trim().isNotEmpty);
  String? get preferredPaymentMethod => _preferredPaymentMethod ?? currentUser?.preferredPaymentMethod;
  String? get savedUpiId => _savedUpiId ?? currentUser?.savedUpiId;
  List<SavedUpiEntry> get savedUpiIds =>
      _savedUpiIds.isNotEmpty ? _savedUpiIds : (currentUser?.savedUpiIds ?? const []);

  List<GBCartItem> get cartItems => _cartItems.values.toList();
  int get cartCount => _cartItems.values.fold(0, (sum, i) => sum + i.quantity);

  double get cartSubtotal =>
      _cartItems.values.fold(0.0, (sum, i) => sum + i.totalPrice);

  double? get cartStoreLatitude => _cartStoreLat;
  double? get cartStoreLongitude => _cartStoreLng;

  double? get cartDistanceKm {
    if (!hasConfirmedAddress || !hasValidCoordinates(_cartStoreLat, _cartStoreLng)) {
      return null;
    }
    return tryCalculateHaversineKm(
      _cartStoreLat,
      _cartStoreLng,
      selectedAddress.latitude,
      selectedAddress.longitude,
    );
  }

  bool get hasValidCartDistance => cartDistanceKm != null;

  int? get estimatedCartDeliveryMinutes =>
      estimateDeliveryMinutes(cartDistanceKm, includePrepBuffer: true);

  double get cartDeliveryFee {
    if (_cartItems.isEmpty) return 0.0;
    final dist = cartDistanceKm;
    if (dist == null) return 0.0;
    if (dist <= 2.0) return 15.0;
    if (dist <= 4.0) return 20.0;
    if (dist <= 6.0) return 25.0;
    return 35.0;
  }

  double? get cartDeliveryFeeOrNull {
    if (_cartItems.isEmpty || !hasValidCartDistance) return null;
    return cartDeliveryFee;
  }
  double get cartPlatformFee => _cartItems.isEmpty ? 0.0 : 3.0; // Strict ₹3 fee
  double cartCodFee({required bool isCod}) =>
      (_cartItems.isEmpty || !isCod) ? 0.0 : 10.0; // Strict ₹10 COD handling fee
  double get cartTotal =>
      _cartItems.isEmpty ? 0.0 : cartSubtotal + cartDeliveryFee + cartPlatformFee;
  double? get cartTotalOrNull =>
      (_cartItems.isEmpty || !hasValidCartDistance) ? null : cartTotal;
  double cartTotalForPayment({required bool isCod}) =>
      _cartItems.isEmpty ? 0.0 : cartTotal + cartCodFee(isCod: isCod);
  bool get canCheckoutWithCalculatedFee =>
      _cartItems.isNotEmpty &&
      hasConfirmedAddress &&
      hasValidCartDistance &&
      (cartDistanceKm ?? 999.0) <= 8.0;

  int getItemQuantity(String productId) {
    return _cartItems[productId]?.quantity ?? 0;
  }

  /// Initialize local session/preferences immediately so SplashScreen sees saved login even when Render cold-starts,
  /// then probe backend host & refresh remote profile/catalog in parallel.
  Future<void> init() async {
    GBProductImage.mediaBaseHost = apiClient.baseUrl.replaceAll('/api/v1', '');
    try {
      final prefs = await SharedPreferences.getInstance();

      // 1. Load Locale immediately
      final savedLang = prefs.getString('gb_app_locale');
      if (savedLang != null && (savedLang == 'hi' || savedLang == 'en')) {
        currentLocale = savedLang;
        hasSavedLocale = true;
      }
      apiClient.setLanguage(currentLocale);

      // 2. Load Theme (Explicit Light or Dark)
      final savedTheme = prefs.getString('gb_app_theme');
      if (savedTheme == 'dark') {
        themeMode = ThemeMode.dark;
      } else {
        themeMode = ThemeMode.light;
      }

      // 3. Load Auth Token & Cached User immediately
      final token = prefs.getString('gb_auth_token');
      refreshToken = prefs.getString('gb_refresh_token');
      final userJson = prefs.getString('gb_user_data');
      if (token != null && userJson != null) {
        authToken = token;
        apiClient.setAuthToken(token);
        currentUser = GBUser.fromJson(jsonDecode(userJson) as Map<String, dynamic>);
        _savedUpiId = currentUser?.savedUpiId ?? prefs.getString('gb_saved_upi_${currentUser!.id}');
        _savedUpiIds = List<SavedUpiEntry>.from(currentUser?.savedUpiIds ?? const []);
        _preferredPaymentMethod = _sanitizePreferredMethod(
          currentUser?.preferredPaymentMethod ?? prefs.getString('gb_pref_pay_${currentUser!.id}'),
          upiId: _savedUpiId,
          upiList: _savedUpiIds,
        );
      }

      // 4. Load Selected Address & Saved Cart immediately
      final addressJson = prefs.getString('gb_selected_address');
      if (addressJson != null) {
        selectedAddress = GBAddress.fromJson(jsonDecode(addressJson) as Map<String, dynamic>);
      }
      final savedAddrsJson = prefs.getString('gb_saved_addresses');
      if (savedAddrsJson != null) {
        final decodedAddrs = (jsonDecode(savedAddrsJson) as List?) ?? [];
        savedAddresses = decodedAddrs
            .whereType<Map>()
            .map((e) => GBAddress.fromJson(Map<String, dynamic>.from(e)))
            .toList();
      }
      _restoreCartFromPrefs(prefs);
    } catch (_) {
      // Graceful fallback
    } finally {
      isInitialized = true;
      notifyListeners();
    }

    // 5. Non-blocking host warm-up and parallel remote sync (never blocks Splash or OTP on weak 4G)
    apiClient.probeAndSelectHost().then((_) {
      GBProductImage.mediaBaseHost = apiClient.baseUrl.replaceAll('/api/v1', '');
    }).catchError((_) {});
    try {
      GBProductImage.mediaBaseHost = apiClient.baseUrl.replaceAll('/api/v1', '');
      fetchCategories();
      if (_cartItems.isNotEmpty && !hasValidCoordinates(_cartStoreLat, _cartStoreLng)) {
        resolveCartStoreCoordinates();
      }
      if (authToken == null && refreshToken != null && refreshToken!.isNotEmpty) {
        final refreshed = await _tryRefreshTokens();
        if (!refreshed) return;
      }
      if (authToken != null) {
        fetchProfile();
        fetchOrders();
        fetchAddresses();
        fetchCustomerPaymentPreferences();
        fetchNotifications();
      }
    } catch (_) {}
  }

  Future<bool> _tryRefreshTokens() async {
    final currentRefresh = refreshToken?.trim();
    if (currentRefresh == null || currentRefresh.isEmpty) return false;
    final res = await apiClient.refreshSessionToken(currentRefresh);
    if (res.isSuccess && res.data != null) {
      final newAccess = (res.data!['access_token'] ?? '').toString().trim();
      final newRefresh = (res.data!['refresh_token'] ?? '').toString().trim();
      if (newAccess.isNotEmpty) {
        authToken = newAccess;
        if (newRefresh.isNotEmpty) {
          refreshToken = newRefresh;
        }
        apiClient.setAuthToken(newAccess);
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('gb_auth_token', newAccess);
          if (refreshToken != null) {
            await prefs.setString('gb_refresh_token', refreshToken!);
          }
        } catch (_) {}
        notifyListeners();
        return true;
      }
    }
    return false;
  }

  void setLocale(String lang) async {
    currentLocale = lang;
    hasSavedLocale = true;
    apiClient.setLanguage(lang);
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('gb_app_locale', lang);
    } catch (_) {}
  }

  void setTheme(ThemeMode mode) async {
    themeMode = mode;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('gb_app_theme', mode == ThemeMode.dark ? 'dark' : 'light');
    } catch (_) {}
  }

  String? _sanitizePreferredMethod(
    String? raw, {
    String? upiId,
    List<SavedUpiEntry>? upiList,
  }) {
    if (raw == null || raw.trim().isEmpty) return null;
    final norm = raw.trim().toUpperCase();
    if (norm == 'CARD' || norm == 'NETBANKING') {
      final hasUpi = (upiList != null && upiList.isNotEmpty) ||
          (upiId != null && upiId.trim().isNotEmpty);
      return hasUpi ? 'UPI_STANDARD' : null;
    }
    return norm;
  }

  void setAuth(GBUser user, String token, {String? refreshToken}) async {
    final prevUserId = currentUser?.id;
    final switchedUser = prevUserId != null && prevUserId.isNotEmpty && prevUserId != user.id;
    currentUser = user;
    authToken = token;
    if (refreshToken != null && refreshToken.trim().isNotEmpty) {
      this.refreshToken = refreshToken.trim();
    }
    _savedUpiId = user.savedUpiId;
    _savedUpiIds = List<SavedUpiEntry>.from(user.savedUpiIds);
    _preferredPaymentMethod = _sanitizePreferredMethod(
      user.preferredPaymentMethod,
      upiId: _savedUpiId,
      upiList: _savedUpiIds,
    );
    if (switchedUser) {
      selectedAddress = _emptyAddress();
      savedAddresses.clear();
    }
    apiClient.setAuthToken(token);
    notifyListeners();

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('gb_auth_token', token);
      if (this.refreshToken != null && this.refreshToken!.isNotEmpty) {
        await prefs.setString('gb_refresh_token', this.refreshToken!);
      }
      await prefs.setString('gb_user_data', jsonEncode(user.toJson()));
      if (switchedUser) {
        await prefs.remove('gb_selected_address');
      }
      _savedUpiId ??= prefs.getString('gb_saved_upi_${user.id}');
      _preferredPaymentMethod ??= _sanitizePreferredMethod(
        prefs.getString('gb_pref_pay_${user.id}'),
        upiId: _savedUpiId,
        upiList: _savedUpiIds,
      );
    } catch (_) {}

    fetchProfile();
    fetchOrders();
    fetchAddresses();
    fetchCustomerPaymentPreferences();
    fetchNotifications();
  }

  void logout() async {
    final oldRefresh = refreshToken;
    currentUser = null;
    authToken = null;
    refreshToken = null;
    _preferredPaymentMethod = null;
    _savedUpiId = null;
    _savedUpiIds = [];
    selectedAddress = _emptyAddress();
    apiClient.logoutSession(refreshToken: oldRefresh);
    apiClient.clearAuthToken();
    _cartItems.clear();
    currentCartStoreId = null;
    currentCartStoreName = null;
    _cartStoreLat = null;
    _cartStoreLng = null;
    myOrders.clear();
    pendingVerificationOrders.clear();
    savedAddresses.clear();
    notifyListeners();

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('gb_auth_token');
      await prefs.remove('gb_refresh_token');
      await prefs.remove('gb_user_data');
      await prefs.remove('gb_selected_address');
      await prefs.remove('gb_saved_addresses');
      await prefs.remove('gb_cart_v1');
    } catch (_) {}
  }

  Future<Map<String, dynamic>> deactivateAccount({String? reason}) async {
    if (authToken == null) {
      logout();
      return {'success': true};
    }
    final res = await apiClient.deactivateAccount(reason: reason);
    if (res.isSuccess) {
      final data = res.data ?? <String, dynamic>{};
      logout();
      return {
        'success': true,
        'message': data['message']?.toString(),
        'deactivated_at': data['deactivated_at']?.toString(),
      };
    } else {
      return {
        'success': false,
        'message': res.errorMessage ??
            (isHindi ? 'खाता अस्थायी रूप से बंद करने में त्रुटि हुई' : 'Failed to deactivate account'),
      };
    }
  }

  Future<Map<String, dynamic>> deleteAccount() async {
    if (authToken == null) {
      logout();
      return {'success': true};
    }
    final res = await apiClient.deleteAccount();
    if (res.isSuccess) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('gb_auth_token');
        await prefs.remove('gb_user_data');
        await prefs.remove('gb_selected_address');
      } catch (_) {}
      logout();
      return {'success': true};
    } else {
      return {
        'success': false,
        'message': res.errorMessage ??
            (isHindi ? 'खाता हटाने में त्रुटि हुई' : 'Failed to delete account'),
      };
    }
  }

  Future<void> expireSessionForReauth() async {
    if (authToken == null && currentUser == null) return;
    currentUser = null;
    authToken = null;
    apiClient.clearAuthToken();
    myOrders.clear();
    pendingVerificationOrders.clear();
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('gb_auth_token');
      await prefs.remove('gb_user_data');
    } catch (_) {}
  }

  Future<void> fetchProfile() async {
    if (authToken == null) return;
    final res = await apiClient.getCurrentUser();
    if (res.statusCode == 401) {
      await expireSessionForReauth();
      return;
    }
    if (res.isSuccess && res.data != null) {
      currentUser = res.data;
      notifyListeners();
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('gb_user_data', jsonEncode(currentUser!.toJson()));
      } catch (_) {}
    }
  }

  Future<bool> updateProfile({
    String? name,
    String? email,
    String? preferredLanguage,
    String? avatarUrl,
    String? primaryVillage,
    String? primaryPanchayat,
  }) async {
    if (authToken == null) return false;
    final res = await apiClient.updateProfile(
      name: name,
      email: email,
      preferredLanguage: preferredLanguage,
      avatarUrl: avatarUrl,
      primaryVillage: primaryVillage,
      primaryPanchayat: primaryPanchayat,
    );
    if (res.isSuccess && res.data != null) {
      currentUser = res.data;
      notifyListeners();
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('gb_user_data', jsonEncode(currentUser!.toJson()));
      } catch (_) {}
      return true;
    }
    return false;
  }

  Future<bool> uploadAvatar(String avatarData) async {
    if (authToken == null) return false;
    final res = await apiClient.uploadAvatar(avatarData);
    if (res.isSuccess && res.data != null) {
      currentUser = res.data;
      notifyListeners();
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('gb_user_data', jsonEncode(currentUser!.toJson()));
      } catch (_) {}
      return true;
    }
    return false;
  }

  Future<void> fetchOrders() async {
    if (authToken == null) return;
    isLoadingOrders = true;
    notifyListeners();

    final res = await apiClient.getCustomerOrders();
    isLoadingOrders = false;
    if (res.isSuccess && res.data != null) {
      myOrders = res.data!.where(isOrderConfirmedForDisplay).toList();
    }
    notifyListeners();
  }

  Future<void> fetchPendingPaymentVerifications() async {
    if (authToken == null) return;
    final res = await apiClient.getPendingVerifications();
    if (res.isSuccess && res.data != null) {
      final rawPending = res.data!['pending_orders'];
      pendingVerificationOrders = rawPending is List
          ? rawPending.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : [];
      final reconciledIds = res.data!['reconciled_paid_order_ids'];
      if (reconciledIds is List && reconciledIds.isNotEmpty) {
        await fetchOrders();
      } else {
        notifyListeners();
      }
    }
  }

  Future<void> fetchAddresses({bool preserveCurrentSelection = true}) async {
    if (authToken == null) return;
    final res = await apiClient.getSavedAddresses();
    if (res.isSuccess && res.data != null) {
      savedAddresses = res.data!;
      if (savedAddresses.isNotEmpty) {
        GBAddress nextSelected;
        if (preserveCurrentSelection && selectedAddress.id != 'addr_unset') {
          final existingIdx = savedAddresses.indexWhere((a) => a.id == selectedAddress.id);
          if (existingIdx >= 0) {
            nextSelected = savedAddresses[existingIdx];
          } else {
            nextSelected = savedAddresses.firstWhere(
              (a) => a.isDefault,
              orElse: () => savedAddresses.first,
            );
          }
        } else {
          nextSelected = savedAddresses.firstWhere(
            (a) => a.isDefault,
            orElse: () => savedAddresses.first,
          );
        }
        selectedAddress = nextSelected;
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('gb_selected_address', jsonEncode(selectedAddress.toJson()));
          await prefs.setString('gb_saved_addresses', jsonEncode(savedAddresses.map((e) => e.toJson()).toList()));
        } catch (_) {}
      } else {
        selectedAddress = _emptyAddress();
      }
      if (_cartItems.isNotEmpty && !hasValidCoordinates(_cartStoreLat, _cartStoreLng)) {
        resolveCartStoreCoordinates();
      }
      notifyListeners();
    }
  }

  Future<Map<String, dynamic>?> fetchCustomerPaymentPreferences() async {
    if (authToken == null) return null;
    final res = await apiClient.getCustomerPaymentPreferences();
    if (res.isSuccess && res.data != null) {
      _savedUpiId = res.data!['saved_upi_id'] as String?;
      final rawUpis = res.data!['saved_upi_ids'];
      if (rawUpis is List) {
        _savedUpiIds = rawUpis
            .whereType<Map>()
            .map((e) => SavedUpiEntry.fromJson(Map<String, dynamic>.from(e)))
            .toList();
      }
      _preferredPaymentMethod = _sanitizePreferredMethod(
        res.data!['preferred_payment_method'] as String?,
        upiId: _savedUpiId,
        upiList: _savedUpiIds,
      );
      if (currentUser != null) {
        currentUser = currentUser!.copyWith(
          preferredPaymentMethod: _preferredPaymentMethod,
          savedUpiId: _savedUpiId,
          savedUpiIds: _savedUpiIds,
        );
        try {
          final prefs = await SharedPreferences.getInstance();
          if (_preferredPaymentMethod != null) {
            await prefs.setString('gb_pref_pay_${currentUser!.id}', _preferredPaymentMethod!);
          } else {
            await prefs.remove('gb_pref_pay_${currentUser!.id}');
          }
          if (_savedUpiId != null) {
            await prefs.setString('gb_saved_upi_${currentUser!.id}', _savedUpiId!);
          }
        } catch (_) {}
      }
      notifyListeners();
      return res.data;
    }
    return null;
  }

  Future<bool> updateCustomerPaymentPreferences({
    String? preferredMethod,
    String? savedUpiId,
    List<Map<String, dynamic>>? savedUpiIds,
  }) async {
    if (preferredMethod != null) {
      _preferredPaymentMethod = preferredMethod.isEmpty ? null : preferredMethod;
    }
    if (savedUpiId != null) {
      _savedUpiId = savedUpiId.isEmpty ? null : savedUpiId;
    }
    notifyListeners();

    if (currentUser != null) {
      try {
        final prefs = await SharedPreferences.getInstance();
        if (preferredMethod != null) {
          if (preferredMethod.isEmpty) {
            await prefs.remove('gb_pref_pay_${currentUser!.id}');
          } else {
            await prefs.setString('gb_pref_pay_${currentUser!.id}', preferredMethod);
          }
        }
        if (savedUpiId != null) {
          if (savedUpiId.isEmpty) {
            await prefs.remove('gb_saved_upi_${currentUser!.id}');
          } else {
            await prefs.setString('gb_saved_upi_${currentUser!.id}', savedUpiId);
          }
        }
      } catch (_) {}
    }

    if (authToken == null) return false;
    final res = await apiClient.updateCustomerPaymentPreferences(
      preferredPaymentMethod: preferredMethod,
      savedUpiId: savedUpiId,
      savedUpiIds: savedUpiIds,
    );
    if (res.isSuccess && res.data != null) {
      _preferredPaymentMethod = res.data!['preferred_payment_method'] as String?;
      _savedUpiId = res.data!['saved_upi_id'] as String?;
      final rawUpis = res.data!['saved_upi_ids'];
      if (rawUpis is List) {
        _savedUpiIds = rawUpis
            .whereType<Map>()
            .map((e) => SavedUpiEntry.fromJson(Map<String, dynamic>.from(e)))
            .toList();
      }
      if (currentUser != null) {
        currentUser = currentUser!.copyWith(
          preferredPaymentMethod: _preferredPaymentMethod,
          savedUpiId: _savedUpiId,
          savedUpiIds: _savedUpiIds,
        );
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('gb_user_data', jsonEncode(currentUser!.toJson()));
          if (_savedUpiId != null) {
            await prefs.setString('gb_saved_upi_${currentUser!.id}', _savedUpiId!);
          } else {
            await prefs.remove('gb_saved_upi_${currentUser!.id}');
          }
        } catch (_) {}
      }
      notifyListeners();
      return true;
    }
    return false;
  }

  Future<bool> saveAddress(GBAddress address) async {
    final res = await apiClient.createAddress(address);
    if (res.isSuccess && res.data != null) {
      final saved = res.data!;
      selectedAddress = saved;
      final idx = savedAddresses.indexWhere((a) => a.id == saved.id);
      if (idx >= 0) {
        savedAddresses[idx] = saved;
      } else {
        savedAddresses = [saved, ...savedAddresses];
      }
      await fetchAddresses();
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('gb_selected_address', jsonEncode(selectedAddress.toJson()));
        await prefs.setString('gb_saved_addresses', jsonEncode(savedAddresses.map((e) => e.toJson()).toList()));
      } catch (_) {}
      notifyListeners();
      return true;
    }
    return false;
  }

  Future<bool> updateExistingAddress(GBAddress address) async {
    final res = await apiClient.updateAddress(address);
    if (res.isSuccess && res.data != null) {
      final updated = res.data!;
      selectedAddress = updated;
      final idx = savedAddresses.indexWhere((a) => a.id == updated.id);
      if (idx >= 0) {
        savedAddresses[idx] = updated;
      } else {
        savedAddresses = [updated, ...savedAddresses];
      }
      await fetchAddresses();
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('gb_selected_address', jsonEncode(selectedAddress.toJson()));
        await prefs.setString('gb_saved_addresses', jsonEncode(savedAddresses.map((e) => e.toJson()).toList()));
      } catch (_) {}
      notifyListeners();
      return true;
    }
    return false;
  }

  Future<bool> deleteAddress(String addressId) async {
    final res = await apiClient.deleteAddress(addressId);
    if (res.isSuccess) {
      await fetchAddresses();
      return true;
    }
    return false;
  }

  void setAddress(GBAddress address) async {
    selectedAddress = address;
    notifyListeners();
    if (_cartItems.isNotEmpty && !hasValidCoordinates(_cartStoreLat, _cartStoreLng)) {
      resolveCartStoreCoordinates();
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('gb_selected_address', jsonEncode(address.toJson()));
    } catch (_) {}
  }

  Future<void> fetchCategories() async {
    final res = await apiClient.getCategories();
    if (res.isSuccess && res.data != null && res.data!.isNotEmpty) {
      categories = res.data!;
      notifyListeners();
    }
  }

  bool hasCartStoreConflict(String storeId) {
    return currentCartStoreId != null &&
        currentCartStoreId!.isNotEmpty &&
        currentCartStoreId != storeId &&
        _cartItems.isNotEmpty;
  }

  Future<bool> addToCartWithValidation(
    BuildContext context,
    GBProduct product,
    String storeName, {
    double? storeLatitude,
    double? storeLongitude,
    bool? isHindiOverride,
  }) async {
    final isHi = isHindiOverride ?? isHindi;
    if (!product.inStock || product.stockQuantity <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(isHi ? 'यह उत्पाद अभी स्टॉक में नहीं है।' : 'This product is currently out of stock.'),
          backgroundColor: GBColors.error,
        ),
      );
      return false;
    }

    if (hasCartStoreConflict(product.storeId)) {
      final replace = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(isHi ? 'कार्ट में दूसरी दुकान का सामान है' : 'Replace Cart Items?'),
          content: Text(
            isHi
                ? 'आपके कार्ट में "${currentCartStoreName ?? 'दूसरी दुकान'}" का सामान है। क्या आप इसे हटाकर "$storeName" से "${product.getLocalizedName(true)}" जोड़ना चाहते हैं?'
                : 'Your cart contains items from "${currentCartStoreName ?? 'another store'}". Replace it with "${product.getLocalizedName(false)}" from "$storeName"?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(isHi ? 'पुराना रखें' : 'Keep Existing'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary, foregroundColor: Colors.white),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(isHi ? 'बदलें व जोड़ें' : 'Replace & Add'),
            ),
          ],
        ),
      );
      if (replace != true) return false;
      clearCart();
    }

    final currentQty = getItemQuantity(product.id);
    if (currentQty >= product.stockQuantity) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isHi
                  ? 'अधिकतम उपलब्ध स्टॉक (${product.stockQuantity}) कार्ट में पहले से है।'
                  : 'Maximum available stock (${product.stockQuantity}) is already in your cart.',
            ),
            backgroundColor: Colors.orange.shade800,
          ),
        );
      }
      return false;
    }

    addToCart(
      product,
      storeName,
      storeLatitude: storeLatitude,
      storeLongitude: storeLongitude,
    );
    return true;
  }

  void _restoreCartFromPrefs(SharedPreferences prefs) {
    final rawCart = prefs.getString('gb_cart_v1');
    if (rawCart == null || rawCart.isEmpty) return;
    try {
      final data = jsonDecode(rawCart) as Map<String, dynamic>;
      final items = (data['items'] as List? ?? []);
      _cartItems.clear();
      for (final rawItem in items) {
        if (rawItem is! Map) continue;
        final map = Map<String, dynamic>.from(rawItem);
        final prodMap = map['product'];
        if (prodMap is! Map) continue;
        final prod = GBProduct.fromJson(Map<String, dynamic>.from(prodMap));
        final qty = (map['quantity'] as num?)?.toInt() ?? 0;
        if (prod.id.isNotEmpty && prod.storeId.isNotEmpty && qty > 0) {
          _cartItems[prod.id] = GBCartItem(product: prod, quantity: qty);
        }
      }
      if (_cartItems.isNotEmpty) {
        currentCartStoreId = data['store_id'] as String? ?? _cartItems.values.first.product.storeId;
        currentCartStoreName = data['store_name'] as String?;
        _cartStoreLat = (data['store_lat'] as num?)?.toDouble();
        _cartStoreLng = (data['store_lng'] as num?)?.toDouble();
      } else {
        currentCartStoreId = null;
        currentCartStoreName = null;
      }
    } catch (_) {
      _cartItems.clear();
      currentCartStoreId = null;
      currentCartStoreName = null;
    }
  }

  Future<void> _persistCartState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_cartItems.isEmpty) {
        await prefs.remove('gb_cart_v1');
        return;
      }
      final payload = {
        'store_id': currentCartStoreId,
        'store_name': currentCartStoreName,
        'store_lat': _cartStoreLat,
        'store_lng': _cartStoreLng,
        'items': _cartItems.values
            .map((item) => {
                  'product': item.product.toJson(),
                  'quantity': item.quantity,
                })
            .toList(),
      };
      await prefs.setString('gb_cart_v1', jsonEncode(payload));
    } catch (_) {}
  }

  void cacheStores(Iterable<GBStore> stores) {
    for (final st in stores) {
      if (st.id.isNotEmpty) {
        _knownStoresById[st.id] = st;
      }
    }
  }

  Future<bool> resolveCartStoreCoordinates({bool forceRefresh = false}) async {
    final storeId = currentCartStoreId;
    if (storeId == null || storeId.isEmpty || _cartItems.isEmpty) {
      return false;
    }
    if (!forceRefresh && hasValidCoordinates(_cartStoreLat, _cartStoreLng)) {
      return true;
    }

    if (!forceRefresh) {
      final cached = _knownStoresById[storeId];
      if (cached != null && hasValidCoordinates(cached.latitude, cached.longitude)) {
        _cartStoreLat = cached.latitude;
        _cartStoreLng = cached.longitude;
        if ((currentCartStoreName == null || currentCartStoreName!.trim().isEmpty) &&
            cached.shopName.trim().isNotEmpty) {
          currentCartStoreName = cached.shopName;
        }
        _persistCartState();
        notifyListeners();
        return true;
      }
    }

    if (_resolvingStoreFuture != null && _resolvingStoreId == storeId) {
      return _resolvingStoreFuture!;
    }

    final future = _fetchAndCacheStoreCoordinates(storeId);
    _resolvingStoreId = storeId;
    _resolvingStoreFuture = future;
    return future;
  }

  Future<bool> _fetchAndCacheStoreCoordinates(String storeId) async {
    isResolvingStoreLocation = true;
    notifyListeners();
    try {
      final res = await apiClient.getStoreDetails(storeId);
      if (res.isSuccess && res.data != null && currentCartStoreId == storeId) {
        final store = res.data!;
        _knownStoresById[store.id] = store;
        if (hasValidCoordinates(store.latitude, store.longitude)) {
          _cartStoreLat = store.latitude;
          _cartStoreLng = store.longitude;
          if ((currentCartStoreName == null || currentCartStoreName!.trim().isEmpty) &&
              store.shopName.trim().isNotEmpty) {
            currentCartStoreName = store.shopName;
          }
          await _persistCartState();
          notifyListeners();
          return true;
        }
      }
      return false;
    } catch (_) {
      return false;
    } finally {
      isResolvingStoreLocation = false;
      if (_resolvingStoreId == storeId) {
        _resolvingStoreFuture = null;
        _resolvingStoreId = null;
      }
      notifyListeners();
    }
  }

  bool addToCart(
    GBProduct product,
    String storeName, {
    double? storeLatitude,
    double? storeLongitude,
  }) {
    if (product.storeId.trim().isEmpty || !product.inStock || product.stockQuantity <= 0) {
      return false;
    }

    if (currentCartStoreId != null && currentCartStoreId != product.storeId) {
      _cartItems.clear();
      _cartStoreLat = null;
      _cartStoreLng = null;
    }
    currentCartStoreId = product.storeId;
    currentCartStoreName = storeName;
    if (hasValidCoordinates(storeLatitude, storeLongitude)) {
      _cartStoreLat = storeLatitude;
      _cartStoreLng = storeLongitude;
    } else if (!hasValidCoordinates(_cartStoreLat, _cartStoreLng)) {
      final cached = _knownStoresById[product.storeId];
      if (cached != null && hasValidCoordinates(cached.latitude, cached.longitude)) {
        _cartStoreLat = cached.latitude;
        _cartStoreLng = cached.longitude;
      }
    }

    if (_cartItems.containsKey(product.id)) {
      final item = _cartItems[product.id]!;
      if (item.quantity >= product.stockQuantity) return false;
      item.quantity += 1;
    } else {
      _cartItems[product.id] = GBCartItem(product: product, quantity: 1);
    }
    notifyListeners();
    _persistCartState();
    if (!hasValidCoordinates(_cartStoreLat, _cartStoreLng)) {
      resolveCartStoreCoordinates();
    }
    return true;
  }

  void incrementItem(String productId) {
    if (_cartItems.containsKey(productId)) {
      final item = _cartItems[productId]!;
      if (!item.product.inStock || item.quantity >= item.product.stockQuantity) {
        return;
      }
      item.quantity += 1;
      notifyListeners();
      _persistCartState();
    }
  }

  void decrementItem(String productId) {
    if (_cartItems.containsKey(productId)) {
      if (_cartItems[productId]!.quantity > 1) {
        _cartItems[productId]!.quantity -= 1;
      } else {
        _cartItems.remove(productId);
        if (_cartItems.isEmpty) {
          currentCartStoreId = null;
          currentCartStoreName = null;
          _cartStoreLat = null;
          _cartStoreLng = null;
          isResolvingStoreLocation = false;
          _resolvingStoreFuture = null;
          _resolvingStoreId = null;
        }
      }
      notifyListeners();
      _persistCartState();
    }
  }

  void clearCart() {
    _cartItems.clear();
    currentCartStoreId = null;
    currentCartStoreName = null;
    _cartStoreLat = null;
    _cartStoreLng = null;
    isResolvingStoreLocation = false;
    _resolvingStoreFuture = null;
    _resolvingStoreId = null;
    notifyListeners();
    _persistCartState();
  }

  void addOrder(GBOrder order) {
    upsertOrder(order);
  }

  void upsertOrder(GBOrder order) {
    if (!isOrderConfirmedForDisplay(order)) {
      myOrders.removeWhere((o) => o.id == order.id);
      notifyListeners();
      return;
    }
    final idx = myOrders.indexWhere((o) => o.id == order.id);
    if (idx >= 0) {
      myOrders[idx] = order;
    } else {
      myOrders.insert(0, order);
    }
    notifyListeners();
  }

  Future<void> fetchNotifications() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final uid = currentUser?.id ?? 'guest';
      final welcomeRead = prefs.getBool('gb_notif_welcome_read_$uid') ?? false;
      final res = await apiClient.getNotifications();
      if (res.isSuccess && res.data != null && res.data!.isNotEmpty) {
        notifications = res.data!;
      } else {
        notifications = [
          GBNotification(
            id: 'notif_welcome',
            title: isHindi ? 'अपना गाँव बाज़ार में आपका स्वागत है!' : 'Welcome to Apna GaonBazaar!',
            body: isHindi ? 'नजदीकी स्वीकृत दुकानों से ताज़ा किराना व सब्जियाँ सीधे घर तक।' : 'Fresh groceries and daily essentials from approved stores near your location.',
            timestamp: DateTime.now().subtract(const Duration(minutes: 15)),
            isRead: welcomeRead,
            type: 'system',
          ),
          GBNotification(
            id: 'notif_fast_delivery',
            title: isHindi ? 'स्थानीय दुकान डिलीवरी सेवा' : 'Local Store Delivery',
            body: isHindi
                ? 'आपके चुने गए पते पर उपलब्ध स्थानीय दुकानों से तेज़ होम डिलीवरी उपलब्ध है।'
                : 'Doorstep delivery available from active stores serving your address.',
            timestamp: DateTime.now().subtract(const Duration(hours: 2)),
            isRead: true,
            type: 'order',
          ),
        ];
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<void> markAllNotificationsRead() async {
    notifications = notifications.map((n) => n.copyWith(isRead: true)).toList();
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      final uid = currentUser?.id ?? 'guest';
      await prefs.setBool('gb_notif_welcome_read_$uid', true);
      await apiClient.markAllNotificationsRead();
    } catch (_) {}
  }

}

class AppStateProvider extends InheritedNotifier<CustomerAppState> {
  const AppStateProvider({
    super.key,
    required CustomerAppState notifier,
    required super.child,
  }) : super(notifier: notifier);

  static CustomerAppState of(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<AppStateProvider>()!
        .notifier!;
  }
}
