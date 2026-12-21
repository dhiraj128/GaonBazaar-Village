import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import '../services/verified_product_images.dart';
import '../state/app_state.dart';
import '../widgets/customer_catalog_helpers.dart';
import 'checkout_screen.dart';
import 'policies_screen.dart';

class ProductDetailsScreen extends StatefulWidget {
  final GBProduct product;
  final String storeName;
  final double? storeLatitude;
  final double? storeLongitude;

  const ProductDetailsScreen({
    super.key,
    required this.product,
    required this.storeName,
    this.storeLatitude,
    this.storeLongitude,
  });

  @override
  State<ProductDetailsScreen> createState() => _ProductDetailsScreenState();
}

class _ProductDetailsScreenState extends State<ProductDetailsScreen> {
  final PageController _pageCtrl = PageController();
  int _activeImgIndex = 0;
  GBProductVariant? _selectedVariant;
  final List<Map<String, dynamic>> _selectedAddons = [];
  List<GBProduct> _storeCatalogProducts = const [];
  bool _loadedSimilarCatalog = false;

  @override
  void initState() {
    super.initState();
    if (widget.product.variants.length == 1 &&
        widget.product.variants.first.inStock &&
        widget.product.variants.first.stockQuantity > 0) {
      _selectedVariant = widget.product.variants.first;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loadedSimilarCatalog) {
      _loadedSimilarCatalog = true;
      final state = AppStateProvider.of(context);
      final cached = state.browseProductsByStore[widget.product.storeId];
      if (cached != null && cached.isNotEmpty) {
        _storeCatalogProducts = cached;
      } else {
        _fetchStoreCatalog(state);
      }
      if (state.browseProductsByStore.length <= 1) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            state.refreshBrowseCatalogIfNeeded();
          }
        });
      }
    }
  }

  Future<void> _fetchStoreCatalog(CustomerAppState state) async {
    try {
      final res = await state.apiClient.getStoreProducts(widget.product.storeId);
      if (!mounted) return;
      if (res.isSuccess && res.data != null && res.data!.isNotEmpty) {
        setState(() {
          _storeCatalogProducts = res.data!;
        });
      }
    } catch (_) {}
  }

  List<GBProduct> _similarProductsFor(CustomerAppState state, GBProduct current) {
    final primaryPool = _storeCatalogProducts.isNotEmpty
        ? _storeCatalogProducts
        : (state.browseProductsByStore[current.storeId] ?? const <GBProduct>[]);
    final allCached = state.browseProductsByStore.values.expand((e) => e).toList();
    final combined = <String, GBProduct>{};
    for (final p in primaryPool) {
      if (p.id != current.id) combined[p.id] = p;
    }
    if (combined.length < 4) {
      for (final p in allCached) {
        if (p.id != current.id) combined.putIfAbsent(p.id, () => p);
      }
    }
    if (combined.isEmpty) return const [];

    final currentGroup = CustomerCatalogHelpers.canonicalGroupIdForProduct(current);
    final currentRawCat = current.category.trim().toLowerCase();
    final currentSub = (current.subcategory ?? '').trim().toLowerCase();
    final nameTokens = current.nameEn
        .toLowerCase()
        .split(RegExp(r'[^a-z0-9]+'))
        .where((t) => t.length >= 3)
        .toSet();

    final scored = <(int score, GBProduct prod)>[];
    for (final candidate in combined.values) {
      if (!candidate.inStock || candidate.stockQuantity <= 0) continue;
      final candGroup = CustomerCatalogHelpers.canonicalGroupIdForProduct(candidate);
      final candCat = candidate.category.trim().toLowerCase();
      final candSub = (candidate.subcategory ?? '').trim().toLowerCase();
      final sameGroup = candGroup == currentGroup;
      final sameCat = candCat == currentRawCat;
      final candTokens = candidate.nameEn
          .toLowerCase()
          .split(RegExp(r'[^a-z0-9]+'))
          .where((t) => t.length >= 3)
          .toSet();
      final sharesNameToken = nameTokens.intersection(candTokens).isNotEmpty;
      final sameSub = currentSub.isNotEmpty && candSub == currentSub;
      // Keep cross-department companions (e.g. Biscuits for Tea, Shoes for Shirts) in "You May Also Like"
      final closelyRelated = sameCat || sameSub || (sameGroup && ((currentSub.isEmpty && candSub.isEmpty) || sharesNameToken));
      if (!closelyRelated) continue;

      int score = 0;
      if (candidate.storeId == current.storeId) score += 25;
      if (sameCat) score += 15;
      if (sameSub) score += 12;
      if (sharesNameToken) score += 10;
      if (VerifiedProductImages.resolveImageUrl(candidate).isNotEmpty) score += 5;
      scored.add((score, candidate));
    }
    scored.sort((a, b) => b.$1.compareTo(a.$1));
    return scored.take(8).map((e) => e.$2).toList();
  }

  List<GBProduct> _youMayAlsoLikeFor(
    CustomerAppState state,
    GBProduct current,
    List<GBProduct> similarProducts,
  ) {
    final excludeIds = <String>{current.id, ...similarProducts.map((p) => p.id)};
    final combined = <String, GBProduct>{};
    for (final p in _storeCatalogProducts) {
      if (!excludeIds.contains(p.id)) combined[p.id] = p;
    }
    for (final list in state.browseProductsByStore.values) {
      for (final p in list) {
        if (!excludeIds.contains(p.id)) combined.putIfAbsent(p.id, () => p);
      }
    }
    if (combined.isEmpty) return const [];

    final curName = '${current.nameEn} ${current.subcategory ?? ''}'.toLowerCase();
    final curGroup = CustomerCatalogHelpers.canonicalGroupIdForProduct(current);

    final List<String> compTokens;
    final List<String> compGroups;
    if (RegExp(r'\b(shirt|kurta|kurti|t-shirt|saree)\b').hasMatch(curName)) {
      compTokens = ['jeans', 'belt', 'wallet', 'shoes', 'sandal', 'chappal'];
      compGroups = ['fashion_footwear'];
    } else if (RegExp(r'\b(shoe|shoes|sandal|chappal|clog)\b').hasMatch(curName)) {
      compTokens = ['belt', 'jeans', 'shirt', 'kurta'];
      compGroups = ['fashion_footwear'];
    } else if (RegExp(r'\b(tea|chai|coffee)\b').hasMatch(curName)) {
      compTokens = ['biscuit', 'cookies', 'sugar', 'cheeni', 'milk', 'doodh', 'namkeen'];
      compGroups = ['grocery_essentials', 'dairy_milk'];
    } else if (RegExp(r'\b(phone|mobile|tablet|tab|laptop)\b').hasMatch(curName)) {
      compTokens = ['cover', 'tempered', 'charger', 'cable', 'earphone', 'neckband', 'power bank', 'mouse'];
      compGroups = ['electronics_electricals'];
    } else if (RegExp(r'\b(soap|paste|toothpaste|brush|face wash|cream)\b').hasMatch(curName)) {
      compTokens = ['shampoo', 'hair oil', 'toothbrush', 'kajal', 'handwash'];
      compGroups = ['beauty_personal_care'];
    } else if (RegExp(r'\b(diya|agarbatti|dhoop|kapur)\b').hasMatch(curName)) {
      compTokens = ['agarbatti', 'dhoop', 'diya', 'kapur'];
      compGroups = ['puja_religious'];
    } else if (curGroup == 'grocery_essentials' || curGroup == 'fruits_vegetables' || curGroup == 'dairy_milk') {
      compTokens = ['oil', 'mustard', 'dal', 'haldi', 'jeera', 'dhania', 'namak', 'salt', 'ghee', 'atta', 'sugar', 'paneer', 'dahi'];
      compGroups = ['grocery_essentials', 'dairy_milk', 'fruits_vegetables'];
    } else {
      compTokens = [];
      compGroups = ['grocery_essentials', 'home_kitchen', 'cleaning_laundry'];
    }

    final scored = <(int score, GBProduct prod)>[];
    for (final cand in combined.values) {
      if (!cand.inStock || cand.stockQuantity <= 0) continue;
      final cGroup = CustomerCatalogHelpers.canonicalGroupIdForProduct(cand);
      final cText = '${cand.nameEn} ${cand.subcategory ?? ''} ${cand.category}'.toLowerCase();
      int score = 0;
      if (cand.storeId == current.storeId) score += 20;
      if (compTokens.any(cText.contains)) score += 35;
      if (compGroups.contains(cGroup)) score += 12;
      if (cGroup != curGroup) score += 8;
      if (VerifiedProductImages.resolveImageUrl(cand).isNotEmpty) score += 4;
      if (score <= 12 && compTokens.isNotEmpty) continue;
      scored.add((score, cand));
    }
    if (scored.isEmpty) {
      for (final cand in combined.values) {
        if (cand.inStock && cand.stockQuantity > 0) {
          scored.add((cand.storeId == current.storeId ? 10 : 1, cand));
        }
      }
    }
    scored.sort((a, b) => b.$1.compareTo(a.$1));
    final out = <GBProduct>[];
    final seenNames = <String>{};
    for (final item in scored) {
      final key = item.$2.nameEn.trim().toLowerCase();
      if (seenNames.add(key)) {
        out.add(item.$2);
        if (out.length >= 8) break;
      }
    }
    return out;
  }

  GBStore _storeStubForProduct(CustomerAppState state, GBProduct prod) {
    for (final s in state.browseStores) {
      if (s.id == prod.storeId) return s;
    }
    return GBStore(
      id: prod.storeId,
      ownerId: '',
      shopName: widget.storeName,
      ownerName: '',
      category: prod.category,
      latitude: widget.storeLatitude ?? state.selectedAddress.latitude,
      longitude: widget.storeLongitude ?? state.selectedAddress.longitude,
      village: '',
      block: '',
      district: '',
      isOnline: true,
    );
  }

  @override
  void dispose() {
    _pageCtrl.dispose();
    super.dispose();
  }

  double get _addonsTotal => _selectedAddons.fold(
        0.0,
        (s, a) => s + ((a['price'] as num?)?.toDouble() ?? 0.0),
      );

  double get _effectivePrice =>
      (_selectedVariant?.customerPrice ?? widget.product.price) + _addonsTotal;

  double? get _effectiveMrp =>
      _selectedVariant?.mrp ?? widget.product.mrp;

  int get _effectiveStock =>
      _selectedVariant != null ? _selectedVariant!.stockQuantity : widget.product.stockQuantity;

  bool get _effectiveInStock =>
      _selectedVariant != null
          ? (_selectedVariant!.inStock && _selectedVariant!.stockQuantity > 0)
          : (widget.product.inStock && widget.product.stockQuantity > 0);

  bool get _isApparelOrFootwear {
    final c = widget.product.category.trim().toLowerCase();
    return c == 'fashion' || c == 'footwear';
  }

  bool get _isGroceryOrFreshConsumable {
    final c = widget.product.category.trim().toLowerCase();
    return const {
      'vegetables',
      'fruits',
      'grocery',
      'dairy',
      'snacks',
      'food',
      'beverages',
      'bakery',
    }.contains(c);
  }

  String get _effectiveVariantBadge {
    if (_selectedVariant != null && _selectedVariant!.label.trim().isNotEmpty) {
      return _selectedVariant!.label.trim();
    }
    return (widget.product.variant ?? '').trim();
  }

  String get _effectiveUnitText {
    final picked = _selectedVariant;
    if (picked == null) return widget.product.unit;
    final label = picked.label.trim();
    if (label.isNotEmpty &&
        (_isGroceryOrFreshConsumable ||
            RegExp(r'\b(kg|g|gm|ml|l|ltr|pack|pc|pcs|piece|dozen|bunch|jar|box)\b',
                    caseSensitive: false)
                .hasMatch(label))) {
      return label;
    }
    final portion = (picked.portion ?? '').trim();
    if (portion.isNotEmpty) return portion;
    final size = (picked.size ?? '').trim();
    if (size.isNotEmpty && _isGroceryOrFreshConsumable) return size;
    return widget.product.unit;
  }

  List<Map<String, dynamic>> get _availableAddons {
    final raw = widget.product.specifications['addons'];
    if (raw is List) {
      return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    }
    return const [];
  }

  String _returnPolicyBadge(bool isHi) {
    if (widget.product.returnPolicySummary != null &&
        widget.product.returnPolicySummary!.trim().isNotEmpty) {
      return widget.product.returnPolicySummary!.trim();
    }
    final h = widget.product.returnWindowHours;
    final cat = widget.product.category.trim().toLowerCase();
    if (cat == 'food' || cat == 'vegetables' || cat == 'fruits' || cat == 'dairy') {
      return isHi ? '${h} घंटे में शिकायत / रिफ़ंड सहायता' : '${h}h Fresh / Damage Support';
    }
    if (cat == 'fashion' || cat == 'footwear') {
      return isHi ? '${h} घंटे साइज एक्सचेंज व रिटर्न' : '${h}h Size Exchange & Return';
    }
    return isHi ? '${h} घंटे रिटर्न / सहायता नीति' : '${h}h Return Window';
  }

  void _showSizeChartSheet(BuildContext context, bool isHi) {
    final isFootwear = widget.product.category.trim().toLowerCase() == 'footwear';
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isFootwear
                    ? (isHi ? 'जूते व चप्पल साइज चार्ट (India / UK)' : 'Footwear Size Guide (India / UK)')
                    : (isHi ? 'कपड़े साइज चार्ट (इंच में)' : 'Apparel Size Chart (Inches)'),
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 12),
              Table(
                border: TableBorder.all(color: Colors.grey.shade300),
                children: isFootwear
                    ? [
                        const TableRow(children: [
                          Padding(padding: EdgeInsets.all(8), child: Text('IND / UK', style: TextStyle(fontWeight: FontWeight.bold))),
                          Padding(padding: EdgeInsets.all(8), child: Text('Foot (cm)', style: TextStyle(fontWeight: FontWeight.bold))),
                          Padding(padding: EdgeInsets.all(8), child: Text('EU', style: TextStyle(fontWeight: FontWeight.bold))),
                        ]),
                        for (final r in const [
                          ['6', '24.5 cm', '40'],
                          ['7', '25.4 cm', '41'],
                          ['8', '26.2 cm', '42'],
                          ['9', '27.1 cm', '43'],
                          ['10', '27.9 cm', '44'],
                        ])
                          TableRow(children: [
                            Padding(padding: const EdgeInsets.all(8), child: Text(r[0])),
                            Padding(padding: const EdgeInsets.all(8), child: Text(r[1])),
                            Padding(padding: const EdgeInsets.all(8), child: Text(r[2])),
                          ]),
                      ]
                    : [
                        const TableRow(children: [
                          Padding(padding: EdgeInsets.all(8), child: Text('Size', style: TextStyle(fontWeight: FontWeight.bold))),
                          Padding(padding: EdgeInsets.all(8), child: Text('Chest', style: TextStyle(fontWeight: FontWeight.bold))),
                          Padding(padding: EdgeInsets.all(8), child: Text('Length', style: TextStyle(fontWeight: FontWeight.bold))),
                        ]),
                        for (final r in const [
                          ['S', '36-38"', '26"'],
                          ['M', '38-40"', '27"'],
                          ['L', '40-42"', '28"'],
                          ['XL', '42-44"', '29"'],
                          ['XXL', '44-46"', '30"'],
                        ])
                          TableRow(children: [
                            Padding(padding: const EdgeInsets.all(8), child: Text(r[0])),
                            Padding(padding: const EdgeInsets.all(8), child: Text(r[1])),
                            Padding(padding: const EdgeInsets.all(8), child: Text(r[2])),
                          ]),
                      ],
              ),
              const SizedBox(height: 10),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final product = VerifiedProductImages.sanitizeProduct(widget.product);
    final state = AppStateProvider.of(context);
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final pageBg = isDark ? GBColors.backgroundDark : CustomerPalette.warmPageBg;
    final green = isDark ? GBColors.primaryLight : CustomerPalette.primaryGreen;

    final images = <String>[
      if (_selectedVariant != null && _selectedVariant!.imageUrl.trim().isNotEmpty)
        _selectedVariant!.imageUrl.trim(),
      ...product.allImages,
    ].fold<List<String>>([], (acc, img) {
      if (!acc.contains(img)) acc.add(img);
      return acc;
    });

    final needsVariantPick = product.hasSelectableVariants && _selectedVariant == null;
    final hasAddonsConfig = (product.specifications['addons'] is List) && (product.specifications['addons'] as List).isNotEmpty;
    final qty = (product.hasSelectableVariants || hasAddonsConfig)
        ? state.getConfiguredCartQuantity(product.id, _selectedVariant?.id, _selectedAddons)
        : state.getItemQuantity(product.id);

    final dietary = (product.specifications['dietary'] ?? '').toString().trim();
    final prepMins = product.specifications['prep_minutes']?.toString();
    final allergens = product.specifications['allergens']?.toString();
    final boxContents = product.specifications['box_contents']?.toString();
    final desc = (product.specifications['description'] ?? '').toString().trim();
    final rawHighlights = product.specifications['highlights'];
    final List<String> highlights = rawHighlights is List
        ? rawHighlights
            .map((e) => e.toString().trim())
            .where((s) => s.isNotEmpty && s.toLowerCase() != desc.toLowerCase())
            .toList()
        : const [];

    final formattedSpecRows = <MapEntry<String, String>>[];
    String cleanSpecVal(dynamic v) {
      if (v == null) return '';
      if (v is List) {
        return v.map((x) => x.toString().trim()).where((s) => s.isNotEmpty).join(', ');
      }
      if (v is Map) return '';
      final s = v.toString().trim();
      if (s.isEmpty || s.toLowerCase() == 'null') return '';
      if ((s.startsWith('[') && s.endsWith(']')) || (s.startsWith('{') && s.endsWith('}'))) return '';
      return s;
    }

    final seenKeys = <String>{};
    void addSpec(String label, dynamic value, {String? keyTag}) {
      if (keyTag != null) seenKeys.add(keyTag.toLowerCase());
      final cleaned = cleanSpecVal(value);
      if (cleaned.isEmpty) return;
      if (formattedSpecRows.any((r) => r.key.toLowerCase() == label.toLowerCase())) return;
      formattedSpecRows.add(MapEntry(label, cleaned));
    }

    final specs = product.specifications;
    final catLow = product.category.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    final isMobOrElec = const {
      'mobiles', 'smartphones', 'laptops', 'electronics', 'mobileaccessories', 'homeappliances', 'electrical',
    }.contains(catLow);
    final isFashionOrFoot = const {
      'fashion', 'clothing', 'fashionandclothing', 'footwear', 'shoes',
    }.contains(catLow);

    if (isMobOrElec) {
      addSpec(isHi ? 'ब्रांड' : 'Brand', product.brand);
      addSpec(isHi ? 'मॉडल / संगत मॉडल' : 'Compatible Model', specs['compatibility'], keyTag: 'compatibility');
      addSpec('RAM', specs['ram'], keyTag: 'ram');
      addSpec(isHi ? 'स्टोरेज' : 'Storage', specs['storage'], keyTag: 'storage');
      addSpec(isHi ? 'रंग' : 'Colour', specs['colour'] ?? specs['color'], keyTag: 'colour');
      seenKeys.add('color');
      addSpec(isHi ? 'डिस्प्ले' : 'Display', specs['display'] ?? specs['screen_size'], keyTag: 'display');
      seenKeys.add('screen_size');
      addSpec(isHi ? 'प्रोसेसर' : 'Processor', specs['processor'], keyTag: 'processor');
      addSpec(isHi ? 'रियर कैमरा' : 'Rear Camera', specs['rear_camera'], keyTag: 'rear_camera');
      addSpec(isHi ? 'फ्रंट कैमरा' : 'Front Camera', specs['front_camera'], keyTag: 'front_camera');
      addSpec(isHi ? 'बैटरी' : 'Battery', specs['battery'], keyTag: 'battery');
      addSpec(isHi ? 'चार्जिंग' : 'Charging', specs['charging'] ?? specs['wattage'], keyTag: 'charging');
      seenKeys.add('wattage');
      addSpec(isHi ? 'नेटवर्क' : 'Network', specs['network'], keyTag: 'network');
      addSpec(isHi ? 'वॉरंटी' : 'Warranty', product.warrantyInfo ?? specs['warranty'], keyTag: 'warranty');
      addSpec(isHi ? 'बॉक्स में' : 'In the Box', specs['in_the_box'] ?? specs['box_contents'], keyTag: 'in_the_box');
      seenKeys.add('box_contents');
    } else if (isFashionOrFoot) {
      addSpec(isHi ? 'ब्रांड' : 'Brand', product.brand);
      addSpec(isHi ? 'रंग' : 'Colour', specs['colour'] ?? specs['color'], keyTag: 'colour');
      seenKeys.add('color');
      addSpec(isHi ? 'साइज' : 'Sizes', specs['sizes'], keyTag: 'sizes');
      addSpec(isHi ? 'कपड़ा / मटेरियल' : 'Fabric', specs['fabric'], keyTag: 'fabric');
      addSpec(isHi ? 'फिट' : 'Fit', specs['fit'], keyTag: 'fit');
    } else if (_isGroceryOrFreshConsumable) {
      addSpec(isHi ? 'ब्रांड' : 'Brand', product.brand);
      addSpec(isHi ? 'इकाई / पैक साइज' : 'Unit / Pack Size', _effectiveUnitText);
      if (product.nameEn.trim().isNotEmpty && product.nameHi.trim().isNotEmpty && product.nameEn.trim() != product.nameHi.trim()) {
        addSpec(isHi ? 'अंग्रेज़ी नाम' : 'Hindi Name', isHi ? product.nameEn : product.nameHi);
      }
    } else {
      addSpec(isHi ? 'ब्रांड' : 'Brand', product.brand);
    }

    const skipKeys = {
      'addons', 'dietary', 'prep_minutes', 'allergens', 'box_contents', 'in_the_box',
      'description', 'highlights', 'category', 'subcategory', 'warranty',
    };
    const labelMap = {
      'colour': 'Colour', 'color': 'Colour', 'sizes': 'Sizes', 'fabric': 'Fabric',
      'fit': 'Fit', 'ram': 'RAM', 'storage': 'Storage', 'compatibility': 'Compatible Model',
      'display': 'Display', 'screen_size': 'Display', 'processor': 'Processor',
      'rear_camera': 'Rear Camera', 'front_camera': 'Front Camera', 'battery': 'Battery',
      'charging': 'Charging', 'network': 'Network', 'wattage': 'Wattage',
      'connector_type': 'Connector', 'skin_hair_type': 'Skin / Hair Type',
    };
    for (final e in specs.entries) {
      final k = e.key.toLowerCase();
      if (skipKeys.contains(k) || seenKeys.contains(k)) continue;
      final niceLabel = labelMap[k] ??
          e.key
              .replaceAll('_', ' ')
              .replaceAllMapped(RegExp(r'([a-z])([A-Z])'), (m) => '${m[1]} ${m[2]}')
              .split(' ')
              .where((w) => w.isNotEmpty)
              .map((w) => '${w[0].toUpperCase()}${w.substring(1)}')
              .join(' ');
      addSpec(niceLabel, e.value, keyTag: k);
    }
    final specEntries = formattedSpecRows;

    final hasWarrantyData = (product.warrantyInfo ?? '').trim().isNotEmpty ||
        (boxContents ?? '').trim().isNotEmpty ||
        product.requiresSerialTracking;
    final showWarrantySection = !_isGroceryOrFreshConsumable && hasWarrantyData;

    final similarProducts = _similarProductsFor(state, product);
    final youMayAlsoLike = _youMayAlsoLikeFor(state, product, similarProducts);

    void handleBuyNow() async {
      if (needsVariantPick) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(isHi ? 'कृपया पहले ऊपर से साइज / विकल्प चुनें।' : 'Please select a Size / Variant above first.'),
          ),
        );
        return;
      }
      final currentCartQty = _selectedVariant != null
          ? state.getVariantQuantity(product.id, _selectedVariant!.id)
          : state.getItemQuantity(product.id);
      if (currentCartQty <= 0) {
        final added = await state.addToCartWithValidation(
          context,
          product,
          widget.storeName,
          storeLatitude: widget.storeLatitude,
          storeLongitude: widget.storeLongitude,
          isHindiOverride: isHi,
          variant: _selectedVariant,
          addons: List<Map<String, dynamic>>.from(_selectedAddons),
        );
        if (!mounted || !added) return;
      }
      if (!mounted) return;
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const CheckoutScreen()),
      );
    }

    final Widget mainAddToCartBar = Container(
      key: const ValueKey('pdp_main_add_to_cart_card'),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(
        color: isDark ? GBColors.cardDark : Colors.white,
        border: Border(
          top: BorderSide(
            color: isDark ? GBColors.borderDark : CustomerPalette.warmBorder,
          ),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 10,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '₹${_effectivePrice.toStringAsFixed(0)}',
                  key: const ValueKey('pdp_bottom_price'),
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
                ),
                Text(
                  _effectiveUnitText,
                  key: const ValueKey('pdp_bottom_unit'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: Colors.grey),
                ),
              ],
            ),
            const SizedBox(width: 10),
            if (needsVariantPick)
              Expanded(
                child: ElevatedButton(
                  key: const Key('btn_select_variant_required'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.orange.shade800,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                    textStyle: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                  ),
                  onPressed: () {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(isHi ? 'कृपया पहले ऊपर से साइज / विकल्प चुनें।' : 'Please select a Size / Variant above first.'),
                      ),
                    );
                  },
                  child: Text(
                    loc.tr('select_variant'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              )
            else ...[
              Expanded(
                child: GBAddToCartButton(
                  key: const Key('btn_pdp_add_to_cart'),
                  quantity: qty,
                  addLabel: isHi ? 'कार्ट में जोड़ें' : 'Add to Cart',
                  showPlusIcon: false,
                  outlined: true,
                  expandFullWidth: true,
                  height: 48,
                  onAdd: () => state.addToCartWithValidation(
                    context,
                    product,
                    widget.storeName,
                    storeLatitude: widget.storeLatitude,
                    storeLongitude: widget.storeLongitude,
                    isHindiOverride: isHi,
                    variant: _selectedVariant,
                    addons: List<Map<String, dynamic>>.from(_selectedAddons),
                  ),
                  onIncrement: () {
                    if (qty >= _effectiveStock) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            isHi
                                ? 'अधिकतम उपलब्ध स्टॉक ($_effectiveStock) कार्ट में है।'
                                : 'Maximum available stock ($_effectiveStock) reached.',
                          ),
                        ),
                      );
                      return;
                    }
                    final key = GBCartItem(
                      product: product,
                      selectedVariant: _selectedVariant,
                      selectedAddons: _selectedAddons,
                    ).uniqueKey;
                    state.incrementItem(key);
                  },
                  onDecrement: () {
                    final key = GBCartItem(
                      product: product,
                      selectedVariant: _selectedVariant,
                      selectedAddons: _selectedAddons,
                    ).uniqueKey;
                    state.decrementItem(key);
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ElevatedButton(
                  key: const Key('btn_pdp_buy_now'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: CustomerPalette.primaryGreen,
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(48),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: _effectiveInStock && _effectiveStock > 0 ? handleBuyNow : null,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      isHi ? 'अभी खरीदें' : 'Buy Now',
                      maxLines: 1,
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );

    return Scaffold(
      backgroundColor: pageBg,
      bottomNavigationBar: mainAddToCartBar,
      appBar: AppBar(
        backgroundColor: isDark ? GBColors.surfaceDark : pageBg,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: isHi ? 'पीछे जाएं' : 'Back',
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          product.getLocalizedName(isHi),
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(18),
                children: [
                  // Multi-Image Gallery (portrait-friendly framing for Fashion without cropping)
                  Builder(
                    builder: (context) {
                      final isFashion = product.category.toLowerCase() == 'fashion';
                      final screenH = MediaQuery.of(context).size.height;
                      final boxHeight = isFashion
                          ? (screenH * 0.38).clamp(240.0, 340.0)
                          : (screenH * 0.28).clamp(180.0, 250.0);
                      return Container(
                        height: boxHeight,
                        width: double.infinity,
                        decoration: BoxDecoration(
                          color: isDark ? GBColors.cardDark : Colors.white,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: isDark ? GBColors.borderDark : CustomerPalette.warmBorder),
                        ),
                        child: images.isEmpty
                            ? Center(
                                child: GBProductImage(
                                  imageUrl: product.imageUrl,
                                  height: boxHeight - 24,
                                  width: boxHeight - 24,
                                  fit: BoxFit.contain,
                                  showMissingLabel: true,
                                ),
                              )
                            : Stack(
                                children: [
                                  PageView.builder(
                                    controller: _pageCtrl,
                                    itemCount: images.length,
                                    onPageChanged: (idx) => setState(() => _activeImgIndex = idx),
                                    itemBuilder: (_, idx) => Padding(
                                      padding: const EdgeInsets.all(12),
                                      child: GBProductImage(
                                        imageUrl: images[idx],
                                        width: double.infinity,
                                        height: double.infinity,
                                        fit: BoxFit.contain,
                                        showMissingLabel: true,
                                      ),
                                    ),
                                  ),
                                  if (images.length > 1)
                                    Positioned(
                                      bottom: 8,
                                      left: 0,
                                      right: 0,
                                      child: Row(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        children: List.generate(
                                          images.length,
                                          (i) => Container(
                                            width: _activeImgIndex == i ? 14 : 6,
                                            height: 6,
                                            margin: const EdgeInsets.symmetric(horizontal: 2),
                                            decoration: BoxDecoration(
                                              color: _activeImgIndex == i ? GBColors.primary : Colors.grey.shade400,
                                              borderRadius: BorderRadius.circular(3),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                      );
                    },
                  ),
                  const SizedBox(height: 16),

                  // Category, Dietary & Stock Badges
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (dietary.isNotEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: (dietary.toLowerCase().contains('non') ? Colors.red : Colors.green).withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: dietary.toLowerCase().contains('non') ? Colors.red : Colors.green),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.circle, size: 9, color: dietary.toLowerCase().contains('non') ? Colors.red : Colors.green),
                              const SizedBox(width: 4),
                              Text(dietary, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800)),
                            ],
                          ),
                        ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: green.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          formatCategoryLabel(product.category),
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: green),
                        ),
                      ),
                      if (!_effectiveInStock || _effectiveStock <= 0)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: GBColors.error.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            isHi ? 'स्टॉक समाप्त' : 'Out of Stock',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: GBColors.error,
                            ),
                          ),
                        )
                      else if (_effectiveStock <= 5)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.amber.shade800.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            isHi ? 'केवल $_effectiveStock बचे' : 'Only $_effectiveStock left',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: Colors.amber.shade900,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),

                  // Name & Metadata
                  Text(
                    product.getLocalizedName(isHi),
                    style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
                  ),
                  if ((product.brand ?? '').isNotEmpty || _effectiveVariantBadge.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        if ((product.brand ?? '').isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: green.withValues(alpha: 0.10),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              product.brand!,
                              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: green),
                            ),
                          ),
                        if (_effectiveVariantBadge.isNotEmpty)
                          Container(
                            key: const ValueKey('pdp_variant_badge'),
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: isDark ? Colors.white10 : Colors.white,
                              border: Border.all(color: isDark ? GBColors.borderDark : CustomerPalette.warmBorder),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              _effectiveVariantBadge,
                              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                            ),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 6),
                  Text(
                    isHi
                        ? 'इकाई: $_effectiveUnitText • विक्रेता: ${widget.storeName}'
                        : 'Unit: $_effectiveUnitText • Seller: ${widget.storeName}',
                    key: const ValueKey('pdp_unit_seller_line'),
                    style: TextStyle(fontSize: 12.5, color: isDark ? GBColors.textMutedDark : const Color(0xFF4B5563)),
                  ),
                  const SizedBox(height: 14),

                  // Price + EMI Note
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        '₹${_effectivePrice.toStringAsFixed(0)}',
                        key: const ValueKey('pdp_main_price'),
                        style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: green),
                      ),
                      if (_effectiveMrp != null && _effectiveMrp! > _effectivePrice) ...[
                        const SizedBox(width: 10),
                        Text(
                          '₹${_effectiveMrp!.toStringAsFixed(0)}',
                          style: TextStyle(
                            fontSize: 16,
                            decoration: TextDecoration.lineThrough,
                            color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight,
                          ),
                        ),
                      ],
                    ],
                  ),
                  if ((state.paymentCapabilities.emiEnabled || state.paymentCapabilities.cardlessEmiEnabled) &&
                      _effectivePrice >= state.paymentCapabilities.emiMinAmountInr) ...[
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.teal.withValues(alpha: 0.07),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.teal.withValues(alpha: 0.25)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            () {
                              final modes = <String>[
                                if (state.paymentCapabilities.creditCardEmiEnabled)
                                  (isHi ? 'क्रेडिट कार्ड EMI' : 'Credit Card EMI'),
                                if (state.paymentCapabilities.debitCardEmiEnabled)
                                  (isHi ? 'डेबिट कार्ड EMI' : 'Debit Card EMI'),
                                if (state.paymentCapabilities.cardlessEmiEnabled &&
                                    state.paymentCapabilities.cardlessEmiProviders.isNotEmpty)
                                  (isHi ? 'कार्डलेस EMI' : 'Cardless EMI'),
                                if (state.paymentCapabilities.noCostEmiEnabled)
                                  'No Cost EMI',
                              ];
                              final joined = modes.isNotEmpty
                                  ? modes.join(' • ')
                                  : (isHi ? 'योग्य कार्ड EMI' : 'Eligible Card EMI');
                              return isHi ? 'EMI उपलब्ध: $joined' : 'EMI Available: $joined';
                            }(),
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Colors.teal),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            isHi
                                ? 'बैंक और प्रदाता के अनुसार सटीक मासिक किस्त और ब्याज दर Razorpay चेकआउट पर दिखेंगे।'
                                : 'Exact bank tenure, monthly installment & interest terms appear inside Razorpay Checkout.',
                            style: TextStyle(fontSize: 11, color: isDark ? Colors.white70 : Colors.teal.shade900),
                          ),
                        ],
                      ),
                    ),
                  ],

                  // Variant / Size / Colour / RAM-Storage / Portion Selector
                  if (product.variants.isNotEmpty) ...[
                    const Divider(height: 28),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            loc.tr('select_variant'),
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                          ),
                        ),
                        if (_isApparelOrFootwear)
                          TextButton.icon(
                            onPressed: () => _showSizeChartSheet(context, isHi),
                            icon: const Icon(Icons.straighten, size: 16),
                            label: Text(loc.tr('size_chart'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: product.variants.map((v) {
                        final available = v.inStock && v.stockQuantity > 0;
                        final picked = _selectedVariant?.id == v.id;
                        return ChoiceChip(
                          selected: picked,
                          onSelected: available
                              ? (_) {
                                  setState(() => _selectedVariant = v);
                                  if (_pageCtrl.hasClients) {
                                    _pageCtrl.jumpToPage(0);
                                  }
                                }
                              : null,
                          selectedColor: green.withValues(alpha: 0.16),
                          backgroundColor: isDark ? GBColors.cardDark : Colors.white,
                          side: BorderSide(
                            color: picked
                                ? green
                                : (isDark ? GBColors.borderDark : CustomerPalette.warmBorder),
                            width: picked ? 1.5 : 1,
                          ),
                          label: Text(
                            available
                                ? '${v.label} • ₹${v.customerPrice.toStringAsFixed(0)}'
                                : '${v.label} (${isHi ? "समाप्त" : "OOS"})',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: picked ? FontWeight.w800 : FontWeight.w600,
                              decoration: available ? null : TextDecoration.lineThrough,
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ],

                  // Prepared Food Add-ons & Notes
                  if (_availableAddons.isNotEmpty) ...[
                    const Divider(height: 28),
                    Text(loc.tr('addons_optional'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                    const SizedBox(height: 6),
                    ..._availableAddons.map((addon) {
                      final name = (addon['name'] ?? '').toString();
                      final price = ((addon['price'] ?? addon['vendor_price']) as num?)?.toDouble() ?? 0.0;
                      final isPicked = _selectedAddons.any((a) => a['name'] == name);
                      return CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: isPicked,
                        activeColor: GBColors.primary,
                        title: Text(name, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                        secondary: Text('+₹${price.toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.w700, color: GBColors.primary)),
                        onChanged: (checked) {
                          setState(() {
                            if (checked == true) {
                              _selectedAddons.add({'name': name, 'price': price});
                            } else {
                              _selectedAddons.removeWhere((a) => a['name'] == name);
                            }
                          });
                        },
                      );
                    }),
                  ],

                  if (prepMins != null || allergens != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.orange.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.orange.shade200),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (prepMins != null)
                            Text(
                              isHi ? 'तैयारी समय: ~$prepMins मिनट' : 'Estimated prep time: ~$prepMins mins',
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                            ),
                          if (allergens != null)
                            Text(
                              isHi ? 'एलर्जी जानकारी: $allergens' : 'Allergens: $allergens',
                              style: TextStyle(fontSize: 11.5, color: Colors.orange.shade900),
                            ),
                        ],
                      ),
                    ),
                  ],

                  // Product Details (clean description, highlights & specifications)
                  if (desc.isNotEmpty || highlights.isNotEmpty || specEntries.isNotEmpty) ...[
                    const Divider(height: 28),
                    Container(
                      key: const ValueKey('pdp_product_details_card'),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: isDark ? GBColors.cardDark : Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: isDark ? GBColors.borderDark : CustomerPalette.warmBorder),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isHi ? 'उत्पाद विवरण' : 'Product Details',
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                          ),
                          if (desc.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            Text(
                              desc,
                              style: TextStyle(
                                fontSize: 12.5,
                                height: 1.45,
                                color: isDark ? GBColors.textSecondaryDark : CustomerPalette.darkText,
                              ),
                            ),
                          ],
                          for (final h in highlights) ...[
                            const SizedBox(height: 4),
                            Text(
                              '• $h',
                              style: TextStyle(
                                fontSize: 12,
                                height: 1.4,
                                color: isDark ? GBColors.textSecondaryDark : const Color(0xFF374151),
                              ),
                            ),
                          ],
                          if (specEntries.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            for (final e in specEntries)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 5),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      flex: 2,
                                      child: Text(
                                        e.key,
                                        style: const TextStyle(fontSize: 12, color: Colors.grey, fontWeight: FontWeight.w600),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      flex: 3,
                                      child: Text(
                                        e.value,
                                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ],
                      ),
                    ),
                  ],

                  // Warranty & Box Info (only when applicable to non-grocery items)
                  if (showWarrantySection) ...[
                    const SizedBox(height: 14),
                    Container(
                      key: const ValueKey('pdp_warranty_box_card'),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: isDark ? GBColors.cardDark : Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: isDark ? GBColors.borderDark : CustomerPalette.warmBorder),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(loc.tr('warranty_info'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                          if ((boxContents ?? '').trim().isNotEmpty) ...[
                            const SizedBox(height: 6),
                            Text('${isHi ? "बॉक्स में" : "In the Box"}: $boxContents', style: const TextStyle(fontSize: 12)),
                          ],
                          if ((product.warrantyInfo ?? '').trim().isNotEmpty) ...[
                            const SizedBox(height: 6),
                            Text('Warranty: ${product.warrantyInfo!}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: green)),
                          ],
                          if (product.requiresSerialTracking) ...[
                            const SizedBox(height: 6),
                            Text(
                              isHi
                                  ? '• पैकिंग के समय सीरियल / IMEI रिकॉर्ड की जा सकती है।'
                                  : '• Manufacturer Serial / IMEI number recorded on dispatch for warranty & safety.',
                              style: TextStyle(fontSize: 11.5, color: isDark ? GBColors.textSecondaryDark : GBColors.textSecondaryLight),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],

                  if (similarProducts.isNotEmpty) ...[
                    const SizedBox(height: 18),
                    Container(
                      key: const Key('section_similar_products'),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      decoration: BoxDecoration(
                        color: isDark ? GBColors.cardDark : Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isDark ? GBColors.borderDark : CustomerPalette.warmBorder,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            child: Text(
                              isHi ? 'मिलते-जुलते सामान' : 'Similar Products',
                              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                            ),
                          ),
                          const SizedBox(height: 12),
                          SizedBox(
                            height: 264,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              padding: const EdgeInsets.symmetric(horizontal: 14),
                              itemCount: similarProducts.length,
                              separatorBuilder: (_, __) => const SizedBox(width: 10),
                              itemBuilder: (_, idx) {
                                final simProd = similarProducts[idx];
                                return SizedBox(
                                  width: 156,
                                  child: CustomerCatalogHelpers.buildProductCard(
                                    context,
                                    rawProduct: simProd,
                                    store: _storeStubForProduct(state, simProd),
                                    state: state,
                                    isHindi: isHi,
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  if (youMayAlsoLike.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Container(
                      key: const Key('section_you_may_also_like'),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      decoration: BoxDecoration(
                        color: isDark ? GBColors.cardDark : Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isDark ? GBColors.borderDark : CustomerPalette.warmBorder,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            child: Text(
                              isHi ? 'आपको ये भी पसंद आ सकते हैं' : 'You May Also Like',
                              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                            ),
                          ),
                          const SizedBox(height: 12),
                          SizedBox(
                            height: 264,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              padding: const EdgeInsets.symmetric(horizontal: 14),
                              itemCount: youMayAlsoLike.length,
                              separatorBuilder: (_, __) => const SizedBox(width: 10),
                              itemBuilder: (_, idx) {
                                final altProd = youMayAlsoLike[idx];
                                return SizedBox(
                                  width: 156,
                                  child: CustomerCatalogHelpers.buildProductCard(
                                    context,
                                    rawProduct: altProd,
                                    store: _storeStubForProduct(state, altProd),
                                    state: state,
                                    isHindi: isHi,
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  const SizedBox(height: 16),

                  // Marketplace Guarantee & Return Disclosure
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: isDark ? GBColors.cardDark : Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: isDark ? GBColors.borderDark : CustomerPalette.warmBorder),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              isHi ? 'गाँव बाज़ार सेवा गारंटी' : 'GaonBazaar Rural Guarantee',
                              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: Colors.teal.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                _returnPolicyBadge(isHi),
                                style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Colors.teal),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          isHi
                              ? '• जाँचा-परखा सामान सीधे स्थानीय दुकानदार (${widget.storeName}) से।\n• आपके पते के 8.0 किमी के अंदर गाँव डिलीवरी।\n• सिर्फ ₹3.00 प्लेटफ़ॉर्म चार्ज व 2 मिनट (120 सेकंड) में ऑर्डर कैंसिल सुरक्षा।'
                              : '• Authentic items fulfilled directly by ${widget.storeName}.\n• Local doorstep delivery within 8.0 km of the store.\n• Flat ₹3.00 platform fee with 120s (2-minute) cancellation protection & category return support.',
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.5,
                            color: isDark ? GBColors.textSecondaryDark : GBColors.textSecondaryLight,
                          ),
                        ),
                        const SizedBox(height: 6),
                        InkWell(
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(builder: (_) => const PoliciesScreen()),
                          ),
                          child: Text(
                            isHi ? 'रिटर्न, एक्सचेंज व शर्तें पढ़ें →' : 'View Return, Exchange & Legal Policies →',
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: green, decoration: TextDecoration.underline),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
