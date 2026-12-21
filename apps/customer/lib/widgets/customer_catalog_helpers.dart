import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:shared_models/shared_models.dart';
import '../screens/product_details_screen.dart';
import '../services/verified_product_images.dart';
import '../state/app_state.dart';

class CustomerPalette {
  CustomerPalette._();

  static const Color warmPageBg = Color(0xFFF7F5EF);
  static const Color homePageBg = Color(0xFFF4EFE4);
  static const Color homeHeaderTop = Color(0xFF085B2E);
  static const Color homeHeaderBottom = Color(0xFF045329);
  static const Color homeChipSurface = Color(0xFFE8F4EA);
  static const Color homeChipBorder = Color(0xFFCDE3D0);
  static const Color dailyEssentialsTint = Color(0xFFDEF0E1);
  static const Color nearbyStoresTint = Color(0xFFDBF0DF);
  static const Color cardWhite = Colors.white;
  static const Color productCardMintBg = Color(0xFFE6F2E8);
  static const Color productCardMintBorder = Color(0xFFB8D8BD);
  static const Color primaryGreen = Color(0xFF126B40);
  static const Color primaryGreenDeep = Color(0xFF0C5130);
  static const Color softGreenSurface = Color(0xFFE8F3EC);
  static const Color warmSubtleSurface = Color(0xFFEEEAE0);
  static const Color warmBorder = Color(0xFFE5E0D5);
  static const Color darkText = Color(0xFF111827);
  static const Color sectionHeadingText = Color(0xFF0E291A);
  static const Color mutedText = Color(0xFF6B7280);
}

class CustomerSeasonalCollectionSpec {
  final String id;
  final String groupId;
  final String? subcategoryRawId;
  final String bannerAssetPath;
  final String tagEn;
  final String tagHi;
  final String titleEn;
  final String titleHi;
  final String subtitleEn;
  final String subtitleHi;

  const CustomerSeasonalCollectionSpec({
    required this.id,
    required this.groupId,
    this.subcategoryRawId,
    required this.bannerAssetPath,
    required this.tagEn,
    required this.tagHi,
    required this.titleEn,
    required this.titleHi,
    required this.subtitleEn,
    required this.subtitleHi,
  });
}

class HomeCategorySectionSpec {
  final String key;
  final String titleEn;
  final String titleHi;
  final String groupId;
  final String? subcategoryRawId;
  final IconData icon;
  final Color tintLight;
  final Color tintDark;

  const HomeCategorySectionSpec({
    required this.key,
    required this.titleEn,
    required this.titleHi,
    required this.groupId,
    this.subcategoryRawId,
    required this.icon,
    required this.tintLight,
    required this.tintDark,
  });
}

class CustomerCatalogHelpers {
  CustomerCatalogHelpers._();

  static const List<CustomerSeasonalCollectionSpec> seasonalCollections = [
    CustomerSeasonalCollectionSpec(
      id: 'seasonal_harvest',
      groupId: 'fruits_vegetables',
      bannerAssetPath: 'assets/images/banners/seasonal_harvest.jpg',
      tagEn: 'WINTER HARVEST',
      tagHi: 'ताज़ा फ़सल',
      titleEn: 'Farm-Fresh Seasonal Harvest',
      titleHi: 'खेत से ताज़ी मौसमी सब्ज़ी व फल',
      subtitleEn: 'Handpicked tomatoes, greens & orchard fruit',
      subtitleHi: 'ताज़ा टमाटर, साग, आलू व मौसमी फल',
    ),
    CustomerSeasonalCollectionSpec(
      id: 'seasonal_pantry',
      groupId: 'grocery_essentials',
      bannerAssetPath: 'assets/images/banners/seasonal_pantry.jpg',
      tagEn: 'DAILY STAPLES',
      tagHi: 'दैनिक राशन',
      titleEn: 'Village Pantry & Whole Staples',
      titleHi: 'किराना, दालें, आटा व मसाले',
      subtitleEn: 'Unpolished dals, basmati rice, atta & spices',
      subtitleHi: 'शुद्ध दालें, चावल, आटा व रोज़मर्रा का सामान',
    ),
    CustomerSeasonalCollectionSpec(
      id: 'seasonal_dairy',
      groupId: 'dairy_milk',
      bannerAssetPath: 'assets/images/banners/seasonal_dairy.jpg',
      tagEn: 'MORNING FRESH',
      tagHi: 'ताज़ा डेयरी',
      titleEn: 'Fresh Milk, Paneer & Curd',
      titleHi: 'ताज़ा दूध, मलाई पनीर व दही',
      subtitleEn: 'Morning co-op milk & dairy essentials chilled',
      subtitleHi: 'सुबह का ताज़ा दूध, दही, घी व पनीर',
    ),
    CustomerSeasonalCollectionSpec(
      id: 'seasonal_festive',
      groupId: 'puja_religious',
      bannerAssetPath: 'assets/images/banners/seasonal_festive.jpg',
      tagEn: 'FESTIVE SPECIAL',
      tagHi: 'त्योहार विशेष',
      titleEn: 'Festive Puja & Home Essentials',
      titleHi: 'पूजा थाली, मिट्टी के दीये व धूप',
      subtitleEn: 'Clay diyas, camphor, incense & daily rituals',
      subtitleHi: 'दीये, कपूर, अगरबत्ती व पूजा सामग्री',
    ),
  ];

  static String categoryAssetPathForGroup(String groupId) {
    switch (groupId.trim().toLowerCase()) {
      case 'grocery_essentials':
        return 'assets/images/categories/grocery_essentials.jpg';
      case 'fruits_vegetables':
        return 'assets/images/categories/fruits_vegetables.jpg';
      case 'dairy_milk':
        return 'assets/images/categories/dairy_milk.jpg';
      case 'food_restaurants':
        return 'assets/images/categories/food_restaurants.jpg';
      case 'fashion_footwear':
        return 'assets/images/categories/fashion_footwear.jpg';
      case 'electronics_electricals':
        return 'assets/images/categories/electronics_electricals.jpg';
      case 'home_appliances':
        return 'assets/images/categories/home_appliances.jpg';
      case 'beauty_personal_care':
        return 'assets/images/categories/beauty_personal_care.jpg';
      case 'home_kitchen':
        return 'assets/images/categories/home_kitchen.jpg';
      case 'cleaning_laundry':
        return 'assets/images/categories/cleaning_laundry.jpg';
      case 'stationery_school':
        return 'assets/images/categories/stationery_school.jpg';
      case 'puja_religious':
        return 'assets/images/categories/puja_religious.jpg';
      default:
        return 'assets/images/categories/grocery_essentials.jpg';
    }
  }

  static const List<HomeCategorySectionSpec> homeCategorySections = [
    HomeCategorySectionSpec(
      key: 'grocery',
      titleEn: 'Grocery & Essentials',
      titleHi: 'किराना व राशन',
      groupId: 'grocery_essentials',
      subcategoryRawId: 'Grocery',
      icon: Icons.shopping_basket_rounded,
      tintLight: Color(0xFFF3EAD8),
      tintDark: Color(0xFF15291E),
    ),
    HomeCategorySectionSpec(
      key: 'fruits_veg',
      titleEn: 'Fruits & Vegetables',
      titleHi: 'फल व सब्ज़ियाँ',
      groupId: 'fruits_vegetables',
      icon: Icons.eco_rounded,
      tintLight: Color(0xFFDFEFE0),
      tintDark: Color(0xFF172B1A),
    ),
    HomeCategorySectionSpec(
      key: 'dairy',
      titleEn: 'Dairy & Milk',
      titleHi: 'दूध व डेयरी',
      groupId: 'dairy_milk',
      icon: Icons.water_drop_rounded,
      tintLight: Color(0xFFDCEEF9),
      tintDark: Color(0xFF172633),
    ),
    HomeCategorySectionSpec(
      key: 'snacks',
      titleEn: 'Snacks & Drinks',
      titleHi: 'स्नैक्स व पेय',
      groupId: 'grocery_essentials',
      subcategoryRawId: 'Snacks',
      icon: Icons.cookie_rounded,
      tintLight: Color(0xFFFDE9D8),
      tintDark: Color(0xFF2B2214),
    ),
    HomeCategorySectionSpec(
      key: 'food',
      titleEn: 'Food & Restaurants',
      titleHi: 'ताज़ा भोजन व नाश्ता',
      groupId: 'food_restaurants',
      icon: Icons.restaurant_rounded,
      tintLight: Color(0xFFFCE3D6),
      tintDark: Color(0xFF2D1E16),
    ),
    HomeCategorySectionSpec(
      key: 'personal_care',
      titleEn: 'Personal Care & Beauty',
      titleHi: 'पर्सनल केयर व सौंदर्य',
      groupId: 'beauty_personal_care',
      icon: Icons.spa_rounded,
      tintLight: Color(0xFFF0E6F8),
      tintDark: Color(0xFF231C2B),
    ),
    HomeCategorySectionSpec(
      key: 'kitchen_home',
      titleEn: 'Kitchen & Home',
      titleHi: 'घर व रसोई',
      groupId: 'home_kitchen',
      icon: Icons.kitchen_rounded,
      tintLight: Color(0xFFFCF2CD),
      tintDark: Color(0xFF1B232B),
    ),
    HomeCategorySectionSpec(
      key: 'cleaning',
      titleEn: 'Cleaning & Laundry',
      titleHi: 'सफ़ाई व लॉन्ड्री',
      groupId: 'cleaning_laundry',
      icon: Icons.cleaning_services_rounded,
      tintLight: Color(0xFFDBEFDF),
      tintDark: Color(0xFF152929),
    ),
    HomeCategorySectionSpec(
      key: 'fashion_footwear',
      titleEn: 'Fashion & Footwear',
      titleHi: 'कपड़े व फ़ुटवेयर',
      groupId: 'fashion_footwear',
      icon: Icons.checkroom_rounded,
      tintLight: Color(0xFFF9E4EB),
      tintDark: Color(0xFF2B1C20),
    ),
    HomeCategorySectionSpec(
      key: 'electronics',
      titleEn: 'Electronics & Electricals',
      titleHi: 'इलेक्ट्रॉनिक्स व बिजली',
      groupId: 'electronics_electricals',
      icon: Icons.devices_rounded,
      tintLight: Color(0xFFE1ECF9),
      tintDark: Color(0xFF182230),
    ),
    HomeCategorySectionSpec(
      key: 'appliances',
      titleEn: 'Home Appliances',
      titleHi: 'घरेलू उपकरण',
      groupId: 'home_appliances',
      icon: Icons.blender_rounded,
      tintLight: Color(0xFFE8ECEF),
      tintDark: Color(0xFF212228),
    ),
    HomeCategorySectionSpec(
      key: 'stationery',
      titleEn: 'Stationery & School Supplies',
      titleHi: 'स्टेशनरी व पढ़ाई',
      groupId: 'stationery_school',
      icon: Icons.menu_book_rounded,
      tintLight: Color(0xFFF9EDD2),
      tintDark: Color(0xFF2A2416),
    ),
    HomeCategorySectionSpec(
      key: 'pooja',
      titleEn: 'Puja & Religious Items',
      titleHi: 'पूजा सामग्री',
      groupId: 'puja_religious',
      icon: Icons.wb_sunny_rounded,
      tintLight: Color(0xFFFCE8CD),
      tintDark: Color(0xFF2B2114),
    ),
  ];

  static IconData iconForKey(String? iconKey) {
    switch ((iconKey ?? '').trim().toLowerCase()) {
      case 'apps':
        return Icons.grid_view_rounded;
      case 'shopping_basket':
        return Icons.shopping_basket_rounded;
      case 'eco':
        return Icons.eco_rounded;
      case 'apple':
        return Icons.apple_rounded;
      case 'water_drop':
      case 'local_drink':
        return Icons.water_drop_rounded;
      case 'restaurant':
        return Icons.restaurant_rounded;
      case 'cookie':
        return Icons.cookie_rounded;
      case 'checkroom':
        return Icons.checkroom_rounded;
      case 'hiking':
        return Icons.hiking_rounded;
      case 'devices':
        return Icons.devices_rounded;
      case 'smartphone':
        return Icons.smartphone_rounded;
      case 'laptop':
        return Icons.laptop_mac_rounded;
      case 'cable':
        return Icons.cable_rounded;
      case 'lightbulb':
        return Icons.lightbulb_outline_rounded;
      case 'blender':
      case 'kitchen':
        return Icons.kitchen_rounded;
      case 'spa':
        return Icons.spa_rounded;
      case 'cleaning_services':
        return Icons.cleaning_services_rounded;
      case 'home_repair_service':
        return Icons.home_repair_service_rounded;
      case 'menu_book':
        return Icons.menu_book_rounded;
      case 'wb_sunny':
        return Icons.wb_sunny_rounded;
      default:
        return Icons.category_rounded;
    }
  }

  static String canonicalGroupIdForProduct(GBProduct product) {
    return GBCustomerCategoryGroup.mainGroupIdForRaw(product.category);
  }

  static String homeSectionKeyForProduct(GBProduct product) {
    final rawLower = product.category.trim().toLowerCase();
    if (rawLower == 'snacks' || rawLower.contains('snack')) {
      return 'snacks';
    }
    final groupId = canonicalGroupIdForProduct(product);
    switch (groupId) {
      case 'grocery_essentials':
        return 'grocery';
      case 'fruits_vegetables':
        return 'fruits_veg';
      case 'dairy_milk':
        return 'dairy';
      case 'food_restaurants':
        return 'food';
      case 'beauty_personal_care':
        return 'personal_care';
      case 'home_kitchen':
        return 'kitchen_home';
      case 'cleaning_laundry':
        return 'cleaning';
      case 'fashion_footwear':
        return 'fashion_footwear';
      case 'electronics_electricals':
        return 'electronics';
      case 'home_appliances':
        return 'appliances';
      case 'stationery_school':
        return 'stationery';
      case 'puja_religious':
        return 'pooja';
      default:
        return 'grocery';
    }
  }

  static bool productMatchesFilter(
    GBProduct product, {
    required String groupOrRawId,
    String? subcategoryFilter,
  }) {
    final cleanGroup = groupOrRawId.trim().toLowerCase();
    if (cleanGroup != 'all' && cleanGroup.isNotEmpty) {
      final grp = GBCustomerCategoryGroup.findById(cleanGroup);
      final rawCat = product.category.trim().toLowerCase();
      if (grp != null) {
        final memberSet = grp.memberCategoryIds.map((m) => m.toLowerCase()).toSet();
        if (!memberSet.contains(rawCat) &&
            GBCustomerCategoryGroup.mainGroupIdForRaw(product.category) != grp.id) {
          return false;
        }
      } else if (rawCat != cleanGroup) {
        return false;
      }
    }

    if (subcategoryFilter != null &&
        subcategoryFilter.trim().isNotEmpty &&
        subcategoryFilter.trim().toLowerCase() != 'all') {
      final sub = subcategoryFilter.trim().toLowerCase();
      final pRaw = product.category.trim().toLowerCase();
      final pSub = (product.subcategory ?? '').trim().toLowerCase();
      if (pRaw != sub && pSub != sub) {
        return false;
      }
    }
    return true;
  }

  static List<GBProduct> pickDailyEssentials(List<GBProduct> allProducts, {int maxCount = 4}) {
    if (allProducts.isEmpty) return const [];
    final available = allProducts.where((p) => p.inStock && p.stockQuantity > 0).toList();
    final pool = available.isNotEmpty ? available : allProducts;

    const preferredTokens = [
      'milk',
      'doodh',
      'atta',
      'potato',
      'aloo',
      'tomato',
      'tamatar',
      'onion',
      'pyaaz',
      'salt',
      'namak',
      'dhania',
      'dhaniya',
      'haldi',
      'jeera',
      'toor dal',
      'moong dal',
      'rice',
      'chawal',
      'dahi',
      'oil',
      'sarson',
      'cheeni',
    ];

    int scoreFor(GBProduct p) {
      final lower = '${p.nameEn} ${p.category}'.toLowerCase();
      var score = 0;
      if (VerifiedProductImages.resolveImageUrl(p).isNotEmpty) score += 20;
      final groupId = canonicalGroupIdForProduct(p);
      if (groupId == 'dairy_milk' ||
          groupId == 'fruits_vegetables' ||
          groupId == 'grocery_essentials') {
        score += 10;
      }
      for (var i = 0; i < preferredTokens.length; i++) {
        if (lower.contains(preferredTokens[i])) {
          score += (preferredTokens.length - i) + 5;
          break;
        }
      }
      return score;
    }

    final sorted = List<GBProduct>.from(pool)
      ..sort((a, b) => scoreFor(b).compareTo(scoreFor(a)));
    final out = <GBProduct>[];
    final seenNames = <String>{};
    for (final item in sorted) {
      final key = item.nameEn.trim().toLowerCase();
      if (seenNames.add(key)) {
        out.add(item);
        if (out.length >= maxCount) break;
      }
    }
    return out;
  }

  static const List<List<String>> hinglishSynonymGroups = [
    ['salt', 'namak', 'tata salt', 'नमक', 'टाटा नमक'],
    ['potato', 'potatoes', 'aloo', 'alu', 'aalu', 'आलू'],
    ['onion', 'onions', 'pyaz', 'pyaaz', 'kanda', 'प्याज', 'प्याज़'],
    ['tomato', 'tomatoes', 'tamatar', 'टमाटर'],
    ['chili', 'chilli', 'hari mirch', 'lal mirch', 'mirch', 'mirchi', 'हरी मिर्च', 'मिर्च'],
    ['coriander', 'dhania', 'dhaniya', 'hara dhania', 'hara dhaniya', 'धनिया', 'हरा धनिया'],
    ['cauliflower', 'phool gobhi', 'gobhi', 'gobi', 'phoolgobi', 'फूल गोभी', 'गोभी'],
    ['cabbage', 'patta gobhi', 'pattagobhi', 'पत्ता गोभी'],
    ['okra', 'lady finger', 'ladyfinger', 'bhindi', 'भिंडी'],
    ['brinjal', 'baingan', 'eggplant', 'बैंगन'],
    ['pomegranate', 'anaar', 'anar', 'अनार'],
    ['carrot', 'gajar', 'गाजर'],
    ['garlic', 'lahsun', 'lasun', 'लहसुन'],
    ['mint', 'pudina', 'पुदीना'],
    ['papaya', 'papita', 'पपीता'],
    ['orange', 'santra', 'संतरा'],
    ['guava', 'amrood', 'amrud', 'अमरूद'],
    ['grapes', 'angoor', 'angur', 'अंगूर'],
    ['coconut', 'nariyal', 'नारियल'],
    ['ginger', 'adrak', 'अदरक'],
    ['banana', 'kela', 'keela', 'केला'],
    ['apple', 'apples', 'seb', 'sev', 'सेब'],
    ['milk', 'doodh', 'dudh', 'amul', 'sudha', 'दूध'],
    ['butter', 'makkhan', 'मक्खन'],
    ['paneer', 'panir', 'पनीर'],
    ['curd', 'dahi', 'yogurt', 'दही'],
    ['ghee', 'desi ghee', 'घी'],
    ['atta', 'aata', 'chakki atta', 'whole wheat flour', 'wheat', 'flour', 'gehu', 'aashirvaad', 'आटा', 'गेहूं'],
    ['besan', 'gram flour', 'बेसन'],
    ['poha', 'chura', 'choora', 'पोहा'],
    ['rice', 'chawal', 'sonam', 'basmati', 'चावल', 'सोनम'],
    ['sugar', 'cheeni', 'chini', 'shakkar', 'चीनी', 'शक्कर'],
    ['jaggery', 'gud', 'गुड़'],
    ['mustard', 'oil', 'tel', 'sarson', 'सरसों', 'तेल'],
    ['dal', 'arhar', 'toor', 'masoor', 'moong', 'दाल', 'अरहर'],
    ['tea', 'chai', 'chaipatti', 'चाय', 'चायपत्ती'],
    ['turmeric', 'haldi', 'हल्दी'],
    ['cumin', 'jeera', 'jira', 'zeera', 'cumin seeds', 'जीरा'],
    ['masala', 'garam masala', 'spices', 'मसाला'],
    ['soap', 'sabun', 'dettol', 'साबुन'],
    ['detergent', 'surf', 'surf excel', 'ghadi', 'सर्फ', 'डिटर्जेंट'],
    ['dishwash', 'vim', 'bartan', 'बर्तन'],
    ['broom', 'jhadu', 'jhaadu', 'gala', 'झाड़ू'],
    ['biscuit', 'biscuits', 'parle', 'बिस्कुट'],
    ['noodles', 'maggi', 'maggie', 'मैगी'],
    ['namkeen', 'bhujia', 'haldiram', 'नमकीन'],
    ['colgate', 'toothpaste', 'paste', 'brush', 'manjan', 'कोलगेट', 'टूथपेस्ट'],
    ['bulb', 'led', 'philips', '9w', '12w', 'tubelight', 'बल्ब', 'ट्यूबलाइट'],
    ['extension', 'board', 'plug', 'socket', 'एक्सटेंशन बोर्ड'],
    ['cable', 'charger', 'usb', 'type-c', 'adapter', 'earphone', 'earphones', 'earbuds', 'wireless earbuds', 'wireless audio', 'audio peripheral', 'headphone', 'neckband', 'powerbank', 'चार्जर', 'केबल', 'ईयरफोन'],
    ['agarbatti', 'dhoop', 'diya', 'deepak', 'kapur', 'camphor', 'pooja', 'puja', 'अगरबत्ती', 'दीपक', 'पूजा'],
    ['notebook', 'copy', 'kopi', 'register', 'hisab', 'classmate', 'कॉपी'],
    ['shirt', 'tshirt', 't-shirt', 'upperwear', 'casual shirt', 'kurta', 'kurti', 'saree', 'sari', 'jeans', 'dress', 'kapda', 'kapde', 'fashion', 'कपड़े', 'शर्ट', 'साड़ी', 'कुर्ता', 'जींस'],
    ['shoe', 'shoes', 'sandal', 'slipper', 'chappal', 'joota', 'jooti', 'footwear', 'sneaker', 'जूता', 'चप्पल', 'सैंडल'],
    ['mobile', 'smartphone', 'phone', 'tablet', 'tab', '5g', 'मोबाइल', 'फ़ोन', 'टैबलेट'],
    ['laptop', 'computer', 'notebook', 'ssd', 'ram', 'keyboard', 'mouse', 'लैपटॉप', 'कंप्यूटर'],
    ['tv', 'television', 'smart tv', 'speaker', 'electronics', 'mixer', 'mixi', 'grinder', 'juicer', 'fan', 'pankha', 'cooler', 'iron', 'istree', 'press', 'kettle', 'मिक्सर', 'टीवी', 'पंखा', 'कूलर'],
    ['thali', 'biryani', 'samosa', 'kachori', 'momos', 'roti', 'paratha', 'food', 'khana', 'nashta', 'थाली', 'बिरयानी', 'समोसा', 'खाना'],
    ['cream', 'lotion', 'lipstick', 'facewash', 'serum', 'kajal', 'shampoo', 'beauty', 'क्रीम', 'लोशन', 'सौंदर्य'],
  ];

  static bool matchesSearchQuery(GBProduct p, String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    final varParts = p.variants
        .map((v) => '${v.label} ${v.size ?? ''} ${v.colour ?? ''} ${v.ram ?? ''} ${v.storage ?? ''}')
        .join(' ');
    final haystack = [
      p.nameEn,
      p.nameHi,
      p.category,
      p.subcategory ?? '',
      p.brand ?? '',
      p.variant ?? '',
      p.unit,
      varParts,
    ].join(' ').toLowerCase();
    if (haystack.contains(q)) return true;

    const noise = {
      'add', 'search', 'buy', 'show', 'kg', 'kilo', 'g', 'gm', 'gram',
      'l', 'litre', 'liter', 'pack', 'packet', 'pcs', 'piece', 'karo',
      'chahiye', 'do', 'ek', '1', '2', '3', '4', '5',
    };
    final tokens = q.split(RegExp(r'\s+')).where((t) => t.isNotEmpty && !noise.contains(t)).toList();
    if (tokens.isEmpty) return haystack.contains(q);

    for (final tok in tokens) {
      if (haystack.contains(tok)) return true;
      for (final group in hinglishSynonymGroups) {
        final inGroup = group.any((alias) => alias == tok || tok.contains(alias) || alias.contains(tok));
        if (inGroup && group.any((alias) => haystack.contains(alias))) {
          return true;
        }
      }
    }
    return false;
  }

  static Widget buildProductCard(
    BuildContext context, {
    required GBProduct rawProduct,
    required GBStore? store,
    required CustomerAppState state,
    required bool isHindi,
  }) {
    final product = VerifiedProductImages.sanitizeProduct(rawProduct);
    final qty = state.getItemQuantity(product.id);
    final storeName = store?.shopName ?? (isHindi ? 'गाँव बाज़ार दुकान' : 'Local Store');
    final displayUnit = product.hasSelectableVariants && qty == 0
        ? '${product.unit} • ${product.variants.length} ${isHindi ? 'विकल्प' : 'options'}'
        : product.unit;
    final thumb = (product.thumbnailUrl ?? '').trim();
    final displayImageUrl = thumb.isNotEmpty ? thumb : product.imageUrl;

    return CustomerProductCard(
      name: product.getLocalizedName(isHindi),
      unit: displayUnit,
      price: product.price,
      mrp: product.mrp,
      imageUrl: displayImageUrl,
      quantityInCart: qty,
      inStock: product.inStock,
      stockQuantity: product.stockQuantity,
      isHindi: isHindi,
      onTap: () {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => ProductDetailsScreen(
              product: product,
              storeName: storeName,
              storeLatitude: store?.latitude,
              storeLongitude: store?.longitude,
            ),
          ),
        );
      },
      onAdd: () {
        if (product.hasSelectableVariants) {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => ProductDetailsScreen(
                product: product,
                storeName: storeName,
                storeLatitude: store?.latitude,
                storeLongitude: store?.longitude,
              ),
            ),
          );
          return;
        }
        state.addToCartWithValidation(
          context,
          product,
          storeName,
          storeLatitude: store?.latitude,
          storeLongitude: store?.longitude,
        );
      },
      onIncrement: () {
        if (product.hasSelectableVariants) {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => ProductDetailsScreen(
                product: product,
                storeName: storeName,
                storeLatitude: store?.latitude,
                storeLongitude: store?.longitude,
              ),
            ),
          );
          return;
        }
        if (qty >= product.stockQuantity) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                isHindi
                    ? 'अधिकतम उपलब्ध स्टॉक (${product.stockQuantity}) कार्ट में है।'
                    : 'Maximum available stock (${product.stockQuantity}) reached.',
              ),
            ),
          );
          return;
        }
        state.incrementItem(product.id);
      },
      onDecrement: () => state.decrementItem(product.id),
    );
  }
}

class CustomerSquareProductThumbnail extends StatelessWidget {
  final String imageUrl;
  final double borderRadius;

  const CustomerSquareProductThumbnail({
    super.key,
    required this.imageUrl,
    this.borderRadius = 10,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hasResolved = GBProductImage.resolveUrl(imageUrl).isNotEmpty;

    return AspectRatio(
      aspectRatio: 1.0,
      child: Container(
        key: const ValueKey('product_thumbnail_frame'),
        width: double.infinity,
        decoration: BoxDecoration(
          color: isDark ? GBColors.surfaceDark : Colors.white,
          borderRadius: BorderRadius.circular(borderRadius),
          border: hasResolved
              ? Border.all(
                  color: isDark ? GBColors.borderDark : const Color(0xFFE5E7EB),
                )
              : null,
        ),
        clipBehavior: Clip.antiAlias,
        padding: hasResolved ? const EdgeInsets.all(6) : EdgeInsets.zero,
        child: Center(
          child: GBProductImage(
            imageUrl: imageUrl,
            width: double.infinity,
            height: double.infinity,
            borderRadius: hasResolved ? (borderRadius - 4).clamp(4.0, 10.0) : borderRadius,
            fit: BoxFit.contain,
            backgroundColor: Colors.transparent,
            showMissingLabel: true,
          ),
        ),
      ),
    );
  }
}

class CustomerProductCard extends StatelessWidget {
  final String name;
  final String unit;
  final double price;
  final double? mrp;
  final String imageUrl;
  final int quantityInCart;
  final bool inStock;
  final int stockQuantity;
  final bool isHindi;
  final VoidCallback onAdd;
  final VoidCallback onIncrement;
  final VoidCallback onDecrement;
  final VoidCallback? onTap;

  const CustomerProductCard({
    super.key,
    required this.name,
    required this.unit,
    required this.price,
    this.mrp,
    required this.imageUrl,
    required this.quantityInCart,
    this.inStock = true,
    this.stockQuantity = 99,
    this.isHindi = false,
    required this.onAdd,
    required this.onIncrement,
    required this.onDecrement,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final green = isDark ? GBColors.primaryLight : CustomerPalette.primaryGreen;
    final isOos = !inStock || stockQuantity <= 0;
    final isLowStock = !isOos && stockQuantity <= 5;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        decoration: BoxDecoration(
          color: isDark ? GBColors.cardDark : CustomerPalette.productCardMintBg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isDark ? GBColors.borderDark : CustomerPalette.productCardMintBorder,
            width: 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.22 : 0.06),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        padding: const EdgeInsets.all(9),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                CustomerSquareProductThumbnail(imageUrl: imageUrl),
                if (isOos || isLowStock)
                  Positioned(
                    left: 6,
                    bottom: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                      decoration: BoxDecoration(
                        color: (isOos ? GBColors.error : Colors.amber.shade900)
                            .withValues(alpha: 0.92),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        isOos
                            ? (isHindi ? 'स्टॉक समाप्त' : 'Out of Stock')
                            : (isHindi ? 'केवल $stockQuantity बचे' : 'Only $stockQuantity left'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                height: 1.2,
                color: isDark ? Colors.white : CustomerPalette.darkText,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              unit,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: isDark ? GBColors.textMutedDark : CustomerPalette.mutedText,
              ),
            ),
            const Spacer(),
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (mrp != null && mrp! > price)
                        Text(
                          '₹${mrp!.toStringAsFixed(0)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            decoration: TextDecoration.lineThrough,
                            color: isDark ? GBColors.textMutedDark : CustomerPalette.mutedText,
                          ),
                        ),
                      Text(
                        '₹${price.toStringAsFixed(0)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w900,
                          color: isDark ? GBColors.primaryLight : CustomerPalette.darkText,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                if (isOos)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                    decoration: BoxDecoration(
                      color: isDark ? Colors.white12 : Colors.grey.shade200,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      isHindi ? 'समाप्त' : 'ADD',
                      style: TextStyle(
                        color: isDark ? Colors.white38 : Colors.grey.shade500,
                        fontWeight: FontWeight.w800,
                        fontSize: 12.5,
                      ),
                    ),
                  )
                else if (quantityInCart == 0)
                  InkWell(
                    onTap: onAdd,
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
                      decoration: BoxDecoration(
                        color: green,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'ADD',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                              fontSize: 13,
                            ),
                          ),
                          SizedBox(width: 3),
                          Icon(Icons.add, size: 15, color: Colors.white),
                        ],
                      ),
                    ),
                  )
                else
                  Container(
                    decoration: BoxDecoration(
                      color: green,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        InkWell(
                          onTap: onDecrement,
                          borderRadius: const BorderRadius.horizontal(left: Radius.circular(8)),
                          child: const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 7, vertical: 6),
                            child: Icon(Icons.remove, size: 15, color: Colors.white),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 5),
                          child: Text(
                            '$quantityInCart',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                              fontSize: 13,
                            ),
                          ),
                        ),
                        InkWell(
                          onTap: onIncrement,
                          borderRadius: const BorderRadius.horizontal(right: Radius.circular(8)),
                          child: const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 7, vertical: 6),
                            child: Icon(Icons.add, size: 15, color: Colors.white),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
