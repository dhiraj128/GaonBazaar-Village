import 'dart:async';
import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import '../state/vendor_state.dart';
import 'add_product_sheet.dart';

class ProductLibraryScreen extends StatefulWidget {
  final bool isTab;
  const ProductLibraryScreen({super.key, this.isTab = false});

  @override
  State<ProductLibraryScreen> createState() => _ProductLibraryScreenState();
}

class _ProductLibraryScreenState extends State<ProductLibraryScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  List<Map<String, dynamic>> _catalog = [];
  bool _isLoading = true;
  String _selectedCategory = 'All';
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadInitial();
    });
  }

  Future<void> _loadInitial() async {
    final state = VendorStateProvider.of(context);
    if (state.categories.isEmpty) {
      await state.fetchCategories();
    }
    await _loadCatalog();
  }

  Future<void> _loadCatalog([String? queryOverride]) async {
    final state = VendorStateProvider.of(context);
    setState(() => _isLoading = true);
    final res = await state.apiClient.getGlobalCatalog(
      query: (queryOverride ?? _searchCtrl.text).trim(),
      category: _selectedCategory == 'All' ? null : _selectedCategory,
    );
    if (!mounted) return;
    setState(() {
      _catalog = res.isSuccess && res.data != null ? res.data! : [];
      _isLoading = false;
    });
  }

  void _onSearchChanged(String val) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 220), () {
      if (mounted) _loadCatalog(val);
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = VendorStateProvider.of(context);
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;

    final categoryChips = <Map<String, String>>[
      {'id': 'All', 'name_en': 'All', 'name_hi': 'सभी'},
      ...state.categories.map((c) => {
            'id': c.id,
            'name_en': c.nameEn,
            'name_hi': c.nameHi,
          }),
    ];

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !widget.isTab,
        leading: widget.isTab
            ? null
            : IconButton(
                icon: const Icon(Icons.arrow_back),
                tooltip: isHi ? 'पीछे जाएं' : 'Back',
                onPressed: () => Navigator.of(context).pop(),
              ),
        title: Text(
          loc.tr('menu_catalog'),
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
        ),
        actions: [
          TextButton.icon(
            onPressed: () => showVendorAddProductSheet(
              context,
              state,
              initialSearchQuery: _searchCtrl.text.trim(),
            ),
            icon: const Icon(Icons.add_circle_outline, size: 18, color: Colors.white),
            label: Text(
              isHi ? 'नया जोड़ें' : 'Add New',
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            // Search bar (English, Hindi, Hinglish, Brand, SKU)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: TextField(
                controller: _searchCtrl,
                onChanged: _onSearchChanged,
                decoration: InputDecoration(
                  hintText: isHi
                      ? 'खोजें: भिंडी, pyaaz, aloo, kurta, charger...'
                      : 'Search bhindi, pyaaz, aloo, kurta, charger...',
                  prefixIcon: const Icon(Icons.search, color: GBColors.primary),
                  suffixIcon: _searchCtrl.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear),
                          onPressed: () {
                            _searchCtrl.clear();
                            _loadCatalog('');
                          },
                        )
                      : null,
                  filled: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),

            // Dynamic Category Filter Chips
            if (categoryChips.length > 1)
              SizedBox(
                height: 40,
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  itemCount: categoryChips.length,
                  itemBuilder: (ctx, i) {
                    final chip = categoryChips[i];
                    final selected = _selectedCategory == chip['id'];
                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: ChoiceChip(
                        label: Text(
                          isHi ? chip['name_hi']! : chip['name_en']!,
                          style: const TextStyle(fontSize: 12),
                        ),
                        selected: selected,
                        selectedColor: GBColors.primary.withValues(alpha: 0.16),
                        onSelected: (_) {
                          setState(() => _selectedCategory = chip['id']!);
                          _loadCatalog();
                        },
                      ),
                    );
                  },
                ),
              ),

            const SizedBox(height: 6),

            // Catalog Results + Add New Product fallback
            Expanded(
              child: _isLoading
                  ? const Center(child: GBLoadingState())
                  : _catalog.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.search_off_rounded, size: 52, color: Colors.grey),
                                const SizedBox(height: 10),
                                Text(
                                  isHi
                                      ? '"${_searchCtrl.text}" मास्टर कैटलॉग में नहीं मिला'
                                      : 'No master catalog match for "${_searchCtrl.text}"',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  isHi
                                      ? 'आप इसे नए उत्पाद के रूप में असली फ़ोटो के साथ जोड़ सकते हैं।'
                                      : 'You can submit it as a new product with an authentic photo for Admin approval.',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                                ),
                                const SizedBox(height: 16),
                                ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: GBColors.primary,
                                    foregroundColor: Colors.white,
                                  ),
                                  onPressed: () => showVendorAddProductSheet(
                                    context,
                                    state,
                                    initialSearchQuery: _searchCtrl.text.trim(),
                                  ),
                                  icon: const Icon(Icons.add_a_photo_outlined, size: 18),
                                  label: Text(isHi ? 'नया उत्पाद जोड़ें' : 'Add New Product'),
                                ),
                              ],
                            ),
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                          itemCount: _catalog.length + 1,
                          itemBuilder: (context, idx) {
                            if (idx == _catalog.length) {
                              return Container(
                                margin: const EdgeInsets.only(top: 6, bottom: 18),
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: GBColors.primary.withValues(alpha: 0.08),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: GBColors.primary.withValues(alpha: 0.3)),
                                ),
                                child: Material(
                                  color: Colors.transparent,
                                  child: ListTile(
                                    contentPadding: EdgeInsets.zero,
                                    leading: const Icon(Icons.add_a_photo_outlined, color: GBColors.primary),
                                    title: Text(
                                      isHi ? 'उत्पाद नहीं मिला? नया कस्टम उत्पाद जोड़ें' : 'Item missing? Add New Custom Product',
                                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                                    ),
                                    subtitle: Text(
                                      isHi ? 'असली फोटो और कीमत के साथ एडमिन सत्यापन हेतु भेजें' : 'Upload real photo & submit for Admin review',
                                      style: const TextStyle(fontSize: 11),
                                    ),
                                    trailing: const Icon(Icons.arrow_forward_ios, size: 14, color: GBColors.primary),
                                    onTap: () => showVendorAddProductSheet(
                                      context,
                                      state,
                                      initialSearchQuery: _searchCtrl.text.trim(),
                                    ),
                                  ),
                                ),
                              );
                            }

                            final item = _catalog[idx];
                            final alreadyAdded = state.myProducts.any(
                              (p) => p.globalProductId == item['id'] || p.nameEn == item['name_en'],
                            );
                            final rawBrand = (item['brand'] ?? '').toString().trim();
                            const dummyBrands = {
                              'farm fresh',
                              'farm direct',
                              'local dairy',
                              'fresh dairy',
                              'local kitchen',
                              'himachal fresh',
                              'desi farm',
                              'refined mill',
                              'desi grain',
                              'mitti craft',
                              'gramin vastra',
                              'campus fit',
                              'smartphone 5g',
                              'probook',
                              'boat / soundmax',
                            };
                            final brand = dummyBrands.contains(rawBrand.toLowerCase()) ? '' : rawBrand;
                            final sku = (item['sku_barcode'] ?? '').toString().trim();
                            final isEanBarcode = RegExp(r'^\d{8,14}$').hasMatch(sku);
                            final defaultUnit = (item['default_unit'] ?? '').toString().trim();
                            final suggestedMrp = (item['suggested_mrp'] as num?)?.toDouble() ?? 0;

                            return Container(
                              margin: const EdgeInsets.only(bottom: 10),
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: Theme.of(context).cardColor,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: Colors.grey.withValues(alpha: 0.2)),
                              ),
                              child: Row(
                                children: [
                                  GBProductImage(
                                    imageUrl: (item['image_url'] ?? '').toString(),
                                    width: 58,
                                    height: 58,
                                    borderRadius: 8,
                                    showMissingLabel: true,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Padding(
                                      padding: const EdgeInsets.only(right: 8),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            isHi
                                                ? (item['name_hi'] ?? item['name_en'] ?? '').toString()
                                                : (item['name_en'] ?? '').toString(),
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14, height: 1.25),
                                          ),
                                          const SizedBox(height: 3),
                                          Text(
                                            [
                                              if (brand.isNotEmpty) brand,
                                              formatCategoryLabel((item['category'] ?? '').toString()),
                                              if (isEanBarcode && defaultUnit.isNotEmpty) defaultUnit,
                                            ].where((e) => e.trim().isNotEmpty).join(' • '),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(fontSize: 11, color: Colors.grey),
                                          ),
                                          if (isEanBarcode && suggestedMrp > 0) ...[
                                            const SizedBox(height: 4),
                                            Text(
                                              'MRP ₹${suggestedMrp.toStringAsFixed(0)}',
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w800,
                                                fontSize: 12.5,
                                                color: GBColors.primary,
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ),
                                  ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: alreadyAdded ? Colors.grey.shade200 : GBColors.primary,
                                      foregroundColor: alreadyAdded ? Colors.black87 : Colors.white,
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                    ),
                                    onPressed: () => showVendorAddProductSheet(
                                      context,
                                      state,
                                      initialCatalogItem: item,
                                    ),
                                    child: Text(
                                      alreadyAdded ? (isHi ? 'फिर जोड़ें' : 'Add More') : loc.tr('add'),
                                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}
