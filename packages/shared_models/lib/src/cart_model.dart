import 'product_model.dart';

class GBCartItem {
  final GBProduct product;
  final GBProductVariant? selectedVariant;
  final List<Map<String, dynamic>> selectedAddons;
  int quantity;

  GBCartItem({
    required this.product,
    this.selectedVariant,
    this.selectedAddons = const [],
    this.quantity = 1,
  });

  String get uniqueKey {
    final varKey = selectedVariant?.id ?? 'base';
    final addonKey = selectedAddons.isEmpty
        ? ''
        : (selectedAddons.map((a) => (a['name'] ?? '').toString().trim()).toList()..sort()).join('|');
    return '${product.id}__${varKey}__$addonKey';
  }

  double get addonsTotalPerUnit => selectedAddons.fold(
        0.0,
        (sum, a) => sum + ((a['price'] as num?)?.toDouble() ?? 0.0),
      );

  double get effectiveUnitPrice =>
      (selectedVariant?.customerPrice ?? product.price) + addonsTotalPerUnit;

  double get totalPrice => double.parse((effectiveUnitPrice * quantity).toStringAsFixed(2));

  Map<String, dynamic> toJson() {
    return {
      'product_id': product.id,
      'quantity': quantity,
      if (selectedVariant != null) 'variant_id': selectedVariant!.id,
      if (selectedVariant?.size != null) 'selected_size': selectedVariant!.size,
      if (selectedVariant?.colour != null) 'selected_colour': selectedVariant!.colour,
      if (selectedAddons.isNotEmpty) 'selected_addons': selectedAddons,
    };
  }
}

class GBCartSummary {
  final List<GBCartItem> items;
  final String? storeId;
  final String? storeName;
  final double subtotal;
  final double deliveryFee;
  final double? originalDeliveryFee;
  final String? offerTag;
  final double platformFee; // Dynamic app_config platform fee (default ₹5.00)
  final double totalAmount;
  final bool isServiceable;
  final double? distanceKm;

  GBCartSummary({
    required this.items,
    this.storeId,
    this.storeName,
    required this.subtotal,
    required this.deliveryFee,
    this.originalDeliveryFee,
    this.offerTag,
    this.platformFee = 5.0,
    required this.totalAmount,
    this.isServiceable = true,
    this.distanceKm,
  });

  int get totalItemCount => items.fold(0, (sum, i) => sum + i.quantity);
}
