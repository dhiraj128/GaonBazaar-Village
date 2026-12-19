import 'dart:async';
import 'package:design_system/design_system.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as gmaps;
import 'package:latlong2/latlong.dart' as osm;
import 'package:shared_models/shared_models.dart';
import '../state/runner_state.dart';

class RunnerPickedServiceArea {
  final double latitude;
  final double longitude;
  final String village;
  final String panchayat;
  final String landmark;
  final String block;
  final String district;
  final String stateName;
  final String pinCode;

  const RunnerPickedServiceArea({
    required this.latitude,
    required this.longitude,
    required this.village,
    this.panchayat = '',
    this.landmark = '',
    this.block = '',
    this.district = '',
    this.stateName = '',
    this.pinCode = '',
  });
}

/// Interactive 8 km Runner delivery service-area map & village selector.
/// Completely independent of the rider's live GPS updates while on trips.
class RunnerServiceAreaPickerScreen extends StatefulWidget {
  final double? initialLat;
  final double? initialLng;
  final String initialVillage;
  final String initialPanchayat;
  final String initialLandmark;
  final String initialBlock;
  final String initialDistrict;
  final String initialState;
  final String initialPinCode;

  const RunnerServiceAreaPickerScreen({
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
  State<RunnerServiceAreaPickerScreen> createState() =>
      _RunnerServiceAreaPickerScreenState();
}

class _RunnerServiceAreaPickerScreenState
    extends State<RunnerServiceAreaPickerScreen> {
  final MapController _mapController = MapController();
  gmaps.GoogleMapController? _googleMapController;
  bool get _useNativeGoogleMaps =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);
  bool _suppressNextCameraIdle = false;
  double? _pendingLat;
  double? _pendingLng;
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
  double _zoom = 15.0; // Clear street/village framing; pinch-zoom up to 19

  @override
  void initState() {
    super.initState();
    final hasInit = hasValidCoordinates(widget.initialLat, widget.initialLng);
    _lat = hasInit ? widget.initialLat! : 22.9734;
    _lng = hasInit ? widget.initialLng! : 78.6569;
    _zoom = hasInit ? 15.0 : 5.2;
    _villageCtrl.text = widget.initialVillage;
    _panchayatCtrl.text = widget.initialPanchayat;
    _landmarkCtrl.text = widget.initialLandmark;
    _blockCtrl.text = widget.initialBlock;
    _districtCtrl.text = widget.initialDistrict;
    _stateCtrl.text = widget.initialState;
    _pinCtrl.text = widget.initialPinCode;

    final initVillage = widget.initialVillage.trim();
    final initBlock = widget.initialBlock.trim();
    final initDist = widget.initialDistrict.trim();
    final isStale = initDist.toLowerCase().contains('division') ||
        (initVillage.isNotEmpty && initBlock.isNotEmpty && initVillage.toLowerCase() == initBlock.toLowerCase());

    if (!hasInit) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _detectCurrentGps(quietIfUnavailable: true);
      });
    } else if (isStale || initVillage.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _reverseGeocode(_lat, _lng);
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

  String _cleanAdminValue(String raw, {String blockName = '', String districtName = ''}) {
    final v = raw.trim();
    if (v.isEmpty) return '';
    final low = v.toLowerCase();
    if (low.contains('division')) return '';
    if (blockName.isNotEmpty && low == blockName.toLowerCase()) return '';
    if (districtName.isNotEmpty && low == districtName.toLowerCase()) return '';
    return v;
  }

  void _applyFields(Map<String, dynamic> data, {bool forceOverwrite = false}) {
    final rawBlock = (data['block'] ?? '').toString().trim();
    final rawDistrict = (data['district'] ?? '').toString().trim();
    final block = rawBlock.toLowerCase().contains('division') ? '' : rawBlock;
    final district = rawDistrict.toLowerCase().contains('division') ? '' : rawDistrict;
    final village = _cleanAdminValue((data['village'] ?? '').toString(), blockName: block, districtName: district);
    final panchayat = _cleanAdminValue((data['panchayat'] ?? data['gram_panchayat'] ?? '').toString(), blockName: block, districtName: district);
    final landmark = (data['landmark'] ?? data['near_landmark'] ?? '').toString().trim();
    final stateName = (data['state'] ?? '').toString().trim();
    final pinCode = (data['pin_code'] ?? data['pincode'] ?? '').toString().trim();

    if (forceOverwrite) _userEditedFields.clear();
    if (forceOverwrite || !_userEditedFields.contains('village')) {
      if (village.isNotEmpty || forceOverwrite) _villageCtrl.text = village;
    }
    if (forceOverwrite || !_userEditedFields.contains('panchayat')) {
      if (panchayat.isNotEmpty || forceOverwrite) _panchayatCtrl.text = panchayat;
    }
    if (landmark.isNotEmpty && (forceOverwrite || !_userEditedFields.contains('landmark'))) {
      _landmarkCtrl.text = landmark;
    }
    if (block.isNotEmpty && (forceOverwrite || !_userEditedFields.contains('block'))) {
      _blockCtrl.text = block;
    }
    if (district.isNotEmpty && (forceOverwrite || !_userEditedFields.contains('district'))) {
      _districtCtrl.text = district;
    }
    if (stateName.isNotEmpty && (forceOverwrite || !_userEditedFields.contains('state'))) {
      _stateCtrl.text = stateName;
    }
    if (pinCode.isNotEmpty && (forceOverwrite || !_userEditedFields.contains('pin'))) {
      _pinCtrl.text = pinCode;
    }
  }

  void _moveCenter(double lat, double lng, {bool triggerReverseGeocode = true, bool moveMap = true}) {
    if (!hasValidCoordinates(lat, lng)) return;
    final moved = (lat - _lat).abs() > 0.00010 || (lng - _lng).abs() > 0.00010;
    setState(() {
      _lat = lat;
      _lng = lng;
      if (triggerReverseGeocode && moved) {
        _userEditedFields.clear();
      }
    });
    if (moveMap) {
      if (_useNativeGoogleMaps && _googleMapController != null) {
        _suppressNextCameraIdle = true;
        try {
          _googleMapController!.animateCamera(
            gmaps.CameraUpdate.newLatLngZoom(gmaps.LatLng(lat, lng), _zoom),
          );
        } catch (_) {}
      }
      _programmaticMove = true;
      try {
        _mapController.move(osm.LatLng(lat, lng), _zoom);
      } catch (_) {}
      Future.delayed(const Duration(milliseconds: 220), () {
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
      final state = RunnerStateProvider.of(context);
      final res = await state.apiClient.reverseGeocodeCoordinates(lat, lng);
      if (mounted && res.isSuccess && res.data != null) {
        setState(() => _applyFields(res.data!));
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
      final state = RunnerStateProvider.of(context);
      final res = await state.apiClient.searchAddressPlaces(query, lat: _lat, lng: _lng);
      if (!mounted) return;
      if (res.isSuccess && res.data != null) {
        setState(() {
          _searchResults = res.data!;
          if (_searchResults.isEmpty) {
            _searchWarning = state.isHindi
                ? 'कोई सटीक स्थान नहीं मिला। मानचित्र पर केंद्र पिन चुनें।'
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
      if (mounted) setState(() => _searchResults = <Map<String, dynamic>>[]);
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
      _applyFields(item, forceOverwrite: true);
    });
    if (sLat != null && sLng != null && hasValidCoordinates(sLat, sLng)) {
      _moveCenter(sLat, sLng, triggerReverseGeocode: _villageCtrl.text.trim().isEmpty);
    }
  }

  Future<void> _detectCurrentGps({bool quietIfUnavailable = false}) async {
    if (_isLocating || !mounted) return;
    final state = RunnerStateProvider.of(context);
    final isHi = state.isHindi;
    setState(() => _isLocating = true);
    try {
      final enabled = quietIfUnavailable
          ? await Geolocator.isLocationServiceEnabled().timeout(const Duration(seconds: 4))
          : await Geolocator.isLocationServiceEnabled();
      if (!enabled) {
        if (!quietIfUnavailable && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                isHi ? 'कृपया मोबाइल लोकेशन (GPS) चालू करें।' : 'Please turn on GPS location services.',
              ),
              backgroundColor: GBColors.warning,
            ),
          );
        }
        return;
      }
      var perm = quietIfUnavailable
          ? await Geolocator.checkPermission().timeout(const Duration(seconds: 4))
          : await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
        if (!quietIfUnavailable && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                isHi
                    ? 'लोकेशन अनुमति नहीं मिली। आप ऊपर गाँव/पंचायत खोजकर क्षेत्र चुन सकते हैं।'
                    : 'Location permission denied. You can still search your village/Panchayat above.',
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
      _moveCenter(pos.latitude, pos.longitude, triggerReverseGeocode: true);
    } catch (_) {
      if (!quietIfUnavailable && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(isHi ? 'GPS सिग्नल नहीं मिल सका।' : 'Could not obtain GPS signal.'),
            backgroundColor: GBColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isLocating = false);
    }
  }

  void _confirmSelection() {
    final state = RunnerStateProvider.of(context);
    final isHi = state.isHindi;
    final village = _villageCtrl.text.trim();
    if (village.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isHi
                ? 'कृपया अपने डिलीवरी क्षेत्र के मुख्य गाँव / पंचायत का नाम दर्ज करें।'
                : 'Please enter the center village / Gram Panchayat name.',
          ),
          backgroundColor: GBColors.error,
        ),
      );
      return;
    }
    Navigator.of(context).pop(
      RunnerPickedServiceArea(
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
    final state = RunnerStateProvider.of(context);
    final isHi = state.isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final areaLabel = _villageCtrl.text.trim().isNotEmpty
        ? _villageCtrl.text.trim()
        : (_panchayatCtrl.text.trim().isNotEmpty ? _panchayatCtrl.text.trim() : (isHi ? 'चयनित स्थान' : 'Selected Area'));

    final tileUrl = _satelliteMode
        ? 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}'
        : _tileState.activeUrlTemplate;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          isHi ? 'अपना डिलीवरी क्षेत्र चुनें (8 किमी)' : 'Choose Delivery Area (8 km)',
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
            child: Column(
              children: [
                TextField(
                  key: const Key('runner_area_search_field'),
                  controller: _searchCtrl,
                  onChanged: _onSearchChanged,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (val) {
                    if (val.trim().length >= 2) _runPlaceSearch(val.trim());
                  },
                  decoration: InputDecoration(
                    hintText: isHi
                        ? 'गाँव, ग्राम पंचायत या पिन खोजें...'
                        : 'Search Village / Gram Panchayat / PIN...',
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
                if (_useNativeGoogleMaps)
                  gmaps.GoogleMap(
                    key: const Key('runner_area_google_map'),
                    initialCameraPosition: gmaps.CameraPosition(
                      target: gmaps.LatLng(_lat, _lng),
                      zoom: _zoom,
                    ),
                    mapType: _satelliteMode ? gmaps.MapType.hybrid : gmaps.MapType.normal,
                    minMaxZoomPreference: const gmaps.MinMaxZoomPreference(5.0, 19.0),
                    myLocationButtonEnabled: false,
                    zoomControlsEnabled: false,
                    compassEnabled: false,
                    mapToolbarEnabled: false,
                    circles: {
                      gmaps.Circle(
                        circleId: const gmaps.CircleId('service_area_8km'),
                        center: gmaps.LatLng(_lat, _lng),
                        radius: RunnerStateProvider.of(context).serviceAreaRadiusKm * 1000.0,
                        fillColor: const Color(0xFF1E3A8A).withValues(alpha: 0.14),
                        strokeColor: const Color(0xFF1E3A8A),
                        strokeWidth: 2,
                      ),
                    },
                    onMapCreated: (ctrl) => _googleMapController = ctrl,
                    onTap: (point) {
                      _moveCenter(point.latitude, point.longitude, moveMap: true);
                      _suppressNextCameraIdle = true;
                      _googleMapController?.animateCamera(
                        gmaps.CameraUpdate.newLatLng(gmaps.LatLng(point.latitude, point.longitude)),
                      );
                    },
                    onCameraMove: (cam) {
                      _zoom = cam.zoom;
                      _pendingLat = cam.target.latitude;
                      _pendingLng = cam.target.longitude;
                    },
                    onCameraIdle: () {
                      if (_suppressNextCameraIdle) {
                        _suppressNextCameraIdle = false;
                        return;
                      }
                      final tLat = _pendingLat ?? _lat;
                      final tLng = _pendingLng ?? _lng;
                      if ((tLat - _lat).abs() > 0.00010 || (tLng - _lng).abs() > 0.00010) {
                        _moveCenter(tLat, tLng, moveMap: false);
                      }
                    },
                  )
                else
                  FlutterMap(
                  mapController: _mapController,
                  options: MapOptions(
                    initialCenter: osm.LatLng(_lat, _lng),
                    initialZoom: _zoom,
                    minZoom: 5,
                    maxZoom: _satelliteMode ? 18 : _tileState.maxNativeZoom.toDouble(),
                    backgroundColor: const Color(0xFFF2EFE9),
                    onTap: (_, point) => _moveCenter(point.latitude, point.longitude, moveMap: true),
                    onPositionChanged: (camera, hasGesture) {
                      _zoom = camera.zoom;
                      if (hasGesture && !_programmaticMove) {
                        _moveCenter(camera.center.latitude, camera.center.longitude, moveMap: false);
                      }
                    },
                  ),
                  children: [
                    TileLayer(
                      key: ValueKey('runner_area_tile_${_satelliteMode ? 'sat' : _tileState.activeStyleName}_${_tileState.retryGeneration}'),
                      urlTemplate: tileUrl,
                      fallbackUrl: _satelliteMode ? null : _tileState.fallbackUrlTemplate,
                      maxNativeZoom: _satelliteMode ? 18 : _tileState.maxNativeZoom,
                      evictErrorTileStrategy: EvictErrorTileStrategy.dispose,
                      userAgentPackageName: 'com.gaonbazaar.runner',
                      keepBuffer: 2,
                      panBuffer: 1,
                      errorTileCallback: _satelliteMode
                          ? null
                          : (tile, error, stackTrace) {
                              final safeErr = error.toString().replaceAll(RegExp(r'apiKey=[^&\s]+', caseSensitive: false), 'apiKey=REDACTED');
                              debugPrint('[GBMap:RunnerArea] tile_error style=${_tileState.activeStyleName} z=${tile.coordinates.z}/${tile.coordinates.x}/${tile.coordinates.y} err=$safeErr');
                              if (_tileState.recordTileError()) {
                                WidgetsBinding.instance.addPostFrameCallback((_) {
                                  if (mounted) setState(() {});
                                });
                                WidgetsBinding.instance.ensureVisualUpdate();
                              }
                            },
                    ),
                    CircleLayer(
                      circles: [
                        CircleMarker(
                          point: osm.LatLng(_lat, _lng),
                          radius: RunnerStateProvider.of(context).serviceAreaRadiusKm * 1000.0,
                          useRadiusInMeter: true,
                          color: const Color(0xFF1E3A8A).withValues(alpha: 0.14),
                          borderColor: const Color(0xFF1E3A8A),
                          borderStrokeWidth: 2.0,
                        ),
                      ],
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

                if (!_useNativeGoogleMaps)
                  Positioned(
                    left: 8,
                    bottom: 6,
                    child: IgnorePointer(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.85),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          _satelliteMode ? '© Esri World Imagery' : _tileState.activeAttribution,
                          style: const TextStyle(fontSize: 8.5, color: Colors.black87, fontWeight: FontWeight.w500),
                        ),
                      ),
                    ),
                  ),

                const IgnorePointer(
                  child: Center(
                    child: Padding(
                      padding: EdgeInsets.only(bottom: 30),
                      child: Icon(
                        Icons.location_on,
                        size: 46,
                        color: Color(0xFF1E3A8A),
                      ),
                    ),
                  ),
                ),

                Positioned(
                  left: 12,
                  top: 10,
                  right: 12,
                  child: Align(
                    alignment: Alignment.topLeft,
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
                          const Icon(Icons.radar_rounded, size: 15, color: Color(0xFF1E3A8A)),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Builder(
                              builder: (context) {
                                final rKm = RunnerStateProvider.of(context).serviceAreaRadiusKm;
                                final rStr = rKm == rKm.roundToDouble() ? rKm.toStringAsFixed(0) : rKm.toStringAsFixed(1);
                                return Text(
                                  isHi
                                      ? '$areaLabel के $rStr किमी दायरे में डिलीवरी'
                                      : 'Deliver within $rStr km of $areaLabel',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
                                );
                              },
                            ),
                          ),
                          if (_isReverseGeocoding) ...[
                            const SizedBox(width: 6),
                            const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2)),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),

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
                                  _satelliteMode ? Icons.map_outlined : Icons.satellite_alt_rounded,
                                  size: 16,
                                  color: GBColors.primary,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  _satelliteMode ? (isHi ? 'मानचित्र' : 'Map') : (isHi ? 'सैटेलाइट' : 'Satellite'),
                                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      FloatingActionButton.small(
                        heroTag: 'runner_service_area_gps_fab',
                        backgroundColor: const Color(0xFF1E3A8A),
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
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      key: const Key('btn_runner_use_current_location'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF1E3A8A),
                        side: const BorderSide(color: Color(0xFF1E3A8A)),
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      onPressed: _isLocating ? null : () => _detectCurrentGps(),
                      icon: _isLocating
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.my_location, size: 18),
                      label: Text(
                        _isLocating
                            ? (isHi ? 'GPS लोकेशन खोज रहे हैं...' : 'Detecting Current Location...')
                            : (isHi ? 'मेरी वर्तमान लोकेशन उपयोग करें' : 'Use My Current Location'),
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.of(context).size.height * 0.34,
                    ),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.only(top: 12, bottom: 4),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TextField(
                            key: const Key('runner_picker_village_field'),
                            controller: _villageCtrl,
                            onChanged: (_) => _userEditedFields.add('village'),
                            decoration: InputDecoration(
                              labelText: isHi ? 'गाँव / बाज़ार *' : 'Village / Market *',
                              hintText: isHi ? 'उदा: चतुरशी, मीनापुर' : 'e.g. Chaturshi, Minapur',
                              isDense: true,
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            key: const Key('runner_picker_panchayat_field'),
                            controller: _panchayatCtrl,
                            onChanged: (_) => _userEditedFields.add('panchayat'),
                            decoration: InputDecoration(
                              labelText: isHi ? 'ग्राम पंचायत' : 'Gram Panchayat',
                              hintText: isHi ? 'ग्राम पंचायत दर्ज करें' : 'Enter Gram Panchayat',
                              isDense: true,
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            key: const Key('runner_picker_landmark_field'),
                            controller: _landmarkCtrl,
                            onChanged: (_) => _userEditedFields.add('landmark'),
                            decoration: InputDecoration(
                              labelText: isHi ? 'प्रमुख पहचान' : 'Landmark',
                              hintText: isHi ? 'मंदिर, स्कूल या चौक के पास' : 'Near temple, school, or chowk',
                              isDense: true,
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            key: const Key('runner_picker_block_field'),
                            controller: _blockCtrl,
                            onChanged: (_) => _userEditedFields.add('block'),
                            decoration: InputDecoration(
                              labelText: isHi ? 'प्रखंड / ब्लॉक' : 'Block',
                              isDense: true,
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            key: const Key('runner_picker_district_field'),
                            controller: _districtCtrl,
                            onChanged: (_) => _userEditedFields.add('district'),
                            decoration: InputDecoration(
                              labelText: isHi ? 'जिला' : 'District',
                              isDense: true,
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            key: const Key('runner_picker_state_field'),
                            controller: _stateCtrl,
                            onChanged: (_) => _userEditedFields.add('state'),
                            decoration: InputDecoration(
                              labelText: isHi ? 'राज्य' : 'State',
                              isDense: true,
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            key: const Key('runner_picker_pin_field'),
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
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      key: const Key('btn_confirm_runner_service_area'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF1E3A8A),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      onPressed: _confirmSelection,
                      icon: const Icon(Icons.check_circle_outline),
                      label: Text(
                        isHi ? 'डिलीवरी क्षेत्र सहेजें' : 'Confirm Delivery Area',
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
