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
  final String imageUrl;
  final bool inStock;
  final int stockQuantity;
  final String approvalStatus;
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
    required this.imageUrl,
    this.inStock = true,
    this.stockQuantity = 50,
    this.approvalStatus = 'APPROVED',
    this.imageStatus = 'VERIFIED',
    this.imageSource,
    this.isMasterLinked = false,
    this.adminReviewNotes,
  });

  String getLocalizedName(bool isHindi) => isHindi ? nameHi : nameEn;

  bool get isPendingApproval => approvalStatus == 'PENDING_APPROVAL';
  bool get isRejected => approvalStatus == 'REJECTED';
  bool get hasVerifiedImage =>
      imageUrl.trim().isNotEmpty && imageStatus != 'MISSING_IMAGE' && imageStatus != 'BROKEN_IMAGE';

  factory GBProduct.fromJson(Map<String, dynamic> json) {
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
      price: (json['price'] as num).toDouble(),
      mrp: (json['mrp'] as num?)?.toDouble(),
      imageUrl: json['image_url'] as String? ?? '',
      inStock: json['in_stock'] as bool? ?? true,
      stockQuantity: (json['stock_quantity'] as num?)?.toInt() ?? 50,
      approvalStatus: json['approval_status'] as String? ?? 'APPROVED',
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
      'image_url': imageUrl,
      'in_stock': inStock,
      'stock_quantity': stockQuantity,
      'approval_status': approvalStatus,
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
    String? imageUrl,
    bool? inStock,
    int? stockQuantity,
    String? approvalStatus,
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
      imageUrl: imageUrl ?? this.imageUrl,
      inStock: inStock ?? this.inStock,
      stockQuantity: stockQuantity ?? this.stockQuantity,
      approvalStatus: approvalStatus ?? this.approvalStatus,
      imageStatus: imageStatus ?? this.imageStatus,
      imageSource: imageSource ?? this.imageSource,
      isMasterLinked: isMasterLinked ?? this.isMasterLinked,
      adminReviewNotes: adminReviewNotes ?? this.adminReviewNotes,
    );
  }
}
