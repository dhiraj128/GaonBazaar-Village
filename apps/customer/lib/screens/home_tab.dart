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
import 'monthly_ration_screen.dart';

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
  String _selectedCategory = 'All';
  bool _isSearchListening = false;

  static const List<List<String>> _hinglishSynonyms = [
    ['salt', 'namak', 'tata salt', 'नमक', 'टाटा नमक'],
    ['potato', 'potatoes', 'aloo', 'alu', 'aalu', 'आलू'],
    ['onion', 'onions', 'pyaz', 'pyaaz', 'प्याज', 'प्याज़'],
    ['tomato', 'tomatoes', 'tamatar', 'टमाटर'],
    ['milk', 'doodh', 'dudh', 'दूध'],
    ['atta', 'aata', 'wheat', 'flour', 'gehu', 'आटा', 'गेहूं'],
    ['rice', 'chawal', 'sonam', 'चावल', 'सोनम'],
    ['sugar', 'cheeni', 'chini', 'shakkar', 'चीनी', 'शक्कर'],
    ['mustard', 'oil', 'tel', 'sarson', 'सरसों', 'तेल'],
    ['dal', 'arhar', 'toor', 'masoor', 'moong', 'दाल', 'अरहर'],
    ['tea', 'chai', 'chaipatti', 'चाय', 'चायपत्ती'],
    ['soap', 'sabun', 'सैनिटाइज़र', 'साबुन'],
    ['detergent', 'surf', 'surf excel', 'ghadi', 'सर्फ', 'डिटर्जेंट'],
    ['biscuit', 'biscuits', 'parle', 'बिस्कुट'],
    ['toothpaste', 'paste', 'brush', 'टूथपेस्ट'],
  ];

  final List<Map<String, dynamic>> _categories = [
    {'id': 'All', 'name_hi': 'सभी', 'name_en': 'All', 'icon': Icons.grid_view_rounded},
    {'id': 'Grocery', 'name_hi': 'किराना', 'name_en': 'Grocery', 'icon': Icons.shopping_basket_rounded},
    {'id': 'General', 'name_hi': 'जनरल स्टोर', 'name_en': 'General Store', 'icon': Icons.storefront_rounded},
    {'id': 'Vegetables', 'name_hi': 'ताज़ी सब्ज़ी', 'name_en': 'Vegetables', 'icon': Icons.eco_rounded},
    {'id': 'Dairy', 'name_hi': 'दूध व डेयरी', 'name_en': 'Dairy', 'icon': Icons.water_drop_rounded},
    {'id': 'Snacks', 'name_hi': 'नाश्ता व स्नैक्स', 'name_en': 'Snacks', 'icon': Icons.cookie_rounded},
    {'id': 'Household', 'name_hi': 'घरेलू सामान', 'name_en': 'Household', 'icon': Icons.cleaning_services_rounded},
    {'id': 'PersonalCare', 'name_hi': 'पर्सनल केयर', 'name_en': 'Personal Care', 'icon': Icons.face_retouching_natural_rounded},
    {'id': 'Kitchen', 'name_hi': 'रसोई का सामान', 'name_en': 'Kitchen', 'icon': Icons.kitchen_rounded},
    {'id': 'Stationery', 'name_hi': 'स्टेशनरी व पढ़ाई', 'name_en': 'Stationery', 'icon': Icons.menu_book_rounded},
    {'id': 'Electrical', 'name_hi': 'बिजली सामान', 'name_en': 'Electrical', 'icon': Icons.lightbulb_rounded},
    {'id': 'Pooja', 'name_hi': 'पूजा सामग्री', 'name_en': 'Pooja', 'icon': Icons.wb_sunny_rounded},
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadHomeData();
    });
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

    // Fetch strictly approved online stores within 8.0 km radius of customer's location
    final storesRes = await state.apiClient.getNearbyStores(
      latitude: lat,
      longitude: lng,
      radiusKm: 8.0,
      featuredOnly: false,
    );

    if (!mounted) return;
    if (storesRes.isSuccess && storesRes.data != null && storesRes.data!.isNotEmpty) {
      final onlineStores = storesRes.data!.where((s) => s.isApproved && s.isOnline).toList();
      final List<GBProduct> merged = [];
      for (final st in onlineStores.take(5)) {
        final prodsRes = await state.apiClient.getStoreProducts(st.id);
        if (prodsRes.isSuccess && prodsRes.data != null && prodsRes.data!.isNotEmpty) {
          merged.addAll(prodsRes.data!);
        }
      }
      if (!mounted) return;
      setState(() {
        _stores = onlineStores;
        _products = merged;
        _isLoading = false;
      });
    } else {
      setState(() {
        _stores = [];
        _products = [];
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

    final hay = '${p.nameEn} ${p.nameHi} ${p.category} ${p.unit}'.toLowerCase();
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
    final filteredProducts = _products.where((p) {
      if (_selectedCategory != 'All') {
        final catMatches = p.category.toLowerCase() == _selectedCategory.toLowerCase();
        final generalMatches = _selectedCategory == 'General' &&
            ['household', 'personalcare', 'stationery', 'kitchen', 'general'].contains(p.category.toLowerCase());
        if (!catMatches && !generalMatches) {
          return false;
        }
      }
      return _matchesSearchQuery(p, query);
    }).toList();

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
                                    ? '${state.selectedAddress.village}${state.selectedAddress.block.isNotEmpty ? ", ${state.selectedAddress.block}" : ""}'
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
                                body: n.body,
                                time: timeStr,
                                isRead: n.isRead,
                                type: n.type,
                              );
                            }).toList(),
                            onMarkAllRead: state.markAllNotificationsRead,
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

              // Monthly Ration Quick Entry Banner
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => MonthlyRationScreen(onNavigateTab: widget.onTabChange),
                        ),
                      );
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            GBColors.primary.withValues(alpha: 0.14),
                            GBColors.primary.withValues(alpha: 0.05),
                          ],
                        ),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: GBColors.primary.withValues(alpha: 0.3)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.list_alt_rounded, color: GBColors.primary, size: 26),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  loc.isHindi ? 'मासिक राशन सूची' : 'Monthly Ration List',
                                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  loc.isHindi
                                      ? 'अपना मासिक किराना बनाएं, पास की दुकान में स्टॉक जांचें व 1-टैप कार्ट में जोड़ें'
                                      : 'Save monthly staples, check 8 km stock & add to cart in one tap',
                                  style: TextStyle(fontSize: 11, color: isDark ? Colors.white70 : Colors.black87),
                                ),
                              ],
                            ),
                          ),
                          const Icon(Icons.arrow_forward_ios, size: 14, color: GBColors.primary),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

              // Categories
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: 12, bottom: 6),
                  child: SizedBox(
                    height: 82,
                    child: ListView.builder(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      itemCount: _categories.length,
                      itemBuilder: (context, index) {
                        final cat = _categories[index];
                        final isSelected = _selectedCategory == cat['id'];
                        final name = loc.isHindi ? cat['name_hi'] : cat['name_en'];

                        return Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: InkWell(
                            onTap: () {
                              setState(() {
                                _selectedCategory = cat['id'] as String;
                              });
                            },
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              width: 76,
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              decoration: BoxDecoration(
                                color: isSelected ? GBColors.primary.withAlpha(30) : Colors.transparent,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: isSelected ? GBColors.primary : Colors.transparent,
                                  width: 1.5,
                                ),
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(8),
                                    decoration: BoxDecoration(
                                      color: isSelected
                                          ? GBColors.primary
                                          : (isDark ? GBColors.surfaceDark : Colors.white),
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: isDark ? GBColors.borderDark : GBColors.borderLight,
                                      ),
                                    ),
                                    child: Icon(
                                      cat['icon'] as IconData,
                                      size: 20,
                                      color: isSelected ? Colors.white : GBColors.primary,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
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

              // Nearby Stores Section (Strictly within 8.0 km of selected location / GPS)
              if (_locationRequired && _stores.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: GBEmptyState(
                      title: loc.isHindi ? 'अपना डिलीवरी स्थान चुनें' : 'Set Your Delivery Location',
                      message: loc.isHindi
                          ? '8.0 किमी के भीतर सक्रिय दुकानें और ताज़ा उत्पाद देखने के लिए अपना पता चुनें या GPS चालू करें।'
                          : 'Choose a delivery address or allow GPS to view approved stores delivering within 8.0 km.',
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
              else if (!_isLoading && _stores.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: GBEmptyState(
                      title: loc.isHindi
                          ? 'इस स्थान पर अभी कोई दुकान डिलीवरी नहीं कर रही है'
                          : 'No stores currently delivering to this location',
                      message: loc.isHindi
                          ? 'आपके चुने गए पते के 8.0 किमी के भीतर कोई ऑनलाइन स्वीकृत दुकान नहीं मिली। आप दूसरा पता चुन सकते हैं।'
                          : 'No approved online stores were found within 8.0 km of your address. Try selecting another address or pull to refresh.',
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
              else if (_stores.isNotEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                loc.tr('featured_stores'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GBTypography.titleMedium(context),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: GBColors.primary.withAlpha(25),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                loc.isHindi ? '8.0 किमी दायरा' : '8.0 km radius',
                                style: const TextStyle(
                                  fontSize: 10,
                                  color: GBColors.primary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: GBStoreCard(
                                name: _stores[0].shopName,
                                category: _stores[0].category,
                                village: _stores[0].village,
                                rating: _stores[0].rating,
                                distanceKm: _stores[0].distanceKm ?? 0.8,
                                bannerUrl: _stores[0].bannerUrl,
                                isOnline: _stores[0].isOnline,
                                onTap: () {
                                  Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => StoreDetailsScreen(store: _stores[0]),
                                    ),
                                  );
                                },
                              ),
                            ),
                            if (_stores.length > 1) ...[
                              const SizedBox(width: 10),
                              Expanded(
                                child: GBStoreCard(
                                  name: _stores[1].shopName,
                                  category: _stores[1].category,
                                  village: _stores[1].village,
                                  rating: _stores[1].rating,
                                  distanceKm: _stores[1].distanceKm ?? 2.1,
                                  bannerUrl: _stores[1].bannerUrl,
                                  isOnline: _stores[1].isOnline,
                                  onTap: () {
                                    Navigator.of(context).push(
                                      MaterialPageRoute(
                                        builder: (_) => StoreDetailsScreen(store: _stores[1]),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ),

              // Product Grid
              if (_products.isNotEmpty || _isLoading)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                    child: Text(
                      loc.tr('popular_products'),
                      style: GBTypography.titleMedium(context),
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
              else if (filteredProducts.isNotEmpty)
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  sliver: SliverGrid(
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 12,
                      childAspectRatio: 0.68,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (context, index) {
                        final product = filteredProducts[index];
                        final qty = state.getItemQuantity(product.id);
                        final store = _stores.isNotEmpty
                            ? _stores.firstWhere(
                                (s) => s.id == product.storeId,
                                orElse: () => _stores[0],
                              )
                            : null;
                        final storeName = store?.shopName ?? 'Nearby Store';

                        return GBProductCard(
                          name: product.getLocalizedName(loc.isHindi),
                          unit: product.unit,
                          price: product.price,
                          mrp: product.mrp,
                          imageUrl: product.imageUrl,
                          quantityInCart: qty,
                          onTap: () {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => ProductDetailsScreen(
                                  product: product,
                                  storeName: storeName,
                                ),
                              ),
                            );
                          },
                          onAdd: () => state.addToCart(
                            product,
                            storeName,
                            storeLatitude: store?.latitude,
                            storeLongitude: store?.longitude,
                          ),
                          onIncrement: () => state.incrementItem(product.id),
                          onDecrement: () => state.decrementItem(product.id),
                        );
                      },
                      childCount: filteredProducts.length,
                    ),
                  ),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 80)),
            ],
          ),
        ),
      ),
    );
  }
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
