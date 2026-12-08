import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import '../state/app_state.dart';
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
    final product = widget.product;
    final state = AppStateProvider.of(context);
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;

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

    final specEntries = product.specifications.entries
        .where((e) => !{'addons', 'dietary', 'prep_minutes', 'allergens', 'box_contents'}.contains(e.key))
        .where((e) => e.value != null && e.value.toString().trim().isNotEmpty)
        .toList();

    return Scaffold(
      appBar: AppBar(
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
                          border: Border.all(color: isDark ? GBColors.borderDark : GBColors.borderLight),
                        ),
                        child: images.isEmpty
                            ? Center(
                                child: GBProductImage(
                                  imageUrl: product.imageUrl,
                                  height: boxHeight - 24,
                                  width: boxHeight - 24,
                                  fit: BoxFit.contain,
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
                          color: GBColors.primary.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          product.category,
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: GBColors.primary),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: (_effectiveInStock ? GBColors.success : GBColors.error).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          _effectiveInStock
                              ? (isHi ? 'उपलब्ध ($_effectiveStock)' : 'In Stock ($_effectiveStock)')
                              : (isHi ? 'स्टॉक समाप्त' : 'Out of Stock'),
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: _effectiveInStock ? GBColors.success : GBColors.error,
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
                  if ((product.brand ?? '').isNotEmpty || (product.variant ?? '').isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        if ((product.brand ?? '').isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: GBColors.primary.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              product.brand!,
                              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: GBColors.primary),
                            ),
                          ),
                        if ((product.variant ?? '').isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: Colors.grey.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              product.variant!,
                              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                            ),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 6),
                  Text(
                    isHi
                        ? 'इकाई: ${product.unit} • विक्रेता: ${widget.storeName}'
                        : 'Unit: ${product.unit} • Seller: ${widget.storeName}',
                    style: TextStyle(fontSize: 12.5, color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight),
                  ),
                  const SizedBox(height: 14),

                  // Price + EMI Note
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        '₹${_effectivePrice.toStringAsFixed(0)}',
                        style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: GBColors.primary),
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
                          selectedColor: GBColors.primary.withValues(alpha: 0.16),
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

                  // Specifications & Warranty Info
                  if (specEntries.isNotEmpty ||
                      (product.warrantyInfo ?? '').isNotEmpty ||
                      (boxContents ?? '').isNotEmpty ||
                      product.requiresSerialTracking) ...[
                    const Divider(height: 28),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: isDark ? GBColors.cardDark : Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: isDark ? GBColors.borderDark : GBColors.borderLight),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(loc.tr('warranty_info'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                          const SizedBox(height: 8),
                          for (final e in specEntries)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Row(
                                children: [
                                  Expanded(
                                    flex: 2,
                                    child: Text(e.key, style: const TextStyle(fontSize: 12, color: Colors.grey, fontWeight: FontWeight.w600)),
                                  ),
                                  Expanded(
                                    flex: 3,
                                    child: Text(e.value.toString(), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                                  ),
                                ],
                              ),
                            ),
                          if ((boxContents ?? '').isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text('${isHi ? "बॉक्स में" : "In the Box"}: $boxContents', style: const TextStyle(fontSize: 12)),
                          ],
                          if ((product.warrantyInfo ?? '').isNotEmpty) ...[
                            const SizedBox(height: 6),
                            Text('Warranty: ${product.warrantyInfo!}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: GBColors.primary)),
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

                  const SizedBox(height: 16),

                  // Marketplace Guarantee & Return Disclosure
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: isDark ? GBColors.cardDark : Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: isDark ? GBColors.borderDark : GBColors.borderLight),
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
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: GBColors.primary, decoration: TextDecoration.underline),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // Bottom Add to Cart CTA
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: isDark ? GBColors.surfaceDark : Colors.white,
                border: Border(top: BorderSide(color: isDark ? GBColors.borderDark : GBColors.borderLight)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('₹${_effectivePrice.toStringAsFixed(0)}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
                        Text(
                          _selectedVariant != null ? _selectedVariant!.label : product.unit,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11, color: Colors.grey),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  if (needsVariantPick)
                    ElevatedButton(
                      key: const Key('btn_select_variant_required'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.orange.shade800,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(isHi ? 'कृपया पहले ऊपर से साइज / विकल्प चुनें।' : 'Please select a Size / Variant above first.'),
                          ),
                        );
                      },
                      child: Text(loc.tr('select_variant')),
                    )
                  else
                    GBAddToCartButton(
                      quantity: qty,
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
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
