import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:design_system/design_system.dart';
import 'package:geolocator/geolocator.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import '../state/app_state.dart';
import '../services/voice_service.dart';
import '../services/verified_product_images.dart';
import '../widgets/customer_catalog_helpers.dart';
import '../widgets/service_checking_view.dart';
import '../widgets/service_unreachable_view.dart';
import 'categories_tab.dart';
import 'store_details_screen.dart';
import 'map_picker_screen.dart';

class HomeTab extends StatefulWidget {
  final Function(int) onTabChange;
  final String? featuredCollectionId;
  final bool initialServiceCheckDone;
  final double? initialResolvedLat;
  final double? initialResolvedLng;
  final VoidCallback? onRequestAddressChange;

  const HomeTab({
    super.key,
    required this.onTabChange,
    this.featuredCollectionId,
    this.initialServiceCheckDone = false,
    this.initialResolvedLat,
    this.initialResolvedLng,
    this.onRequestAddressChange,
  });

  @override
  State<HomeTab> createState() => _HomeTabState();
}

class _HomeTabState extends State<HomeTab> {
  static const MethodChannel _homeVoiceChannel = MethodChannel('com.gaonbazaar.customer/tts');
  final TextEditingController _searchController = TextEditingController();
  final PageController _bannerPageController = PageController();
  int _featuredCollectionIndex = 0;
  List<GBStore> _stores = [];
  List<GBProduct> _products = [];
  bool _isLoading = true;
  bool _locationRequired = false;
  bool _networkError = false;
  bool _appliedInitialCheck = false;
  bool _checkingGpsPhase = true;
  double? _lastResolvedLat;
  double? _lastResolvedLng;
  DateTime? _lastHomeSyncAt;
  String _selectedCategory = 'All';
  String _selectedSubcategory = 'All';
  bool _isSearchListening = false;
  int _homeListenSeq = 0;

  static final List<Map<String, dynamic>> _defaultCategories = [
    {'id': 'All', 'name_hi': 'सभी', 'name_en': 'All', 'icon': Icons.grid_view_rounded, 'image_url': ''},
    for (final grp in GBCustomerCategoryGroup.mainGroups)
      {
        'id': grp.id,
        'name_hi': grp.nameHi,
        'name_en': grp.nameEn,
        'icon': _iconFromKey(grp.iconKey),
        'image_url': '',
        'members': grp.memberCategoryIds,
      },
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
      case 'devices':
      case 'devices_other':
      case 'tv':
        return Icons.devices_other_rounded;
      case 'blender':
        return Icons.blender_rounded;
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
    final activeCats = state.categories.where((c) => c.isActive).toList();
    final Map<String, List<GBCategory>> grouped = {};
    for (final c in activeCats) {
      final grpId = (c.mainCategoryId != null && c.mainCategoryId!.isNotEmpty)
          ? c.mainCategoryId!
          : GBCustomerCategoryGroup.mainGroupIdForRaw(c.id);
      grouped.putIfAbsent(grpId, () => []).add(c);
    }

    final List<Map<String, dynamic>> out = [_defaultCategories.first];
    for (final grp in GBCustomerCategoryGroup.mainGroups) {
      final members = grouped[grp.id] ?? const <GBCategory>[];
      String? imageUrl;
      for (final m in members) {
        if (m.imageUrl != null && m.imageUrl!.trim().isNotEmpty) {
          imageUrl = m.imageUrl!.trim();
          break;
        }
      }
      out.add({
        'id': grp.id,
        'name_hi': members.isNotEmpty && members.first.mainCategoryHi != null && members.first.mainCategoryHi!.isNotEmpty
            ? members.first.mainCategoryHi!
            : grp.nameHi,
        'name_en': members.isNotEmpty && members.first.mainCategoryEn != null && members.first.mainCategoryEn!.isNotEmpty
            ? members.first.mainCategoryEn!
            : grp.nameEn,
        'icon': _iconFromKey(grp.iconKey),
        'image_url': imageUrl ?? '',
        'members': members.isNotEmpty ? members.map((m) => m.id).toList() : grp.memberCategoryIds,
      });
    }
    return out;
  }

  Set<String> _memberRawCategoryIds(CustomerAppState state, String selectedCatId) {
    final clean = selectedCatId.trim().toLowerCase();
    final grp = GBCustomerCategoryGroup.findById(clean);
    final set = <String>{clean};
    if (grp != null) {
      set.addAll(grp.memberCategoryIds.map((m) => m.toLowerCase()));
      set.add(grp.nameEn.toLowerCase());
      set.add(grp.nameHi.toLowerCase());
    }
    for (final c in state.categories) {
      final resolvedGroup = (c.mainCategoryId != null && c.mainCategoryId!.isNotEmpty)
          ? c.mainCategoryId!.trim().toLowerCase()
          : GBCustomerCategoryGroup.mainGroupIdForRaw(c.id);
      if (resolvedGroup == clean) {
        set.add(c.id.toLowerCase());
        set.add(c.nameEn.toLowerCase());
        set.add(c.nameHi.toLowerCase());
      }
    }
    return set;
  }

  List<Map<String, String>> _resolvedSubcategoryChips(CustomerAppState state) {
    if (_selectedCategory == 'All') return const [];
    final memberIds = _memberRawCategoryIds(state, _selectedCategory);
    final List<Map<String, String>> chips = [
      {'id': 'All', 'name_en': 'All', 'name_hi': 'सभी'},
    ];
    final seenIds = <String>{'All'};
    final matchingApiCats = state.categories
        .where((c) => c.isActive && memberIds.contains(c.id.toLowerCase()))
        .toList();

    if (matchingApiCats.length > 1) {
      for (final c in matchingApiCats) {
        final cid = 'cat:${c.id}';
        if (seenIds.add(cid)) {
          chips.add({'id': cid, 'name_en': c.nameEn, 'name_hi': c.nameHi});
        }
      }
    } else {
      final grp = GBCustomerCategoryGroup.findById(_selectedCategory);
      if (grp != null && grp.memberCategoryIds.length > 1) {
        for (final rawId in grp.memberCategoryIds) {
          final cid = 'cat:$rawId';
          if (seenIds.add(cid)) {
            chips.add({'id': cid, 'name_en': _prettyRawCategory(rawId, false), 'name_hi': _prettyRawCategory(rawId, true)});
          }
        }
      }
    }

    // Also include granular product subcategories inside current main group
    for (final p in _products) {
      if (!memberIds.contains(p.category.toLowerCase())) continue;
      final sub = (p.subcategory ?? '').trim();
      if (sub.isNotEmpty && seenIds.add('sub:$sub')) {
        chips.add({'id': 'sub:$sub', 'name_en': sub, 'name_hi': sub});
      }
    }
    return chips.length > 2 ? chips : const [];
  }

  static String _prettyRawCategory(String raw, bool isHi) {
    switch (raw.toLowerCase()) {
      case 'mobiles':
        return isHi ? 'मोबाइल व टैबलेट' : 'Mobiles & Tablets';
      case 'laptops':
        return isHi ? 'लैपटॉप' : 'Laptops';
      case 'electronics':
        return isHi ? 'टीवी व इलेक्ट्रॉनिक्स' : 'TVs & Electronics';
      case 'mobileaccessories':
        return isHi ? 'मोबाइल एक्सेसरीज़' : 'Mobile Accessories';
      case 'electrical':
        return isHi ? 'बिजली सामान' : 'Electrical & Bulbs';
      case 'grocery':
        return isHi ? 'किराना व राशन' : 'Staples & Grocery';
      case 'snacks':
        return isHi ? 'पैकेट स्नैक्स व बिस्कुट' : 'Packaged Snacks';
      case 'vegetables':
        return isHi ? 'ताज़ी सब्ज़ी' : 'Vegetables';
      case 'fruits':
        return isHi ? 'ताज़े फल' : 'Fruits';
      case 'fashion':
        return isHi ? 'कपड़े व फ़ैशन' : 'Fashion';
      case 'footwear':
        return isHi ? 'जूते व चप्पल' : 'Footwear';
      case 'beauty':
        return isHi ? 'सौंदर्य उत्पाद' : 'Beauty';
      case 'personalcare':
        return isHi ? 'पर्सनल केयर' : 'Personal Care';
      case 'kitchen':
        return isHi ? 'रसोई सामान' : 'Kitchen';
      case 'household':
        return isHi ? 'घरेलू सामान' : 'Household';
      default:
        return raw;
    }
  }

  @override
  void initState() {
    super.initState();
    if (!widget.initialServiceCheckDone) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_appliedInitialCheck) {
          _loadHomeData(silent: _stores.isNotEmpty);
        }
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppStateProvider.of(context);
    if (widget.initialServiceCheckDone && !_appliedInitialCheck) {
      _appliedInitialCheck = true;
      final onlineStores =
          state.browseStores.where((s) => s.isApproved && s.isOnline).toList();
      _stores = onlineStores;
      _products = onlineStores
          .expand((st) => state.browseProductsByStore[st.id] ?? const <GBProduct>[])
          .toList();
      _lastResolvedLat = widget.initialResolvedLat ?? state.lastResolvedLatitude;
      _lastResolvedLng = widget.initialResolvedLng ?? state.lastResolvedLongitude;
      _locationRequired = false;
      _networkError = !state.lastBrowseFetchSucceeded && onlineStores.isEmpty;
      _isLoading = false;
      _lastHomeSyncAt = DateTime.now();
      return;
    }
    if (_stores.isEmpty && state.hasCurrentBrowseCatalog && state.browseStores.isNotEmpty) {
      _stores = List<GBStore>.from(state.browseStores);
      _products = state.browseProductsByStore.values.expand((e) => e).toList();
      _lastResolvedLat = state.selectedAddress.latitude;
      _lastResolvedLng = state.selectedAddress.longitude;
      _locationRequired = false;
      _networkError = false;
      _isLoading = false;
    }
    if (_locationRequired && !_isLoading && state.hasConfirmedAddress && _stores.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_isLoading) _loadHomeData(force: true);
      });
    }
  }

  @override
  void didUpdateWidget(covariant HomeTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.featuredCollectionId != oldWidget.featuredCollectionId &&
        widget.featuredCollectionId != null) {
      final cols = _activeFeaturedCollections();
      final idx = cols.indexWhere((c) => c.id == widget.featuredCollectionId);
      if (idx >= 0 && idx != _featuredCollectionIndex) {
        setState(() => _featuredCollectionIndex = idx);
        if (_bannerPageController.hasClients) {
          _bannerPageController.jumpToPage(idx);
        }
      }
    }
  }

  @override
  void dispose() {
    _homeListenSeq++;
    if (_isSearchListening) {
      _homeVoiceChannel.invokeMethod<void>('assistantCancel').catchError((_) {});
      VoiceService.instance.cancelListening();
    }
    _searchController.dispose();
    _bannerPageController.dispose();
    super.dispose();
  }

  Future<void> _loadHomeData({bool silent = false, bool force = false}) async {
    if (!force &&
        _stores.isNotEmpty &&
        _lastHomeSyncAt != null &&
        DateTime.now().difference(_lastHomeSyncAt!) < const Duration(seconds: 45)) {
      if (mounted && _isLoading) {
        setState(() => _isLoading = false);
      }
      return;
    }
    if (!silent || _stores.isEmpty) {
      setState(() {
        _isLoading = true;
        _checkingGpsPhase = true;
        _locationRequired = false;
        _networkError = false;
      });
    } else {
      _locationRequired = false;
      _networkError = false;
    }
    final state = AppStateProvider.of(context);
    if (force || !state.launchOfferActive) {
      state.fetchAppConfig();
    }
    double? lat;
    double? lng;

    if (state.hasConfirmedAddress) {
      lat = state.selectedAddress.latitude;
      lng = state.selectedAddress.longitude;
    } else if (_lastResolvedLat != null &&
        _lastResolvedLng != null &&
        (_lastResolvedLat != 0.0 || _lastResolvedLng != 0.0)) {
      lat = _lastResolvedLat;
      lng = _lastResolvedLng;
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

    _lastResolvedLat = lat;
    _lastResolvedLng = lng;
    if (mounted && _checkingGpsPhase && _isLoading) {
      setState(() => _checkingGpsPhase = false);
    }

    // Reuse shared in-flight/cached browse catalog fetch across Home + Categories (SWR, zero duplicate calls).
    final hadStores = _stores.isNotEmpty || state.browseStores.isNotEmpty;
    await state.refreshBrowseCatalogIfNeeded(
      force: force,
      overrideLatitude: lat,
      overrideLongitude: lng,
    );

    if (!mounted) return;
    if (!state.lastBrowseFetchSucceeded && state.browseStores.isEmpty) {
      setState(() {
        _networkError = true;
        _isLoading = false;
      });
    } else if (state.browseStores.isNotEmpty) {
      final onlineStores = state.browseStores.where((s) => s.isApproved && s.isOnline).toList();
      final merged = onlineStores
          .expand((st) => state.browseProductsByStore[st.id] ?? const <GBProduct>[])
          .toList();
      _lastHomeSyncAt = DateTime.now();
      setState(() {
        _stores = onlineStores;
        _products = merged;
        _networkError = false;
        _isLoading = false;
      });
    } else if (!state.lastBrowseFetchSucceeded && hadStores) {
      // Weak network failure: retain previously displayed stores/products instead of wiping blank.
      setState(() {
        _networkError = true;
        _isLoading = false;
      });
    } else {
      setState(() {
        _stores = [];
        _products = [];
        _networkError = false;
        _isLoading = false;
      });
    }
  }

  Future<void> _stopHomeVoiceSearch() async {
    _homeListenSeq++;
    if (mounted) {
      setState(() => _isSearchListening = false);
    }
    try {
      await _homeVoiceChannel.invokeMethod<void>('assistantCancel');
    } catch (_) {}
    await VoiceService.instance.cancelListening();
  }

  Future<void> _openHomeSearchMicDialog() async {
    if (!mounted) return;
    if (_isSearchListening) {
      await _stopHomeVoiceSearch();
      return;
    }
    final loc = GBLocalizations.of(context);
    final seq = ++_homeListenSeq;
    setState(() => _isSearchListening = true);

    await VoiceService.instance.stopSpeaking();
    final hasMicPermission = await VoiceService.instance.initialize();
    if (!mounted || seq != _homeListenSeq) return;
    if (!hasMicPermission) {
      setState(() => _isSearchListening = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            VoiceService.formatFriendlySpeechError('permission', isHi: loc.isHindi),
          ),
          duration: const Duration(seconds: 3),
        ),
      );
      return;
    }

    try {
      final result = await _homeVoiceChannel.invokeMapMethod<String, dynamic>(
        'assistantListen',
        {
          'locale': loc.isHindi ? 'hi-IN' : 'en-IN',
        },
      ).timeout(const Duration(seconds: 25));
      if (!mounted || seq != _homeListenSeq) return;
      setState(() => _isSearchListening = false);
      final recognized = (result?['text']?.toString() ?? '').trim();
      if (recognized.isNotEmpty) {
        _applySearchText(recognized);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              loc.isHindi ? 'कुछ सुनाई नहीं दिया, फिर से बोलें।' : "Didn't catch that. Tap mic to try again.",
            ),
            duration: const Duration(seconds: 2),
          ),
        );
      }
      return;
    } on MissingPluginException {
      // Headless widget tests without native Android MethodChannel fall back to VoiceService.
    } on PlatformException catch (e) {
      if (!mounted || seq != _homeListenSeq) return;
      if (e.code == 'speech_9' || e.code == 'speech_3') {
        setState(() => _isSearchListening = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              VoiceService.formatFriendlySpeechError(
                e.code == 'speech_9' ? 'permission' : 'audio',
                isHi: loc.isHindi,
              ),
            ),
            duration: const Duration(seconds: 2),
          ),
        );
        return;
      }
      // Fall back to VoiceService speech_to_text if native recognizer channel hit transient availability issues.
    } catch (_) {
      // Fall back to VoiceService cleanly.
    }

    await VoiceService.instance.startListening(
      localeId: loc.isHindi ? 'hi_IN' : 'en_IN',
      listenMode: stt.ListenMode.search,
      listenFor: const Duration(seconds: 15),
      pauseFor: const Duration(seconds: 3),
      onResult: (text, isFinal) {
        if (!mounted || seq != _homeListenSeq) return;
        final clean = text.trim();
        if (clean.isNotEmpty) {
          _applySearchText(clean);
        }
        if (isFinal) {
          setState(() => _isSearchListening = false);
        }
      },
      onStatus: (status) {
        if (!mounted || seq != _homeListenSeq) return;
        if (status == 'done' || status == 'notListening') {
          setState(() => _isSearchListening = false);
        }
      },
      onError: (_) {
        if (!mounted || seq != _homeListenSeq) return;
        setState(() => _isSearchListening = false);
      },
    );
  }

  void _applySearchText(String text) {
    final trimmed = text.trim();
    setState(() {
      _searchController.text = trimmed;
      _searchController.selection = TextSelection.collapsed(offset: trimmed.length);
    });
  }

  bool _matchesSearchQuery(GBProduct p, String rawQuery) =>
      CustomerCatalogHelpers.matchesSearchQuery(p, rawQuery);

  String _formattedSelectedAddress(CustomerAppState state, bool isHindi) {
    if (!state.hasConfirmedAddress) {
      return isHindi ? 'डिलीवरी पता चुनें' : 'Select delivery location';
    }
    final headline = state.selectedAddress.displayHeadline;
    if (headline.isEmpty) {
      return isHindi ? 'डिलीवरी पता चुनें' : 'Select delivery location';
    }
    return headline;
  }

  double? _distanceForStore(CustomerAppState state, GBStore store) {
    if (store.distanceKm != null && store.distanceKm! > 0) {
      return store.distanceKm;
    }
    if (!state.hasConfirmedAddress || store.latitude == 0 || store.longitude == 0) {
      return null;
    }
    return Geolocator.distanceBetween(
          state.selectedAddress.latitude,
          state.selectedAddress.longitude,
          store.latitude,
          store.longitude,
        ) /
        1000.0;
  }

  Map<String, List<GBProduct>> _groupedProductsByStore() {
    final Map<String, List<GBProduct>> out = {};
    for (final p in _products) {
      out.putIfAbsent(p.storeId, () => []).add(p);
    }
    return out;
  }

  List<GBProduct> _prioritizeForDisplay(List<GBProduct> items) {
    if (items.length <= 1) return items;
    final inStockVerified = <GBProduct>[];
    final inStockPlaceholder = <GBProduct>[];
    final outOfStock = <GBProduct>[];
    for (final p in items) {
      if (!p.inStock || p.stockQuantity <= 0) {
        outOfStock.add(p);
      } else if (VerifiedProductImages.resolveImageUrl(p).isNotEmpty) {
        inStockVerified.add(p);
      } else {
        inStockPlaceholder.add(p);
      }
    }
    return [...inStockVerified, ...inStockPlaceholder, ...outOfStock];
  }

  void _openMapPickerAndReload() {
    if (widget.onRequestAddressChange != null) {
      widget.onRequestAddressChange!();
      return;
    }
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const MapPickerScreen()))
        .then((_) {
      if (mounted) _loadHomeData(force: true);
    });
  }

  void _openCategoryBrowse({
    String? groupId,
    String? subcategoryId,
    required List<GBStore> availableStores,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CategoriesTab(
          onTabChange: widget.onTabChange,
          initialGroupId: groupId,
          initialSubcategoryId: subcategoryId,
          initialStores: availableStores,
          initialProductsByStore: _groupedProductsByStore(),
          showBackButton: true,
        ),
      ),
    );
  }

  List<CustomerSeasonalCollectionSpec> _activeFeaturedCollections() {
    final all = CustomerCatalogHelpers.seasonalCollections;
    if (_products.isEmpty) return all;
    final available = all.where((col) {
      return _products.any(
        (p) => CustomerCatalogHelpers.productMatchesFilter(
          p,
          groupOrRawId: col.groupId,
          subcategoryFilter: col.subcategoryRawId,
        ),
      );
    }).toList();
    return available.isNotEmpty ? available : all;
  }

  void _selectFeaturedCollectionIndex(int index, int count) {
    if (count <= 0) return;
    final wrapped = ((index % count) + count) % count;
    setState(() => _featuredCollectionIndex = wrapped);
    if (_bannerPageController.hasClients) {
      _bannerPageController.animateToPage(
        wrapped,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    }
  }

  Widget _buildBrandLogoEmblem() {
    return Container(
      key: const ValueKey('home_brand_logo'),
      width: 42,
      height: 42,
      decoration: BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white.withValues(alpha: 0.92), width: 1.5),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.16),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: ClipOval(
        child: Padding(
          padding: const EdgeInsets.all(1.5),
          child: Image.asset(
            'assets/images/apna_gaonbazaar_logo.jpg',
            fit: BoxFit.contain,
            filterQuality: FilterQuality.high,
          ),
        ),
      ),
    );
  }

  Widget _buildPinnedBrandHeader(
    CustomerAppState state,
    bool isHindi,
    bool isDark,
  ) {
    final headerBg = isDark ? GBColors.surfaceDark : CustomerPalette.homeHeaderTop;
    return Container(
      key: const ValueKey('home_pinned_brand_header'),
      color: headerBg,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
          child: Row(
            children: [
              _buildBrandLogoEmblem(),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      isHindi ? 'अपना गाँवबाज़ार' : 'Apna GaonBazaar',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.2,
                        color: Colors.white,
                        height: 1.15,
                      ),
                    ),
                    Text(
                      isHindi ? 'गाँव की अपनी दुकान' : 'Local Village Marketplace',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: isDark
                            ? const Color(0xFF9AE6B4)
                            : const Color(0xFFD1EFE0),
                      ),
                    ),
                  ],
                ),
              ),
              InkWell(
                onTap: () {
                  state.setLocale(state.isHindi ? 'en' : 'hi');
                },
                borderRadius: BorderRadius.circular(18),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.14),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.42)),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Text(
                    state.isHindi ? 'EN' : 'हिंदी',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTintedSectionContainer({
    required Color tint,
    required Widget child,
    EdgeInsetsGeometry margin = const EdgeInsets.fromLTRB(12, 6, 12, 6),
    EdgeInsetsGeometry padding = const EdgeInsets.fromLTRB(12, 12, 12, 12),
  }) {
    return Container(
      margin: margin,
      padding: padding,
      decoration: BoxDecoration(
        color: tint,
        borderRadius: BorderRadius.circular(18),
      ),
      child: child,
    );
  }

  Widget _buildSectionTitleRow({
    required String title,
    required bool isHindi,
    required bool isDark,
    VoidCallback? onSeeAll,
    Key? seeAllKey,
  }) {
    final green = isDark ? GBColors.primaryLight : CustomerPalette.primaryGreen;
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.2,
              color: isDark ? Colors.white : CustomerPalette.sectionHeadingText,
            ),
          ),
        ),
        if (onSeeAll != null)
          InkWell(
            key: seeAllKey,
            onTap: onSeeAll,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    isHindi ? 'सभी देखें' : 'See All',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: green,
                    ),
                  ),
                  const SizedBox(width: 2),
                  Icon(
                    Icons.arrow_forward_ios_rounded,
                    size: 11.5,
                    color: green,
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildProductTwoByTwoGrid({
    Key? gridKey,
    required List<GBProduct> items,
    required Map<String, GBStore> storesById,
    required CustomerAppState state,
    required bool isHindi,
  }) {
    final rows = <Widget>[];
    for (var i = 0; i < items.length; i += 2) {
      final first = items[i];
      final second = (i + 1 < items.length) ? items[i + 1] : null;
      if (rows.isNotEmpty) {
        rows.add(const SizedBox(height: 10));
      }
      rows.add(
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: AspectRatio(
                aspectRatio: 0.59,
                child: CustomerCatalogHelpers.buildProductCard(
                  context,
                  rawProduct: first,
                  store: storesById[first.storeId],
                  state: state,
                  isHindi: isHindi,
                ),
              ),
            ),
            const SizedBox(width: 10),
            if (second != null)
              Expanded(
                child: AspectRatio(
                  aspectRatio: 0.59,
                  child: CustomerCatalogHelpers.buildProductCard(
                    context,
                    rawProduct: second,
                    store: storesById[second.storeId],
                    state: state,
                    isHindi: isHindi,
                  ),
                ),
              )
            else
              const Expanded(child: SizedBox()),
          ],
        ),
      );
    }
    return KeyedSubtree(
      key: gridKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: rows,
      ),
    );
  }

  Widget _buildLaunchOfferHeroBanner(CustomerAppState state, bool isDark) {
    final badge = state.bannerBadge.trim();
    final headline = state.bannerHeadline.trim();
    final subtext = state.bannerSubtext.trim();
    if (!state.isLaunchOfferActiveNow || headline.isEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
      child: Container(
        key: const ValueKey('home_launch_offer_banner'),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: isDark
                ? const [Color(0xFF0E3D26), Color(0xFF145C38)]
                : const [Color(0xFF0D5C36), Color(0xFF17804C)],
          ),
          border: Border.all(
            color: const Color(0xFFF6C453).withValues(alpha: 0.55),
            width: 1.1,
          ),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF0C5B35).withValues(alpha: isDark ? 0.28 : 0.18),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (badge.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      margin: const EdgeInsets.only(bottom: 6),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF6C453),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        badge,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFF112A1D),
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.45,
                        ),
                      ),
                    ),
                  Text(
                    headline,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15.5,
                      fontWeight: FontWeight.w900,
                      height: 1.18,
                    ),
                  ),
                  if (subtext.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      subtext,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.90),
                        fontSize: 11.2,
                        fontWeight: FontWeight.w500,
                        height: 1.25,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.white.withValues(alpha: 0.24)),
              ),
              child: const Icon(
                Icons.local_shipping_rounded,
                color: Color(0xFFF6C453),
                size: 24,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCompactSeasonalBanner(
    bool isHindi,
    bool isDark,
    List<GBStore> availableStores,
  ) {
    final collections = _activeFeaturedCollections();
    final safeIdx = _featuredCollectionIndex.clamp(0, collections.length - 1);
    final green = isDark ? GBColors.primaryLight : CustomerPalette.primaryGreen;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Container(
        key: const ValueKey('home_seasonal_banner'),
        height: 126,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isDark ? GBColors.borderDark : CustomerPalette.warmBorder,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.08),
              blurRadius: 8,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: PageView.builder(
          key: const ValueKey('home_banner_pageview'),
          controller: _bannerPageController,
          itemCount: collections.length,
          onPageChanged: (idx) => setState(() => _featuredCollectionIndex = idx),
          itemBuilder: (context, idx) {
            final col = collections[idx];
            return Stack(
              fit: StackFit.expand,
              children: [
                Image.asset(
                  col.bannerAssetPath,
                  key: ValueKey('home_banner_photo_${col.id}'),
                  fit: BoxFit.cover,
                  alignment: Alignment.centerRight,
                ),
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                        stops: const [0.0, 0.56, 0.94],
                        colors: [
                          const Color(0xFF0A2417).withValues(alpha: 0.90),
                          const Color(0xFF0A2417).withValues(alpha: 0.68),
                          const Color(0xFF0A2417).withValues(alpha: 0.14),
                        ],
                      ),
                    ),
                  ),
                ),
                Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: () => _openCategoryBrowse(
                      groupId: col.groupId,
                      subcategoryId: col.subcategoryRawId,
                      availableStores: availableStores,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 11, 12, 10),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: CustomerPalette.primaryGreen,
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(
                                      color: Colors.white.withValues(alpha: 0.35),
                                    ),
                                  ),
                                  child: Text(
                                    isHindi ? col.tagHi : col.tagEn,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 0.4,
                                    ),
                                  ),
                                ),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      isHindi ? col.titleHi : col.titleEn,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w900,
                                        color: Colors.white,
                                        height: 1.15,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      isHindi ? col.subtitleHi : col.subtitleEn,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: Colors.white.withValues(alpha: 0.90),
                                      ),
                                    ),
                                  ],
                                ),
                                if (collections.length > 1)
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      InkWell(
                                        key: const ValueKey('home_banner_prev'),
                                        onTap: () => _selectFeaturedCollectionIndex(
                                          safeIdx - 1,
                                          collections.length,
                                        ),
                                        borderRadius: BorderRadius.circular(10),
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
                                          child: Icon(
                                            Icons.chevron_left_rounded,
                                            size: 16,
                                            color: Colors.white.withValues(alpha: 0.90),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 2),
                                      for (var i = 0; i < collections.length; i++)
                                        GestureDetector(
                                          key: ValueKey('home_banner_dot_$i'),
                                          onTap: () => _selectFeaturedCollectionIndex(i, collections.length),
                                          child: Container(
                                            width: safeIdx == i ? 14 : 6,
                                            height: 5,
                                            margin: const EdgeInsets.symmetric(horizontal: 2),
                                            decoration: BoxDecoration(
                                              color: safeIdx == i
                                                  ? Colors.white
                                                  : Colors.white.withValues(alpha: 0.45),
                                              borderRadius: BorderRadius.circular(3),
                                            ),
                                          ),
                                        ),
                                      const SizedBox(width: 2),
                                      InkWell(
                                        key: const ValueKey('home_banner_next'),
                                        onTap: () => _selectFeaturedCollectionIndex(
                                          safeIdx + 1,
                                          collections.length,
                                        ),
                                        borderRadius: BorderRadius.circular(10),
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
                                          child: Icon(
                                            Icons.chevron_right_rounded,
                                            size: 16,
                                            color: Colors.white.withValues(alpha: 0.90),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          ElevatedButton(
                            key: const ValueKey('home_banner_shop_btn'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: green,
                              foregroundColor: Colors.white,
                              minimumSize: const Size(74, 34),
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(9),
                                side: BorderSide(color: Colors.white.withValues(alpha: 0.72)),
                              ),
                              textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                            ),
                            onPressed: () => _openCategoryBrowse(
                              groupId: col.groupId,
                              subcategoryId: col.subcategoryRawId,
                              availableStores: availableStores,
                            ),
                            child: Text(isHindi ? 'देखें' : 'Shop'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildNearbyStoreCard(
    GBStore store,
    CustomerAppState state,
    bool isHindi,
    bool isDark,
  ) {
    final dist = _distanceForStore(state, store);
    final isOpen = store.isOnline && !store.temporaryClosed;

    return Container(
      width: 268,
      decoration: BoxDecoration(
        color: isDark ? GBColors.cardDark : CustomerPalette.cardWhite,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDark ? GBColors.borderDark : Colors.white.withValues(alpha: 0.9),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.06),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => StoreDetailsScreen(store: store)),
            );
          },
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: (isDark ? GBColors.primaryLight : CustomerPalette.primaryGreen).withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        Icons.storefront_rounded,
                        color: isDark ? GBColors.primaryLight : CustomerPalette.primaryGreen,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            store.shopName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                              color: isDark ? Colors.white : const Color(0xFF111827),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            store.category,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: isDark ? Colors.grey.shade400 : const Color(0xFF6B7280),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          if (dist != null) ...[
                            const Icon(Icons.location_on_outlined, size: 13, color: Color(0xFF6B7280)),
                            const SizedBox(width: 2),
                            Text(
                              '${dist.toStringAsFixed(1)} km',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: isDark ? Colors.grey.shade300 : const Color(0xFF374151),
                              ),
                            ),
                            const SizedBox(width: 6),
                          ],
                          Flexible(
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: (isOpen ? (isDark ? GBColors.primaryLight : CustomerPalette.primaryGreen) : Colors.grey).withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                isOpen
                                    ? (isHindi ? 'खुली है' : 'Open')
                                    : (isHindi ? 'बंद' : 'Closed'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                  color: isOpen ? (isDark ? GBColors.primaryLight : CustomerPalette.primaryGreen) : const Color(0xFF6B7280),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: isDark ? GBColors.primaryLight : CustomerPalette.primaryGreen,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        isHindi ? 'दुकान देखें' : 'View Store',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = AppStateProvider.of(context);
    final loc = GBLocalizations.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isHindi = loc.isHindi;

    final query = _searchController.text.trim();
    final categoriesList = _resolvedCategories(state);
    final selectedMembers = _selectedCategory == 'All'
        ? const <String>{}
        : _memberRawCategoryIds(state, _selectedCategory);
    final filteredProducts = _products.where((p) {
      if (_selectedCategory != 'All') {
        final catMatches = selectedMembers.contains(p.category.toLowerCase());
        if (!catMatches) {
          return false;
        }
        if (_selectedSubcategory != 'All') {
          if (_selectedSubcategory.startsWith('cat:')) {
            final rawTarget = _selectedSubcategory.substring(4).toLowerCase();
            if (p.category.toLowerCase() != rawTarget) return false;
          } else if (_selectedSubcategory.startsWith('sub:')) {
            final subTarget = _selectedSubcategory.substring(4).toLowerCase();
            if ((p.subcategory ?? '').trim().toLowerCase() != subTarget) return false;
          }
        }
      }
      return _matchesSearchQuery(p, query);
    }).toList();

    final isFilteredMode = _selectedCategory != 'All' || query.isNotEmpty;
    final Map<String, List<GBProduct>> productsByStore = {};
    for (final p in filteredProducts) {
      productsByStore.putIfAbsent(p.storeId, () => []).add(p);
    }

    final List<GBStore> availableStores = _stores.where((store) {
      if (!isFilteredMode) return true;
      if ((productsByStore[store.id]?.isNotEmpty ?? false)) return true;
      if (_selectedCategory != 'All' &&
          _selectedSubcategory == 'All' &&
          query.isEmpty &&
          selectedMembers.contains(store.category.toLowerCase())) {
        return true;
      }
      return false;
    }).toList();

    final Map<String, GBStore> storesById = {
      for (final s in _stores) s.id: s,
    };

    final dailyEssentials = !isFilteredMode
        ? CustomerCatalogHelpers.pickDailyEssentials(_products, maxCount: 4)
        : const <GBProduct>[];

    final Map<String, List<GBProduct>> sectionBuckets = {};
    if (!isFilteredMode && _products.isNotEmpty) {
      for (final p in _products) {
        final key = CustomerCatalogHelpers.homeSectionKeyForProduct(p);
        sectionBuckets.putIfAbsent(key, () => []).add(p);
      }
    }

    final green = isDark ? GBColors.primaryLight : CustomerPalette.primaryGreen;
    final pageBg = isDark ? GBColors.backgroundDark : CustomerPalette.homePageBg;
    final headerGradTop = isDark ? GBColors.surfaceDark : CustomerPalette.homeHeaderTop;
    final headerGradBottom = isDark ? GBColors.surfaceDark : CustomerPalette.homeHeaderBottom;

    final bool isCheckingInitial = _isLoading && _stores.isEmpty;
    final bool isServiceUnreachable =
        !_isLoading && !_locationRequired && !_networkError && _stores.isEmpty;
    final bool hideHomeChrome =
        isCheckingInitial ||
        isServiceUnreachable ||
        (_locationRequired && _stores.isEmpty) ||
        (!_isLoading && _networkError && _stores.isEmpty);

    final double? resolvedKeyLat = _lastResolvedLat ??
        (state.hasConfirmedAddress ? state.selectedAddress.latitude : state.lastResolvedLatitude);
    final double? resolvedKeyLng = _lastResolvedLng ??
        (state.hasConfirmedAddress ? state.selectedAddress.longitude : state.lastResolvedLongitude);
    final String unreachableLocationKey =
        (resolvedKeyLat != null && resolvedKeyLng != null)
            ? '${resolvedKeyLat.toStringAsFixed(4)},${resolvedKeyLng.toStringAsFixed(4)}'
            : 'current_pin';

    if (isCheckingInitial) {
      return ServiceCheckingView(
        phase: _checkingGpsPhase
            ? ServiceCheckPhase.checkingLocation
            : ServiceCheckPhase.checkingStores,
      );
    }

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
      ),
      child: Scaffold(
        backgroundColor: pageBg,
        body: Column(
          children: [
            // 1. Pinned Deep-Green Top Brand Header (Simple Branding + Language Toggle, NO Bell Icon)
            _buildPinnedBrandHeader(state, isHindi, isDark),
            Expanded(
              child: RefreshIndicator(
                color: green,
                onRefresh: () => _loadHomeData(force: true),
                child: CustomScrollView(
                  slivers: [
                    // 2 & 3. Delivery Location Row + Search Bar inside Deep-Green Hero Band
                    if (!hideHomeChrome)
                      SliverToBoxAdapter(
                      child: Container(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [headerGradTop, headerGradBottom],
                          ),
                        ),
                        child: Column(
                          children: [
                            Container(
                              height: 1,
                              color: Colors.white.withValues(alpha: 0.14),
                            ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 5),
                              child: InkWell(
                                key: const ValueKey('home_location_selector'),
                                onTap: _openMapPickerAndReload,
                                borderRadius: BorderRadius.circular(8),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 2),
                                  child: Row(
                                    children: [
                                      const Icon(
                                        Icons.location_on_rounded,
                                        color: Colors.white,
                                        size: 16,
                                      ),
                                      const SizedBox(width: 5),
                                      Text(
                                        '${loc.tr('deliver_to')} ',
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w500,
                                          color: Colors.white.withValues(alpha: 0.9),
                                        ),
                                      ),
                                      Expanded(
                                        child: Text(
                                          _formattedSelectedAddress(state, isHindi),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w800,
                                            color: Colors.white,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      Icon(
                                        Icons.chevron_right_rounded,
                                        size: 18,
                                        color: Colors.white.withValues(alpha: 0.9),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12),
                                decoration: BoxDecoration(
                                  color: isDark ? GBColors.backgroundDark : Colors.white,
                                  borderRadius: BorderRadius.circular(12),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(alpha: 0.10),
                                      blurRadius: 6,
                                      offset: const Offset(0, 2),
                                    ),
                                  ],
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.search_rounded,
                                      color: isDark ? Colors.grey.shade300 : const Color(0xFF4B5563),
                                      size: 21,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: TextField(
                                        controller: _searchController,
                                        onChanged: (_) => setState(() {}),
                                        decoration: InputDecoration(
                                          hintText: _isSearchListening
                                              ? (loc.isHindi ? 'सुन रहे हैं…' : 'Listening…')
                                              : loc.tr('search_placeholder'),
                                          hintStyle: _isSearchListening
                                              ? const TextStyle(
                                                  color: GBColors.error,
                                                  fontWeight: FontWeight.w700,
                                                )
                                              : null,
                                          border: InputBorder.none,
                                          enabledBorder: InputBorder.none,
                                          focusedBorder: InputBorder.none,
                                          contentPadding: const EdgeInsets.symmetric(vertical: 11),
                                        ),
                                      ),
                                    ),
                                    if (_isSearchListening)
                                      Padding(
                                        padding: const EdgeInsets.only(right: 4),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                          decoration: BoxDecoration(
                                            color: GBColors.error.withValues(alpha: 0.12),
                                            borderRadius: BorderRadius.circular(10),
                                          ),
                                          child: Text(
                                            loc.isHindi ? 'सुन रहे हैं' : 'Listening',
                                            style: const TextStyle(
                                              color: GBColors.error,
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w700,
                                            ),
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
                                      padding: const EdgeInsets.only(right: 2),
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
                          ],
                        ),
                      ),
                    ),

                    // 4. Compact Horizontal Quick-Filter Capsule Category Strip (Starts with All)
                    if (!hideHomeChrome)
                      SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 10, bottom: 6),
                        child: SizedBox(
                          height: 42,
                          child: ListView.separated(
                            key: const ValueKey('home_category_strip'),
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            itemCount: categoriesList.length,
                            separatorBuilder: (_, __) => const SizedBox(width: 8),
                            itemBuilder: (context, index) {
                              final cat = categoriesList[index];
                              final isSelected = _selectedCategory == cat['id'];
                              final name = loc.isHindi ? cat['name_hi'] as String : cat['name_en'] as String;
                              final IconData iconData = cat['icon'] is IconData
                                  ? cat['icon'] as IconData
                                  : CustomerCatalogHelpers.iconForKey(cat['icon']?.toString());

                              return InkWell(
                                onTap: () {
                                  setState(() {
                                    _selectedCategory = cat['id'] as String;
                                    _selectedSubcategory = 'All';
                                  });
                                },
                                borderRadius: BorderRadius.circular(22),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                  decoration: BoxDecoration(
                                    color: isSelected
                                        ? green
                                        : (isDark ? GBColors.cardDark : CustomerPalette.homeChipSurface),
                                    borderRadius: BorderRadius.circular(22),
                                    border: Border.all(
                                      color: isSelected
                                          ? green
                                          : (isDark ? GBColors.borderDark : CustomerPalette.homeChipBorder),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (cat['id'] != 'All') ...[
                                        Icon(
                                          iconData,
                                          size: 16,
                                          color: isSelected ? Colors.white : green,
                                        ),
                                        const SizedBox(width: 6),
                                      ],
                                      Text(
                                        name,
                                        maxLines: 1,
                                        softWrap: false,
                                        overflow: TextOverflow.visible,
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          height: 1.15,
                                          fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                                          color: isSelected
                                              ? Colors.white
                                              : (isDark ? Colors.white : CustomerPalette.sectionHeadingText),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ),

                    if (_resolvedSubcategoryChips(state).isNotEmpty)
                      SliverToBoxAdapter(
                        child: SizedBox(
                          height: 44,
                          child: Builder(
                            builder: (context) {
                              final subChips = _resolvedSubcategoryChips(state);
                              return ListView.separated(
                                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                                scrollDirection: Axis.horizontal,
                                itemCount: subChips.length,
                                separatorBuilder: (_, __) => const SizedBox(width: 8),
                                itemBuilder: (ctx, idx) {
                                  final sub = subChips[idx];
                                  final sid = sub['id']!;
                                  final selected = _selectedSubcategory == sid;
                                  final label = loc.isHindi ? sub['name_hi']! : sub['name_en']!;
                                  return ChoiceChip(
                                    label: Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                                    selected: selected,
                                    selectedColor: green.withValues(alpha: 0.16),
                                    onSelected: (_) => setState(() => _selectedSubcategory = sid),
                                  );
                                },
                              );
                            },
                          ),
                        ),
                      ),

                    // 4b. Backend-controlled Launch Offer Hero Banner (auto-hidden when launch_offer_active == false)
                    if (!isFilteredMode && !isServiceUnreachable && !_locationRequired && !_networkError && state.isLaunchOfferActiveNow)
                      SliverToBoxAdapter(
                        child: _buildLaunchOfferHeroBanner(state, isDark),
                      ),

                    // 5. One Compact Seasonal Photo Banner
                    if (!isFilteredMode && !isServiceUnreachable && !_locationRequired && !_networkError)
                      SliverToBoxAdapter(
                        child: _buildCompactSeasonalBanner(isHindi, isDark, availableStores),
                      ),

                    // Offline / Location Required / No Stores States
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
                            onAction: _openMapPickerAndReload,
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
                    else if (isServiceUnreachable)
                      SliverToBoxAdapter(
                        child: ServiceUnreachableView(
                          locationKey: unreachableLocationKey,
                          onChangeAddress: _openMapPickerAndReload,
                        ),
                      )
                    else ...[
                      if (_isLoading && _stores.isEmpty)
                        const SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.all(36),
                            child: GBLoadingState(),
                          ),
                        )
                      else if (isFilteredMode) ...[
                        // Quick-filter / Search Results Mode
                        if (availableStores.isNotEmpty)
                          SliverToBoxAdapter(
                            child: _buildTintedSectionContainer(
                              tint: isDark ? const Color(0xFF17261D) : CustomerPalette.nearbyStoresTint,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _buildSectionTitleRow(
                                    title: isHindi
                                        ? 'नज़दीकी दुकानें (${availableStores.length})'
                                        : 'Nearby Stores (${availableStores.length})',
                                    isHindi: isHindi,
                                    isDark: isDark,
                                  ),
                                  const SizedBox(height: 10),
                                  SizedBox(
                                    height: 112,
                                    child: ListView.separated(
                                      scrollDirection: Axis.horizontal,
                                      itemCount: availableStores.length,
                                      separatorBuilder: (_, __) => const SizedBox(width: 10),
                                      itemBuilder: (context, idx) =>
                                          _buildNearbyStoreCard(availableStores[idx], state, isHindi, isDark),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        if (filteredProducts.isEmpty)
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.all(28),
                              child: GBEmptyState(
                                title: loc.tr('no_products_found'),
                                message: loc.isHindi
                                    ? 'इस श्रेणी या खोज में कोई उत्पाद उपलब्ध नहीं है। कृपया अन्य श्रेणी या खोज शब्द आज़माएँ।'
                                    : 'No products available in this category or search query. Try another category or search keyword.',
                                actionLabel: loc.isHindi ? 'सभी उत्पाद देखें' : 'View All Products',
                                onAction: () {
                                  setState(() {
                                    _selectedCategory = 'All';
                                    _selectedSubcategory = 'All';
                                    _searchController.clear();
                                  });
                                },
                              ),
                            ),
                          )
                        else ...[
                          SliverToBoxAdapter(
                            child: _buildTintedSectionContainer(
                              tint: isDark ? const Color(0xFF17291E) : CustomerPalette.dailyEssentialsTint,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _buildSectionTitleRow(
                                    title: query.isNotEmpty
                                        ? (isHindi
                                            ? '"$query" के परिणाम (${filteredProducts.length})'
                                            : 'Results for "$query" (${filteredProducts.length})')
                                        : '${categoriesList.firstWhere((c) => c['id'] == _selectedCategory, orElse: () => {'name_en': _selectedCategory, 'name_hi': _selectedCategory})[isHindi ? 'name_hi' : 'name_en']} (${filteredProducts.length})',
                                    isHindi: isHindi,
                                    isDark: isDark,
                                    onSeeAll: _selectedCategory == 'All'
                                        ? null
                                        : () => _openCategoryBrowse(
                                              groupId: _selectedCategory,
                                              availableStores: availableStores,
                                            ),
                                  ),
                                  const SizedBox(height: 10),
                                  Builder(
                                    builder: (context) {
                                      final items = _prioritizeForDisplay(filteredProducts);
                                      return GridView.builder(
                                        shrinkWrap: true,
                                        physics: const NeverScrollableScrollPhysics(),
                                        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                                          crossAxisCount: 2,
                                          crossAxisSpacing: 10,
                                          mainAxisSpacing: 10,
                                          childAspectRatio: 0.59,
                                        ),
                                        itemCount: items.length,
                                        itemBuilder: (context, index) {
                                          final p = items[index];
                                          return CustomerCatalogHelpers.buildProductCard(
                                            context,
                                            rawProduct: p,
                                            store: storesById[p.storeId],
                                            state: state,
                                            isHindi: isHindi,
                                          );
                                        },
                                      );
                                    },
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ] else ...[
                        // 6. Daily Essentials Tinted Section Container (up to 4 white cards in 2x2 grid)
                        if (dailyEssentials.isNotEmpty)
                          SliverToBoxAdapter(
                            child: _buildTintedSectionContainer(
                              tint: isDark ? const Color(0xFF17291E) : CustomerPalette.dailyEssentialsTint,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _buildSectionTitleRow(
                                    title: isHindi ? 'दैनिक ज़रूरतें' : 'Daily Essentials',
                                    isHindi: isHindi,
                                    isDark: isDark,
                                    seeAllKey: const ValueKey('see_all_daily_essentials'),
                                    onSeeAll: () => _openCategoryBrowse(
                                      groupId: 'grocery_essentials',
                                      availableStores: availableStores,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  _buildProductTwoByTwoGrid(
                                    gridKey: const ValueKey('home_section_grid_daily_essentials'),
                                    items: dailyEssentials,
                                    storesById: storesById,
                                    state: state,
                                    isHindi: isHindi,
                                  ),
                                ],
                              ),
                            ),
                          ),

                        // 7. Nearby Stores Tinted Section Container
                        if (availableStores.isNotEmpty)
                          SliverToBoxAdapter(
                            child: _buildTintedSectionContainer(
                              tint: isDark ? const Color(0xFF16271F) : CustomerPalette.nearbyStoresTint,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _buildSectionTitleRow(
                                    title: isHindi
                                        ? 'नज़दीकी दुकानें (${availableStores.length})'
                                        : 'Nearby Stores (${availableStores.length})',
                                    isHindi: isHindi,
                                    isDark: isDark,
                                  ),
                                  const SizedBox(height: 10),
                                  SizedBox(
                                    height: 112,
                                    child: ListView.separated(
                                      key: const ValueKey('nearby_stores_list'),
                                      scrollDirection: Axis.horizontal,
                                      itemCount: availableStores.length,
                                      separatorBuilder: (_, __) => const SizedBox(width: 10),
                                      itemBuilder: (context, idx) => _buildNearbyStoreCard(
                                        availableStores[idx],
                                        state,
                                        isHindi,
                                        isDark,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),

                        // 8. Category 2x2 Tinted Sections (up to 4 white product cards per category)
                        for (final spec in CustomerCatalogHelpers.homeCategorySections)
                          if ((sectionBuckets[spec.key]?.isNotEmpty ?? false))
                            SliverToBoxAdapter(
                              child: _buildTintedSectionContainer(
                                tint: isDark ? spec.tintDark : spec.tintLight,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _buildSectionTitleRow(
                                      title: isHindi ? spec.titleHi : spec.titleEn,
                                      isHindi: isHindi,
                                      isDark: isDark,
                                      seeAllKey: ValueKey('see_all_${spec.key}'),
                                      onSeeAll: () => _openCategoryBrowse(
                                        groupId: spec.groupId,
                                        subcategoryId: spec.subcategoryRawId,
                                        availableStores: availableStores,
                                      ),
                                    ),
                                    const SizedBox(height: 10),
                                    () {
                                      final sectionItems = _prioritizeForDisplay(sectionBuckets[spec.key]!);
                                      return _buildProductTwoByTwoGrid(
                                        gridKey: ValueKey('home_section_grid_${spec.key}'),
                                        items: sectionItems.take(4).toList(),
                                        storesById: storesById,
                                        state: state,
                                        isHindi: isHindi,
                                      );
                                    }(),
                                  ],
                                ),
                              ),
                            ),
                      ],
                    ],

                    const SliverToBoxAdapter(child: SizedBox(height: 80)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<String?> showCustomerVoiceSearchSheet(
  BuildContext context, {
  required bool isHindiUi,
}) async {
  const ch = MethodChannel('com.gaonbazaar.customer/tts');
  await VoiceService.instance.stopSpeaking();
  final ok = await VoiceService.instance.initialize();
  if (!ok || !context.mounted) return null;
  try {
    final res = await ch.invokeMapMethod<String, dynamic>(
      'assistantListen',
      {'locale': isHindiUi ? 'hi-IN' : 'en-IN'},
    ).timeout(const Duration(seconds: 25));
    final text = (res?['text']?.toString() ?? '').trim();
    return text.isNotEmpty ? text : null;
  } catch (_) {
    return null;
  }
}
