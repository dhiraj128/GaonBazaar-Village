import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:design_system/design_system.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_models/shared_models.dart';
import 'package:api_client/api_client.dart';
import 'customer_session_store.dart';

class CustomerAppState extends ChangeNotifier {
  final GBApiClient apiClient;
  final CustomerSessionStore sessionStore;
  final bool skipHostProbe;

  CustomerAppState({
    GBApiClient? apiClient,
    CustomerSessionStore? sessionStore,
    this.skipHostProbe = false,
  })  : apiClient = apiClient ?? GBApiClient(),
        sessionStore = sessionStore ?? CustomerSessionStore() {
    this.apiClient.onUnauthorizedRefresh = _handleUnauthorizedRefresh;
  }

  GBUser? currentUser;
  String? authToken;
  String? refreshToken;
  Completer<bool>? _refreshCompleter;
  Future<void>? _validationInFlight;
  int _authEpoch = 0;
  bool _lastRefreshTerminallyRejected = false;
  bool isOfflineOrSyncPending = false;
  String currentLocale = 'hi'; // Default Hindi
  String preferredVoice = 'female'; // Bolo voice: 'female' or 'male'
  String boloLanguage = 'auto'; // Bolo language mode: 'auto' | 'hi' | 'en'
  Map<String, dynamic>? boloUsage;
  Map<String, dynamic>? boloCapabilities;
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
  String? _preferredNetbankingBank;
  String? _savedUpiId;
  List<SavedUpiEntry> _savedUpiIds = [];
  GBPaymentCapabilities paymentCapabilities = const GBPaymentCapabilities();
  List<GBReturnRequest> myReturns = [];

  List<GBAddress> savedAddresses = [];

  // Cart
  final Map<String, GBCartItem> _cartItems = {}; // uniqueKey -> GBCartItem
  final Map<String, GBStore> _knownStoresById = {};
  final Map<String, String> _cartStoreNames = {};
  final Map<String, double> _cartStoreLats = {};
  final Map<String, double> _cartStoreLngs = {};
  String? _activeCheckoutStoreId;
  bool isResolvingStoreLocation = false;
  Future<bool>? _resolvingStoreFuture;
  String? _resolvingStoreId;
  double platformDeliveryRadiusKm = 8.0;

  // Dynamic Launch Offer & App Config (controlled via Supabase app_config table)
  static const String _kAppConfigCacheKey = 'gb_cached_app_config_v1';
  bool launchOfferActive = false;
  String? launchOfferEndDate;
  double appPlatformFee = 5.0;
  double maxFreeDeliveryKm = 3.0;
  double firstOrderFreeMin = 99.0;
  double freeDelivery2kmMin = 199.0;
  double freeDelivery3kmMin = 299.0;
  String bannerBadge = '';
  String bannerHeadline = '';
  String bannerSubtext = '';
  final Map<String, Map<String, dynamic>> _cartSyncQuotesByStore = {};
  final Map<String, String> _cartSyncQuoteKeys = {};
  final Set<String> _cartSyncInFlight = {};
  bool? _serverIsFirstOrder;

  bool get isLaunchOfferActiveNow {
    if (!launchOfferActive) return false;
    final raw = launchOfferEndDate?.trim();
    if (raw == null || raw.isEmpty) return true;
    try {
      final nowUtc = DateTime.now().toUtc();
      if (raw.contains('T') || raw.length > 10) {
        final endDt = DateTime.parse(raw).toUtc();
        return !nowUtc.isAfter(endDt);
      }
      final parts = raw.split('-');
      if (parts.length == 3) {
        final endDate = DateTime.utc(
          int.parse(parts[0]),
          int.parse(parts[1]),
          int.parse(parts[2]),
          23,
          59,
          59,
        );
        return !nowUtc.isAfter(endDate);
      }
    } catch (_) {}
    return true;
  }

  // Categories & cached browse catalog (shared across HomeTab & CategoriesTab, disk-backed SWR)
  static const String _kHomeFeedCacheKey = 'gb_cached_home_feed_v1';
  static const String _kCategoriesCacheKey = 'gb_cached_categories_v1';
  List<GBCategory> categories = [];
  List<GBStore> browseStores = [];
  Map<String, List<GBProduct>> browseProductsByStore = {};
  String? _browseAddressKey;
  double? lastResolvedLatitude;
  double? lastResolvedLongitude;
  bool lastBrowseFetchSucceeded = false;
  bool hasCompletedBrowseFetch = false;
  DateTime? _lastBrowseFetchAt;
  DateTime? _lastCategoriesFetchAt;
  bool isLoadingBrowseCatalog = false;
  Future<void>? _browseCatalogInFlight;
  Future<void>? _categoriesFetchInFlight;

  // Orders
  List<GBOrder> myOrders = [];
  List<Map<String, dynamic>> pendingVerificationOrders = [];
  bool isLoadingOrders = false;
  DateTime? _lastOrdersFetchAt;
  Future<void>? _ordersFetchInFlight;
  List<GBOrder> get orders => myOrders;

  bool isOrderConfirmedForDisplay(GBOrder order) {
    final pm = order.paymentMethod.trim().toUpperCase();
    if (pm == 'COD') return true;
    final ps = order.paymentStatus.trim().toUpperCase();
    return ps == 'PAID' || ps == 'REFUNDED' || ps == 'PARTIALLY_REFUNDED';
  }

  // Notifications (Part 1 & Part 2.2)
  static const MethodChannel _custNotifChannel =
      MethodChannel('com.gaonbazaar.customer/notifications');
  static const String _custShownNotifKey = 'gb_customer_shown_notif_ids';
  static const String _custSeededNotifKey = 'gb_customer_notif_seeded';
  List<GBNotification> notifications = [];
  int get unreadNotificationCount => notifications.where((n) => !n.isRead).length;
  final Set<String> _shownSystemNotifIds = <String>{};
  bool _notifBaselineSeeded = false;
  bool _notifPermissionRequested = false;
  String? lastAddressError;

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
  String? get preferredNetbankingBank => _preferredNetbankingBank ?? currentUser?.preferredNetbankingBank;
  String? get savedUpiId => _savedUpiId ?? currentUser?.savedUpiId;
  List<SavedUpiEntry> get savedUpiIds =>
      _savedUpiIds.isNotEmpty ? _savedUpiIds : (currentUser?.savedUpiIds ?? const []);

  List<GBCartItem> get cartItems => _cartItems.values.toList();
  int get cartCount => _cartItems.values.fold(0, (sum, i) => sum + i.quantity);

  List<String> get cartStoreIds {
    final ids = <String>[];
    for (final item in _cartItems.values) {
      final sid = item.product.storeId.trim();
      if (sid.isNotEmpty && !ids.contains(sid)) {
        ids.add(sid);
      }
    }
    return ids;
  }

  String? get activeCheckoutStoreId {
    final ids = cartStoreIds;
    if (ids.isEmpty) return null;
    if (_activeCheckoutStoreId != null && ids.contains(_activeCheckoutStoreId)) {
      return _activeCheckoutStoreId;
    }
    return ids.first;
  }

  void setActiveCheckoutStoreId(String? storeId) {
    if (storeId == null || storeId.trim().isEmpty) return;
    _activeCheckoutStoreId = storeId.trim();
    notifyListeners();
  }

  String? get currentCartStoreId => activeCheckoutStoreId;
  set currentCartStoreId(String? v) => _activeCheckoutStoreId = v;

  String? get currentCartStoreName {
    final sid = activeCheckoutStoreId;
    if (sid == null) return null;
    return storeNameForStore(sid);
  }

  set currentCartStoreName(String? v) {
    final sid = activeCheckoutStoreId;
    if (sid != null && v != null) {
      _cartStoreNames[sid] = v;
    }
  }

  double? get _cartStoreLat =>
      activeCheckoutStoreId != null ? _cartStoreLats[activeCheckoutStoreId!] : null;
  double? get _cartStoreLng =>
      activeCheckoutStoreId != null ? _cartStoreLngs[activeCheckoutStoreId!] : null;

  List<GBCartItem> itemsForStore(String storeId) =>
      _cartItems.values.where((i) => i.product.storeId == storeId).toList();

  Map<String, List<GBCartItem>> get cartItemsGroupedByStore {
    final grouped = <String, List<GBCartItem>>{};
    for (final sid in cartStoreIds) {
      grouped[sid] = itemsForStore(sid);
    }
    return grouped;
  }

  String storeNameForStore(String storeId) {
    final direct = _cartStoreNames[storeId];
    if (direct != null && direct.trim().isNotEmpty) return direct;
    final cached = _knownStoresById[storeId];
    if (cached != null && cached.shopName.trim().isNotEmpty) return cached.shopName;
    return 'Local Store';
  }

  double subtotalForStore(String storeId) =>
      itemsForStore(storeId).fold(0.0, (sum, i) => sum + i.totalPrice);

  double? distanceKmForStore(String storeId) {
    if (!hasConfirmedAddress) return null;
    final lat = _cartStoreLats[storeId] ?? _knownStoresById[storeId]?.latitude;
    final lng = _cartStoreLngs[storeId] ?? _knownStoresById[storeId]?.longitude;
    if (!hasValidCoordinates(lat, lng)) return null;
    return tryCalculateHaversineKm(
      lat,
      lng,
      selectedAddress.latitude,
      selectedAddress.longitude,
    );
  }

  bool hasValidDistanceForStore(String storeId) => distanceKmForStore(storeId) != null;

  int? estimatedDeliveryMinutesForStore(String storeId) =>
      estimateDeliveryMinutes(distanceKmForStore(storeId), includePrepBuffer: true);

  double baseDeliveryFeeForStore(String storeId) {
    if (itemsForStore(storeId).isEmpty) return 0.0;
    final dist = distanceKmForStore(storeId);
    if (dist == null) return 0.0;
    if (dist <= 0.5) return 5.0;
    if (dist <= 1.0) return 10.0;
    if (dist <= 2.0) return 15.0;
    if (dist <= 4.0) return 20.0;
    if (dist <= 6.0) return 25.0;
    return 35.0;
  }

  String _quoteSignatureForStore(String storeId) {
    final items = itemsForStore(storeId);
    final subtotal = subtotalForStore(storeId).toStringAsFixed(2);
    final lat = hasConfirmedAddress ? selectedAddress.latitude.toStringAsFixed(4) : 'none';
    final lng = hasConfirmedAddress ? selectedAddress.longitude.toStringAsFixed(4) : 'none';
    final itemSig = items.map((i) => '${i.product.id}:${i.quantity}').join(',');
    return '$storeId|$subtotal|$lat,$lng|$itemSig|${isLaunchOfferActiveNow ? 1 : 0}|$appPlatformFee';
  }

  bool isFirstOrderForStore(String storeId) {
    final quote = _cartSyncQuotesByStore[storeId];
    if (quote != null && _cartSyncQuoteKeys[storeId] == _quoteSignatureForStore(storeId)) {
      final serverFirst = quote['is_first_order'];
      if (serverFirst is bool) return serverFirst;
    }
    if (_serverIsFirstOrder != null) return _serverIsFirstOrder!;
    return !myOrders.any(isOrderConfirmedForDisplay);
  }

  ({
    double deliveryFee,
    double originalDeliveryFee,
    String? offerTag,
    double? freeDeliveryThreshold,
    bool isFirstOrder,
  }) evaluateDeliveryOfferForStore(String storeId) {
    final items = itemsForStore(storeId);
    if (items.isEmpty) {
      return (
        deliveryFee: 0.0,
        originalDeliveryFee: 0.0,
        offerTag: null,
        freeDeliveryThreshold: null,
        isFirstOrder: false,
      );
    }
    final dist = distanceKmForStore(storeId);
    final baseFee = baseDeliveryFeeForStore(storeId);
    if (dist == null) {
      return (
        deliveryFee: 0.0,
        originalDeliveryFee: 0.0,
        offerTag: null,
        freeDeliveryThreshold: null,
        isFirstOrder: isFirstOrderForStore(storeId),
      );
    }
    final quote = _cartSyncQuotesByStore[storeId];
    if (quote != null &&
        _cartSyncQuoteKeys[storeId] == _quoteSignatureForStore(storeId) &&
        quote['delivery_fee'] != null) {
      return (
        deliveryFee: (quote['delivery_fee'] as num).toDouble(),
        originalDeliveryFee: ((quote['original_delivery_fee'] ?? baseFee) as num).toDouble(),
        offerTag: quote['offer_tag']?.toString(),
        freeDeliveryThreshold: (quote['free_delivery_threshold'] as num?)?.toDouble(),
        isFirstOrder: quote['is_first_order'] is bool ? quote['is_first_order'] as bool : isFirstOrderForStore(storeId),
      );
    }
    final subtotal = subtotalForStore(storeId);
    final isFirst = isFirstOrderForStore(storeId);
    if (!isLaunchOfferActiveNow || dist > maxFreeDeliveryKm) {
      return (
        deliveryFee: baseFee,
        originalDeliveryFee: baseFee,
        offerTag: null,
        freeDeliveryThreshold: null,
        isFirstOrder: isFirst,
      );
    }
    final double threshold = isFirst
        ? firstOrderFreeMin
        : (dist <= 2.0 ? freeDelivery2kmMin : freeDelivery3kmMin);
    if (isFirst && subtotal >= firstOrderFreeMin) {
      return (
        deliveryFee: 0.0,
        originalDeliveryFee: baseFee,
        offerTag: 'FIRST_ORDER_FREE',
        freeDeliveryThreshold: threshold,
        isFirstOrder: true,
      );
    }
    if (!isFirst && dist <= 2.0 && subtotal >= freeDelivery2kmMin) {
      return (
        deliveryFee: 0.0,
        originalDeliveryFee: baseFee,
        offerTag: 'LAUNCH_FREE_2KM',
        freeDeliveryThreshold: threshold,
        isFirstOrder: false,
      );
    }
    if (!isFirst && dist > 2.0 && dist <= maxFreeDeliveryKm && subtotal >= freeDelivery3kmMin) {
      return (
        deliveryFee: 0.0,
        originalDeliveryFee: baseFee,
        offerTag: 'LAUNCH_FREE_3KM',
        freeDeliveryThreshold: threshold,
        isFirstOrder: false,
      );
    }
    return (
      deliveryFee: baseFee,
      originalDeliveryFee: baseFee,
      offerTag: null,
      freeDeliveryThreshold: threshold,
      isFirstOrder: isFirst,
    );
  }

  double deliveryFeeForStore(String storeId) =>
      evaluateDeliveryOfferForStore(storeId).deliveryFee;

  double originalDeliveryFeeForStore(String storeId) =>
      evaluateDeliveryOfferForStore(storeId).originalDeliveryFee;

  String? offerTagForStore(String storeId) =>
      evaluateDeliveryOfferForStore(storeId).offerTag;

  double? freeDeliveryThresholdForStore(String storeId) =>
      evaluateDeliveryOfferForStore(storeId).freeDeliveryThreshold;

  double deliveryRadiusKmForStore(String storeId) {
    final cached = _knownStoresById[storeId];
    if (cached != null && cached.deliveryRadiusKm > 0) {
      return cached.deliveryRadiusKm;
    }
    return platformDeliveryRadiusKm;
  }

  bool canCheckoutStore(String storeId) {
    final dist = distanceKmForStore(storeId);
    return itemsForStore(storeId).isNotEmpty &&
        hasConfirmedAddress &&
        dist != null &&
        dist <= deliveryRadiusKmForStore(storeId);
  }

  double totalForStore(String storeId) {
    if (itemsForStore(storeId).isEmpty) return 0.0;
    return subtotalForStore(storeId) + deliveryFeeForStore(storeId) + appPlatformFee;
  }

  double get combinedCartSubtotal =>
      _cartItems.values.fold(0.0, (sum, i) => sum + i.totalPrice);

  double get combinedCartTotal =>
      cartStoreIds.fold(0.0, (sum, sid) => sum + totalForStore(sid));

  bool get hasValidCombinedCartDistances =>
      cartStoreIds.isNotEmpty && cartStoreIds.every(hasValidDistanceForStore);

  List<GBCartItem> get activeCheckoutItems {
    final sid = activeCheckoutStoreId;
    if (sid == null) return const [];
    return itemsForStore(sid);
  }

  double get cartSubtotal => activeCheckoutStoreId != null
      ? subtotalForStore(activeCheckoutStoreId!)
      : 0.0;

  double? get cartStoreLatitude => _cartStoreLat;
  double? get cartStoreLongitude => _cartStoreLng;

  double? get cartDistanceKm => activeCheckoutStoreId != null
      ? distanceKmForStore(activeCheckoutStoreId!)
      : null;

  bool get hasValidCartDistance => cartDistanceKm != null;

  int? get estimatedCartDeliveryMinutes =>
      estimateDeliveryMinutes(cartDistanceKm, includePrepBuffer: true);

  double get cartDeliveryFee => activeCheckoutStoreId != null
      ? deliveryFeeForStore(activeCheckoutStoreId!)
      : 0.0;

  double get cartOriginalDeliveryFee => activeCheckoutStoreId != null
      ? originalDeliveryFeeForStore(activeCheckoutStoreId!)
      : 0.0;

  String? get cartOfferTag => activeCheckoutStoreId != null
      ? offerTagForStore(activeCheckoutStoreId!)
      : null;

  double? get cartDeliveryFeeOrNull {
    if (activeCheckoutItems.isEmpty || !hasValidCartDistance) return null;
    return cartDeliveryFee;
  }
  double get cartPlatformFee => activeCheckoutItems.isEmpty ? 0.0 : appPlatformFee;
  double cartCodFee({required bool isCod}) =>
      (activeCheckoutItems.isEmpty || !isCod) ? 0.0 : 10.0; // Strict ₹10 COD handling fee
  double get cartTotal =>
      activeCheckoutItems.isEmpty ? 0.0 : cartSubtotal + cartDeliveryFee + cartPlatformFee;
  double? get cartTotalOrNull =>
      (activeCheckoutItems.isEmpty || !hasValidCartDistance) ? null : cartTotal;
  double cartTotalForPayment({required bool isCod}) =>
      activeCheckoutItems.isEmpty ? 0.0 : cartTotal + cartCodFee(isCod: isCod);
  double get activeCartDeliveryRadiusKm {
    final storeId = currentCartStoreId;
    if (storeId != null) {
      return deliveryRadiusKmForStore(storeId);
    }
    return platformDeliveryRadiusKm;
  }

  bool get canCheckoutWithCalculatedFee =>
      activeCheckoutItems.isNotEmpty &&
      hasConfirmedAddress &&
      hasValidCartDistance &&
      (cartDistanceKm ?? 999.0) <= activeCartDeliveryRadiusKm;

  int getItemQuantity(String productId) {
    return _cartItems.values
        .where((i) => i.product.id == productId)
        .fold(0, (sum, i) => sum + i.quantity);
  }

  int getVariantQuantity(String productId, String? variantId) {
    return _cartItems.values
        .where((i) => i.product.id == productId && i.selectedVariant?.id == variantId)
        .fold(0, (sum, i) => sum + i.quantity);
  }

  int getConfiguredCartQuantity(
    String productId,
    String? variantId,
    List<Map<String, dynamic>> addons,
  ) {
    final varKey = variantId ?? 'base';
    final addonKey = addons.isEmpty
        ? ''
        : (addons.map((a) => (a['name'] ?? '').toString().trim()).toList()..sort()).join('|');
    final exactKey = '${productId}__${varKey}__$addonKey';
    return _cartItems[exactKey]?.quantity ?? 0;
  }

  /// Initialize local session/preferences immediately so SplashScreen sees saved login even when Render cold-starts,
  /// then validate/refresh expired tokens gracefully without destroying valid offline sessions.
  Future<void> init() async {
    GBProductImage.mediaBaseHost = apiClient.baseUrl.replaceAll('/api/v1', '');
    try {
      final prefs = await SharedPreferences.getInstance();

      // 1. Load Locale & Preferred Voice immediately
      final savedLang = prefs.getString('gb_app_locale');
      if (savedLang != null && (savedLang == 'hi' || savedLang == 'en')) {
        currentLocale = savedLang;
        hasSavedLocale = true;
      }
      final savedVoice = prefs.getString('gb_preferred_voice');
      if (savedVoice == 'male' || savedVoice == 'female') {
        preferredVoice = savedVoice!;
      }
      final savedBoloLang = prefs.getString('gb_bolo_language');
      if (savedBoloLang == 'auto' || savedBoloLang == 'hi' || savedBoloLang == 'en') {
        boloLanguage = savedBoloLang!;
      }
      apiClient.setLanguage(currentLocale);

      // 2. Load Theme (Explicit Light or Dark)
      final savedTheme = prefs.getString('gb_app_theme');
      if (savedTheme == 'dark') {
        themeMode = ThemeMode.dark;
      } else {
        themeMode = ThemeMode.light;
      }

      // 3. Load Auth Tokens securely (migrating any legacy SharedPreferences tokens non-destructively)
      final tokens = await sessionStore.readTokens();
      final token = tokens.accessToken;
      final storedRefresh = tokens.refreshToken;
      final userJson = prefs.getString('gb_user_data');
      if ((token != null && token.isNotEmpty) || (storedRefresh != null && storedRefresh.isNotEmpty)) {
        authToken = token;
        refreshToken = storedRefresh;
        if (token != null && token.isNotEmpty) {
          apiClient.setAuthToken(token);
        }
        if (userJson != null && userJson.isNotEmpty) {
          try {
            currentUser = GBUser.fromJson(jsonDecode(userJson) as Map<String, dynamic>);
            _savedUpiId = currentUser?.savedUpiId ?? prefs.getString('gb_saved_upi_${currentUser!.id}');
            _savedUpiIds = List<SavedUpiEntry>.from(currentUser?.savedUpiIds ?? const []);
            _preferredNetbankingBank =
                currentUser?.preferredNetbankingBank ?? prefs.getString('gb_pref_bank_${currentUser!.id}');
            _preferredPaymentMethod = _sanitizePreferredMethod(
              currentUser?.preferredPaymentMethod ?? prefs.getString('gb_pref_pay_${currentUser!.id}'),
              upiId: _savedUpiId,
              upiList: _savedUpiIds,
            );
          } catch (_) {
            currentUser = null;
          }
        }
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
      _restoreHomeCacheFromPrefs(prefs);
      _restoreAppConfigFromPrefs(prefs);

      // 5. Within Splash window, recover expired access token or verify session if possible
      //    without ever blocking past 2.4s or deleting offline sessions.
      if ((authToken != null && authToken!.isNotEmpty) || (refreshToken != null && refreshToken!.isNotEmpty)) {
        await _validateAndHydrateSession().timeout(
          const Duration(milliseconds: 2400),
          onTimeout: () {
            isOfflineOrSyncPending = true;
          },
        );
      }
    } catch (_) {
      // Graceful fallback preserving loaded session
    } finally {
      isInitialized = true;
      notifyListeners();
    }

    // 6. Non-blocking host warm-up and parallel remote sync (never blocks Splash or OTP on weak 4G)
    if (!skipHostProbe) {
      apiClient.probeAndSelectHost().then((_) {
        GBProductImage.mediaBaseHost = apiClient.baseUrl.replaceAll('/api/v1', '');
        if ((authToken != null && authToken!.isNotEmpty) ||
            (refreshToken != null && refreshToken!.isNotEmpty)) {
          _validateAndHydrateSession();
        }
      }).catchError((_) {});
    }
    try {
      GBProductImage.mediaBaseHost = apiClient.baseUrl.replaceAll('/api/v1', '');
      fetchCategories();
      fetchDeliveryConfig();
      fetchAppConfig();
      fetchPaymentCapabilities();
      if (_cartItems.isNotEmpty && !hasValidCoordinates(_cartStoreLat, _cartStoreLng)) {
        resolveCartStoreCoordinates();
      }
      if (authToken != null && currentUser != null) {
        fetchOrders();
        fetchAddresses();
        fetchNotifications();
      }
    } catch (_) {}
  }

  Future<bool> _handleUnauthorizedRefresh() async {
    final (refreshed, terminal) = await _tryRefreshTokens();
    if (!refreshed && terminal) {
      await expireSessionForReauth();
    }
    return refreshed;
  }

  /// Single-flight token refresh & rotation. Distinguishes terminal session revocation (401/403/404)
  /// from transient network failures / Render cold starts so offline launches never log users out.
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

    final epoch = _authEpoch;
    final completer = Completer<bool>();
    _refreshCompleter = completer;
    var terminal = false;
    var ok = false;

    try {
      final res = await apiClient.refreshSessionToken(currentRefresh);
      if (epoch != _authEpoch) {
        return (false, false);
      }
      if (res.isSuccess && res.data != null) {
        final data = res.data!;
        final newAccess = (data['access_token'] ?? '').toString().trim();
        final newRefresh = (data['refresh_token'] ?? currentRefresh).toString().trim();
        if (newAccess.isNotEmpty) {
          authToken = newAccess;
          refreshToken = newRefresh.isNotEmpty ? newRefresh : currentRefresh;
          apiClient.setAuthToken(newAccess);
          _lastRefreshTerminallyRejected = false;
          isOfflineOrSyncPending = false;
          if (data['user'] is Map<String, dynamic>) {
            currentUser = GBUser.fromJson(data['user'] as Map<String, dynamic>);
            _savedUpiId = currentUser?.savedUpiId ?? _savedUpiId;
            _savedUpiIds = currentUser?.savedUpiIds.isNotEmpty == true
                ? List<SavedUpiEntry>.from(currentUser!.savedUpiIds)
                : _savedUpiIds;
          }
          await sessionStore.saveTokens(accessToken: newAccess, refreshToken: refreshToken);
          if (epoch != _authEpoch) {
            return (false, false);
          }
          try {
            if (currentUser != null) {
              final prefs = await SharedPreferences.getInstance();
              await prefs.setString('gb_user_data', jsonEncode(currentUser!.toJson()));
            }
          } catch (_) {}
          if (epoch != _authEpoch) {
            return (false, false);
          }
          notifyListeners();
          ok = true;
        }
      } else if (res.statusCode == 401 || res.statusCode == 403) {
        _lastRefreshTerminallyRejected = true;
        terminal = true;
      } else {
        isOfflineOrSyncPending = true;
        notifyListeners();
      }
    } catch (_) {
      if (epoch == _authEpoch) {
        isOfflineOrSyncPending = true;
        notifyListeners();
      }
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
    final epoch = _authEpoch;
    final hasAccess = (authToken ?? '').trim().isNotEmpty;
    final hasRefresh = (refreshToken ?? '').trim().isNotEmpty;
    if (!hasAccess && !hasRefresh) {
      return;
    }

    _lastRefreshTerminallyRejected = false;

    if (!hasAccess && hasRefresh) {
      final (refreshed, terminal) = await _tryRefreshTokens();
      if (epoch != _authEpoch) return;
      if (!refreshed) {
        if (terminal) {
          await expireSessionForReauth();
        }
        return;
      }
    }

    var meRes = await apiClient.getCurrentUser();
    if (epoch != _authEpoch) return;
    if (meRes.statusCode == 401 || meRes.statusCode == 403) {
      if (_lastRefreshTerminallyRejected) {
        await expireSessionForReauth();
        return;
      }
      final (refreshed, terminal) = await _tryRefreshTokens();
      if (epoch != _authEpoch) return;
      if (refreshed) {
        meRes = await apiClient.getCurrentUser();
        if (epoch != _authEpoch) return;
      } else {
        if (terminal) {
          await expireSessionForReauth();
        }
        return;
      }
    }

    if (meRes.statusCode == 401 || meRes.statusCode == 403) {
      await expireSessionForReauth();
      return;
    }

    if (meRes.isSuccess && meRes.data != null) {
      if (!meRes.data!.isActive) {
        await expireSessionForReauth();
        return;
      }
      currentUser = meRes.data;
      if (currentUser?.preferredVoice == 'male' || currentUser?.preferredVoice == 'female') {
        preferredVoice = currentUser!.preferredVoice;
      }
      isOfflineOrSyncPending = false;
      notifyListeners();
      try {
        final prefs = await SharedPreferences.getInstance();
        if (epoch != _authEpoch) return;
        await prefs.setString('gb_user_data', jsonEncode(currentUser!.toJson()));
      } catch (_) {}
      return;
    }

    // Network outage / Render cold start / 5xx: preserve existing saved session and allow retry
    isOfflineOrSyncPending = true;
    notifyListeners();
  }

  Future<void> refreshSessionIfNeeded() async {
    await _validateAndHydrateSession();
    if (authToken != null && currentUser != null && !isOfflineOrSyncPending) {
      fetchOrders();
      fetchAddresses();
      fetchCustomerPaymentPreferences();
      fetchNotifications();
    }
  }

  Future<void> setPreferredVoice(String voice) async {
    final clean = voice.trim().toLowerCase() == 'male' ? 'male' : 'female';
    preferredVoice = clean;
    if (currentUser != null) {
      currentUser = currentUser!.copyWith(preferredVoice: clean);
    }
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('gb_preferred_voice', clean);
    } catch (_) {}
    if ((authToken ?? '').trim().isNotEmpty) {
      try {
        await apiClient.updateAssistantVoicePreference(clean);
      } catch (_) {}
    }
  }

  Future<void> setBoloLanguage(String lang) async {
    final norm = lang.trim().toLowerCase();
    final clean = (norm == 'hi' || norm == 'en') ? norm : 'auto';
    boloLanguage = clean;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('gb_bolo_language', clean);
    } catch (_) {}
  }

  Future<void> refreshBoloUsage() async {
    if ((authToken ?? '').trim().isEmpty) return;
    try {
      final res = await apiClient.getAssistantUsage();
      if (res.isSuccess && res.data != null) {
        final data = res.data!;
        if (data['usage'] is Map<String, dynamic>) {
          boloUsage = Map<String, dynamic>.from(data['usage'] as Map);
        }
        if (data['capabilities'] is Map) {
          boloCapabilities = Map<String, dynamic>.from(data['capabilities'] as Map);
        }
        final v = data['preferred_voice']?.toString();
        if (v == 'male' || v == 'female') {
          preferredVoice = v!;
        }
        notifyListeners();
      }
    } catch (_) {}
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
    fetchNotifications();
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
    const allowed = {
      'COD',
      'ONLINE',
      'UPI',
      'UPI_GPAY',
      'UPI_PHONEPE',
      'UPI_PAYTM',
      'UPI_OTHER',
      'UPI_STANDARD',
      'CARD',
      'DEBIT_CARD',
      'CREDIT_CARD',
      'NETBANKING',
      'EMI',
      'CARDLESS_EMI',
    };
    if (allowed.contains(norm) || norm.startsWith('UPI_')) {
      return norm;
    }
    final hasUpi = (upiList != null && upiList.isNotEmpty) ||
        (upiId != null && upiId.trim().isNotEmpty);
    return hasUpi ? 'UPI_STANDARD' : null;
  }

  Future<void> setAuth(GBUser user, String token, {String? refreshToken}) async {
    _authEpoch++;
    final prevUserId = currentUser?.id;
    final switchedUser = prevUserId != null && prevUserId.isNotEmpty && prevUserId != user.id;
    currentUser = user;
    authToken = token;
    if (refreshToken != null && refreshToken.trim().isNotEmpty) {
      this.refreshToken = refreshToken.trim();
    }
    isOfflineOrSyncPending = false;
    _lastRefreshTerminallyRejected = false;
    _savedUpiId = user.savedUpiId;
    _savedUpiIds = List<SavedUpiEntry>.from(user.savedUpiIds);
    _preferredNetbankingBank = user.preferredNetbankingBank;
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

    await sessionStore.saveTokens(accessToken: token, refreshToken: this.refreshToken);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('gb_user_data', jsonEncode(user.toJson()));
      if (switchedUser) {
        await prefs.remove('gb_selected_address');
      }
      _savedUpiId ??= prefs.getString('gb_saved_upi_${user.id}');
      _preferredNetbankingBank ??= prefs.getString('gb_pref_bank_${user.id}');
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
    fetchPaymentCapabilities();
    fetchNotifications();
  }

  Future<void> logout({bool notifyBackend = true}) async {
    _authEpoch++;
    final oldRefresh = refreshToken;
    final prevUserId = currentUser?.id;
    if (notifyBackend && authToken != null) {
      apiClient
          .logoutSession(refreshToken: oldRefresh)
          .catchError((_) => ApiResponse<bool>(isSuccess: false, statusCode: 500));
    }
    currentUser = null;
    authToken = null;
    refreshToken = null;
    isOfflineOrSyncPending = false;
    _lastRefreshTerminallyRejected = false;
    _preferredPaymentMethod = null;
    _preferredNetbankingBank = null;
    _savedUpiId = null;
    _savedUpiIds = [];
    myReturns = [];
    selectedAddress = _emptyAddress();
    apiClient.clearAuthToken();
    _cartItems.clear();
    _cartStoreNames.clear();
    _cartStoreLats.clear();
    _cartStoreLngs.clear();
    _activeCheckoutStoreId = null;
    myOrders.clear();
    pendingVerificationOrders.clear();
    savedAddresses.clear();
    notifications.clear();
    _shownSystemNotifIds.clear();
    _notifBaselineSeeded = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_custShownNotifKey);
      await prefs.remove(_custSeededNotifKey);
    } catch (_) {}
    browseStores = [];
    browseProductsByStore = {};
    _browseAddressKey = null;
    lastResolvedLatitude = null;
    lastResolvedLongitude = null;
    lastBrowseFetchSucceeded = false;
    hasCompletedBrowseFetch = false;
    notifyListeners();

    await sessionStore.clearTokens();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('gb_user_data');
      await prefs.remove('gb_selected_address');
      await prefs.remove('gb_saved_addresses');
      await prefs.remove('gb_cart_v1');
      if (prevUserId != null && prevUserId.isNotEmpty) {
        await prefs.remove('gb_pref_bank_$prevUserId');
        await prefs.remove('gb_pref_pay_$prevUserId');
        await prefs.remove('gb_saved_upi_$prevUserId');
      }
    } catch (_) {}
  }

  Future<Map<String, dynamic>> deactivateAccount({String? reason}) async {
    if (authToken == null) {
      await logout(notifyBackend: false);
      return {'success': true};
    }
    final res = await apiClient.deactivateAccount(reason: reason);
    if (res.isSuccess) {
      final data = res.data ?? <String, dynamic>{};
      await logout(notifyBackend: false);
      return {
        'success': true,
        'message': data['message']?.toString(),
        'deactivated_at': data['deactivated_at']?.toString(),
      };
    } else {
      return {
        'success': false,
        'message': res.errorMessage ??
            (isHindi ? 'अकाउंट कुछ समय के लिए बंद नहीं हो सका' : 'Failed to deactivate account'),
      };
    }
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
        await prefs.remove('gb_user_data');
        await prefs.remove('gb_selected_address');
      } catch (_) {}
      await logout(notifyBackend: false);
      return {'success': true};
    } else {
      return {
        'success': false,
        'message': res.errorMessage ??
            (isHindi ? 'अकाउंट हटाने में दिक्कत आई' : 'Failed to delete account'),
      };
    }
  }

  Future<void> expireSessionForReauth() async {
    _authEpoch++;
    if (authToken == null && refreshToken == null && currentUser == null) return;
    currentUser = null;
    authToken = null;
    refreshToken = null;
    isOfflineOrSyncPending = false;
    apiClient.clearAuthToken();
    myOrders.clear();
    pendingVerificationOrders.clear();
    notifyListeners();
    await sessionStore.clearTokens();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('gb_user_data');
    } catch (_) {}
  }

  Future<void> fetchProfile() async {
    if ((authToken ?? '').trim().isEmpty && (refreshToken ?? '').trim().isEmpty) return;
    await _validateAndHydrateSession();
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

  Future<void> fetchOrders({bool force = false}) async {
    if (authToken == null) return;
    if (_ordersFetchInFlight != null) return _ordersFetchInFlight!;
    if (!force &&
        _lastOrdersFetchAt != null &&
        myOrders.isNotEmpty &&
        DateTime.now().difference(_lastOrdersFetchAt!) < const Duration(seconds: 15)) {
      return;
    }

    late final Future<void> runFuture;
    runFuture = () async {
      final showBlocking = myOrders.isEmpty;
      if (showBlocking) {
        isLoadingOrders = true;
        notifyListeners();
      }
      try {
        final res = await apiClient.getCustomerOrders();
        if (res.isSuccess && res.data != null) {
          myOrders = res.data!.where(isOrderConfirmedForDisplay).toList();
          _lastOrdersFetchAt = DateTime.now();
        }
      } finally {
        isLoadingOrders = false;
        if (identical(_ordersFetchInFlight, runFuture)) {
          _ordersFetchInFlight = null;
        }
        notifyListeners();
      }
    }();
    _ordersFetchInFlight = runFuture;
    return runFuture;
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
        _browseAddressKey = null;
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('gb_saved_addresses', jsonEncode(const []));
          await prefs.remove('gb_selected_address');
        } catch (_) {}
      }
      if (_cartItems.isNotEmpty && !hasValidCoordinates(_cartStoreLat, _cartStoreLng)) {
        resolveCartStoreCoordinates();
      }
      notifyListeners();
    }
  }

  Future<void> fetchPaymentCapabilities({bool forceRefresh = false}) async {
    final res = await apiClient.getPaymentCapabilities(forceRefresh: forceRefresh);
    if (res.isSuccess && res.data != null) {
      paymentCapabilities = res.data!;
      notifyListeners();
    }
  }

  Future<void> fetchMyReturns() async {
    if (authToken == null) return;
    final res = await apiClient.getMyReturns();
    if (res.isSuccess && res.data != null) {
      myReturns = res.data!;
      notifyListeners();
    }
  }

  Future<Map<String, dynamic>?> fetchCustomerPaymentPreferences() async {
    if (authToken == null) return null;
    final res = await apiClient.getCustomerPaymentPreferences();
    if (res.isSuccess && res.data != null) {
      final d = res.data!;
      _savedUpiId = d['saved_upi_id'] as String?;
      _preferredNetbankingBank = d['preferred_netbanking_bank'] as String?;
      final rawUpis = d['saved_upi_ids'];
      if (rawUpis is List) {
        _savedUpiIds = rawUpis
            .whereType<Map>()
            .map((e) => SavedUpiEntry.fromJson(Map<String, dynamic>.from(e)))
            .toList();
      }
      if (d.containsKey('cards_enabled') || d.containsKey('supported_methods')) {
        paymentCapabilities = GBPaymentCapabilities.fromJson({
          ...d,
          'online_enabled': d['online_gateway_configured'] ?? paymentCapabilities.onlineEnabled,
        });
      }
      _preferredPaymentMethod = _sanitizePreferredMethod(
        d['preferred_payment_method'] as String?,
        upiId: _savedUpiId,
        upiList: _savedUpiIds,
      );
      if (currentUser != null) {
        currentUser = currentUser!.copyWith(
          preferredPaymentMethod: _preferredPaymentMethod,
          clearPreferredPaymentMethod: _preferredPaymentMethod == null,
          preferredNetbankingBank: _preferredNetbankingBank,
          clearPreferredNetbankingBank: _preferredNetbankingBank == null,
          savedUpiId: _savedUpiId,
          clearSavedUpiId: _savedUpiId == null,
          savedUpiIds: _savedUpiIds,
        );
        try {
          final prefs = await SharedPreferences.getInstance();
          if (_preferredPaymentMethod != null) {
            await prefs.setString('gb_pref_pay_${currentUser!.id}', _preferredPaymentMethod!);
          } else {
            await prefs.remove('gb_pref_pay_${currentUser!.id}');
          }
          if (_preferredNetbankingBank != null) {
            await prefs.setString('gb_pref_bank_${currentUser!.id}', _preferredNetbankingBank!);
          } else {
            await prefs.remove('gb_pref_bank_${currentUser!.id}');
          }
          if (_savedUpiId != null) {
            await prefs.setString('gb_saved_upi_${currentUser!.id}', _savedUpiId!);
          } else {
            await prefs.remove('gb_saved_upi_${currentUser!.id}');
          }
        } catch (_) {}
      }
      notifyListeners();
      return d;
    }
    return null;
  }

  Future<bool> updateCustomerPaymentPreferences({
    String? preferredMethod,
    String? preferredNetbankingBank,
    String? savedUpiId,
    List<Map<String, dynamic>>? savedUpiIds,
  }) async {
    if (preferredMethod != null) {
      _preferredPaymentMethod = preferredMethod.isEmpty ? null : preferredMethod;
    }
    if (preferredNetbankingBank != null) {
      _preferredNetbankingBank = preferredNetbankingBank.isEmpty ? null : preferredNetbankingBank;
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
        if (preferredNetbankingBank != null) {
          if (preferredNetbankingBank.isEmpty) {
            await prefs.remove('gb_pref_bank_${currentUser!.id}');
          } else {
            await prefs.setString('gb_pref_bank_${currentUser!.id}', preferredNetbankingBank);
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
      preferredNetbankingBank: preferredNetbankingBank,
      savedUpiId: savedUpiId,
      savedUpiIds: savedUpiIds,
    );
    if (res.isSuccess && res.data != null) {
      final d = res.data!;
      _preferredPaymentMethod = d['preferred_payment_method'] as String?;
      _preferredNetbankingBank = d['preferred_netbanking_bank'] as String?;
      _savedUpiId = d['saved_upi_id'] as String?;
      final rawUpis = d['saved_upi_ids'];
      if (rawUpis is List) {
        _savedUpiIds = rawUpis
            .whereType<Map>()
            .map((e) => SavedUpiEntry.fromJson(Map<String, dynamic>.from(e)))
            .toList();
      }
      if (currentUser != null) {
        currentUser = currentUser!.copyWith(
          preferredPaymentMethod: _preferredPaymentMethod,
          clearPreferredPaymentMethod: _preferredPaymentMethod == null,
          preferredNetbankingBank: _preferredNetbankingBank,
          clearPreferredNetbankingBank: _preferredNetbankingBank == null,
          savedUpiId: _savedUpiId,
          clearSavedUpiId: _savedUpiId == null,
          savedUpiIds: _savedUpiIds,
        );
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('gb_user_data', jsonEncode(currentUser!.toJson()));
          if (_preferredPaymentMethod != null) {
            await prefs.setString('gb_pref_pay_${currentUser!.id}', _preferredPaymentMethod!);
          } else {
            await prefs.remove('gb_pref_pay_${currentUser!.id}');
          }
          if (_preferredNetbankingBank != null) {
            await prefs.setString('gb_pref_bank_${currentUser!.id}', _preferredNetbankingBank!);
          } else {
            await prefs.remove('gb_pref_bank_${currentUser!.id}');
          }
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
    lastAddressError = null;
    final res = await apiClient.deleteAddress(addressId);
    if (res.isSuccess) {
      savedAddresses = savedAddresses.where((a) => a.id != addressId).toList();
      if (selectedAddress.id == addressId) {
        selectedAddress = savedAddresses.isNotEmpty
            ? savedAddresses.firstWhere(
                (a) => a.isDefault,
                orElse: () => savedAddresses.first,
              )
            : _emptyAddress();
        _browseAddressKey = null;
      }
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('gb_saved_addresses', jsonEncode(savedAddresses.map((e) => e.toJson()).toList()));
        if (selectedAddress.id != 'addr_unset') {
          await prefs.setString('gb_selected_address', jsonEncode(selectedAddress.toJson()));
        } else {
          await prefs.remove('gb_selected_address');
        }
      } catch (_) {}
      notifyListeners();
      await fetchAddresses();
      return true;
    }
    lastAddressError = (res.errorMessage != null && res.errorMessage!.trim().isNotEmpty)
        ? res.errorMessage!.trim()
        : null;
    return false;
  }

  void setAddress(GBAddress address) async {
    selectedAddress = address;
    _browseAddressKey = null;
    lastResolvedLatitude = null;
    lastResolvedLongitude = null;
    lastBrowseFetchSucceeded = false;
    hasCompletedBrowseFetch = false;
    notifyListeners();
    if (_cartItems.isNotEmpty && !hasValidCoordinates(_cartStoreLat, _cartStoreLng)) {
      resolveCartStoreCoordinates();
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('gb_selected_address', jsonEncode(address.toJson()));
    } catch (_) {}
  }

  void _restoreHomeCacheFromPrefs(SharedPreferences prefs) {
    try {
      final catsRaw = prefs.getString(_kCategoriesCacheKey);
      if (catsRaw != null && catsRaw.isNotEmpty) {
        final decodedCats = jsonDecode(catsRaw);
        if (decodedCats is List) {
          final parsedCats = decodedCats
              .whereType<Map>()
              .map((e) => GBCategory.fromJson(Map<String, dynamic>.from(e)))
              .toList();
          if (parsedCats.isNotEmpty) {
            categories = parsedCats;
          }
        }
      }
    } catch (_) {}

    try {
      final feedRaw = prefs.getString(_kHomeFeedCacheKey);
      if (feedRaw != null && feedRaw.isNotEmpty) {
        final decoded = jsonDecode(feedRaw);
        if (decoded is Map) {
          final addrKey = decoded['address_key']?.toString();
          final currentAddrKey = hasConfirmedAddress
              ? '${selectedAddress.latitude.toStringAsFixed(4)},${selectedAddress.longitude.toStringAsFixed(4)}'
              : null;
          if (addrKey != null && addrKey.isNotEmpty && (currentAddrKey == null || addrKey == currentAddrKey)) {
            final storesRaw = decoded['stores'];
            final prodsRaw = decoded['products_by_store'];
            final parsedStores = (storesRaw is List)
                ? storesRaw
                    .whereType<Map>()
                    .map((e) => GBStore.fromJson(Map<String, dynamic>.from(e)))
                    .toList()
                : <GBStore>[];
            final Map<String, List<GBProduct>> parsedProds = {};
            if (prodsRaw is Map) {
              for (final entry in prodsRaw.entries) {
                final sid = entry.key.toString();
                if (entry.value is List) {
                  parsedProds[sid] = (entry.value as List)
                      .whereType<Map>()
                      .map((e) => GBProduct.fromJson(Map<String, dynamic>.from(e)))
                      .toList();
                }
              }
            }
            if (parsedStores.isNotEmpty) {
              browseStores = parsedStores;
              browseProductsByStore = parsedProds;
              for (final s in parsedStores) {
                _knownStoresById[s.id] = s;
              }
              _browseAddressKey = addrKey;
            }
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _persistHomeCache(
    String? addrKey,
    List<GBStore> stores,
    Map<String, List<GBProduct>> productsByStore,
  ) async {
    if (addrKey == null || addrKey.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final payload = {
        'address_key': addrKey,
        'cached_at': DateTime.now().toUtc().toIso8601String(),
        'stores': stores.map((s) => s.toJson()).toList(),
        'products_by_store': {
          for (final e in productsByStore.entries)
            e.key: e.value.map((p) => p.toJson()).toList(),
        },
      };
      await prefs.setString(_kHomeFeedCacheKey, jsonEncode(payload));
    } catch (_) {}
  }

  Future<void> _persistCategoriesCache(List<GBCategory> cats) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _kCategoriesCacheKey,
        jsonEncode(cats.map((c) => c.toJson()).toList()),
      );
    } catch (_) {}
  }

  void cacheBrowseCatalog(
    List<GBStore> stores,
    Map<String, List<GBProduct>> productsByStore, {
    String? overrideAddressKey,
  }) {
    browseStores = List<GBStore>.from(stores);
    browseProductsByStore = {
      for (final e in productsByStore.entries) e.key: List<GBProduct>.from(e.value),
    };
    for (final s in stores) {
      _knownStoresById[s.id] = s;
    }
    _browseAddressKey = overrideAddressKey ??
        (hasConfirmedAddress
            ? '${selectedAddress.latitude.toStringAsFixed(4)},${selectedAddress.longitude.toStringAsFixed(4)}'
            : null);
    _lastBrowseFetchAt = DateTime.now();
    unawaited(_persistHomeCache(_browseAddressKey, browseStores, browseProductsByStore));
  }

  bool get hasCurrentBrowseCatalog => hasConfirmedAddress && _browseAddressKey ==
      '${selectedAddress.latitude.toStringAsFixed(4)},${selectedAddress.longitude.toStringAsFixed(4)}';

  Future<void> refreshBrowseCatalogIfNeeded({
    bool force = false,
    double? overrideLatitude,
    double? overrideLongitude,
  }) async {
    final lat = overrideLatitude ?? (hasConfirmedAddress ? selectedAddress.latitude : null);
    final lng = overrideLongitude ?? (hasConfirmedAddress ? selectedAddress.longitude : null);
    if (lat == null || lng == null || (lat == 0.0 && lng == 0.0)) return;
    lastResolvedLatitude = lat;
    lastResolvedLongitude = lng;
    final addrKey = '${lat.toStringAsFixed(4)},${lng.toStringAsFixed(4)}';
    final hasCached =
        _browseAddressKey == addrKey &&
        browseStores.isNotEmpty &&
        browseProductsByStore.isNotEmpty;
    if (!force &&
        hasCached &&
        _lastBrowseFetchAt != null &&
        DateTime.now().difference(_lastBrowseFetchAt!) < const Duration(seconds: 45)) {
      lastBrowseFetchSucceeded = true;
      hasCompletedBrowseFetch = true;
      return;
    }
    final existing = _browseCatalogInFlight;
    if (existing != null) {
      return existing;
    }

    late final Future<void> runFuture;
    runFuture = () async {
      final showBlockingSpinner = !hasCached;
      if (showBlockingSpinner) {
        isLoadingBrowseCatalog = true;
        notifyListeners();
      }
      try {
        // Fetch categories & nearby stores in parallel instead of sequentially.
        final catFuture = fetchCategories(force: force);
        final storesRes = await apiClient.getNearbyStores(
          latitude: lat,
          longitude: lng,
          radiusKm: platformDeliveryRadiusKm,
          featuredOnly: false,
        );
        if (!storesRes.isSuccess || storesRes.data == null) {
          await catFuture;
          lastBrowseFetchSucceeded = false;
          hasCompletedBrowseFetch = true;
          return;
        }
        final stores = List<GBStore>.from(storesRes.data!);
        final Map<String, List<GBProduct>> prods = {};
        const batchSize = 6;
        for (var i = 0; i < stores.length; i += batchSize) {
          final chunk = stores.sublist(
            i,
            i + batchSize > stores.length ? stores.length : i + batchSize,
          );
          await Future.wait(
            chunk.map((store) async {
              final pRes = await apiClient.getStoreProducts(store.id);
              if (pRes.isSuccess && pRes.data != null) {
                prods[store.id] = pRes.data!;
              }
            }),
          );
        }
        await catFuture;
        lastBrowseFetchSucceeded = true;
        hasCompletedBrowseFetch = true;
        cacheBrowseCatalog(stores, prods, overrideAddressKey: addrKey);
      } catch (_) {
        lastBrowseFetchSucceeded = false;
        hasCompletedBrowseFetch = true;
      } finally {
        isLoadingBrowseCatalog = false;
        if (identical(_browseCatalogInFlight, runFuture)) {
          _browseCatalogInFlight = null;
        }
        notifyListeners();
      }
    }();
    _browseCatalogInFlight = runFuture;
    return runFuture;
  }

  Future<void> fetchCategories({bool force = false}) async {
    if (!force &&
        categories.isNotEmpty &&
        _lastCategoriesFetchAt != null &&
        DateTime.now().difference(_lastCategoriesFetchAt!) < const Duration(minutes: 5)) {
      return;
    }
    final inFlight = _categoriesFetchInFlight;
    if (inFlight != null) {
      return inFlight;
    }
    late final Future<void> task;
    task = () async {
      try {
        final res = await apiClient.getCategories();
        if (res.isSuccess && res.data != null && res.data!.isNotEmpty) {
          categories = res.data!;
          _lastCategoriesFetchAt = DateTime.now();
          unawaited(_persistCategoriesCache(categories));
          notifyListeners();
        }
      } finally {
        if (identical(_categoriesFetchInFlight, task)) {
          _categoriesFetchInFlight = null;
        }
      }
    }();
    _categoriesFetchInFlight = task;
    return task;
  }

  bool hasCartStoreConflict(String storeId) => false;

  Future<bool> addToCartWithValidation(
    BuildContext context,
    GBProduct product,
    String storeName, {
    double? storeLatitude,
    double? storeLongitude,
    bool? isHindiOverride,
    GBProductVariant? variant,
    List<Map<String, dynamic>> addons = const [],
  }) async {
    final isHi = isHindiOverride ?? isHindi;
    final effInStock = variant != null ? variant.inStock : product.inStock;
    final effStock = variant != null ? variant.stockQuantity : product.stockQuantity;
    if (!effInStock || effStock <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(isHi ? 'यह उत्पाद अभी स्टॉक में नहीं है।' : 'This item is currently out of stock.'),
          backgroundColor: GBColors.error,
        ),
      );
      return false;
    }

    final currentQty = variant != null
        ? getVariantQuantity(product.id, variant.id)
        : getItemQuantity(product.id);
    if (currentQty >= effStock) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isHi
                  ? 'दुकान में जितना सामान बचा था ($effStock), उतना पहले से कार्ट में है।'
                  : 'Maximum available stock ($effStock) is already in your cart.',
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
      variant: variant,
      addons: addons,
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
        final varMap = map['variant'];
        final GBProductVariant? variant = varMap is Map
            ? GBProductVariant.fromJson(Map<String, dynamic>.from(varMap))
            : null;
        final rawAddons = map['selected_addons'];
        final addons = rawAddons is List
            ? rawAddons.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
            : const <Map<String, dynamic>>[];
        final qty = (map['quantity'] as num?)?.toInt() ?? 0;
        if (prod.id.isNotEmpty && prod.storeId.isNotEmpty && qty > 0) {
          final ci = GBCartItem(
            product: prod,
            selectedVariant: variant,
            selectedAddons: addons,
            quantity: qty,
          );
          _cartItems[ci.uniqueKey] = ci;
        }
      }
      if (_cartItems.isNotEmpty) {
        final rawStoresMeta = data['stores_meta'];
        if (rawStoresMeta is Map) {
          for (final e in rawStoresMeta.entries) {
            if (e.value is Map) {
              final sm = Map<String, dynamic>.from(e.value as Map);
              final nm = sm['name']?.toString();
              if (nm != null && nm.isNotEmpty) _cartStoreNames[e.key.toString()] = nm;
              final lat = (sm['lat'] as num?)?.toDouble();
              final lng = (sm['lng'] as num?)?.toDouble();
              if (hasValidCoordinates(lat, lng)) {
                _cartStoreLats[e.key.toString()] = lat!;
                _cartStoreLngs[e.key.toString()] = lng!;
              }
            }
          }
        }
        final legacyStoreId = data['store_id'] as String? ?? _cartItems.values.first.product.storeId;
        final legacyName = data['store_name'] as String?;
        final legacyLat = (data['store_lat'] as num?)?.toDouble();
        final legacyLng = (data['store_lng'] as num?)?.toDouble();
        if (legacyStoreId.isNotEmpty) {
          if (legacyName != null && legacyName.isNotEmpty) {
            _cartStoreNames.putIfAbsent(legacyStoreId, () => legacyName);
          }
          if (hasValidCoordinates(legacyLat, legacyLng)) {
            _cartStoreLats.putIfAbsent(legacyStoreId, () => legacyLat!);
            _cartStoreLngs.putIfAbsent(legacyStoreId, () => legacyLng!);
          }
        }
        _activeCheckoutStoreId = cartStoreIds.contains(legacyStoreId)
            ? legacyStoreId
            : cartStoreIds.first;
      } else {
        _activeCheckoutStoreId = null;
        _cartStoreNames.clear();
        _cartStoreLats.clear();
        _cartStoreLngs.clear();
      }
    } catch (_) {
      _cartItems.clear();
      _activeCheckoutStoreId = null;
      _cartStoreNames.clear();
      _cartStoreLats.clear();
      _cartStoreLngs.clear();
    }
  }

  Future<void> _persistCartState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_cartItems.isEmpty) {
        await prefs.remove('gb_cart_v1');
        return;
      }
      final storesMeta = <String, dynamic>{};
      for (final sid in cartStoreIds) {
        storesMeta[sid] = {
          if (_cartStoreNames[sid] != null) 'name': _cartStoreNames[sid],
          if (_cartStoreLats[sid] != null) 'lat': _cartStoreLats[sid],
          if (_cartStoreLngs[sid] != null) 'lng': _cartStoreLngs[sid],
        };
      }
      final payload = {
        'store_id': activeCheckoutStoreId,
        'store_name': currentCartStoreName,
        'store_lat': _cartStoreLat,
        'store_lng': _cartStoreLng,
        'stores_meta': storesMeta,
        'items': _cartItems.values
            .map((item) => {
                  'product': item.product.toJson(),
                  if (item.selectedVariant != null) 'variant': item.selectedVariant!.toJson(),
                  if (item.selectedAddons.isNotEmpty) 'selected_addons': item.selectedAddons,
                  'quantity': item.quantity,
                })
            .toList(),
      };
      await prefs.setString('gb_cart_v1', jsonEncode(payload));
    } catch (_) {}
  }

  void _applyAppConfigMap(Map<String, dynamic> data) {
    launchOfferActive = data['launch_offer_active'] == true;
    final rawEnd = data['launch_offer_end_date'];
    launchOfferEndDate = (rawEnd != null && rawEnd.toString().trim().isNotEmpty)
        ? rawEnd.toString().trim()
        : null;
    final pf = (data['platform_fee'] as num?)?.toDouble();
    if (pf != null && pf >= 0) appPlatformFee = pf;
    final maxKm = (data['max_free_delivery_km'] as num?)?.toDouble();
    if (maxKm != null && maxKm >= 0) maxFreeDeliveryKm = maxKm;
    final f1 = (data['first_order_free_min'] as num?)?.toDouble();
    if (f1 != null && f1 >= 0) firstOrderFreeMin = f1;
    final f2 = (data['free_delivery_2km_min'] as num?)?.toDouble();
    if (f2 != null && f2 >= 0) freeDelivery2kmMin = f2;
    final f3 = (data['free_delivery_3km_min'] as num?)?.toDouble();
    if (f3 != null && f3 >= 0) freeDelivery3kmMin = f3;
    bannerBadge = (data['banner_badge'] ?? '').toString();
    bannerHeadline = (data['banner_headline'] ?? '').toString();
    bannerSubtext = (data['banner_subtext'] ?? '').toString();
  }

  void _restoreAppConfigFromPrefs(SharedPreferences prefs) {
    try {
      final raw = prefs.getString(_kAppConfigCacheKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          _applyAppConfigMap(Map<String, dynamic>.from(decoded));
        }
      }
    } catch (_) {}
  }

  Future<void> fetchAppConfig() async {
    try {
      final res = await apiClient.getAppConfig();
      if (res.isSuccess && res.data != null) {
        _applyAppConfigMap(res.data!);
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(_kAppConfigCacheKey, jsonEncode(res.data!));
        } catch (_) {}
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> syncCartQuoteForStore(String storeId, {String paymentMethod = 'ONLINE'}) async {
    if (storeId.trim().isEmpty || !hasConfirmedAddress) return;
    final items = itemsForStore(storeId);
    if (items.isEmpty) return;
    final sig = _quoteSignatureForStore(storeId);
    if (_cartSyncQuoteKeys[storeId] == sig || _cartSyncInFlight.contains(sig)) return;
    _cartSyncInFlight.add(sig);
    try {
      final res = await apiClient.syncCart(
        storeId: storeId,
        deliveryLatitude: selectedAddress.latitude,
        deliveryLongitude: selectedAddress.longitude,
        items: items.map((i) => i.toJson()).toList(),
        paymentMethod: paymentMethod,
      );
      if (res.isSuccess && res.data != null) {
        _cartSyncQuotesByStore[storeId] = res.data!;
        _cartSyncQuoteKeys[storeId] = sig;
        if (res.data!['is_first_order'] is bool) {
          _serverIsFirstOrder = res.data!['is_first_order'] as bool;
        }
        if (res.data!['platform_fee'] is num) {
          appPlatformFee = (res.data!['platform_fee'] as num).toDouble();
        }
        if (res.data!['launch_offer_active'] is bool) {
          launchOfferActive = res.data!['launch_offer_active'] as bool;
        }
        notifyListeners();
      }
    } catch (_) {
    } finally {
      _cartSyncInFlight.remove(sig);
    }
  }

  Future<void> fetchDeliveryConfig() async {
    try {
      final res = await apiClient.getDeliveryConfig();
      if (res.isSuccess && res.data != null) {
        final rawMax = (res.data!['max_delivery_radius_km'] as num?)?.toDouble();
        if (rawMax != null && rawMax > 0) {
          platformDeliveryRadiusKm = rawMax;
          notifyListeners();
        }
      }
    } catch (_) {}
  }

  void cacheStores(Iterable<GBStore> stores) {
    for (final st in stores) {
      if (st.id.isNotEmpty) {
        _knownStoresById[st.id] = st;
      }
    }
  }

  Future<bool> resolveCartStoreCoordinates({bool forceRefresh = false, String? storeId}) async {
    final targetIds = (storeId != null && storeId.isNotEmpty) ? [storeId] : cartStoreIds;
    if (targetIds.isEmpty || _cartItems.isEmpty) {
      return false;
    }
    var allResolved = true;
    for (final sid in targetIds) {
      if (!forceRefresh && hasValidCoordinates(_cartStoreLats[sid], _cartStoreLngs[sid])) {
        continue;
      }
      if (!forceRefresh) {
        final cached = _knownStoresById[sid];
        if (cached != null && hasValidCoordinates(cached.latitude, cached.longitude)) {
          _cartStoreLats[sid] = cached.latitude;
          _cartStoreLngs[sid] = cached.longitude;
          if ((_cartStoreNames[sid] ?? '').trim().isEmpty && cached.shopName.trim().isNotEmpty) {
            _cartStoreNames[sid] = cached.shopName;
          }
          _persistCartState();
          notifyListeners();
          continue;
        }
      }
      if (_resolvingStoreFuture != null && _resolvingStoreId == sid) {
        final ok = await _resolvingStoreFuture!;
        if (!ok) allResolved = false;
        continue;
      }
      final future = _fetchAndCacheStoreCoordinates(sid);
      _resolvingStoreId = sid;
      _resolvingStoreFuture = future;
      final ok = await future;
      if (!ok) allResolved = false;
    }
    return allResolved;
  }

  Future<bool> _fetchAndCacheStoreCoordinates(String storeId) async {
    isResolvingStoreLocation = true;
    notifyListeners();
    try {
      final res = await apiClient.getStoreDetails(storeId);
      if (res.isSuccess && res.data != null && cartStoreIds.contains(storeId)) {
        final store = res.data!;
        _knownStoresById[store.id] = store;
        if (hasValidCoordinates(store.latitude, store.longitude)) {
          _cartStoreLats[storeId] = store.latitude;
          _cartStoreLngs[storeId] = store.longitude;
          if ((_cartStoreNames[storeId] ?? '').trim().isEmpty &&
              store.shopName.trim().isNotEmpty) {
            _cartStoreNames[storeId] = store.shopName;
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
    GBProductVariant? variant,
    List<Map<String, dynamic>> addons = const [],
  }) {
    final effInStock = variant != null ? variant.inStock : product.inStock;
    final effStock = variant != null ? variant.stockQuantity : product.stockQuantity;
    final storeId = product.storeId.trim();
    if (storeId.isEmpty || !effInStock || effStock <= 0) {
      return false;
    }

    if (storeName.trim().isNotEmpty) {
      _cartStoreNames[storeId] = storeName.trim();
    }
    _activeCheckoutStoreId ??= storeId;
    if (hasValidCoordinates(storeLatitude, storeLongitude)) {
      _cartStoreLats[storeId] = storeLatitude!;
      _cartStoreLngs[storeId] = storeLongitude!;
    } else if (!hasValidCoordinates(_cartStoreLats[storeId], _cartStoreLngs[storeId])) {
      final cached = _knownStoresById[storeId];
      if (cached != null && hasValidCoordinates(cached.latitude, cached.longitude)) {
        _cartStoreLats[storeId] = cached.latitude;
        _cartStoreLngs[storeId] = cached.longitude;
      }
    }

    final candidate = GBCartItem(
      product: product,
      selectedVariant: variant,
      selectedAddons: addons,
      quantity: 1,
    );
    final key = candidate.uniqueKey;
    if (_cartItems.containsKey(key)) {
      final item = _cartItems[key]!;
      if (item.quantity >= effStock) return false;
      item.quantity += 1;
    } else {
      _cartItems[key] = candidate;
    }
    notifyListeners();
    _persistCartState();
    if (!hasValidCoordinates(_cartStoreLats[storeId], _cartStoreLngs[storeId])) {
      resolveCartStoreCoordinates(storeId: storeId);
    }
    return true;
  }

  String? _resolveCartKey(String keyOrProductId) {
    if (_cartItems.containsKey(keyOrProductId)) return keyOrProductId;
    if (keyOrProductId.contains('__')) return null;
    for (final entry in _cartItems.entries) {
      if (entry.value.product.id == keyOrProductId) return entry.key;
    }
    return null;
  }

  void incrementItem(String keyOrProductId) {
    final key = _resolveCartKey(keyOrProductId);
    if (key != null) {
      final item = _cartItems[key]!;
      final effInStock = item.selectedVariant != null ? item.selectedVariant!.inStock : item.product.inStock;
      final effStock = item.selectedVariant != null ? item.selectedVariant!.stockQuantity : item.product.stockQuantity;
      if (!effInStock || item.quantity >= effStock) {
        return;
      }
      item.quantity += 1;
      notifyListeners();
      _persistCartState();
    }
  }

  void decrementItem(String keyOrProductId) {
    final key = _resolveCartKey(keyOrProductId);
    if (key != null) {
      final storeId = _cartItems[key]!.product.storeId;
      if (_cartItems[key]!.quantity > 1) {
        _cartItems[key]!.quantity -= 1;
      } else {
        _cartItems.remove(key);
        if (itemsForStore(storeId).isEmpty) {
          _cartStoreNames.remove(storeId);
          _cartStoreLats.remove(storeId);
          _cartStoreLngs.remove(storeId);
          if (_activeCheckoutStoreId == storeId) {
            _activeCheckoutStoreId = cartStoreIds.isNotEmpty ? cartStoreIds.first : null;
          }
        }
        if (_cartItems.isEmpty) {
          _activeCheckoutStoreId = null;
          isResolvingStoreLocation = false;
          _resolvingStoreFuture = null;
          _resolvingStoreId = null;
        }
      }
      notifyListeners();
      _persistCartState();
    }
  }

  void clearStoreCart(String storeId) {
    _cartItems.removeWhere((_, item) => item.product.storeId == storeId);
    _cartStoreNames.remove(storeId);
    _cartStoreLats.remove(storeId);
    _cartStoreLngs.remove(storeId);
    if (_activeCheckoutStoreId == storeId) {
      _activeCheckoutStoreId = cartStoreIds.isNotEmpty ? cartStoreIds.first : null;
    }
    if (_cartItems.isEmpty) {
      isResolvingStoreLocation = false;
      _resolvingStoreFuture = null;
      _resolvingStoreId = null;
    }
    notifyListeners();
    _persistCartState();
  }

  void clearCart() {
    _cartItems.clear();
    _cartStoreNames.clear();
    _cartStoreLats.clear();
    _cartStoreLngs.clear();
    _activeCheckoutStoreId = null;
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

  Future<void> requestNotificationPermissionIfNeeded() async {
    if (_notifPermissionRequested) return;
    _notifPermissionRequested = true;
    try {
      await _custNotifChannel.invokeMethod('requestPermission');
    } catch (_) {}
  }

  Future<void> _dispatchNewSystemNotifications(List<GBNotification> fetched) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!_notifBaselineSeeded) {
        final persistedSeeded = prefs.getBool(_custSeededNotifKey) ?? false;
        final savedIds = prefs.getStringList(_custShownNotifKey) ?? const <String>[];
        _shownSystemNotifIds.addAll(savedIds);
        if (!persistedSeeded) {
          // Seed existing notifications silently so old history never spams the user.
          for (final n in fetched) {
            _shownSystemNotifIds.add(n.id);
          }
          _notifBaselineSeeded = true;
          await prefs.setBool(_custSeededNotifKey, true);
          await prefs.setStringList(
            _custShownNotifKey,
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
            await _custNotifChannel.invokeMethod('showNotification', {
              'id': n.id,
              'title': isHindi ? ((n.titleHi ?? '').isNotEmpty ? n.titleHi! : n.title) : n.title,
              'body': isHindi ? ((n.bodyHi ?? '').isNotEmpty ? n.bodyHi! : n.body) : n.body,
              'channelId': 'gb_customer_orders',
              'channelName': isHindi ? 'ऑर्डर अपडेट' : 'Order Updates',
              'sound': true,
              'vibrate': true,
            });
          } catch (_) {}
        }
      }
      if (changed) {
        await prefs.setStringList(
          _custShownNotifKey,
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
