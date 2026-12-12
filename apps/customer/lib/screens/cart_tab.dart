import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import '../state/app_state.dart';
import 'checkout_screen.dart';
import 'map_picker_screen.dart';

class CartTab extends StatefulWidget {
  final Function(int) onTabChange;

  const CartTab({super.key, required this.onTabChange});

  @override
  State<CartTab> createState() => _CartTabState();
}

class _CartTabState extends State<CartTab> {
  String? _resolvedForStoreId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppStateProvider.of(context);
    final storeId = state.currentCartStoreId;
    if (state.cartItems.isNotEmpty &&
        storeId != null &&
        storeId.isNotEmpty &&
        !state.hasValidCartDistance &&
        _resolvedForStoreId != storeId) {
      _resolvedForStoreId = storeId;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          state.resolveCartStoreCoordinates();
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppStateProvider.of(context);
    final loc = GBLocalizations.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (state.cartItems.isEmpty) {
      return Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            tooltip: loc.isHindi ? 'होम पर वापस जाएं' : 'Back to Home',
            onPressed: () => widget.onTabChange(0),
          ),
          title: Text(loc.tr('my_cart'), style: const TextStyle(fontWeight: FontWeight.w800)),
        ),
        body: GBEmptyState(
          title: loc.tr('cart_empty'),
          message: loc.tr('cart_empty_msg'),
          actionLabel: loc.isHindi ? 'खरीदारी शुरू करें' : 'Start Shopping',
          onAction: () => widget.onTabChange(0), // Switch to Home Tab
        ),
      );
    }

    final bool hasConfirmedAddr = state.hasConfirmedAddress;
    final bool isPricingLoading = hasConfirmedAddr && state.isResolvingStoreLocation;
    final bool hasFee = hasConfirmedAddr && state.hasValidCartDistance && !state.isResolvingStoreLocation;
    final double storeMaxRadiusKm = state.activeCartDeliveryRadiusKm;
    final String radiusLabel = storeMaxRadiusKm == storeMaxRadiusKm.roundToDouble()
        ? storeMaxRadiusKm.toStringAsFixed(0)
        : storeMaxRadiusKm.toStringAsFixed(1);
    final bool isOutOfRange = hasFee && (state.cartDistanceKm ?? 0.0) > storeMaxRadiusKm;
    final bool canProceed = state.canCheckoutWithCalculatedFee && !isPricingLoading;
    final String deliveryFeeText = isPricingLoading
        ? '...'
        : (hasFee ? '₹${state.cartDeliveryFee.toStringAsFixed(0)}' : '--');
    final String totalBillText = isPricingLoading
        ? '...'
        : (hasFee ? '₹${state.cartTotal.toStringAsFixed(0)}' : '--');

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: loc.isHindi ? 'होम पर वापस जाएं' : 'Back to Home',
          onPressed: () => widget.onTabChange(0),
        ),
        title: Text(loc.tr('my_cart'), style: const TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          TextButton(
            onPressed: () => state.clearCart(),
            child: Text(
              loc.isHindi ? 'खाली करें' : 'Clear',
              style: const TextStyle(color: GBColors.error, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  // Store banner
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: GBColors.primary.withOpacity(0.08),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: GBColors.primary.withOpacity(0.3)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.storefront, color: GBColors.primary, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            state.currentCartStoreName ?? (loc.isHindi ? 'स्थानीय दुकान' : 'Local Store'),
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                          ),
                        ),
                        if (state.estimatedCartDeliveryMinutes != null)
                          Text(
                            loc.isHindi
                                ? 'लगभग ${state.estimatedCartDeliveryMinutes} मिनट'
                                : 'Approx. ${state.estimatedCartDeliveryMinutes} mins',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: GBColors.primary,
                            ),
                          )
                        else if (state.cartDistanceKm != null)
                          Text(
                            '${state.cartDistanceKm!.toStringAsFixed(1)} ${loc.isHindi ? "किमी" : "km"}',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: GBColors.primary,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Cart item list
                  ...state.cartItems.map((item) {
                    final p = item.product;
                    return Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: isDark ? GBColors.cardDark : Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isDark ? GBColors.borderDark : GBColors.borderLight,
                        ),
                      ),
                      child: Row(
                        children: [
                          GBProductImage(
                            imageUrl: p.imageUrl,
                            width: 54,
                            height: 54,
                            borderRadius: 8,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  p.getLocalizedName(loc.isHindi),
                                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  item.selectedVariant != null
                                      ? '${p.unit} • ${item.selectedVariant!.label}'
                                      : p.unit,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight,
                                  ),
                                ),
                                if (item.selectedAddons.isNotEmpty)
                                  Text(
                                    '+ ${item.selectedAddons.map((a) => a['name'] ?? '').where((s) => s.toString().isNotEmpty).join(', ')}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                                  ),
                                const SizedBox(height: 4),
                                Text(
                                  '₹${item.effectiveUnitPrice.toStringAsFixed(0)}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 14,
                                    color: GBColors.primary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          GBAddToCartButton(
                            quantity: item.quantity,
                            onAdd: () => state.incrementItem(item.uniqueKey),
                            onIncrement: () => state.incrementItem(item.uniqueKey),
                            onDecrement: () => state.decrementItem(item.uniqueKey),
                          ),
                        ],
                      ),
                    );
                  }),

                  const SizedBox(height: 12),

                  // Delivery Address Card
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: isDark ? GBColors.cardDark : Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: isDark ? GBColors.borderDark : GBColors.borderLight,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Row(
                                children: [
                                  const Icon(Icons.location_on_outlined, color: GBColors.primary, size: 20),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      loc.tr('delivery_address'),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            InkWell(
                              onTap: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute(builder: (_) => const MapPickerScreen()),
                                );
                              },
                              child: Text(
                                loc.tr('change_address'),
                                style: const TextStyle(
                                  color: GBColors.primary,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          state.hasConfirmedAddress
                              ? [
                                  state.selectedAddress.village,
                                  if (state.selectedAddress.landmark != null && state.selectedAddress.landmark!.trim().isNotEmpty)
                                    '${loc.isHindi ? "निकट " : "Near "}${state.selectedAddress.landmark!}',
                                  if (state.selectedAddress.block.trim().isNotEmpty) state.selectedAddress.block,
                                  if (state.selectedAddress.district.trim().isNotEmpty) state.selectedAddress.district,
                                ].where((s) => s.trim().isNotEmpty).join(', ')
                              : (loc.isHindi ? 'अभी कोई पता सहेजा नहीं गया है — पता जोड़ें' : 'No delivery address saved — tap to add address'),
                          style: TextStyle(
                            fontSize: 13,
                            color: isDark ? GBColors.textSecondaryDark : GBColors.textSecondaryLight,
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 16),

                  // Bill Breakdown
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: isDark ? GBColors.cardDark : Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: isDark ? GBColors.borderDark : GBColors.borderLight,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          loc.tr('bill_details'),
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                        ),
                        const SizedBox(height: 12),
                        _buildBillRow(loc.tr('subtotal'), '₹${state.cartSubtotal.toStringAsFixed(0)}'),
                        const SizedBox(height: 8),
                        _buildBillRow(
                          loc.tr('delivery_fee'),
                          deliveryFeeText,
                        ),
                        if (hasFee)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              '${state.cartDistanceKm!.toStringAsFixed(1)} ${loc.isHindi ? "किमी" : "km"} • ${loc.tr('approximate_straight_line_note')}',
                              style: TextStyle(fontSize: 10.5, color: isDark ? GBColors.textSecondaryDark : GBColors.textSecondaryLight),
                            ),
                          )
                        else if (!hasConfirmedAddr)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              loc.tr('distance_unavailable_label'),
                              style: const TextStyle(fontSize: 10.5, color: GBColors.warning),
                            ),
                          )
                        else if (state.isResolvingStoreLocation)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              loc.isHindi ? 'दुकान की दूरी और शुल्क की गणना हो रही है...' : 'Calculating distance and delivery fee...',
                              style: TextStyle(fontSize: 10.5, color: isDark ? GBColors.textSecondaryDark : GBColors.textSecondaryLight),
                            ),
                          )
                        else
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    loc.isHindi
                                        ? 'डिलीवरी चार्ज जोड़ने के लिए अभी दुकान की लोकेशन नहीं मिल पा रही।'
                                        : 'Store coordinates unavailable to calculate delivery fee.',
                                    style: const TextStyle(fontSize: 10.5, color: GBColors.warning),
                                  ),
                                ),
                                TextButton(
                                  style: TextButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 0),
                                    minimumSize: Size.zero,
                                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  onPressed: () => state.resolveCartStoreCoordinates(forceRefresh: true),
                                  child: Text(
                                    loc.isHindi ? 'दोबारा कोशिश करें' : 'Retry',
                                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        const SizedBox(height: 8),
                        _buildBillRow(
                          loc.isHindi ? 'प्लेटफ़ॉर्म चार्ज' : 'Platform Fee',
                          '₹${state.cartPlatformFee.toStringAsFixed(0)}', // Strict ₹3.00
                        ),
                        const Divider(height: 24),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                loc.tr('total_to_pay'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              totalBillText,
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w900,
                                color: GBColors.primary,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                ],
              ),
            ),

            // Checkout Button Bottom Bar: Total on left, Checkout on right (~45% width)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              decoration: BoxDecoration(
                color: isDark ? GBColors.surfaceDark : Colors.white,
                border: Border(
                  top: BorderSide(
                    color: isDark ? GBColors.borderDark : GBColors.borderLight,
                  ),
                ),
              ),
              child: Builder(
                builder: (context) {
                  final screenWidth = MediaQuery.sizeOf(context).width;
                  final checkoutBtnWidth = (screenWidth * 0.45).clamp(142.0, 210.0);
                  return Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              totalBillText,
                              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
                            ),
                            Text(
                              isPricingLoading
                                  ? (loc.isHindi ? 'गणना हो रही है…' : 'Calculating total...')
                                  : (loc.isHindi ? 'कुल बिल' : 'Total Bill'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      SizedBox(
                        width: checkoutBtnWidth,
                        child: Theme(
                          data: Theme.of(context).copyWith(
                            elevatedButtonTheme: ElevatedButtonThemeData(
                              style: ElevatedButton.styleFrom(
                                foregroundColor: Colors.white,
                                disabledForegroundColor: Colors.white70,
                                textStyle: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                ),
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                              ),
                            ),
                          ),
                          child: GBPrimaryButton(
                            key: const Key('btn_cart_proceed_checkout'),
                            backgroundColor: const Color(0xFF126B40),
                            label: !hasConfirmedAddr
                                ? (loc.isHindi ? 'डिलीवरी पता जोड़ें' : 'Add Delivery Address')
                                : (isOutOfRange
                                    ? (loc.isHindi ? '$radiusLabel किमी से बाहर' : 'Out of $radiusLabel km Area')
                                    : (isPricingLoading
                                        ? (loc.isHindi ? 'गणना जारी...' : 'Calculating Fee...')
                                        : (!hasFee
                                            ? (loc.isHindi ? 'शुल्क अप्राप्त' : 'Fee Unavailable')
                                            : loc.tr('proceed_to_checkout')))),
                            onPressed: !hasConfirmedAddr
                                ? () async {
                                    await Navigator.of(context).push(
                                      MaterialPageRoute(builder: (_) => const MapPickerScreen()),
                                    );
                                    if (!context.mounted || !state.hasConfirmedAddress) return;
                                    await state.resolveCartStoreCoordinates(forceRefresh: true);
                                    if (!context.mounted || !state.canCheckoutWithCalculatedFee) return;
                                    Navigator.of(context).push(
                                      MaterialPageRoute(builder: (_) => const CheckoutScreen()),
                                    );
                                  }
                                : (canProceed
                                    ? () {
                                        Navigator.of(context).push(
                                          MaterialPageRoute(builder: (_) => const CheckoutScreen()),
                                        );
                                      }
                                    : null),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBillRow(String label, String value) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13),
          ),
        ),
        const SizedBox(width: 10),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}
