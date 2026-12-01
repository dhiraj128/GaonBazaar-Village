import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_models/shared_models.dart';
import 'package:api_client/api_client.dart';

class CustomerAppState extends ChangeNotifier {
  final GBApiClient apiClient = GBApiClient();

  GBUser? currentUser;
  String? authToken;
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

  List<GBAddress> savedAddresses = [];

  // Cart
  final Map<String, GBCartItem> _cartItems = {}; // productId -> GBCartItem
  String? currentCartStoreId;
  String? currentCartStoreName;
  double? _cartStoreLat;
  double? _cartStoreLng;

  // Orders
  List<GBOrder> myOrders = [];
  bool isLoadingOrders = false;
  List<GBOrder> get orders => myOrders;

  // Notifications (Part 1 & Part 2.2)
  List<GBNotification> notifications = [];
  int get unreadNotificationCount => notifications.where((n) => !n.isRead).length;

  bool get isHindi => currentLocale == 'hi';
  String get preferredLanguage => currentLocale;
  bool get isAuthenticated => authToken != null && currentUser != null;
  bool get hasConfirmedAddress =>
      selectedAddress.id != 'addr_unset' &&
      selectedAddress.village.trim().isNotEmpty &&
      (selectedAddress.latitude != 0.0 || selectedAddress.longitude != 0.0);
  String? get preferredPaymentMethod => _preferredPaymentMethod ?? currentUser?.preferredPaymentMethod;
  String? get savedUpiId => _savedUpiId ?? currentUser?.savedUpiId;

  List<GBCartItem> get cartItems => _cartItems.values.toList();
  int get cartCount => _cartItems.values.fold(0, (sum, i) => sum + i.quantity);

  double get cartSubtotal =>
      _cartItems.values.fold(0.0, (sum, i) => sum + i.totalPrice);

  double _haversineKm(double lat1, double lon1, double lat2, double lon2) {
    const r = 6371.0;
    final dLat = (lat2 - lat1) * math.pi / 180.0;
    final dLon = (lon2 - lon1) * math.pi / 180.0;
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1 * math.pi / 180.0) *
            math.cos(lat2 * math.pi / 180.0) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);
    return r * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  }

  double get cartDistanceKm {
    if (_cartStoreLat == null || _cartStoreLng == null || !hasConfirmedAddress) return 0.8;
    return _haversineKm(
      _cartStoreLat!,
      _cartStoreLng!,
      selectedAddress.latitude,
      selectedAddress.longitude,
    );
  }

  double get cartDeliveryFee {
    if (_cartItems.isEmpty) return 0.0;
    final dist = cartDistanceKm;
    if (dist <= 2.0) return 15.0;
    if (dist <= 4.0) return 20.0;
    if (dist <= 6.0) return 25.0;
    return 35.0;
  }
  double get cartPlatformFee => _cartItems.isEmpty ? 0.0 : 3.0; // Strict ₹3 fee
  double get cartTotal =>
      _cartItems.isEmpty ? 0.0 : cartSubtotal + cartDeliveryFee + cartPlatformFee;

  int getItemQuantity(String productId) {
    return _cartItems[productId]?.quantity ?? 0;
  }

  /// Initialize state from persistent storage and probe backend host
  Future<void> init() async {
    try {
      await apiClient.probeAndSelectHost();
      final prefs = await SharedPreferences.getInstance();
      
      // Load Locale
      final savedLang = prefs.getString('gb_app_locale');
      if (savedLang != null && (savedLang == 'hi' || savedLang == 'en')) {
        currentLocale = savedLang;
        hasSavedLocale = true;
      }

      // Load Theme (Explicit Light or Dark)
      final savedTheme = prefs.getString('gb_app_theme');
      if (savedTheme == 'dark') {
        themeMode = ThemeMode.dark;
      } else {
        themeMode = ThemeMode.light;
      }

      // Load Auth Token
      final token = prefs.getString('gb_auth_token');
      final userJson = prefs.getString('gb_user_data');
      if (token != null && userJson != null) {
        authToken = token;
        apiClient.setAuthToken(token);
        currentUser = GBUser.fromJson(jsonDecode(userJson) as Map<String, dynamic>);
        
        // Fetch fresh profile and orders in background
        fetchProfile();
        fetchOrders();
        fetchAddresses();
        fetchNotifications();
      }

      // Load Selected Address
      final addressJson = prefs.getString('gb_selected_address');
      if (addressJson != null) {
        selectedAddress = GBAddress.fromJson(jsonDecode(addressJson) as Map<String, dynamic>);
      }
    } catch (_) {
      // Graceful fallback
    } finally {
      isInitialized = true;
      notifyListeners();
    }
  }

  void setLocale(String lang) async {
    currentLocale = lang;
    hasSavedLocale = true;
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

  void setAuth(GBUser user, String token) async {
    currentUser = user;
    authToken = token;
    _preferredPaymentMethod = user.preferredPaymentMethod;
    _savedUpiId = user.savedUpiId;
    selectedAddress = _emptyAddress();
    savedAddresses.clear();
    apiClient.setAuthToken(token);
    notifyListeners();

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('gb_auth_token', token);
      await prefs.setString('gb_user_data', jsonEncode(user.toJson()));
      await prefs.remove('gb_selected_address');
      _preferredPaymentMethod ??= prefs.getString('gb_pref_pay_${user.id}');
      _savedUpiId ??= prefs.getString('gb_saved_upi_${user.id}');
    } catch (_) {}

    fetchProfile();
    fetchOrders();
    fetchAddresses();
    fetchCustomerPaymentPreferences();
  }

  void logout() async {
    currentUser = null;
    authToken = null;
    _preferredPaymentMethod = null;
    _savedUpiId = null;
    selectedAddress = _emptyAddress();
    apiClient.clearAuthToken();
    _cartItems.clear();
    currentCartStoreId = null;
    currentCartStoreName = null;
    myOrders.clear();
    savedAddresses.clear();
    notifyListeners();

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('gb_auth_token');
      await prefs.remove('gb_user_data');
      await prefs.remove('gb_selected_address');
    } catch (_) {}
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
        'message': res.errorMessage ?? 'खाता हटाने में त्रुटि हुई (Failed to delete account)',
      };
    }
  }

  Future<void> fetchProfile() async {
    if (authToken == null) return;
    final res = await apiClient.getCurrentUser();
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
      myOrders = res.data!;
    }
    notifyListeners();
  }

  Future<void> fetchAddresses() async {
    if (authToken == null) return;
    final res = await apiClient.getSavedAddresses();
    if (res.isSuccess && res.data != null) {
      savedAddresses = res.data!;
      if (savedAddresses.isNotEmpty) {
        final defaultAddr = savedAddresses.firstWhere(
          (a) => a.isDefault,
          orElse: () => savedAddresses.first,
        );
        selectedAddress = defaultAddr;
      } else {
        selectedAddress = _emptyAddress();
      }
      notifyListeners();
    }
  }

  Future<Map<String, dynamic>?> fetchCustomerPaymentPreferences() async {
    if (authToken == null) return null;
    final res = await apiClient.getCustomerPaymentPreferences();
    if (res.isSuccess && res.data != null) {
      _preferredPaymentMethod = res.data!['preferred_payment_method'] as String?;
      _savedUpiId = res.data!['saved_upi_id'] as String?;
      if (currentUser != null) {
        currentUser = currentUser!.copyWith(
          preferredPaymentMethod: _preferredPaymentMethod,
          savedUpiId: _savedUpiId,
        );
        try {
          final prefs = await SharedPreferences.getInstance();
          if (_preferredPaymentMethod != null) {
            await prefs.setString('gb_pref_pay_${currentUser!.id}', _preferredPaymentMethod!);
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
      } catch (_) {}
    }

    if (authToken == null) return false;
    final res = await apiClient.updateCustomerPaymentPreferences(
      preferredPaymentMethod: preferredMethod,
      savedUpiId: savedUpiId,
    );
    if (res.isSuccess && res.data != null) {
      _preferredPaymentMethod = res.data!['preferred_payment_method'] as String?;
      _savedUpiId = res.data!['saved_upi_id'] as String?;
      if (currentUser != null) {
        currentUser = currentUser!.copyWith(
          preferredPaymentMethod: _preferredPaymentMethod,
          savedUpiId: _savedUpiId,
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
      selectedAddress = res.data!;
      await fetchAddresses();
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('gb_selected_address', jsonEncode(selectedAddress.toJson()));
      } catch (_) {}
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
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('gb_selected_address', jsonEncode(address.toJson()));
    } catch (_) {}
  }

  void addToCart(
    GBProduct product,
    String storeName, {
    double? storeLatitude,
    double? storeLongitude,
  }) {
    if (!product.inStock || product.stockQuantity <= 0) return;

    if (currentCartStoreId != null && currentCartStoreId != product.storeId) {
      _cartItems.clear();
    }
    currentCartStoreId = product.storeId;
    currentCartStoreName = storeName;
    if (storeLatitude != null && storeLongitude != null) {
      _cartStoreLat = storeLatitude;
      _cartStoreLng = storeLongitude;
    }

    if (_cartItems.containsKey(product.id)) {
      final item = _cartItems[product.id]!;
      if (item.quantity >= product.stockQuantity) return;
      item.quantity += 1;
    } else {
      _cartItems[product.id] = GBCartItem(product: product, quantity: 1);
    }
    notifyListeners();
  }

  void incrementItem(String productId) {
    if (_cartItems.containsKey(productId)) {
      final item = _cartItems[productId]!;
      if (!item.product.inStock || item.quantity >= item.product.stockQuantity) {
        return;
      }
      item.quantity += 1;
      notifyListeners();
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
        }
      }
      notifyListeners();
    }
  }

  void clearCart() {
    _cartItems.clear();
    currentCartStoreId = null;
    currentCartStoreName = null;
    notifyListeners();
  }

  void addOrder(GBOrder order) {
    upsertOrder(order);
  }

  void upsertOrder(GBOrder order) {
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
            isRead: false,
            type: 'system',
          ),
          GBNotification(
            id: 'notif_fast_delivery',
            title: isHindi ? '8.0 किमी स्थानीय डिलीवरी सेवा' : '8.0 km Local Store Delivery',
            body: isHindi ? 'आपकी सक्रिय दुकान से 8.0 किमी के दायरे में तेज़ होम डिलीवरी उपलब्ध है।' : 'Doorstep delivery from approved online stores within 8.0 km of your address.',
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
