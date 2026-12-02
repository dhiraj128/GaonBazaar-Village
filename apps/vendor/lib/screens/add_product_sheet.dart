import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:image_picker/image_picker.dart';
import 'package:localization/localization.dart';
import '../state/vendor_state.dart';

const List<Map<String, String>> _fallbackVendorCategories = [
  {'id': 'Grocery', 'name_en': 'Grocery & Ration', 'name_hi': 'किराना व राशन'},
  {'id': 'Vegetables', 'name_en': 'Fresh Vegetables', 'name_hi': 'ताज़ी सब्ज़ी'},
  {'id': 'Fruits', 'name_en': 'Fresh Fruits', 'name_hi': 'ताज़े फल'},
  {'id': 'Dairy', 'name_en': 'Dairy & Milk', 'name_hi': 'दूध व डेयरी'},
  {'id': 'Snacks', 'name_en': 'Food & Snacks', 'name_hi': 'नाश्ता व स्नैक्स'},
  {'id': 'Pooja', 'name_en': 'Puja & Religious Items', 'name_hi': 'पूजा सामग्री'},
  {'id': 'Electrical', 'name_en': 'Electronics & Electrical', 'name_hi': 'इलेक्ट्रॉनिक्स व बिजली'},
  {'id': 'MobileAccessories', 'name_en': 'Mobile Accessories', 'name_hi': 'मोबाइल एक्सेसरीज़'},
  {'id': 'PersonalCare', 'name_en': 'Personal Care', 'name_hi': 'पर्सनल केयर'},
  {'id': 'Cleaning', 'name_en': 'Cleaning Products', 'name_hi': 'सफ़ाई सामग्री'},
  {'id': 'Household', 'name_en': 'Household Essentials', 'name_hi': 'घरेलू सामान'},
  {'id': 'Kitchen', 'name_en': 'Home & Kitchen', 'name_hi': 'घर व रसोई'},
  {'id': 'Stationery', 'name_en': 'Stationery & School Supplies', 'name_hi': 'स्टेशनरी व पढ़ाई'},
];

/// Unified bottom sheet for selecting from Master Catalog (with auto-loaded image, brand, SKU,
/// permitted variants) OR submitting an authentic custom new product proposal with photo upload.
Future<void> showVendorAddProductSheet(
  BuildContext context,
  VendorAppState state, {
  Map<String, dynamic>? initialCatalogItem,
  String? initialSearchQuery,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _VendorAddProductSheet(
      state: state,
      initialCatalogItem: initialCatalogItem,
      initialSearchQuery: initialSearchQuery,
    ),
  );
}

class _VendorAddProductSheet extends StatefulWidget {
  final VendorAppState state;
  final Map<String, dynamic>? initialCatalogItem;
  final String? initialSearchQuery;

  const _VendorAddProductSheet({
    required this.state,
    this.initialCatalogItem,
    this.initialSearchQuery,
  });

  @override
  State<_VendorAddProductSheet> createState() => _VendorAddProductSheetState();
}

class _VendorAddProductSheetState extends State<_VendorAddProductSheet> {
  final ImagePicker _picker = ImagePicker();
  final TextEditingController _catalogSearchCtrl = TextEditingController();
  final TextEditingController _nameEnCtrl = TextEditingController();
  final TextEditingController _nameHiCtrl = TextEditingController();
  final TextEditingController _brandCtrl = TextEditingController();
  final TextEditingController _skuCtrl = TextEditingController();
  final TextEditingController _unitCtrl = TextEditingController(text: '1 kg');
  final TextEditingController _priceCtrl = TextEditingController();
  final TextEditingController _mrpCtrl = TextEditingController();
  final TextEditingController _stockCtrl = TextEditingController(text: '25');

  Timer? _debounce;
  bool _isSearching = false;
  bool _isUploadingPhoto = false;
  bool _isSaving = false;
  bool _customMode = false;

  Map<String, dynamic>? _selectedMaster;
  List<Map<String, dynamic>> _suggestions = [];
  List<String> _permittedVariants = [];
  String? _selectedVariant;
  String _selectedCategory = 'Grocery';
  String _imageUrl = '';
  Uint8List? _localPreviewBytes;

  @override
  void initState() {
    super.initState();
    if (widget.state.categories.isEmpty) {
      widget.state.fetchCategories();
    }
    if (widget.initialCatalogItem != null) {
      _applyMasterItem(widget.initialCatalogItem!);
    } else if ((widget.initialSearchQuery ?? '').trim().isNotEmpty) {
      _catalogSearchCtrl.text = widget.initialSearchQuery!.trim();
      _runSearch(widget.initialSearchQuery!.trim());
    } else {
      _runSearch('');
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _catalogSearchCtrl.dispose();
    _nameEnCtrl.dispose();
    _nameHiCtrl.dispose();
    _brandCtrl.dispose();
    _skuCtrl.dispose();
    _unitCtrl.dispose();
    _priceCtrl.dispose();
    _mrpCtrl.dispose();
    _stockCtrl.dispose();
    super.dispose();
  }

  List<Map<String, String>> _categoryOptions() {
    if (widget.state.categories.isNotEmpty) {
      return widget.state.categories
          .map((c) => {'id': c.id, 'name_en': c.nameEn, 'name_hi': c.nameHi})
          .toList();
    }
    return _fallbackVendorCategories;
  }

  void _applyMasterItem(Map<String, dynamic> item) {
    final unit = (item['default_unit'] ?? item['unit'] ?? '1 kg').toString();
    final mrpVal = (item['suggested_mrp'] ?? item['suggested_price'] as num?)?.toDouble();
    final rawVariants = item['permitted_variants'];
    final List<String> variants = rawVariants is List
        ? rawVariants.map((e) => e.toString()).where((s) => s.isNotEmpty).toList()
        : [unit];

    setState(() {
      _selectedMaster = item;
      _customMode = false;
      _nameEnCtrl.text = (item['name_en'] ?? '').toString();
      _nameHiCtrl.text = (item['name_hi'] ?? '').toString();
      _brandCtrl.text = (item['brand'] ?? '').toString();
      _skuCtrl.text = (item['sku_barcode'] ?? '').toString();
      _selectedCategory = (item['category'] ?? 'Grocery').toString();
      _permittedVariants = variants;
      _selectedVariant = (item['variant'] ?? (variants.isNotEmpty ? variants.first : unit)).toString();
      _unitCtrl.text = _selectedVariant ?? unit;
      if (mrpVal != null && mrpVal > 0) {
        _mrpCtrl.text = mrpVal.toStringAsFixed(0);
        if (_priceCtrl.text.trim().isEmpty) {
          _priceCtrl.text = mrpVal.toStringAsFixed(0);
        }
      }
      _imageUrl = (item['image_url'] ?? '').toString();
      _localPreviewBytes = null;
    });
  }

  void _enterCustomProductMode([String? prefillQuery]) {
    final q = (prefillQuery ?? _catalogSearchCtrl.text).trim();
    setState(() {
      _selectedMaster = null;
      _customMode = true;
      _permittedVariants = [];
      _selectedVariant = null;
      _imageUrl = '';
      _localPreviewBytes = null;
      if (q.isNotEmpty && _nameEnCtrl.text.trim().isEmpty) {
        _nameEnCtrl.text = q;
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
      _suggestions = res.take(12).toList();
      _isSearching = false;
    });
  }

  Future<void> _pickAndUploadPhoto(ImageSource source) async {
    try {
      final XFile? file = await _picker.pickImage(
        source: source,
        maxWidth: 1200,
        maxHeight: 1200,
        imageQuality: 85,
      );
      if (file == null || !mounted) return;
      final bytes = await file.readAsBytes();
      setState(() {
        _localPreviewBytes = bytes;
        _isUploadingPhoto = true;
      });
      final upRes = await widget.state.uploadProductImage(bytes, file.name);
      if (!mounted) return;
      setState(() => _isUploadingPhoto = false);

      if (upRes.isSuccess && upRes.data != null) {
        setState(() {
          _imageUrl = (upRes.data!['image_url'] ?? '').toString();
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              widget.state.isHindi
                  ? 'उत्पाद फ़ोटो सफलतापूर्वक अपलोड हुई'
                  : 'Product photo uploaded successfully',
            ),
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
      if (mounted) {
        setState(() => _isUploadingPhoto = false);
      }
    }
  }

  Future<void> _submit() async {
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;
    final price = double.tryParse(_priceCtrl.text.trim()) ?? 0;
    final mrp = double.tryParse(_mrpCtrl.text.trim());
    final stock = int.tryParse(_stockCtrl.text.trim()) ?? 25;

    if (_nameEnCtrl.text.trim().isEmpty && _nameHiCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(isHi ? 'कृपया उत्पाद का नाम दर्ज करें' : 'Please enter product name'),
          backgroundColor: GBColors.error,
        ),
      );
      return;
    }
    if (price <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(isHi ? 'कृपया मान्य विक्रय मूल्य दर्ज करें' : 'Please enter a valid selling price'),
          backgroundColor: GBColors.error,
        ),
      );
      return;
    }
    if (_isUploadingPhoto) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(isHi ? 'कृपया फ़ोटो अपलोड पूरा होने दें' : 'Please wait for photo upload to finish'),
        ),
      );
      return;
    }

    setState(() => _isSaving = true);
    final isNewCustom = _selectedMaster == null;
    final payload = <String, dynamic>{
      if (_selectedMaster != null) 'global_product_id': _selectedMaster!['id'],
      'custom_name_en': _nameEnCtrl.text.trim().isNotEmpty ? _nameEnCtrl.text.trim() : _nameHiCtrl.text.trim(),
      'custom_name_hi': _nameHiCtrl.text.trim().isNotEmpty ? _nameHiCtrl.text.trim() : _nameEnCtrl.text.trim(),
      'category': _selectedCategory,
      if (_selectedMaster?['subcategory'] != null) 'subcategory': _selectedMaster!['subcategory'],
      if (_brandCtrl.text.trim().isNotEmpty) 'brand': _brandCtrl.text.trim(),
      if ((_selectedVariant ?? _unitCtrl.text.trim()).isNotEmpty)
        'variant': _selectedVariant ?? _unitCtrl.text.trim(),
      if (_skuCtrl.text.trim().isNotEmpty) 'sku_barcode': _skuCtrl.text.trim(),
      'unit': _unitCtrl.text.trim().isNotEmpty ? _unitCtrl.text.trim() : '1 piece',
      'price': price,
      'vendor_price': price,
      'mrp': (mrp != null && mrp >= price) ? mrp : (price * 1.1).roundToDouble(),
      if (_imageUrl.trim().isNotEmpty) 'image_url': _imageUrl.trim(),
      'stock_quantity': stock,
      'in_stock': true,
      if (isNewCustom) 'is_new_product': true,
    };

    final res = await widget.state.addCustomProduct(payload);
    if (!mounted) return;
    setState(() => _isSaving = false);

    if (res['success'] == true) {
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isNewCustom
                ? (isHi
                    ? 'नया उत्पाद एडमिन सत्यापन के लिए भेजा गया (अनुमोदन के बाद ग्राहकों को दिखेगा)'
                    : 'Submitted for Admin review — will go live to customers after approval')
                : loc.tr('product_added_success'),
          ),
          backgroundColor: isNewCustom ? Colors.orange.shade800 : GBColors.success,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['error']?.toString() ?? 'Failed to save product'),
          backgroundColor: GBColors.error,
        ),
      );
    }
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

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.90),
        decoration: BoxDecoration(
          color: Theme.of(context).scaffoldBackgroundColor,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Center(
                  child: Container(
                    width: 42,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: Colors.grey.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        _selectedMaster != null
                            ? (isHi ? 'मास्टर उत्पाद जोड़ें' : 'Add Catalog Product')
                            : (_customMode
                                ? (isHi ? 'नया कस्टम उत्पाद जोड़ें' : 'Add New Product Proposal')
                                : (isHi ? 'कैटलॉग में उत्पाद खोजें' : 'Search Product Catalog')),
                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                      ),
                    ),
                    if (_selectedMaster != null || _customMode)
                      TextButton(
                        onPressed: () {
                          setState(() {
                            _selectedMaster = null;
                            _customMode = false;
                            _imageUrl = '';
                            _localPreviewBytes = null;
                          });
                        },
                        child: Text(isHi ? 'बदलें' : 'Change'),
                      ),
                  ],
                ),
                const SizedBox(height: 8),

                // Step A: Master Catalog Search with Instant EN / HI / Hinglish Suggestions
                if (_selectedMaster == null) ...[
                  TextField(
                    controller: _catalogSearchCtrl,
                    onChanged: _onSearchChanged,
                    decoration: InputDecoration(
                      hintText: isHi
                          ? 'उदा: प्याज, आलू, दूध, Colgate, LED Bulb, चावल, अगरबत्ती...'
                          : 'Search onion / pyaz, potato / aloo, milk, Colgate, LED bulb...',
                      prefixIcon: const Icon(Icons.search, color: GBColors.primary),
                      suffixIcon: _catalogSearchCtrl.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear, size: 18),
                              onPressed: () {
                                _catalogSearchCtrl.clear();
                                _runSearch('');
                              },
                            )
                          : null,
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
                  else if (!_customMode) ...[
                    if (_suggestions.isNotEmpty) ...[
                      Text(
                        isHi ? 'मास्टर कैटलॉग सुझाव (टैप करके चुनें)' : 'Master Catalog Matches (Tap to select)',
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
                                border: Border.all(
                                  color: isDark ? GBColors.borderDark : Colors.grey.shade200,
                                ),
                              ),
                              child: Row(
                                children: [
                                  GBProductImage(
                                    imageUrl: (item['image_url'] ?? '').toString(),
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
                                            if ((item['brand'] ?? '').toString().isNotEmpty) item['brand'],
                                            item['category'],
                                            item['default_unit'],
                                          ].join(' • '),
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
                    ],
                    // Explicit "Add New Product" Flow when Vendor needs uncataloged item
                    const SizedBox(height: 6),
                    InkWell(
                      onTap: () => _enterCustomProductMode(_catalogSearchCtrl.text),
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: GBColors.primary.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: GBColors.primary.withValues(alpha: 0.4)),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.add_a_photo_outlined, color: GBColors.primary),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _catalogSearchCtrl.text.trim().isNotEmpty
                                        ? (isHi
                                            ? 'नया उत्पाद जोड़ें: "${_catalogSearchCtrl.text.trim()}"'
                                            : 'Add New Product: "${_catalogSearchCtrl.text.trim()}"')
                                        : (isHi ? 'लिस्ट में नहीं मिला? नया उत्पाद जोड़ें' : 'Not in catalog? Add New Product'),
                                    style: const TextStyle(fontWeight: FontWeight.w800, color: GBColors.primary, fontSize: 13),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    isHi
                                        ? 'अपना असली उत्पाद फोटो अपलोड करें (एडमिन सत्यापन के बाद लाइव होगा)'
                                        : 'Upload genuine product photo — goes live after Admin review',
                                    style: const TextStyle(fontSize: 11, color: Colors.grey),
                                  ),
                                ],
                              ),
                            ),
                            const Icon(Icons.arrow_forward_ios, size: 14, color: GBColors.primary),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],

                // Step B: Selected Catalog Item OR New Product Form
                if (_selectedMaster != null || _customMode) ...[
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
                            child: Image.memory(_localPreviewBytes!, width: 92, height: 92, fit: BoxFit.contain),
                          )
                        else
                          GBProductImage(
                            imageUrl: _imageUrl,
                            width: 92,
                            height: 92,
                            borderRadius: 10,
                            showMissingLabel: true,
                          ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (_selectedMaster != null) ...[
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: GBColors.success.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    isHi ? 'सत्यापित उत्पाद फ़ोटो' : 'Verified Catalog Photo',
                                    style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: GBColors.success),
                                  ),
                                ),
                                const SizedBox(height: 6),
                              ],
                              Text(
                                _isUploadingPhoto
                                    ? (isHi ? 'फ़ोटो अपलोड हो रही है...' : 'Uploading photo...')
                                    : (_imageUrl.isNotEmpty
                                        ? (isHi ? 'उत्पाद फ़ोटो तैयार है' : 'Product photo ready')
                                        : (isHi ? 'असली उत्पाद फ़ोटो अपलोड करें' : 'Upload actual product photo')),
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
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),

                  TextField(
                    controller: _nameEnCtrl,
                    readOnly: _selectedMaster != null,
                    decoration: InputDecoration(
                      labelText: isHi ? 'उत्पाद का नाम (English) *' : 'Product Name (English) *',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _nameHiCtrl,
                    readOnly: _selectedMaster != null,
                    decoration: InputDecoration(
                      labelText: isHi ? 'उत्पाद का नाम (हिंदी)' : 'Product Name (Hindi)',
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
                  const SizedBox(height: 10),

                  if (_permittedVariants.length > 1) ...[
                    Text(
                      isHi ? 'पैक / वैरिएंट चुनें' : 'Select Variant / Pack Size',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: _permittedVariants.map((v) {
                        final selected = _selectedVariant == v;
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
                    const SizedBox(height: 10),
                  ],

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
                          readOnly: _selectedMaster != null && _skuCtrl.text.isNotEmpty,
                          decoration: InputDecoration(
                            labelText: isHi ? 'SKU / बारकोड' : 'SKU / Barcode',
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
                          controller: _priceCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: InputDecoration(
                            labelText: isHi ? 'विक्रय मूल्य (₹) *' : 'Selling Price (₹) *',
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
                            labelText: 'MRP (₹)',
                            prefixText: '₹ ',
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
                          controller: _unitCtrl,
                          decoration: InputDecoration(
                            labelText: isHi ? 'इकाई (Unit) *' : 'Unit *',
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: _stockCtrl,
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: isHi ? 'स्टॉक मात्रा *' : 'Stock Qty *',
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                      ),
                    ],
                  ),

                  if (_selectedMaster == null) ...[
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
                                  ? 'यह नया उत्पाद एडमिन जाँच (PENDING_APPROVAL) के बाद ग्राहकों को दिखाई देगा।'
                                  : 'New custom products go to Admin verification before appearing to customers.',
                              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.amber.shade900),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  const SizedBox(height: 16),
                  GBPrimaryButton(
                    label: _selectedMaster != null
                        ? loc.tr('add_to_my_store')
                        : (isHi ? 'सत्यापन हेतु सहेजें' : 'Submit Product'),
                    isLoading: _isSaving,
                    onPressed: _isSaving ? null : _submit,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
