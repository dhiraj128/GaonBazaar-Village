import 'package:shared_models/shared_models.dart';

/// Enforces visual image-product accuracy on the Customer discovery surfaces.
///
/// Any seed catalog asset known to depict the wrong brand, wrong model, wrong
/// pack size, AI-garbled text, non-veg meat on veg dishes, or a shared photo
/// across competing SKUs returns `''` so [GBProductImage] displays a clean
/// neutral placeholder until an exact verified photo is supplied.
class VerifiedProductImages {
  VerifiedProductImages._();

  static const Set<String> _blockedCatalogAssets = {
    'cat_air_cooler.jpg',
    'cat_aluminium_foil.jpg',
    'cat_amul_milk.jpg',
    'cat_atta.jpg',
    'cat_bath_soap.jpg',
    'cat_battery.jpg',
    'cat_belt_wallet.jpg',
    'cat_besan.jpg',
    'cat_biryani.jpg',
    'cat_biscuits.jpg',
    'cat_bluetooth_speaker.jpg',
    'cat_butter.jpg',
    'cat_camphor_jar.jpg',
    'cat_chilli_powder.jpg',
    'cat_chole_masala.jpg',
    'cat_chowmein.jpg',
    'cat_coconut.jpg',
    'cat_colgate.jpg',
    'cat_coriander_powder.jpg',
    'cat_curd.jpg',
    'cat_detergent.jpg',
    'cat_dishwash.jpg',
    'cat_earphones.jpg',
    'cat_electric_iron.jpg',
    'cat_electric_kettle.jpg',
    'cat_face_cream.jpg',
    'cat_face_wash.jpg',
    'cat_feature_phone.jpg',
    'cat_floor_cleaner.jpg',
    'cat_gamcha.jpg',
    'cat_garam_masala.jpg',
    'cat_geometry_box.jpg',
    'cat_ghee.jpg',
    'cat_guava.jpg',
    'cat_hair_oil.jpg',
    'cat_hair_serum.jpg',
    'cat_handwash.jpg',
    'cat_induction.jpg',
    'cat_inverter.jpg',
    'cat_jaggery.jpg',
    'cat_kajal.jpg',
    'cat_kala_chana.jpg',
    'cat_keyboard_mouse.jpg',
    'cat_kids_clogs.jpg',
    'cat_kids_tshirt_shorts.jpg',
    'cat_kurti_floral.jpg',
    'cat_laptop.jpg',
    'cat_makki_atta.jpg',
    'cat_microfiber_cloth.jpg',
    'cat_mixer_grinder.jpg',
    'cat_mobiles.jpg',
    'cat_mosquito_repellent.jpg',
    'cat_multi_plug.jpg',
    'cat_mustard_oil.jpg',
    'cat_namkeen.jpg',
    'cat_noodles.jpg',
    'cat_notebook.jpg',
    'cat_paneer.jpg',
    'cat_pendrive.jpg',
    'cat_pens.jpg',
    'cat_phone_case.jpg',
    'cat_pineapple_cake.jpg',
    'cat_poha.jpg',
    'cat_pooja_agarbatti.jpg',
    'cat_power_bank.jpg',
    'cat_razor.jpg',
    'cat_refined_oil.jpg',
    'cat_rice.jpg',
    'cat_school_shoes.jpg',
    'cat_scrub_pad.jpg',
    'cat_shampoo.jpg',
    'cat_shirt_white.jpg',
    'cat_smart_tv.jpg',
    'cat_smartphone_black.jpg',
    'cat_sooji.jpg',
    'cat_spin_mop.jpg',
    'cat_sugar.jpg',
    'cat_sunscreen.jpg',
    'cat_table_fan.jpg',
    'cat_tablet.jpg',
    'cat_tea.jpg',
    'cat_toilet_cleaner.jpg',
    'cat_toothbrush.jpg',
    'cat_tubelight.jpg',
    'cat_turmeric.jpg',
    'cat_wall_adapter.jpg',
    'cat_washing_machine.jpg',
    'cat_water_bottle.jpg',
    'cat_women_chappal.jpg',
  };

  /// Returns a verified display image URL for [product], or `''` when the
  /// underlying catalog asset does not match the product's brand, model, or variant.
  static String resolveImageUrl(GBProduct product) {
    final raw = product.imageUrl.trim();
    if (raw.isEmpty) return '';

    final lowerUrl = raw.toLowerCase();
    final filename = lowerUrl.split('?').first.split('/').last;
    if (filename == 'cow_milk.jpg') {
      return 'assets/images/products/cow_milk.jpg';
    }
    if (filename == 'buffalo_milk.jpg') {
      return 'assets/images/products/buffalo_milk.jpg';
    }

    final status = product.imageStatus.trim().toUpperCase();
    if (status == 'MISSING_IMAGE' || status == 'BROKEN_IMAGE') {
      return '';
    }
    if (!filename.startsWith('cat_') || !filename.endsWith('.jpg')) {
      return raw;
    }

    if (_blockedCatalogAssets.contains(filename)) {
      return '';
    }

    final text = '${product.brand ?? ''} ${product.nameEn} ${product.unit}'.toLowerCase();

    switch (filename) {
      case 'cat_led_bulb.jpg':
        // Photo specifically shows Philips 9W Cool Daylight LED Bulb
        return (text.contains('philips') && text.contains('9w')) ? raw : '';
      case 'cat_salt.jpg':
        // Photo shows Tata Salt 1 kg pouch
        return (text.contains('tata') &&
                (text.contains('salt') || text.contains('namak')) &&
                text.contains('1 kg'))
            ? raw
            : '';
      case 'cat_extension_board.jpg':
        // Fits the standard 4-socket extension board, not heavy 16A motor strip
        return text.contains('4-socket') ? raw : '';
      case 'cat_usb_cable.jpg':
        // Braided Type-C cable does not match Micro-USB or Lightning SKUs
        return (text.contains('type-c') && !text.contains('lightning')) ? raw : '';
      case 'cat_broom.jpg':
        // Photo is soft grass phool broom, not coconut seekh broom
        return (text.contains('phool') || text.contains('grass')) ? raw : '';
      case 'cat_pooja_diya.jpg':
        // Photo is terracotta clay diyas, never brass aarti diya
        return (text.contains('clay') || text.contains('terracotta')) && !text.contains('brass')
            ? raw
            : '';
      case 'cat_milk.jpg':
        // Distinct studio photos for Cow Milk vs Buffalo Milk; keep Sudha unbranded-free
        if (text.contains('sudha')) return '';
        if (text.contains('buffalo') || text.contains('bhains')) {
          return 'assets/images/products/buffalo_milk.jpg';
        }
        if (text.contains('cow') || text.contains('gaay')) {
          return 'assets/images/products/cow_milk.jpg';
        }
        return raw;
      case 'cat_food.jpg':
        // Thali photo belongs only to Maharaja Veg Thali, not Dal-Chawal bowl
        return text.contains('thali') ? raw : '';
      case 'cat_kurta_blue.jpg':
        return (text.contains('kurta') && !text.contains('kids')) ? raw : '';
      case 'cat_kurta_white.jpg':
        return text.contains('kurta') ? raw : '';
      default:
        return raw;
    }
  }

  /// Returns a copy of [product] with unverified/mismatched `imageUrl` and
  /// `galleryUrls` stripped so neutral placeholders appear instead.
  static GBProduct sanitizeProduct(GBProduct product) {
    final safePrimary = resolveImageUrl(product);
    final safeGallery = safePrimary.isEmpty
        ? const <String>[]
        : product.galleryUrls.where((url) {
            final temp = product.copyWith(imageUrl: url, imageStatus: 'VERIFIED');
            return resolveImageUrl(temp).isNotEmpty;
          }).toList();

    String? safeThumb;
    final rawThumb = (product.thumbnailUrl ?? '').trim();
    if (rawThumb.isNotEmpty) {
      final resolvedThumb = resolveImageUrl(
        product.copyWith(imageUrl: rawThumb, imageStatus: 'VERIFIED'),
      );
      if (resolvedThumb.isNotEmpty) {
        safeThumb = resolvedThumb;
      }
    }

    var variantsChanged = false;
    final safeVariants = product.variants.map((v) {
      final vRaw = v.imageUrl.trim();
      if (vRaw.isEmpty) return v;
      final resolved = resolveImageUrl(product.copyWith(imageUrl: vRaw, imageStatus: 'VERIFIED'));
      if (resolved.isNotEmpty) return v;
      variantsChanged = true;
      return GBProductVariant(
        id: v.id,
        label: v.label,
        size: v.size,
        colour: v.colour,
        design: v.design,
        ram: v.ram,
        storage: v.storage,
        portion: v.portion,
        sku: v.sku,
        vendorPrice: v.vendorPrice,
        customerPrice: v.customerPrice,
        itemMargin: v.itemMargin,
        mrp: v.mrp,
        stockQuantity: v.stockQuantity,
        inStock: v.inStock,
        imageUrl: '',
      );
    }).toList();

    if (safePrimary == product.imageUrl &&
        safeThumb == product.thumbnailUrl &&
        safeGallery.length == product.galleryUrls.length &&
        !variantsChanged) {
      return product;
    }

    return product.copyWith(
      imageUrl: safePrimary,
      thumbnailUrl: safeThumb ?? '',
      galleryUrls: safeGallery,
      variants: safeVariants,
      imageStatus: safePrimary.isEmpty ? 'MISSING_IMAGE' : product.imageStatus,
    );
  }
}
