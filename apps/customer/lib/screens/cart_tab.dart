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
  final Set<String> _resolvedStoreIds = {};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppStateProvider.of(context);
    for (final storeId in state.cartStoreIds) {
      if (storeId.isNotEmpty &&
          !state.hasValidDistanceForStore(storeId) &&
          !_resolvedStoreIds.contains(storeId)) {
        _resolvedStoreIds.add(storeId);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            state.resolveCartStoreCoordinates(storeId: storeId);
          }
        });
      }
      if (storeId.isNotEmpty && state.hasConfirmedAddress) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            state.syncCartQuoteForStore(storeId);
          }
        });
      }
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

    final storeIds = state.cartStoreIds;
    final bool isMultiStore = storeIds.length > 1;
    final String primaryStoreId = state.activeCheckoutStoreId ?? storeIds.first;
    final bool hasConfirmedAddr = state.hasConfirmedAddress;
    final bool isPricingLoading = hasConfirmedAddr && state.isResolvingStoreLocation;
    final bool hasPrimaryFee = hasConfirmedAddr &&
        state.hasValidDistanceForStore(primaryStoreId) &&
        !state.isResolvingStoreLocation;
    final bool hasAllFees = hasConfirmedAddr &&
        state.hasValidCombinedCartDistances &&
        !state.isResolvingStoreLocation;
    final double storeMaxRadiusKm = state.deliveryRadiusKmForStore(primaryStoreId);
    final String radiusLabel = storeMaxRadiusKm == storeMaxRadiusKm.roundToDouble()
        ? storeMaxRadiusKm.toStringAsFixed(0)
        : storeMaxRadiusKm.toStringAsFixed(1);
    final bool isPrimaryOutOfRange =
        hasPrimaryFee && (state.distanceKmForStore(primaryStoreId) ?? 0.0) > storeMaxRadiusKm;
    final bool canProceed = state.canCheckoutStore(primaryStoreId) && !isPricingLoading;
    final String deliveryFeeText = isPricingLoading
        ? '...'
        : (isMultiStore
            ? (hasAllFees
                ? '₹${storeIds.fold<double>(0.0, (s, sid) => s + state.deliveryFeeForStore(sid)).toStringAsFixed(0)}'
                : '--')
            : (hasPrimaryFee ? '₹${state.deliveryFeeForStore(primaryStoreId).toStringAsFixed(0)}' : '--'));
    final String totalBillText = isPricingLoading
        ? '...'
        : (isMultiStore
            ? (hasAllFees ? '₹${state.combinedCartTotal.toStringAsFixed(0)}' : '--')
            : (hasPrimaryFee ? '₹${state.totalForStore(primaryStoreId).toStringAsFixed(0)}' : '--'));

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
                  if (isMultiStore) ...[
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: GBColors.primary.withOpacity(0.08),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: GBColors.primary.withOpacity(0.28)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.local_shipping_outlined, color: GBColors.primary, size: 18),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              loc.isHindi
                                  ? 'कार्ट में ${storeIds.length} अलग-अलग दुकानें हैं — हर दुकान से अलग चेकआउट और डिलीवरी होगी।'
                                  : '${storeIds.length} stores in cart — organized by store with separate delivery.',
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  // Store Groups (1 store = clean single banner + items; N stores = grouped cards)
                  for (int groupIdx = 0; groupIdx < storeIds.length; groupIdx++) ...[
                    Builder(
                      builder: (context) {
                        final sid = storeIds[groupIdx];
                        final groupItems = state.itemsForStore(sid);
                        final storeName = state.storeNameForStore(sid);
                        final storeEta = state.estimatedDeliveryMinutesForStore(sid);
                        final storeDist = state.distanceKmForStore(sid);
                        final storeRadius = state.deliveryRadiusKmForStore(sid);
                        final storeRadiusLabel = storeRadius == storeRadius.roundToDouble()
                            ? storeRadius.toStringAsFixed(0)
                            : storeRadius.toStringAsFixed(1);
                        final storeHasFee = hasConfirmedAddr &&
                            state.hasValidDistanceForStore(sid) &&
                            !state.isResolvingStoreLocation;
                        final storeOutOfRange =
                            storeHasFee && (storeDist ?? 0.0) > storeRadius;
                        final storeCanCheckout = state.canCheckoutStore(sid) && !isPricingLoading;
                        final storeSubtotal = state.subtotalForStore(sid);
                        final storeDelivery = state.deliveryFeeForStore(sid);
                        final storeTotal = state.totalForStore(sid);

                        Widget buildItemCard(item) {
                          final p = item.product;
                          return Container(
                            margin: const EdgeInsets.only(bottom: 10),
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
                                  category: p.category,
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
                        }

                        if (!isMultiStore) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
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
                                        storeName,
                                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                                      ),
                                    ),
                                    if (storeEta != null)
                                      Text(
                                        loc.isHindi ? 'लगभग $storeEta मिनट' : 'Approx. $storeEta mins',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: GBColors.primary,
                                        ),
                                      )
                                    else if (storeDist != null)
                                      Text(
                                        '${storeDist.toStringAsFixed(1)} ${loc.isHindi ? "किमी" : "km"}',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: GBColors.primary,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 14),
                              ...groupItems.map(buildItemCard),
                            ],
                          );
                        }

                        return Container(
                          key: Key('cart_store_group_$sid'),
                          margin: const EdgeInsets.only(bottom: 14),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: isDark ? GBColors.surfaceDark : const Color(0xFFFAFBF9),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: sid == primaryStoreId
                                  ? GBColors.primary.withOpacity(0.55)
                                  : (isDark ? GBColors.borderDark : GBColors.borderLight),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Icon(Icons.storefront, color: GBColors.primary, size: 19),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      storeName,
                                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                                    ),
                                  ),
                                  if (storeEta != null)
                                    Text(
                                      loc.isHindi ? '~$storeEta मिनट' : '~$storeEta mins',
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        color: GBColors.primary,
                                      ),
                                    ),
                                  const SizedBox(width: 6),
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline, size: 18, color: GBColors.error),
                                    tooltip: loc.isHindi ? 'यह दुकान हटाएं' : 'Remove store items',
                                    constraints: const BoxConstraints(),
                                    padding: const EdgeInsets.all(4),
                                    onPressed: () => state.clearStoreCart(sid),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              ...groupItems.map(buildItemCard),
                              const SizedBox(height: 4),
                              Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: isDark ? GBColors.cardDark : Colors.white,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: isDark ? GBColors.borderDark : GBColors.borderLight,
                                  ),
                                ),
                                child: Column(
                                  children: [
                                    _buildBillRow(
                                      loc.tr('subtotal'),
                                      '₹${storeSubtotal.toStringAsFixed(0)}',
                                    ),
                                    const SizedBox(height: 4),
                                    _buildBillRow(
                                      storeHasFee && storeDist != null
                                          ? '${loc.tr('delivery_fee')} (${storeDist.toStringAsFixed(1)} km)'
                                          : loc.tr('delivery_fee'),
                                      isPricingLoading
                                          ? '...'
                                          : (storeHasFee
                                              ? (storeDelivery == 0
                                                  ? 'FREE'
                                                  : '₹${storeDelivery.toStringAsFixed(0)}')
                                              : '--'),
                                      strikeValue: (!isPricingLoading &&
                                              storeHasFee &&
                                              storeDelivery == 0 &&
                                              state.originalDeliveryFeeForStore(sid) > 0)
                                          ? '₹${state.originalDeliveryFeeForStore(sid).toStringAsFixed(0)}'
                                          : null,
                                      valueColor: (!isPricingLoading && storeHasFee && storeDelivery == 0)
                                          ? const Color(0xFF0C8346)
                                          : null,
                                    ),
                                    const SizedBox(height: 4),
                                    _buildBillRow(
                                      loc.isHindi ? 'प्लेटफ़ॉर्म चार्ज' : 'Platform Fee',
                                      '₹${state.appPlatformFee.toStringAsFixed(0)}',
                                    ),
                                    const Divider(height: 14),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            storeHasFee
                                                ? '₹${storeTotal.toStringAsFixed(0)}'
                                                : (storeOutOfRange
                                                    ? (loc.isHindi
                                                        ? '$storeRadiusLabel किमी से बाहर'
                                                        : 'Out of $storeRadiusLabel km range')
                                                    : '--'),
                                            style: const TextStyle(
                                              fontSize: 15,
                                              fontWeight: FontWeight.w900,
                                              color: GBColors.primary,
                                            ),
                                          ),
                                        ),
                                        ElevatedButton(
                                          key: Key('btn_checkout_store_$sid'),
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor: const Color(0xFF126B40),
                                            foregroundColor: Colors.white,
                                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                            textStyle: const TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          onPressed: storeCanCheckout
                                              ? () {
                                                  state.setActiveCheckoutStoreId(sid);
                                                  Navigator.of(context).push(
                                                    MaterialPageRoute(builder: (_) => const CheckoutScreen()),
                                                  );
                                                }
                                              : null,
                                          child: Text(
                                            storeOutOfRange
                                                ? (loc.isHindi ? 'क्षेत्र से बाहर' : 'Out of Range')
                                                : (loc.isHindi ? 'ऑर्डर करें' : 'Checkout Store'),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ],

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
                          isMultiStore
                              ? (loc.isHindi ? 'सभी दुकानों का कुल बिल (${storeIds.length} दुकानें)' : 'Combined Summary (${storeIds.length} Stores)')
                              : loc.tr('bill_details'),
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                        ),
                        const SizedBox(height: 12),
                        _buildBillRow(
                          loc.tr('subtotal'),
                          '₹${(isMultiStore ? state.combinedCartSubtotal : state.cartSubtotal).toStringAsFixed(0)}',
                        ),
                        const SizedBox(height: 8),
                        _buildBillRow(
                          loc.tr('delivery_fee'),
                          (!isMultiStore && hasPrimaryFee && state.deliveryFeeForStore(primaryStoreId) == 0)
                              ? 'FREE (Launch Offer)'
                              : deliveryFeeText,
                          strikeValue: (!isMultiStore &&
                                  !isPricingLoading &&
                                  hasPrimaryFee &&
                                  state.deliveryFeeForStore(primaryStoreId) == 0 &&
                                  state.originalDeliveryFeeForStore(primaryStoreId) > 0)
                              ? '₹${state.originalDeliveryFeeForStore(primaryStoreId).toStringAsFixed(0)}'
                              : null,
                          valueColor: (!isMultiStore &&
                                  !isPricingLoading &&
                                  hasPrimaryFee &&
                                  state.deliveryFeeForStore(primaryStoreId) == 0)
                              ? const Color(0xFF0C8346)
                              : null,
                        ),
                        if (!isMultiStore && hasPrimaryFee)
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
                        else if (!hasAllFees)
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
                                  onPressed: () {
                                    for (final sid in storeIds) {
                                      state.resolveCartStoreCoordinates(forceRefresh: true, storeId: sid);
                                    }
                                  },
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
                          '₹${(storeIds.length * state.appPlatformFee).toStringAsFixed(0)}',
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

            // Dynamic Launch Offer Free-Delivery Progress Bar (only when launch_offer_active && dist <= max_free_delivery_km)
            Builder(
              builder: (context) {
                final storeDist = state.distanceKmForStore(primaryStoreId);
                if (isMultiStore ||
                    !state.isLaunchOfferActiveNow ||
                    !hasPrimaryFee ||
                    storeDist == null ||
                    storeDist > state.maxFreeDeliveryKm) {
                  return const SizedBox.shrink();
                }
                final offer = state.evaluateDeliveryOfferForStore(primaryStoreId);
                final threshold = offer.freeDeliveryThreshold;
                if (threshold == null || threshold <= 0) return const SizedBox.shrink();
                final subtotal = state.subtotalForStore(primaryStoreId);
                final isUnlocked = offer.deliveryFee == 0 && offer.originalDeliveryFee > 0;
                final remaining = (threshold - subtotal).clamp(0.0, threshold).ceil();
                final progress = (subtotal / threshold).clamp(0.0, 1.0);
                final savedStr = offer.originalDeliveryFee.toStringAsFixed(0);
                final msg = isUnlocked
                    ? 'FREE Delivery Unlocked! You saved ₹$savedStr with Launch Offer.'
                    : (offer.isFirstOrder
                        ? 'Add ₹$remaining more to unlock FREE Delivery on your 1st order!'
                        : 'Add ₹$remaining more to unlock FREE Delivery!');
                return Container(
                  key: const ValueKey('cart_free_delivery_progress'),
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                  decoration: BoxDecoration(
                    color: isUnlocked
                        ? (isDark ? const Color(0xFF0E3A24) : const Color(0xFFEAF7EF))
                        : (isDark ? const Color(0xFF2B2412) : const Color(0xFFFFF8E6)),
                    border: Border(
                      top: BorderSide(
                        color: isUnlocked
                            ? const Color(0xFF15803D).withValues(alpha: 0.35)
                            : const Color(0xFFD97706).withValues(alpha: 0.35),
                      ),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Icon(
                            isUnlocked ? Icons.check_circle_rounded : Icons.local_shipping_outlined,
                            size: 16,
                            color: isUnlocked ? const Color(0xFF15803D) : const Color(0xFFB45309),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              msg,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: isUnlocked
                                    ? (isDark ? const Color(0xFF86EFAC) : const Color(0xFF14532D))
                                    : (isDark ? const Color(0xFFFDE68A) : const Color(0xFF92400E)),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(99),
                        child: LinearProgressIndicator(
                          value: isUnlocked ? 1.0 : progress,
                          minHeight: 5,
                          backgroundColor: isUnlocked
                              ? const Color(0xFF15803D).withValues(alpha: 0.18)
                              : const Color(0xFFD97706).withValues(alpha: 0.18),
                          valueColor: AlwaysStoppedAnimation<Color>(
                            isUnlocked ? const Color(0xFF15803D) : const Color(0xFFD97706),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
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
                                  : (isMultiStore
                                      ? (loc.isHindi ? '${storeIds.length} दुकानों का कुल बिल' : 'Total (${storeIds.length} stores)')
                                      : (loc.isHindi ? 'कुल बिल' : 'Total Bill')),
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
                                : (isPrimaryOutOfRange
                                    ? (loc.isHindi ? '$radiusLabel किमी से बाहर' : 'Out of $radiusLabel km Area')
                                    : (isPricingLoading
                                        ? (loc.isHindi ? 'गणना जारी...' : 'Calculating Fee...')
                                        : (!hasPrimaryFee
                                            ? (loc.isHindi ? 'शुल्क अप्राप्त' : 'Fee Unavailable')
                                            : (isMultiStore
                                                ? (loc.isHindi ? 'दुकान 1 चेकआउट' : 'Checkout Store 1')
                                                : loc.tr('proceed_to_checkout'))))),
                            onPressed: !hasConfirmedAddr
                                ? () async {
                                    await Navigator.of(context).push(
                                      MaterialPageRoute(builder: (_) => const MapPickerScreen()),
                                    );
                                    if (!context.mounted || !state.hasConfirmedAddress) return;
                                    for (final sid in state.cartStoreIds) {
                                      await state.resolveCartStoreCoordinates(forceRefresh: true, storeId: sid);
                                    }
                                    if (!context.mounted || !state.canCheckoutStore(primaryStoreId)) return;
                                    state.setActiveCheckoutStoreId(primaryStoreId);
                                    Navigator.of(context).push(
                                      MaterialPageRoute(builder: (_) => const CheckoutScreen()),
                                    );
                                  }
                                : (canProceed
                                    ? () {
                                        state.setActiveCheckoutStoreId(primaryStoreId);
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

  Widget _buildBillRow(
    String label,
    String value, {
    String? strikeValue,
    Color? valueColor,
  }) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Flexible(
          child: Text(
            label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13),
          ),
        ),
        const SizedBox(width: 10),
        Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            if (strikeValue != null) ...[
              Text(
                strikeValue,
                style: const TextStyle(
                  fontSize: 12,
                  color: Colors.grey,
                  decoration: TextDecoration.lineThrough,
                ),
              ),
              const SizedBox(width: 6),
            ],
            Text(
              value,
              textAlign: TextAlign.end,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: valueColor,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
