import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import '../state/vendor_state.dart';
import 'add_product_sheet.dart';
import 'product_library_screen.dart';

class VendorInventoryScreen extends StatelessWidget {
  final bool isTab;
  const VendorInventoryScreen({super.key, this.isTab = false});

  void _showEditStockDialog(BuildContext context, VendorAppState state, GBProduct product) {
    final loc = GBLocalizations.of(context);
    final vendorBase = product.vendorPrice ?? product.price;
    final priceCtrl = TextEditingController(text: vendorBase.toStringAsFixed(0));
    final stockCtrl = TextEditingController(text: product.stockQuantity.toString());

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          loc.isHindi ? '${product.nameHi} अपडेट करें' : 'Edit ${product.nameEn}',
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: priceCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: loc.isHindi ? 'विक्रय मूल्य (₹)' : 'Selling Price (₹)',
                prefixText: '₹ ',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: stockCtrl,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: loc.isHindi ? 'स्टॉक मात्रा (इकाइयाँ)' : 'Stock Quantity (Units)',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(loc.tr('cancel')),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: GBColors.primary,
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              final newPrice = double.tryParse(priceCtrl.text.trim()) ?? vendorBase;
              final newStock = int.tryParse(stockCtrl.text.trim()) ?? product.stockQuantity;
              if (newPrice <= 0) return;
              if (product.mrp != null && product.mrp! > 0 && newPrice > product.mrp!) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(loc.tr('vendor_err_price_exceeds_mrp')),
                    backgroundColor: GBColors.error,
                  ),
                );
                return;
              }

              Navigator.of(ctx).pop();
              final res = await state.apiClient.updateProductStock(
                product.id,
                price: newPrice,
                stockQuantity: newStock,
              );

              if (res.isSuccess) {
                state.fetchProducts();
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(loc.tr('stock_updated')),
                      backgroundColor: GBColors.success,
                    ),
                  );
                }
              }
            },
            child: Text(loc.tr('save')),
          ),
        ],
      ),
    );
  }

  void _openAddProductFlow(BuildContext context, VendorAppState state) {
    showVendorAddProductSheet(context, state);
  }

  @override
  Widget build(BuildContext context) {
    final state = VendorStateProvider.of(context);
    final loc = GBLocalizations.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !isTab,
        leading: isTab
            ? null
            : IconButton(
                icon: const Icon(Icons.arrow_back),
                tooltip: loc.isHindi ? 'पीछे जाएं' : 'Back',
                onPressed: () => Navigator.of(context).pop(),
              ),
        title: Text(
          loc.tr('menu_inventory'),
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.library_add, color: GBColors.primary, size: 24),
            tooltip: loc.isHindi ? 'केंद्रीय लाइब्रेरी' : 'Central Library',
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const ProductLibraryScreen()),
              );
            },
          ),
        ],
      ),
      body: SafeArea(
        child: state.isLoadingProducts
            ? const Center(child: GBLoadingState())
            : state.myProducts.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.inventory_2_outlined, size: 56, color: Colors.grey),
                          const SizedBox(height: 14),
                          Text(
                            loc.isHindi ? 'दुकान में कोई सामान नहीं है' : 'No Products in Your Store',
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            loc.isHindi
                                ? 'केंद्रीय उत्पाद लाइब्रेरी से सामग्री जोड़कर बिक्री शुरू करें।'
                                : 'Add products from the central catalog to start selling to village customers.',
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 12, color: Colors.grey),
                          ),
                          const SizedBox(height: 20),
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: GBColors.primary,
                              foregroundColor: Colors.white,
                            ),
                            icon: const Icon(Icons.add_shopping_cart, size: 18),
                            label: Text(loc.tr('add_to_my_store')),
                            onPressed: () {
                              Navigator.of(context).push(
                                MaterialPageRoute(builder: (_) => const ProductLibraryScreen()),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(16),
                    itemCount: state.myProducts.length,
                    itemBuilder: (context, idx) {
                      final p = state.myProducts[idx];
                      return Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: isDark ? GBColors.cardDark : Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isDark ? GBColors.borderDark : Colors.grey.shade300,
                          ),
                        ),
                        child: Row(
                          children: [
                            GBProductImage(
                              imageUrl: p.imageUrl,
                              width: 56,
                              height: 56,
                              borderRadius: 8,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      loc.isHindi ? p.nameHi : p.nameEn,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      softWrap: true,
                                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14, height: 1.25),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      () {
                                        final vp = (p.vendorPrice ?? p.price).toStringAsFixed(0);
                                        final mrpSuffix = (p.mrp != null && p.mrp! > 0) ? ' • MRP ₹${p.mrp!.toStringAsFixed(0)}' : '';
                                        return '₹$vp$mrpSuffix / ${p.unit} • ${loc.isHindi ? "स्टॉक" : "Stock"}: ${p.stockQuantity}';
                                      }(),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 4,
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: p.inStock
                                                ? Colors.green.withValues(alpha: 0.1)
                                                : Colors.red.withValues(alpha: 0.1),
                                            borderRadius: BorderRadius.circular(4),
                                          ),
                                          child: Text(
                                            p.inStock ? loc.tr('in_stock') : loc.tr('out_of_stock'),
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w700,
                                              color: p.inStock ? GBColors.success : GBColors.error,
                                            ),
                                          ),
                                        ),
                                        if (p.isPendingApproval)
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: Colors.amber.withValues(alpha: 0.15),
                                              borderRadius: BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              loc.tr('vendor_status_in_review'),
                                              style: TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w700,
                                                color: Colors.amber.shade900,
                                              ),
                                            ),
                                          )
                                        else if (p.isRejected)
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: Colors.red.withValues(alpha: 0.12),
                                              borderRadius: BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              loc.tr('vendor_status_needs_fix'),
                                              style: const TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w700,
                                                color: GBColors.error,
                                              ),
                                            ),
                                          )
                                        else
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: GBColors.success.withValues(alpha: 0.12),
                                              borderRadius: BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              loc.tr('vendor_status_live'),
                                              style: const TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w700,
                                                color: GBColors.success,
                                              ),
                                            ),
                                          ),
                                        if (p.imageStatus == 'MISSING_IMAGE')
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: Colors.grey.withValues(alpha: 0.15),
                                              borderRadius: BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              loc.isHindi ? 'फ़ोटो नहीं है' : 'No Photo',
                                              style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Colors.grey),
                                            ),
                                          ),
                                      ],
                                    ),
                                    if (p.isRejected && (p.rejectionReason ?? '').trim().isNotEmpty) ...[
                                      const SizedBox(height: 4),
                                      Text(
                                        p.rejectionReason!.trim(),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: GBColors.error,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                            // Stock Toggle Switch
                            Switch(
                              value: p.inStock,
                              activeColor: GBColors.success,
                              onChanged: (_) => state.toggleProductStock(p.id),
                            ),
                            IconButton(
                              icon: const Icon(Icons.edit_outlined, size: 20, color: GBColors.primary),
                              onPressed: () => _showEditStockDialog(context, state, p),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: GBColors.primary,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add),
        label: Text(
          loc.isHindi ? 'उत्पाद जोड़ें' : 'Add Product',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        onPressed: () => _openAddProductFlow(context, state),
      ),
    );
  }
}
