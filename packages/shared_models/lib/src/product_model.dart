class GBProductVariant {
  final String id;
  final String label;
  final String? size;
  final String? colour;
  final String? design;
  final String? ram;
  final String? storage;
  final String? portion;
  final String? sku;
  final double vendorPrice;
  final double customerPrice;
  final double displayPrice;
  final double platformMarkup;
  final double itemMargin;
  final double? mrp;
  final int stockQuantity;
  final bool inStock;
  final String imageUrl;

  const GBProductVariant({
    required this.id,
    required this.label,
    this.size,
    this.colour,
    this.design,
    this.ram,
    this.storage,
    this.portion,
    this.sku,
    required this.vendorPrice,
    required this.customerPrice,
    double? displayPrice,
    double? platformMarkup,
    this.itemMargin = 0.0,
    this.mrp,
    this.stockQuantity = 0,
    this.inStock = true,
    this.imageUrl = '',
  })  : displayPrice = displayPrice ?? customerPrice,
        platformMarkup = platformMarkup ?? itemMargin;

  factory GBProductVariant.fromJson(Map<String, dynamic> json) {
    final cust = ((json['display_price'] ?? json['customer_price'] ?? json['price'] ?? json['vendor_price']) as num?)?.toDouble() ?? 0.0;
    final vend = ((json['vendor_price'] ?? cust) as num?)?.toDouble() ?? cust;
    final mk = ((json['platform_markup'] ?? json['item_margin']) as num?)?.toDouble() ?? double.parse((cust - vend).toStringAsFixed(2));
    final qty = (json['stock_quantity'] as num?)?.toInt() ?? 0;
    return GBProductVariant(
      id: (json['id'] ?? '').toString(),
      label: (json['label'] ?? 'Option').toString(),
      size: json['size']?.toString(),
      colour: (json['colour'] ?? json['color'])?.toString(),
      design: json['design']?.toString(),
      ram: json['ram']?.toString(),
      storage: json['storage']?.toString(),
      portion: json['portion']?.toString(),
      sku: json['sku']?.toString(),
      vendorPrice: vend,
      customerPrice: cust,
      displayPrice: cust,
      platformMarkup: mk,
      itemMargin: mk,
      mrp: (json['mrp'] as num?)?.toDouble(),
      stockQuantity: qty,
      inStock: (json['in_stock'] as bool? ?? true) && (json['stock_quantity'] == null || qty > 0),
      imageUrl: (json['image_url'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'label': label,
      if (size != null) 'size': size,
      if (colour != null) 'colour': colour,
      if (design != null) 'design': design,
      if (ram != null) 'ram': ram,
      if (storage != null) 'storage': storage,
      if (portion != null) 'portion': portion,
      if (sku != null) 'sku': sku,
      'vendor_price': vendorPrice,
      'price': displayPrice,
      'display_price': displayPrice,
      'platform_markup': platformMarkup,
      'customer_price': displayPrice,
      'item_margin': platformMarkup,
      if (mrp != null) 'mrp': mrp,
      'stock_quantity': stockQuantity,
      'in_stock': inStock,
      'image_url': imageUrl,
    };
  }
}

class GBProduct {
  final String id;
  final String storeId;
  final String? globalProductId;
  final String nameEn;
  final String nameHi;
  final String category;
  final String? subcategory;
  final String? brand;
  final String? variant;
  final String? skuBarcode;
  final String unit;
  final double price;
  final double? mrp;
  final double? vendorPrice;
  final double? displayPrice;
  final double? platformMarkup;
  final double? customerPrice;
  final double? itemMargin;
  final String imageUrl;
  final String? thumbnailUrl;
  final List<String> galleryUrls;
  final Map<String, dynamic> specifications;
  final List<GBProductVariant> variants;
  final String? warrantyInfo;
  final String? returnPolicySummary;
  final bool requiresSerialTracking;
  final int returnWindowHours;
  final bool inStock;
  final int stockQuantity;
  final String approvalStatus;
  final String? rejectionReason;
  final String imageStatus;
  final String? imageSource;
  final bool isMasterLinked;
  final String? adminReviewNotes;

  GBProduct({
    required this.id,
    required this.storeId,
    this.globalProductId,
    required this.nameEn,
    required this.nameHi,
    required this.category,
    this.subcategory,
    this.brand,
    this.variant,
    this.skuBarcode,
    required this.unit,
    required this.price,
    this.mrp,
    this.vendorPrice,
    this.displayPrice,
    this.platformMarkup,
    this.customerPrice,
    this.itemMargin,
    required this.imageUrl,
    this.thumbnailUrl,
    this.galleryUrls = const [],
    this.specifications = const {},
    this.variants = const [],
    this.warrantyInfo,
    this.returnPolicySummary,
    this.requiresSerialTracking = false,
    this.returnWindowHours = 24,
    this.inStock = true,
    this.stockQuantity = 50,
    this.approvalStatus = 'approved',
    this.rejectionReason,
    this.imageStatus = 'VERIFIED',
    this.imageSource,
    this.isMasterLinked = false,
    this.adminReviewNotes,
  });

  String getLocalizedName(bool isHindi) => isHindi ? nameHi : nameEn;

  bool get isApproved => approvalStatus.toLowerCase() == 'approved';
  bool get isPendingApproval {
    final s = approvalStatus.toLowerCase();
    return s == 'pending_review' || s == 'pending_approval';
  }
  bool get isRejected => approvalStatus.toLowerCase() == 'rejected';
  bool get hasVerifiedImage =>
      imageUrl.trim().isNotEmpty && imageStatus != 'MISSING_IMAGE' && imageStatus != 'BROKEN_IMAGE';

  List<String> get allImages {
    final seen = <String>{};
    final list = <String>[];
    if (imageUrl.trim().isNotEmpty && seen.add(imageUrl.trim())) {
      list.add(imageUrl.trim());
    }
    for (final g in galleryUrls) {
      final clean = g.trim();
      if (clean.isNotEmpty && seen.add(clean)) {
        list.add(clean);
      }
    }
    return list;
  }

  bool get hasSelectableVariants => variants.isNotEmpty;

  factory GBProduct.fromJson(Map<String, dynamic> json) {
    final rawGallery = json['gallery_urls'];
    final parsedGallery = rawGallery is List
        ? rawGallery.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList()
        : <String>[];
    final rawSpecs = json['specifications'];
    final parsedSpecs = rawSpecs is Map ? Map<String, dynamic>.from(rawSpecs) : <String, dynamic>{};
    final rawVariants = json['variants'];
    final parsedVariants = rawVariants is List
        ? rawVariants.whereType<Map>().map((e) => GBProductVariant.fromJson(Map<String, dynamic>.from(e))).toList()
        : <GBProductVariant>[];

    return GBProduct(
      id: json['id'] as String,
      storeId: json['store_id'] as String? ?? '',
      globalProductId: json['global_product_id'] as String?,
      nameEn: json['name_en'] as String? ?? json['custom_name_en'] as String? ?? 'Product',
      nameHi: json['name_hi'] as String? ?? json['custom_name_hi'] as String? ?? 'उत्पाद',
      category: json['category'] as String? ?? 'Grocery',
      subcategory: json['subcategory'] as String?,
      brand: json['brand'] as String?,
      variant: json['variant'] as String?,
      skuBarcode: json['sku_barcode'] as String?,
      unit: json['unit'] as String? ?? '1 kg',
      price: ((json['display_price'] ?? json['customer_price'] ?? json['price']) as num).toDouble(),
      mrp: (json['mrp'] as num?)?.toDouble(),
      vendorPrice: (json['vendor_price'] as num?)?.toDouble(),
      displayPrice: ((json['display_price'] ?? json['customer_price'] ?? json['price']) as num?)?.toDouble(),
      platformMarkup: ((json['platform_markup'] ?? json['item_margin']) as num?)?.toDouble(),
      customerPrice: ((json['display_price'] ?? json['customer_price']) as num?)?.toDouble(),
      itemMargin: ((json['platform_markup'] ?? json['item_margin']) as num?)?.toDouble(),
      imageUrl: json['image_url'] as String? ?? '',
      thumbnailUrl: json['thumbnail_url'] as String?,
      galleryUrls: parsedGallery,
      specifications: parsedSpecs,
      variants: parsedVariants,
      warrantyInfo: json['warranty_info'] as String?,
      returnPolicySummary: json['return_policy_summary'] as String?,
      requiresSerialTracking: json['requires_serial_tracking'] as bool? ?? false,
      returnWindowHours: (json['return_window_hours'] as num?)?.toInt() ?? 24,
      inStock: json['in_stock'] as bool? ?? true,
      stockQuantity: (json['stock_quantity'] as num?)?.toInt() ?? 50,
      approvalStatus: (json['approval_status'] as String? ?? 'approved').toLowerCase() == 'pending_approval'
          ? 'pending_review'
          : (json['approval_status'] as String? ?? 'approved').toLowerCase(),
      rejectionReason: json['rejection_reason'] as String?,
      imageStatus: json['image_status'] as String? ?? ((json['image_url'] as String? ?? '').trim().isNotEmpty ? 'VERIFIED' : 'MISSING_IMAGE'),
      imageSource: json['image_source'] as String?,
      isMasterLinked: json['is_master_linked'] as bool? ?? (json['global_product_id'] != null),
      adminReviewNotes: json['admin_review_notes'] as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'store_id': storeId,
      'global_product_id': globalProductId,
      'name_en': nameEn,
      'name_hi': nameHi,
      'category': category,
      'subcategory': subcategory,
      'brand': brand,
      'variant': variant,
      'sku_barcode': skuBarcode,
      'unit': unit,
      'price': price,
      'mrp': mrp,
      if (vendorPrice != null) 'vendor_price': vendorPrice,
      if (displayPrice != null) 'display_price': displayPrice,
      if (platformMarkup != null) 'platform_markup': platformMarkup,
      if (customerPrice != null) 'customer_price': customerPrice,
      if (itemMargin != null) 'item_margin': itemMargin,
      'image_url': imageUrl,
      'thumbnail_url': thumbnailUrl,
      'gallery_urls': galleryUrls,
      'specifications': specifications,
      'variants': variants.map((v) => v.toJson()).toList(),
      if (warrantyInfo != null) 'warranty_info': warrantyInfo,
      if (returnPolicySummary != null) 'return_policy_summary': returnPolicySummary,
      'requires_serial_tracking': requiresSerialTracking,
      'return_window_hours': returnWindowHours,
      'in_stock': inStock,
      'stock_quantity': stockQuantity,
      'approval_status': approvalStatus,
      if (rejectionReason != null) 'rejection_reason': rejectionReason,
      'image_status': imageStatus,
      'image_source': imageSource,
      'is_master_linked': isMasterLinked,
      'admin_review_notes': adminReviewNotes,
    };
  }
  GBProduct copyWith({
    String? id,
    String? storeId,
    String? globalProductId,
    String? nameEn,
    String? nameHi,
    String? category,
    String? subcategory,
    String? brand,
    String? variant,
    String? skuBarcode,
    String? unit,
    double? price,
    double? mrp,
    double? vendorPrice,
    double? customerPrice,
    double? itemMargin,
    String? imageUrl,
    String? thumbnailUrl,
    List<String>? galleryUrls,
    Map<String, dynamic>? specifications,
    List<GBProductVariant>? variants,
    String? warrantyInfo,
    String? returnPolicySummary,
    bool? requiresSerialTracking,
    int? returnWindowHours,
    bool? inStock,
    int? stockQuantity,
    String? approvalStatus,
    String? rejectionReason,
    String? imageStatus,
    String? imageSource,
    bool? isMasterLinked,
    String? adminReviewNotes,
  }) {
    return GBProduct(
      id: id ?? this.id,
      storeId: storeId ?? this.storeId,
      globalProductId: globalProductId ?? this.globalProductId,
      nameEn: nameEn ?? this.nameEn,
      nameHi: nameHi ?? this.nameHi,
      category: category ?? this.category,
      subcategory: subcategory ?? this.subcategory,
      brand: brand ?? this.brand,
      variant: variant ?? this.variant,
      skuBarcode: skuBarcode ?? this.skuBarcode,
      unit: unit ?? this.unit,
      price: price ?? this.price,
      mrp: mrp ?? this.mrp,
      vendorPrice: vendorPrice ?? this.vendorPrice,
      customerPrice: customerPrice ?? this.customerPrice,
      itemMargin: itemMargin ?? this.itemMargin,
      imageUrl: imageUrl ?? this.imageUrl,
      thumbnailUrl: thumbnailUrl ?? this.thumbnailUrl,
      galleryUrls: galleryUrls ?? this.galleryUrls,
      specifications: specifications ?? this.specifications,
      variants: variants ?? this.variants,
      warrantyInfo: warrantyInfo ?? this.warrantyInfo,
      returnPolicySummary: returnPolicySummary ?? this.returnPolicySummary,
      requiresSerialTracking: requiresSerialTracking ?? this.requiresSerialTracking,
      returnWindowHours: returnWindowHours ?? this.returnWindowHours,
      inStock: inStock ?? this.inStock,
      stockQuantity: stockQuantity ?? this.stockQuantity,
      approvalStatus: approvalStatus ?? this.approvalStatus,
      rejectionReason: rejectionReason ?? this.rejectionReason,
      imageStatus: imageStatus ?? this.imageStatus,
      imageSource: imageSource ?? this.imageSource,
      isMasterLinked: isMasterLinked ?? this.isMasterLinked,
      adminReviewNotes: adminReviewNotes ?? this.adminReviewNotes,
    );
  }
}
