import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import '../state/app_state.dart';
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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _fetchProducts();
    });
  }

  Future<void> _fetchProducts() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    final state = AppStateProvider.of(context);
    final res = await state.apiClient.getStoreProducts(widget.store.id);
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
                          ],
                        ),
                      ],
                    ),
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
                              cat == 'All' ? (loc.isHindi ? 'सभी' : 'All') : cat,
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
                        final filtered = _selectedCategory == 'All'
                            ? _products
                            : _products.where((p) => p.category.toLowerCase() == _selectedCategory.toLowerCase()).toList();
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
                              imageUrl: product.imageUrl,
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
                              onAdd: () => state.addToCartWithValidation(
                                context,
                                product,
                                widget.store.shopName,
                                storeLatitude: widget.store.latitude,
                                storeLongitude: widget.store.longitude,
                              ),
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
