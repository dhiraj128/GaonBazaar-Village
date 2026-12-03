import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as gmaps;
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' as osm;
import 'package:geolocator/geolocator.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import '../state/app_state.dart';

const String _compiledGoogleMapsKey = String.fromEnvironment('GOOGLE_MAPS_API_KEY');

bool get _hasValidGoogleMapsKey {
  final k = _compiledGoogleMapsKey.trim();
  return k.isNotEmpty &&
      k != 'AIzaSyGaonBazaarVillageMapsKeyMinapurMuzaffarpur' &&
      k != 'AIzaSyBqHZrBX7WMEw2vt5COVwfK7a4lZpGapMc';
}

class MapPickerScreen extends StatefulWidget {
  final GBAddress? existingAddress;

  const MapPickerScreen({super.key, this.existingAddress});

  @override
  State<MapPickerScreen> createState() => _MapPickerScreenState();
}

class _MapPickerScreenState extends State<MapPickerScreen> {
  // -1: GPS/manual choice; 0: select map pin; 1: complete address.
  int _step = -1;
  bool _hasSelectedPin = false;
  double? _gpsAccuracyMeters;

  gmaps.GoogleMapController? _googleMapController;
  final MapController _osmMapController = MapController();

  bool _isLocating = false;
  bool _isSearching = false;
  bool _isReverseGeocoding = false;
  bool _isSaving = false;

  // Selected Pin Coordinates & Live Store Serviceability
  double _currentLat = 26.2230;
  double _currentLng = 85.3520;
  String? _editingAddressId;
  String _selectedPlaceLabel = '';
  String _selectedVillage = '';
  String _tola = '';
  String _panchayat = '';
  String _postOffice = '';
  String _landmark = '';
  String _block = '';
  String _district = '';
  String _state = 'Bihar';
  String _pinCode = '';
  double _distanceKm = 0.0;
  int _nearbyStoreCount = 0;
  String? _serviceabilityMessage;
  bool _isServiceable = true;

  // Place Search State
  final _searchController = TextEditingController();
  List<Map<String, dynamic>> _searchResults = [];
  String? _searchWarning;
  Timer? _searchDebounce;
  Timer? _reverseDebounce;
  int _reverseSeq = 0;

  // Track which fields the user manually typed/corrected so reverse-geocode won't overwrite them
  final Set<String> _userEditedFields = {};

  // Manual Form Controllers
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _phoneController = TextEditingController();
  final _houseController = TextEditingController();
  final _tolaController = TextEditingController();
  final _villageController = TextEditingController();
  final _landmarkController = TextEditingController();
  final _panchayatController = TextEditingController();
  final _postOfficeController = TextEditingController();
  final _blockController = TextEditingController();
  final _districtController = TextEditingController();
  final _stateController = TextEditingController(text: 'Bihar');
  final _pinController = TextEditingController();
  String _addressLabel = 'Home';

  bool _coordsInitialized = false;

  @override
  void initState() {
    super.initState();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppStateProvider.of(context);
    if (!_coordsInitialized) {
      _coordsInitialized = true;
      final seed = widget.existingAddress ?? (state.hasConfirmedAddress ? state.selectedAddress : null);
      if (widget.existingAddress != null) {
        _loadAddressIntoState(widget.existingAddress!, editExisting: true);
      } else if (seed != null) {
        _currentLat = seed.latitude != 0.0 ? seed.latitude : _currentLat;
        _currentLng = seed.longitude != 0.0 ? seed.longitude : _currentLng;
        _selectedVillage = seed.village;
        _tola = seed.tola ?? '';
        _landmark = seed.landmark ?? '';
        _panchayat = seed.panchayat ?? '';
        _postOffice = seed.postOffice ?? '';
        _block = seed.block;
        _district = seed.district;
        _state = seed.state.isNotEmpty ? seed.state : 'Bihar';
        _pinCode = seed.pinCode ?? '';
        _selectedPlaceLabel = seed.readableAddress;
        _syncFormControllersFromState(force: true);
      }
      // Do not silently geocode a default map center as the customer's address.
      if (widget.existingAddress != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _calculateServiceability();
        });
      }
    }
    if (_nameController.text.isEmpty && state.currentUser != null) {
      final currentUserName = state.currentUser?.name;
      if (currentUserName != null && currentUserName.isNotEmpty) {
        _nameController.text = currentUserName;
      }
      _phoneController.text = state.currentUser!.phone;
    }
  }

  void _loadAddressIntoState(GBAddress addr, {required bool editExisting}) {
    _step = 0;
    _hasSelectedPin = true;
    _gpsAccuracyMeters = null;
    _editingAddressId = editExisting ? addr.id : null;
    _addressLabel = addr.title.isNotEmpty ? addr.title : 'Home';
    _currentLat = addr.latitude != 0.0 ? addr.latitude : 26.2230;
    _currentLng = addr.longitude != 0.0 ? addr.longitude : 85.3520;
    _selectedVillage = addr.village;
    _tola = addr.tola ?? '';
    _landmark = addr.landmark ?? '';
    _panchayat = addr.panchayat ?? '';
    _postOffice = addr.postOffice ?? '';
    _block = addr.block;
    _district = addr.district;
    _state = addr.state.isNotEmpty ? addr.state : 'Bihar';
    _pinCode = addr.pinCode ?? '';
    _selectedPlaceLabel = addr.readableAddress;

    _userEditedFields.clear();
    if (addr.recipientName.isNotEmpty) _nameController.text = addr.recipientName;
    if (addr.phone.isNotEmpty) _phoneController.text = addr.phone;
    _houseController.text = addr.houseNumber ?? '';
    _syncFormControllersFromState(force: true);
    if (editExisting) {
      _userEditedFields.addAll(['village', 'tola', 'landmark', 'panchayat', 'post_office', 'block', 'district', 'state', 'pin_code']);
    }
  }

  void _syncFormControllersFromState({bool force = false}) {
    void setIfAllowed(String key, TextEditingController ctrl, String value) {
      if (force || !_userEditedFields.contains(key)) {
        ctrl.text = value;
      }
    }

    setIfAllowed('tola', _tolaController, _tola);
    setIfAllowed('village', _villageController, _selectedVillage);
    setIfAllowed('landmark', _landmarkController, _landmark);
    setIfAllowed('panchayat', _panchayatController, _panchayat);
    setIfAllowed('post_office', _postOfficeController, _postOffice);
    setIfAllowed('block', _blockController, _block);
    setIfAllowed('district', _districtController, _district);
    setIfAllowed('state', _stateController, _state);
    setIfAllowed('pin_code', _pinController, _pinCode);
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _reverseDebounce?.cancel();
    _searchController.dispose();
    _nameController.dispose();
    _phoneController.dispose();
    _houseController.dispose();
    _tolaController.dispose();
    _villageController.dispose();
    _landmarkController.dispose();
    _panchayatController.dispose();
    _postOfficeController.dispose();
    _blockController.dispose();
    _districtController.dispose();
    _stateController.dispose();
    _pinController.dispose();
    super.dispose();
  }

  Future<void> _calculateServiceability() async {
    if (_currentLat == 0.0 && _currentLng == 0.0) {
      if (mounted) {
        setState(() {
          _distanceKm = 0.0;
          _nearbyStoreCount = 0;
          _isServiceable = false;
          _serviceabilityMessage = 'Select a valid pin on the map or use GPS.';
        });
      }
      return;
    }
    try {
      final state = AppStateProvider.of(context);
      final res = await state.apiClient.checkAddressServiceability(
        latitude: _currentLat,
        longitude: _currentLng,
      );
      if (res.isSuccess && res.data != null && mounted) {
        final d = res.data!;
        final dist = (d['distance_km'] as num?)?.toDouble() ?? 0.0;
        final count = (d['nearby_store_count'] as num?)?.toInt() ?? 0;
        setState(() {
          _distanceKm = dist;
          _nearbyStoreCount = count;
          _isServiceable = d['is_serviceable'] == true;
          _serviceabilityMessage = d['message']?.toString();
        });
      }
    } catch (_) {}
  }

  Future<void> _reverseGeocodePin(double lat, double lng) async {
    final seq = ++_reverseSeq;
    if (mounted) setState(() => _isReverseGeocoding = true);
    try {
      final state = AppStateProvider.of(context);
      final res = await state.apiClient.reverseGeocodeCoordinates(lat, lng);
      if (!mounted || seq != _reverseSeq) return;
      if (res.isSuccess && res.data != null) {
        final d = res.data!;
        final village = (d['village'] ?? '').toString().trim();
        final tola = (d['tola'] ?? '').toString().trim();
        final panchayat = (d['panchayat'] ?? '').toString().trim();
        final postOffice = (d['post_office'] ?? '').toString().trim();
        final block = (d['block'] ?? '').toString().trim();
        final district = (d['district'] ?? '').toString().trim();
        final st = (d['state'] ?? '').toString().trim();
        final pin = (d['pin_code'] ?? '').toString().trim();
        final lm = (d['landmark'] ?? '').toString().trim();
        final formatted = (d['formatted_address'] ?? d['display_name'] ?? '').toString().trim();

        setState(() {
          if (village.isNotEmpty && !_userEditedFields.contains('village')) _selectedVillage = village;
          if (tola.isNotEmpty && !_userEditedFields.contains('tola')) _tola = tola;
          if (panchayat.isNotEmpty && !_userEditedFields.contains('panchayat')) _panchayat = panchayat;
          if (postOffice.isNotEmpty && !_userEditedFields.contains('post_office')) _postOffice = postOffice;
          if (block.isNotEmpty && !_userEditedFields.contains('block')) _block = block;
          if (district.isNotEmpty && !_userEditedFields.contains('district')) _district = district;
          if (st.isNotEmpty && !_userEditedFields.contains('state')) _state = st;
          if (pin.isNotEmpty && !_userEditedFields.contains('pin_code')) _pinCode = pin;
          if (lm.isNotEmpty && !_userEditedFields.contains('landmark')) _landmark = lm;
          if (formatted.isNotEmpty) {
            _selectedPlaceLabel = formatted;
          }
          _syncFormControllersFromState();
        });
      }
    } catch (_) {
    } finally {
      if (mounted && seq == _reverseSeq) {
        setState(() => _isReverseGeocoding = false);
      }
    }
  }

  void _onSearchQueryChanged(String value) {
    // Only query the geocoding service when the user explicitly submits a search.
    setState(() {
      _searchResults = [];
      _searchWarning = null;
    });
  }

  Future<void> _performPlaceSearch([String? overrideQuery]) async {
    final q = (overrideQuery ?? _searchController.text).trim();
    if (q.length < 2) return;
    setState(() {
      _isSearching = true;
      _searchWarning = null;
    });
    try {
      final state = AppStateProvider.of(context);
      final res = await state.apiClient.searchAddressPlaces(q, lat: _currentLat, lng: _currentLng);
      if (!mounted) return;
      if (res.isSuccess && res.data != null) {
        setState(() {
          _searchResults = res.data!;
          if (_searchResults.isEmpty) {
            _searchWarning = 'No matching village or place found. Try a nearby town/PIN or tap directly on the map.';
          }
        });
      } else {
        setState(() {
          _searchResults = [];
          _searchWarning = res.errorMessage ?? 'Unable to search places right now. Use map pin or manual entry.';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _searchResults = [];
          _searchWarning = 'Place search unreachable. Move map pin or enter details manually.';
        });
      }
    } finally {
      if (mounted) setState(() => _isSearching = false);
    }
  }

  void _selectSearchResult(Map<String, dynamic> item) {
    final lat = (item['latitude'] as num?)?.toDouble();
    final lng = (item['longitude'] as num?)?.toDouble();
    if (lat == null || lng == null) return;

    FocusScope.of(context).unfocus();
    _userEditedFields.clear();
    setState(() {
      _searchResults = [];
      _searchWarning = null;
      _searchController.text = (item['village'] ?? item['display_name'] ?? '').toString();
      _selectedPlaceLabel = (item['display_name'] ?? '').toString();
      _selectedVillage = (item['village'] ?? '').toString();
      _tola = (item['tola'] ?? '').toString();
      _panchayat = (item['panchayat'] ?? '').toString();
      _postOffice = (item['post_office'] ?? '').toString();
      _block = (item['block'] ?? '').toString();
      _district = (item['district'] ?? '').toString();
      final st = (item['state'] ?? '').toString();
      if (st.isNotEmpty) _state = st;
      _pinCode = (item['pin_code'] ?? '').toString();
      _landmark = (item['landmark'] ?? '').toString();
      _syncFormControllersFromState(force: true);
    });
    _movePinToCoordinates(lat, lng, triggerReverseGeocode: false);
    _reverseGeocodePin(lat, lng);
  }

  void _clearAutoFilledAddress() {
    if (!_userEditedFields.contains('village')) _selectedVillage = '';
    if (!_userEditedFields.contains('tola')) _tola = '';
    if (!_userEditedFields.contains('panchayat')) _panchayat = '';
    if (!_userEditedFields.contains('post_office')) _postOffice = '';
    if (!_userEditedFields.contains('block')) _block = '';
    if (!_userEditedFields.contains('district')) _district = '';
    if (!_userEditedFields.contains('state')) _state = '';
    if (!_userEditedFields.contains('pin_code')) _pinCode = '';
    if (!_userEditedFields.contains('landmark')) _landmark = '';
    _selectedPlaceLabel = '';
    _syncFormControllersFromState();
  }

  void _movePinToCoordinates(double lat, double lng, {bool triggerReverseGeocode = true}) {
    if (!lat.isFinite || !lng.isFinite || lat < -90 || lat > 90 || lng < -180 || lng > 180) return;
    // Invalidate any geocoding response for the previous pin.
    _reverseSeq++;
    setState(() {
      if (triggerReverseGeocode) _clearAutoFilledAddress();
      _currentLat = lat;
      _currentLng = lng;
      _hasSelectedPin = true;
      _gpsAccuracyMeters = null;
    });

    if (_googleMapController != null) {
      try {
        _googleMapController!.animateCamera(
          gmaps.CameraUpdate.newLatLng(gmaps.LatLng(lat, lng)),
        );
      } catch (_) {}
    }

    try {
      _osmMapController.move(osm.LatLng(lat, lng), _osmMapController.camera.zoom);
    } catch (_) {}

    _calculateServiceability();
    if (triggerReverseGeocode) {
      _reverseDebounce?.cancel();
      _reverseDebounce = Timer(const Duration(milliseconds: 350), () {
        if (mounted) _reverseGeocodePin(lat, lng);
      });
    }
  }

  Future<void> _fetchDeviceGpsLocation() async {
    setState(() => _isLocating = true);
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Device GPS is turned off. Please enable location in phone settings.'),
              backgroundColor: GBColors.warning,
            ),
          );
        }
        return;
      }
      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Location access denied. Choose Another Location to set the pin manually.')),
          );
        }
        return;
      }
      if (permission == LocationPermission.deniedForever) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Location permission is permanently denied. Enable it in App Settings.'),
              backgroundColor: GBColors.error,
            ),
          );
        }
        return;
      }
      if (permission == LocationPermission.whileInUse || permission == LocationPermission.always) {
        final pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.best,
            timeLimit: Duration(seconds: 20),
          ),
        );
        if (!mounted) return;
        setState(() {
          _clearAutoFilledAddress();
          _step = 0;
        });
        _movePinToCoordinates(pos.latitude, pos.longitude, triggerReverseGeocode: false);
        setState(() => _gpsAccuracyMeters = pos.accuracy);
        await _reverseGeocodePin(pos.latitude, pos.longitude);
        if (mounted) {
          final accuracy = pos.accuracy.round();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(accuracy > 100
                  ? 'GPS accuracy is about ±$accuracy m. Zoom in and adjust your delivery pin before continuing.'
                  : 'Location found (accuracy about ±$accuracy m). Adjust the pin if needed.'),
              duration: const Duration(seconds: 4),
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not obtain GPS location: $e'),
            backgroundColor: GBColors.error,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isLocating = false);
      }
    }
  }

  void _proceedToAddressDetails() {
    if (!_hasSelectedPin || (_currentLat == 0.0 && _currentLng == 0.0)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select a valid location on the map.'),
          backgroundColor: GBColors.error,
        ),
      );
      return;
    }
    _syncFormControllersFromState();
    setState(() => _step = 1);
  }

  Future<void> _saveAndConfirmAddress() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isSaving = true);
    try {
      final state = AppStateProvider.of(context);
      final phoneVal = _phoneController.text.trim().isNotEmpty
          ? _phoneController.text.trim()
          : (state.currentUser?.phone ?? '');
      final nameVal = _nameController.text.trim().isNotEmpty
          ? _nameController.text.trim()
          : (state.currentUser?.name ?? 'Customer');

      final addr = GBAddress(
        id: _editingAddressId ?? 'addr_${DateTime.now().millisecondsSinceEpoch}',
        userId: state.currentUser?.id ?? 'usr_guest',
        title: _addressLabel,
        recipientName: nameVal,
        phone: phoneVal,
        latitude: _currentLat,
        longitude: _currentLng,
        village: _villageController.text.trim(),
        tola: _tolaController.text.trim(),
        landmark: _landmarkController.text.trim(),
        houseNumber: _houseController.text.trim(),
        panchayat: _panchayatController.text.trim(),
        postOffice: _postOfficeController.text.trim(),
        block: _blockController.text.trim(),
        district: _districtController.text.trim(),
        state: _stateController.text.trim(),
        pinCode: _pinController.text.trim(),
        isDefault: true,
      );

      final success = _editingAddressId != null
          ? await state.updateExistingAddress(addr)
          : await state.saveAddress(addr);
      if (!mounted) return;

      if (success) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Address saved successfully (पता सफलतापूर्वक सहेजा गया)'),
            backgroundColor: GBColors.success,
          ),
        );
        Navigator.of(context).pop(true);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not save address. Please check phone/village and connection.'),
            backgroundColor: GBColors.error,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error saving address: $e'),
            backgroundColor: GBColors.error,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  void _showSavedAddressesSheet(GBLocalizations loc, bool isDark) {
    final state = AppStateProvider.of(context);
    final saved = state.savedAddresses;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: isDark ? GBColors.cardDark : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
          constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.7),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.bookmark_outline, color: GBColors.primary),
                  const SizedBox(width: 8),
                  Text(
                    loc.isHindi ? 'सहेजे गए पते (${saved.length})' : 'Saved Addresses (${saved.length})',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                ],
              ),
              const Divider(height: 20),
              if (saved.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Center(
                    child: Text(
                      loc.isHindi ? 'कोई सहेजा गया पता नहीं है।' : 'No saved addresses yet.',
                      style: const TextStyle(color: Colors.grey),
                    ),
                  ),
                )
              else
                Expanded(
                  child: ListView.builder(
                    itemCount: saved.length,
                    itemBuilder: (context, idx) {
                      final item = saved[idx];
                      final isSelected = item.id == state.selectedAddress.id;
                      return Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: isSelected ? GBColors.primary : Colors.grey.shade300,
                            width: isSelected ? 2 : 1,
                          ),
                          color: isSelected ? GBColors.primary.withValues(alpha: 0.05) : null,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              item.title.toLowerCase() == 'work' ? Icons.work_outline : Icons.home_outlined,
                              color: GBColors.primary,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Text(
                                        item.title,
                                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                                      ),
                                      if (isSelected) ...[
                                        const SizedBox(width: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: GBColors.primary.withValues(alpha: 0.12),
                                            borderRadius: BorderRadius.circular(4),
                                          ),
                                          child: Text(
                                            loc.isHindi ? 'सक्रिय' : 'Active',
                                            style: const TextStyle(fontSize: 10, color: GBColors.primary, fontWeight: FontWeight.bold),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    item.readableAddress,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 11, color: Colors.grey),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: loc.isHindi ? 'संपादित करें' : 'Edit',
                              icon: const Icon(Icons.edit_outlined, size: 18),
                              onPressed: () {
                                Navigator.of(ctx).pop();
                                _loadAddressIntoState(item, editExisting: true);
                                setState(() => _step = 1);
                              },
                            ),
                            TextButton(
                              onPressed: () {
                                state.setAddress(item);
                                Navigator.of(ctx).pop();
                                Navigator.of(this.context).pop(true);
                              },
                              child: Text(
                                loc.isHindi ? 'चुनें' : 'Select',
                                style: const TextStyle(fontWeight: FontWeight.bold),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final loc = GBLocalizations.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final state = AppStateProvider.of(context);

    return PopScope(
      canPop: _step == -1 || (widget.existingAddress != null && _step == 0),
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_step == 1) {
          setState(() => _step = 0);
        } else if (_step == 0 && widget.existingAddress == null) {
          setState(() => _step = -1);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            _step == -1
                ? (loc.isHindi ? 'नया पता जोड़ें' : 'Add New Address')
                : _step == 0
                ? (loc.isHindi ? 'डिलीवरी स्थान चुनें' : 'Choose Delivery Location')
                : (_editingAddressId != null
                    ? (loc.isHindi ? 'पता संपादित करें' : 'Edit Address Details')
                    : (loc.isHindi ? 'पते का विवरण जोड़ें' : 'Add Address Details')),
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () {
              if (_step == 1) {
                setState(() => _step = 0);
              } else if (_step == 0 && widget.existingAddress == null) {
                setState(() => _step = -1);
              } else {
                Navigator.of(context).pop();
              }
            },
          ),
          actions: [
            if (_step <= 0 && state.savedAddresses.isNotEmpty)
              TextButton.icon(
                icon: const Icon(Icons.bookmark_outline, size: 18),
                label: Text(
                  loc.isHindi ? 'सहेजे गए (${state.savedAddresses.length})' : 'Saved (${state.savedAddresses.length})',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                ),
                onPressed: () => _showSavedAddressesSheet(loc, isDark),
              ),
          ],
        ),
        body: _step == -1
            ? _buildLocationChoice(loc, isDark)
            : _step == 0
                ? _buildStep0LocationPicker(loc, isDark)
                : _buildStep1AddressDetails(loc, isDark),
      ),
    );
  }

  Widget _buildLocationChoice(GBLocalizations loc, bool isDark) {
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
        children: [
          const SizedBox(height: 14),
          Center(
            child: CircleAvatar(
              radius: 40,
              backgroundColor: GBColors.primary.withValues(alpha: 0.1),
              child: const Icon(Icons.location_on_rounded, size: 46, color: GBColors.primary),
            ),
          ),
          const SizedBox(height: 30),
          Text(
            loc.isHindi ? 'आप कहाँ डिलीवरी चाहते हैं?' : 'Where do you want us to deliver?',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 12),
          Text(
            loc.isHindi
                ? 'मैप पर सही जगह चुनें, ताकि आपका ऑर्डर सही पते पर पहुँचे।'
                : 'Choose the right map location so we can deliver your order to the correct address.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, height: 1.5, color: isDark ? Colors.white70 : Colors.black54),
          ),
          const SizedBox(height: 34),
          SizedBox(
            height: 54,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary, foregroundColor: Colors.white),
              onPressed: _isLocating ? null : _fetchDeviceGpsLocation,
              icon: _isLocating
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                  : const Icon(Icons.my_location_rounded),
              label: Text(loc.isHindi ? 'वर्तमान लोकेशन इस्तेमाल करें' : 'Use Current Location'),
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 54,
            child: OutlinedButton.icon(
              onPressed: _isLocating ? null : () => setState(() {
                _step = 0;
                _hasSelectedPin = false;
                _gpsAccuracyMeters = null;
                _userEditedFields.clear();
                _clearAutoFilledAddress();
              }),
              icon: const Icon(Icons.search_rounded),
              label: Text(loc.isHindi ? 'दूसरी लोकेशन चुनें' : 'Choose Another Location'),
            ),
          ),
          const SizedBox(height: 24),
          Text(
            loc.isHindi
                ? 'पिन को घर तक ले जाएँ। गलत गांव या लैंडमार्क का नाम बाद में सही कर सकते हैं।'
                : 'Move the pin to your doorstep. You can correct village and landmark names before saving.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: isDark ? Colors.white60 : Colors.black54),
          ),
        ],
      ),
    );
  }

  // STEP 0: Interactive Map & Real Place Search
  Widget _buildStep0LocationPicker(GBLocalizations loc, bool isDark) {
    final useGoogleSdk = !kIsWeb &&
        _hasValidGoogleMapsKey &&
        (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

    return Column(
      children: [
        // Real Location Search Bar (Town, Village, Tola, PIN)
        Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          color: isDark ? GBColors.surfaceDark : Colors.grey.shade50,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _searchController,
                onChanged: _onSearchQueryChanged,
                onSubmitted: (value) => _performPlaceSearch(value),
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: loc.isHindi
                      ? 'गांव, टोला, शहर, लैंडमार्क या पिनकोड खोजें...'
                      : 'Search village, town, tola, landmark or PIN...',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: loc.isHindi ? 'स्थान खोजें' : 'Search location',
                        icon: const Icon(Icons.arrow_forward_rounded),
                        onPressed: _isSearching ? null : () => _performPlaceSearch(),
                      ),
                      if (_isSearching)
                        const Padding(
                          padding: EdgeInsets.all(10),
                          child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                        ),
                      if (_searchController.text.isNotEmpty)
                        IconButton(
                          icon: const Icon(Icons.clear, size: 18),
                          onPressed: () {
                            _searchController.clear();
                            setState(() {
                              _searchResults = [];
                              _searchWarning = null;
                            });
                          },
                        ),
                    ],
                  ),
                  filled: true,
                  fillColor: isDark ? GBColors.cardDark : Colors.white,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
              if (_searchWarning != null && _searchResults.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Row(
                    children: [
                      const Icon(Icons.info_outline, size: 14, color: Colors.orange),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _searchWarning!,
                          style: const TextStyle(fontSize: 11, color: Colors.orange),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),

        // Interactive Map + Search Dropdown Overlay
        Expanded(
          child: Stack(
            children: [
              if (useGoogleSdk)
                gmaps.GoogleMap(
                  initialCameraPosition: gmaps.CameraPosition(
                    target: gmaps.LatLng(_currentLat, _currentLng),
                    zoom: _gpsAccuracyMeters == null ? 15.0 : 18.0,
                  ),
                  onMapCreated: (ctrl) => _googleMapController = ctrl,
                  markers: _hasSelectedPin ? {
                    gmaps.Marker(
                      markerId: const gmaps.MarkerId('delivery_pin'),
                      position: gmaps.LatLng(_currentLat, _currentLng),
                      draggable: true,
                      onDragEnd: (pos) => _movePinToCoordinates(pos.latitude, pos.longitude),
                    ),
                  } : <gmaps.Marker>{},
                  onTap: (pos) => _movePinToCoordinates(pos.latitude, pos.longitude),
                  myLocationEnabled: false,
                  myLocationButtonEnabled: false,
                  zoomControlsEnabled: false,
                )
              else
                _buildInteractiveOsmMap(isDark),

              Positioned(
                left: 14,
                top: 14,
                right: 14,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: Material(
                    color: isDark ? GBColors.cardDark : Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    elevation: 2,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                      child: Text(
                        loc.isHindi ? 'पिन को घर के सही स्थान पर रखें' : 'Move the pin to your delivery doorstep',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ),
              ),

              // "Use My Current Location" GPS FAB
              Positioned(
                right: 14,
                bottom: 14,
                child: FloatingActionButton.extended(
                  heroTag: 'gps_fab',
                  backgroundColor: isDark ? GBColors.cardDark : Colors.white,
                  foregroundColor: GBColors.primary,
                  elevation: 4,
                  onPressed: _isLocating ? null : _fetchDeviceGpsLocation,
                  icon: _isLocating
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.my_location, size: 20),
                  label: Text(
                    loc.isHindi ? 'मेरी लोकेशन' : 'Use My Location',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12),
                  ),
                ),
              ),

              // Live Search Results Dropdown
              if (_searchResults.isNotEmpty)
                Positioned(
                  left: 12,
                  right: 12,
                  top: 6,
                  child: Material(
                    elevation: 6,
                    borderRadius: BorderRadius.circular(12),
                    color: isDark ? GBColors.cardDark : Colors.white,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 240),
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: _searchResults.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (_, idx) {
                          final item = _searchResults[idx];
                          final subtitleParts = [
                            item['tola'],
                            item['block'],
                            item['district'],
                            item['state'],
                            item['pin_code'],
                          ].where((e) => e != null && e.toString().trim().isNotEmpty).join(', ');
                          return ListTile(
                            dense: true,
                            leading: const Icon(Icons.place_outlined, color: GBColors.primary, size: 20),
                            title: Text(
                              (item['village'] ?? '').toString().isNotEmpty
                                  ? item['village'].toString()
                                  : (item['display_name'] ?? 'Location').toString(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                            ),
                            subtitle: subtitleParts.isNotEmpty
                                ? Text(subtitleParts, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11))
                                : null,
                            onTap: () => _selectSearchResult(item),
                          );
                        },
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),

        // Bottom Pin Summary + Proceed CTA
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: isDark ? GBColors.cardDark : Colors.white,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.08),
                blurRadius: 12,
                offset: const Offset(0, -3),
              ),
            ],
          ),
          child: SafeArea(
            top: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.location_on, color: GBColors.primary, size: 26),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  !_hasSelectedPin
                                      ? (loc.isHindi ? 'पिन चुनें' : 'Select a pin')
                                      : _selectedVillage.isNotEmpty
                                      ? _selectedVillage
                                      : (_isReverseGeocoding
                                          ? (loc.isHindi ? 'स्थान खोजा जा रहा है...' : 'Detecting place name...')
                                          : (loc.isHindi ? 'चयनित स्थान' : 'Pinned Location')),
                                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                                ),
                              ),
                              if (_isReverseGeocoding)
                                const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                ),
                            ],
                          ),
                          if (_selectedPlaceLabel.isNotEmpty)
                            Text(
                              _selectedPlaceLabel,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: isDark ? Colors.grey.shade400 : Colors.grey.shade700),
                            ),
                          const SizedBox(height: 2),
                          Text(
                            !_hasSelectedPin
                                ? (loc.isHindi ? 'मैप पर टैप करें या जगह खोजें' : 'Tap the map or search for a location')
                                : _gpsAccuracyMeters != null
                                    ? 'GPS accuracy: about ±${_gpsAccuracyMeters!.round()} m. Adjust the pin if needed.'
                                    : (loc.isHindi ? 'घर के सही स्थान पर पिन सेट करें' : 'Adjust the pin to your doorstep'),
                            style: TextStyle(fontSize: 12, color: isDark ? Colors.white70 : Colors.black54),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: GBColors.primary,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: _hasSelectedPin ? _proceedToAddressDetails : null,
                    child: Text(
                      loc.isHindi ? 'इस स्थान की पुष्टि करें' : 'Confirm Pin & Add Address',
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildInteractiveOsmMap(bool isDark) {
    final center = osm.LatLng(_currentLat, _currentLng);
    return Stack(
      children: [
        FlutterMap(
          mapController: _osmMapController,
          options: MapOptions(
            initialCenter: center,
            initialZoom: _gpsAccuracyMeters == null ? 15.0 : 18.0,
            onTap: (_, latLng) => _movePinToCoordinates(latLng.latitude, latLng.longitude),
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'com.gaonbazaar.customer',
              errorTileCallback: (_, __, ___) {},
            ),
            MarkerLayer(
              markers: [
                if (_hasSelectedPin) Marker(
                  point: center,
                  width: 56,
                  height: 56,
                  child: const Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.location_on, size: 42, color: GBColors.primary),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
        // Zoom controls
        Positioned(
          left: 14,
          bottom: 18,
          child: Column(
            children: [
              Material(
                elevation: 2,
                borderRadius: BorderRadius.circular(8),
                color: isDark ? GBColors.cardDark : Colors.white,
                child: Column(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.add, size: 18),
                      onPressed: () {
                        final zoom = (_osmMapController.camera.zoom + 1).clamp(3.0, 18.5);
                        _osmMapController.move(osm.LatLng(_currentLat, _currentLng), zoom);
                      },
                    ),
                    const Divider(height: 1),
                    IconButton(
                      icon: const Icon(Icons.remove, size: 18),
                      onPressed: () {
                        final zoom = (_osmMapController.camera.zoom - 1).clamp(3.0, 18.5);
                        _osmMapController.move(osm.LatLng(_currentLat, _currentLng), zoom);
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.85),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: const Text(
                  '© OpenStreetMap contributors',
                  style: TextStyle(fontSize: 9, color: Colors.black87),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // STEP 1: Manual Rural Address Form (House, Tola, Village, Panchayat, PO, Block, District, State, PIN)
  Widget _buildStep1AddressDetails(GBLocalizations loc, bool isDark) {
    return Form(
      key: _formKey,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Selected Pin Summary Card
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: GBColors.primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: GBColors.primary.withValues(alpha: 0.3)),
            ),
            child: Row(
              children: [
                const Icon(Icons.pin_drop, color: GBColors.primary, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _villageController.text.trim().isNotEmpty
                            ? _villageController.text.trim()
                            : (_selectedVillage.isNotEmpty ? _selectedVillage : 'Selected Coordinates'),
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                      ),
                      Text(
                        '${_currentLat.toStringAsFixed(4)}, ${_currentLng.toStringAsFixed(4)}',
                        style: const TextStyle(fontSize: 11, color: Colors.grey),
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: () => setState(() => _step = 0),
                  child: Text(
                    loc.isHindi ? 'पिन बदलें' : 'Change Pin',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          Text(
            loc.isHindi ? 'प्राप्तकर्ता का विवरण' : 'Recipient Details',
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
          ),
          const SizedBox(height: 10),

          TextFormField(
            controller: _nameController,
            decoration: InputDecoration(
              labelText: loc.tr('contact_name'),
              prefixIcon: const Icon(Icons.person_outline),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
            validator: (val) => (val == null || val.trim().isEmpty) ? 'Name is required' : null,
          ),
          const SizedBox(height: 12),

          TextFormField(
            controller: _phoneController,
            keyboardType: TextInputType.phone,
            decoration: InputDecoration(
              labelText: loc.tr('contact_phone'),
              prefixIcon: const Icon(Icons.phone_outlined),
              prefixText: '+91 ',
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
            validator: (val) {
              if (val == null || val.trim().isEmpty) return 'Phone number is required';
              if (!RegExp(r'^[6-9]\d{9}$').hasMatch(val.trim())) return 'Enter a valid 10-digit mobile number';
              return null;
            },
          ),
          const SizedBox(height: 16),

          Text(
            loc.isHindi ? 'गांव, टोला व घर का पूरा पता' : 'Village, Tola & Local Directions',
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
          ),
          const SizedBox(height: 10),

          TextFormField(
            controller: _houseController,
            decoration: InputDecoration(
              labelText: loc.isHindi ? 'मकान नं. / स्थानीय निर्देश' : 'House No. / Local Directions',
              hintText: loc.isHindi ? 'जैसे: घर सं. 14, पीपल पेड़ के सामने' : 'e.g. House 14, opposite Peepal tree',
              prefixIcon: const Icon(Icons.home_outlined),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
          const SizedBox(height: 12),

          TextFormField(
            controller: _tolaController,
            onChanged: (_) => _userEditedFields.add('tola'),
            decoration: InputDecoration(
              labelText: loc.isHindi ? 'टोला / वार्ड / मोहल्ला' : 'Tola / Ward / Mohalla',
              hintText: loc.isHindi ? 'जैसे: पूरब टोला, वार्ड 4' : 'e.g. Purab Tola, Ward 4',
              prefixIcon: const Icon(Icons.holiday_village_outlined),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
          const SizedBox(height: 12),

          TextFormField(
            controller: _villageController,
            onChanged: (_) => _userEditedFields.add('village'),
            decoration: InputDecoration(
              labelText: loc.tr('village_name'),
              prefixIcon: const Icon(Icons.location_city_outlined),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
            validator: (val) => (val == null || val.trim().isEmpty) ? 'Village / Town name is required' : null,
          ),
          const SizedBox(height: 12),

          TextFormField(
            controller: _landmarkController,
            onChanged: (_) => _userEditedFields.add('landmark'),
            decoration: InputDecoration(
              labelText: loc.tr('landmark'),
              prefixIcon: const Icon(Icons.place_outlined),
              hintText: 'e.g. Near Middle School / Shiv Mandir',
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
            validator: (val) => (val == null || val.trim().isEmpty) ? 'Landmark is required' : null,
          ),
          const SizedBox(height: 12),

          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: _panchayatController,
                  onChanged: (_) => _userEditedFields.add('panchayat'),
                  decoration: InputDecoration(
                    labelText: loc.isHindi ? 'ग्राम पंचायत' : 'Gram Panchayat',
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextFormField(
                  controller: _postOfficeController,
                  onChanged: (_) => _userEditedFields.add('post_office'),
                  decoration: InputDecoration(
                    labelText: loc.isHindi ? 'डाकघर' : 'Post Office',
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: _blockController,
                  onChanged: (_) => _userEditedFields.add('block'),
                  decoration: InputDecoration(
                    labelText: loc.tr('block'),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextFormField(
                  controller: _districtController,
                  onChanged: (_) => _userEditedFields.add('district'),
                  decoration: InputDecoration(
                    labelText: loc.tr('district'),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: _stateController,
                  onChanged: (_) => _userEditedFields.add('state'),
                  decoration: InputDecoration(
                    labelText: loc.isHindi ? 'राज्य' : 'State',
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextFormField(
                  controller: _pinController,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  onChanged: (_) => _userEditedFields.add('pin_code'),
                  decoration: InputDecoration(
                    labelText: loc.tr('pincode'),
                    counterText: '',
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  validator: (val) {
                    final v = (val ?? '').trim();
                    if (v.isNotEmpty && !RegExp(r'^\d{6}$').hasMatch(v)) {
                      return '6-digit PIN';
                    }
                    return null;
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          Text(
            loc.tr('address_label'),
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: ['Home', 'Work', 'Shop', 'Other'].map((lbl) {
              return ChoiceChip(
                label: Text(lbl),
                selected: _addressLabel == lbl,
                onSelected: (_) => setState(() => _addressLabel = lbl),
              );
            }).toList(),
          ),
          const SizedBox(height: 22),

          SizedBox(
            width: double.infinity,
            height: 50,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: GBColors.primary,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: _isSaving ? null : _saveAndConfirmAddress,
              child: _isSaving
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
                    )
                  : Text(
                      loc.isHindi ? 'पता सहेजें और पुष्टि करें' : 'Save & Confirm Address',
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                    ),
            ),
          ),
          const SizedBox(height: 20),
        ],
      ),
    );
  }
}
