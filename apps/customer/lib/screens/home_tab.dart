import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:geolocator/geolocator.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import '../state/app_state.dart';
import '../services/voice_service.dart';
import 'store_details_screen.dart';
import 'product_details_screen.dart';
import 'map_picker_screen.dart';

class HomeTab extends StatefulWidget {
  final Function(int) onTabChange;

  const HomeTab({super.key, required this.onTabChange});

  @override
  State<HomeTab> createState() => _HomeTabState();
}

class _HomeTabState extends State<HomeTab> {
  final TextEditingController _searchController = TextEditingController();
  List<GBStore> _stores = [];
  List<GBProduct> _products = [];
  bool _isLoading = true;
  bool _locationRequired = false;
  bool _networkError = false;
  String _selectedCategory = 'All';
  bool _isSearchListening = false;

  static const List<List<String>> _hinglishSynonyms = [
    ['salt', 'namak', 'tata salt', 'नमक', 'टाटा नमक'],
    ['potato', 'potatoes', 'aloo', 'alu', 'aalu', 'आलू'],
    ['onion', 'onions', 'pyaz', 'pyaaz', 'kanda', 'प्याज', 'प्याज़'],
    ['tomato', 'tomatoes', 'tamatar', 'टमाटर'],
    ['chili', 'chilli', 'hari mirch', 'mirch', 'mirchi', 'हरी मिर्च', 'मिर्च'],
    ['coriander', 'dhaniya', 'dhania', 'धनिया'],
    ['ginger', 'adrak', 'अदरक'],
    ['banana', 'kela', 'keela', 'केला'],
    ['apple', 'apples', 'seb', 'sev', 'सेब'],
    ['milk', 'doodh', 'dudh', 'amul', 'sudha', 'दूध'],
    ['paneer', 'panir', 'पनीर'],
    ['curd', 'dahi', 'yogurt', 'दही'],
    ['atta', 'aata', 'wheat', 'flour', 'gehu', 'aashirvaad', 'आटा', 'गेहूं'],
    ['rice', 'chawal', 'sonam', 'basmati', 'चावल', 'सोनम'],
    ['sugar', 'cheeni', 'chini', 'shakkar', 'चीनी', 'शक्कर'],
    ['mustard', 'oil', 'tel', 'sarson', 'सरसों', 'तेल'],
    ['dal', 'arhar', 'toor', 'masoor', 'moong', 'दाल', 'अरहर'],
    ['tea', 'chai', 'chaipatti', 'चाय', 'चायपत्ती'],
    ['turmeric', 'haldi', 'हल्दी'],
    ['cumin', 'jeera', 'jira', 'जीरा'],
    ['soap', 'sabun', 'dettol', 'साबुन'],
    ['detergent', 'surf', 'surf excel', 'ghadi', 'सर्फ', 'डिटर्जेंट'],
    ['dishwash', 'vim', 'bartan', 'बर्तन'],
    ['broom', 'jhadu', 'jhaadu', 'gala', 'झाड़ू'],
    ['biscuit', 'biscuits', 'parle', 'बिस्कुट'],
    ['noodles', 'maggi', 'maggie', 'मैगी'],
    ['namkeen', 'bhujia', 'haldiram', 'नमकीन'],
    ['colgate', 'toothpaste', 'paste', 'brush', 'manjan', 'कोलगेट', 'टूथपेस्ट'],
    ['bulb', 'led', 'philips', '9w', '12w', 'बल्ब'],
    ['cable', 'charger', 'usb', 'type-c', 'adapter', 'earphone', 'headphone', 'neckband', 'powerbank', 'चार्जर', 'केबल', 'ईयरफोन'],
    ['agarbatti', 'diya', 'deepak', 'pooja', 'puja', 'अगरबत्ती', 'दीपक', 'पूजा'],
    ['notebook', 'copy', 'kopi', 'classmate', 'कॉपी'],
    ['shirt', 'tshirt', 't-shirt', 'kurta', 'kurti', 'saree', 'sari', 'jeans', 'dress', 'kapda', 'kapde', 'fashion', 'कपड़े', 'शर्ट', 'साड़ी', 'कुर्ता', 'जींस'],
    ['shoe', 'shoes', 'sandal', 'slipper', 'chappal', 'joota', 'jooti', 'footwear', 'sneaker', 'जूता', 'चप्पल', 'सैंडल'],
    ['mobile', 'smartphone', 'phone', 'tablet', 'tab', '5g', 'मोबाइल', 'फ़ोन', 'टैबलेट'],
    ['laptop', 'computer', 'notebook', 'ssd', 'ram', 'लैपटॉप', 'कंप्यूटर'],
    ['tv', 'television', 'smart tv', 'speaker', 'electronics', 'mixer', 'mixi', 'grinder', 'juicer', 'fan', 'pankha', 'cooler', 'iron', 'press', 'मिक्सर', 'टीवी', 'पंखा', 'कूलर'],
    ['thali', 'biryani', 'samosa', 'kachori', 'momos', 'roti', 'paratha', 'food', 'khana', 'nashta', 'थाली', 'बिरयानी', "समोसा", 'खाना'],
    ['cream', 'lotion', 'lipstick', 'facewash', 'serum', 'kajal', 'shampoo', 'beauty', 'क्रीम', 'लोशन', 'सौंदर्य'],
  ];

  static const List<Map<String, dynamic>> _defaultCategories = [
    {'id': 'All', 'name_hi': 'सभी', 'name_en': 'All', 'icon': Icons.grid_view_rounded, 'image_url': ''},
    {'id': 'Food', 'name_hi': 'तैयार भोजन', 'name_en': 'Food & Dining', 'icon': Icons.restaurant_rounded, 'image_url': ''},
    {'id': 'Vegetables', 'name_hi': 'ताज़ी सब्ज़ी', 'name_en': 'Fresh Vegetables', 'icon': Icons.eco_rounded, 'image_url': ''},
    {'id': 'Fruits', 'name_hi': 'ताज़े फल', 'name_en': 'Fresh Fruits', 'icon': Icons.apple_rounded, 'image_url': ''},
    {'id': 'Grocery', 'name_hi': 'किराना व राशन', 'name_en': 'Grocery & Ration', 'icon': Icons.shopping_basket_rounded, 'image_url': ''},
    {'id': 'Dairy', 'name_hi': 'दूध व डेयरी', 'name_en': 'Dairy & Milk', 'icon': Icons.water_drop_rounded, 'image_url': ''},
    {'id': 'Fashion', 'name_hi': 'कपड़े व फ़ैशन', 'name_en': 'Fashion', 'icon': Icons.checkroom_rounded, 'image_url': ''},
    {'id': 'Footwear', 'name_hi': 'जूते व चप्पल', 'name_en': 'Footwear', 'icon': Icons.directions_walk_rounded, 'image_url': ''},
    {'id': 'Mobiles', 'name_hi': 'मोबाइल व टैबलेट', 'name_en': 'Mobiles', 'icon': Icons.smartphone_rounded, 'image_url': ''},
    {'id': 'Laptops', 'name_hi': 'लैपटॉप व कंप्यूटर', 'name_en': 'Laptops', 'icon': Icons.laptop_mac_rounded, 'image_url': ''},
    {'id': 'Electronics', 'name_hi': 'इलेक्ट्रॉनिक्स', 'name_en': 'Electronics', 'icon': Icons.devices_other_rounded, 'image_url': ''},
    {'id': 'MobileAccessories', 'name_hi': 'मोबाइल एक्सेसरीज़', 'name_en': 'Mobile Acc.', 'icon': Icons.cable_rounded, 'image_url': ''},
    {'id': 'HomeAppliances', 'name_hi': 'घरेलू उपकरण', 'name_en': 'Appliances', 'icon': Icons.kitchen_rounded, 'image_url': ''},
    {'id': 'Beauty', 'name_hi': 'ब्यूटी व देखभाल', 'name_en': 'Beauty', 'icon': Icons.spa_rounded, 'image_url': ''},
    {'id': 'Snacks', 'name_hi': 'नाश्ता व स्नैक्स', 'name_en': 'Snacks', 'icon': Icons.cookie_rounded, 'image_url': ''},
    {'id': 'Pooja', 'name_hi': 'पूजा सामग्री', 'name_en': 'Puja Items', 'icon': Icons.wb_sunny_rounded, 'image_url': ''},
    {'id': 'Electrical', 'name_hi': 'बिजली सामान', 'name_en': 'Electrical', 'icon': Icons.lightbulb_rounded, 'image_url': ''},
    {'id': 'PersonalCare', 'name_hi': 'पर्सनल केयर', 'name_en': 'Personal Care', 'icon': Icons.face_retouching_natural_rounded, 'image_url': ''},
    {'id': 'Cleaning', 'name_hi': 'सफ़ाई सामग्री', 'name_en': 'Cleaning', 'icon': Icons.cleaning_services_rounded, 'image_url': ''},
    {'id': 'Household', 'name_hi': 'घरेलू सामान', 'name_en': 'Household', 'icon': Icons.home_rounded, 'image_url': ''},
    {'id': 'Kitchen', 'name_hi': 'घर व रसोई', 'name_en': 'Home & Kitchen', 'icon': Icons.kitchen_rounded, 'image_url': ''},
    {'id': 'Stationery', 'name_hi': 'स्टेशनरी व पढ़ाई', 'name_en': 'Stationery', 'icon': Icons.menu_book_rounded, 'image_url': ''},
  ];

  static IconData _iconFromKey(String key) {
    switch (key) {
      case 'restaurant':
      case 'fastfood':
        return Icons.restaurant_rounded;
      case 'checkroom':
        return Icons.checkroom_rounded;
      case 'directions_walk':
      case 'hiking':
        return Icons.directions_walk_rounded;
      case 'smartphone':
        return Icons.smartphone_rounded;
      case 'laptop':
      case 'laptop_mac':
        return Icons.laptop_mac_rounded;
      case 'devices_other':
      case 'tv':
        return Icons.devices_other_rounded;
      case 'spa':
        return Icons.spa_rounded;
      case 'eco':
        return Icons.eco_rounded;
      case 'apple':
        return Icons.apple_rounded;
      case 'shopping_basket':
        return Icons.shopping_basket_rounded;
      case 'water_drop':
        return Icons.water_drop_rounded;
      case 'cookie':
        return Icons.cookie_rounded;
      case 'wb_sunny':
        return Icons.wb_sunny_rounded;
      case 'lightbulb':
        return Icons.lightbulb_rounded;
      case 'cable':
        return Icons.cable_rounded;
      case 'face':
        return Icons.face_retouching_natural_rounded;
      case 'cleaning_services':
        return Icons.cleaning_services_rounded;
      case 'home':
        return Icons.home_rounded;
      case 'kitchen':
        return Icons.kitchen_rounded;
      case 'menu_book':
        return Icons.menu_book_rounded;
      default:
        return Icons.category_rounded;
    }
  }

  List<Map<String, dynamic>> _resolvedCategories(CustomerAppState state) {
    if (state.categories.isEmpty) {
      return _defaultCategories;
    }
    return [
      _defaultCategories.first,
      ...state.categories.where((c) => c.isActive).map((c) => {
            'id': c.id,
            'name_hi': c.nameHi,
            'name_en': c.nameEn,
            'icon': _iconFromKey(c.iconKey),
            'image_url': c.imageUrl ?? '',
          }),
    ];
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadHomeData();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppStateProvider.of(context);
    if (_locationRequired && !_isLoading && state.hasConfirmedAddress && _stores.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_isLoading) _loadHomeData();
      });
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadHomeData() async {
    setState(() {
      _isLoading = true;
      _locationRequired = false;
      _networkError = false;
    });
    final state = AppStateProvider.of(context);
    double? lat;
    double? lng;

    if (state.hasConfirmedAddress) {
      lat = state.selectedAddress.latitude;
      lng = state.selectedAddress.longitude;
    } else {
      try {
        final perm = await Geolocator.checkPermission();
        if (perm == LocationPermission.whileInUse || perm == LocationPermission.always) {
          final pos = await Geolocator.getCurrentPosition(
            desiredAccuracy: LocationAccuracy.medium,
            timeLimit: const Duration(seconds: 5),
          );
          lat = pos.latitude;
          lng = pos.longitude;
        }
      } catch (_) {}
    }

    if (lat == null || lng == null || (lat == 0.0 && lng == 0.0)) {
      if (mounted) {
        setState(() {
          _stores = [];
          _products = [];
          _locationRequired = true;
          _isLoading = false;
        });
      }
      return;
    }

    // Refresh data-driven categories & nearby approved stores dynamically
    state.fetchCategories();
    final storesRes = await state.apiClient.getNearbyStores(
      latitude: lat,
      longitude: lng,
      radiusKm: state.platformDeliveryRadiusKm,
      featuredOnly: false,
    );

    if (!mounted) return;
    if (storesRes.isSuccess && storesRes.data != null && storesRes.data!.isNotEmpty) {
      final onlineStores = storesRes.data!.where((s) => s.isApproved && s.isOnline).toList();
      state.cacheStores(onlineStores);
      final List<GBProduct> merged = [];
      for (var i = 0; i < onlineStores.length; i += 10) {
        final chunk = onlineStores.skip(i).take(10).toList();
        final productResults = await Future.wait(
          chunk.map((st) => state.apiClient.getStoreProducts(st.id)),
        );
        for (final prodsRes in productResults) {
          if (prodsRes.isSuccess && prodsRes.data != null && prodsRes.data!.isNotEmpty) {
            merged.addAll(prodsRes.data!);
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _stores = onlineStores;
        _products = merged;
        _networkError = false;
        _isLoading = false;
      });
    } else if (storesRes.isSuccess) {
      setState(() {
        _stores = [];
        _products = [];
        _networkError = false;
        _isLoading = false;
      });
    } else {
      // Weak network failure: retain previously loaded stores/products instead of wiping UI blank
      setState(() {
        _networkError = true;
        _isLoading = false;
      });
    }
  }

  Future<void> _openHomeSearchMicDialog() async {
    if (!mounted) return;
    setState(() => _isSearchListening = true);
    final loc = GBLocalizations.of(context);
    final recognized = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _HomeVoiceSearchSheet(
        initialLocaleId: loc.isHindi ? 'hi_IN' : 'en_IN',
        isHindiUi: loc.isHindi,
      ),
    );
    if (!mounted) return;
    setState(() => _isSearchListening = false);
    if (recognized != null && recognized.trim().isNotEmpty) {
      _applySearchText(recognized.trim());
    }
  }

  void _applySearchText(String text) {
    final trimmed = text.trim();
    setState(() {
      _searchController.text = trimmed;
      _searchController.selection = TextSelection.collapsed(offset: trimmed.length);
    });
  }

  bool _matchesSearchQuery(GBProduct p, String rawQuery) {
    final q = rawQuery.trim().toLowerCase();
    if (q.isEmpty) return true;

    final hay = '${p.nameEn} ${p.nameHi} ${p.category} ${p.subcategory ?? ''} ${p.brand ?? ''} ${p.variant ?? ''} ${p.unit}'.toLowerCase();
    if (hay.contains(q)) return true;

    final noise = {'add', 'search', 'buy', 'show', 'kg', 'kilo', 'g', 'gm', 'gram', 'l', 'litre', 'liter', 'pack', 'packet', 'pcs', 'piece', 'karo', 'chahiye', 'do', 'ek', '1', '2', '3', '4', '5'};
    final tokens = q.split(RegExp(r'\s+')).where((t) => t.isNotEmpty && !noise.contains(t)).toList();
    if (tokens.isEmpty) return hay.contains(q);

    for (final tok in tokens) {
      if (hay.contains(tok)) return true;
      for (final group in _hinglishSynonyms) {
        final inGroup = group.any((alias) => alias == tok || tok.contains(alias) || alias.contains(tok));
        if (inGroup && group.any((alias) => hay.contains(alias))) {
          return true;
        }
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final state = AppStateProvider.of(context);
    final loc = GBLocalizations.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final query = _searchController.text.trim();
    final categoriesList = _resolvedCategories(state);
    final filteredProducts = _products.where((p) {
      if (_selectedCategory != 'All') {
        final catMatches = p.category.toLowerCase() == _selectedCategory.toLowerCase();
        final generalMatches = _selectedCategory == 'General' &&
            ['household', 'personalcare', 'stationery', 'kitchen', 'cleaning', 'general']
                .contains(p.category.toLowerCase());
        if (!catMatches && !generalMatches) {
          return false;
        }
      }
      return _matchesSearchQuery(p, query);
    }).toList();

    final isFilteredByCategory = _selectedCategory != 'All';
    final Map<String, List<GBProduct>> productsByStore = {};
    for (final p in filteredProducts) {
      productsByStore.putIfAbsent(p.storeId, () => []).add(p);
    }

    final List<GBStore> availableStores = _stores.where((store) {
      if (!isFilteredByCategory && query.isEmpty) return true;
      if ((productsByStore[store.id]?.isNotEmpty ?? false)) return true;
      if (isFilteredByCategory &&
          query.isEmpty &&
          store.category.toLowerCase() == _selectedCategory.toLowerCase()) {
        return true;
      }
      return false;
    }).toList();

    final List<MapEntry<GBStore?, List<GBProduct>>> storeProductSections = [];
    for (final s in _stores) {
      final list = productsByStore[s.id];
      if (list != null && list.isNotEmpty) {
        storeProductSections.add(MapEntry(s, list));
      }
    }
    for (final entry in productsByStore.entries) {
      if (!_stores.any((s) => s.id == entry.key)) {
        storeProductSections.add(MapEntry(null, entry.value));
      }
    }

    return Scaffold(
      body: SafeArea(
        child: RefreshIndicator(
          color: GBColors.primary,
          onRefresh: _loadHomeData,
          child: CustomScrollView(
            slivers: [
              // Top Location Bar
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: GBColors.primary.withAlpha(25),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(
                          Icons.location_on,
                          color: GBColors.primary,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: InkWell(
                          onTap: () {
                            Navigator.of(context)
                                .push(MaterialPageRoute(builder: (_) => const MapPickerScreen()))
                                .then((_) {
                              if (mounted) _loadHomeData();
                            });
                          },
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                loc.tr('deliver_to'),
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight,
                                ),
                              ),
                              Text(
                                state.hasConfirmedAddress
                                    ? '${state.selectedAddress.village}${(state.selectedAddress.pinCode ?? "").trim().isNotEmpty ? " - ${state.selectedAddress.pinCode!.trim()}" : ""}'
                                    : (loc.isHindi ? 'डिलीवरी पता चुनें' : 'Select delivery address'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      // Language Toggle Quick Action
                      InkWell(
                        onTap: () {
                          state.setLocale(state.isHindi ? 'en' : 'hi');
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            border: Border.all(color: GBColors.primary.withAlpha(80)),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            state.isHindi ? 'EN' : 'हिंदी',
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: GBColors.primary),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      GBNotificationBell(
                        unreadCount: state.unreadNotificationCount,
                        onTap: () {
                          showGBNotificationSheet(
                            context,
                            notifications: state.notifications.map((n) {
                              final diff = DateTime.now().difference(n.timestamp);
                              final timeStr = diff.inMinutes < 60
                                  ? (state.isHindi ? '${diff.inMinutes} मिनट पहले' : '${diff.inMinutes}m ago')
                                  : (state.isHindi ? '${diff.inHours} घंटे पहले' : '${diff.inHours}h ago');
                              return GBNotificationItemData(
                                id: n.id,
                                title: n.title,
                                titleHi: n.titleHi,
                                body: n.body,
                                bodyHi: n.bodyHi,
                                time: timeStr,
                                isRead: n.isRead,
                                type: n.type,
                                referenceType: n.referenceType,
                                referenceId: n.referenceId,
                              );
                            }).toList(),
                            onMarkAllRead: state.markAllNotificationsRead,
                            onTapNotification: (item) => state.markNotificationRead(item.id),
                            isHindi: state.isHindi,
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),

              // Search Bar with Fixed In-Place Voice Search
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: isDark ? GBColors.surfaceDark : Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: isDark ? GBColors.borderDark : GBColors.borderLight,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withAlpha(isDark ? 50 : 10),
                          blurRadius: 4,
                          offset: const Offset(0, 1),
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.search, color: GBColors.primary, size: 22),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: _searchController,
                            onChanged: (_) => setState(() {}),
                            decoration: InputDecoration(
                              hintText: loc.tr('search_placeholder'),
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              contentPadding: const EdgeInsets.symmetric(vertical: 12),
                            ),
                          ),
                        ),
                        if (_searchController.text.isNotEmpty)
                          IconButton(
                            icon: const Icon(Icons.close, size: 18, color: Colors.grey),
                            onPressed: () {
                              setState(() {
                                _searchController.clear();
                              });
                            },
                          ),
                        Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child: GBVoiceMicButton(
                            isListening: _isSearchListening,
                            onTap: _openHomeSearchMicDialog,
                            size: 18,
                            padding: const EdgeInsets.all(6),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // Categories (Data-driven scrollable single-line shopping strip)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: 12, bottom: 6),
                  child: SizedBox(
                    height: 98,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      itemCount: categoriesList.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 8),
                      itemBuilder: (context, index) {
                        final cat = categoriesList[index];
                        final isSelected = _selectedCategory == cat['id'];
                        final name = loc.isHindi ? cat['name_hi'] as String : cat['name_en'] as String;
                        final catImg = (cat['image_url'] ?? '').toString();

                        return InkWell(
                          onTap: () {
                            setState(() {
                              _selectedCategory = cat['id'] as String;
                            });
                          },
                          borderRadius: BorderRadius.circular(14),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minWidth: 88),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              decoration: BoxDecoration(
                                color: isSelected ? GBColors.primary.withValues(alpha: 0.12) : Colors.transparent,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: isSelected ? GBColors.primary : Colors.transparent,
                                  width: 1.5,
                                ),
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 44,
                                    height: 44,
                                    decoration: BoxDecoration(
                                      color: isSelected
                                          ? GBColors.primary
                                          : (isDark ? GBColors.surfaceDark : Colors.white),
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: isSelected
                                            ? GBColors.primary
                                            : (isDark ? GBColors.borderDark : GBColors.borderLight),
                                      ),
                                    ),
                                    child: catImg.isNotEmpty && !isSelected
                                        ? ClipOval(
                                            child: GBProductImage(
                                              imageUrl: catImg,
                                              width: 44,
                                              height: 44,
                                              borderRadius: 22,
                                              fit: BoxFit.cover,
                                              fallbackIcon: cat['icon'] as IconData,
                                            ),
                                          )
                                        : Icon(
                                            cat['icon'] as IconData,
                                            size: 21,
                                            color: isSelected ? Colors.white : GBColors.primary,
                                          ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    name,
                                    maxLines: 1,
                                    softWrap: false,
                                    overflow: TextOverflow.visible,
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      height: 1.15,
                                      fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                                      color: isSelected ? GBColors.primary : null,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),

              // Available Stores Section (Backend-driven delivery availability for chosen location)
              if (_locationRequired && _stores.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: GBEmptyState(
                      title: loc.isHindi ? 'अपना डिलीवरी स्थान चुनें' : 'Set Your Delivery Location',
                      message: loc.isHindi
                          ? 'आपके पते पर डिलीवरी करने वाली दुकानें और ताज़ा उत्पाद देखने के लिए पता चुनें या GPS चालू करें।'
                          : 'Choose a delivery address or allow GPS to view stores currently delivering to your area.',
                      actionLabel: loc.isHindi ? 'पता चुनें' : 'Select Address',
                      onAction: () {
                        Navigator.of(context)
                            .push(MaterialPageRoute(builder: (_) => const MapPickerScreen()))
                            .then((_) {
                          if (mounted) _loadHomeData();
                        });
                      },
                    ),
                  ),
                )
              else if (!_isLoading && _networkError && _stores.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: GBEmptyState(
                      title: loc.isHindi
                          ? 'इंटरनेट या सर्वर से संपर्क नहीं हो सका'
                          : 'Unable to connect right now',
                      message: loc.isHindi
                          ? 'आपका सत्र सुरक्षित है। नेटवर्क ठीक होने पर पुनः प्रयास करें।'
                          : 'Your session is saved safely. Please check your connection and retry.',
                      actionLabel: loc.isHindi ? 'पुनः प्रयास करें' : 'Retry',
                      onAction: () {
                        state.refreshSessionIfNeeded();
                        _loadHomeData();
                      },
                    ),
                  ),
                )
              else if (!_isLoading && _stores.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: GBEmptyState(
                      title: loc.isHindi
                          ? 'इस स्थान पर अभी कोई दुकान डिलीवरी नहीं कर रही है'
                          : 'No stores currently delivering to this location',
                      message: loc.isHindi
                          ? 'आपके चुने गए पते पर अभी कोई ऑनलाइन स्वीकृत दुकान उपलब्ध नहीं मिली। आप दूसरा पता चुन सकते हैं।'
                          : 'No approved online stores are currently delivering to your selected address. Try choosing another address or pull to refresh.',
                      actionLabel: loc.isHindi ? 'पता बदलें' : 'Change Location',
                      onAction: () {
                        Navigator.of(context)
                            .push(MaterialPageRoute(builder: (_) => const MapPickerScreen()))
                            .then((_) {
                          if (mounted) _loadHomeData();
                        });
                      },
                    ),
                  ),
                )
              else if (availableStores.isNotEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text(
                                  loc.isHindi ? 'उपलब्ध दुकानें (${availableStores.length})' : 'Available Stores (${availableStores.length})',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: GBTypography.titleMedium(context),
                                ),
                              ),
                              if (isFilteredByCategory)
                                TextButton(
                                  onPressed: () => setState(() => _selectedCategory = 'All'),
                                  child: Text(
                                    loc.isHindi ? 'सभी दिखाएं' : 'View All',
                                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          height: 186,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            itemCount: availableStores.length,
                            separatorBuilder: (_, __) => const SizedBox(width: 12),
                            itemBuilder: (context, idx) {
                              final store = availableStores[idx];
                              return SizedBox(
                                width: 176,
                                child: GBStoreCard(
                                  name: store.shopName,
                                  category: store.category,
                                  village: store.village,
                                  rating: store.rating,
                                  distanceKm: store.distanceKm,
                                  bannerUrl: store.bannerUrl,
                                  isOnline: store.isOnline,
                                  isHindi: loc.isHindi,
                                  onTap: () {
                                    Navigator.of(context).push(
                                      MaterialPageRoute(
                                        builder: (_) => StoreDetailsScreen(store: store),
                                      ),
                                    );
                                  },
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

              // Selected Category Header when products exist or loading
              if (_products.isNotEmpty || _isLoading)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            _selectedCategory == 'All'
                                ? loc.tr('popular_products')
                                : '${categoriesList.firstWhere((c) => c['id'] == _selectedCategory, orElse: () => {'name_en': _selectedCategory, 'name_hi': _selectedCategory})[loc.isHindi ? 'name_hi' : 'name_en']} (${filteredProducts.length})',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GBTypography.titleMedium(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

              if (_isLoading)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.all(40),
                    child: GBLoadingState(),
                  ),
                )
              else if (_stores.isNotEmpty && filteredProducts.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: GBEmptyState(
                      title: loc.tr('no_products_found'),
                      message: loc.isHindi
                          ? 'इस श्रेणी या खोज में कोई उत्पाद उपलब्ध नहीं है। कृपया अन्य श्रेणी या खोज शब्द आज़माएँ।'
                          : 'No products available in this category or search query. Try another category or search keyword.',
                      actionLabel: loc.isHindi ? 'सभी उत्पाद देखें' : 'View All Products',
                      onAction: () {
                        setState(() {
                          _selectedCategory = 'All';
                          _searchController.clear();
                        });
                      },
                    ),
                  ),
                )
              else
                for (final section in storeProductSections) ...[
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: GBColors.primary.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Icon(Icons.storefront_rounded, size: 16, color: GBColors.primary),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              loc.isHindi
                                  ? '${section.key?.shopName ?? "दुकान"} के उत्पाद'
                                  : 'Products from ${section.key?.shopName ?? "Store"}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                            ),
                          ),
                          if (section.key != null)
                            TextButton(
                              onPressed: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => StoreDetailsScreen(store: section.key!),
                                  ),
                                );
                              },
                              child: Text(
                                loc.isHindi ? 'दुकान खोलें' : 'View Store',
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                    sliver: SliverGrid(
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 2,
                        mainAxisSpacing: 12,
                        crossAxisSpacing: 12,
                        childAspectRatio: 0.68,
                      ),
                      delegate: SliverChildBuilderDelegate(
                        (context, index) {
                          final product = section.value[index];
                          final qty = state.getItemQuantity(product.id);
                          final store = section.key;
                          final storeName = store?.shopName ?? (loc.isHindi ? 'नज़दीकी दुकान' : 'Nearby Store');

                          return GBProductCard(
                            name: product.getLocalizedName(loc.isHindi),
                            unit: product.unit,
                            price: product.price,
                            mrp: product.mrp,
                            imageUrl: product.thumbnailUrl ?? product.imageUrl,
                            quantityInCart: qty,
                            onTap: () {
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => ProductDetailsScreen(
                                    product: product,
                                    storeName: storeName,
                                    storeLatitude: store?.latitude,
                                    storeLongitude: store?.longitude,
                                  ),
                                ),
                              );
                            },
                            onAdd: () {
                              if (product.hasSelectableVariants) {
                                Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => ProductDetailsScreen(
                                      product: product,
                                      storeName: storeName,
                                      storeLatitude: store?.latitude,
                                      storeLongitude: store?.longitude,
                                    ),
                                  ),
                                );
                                return;
                              }
                              state.addToCartWithValidation(
                                context,
                                product,
                                storeName,
                                storeLatitude: store?.latitude,
                                storeLongitude: store?.longitude,
                              );
                            },
                            onIncrement: () {
                              if (qty >= product.stockQuantity) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      loc.isHindi
                                          ? 'अधिकतम उपलब्ध स्टॉक (${product.stockQuantity}) कार्ट में है।'
                                          : 'Maximum available stock (${product.stockQuantity}) reached.',
                                    ),
                                  ),
                                );
                                return;
                              }
                              state.incrementItem(product.id);
                            },
                            onDecrement: () => state.decrementItem(product.id),
                          );
                        },
                        childCount: section.value.length,
                      ),
                    ),
                  ),
                ],
              const SliverToBoxAdapter(child: SizedBox(height: 80)),
            ],
          ),
        ),
      ),
    );
  }
}

Future<String?> showCustomerVoiceSearchSheet(
  BuildContext context, {
  required bool isHindiUi,
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _HomeVoiceSearchSheet(
      initialLocaleId: isHindiUi ? 'hi_IN' : 'en_IN',
      isHindiUi: isHindiUi,
    ),
  );
}

class _HomeVoiceSearchSheet extends StatefulWidget {
  final String initialLocaleId;
  final bool isHindiUi;

  const _HomeVoiceSearchSheet({
    required this.initialLocaleId,
    required this.isHindiUi,
  });

  @override
  State<_HomeVoiceSearchSheet> createState() => _HomeVoiceSearchSheetState();
}

class _HomeVoiceSearchSheetState extends State<_HomeVoiceSearchSheet> with WidgetsBindingObserver {
  String _localeId = 'hi_IN';
  String _liveTranscript = '';
  String? _errorMsg;
  bool _listening = false;
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    _localeId = widget.initialLocaleId;
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _beginListeningOnce();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      VoiceService.instance.stopListening();
      if (mounted) setState(() => _listening = false);
    }
  }

  @override
  void dispose() {
    _closed = true;
    WidgetsBinding.instance.removeObserver(this);
    VoiceService.instance.cancelListening();
    super.dispose();
  }

  Future<void> _beginListeningOnce() async {
    if (!mounted || _closed) return;
    setState(() {
      _listening = true;
      _errorMsg = null;
    });

    final ok = await VoiceService.instance.startListening(
      localeId: _localeId,
      listenMode: stt.ListenMode.search,
      listenFor: const Duration(seconds: 20),
      pauseFor: const Duration(seconds: 3),
      onResult: (text, isFinal) {
        if (!mounted || _closed) return;
        final clean = text.trim();
        setState(() {
          if (clean.isNotEmpty) _liveTranscript = clean;
          if (isFinal) _listening = false;
        });
        if (isFinal && clean.isNotEmpty && !_closed) {
          _closed = true;
          Navigator.of(context).pop(clean);
        }
      },
      onStatus: (status) {
        if (!mounted || _closed) return;
        if (status == 'done' || status == 'notListening') {
          setState(() => _listening = false);
        }
      },
      onError: (err) {
        if (!mounted || _closed) return;
        setState(() {
          _listening = false;
          _errorMsg = err;
        });
      },
    );

    if (!ok && mounted && !_closed) {
      setState(() {
        _listening = false;
        _errorMsg ??= 'speech_unavailable';
      });
    }
  }

  Future<void> _stopAndApply() async {
    final captured = await VoiceService.instance.stopListening();
    if (!mounted || _closed) return;
    final finalText = _liveTranscript.trim().isNotEmpty ? _liveTranscript.trim() : captured;
    _closed = true;
    Navigator.of(context).pop(finalText);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isHi = widget.isHindiUi;

    return Container(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
      decoration: BoxDecoration(
        color: isDark ? GBColors.surfaceDark : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(color: Colors.grey.withAlpha(80), borderRadius: BorderRadius.circular(2)),
            ),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                ChoiceChip(
                  label: const Text('हिंदी', style: TextStyle(fontSize: 12)),
                  selected: _localeId == 'hi_IN',
                  onSelected: (_) {
                    if (_localeId == 'hi_IN') return;
                    setState(() => _localeId = 'hi_IN');
                    _beginListeningOnce();
                  },
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: const Text('English', style: TextStyle(fontSize: 12)),
                  selected: _localeId == 'en_IN',
                  onSelected: (_) {
                    if (_localeId == 'en_IN') return;
                    setState(() => _localeId = 'en_IN');
                    _beginListeningOnce();
                  },
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              _listening
                  ? (isHi ? 'सुन रहे हैं... उत्पाद का नाम बोलें' : 'Listening... Speak product name')
                  : (_errorMsg != null
                      ? (isHi ? 'माइक या स्पीच पहचान उपलब्ध नहीं हुई' : 'Could not capture audio')
                      : (isHi ? 'बोलने के लिए माइक दबाएं' : 'Tap microphone to speak')),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            InkWell(
              borderRadius: BorderRadius.circular(40),
              onTap: _listening ? _stopAndApply : _beginListeningOnce,
              child: Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: (_listening ? GBColors.primary : Colors.grey).withAlpha(30),
                  border: Border.all(color: _listening ? GBColors.primary : Colors.grey, width: 2),
                ),
                child: Icon(
                  _listening ? Icons.mic : Icons.mic_none,
                  color: _listening ? GBColors.primary : Colors.grey,
                  size: 34,
                ),
              ),
            ),
            const SizedBox(height: 14),
            if (_liveTranscript.isNotEmpty)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: GBColors.primary.withAlpha(20),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '"$_liveTranscript"',
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  textAlign: TextAlign.center,
                ),
              ),
            if (_errorMsg != null) ...[
              const SizedBox(height: 8),
              Text(
                isHi
                    ? 'माइक्रोफ़ोन अनुमति जांचें या नीचे शब्दों में से चुनें।'
                    : 'Check microphone permission, tap Retry, or pick a quick suggestion.',
                style: const TextStyle(fontSize: 12, color: GBColors.warning),
                textAlign: TextAlign.center,
              ),
            ],
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                'Tata Salt',
                isHi ? 'आलू' : 'Potato',
                isHi ? 'सरसों तेल' : 'Mustard Oil',
                isHi ? 'चक्की आटा' : 'Chakki Atta',
              ].map((phrase) {
                return ActionChip(
                  label: Text(phrase, style: const TextStyle(fontSize: 12)),
                  onPressed: () {
                    if (_closed) return;
                    _closed = true;
                    Navigator.of(context).pop(phrase);
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                TextButton(
                  onPressed: () {
                    _closed = true;
                    Navigator.of(context).pop(null);
                  },
                  child: Text(isHi ? 'रद्द करें' : 'Cancel'),
                ),
                const SizedBox(width: 12),
                if (_liveTranscript.isNotEmpty)
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary, foregroundColor: Colors.white),
                    onPressed: _stopAndApply,
                    child: Text(isHi ? 'खोजें' : 'Search'),
                  )
                else if (!_listening)
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary, foregroundColor: Colors.white),
                    onPressed: _beginListeningOnce,
                    child: Text(isHi ? 'फिर से सुनें' : 'Retry'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
