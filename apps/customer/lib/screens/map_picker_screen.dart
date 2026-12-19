import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart' as fmap;
import 'package:google_maps_flutter/google_maps_flutter.dart' as gmaps;
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart' as osm;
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

/// 3-step Flipkart-grade Customer Location Selection flow:
/// Step 0: Choose Delivery Location (Choose Another Location / Use My Current Location)
/// Step 1: Native Google Map Picker + Compact Selected Location Panel
/// Step 2: Clean Vertical Manual Address Editing Form
class MapPickerScreen extends StatefulWidget {
  final GBAddress? existingAddress;

  const MapPickerScreen({super.key, this.existingAddress});

  @override
  State<MapPickerScreen> createState() => _MapPickerScreenState();
}

class _MapPickerScreenState extends State<MapPickerScreen> {
  // 0: Choose Method, 1: Google Map Screen, 2: Manual Edit Form
  int _step = 0;

  gmaps.GoogleMapController? _googleMapController;
  final fmap.MapController _flutterMapController = fmap.MapController();
  final MapTileFallbackState _tileState = MapTileFallbackState();
  bool _programmaticFlutterMove = false;
  bool _satelliteMode = false;
  double _mapZoom = 13.0;
  int _gpsSeq = 0;
  int _searchSeq = 0;
  List<Map<String, dynamic>> _placeLabels = [];
  String? _selectedLocationChoice; // null | 'manual' | 'gps'
  bool _hasManifestGoogleMapsKey = false;
  bool _shouldFocusSearchOnMapOpen = false;
  bool _isMapPanning = false;
  bool _suppressNextCameraIdle = false;
  double? _pendingCameraLat;
  double? _pendingCameraLng;

  bool _isLocating = false;
  bool _isSearching = false;
  bool _isReverseGeocoding = false;
  bool _isSaving = false;
  bool _lookingUpPin = false;
  List<Map<String, dynamic>> _postalOffices = [];

  static final RegExp _highwayPattern = RegExp(
    r'(?:^|\b)(?:NH|SH|MDR|AH|NE)[-\s]*\d+[A-Z]?(?:\b|$)|\b(?:national\s+highway|state\s+highway|expressway)\b',
    caseSensitive: false,
  );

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
    'bhagwanpur': 'Bhagwanpur',
    'harishankar': 'Harishankar Maniyari',
    'minapur': 'Minapur',
  };

  double _currentLat = 26.2650;
  double _currentLng = 85.3200;
  String _selectedVillage = '';
  String _nearLandmark = '';
  List<String> _nearbyVillages = [];
  String _tola = '';
  String _street = '';
  String _panchayat = '';
  String _postOffice = '';
  String _landmark = '';
  String _block = '';
  String _district = '';
  String _state = 'Bihar';
  String _pinCode = '';

  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();
  List<Map<String, dynamic>> _searchResults = [];
  String? _searchWarning;
  Timer? _searchDebounce;
  Timer? _reverseDebounce;
  int _reverseSeq = 0;

  final Set<String> _userEditedFields = {};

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

  bool _initialized = false;

  String _sanitizeClientLandmark(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || _highwayPattern.hasMatch(trimmed)) return '';
    return trimmed;
  }

  String _normalizeVillageName(String raw) {
    final clean = raw.trim();
    if (clean.isEmpty) return '';
    return _ruralVillageSpellings[clean.toLowerCase()] ?? clean;
  }

  String _extractVillageHintFromDisplay(String displayName, String blockName, String districtName) {
    if (displayName.trim().isEmpty) return '';
    final text = displayName.trim().replaceFirst(_poiPrefixPattern, '');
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

  @override
  void initState() {
    super.initState();
    _checkAndroidManifestMapsKey();
  }

  bool _isDivisionText(String s) => s.toLowerCase().contains('division');

  bool _isStaleOrShiftedAddress(String village, String block, String district) {
    final v = village.trim().toLowerCase();
    final b = block.trim().toLowerCase();
    final d = district.trim().toLowerCase();
    if (d.contains('division')) return true;
    if (v.isNotEmpty && b.isNotEmpty && v == b) return true;
    if (v.isNotEmpty && d.isNotEmpty && v == d) return true;
    return false;
  }

  void _clearAutoLocationLocks() {
    _userEditedFields.removeAll(const [
      'village', 'street', 'tola', 'landmark', 'panchayat',
      'post_office', 'block', 'district', 'state', 'pin_code',
    ]);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;

    final state = AppStateProvider.of(context);
    if (widget.existingAddress != null) {
      _loadAddressIntoState(widget.existingAddress!, editExisting: true);
      _step = 1;
      final stale = _isStaleOrShiftedAddress(_selectedVillage, _block, _district) ||
          _isStaleOrShiftedAddress(_panchayat, _block, _district);
      if (stale) {
        _clearAutoLocationLocks();
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (stale || _selectedVillage.isEmpty) {
          _reverseGeocodePin(_currentLat, _currentLng);
        } else {
          _reverseGeocodePin(_currentLat, _currentLng, onlyNearby: true);
        }
      });
    } else if (state.hasConfirmedAddress) {
      _loadAddressIntoState(state.selectedAddress, editExisting: false);
      final stale = _isStaleOrShiftedAddress(_selectedVillage, _block, _district);
      if (stale) {
        _selectedVillage = '';
        _panchayat = '';
        _clearAutoLocationLocks();
      }
      _step = 0;
    } else {
      _step = 0;
    }

    if (_nameController.text.isEmpty && (state.currentUser?.name ?? '').trim().isNotEmpty) {
      _nameController.text = state.currentUser!.name!.trim();
    }
    if (_phoneController.text.isEmpty && (state.currentUser?.phone ?? '').trim().isNotEmpty) {
      _phoneController.text = state.currentUser!.phone.trim();
    }
  }

  void _loadAddressIntoState(GBAddress addr, {required bool editExisting}) {
    _editingAddressId = editExisting ? addr.id : null;
    _addressLabel = addr.title.isNotEmpty ? addr.title : 'Home';
    _currentLat = addr.latitude != 0.0 ? addr.latitude : _currentLat;
    _currentLng = addr.longitude != 0.0 ? addr.longitude : _currentLng;
    _selectedVillage = addr.village;
    _tola = addr.tola ?? '';
    _street = addr.street ?? '';
    _landmark = addr.landmark ?? '';
    _nearLandmark = _sanitizeClientLandmark(_landmark);
    _panchayat = addr.panchayat ?? '';
    _postOffice = addr.postOffice ?? '';
    _block = addr.block;
    _district = addr.district;
    _state = addr.state.isNotEmpty ? addr.state : 'Bihar';
    _pinCode = addr.pinCode ?? '';

    _userEditedFields.clear();
    if (addr.recipientName.isNotEmpty) _nameController.text = addr.recipientName;
    if (addr.phone.isNotEmpty) _phoneController.text = addr.phone;
    _houseController.text = addr.houseNumber ?? '';
    _syncFormControllersFromState(force: true);
    if (editExisting) {
      _userEditedFields.addAll([
        'village', 'street', 'tola', 'landmark', 'panchayat',
        'post_office', 'block', 'district', 'state', 'pin_code',
      ]);
    }
  }

  String? _editingAddressId;

  void _syncFormControllersFromState({bool force = false}) {
    void setIfAllowed(String key, TextEditingController ctrl, String value) {
      if (force || !_userEditedFields.contains(key)) {
        ctrl.text = value;
      }
    }

    setIfAllowed('street', _streetController, _street);
    setIfAllowed('tola', _tolaController, _tola);
    setIfAllowed('village', _villageController, _selectedVillage);
    setIfAllowed('landmark', _landmarkController, _landmark.isNotEmpty ? _landmark : _nearLandmark);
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
    _googleMapController?.dispose();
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

  Future<void> _reverseGeocodePin(double lat, double lng, {bool onlyNearby = false}) async {
    final seq = ++_reverseSeq;
    if (!onlyNearby && mounted) setState(() => _isReverseGeocoding = true);
    try {
      final state = AppStateProvider.of(context);
      final res = await state.apiClient
          .reverseGeocodeCoordinates(lat, lng)
          .timeout(const Duration(seconds: 7));
      if (!mounted || seq != _reverseSeq) return;
      if (res.isSuccess && res.data != null) {
        final d = res.data!;
        final block = _isDivisionText((d['block'] ?? '').toString())
            ? ''
            : (d['block'] ?? '').toString().trim();
        final rawDistrict = (d['district'] ?? '').toString().trim();
        final district = _isDivisionText(rawDistrict) ? '' : rawDistrict;
        final rawFormatted = (d['formatted_address'] ?? d['display_name'] ?? '').toString().trim();

        var village = _normalizeVillageName((d['village'] ?? '').toString());
        if (village.isNotEmpty &&
            ((block.isNotEmpty && village.toLowerCase() == block.toLowerCase()) ||
                (district.isNotEmpty && village.toLowerCase() == district.toLowerCase()) ||
                _isDivisionText(village))) {
          village = '';
        }
        if (village.isEmpty) {
          final hint = _extractVillageHintFromDisplay(rawFormatted, block, district);
          if (hint.isNotEmpty &&
              (block.isEmpty || hint.toLowerCase() != block.toLowerCase()) &&
              !_isDivisionText(hint)) {
            village = hint;
          }
        }

        final nearLmRaw = (d['near_landmark'] ?? '').toString().trim();
        final fallbackLm = _sanitizeClientLandmark((d['landmark'] ?? '').toString());
        final resolvedNearLm = nearLmRaw.isNotEmpty
            ? _sanitizeClientLandmark(nearLmRaw)
            : ((fallbackLm.toLowerCase() != village.toLowerCase() &&
                    fallbackLm.toLowerCase() != block.toLowerCase())
                ? fallbackLm
                : '');

        final rawNearby = d['nearby_villages'];
        final filteredNearby = <String>[];
        if (rawNearby is List) {
          for (final item in rawNearby) {
            final name = _normalizeVillageName(item.toString());
            if (name.isEmpty) continue;
            final low = name.toLowerCase();
            if (low == village.toLowerCase() || (block.isNotEmpty && low == block.toLowerCase())) continue;
            if (!filteredNearby.any((e) => e.toLowerCase() == low)) {
              filteredNearby.add(name);
            }
            if (filteredNearby.length >= 2) break;
          }
        }

        if (onlyNearby) {
          setState(() {
            if (resolvedNearLm.isNotEmpty) _nearLandmark = resolvedNearLm;
            if (filteredNearby.isNotEmpty) _nearbyVillages = filteredNearby;
          });
          return;
        }

        final tola = (d['tola'] ?? '').toString().trim();
        final rawPanchayat = (d['panchayat'] ?? '').toString().trim();
        final panchayat = (rawPanchayat.isNotEmpty &&
                (block.isEmpty || rawPanchayat.toLowerCase() != block.toLowerCase()) &&
                (district.isEmpty || rawPanchayat.toLowerCase() != district.toLowerCase()) &&
                !_isDivisionText(rawPanchayat))
            ? rawPanchayat
            : '';
        final postOffice = (d['post_office'] ?? '').toString().trim();
        final st = (d['state'] ?? '').toString().trim();
        final pin = (d['pin_code'] ?? '').toString().trim();
        final stName = (d['street'] ?? '').toString().trim();
        final rawOffices = d['postal_post_offices'];
        final offices = rawOffices is List
            ? rawOffices.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
            : <Map<String, dynamic>>[];

        setState(() {
          if (!_userEditedFields.contains('village')) {
            _selectedVillage = village;
          }
          if (!_userEditedFields.contains('tola')) _tola = tola;
          if (!_userEditedFields.contains('street')) _street = stName;
          if (!_userEditedFields.contains('panchayat')) _panchayat = panchayat;
          if (!_userEditedFields.contains('post_office')) _postOffice = postOffice;
          if (block.isNotEmpty && !_userEditedFields.contains('block')) _block = block;
          if (district.isNotEmpty && !_userEditedFields.contains('district')) _district = district;
          if (st.isNotEmpty && !_userEditedFields.contains('state')) _state = st;
          if (pin.isNotEmpty && !_userEditedFields.contains('pin_code')) _pinCode = pin;
          if (!_userEditedFields.contains('landmark')) {
            _landmark = fallbackLm.isNotEmpty ? fallbackLm : resolvedNearLm;
          }
          _nearLandmark = resolvedNearLm;
          _nearbyVillages = filteredNearby;
          if (offices.isNotEmpty) _postalOffices = offices;
          _syncFormControllersFromState();
        });
        if (pin.length == 6 && _postalOffices.isEmpty) {
          unawaited(_lookupPostalPin(pin));
        }
      }
    } catch (_) {
    } finally {
      if (!onlyNearby && mounted && seq == _reverseSeq) {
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
        try {
          final client = HttpClient();
          try {
            final req = await client
                .getUrl(Uri.parse('https://api.postalpincode.in/pincode/$pin'))
                .timeout(const Duration(seconds: 6));
            final poResp = await req.close().timeout(const Duration(seconds: 6));
            if (poResp.statusCode == 200) {
              final body = await poResp.transform(utf8.decoder).join();
              final decoded = jsonDecode(body);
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
          } finally {
            client.close();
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
    _searchDebounce = Timer(const Duration(milliseconds: 420), () => _performPlaceSearch(trimmed));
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

  List<Map<String, dynamic>> _dedupeSearchItems(List<Map<String, dynamic>> rawList, String query) {
    final qLow = query.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9\u0900-\u097f]+'), ' ').trim();
    final map = <String, Map<String, dynamic>>{};
    for (final raw in rawList) {
      final lat = (raw['latitude'] as num?)?.toDouble();
      final lng = (raw['longitude'] as num?)?.toDouble();
      if (lat == null || lng == null || !hasValidCoordinates(lat, lng)) continue;
      final v = (raw['village'] ?? '').toString().trim();
      final disp = (raw['display_name'] ?? '').toString().trim();
      final dist = (raw['district'] ?? raw['block'] ?? '').toString().trim();
      final st = (raw['state'] ?? '').toString().trim();
      final pin = (raw['pin_code'] ?? '').toString().replaceAll(RegExp(r'[^0-9]'), '');
      final name = v.isNotEmpty ? v : disp.split(',').first.trim();
      if (name.isEmpty) continue;
      final key = '${name.toLowerCase()}|${dist.toLowerCase()}|${st.toLowerCase()}';
      final existing = map[key];
      if (existing != null) {
        final exPin = (existing['pin_code'] ?? '').toString().replaceAll(RegExp(r'[^0-9]'), '');
        if (pin.length == 6 && exPin.length != 6) {
          map[key] = raw;
        }
      } else {
        map[key] = raw;
      }
    }
    final deduped = map.values.toList();
    deduped.sort((a, b) {
      int tier(Map<String, dynamic> m) {
        final v = (m['village'] ?? '').toString().trim().toLowerCase();
        final pin = (m['pin_code'] ?? '').toString().replaceAll(RegExp(r'[^0-9]'), '');
        if (qLow.isNotEmpty && (v == qLow || (qLow.length == 6 && pin == qLow))) return 0;
        if (qLow.isNotEmpty && v.startsWith(qLow)) return 1;
        if (qLow.isNotEmpty && v.contains(qLow)) return 2;
        return 3;
      }
      final ta = tier(a);
      final tb = tier(b);
      if (ta != tb) return ta.compareTo(tb);
      final pa = (a['pin_code'] ?? '').toString().replaceAll(RegExp(r'[^0-9]'), '').length == 6 ? 0 : 1;
      final pb = (b['pin_code'] ?? '').toString().replaceAll(RegExp(r'[^0-9]'), '').length == 6 ? 0 : 1;
      return pa.compareTo(pb);
    });
    return deduped.take(10).toList();
  }

  Future<void> _performPlaceSearch([String? overrideQuery]) async {
    final q = (overrideQuery ?? _searchController.text).trim();
    if (q.length < 2) return;
    final seq = ++_searchSeq;
    setState(() {
      _isSearching = true;
      _searchWarning = null;
    });
    try {
      final state = AppStateProvider.of(context);
      final biasLat = hasValidCoordinates(_currentLat, _currentLng) ? _currentLat : null;
      final biasLng = hasValidCoordinates(_currentLat, _currentLng) ? _currentLng : null;
      var res = await state.apiClient
          .searchAddressPlaces(q, lat: biasLat, lng: biasLng)
          .timeout(const Duration(seconds: 8));
      var list = List<Map<String, dynamic>>.from(res.data ?? const <Map<String, dynamic>>[]);
      if (res.isSuccess && list.isEmpty) {
        final alt = _alternatePlaceQuery(q);
        if (alt != null && alt.toLowerCase() != q.toLowerCase()) {
          final altRes = await state.apiClient
              .searchAddressPlaces(alt, lat: biasLat, lng: biasLng)
              .timeout(const Duration(seconds: 8));
          if (altRes.isSuccess && altRes.data != null && altRes.data!.isNotEmpty) {
            res = altRes;
            list = List<Map<String, dynamic>>.from(altRes.data!);
          }
        }
      }
      // Client-side multi-stage fallback if backend returned few or zero results
      if (list.length < 3) {
        final fallbackList = await _searchPlacesClientFallback(q);
        if (fallbackList.isNotEmpty) {
          list = [...list, ...fallbackList];
        }
      }
      if (!mounted || seq != _searchSeq) return;
      if (res.isSuccess || list.isNotEmpty) {
        final cleaned = _dedupeSearchItems(
          list.map((raw) {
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
          }).toList(),
          q,
        );
        setState(() {
          _searchResults = cleaned;
          _placeLabels = cleaned;
          if (_searchResults.isEmpty) {
            _searchWarning = GBLocalizations.of(context).isHindi
                ? 'कोई सटीक मिलान नहीं मिला। नक्शे पर पिन खिसकाकर स्थान चुनें।'
                : 'No exact match found. Move the map pin directly to drop your location.';
          }
        });
      } else {
        setState(() {
          _searchResults = [];
          _searchWarning = res.errorMessage;
        });
      }
    } catch (_) {
      if (mounted && seq == _searchSeq) {
        setState(() => _searchResults = []);
      }
    } finally {
      if (mounted && seq == _searchSeq) setState(() => _isSearching = false);
    }
  }

  Future<List<Map<String, dynamic>>> _searchPlacesClientFallback(String query) async {
    final hasBias = hasValidCoordinates(_currentLat, _currentLng);
    final biasLat = hasBias ? _currentLat : null;
    final biasLng = hasBias ? _currentLng : null;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 7);
    final collected = <Map<String, dynamic>>[];
    try {
      // Stage 1: Geoapify Autocomplete (countrycode=in, dynamic soft proximity bias)
      if (hasGeoapifyApiKey) {
        final autoUrl = buildGeoapifyAutocompleteUrl(query, biasLat: biasLat, biasLng: biasLng);
        final autoRes = await _fetchGeoapifyResults(client, autoUrl);
        collected.addAll(autoRes);

        // Stage 2: Relaxed Geoapify Geocode search when autocomplete has few hits
        if (collected.length < 4) {
          final geoUrl = buildGeoapifyGeocodeUrl(query, biasLat: biasLat, biasLng: biasLng);
          final geoRes = await _fetchGeoapifyResults(client, geoUrl);
          collected.addAll(geoRes);
        }
      }

      // Stage 3: OSM Nominatim (countrycodes=in, soft viewbox without bounded=1)
      if (collected.length < 4) {
        final nomParams = <String, String>{
          'q': query,
          'format': 'jsonv2',
          'addressdetails': '1',
          'countrycodes': 'in',
          'limit': '10',
          'bounded': '0',
        };
        if (hasBias) {
          nomParams['viewbox'] = '${_currentLng - 1.0},${_currentLat + 1.0},${_currentLng + 1.0},${_currentLat - 1.0}';
        }
        final nomUri = Uri.https('nominatim.openstreetmap.org', '/search', nomParams);
        final req = await client.getUrl(nomUri);
        req.headers.set('User-Agent', 'ApnaGaonBazaar/1.0 (com.gaonbazaar.customer)');
        req.headers.set('Accept', 'application/json');
        final resp = await req.close().timeout(const Duration(seconds: 8));
        if (resp.statusCode == 200) {
          final body = await resp.transform(utf8.decoder).join();
          final decoded = jsonDecode(body);
          if (decoded is List) {
            collected.addAll(
              decoded.whereType<Map>().map((raw) {
                final addr = raw['address'] is Map
                    ? Map<String, dynamic>.from(raw['address'] as Map)
                    : <String, dynamic>{};
                final lat = double.tryParse((raw['lat'] ?? '').toString());
                final lng = double.tryParse((raw['lon'] ?? '').toString());
                return <String, dynamic>{
                  'display_name': (raw['display_name'] ?? '').toString(),
                  'latitude': lat,
                  'longitude': lng,
                  'village': (addr['village'] ?? addr['hamlet'] ?? addr['suburb'] ?? addr['town'] ?? addr['city'] ?? '').toString(),
                  'block': (addr['county'] ?? addr['state_district'] ?? '').toString(),
                  'district': (addr['state_district'] ?? addr['district'] ?? '').toString(),
                  'state': (addr['state'] ?? '').toString(),
                  'pin_code': (addr['postcode'] ?? '').toString(),
                  'source': 'nominatim_fallback',
                };
              }).where((m) => m['latitude'] != null && m['longitude'] != null),
            );
          }
        }
      }

      // Stage 4: Photon (India-filtered, dynamic soft bias)
      if (collected.length < 4) {
        final phParams = <String, String>{
          'q': query,
          'limit': '10',
          'lang': 'en',
        };
        if (hasBias) {
          phParams['lat'] = _currentLat.toString();
          phParams['lon'] = _currentLng.toString();
        }
        final phUri = Uri.https('photon.komoot.io', '/api', phParams);
        final req = await client.getUrl(phUri);
        req.headers.set('User-Agent', 'ApnaGaonBazaar/1.0 (com.gaonbazaar.customer)');
        req.headers.set('Accept', 'application/json');
        final resp = await req.close().timeout(const Duration(seconds: 7));
        if (resp.statusCode == 200) {
          final body = await resp.transform(utf8.decoder).join();
          final decoded = jsonDecode(body);
          final feats = decoded is Map ? decoded['features'] : null;
          if (feats is List) {
            for (final f in feats.whereType<Map>()) {
              final props = f['properties'] is Map ? Map<String, dynamic>.from(f['properties'] as Map) : <String, dynamic>{};
              if ((props['countrycode'] ?? '').toString().toUpperCase() != 'IN') continue;
              final geom = f['geometry'] is Map ? f['geometry'] as Map : null;
              final coords = geom != null && geom['coordinates'] is List ? geom['coordinates'] as List : const [];
              if (coords.length < 2) continue;
              final pLng = (coords[0] as num?)?.toDouble();
              final pLat = (coords[1] as num?)?.toDouble();
              if (pLat == null || pLng == null) continue;
              final name = (props['name'] ?? props['city'] ?? '').toString().trim();
              final dist = (props['district'] ?? props['county'] ?? '').toString().trim();
              final st = (props['state'] ?? '').toString().trim();
              final pin = (props['postcode'] ?? '').toString().trim();
              final disp = [name, dist, st, pin].where((e) => e.isNotEmpty).join(', ');
              collected.add({
                'display_name': disp,
                'latitude': pLat,
                'longitude': pLng,
                'village': name,
                'block': dist,
                'district': dist,
                'state': st,
                'pin_code': pin,
                'source': 'photon_fallback',
              });
            }
          }
        }
      }
      return _dedupeSearchItems(collected, query);
    } catch (_) {
      return collected;
    } finally {
      client.close(force: true);
    }
  }

  Future<List<Map<String, dynamic>>> _fetchGeoapifyResults(HttpClient client, String url) async {
    if (url.isEmpty) return const [];
    try {
      final req = await client.getUrl(Uri.parse(url));
      req.headers.set('User-Agent', 'ApnaGaonBazaar/1.0 (com.gaonbazaar.customer)');
      req.headers.set('Accept', 'application/json');
      final resp = await req.close().timeout(const Duration(seconds: 7));
      if (resp.statusCode != 200) return const [];
      final body = await resp.transform(utf8.decoder).join();
      final decoded = jsonDecode(body);
      final rawList = decoded is Map ? decoded['results'] : null;
      if (rawList is! List) return const [];
      return rawList.whereType<Map>().map((item) {
        final m = Map<String, dynamic>.from(item);
        return <String, dynamic>{
          'display_name': (m['formatted'] ?? m['address_line1'] ?? '').toString(),
          'latitude': (m['lat'] as num?)?.toDouble(),
          'longitude': (m['lon'] as num?)?.toDouble(),
          'village': (m['village'] ?? m['hamlet'] ?? m['suburb'] ?? m['city'] ?? m['name'] ?? '').toString(),
          'block': (m['county'] ?? '').toString(),
          'district': (m['state_district'] ?? m['district'] ?? '').toString(),
          'state': (m['state'] ?? '').toString(),
          'pin_code': (m['postcode'] ?? '').toString(),
          'source': 'geoapify_fallback',
        };
      }).where((m) => m['latitude'] != null && m['longitude'] != null).toList();
    } catch (_) {
      return const [];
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
      _selectedVillage = _normalizeVillageName((item['village'] ?? '').toString());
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
      _nearLandmark = _landmark.toLowerCase() != _selectedVillage.toLowerCase() ? _landmark : '';
      _nearbyVillages = [];
      _syncFormControllersFromState(force: true);
    });
    _movePinToCoordinates(lat, lng, triggerReverseGeocode: true, targetZoom: 13.5);
  }

  void _movePinToCoordinates(
    double lat,
    double lng, {
    bool triggerReverseGeocode = true,
    double? targetZoom,
    bool animateCamera = true,
    bool clearLocks = false,
  }) {
    final movedSignificantly =
        (lat - _currentLat).abs() > 0.00010 || (lng - _currentLng).abs() > 0.00010;
    setState(() {
      _currentLat = lat;
      _currentLng = lng;
      if (clearLocks || (triggerReverseGeocode && movedSignificantly)) {
        _clearAutoLocationLocks();
        _selectedVillage = '';
        _tola = '';
        _street = '';
        _nearLandmark = '';
        _landmark = '';
        _nearbyVillages = [];
        _panchayat = '';
        _postOffice = '';
        _block = '';
        _district = '';
        _pinCode = '';
        _postalOffices = [];
        _isReverseGeocoding = triggerReverseGeocode;
      }
    });

    if (animateCamera) {
      try {
        _programmaticFlutterMove = true;
        final nextZoom = targetZoom ?? _flutterMapController.camera.zoom;
        _flutterMapController.move(osm.LatLng(lat, lng), nextZoom);
        Future.microtask(() => _programmaticFlutterMove = false);
      } catch (_) {
        _programmaticFlutterMove = false;
      }
    }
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

    if (triggerReverseGeocode) {
      _reverseDebounce?.cancel();
      _reverseDebounce = Timer(const Duration(milliseconds: 350), () {
        if (mounted) _reverseGeocodePin(lat, lng);
      });
    }
  }

  Future<bool> _fetchDeviceGpsLocation({bool openMapOnSuccess = false}) async {
    if (!mounted) return false;
    final gpsSeq = ++_gpsSeq;
    final isHi = GBLocalizations.of(context).isHindi;
    setState(() => _isLocating = true);
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled()
          .timeout(const Duration(seconds: 2), onTimeout: () => false);
      if (!serviceEnabled || gpsSeq != _gpsSeq) {
        if (mounted && !serviceEnabled) {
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
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission()
            .timeout(const Duration(seconds: 12), onTimeout: () => LocationPermission.denied);
      }
      if (gpsSeq != _gpsSeq) return false;
      if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                isHi
                    ? 'सही जगह डिलीवरी के लिए फ़ोन की लोकेशन चालू करना ज़रूरी है।'
                    : 'Precise location permission is needed to detect your current location.',
              ),
              backgroundColor: GBColors.error,
            ),
          );
        }
        return false;
      }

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

      if (gpsSeq != _gpsSeq) return false;
      if (pos == null || (pos.latitude == 0.0 && pos.longitude == 0.0)) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                isHi
                    ? 'अभी की GPS लोकेशन नहीं मिल सकी। कृपया नाम लिखकर जगह चुनें।'
                    : 'Could not lock onto GPS signal. You can search or pick on the map.',
              ),
              backgroundColor: GBColors.warning,
            ),
          );
        }
        return false;
      }

      _clearAutoLocationLocks();
      if (openMapOnSuccess && mounted) {
        setState(() => _step = 1);
      }
      _movePinToCoordinates(
        pos.latitude,
        pos.longitude,
        triggerReverseGeocode: false,
        targetZoom: 15.0,
        clearLocks: true,
      );
      if (mounted) {
        setState(() {
          _isLocating = false;
          _isReverseGeocoding = true;
        });
      }
      unawaited(_reverseGeocodePin(pos.latitude, pos.longitude));
      return true;
    } catch (_) {
      return false;
    } finally {
      if (mounted && gpsSeq == _gpsSeq) setState(() => _isLocating = false);
    }
  }

  void _openMapForManualSearch() {
    setState(() {
      _searchController.clear();
      _searchResults = [];
      _searchWarning = null;
      _shouldFocusSearchOnMapOpen = true;
      _step = 1;
    });
    if (_selectedVillage.isEmpty) {
      unawaited(_reverseGeocodePin(_currentLat, _currentLng));
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _shouldFocusSearchOnMapOpen) {
        _shouldFocusSearchOnMapOpen = false;
        _searchFocusNode.requestFocus();
      }
    });
  }

  void _proceedToAddressDetails() {
    final isHi = GBLocalizations.of(context).isHindi;
    if (_currentLat == 0.0 && _currentLng == 0.0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isHi ? 'कृपया मानचित्र पर एक मान्य स्थान चुनें।' : 'Please select a valid location on the map.',
          ),
          backgroundColor: GBColors.error,
        ),
      );
      return;
    }
    _syncFormControllersFromState();
    setState(() => _step = 2);
  }

  Future<void> _confirmPinDirectlyOrEdit(GBLocalizations loc) async {
    if (_currentLat == 0.0 && _currentLng == 0.0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            loc.isHindi ? 'कृपया मानचित्र पर एक मान्य स्थान चुनें।' : 'Please select a valid location on the map.',
          ),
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
    if (_landmarkController.text.trim().isEmpty) {
      _landmarkController.text = _landmark.isNotEmpty ? _landmark : _nearLandmark;
    }
    if (_blockController.text.trim().isEmpty && _block.isNotEmpty) {
      _blockController.text = _block;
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
      setState(() => _step = 2);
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
            content: Text(loc.isHindi ? 'पता सफलतापूर्वक सहेजा गया' : 'Address saved successfully'),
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
                  : 'Could not save address. Please check details and connection.',
            ),
            backgroundColor: GBColors.error,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(loc.isHindi ? 'पता सहेजने में त्रुटि: $e' : 'Error saving address: $e'),
            backgroundColor: GBColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  void _showSavedAddressesSheet(GBLocalizations loc, bool isDark) {
    final state = AppStateProvider.of(context);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: isDark ? GBColors.cardDark : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (modalCtx, setModalState) {
            final saved = state.savedAddresses;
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
                            key: Key('saved_addr_item_${item.id}'),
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
                                      Text(
                                        '${item.title} · ${item.village}',
                                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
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
                                  key: Key('btn_edit_saved_addr_${item.id}'),
                                  tooltip: loc.isHindi ? 'संपादित करें' : 'Edit',
                                  icon: const Icon(Icons.edit_outlined, size: 18),
                                  onPressed: () {
                                    Navigator.of(ctx).pop();
                                    _loadAddressIntoState(item, editExisting: true);
                                    _syncFormControllersFromState(force: true);
                                    setState(() => _step = 2);
                                  },
                                ),
                                IconButton(
                                  key: Key('btn_delete_saved_addr_${item.id}'),
                                  tooltip: loc.isHindi ? 'हटाएं' : 'Delete',
                                  icon: const Icon(Icons.delete_outline, size: 18, color: Colors.redAccent),
                                  onPressed: () async {
                                    final confirmed = await showDialog<bool>(
                                      context: modalCtx,
                                      builder: (dCtx) => AlertDialog(
                                        title: Text(loc.isHindi ? 'पता हटाएं?' : 'Delete Address?'),
                                        content: Text(
                                          loc.isHindi
                                              ? 'क्या आप "${item.title} · ${item.village}" को स्थायी रूप से हटाना चाहते हैं?'
                                              : 'Permanently delete "${item.title} · ${item.village}"?',
                                        ),
                                        actions: [
                                          TextButton(
                                            onPressed: () => Navigator.of(dCtx).pop(false),
                                            child: Text(loc.isHindi ? 'रद्द करें' : 'Cancel'),
                                          ),
                                          TextButton(
                                            key: const Key('btn_confirm_delete_addr'),
                                            onPressed: () => Navigator.of(dCtx).pop(true),
                                            child: Text(
                                              loc.isHindi ? 'हटाएं' : 'Delete',
                                              style: const TextStyle(color: Colors.redAccent, fontWeight: FontWeight.bold),
                                            ),
                                          ),
                                        ],
                                      ),
                                    );
                                    if (confirmed != true) return;
                                    final ok = await state.deleteAddress(item.id);
                                    if (!mounted) return;
                                    if (ok) {
                                      setModalState(() {});
                                      setState(() {});
                                      ScaffoldMessenger.of(this.context).showSnackBar(
                                        SnackBar(
                                          content: Text(loc.isHindi ? 'पता हटाया गया' : 'Address deleted'),
                                          backgroundColor: GBColors.success,
                                        ),
                                      );
                                    } else {
                                      ScaffoldMessenger.of(this.context).showSnackBar(
                                        SnackBar(
                                          content: Text(loc.isHindi ? 'पता हटाया नहीं जा सका' : 'Could not delete address'),
                                          backgroundColor: GBColors.error,
                                        ),
                                      );
                                    }
                                  },
                                ),
                                TextButton(
                                  onPressed: () async {
                                    final updatedDefault = GBAddress(
                                      id: item.id,
                                      userId: item.userId,
                                      title: item.title,
                                      recipientName: item.recipientName,
                                      phone: item.phone,
                                      latitude: item.latitude,
                                      longitude: item.longitude,
                                      village: item.village,
                                      tola: item.tola,
                                      landmark: item.landmark,
                                      houseNumber: item.houseNumber,
                                      street: item.street,
                                      panchayat: item.panchayat,
                                      postOffice: item.postOffice,
                                      pinCode: item.pinCode,
                                      block: item.block,
                                      district: item.district,
                                      state: item.state,
                                      isDefault: true,
                                    );
                                    state.setAddress(updatedDefault);
                                    if (state.authToken != null) {
                                      await state.apiClient.setDefaultAddress(item.id);
                                    }
                                    if (ctx.mounted) {
                                      Navigator.of(ctx).pop();
                                    }
                                    if (mounted) {
                                      Navigator.of(this.context).pop(true);
                                    }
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
      },
    );
  }

  String _compactHeading(GBLocalizations loc) {
    if (_isLocating || (_isReverseGeocoding && _selectedVillage.trim().isEmpty)) {
      return loc.isHindi ? 'स्थान खोजा जा रहा है...' : 'Detecting location...';
    }
    final v = _selectedVillage.trim();
    if (v.isNotEmpty) return v;
    final t = _tola.trim();
    if (t.isNotEmpty) return t;
    final po = _postOffice.trim();
    if (po.isNotEmpty) return po;
    final blk = _block.trim();
    if (blk.isNotEmpty) return blk;
    return loc.isHindi ? 'चयनित स्थान' : 'Selected Location';
  }

  @override
  Widget build(BuildContext context) {
    final loc = GBLocalizations.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final state = AppStateProvider.of(context);

    final String appBarTitle;
    if (_step == 0) {
      appBarTitle = loc.tr('choose_delivery_location');
    } else if (_step == 1) {
      appBarTitle = _editingAddressId != null
          ? loc.tr('edit_address')
          : loc.tr('choose_delivery_location');
    } else {
      appBarTitle = loc.tr('edit_address');
    }

    return PopScope(
      canPop: _step == 0 || (widget.existingAddress != null && _step == 1),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          if (_step == 2) {
            setState(() => _step = 1);
          } else if (_step == 1 && widget.existingAddress == null) {
            setState(() => _step = 0);
          }
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(appBarTitle, style: const TextStyle(fontWeight: FontWeight.w800)),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () {
              if (_step == 2) {
                setState(() => _step = 1);
              } else if (_step == 1 && widget.existingAddress == null) {
                setState(() => _step = 0);
              } else {
                Navigator.of(context).pop();
              }
            },
          ),
          actions: [
            if (_step != 2 && state.savedAddresses.isNotEmpty)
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
        body: _step == 0
            ? _buildStep0ChooseMethodScreen(loc, isDark)
            : (_step == 1
                ? _buildStep1GoogleMapScreen(loc, isDark)
                : _buildStep2ManualAddressForm(loc, isDark)),
      ),
    );
  }

  // SCREEN 1 — CHOOSE DELIVERY LOCATION (Two clean vertically stacked choices)
  Widget _buildStep0ChooseMethodScreen(GBLocalizations loc, bool isDark) {
    final isHi = loc.isHindi;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: GBColors.primary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                children: [
                  const Icon(Icons.add_location_alt_outlined, size: 44, color: GBColors.primary),
                  const SizedBox(height: 12),
                  Text(
                    isHi ? 'अपना डिलीवरी स्थान चुनें' : 'Select Your Delivery Location',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    isHi
                        ? 'सही पते पर डिलीवरी के लिए नक्शे पर जगह चुनें या अपनी अभी की GPS लोकेशन लगाएं।'
                        : 'Choose a location on Google Maps or let your phone detect your exact GPS position.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      color: isDark ? Colors.grey.shade400 : Colors.grey.shade700,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),

            // Option 1: Choose Another Location (neutral by default; green when tapped)
            _buildLocationChoiceCard(
              key: const Key('btn_choose_another_location'),
              isSelected: _selectedLocationChoice == 'manual',
              isDark: isDark,
              icon: Icons.search,
              isLoading: false,
              title: loc.tr('choose_another_location'),
              subtitle: isHi
                  ? 'गाँव, टोला, दुकान या लैंडमार्क खोजें और पिन सेट करें'
                  : 'Search village, locality or landmark on map',
              onPressed: _isLocating
                  ? null
                  : () {
                      setState(() => _selectedLocationChoice = 'manual');
                      _openMapForManualSearch();
                    },
            ),
            const SizedBox(height: 14),

            // Option 2: Use My Current Location (matching neutral default; green only when tapped)
            _buildLocationChoiceCard(
              key: const Key('btn_use_current_location'),
              isSelected: _selectedLocationChoice == 'gps',
              isDark: isDark,
              icon: Icons.my_location,
              isLoading: _isLocating && _selectedLocationChoice == 'gps',
              title: (_isLocating && _selectedLocationChoice == 'gps')
                  ? (isHi ? 'आपकी लोकेशन खोजी जा रही है...' : 'Detecting current location...')
                  : loc.tr('use_my_current_location'),
              subtitle: isHi
                  ? 'फोन के GPS से अपने सटीक स्थान पर पिन लगाएं'
                  : 'Automatically detect your GPS position and open map',
              onPressed: _isLocating
                  ? null
                  : () {
                      setState(() => _selectedLocationChoice = 'gps');
                      _fetchDeviceGpsLocation(openMapOnSuccess: true);
                    },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLocationChoiceCard({
    required Key key,
    required bool isSelected,
    required bool isDark,
    required IconData icon,
    required bool isLoading,
    required String title,
    required String subtitle,
    required VoidCallback? onPressed,
  }) {
    final bgColor = isSelected
        ? GBColors.primary
        : (isDark ? GBColors.cardDark : Colors.white);
    final borderColor = isSelected
        ? GBColors.primary
        : (isDark ? GBColors.borderDark : Colors.grey.shade300);
    final fgColor = isSelected
        ? Colors.white
        : (isDark ? Colors.white : Colors.black87);
    final subColor = isSelected
        ? Colors.white.withValues(alpha: 0.9)
        : (isDark ? Colors.grey.shade400 : Colors.grey.shade700);
    final iconBg = isSelected
        ? Colors.white.withValues(alpha: 0.18)
        : Colors.grey.withValues(alpha: 0.12);
    final iconColor = isSelected ? Colors.white : GBColors.primary;
    final chevronColor = isSelected ? Colors.white : Colors.grey;

    return SizedBox(
      width: double.infinity,
      child: OutlinedButton(
        key: key,
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          backgroundColor: bgColor,
          foregroundColor: fgColor,
          side: BorderSide(color: borderColor, width: isSelected ? 1.5 : 1.0),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          elevation: isSelected ? 2 : 0,
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: iconBg,
                borderRadius: BorderRadius.circular(10),
              ),
              child: isLoading
                  ? SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.2, color: iconColor),
                    )
                  : Icon(icon, color: iconColor, size: 22),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: fgColor),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 12, color: subColor),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right, color: chevronColor),
          ],
        ),
      ),
    );
  }

  // SCREEN 2 — CLEAN NATIVE GOOGLE MAP + COMPACT SELECTED LOCATION PANEL
  Widget _buildStep1GoogleMapScreen(GBLocalizations loc, bool isDark) {
    final isHi = loc.isHindi;
    final useGoogleSdk = !kIsWeb &&
        (_hasValidGoogleMapsKey || _hasManifestGoogleMapsKey) &&
        (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

    final headingText = _compactHeading(loc);
    final villagesText = _nearbyVillages.take(2).join(' · ');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // TOP SECTION: Simple search field
        Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: BoxDecoration(
            color: isDark ? GBColors.surfaceDark : Colors.white,
            border: Border(bottom: BorderSide(color: isDark ? GBColors.borderDark : GBColors.borderLight)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const Key('customer_map_search_field'),
                controller: _searchController,
                focusNode: _searchFocusNode,
                onChanged: _onSearchQueryChanged,
                onSubmitted: _performPlaceSearch,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: isHi
                      ? 'गाँव, टोला, दुकान या लैंडमार्क खोजें...'
                      : 'Search village, locality, shop or landmark...',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _isSearching
                      ? const Padding(
                          padding: EdgeInsets.all(12),
                          child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                        )
                      : (_searchController.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear, size: 18),
                              onPressed: () {
                                _searchController.clear();
                                setState(() {
                                  _searchResults = [];
                                  _searchWarning = null;
                                });
                              },
                            )
                          : null),
                  filled: true,
                  fillColor: isDark ? GBColors.cardDark : Colors.grey.shade50,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
              if (_searchWarning != null && _searchResults.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _searchWarning!,
                          style: const TextStyle(fontSize: 12, color: Colors.orange),
                        ),
                      ),
                      TextButton(
                        key: const Key('btn_drop_pin_on_map'),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: () {
                          FocusScope.of(context).unfocus();
                          setState(() => _searchWarning = null);
                        },
                        child: Text(
                          isHi ? 'पिन सेट करें' : 'Drop Pin',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: GBColors.primary),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),

        // MAIN SECTION: Native Google Maps SDK on Android/iOS (standard tier, no Cloud Map ID); Geoapify fallback on web/tests
        Expanded(
          child: Stack(
            children: [
              if (useGoogleSdk)
                gmaps.GoogleMap(
                  key: const Key('customer_google_map'),
                  initialCameraPosition: gmaps.CameraPosition(
                    target: gmaps.LatLng(_currentLat, _currentLng),
                    zoom: _satelliteMode ? 15.5 : 15.0,
                  ),
                  mapType: _satelliteMode ? gmaps.MapType.hybrid : gmaps.MapType.normal,
                  minMaxZoomPreference: const gmaps.MinMaxZoomPreference(5.0, 19.0),
                  myLocationButtonEnabled: false,
                  zoomControlsEnabled: false,
                  compassEnabled: false,
                  mapToolbarEnabled: false,
                  onMapCreated: (ctrl) => _googleMapController = ctrl,
                  onTap: (pos) => _movePinToCoordinates(pos.latitude, pos.longitude),
                  onCameraMoveStarted: () {
                    if (!_suppressNextCameraIdle && !_isMapPanning) {
                      setState(() => _isMapPanning = true);
                    }
                  },
                  onCameraMove: (pos) {
                    _mapZoom = pos.zoom;
                    _pendingCameraLat = pos.target.latitude;
                    _pendingCameraLng = pos.target.longitude;
                  },
                  onCameraIdle: () {
                    if (_suppressNextCameraIdle) {
                      _suppressNextCameraIdle = false;
                      return;
                    }
                    if (_isMapPanning) setState(() => _isMapPanning = false);
                    final tLat = _pendingCameraLat ?? _currentLat;
                    final tLng = _pendingCameraLng ?? _currentLng;
                    if ((tLat - _currentLat).abs() > 0.00010 || (tLng - _currentLng).abs() > 0.00010) {
                      _movePinToCoordinates(tLat, tLng, animateCamera: false);
                    }
                  },
                )
              else
                fmap.FlutterMap(
                key: const Key('customer_geoapify_map'),
                mapController: _flutterMapController,
                options: fmap.MapOptions(
                  initialCenter: osm.LatLng(_currentLat, _currentLng),
                  initialZoom: 13.0,
                  minZoom: 5.0,
                  maxZoom: 18.0,
                  backgroundColor: const Color(0xFFF2EFE9),
                  onTap: (_, pos) => _movePinToCoordinates(pos.latitude, pos.longitude),
                  onPositionChanged: (camera, hasGesture) {
                    _mapZoom = camera.zoom;
                    if (hasGesture && !_programmaticFlutterMove) {
                      _pendingCameraLat = camera.center.latitude;
                      _pendingCameraLng = camera.center.longitude;
                      if (!_isMapPanning) setState(() => _isMapPanning = true);
                    }
                  },
                  onMapEvent: (event) {
                    if (event is fmap.MapEventMoveEnd && !_programmaticFlutterMove) {
                      _mapZoom = event.camera.zoom;
                      if (_isMapPanning) setState(() => _isMapPanning = false);
                      final targetLat = _pendingCameraLat ?? event.camera.center.latitude;
                      final targetLng = _pendingCameraLng ?? event.camera.center.longitude;
                      final dLat = (targetLat - _currentLat).abs();
                      final dLng = (targetLng - _currentLng).abs();
                      if (dLat > 0.00010 || dLng > 0.00010) {
                        _movePinToCoordinates(
                          targetLat,
                          targetLng,
                          animateCamera: false,
                        );
                      }
                    }
                  },
                ),
                children: [
                  fmap.TileLayer(
                    key: ValueKey('cust_map_tile_${_satelliteMode ? 'sat' : _tileState.activeStyleName}_${_tileState.retryGeneration}'),
                    urlTemplate: _satelliteMode ? kEsriSatelliteTileUrl : _tileState.activeUrlTemplate,
                    fallbackUrl: _satelliteMode ? null : _tileState.fallbackUrlTemplate,
                    maxNativeZoom: _satelliteMode ? 18 : _tileState.maxNativeZoom,
                    evictErrorTileStrategy: fmap.EvictErrorTileStrategy.dispose,
                    userAgentPackageName: 'com.gaonbazaar.customer',
                    keepBuffer: 2,
                    panBuffer: 1,
                    errorTileCallback: _satelliteMode
                        ? null
                        : (tile, error, stackTrace) {
                            final safeErr = error.toString().replaceAll(RegExp(r'apiKey=[^&\s]+', caseSensitive: false), 'apiKey=REDACTED');
                            debugPrint('[GBMap:CustomerPicker] tile_error style=${_tileState.activeStyleName} z=${tile.coordinates.z}/${tile.coordinates.x}/${tile.coordinates.y} err=$safeErr');
                            if (_tileState.recordTileError()) {
                              WidgetsBinding.instance.addPostFrameCallback((_) {
                                if (mounted) setState(() {});
                              });
                              WidgetsBinding.instance.ensureVisualUpdate();
                            }
                          },
                  ),
                  if (_satelliteMode) ...[
                    fmap.TileLayer(
                      key: const ValueKey('cust_hybrid_roads_overlay'),
                      urlTemplate: kEsriHybridRoadsTileUrl,
                      maxNativeZoom: 18,
                      userAgentPackageName: 'com.gaonbazaar.customer',
                      keepBuffer: 1,
                      panBuffer: 1,
                    ),
                    fmap.TileLayer(
                      key: const ValueKey('cust_hybrid_labels_overlay'),
                      urlTemplate: kEsriHybridLabelsTileUrl,
                      maxNativeZoom: 18,
                      userAgentPackageName: 'com.gaonbazaar.customer',
                      keepBuffer: 1,
                      panBuffer: 1,
                    ),
                  ],
                  if (_placeLabels.isNotEmpty && _mapZoom >= 12.5 && _mapZoom <= 17.5)
                    fmap.MarkerLayer(
                      markers: _placeLabels.take(8).where((m) {
                        final lat = (m['latitude'] as num?)?.toDouble();
                        final lng = (m['longitude'] as num?)?.toDouble();
                        return hasValidCoordinates(lat, lng);
                      }).map((m) {
                        final lat = (m['latitude'] as num).toDouble();
                        final lng = (m['longitude'] as num).toDouble();
                        final label = (m['village'] ?? m['display_name'] ?? '').toString().split(',').first.trim();
                        return fmap.Marker(
                          point: osm.LatLng(lat, lng),
                          width: 120,
                          height: 24,
                          child: IgnorePointer(
                            child: Center(
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                                decoration: BoxDecoration(
                                  color: _satelliteMode
                                      ? Colors.black.withValues(alpha: 0.65)
                                      : Colors.white.withValues(alpha: 0.90),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: _satelliteMode
                                        ? Colors.white.withValues(alpha: 0.4)
                                        : GBColors.primary.withValues(alpha: 0.25),
                                    width: 0.7,
                                  ),
                                ),
                                child: Text(
                                  label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: _satelliteMode ? Colors.white : Colors.black87,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                ],
              ),
              if (!_satelliteMode && _tileState.showErrorBanner)
                Positioned(
                  left: 10,
                  right: 10,
                  top: 10,
                  child: Material(
                    key: const Key('map_tile_error_banner'),
                    elevation: 2,
                    borderRadius: BorderRadius.circular(10),
                    color: isDark ? const Color(0xFF3B240C) : const Color(0xFFFFF7ED),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      child: Row(
                        children: [
                          Icon(Icons.wifi_off_rounded, size: 16, color: Colors.orange.shade800),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              isHi ? kMapTilesLoadErrorHi : kMapTilesLoadErrorEn,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: isDark ? const Color(0xFFFDE68A) : const Color(0xFF9A3412),
                              ),
                            ),
                          ),
                          if (_tileState.canRetry)
                            TextButton(
                              key: const Key('btn_retry_map_tiles'),
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              onPressed: () {
                                if (_tileState.retry()) {
                                  setState(() {});
                                }
                              },
                              child: Text(
                                isHi ? 'पुनः प्रयास' : 'Retry',
                                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: GBColors.primary),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              if (!useGoogleSdk)
                Positioned(
                  left: 8,
                  bottom: 8,
                  child: IgnorePointer(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.88),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        _satelliteMode ? kEsriHybridAttribution : _tileState.activeAttribution,
                        style: const TextStyle(fontSize: 8.5, color: Colors.black87, fontWeight: FontWeight.w500),
                      ),
                    ),
                  ),
                ),

              // Fixed Center Pin + Live Floating Locality Pill directly above pin
              IgnorePointer(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 46),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          key: const Key('map_center_pin_label'),
                          constraints: const BoxConstraints(maxWidth: 210),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: _isMapPanning
                                ? Colors.black87
                                : (isDark ? GBColors.cardDark : Colors.white),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: GBColors.primary.withValues(alpha: 0.45),
                              width: 1,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.16),
                                blurRadius: 6,
                                offset: const Offset(0, 2),
                              ),
                            ],
                          ),
                          child: Text(
                            _isMapPanning
                                ? (isHi ? 'पिन यहाँ छोड़ें' : 'Drop pin here')
                                : (headingText.isNotEmpty
                                    ? headingText
                                    : (isHi ? 'चुना गया स्थान' : 'Selected Location')),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: _isMapPanning
                                  ? Colors.white
                                  : (isDark ? Colors.white : GBColors.primary),
                            ),
                          ),
                        ),
                        const SizedBox(height: 3),
                        AnimatedScale(
                          scale: _isMapPanning ? 1.15 : 1.0,
                          duration: const Duration(milliseconds: 120),
                          child: const Icon(
                            Icons.location_on,
                            key: Key('customer_center_delivery_pin'),
                            size: 46,
                            color: GBColors.primary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // Compact Map / Satellite toggle (Hybrid satellite auto-zooms to rooftop detail)
              Positioned(
                right: 12,
                bottom: 68,
                child: Material(
                  key: const Key('btn_toggle_map_satellite'),
                  elevation: 3,
                  borderRadius: BorderRadius.circular(20),
                  color: isDark ? GBColors.cardDark : Colors.white,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: () {
                      final nextSat = !_satelliteMode;
                      setState(() => _satelliteMode = nextSat);
                      if (nextSat && _mapZoom < 15.5) {
                        _mapZoom = 15.5;
                        if (useGoogleSdk && _googleMapController != null) {
                          try {
                            _suppressNextCameraIdle = true;
                            _googleMapController!.animateCamera(
                              gmaps.CameraUpdate.newLatLngZoom(
                                gmaps.LatLng(_currentLat, _currentLng),
                                15.5,
                              ),
                            );
                          } catch (_) {}
                        } else {
                          try {
                            _programmaticFlutterMove = true;
                            _flutterMapController.move(osm.LatLng(_currentLat, _currentLng), 15.5);
                            Future.microtask(() => _programmaticFlutterMove = false);
                          } catch (_) {
                            _programmaticFlutterMove = false;
                          }
                        }
                      }
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _satelliteMode ? Icons.map_outlined : Icons.satellite_alt,
                            size: 16,
                            color: GBColors.primary,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            _satelliteMode
                                ? (isHi ? 'मैप' : 'Map')
                                : (isHi ? 'सैटेलाइट' : 'Satellite'),
                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

              // Single Clean My Location Recenter Button
              if (useGoogleSdk)
                Positioned(
                  right: 12,
                  bottom: 14,
                  child: FloatingActionButton.small(
                    key: const Key('btn_recenter_gps'),
                    heroTag: 'customer_recenter_gps',
                    backgroundColor: isDark ? GBColors.cardDark : Colors.white,
                    foregroundColor: GBColors.primary,
                    elevation: 3,
                    onPressed: _isLocating ? null : () => _fetchDeviceGpsLocation(),
                    child: _isLocating
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.my_location, size: 20),
                  ),
                ),

              // Google Places Search Suggestions Overlay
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
                            item['landmark'],
                            item['block'],
                            item['district'],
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

        // BOTTOM SECTION — COMPACT SELECTED LOCATION
        Container(
          key: const Key('compact_selected_location_panel'),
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
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight,
                      ),
                    ),
                    const Spacer(),
                    if (_isLocating || _isReverseGeocoding)
                      const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.location_on, color: GBColors.primary, size: 26),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            headingText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 21),
                          ),
                          if (_nearLandmark.isNotEmpty) ...[
                            const SizedBox(height: 3),
                            Text(
                              isHi ? 'पास में: $_nearLandmark' : 'Near: $_nearLandmark',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: isDark ? Colors.grey.shade300 : Colors.grey.shade800,
                              ),
                            ),
                          ],
                          Builder(builder: (_) {
                            final areaParts = _dedupeParts([
                              if (_block.trim().isNotEmpty &&
                                  _block.trim().toLowerCase() != headingText.toLowerCase())
                                _block.trim(),
                              if (_district.trim().isNotEmpty &&
                                  !_isDivisionText(_district) &&
                                  _district.trim().toLowerCase() != headingText.toLowerCase())
                                _district.trim(),
                            ]);
                            if (areaParts.isEmpty) return const SizedBox.shrink();
                            return Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(
                                areaParts.join(', '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: isDark ? Colors.grey.shade400 : Colors.grey.shade700,
                                ),
                              ),
                            );
                          }),
                          if (_nearbyVillages.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              isHi ? 'नजदीकी: $villagesText' : 'Nearby: $villagesText',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: isDark ? Colors.grey.shade400 : Colors.grey.shade700,
                              ),
                            ),
                          ],
                          if (_pinCode.trim().isNotEmpty) ...[
                            const SizedBox(height: 3),
                            Text(
                              isHi ? 'पिन: ${_pinCode.trim()}' : 'PIN: ${_pinCode.trim()}',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: isDark ? Colors.grey.shade200 : Colors.grey.shade900,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // Edit Address
                SizedBox(
                  width: double.infinity,
                  height: 44,
                  child: OutlinedButton(
                    key: const Key('btn_edit_address_manually'),
                    onPressed: _proceedToAddressDetails,
                    style: OutlinedButton.styleFrom(
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    child: Text(
                      loc.tr('edit_address'),
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                    ),
                  ),
                ),
                const SizedBox(height: 8),

                // Confirm Address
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
                            loc.tr('confirm_address'),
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

  // SCREEN 3 — MANUAL ADDRESS EDITING FORM
  Widget _buildStep2ManualAddressForm(GBLocalizations loc, bool isDark) {
    final compactTitle = _villageController.text.trim().isNotEmpty
        ? _villageController.text.trim()
        : (_tolaController.text.trim().isNotEmpty ? _tolaController.text.trim() : _compactHeading(loc));
    final pin = _pinController.text.trim().isNotEmpty ? _pinController.text.trim() : _pinCode;
    final subParts = _dedupeParts([
      if (_nearLandmark.isNotEmpty) _nearLandmark,
      if (_districtController.text.trim().isNotEmpty) _districtController.text.trim(),
    ]);
    final summarySubtitle = [
      if (subParts.isNotEmpty) subParts.join(', '),
      if (pin.isNotEmpty) 'PIN $pin',
    ].join(' · ');

    return Form(
      key: _formKey,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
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
                          compactTitle,
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                        ),
                        if (summarySubtitle.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              summarySubtitle,
                              style: TextStyle(fontSize: 12, color: isDark ? Colors.grey.shade300 : Colors.grey.shade700),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),

            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const Key('btn_step1_change_location'),
                onPressed: () => setState(() => _step = 1),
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

            TextFormField(
              controller: _nameController,
              decoration: InputDecoration(
                labelText: loc.tr('full_name_label'),
                prefixIcon: const Icon(Icons.person_outline),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
              validator: (val) => (val == null || val.trim().isEmpty)
                  ? (loc.isHindi ? 'नाम आवश्यक है' : 'Name is required')
                  : null,
            ),
            const SizedBox(height: 12),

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
                if (val == null || val.trim().isEmpty) {
                  return loc.isHindi ? 'मोबाइल नंबर आवश्यक है' : 'Phone number is required';
                }
                if (!RegExp(r'^[6-9]\d{9}$').hasMatch(val.trim())) {
                  return loc.isHindi ? 'मान्य 10 अंकों का मोबाइल नंबर दर्ज करें' : 'Enter a valid 10-digit mobile number';
                }
                return null;
              },
            ),
            const SizedBox(height: 12),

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

            TextFormField(
              controller: _villageController,
              onChanged: (_) => _userEditedFields.add('village'),
              decoration: InputDecoration(
                labelText: loc.tr('village_locality_label'),
                prefixIcon: const Icon(Icons.location_city_outlined),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
              validator: (val) => (val == null || val.trim().isEmpty)
                  ? (loc.isHindi ? 'गाँव / मोहल्ला आवश्यक है' : 'Village / Locality is required')
                  : null,
            ),
            const SizedBox(height: 12),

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

            TextFormField(
              controller: _postOfficeController,
              onChanged: (_) => _userEditedFields.add('post_office'),
              decoration: InputDecoration(
                labelText: loc.tr('post_office_label'),
                prefixIcon: const Icon(Icons.local_post_office_outlined),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
            const SizedBox(height: 12),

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
                  return loc.isHindi ? 'मान्य 6 अंकों का पिन कोड दर्ज करें' : 'Enter a valid 6-digit PIN code';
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
