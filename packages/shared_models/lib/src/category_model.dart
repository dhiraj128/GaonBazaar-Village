class GBCategory {
  final String id;
  final String nameEn;
  final String nameHi;
  final String iconKey;
  final String? imageUrl;
  final List<String> subcategories;
  final int sortOrder;
  final bool isActive;
  final double markupPct;
  final double? maxMarkupAmount;
  final int returnWindowHours;
  final String returnResolution;

  const GBCategory({
    required this.id,
    required this.nameEn,
    required this.nameHi,
    this.iconKey = 'category',
    this.imageUrl,
    this.subcategories = const [],
    this.sortOrder = 100,
    this.isActive = true,
    this.markupPct = 0.0,
    this.maxMarkupAmount,
    this.returnWindowHours = 24,
    this.returnResolution = 'REFUND_OR_REPLACEMENT',
  });

  String getLocalizedName(bool isHindi) => isHindi ? nameHi : nameEn;

  factory GBCategory.fromJson(Map<String, dynamic> json) {
    final rawSubs = json['subcategories'];
    final List<String> parsedSubs;
    if (rawSubs is List) {
      parsedSubs = rawSubs.map((e) => e.toString()).where((s) => s.isNotEmpty).toList();
    } else {
      parsedSubs = const [];
    }
    return GBCategory(
      id: (json['id'] ?? '').toString(),
      nameEn: (json['name_en'] ?? json['id'] ?? 'Category').toString(),
      nameHi: (json['name_hi'] ?? json['name_en'] ?? 'श्रेणी').toString(),
      iconKey: (json['icon_key'] ?? 'category').toString(),
      imageUrl: json['image_url']?.toString(),
      subcategories: parsedSubs,
      sortOrder: (json['sort_order'] as num?)?.toInt() ?? 100,
      isActive: json['is_active'] != false,
      markupPct: (json['markup_pct'] as num?)?.toDouble() ?? 0.0,
      maxMarkupAmount: (json['max_markup_amount'] as num?)?.toDouble(),
      returnWindowHours: (json['return_window_hours'] as num?)?.toInt() ?? 24,
      returnResolution: (json['return_resolution'] ?? 'REFUND_OR_REPLACEMENT').toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name_en': nameEn,
      'name_hi': nameHi,
      'icon_key': iconKey,
      'image_url': imageUrl,
      'subcategories': subcategories,
      'sort_order': sortOrder,
      'is_active': isActive,
      'markup_pct': markupPct,
      if (maxMarkupAmount != null) 'max_markup_amount': maxMarkupAmount,
      'return_window_hours': returnWindowHours,
      'return_resolution': returnResolution,
    };
  }
}
