import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:google_maps_flutter/google_maps_flutter.dart' as gmaps;
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' as osm;
import 'package:geolocator/geolocator.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import '../state/app_state.dart';

const String _compiledGoogleMapsKey = String.fromEnvironment('GOOGLE_MAPS_API_KEY');
const MethodChannel _mapsConfigChannel = MethodChannel('com.gaonbazaar.customer/maps_config');

bool get _hasValidGoogleMapsKey {
  final k = _compiledGoogleMapsKey.trim();
  return k.isNotEmpty &&
      k.startsWith('AIza') &&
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
  // Step 0: Choose Delivery Location on Map
  // Step 1: Add / Edit Address Details
  int _step = 0;

  gmaps.GoogleMapController? _googleMapController;
  bool _hasManifestGoogleMapsKey = false;
  bool _forceOsmFallback = false;
  gmaps.MapType _googleMapType = gmaps.MapType.normal;
  double _googleZoom = 15.5;
  bool _googlePanningByUser = false;
  bool _suppressNextCameraIdle = false;
  double? _pendingCameraLat;
  double? _pendingCameraLng;
  final MapController _osmMapController = MapController();
  final TileProvider _osmTileProvider = NetworkTileProvider(
    headers: {
      'User-Agent': 'ApnaGaonBazaar/1.0 (+https://www.apnagaonbazaar.in)',
    },
  );

  bool _isLocating = false;
  bool _isSearching = false;
  bool _isReverseGeocoding = false;
  bool _isSaving = false;
  bool _lookingUpPin = false;

  // Map Tile Layer & Diagnostics State
  String _tileLayerMode = 'street'; // 'street' | 'satellite' | 'osm'
  int _tileErrorCount = 0;
  bool _tileErrorDismissed = false;
  int _mapTileVersion = 0;
  List<Map<String, dynamic>> _postalOffices = [];

  static final RegExp _highwayPattern = RegExp(
    r'(?:^|\b)(?:NH|SH|MDR|AH|NE)[-\s]*\d+[A-Z]?(?:\b|$)|\b(?:national\s+highway|state\s+highway|expressway)\b',
    caseSensitive: false,
  );

  String _sanitizeClientLandmark(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || _highwayPattern.hasMatch(trimmed)) return '';
    return trimmed;
  }

  static final RegExp _poiPrefixPattern = RegExp(
    r'^(?:sub[\s-]*cent(?:re|er)|aphc|phc|hwc|health\s+sub[\s-]*cent(?:re|er)|'
    r'primary\s+school|middle\s+school|high\s+school|govt\.?\s+school|'
    r'anganwadi(?:\s+cent(?:re|er))?|gram\s+panchayat|panchayat\s+bhavan|post\s+office)'
    r'[\s,:\-]*',
    caseSensitive: false,
  );

  static const Map<String, String> _ruralVillageSpellings = {
    'chatursi': 'Chaturshi',
    'benaghara': 'Banghara',
    'tubanaghara': 'Banghara',
    'tubnaghara': 'Banghara',
    'bangiyara': 'Banghara',
    'bangiyra': 'Banghara',
    'dubangra': 'Banghara',
    'sivay patti': 'Siwaipatti',
  };

  String _normalizeVillageName(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    return _ruralVillageSpellings[trimmed.toLowerCase()] ?? trimmed;
  }

  String _extractVillageHintFromDisplay(String displayName, String blockName, String districtName) {
    if (displayName.trim().isEmpty) return '';
    var text = displayName.trim();
    // Handle POI prefix such as "SubCentre, Chatursi, NH527C, Minapur..."
    text = text.replaceFirst(_poiPrefixPattern, '');
    final tokens = text.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    for (final tok in tokens) {
      if (_highwayPattern.hasMatch(tok)) continue;
      if (RegExp(r'^\d{6}$').hasMatch(tok)) continue;
      final lower = tok.toLowerCase();
      if (lower == 'india' || lower == 'bihar') continue;
      if (blockName.isNotEmpty && lower == blockName.toLowerCase()) continue;
      if (districtName.isNotEmpty && lower == districtName.toLowerCase()) continue;
      if (lower == 'subcentre' || lower == 'sub centre' || lower == 'subcenter') continue;
      return _normalizeVillageName(tok);
    }
    return '';
  }

  List<String> _dedupeParts(List<String> parts) {
    final out = <String>[];
    for (final p in parts) {
      final t = p.trim();
      if (t.isEmpty) continue;
      if (!out.any((existing) => existing.toLowerCase() == t.toLowerCase())) {
        out.add(t);
      }
    }
    return out;
  }

  String _readableLocationSummary(GBLocalizations loc) {
    final parts = _dedupeParts([
      _tolaController.text.isNotEmpty ? _tolaController.text : _tola,
      _villageController.text.isNotEmpty ? _villageController.text : _selectedVillage,
      _blockController.text.isNotEmpty ? _blockController.text : _block,
      _districtController.text.isNotEmpty ? _districtController.text : _district,
      _stateController.text.isNotEmpty ? _stateController.text : _state,
    ]);
    final pin = (_pinController.text.isNotEmpty ? _pinController.text : _pinCode).trim();
    if (parts.isNotEmpty) {
      return pin.isNotEmpty ? '${parts.join(', ')} - $pin' : parts.join(', ');
    }
    if (_selectedPlaceLabel.trim().isNotEmpty) {
      return _selectedPlaceLabel.trim();
    }
    return loc.isHindi ? 'मानचित्र पर चयनित स्थान' : 'Selected Map Delivery Location';
  }

  // Selected Pin Coordinates & Live Store Serviceability
  double _currentLat = 26.2650;
  double _currentLng = 85.3200;
  double? _gpsAccuracyMeters;
  String? _editingAddressId;
  bool _programmaticMapMove = false;
  bool _isMapDragging = false;
  String _selectedPlaceLabel = '';
  String _selectedVillage = '';
  String _tola = '';
  String _street = '';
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
  final _searchFocusNode = FocusNode();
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
  final _streetController = TextEditingController();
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
    _checkAndroidManifestMapsKey();
    _calculateServiceability();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppStateProvider.of(context);
    if (!_coordsInitialized) {
      _coordsInitialized = true;
      final seed = widget.existingAddress ?? (state.hasConfirmedAddress ? state.selectedAddress : null);
      final shouldAutoLocate = widget.existingAddress == null &&
          (seed == null ||
              seed.village.trim().isEmpty ||
              seed.village.trim().toLowerCase() == 'minapur');
      if (widget.existingAddress != null) {
        _loadAddressIntoState(widget.existingAddress!, editExisting: true);
      } else if (shouldAutoLocate) {
        // Wait for live device GPS before showing any fallback village label (never flash stale 'Minapur').
        _isLocating = true;
        _selectedVillage = '';
        _tola = '';
        _street = '';
        _landmark = '';
        _panchayat = '';
        _postOffice = '';
        _block = '';
        _district = '';
        _pinCode = '';
        _selectedPlaceLabel = '';
      } else if (seed != null) {
        _currentLat = seed.latitude != 0.0 ? seed.latitude : _currentLat;
        _currentLng = seed.longitude != 0.0 ? seed.longitude : _currentLng;
        _selectedVillage = seed.village;
        _tola = seed.tola ?? '';
        _street = seed.street ?? '';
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
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _initializeLocationOnOpen(seed);
      });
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
    _editingAddressId = editExisting ? addr.id : null;
    _addressLabel = addr.title.isNotEmpty ? addr.title : 'Home';
    _currentLat = addr.latitude != 0.0 ? addr.latitude : 26.2650;
    _currentLng = addr.longitude != 0.0 ? addr.longitude : 85.3200;
    _selectedVillage = addr.village;
    _tola = addr.tola ?? '';
    _street = addr.street ?? '';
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
      _userEditedFields.addAll(['village', 'street', 'tola', 'landmark', 'panchayat', 'post_office', 'block', 'district', 'state', 'pin_code']);
    }
  }

  void _syncFormControllersFromState({bool force = false}) {
    void setIfAllowed(String key, TextEditingController ctrl, String value) {
      if (force || !_userEditedFields.contains(key)) {
        ctrl.text = value;
      }
    }

    setIfAllowed('street', _streetController, _street);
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
    _osmTileProvider.dispose();
    _osmMapController.dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    _nameController.dispose();
    _phoneController.dispose();
    _houseController.dispose();
    _streetController.dispose();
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
        final block = (d['block'] ?? '').toString().trim();
        final district = (d['district'] ?? '').toString().trim();
        final rawFormatted = (d['formatted_address'] ?? d['display_name'] ?? '').toString().trim();
        var village = _normalizeVillageName((d['village'] ?? '').toString());
        if (village.isNotEmpty && block.isNotEmpty && village.toLowerCase() == block.toLowerCase()) {
          // Reject block-level Minapur masking the actual rural village
          village = '';
        }
        if (village.isEmpty) {
          village = _extractVillageHintFromDisplay(rawFormatted, block, district);
        }
        final tola = (d['tola'] ?? '').toString().trim();
        final panchayat = (d['panchayat'] ?? '').toString().trim();
        final postOffice = (d['post_office'] ?? '').toString().trim();
        final st = (d['state'] ?? '').toString().trim();
        final pin = (d['pin_code'] ?? '').toString().trim();
        final stName = (d['street'] ?? '').toString().trim();
        final lm = _sanitizeClientLandmark((d['landmark'] ?? '').toString());
        final rawOffices = d['postal_post_offices'];
        final offices = rawOffices is List
            ? rawOffices.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
            : <Map<String, dynamic>>[];

        setState(() {
          if (village.isNotEmpty && !_userEditedFields.contains('village')) {
            _selectedVillage = village;
          } else if (!_userEditedFields.contains('village')) {
            _selectedVillage = '';
          }
          if (!_userEditedFields.contains('tola')) _tola = tola;
          if (!_userEditedFields.contains('street')) _street = stName;
          if (!_userEditedFields.contains('panchayat')) _panchayat = panchayat;
          if (!_userEditedFields.contains('post_office')) _postOffice = postOffice;
          if (block.isNotEmpty && !_userEditedFields.contains('block')) _block = block;
          if (district.isNotEmpty && !_userEditedFields.contains('district')) _district = district;
          if (st.isNotEmpty && !_userEditedFields.contains('state')) _state = st;
          if (pin.isNotEmpty && !_userEditedFields.contains('pin_code')) _pinCode = pin;
          if (!_userEditedFields.contains('landmark')) _landmark = lm;
          if (offices.isNotEmpty) _postalOffices = offices;
          if (rawFormatted.isNotEmpty) {
            _selectedPlaceLabel = rawFormatted;
          }
          _syncFormControllersFromState();
        });
        if (pin.length == 6 && _postalOffices.isEmpty) {
          unawaited(_lookupPostalPin(pin));
        }
      }
    } catch (_) {
    } finally {
      if (mounted && seq == _reverseSeq) {
        setState(() => _isReverseGeocoding = false);
      }
    }
  }

  Future<void> _lookupPostalPin(String rawPin) async {
    final pin = rawPin.replaceAll(RegExp(r'[^0-9]'), '');
    if (pin.length != 6 || _lookingUpPin) return;
    setState(() => _lookingUpPin = true);
    try {
      final state = AppStateProvider.of(context);
      final res = await state.apiClient.lookupPostalPincode(pin);
      List<Map<String, dynamic>> offices = <Map<String, dynamic>>[];
      if (res.isSuccess && res.data != null) {
        final rawOffices = res.data!['post_offices'];
        if (rawOffices is List) {
          offices = rawOffices.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        }
      } else {
        // Direct India Post fallback if staging backend doesn't yet expose /postal-pincode
        try {
          final poResp = await http
              .get(Uri.parse('https://api.postalpincode.in/pincode/$pin'))
              .timeout(const Duration(seconds: 6));
          if (poResp.statusCode == 200) {
            final decoded = jsonDecode(poResp.body);
            if (decoded is List && decoded.isNotEmpty && decoded[0]['Status'] == 'Success') {
              final rawPo = decoded[0]['PostOffice'];
              if (rawPo is List) {
                offices = rawPo
                    .whereType<Map>()
                    .map((po) => {
                          'name': (po['Name'] ?? '').toString(),
                          'block': (po['Block'] ?? '').toString(),
                          'district': (po['District'] ?? '').toString(),
                          'state': (po['State'] ?? '').toString(),
                        })
                    .where((e) => e['name']!.isNotEmpty)
                    .toList();
              }
            }
          }
        } catch (_) {}
      }
      if (!mounted) return;
      if (offices.isNotEmpty) {
        final vLow = _selectedVillage.trim().toLowerCase();
        Map<String, dynamic>? matchedPo;
        if (offices.length == 1) {
          matchedPo = offices.first;
        } else if (vLow.isNotEmpty) {
          for (final po in offices) {
            final poLow = _normalizeVillageName((po['name'] ?? '').toString()).toLowerCase();
            if (poLow == vLow || poLow.contains(vLow) || vLow.contains(poLow)) {
              matchedPo = po;
              break;
            }
          }
        }
        final metaPo = matchedPo ?? offices.first;
        setState(() {
          _postalOffices = offices;
          if (matchedPo != null &&
              !_userEditedFields.contains('post_office') &&
              (matchedPo['name'] ?? '').toString().isNotEmpty) {
            _postOffice = matchedPo['name'].toString();
            _postOfficeController.text = _postOffice;
          }
          if (!_userEditedFields.contains('block') &&
              (metaPo['block'] ?? '').toString().isNotEmpty &&
              metaPo['block'].toString() != 'NA') {
            _block = metaPo['block'].toString();
            _blockController.text = _block;
          }
          if (!_userEditedFields.contains('district') && (metaPo['district'] ?? '').toString().isNotEmpty) {
            _district = metaPo['district'].toString();
            _districtController.text = _district;
          }
          if (!_userEditedFields.contains('state') && (metaPo['state'] ?? '').toString().isNotEmpty) {
            _state = metaPo['state'].toString();
            _stateController.text = _state;
          }
        });
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _lookingUpPin = false);
    }
  }

  void _onSearchQueryChanged(String value) {
    _searchDebounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.length < 2) {
      setState(() {
        _searchResults = [];
        _searchWarning = null;
        _isSearching = false;
      });
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 450), () => _performPlaceSearch(trimmed));
  }

  String? _alternatePlaceQuery(String q) {
    final low = q.toLowerCase();
    for (final entry in _ruralVillageSpellings.entries) {
      if (low.contains(entry.key)) {
        return q.replaceAll(RegExp(RegExp.escape(entry.key), caseSensitive: false), entry.value);
      }
      if (low.contains(entry.value.toLowerCase())) {
        return q.replaceAll(RegExp(RegExp.escape(entry.value), caseSensitive: false), entry.key);
      }
    }
    return null;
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
      var res = await state.apiClient.searchAddressPlaces(q, lat: _currentLat, lng: _currentLng);
      var list = res.data ?? <Map<String, dynamic>>[];
      if (res.isSuccess && list.isEmpty) {
        final alt = _alternatePlaceQuery(q);
        if (alt != null && alt.toLowerCase() != q.toLowerCase()) {
          final altRes = await state.apiClient.searchAddressPlaces(alt, lat: _currentLat, lng: _currentLng);
          if (altRes.isSuccess && altRes.data != null && altRes.data!.isNotEmpty) {
            res = altRes;
            list = altRes.data!;
          }
        }
      }
      if (!mounted) return;
      if (res.isSuccess) {
        final cleaned = list.map((raw) {
          final item = Map<String, dynamic>.from(raw);
          final blk = (item['block'] ?? '').toString().trim();
          final dist = (item['district'] ?? '').toString().trim();
          var v = _normalizeVillageName((item['village'] ?? '').toString());
          if (v.isEmpty || (blk.isNotEmpty && v.toLowerCase() == blk.toLowerCase())) {
            final hint = _extractVillageHintFromDisplay((item['display_name'] ?? '').toString(), blk, dist);
            if (hint.isNotEmpty) v = hint;
          }
          if (v.isNotEmpty) item['village'] = v;
          return item;
        }).toList();
        setState(() {
          _searchResults = cleaned;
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
      _street = (item['street'] ?? '').toString();
      _landmark = _sanitizeClientLandmark((item['landmark'] ?? '').toString());
      _gpsAccuracyMeters = null;
      _syncFormControllersFromState(force: true);
    });
    _movePinToCoordinates(lat, lng, triggerReverseGeocode: false, targetZoom: 16.5);
  }

  Future<void> _initializeLocationOnOpen(GBAddress? seed) async {
    if (widget.existingAddress != null) {
      await _calculateServiceability();
      return;
    }

    // Attempt device GPS first whenever no specific address is being edited or if seeded location was empty/defaulted to Minapur
    final seedIsEmptyOrBlockFallback = seed == null ||
        seed.village.trim().isEmpty ||
        seed.village.trim().toLowerCase() == 'minapur';

    bool gpsUsed = false;
    if (seedIsEmptyOrBlockFallback) {
      gpsUsed = await _fetchDeviceGpsLocation(quietIfUnavailable: true);
    }

    if (!mounted) return;
    if (!gpsUsed) {
      await _calculateServiceability();
      if (seed == null || _selectedVillage.isEmpty) {
        await _reverseGeocodePin(_currentLat, _currentLng);
      }
    }
  }

  Future<void> _checkAndroidManifestMapsKey() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android || _hasValidGoogleMapsKey) {
      return;
    }
    try {
      final hasKey = await _mapsConfigChannel.invokeMethod<bool>('hasManifestApiKey');
      if (mounted && hasKey == true && !_hasManifestGoogleMapsKey) {
        setState(() => _hasManifestGoogleMapsKey = true);
      }
    } catch (_) {}
  }

  void _movePinToCoordinates(
    double lat,
    double lng, {
    bool triggerReverseGeocode = true,
    double? targetZoom,
    bool recenterOsmMap = true,
    bool animateCamera = true,
  }) {
    setState(() {
      _currentLat = lat;
      _currentLng = lng;
    });

    if (animateCamera && _googleMapController != null) {
      try {
        _suppressNextCameraIdle = true;
        _googleMapController!.animateCamera(
          targetZoom != null
              ? gmaps.CameraUpdate.newLatLngZoom(gmaps.LatLng(lat, lng), targetZoom)
              : gmaps.CameraUpdate.newLatLng(gmaps.LatLng(lat, lng)),
        );
      } catch (_) {}
    }

    if (recenterOsmMap) {
      _programmaticMapMove = true;
      try {
        _osmMapController.move(
          osm.LatLng(lat, lng),
          targetZoom ?? _osmMapController.camera.zoom,
        );
      } catch (_) {}
      Future.delayed(const Duration(milliseconds: 120), () {
        _programmaticMapMove = false;
      });
    }

    _calculateServiceability();
    if (triggerReverseGeocode) {
      _reverseDebounce?.cancel();
      _reverseDebounce = Timer(const Duration(milliseconds: 350), () {
        if (mounted) _reverseGeocodePin(lat, lng);
      });
    }
  }

  Future<bool> _fetchDeviceGpsLocation({bool quietIfUnavailable = false}) async {
    if (!mounted) return false;
    final isHi = GBLocalizations.of(context).isHindi;
    setState(() => _isLocating = true);
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled()
          .timeout(const Duration(seconds: 2), onTimeout: () => false);
      if (!serviceEnabled) {
        if (!quietIfUnavailable && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                isHi
                    ? 'डिवाइस GPS बंद है। कृपया फ़ोन सेटिंग्स में लोकेशन चालू करें।'
                    : 'Device GPS is turned off. Please enable location in phone settings.',
              ),
              backgroundColor: GBColors.warning,
            ),
          );
        }
        return false;
      }
      LocationPermission permission = await Geolocator.checkPermission()
          .timeout(const Duration(seconds: 2), onTimeout: () => LocationPermission.denied);
      if (permission == LocationPermission.denied && !quietIfUnavailable) {
        permission = await Geolocator.requestPermission()
            .timeout(const Duration(seconds: 15), onTimeout: () => LocationPermission.denied);
      }
      if (permission == LocationPermission.deniedForever) {
        if (!quietIfUnavailable && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                isHi
                    ? 'लोकेशन अनुमति स्थायी रूप से अस्वीकृत है। कृपया ऐप सेटिंग्स में अनुमति दें।'
                    : 'Location permission is permanently denied. Enable it in App Settings.',
              ),
              backgroundColor: GBColors.error,
            ),
          );
        }
        return false;
      }
      if (permission == LocationPermission.whileInUse || permission == LocationPermission.always) {
        Position? pos;
        try {
          pos = await Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high,
              timeLimit: Duration(seconds: 8),
            ),
          ).timeout(const Duration(seconds: 9));
        } catch (_) {
          pos = await Geolocator.getLastKnownPosition()
              .timeout(const Duration(seconds: 2), onTimeout: () => null);
        }
        if (pos == null || (pos.latitude == 0.0 && pos.longitude == 0.0)) {
          return false;
        }
        if (mounted) {
          setState(() => _gpsAccuracyMeters = pos!.accuracy);
        }
        if (!quietIfUnavailable) {
          _userEditedFields.clear();
        }
        _movePinToCoordinates(
          pos.latitude,
          pos.longitude,
          triggerReverseGeocode: false,
          targetZoom: 16.0,
        );
        await _reverseGeocodePin(pos.latitude, pos.longitude);
        await _calculateServiceability();
        if (!quietIfUnavailable && mounted) {
          final detected = _selectedVillage.trim().isNotEmpty
              ? _selectedVillage.trim()
              : '${pos.latitude.toStringAsFixed(4)}, ${pos.longitude.toStringAsFixed(4)}';
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                isHi
                    ? 'GPS लोकेशन प्राप्त: $detected (±${pos.accuracy.round()}m)'
                    : 'GPS location detected: $detected (±${pos.accuracy.round()}m)',
              ),
              backgroundColor: _isServiceable ? GBColors.success : GBColors.warning,
              duration: const Duration(seconds: 3),
            ),
          );
        }
        return true;
      }
    } catch (e) {
      if (!quietIfUnavailable && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isHi
                  ? 'GPS लोकेशन प्राप्त नहीं हो सकी: $e'
                  : 'Could not obtain GPS location: $e',
            ),
            backgroundColor: GBColors.error,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isLocating = false);
      }
    }
    return false;
  }

  void _proceedToAddressDetails() {
    final isHi = GBLocalizations.of(context).isHindi;
    if (_currentLat == 0.0 && _currentLng == 0.0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isHi
                ? 'कृपया मानचित्र पर एक मान्य स्थान चुनें।'
                : 'Please select a valid location on the map.',
          ),
          backgroundColor: GBColors.error,
        ),
      );
      return;
    }
    _syncFormControllersFromState();
    setState(() => _step = 1);
  }

  Future<void> _confirmPinDirectlyOrEdit(GBLocalizations loc) async {
    if (_currentLat == 0.0 && _currentLng == 0.0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(loc.isHindi ? 'कृपया मानचित्र पर एक मान्य स्थान चुनें।' : 'Please select a valid location on the map.'),
          backgroundColor: GBColors.error,
        ),
      );
      return;
    }

    final state = AppStateProvider.of(context);
    final resolvedPhone = _phoneController.text.trim().isNotEmpty
        ? _phoneController.text.trim()
        : (state.currentUser?.phone ?? '').trim();
    final resolvedName = _nameController.text.trim().isNotEmpty
        ? _nameController.text.trim()
        : (state.currentUser?.name?.trim().isNotEmpty == true ? state.currentUser!.name!.trim() : 'Customer');

    if (_villageController.text.trim().isEmpty && _selectedVillage.isNotEmpty) {
      _villageController.text = _selectedVillage;
    } else if (_villageController.text.trim().isEmpty && _tola.isNotEmpty) {
      _villageController.text = _tola;
    }
    if (_streetController.text.trim().isEmpty && _street.isNotEmpty) {
      _streetController.text = _street;
    }
    if (_landmarkController.text.trim().isEmpty && _landmark.isNotEmpty) {
      _landmarkController.text = _landmark;
    }
    if (_districtController.text.trim().isEmpty && _district.isNotEmpty) {
      _districtController.text = _district;
    }
    if (_stateController.text.trim().isEmpty && _state.isNotEmpty) {
      _stateController.text = _state;
    }
    if (_pinController.text.trim().isEmpty && _pinCode.isNotEmpty) {
      _pinController.text = _pinCode;
    }

    final validPhone = RegExp(r'^[6-9]\d{9}$').hasMatch(resolvedPhone);
    final hasVillage = _villageController.text.trim().isNotEmpty;

    if (!validPhone || !hasVillage) {
      _syncFormControllersFromState();
      setState(() => _step = 1);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            loc.isHindi
                ? 'पता सहेजने से पहले कृपया मोबाइल नंबर और गाँव/शहर की पुष्टि करें।'
                : 'Please complete the required Village/Locality and 10-digit Phone before saving.',
          ),
          backgroundColor: GBColors.warning,
        ),
      );
      return;
    }

    _nameController.text = resolvedName;
    _phoneController.text = resolvedPhone;
    await _persistAddressRecord(state, nameVal: resolvedName, phoneVal: resolvedPhone);
  }

  Future<void> _saveAndConfirmAddress() async {
    if (!_formKey.currentState!.validate()) return;
    final state = AppStateProvider.of(context);
    final phoneVal = _phoneController.text.trim().isNotEmpty
        ? _phoneController.text.trim()
        : (state.currentUser?.phone ?? '');
    final nameVal = _nameController.text.trim().isNotEmpty
        ? _nameController.text.trim()
        : (state.currentUser?.name ?? 'Customer');
    await _persistAddressRecord(state, nameVal: nameVal, phoneVal: phoneVal);
  }

  Future<void> _persistAddressRecord(
    CustomerAppState state, {
    required String nameVal,
    required String phoneVal,
  }) async {
    final loc = GBLocalizations.of(context);
    setState(() => _isSaving = true);
    try {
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
        street: _streetController.text.trim(),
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
          SnackBar(
            content: Text(
              loc.isHindi ? 'पता सफलतापूर्वक सहेजा गया' : 'Address saved successfully',
            ),
            backgroundColor: GBColors.success,
          ),
        );
        Navigator.of(context).pop(true);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              loc.isHindi
                  ? 'पता सहेजा नहीं जा सका। कृपया मोबाइल नंबर, गाँव और इंटरनेट जांचें।'
                  : 'Could not save address. Please check phone/village and connection.',
            ),
            backgroundColor: GBColors.error,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              loc.isHindi ? 'पता सहेजने में त्रुटि: $e' : 'Error saving address: $e',
            ),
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
      canPop: _step == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _step == 1) {
          setState(() => _step = 0);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            _step == 0
                ? (_editingAddressId != null
                    ? (loc.isHindi ? 'पता संपादित करें' : 'Edit Address')
                    : loc.tr('add_new_address'))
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
              } else {
                Navigator.of(context).pop();
              }
            },
          ),
          actions: [
            if (_step == 0 && state.savedAddresses.isNotEmpty)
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
        body: _step == 0 ? _buildStep0LocationPicker(loc, isDark) : _buildStep1AddressDetails(loc, isDark),
      ),
    );
  }

  // STEP 0: Strict Top-to-Bottom Vertical Flipkart-Style Mobile Location Flow
  Widget _buildStep0LocationPicker(GBLocalizations loc, bool isDark) {
    final useGoogleSdk = !kIsWeb &&
        !_forceOsmFallback &&
        (_hasValidGoogleMapsKey || _hasManifestGoogleMapsKey) &&
        (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

    final localityPrimary = _dedupeParts([
      _tola,
      _selectedVillage,
    ]).join(', ');
    final districtStateLine = _dedupeParts([
      _block,
      _district,
      _state,
    ]).join(', ');
    final districtPinLine = _pinCode.isNotEmpty
        ? (districtStateLine.isNotEmpty ? '$districtStateLine - $_pinCode' : 'PIN: $_pinCode')
        : districtStateLine;
    final landmarkStreetLine = [
      if (_street.isNotEmpty) _street,
      if (_landmark.isNotEmpty) _landmark,
    ].join(' • ');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Top Controls Stack: 1) Location Search Input, 2) Choose Another Location, 3) Use My Current Location
        Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: BoxDecoration(
            color: isDark ? GBColors.surfaceDark : Colors.grey.shade50,
            border: Border(
              bottom: BorderSide(color: isDark ? GBColors.borderDark : GBColors.borderLight),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              // 1. Full-width Location Search Input
              TextField(
                controller: _searchController,
                focusNode: _searchFocusNode,
                onChanged: _onSearchQueryChanged,
                onSubmitted: _performPlaceSearch,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: loc.isHindi
                      ? 'गाँव, टोला, शहर, गली, लैंडमार्क या पिनकोड खोजें...'
                      : 'Search village, town, locality, street or PIN...',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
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
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
              const SizedBox(height: 8),

              // 2. Full-width vertical action row: Choose Another Location
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  key: const Key('btn_choose_another_location'),
                  onPressed: () {
                    _searchController.clear();
                    setState(() {
                      _searchResults = [];
                      _searchWarning = null;
                    });
                    _searchFocusNode.requestFocus();
                  },
                  icon: const Icon(Icons.edit_location_alt_outlined, size: 18),
                  label: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      loc.tr('choose_another_location'),
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    alignment: Alignment.centerLeft,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                    backgroundColor: isDark ? GBColors.cardDark : Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ),
              const SizedBox(height: 8),

              // 3. Full-width vertical action row directly underneath: Use My Current Location
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  key: const Key('btn_use_current_location'),
                  onPressed: _isLocating ? null : _fetchDeviceGpsLocation,
                  icon: _isLocating
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.my_location, size: 18, color: GBColors.primary),
                  label: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      _isLocating
                          ? (loc.isHindi ? 'वर्तमान GPS स्थान खोजा जा रहा है...' : 'Detecting current GPS location...')
                          : loc.tr('use_my_current_location'),
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                        color: GBColors.primary,
                      ),
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    alignment: Alignment.centerLeft,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                    backgroundColor: GBColors.primary.withValues(alpha: 0.06),
                    side: BorderSide(color: GBColors.primary.withValues(alpha: 0.4)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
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

        // 4. Prominent Interactive Map + Search Results Overlay
        Expanded(
          child: Stack(
            children: [
              if (useGoogleSdk)
                gmaps.GoogleMap(
                  initialCameraPosition: gmaps.CameraPosition(
                    target: gmaps.LatLng(_currentLat, _currentLng),
                    zoom: _googleZoom,
                  ),
                  mapType: _googleMapType,
                  buildingsEnabled: true,
                  compassEnabled: true,
                  zoomGesturesEnabled: true,
                  scrollGesturesEnabled: true,
                  rotateGesturesEnabled: true,
                  onMapCreated: (ctrl) => _googleMapController = ctrl,
                  onCameraMoveStarted: () {
                    if (!_suppressNextCameraIdle) {
                      _googlePanningByUser = true;
                    }
                  },
                  onCameraMove: (pos) {
                    _pendingCameraLat = pos.target.latitude;
                    _pendingCameraLng = pos.target.longitude;
                    _googleZoom = pos.zoom;
                  },
                  onCameraIdle: () {
                    if (_suppressNextCameraIdle) {
                      _suppressNextCameraIdle = false;
                      _googlePanningByUser = false;
                      return;
                    }
                    if (_googlePanningByUser && _pendingCameraLat != null && _pendingCameraLng != null) {
                      _googlePanningByUser = false;
                      final dLat = (_pendingCameraLat! - _currentLat).abs();
                      final dLng = (_pendingCameraLng! - _currentLng).abs();
                      if (dLat > 0.00012 || dLng > 0.00012) {
                        _movePinToCoordinates(
                          _pendingCameraLat!,
                          _pendingCameraLng!,
                          animateCamera: false,
                        );
                      }
                    }
                  },
                  markers: {
                    gmaps.Marker(
                      markerId: const gmaps.MarkerId('delivery_pin'),
                      position: gmaps.LatLng(_currentLat, _currentLng),
                      draggable: true,
                      onDragEnd: (pos) => _movePinToCoordinates(pos.latitude, pos.longitude),
                    ),
                  },
                  onTap: (pos) => _movePinToCoordinates(pos.latitude, pos.longitude),
                  myLocationEnabled: true,
                  myLocationButtonEnabled: false,
                  zoomControlsEnabled: false,
                )
              else
                _buildInteractiveOsmMap(isDark),

              if (useGoogleSdk)
                Positioned(
                  right: 12,
                  bottom: 14,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Material(
                        elevation: 3,
                        borderRadius: BorderRadius.circular(20),
                        color: isDark ? GBColors.cardDark : Colors.white,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(20),
                          onTap: () {
                            setState(() {
                              _googleMapType = _googleMapType == gmaps.MapType.normal
                                  ? gmaps.MapType.hybrid
                                  : gmaps.MapType.normal;
                            });
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  _googleMapType == gmaps.MapType.normal ? Icons.satellite_alt : Icons.map_outlined,
                                  size: 16,
                                  color: GBColors.primary,
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  _googleMapType == gmaps.MapType.normal
                                      ? (loc.isHindi ? 'सैटेलाइट' : 'Satellite')
                                      : (loc.isHindi ? 'सड़क मैप' : 'Standard'),
                                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Material(
                        elevation: 3,
                        borderRadius: BorderRadius.circular(10),
                        color: isDark ? GBColors.cardDark : Colors.white,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            InkWell(
                              onTap: () => _googleMapController?.animateCamera(gmaps.CameraUpdate.zoomIn()),
                              child: const Padding(
                                padding: EdgeInsets.all(8),
                                child: Icon(Icons.add, size: 20),
                              ),
                            ),
                            const Divider(height: 1, thickness: 1),
                            InkWell(
                              onTap: () => _googleMapController?.animateCamera(gmaps.CameraUpdate.zoomOut()),
                              child: const Padding(
                                padding: EdgeInsets.all(8),
                                child: Icon(Icons.remove, size: 20),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      Material(
                        elevation: 3,
                        shape: const CircleBorder(),
                        color: isDark ? GBColors.cardDark : Colors.white,
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: _isLocating ? null : () => _fetchDeviceGpsLocation(),
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Icon(
                              Icons.my_location,
                              size: 20,
                              color: _isLocating ? Colors.grey : GBColors.primary,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

              // Store Serviceability Badge (8.0 km from approved online stores)
              Positioned(
                left: 12,
                top: 12,
                right: 12,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                    decoration: BoxDecoration(
                      color: isDark ? GBColors.cardDark.withValues(alpha: 0.95) : Colors.white.withValues(alpha: 0.95),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: _isServiceable ? GBColors.success : GBColors.warning,
                        width: 1.5,
                      ),
                      boxShadow: const [
                        BoxShadow(color: Colors.black12, blurRadius: 4, offset: Offset(0, 2)),
                      ],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _isServiceable ? Icons.check_circle : Icons.info_outline,
                          size: 16,
                          color: _isServiceable ? GBColors.success : GBColors.warning,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            _isServiceable
                                ? (_nearbyStoreCount > 0
                                    ? (loc.isHindi
                                        ? '$_nearbyStoreCount दुकान यहाँ डिलीवरी के लिए उपलब्ध'
                                        : '$_nearbyStoreCount store(s) delivering here')
                                    : (loc.isHindi ? 'इस स्थान पर डिलीवरी उपलब्ध है' : 'Delivery available here'))
                                : (loc.isHindi
                                    ? '8 किमी में अभी कोई दुकान नहीं (आप पता सहेज सकते हैं)'
                                    : 'No store within 8 km yet (you can still save address)'),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: _isServiceable ? GBColors.success : Colors.orange.shade800,
                            ),
                          ),
                        ),
                      ],
                    ),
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
                            item['street'],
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

        // 5. Selected Delivery Location Summary Panel + Manual Edit + Confirm & Save Actions
        Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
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
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Text(
                      loc.tr('selected_delivery_location'),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.4,
                        color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight,
                      ),
                    ),
                    const Spacer(),
                    if (_gpsAccuracyMeters != null)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: GBColors.primary.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          'GPS ±${_gpsAccuracyMeters!.round()}m',
                          style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: GBColors.primary),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.location_on, color: GBColors.primary, size: 24),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  localityPrimary.isNotEmpty
                                      ? localityPrimary
                                      : ((_isLocating || _isReverseGeocoding)
                                          ? (loc.isHindi ? 'वर्तमान GPS स्थान खोजा जा रहा है...' : 'Detecting current GPS location...')
                                          : (loc.isHindi ? 'पिन किया गया स्थान' : 'Pinned Location')),
                                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (_isLocating || _isReverseGeocoding)
                                const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                ),
                            ],
                          ),
                          if (districtPinLine.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(
                                districtPinLine,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: isDark ? Colors.grey.shade300 : Colors.grey.shade800),
                              ),
                            ),
                          if (landmarkStreetLine.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(
                                '${loc.isHindi ? "सड़क/लैंडमार्क" : "Street/Landmark"}: $landmarkStreetLine',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 11, color: isDark ? Colors.grey.shade400 : Colors.grey.shade700),
                              ),
                            )
                          else if (_selectedPlaceLabel.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(
                                _selectedPlaceLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 11, color: isDark ? Colors.grey.shade400 : Colors.grey.shade700),
                              ),
                            ),
                          const SizedBox(height: 3),
                          Text(
                            _isServiceable
                                ? (_serviceabilityMessage ?? 'Delivery distance: ${_distanceKm.toStringAsFixed(1)} km')
                                : (_serviceabilityMessage ?? 'Outside current 8 km store delivery zone (address still savable)'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: _isServiceable ? GBColors.success : Colors.orange.shade800,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // Secondary Action: Edit Address Manually
                SizedBox(
                  width: double.infinity,
                  height: 44,
                  child: OutlinedButton.icon(
                    key: const Key('btn_edit_address_manually'),
                    onPressed: _proceedToAddressDetails,
                    icon: const Icon(Icons.edit_outlined, size: 17),
                    label: Text(
                      loc.tr('edit_address_manually'),
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                    ),
                    style: OutlinedButton.styleFrom(
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                ),
                const SizedBox(height: 8),

                // Primary Action: Confirm & Save Address
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    key: const Key('btn_confirm_save_address'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: GBColors.primary,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: _isSaving ? null : () => _confirmPinDirectlyOrEdit(loc),
                    child: _isSaving
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
                          )
                        : Text(
                            loc.tr('confirm_save_address'),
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
    final isHi = GBLocalizations.of(context).isHindi;
    final center = osm.LatLng(_currentLat, _currentLng);
    final urlTemplate = _tileLayerMode == 'satellite'
        ? 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}'
        : (_tileLayerMode == 'osm'
            ? 'https://tile.openstreetmap.org/{z}/{x}/{y}.png'
            : 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Street_Map/MapServer/tile/{z}/{y}/{x}');
    final attributionText = _tileLayerMode == 'osm' ? '© OpenStreetMap' : '© Esri, OpenStreetMap';
    final maxNativeZoom = _tileLayerMode == 'satellite' ? 17 : (_tileLayerMode == 'osm' ? 18 : 16);

    return Stack(
      children: [
        FlutterMap(
          key: ValueKey('gb_map_${_tileLayerMode}_$_mapTileVersion'),
          mapController: _osmMapController,
          options: MapOptions(
            initialCenter: center,
            initialZoom: 15.0,
            maxZoom: 18.5,
            minZoom: 4.0,
            backgroundColor: isDark ? const Color(0xFF1E293B) : const Color(0xFFEBE7DF),
            onTap: (_, latLng) => _movePinToCoordinates(latLng.latitude, latLng.longitude),
            onMapEvent: (event) {
              if (_programmaticMapMove) return;
              if (event is MapEventMoveStart && !_isMapDragging) {
                if (mounted) setState(() => _isMapDragging = true);
              } else if (event is MapEventMoveEnd) {
                if (mounted && _isMapDragging) {
                  setState(() => _isMapDragging = false);
                }
                final movedCenter = event.camera.center;
                final moved = (movedCenter.latitude - _currentLat).abs() > 0.00015 ||
                    (movedCenter.longitude - _currentLng).abs() > 0.00015;
                if (moved) {
                  _gpsAccuracyMeters = null;
                  _movePinToCoordinates(
                    movedCenter.latitude,
                    movedCenter.longitude,
                    recenterOsmMap: false,
                  );
                }
              }
            },
          ),
          children: [
            TileLayer(
              urlTemplate: urlTemplate,
              maxNativeZoom: maxNativeZoom,
              maxZoom: 18.5,
              keepBuffer: 4,
              userAgentPackageName: 'com.gaonbazaar.customer',
              tileProvider: _osmTileProvider,
              errorTileCallback: (_, __, ___) {
                _tileErrorCount++;
                if (mounted && _tileErrorCount == 4) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!mounted) return;
                    setState(() {
                      // Auto-switch from flaky primary street server to OpenStreetMap fallback
                      if (_tileLayerMode == 'street') {
                        _tileLayerMode = 'osm';
                        _mapTileVersion++;
                      }
                    });
                  });
                }
              },
            ),
            if (_tileLayerMode == 'satellite') ...[
              TileLayer(
                urlTemplate: 'https://server.arcgisonline.com/ArcGIS/rest/services/Reference/World_Transportation/MapServer/tile/{z}/{y}/{x}',
                maxNativeZoom: 16,
                maxZoom: 18.5,
                userAgentPackageName: 'com.gaonbazaar.customer',
                tileProvider: _osmTileProvider,
              ),
              TileLayer(
                urlTemplate: 'https://server.arcgisonline.com/ArcGIS/rest/services/Reference/World_Boundaries_and_Places/MapServer/tile/{z}/{y}/{x}',
                maxNativeZoom: 16,
                maxZoom: 18.5,
                userAgentPackageName: 'com.gaonbazaar.customer',
                tileProvider: _osmTileProvider,
              ),
            ],
          ],
        ),
        if (_isLocating)
          Positioned(
            left: 12,
            right: 12,
            top: 56,
            child: Align(
              alignment: Alignment.topCenter,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: isDark ? GBColors.cardDark.withValues(alpha: 0.94) : Colors.white.withValues(alpha: 0.94),
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 4)],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        isHi ? 'आपकी सटीक GPS लोकेशन प्राप्त की जा रही है...' : 'Acquiring accurate GPS position...',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        // Flipkart-style fixed center pin crosshair so dragging the map positions the exact drop point
        IgnorePointer(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 36),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedScale(
                    scale: _isMapDragging ? 1.15 : 1.0,
                    duration: const Duration(milliseconds: 140),
                    child: const Icon(Icons.location_on, size: 46, color: GBColors.primary),
                  ),
                  Container(
                    width: _isMapDragging ? 10 : 6,
                    height: _isMapDragging ? 10 : 6,
                    decoration: BoxDecoration(
                      color: GBColors.primary.withValues(alpha: 0.45),
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        // Map layer switcher (Street / Satellite / OSM) + Floating GPS Locate button
        Positioned(
          right: 12,
          bottom: 18,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Material(
                elevation: 3,
                shape: const CircleBorder(),
                color: isDark ? GBColors.cardDark : Colors.white,
                child: IconButton(
                  tooltip: isHi ? 'GPS द्वारा स्थान खोजें' : 'Locate me using GPS',
                  icon: _isLocating
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.my_location, color: GBColors.primary, size: 20),
                  onPressed: _isLocating ? null : _fetchDeviceGpsLocation,
                ),
              ),
              const SizedBox(height: 8),
              Material(
                elevation: 2,
                borderRadius: BorderRadius.circular(10),
                color: isDark ? GBColors.cardDark.withValues(alpha: 0.95) : Colors.white.withValues(alpha: 0.95),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildLayerChip('street', 'Street'),
                    _buildLayerChip('satellite', 'Satellite'),
                    _buildLayerChip('osm', 'OSM'),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (_tileErrorCount >= 4 && !_tileErrorDismissed)
          Positioned(
            left: 12,
            right: 12,
            top: 56,
            child: Material(
              elevation: 3,
              borderRadius: BorderRadius.circular(10),
              color: Colors.amber.shade50,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  children: [
                    Icon(Icons.wifi_off_rounded, size: 18, color: Colors.amber.shade900),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        isHi
                            ? 'मानचित्र टाइल लोड होने में समय लग रहा है। पुनः प्रयास करें या लेयर बदलें।'
                            : 'Map tiles are slow to load. Retry or switch layer.',
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Colors.amber.shade900),
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        setState(() {
                          _tileErrorCount = 0;
                          _tileErrorDismissed = false;
                          _tileLayerMode = _tileLayerMode == 'street' ? 'osm' : 'street';
                          _mapTileVersion++;
                        });
                      },
                      child: Text(
                        isHi ? 'पुनः प्रयास' : 'Retry',
                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, size: 16),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      onPressed: () => setState(() => _tileErrorDismissed = true),
                    ),
                  ],
                ),
              ),
            ),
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
                child: Text(
                  attributionText,
                  style: const TextStyle(fontSize: 9, color: Colors.black87),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildLayerChip(String mode, String label) {
    final selected = _tileLayerMode == mode;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => setState(() {
        _tileLayerMode = mode;
        _tileErrorCount = 0;
        _tileErrorDismissed = false;
        _mapTileVersion++;
      }),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? GBColors.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: selected ? Colors.white : GBColors.primary,
          ),
        ),
      ),
    );
  }

  // STEP 1: Strict Single-Column Vertical Manual Address Form (16 items in exact sequence)
  Widget _buildStep1AddressDetails(GBLocalizations loc, bool isDark) {
    final locationSummary = _readableLocationSummary(loc);

    return Form(
      key: _formKey,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
          // 1. Selected Delivery Location summary (Readable summary, NO prominent raw lat/lng coordinates)
          Container(
            key: const Key('card_step1_selected_location'),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: GBColors.primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: GBColors.primary.withValues(alpha: 0.3)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.location_on, color: GBColors.primary, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        loc.tr('selected_delivery_location'),
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: GBColors.primary),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        locationSummary,
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),

          // 2. Change Location button
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              key: const Key('btn_step1_change_location'),
              onPressed: () => setState(() => _step = 0),
              icon: const Icon(Icons.edit_location_alt_outlined, size: 18),
              label: Text(
                loc.tr('change_location'),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ),
          const SizedBox(height: 16),

          // 3. Full Name
          TextFormField(
            controller: _nameController,
            decoration: InputDecoration(
              labelText: loc.tr('full_name_label'),
              prefixIcon: const Icon(Icons.person_outline),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
            validator: (val) => (val == null || val.trim().isEmpty) ? 'Name is required' : null,
          ),
          const SizedBox(height: 12),

          // 4. Mobile Number
          TextFormField(
            controller: _phoneController,
            keyboardType: TextInputType.phone,
            decoration: InputDecoration(
              labelText: loc.tr('mobile_number_label'),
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
          const SizedBox(height: 12),

          // 5. House / Flat / Building
          TextFormField(
            controller: _houseController,
            decoration: InputDecoration(
              labelText: loc.tr('house_flat_building_label'),
              hintText: loc.isHindi ? 'जैसे: घर सं. 14' : 'e.g. House 14',
              prefixIcon: const Icon(Icons.home_outlined),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
          const SizedBox(height: 12),

          // 6. Road / Street
          TextFormField(
            controller: _streetController,
            onChanged: (_) => _userEditedFields.add('street'),
            decoration: InputDecoration(
              labelText: loc.tr('road_street_label'),
              hintText: loc.isHindi ? 'जैसे: मेन मार्केट रोड' : 'e.g. Main Market Road',
              prefixIcon: const Icon(Icons.add_road_outlined),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
          const SizedBox(height: 12),

          // 7. Tola / Ward / Mohalla
          TextFormField(
            controller: _tolaController,
            onChanged: (_) => _userEditedFields.add('tola'),
            decoration: InputDecoration(
              labelText: loc.tr('tola_ward_mohalla_label'),
              hintText: loc.isHindi ? 'जैसे: पूरब टोला, वार्ड 4' : 'e.g. Purab Tola, Ward 4',
              prefixIcon: const Icon(Icons.holiday_village_outlined),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
          const SizedBox(height: 12),

          // 8. Village / Locality
          TextFormField(
            controller: _villageController,
            onChanged: (_) => _userEditedFields.add('village'),
            decoration: InputDecoration(
              labelText: loc.tr('village_locality_label'),
              prefixIcon: const Icon(Icons.location_city_outlined),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
            validator: (val) => (val == null || val.trim().isEmpty) ? 'Village / Locality is required' : null,
          ),
          const SizedBox(height: 12),

          // 9. Nearby Landmark
          TextFormField(
            controller: _landmarkController,
            onChanged: (_) => _userEditedFields.add('landmark'),
            decoration: InputDecoration(
              labelText: loc.tr('nearby_landmark_label'),
              prefixIcon: const Icon(Icons.place_outlined),
              hintText: loc.isHindi ? 'जैसे: शिव मंदिर के पास' : 'e.g. Near Middle School / Shiv Mandir',
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
          const SizedBox(height: 12),

          // 10. Gram Panchayat (Full-width single row)
          TextFormField(
            controller: _panchayatController,
            onChanged: (_) => _userEditedFields.add('panchayat'),
            decoration: InputDecoration(
              labelText: loc.tr('gram_panchayat_label'),
              prefixIcon: const Icon(Icons.account_balance_outlined),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
          const SizedBox(height: 12),

          // 11. Post Office (Full-width single row + official India Post quick choices when available)
          TextFormField(
            controller: _postOfficeController,
            onChanged: (_) => _userEditedFields.add('post_office'),
            decoration: InputDecoration(
              labelText: loc.tr('post_office_label'),
              prefixIcon: const Icon(Icons.local_post_office_outlined),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
          if (_postalOffices.isNotEmpty) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: _postalOffices.take(4).map((po) {
                final poName = (po['name'] ?? '').toString();
                if (poName.isEmpty) return const SizedBox.shrink();
                return ChoiceChip(
                  label: Text(poName, style: const TextStyle(fontSize: 11)),
                  selected: _postOfficeController.text.trim().toLowerCase() == poName.toLowerCase(),
                  onSelected: (_) => setState(() {
                    _userEditedFields.add('post_office');
                    _postOffice = poName;
                    _postOfficeController.text = poName;
                  }),
                );
              }).toList(),
            ),
          ],
          const SizedBox(height: 12),

          // 12. Block (Full-width single row)
          TextFormField(
            controller: _blockController,
            onChanged: (_) => _userEditedFields.add('block'),
            decoration: InputDecoration(
              labelText: loc.tr('block_label'),
              prefixIcon: const Icon(Icons.map_outlined),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
          const SizedBox(height: 12),

          // 13. District (Full-width single row)
          TextFormField(
            controller: _districtController,
            onChanged: (_) => _userEditedFields.add('district'),
            decoration: InputDecoration(
              labelText: loc.tr('district_label'),
              prefixIcon: const Icon(Icons.location_searching),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
          const SizedBox(height: 12),

          // 14. State (Full-width single row)
          TextFormField(
            controller: _stateController,
            onChanged: (_) => _userEditedFields.add('state'),
            decoration: InputDecoration(
              labelText: loc.tr('state_label'),
              prefixIcon: const Icon(Icons.flag_outlined),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
          const SizedBox(height: 12),

          // 15. PIN Code (Full-width single row; triggers India Post lookup on 6 digits)
          TextFormField(
            controller: _pinController,
            keyboardType: TextInputType.number,
            maxLength: 6,
            onChanged: (val) {
              _userEditedFields.add('pin_code');
              final digits = val.replaceAll(RegExp(r'[^0-9]'), '');
              if (digits.length == 6) {
                _lookupPostalPin(digits);
              }
            },
            decoration: InputDecoration(
              labelText: loc.tr('pin_code_label'),
              prefixIcon: const Icon(Icons.pin_outlined),
              suffixIcon: _lookingUpPin
                  ? const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                    )
                  : null,
              counterText: '',
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
            validator: (val) {
              final v = (val ?? '').trim();
              if (v.isNotEmpty && !RegExp(r'^\d{6}$').hasMatch(v)) {
                return 'Enter a valid 6-digit PIN code';
              }
              return null;
            },
          ),
          const SizedBox(height: 14),

          Text(
            loc.tr('address_label'),
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: ['Home', 'Work', 'Shop', 'Other'].map((lbl) {
              final displayLabel = loc.isHindi
                  ? (lbl == 'Home'
                      ? 'घर'
                      : lbl == 'Work'
                          ? 'कार्यस्थल'
                          : lbl == 'Shop'
                              ? 'दुकान'
                              : 'अन्य')
                  : lbl;
              return ChoiceChip(
                label: Text(displayLabel),
                selected: _addressLabel == lbl,
                onSelected: (_) => setState(() => _addressLabel = lbl),
              );
            }).toList(),
          ),
          const SizedBox(height: 20),

          // 16. Save Address button
          SizedBox(
            width: double.infinity,
            height: 50,
            child: ElevatedButton(
              key: const Key('btn_save_address'),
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
                      loc.tr('save_address_label'),
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                    ),
            ),
          ),
          const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }
}
