import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:api_client/api_client.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vendor/screens/account_subpages.dart';
import 'package:vendor/screens/store_location_picker_screen.dart';
import 'package:vendor/state/vendor_state.dart';

// Minimal 1x1 transparent PNG so FlutterMap tile fetches settle in widget tests.
final Uint8List _kTransparentPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

class _SilentTileHttpClient implements HttpClient {
  @override
  bool autoUncompress = true;

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _SilentHttpRequest();

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async => _SilentHttpRequest();
}

class _SilentHttpRequest implements HttpClientRequest {
  @override
  final HttpHeaders headers = _SilentHttpHeaders();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<HttpClientResponse> close() async => _SilentHttpResponse();
}

class _SilentHttpHeaders implements HttpHeaders {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _SilentHttpResponse extends Stream<List<int>> implements HttpClientResponse {
  @override
  int get statusCode => 200;

  @override
  int get contentLength => _kTransparentPng.length;

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.value(_kTransparentPng).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _LocationTestVendorApiClient extends GBApiClient {
  Map<String, dynamic>? lastSavedStorePayload;

  @override
  Future<void> probeAndSelectHost() async {}

  @override
  Future<ApiResponse<List<Map<String, dynamic>>>> searchAddressPlaces(
    String query, {
    double? lat,
    double? lng,
  }) async {
    return ApiResponse(
      isSuccess: true,
      statusCode: 200,
      data: [
        {
          'display_name': 'Chaturshi Chowk, Minapur, Muzaffarpur, Bihar 843129',
          'latitude': 26.32455,
          'longitude': 85.26390,
          'village': 'Chaturshi',
          'landmark': 'Middle School Chowk',
          'block': 'Minapur',
          'district': 'Muzaffarpur',
          'pin_code': '843129',
        },
      ],
    );
  }

  @override
  Future<ApiResponse<Map<String, dynamic>>> reverseGeocodeCoordinates(
    double lat,
    double lng,
  ) async {
    return ApiResponse(
      isSuccess: true,
      statusCode: 200,
      data: {
        'village': 'Chaturshi',
        'landmark': 'Middle School Chowk',
        'block': 'Minapur',
        'district': 'Muzaffarpur',
      },
    );
  }

  @override
  Future<ApiResponse<Map<String, dynamic>>> updateStoreLocation({
    required double latitude,
    required double longitude,
    required String village,
    String? panchayat,
    String? landmark,
    String? block,
    String? district,
    String? state,
    String? pinCode,
  }) async {
    final payload = <String, dynamic>{
      'latitude': latitude,
      'longitude': longitude,
      'village': village,
      if (panchayat != null && panchayat.isNotEmpty) 'panchayat': panchayat,
      if (landmark != null && landmark.isNotEmpty) 'landmark': landmark,
      if (block != null && block.isNotEmpty) 'block': block,
      if (district != null && district.isNotEmpty) 'district': district,
      if (state != null && state.isNotEmpty) 'state': state,
      if (pinCode != null && pinCode.isNotEmpty) 'pin_code': pinCode,
    };
    lastSavedStorePayload = Map<String, dynamic>.from(payload);
    return ApiResponse(
      isSuccess: true,
      statusCode: 200,
      data: {
        'id': 'str_1',
        'owner_id': 'u_v1',
        'shop_name': 'Raju Kirana',
        'owner_name': 'Raju',
        'category': 'Grocery',
        'latitude': latitude,
        'longitude': longitude,
        'village': village,
        'panchayat': panchayat,
        'landmark': landmark,
        'block': block ?? '',
        'district': district ?? '',
        'state': state ?? '',
        'pin_code': pinCode,
        'is_approved': true,
        'is_online': true,
      },
    );
  }

  @override
  Future<ApiResponse<GBStore>> onboardStore(Map<String, dynamic> storeData) async {
    lastSavedStorePayload = Map<String, dynamic>.from(storeData);
    return ApiResponse(
      isSuccess: true,
      statusCode: 200,
      data: GBStore(
        id: 'str_1',
        ownerId: 'u_v1',
        shopName: storeData['shop_name']?.toString() ?? 'Test Shop',
        ownerName: storeData['owner_name']?.toString() ?? 'Owner',
        category: storeData['category']?.toString() ?? 'Kirana',
        latitude: (storeData['latitude'] as num).toDouble(),
        longitude: (storeData['longitude'] as num).toDouble(),
        village: storeData['village']?.toString() ?? '',
        landmark: storeData['landmark']?.toString(),
        block: storeData['block']?.toString() ?? '',
        district: storeData['district']?.toString() ?? '',
        isApproved: true,
        isOnline: true,
      ),
    );
  }
}

void main() {
  testWidgets('VendorStoreLocationScreen searches place via backend, sets pin, and persists Chaturshi coords',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = _LocationTestVendorApiClient();
    final state = VendorAppState(apiClient: api, skipHostProbe: true);
    state.setLocale('en');
    state.authToken = 'tok_v';
    state.currentUser = GBUser(id: 'u_v1', phone: '9800000001', name: 'Raju', role: 'vendor');
    state.myStore = GBStore(
      id: 'str_1',
      ownerId: 'u_v1',
      shopName: 'Raju Kirana',
      ownerName: 'Raju',
      category: 'Kirana',
      latitude: 26.2153,
      longitude: 85.3456,
      village: 'Rampur',
      landmark: 'Old Market',
      block: 'Minapur',
      district: 'Muzaffarpur',
      isApproved: true,
      isOnline: true,
    );

    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(
        VendorStateProvider(
          notifier: state,
          child: MaterialApp(
            theme: GBTheme.lightTheme,
            locale: const Locale('en'),
            supportedLocales: const [Locale('en'), Locale('hi')],
            localizationsDelegates: const [
              GBLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: const VendorStoreLocationScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('btn_open_vendor_pin_picker')));
      await tester.pumpAndSettle();

      expect(find.byType(VendorStoreLocationPickerScreen), findsOneWidget);
      // Confirm Runner delivery tracking / route navigation is NOT in Vendor picker
      expect(find.textContaining('Navigate to'), findsNothing);

      await tester.enterText(find.byKey(const Key('vendor_location_search_field')), 'Chaturshi');
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();

      await tester.tap(
        find.descendant(
          of: find.byType(ListTile),
          matching: find.text('Chaturshi'),
        ).first,
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('btn_confirm_vendor_store_location')));
      await tester.pumpAndSettle();

      expect(find.textContaining('26.32455'), findsOneWidget);
      await tester.ensureVisible(find.text('Save Location'));
      await tester.tap(find.text('Save Location'));
      await tester.pumpAndSettle();

      expect(api.lastSavedStorePayload, isNotNull);
      expect(api.lastSavedStorePayload!['latitude'], closeTo(26.32455, 0.0001));
      expect(api.lastSavedStorePayload!['longitude'], closeTo(85.26390, 0.0001));
      expect(api.lastSavedStorePayload!['village'], 'Chaturshi');
      expect(api.lastSavedStorePayload!['block'], 'Minapur');
    }, createHttpClient: (_) => _SilentTileHttpClient());
  });
}
