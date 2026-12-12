import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import '../state/app_state.dart';
import '../widgets/customer_catalog_helpers.dart';
import 'store_details_screen.dart';

class CategoriesTab extends StatefulWidget {
  final Function(int)? onTabChange;
  final String? initialGroupId;
  final String? initialSubcategoryId;
  final bool showBackButton;
  final List<GBStore>? initialStores;
  final Map<String, List<GBProduct>>? initialProductsByStore;

  const CategoriesTab({
    super.key,
    this.onTabChange,
    this.initialGroupId,
    this.initialSubcategoryId,
    this.showBackButton = false,
    this.initialStores,
    this.initialProductsByStore,
  });

  @override
  State<CategoriesTab> createState() => _CategoriesTabState();
}

class _CategoriesTabState extends State<CategoriesTab> {
  String? _selectedGroupId;
  late String _selectedSubcategory;
  String _searchQuery = '';
  String _sortBy = 'featured';
  final TextEditingController _searchCtrl = TextEditingController();
  bool _didTriggerLoad = false;

  @override
  void initState() {
    super.initState();
    final initGroup = (widget.initialGroupId ?? '').trim();
    _selectedGroupId = initGroup.isNotEmpty ? initGroup : null;
    _selectedSubcategory = (widget.initialSubcategoryId ?? '').trim().isNotEmpty
        ? widget.initialSubcategoryId!.trim()
        : 'All';
  }

  @override
  void didUpdateWidget(covariant CategoriesTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    final newInit = (widget.initialGroupId ?? '').trim();
    final oldInit = (oldWidget.initialGroupId ?? '').trim();
    if (newInit != oldInit && newInit.isNotEmpty) {
      setState(() {
        _selectedGroupId = newInit;
        _selectedSubcategory = (widget.initialSubcategoryId ?? '').trim().isNotEmpty
            ? widget.initialSubcategoryId!.trim()
            : 'All';
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_didTriggerLoad) {
      _didTriggerLoad = true;
      final state = AppStateProvider.of(context);
      if (widget.initialStores != null &&
          widget.initialStores!.isNotEmpty &&
          widget.initialProductsByStore != null) {
        state.cacheBrowseCatalog(widget.initialStores!, widget.initialProductsByStore!);
      } else if (state.hasConfirmedAddress && state.browseProductsByStore.isEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) state.refreshBrowseCatalogIfNeeded();
        });
      }
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<GBProduct> _allProducts(
    List<GBStore> stores,
    Map<String, List<GBProduct>> productsByStore,
  ) {
    final List<GBProduct> out = [];
    final Set<String> seenIds = {};
    for (final s in stores) {
      for (final p in (productsByStore[s.id] ?? const <GBProduct>[])) {
        if (seenIds.add(p.id)) {
          out.add(p);
        }
      }
    }
    if (out.isEmpty) {
      for (final entry in productsByStore.entries) {
        for (final p in entry.value) {
          if (seenIds.add(p.id)) {
            out.add(p);
          }
        }
      }
    }
    return out;
  }

  String _prettyRawName(String raw, bool isHindi) {
    switch (raw.trim().toLowerCase()) {
      case 'grocery':
        return isHindi ? 'किराना व अनाज' : 'Grocery & Staples';
      case 'snacks':
        return isHindi ? 'स्नैक्स व पेय' : 'Snacks & Drinks';
      case 'vegetables':
        return isHindi ? 'ताज़ी सब्ज़ियाँ' : 'Fresh Vegetables';
      case 'fruits':
        return isHindi ? 'ताज़े फल' : 'Fresh Fruits';
      case 'dairy':
        return isHindi ? 'दूध व डेयरी' : 'Dairy & Milk';
      case 'food':
        return isHindi ? 'ताज़ा भोजन' : 'Prepared Food';
      case 'fashion':
        return isHindi ? 'कपड़े' : 'Clothing';
      case 'footwear':
        return isHindi ? 'जूते व चप्पल' : 'Footwear';
      case 'mobiles':
        return isHindi ? 'मोबाइल व टैबलेट' : 'Mobiles & Tablets';
      case 'laptops':
        return isHindi ? 'लैपटॉप व पेरिफेरल्स' : 'Laptops & PC';
      case 'electronics':
        return isHindi ? 'इलेक्ट्रॉनिक्स व टीवी' : 'TVs & Audio';
      case 'mobileaccessories':
        return isHindi ? 'मोबाइल एक्सेसरीज़' : 'Mobile Accessories';
      case 'electrical':
        return isHindi ? 'इलेक्ट्रिकल व लाइट्स' : 'Electricals & Lighting';
      case 'homeappliances':
        return isHindi ? 'घरेलू उपकरण' : 'Home Appliances';
      case 'beauty':
        return isHindi ? 'ब्यूटी व स्किन' : 'Beauty & Skin';
      case 'personalcare':
        return isHindi ? 'पर्सनल केयर' : 'Personal Care';
      case 'kitchen':
        return isHindi ? 'रसोई सामग्री' : 'Kitchen Needs';
      case 'household':
        return isHindi ? 'घरेलू ज़रूरतें' : 'Household Essentials';
      case 'cleaning':
        return isHindi ? 'सफ़ाई व लॉन्ड्री' : 'Cleaning & Laundry';
      case 'stationery':
        return isHindi ? 'स्टेशनरी' : 'Stationery';
      case 'pooja':
        return isHindi ? 'पूजा सामग्री' : 'Puja Samagri';
      default:
        return raw;
    }
  }

  List<_SubcategoryOption> _subcategoryOptions(
    List<GBProduct> allProducts,
    String groupId,
    bool isHindi,
  ) {
    final groupProducts = allProducts
        .where((p) => CustomerCatalogHelpers.productMatchesFilter(p, groupOrRawId: groupId))
        .toList();

    final Set<String> seenKeys = {};
    final List<_SubcategoryOption> options = [
      _SubcategoryOption(id: 'All', label: isHindi ? 'सभी' : 'All'),
    ];

    for (final p in groupProducts) {
      final rawCat = p.category.trim();
      if (rawCat.isNotEmpty && seenKeys.add('raw:${rawCat.toLowerCase()}')) {
        options.add(_SubcategoryOption(
          id: rawCat,
          label: _prettyRawName(rawCat, isHindi),
        ));
      }
      final sub = (p.subcategory ?? '').trim();
      if (sub.isNotEmpty &&
          sub.toLowerCase() != rawCat.toLowerCase() &&
          seenKeys.add('sub:${sub.toLowerCase()}')) {
        options.add(_SubcategoryOption(id: sub, label: sub));
      }
    }
    return options;
  }

  List<GBCustomerCategoryGroup> _availableGroups(List<GBProduct> allProducts) {
    if (allProducts.isEmpty) {
      return GBCustomerCategoryGroup.mainGroups;
    }
    final activeIds = allProducts
        .map(CustomerCatalogHelpers.canonicalGroupIdForProduct)
        .toSet();
    final filtered = GBCustomerCategoryGroup.mainGroups
        .where((g) => activeIds.contains(g.id))
        .toList();
    return filtered.isNotEmpty ? filtered : GBCustomerCategoryGroup.mainGroups;
  }

  void _openCategoryGrid(String groupId) {
    setState(() {
      _selectedGroupId = groupId;
      _selectedSubcategory = 'All';
      _searchQuery = '';
      _sortBy = 'featured';
      _searchCtrl.clear();
    });
  }

  void _backToCategoryGrid() {
    setState(() {
      _selectedGroupId = null;
      _selectedSubcategory = 'All';
      _searchQuery = '';
      _sortBy = 'featured';
      _searchCtrl.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = AppStateProvider.of(context);
    final loc = GBLocalizations.of(context);
    final isHindi = loc.isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final pageBg = isDark ? GBColors.backgroundDark : CustomerPalette.warmPageBg;
    final green = isDark ? GBColors.primaryLight : CustomerPalette.primaryGreen;

    final stores = (widget.initialStores != null && widget.initialStores!.isNotEmpty)
        ? widget.initialStores!
        : state.browseStores;
    final productsMap = (widget.initialProductsByStore != null &&
            widget.initialProductsByStore!.isNotEmpty)
        ? widget.initialProductsByStore!
        : state.browseProductsByStore;

    final Map<String, GBStore> storesById = {
      for (final s in stores) s.id: s,
    };

    final allProducts = _allProducts(stores, productsMap);
    final groups = _availableGroups(allProducts);

    final bool hasCategorySelected =
        _selectedGroupId != null && _selectedGroupId!.trim().isNotEmpty;
    final GBCustomerCategoryGroup? activeGroup = hasCategorySelected
        ? GBCustomerCategoryGroup.findById(_selectedGroupId!)
        : null;

    final String appBarTitle = !hasCategorySelected
        ? (isHindi ? 'श्रेणियाँ' : 'Categories')
        : (activeGroup != null
            ? (isHindi ? activeGroup.nameHi : activeGroup.nameEn)
            : _selectedGroupId!);

    return PopScope(
      canPop: widget.showBackButton || !hasCategorySelected,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && hasCategorySelected && !widget.showBackButton) {
          _backToCategoryGrid();
        }
      },
      child: Scaffold(
        backgroundColor: pageBg,
        appBar: AppBar(
          backgroundColor: isDark ? GBColors.surfaceDark : pageBg,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          automaticallyImplyLeading: widget.showBackButton || hasCategorySelected,
          leading: (widget.showBackButton || hasCategorySelected)
              ? IconButton(
                  key: const ValueKey('categories_back_btn'),
                  icon: const Icon(Icons.arrow_back_rounded),
                  tooltip: isHindi ? 'पीछे जाएं' : 'Back',
                  onPressed: () {
                    if (widget.showBackButton) {
                      Navigator.of(context).pop();
                    } else {
                      _backToCategoryGrid();
                    }
                  },
                )
              : null,
          title: Text(
            appBarTitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontWeight: FontWeight.w800,
              color: isDark ? Colors.white : CustomerPalette.darkText,
            ),
          ),
          actions: [
            IconButton(
              tooltip: isHindi ? 'ताज़ा करें' : 'Refresh',
              onPressed: () => state.refreshBrowseCatalogIfNeeded(force: true),
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        body: !hasCategorySelected
            ? _buildCategoriesPhotoGrid(
                context,
                groups: groups,
                isHindi: isHindi,
                isDark: isDark,
                green: green,
                state: state,
              )
            : _buildCategoryProductsView(
                context,
                groupId: _selectedGroupId!,
                allProducts: allProducts,
                stores: stores,
                storesById: storesById,
                state: state,
                isHindi: isHindi,
                isDark: isDark,
                green: green,
                pageBg: pageBg,
              ),
      ),
    );
  }

  Widget _buildCategoriesPhotoGrid(
    BuildContext context, {
    required List<GBCustomerCategoryGroup> groups,
    required bool isHindi,
    required bool isDark,
    required Color green,
    required CustomerAppState state,
  }) {
    return RefreshIndicator(
      color: green,
      onRefresh: () => state.refreshBrowseCatalogIfNeeded(force: true),
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      isHindi ? 'अपनी श्रेणी चुनें' : 'Shop by Category',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: isDark ? Colors.white : CustomerPalette.darkText,
                      ),
                    ),
                  ),
                  Text(
                    isHindi ? '${groups.length} श्रेणियाँ' : '${groups.length} categories',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: green,
                    ),
                  ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 24),
            sliver: SliverGrid(
              key: const ValueKey('categories_photo_grid'),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
                childAspectRatio: 0.90,
              ),
              delegate: SliverChildBuilderDelegate(
                (context, index) {
                  final grp = groups[index];
                  final label = isHindi ? grp.nameHi : grp.nameEn;
                  final assetPath = CustomerCatalogHelpers.categoryAssetPathForGroup(grp.id);
                  return InkWell(
                    key: ValueKey('cat_grid_card_${grp.id}'),
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => _openCategoryGrid(grp.id),
                    child: Container(
                      decoration: BoxDecoration(
                        color: isDark ? GBColors.cardDark : CustomerPalette.cardWhite,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: isDark ? GBColors.borderDark : CustomerPalette.warmBorder,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.04),
                            blurRadius: 6,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: ClipRRect(
                              borderRadius: const BorderRadius.vertical(top: Radius.circular(13)),
                              child: Image.asset(
                                assetPath,
                                fit: BoxFit.cover,
                                width: double.infinity,
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                            child: Text(
                              label,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                height: 1.2,
                                color: isDark ? Colors.white : CustomerPalette.darkText,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
                childCount: groups.length,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryProductsView(
    BuildContext context, {
    required String groupId,
    required List<GBProduct> allProducts,
    required List<GBStore> stores,
    required Map<String, GBStore> storesById,
    required CustomerAppState state,
    required bool isHindi,
    required bool isDark,
    required Color green,
    required Color pageBg,
  }) {
    final subOptions = _subcategoryOptions(allProducts, groupId, isHindi);
    final validSubIds = subOptions.map((o) => o.id.toLowerCase()).toSet();
    final effectiveSub = validSubIds.contains(_selectedSubcategory.toLowerCase())
        ? _selectedSubcategory
        : 'All';

    final filtered = allProducts.where((p) {
      if (!CustomerCatalogHelpers.productMatchesFilter(
        p,
        groupOrRawId: groupId,
        subcategoryFilter: effectiveSub == 'All' ? null : effectiveSub,
      )) {
        return false;
      }
      return CustomerCatalogHelpers.matchesSearchQuery(p, _searchQuery);
    }).toList();

    if (_sortBy == 'price_asc') {
      filtered.sort((a, b) => a.price.compareTo(b.price));
    } else if (_sortBy == 'price_desc') {
      filtered.sort((a, b) => b.price.compareTo(a.price));
    }

    return Column(
      children: [
        Container(
          color: isDark ? GBColors.surfaceDark : pageBg,
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 44,
                      child: TextField(
                        controller: _searchCtrl,
                        onChanged: (v) => setState(() => _searchQuery = v),
                        decoration: InputDecoration(
                          hintText: isHindi
                              ? 'इस श्रेणी में खोजें...'
                              : 'Search in category...',
                          hintStyle: TextStyle(
                            fontSize: 13,
                            color: isDark ? Colors.grey.shade400 : CustomerPalette.mutedText,
                          ),
                          prefixIcon: Icon(Icons.search_rounded, size: 20, color: green),
                          suffixIcon: _searchQuery.trim().isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.close, size: 18),
                                  onPressed: () {
                                    _searchCtrl.clear();
                                    setState(() => _searchQuery = '');
                                  },
                                )
                              : null,
                          filled: true,
                          fillColor: isDark ? GBColors.cardDark : CustomerPalette.cardWhite,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(
                              color: isDark ? GBColors.borderDark : CustomerPalette.warmBorder,
                            ),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(color: green, width: 1.5),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    height: 44,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: isDark ? GBColors.cardDark : CustomerPalette.cardWhite,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: isDark ? GBColors.borderDark : CustomerPalette.warmBorder,
                      ),
                    ),
                    child: DropdownButton<String>(
                      value: _sortBy,
                      underline: const SizedBox.shrink(),
                      icon: Icon(Icons.sort_rounded, size: 18, color: green),
                      items: [
                        DropdownMenuItem(
                          value: 'featured',
                          child: Text(isHindi ? 'प्रमुख' : 'Featured', style: const TextStyle(fontSize: 12)),
                        ),
                        DropdownMenuItem(
                          value: 'price_asc',
                          child: Text(isHindi ? 'कम दाम' : 'Low-High', style: const TextStyle(fontSize: 12)),
                        ),
                        DropdownMenuItem(
                          value: 'price_desc',
                          child: Text(isHindi ? 'ज़्यादा दाम' : 'High-Low', style: const TextStyle(fontSize: 12)),
                        ),
                      ],
                      onChanged: (val) {
                        if (val != null) setState(() => _sortBy = val);
                      },
                    ),
                  ),
                ],
              ),
              if (subOptions.length > 1) ...[
                const SizedBox(height: 8),
                SizedBox(
                  key: const ValueKey('categories_subcategory_strip'),
                  height: 36,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: subOptions.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (context, index) {
                      final opt = subOptions[index];
                      final selected = effectiveSub.toLowerCase() == opt.id.toLowerCase();
                      return ChoiceChip(
                        label: Text(
                          opt.label,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                            color: selected
                                ? Colors.white
                                : (isDark ? Colors.white : CustomerPalette.darkText),
                          ),
                        ),
                        selected: selected,
                        showCheckmark: false,
                        backgroundColor:
                            isDark ? GBColors.cardDark : CustomerPalette.cardWhite,
                        selectedColor: green,
                        side: BorderSide(
                          color: selected
                              ? green
                              : (isDark ? GBColors.borderDark : CustomerPalette.warmBorder),
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        onSelected: (_) => setState(() => _selectedSubcategory = opt.id),
                      );
                    },
                  ),
                ),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  isHindi
                      ? '${filtered.length} उत्पाद उपलब्ध'
                      : '${filtered.length} products available',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: isDark ? Colors.grey.shade300 : const Color(0xFF4B5563),
                  ),
                ),
              ),
              if (stores.isNotEmpty)
                Text(
                  isHindi ? '${stores.length} नज़दीकी दुकानें' : '${stores.length} nearby stores',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: green,
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: state.isLoadingBrowseCatalog && allProducts.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : filtered.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.inventory_2_outlined,
                              size: 46,
                              color: green,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              allProducts.isEmpty
                                  ? (isHindi
                                      ? 'अपने क्षेत्र की दुकानें देखने के लिए होम पर पता चुनें।'
                                      : 'Select a delivery address on Home to load local products.')
                                  : (isHindi
                                      ? 'इस श्रेणी में अभी कोई उत्पाद नहीं मिला।'
                                      : 'No products matched this category filter.'),
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                            ),
                            if (allProducts.isNotEmpty &&
                                (effectiveSub != 'All' || _searchQuery.isNotEmpty)) ...[
                              const SizedBox(height: 12),
                              OutlinedButton(
                                onPressed: () {
                                  _searchCtrl.clear();
                                  setState(() {
                                    _searchQuery = '';
                                    _selectedSubcategory = 'All';
                                  });
                                },
                                child: Text(isHindi ? 'फ़िल्टर साफ़ करें' : 'Clear Filter'),
                              ),
                            ] else if (allProducts.isEmpty && stores.isNotEmpty) ...[
                              const SizedBox(height: 12),
                              ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: green,
                                  foregroundColor: Colors.white,
                                ),
                                onPressed: () {
                                  Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => StoreDetailsScreen(store: stores.first),
                                    ),
                                  );
                                },
                                child: Text(isHindi ? 'दुकान देखें' : 'View Store'),
                              ),
                            ],
                          ],
                        ),
                      ),
                    )
                  : RefreshIndicator(
                      color: green,
                      onRefresh: () => state.refreshBrowseCatalogIfNeeded(force: true),
                      child: GridView.builder(
                        key: const ValueKey('categories_product_grid'),
                        padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 2,
                          crossAxisSpacing: 10,
                          mainAxisSpacing: 10,
                          childAspectRatio: 0.60,
                        ),
                        itemCount: filtered.length,
                        itemBuilder: (context, index) {
                          final product = filtered[index];
                          return CustomerCatalogHelpers.buildProductCard(
                            context,
                            rawProduct: product,
                            store: storesById[product.storeId],
                            state: state,
                            isHindi: isHindi,
                          );
                        },
                      ),
                    ),
        ),
      ],
    );
  }
}

class _SubcategoryOption {
  final String id;
  final String label;
  const _SubcategoryOption({required this.id, required this.label});
}
