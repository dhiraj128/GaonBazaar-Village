import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:design_system/design_system.dart';
import 'package:image_picker/image_picker.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import '../state/vendor_state.dart';
import '../widgets/vendor_media_tools.dart';

const List<Map<String, String>> _fallbackVendorCategories = [
  {'id': 'Grocery', 'name_en': 'Grocery & Ration', 'name_hi': 'किराना और राशन'},
  {'id': 'Vegetables', 'name_en': 'Fresh Vegetables', 'name_hi': 'ताज़ी सब्ज़ी'},
  {'id': 'Fruits', 'name_en': 'Fresh Fruits', 'name_hi': 'ताज़े फल'},
  {'id': 'Dairy', 'name_en': 'Dairy & Milk', 'name_hi': 'दूध और डेयरी'},
  {'id': 'Food', 'name_en': 'Prepared Food & Restaurants', 'name_hi': 'ताज़ा भोजन व रेस्तरां'},
  {'id': 'Snacks', 'name_en': 'Food & Snacks', 'name_hi': 'नाश्ता और स्नैक्स'},
  {'id': 'Fashion', 'name_en': 'Fashion & Clothing', 'name_hi': 'कपड़े और फ़ैशन'},
  {'id': 'Footwear', 'name_en': 'Footwear & Shoes', 'name_hi': 'जूते और चप्पल'},
  {'id': 'Mobiles', 'name_en': 'Mobiles & Tablets', 'name_hi': 'मोबाइल व टैबलेट'},
  {'id': 'Laptops', 'name_en': 'Laptops & Computers', 'name_hi': 'लैपटॉप व कंप्यूटर'},
  {'id': 'Electronics', 'name_en': 'Electronics & TVs', 'name_hi': 'इलेक्ट्रॉनिक्स व टीवी'},
  {'id': 'MobileAccessories', 'name_en': 'Mobile Accessories', 'name_hi': 'मोबाइल एक्सेसरीज़'},
  {'id': 'HomeAppliances', 'name_en': 'Home Appliances', 'name_hi': 'घरेलू उपकरण'},
  {'id': 'Beauty', 'name_en': 'Beauty & Personal Care', 'name_hi': 'ब्यूटी व पर्सनल केयर'},
  {'id': 'Pooja', 'name_en': 'Puja & Religious Items', 'name_hi': 'पूजा सामग्री'},
  {'id': 'Electrical', 'name_en': 'Electricals', 'name_hi': 'बिजली का सामान'},
  {'id': 'PersonalCare', 'name_en': 'Personal Care', 'name_hi': 'पर्सनल केयर'},
  {'id': 'Cleaning', 'name_en': 'Cleaning Products', 'name_hi': 'सफ़ाई का सामान'},
  {'id': 'Household', 'name_en': 'Household Essentials', 'name_hi': 'घरेलू ज़रूरतें'},
  {'id': 'Kitchen', 'name_en': 'Home & Kitchen', 'name_hi': 'घर और रसोई'},
  {'id': 'Stationery', 'name_en': 'Stationery & School Supplies', 'name_hi': 'स्टेशनरी और पढ़ाई'},
];

const List<String> _unitTypes = [
  'kg',
  'g',
  'L',
  'ml',
  'piece',
  'packet',
  'bottle',
  'jar',
  'box',
  'pouch',
  'dozen',
  'bundle',
  'pair',
  'plate',
  'set',
];

const List<String> _quickPresetPacks = [
  '250 g',
  '500 g',
  '1 kg',
  '2 kg',
  '5 kg',
  '250 ml',
  '500 ml',
  '1 L',
  '1 piece',
  '1 packet',
  '1 pair',
  '1 plate',
  '1 dozen',
];

class _VariantDraftRow {
  String id;
  String imageUrl;
  final TextEditingController labelCtrl;
  final TextEditingController sizeCtrl;
  final TextEditingController colourCtrl;
  final TextEditingController ramCtrl;
  final TextEditingController storageCtrl;
  final TextEditingController portionCtrl;
  final TextEditingController priceCtrl;
  final TextEditingController mrpCtrl;
  final TextEditingController stockCtrl;

  _VariantDraftRow({
    this.id = '',
    this.imageUrl = '',
    String label = '',
    String size = '',
    String colour = '',
    String ram = '',
    String storage = '',
    String portion = '',
    String price = '',
    String mrp = '',
    String stock = '',
  })  : labelCtrl = TextEditingController(text: label),
        sizeCtrl = TextEditingController(text: size),
        colourCtrl = TextEditingController(text: colour),
        ramCtrl = TextEditingController(text: ram),
        storageCtrl = TextEditingController(text: storage),
        portionCtrl = TextEditingController(text: portion),
        priceCtrl = TextEditingController(text: price),
        mrpCtrl = TextEditingController(text: mrp),
        stockCtrl = TextEditingController(text: stock);

  void dispose() {
    labelCtrl.dispose();
    sizeCtrl.dispose();
    colourCtrl.dispose();
    ramCtrl.dispose();
    storageCtrl.dispose();
    portionCtrl.dispose();
    priceCtrl.dispose();
    mrpCtrl.dispose();
    stockCtrl.dispose();
  }
}

class _AddonDraftRow {
  final TextEditingController nameCtrl;
  final TextEditingController priceCtrl;

  _AddonDraftRow({String name = '', String price = ''})
      : nameCtrl = TextEditingController(text: name),
        priceCtrl = TextEditingController(text: price);

  void dispose() {
    nameCtrl.dispose();
    priceCtrl.dispose();
  }
}

/// Keeps lightweight unsaved custom draft fields if a vendor briefly loses connectivity.
class _UnsavedProductDraft {
  String nameEn = '';
  String nameHi = '';
  String brand = '';
  String sku = '';
  String unit = '';
  String price = '';
  String mrp = '';
  String stock = '';
  String category = 'Grocery';
  String imageUrl = '';
  bool get hasAny =>
      nameEn.isNotEmpty ||
      nameHi.isNotEmpty ||
      price.isNotEmpty ||
      unit.isNotEmpty ||
      sku.isNotEmpty;
  void clear() {
    nameEn = '';
    nameHi = '';
    brand = '';
    sku = '';
    unit = '';
    price = '';
    mrp = '';
    stock = '';
    category = 'Grocery';
    imageUrl = '';
  }
}

final _UnsavedProductDraft _savedDraft = _UnsavedProductDraft();

/// Unified bottom sheet for fast product creation & editing:
/// Top 7 shortcuts (Search, Barcode, Camera, Gallery, Voice, Manual, Recently Added),
/// honest weight/price/MRP/stock inputs, Crop & Rotate photo upload, auto EN<->HI translation,
/// and live customer price + platform markup calculation preview.
Future<void> showVendorAddProductSheet(
  BuildContext context,
  VendorAppState state, {
  Map<String, dynamic>? initialCatalogItem,
  String? initialSearchQuery,
  GBProduct? editingProduct,
  String? initialBarcode,
  bool openBarcodeOnStart = false,
  bool openVoiceOnStart = false,
  ImageSource? openPhotoOnStart,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _VendorAddProductSheet(
      state: state,
      initialCatalogItem: initialCatalogItem,
      initialSearchQuery: initialSearchQuery,
      editingProduct: editingProduct,
      initialBarcode: initialBarcode,
      openBarcodeOnStart: openBarcodeOnStart,
      openVoiceOnStart: openVoiceOnStart,
      openPhotoOnStart: openPhotoOnStart,
    ),
  );
}

class _VendorAddProductSheet extends StatefulWidget {
  final VendorAppState state;
  final Map<String, dynamic>? initialCatalogItem;
  final String? initialSearchQuery;
  final GBProduct? editingProduct;
  final String? initialBarcode;
  final bool openBarcodeOnStart;
  final bool openVoiceOnStart;
  final ImageSource? openPhotoOnStart;

  const _VendorAddProductSheet({
    required this.state,
    this.initialCatalogItem,
    this.initialSearchQuery,
    this.editingProduct,
    this.initialBarcode,
    this.openBarcodeOnStart = false,
    this.openVoiceOnStart = false,
    this.openPhotoOnStart,
  });

  @override
  State<_VendorAddProductSheet> createState() => _VendorAddProductSheetState();
}

class _VendorAddProductSheetState extends State<_VendorAddProductSheet> {
  final ImagePicker _picker = ImagePicker();
  final FocusNode _searchFocus = FocusNode();
  final TextEditingController _catalogSearchCtrl = TextEditingController();
  final TextEditingController _nameEnCtrl = TextEditingController();
  final TextEditingController _nameHiCtrl = TextEditingController();
  final TextEditingController _brandCtrl = TextEditingController();
  final TextEditingController _skuCtrl = TextEditingController();
  final TextEditingController _unitQtyCtrl = TextEditingController();
  final TextEditingController _unitCtrl = TextEditingController();
  final TextEditingController _priceCtrl = TextEditingController();
  final TextEditingController _mrpCtrl = TextEditingController();
  final TextEditingController _stockCtrl = TextEditingController();
  final TextEditingController _warrantyCtrl = TextEditingController();
  final TextEditingController _fabricCtrl = TextEditingController();
  final TextEditingController _fitCtrl = TextEditingController();
  final TextEditingController _ramCtrl = TextEditingController();
  final TextEditingController _storageCtrl = TextEditingController();
  final TextEditingController _processorCtrl = TextEditingController();
  final TextEditingController _screenCtrl = TextEditingController();
  final TextEditingController _batteryCtrl = TextEditingController();
  final TextEditingController _wattageCtrl = TextEditingController();
  final TextEditingController _connectorCtrl = TextEditingController();
  final TextEditingController _compatCtrl = TextEditingController();
  final TextEditingController _boxContentsCtrl = TextEditingController();
  final TextEditingController _prepMinsCtrl = TextEditingController();
  final TextEditingController _allergensCtrl = TextEditingController();
  final TextEditingController _skinTypeCtrl = TextEditingController();

  Timer? _debounce;
  Timer? _translateDebounce;
  bool _isSearching = false;
  bool _isUploadingPhoto = false;
  bool _isSaving = false;
  bool _isTranslating = false;
  bool _customMode = false;
  bool _recentExpanded = false;
  bool _manualEnEdited = false;
  bool _manualHiEdited = false;
  bool _requiresSerialTracking = false;
  String _foodDietary = 'Veg';
  String _selectedUnitType = 'kg';

  GBProduct? _editingProduct;
  Map<String, dynamic>? _selectedMaster;
  List<Map<String, dynamic>> _suggestions = [];
  List<String> _permittedVariants = [];
  String? _selectedVariant;
  String _selectedCategory = 'Grocery';
  String _imageUrl = '';
  List<String> _galleryUrls = [];
  final List<_VariantDraftRow> _variantRows = [];
  final List<_AddonDraftRow> _addonRows = [];
  Uint8List? _localPreviewBytes;
  String? _duplicateBanner;

  String get _canonCat => _selectedCategory.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
  bool get _isFoodCat => const {'food', 'preparedfood', 'restaurant', 'restaurants', 'foodandrestaurants'}.contains(_canonCat);
  bool get _isFashionCat => const {'fashion', 'clothing', 'fashionandclothing', 'footwear', 'shoes'}.contains(_canonCat);
  bool get _isElectronicsCat => const {'mobiles', 'smartphones', 'laptops', 'electronics', 'mobileaccessories', 'homeappliances', 'electrical'}.contains(_canonCat);
  bool get _isBeautyCat => const {'beauty', 'beautyproducts', 'beautyandpersonalcare'}.contains(_canonCat);

  GBCategory? _matchingCategoryRule() {
    for (final c in widget.state.categories) {
      if (c.id.toLowerCase() == _selectedCategory.toLowerCase()) return c;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    if (widget.state.categories.isEmpty) {
      widget.state.fetchCategories();
    }
    _priceCtrl.addListener(_onPriceChanged);
    _mrpCtrl.addListener(_onPriceChanged);

    if (widget.editingProduct != null) {
      _loadEditingProduct(widget.editingProduct!);
    } else if (widget.initialCatalogItem != null) {
      _applyMasterItem(widget.initialCatalogItem!);
    } else if ((widget.initialBarcode ?? '').trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _handleBarcodeResult(widget.initialBarcode!.trim());
      });
    } else if ((widget.initialSearchQuery ?? '').trim().isNotEmpty) {
      _catalogSearchCtrl.text = widget.initialSearchQuery!.trim();
      _runSearch(widget.initialSearchQuery!.trim());
    } else {
      _runSearch('');
    }

    if (widget.openBarcodeOnStart) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openBarcodeScanner();
      });
    } else if (widget.openVoiceOnStart) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openVoiceSearch();
      });
    } else if (widget.openPhotoOnStart != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _pickAndUploadPhoto(widget.openPhotoOnStart!, enterCustomIfSearch: true);
      });
    }
  }

  void _onPriceChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _translateDebounce?.cancel();
    _priceCtrl.removeListener(_onPriceChanged);
    _mrpCtrl.removeListener(_onPriceChanged);
    _searchFocus.dispose();
    _catalogSearchCtrl.dispose();
    _nameEnCtrl.dispose();
    _nameHiCtrl.dispose();
    _brandCtrl.dispose();
    _skuCtrl.dispose();
    _unitQtyCtrl.dispose();
    _unitCtrl.dispose();
    _priceCtrl.dispose();
    _mrpCtrl.dispose();
    _stockCtrl.dispose();
    _warrantyCtrl.dispose();
    _fabricCtrl.dispose();
    _fitCtrl.dispose();
    _ramCtrl.dispose();
    _storageCtrl.dispose();
    _processorCtrl.dispose();
    _screenCtrl.dispose();
    _batteryCtrl.dispose();
    _wattageCtrl.dispose();
    _connectorCtrl.dispose();
    _compatCtrl.dispose();
    _boxContentsCtrl.dispose();
    _prepMinsCtrl.dispose();
    _allergensCtrl.dispose();
    _skinTypeCtrl.dispose();
    for (final r in _variantRows) {
      r.dispose();
    }
    for (final a in _addonRows) {
      a.dispose();
    }
    super.dispose();
  }

  void _clearCategoryFields() {
    _warrantyCtrl.clear();
    _fabricCtrl.clear();
    _fitCtrl.clear();
    _ramCtrl.clear();
    _storageCtrl.clear();
    _processorCtrl.clear();
    _screenCtrl.clear();
    _batteryCtrl.clear();
    _wattageCtrl.clear();
    _connectorCtrl.clear();
    _compatCtrl.clear();
    _boxContentsCtrl.clear();
    _prepMinsCtrl.clear();
    _allergensCtrl.clear();
    _skinTypeCtrl.clear();
    _requiresSerialTracking = false;
    _foodDietary = 'Veg';
    _galleryUrls = [];
    for (final r in _variantRows) {
      r.dispose();
    }
    _variantRows.clear();
    for (final a in _addonRows) {
      a.dispose();
    }
    _addonRows.clear();
  }

  void _loadEditingProduct(GBProduct product) {
    setState(() {
      _clearCategoryFields();
      _editingProduct = product;
      _selectedMaster = null;
      _customMode = true;
      _duplicateBanner = null;
      _nameEnCtrl.text = product.nameEn;
      _nameHiCtrl.text = product.nameHi;
      _brandCtrl.text = product.brand ?? '';
      _skuCtrl.text = product.skuBarcode ?? '';
      _selectedCategory = product.category;
      _unitCtrl.text = product.unit;
      _selectedVariant = product.variant;
      _priceCtrl.text = _fmtNum(product.vendorPrice ?? product.price);
      _mrpCtrl.text = (product.mrp != null && product.mrp! > 0) ? _fmtNum(product.mrp!) : '';
      _stockCtrl.text = product.stockQuantity.toString();
      _imageUrl = product.imageUrl;
      _galleryUrls = List<String>.from(product.galleryUrls);
      _warrantyCtrl.text = product.warrantyInfo ?? '';
      _requiresSerialTracking = product.requiresSerialTracking;

      final specs = product.specifications;
      _fabricCtrl.text = (specs['fabric'] ?? specs['material'] ?? '').toString();
      _fitCtrl.text = (specs['fit'] ?? specs['occasion'] ?? '').toString();
      _ramCtrl.text = (specs['ram'] ?? '').toString();
      _storageCtrl.text = (specs['storage'] ?? '').toString();
      _processorCtrl.text = (specs['processor'] ?? '').toString();
      _screenCtrl.text = (specs['screen_size'] ?? specs['display'] ?? '').toString();
      _batteryCtrl.text = (specs['battery'] ?? '').toString();
      _wattageCtrl.text = (specs['wattage'] ?? '').toString();
      _connectorCtrl.text = (specs['connector_type'] ?? '').toString();
      _compatCtrl.text = (specs['compatibility'] ?? '').toString();
      _boxContentsCtrl.text = (specs['box_contents'] ?? '').toString();
      _prepMinsCtrl.text = (specs['prep_minutes'] ?? '').toString();
      _allergensCtrl.text = (specs['allergens'] ?? '').toString();
      _skinTypeCtrl.text = (specs['skin_hair_type'] ?? specs['shade'] ?? '').toString();
      final diet = (specs['dietary'] ?? '').toString();
      if (diet.isNotEmpty) _foodDietary = diet;

      final rawAddons = specs['addons'];
      if (rawAddons is List) {
        for (final item in rawAddons.whereType<Map>()) {
          _addonRows.add(_AddonDraftRow(
            name: (item['name'] ?? '').toString(),
            price: _fmtNum((item['vendor_price'] as num?)?.toDouble() ?? (item['price'] as num?)?.toDouble() ?? 0),
          ));
        }
      }

      for (final v in product.variants) {
        _variantRows.add(_VariantDraftRow(
          id: v.id,
          imageUrl: v.imageUrl,
          label: v.label,
          size: v.size ?? '',
          colour: v.colour ?? '',
          ram: v.ram ?? '',
          storage: v.storage ?? '',
          portion: v.portion ?? '',
          price: _fmtNum(v.vendorPrice),
          mrp: (v.mrp != null && v.mrp! > 0) ? _fmtNum(v.mrp!) : '',
          stock: v.stockQuantity.toString(),
        ));
      }

      _localPreviewBytes = null;
      _manualEnEdited = true;
      _manualHiEdited = true;
    });
  }

  String _fmtNum(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  List<Map<String, String>> _categoryOptions() {
    if (widget.state.categories.isNotEmpty) {
      return widget.state.categories
          .map((c) => {'id': c.id, 'name_en': c.nameEn, 'name_hi': c.nameHi})
          .toList();
    }
    return _fallbackVendorCategories;
  }

  void _applyMasterItem(Map<String, dynamic> item) {
    final rawVariants = item['permitted_variants'];
    final List<String> variants = rawVariants is List
        ? rawVariants.map((e) => e.toString().trim()).where((s) => s.isNotEmpty).toList()
        : <String>[];
    final brand = (item['brand'] ?? '').toString().trim();
    final defaultUnit = (item['default_unit'] ?? item['unit'] ?? '').toString().trim();
    final isBrandedSinglePack = brand.isNotEmpty && variants.length <= 1 && defaultUnit.isNotEmpty;
    final mrpVal = (item['suggested_mrp'] as num?)?.toDouble();

    setState(() {
      _clearCategoryFields();
      _editingProduct = null;
      _selectedMaster = item;
      _customMode = false;
      _duplicateBanner = null;
      _nameEnCtrl.text = (item['name_en'] ?? '').toString();
      _nameHiCtrl.text = (item['name_hi'] ?? '').toString();
      _brandCtrl.text = brand;
      _skuCtrl.text = (item['sku_barcode'] ?? '').toString();
      _selectedCategory = (item['category'] ?? 'Grocery').toString();
      _requiresSerialTracking = item['requires_serial_tracking'] == true ||
          const {'mobiles', 'laptops', 'electronics', 'homeappliances'}.contains(_selectedCategory.toLowerCase());
      _permittedVariants = variants;
      if (isBrandedSinglePack) {
        _selectedVariant = defaultUnit;
        _unitCtrl.text = defaultUnit;
      } else {
        // Generic / multi-pack item: do NOT auto-assign a guessed weight!
        _selectedVariant = null;
        _unitCtrl.clear();
        _unitQtyCtrl.clear();
      }
      // Keep selling price & stock explicitly entered by vendor (no guessed defaults).
      _priceCtrl.clear();
      _stockCtrl.clear();
      if (brand.isNotEmpty && mrpVal != null && mrpVal > 0) {
        _mrpCtrl.text = _fmtNum(mrpVal);
      } else {
        _mrpCtrl.clear();
      }
      _imageUrl = (item['image_url'] ?? '').toString();
      _localPreviewBytes = null;
      _manualEnEdited = true;
      _manualHiEdited = true;
    });
  }

  void _enterCustomProductMode([String? prefillQuery, String? prefillBarcode, String? prefillUnit]) {
    final q = (prefillQuery ?? _catalogSearchCtrl.text).trim();
    final isHindiQuery = RegExp(r'[\u0900-\u097F]').hasMatch(q);
    setState(() {
      _clearCategoryFields();
      _editingProduct = null;
      _selectedMaster = null;
      _customMode = true;
      _duplicateBanner = null;
      _permittedVariants = [];
      _selectedVariant = null;
      _manualEnEdited = false;
      _manualHiEdited = false;
      if ((prefillBarcode ?? '').isNotEmpty) {
        _skuCtrl.text = prefillBarcode!;
      }
      if ((prefillUnit ?? '').isNotEmpty) {
        _unitCtrl.text = prefillUnit!;
      }
      if (q.isNotEmpty) {
        if (isHindiQuery && _nameHiCtrl.text.trim().isEmpty) {
          _nameHiCtrl.text = q;
          _manualHiEdited = true;
          _scheduleAutoTranslate(q, 'hi');
        } else if (!isHindiQuery && _nameEnCtrl.text.trim().isEmpty) {
          _nameEnCtrl.text = q;
          _manualEnEdited = true;
          _scheduleAutoTranslate(q, 'en');
        }
      }
    });
  }

  void _restoreDraft() {
    if (!_savedDraft.hasAny) return;
    setState(() {
      _selectedMaster = null;
      _customMode = true;
      _nameEnCtrl.text = _savedDraft.nameEn;
      _nameHiCtrl.text = _savedDraft.nameHi;
      _brandCtrl.text = _savedDraft.brand;
      _skuCtrl.text = _savedDraft.sku;
      _unitCtrl.text = _savedDraft.unit;
      _priceCtrl.text = _savedDraft.price;
      _mrpCtrl.text = _savedDraft.mrp;
      _stockCtrl.text = _savedDraft.stock;
      _selectedCategory = _savedDraft.category;
      _imageUrl = _savedDraft.imageUrl;
      _manualEnEdited = _savedDraft.nameEn.isNotEmpty;
      _manualHiEdited = _savedDraft.nameHi.isNotEmpty;
    });
  }

  void _saveDraftQuietly() {
    _savedDraft
      ..nameEn = _nameEnCtrl.text.trim()
      ..nameHi = _nameHiCtrl.text.trim()
      ..brand = _brandCtrl.text.trim()
      ..sku = _skuCtrl.text.trim()
      ..unit = _unitCtrl.text.trim()
      ..price = _priceCtrl.text.trim()
      ..mrp = _mrpCtrl.text.trim()
      ..stock = _stockCtrl.text.trim()
      ..category = _selectedCategory
      ..imageUrl = _imageUrl;
  }

  void _scheduleAutoTranslate(String text, String sourceLang) {
    _translateDebounce?.cancel();
    final trimmed = text.trim();
    if (trimmed.length < 2) return;
    _translateDebounce = Timer(const Duration(milliseconds: 450), () {
      if (mounted) _triggerAutoTranslate(sourceLang: sourceLang);
    });
  }

  Future<void> _triggerAutoTranslate({String? sourceLang}) async {
    final en = _nameEnCtrl.text.trim();
    final hi = _nameHiCtrl.text.trim();
    final srcText = sourceLang == 'hi' ? hi : (sourceLang == 'en' ? en : (en.isNotEmpty ? en : hi));
    if (srcText.isEmpty) return;

    setState(() => _isTranslating = true);
    final res = await widget.state.autoTranslateName(srcText, sourceLang: sourceLang);
    if (!mounted) return;
    setState(() {
      _isTranslating = false;
      final outEn = (res['name_en'] ?? '').trim();
      final outHi = (res['name_hi'] ?? '').trim();
      if ((sourceLang == 'hi' || !_manualEnEdited) && outEn.isNotEmpty && _nameEnCtrl.text.trim().isEmpty) {
        _nameEnCtrl.text = outEn;
      }
      if ((sourceLang == 'en' || !_manualHiEdited) && outHi.isNotEmpty && _nameHiCtrl.text.trim().isEmpty) {
        _nameHiCtrl.text = outHi;
      }
    });
  }

  void _onSearchChanged(String val) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 220), () {
      if (mounted) _runSearch(val);
    });
  }

  Future<void> _runSearch(String q) async {
    setState(() => _isSearching = true);
    final res = await widget.state.searchMasterCatalog(q);
    if (!mounted) return;
    setState(() {
      _suggestions = res.take(15).toList();
      _isSearching = false;
    });
  }

  Future<void> _openVoiceSearch() async {
    final isHi = widget.state.isHindi;
    final spoken = await showVendorVoiceSearchSheet(context, isHindi: isHi);
    if (!mounted || spoken == null) return;
    _catalogSearchCtrl.text = spoken.productQuery;
    if ((spoken.suggestedUnit ?? '').isNotEmpty && (_selectedMaster != null || _customMode)) {
      _unitCtrl.text = spoken.suggestedUnit!;
    }
    await _runSearch(spoken.productQuery);
    if (!mounted) return;
    // If vendor didn't get matches, prefill voice name & optional unit into manual mode
    if (_suggestions.isEmpty) {
      _enterCustomProductMode(spoken.productQuery, null, spoken.suggestedUnit);
    } else if ((spoken.suggestedUnit ?? '').isNotEmpty && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isHi
                ? 'पहचाना गया: "${spoken.productQuery}" (${spoken.suggestedUnit}) — नीचे से आइटम चुनें'
                : 'Heard: "${spoken.productQuery}" (${spoken.suggestedUnit}) — select a match below',
          ),
        ),
      );
    }
  }

  Future<void> _openBarcodeScanner() async {
    final isHi = widget.state.isHindi;
    final barcode = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => VendorBarcodeScannerScreen(isHindi: isHi)),
    );
    if (!mounted || barcode == null || barcode.trim().isEmpty) return;
    await _handleBarcodeResult(barcode.trim());
  }

  Future<void> _handleBarcodeResult(String barcode) async {
    final isHi = widget.state.isHindi;
    // Also check local inventory immediately for instant offline duplicate detection
    final localMatch = widget.state.myProducts.where(
      (p) => (p.skuBarcode ?? '').trim().toLowerCase() == barcode.toLowerCase(),
    );
    if (localMatch.isNotEmpty) {
      final existing = localMatch.first;
      setState(() {
        _duplicateBanner = isHi
            ? 'यह बारकोड ($barcode) आपकी दुकान में पहले से है: ${existing.nameHi}। आप इसका स्टॉक या कीमत बदल सकते हैं।'
            : 'Barcode $barcode already exists in your store (${existing.nameEn}). Switched to Edit mode to update stock/price.';
      });
      _loadEditingProduct(existing);
      return;
    }

    setState(() => _isSearching = true);
    final res = await widget.state.lookupBarcode(barcode);
    if (!mounted) return;
    setState(() => _isSearching = false);

    if (res['in_store'] == true && res['store_product'] is Map) {
      final sp = GBProduct.fromJson(Map<String, dynamic>.from(res['store_product'] as Map));
      setState(() {
        _duplicateBanner = isHi
            ? 'यह बारकोड ($barcode) आपकी दुकान में पहले से जुड़ा है। नीचे से स्टॉक/कीमत अपडेट करें।'
            : 'Barcode $barcode is already in your inventory. Update price/stock below.';
      });
      _loadEditingProduct(sp);
      return;
    }

    final foundCatalog = res['global_item'] ?? res['catalog_item'] ?? res['external_item'];
    if (res['found'] == true && foundCatalog is Map) {
      final itemMap = Map<String, dynamic>.from(foundCatalog);
      final isExternal = res['external_item'] != null && res['catalog_item'] == null;
      if (isExternal) {
        _enterCustomProductMode((itemMap['name_en'] ?? '').toString(), barcode);
        _nameEnCtrl.text = (itemMap['name_en'] ?? '').toString();
        _nameHiCtrl.text = (itemMap['name_hi'] ?? itemMap['name_en'] ?? '').toString();
        _brandCtrl.text = (itemMap['brand'] ?? '').toString();
        _unitCtrl.text = (itemMap['default_unit'] ?? '1 unit').toString();
        _imageUrl = (itemMap['image_url'] ?? '').toString();
        _skuCtrl.text = barcode;
      } else {
        _applyMasterItem(itemMap);
        if (_skuCtrl.text.trim().isEmpty) _skuCtrl.text = barcode;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(isHi ? 'बारकोड से प्रोडक्ट की जानकारी मिल गई' : 'Product details loaded from barcode'),
          backgroundColor: GBColors.success,
        ),
      );
    } else {
      _enterCustomProductMode('', barcode);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isHi
                ? 'बारकोड $barcode कैटलॉग में नहीं मिला — नया प्रोडक्ट जोड़ें'
                : 'Barcode $barcode not in master catalog — enter product details',
          ),
        ),
      );
    }
  }

  Future<void> _pickAndUploadPhoto(
    ImageSource source, {
    bool enterCustomIfSearch = false,
    bool asExtraGallery = false,
    int? variantIndex,
  }) async {
    final isHi = widget.state.isHindi;
    try {
      final XFile? file = await _picker.pickImage(
        source: source,
        maxWidth: 1400,
        maxHeight: 1400,
        imageQuality: 90,
      );
      if (file == null || !mounted) return;
      final bytes = await file.readAsBytes();
      if (!mounted) return;

      final editResult = await showVendorImageCropRotateDialog(
        context,
        imageBytes: bytes,
        isHindi: isHi,
      );
      if (!mounted || editResult == null) return;

      setState(() {
        if (enterCustomIfSearch && _selectedMaster == null && !_customMode) {
          _customMode = true;
        }
        if (!asExtraGallery && variantIndex == null) {
          _localPreviewBytes = bytes;
        }
        _isUploadingPhoto = true;
      });
      final upRes = await widget.state.uploadProductImage(
        bytes,
        file.name,
        rotateDegrees: editResult.rotateDegrees,
        cropBox: editResult.cropBox,
      );
      if (!mounted) return;
      setState(() => _isUploadingPhoto = false);

      if (upRes.isSuccess && upRes.data != null) {
        final uploadedUrl = (upRes.data!['image_url'] ?? '').toString().trim();
        setState(() {
          if (variantIndex != null && variantIndex >= 0 && variantIndex < _variantRows.length) {
            if (uploadedUrl.isNotEmpty) {
              _variantRows[variantIndex].imageUrl = uploadedUrl;
            }
          } else if (asExtraGallery && _imageUrl.trim().isNotEmpty) {
            if (uploadedUrl.isNotEmpty && !_galleryUrls.contains(uploadedUrl)) {
              _galleryUrls = [..._galleryUrls, uploadedUrl];
            }
          } else {
            _imageUrl = uploadedUrl;
          }
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(isHi ? 'प्रोडक्ट फोटो अपलोड हो गई' : 'Product photo uploaded & optimized'),
            backgroundColor: GBColors.success,
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(upRes.errorMessage ?? 'Failed to upload image'),
            backgroundColor: GBColors.error,
          ),
        );
      }
    } catch (_) {
      if (mounted) setState(() => _isUploadingPhoto = false);
    }
  }

  void _syncCombinedUnit() {
    final qty = _unitQtyCtrl.text.trim();
    if (qty.isEmpty) return;
    setState(() {
      _selectedVariant = null;
      _unitCtrl.text = '$qty $_selectedUnitType';
    });
  }

  Map<String, dynamic> _buildSpecificationsPayload() {
    final specs = <String, dynamic>{};
    void put(String k, String v) {
      if (v.trim().isNotEmpty) specs[k] = v.trim();
    }

    if (_isFashionCat) {
      put('fabric', _fabricCtrl.text);
      put('fit', _fitCtrl.text);
    } else if (_isElectronicsCat) {
      put('ram', _ramCtrl.text);
      put('storage', _storageCtrl.text);
      put('processor', _processorCtrl.text);
      put('screen_size', _screenCtrl.text);
      put('battery', _batteryCtrl.text);
      put('wattage', _wattageCtrl.text);
      put('connector_type', _connectorCtrl.text);
      put('compatibility', _compatCtrl.text);
      put('box_contents', _boxContentsCtrl.text);
    } else if (_isFoodCat) {
      specs['dietary'] = _foodDietary;
      final prep = int.tryParse(_prepMinsCtrl.text.trim());
      if (prep != null && prep > 0) specs['prep_minutes'] = prep;
      put('allergens', _allergensCtrl.text);
      final addons = <Map<String, dynamic>>[];
      for (final a in _addonRows) {
        final name = a.nameCtrl.text.trim();
        final p = double.tryParse(a.priceCtrl.text.trim());
        if (name.isNotEmpty && p != null && p >= 0) {
          addons.add({'name': name, 'vendor_price': p});
        }
      }
      if (addons.isNotEmpty) specs['addons'] = addons;
    } else if (_isBeautyCat) {
      put('skin_hair_type', _skinTypeCtrl.text);
    }
    return specs;
  }

  List<Map<String, dynamic>> _buildVariantsPayload(double fallbackPrice, double? fallbackMrp) {
    final list = <Map<String, dynamic>>[];
    for (int i = 0; i < _variantRows.length; i++) {
      final r = _variantRows[i];
      final size = r.sizeCtrl.text.trim();
      final colour = r.colourCtrl.text.trim();
      final ram = r.ramCtrl.text.trim();
      final storage = r.storageCtrl.text.trim();
      final portion = r.portionCtrl.text.trim();
      String label = r.labelCtrl.text.trim();
      if (label.isEmpty) {
        final parts = [size, colour, ram, storage, portion].where((e) => e.isNotEmpty).toList();
        label = parts.join(' / ');
      }
      if (label.isEmpty) continue;
      final vp = double.tryParse(r.priceCtrl.text.trim()) ?? fallbackPrice;
      final mrpV = double.tryParse(r.mrpCtrl.text.trim()) ?? fallbackMrp;
      final st = int.tryParse(r.stockCtrl.text.trim()) ?? 0;
      list.add({
        if (r.id.isNotEmpty) 'id': r.id,
        'label': label,
        if (size.isNotEmpty) 'size': size,
        if (colour.isNotEmpty) 'colour': colour,
        if (ram.isNotEmpty) 'ram': ram,
        if (storage.isNotEmpty) 'storage': storage,
        if (portion.isNotEmpty) 'portion': portion,
        'vendor_price': vp,
        if (mrpV != null && mrpV > 0) 'mrp': mrpV,
        if (r.imageUrl.trim().isNotEmpty) 'image_url': r.imageUrl.trim(),
        'stock_quantity': st,
        'in_stock': st > 0,
      });
    }
    return list;
  }

  Future<void> _submit() async {
    final isHi = widget.state.isHindi;
    final nameEn = _nameEnCtrl.text.trim();
    final nameHi = _nameHiCtrl.text.trim();
    final unit = _unitCtrl.text.trim();
    double? price = double.tryParse(_priceCtrl.text.trim());
    final mrpText = _mrpCtrl.text.trim();
    final double? mrp = mrpText.isEmpty ? null : double.tryParse(mrpText);
    int? stock = int.tryParse(_stockCtrl.text.trim());

    final variantsPayloadPreview = _buildVariantsPayload(price ?? 0, mrp);
    if ((price == null || price <= 0) && variantsPayloadPreview.isNotEmpty) {
      final minVp = variantsPayloadPreview
          .map((v) => (v['vendor_price'] as num?)?.toDouble() ?? 0.0)
          .where((p) => p > 0)
          .fold<double>(double.infinity, (a, b) => a < b ? a : b);
      if (minVp.isFinite && minVp > 0) price = minVp;
    }
    if ((stock == null) && variantsPayloadPreview.isNotEmpty) {
      stock = variantsPayloadPreview.fold<int>(0, (sum, v) => sum + ((v['stock_quantity'] as num?)?.toInt() ?? 0));
    }

    if (nameEn.isEmpty && nameHi.isEmpty) {
      _showErr(isHi ? 'अंग्रेज़ी या हिंदी में से कम से कम एक नाम दर्ज करें' : 'Please enter product name in English or Hindi');
      return;
    }
    if (unit.isEmpty) {
      _showErr(isHi ? 'कृपया सही मात्रा व इकाई (जैसे 500 g, 1 L, 1 piece) चुनें' : 'Please enter or select unit / pack size (e.g. 500 g, 1 L, 1 piece)');
      return;
    }
    if (price == null || price <= 0) {
      _showErr(isHi ? 'कृपया सही बिक्री मूल्य (₹) दर्ज करें' : 'Please enter a valid selling price');
      return;
    }
    if (mrpText.isNotEmpty && (mrp == null || mrp <= 0)) {
      _showErr(isHi ? 'MRP संख्या सही नहीं है' : 'Please enter a valid numeric MRP or leave blank');
      return;
    }
    if (mrp != null && price > mrp) {
      _showErr(
        isHi
            ? 'बिक्री मूल्य छपी MRP (₹${mrp.toStringAsFixed(0)}) से ज़्यादा नहीं हो सकता'
            : 'Selling price cannot exceed MRP (₹${mrp.toStringAsFixed(0)})',
      );
      return;
    }
    if (stock == null || stock < 0) {
      _showErr(isHi ? 'कृपया स्टॉक मात्रा (0 या उससे ज़्यादा) दर्ज करें' : 'Please enter actual stock quantity (0 or more)');
      return;
    }
    for (final v in variantsPayloadPreview) {
      final vp = (v['vendor_price'] as num?)?.toDouble() ?? 0;
      final vm = (v['mrp'] as num?)?.toDouble();
      if (vp <= 0 || (vm != null && vp > vm)) {
        _showErr(isHi ? 'हर विकल्प (Variant) का मूल्य सही और MRP के भीतर होना चाहिए' : 'Every variant price must be > 0 and within its MRP');
        return;
      }
    }
    if (_isUploadingPhoto) {
      _showErr(isHi ? 'फ़ोटो अपलोड पूरा होने की प्रतीक्षा करें' : 'Please wait for photo upload to finish');
      return;
    }

    final specsPayload = _buildSpecificationsPayload();
    final variantsPayload = _buildVariantsPayload(price, mrp);
    final int effectiveStock = variantsPayload.isNotEmpty
        ? variantsPayload.fold<int>(0, (sum, v) => sum + ((v['stock_quantity'] as num?)?.toInt() ?? 0))
        : stock;
    final cleanGallery = [
      if (_imageUrl.trim().isNotEmpty) _imageUrl.trim(),
      ..._galleryUrls.map((e) => e.trim()).where((e) => e.isNotEmpty && e != _imageUrl.trim()),
    ];

    setState(() => _isSaving = true);

    if (_editingProduct != null) {
      final updates = <String, dynamic>{
        'custom_name_en': nameEn.isNotEmpty ? nameEn : null,
        'custom_name_hi': nameHi.isNotEmpty ? nameHi : null,
        'category': _selectedCategory,
        'brand': _brandCtrl.text.trim(),
        'variant': _selectedVariant ?? unit,
        'sku_barcode': _skuCtrl.text.trim(),
        'unit': unit,
        'price': price,
        'vendor_price': price,
        'mrp': mrp,
        if (_imageUrl.trim().isNotEmpty) 'image_url': _imageUrl.trim(),
        'gallery_urls': cleanGallery,
        'specifications': specsPayload,
        'variants': variantsPayload,
        if (_warrantyCtrl.text.trim().isNotEmpty) 'warranty_info': _warrantyCtrl.text.trim(),
        'requires_serial_tracking': _requiresSerialTracking,
        'stock_quantity': effectiveStock,
        'in_stock': effectiveStock > 0,
      };
      final res = await widget.state.updateFullProduct(_editingProduct!.id, updates);
      if (!mounted) return;
      setState(() => _isSaving = false);
      if (res['success'] == true) {
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(isHi ? 'प्रोडक्ट अपडेट हो गया' : 'Product updated successfully'),
            backgroundColor: GBColors.success,
          ),
        );
      } else {
        _showErr(res['error']?.toString() ?? 'Failed to update product');
      }
      return;
    }

    final isNewCustom = _selectedMaster == null;
    final payload = <String, dynamic>{
      if (_selectedMaster != null) 'global_product_id': _selectedMaster!['id'],
      if (nameEn.isNotEmpty) 'custom_name_en': nameEn,
      if (nameHi.isNotEmpty) 'custom_name_hi': nameHi,
      'category': _selectedCategory,
      if (_selectedMaster?['subcategory'] != null) 'subcategory': _selectedMaster!['subcategory'],
      if (_brandCtrl.text.trim().isNotEmpty) 'brand': _brandCtrl.text.trim(),
      'variant': _selectedVariant ?? unit,
      if (_skuCtrl.text.trim().isNotEmpty) 'sku_barcode': _skuCtrl.text.trim(),
      'unit': unit,
      'price': price,
      'vendor_price': price,
      if (mrp != null && mrp > 0) 'mrp': mrp,
      if (_imageUrl.trim().isNotEmpty) 'image_url': _imageUrl.trim(),
      if (cleanGallery.isNotEmpty) 'gallery_urls': cleanGallery,
      if (specsPayload.isNotEmpty) 'specifications': specsPayload,
      if (variantsPayload.isNotEmpty) 'variants': variantsPayload,
      if (_warrantyCtrl.text.trim().isNotEmpty) 'warranty_info': _warrantyCtrl.text.trim(),
      'requires_serial_tracking': _requiresSerialTracking,
      'stock_quantity': effectiveStock,
      'in_stock': effectiveStock > 0,
      if (isNewCustom) 'is_new_product': true,
    };

    final res = await widget.state.addCustomProduct(payload);
    if (!mounted) return;
    setState(() => _isSaving = false);

    if (res['success'] == true) {
      _savedDraft.clear();
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isNewCustom
                ? (isHi
                    ? 'नया प्रोडक्ट एडमिन जांच के लिए भेजा गया (मंजूरी के बाद ग्राहकों को दिखेगा)'
                    : 'Submitted for Admin review — will go live to customers after approval')
                : GBLocalizations.of(context).tr('product_added_success'),
          ),
          backgroundColor: isNewCustom ? Colors.orange.shade800 : GBColors.success,
        ),
      );
    } else {
      _saveDraftQuietly();
      _showErr(res['error']?.toString() ?? 'Failed to save product (draft kept locally)');
    }
  }

  Future<void> _confirmDeleteEditingProduct() async {
    final prod = _editingProduct;
    if (prod == null) return;
    final isHi = widget.state.isHindi;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isHi ? 'प्रोडक्ट हटाएँ?' : 'Delete Product?'),
        content: Text(
          isHi
              ? 'क्या आप "${prod.nameHi}" को अपनी दुकान की लिस्ट से हटाना चाहते हैं?'
              : 'Remove "${prod.nameEn}" from your store inventory?',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(isHi ? 'नहीं' : 'Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: GBColors.error, foregroundColor: Colors.white),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(isHi ? 'हटाएँ' : 'Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _isSaving = true);
    final res = await widget.state.deleteProduct(prod.id);
    if (!mounted) return;
    setState(() => _isSaving = false);
    if (res['success'] == true) {
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(isHi ? 'प्रोडक्ट हटा दिया गया' : 'Product deleted from store'),
          backgroundColor: GBColors.success,
        ),
      );
    } else {
      _showErr(res['error']?.toString() ?? 'Delete failed');
    }
  }

  void _showErr(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: GBColors.error),
    );
  }

  Widget _buildCategoryDynamicFields(bool isHi, bool isDark) {
    final activeCat = _matchingCategoryRule();
    final returnHours = activeCat?.returnWindowHours ?? (_isFoodCat ? 2 : (_isBeautyCat ? 24 : 48));

    if (!_isFashionCat && !_isElectronicsCat && !_isFoodCat && !_isBeautyCat) {
      return const SizedBox.shrink();
    }

    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark ? GBColors.cardDark : Colors.grey.shade50,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: GBColors.primary.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.tune_rounded, size: 16, color: GBColors.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _isFoodCat
                      ? (isHi ? 'भोजन विवरण व एड-ऑन (Food Menu Details)' : 'Prepared Food Details & Add-ons')
                      : _isFashionCat
                          ? (isHi ? 'साइज, रंग और कपड़ा (Fashion / Footwear)' : 'Sizes, Colours & Material Details')
                          : _isElectronicsCat
                              ? (isHi ? 'तकनीकी विवरण, वॉरंटी और IMEI/सीरियल' : 'Technical Specs, Warranty & Serial Tracking')
                              : (isHi ? 'ब्यूटी और त्वचा/बाल विवरण' : 'Beauty & Care Specifications'),
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: GBColors.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(
                  '${returnHours}h ${isHi ? "वापसी" : "Return"}',
                  style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: GBColors.primary),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          if (_isFoodCat) ...[
            Wrap(
              spacing: 8,
              children: ['Veg', 'Non-Veg', 'Egg'].map((d) {
                final sel = _foodDietary == d;
                return ChoiceChip(
                  label: Text(d, style: const TextStyle(fontSize: 11.5)),
                  selected: sel,
                  onSelected: (_) => setState(() => _foodDietary = d),
                );
              }).toList(),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _prepMinsCtrl,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: isHi ? 'तैयारी समय (मिनट)' : 'Prep Time (mins)',
                      hintText: '20',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _allergensCtrl,
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: isHi ? 'एलर्जी / मसाला नोट' : 'Allergens / Notes',
                      hintText: 'Dairy, Peanuts',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(isHi ? 'एड-ऑन (जैसे एक्स्ट्रा पनीर/रोटी)' : 'Food Add-ons (Optional)',
                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                TextButton.icon(
                  onPressed: () => setState(() => _addonRows.add(_AddonDraftRow())),
                  icon: const Icon(Icons.add, size: 15),
                  label: Text(isHi ? 'जोड़ें' : 'Add', style: const TextStyle(fontSize: 11.5)),
                ),
              ],
            ),
            for (int i = 0; i < _addonRows.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: _addonRows[i].nameCtrl,
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: isHi ? 'एड-ऑन नाम' : 'Add-on name',
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: TextField(
                        controller: _addonRows[i].priceCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: InputDecoration(
                          isDense: true,
                          prefixText: '₹ ',
                          hintText: '30',
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, size: 16, color: Colors.red),
                      onPressed: () => setState(() {
                        _addonRows[i].dispose();
                        _addonRows.removeAt(i);
                      }),
                    ),
                  ],
                ),
              ),
          ],

          if (_isFashionCat) ...[
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _fabricCtrl,
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: isHi ? 'कपड़ा / मटेरियल' : 'Fabric / Material',
                      hintText: '100% Cotton / Mesh',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _fitCtrl,
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: isHi ? 'फिट / उपयोग' : 'Fit / Occasion',
                      hintText: 'Regular / Casual',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
          ],

          if (_isElectronicsCat) ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                SizedBox(
                  width: 145,
                  child: TextField(
                    controller: _ramCtrl,
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: 'RAM / Memory',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                  ),
                ),
                SizedBox(
                  width: 145,
                  child: TextField(
                    controller: _storageCtrl,
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: 'Storage / Capacity',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                  ),
                ),
                SizedBox(
                  width: 145,
                  child: TextField(
                    controller: _processorCtrl,
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: isHi ? 'प्रोसेसर / मॉडल' : 'Processor / Model',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                  ),
                ),
                SizedBox(
                  width: 145,
                  child: TextField(
                    controller: _screenCtrl,
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: isHi ? 'स्क्रीन / क्षमता' : 'Display / Capacity',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                  ),
                ),
                SizedBox(
                  width: 145,
                  child: TextField(
                    controller: _batteryCtrl,
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: isHi ? 'बैटरी (mAh)' : 'Battery',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                  ),
                ),
                SizedBox(
                  width: 145,
                  child: TextField(
                    controller: _wattageCtrl,
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: isHi ? 'वॉटेज / पावर' : 'Wattage / Connector',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _boxContentsCtrl,
              decoration: InputDecoration(
                isDense: true,
                labelText: isHi ? 'डिब्बे में शामिल सामान' : 'In the Box',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _warrantyCtrl,
              decoration: InputDecoration(
                isDense: true,
                labelText: isHi ? 'ब्रांड वॉरंटी विवरण' : 'Brand Warranty Summary',
                hintText: 'e.g. 1 Year Manufacturer Warranty',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(
                isHi ? 'पैकिंग के समय IMEI / सीरियल नंबर दर्ज करना आवश्यक है' : 'Capture IMEI / Serial Number during Order Packing',
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
              value: _requiresSerialTracking,
              onChanged: (v) => setState(() => _requiresSerialTracking = v),
            ),
          ],

          if (_isBeautyCat)
            TextField(
              controller: _skinTypeCtrl,
              decoration: InputDecoration(
                isDense: true,
                labelText: isHi ? 'त्वचा / बालों का प्रकार व सामग्री' : 'Skin / Hair Type & Ingredients',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),

          if (_isFashionCat || _isElectronicsCat || _isFoodCat) ...[
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  _isFoodCat
                      ? (isHi ? 'प्लेट / पोर्शन विकल्प' : 'Portion Variants (Half / Full)')
                      : (isHi ? 'वेरिएंट व अलग स्टॉक (Size / RAM / Colour)' : 'Variants & Per-Option Stock'),
                  style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                ),
                TextButton.icon(
                  onPressed: () {
                    setState(() {
                      _variantRows.add(_VariantDraftRow(
                        price: _priceCtrl.text.trim(),
                        mrp: _mrpCtrl.text.trim(),
                        stock: '5',
                      ));
                    });
                  },
                  icon: const Icon(Icons.add_box_outlined, size: 15),
                  label: Text(isHi ? 'वेरिएंट जोड़ें' : '+ Variant', style: const TextStyle(fontSize: 11.5)),
                ),
              ],
            ),
            for (int i = 0; i < _variantRows.length; i++)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Theme.of(context).cardColor,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.grey.shade300),
                ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        if (_isFashionCat) ...[
                          Expanded(
                            child: TextField(
                              controller: _variantRows[i].sizeCtrl,
                              decoration: InputDecoration(
                                isDense: true,
                                labelText: isHi ? 'साइज' : 'Size (M/9)',
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: TextField(
                              controller: _variantRows[i].colourCtrl,
                              decoration: InputDecoration(
                                isDense: true,
                                labelText: isHi ? 'रंग' : 'Colour',
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                              ),
                            ),
                          ),
                        ] else if (_isElectronicsCat) ...[
                          Expanded(
                            child: TextField(
                              controller: _variantRows[i].ramCtrl,
                              decoration: InputDecoration(
                                isDense: true,
                                labelText: 'RAM/Spec',
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: TextField(
                              controller: _variantRows[i].storageCtrl,
                              decoration: InputDecoration(
                                isDense: true,
                                labelText: 'Storage',
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                              ),
                            ),
                          ),
                        ] else ...[
                          Expanded(
                            child: TextField(
                              controller: _variantRows[i].portionCtrl,
                              decoration: InputDecoration(
                                isDense: true,
                                labelText: isHi ? 'पोर्शन (Half/Full)' : 'Portion',
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                              ),
                            ),
                          ),
                        ],
                        IconButton(
                          icon: const Icon(Icons.delete_outline, size: 18, color: Colors.red),
                          onPressed: () => setState(() {
                            _variantRows[i].dispose();
                            _variantRows.removeAt(i);
                          }),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _variantRows[i].priceCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: InputDecoration(
                              isDense: true,
                              prefixText: '₹',
                              labelText: isHi ? 'मूल्य' : 'Price',
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: TextField(
                            controller: _variantRows[i].mrpCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: InputDecoration(
                              isDense: true,
                              prefixText: '₹',
                              labelText: 'MRP',
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: TextField(
                            controller: _variantRows[i].stockCtrl,
                            keyboardType: TextInputType.number,
                            decoration: InputDecoration(
                              isDense: true,
                              labelText: isHi ? 'स्टॉक' : 'Stock',
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        if (_variantRows[i].imageUrl.trim().isNotEmpty) ...[
                          ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: GBProductImage(
                              imageUrl: _variantRows[i].imageUrl.trim(),
                              width: 32,
                              height: 32,
                              fit: BoxFit.cover,
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: _isUploadingPhoto
                              ? null
                              : () => _pickAndUploadPhoto(ImageSource.gallery, variantIndex: i),
                          icon: const Icon(Icons.photo_library_outlined, size: 14),
                          label: Text(
                            _variantRows[i].imageUrl.trim().isNotEmpty
                                ? (isHi ? 'फोटो बदलें' : 'Change Photo')
                                : (isHi ? '+ वेरिएंट फोटो' : '+ Variant Photo'),
                            style: const TextStyle(fontSize: 11),
                          ),
                        ),
                        if (_variantRows[i].imageUrl.trim().isNotEmpty)
                          IconButton(
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                            icon: const Icon(Icons.close, size: 15, color: Colors.grey),
                            onPressed: () => setState(() => _variantRows[i].imageUrl = ''),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final categories = _categoryOptions();
    if (!categories.any((c) => c['id'] == _selectedCategory) && categories.isNotEmpty) {
      _selectedCategory = categories.first['id']!;
    }
    final priceVal = double.tryParse(_priceCtrl.text.trim()) ?? 0;
    final mrpVal = double.tryParse(_mrpCtrl.text.trim());
    final activeCatRule = _matchingCategoryRule();
    final pricingPreview = computeVendorPricingPreview(
      priceVal,
      mrpVal,
      category: _selectedCategory,
      markupPct: activeCatRule?.markupPct,
      maxMarkupAmount: activeCatRule?.maxMarkupAmount,
    );
    final recentProducts = widget.state.myProducts.take(5).toList();

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.92),
        decoration: BoxDecoration(
          color: Theme.of(context).scaffoldBackgroundColor,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Center(
                  child: Container(
                    width: 42,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(
                      color: Colors.grey.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _editingProduct != null
                            ? (isHi ? 'प्रोडक्ट विवरण बदलें' : 'Edit Product')
                            : (_selectedMaster != null
                                ? (isHi ? 'कैटलॉग प्रोडक्ट जोड़ें' : 'Add Catalog Product')
                                : (_customMode
                                    ? (isHi ? 'नया प्रोडक्ट जोड़ें' : 'Add New Product')
                                    : (isHi ? 'दुकान में प्रोडक्ट जोड़ें' : 'Add Product to Store'))),
                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                      ),
                    ),
                    if ((_selectedMaster != null || _customMode) && _editingProduct == null)
                      TextButton.icon(
                        onPressed: () {
                          setState(() {
                            _selectedMaster = null;
                            _customMode = false;
                            _duplicateBanner = null;
                            _imageUrl = '';
                            _localPreviewBytes = null;
                          });
                        },
                        icon: const Icon(Icons.arrow_back, size: 16),
                        label: Text(isHi ? 'पीछे' : 'Back'),
                      ),
                  ],
                ),

                // TOP IMMEDIATELY VISIBLE SHORTCUTS (only in Add mode)
                if (_editingProduct == null) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _ActionShortcutChip(
                        icon: Icons.search,
                        label: isHi ? 'कैटलॉग खोजें' : 'Search Catalog',
                        active: _selectedMaster == null && !_customMode,
                        onTap: () {
                          setState(() {
                            _selectedMaster = null;
                            _customMode = false;
                          });
                          _searchFocus.requestFocus();
                        },
                      ),
                      _ActionShortcutChip(
                        icon: Icons.qr_code_scanner,
                        label: isHi ? 'बारकोड स्कैन' : 'Scan Barcode',
                        onTap: _openBarcodeScanner,
                      ),
                      _ActionShortcutChip(
                        icon: Icons.camera_alt_outlined,
                        label: isHi ? 'कैमरा फोटो' : 'Take Photo',
                        onTap: () => _pickAndUploadPhoto(ImageSource.camera, enterCustomIfSearch: true),
                      ),
                      _ActionShortcutChip(
                        icon: Icons.photo_library_outlined,
                        label: isHi ? 'गैलरी फोटो' : 'Upload Gallery',
                        onTap: () => _pickAndUploadPhoto(ImageSource.gallery, enterCustomIfSearch: true),
                      ),
                      _ActionShortcutChip(
                        icon: Icons.mic_none_rounded,
                        label: isHi ? 'बोलकर खोजें' : 'Voice Search',
                        onTap: _openVoiceSearch,
                      ),
                      _ActionShortcutChip(
                        icon: Icons.edit_note_rounded,
                        label: isHi ? 'नया जोड़ें' : 'Add Manually',
                        active: _customMode && _selectedMaster == null,
                        onTap: () => _enterCustomProductMode(_catalogSearchCtrl.text),
                      ),
                      if (recentProducts.isNotEmpty)
                        _ActionShortcutChip(
                          icon: Icons.history_rounded,
                          label: isHi ? 'हाल के (${recentProducts.length})' : 'Recently Added (${recentProducts.length})',
                          active: _recentExpanded,
                          onTap: () => setState(() => _recentExpanded = !_recentExpanded),
                        ),
                    ],
                  ),
                ],

                if (_savedDraft.hasAny && _editingProduct == null && _selectedMaster == null && !_customMode) ...[
                  const SizedBox(height: 10),
                  InkWell(
                    onTap: _restoreDraft,
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: Colors.amber.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.amber.shade700.withValues(alpha: 0.4)),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.restore_rounded, color: Colors.amber.shade900, size: 18),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              isHi ? 'पिछला अधूरा ड्राफ्ट वापस लाएँ' : 'Resume unsaved offline product draft',
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.amber.shade900),
                            ),
                          ),
                          const Icon(Icons.chevron_right, size: 18),
                        ],
                      ),
                    ),
                  ),
                ],

                if (_recentExpanded && recentProducts.isNotEmpty && _editingProduct == null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: isDark ? GBColors.cardDark : Colors.grey.shade50,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: isDark ? GBColors.borderDark : Colors.grey.shade200),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isHi ? 'दुकान के हाल के प्रोडक्ट (टैप करके बदलें)' : 'Recent Store Products (Tap to Edit)',
                          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: Colors.grey),
                        ),
                        const SizedBox(height: 6),
                        ...recentProducts.map((p) => ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              leading: GBProductImage(
                                imageUrl: p.thumbnailUrl ?? p.imageUrl,
                                width: 38,
                                height: 38,
                                borderRadius: 6,
                              ),
                              title: Text(p.getLocalizedName(isHi), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                              subtitle: Text('₹${p.price.toStringAsFixed(0)} / ${p.unit} • ${isHi ? "स्टॉक" : "Stock"}: ${p.stockQuantity}', style: const TextStyle(fontSize: 11)),
                              trailing: const Icon(Icons.edit_outlined, size: 17, color: GBColors.primary),
                              onTap: () {
                                setState(() => _recentExpanded = false);
                                _loadEditingProduct(p);
                              },
                            )),
                      ],
                    ),
                  ),
                ],

                if (_duplicateBanner != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.blue.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.blue.shade600.withValues(alpha: 0.35)),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.info_outline, color: Colors.blue.shade700, size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _duplicateBanner!,
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.blue.shade900),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                const SizedBox(height: 10),

                // STEP A: MASTER CATALOG SEARCH
                if (_editingProduct == null && _selectedMaster == null && !_customMode) ...[
                  TextField(
                    controller: _catalogSearchCtrl,
                    focusNode: _searchFocus,
                    onChanged: _onSearchChanged,
                    decoration: InputDecoration(
                      hintText: isHi
                          ? 'लिखें या बोलें: आलू, aalu, mirch, tel, Maggi, 8901...'
                          : 'Search onion, aalu, mirchi, tel, Colgate, barcode...',
                      prefixIcon: const Icon(Icons.search, color: GBColors.primary),
                      suffixIcon: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_catalogSearchCtrl.text.isNotEmpty)
                            IconButton(
                              icon: const Icon(Icons.clear, size: 18),
                              onPressed: () {
                                _catalogSearchCtrl.clear();
                                _runSearch('');
                              },
                            ),
                          IconButton(
                            tooltip: isHi ? 'बोलकर खोजें' : 'Voice Search',
                            icon: const Icon(Icons.mic_none_rounded, color: GBColors.primary),
                            onPressed: _openVoiceSearch,
                          ),
                          IconButton(
                            tooltip: isHi ? 'बारकोड स्कैन' : 'Scan Barcode',
                            icon: const Icon(Icons.qr_code_scanner, color: GBColors.primary),
                            onPressed: _openBarcodeScanner,
                          ),
                        ],
                      ),
                      filled: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (_isSearching)
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.all(14),
                        child: CircularProgressIndicator(strokeWidth: 2, color: GBColors.primary),
                      ),
                    )
                  else if (_suggestions.isNotEmpty) ...[
                    Text(
                      isHi ? 'मास्टर कैटलॉग मैच (टैप करके चुनें)' : 'Catalog Matches (Tap to select)',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.grey),
                    ),
                    const SizedBox(height: 8),
                    ..._suggestions.map((item) => InkWell(
                          onTap: () => _applyMasterItem(item),
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: isDark ? GBColors.cardDark : Colors.white,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: isDark ? GBColors.borderDark : Colors.grey.shade200),
                            ),
                            child: Row(
                              children: [
                                GBProductImage(
                                  imageUrl: (item['thumbnail_url'] ?? item['image_url'] ?? '').toString(),
                                  width: 48,
                                  height: 48,
                                  borderRadius: 8,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        isHi
                                            ? (item['name_hi'] ?? item['name_en'] ?? '').toString()
                                            : (item['name_en'] ?? '').toString(),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        [
                                          if ((item['brand'] ?? '').toString().trim().isNotEmpty) item['brand'],
                                          item['category'],
                                          if ((item['brand'] ?? '').toString().trim().isNotEmpty &&
                                              (item['default_unit'] ?? '').toString().isNotEmpty)
                                            item['default_unit'],
                                        ].where((e) => e != null && e.toString().isNotEmpty).join(' • '),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 11, color: Colors.grey),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 6),
                                const Icon(Icons.add_circle_outline, color: GBColors.primary, size: 22),
                              ],
                            ),
                          ),
                        )),
                  ] else ...[
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: isDark ? GBColors.cardDark : Colors.grey.shade50,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: isDark ? GBColors.borderDark : Colors.grey.shade200),
                      ),
                      child: Column(
                        children: [
                          Text(
                            isHi ? 'कैटलॉग में यह प्रोडक्ट नहीं मिला।' : 'No matching catalog item found.',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 8),
                          ElevatedButton.icon(
                            onPressed: () => _enterCustomProductMode(_catalogSearchCtrl.text),
                            icon: const Icon(Icons.add),
                            label: Text(isHi ? 'नया कस्टम प्रोडक्ट जोड़ें' : 'Add Custom Product'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],

                // STEP B: PRODUCT FORM (Master Selected / Custom Add / Edit Mode)
                if (_editingProduct != null || _selectedMaster != null || _customMode) ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: isDark ? GBColors.cardDark : Colors.grey.shade50,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: isDark ? GBColors.borderDark : Colors.grey.shade200),
                    ),
                    child: Row(
                      children: [
                        if (_localPreviewBytes != null)
                          ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Image.memory(_localPreviewBytes!, width: 88, height: 88, fit: BoxFit.contain),
                          )
                        else
                          GBProductImage(
                            imageUrl: _imageUrl,
                            width: 88,
                            height: 88,
                            borderRadius: 10,
                            showMissingLabel: true,
                          ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (_selectedMaster != null)
                                Container(
                                  margin: const EdgeInsets.only(bottom: 4),
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: GBColors.success.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    isHi ? 'सत्यापित कैटलॉग फोटो' : 'Verified Catalog Photo',
                                    style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: GBColors.success),
                                  ),
                                ),
                              Text(
                                _isUploadingPhoto
                                    ? (isHi ? 'फ़ोटो अपलोड और क्रॉप हो रही है...' : 'Optimizing & uploading photo...')
                                    : (_imageUrl.isNotEmpty
                                        ? (isHi ? 'प्रोडक्ट फोटो तैयार है' : 'Product photo ready')
                                        : (isHi ? 'असली फोटो डालें (क्रॉप/रोटेट विकल्प सहित)' : 'Upload photo (with Crop & Rotate)')),
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                children: [
                                  OutlinedButton.icon(
                                    onPressed: _isUploadingPhoto ? null : () => _pickAndUploadPhoto(ImageSource.camera),
                                    icon: const Icon(Icons.camera_alt_outlined, size: 15),
                                    label: Text(isHi ? 'कैमरा' : 'Camera', style: const TextStyle(fontSize: 11)),
                                    style: OutlinedButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                      minimumSize: Size.zero,
                                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                    ),
                                  ),
                                  OutlinedButton.icon(
                                    onPressed: _isUploadingPhoto ? null : () => _pickAndUploadPhoto(ImageSource.gallery),
                                    icon: const Icon(Icons.photo_library_outlined, size: 15),
                                    label: Text(isHi ? 'गैलरी' : 'Gallery', style: const TextStyle(fontSize: 11)),
                                    style: OutlinedButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                      minimumSize: Size.zero,
                                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                    ),
                                  ),
                                  if (_imageUrl.trim().isNotEmpty)
                                    OutlinedButton.icon(
                                      onPressed: _isUploadingPhoto ? null : () => _pickAndUploadPhoto(ImageSource.gallery, asExtraGallery: true),
                                      icon: const Icon(Icons.add_photo_alternate_outlined, size: 15),
                                      label: Text(isHi ? '+ अतिरिक्त फोटो' : '+ More Photo', style: const TextStyle(fontSize: 11)),
                                      style: OutlinedButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                        minimumSize: Size.zero,
                                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                      ),
                                    ),
                                ],
                              ),
                              if (_galleryUrls.isNotEmpty) ...[
                                const SizedBox(height: 8),
                                SizedBox(
                                  height: 46,
                                  child: ListView.separated(
                                    scrollDirection: Axis.horizontal,
                                    itemCount: _galleryUrls.length,
                                    separatorBuilder: (_, __) => const SizedBox(width: 6),
                                    itemBuilder: (_, idx) {
                                      final u = _galleryUrls[idx];
                                      return Stack(
                                        clipBehavior: Clip.none,
                                        children: [
                                          GBProductImage(imageUrl: u, width: 46, height: 46, borderRadius: 6),
                                          Positioned(
                                            top: -4,
                                            right: -4,
                                            child: GestureDetector(
                                              onTap: () => setState(() => _galleryUrls.removeAt(idx)),
                                              child: Container(
                                                padding: const EdgeInsets.all(2),
                                                decoration: const BoxDecoration(color: Colors.red, shape: BoxShape.circle),
                                                child: const Icon(Icons.close, size: 11, color: Colors.white),
                                              ),
                                            ),
                                          ),
                                        ],
                                      );
                                    },
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          isHi ? 'अंग्रेज़ी या हिंदी में से कोई एक नाम लिखें' : 'Enter either English OR Hindi name',
                          style: const TextStyle(fontSize: 11.5, color: Colors.grey, fontWeight: FontWeight.w600),
                        ),
                      ),
                      if (_selectedMaster == null)
                        TextButton.icon(
                          onPressed: _isTranslating ? null : () => _triggerAutoTranslate(),
                          icon: _isTranslating
                              ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(Icons.translate_rounded, size: 15),
                          label: Text(isHi ? 'ऑटो अनुवाद' : 'Auto Translate', style: const TextStyle(fontSize: 11.5)),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  TextField(
                    controller: _nameEnCtrl,
                    readOnly: _selectedMaster != null,
                    onChanged: (v) {
                      _manualEnEdited = v.trim().isNotEmpty;
                      if (_selectedMaster == null) _scheduleAutoTranslate(v, 'en');
                    },
                    decoration: InputDecoration(
                      labelText: isHi ? 'प्रोडक्ट का नाम (English)' : 'Product Name (English)',
                      hintText: isHi ? 'जैसे: Mustard Oil' : 'e.g. Mustard Oil',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _nameHiCtrl,
                    readOnly: _selectedMaster != null,
                    onChanged: (v) {
                      _manualHiEdited = v.trim().isNotEmpty;
                      if (_selectedMaster == null) _scheduleAutoTranslate(v, 'hi');
                    },
                    decoration: InputDecoration(
                      labelText: isHi ? 'प्रोडक्ट का नाम (हिंदी)' : 'Product Name (Hindi)',
                      hintText: isHi ? 'जैसे: सरसों का तेल' : 'e.g. सरसों का तेल',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                  const SizedBox(height: 10),

                  DropdownButtonFormField<String>(
                    initialValue: _selectedCategory,
                    decoration: InputDecoration(
                      labelText: isHi ? 'श्रेणी *' : 'Category *',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    items: categories
                        .map((c) => DropdownMenuItem(
                              value: c['id'],
                              child: Text(isHi ? c['name_hi']! : c['name_en']!),
                            ))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => _selectedCategory = v);
                    },
                  ),
                  const SizedBox(height: 12),

                  // Pack Size / Measurement Unit (no forced default weight for generic items)
                  Text(
                    isHi ? 'मात्रा / पैक साइज (Unit) *' : 'Quantity / Measurement Unit *',
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 6),
                  if (_permittedVariants.length > 1) ...[
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: _permittedVariants.map((v) {
                        final selected = _selectedVariant == v || _unitCtrl.text.trim() == v;
                        return ChoiceChip(
                          label: Text(v, style: const TextStyle(fontSize: 12)),
                          selected: selected,
                          selectedColor: GBColors.primary.withValues(alpha: 0.18),
                          onSelected: (_) {
                            setState(() {
                              _selectedVariant = v;
                              _unitCtrl.text = v;
                            });
                          },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 8),
                  ] else ...[
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: _quickPresetPacks.map((pack) {
                          final sel = _unitCtrl.text.trim() == pack;
                          return Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              label: Text(pack, style: const TextStyle(fontSize: 11.5)),
                              selected: sel,
                              onSelected: (_) => setState(() {
                                _selectedVariant = pack;
                                _unitCtrl.text = pack;
                              }),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],

                  Row(
                    children: [
                      SizedBox(
                        width: 92,
                        child: TextField(
                          controller: _unitQtyCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          onChanged: (_) => _syncCombinedUnit(),
                          decoration: InputDecoration(
                            labelText: isHi ? 'मात्रा' : 'Qty',
                            hintText: '500',
                            isDense: true,
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: _selectedUnitType,
                          isDense: true,
                          decoration: InputDecoration(
                            labelText: isHi ? 'इकाई' : 'Type',
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          items: _unitTypes.map((u) => DropdownMenuItem(value: u, child: Text(u))).toList(),
                          onChanged: (v) {
                            if (v != null) {
                              setState(() => _selectedUnitType = v);
                              _syncCombinedUnit();
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _unitCtrl,
                          decoration: InputDecoration(
                            labelText: isHi ? 'अंतिम यूनिट *' : 'Final Unit *',
                            hintText: 'e.g. 500 g',
                            isDense: true,
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),

                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _brandCtrl,
                          readOnly: _selectedMaster != null && _brandCtrl.text.isNotEmpty,
                          decoration: InputDecoration(
                            labelText: isHi ? 'ब्रांड (वैकल्पिक)' : 'Brand (Optional)',
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: _skuCtrl,
                          decoration: InputDecoration(
                            labelText: isHi ? 'बारकोड / SKU' : 'Barcode / SKU',
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                            suffixIcon: IconButton(
                              icon: const Icon(Icons.qr_code_scanner, size: 18, color: GBColors.primary),
                              onPressed: _openBarcodeScanner,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),

                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _priceCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: InputDecoration(
                            labelText: isHi ? 'बिक्री मूल्य (₹) *' : 'Selling Price (₹) *',
                            prefixText: '₹ ',
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: _mrpCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: InputDecoration(
                            labelText: isHi ? 'MRP (वैकल्पिक ₹)' : 'MRP (Optional ₹)',
                            prefixText: '₹ ',
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                      ),
                    ],
                  ),

                  // LIVE PRICING RULE & CUSTOMER PRICE PREVIEW
                  if (priceVal > 0) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: (pricingPreview.valid ? GBColors.primary : GBColors.error).withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: (pricingPreview.valid ? GBColors.primary : GBColors.error).withValues(alpha: 0.35),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                isHi ? 'आपको मिलेगा: ₹${_fmtNum(pricingPreview.vendorPrice)}' : 'You Receive: ₹${_fmtNum(pricingPreview.vendorPrice)}',
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                              ),
                              Text(
                                isHi ? 'ग्राहक मूल्य: ₹${_fmtNum(pricingPreview.customerPrice)}' : 'Customer Sees: ₹${_fmtNum(pricingPreview.customerPrice)}',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: pricingPreview.valid ? GBColors.primary : GBColors.error,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 3),
                          Text(
                            isHi ? pricingPreview.ruleLabelHi : pricingPreview.ruleLabelEn,
                            style: TextStyle(
                              fontSize: 11,
                              color: pricingPreview.valid ? Colors.grey.shade700 : GBColors.error,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _stockCtrl,
                          keyboardType: TextInputType.number,
                          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                          decoration: InputDecoration(
                            labelText: isHi ? 'स्टॉक मात्रा *' : 'Stock Quantity *',
                            hintText: isHi ? 'दुकान में उपलब्ध संख्या लिखें' : 'Enter actual count in store',
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      for (final q in const [5, 10, 20, 50])
                        Padding(
                          padding: const EdgeInsets.only(left: 4),
                          child: ActionChip(
                            label: Text('$q', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                            onPressed: () => setState(() => _stockCtrl.text = '$q'),
                          ),
                        ),
                    ],
                  ),

                  _buildCategoryDynamicFields(isHi, isDark),

                  if (_selectedMaster == null && _editingProduct == null) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.amber.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.amber.shade700.withValues(alpha: 0.3)),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.verified_user_outlined, size: 18, color: Colors.amber.shade900),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              isHi
                                  ? 'नया कस्टम प्रोडक्ट एडमिन की जांच के बाद ग्राहकों को दिखेगा।'
                                  : 'New custom products go through quick Admin verification before appearing to customers.',
                              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.amber.shade900),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  const SizedBox(height: 16),
                  GBPrimaryButton(
                    label: _editingProduct != null
                        ? (isHi ? 'बदलाव सुरक्षित करें' : 'Save Changes')
                        : (_selectedMaster != null
                            ? loc.tr('add_to_my_store')
                            : (isHi ? 'प्रोडक्ट सहेजें' : 'Submit Product')),
                    isLoading: _isSaving,
                    onPressed: _isSaving ? null : _submit,
                  ),
                  if (_editingProduct != null) ...[
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: GBColors.error,
                          side: const BorderSide(color: GBColors.error),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        onPressed: _isSaving ? null : _confirmDeleteEditingProduct,
                        icon: const Icon(Icons.delete_outline, size: 18),
                        label: Text(isHi ? 'दुकान से हटाएँ' : 'Remove Product from Store'),
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ActionShortcutChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  const _ActionShortcutChip({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: active ? GBColors.primary : GBColors.primary.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: GBColors.primary.withValues(alpha: active ? 1 : 0.35)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: active ? Colors.white : GBColors.primary),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: active ? Colors.white : GBColors.primary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
