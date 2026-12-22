String formatCategoryLabel(String raw) {
  final clean = raw.trim();
  if (clean.isEmpty) return '';
  const exact = <String, String>{
    'mobileaccessories': 'Mobile Accessories',
    'personalcare': 'Personal Care',
    'homeappliances': 'Home Appliances',
    'beauty': 'Beauty & Personal Care',
    'grocery': 'Grocery & Essentials',
    'vegetables': 'Fresh Vegetables',
    'fruits': 'Fresh Fruits',
    'dairy': 'Dairy & Milk',
    'food': 'Food & Restaurants',
    'snacks': 'Food & Snacks',
    'fashion': 'Fashion & Clothing',
    'footwear': 'Footwear',
    'mobiles': 'Mobiles',
    'laptops': 'Laptops & Computers',
    'electronics': 'Electronics & TVs',
    'electrical': 'Electricals',
    'cleaning': 'Cleaning',
    'household': 'Household Essentials',
    'kitchen': 'Home & Kitchen',
    'stationery': 'Stationery',
    'pooja': 'Puja & Religious Items',
  };
  final compact = clean.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
  if (exact.containsKey(compact)) return exact[compact]!;
  return clean
      .replaceAllMapped(RegExp(r'([a-z])([A-Z])'), (m) => '${m[1]} ${m[2]}')
      .replaceAll('_', ' ')
      .trim();
}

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
  final String mrpMode;
  final int returnWindowHours;
  final String returnResolution;
  final String? mainCategoryId;
  final String? mainCategoryEn;
  final String? mainCategoryHi;
  final int? mainCategorySortOrder;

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
    this.mrpMode = 'optional',
    this.returnWindowHours = 24,
    this.returnResolution = 'REFUND_OR_REPLACEMENT',
    this.mainCategoryId,
    this.mainCategoryEn,
    this.mainCategoryHi,
    this.mainCategorySortOrder,
  });

  String getLocalizedName(bool isHindi) => isHindi ? nameHi : nameEn;

  static String _parseMrpMode(dynamic raw) {
    final s = (raw ?? 'optional').toString().trim().toLowerCase();
    if (s == 'required' || s == 'optional' || s == 'hidden') return s;
    return 'optional';
  }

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
      mrpMode: _parseMrpMode(json['mrp_mode']),
      returnWindowHours: (json['return_window_hours'] as num?)?.toInt() ?? 24,
      returnResolution: (json['return_resolution'] ?? 'REFUND_OR_REPLACEMENT').toString(),
      mainCategoryId: json['main_category_id'] as String?,
      mainCategoryEn: json['main_category_en'] as String?,
      mainCategoryHi: json['main_category_hi'] as String?,
      mainCategorySortOrder: (json['main_category_sort_order'] as num?)?.toInt(),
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
      'mrp_mode': mrpMode,
      'return_window_hours': returnWindowHours,
      'return_resolution': returnResolution,
      'main_category_id': mainCategoryId,
      'main_category_en': mainCategoryEn,
      'main_category_hi': mainCategoryHi,
      'main_category_sort_order': mainCategorySortOrder,
    };
  }
}

class GBCustomerCategoryGroup {
  final String id;
  final String nameEn;
  final String nameHi;
  final String iconKey;
  final int sortOrder;
  final List<String> memberCategoryIds;

  const GBCustomerCategoryGroup({
    required this.id,
    required this.nameEn,
    required this.nameHi,
    required this.iconKey,
    required this.sortOrder,
    required this.memberCategoryIds,
  });

  static const List<GBCustomerCategoryGroup> mainGroups = [
    GBCustomerCategoryGroup(
      id: 'grocery_essentials',
      nameEn: 'Grocery & Essentials',
      nameHi: 'किराना व दैनिक सामान',
      iconKey: 'shopping_basket',
      sortOrder: 10,
      memberCategoryIds: ['Grocery', 'Snacks'],
    ),
    GBCustomerCategoryGroup(
      id: 'fruits_vegetables',
      nameEn: 'Fruits & Vegetables',
      nameHi: 'फल व सब्ज़ियाँ',
      iconKey: 'eco',
      sortOrder: 20,
      memberCategoryIds: ['Vegetables', 'Fruits'],
    ),
    GBCustomerCategoryGroup(
      id: 'dairy_milk',
      nameEn: 'Dairy & Milk',
      nameHi: 'दूध व डेयरी',
      iconKey: 'water_drop',
      sortOrder: 30,
      memberCategoryIds: ['Dairy'],
    ),
    GBCustomerCategoryGroup(
      id: 'food_restaurants',
      nameEn: 'Food & Restaurants',
      nameHi: 'खाना व रेस्टोरेंट',
      iconKey: 'restaurant',
      sortOrder: 40,
      memberCategoryIds: ['Food'],
    ),
    GBCustomerCategoryGroup(
      id: 'fashion_footwear',
      nameEn: 'Fashion & Footwear',
      nameHi: 'कपड़े व फ़ुटवेयर',
      iconKey: 'checkroom',
      sortOrder: 50,
      memberCategoryIds: ['Fashion', 'Footwear'],
    ),
    GBCustomerCategoryGroup(
      id: 'electronics_electricals',
      nameEn: 'Electronics & Electricals',
      nameHi: 'इलेक्ट्रॉनिक्स व बिजली',
      iconKey: 'devices',
      sortOrder: 60,
      memberCategoryIds: ['Mobiles', 'Laptops', 'Electronics', 'MobileAccessories', 'Electrical'],
    ),
    GBCustomerCategoryGroup(
      id: 'home_appliances',
      nameEn: 'Home Appliances',
      nameHi: 'घरेलू उपकरण',
      iconKey: 'blender',
      sortOrder: 70,
      memberCategoryIds: ['HomeAppliances'],
    ),
    GBCustomerCategoryGroup(
      id: 'beauty_personal_care',
      nameEn: 'Beauty & Personal Care',
      nameHi: 'सौंदर्य व पर्सनल केयर',
      iconKey: 'spa',
      sortOrder: 80,
      memberCategoryIds: ['Beauty', 'PersonalCare'],
    ),
    GBCustomerCategoryGroup(
      id: 'home_kitchen',
      nameEn: 'Home & Kitchen',
      nameHi: 'घर व रसोई',
      iconKey: 'kitchen',
      sortOrder: 90,
      memberCategoryIds: ['Kitchen', 'Household'],
    ),
    GBCustomerCategoryGroup(
      id: 'cleaning_laundry',
      nameEn: 'Cleaning & Laundry',
      nameHi: 'सफ़ाई व लॉन्ड्री',
      iconKey: 'cleaning_services',
      sortOrder: 100,
      memberCategoryIds: ['Cleaning'],
    ),
    GBCustomerCategoryGroup(
      id: 'stationery_school',
      nameEn: 'Stationery & School Supplies',
      nameHi: 'स्टेशनरी व पढ़ाई',
      iconKey: 'menu_book',
      sortOrder: 110,
      memberCategoryIds: ['Stationery'],
    ),
    GBCustomerCategoryGroup(
      id: 'puja_religious',
      nameEn: 'Puja & Religious Items',
      nameHi: 'पूजा व धार्मिक सामग्री',
      iconKey: 'wb_sunny',
      sortOrder: 120,
      memberCategoryIds: ['Pooja'],
    ),
  ];

  static String mainGroupIdForRaw(String rawCategory) {
    final clean = rawCategory.trim().toLowerCase();
    for (final grp in mainGroups) {
      if (grp.id == clean ||
          grp.nameEn.toLowerCase() == clean ||
          grp.nameHi.toLowerCase() == clean ||
          grp.memberCategoryIds.any((m) => m.toLowerCase() == clean)) {
        return grp.id;
      }
    }
    return 'grocery_essentials';
  }

  static GBCustomerCategoryGroup? findById(String groupId) {
    final clean = groupId.trim().toLowerCase();
    for (final grp in mainGroups) {
      if (grp.id == clean) return grp;
    }
    return null;
  }
}
