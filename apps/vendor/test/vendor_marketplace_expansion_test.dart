import 'package:flutter_test/flutter_test.dart';
import 'package:vendor/widgets/vendor_media_tools.dart';

void main() {
  group('Category-aware Vendor Pricing Preview', () {
    test('Preserves legacy Grocery rules untouched', () {
      expect(computeVendorPricingPreview(5, 5, category: 'Grocery').customerPrice, 5.0);
      expect(computeVendorPricingPreview(10, 10, category: 'Grocery').customerPrice, 10.0);
      expect(computeVendorPricingPreview(45, 50, category: 'Grocery').customerPrice, 47.0);
      expect(computeVendorPricingPreview(50, 50, category: 'Grocery').customerPrice, 50.0);
      expect(computeVendorPricingPreview(40, null, category: 'Vegetables').customerPrice, 45.0);
    });

    test('Computes department markups and caps accurately', () {
      // Food: 2% max ₹10
      expect(computeVendorPricingPreview(100, null, category: 'Food').customerPrice, 102.0);
      expect(computeVendorPricingPreview(800, null, category: 'Food').customerPrice, 810.0);

      // Fashion / Footwear: 3% max ₹100, never exceeding MRP
      expect(computeVendorPricingPreview(500, null, category: 'Fashion').customerPrice, 515.0);
      expect(computeVendorPricingPreview(5000, null, category: 'Footwear').customerPrice, 5100.0);
      expect(computeVendorPricingPreview(495, 500, category: 'Fashion').customerPrice, 500.0);

      // Mobiles / Laptops / Electronics / Accessories / HomeAppliances / Beauty
      expect(computeVendorPricingPreview(12000, null, category: 'Mobiles').customerPrice, 12240.0);
      expect(computeVendorPricingPreview(40000, null, category: 'Mobiles').customerPrice, 40500.0);
      expect(computeVendorPricingPreview(45000, null, category: 'Laptops').customerPrice, 45900.0);
      expect(computeVendorPricingPreview(120000, null, category: 'Laptops').customerPrice, 121500.0);
      expect(computeVendorPricingPreview(50000, null, category: 'Electronics').customerPrice, 51000.0);
      expect(computeVendorPricingPreview(3000, null, category: 'MobileAccessories').customerPrice, 3050.0);
      expect(computeVendorPricingPreview(50000, null, category: 'HomeAppliances').customerPrice, 51000.0);
      expect(computeVendorPricingPreview(2000, null, category: 'Beauty').customerPrice, 2030.0);
    });

    test('Supports live Admin rule overrides dynamically', () {
      final res = computeVendorPricingPreview(
        500,
        null,
        category: 'Fashion',
        markupPct: 5.0,
        maxMarkupAmount: 150.0,
      );
      expect(res.customerPrice, 525.0);
      expect(res.markup, 25.0);
    });
  });
}
