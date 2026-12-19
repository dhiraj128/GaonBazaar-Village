import 'dart:async';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart' as osm;
import 'package:api_client/api_client.dart';
import 'package:maplibre_gl/maplibre_gl.dart' as maplibre;
import 'package:shared_models/shared_models.dart';
import '../state/vendor_state.dart';

class VendorPickedStoreLocation {
  final double latitude;
  final double longitude;
  final String village;
  final String panchayat;
  final String landmark;
  final String block;
  final String district;
  final String stateName;
  final String pinCode;

  const VendorPickedStoreLocation({
    required this.latitude,
    required this.longitude,
    required this.village,
    this.panchayat = '',
    required this.landmark,
    required this.block,
    required this.district,
    this.stateName = '',
    this.pinCode = '',
  });
}

/// Focused store-location search & pin selection screen for vendors.
/// Intentionally excludes Runner navigation, route lines, or continuous tracking.
class VendorStoreLocationPickerScreen extends StatefulWidget {
  final double? initialLat;
  final double? initialLng;
  final String initialVillage;
  final String initialPanchayat;
  final String initialLandmark;
  final String initialBlock;
  final String initialDistrict;
  final String initialState;
  final String initialPinCode;

  const VendorStoreLocationPickerScreen({
    super.key,
    this.initialLat,
    this.initialLng,
    this.initialVillage = '',
    this.initialPanchayat = '',
    this.initialLandmark = '',
    this.initialBlock = '',
    this.initialDistrict = '',
    this.initialState = '',
    this.initialPinCode = '',
  });

  @override
  State<VendorStoreLocationPickerScreen> createState() =>
      _VendorStoreLocationPickerScreenState();
}

class _VendorStoreLocationPickerScreenState
    extends State<VendorStoreLocationPickerScreen> {
  maplibre.MapLibreMapController? _maplibreController;
  String? _olaStyleJson;
  final MapController _mapController = MapController();
  final MapTileFallbackState _tileState = MapTileFallbackState();
  final TextEditingController _searchCtrl = TextEditingController();
  final TextEditingController _villageCtrl = TextEditingController();
  final TextEditingController _panchayatCtrl = TextEditingController();
  final TextEditingController _landmarkCtrl = TextEditingController();
  final TextEditingController _blockCtrl = TextEditingController();
  final TextEditingController _districtCtrl = TextEditingController();
  final TextEditingController _stateCtrl = TextEditingController();
  final TextEditingController _pinCtrl = TextEditingController();
  final Set<String> _userEditedFields = <String>{};

  Timer? _searchDebounce;
  Timer? _reverseDebounce;
  bool _programmaticMove = false;
  bool _satelliteMode = false;
  bool _isSearching = false;
  bool _isLocating = false;
  bool _isReverseGeocoding = false;
  List<Map<String, dynamic>> _searchResults = <Map<String, dynamic>>[];
  String? _searchWarning;

  late double _lat;
  late double _lng;
  double _zoom = 12.2;

  @override
  void initState() {
    super.initState();
    if (hasOlaMapsApiKey) {
      loadResolvedOlaMapsStyleJson().then((json) {
        if (mounted) setState(() => _olaStyleJson = json);
      }, onError: (_) {});
    }
    final hasInit = widget.initialLat != null &&
        widget.initialLng != null &&
        !(widget.initialLat == 0.0 && widget.initialLng == 0.0);
    _lat = hasInit ? widget.initialLat! : 26.2230;
    _lng = hasInit ? widget.initialLng! : 85.3520;
    _villageCtrl.text = widget.initialVillage;
    _panchayatCtrl.text = widget.initialPanchayat;
    _landmarkCtrl.text = widget.initialLandmark;
    _blockCtrl.text = widget.initialBlock;
    _districtCtrl.text = widget.initialDistrict;
    _stateCtrl.text = widget.initialState;
    _pinCtrl.text = widget.initialPinCode;

    if (widget.initialVillage.trim().isNotEmpty) {
      _userEditedFields.add('village');
    }

    if (!hasInit) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _detectCurrentGps(quietIfUnavailable: true);
      });
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _reverseDebounce?.cancel();
    _mapController.dispose();
    _searchCtrl.dispose();
    _villageCtrl.dispose();
    _panchayatCtrl.dispose();
    _landmarkCtrl.dispose();
    _blockCtrl.dispose();
    _districtCtrl.dispose();
    _stateCtrl.dispose();
    _pinCtrl.dispose();
    super.dispose();
  }

  String _cleanRuralField(String? raw, {String blockName = ''}) {
    final val = (raw ?? '').trim();
    if (val.isEmpty) return '';
    if (blockName.isNotEmpty && val.toLowerCase() == blockName.toLowerCase()) {
      return '';
    }
    return val;
  }

  void _applyLocationFields(Map<String, dynamic> data, {bool forceOverwrite = false}) {
    final block = (data['block'] ?? '').toString().trim();
    final district = (data['district'] ?? '').toString().trim();
    final village = _cleanRuralField(data['village']?.toString(), blockName: block);
    final panchayat = _cleanRuralField((data['panchayat'] ?? data['gram_panchayat'])?.toString(), blockName: block);
    final landmark = (data['landmark'] ?? '').toString().trim();
    final stateName = (data['state'] ?? '').toString().trim();
    final pinCode = (data['pin_code'] ?? data['pincode'] ?? '').toString().trim();

    if (forceOverwrite) {
      _userEditedFields.clear();
    }
    if (village.isNotEmpty && (forceOverwrite || !_userEditedFields.contains('village'))) {
      _villageCtrl.text = village;
    }
    if (panchayat.isNotEmpty && (forceOverwrite || !_userEditedFields.contains('panchayat'))) {
      _panchayatCtrl.text = panchayat;
    }
    if (block.isNotEmpty && (forceOverwrite || !_userEditedFields.contains('block'))) {
      _blockCtrl.text = block;
    }
    if (district.isNotEmpty && (forceOverwrite || !_userEditedFields.contains('district'))) {
      _districtCtrl.text = district;
    }
    if (landmark.isNotEmpty && (forceOverwrite || !_userEditedFields.contains('landmark'))) {
      _landmarkCtrl.text = landmark;
    }
    if (stateName.isNotEmpty && (forceOverwrite || !_userEditedFields.contains('state'))) {
      _stateCtrl.text = stateName;
    }
    if (pinCode.isNotEmpty && (forceOverwrite || !_userEditedFields.contains('pin'))) {
      _pinCtrl.text = pinCode;
    }
  }

  void _movePin(double lat, double lng, {bool triggerReverseGeocode = true, bool moveMap = true}) {
    if (lat == 0.0 && lng == 0.0) return;
    setState(() {
      _lat = lat;
      _lng = lng;
    });
    if (moveMap) {
      _programmaticMove = true;
      try {
        _maplibreController?.animateCamera(
          maplibre.CameraUpdate.newLatLngZoom(maplibre.LatLng(lat, lng), _zoom),
        );
      } catch (_) {}
      Future.delayed(const Duration(milliseconds: 500), () {
        _programmaticMove = false;
      });
    }
    if (triggerReverseGeocode) {
      _reverseDebounce?.cancel();
      _reverseDebounce = Timer(const Duration(milliseconds: 450), () {
        _reverseGeocode(lat, lng);
      });
    }
  }

  Future<void> _reverseGeocode(double lat, double lng) async {
    if (!mounted) return;
    setState(() => _isReverseGeocoding = true);
    try {
      final state = VendorStateProvider.of(context);
      final res = await state.apiClient.reverseGeocodeCoordinates(lat, lng);
      if (mounted && res.isSuccess && res.data != null) {
        setState(() {
          _applyLocationFields(res.data!);
        });
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _isReverseGeocoding = false);
    }
  }

  void _onSearchChanged(String raw) {
    _searchDebounce?.cancel();
    final q = raw.trim();
    if (q.length < 2) {
      setState(() {
        _searchResults = <Map<String, dynamic>>[];
        _searchWarning = null;
        _isSearching = false;
      });
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 350), () => _runPlaceSearch(q));
  }

  Future<void> _runPlaceSearch(String query) async {
    if (!mounted) return;
    setState(() {
      _isSearching = true;
      _searchWarning = null;
    });
    try {
      final state = VendorStateProvider.of(context);
      final res = await state.apiClient.searchAddressPlaces(query, lat: _lat, lng: _lng);
      if (!mounted) return;
      if (res.isSuccess && res.data != null) {
        setState(() {
          _searchResults = res.data!;
          if (_searchResults.isEmpty) {
            _searchWarning = state.isHindi
                ? 'कोई सटीक स्थान नहीं मिला। मानचित्र पर पिन ले जाएँ।'
                : 'No exact match found. Move the map pin or enter fields below.';
          }
        });
      } else {
        setState(() {
          _searchResults = <Map<String, dynamic>>[];
          _searchWarning = res.errorMessage;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _searchResults = <Map<String, dynamic>>[];
        });
      }
    } finally {
      if (mounted) setState(() => _isSearching = false);
    }
  }

  void _selectSearchResult(Map<String, dynamic> item) {
    final sLat = (item['latitude'] as num?)?.toDouble();
    final sLng = (item['longitude'] as num?)?.toDouble();
    setState(() {
      _searchResults = <Map<String, dynamic>>[];
      _searchWarning = null;
      _applyLocationFields(item, forceOverwrite: true);
    });
    if (sLat != null && sLng != null && !(sLat == 0.0 && sLng == 0.0)) {
      _movePin(sLat, sLng, triggerReverseGeocode: _villageCtrl.text.trim().isEmpty);
    }
  }

  Future<void> _detectCurrentGps({bool quietIfUnavailable = false}) async {
    if (_isLocating || !mounted) return;
    final state = VendorStateProvider.of(context);
    final isHi = state.isHindi;
    setState(() => _isLocating = true);
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) {
        if (!quietIfUnavailable && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                isHi
                    ? 'कृपया मोबाइल लोकेशन (GPS) चालू करें।'
                    : 'Please enable GPS location services.',
              ),
              backgroundColor: GBColors.warning,
            ),
          );
        }
        return;
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
        if (!quietIfUnavailable && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                isHi ? 'लोकेशन अनुमति अस्वीकृत है।' : 'Location permission denied.',
              ),
              backgroundColor: GBColors.error,
            ),
          );
        }
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 10),
        ),
      );
      if (!mounted) return;
      _userEditedFields.clear();
      _movePin(pos.latitude, pos.longitude, triggerReverseGeocode: true);
    } catch (_) {
      if (!quietIfUnavailable && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isHi ? 'GPS सिग्नल नहीं मिल सका।' : 'Could not obtain GPS signal.',
            ),
            backgroundColor: GBColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isLocating = false);
    }
  }

  void _confirmSelection() {
    final state = VendorStateProvider.of(context);
    final isHi = state.isHindi;
    final village = _villageCtrl.text.trim();
    if (village.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isHi
                ? 'कृपया गाँव / बाज़ार का नाम दर्ज करें।'
                : 'Please enter your store village or market name.',
          ),
          backgroundColor: GBColors.error,
        ),
      );
      return;
    }
    Navigator.of(context).pop(
      VendorPickedStoreLocation(
        latitude: _lat,
        longitude: _lng,
        village: village,
        panchayat: _panchayatCtrl.text.trim(),
        landmark: _landmarkCtrl.text.trim(),
        block: _blockCtrl.text.trim(),
        district: _districtCtrl.text.trim(),
        stateName: _stateCtrl.text.trim(),
        pinCode: _pinCtrl.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = VendorStateProvider.of(context);
    final isHi = state.isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final tileUrl = _satelliteMode
        ? 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}'
        : _tileState.activeUrlTemplate;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          isHi ? 'दुकान का स्थान चुनें' : 'Select Store Location',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
            child: Column(
              children: [
                TextField(
                  key: const Key('vendor_location_search_field'),
                  controller: _searchCtrl,
                  onChanged: _onSearchChanged,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (val) {
                    if (val.trim().length >= 2) _runPlaceSearch(val.trim());
                  },
                  decoration: InputDecoration(
                    hintText: isHi
                        ? 'दुकान का स्थान खोजें (गाँव, चौक, पिन)...'
                        : 'Search Store Location (village, chowk, PIN)...',
                    prefixIcon: const Icon(Icons.search, color: GBColors.primary),
                    suffixIcon: _isSearching
                        ? const Padding(
                            padding: EdgeInsets.all(12),
                            child: SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          )
                        : (_searchCtrl.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear, size: 18),
                                onPressed: () {
                                  _searchCtrl.clear();
                                  setState(() {
                                    _searchResults = <Map<String, dynamic>>[];
                                    _searchWarning = null;
                                  });
                                },
                              )
                            : null),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    filled: true,
                    fillColor: isDark ? GBColors.cardDark : Colors.white,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  ),
                ),
                if (_searchWarning != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      _searchWarning!,
                      style: TextStyle(fontSize: 12, color: Colors.orange.shade800),
                    ),
                  ),
              ],
            ),
          ),

          Expanded(
            child: Stack(
              children: [
                if (_olaStyleJson != null && _olaStyleJson!.isNotEmpty)
                  maplibre.MapLibreMap(
                    key: const Key('vendor_ola_map'),
                    styleString: _olaStyleJson!,
                    initialCameraPosition: maplibre.CameraPosition(
                      target: maplibre.LatLng(_lat, _lng),
                      zoom: _zoom,
                    ),
                    minMaxZoomPreference: const maplibre.MinMaxZoomPreference(5.0, 18.0),
                    trackCameraPosition: true,
                    compassEnabled: false,
                    onMapCreated: (controller) {
                      _maplibreController = controller;
                    },
                    onMapClick: (_, point) => _movePin(
                      point.latitude,
                      point.longitude,
                      moveMap: true,
                    ),
                    onCameraIdle: () {
                      final cam = _maplibreController?.cameraPosition;
                      if (cam == null) return;
                      _zoom = cam.zoom;
                      if (!_programmaticMove) {
                        final dLat = (cam.target.latitude - _lat).abs();
                        final dLng = (cam.target.longitude - _lng).abs();
                        if (dLat > 0.00010 || dLng > 0.00010) {
                          _movePin(
                            cam.target.latitude,
                            cam.target.longitude,
                            moveMap: false,
                          );
                        }
                      }
                    },
                  )
                else
                  Container(
                    key: const Key('vendor_ola_map'),
                    color: const Color(0xFFF2EFE9),
                  ),

                // Fixed Center Store Pin
                const IgnorePointer(
                  child: Center(
                    child: Padding(
                      padding: EdgeInsets.only(bottom: 30),
                      child: Icon(
                        Icons.location_on,
                        size: 46,
                        color: GBColors.primary,
                      ),
                    ),
                  ),
                ),

                // Coordinates Pill
                Positioned(
                  left: 12,
                  top: 10,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: (isDark ? GBColors.cardDark : Colors.white).withValues(alpha: 0.94),
                      borderRadius: BorderRadius.circular(18),
                      boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 4)],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.storefront, size: 15, color: GBColors.primary),
                        const SizedBox(width: 6),
                        Text(
                          '${_lat.toStringAsFixed(5)}, ${_lng.toStringAsFixed(5)}',
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                        ),
                        if (_isReverseGeocoding) ...[
                          const SizedBox(width: 6),
                          const SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),

                // Map Type, Zoom & GPS Controls
                Positioned(
                  right: 12,
                  bottom: 12,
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
                          onTap: () => setState(() => _satelliteMode = !_satelliteMode),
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
                                      ? (isHi ? 'सड़क मैप' : 'Street')
                                      : (isHi ? 'सैटेलाइट' : 'Satellite'),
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
                              onTap: () {
                                _zoom = (_zoom + 1).clamp(5.0, 18.0);
                                _maplibreController?.animateCamera(
                                  maplibre.CameraUpdate.newLatLngZoom(maplibre.LatLng(_lat, _lng), _zoom),
                                );
                              },
                              child: const Padding(
                                padding: EdgeInsets.all(8),
                                child: Icon(Icons.add, size: 20),
                              ),
                            ),
                            const Divider(height: 1),
                            InkWell(
                              onTap: () {
                                _zoom = (_zoom - 1).clamp(5.0, 18.0);
                                _maplibreController?.animateCamera(
                                  maplibre.CameraUpdate.newLatLngZoom(maplibre.LatLng(_lat, _lng), _zoom),
                                );
                              },
                              child: const Padding(
                                padding: EdgeInsets.all(8),
                                child: Icon(Icons.remove, size: 20),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      FloatingActionButton.small(
                        heroTag: 'vendor_gps_fab',
                        backgroundColor: GBColors.primary,
                        foregroundColor: Colors.white,
                        onPressed: _isLocating ? null : () => _detectCurrentGps(),
                        child: _isLocating
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                              )
                            : const Icon(Icons.my_location, size: 20),
                      ),
                    ],
                  ),
                ),

                // Search Dropdown Results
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
                        constraints: const BoxConstraints(maxHeight: 220),
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: _searchResults.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (_, idx) {
                            final item = _searchResults[idx];
                            final title = (item['village'] ?? '').toString().trim().isNotEmpty
                                ? item['village'].toString().trim()
                                : (item['display_name'] ?? '').toString().trim();
                            final sub = [
                              item['block'],
                              item['district'],
                              item['state'],
                              item['pin_code'],
                            ].where((e) => e != null && e.toString().trim().isNotEmpty).join(', ');
                            return ListTile(
                              dense: true,
                              leading: const Icon(Icons.place_outlined, color: GBColors.primary),
                              title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                              subtitle: sub.isNotEmpty
                                  ? Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis)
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

          // Manual Address Details & Confirm CTA (scroll-safe fields + always-visible Confirm button)
          Container(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
            decoration: BoxDecoration(
              color: isDark ? GBColors.surfaceDark : Colors.white,
              boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 8, offset: Offset(0, -2))],
            ),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.of(context).size.height * 0.25,
                    ),
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TextField(
                            key: const Key('vendor_picker_village_field'),
                            controller: _villageCtrl,
                            onChanged: (_) => _userEditedFields.add('village'),
                            decoration: InputDecoration(
                              labelText: isHi ? 'गाँव / बाज़ार *' : 'Village / Market *',
                              isDense: true,
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  key: const Key('vendor_picker_panchayat_field'),
                                  controller: _panchayatCtrl,
                                  onChanged: (_) => _userEditedFields.add('panchayat'),
                                  decoration: InputDecoration(
                                    labelText: isHi ? 'ग्राम पंचायत' : 'Gram Panchayat',
                                    isDense: true,
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: TextField(
                                  key: const Key('vendor_picker_landmark_field'),
                                  controller: _landmarkCtrl,
                                  onChanged: (_) => _userEditedFields.add('landmark'),
                                  decoration: InputDecoration(
                                    labelText: isHi ? 'प्रमुख पहचान' : 'Landmark',
                                    isDense: true,
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  key: const Key('vendor_picker_block_field'),
                                  controller: _blockCtrl,
                                  onChanged: (_) => _userEditedFields.add('block'),
                                  decoration: InputDecoration(
                                    labelText: isHi ? 'प्रखंड / ब्लॉक' : 'Block',
                                    isDense: true,
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: TextField(
                                  key: const Key('vendor_picker_district_field'),
                                  controller: _districtCtrl,
                                  onChanged: (_) => _userEditedFields.add('district'),
                                  decoration: InputDecoration(
                                    labelText: isHi ? 'जिला' : 'District',
                                    isDense: true,
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  key: const Key('vendor_picker_state_field'),
                                  controller: _stateCtrl,
                                  onChanged: (_) => _userEditedFields.add('state'),
                                  decoration: InputDecoration(
                                    labelText: isHi ? 'राज्य' : 'State',
                                    isDense: true,
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: TextField(
                                  key: const Key('vendor_picker_pin_field'),
                                  controller: _pinCtrl,
                                  keyboardType: TextInputType.number,
                                  maxLength: 6,
                                  onChanged: (_) => _userEditedFields.add('pin'),
                                  decoration: InputDecoration(
                                    labelText: isHi ? 'पिन कोड' : 'PIN Code',
                                    counterText: '',
                                    isDense: true,
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      key: const Key('btn_confirm_vendor_store_location'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: GBColors.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      onPressed: _confirmSelection,
                      icon: const Icon(Icons.check_circle_outline),
                      label: Text(
                        isHi ? 'दुकान का स्थान सहेजें' : 'Confirm Store Location',
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                      ),
                    ),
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
