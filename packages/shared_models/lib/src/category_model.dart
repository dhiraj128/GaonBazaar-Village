class GBCategory {
  final String id;
  final String nameEn;
  final String nameHi;
  final String iconKey;
  final String? imageUrl;
  final List<String> subcategories;
  final int sortOrder;
  final bool isActive;

  const GBCategory({
    required this.id,
    required this.nameEn,
    required this.nameHi,
    this.iconKey = 'category',
    this.imageUrl,
    this.subcategories = const [],
    this.sortOrder = 100,
    this.isActive = true,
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
    };
  }
}
