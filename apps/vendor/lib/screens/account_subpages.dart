import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../state/vendor_state.dart';
import '../widgets/vendor_media_tools.dart';
import 'store_location_picker_screen.dart';
import 'vendor_auth_screen.dart';
import 'vendor_onboarding_wizard.dart';

// ============================================================================
// 1. VENDOR PERSONAL PROFILE SCREEN
// ============================================================================
class VendorPersonalProfileScreen extends StatefulWidget {
  const VendorPersonalProfileScreen({super.key});

  @override
  State<VendorPersonalProfileScreen> createState() => _VendorPersonalProfileScreenState();
}

class _VendorPersonalProfileScreenState extends State<VendorPersonalProfileScreen> {
  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  bool _isSaving = false;
  bool _initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    final state = VendorStateProvider.of(context);
    _nameCtrl.text = state.currentUser?.name ?? state.myStore?.ownerName ?? '';
    _emailCtrl.text = state.currentUser?.email ?? '';
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = VendorStateProvider.of(context);
    final isHi = state.isHindi;

    return Scaffold(
      appBar: AppBar(
        title: Text(isHi ? 'मेरी प्रोफ़ाइल' : 'My Profile'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const CircleAvatar(
            radius: 36,
            backgroundColor: GBColors.primary,
            child: Icon(Icons.person, color: Colors.white, size: 40),
          ),
          const SizedBox(height: 20),
          Text(isHi ? 'दुकान मालिक का पूरा नाम' : 'Owner Full Name', style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          TextField(
            controller: _nameCtrl,
            decoration: InputDecoration(
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              prefixIcon: const Icon(Icons.person_outline),
            ),
          ),
          const SizedBox(height: 16),
          Text(isHi ? 'पंजीकृत मोबाइल नंबर' : 'Registered Mobile Number', style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          TextField(
            readOnly: true,
            controller: TextEditingController(text: state.currentUser?.phone ?? ''),
            decoration: InputDecoration(
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              prefixIcon: const Icon(Icons.phone),
              suffixIcon: const Icon(Icons.lock_outline, color: Colors.grey, size: 18),
              filled: true,
              fillColor: Theme.of(context).cardColor,
            ),
          ),
          const SizedBox(height: 16),
          Text(isHi ? 'ईमेल (वैकल्पिक)' : 'Email Address (Optional)', style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          TextField(
            controller: _emailCtrl,
            keyboardType: TextInputType.emailAddress,
            decoration: InputDecoration(
              hintText: 'name@example.com',
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              prefixIcon: const Icon(Icons.email_outlined),
            ),
          ),
          const SizedBox(height: 24),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 14)),
            onPressed: _isSaving
                ? null
                : () async {
                    final ownerName = _nameCtrl.text.trim();
                    if (ownerName.isEmpty) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(isHi ? 'कृपया अपना पूरा नाम लिखें' : 'Please enter full name'), backgroundColor: GBColors.error),
                      );
                      return;
                    }
                    setState(() => _isSaving = true);
                    await state.apiClient.updateProfile(
                      name: ownerName,
                      email: _emailCtrl.text.trim().isNotEmpty ? _emailCtrl.text.trim() : null,
                    );
                    if (state.myStore != null) {
                      await state.updateStoreProfileSettings({'owner_name': ownerName});
                    }
                    if (!mounted) return;
                    setState(() => _isSaving = false);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(isHi ? 'प्रोफ़ाइल सहेजी गई' : 'Profile updated successfully'), backgroundColor: GBColors.success),
                    );
                    Navigator.of(context).pop();
                  },
            child: Text(isHi ? 'जानकारी सुरक्षित करें' : 'Save Profile', style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// 2. VENDOR MY STORE SCREEN
// ============================================================================
class VendorMyStoreScreen extends StatefulWidget {
  const VendorMyStoreScreen({super.key});

  @override
  State<VendorMyStoreScreen> createState() => _VendorMyStoreScreenState();
}

class _VendorMyStoreScreenState extends State<VendorMyStoreScreen> {
  final ImagePicker _picker = ImagePicker();
  final _shopNameCtrl = TextEditingController();
  final _prepMinutesCtrl = TextEditingController(text: '20');
  final _fssaiCtrl = TextEditingController();
  late String _category;
  String _bannerUrl = '';
  bool _supportsPreparedFood = false;
  bool _isUploadingBanner = false;
  bool _isSaving = false;
  bool _initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    final state = VendorStateProvider.of(context);
    _shopNameCtrl.text = state.myStore?.shopName ?? '';
    _category = state.myStore?.category ?? 'Grocery';
    _bannerUrl = state.myStore?.bannerUrl ?? '';
    _supportsPreparedFood = state.myStore?.supportsPreparedFood ?? (_category.toLowerCase() == 'food');
    _prepMinutesCtrl.text = (state.myStore?.defaultPrepMinutes ?? 20).toString();
    _fssaiCtrl.text = state.myStore?.fssaiLicense ?? '';
  }

  @override
  void dispose() {
    _shopNameCtrl.dispose();
    _prepMinutesCtrl.dispose();
    _fssaiCtrl.dispose();
    super.dispose();
  }

  Future<void> _uploadStorePhoto(VendorAppState state, ImageSource source) async {
    final isHi = state.isHindi;
    try {
      final XFile? file = await _picker.pickImage(source: source, maxWidth: 1400, maxHeight: 1400, imageQuality: 88);
      if (file == null || !mounted) return;
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      final editRes = await showVendorImageCropRotateDialog(context, imageBytes: bytes, isHindi: isHi);
      if (!mounted || editRes == null) return;
      setState(() => _isUploadingBanner = true);
      final up = await state.uploadProductImage(
        bytes,
        file.name,
        rotateDegrees: editRes.rotateDegrees,
        cropBox: editRes.cropBox,
      );
      if (!mounted) return;
      setState(() => _isUploadingBanner = false);
      if (up.isSuccess && up.data != null) {
        setState(() => _bannerUrl = (up.data!['image_url'] ?? '').toString());
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(isHi ? 'दुकान की फोटो अपलोड हो गई' : 'Store photo uploaded'), backgroundColor: GBColors.success),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(up.errorMessage ?? 'Upload failed'), backgroundColor: GBColors.error),
        );
      }
    } catch (_) {
      if (mounted) setState(() => _isUploadingBanner = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = VendorStateProvider.of(context);
    final isHi = state.isHindi;
    const categoryList = [
      'Grocery',
      'General Store',
      'Vegetables',
      'Fruits',
      'Dairy',
      'Food',
      'Snacks',
      'Fashion',
      'Footwear',
      'Mobiles',
      'Laptops',
      'Electronics',
      'MobileAccessories',
      'HomeAppliances',
      'Beauty',
      'Household',
      'Personal Care',
      'PersonalCare',
      'Kitchen',
      'Cleaning',
      'Pooja',
      'Stationery',
      'Electrical',
    ];
    final safeCat = categoryList.contains(_category) ? _category : 'Grocery';

    return Scaffold(
      appBar: AppBar(
        title: Text(isHi ? 'दुकान का विवरण' : 'Store Details'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.grey.shade300),
            ),
            child: Row(
              children: [
                GBProductImage(imageUrl: _bannerUrl, width: 76, height: 76, borderRadius: 10),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(isHi ? 'दुकान की फोटो / बैनर (वैकल्पिक)' : 'Shop Photo / Banner (Optional)', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: _isUploadingBanner ? null : () => _uploadStorePhoto(state, ImageSource.camera),
                            icon: const Icon(Icons.camera_alt_outlined, size: 15),
                            label: Text(isHi ? 'कैमरा' : 'Camera', style: const TextStyle(fontSize: 11.5)),
                          ),
                          OutlinedButton.icon(
                            onPressed: _isUploadingBanner ? null : () => _uploadStorePhoto(state, ImageSource.gallery),
                            icon: const Icon(Icons.photo_library_outlined, size: 15),
                            label: Text(isHi ? 'गैलरी' : 'Gallery', style: const TextStyle(fontSize: 11.5)),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          Text(isHi ? 'दुकान का नाम *' : 'Shop Name *', style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          TextField(
            controller: _shopNameCtrl,
            decoration: InputDecoration(
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              prefixIcon: const Icon(Icons.store),
            ),
          ),
          const SizedBox(height: 16),
          Text(isHi ? 'दुकान की मुख्य श्रेणी *' : 'Store Category *', style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          DropdownButtonFormField<String>(
            initialValue: safeCat,
            decoration: InputDecoration(border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
            items: [
              DropdownMenuItem(value: 'Grocery', child: Text(isHi ? 'किराना व राशन' : 'Grocery & Staples')),
              DropdownMenuItem(value: 'General Store', child: Text(isHi ? 'जनरल स्टोर' : 'General Store')),
              DropdownMenuItem(value: 'Vegetables', child: Text(isHi ? 'ताज़ी सब्ज़ी व फल' : 'Vegetables & Fruits')),
              DropdownMenuItem(value: 'Fruits', child: Text(isHi ? 'ताज़े फल' : 'Fresh Fruits')),
              DropdownMenuItem(value: 'Dairy', child: Text(isHi ? 'दूध व डेयरी' : 'Dairy & Milk')),
              DropdownMenuItem(value: 'Food', child: Text(isHi ? 'ताज़ा भोजन व रेस्तरां' : 'Prepared Food & Restaurants')),
              DropdownMenuItem(value: 'Snacks', child: Text(isHi ? 'नाश्ता व स्नैक्स' : 'Food & Snacks')),
              DropdownMenuItem(value: 'Fashion', child: Text(isHi ? 'कपड़े और फ़ैशन' : 'Fashion & Clothing')),
              DropdownMenuItem(value: 'Footwear', child: Text(isHi ? 'जूते और चप्पल' : 'Footwear & Shoes')),
              DropdownMenuItem(value: 'Mobiles', child: Text(isHi ? 'मोबाइल व टैबलेट' : 'Mobiles & Tablets')),
              DropdownMenuItem(value: 'Laptops', child: Text(isHi ? 'लैपटॉप व कंप्यूटर' : 'Laptops & Computers')),
              DropdownMenuItem(value: 'Electronics', child: Text(isHi ? 'इलेक्ट्रॉनिक्स व टीवी' : 'Electronics & TVs')),
              DropdownMenuItem(value: 'MobileAccessories', child: Text(isHi ? 'मोबाइल एक्सेसरीज़' : 'Mobile Accessories')),
              DropdownMenuItem(value: 'HomeAppliances', child: Text(isHi ? 'घरेलू उपकरण' : 'Home Appliances')),
              DropdownMenuItem(value: 'Beauty', child: Text(isHi ? 'ब्यूटी व पर्सनल केयर' : 'Beauty & Personal Care')),
              DropdownMenuItem(value: 'Household', child: Text(isHi ? 'घरेलू सामान' : 'Household Essentials')),
              DropdownMenuItem(value: 'Personal Care', child: Text(isHi ? 'पर्सनल केयर' : 'Personal Care')),
              DropdownMenuItem(value: 'PersonalCare', child: Text(isHi ? 'पर्सनल केयर' : 'Personal Care')),
              DropdownMenuItem(value: 'Kitchen', child: Text(isHi ? 'घर व रसोई' : 'Home & Kitchen')),
              DropdownMenuItem(value: 'Cleaning', child: Text(isHi ? 'सफ़ाई सामग्री' : 'Cleaning Products')),
              DropdownMenuItem(value: 'Pooja', child: Text(isHi ? 'पूजा सामग्री' : 'Puja Items')),
              DropdownMenuItem(value: 'Stationery', child: Text(isHi ? 'स्टेशनरी' : 'Stationery')),
              DropdownMenuItem(value: 'Electrical', child: Text(isHi ? 'इलेक्ट्रॉनिक्स व बिजली' : 'Electricals')),
            ],
            onChanged: (val) {
              if (val != null) {
                setState(() {
                  _category = val;
                  if (val.toLowerCase() == 'food') _supportsPreparedFood = true;
                });
              }
            },
          ),
          const SizedBox(height: 12),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              isHi ? 'ताज़ा भोजन / रेस्तरां मेन्यू सक्षम करें' : 'Serve Prepared Food / Restaurant Menu',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
            ),
            subtitle: Text(
              isHi ? 'तैयारी समय व FSSAI नंबर (वैकल्पिक) दिखाएँ' : 'Enable kitchen prep timer & optional FSSAI license display',
              style: const TextStyle(fontSize: 11.5),
            ),
            value: _supportsPreparedFood,
            onChanged: (v) => setState(() => _supportsPreparedFood = v),
          ),
          if (_supportsPreparedFood || _category.toLowerCase() == 'food') ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _prepMinutesCtrl,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: isHi ? 'औसत तैयारी समय (मिनट)' : 'Default Prep Time (mins)',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _fssaiCtrl,
                    decoration: InputDecoration(
                      labelText: isHi ? 'FSSAI लाइसेंस (वैकल्पिक)' : 'FSSAI License (Optional)',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 14),
          ListTile(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: Colors.grey.shade300)),
            leading: const Icon(Icons.location_on_outlined, color: GBColors.primary),
            title: Text(isHi ? 'दुकान का पता व लोकेशन बदलें' : 'Edit Store Location & Pin'),
            subtitle: Text(state.myStore?.address ?? ''),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const VendorStoreLocationScreen())),
          ),
          const SizedBox(height: 24),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 14)),
            onPressed: _isSaving || _isUploadingBanner
                ? null
                : () async {
                    final shop = _shopNameCtrl.text.trim();
                    if (shop.isEmpty) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(isHi ? 'दुकान का नाम आवश्यक है' : 'Shop name is required'), backgroundColor: GBColors.error),
                      );
                      return;
                    }
                    final prepMins = int.tryParse(_prepMinutesCtrl.text.trim()) ?? 20;
                    setState(() => _isSaving = true);
                    final res = await state.updateStoreProfileSettings({
                      'shop_name': shop,
                      'category': _category,
                      'supports_prepared_food': _supportsPreparedFood,
                      'default_prep_minutes': prepMins.clamp(5, 180),
                      if (_fssaiCtrl.text.trim().isNotEmpty) 'fssai_license': _fssaiCtrl.text.trim(),
                      if (_bannerUrl.trim().isNotEmpty) 'banner_url': _bannerUrl.trim(),
                    });
                    if (!mounted) return;
                    setState(() => _isSaving = false);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(res['success'] == true
                            ? (isHi ? 'दुकान विवरण अपडेट हो गया' : 'Store details updated')
                            : (res['error']?.toString() ?? 'Update failed')),
                        backgroundColor: res['success'] == true ? GBColors.success : GBColors.error,
                      ),
                    );
                    if (res['success'] == true) Navigator.of(context).pop();
                  },
            child: Text(isHi ? 'दुकान विवरण सहेजें' : 'Save Store Details', style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// 3. VENDOR STORE LOCATION SCREEN
// ============================================================================
class VendorStoreLocationScreen extends StatefulWidget {
  const VendorStoreLocationScreen({super.key});

  @override
  State<VendorStoreLocationScreen> createState() => _VendorStoreLocationScreenState();
}

class _VendorStoreLocationScreenState extends State<VendorStoreLocationScreen> {
  final _villageCtrl = TextEditingController();
  final _landmarkCtrl = TextEditingController();
  final _blockCtrl = TextEditingController();
  final _districtCtrl = TextEditingController();
  double? _lat;
  double? _lng;
  bool _isSaving = false;
  bool _initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    final state = VendorStateProvider.of(context);
    _lat = state.myStore?.latitude;
    _lng = state.myStore?.longitude;
    _villageCtrl.text = state.myStore?.village ?? '';
    _landmarkCtrl.text = state.myStore?.landmark ?? '';
    _blockCtrl.text = state.myStore?.block ?? '';
    _districtCtrl.text = state.myStore?.district ?? '';
  }

  @override
  void dispose() {
    _villageCtrl.dispose();
    _landmarkCtrl.dispose();
    _blockCtrl.dispose();
    _districtCtrl.dispose();
    super.dispose();
  }

  Future<void> _openStorePinPicker() async {
    final picked = await Navigator.of(context).push<VendorPickedStoreLocation>(
      MaterialPageRoute(
        builder: (_) => VendorStoreLocationPickerScreen(
          initialLat: _lat,
          initialLng: _lng,
          initialVillage: _villageCtrl.text.trim(),
          initialLandmark: _landmarkCtrl.text.trim(),
          initialBlock: _blockCtrl.text.trim(),
          initialDistrict: _districtCtrl.text.trim(),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _lat = picked.latitude;
      _lng = picked.longitude;
      _villageCtrl.text = picked.village;
      _landmarkCtrl.text = picked.landmark;
      if (picked.block.isNotEmpty) _blockCtrl.text = picked.block;
      if (picked.district.isNotEmpty) _districtCtrl.text = picked.district;
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = VendorStateProvider.of(context);
    final isHi = state.isHindi;
    final rawLat = _lat ?? state.myStore?.latitude;
    final rawLng = _lng ?? state.myStore?.longitude;
    final hasValidPin = rawLat != null && rawLng != null && !(rawLat == 0.0 && rawLng == 0.0);
    final lat = rawLat ?? 0.0;
    final lng = rawLng ?? 0.0;

    return Scaffold(
      appBar: AppBar(
        title: Text(isHi ? 'दुकान का स्थान व पता' : 'Store Location & Address'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: GBColors.primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: GBColors.primary.withValues(alpha: 0.3)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.storefront, color: GBColors.primary, size: 28),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            hasValidPin
                                ? '${isHi ? "स्टोर पिन लोकेशन:" : "Store Pin Coordinates:"} ${lat.toStringAsFixed(5)}° N, ${lng.toStringAsFixed(5)}° E'
                                : (isHi ? 'दुकान की जगह पिन नहीं हुई है — नीचे मानचित्र पर चुनें' : 'Store pin not set yet — pick location on map below'),
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            isHi ? '8 किमी तक स्थानीय डिलीवरी क्षेत्र लागू' : '8 km local delivery radius anchored to this pin',
                            style: const TextStyle(fontSize: 11, color: Colors.grey),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    key: const Key('btn_open_vendor_pin_picker'),
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: GBColors.primary),
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: _openStorePinPicker,
                    icon: const Icon(Icons.travel_explore, color: GBColors.primary),
                    label: Text(
                      isHi ? 'नक्शे पर स्थान व पिन चुनें' : 'Search Store Location & Pick Pin',
                      style: const TextStyle(fontWeight: FontWeight.w700, color: GBColors.primary),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          Text(isHi ? 'गाँव / बाज़ार' : 'Village / Market', style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          TextField(controller: _villageCtrl, decoration: InputDecoration(border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)))),
          const SizedBox(height: 16),
          Text(isHi ? 'लैंडमार्क / गली / चौराहा' : 'Landmark / Street', style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          TextField(controller: _landmarkCtrl, decoration: InputDecoration(border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)))),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(isHi ? 'ब्लॉक / प्रखंड' : 'Block', style: const TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    TextField(controller: _blockCtrl, decoration: InputDecoration(border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)))),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(isHi ? 'जिला' : 'District', style: const TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    TextField(controller: _districtCtrl, decoration: InputDecoration(border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)))),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 14)),
            onPressed: _isSaving
                ? null
                : () async {
                    if (_villageCtrl.text.trim().isEmpty) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(isHi ? 'गाँव या बाज़ार का नाम ज़रूरी है' : 'Village / market name is required'),
                          backgroundColor: GBColors.error,
                        ),
                      );
                      return;
                    }
                    setState(() => _isSaving = true);
                    bool savedOk = false;
                    String? errMsg;
                    if (state.myStore != null) {
                      final res = await state.updateStoreLocation(
                        latitude: lat,
                        longitude: lng,
                        village: _villageCtrl.text.trim(),
                        landmark: _landmarkCtrl.text.trim(),
                        block: _blockCtrl.text.trim(),
                        district: _districtCtrl.text.trim(),
                      );
                      savedOk = res['success'] == true;
                      errMsg = res['error']?.toString();
                    }
                    if (mounted) setState(() => _isSaving = false);
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          savedOk
                              ? (isHi ? 'दुकान का स्थान सहेजा गया' : 'Store location updated')
                              : (errMsg ?? (isHi ? 'स्थान सहेजने में त्रुटि' : 'Failed to save store location')),
                        ),
                        backgroundColor: savedOk ? GBColors.success : GBColors.error,
                      ),
                    );
                    if (savedOk) Navigator.of(context).pop();
                  },
            child: Text(isHi ? 'स्थान सहेजें' : 'Save Location', style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// 4. VENDOR KYC & VERIFICATION SCREEN (Honest, Synced Status Badges)
// ============================================================================
class VendorBusinessVerificationScreen extends StatefulWidget {
  const VendorBusinessVerificationScreen({super.key});

  @override
  State<VendorBusinessVerificationScreen> createState() => _VendorBusinessVerificationScreenState();
}

class _VendorBusinessVerificationScreenState extends State<VendorBusinessVerificationScreen> {
  final _gstCtrl = TextEditingController();
  bool _savingGst = false;
  bool _initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    final state = VendorStateProvider.of(context);
    _gstCtrl.text = state.myStore?.gstNumber ?? '';
  }

  @override
  void dispose() {
    _gstCtrl.dispose();
    super.dispose();
  }

  Widget _statusChip({required String label, required Color color}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: color),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = VendorStateProvider.of(context);
    final isHi = state.isHindi;
    final isApproved = state.isStoreApproved;
    final isRejected = state.isRejected;
    final aadhaarVerified = state.isAadhaarVerified;
    final hasPayout = state.hasPayoutConfigured;
    final payoutStatusUpper = state.payoutVerificationStatus.toUpperCase();
    final isPayoutApproved = (state.myStore?.isPayoutVerified ?? false) ||
        payoutStatusUpper == 'VERIFIED' ||
        payoutStatusUpper == 'APPROVED';
    final payoutMethodLabel = state.myStore?.payoutMethod == 'upi'
        ? (isHi ? 'यूपीआई पेआउट' : 'UPI Payout')
        : (isHi ? 'बैंक खाता पेआउट' : 'Bank Account Payout');

    final gstVal = (state.myStore?.gstNumber ?? '').trim();
    final gstStatusUpper = (state.myStore?.gstVerificationStatus ?? '').toUpperCase();
    final gstIsVerified = gstVal.isNotEmpty && (gstStatusUpper == 'VERIFIED' || gstStatusUpper == 'APPROVED');
    final gstIsRejected = gstVal.isNotEmpty && gstStatusUpper == 'REJECTED';

    return Scaffold(
      appBar: AppBar(
        title: Text(isHi ? 'केवाईसी और सत्यापन' : 'KYC & Verification'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          // Overall Store Approval Card
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: isApproved
                  ? Colors.green.withValues(alpha: 0.1)
                  : (isRejected ? Colors.red.withValues(alpha: 0.08) : Colors.amber.shade50),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: isApproved ? Colors.green : (isRejected ? Colors.red : Colors.amber.shade400),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  isApproved ? Icons.verified : (isRejected ? Icons.cancel_outlined : Icons.pending_actions),
                  color: isApproved ? Colors.green : (isRejected ? Colors.red : Colors.amber.shade900),
                  size: 36,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isApproved
                            ? (isHi ? 'मंज़ूर (Approved)' : 'Approved Store')
                            : (isRejected
                                ? (isHi ? 'सुधार आवश्यक' : 'Action Needed / Rejected')
                                : (isHi ? 'समीक्षा जारी है' : 'Pending Admin Review')),
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                          color: isApproved ? Colors.green.shade800 : (isRejected ? Colors.red.shade800 : Colors.amber.shade900),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        isApproved
                            ? (isHi ? 'आपकी दुकान ग्राहकों के लिए चालू व सत्यापित है।' : 'Your store is verified and approved to serve orders.')
                            : (isRejected
                                ? (state.rejectionReason ?? (isHi ? 'कृपया विवरण सुधारें।' : 'Please update details and resubmit.'))
                                : (isHi ? 'एडमिन टीम आपकी जांच कर रही है।' : 'Admin verification typically completes within 1–2 working days.')),
                        style: const TextStyle(fontSize: 12, color: Colors.black87),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          Text(isHi ? 'सत्यापन स्थिति' : 'Verification Records', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
          const SizedBox(height: 10),

          // 1. Aadhaar Verification
          Card(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: ListTile(
              leading: Icon(Icons.qr_code_2_rounded, color: aadhaarVerified ? Colors.green : GBColors.primary),
              title: Text(isHi ? 'आधार पहचान (KYC)' : 'Aadhaar Identity (KYC)', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
              subtitle: Text(
                aadhaarVerified
                    ? (state.verifiedIdentityName?.isNotEmpty == true
                        ? state.verifiedIdentityName!
                        : (isHi ? 'पहचान सत्यापित' : 'Identity Verified'))
                    : (state.isManualKycSubmitted
                        ? (isHi ? 'मैनुअल दस्तावेज़ समीक्षाधीन' : 'Documents submitted • In review')
                        : (isHi ? 'सत्यापन शेष' : 'Verification needed')),
                style: const TextStyle(fontSize: 12),
              ),
              trailing: _statusChip(
                label: aadhaarVerified
                    ? (isHi ? 'मंज़ूर' : 'Approved')
                    : (state.isManualKycSubmitted ? (isHi ? 'समीक्षाधीन' : 'In Review') : (isHi ? 'बाकी' : 'Pending')),
                color: aadhaarVerified ? Colors.green : Colors.orange.shade800,
              ),
              onTap: aadhaarVerified
                  ? null
                  : () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const VendorOnboardingWizard())),
            ),
          ),
          const SizedBox(height: 8),

          // 2. Bank / UPI Payout Verification (ONLY configured method — never shows fake pending for unused method)
          Card(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: ListTile(
              leading: Icon(Icons.account_balance_outlined, color: isPayoutApproved ? Colors.green : GBColors.primary),
              title: Text(hasPayout ? payoutMethodLabel : (isHi ? 'बैंक / यूपीआई पेआउट' : 'Bank / UPI Payout'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
              subtitle: Text(
                hasPayout
                    ? state.payoutSummaryText
                    : (isHi ? 'वैकल्पिक — पेआउट प्राप्त करने के लिए बैंक या यूपीआई जोड़ें' : 'Not configured yet — add Bank or UPI in Payout settings'),
                style: const TextStyle(fontSize: 12),
              ),
              trailing: _statusChip(
                label: !hasPayout
                    ? (isHi ? 'जोड़ें' : 'Not Added')
                    : (isPayoutApproved
                        ? (isHi ? 'मंज़ूर' : 'Approved')
                        : (payoutStatusUpper == 'REJECTED'
                            ? (isHi ? 'अस्वीकृत' : 'Rejected')
                            : (isHi ? 'सत्यापन लंबित' : 'Pending Verification'))),
                color: !hasPayout
                    ? Colors.grey.shade700
                    : (isPayoutApproved ? Colors.green : (payoutStatusUpper == 'REJECTED' ? Colors.red : Colors.orange.shade800)),
              ),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const VendorBankPayoutScreen())),
            ),
          ),
          const SizedBox(height: 12),

          // 3. Optional GSTIN Verification — NEVER shows pending warning if left blank!
          Card(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        isHi ? 'जीएसटी नंबर (GSTIN - वैकल्पिक)' : 'GSTIN (Optional)',
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                      ),
                      if (gstVal.isEmpty)
                        _statusChip(label: isHi ? 'वैकल्पिक • खाली' : 'Optional', color: Colors.grey.shade700)
                      else if (gstIsVerified)
                        _statusChip(label: isHi ? 'मंज़ूर' : 'Approved', color: Colors.green)
                      else if (gstIsRejected)
                        _statusChip(label: isHi ? 'सुधारें' : 'Rejected', color: Colors.red)
                      else
                        _statusChip(label: isHi ? 'समीक्षाधीन' : 'Pending Verification', color: Colors.orange.shade800),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    isHi
                        ? 'छोटे ग्रामीण दुकानदारों के लिए GST जरूरी नहीं है। केवल यदि आपके पास GST नंबर है तो नीचे भरें (बदलने पर पुनः सत्यापन होगा)।'
                        : 'Optional for small village shops. Enter only if applicable; updating GST triggers verification.',
                    style: const TextStyle(fontSize: 11.5, color: Colors.grey),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _gstCtrl,
                          textCapitalization: TextCapitalization.characters,
                          decoration: InputDecoration(
                            hintText: '22AAAAA0000A1Z5',
                            isDense: true,
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary, foregroundColor: Colors.white),
                        onPressed: _savingGst
                            ? null
                            : () async {
                                setState(() => _savingGst = true);
                                final nextGst = _gstCtrl.text.trim().toUpperCase();
                                final res = await state.updateStoreProfileSettings({'gst_number': nextGst});
                                if (!mounted) return;
                                setState(() => _savingGst = false);
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(res['success'] == true
                                        ? (nextGst.isEmpty
                                            ? (isHi ? 'वैकल्पिक GST हटाया गया' : 'Optional GST cleared')
                                            : (isHi ? 'GST सुरक्षित किया गया (सत्यापन हेतु भेजा गया)' : 'GST updated and queued for verification'))
                                        : (res['error']?.toString() ?? 'Failed to save GST')),
                                    backgroundColor: res['success'] == true ? GBColors.success : GBColors.error,
                                  ),
                                );
                              },
                        child: Text(_savingGst ? '...' : (isHi ? 'सहेजें' : 'Save')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// 5. VENDOR BANK & UPI PAYOUT SETTINGS
// ============================================================================
class VendorBankPayoutScreen extends StatefulWidget {
  const VendorBankPayoutScreen({super.key});

  @override
  State<VendorBankPayoutScreen> createState() => _VendorBankPayoutScreenState();
}

class _VendorBankPayoutScreenState extends State<VendorBankPayoutScreen> {
  bool _isUpiMode = false;
  final _holderCtrl = TextEditingController();
  final _accountNoCtrl = TextEditingController();
  final _confirmAccountNoCtrl = TextEditingController();
  final _ifscCtrl = TextEditingController();
  final _upiCtrl = TextEditingController();
  bool _isSaving = false;
  bool _isLookingUpIfsc = false;
  String? _resolvedBank;
  String? _resolvedBranch;
  String? _ifscMessage;
  bool _initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    final state = VendorStateProvider.of(context);
    _holderCtrl.text = state.verifiedIdentityName ?? state.myStore?.ownerName ?? state.currentUser?.name ?? '';
    _upiCtrl.text = state.linkedUpiId;
    _isUpiMode = state.myStore?.payoutMethod == 'upi' ||
        (state.linkedUpiId.isNotEmpty && state.myStore?.payoutMethod != 'bank');
  }

  @override
  void dispose() {
    _holderCtrl.dispose();
    _accountNoCtrl.dispose();
    _confirmAccountNoCtrl.dispose();
    _ifscCtrl.dispose();
    _upiCtrl.dispose();
    super.dispose();
  }

  Future<void> _lookupIfsc(VendorAppState state, String rawIfsc) async {
    final clean = rawIfsc.trim().toUpperCase();
    if (!RegExp(r'^[A-Z]{4}0[A-Z0-9]{6}$').hasMatch(clean)) {
      if (mounted) {
        setState(() {
          _resolvedBank = null;
          _resolvedBranch = null;
          _ifscMessage = null;
        });
      }
      return;
    }
    setState(() => _isLookingUpIfsc = true);
    final res = await state.apiClient.lookupIfscDetails(clean);
    if (!mounted) return;
    setState(() {
      _isLookingUpIfsc = false;
      if (res.isSuccess && res.data != null && res.data!['valid'] == true) {
        _resolvedBank = (res.data!['bank'] ?? '').toString().trim();
        _resolvedBranch = (res.data!['branch'] ?? '').toString().trim();
        _ifscMessage = null;
      } else {
        _resolvedBank = null;
        _resolvedBranch = null;
        _ifscMessage = state.isHindi
            ? 'IFSC कोड सही है; सत्यापन के बाद बैंक नाम जुड़ेगा।'
            : 'IFSC format valid; saved for verification.';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = VendorStateProvider.of(context);
    final isHi = state.isHindi;
    final hasPayout = state.hasPayoutConfigured;
    final statusUpper = state.payoutVerificationStatus.toUpperCase();
    final isVerified = (state.myStore?.isPayoutVerified ?? false) ||
        statusUpper == 'VERIFIED' ||
        statusUpper == 'APPROVED';
    final honestStatus = !hasPayout
        ? (isHi ? 'अभी सेट नहीं है' : 'Not Configured')
        : (isVerified
            ? (isHi ? 'मंज़ूर (Approved)' : 'Approved & Verified')
            : PartnerPayoutMethodSection.formatHonestStatus(state.payoutVerificationStatus, isHindi: isHi));

    return Scaffold(
      appBar: AppBar(
        title: Text(isHi ? 'बैंक और यूपीआई सेटिंग्स' : 'Bank & UPI Settings'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: isVerified
                  ? Colors.green.withValues(alpha: 0.1)
                  : (hasPayout ? GBColors.primary.withValues(alpha: 0.08) : Colors.grey.shade100),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isVerified ? Colors.green : (hasPayout ? GBColors.primary.withValues(alpha: 0.3) : Colors.grey.shade300),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${isHi ? "पेआउट स्थिति" : "Payout Status"}: $honestStatus',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13.5,
                    color: isVerified ? Colors.green.shade800 : null,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  hasPayout
                      ? '${state.myStore?.payoutMethod == "upi" ? "UPI" : "Bank"}: ${state.payoutSummaryText}'
                      : (isHi ? 'पेआउट पाने के लिए बैंक खाता या यूपीआई आईडी जोड़ें।' : 'Add either Bank Account OR UPI ID to receive settlements.'),
                  style: const TextStyle(fontSize: 12.5, color: Colors.grey),
                ),
                if (isVerified) ...[
                  const SizedBox(height: 6),
                  Text(
                    isHi
                        ? 'सूचना: सत्यापित बैंक/यूपीआई बदलने पर सुरक्षा के लिए फिर से सत्यापन होगा।'
                        : 'Note: Editing verified details will trigger re-verification.',
                    style: const TextStyle(fontSize: 11, color: Colors.grey),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 18),
          PartnerPayoutMethodSection(
            isHindi: isHi,
            isUpiMode: _isUpiMode,
            isBusinessPartner: true,
            isHolderPrefilledFromAadhaar: (state.verifiedIdentityName ?? '').isNotEmpty,
            onModeChanged: (isUpi) => setState(() => _isUpiMode = isUpi),
            holderController: _holderCtrl,
            accountNumberController: _accountNoCtrl,
            confirmAccountController: _confirmAccountNoCtrl,
            ifscController: _ifscCtrl,
            upiController: _upiCtrl,
            isLookingUpIfsc: _isLookingUpIfsc,
            resolvedBankName: _resolvedBank,
            resolvedBranchName: _resolvedBranch,
            ifscStatusMessage: _ifscMessage,
            verificationStatusCode: state.payoutVerificationStatus,
            onChanged: () {
              if (_ifscCtrl.text.trim().length == 11) {
                _lookupIfsc(state, _ifscCtrl.text);
              } else {
                setState(() {});
              }
            },
          ),
          const SizedBox(height: 24),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: GBColors.primary,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            onPressed: _isSaving
                ? null
                : () async {
                    setState(() => _isSaving = true);
                    final res = await state.setupPayout(
                      payoutMethod: _isUpiMode ? 'upi' : 'bank',
                      accountHolderName: _holderCtrl.text.trim(),
                      accountNumber: _isUpiMode ? null : _accountNoCtrl.text.trim(),
                      confirmAccountNumber: _isUpiMode ? null : _confirmAccountNoCtrl.text.trim(),
                      ifscCode: _isUpiMode ? null : _ifscCtrl.text.trim().toUpperCase(),
                      upiId: _isUpiMode ? _upiCtrl.text.trim() : null,
                    );
                    if (!mounted) return;
                    setState(() => _isSaving = false);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          res['success'] == true
                              ? (isHi ? 'पेआउट जानकारी सहेजी गई (सत्यापन हेतु भेजा गया)' : 'Payout details saved for verification')
                              : (res['error']?.toString() ?? 'Failed to save payout details'),
                        ),
                        backgroundColor: res['success'] == true ? GBColors.success : GBColors.error,
                      ),
                    );
                    if (res['success'] == true) {
                      Navigator.of(context).pop();
                    }
                  },
            child: Text(
              isHi ? 'पेआउट विवरण सहेजें' : 'Save Payout Details',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// 6. VENDOR BUSINESS SETTINGS & OPERATING HOURS SCREEN
// ============================================================================
class VendorOperatingHoursScreen extends StatefulWidget {
  const VendorOperatingHoursScreen({super.key});

  @override
  State<VendorOperatingHoursScreen> createState() => _VendorOperatingHoursScreenState();
}

class _VendorOperatingHoursScreenState extends State<VendorOperatingHoursScreen> {
  static const List<Map<String, String>> _days = [
    {'id': 'Mon', 'en': 'Mon', 'hi': 'सोम'},
    {'id': 'Tue', 'en': 'Tue', 'hi': 'मंगल'},
    {'id': 'Wed', 'en': 'Wed', 'hi': 'बुध'},
    {'id': 'Thu', 'en': 'Thu', 'hi': 'गुरु'},
    {'id': 'Fri', 'en': 'Fri', 'hi': 'शुक्र'},
    {'id': 'Sat', 'en': 'Sat', 'hi': 'शनि'},
    {'id': 'Sun', 'en': 'Sun', 'hi': 'रवि'},
  ];

  String _openingTime = '07:00 AM';
  String _closingTime = '09:00 PM';
  Set<String> _weeklyHolidays = {};
  bool _temporaryClosed = false;
  final _closedReasonCtrl = TextEditingController();
  bool _isSaving = false;
  bool _initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    final store = VendorStateProvider.of(context).myStore;
    if (store != null) {
      if ((store.openTime ?? '').isNotEmpty) _openingTime = store.openTime!;
      if ((store.closeTime ?? '').isNotEmpty) _closingTime = store.closeTime!;
      _weeklyHolidays = store.weeklyHolidays.toSet();
      _temporaryClosed = store.temporaryClosed;
      _closedReasonCtrl.text = store.temporaryClosedReason ?? '';
    }
  }

  @override
  void dispose() {
    _closedReasonCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickTime(bool isOpen) async {
    final initial = isOpen ? const TimeOfDay(hour: 7, minute: 0) : const TimeOfDay(hour: 21, minute: 0);
    final picked = await showTimePicker(context: context, initialTime: initial);
    if (picked == null || !mounted) return;
    final formatted = picked.format(context);
    setState(() {
      if (isOpen) {
        _openingTime = formatted;
      } else {
        _closingTime = formatted;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = VendorStateProvider.of(context);
    final isHi = state.isHindi;

    return Scaffold(
      appBar: AppBar(
        title: Text(isHi ? 'व्यापार सेटिंग्स व समय' : 'Business Settings & Hours'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          ListTile(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: Colors.grey.shade300)),
            leading: const Icon(Icons.wb_sunny_outlined, color: Colors.amber),
            title: Text(isHi ? 'दुकान खुलने का समय' : 'Opening Time'),
            subtitle: Text(isHi ? 'बदलने के लिए टैप करें' : 'Tap to pick time'),
            trailing: Text(_openingTime, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: GBColors.primary)),
            onTap: () => _pickTime(true),
          ),
          const SizedBox(height: 12),
          ListTile(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: Colors.grey.shade300)),
            leading: const Icon(Icons.nightlight_outlined, color: Colors.indigo),
            title: Text(isHi ? 'दुकान बंद होने का समय' : 'Closing Time'),
            subtitle: Text(isHi ? 'बदलने के लिए टैप करें' : 'Tap to pick time'),
            trailing: Text(_closingTime, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: GBColors.primary)),
            onTap: () => _pickTime(false),
          ),
          const SizedBox(height: 18),
          Text(isHi ? 'साप्ताहिक छुट्टी के दिन (वैकल्पिक)' : 'Weekly Closed Days (Optional)', style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: _days.map((d) {
              final id = d['id']!;
              final sel = _weeklyHolidays.contains(id);
              return FilterChip(
                label: Text(isHi ? d['hi']! : d['en']!),
                selected: sel,
                onSelected: (v) => setState(() {
                  if (v) {
                    _weeklyHolidays.add(id);
                  } else {
                    _weeklyHolidays.remove(id);
                  }
                }),
              );
            }).toList(),
          ),
          const SizedBox(height: 18),
          SwitchListTile(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: Colors.grey.shade300)),
            title: Text(isHi ? 'अस्थायी रूप से दुकान बंद रखें' : 'Temporary Shop Closure', style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(isHi ? 'छुट्टी या त्योहार पर अस्थायी अवकाश' : 'Pause incoming orders during leave/festival'),
            value: _temporaryClosed,
            activeThumbColor: GBColors.error,
            onChanged: (v) => setState(() => _temporaryClosed = v),
          ),
          if (_temporaryClosed) ...[
            const SizedBox(height: 10),
            TextField(
              controller: _closedReasonCtrl,
              decoration: InputDecoration(
                labelText: isHi ? 'बंद रखने का कारण (वैकल्पिक)' : 'Closure Note (Optional)',
                hintText: isHi ? 'जैसे: पारिवारिक कार्यक्रम, कल खुलेगी' : 'e.g. Closed today, opens tomorrow',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ],
          const SizedBox(height: 24),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 14)),
            onPressed: _isSaving
                ? null
                : () async {
                    setState(() => _isSaving = true);
                    final res = await state.updateStoreProfileSettings({
                      'open_time': _openingTime,
                      'close_time': _closingTime,
                      'weekly_holidays': _weeklyHolidays.toList(),
                      'temporary_closed': _temporaryClosed,
                      'temporary_closed_reason': _closedReasonCtrl.text.trim(),
                    });
                    if (!mounted) return;
                    setState(() => _isSaving = false);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(res['success'] == true
                            ? (isHi ? 'व्यापार सेटिंग्स सुरक्षित हो गईं' : 'Business settings saved')
                            : (res['error']?.toString() ?? 'Save failed')),
                        backgroundColor: res['success'] == true ? GBColors.success : GBColors.error,
                      ),
                    );
                    if (res['success'] == true) Navigator.of(context).pop();
                  },
            child: Text(isHi ? 'सेटिंग्स सहेजें' : 'Save Business Settings', style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// 7. VENDOR NOTIFICATION SETTINGS SCREEN
// ============================================================================
class VendorNotificationSettingsScreen extends StatefulWidget {
  const VendorNotificationSettingsScreen({super.key});

  @override
  State<VendorNotificationSettingsScreen> createState() => _VendorNotificationSettingsScreenState();
}

class _VendorNotificationSettingsScreenState extends State<VendorNotificationSettingsScreen> {
  bool _orderAlerts = true;
  bool _lowStockAlerts = true;
  bool _payoutAlerts = true;
  bool _soundEnabled = true;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      if (!mounted) return;
      setState(() {
        _orderAlerts = prefs.getBool('gb_v_notif_orders') ?? true;
        _lowStockAlerts = prefs.getBool('gb_v_notif_stock') ?? true;
        _payoutAlerts = prefs.getBool('gb_v_notif_payout') ?? true;
        _soundEnabled = prefs.getBool('gb_v_notif_sound') ?? true;
      });
    });
  }

  Future<void> _savePref(String key, bool val) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(key, val);
  }

  @override
  Widget build(BuildContext context) {
    final isHi = VendorStateProvider.of(context).isHindi;
    return Scaffold(
      appBar: AppBar(title: Text(isHi ? 'नोटिफिकेशन सेटिंग्स' : 'Notification Settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SwitchListTile(
            title: Text(isHi ? 'नए ऑर्डर की सूचना' : 'New Order Alerts', style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(isHi ? 'नया ऑर्डर आने पर तुरंत अलर्ट पाएं' : 'Instant alert whenever customer places an order'),
            value: _orderAlerts,
            activeThumbColor: GBColors.primary,
            onChanged: (v) {
              setState(() => _orderAlerts = v);
              _savePref('gb_v_notif_orders', v);
            },
          ),
          SwitchListTile(
            title: Text(isHi ? 'कम स्टॉक चेतावनी' : 'Low Stock Alerts', style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(isHi ? 'सामान कम होने पर रिमाइंडर पाएं' : 'Remind when item count drops to 5 or below'),
            value: _lowStockAlerts,
            activeThumbColor: GBColors.primary,
            onChanged: (v) {
              setState(() => _lowStockAlerts = v);
              _savePref('gb_v_notif_stock', v);
            },
          ),
          SwitchListTile(
            title: Text(isHi ? 'पेआउट व सेटलमेंट सूचना' : 'Settlement & Payout Updates', style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(isHi ? 'बैंक में पैसे भेजे जाने पर सूचना' : 'Notify when settlement payout is recorded'),
            value: _payoutAlerts,
            activeThumbColor: GBColors.primary,
            onChanged: (v) {
              setState(() => _payoutAlerts = v);
              _savePref('gb_v_notif_payout', v);
            },
          ),
          SwitchListTile(
            title: Text(isHi ? 'अलर्ट आवाज़' : 'Order Bell Sound', style: const TextStyle(fontWeight: FontWeight.w700)),
            value: _soundEnabled,
            activeThumbColor: GBColors.primary,
            onChanged: (v) {
              setState(() => _soundEnabled = v);
              _savePref('gb_v_notif_sound', v);
            },
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// 8. VENDOR HELP & SUPPORT TICKET SCREEN (contact@apnagaonbazaar.in)
// ============================================================================
class VendorSupportScreen extends StatefulWidget {
  const VendorSupportScreen({super.key});

  @override
  State<VendorSupportScreen> createState() => _VendorSupportScreenState();
}

class _VendorSupportScreenState extends State<VendorSupportScreen> {
  final ImagePicker _picker = ImagePicker();
  List<Map<String, dynamic>> _tickets = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadTickets());
  }

  Future<void> _loadTickets() async {
    setState(() => _loading = true);
    final list = await VendorStateProvider.of(context).fetchSupportTickets();
    if (!mounted) return;
    setState(() {
      _tickets = list;
      _loading = false;
    });
  }

  Future<void> _showCreateTicketSheet() async {
    final state = VendorStateProvider.of(context);
    final isHi = state.isHindi;
    String category = 'Order Issue';
    String? selectedOrderId;
    final subjectCtrl = TextEditingController();
    final msgCtrl = TextEditingController();
    String? uploadedUrl;
    bool uploadingImg = false;
    bool submitting = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDlg) => Padding(
          padding: EdgeInsets.fromLTRB(18, 18, 18, 22 + MediaQuery.of(context).viewInsets.bottom),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(isHi ? 'नई सहायता टिकट दर्ज करें' : 'Raise Support Ticket', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: category,
                  decoration: InputDecoration(
                    labelText: isHi ? 'समस्या का प्रकार *' : 'Issue Category *',
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  items: [
                    DropdownMenuItem(value: 'Order Issue', child: Text(isHi ? 'ऑर्डर संबंधी समस्या' : 'Order Issue')),
                    DropdownMenuItem(value: 'Payment / Settlement', child: Text(isHi ? 'भुगतान / पेआउट समस्या' : 'Payment / Settlement')),
                    DropdownMenuItem(value: 'KYC / Verification', child: Text(isHi ? 'केवाईसी / सत्यापन' : 'KYC / Verification')),
                    DropdownMenuItem(value: 'Catalog / Product', child: Text(isHi ? 'प्रोडक्ट / कैटलॉग' : 'Catalog / Product')),
                    DropdownMenuItem(value: 'App Bug', child: Text(isHi ? 'ऐप में तकनीकी दिक्कत' : 'App Issue / Bug')),
                    DropdownMenuItem(value: 'Other', child: Text(isHi ? 'अन्य' : 'Other')),
                  ],
                  onChanged: (v) {
                    if (v != null) setDlg(() => category = v);
                  },
                ),
                if (state.storeOrders.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String?>(
                    initialValue: selectedOrderId,
                    decoration: InputDecoration(
                      labelText: isHi ? 'ऑर्डर चुनें (वैकल्पिक)' : 'Related Order (Optional)',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    items: [
                      DropdownMenuItem<String?>(value: null, child: Text(isHi ? 'कोई विशेष ऑर्डर नहीं' : 'No specific order')),
                      ...state.storeOrders.take(15).map((o) => DropdownMenuItem<String?>(
                            value: o.id,
                            child: Text('${o.id} • ₹${o.totalAmount.toStringAsFixed(0)}'),
                          )),
                    ],
                    onChanged: (v) => setDlg(() => selectedOrderId = v),
                  ),
                ],
                const SizedBox(height: 10),
                TextField(
                  controller: subjectCtrl,
                  decoration: InputDecoration(
                    labelText: isHi ? 'विषय *' : 'Subject *',
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: msgCtrl,
                  maxLines: 3,
                  decoration: InputDecoration(
                    labelText: isHi ? 'समस्या विस्तार से लिखें *' : 'Describe your issue *',
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    OutlinedButton.icon(
                      onPressed: uploadingImg
                          ? null
                          : () async {
                              final f = await _picker.pickImage(source: ImageSource.gallery, maxWidth: 1200, imageQuality: 85);
                              if (f == null) return;
                              final bytes = await f.readAsBytes();
                              setDlg(() => uploadingImg = true);
                              final url = await state.uploadSupportScreenshot(bytes, f.name);
                              setDlg(() {
                                uploadingImg = false;
                                uploadedUrl = url;
                              });
                            },
                      icon: const Icon(Icons.attach_file, size: 17),
                      label: Text(
                        uploadingImg
                            ? (isHi ? 'अपलोड हो रहा है...' : 'Uploading...')
                            : (uploadedUrl != null ? (isHi ? 'स्क्रीनशॉट संलग्न ✓' : 'Screenshot Attached ✓') : (isHi ? 'स्क्रीनशॉट जोड़ें' : 'Attach Screenshot')),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 14)),
                    onPressed: submitting || uploadingImg
                        ? null
                        : () async {
                            if (subjectCtrl.text.trim().length < 3 || msgCtrl.text.trim().length < 5) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(isHi ? 'कृपया विषय और विवरण दोनों लिखें' : 'Enter subject and description'), backgroundColor: GBColors.error),
                              );
                              return;
                            }
                            setDlg(() => submitting = true);
                            final res = await state.submitSupportTicket(
                              orderId: selectedOrderId,
                              category: category,
                              subject: subjectCtrl.text.trim(),
                              message: msgCtrl.text.trim(),
                              attachmentUrl: uploadedUrl,
                            );
                            if (!context.mounted) return;
                            setDlg(() => submitting = false);
                            if (res['success'] == true) {
                              Navigator.of(ctx).pop();
                              final tId = (res['ticket']?['id'] ?? '').toString();
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(isHi ? 'सहायता टिकट $tId दर्ज हो गया' : 'Support ticket $tId submitted'),
                                  backgroundColor: GBColors.success,
                                ),
                              );
                              _loadTickets();
                            } else {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(res['error']?.toString() ?? 'Failed'), backgroundColor: GBColors.error),
                              );
                            }
                          },
                    child: Text(isHi ? 'टिकट सबमिट करें' : 'Submit Support Ticket', style: const TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openTicketThread(String ticketId) async {
    final state = VendorStateProvider.of(context);
    final isHi = state.isHindi;
    final detail = await state.fetchTicketDetail(ticketId);
    if (!mounted || detail == null) return;
    final replyCtrl = TextEditingController();
    bool sending = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDlg) {
          final msgs = (detail['messages'] as List<dynamic>?) ?? [];
          return Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 20 + MediaQuery.of(context).viewInsets.bottom),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${detail['id']} • ${detail['subject']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                Text('${detail['category']} • ${detail['status']}', style: const TextStyle(fontSize: 12, color: Colors.grey)),
                const Divider(height: 18),
                SizedBox(
                  height: 220,
                  child: ListView(
                    children: msgs.map((m) {
                      final mm = m as Map<String, dynamic>;
                      final isAdmin = (mm['sender_role'] ?? '').toString().toUpperCase() == 'ADMIN';
                      return Align(
                        alignment: isAdmin ? Alignment.centerLeft : Alignment.centerRight,
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: isAdmin ? Colors.grey.shade200 : GBColors.primary.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(isAdmin ? 'Admin Support' : (isHi ? 'आप' : 'You'), style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800)),
                              const SizedBox(height: 2),
                              Text((mm['message'] ?? '').toString(), style: const TextStyle(fontSize: 13)),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: replyCtrl,
                        decoration: InputDecoration(
                          hintText: isHi ? 'जवाब लिखें...' : 'Write a reply...',
                          isDense: true,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: sending
                          ? null
                          : () async {
                              if (replyCtrl.text.trim().isEmpty) return;
                              setDlg(() => sending = true);
                              final ok = await state.replySupportTicket(ticketId, replyCtrl.text.trim());
                              if (!context.mounted) return;
                              setDlg(() => sending = false);
                              if (ok) {
                                Navigator.of(ctx).pop();
                                _loadTickets();
                              }
                            },
                      child: Text(isHi ? 'भेजें' : 'Send'),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isHi = VendorStateProvider.of(context).isHindi;
    return Scaffold(
      appBar: AppBar(title: Text(isHi ? 'मदद और सहायता' : 'Help & Support')),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: GBColors.primary,
        foregroundColor: Colors.white,
        onPressed: _showCreateTicketSheet,
        icon: const Icon(Icons.add_comment_outlined),
        label: Text(isHi ? 'नया टिकट' : 'New Ticket'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: ListTile(
              leading: const CircleAvatar(
                backgroundColor: GBColors.primary,
                child: Icon(Icons.mail_outline, color: Colors.white),
              ),
              title: Text(isHi ? 'मदद टीम ईमेल' : 'Vendor Support Email', style: const TextStyle(fontWeight: FontWeight.w800)),
              subtitle: const Text('support@apnagaonbazaar.in'),
              trailing: const Icon(Icons.open_in_new, color: GBColors.primary),
              onTap: () async {
                final uri = Uri.parse('mailto:support@apnagaonbazaar.in?subject=GaonDukaan%20Vendor%20Support');
                if (await canLaunchUrl(uri)) await launchUrl(uri);
              },
            ),
          ),
          const SizedBox(height: 16),
          Text(isHi ? 'आपके मदद टिकट' : 'Your Support Tickets', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
          const SizedBox(height: 10),
          if (_loading)
            const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
          else if (_tickets.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Text(
                  isHi
                      ? 'अभी तक कोई टिकट दर्ज नहीं किया गया है। किसी भी समस्या के लिए नीचे "नया टिकट" दबाएँ।'
                      : 'No support tickets yet. Tap "New Ticket" below whenever you need help.',
                  style: const TextStyle(color: Colors.grey, fontSize: 13),
                ),
              ),
            )
          else
            ..._tickets.map((t) {
              final status = (t['status'] ?? 'OPEN').toString();
              return Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  title: Text((t['subject'] ?? '').toString(), style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text('${t['id']} • ${t['category'] ?? ''}'),
                  trailing: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: status == 'RESOLVED' || status == 'CLOSED'
                          ? Colors.green.withValues(alpha: 0.12)
                          : Colors.orange.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(status, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800)),
                  ),
                  onTap: () => _openTicketThread((t['id'] ?? '').toString()),
                ),
              );
            }),
          const SizedBox(height: 70),
        ],
      ),
    );
  }
}

// ============================================================================
// 9. VENDOR ACCOUNT SETTINGS SCREEN (Logout & Delete Account live cleanly here)
// ============================================================================
class VendorAccountSettingsScreen extends StatelessWidget {
  const VendorAccountSettingsScreen({super.key});

  bool _hasActiveOrders(VendorAppState state) {
    const terminal = {'DELIVERED', 'CANCELLED', 'REJECTED', 'REFUNDED'};
    return state.storeOrders.any((o) => !terminal.contains(o.status.toUpperCase()));
  }

  @override
  Widget build(BuildContext context) {
    final state = VendorStateProvider.of(context);
    final isHi = state.isHindi;
    final hasActive = _hasActiveOrders(state);

    return Scaffold(
      appBar: AppBar(title: Text(isHi ? 'खाता सेटिंग्स' : 'Account Settings')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Card(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: ListTile(
              leading: const Icon(Icons.phone_android, color: GBColors.primary),
              title: Text(isHi ? 'लॉगिन मोबाइल नंबर' : 'Login Phone Number', style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(state.currentUser?.phone ?? ''),
            ),
          ),
          const SizedBox(height: 18),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red.shade700,
              foregroundColor: Colors.white,
              minimumSize: const Size.fromHeight(48),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            icon: const Icon(Icons.logout),
            label: Text(isHi ? 'लॉगआउट करें' : 'Logout', style: const TextStyle(fontWeight: FontWeight.bold)),
            onPressed: () {
              showDialog(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: Text(isHi ? 'लॉगआउट की पुष्टि करें' : 'Confirm Logout'),
                  content: Text(isHi ? 'क्या आप सच में अपने अकाउंट से लॉगआउट करना चाहते हैं?' : 'Are you sure you want to log out?'),
                  actions: [
                    TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(isHi ? 'नहीं' : 'Cancel')),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
                      onPressed: () async {
                        Navigator.of(ctx).pop();
                        await state.logout();
                        if (!context.mounted) return;
                        Navigator.of(context).pushAndRemoveUntil(
                          MaterialPageRoute(builder: (_) => const VendorAuthScreen()),
                          (r) => false,
                        );
                      },
                      child: Text(isHi ? 'लॉगआउट' : 'Logout'),
                    ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 14),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.red.shade800,
              side: BorderSide(color: Colors.red.shade300),
              minimumSize: const Size.fromHeight(48),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            icon: const Icon(Icons.delete_forever_outlined),
            label: Text(
              isHi ? 'दुकानदार अकाउंट हमेशा के लिए हटाएँ' : 'Delete Vendor Account & Data',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            onPressed: () {
              if (hasActive) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      isHi
                          ? 'अभी चालू ऑर्डर मौजूद हैं। सभी ऑर्डर पूरे होने के बाद ही अकाउंट हटाया जा सकता है।'
                          : 'Active orders are still open. Complete pending deliveries before deleting your account.',
                    ),
                    backgroundColor: GBColors.error,
                  ),
                );
                return;
              }
              showDialog(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: Text(isHi ? 'दुकानदार अकाउंट हटाएँ?' : 'Delete Vendor Account?'),
                  content: Text(
                    isHi
                        ? 'आपका स्टोर प्रोफ़ाइल, केवाईसी जानकारी व पेआउट विवरण स्थायी रूप से हट जाएंगे। कानून के तहत पूरे हो चुके ऑर्डर/कर रिकॉर्ड सुरक्षित रखे जाते हैं।'
                        : 'Your store profile, KYC metadata, and payout account will be permanently erased. Completed order/tax records are retained strictly as required by law.',
                  ),
                  actions: [
                    TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(isHi ? 'रद्द करें' : 'Cancel')),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(backgroundColor: Colors.red.shade800, foregroundColor: Colors.white),
                      onPressed: () async {
                        Navigator.of(ctx).pop();
                        final result = await state.deleteAccount();
                        if (!context.mounted) return;
                        if (result['success'] == true) {
                          Navigator.of(context).pushAndRemoveUntil(
                            MaterialPageRoute(builder: (_) => const VendorAuthScreen()),
                            (r) => false,
                          );
                        } else {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(result['message'] as String? ?? 'Error deleting account'),
                              backgroundColor: GBColors.error,
                            ),
                          );
                        }
                      },
                      child: Text(isHi ? 'हमेशा के लिए हटाएँ' : 'Delete Permanently'),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// 10. VENDOR ABOUT APPLICATION SCREEN
// ============================================================================
class VendorAboutScreen extends StatelessWidget {
  const VendorAboutScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final isHi = VendorStateProvider.of(context).isHindi;
    return Scaffold(
      appBar: AppBar(title: Text(isHi ? 'ऐप के बारे में' : 'About Application')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Center(
            child: CircleAvatar(
              radius: 36,
              backgroundColor: GBColors.primary,
              child: Icon(Icons.storefront_rounded, color: Colors.white, size: 38),
            ),
          ),
          const SizedBox(height: 12),
          Center(
            child: Text(
              isHi ? 'गाँव दुकान — दुकानदार ऐप' : 'Gaon Dukaan — Vendor App',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
            ),
          ),
          const Center(child: Text('Version 2.1.0 • Apna GaonBazaar', style: TextStyle(color: Colors.grey, fontSize: 12.5))),
          const SizedBox(height: 20),
          ListTile(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: Colors.grey.shade300)),
            leading: const Icon(Icons.verified_outlined, color: Colors.green),
            title: Text(isHi ? '0% कमीशन नियम' : '0% Vendor Commission Policy'),
            subtitle: Text(isHi ? 'आपकी कमाई पर कोई प्लेटफ़ॉर्म कमीशन नहीं लिया जाता' : 'Customers pay only ₹3/order platform fee; ₹0 commission on vendor items'),
          ),
          const SizedBox(height: 10),
          ListTile(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: Colors.grey.shade300)),
            leading: const Icon(Icons.email_outlined, color: GBColors.primary),
            title: Text(isHi ? 'मदद के लिए ईमेल' : 'Official Support Email'),
            subtitle: const Text('support@apnagaonbazaar.in'),
          ),
          const SizedBox(height: 10),
          ListTile(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: Colors.grey.shade300)),
            leading: const Icon(Icons.public, color: GBColors.primary),
            title: Text(isHi ? 'दुकानदार वेबसाइट' : 'Vendor Website'),
            subtitle: const Text('https://dukaan.apnagaonbazaar.in'),
          ),
        ],
      ),
    );
  }
}
