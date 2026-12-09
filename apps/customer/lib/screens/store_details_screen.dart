import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import '../state/app_state.dart';
import 'home_tab.dart';
import 'product_details_screen.dart';

class StoreDetailsScreen extends StatefulWidget {
  final GBStore store;

  const StoreDetailsScreen({super.key, required this.store});

  @override
  State<StoreDetailsScreen> createState() => _StoreDetailsScreenState();
}

class _StoreDetailsScreenState extends State<StoreDetailsScreen> {
  List<GBProduct> _products = [];
  bool _isLoading = true;
  String _selectedCategory = 'All';
  String _searchQuery = '';
  String _sortBy = 'featured';
  bool _vegOnly = false;
  final TextEditingController _searchCtrl = TextEditingController();

  static String _formatStoreCategoryLabel(String raw, bool isHi) {
    switch (raw.toLowerCase()) {
      case 'vegetables':
        return isHi ? 'सब्ज़ियाँ' : 'Vegetables';
      case 'fruits':
        return isHi ? 'फल' : 'Fruits';
      case 'grocery':
        return isHi ? 'किराना व राशन' : 'Grocery & Staples';
      case 'dairy':
        return isHi ? 'दूध व डेयरी' : 'Dairy & Milk';
      case 'food':
        return isHi ? 'खाना व रेस्टोरेंट' : 'Food & Dining';
      case 'snacks':
        return isHi ? 'स्नैक्स व बिस्कुट' : 'Packaged Snacks';
      case 'fashion':
        return isHi ? 'कपड़े व फ़ैशन' : 'Fashion';
      case 'footwear':
        return isHi ? 'जूते व चप्पल' : 'Footwear';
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
      case 'homeappliances':
        return isHi ? 'घरेलू उपकरण' : 'Home Appliances';
      case 'beauty':
        return isHi ? 'सौंदर्य उत्पाद' : 'Beauty';
      case 'personalcare':
        return isHi ? 'पर्सनल केयर' : 'Personal Care';
      case 'cleaning':
        return isHi ? 'सफ़ाई सामग्री' : 'Cleaning & Laundry';
      case 'household':
        return isHi ? 'घरेलू सामान' : 'Household';
      case 'kitchen':
        return isHi ? 'रसोई सामान' : 'Home & Kitchen';
      case 'stationery':
        return isHi ? 'स्टेशनरी' : 'Stationery';
      case 'pooja':
        return isHi ? 'पूजा सामग्री' : 'Puja & Religious';
      default:
        return raw;
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _fetchProducts();
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _fetchProducts() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    final state = AppStateProvider.of(context);
    final res = await state.apiClient.getStoreProducts(
      widget.store.id,
      query: _searchQuery.trim().isEmpty ? null : _searchQuery.trim(),
      dietary: _vegOnly ? 'veg' : null,
      sortBy: _sortBy == 'featured' ? null : _sortBy,
    );
    if (res.isSuccess && res.data != null) {
      _products = res.data!;
    } else {
      _products = [];
    }
    if (mounted) {
      setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppStateProvider.of(context);
    final loc = GBLocalizations.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.store.shopName, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
      ),
      body: SafeArea(
        child: Column(
          children: [
            // Store Info Banner
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: isDark ? GBColors.cardDark : Colors.white,
                border: Border(bottom: BorderSide(color: isDark ? GBColors.borderDark : GBColors.borderLight)),
              ),
              child: Row(
                children: [
                  Container(
                    width: 50,
                    height: 50,
                    decoration: BoxDecoration(
                      color: GBColors.primary.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.storefront, color: GBColors.primary, size: 28),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(widget.store.shopName, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                        Text('${widget.store.village}, ${widget.store.block}', style: TextStyle(fontSize: 12, color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight)),
                        Row(
                          children: [
                            const Icon(Icons.star, size: 14, color: Colors.amber),
                            const SizedBox(width: 4),
                            Text(
                              widget.store.distanceKm != null
                                  ? '${widget.store.rating} • ${widget.store.distanceKm!.toStringAsFixed(1)} ${loc.isHindi ? "किमी दूर" : "km away"}'
                                  : '${widget.store.rating}',
                              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                            ),
                            if (widget.store.supportsPreparedFood) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: Colors.orange.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  '${widget.store.defaultPrepMinutes} min prep',
                                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Colors.orange.shade900),
                                ),
                              ),
                            ],
                            if (widget.store.fssaiVerified) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: GBColors.success.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: const Text(
                                  'FSSAI Verified',
                                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: GBColors.success),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            // Search & Sort Filters inside Store
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchCtrl,
                      onSubmitted: (_) => _fetchProducts(),
                      onChanged: (v) => setState(() => _searchQuery = v),
                      decoration: InputDecoration(
                        hintText: loc.isHindi ? 'दुकान में सामान खोजें...' : 'Search in store...',
                        prefixIcon: const Icon(Icons.search, size: 18),
                        suffixIcon: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (_searchQuery.trim().isNotEmpty)
                              IconButton(
                                icon: const Icon(Icons.close, size: 18),
                                tooltip: loc.isHindi ? 'साफ़ करें' : 'Clear',
                                onPressed: () {
                                  _searchCtrl.clear();
                                  setState(() => _searchQuery = '');
                                  _fetchProducts();
                                },
                              ),
                            GBVoiceMicButton(
                              isListening: false,
                              onTap: () async {
                                final spoken = await showCustomerVoiceSearchSheet(
                                  context,
                                  isHindiUi: loc.isHindi,
                                );
                                if (!mounted || spoken == null || spoken.trim().isEmpty) return;
                                final clean = spoken.trim();
                                _searchCtrl.text = clean;
                                _searchCtrl.selection = TextSelection.collapsed(offset: clean.length);
                                setState(() => _searchQuery = clean);
                                await _fetchProducts();
                              },
                            ),
                            const SizedBox(width: 4),
                          ],
                        ),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  DropdownButton<String>(
                    value: _sortBy,
                    underline: const SizedBox.shrink(),
                    items: [
                      DropdownMenuItem(value: 'featured', child: Text(loc.isHindi ? 'प्रमुख' : 'Featured', style: const TextStyle(fontSize: 12))),
                      DropdownMenuItem(value: 'price_asc', child: Text(loc.isHindi ? 'कम दाम' : 'Low-High', style: const TextStyle(fontSize: 12))),
                      DropdownMenuItem(value: 'price_desc', child: Text(loc.isHindi ? 'ज़्यादा दाम' : 'High-Low', style: const TextStyle(fontSize: 12))),
                    ],
                    onChanged: (val) {
                      if (val == null) return;
                      setState(() => _sortBy = val);
                      _fetchProducts();
                    },
                  ),
                ],
              ),
            ),
            if (widget.store.supportsPreparedFood || widget.store.category.toLowerCase() == 'food')
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                child: Row(
                  children: [
                    FilterChip(
                      label: Text(loc.isHindi ? 'केवल शाकाहारी (Veg Only)' : 'Veg Only', style: const TextStyle(fontSize: 11.5)),
                      selected: _vegOnly,
                      selectedColor: GBColors.success.withValues(alpha: 0.16),
                      onSelected: (sel) {
                        setState(() => _vegOnly = sel);
                        _fetchProducts();
                      },
                    ),
                  ],
                ),
              ),

            // Category filter pills within store
            if (!_isLoading && _products.isNotEmpty) ...[
              Builder(
                builder: (context) {
                  final cats = <String>{'All', ..._products.map((e) => e.category)}.toList();
                  if (cats.length <= 2) return const SizedBox.shrink();
                  return SizedBox(
                    height: 46,
                    child: ListView.builder(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      itemCount: cats.length,
                      itemBuilder: (ctx, i) {
                        final cat = cats[i];
                        final selected = _selectedCategory == cat;
                        return Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: ChoiceChip(
                            label: Text(
                              cat == 'All' ? (loc.isHindi ? 'सभी' : 'All') : _formatStoreCategoryLabel(cat, loc.isHindi),
                              style: const TextStyle(fontSize: 12),
                            ),
                            selected: selected,
                            selectedColor: GBColors.primary.withValues(alpha: 0.16),
                            onSelected: (_) => setState(() => _selectedCategory = cat),
                          ),
                        );
                      },
                    ),
                  );
                },
              ),
            ],

            // Products Grid
            Expanded(
              child: _isLoading
                  ? const Center(child: GBLoadingState())
                  : Builder(
                      builder: (context) {
                        final qLow = _searchQuery.trim().toLowerCase();
                        final filtered = _products.where((p) {
                          if (_selectedCategory != 'All' &&
                              p.category.toLowerCase() != _selectedCategory.toLowerCase()) {
                            return false;
                          }
                          if (qLow.isEmpty) return true;
                          final hay =
                              '${p.nameEn} ${p.nameHi} ${p.category} ${p.subcategory ?? ''} ${p.brand ?? ''} ${p.variant ?? ''} ${p.unit}'
                                  .toLowerCase();
                          return hay.contains(qLow);
                        }).toList();
                        if (filtered.isEmpty) {
                          return Center(
                            child: GBEmptyState(
                              title: loc.tr('no_products_found'),
                              message: loc.isHindi
                                  ? 'इस श्रेणी में कोई उपलब्ध उत्पाद नहीं है।'
                                  : 'No approved in-stock items in this category yet.',
                              actionLabel: loc.isHindi ? 'सभी देखें' : 'Show All',
                              onAction: () => setState(() => _selectedCategory = 'All'),
                            ),
                          );
                        }
                        return GridView.builder(
                          padding: const EdgeInsets.all(16),
                          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 2,
                            mainAxisSpacing: 12,
                            crossAxisSpacing: 12,
                            childAspectRatio: 0.68,
                          ),
                          itemCount: filtered.length,
                          itemBuilder: (context, index) {
                            final product = filtered[index];
                            final qty = state.getItemQuantity(product.id);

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
                                      storeName: widget.store.shopName,
                                      storeLatitude: widget.store.latitude,
                                      storeLongitude: widget.store.longitude,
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
                                        storeName: widget.store.shopName,
                                        storeLatitude: widget.store.latitude,
                                        storeLongitude: widget.store.longitude,
                                      ),
                                    ),
                                  );
                                  return;
                                }
                                state.addToCartWithValidation(
                                  context,
                                  product,
                                  widget.store.shopName,
                                  storeLatitude: widget.store.latitude,
                                  storeLongitude: widget.store.longitude,
                                );
                              },
                              onIncrement: () => state.incrementItem(product.id),
                              onDecrement: () => state.decrementItem(product.id),
                            );
                          },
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
