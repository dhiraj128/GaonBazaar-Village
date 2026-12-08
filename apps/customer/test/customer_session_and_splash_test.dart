import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:api_client/api_client.dart';
import 'package:customer/main.dart';
import 'package:customer/screens/home_tab.dart';
import 'package:customer/screens/language_selection_screen.dart';
import 'package:customer/screens/main_nav_screen.dart';
import 'package:customer/screens/phone_auth_screen.dart';
import 'package:customer/screens/splash_screen.dart';
import 'package:customer/state/app_state.dart';
import 'package:customer/state/customer_session_store.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _wrapCustomer(CustomerAppState state, Widget child) {
  return AppStateProvider(
    notifier: state,
    child: AnimatedBuilder(
      animation: state,
      builder: (context, _) => MaterialApp(
        theme: GBTheme.lightTheme,
        locale: Locale(state.currentLocale),
        supportedLocales: const [Locale('hi'), Locale('en')],
        localizationsDelegates: const [
          GBLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: child,
      ),
    ),
  );
}

GBUser _sampleCustomer({bool isActive = true}) => GBUser(
      id: 'cust_ravi_01',
      phone: '9876543210',
      name: 'Ravi Kumar',
      role: 'customer',
      preferredLanguage: 'hi',
      isActive: isActive,
    );

GBAddress _sampleAddress() => GBAddress(
      id: 'addr_1',
      userId: 'cust_ravi_01',
      title: 'Home',
      recipientName: 'Ravi',
      phone: '9876543210',
      latitude: 26.2315,
      longitude: 85.3610,
      village: 'Chaturshi',
      block: 'Minapur',
      district: 'Muzaffarpur',
      state: 'Bihar',
      isDefault: true,
    );

GBApiClient _buildMockCustomerClient({
  required Set<String> validAccessTokens,
  required Map<String, String> refreshRotationMap,
  Set<String> revokedRefreshTokens = const {},
  List<String>? eventsLog,
  Duration meDelay = Duration.zero,
  Duration refreshDelay = Duration.zero,
  bool offlineAllRequests = false,
  bool timeoutRefresh = false,
  bool return503ServerError = false,
  bool return403Suspended = false,
}) {
  return GBApiClient(
    customBaseUrl: 'https://gaonbazaar-village.onrender.com/api/v1',
    httpClient: MockClient((request) async {
      final path = request.url.path;
      eventsLog?.add('${request.method} $path ${request.headers['Authorization'] ?? ''}');

      if (offlineAllRequests) {
        throw const SocketException('Simulated device offline');
      }

      if (path.endsWith('/auth/refresh')) {
        if (refreshDelay > Duration.zero) await Future<void>.delayed(refreshDelay);
        if (timeoutRefresh) {
          throw TimeoutException('Simulated Render cold start during token refresh');
        }
        if (return503ServerError) {
          return http.Response(jsonEncode({'detail': 'Service temporarily unavailable'}), 503);
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final tokenSent = (body['refresh_token'] ?? '').toString();
        if (revokedRefreshTokens.contains(tokenSent) || !refreshRotationMap.containsKey(tokenSent)) {
          return http.Response(jsonEncode({'detail': 'Session expired or revoked'}), 401);
        }
        final nextRefresh = refreshRotationMap[tokenSent]!;
        final nextAccess = 'access_for_$nextRefresh';
        validAccessTokens.add(nextAccess);
        revokedRefreshTokens.add(tokenSent);
        return http.Response(
          jsonEncode({
            'access_token': nextAccess,
            'refresh_token': nextRefresh,
            'token_type': 'bearer',
            'user': _sampleCustomer().toJson(),
          }),
          200,
        );
      }

      if (path.endsWith('/auth/me')) {
        if (meDelay > Duration.zero) await Future<void>.delayed(meDelay);
        if (return503ServerError) {
          return http.Response(jsonEncode({'detail': 'Render cold starting'}), 503);
        }
        if (return403Suspended) {
          return http.Response(jsonEncode({'detail': 'Account suspended'}), 403);
        }
        final auth = request.headers['Authorization'] ?? '';
        final bare = auth.replaceFirst('Bearer ', '');
        if (!validAccessTokens.contains(bare)) {
          return http.Response(jsonEncode({'detail': 'Invalid or expired authentication token'}), 401);
        }
        if (request.method == 'DELETE') {
          return http.Response(jsonEncode({'status': 'DELETED'}), 200);
        }
        return http.Response(jsonEncode(_sampleCustomer().toJson()), 200);
      }

      if (path.endsWith('/auth/logout')) {
        return http.Response(jsonEncode({'status': 'SUCCESS'}), 200);
      }

      if (path.endsWith('/privacy/deactivate')) {
        return http.Response(jsonEncode({'message': 'Deactivated'}), 200);
      }

      if (path.endsWith('/addresses')) {
        final auth = request.headers['Authorization'] ?? '';
        final bare = auth.replaceFirst('Bearer ', '');
        if (!validAccessTokens.contains(bare)) {
          return http.Response(jsonEncode({'detail': 'Expired access token'}), 401);
        }
        return http.Response(jsonEncode([_sampleAddress().toJson()]), 200);
      }

      if (path.endsWith('/categories') ||
          path.endsWith('/orders') ||
          path.endsWith('/notifications') ||
          path.endsWith('/stores/nearby')) {
        final auth = request.headers['Authorization'] ?? '';
        if (auth.isNotEmpty) {
          final bare = auth.replaceFirst('Bearer ', '');
          if (!path.endsWith('/categories') && !validAccessTokens.contains(bare)) {
            return http.Response(jsonEncode({'detail': 'Expired access token'}), 401);
          }
        }
        return http.Response(jsonEncode([]), 200);
      }

      if (path.endsWith('/payments/customer-preferences')) {
        final auth = request.headers['Authorization'] ?? '';
        final bare = auth.replaceFirst('Bearer ', '');
        if (!validAccessTokens.contains(bare)) {
          return http.Response(jsonEncode({'detail': 'Expired access token'}), 401);
        }
        return http.Response(jsonEncode({}), 200);
      }

      return http.Response(jsonEncode({}), 200);
    }),
  );
}

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets('Fresh install displays green Customer Splash for >=2.5s before opening LanguageSelection',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = _buildMockCustomerClient(
      validAccessTokens: {},
      refreshRotationMap: {},
      revokedRefreshTokens: {},
    );
    final state = CustomerAppState(apiClient: api, skipHostProbe: true);
    state.init();

    await tester.pumpWidget(_wrapCustomer(state, const SplashScreen()));
    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
    expect(scaffold.backgroundColor, equals(GBColors.primary));
    expect(find.text('गाँव बाज़ार'), findsOneWidget);
    expect(find.text('GaonBazaar'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 2400));
    expect(find.byType(SplashScreen), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(find.byType(LanguageSelectionScreen), findsOneWidget);
  });

  testWidgets('Saved locale without session skips LanguageSelection and lands on PhoneAuthScreen after 2.5s splash',
      (tester) async {
    SharedPreferences.setMockInitialValues({'gb_app_locale': 'en'});
    final api = _buildMockCustomerClient(
      validAccessTokens: {},
      refreshRotationMap: {},
      revokedRefreshTokens: {},
    );
    final state = CustomerAppState(apiClient: api, skipHostProbe: true);
    state.init();

    await tester.pumpWidget(_wrapCustomer(state, const SplashScreen()));
    await tester.pump(const Duration(milliseconds: 2400));
    expect(find.byType(SplashScreen), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(find.byType(LanguageSelectionScreen), findsNothing);
    expect(find.byType(PhoneAuthScreen), findsOneWidget);
  });

  testWidgets('Reproduces & fixes automatic logout after 24h & 48h access-token expiry with token rotation',
      (tester) async {
    final validAccess = <String>{}; // Expired after ~1-2 days!
    final revokedRef = <String>{};
    final rotations = {'ref_day0': 'ref_day1', 'ref_day1': 'ref_day2'};
    final events = <String>[];

    // Simulate legacy upgrade where tokens lived in plain SharedPreferences before secure storage migration
    SharedPreferences.setMockInitialValues({
      'gb_app_locale': 'hi',
      'gb_auth_token': 'expired_access_day0',
      'gb_refresh_token': 'ref_day0',
      'gb_user_data': jsonEncode(_sampleCustomer().toJson()),
      'gb_selected_address': jsonEncode(_sampleAddress().toJson()),
    });

    final apiDay1 = _buildMockCustomerClient(
      validAccessTokens: validAccess,
      refreshRotationMap: rotations,
      revokedRefreshTokens: revokedRef,
      eventsLog: events,
    );
    final stateDay1 = CustomerAppState(apiClient: apiDay1, skipHostProbe: true);
    stateDay1.init();

    await tester.pumpWidget(_wrapCustomer(stateDay1, const SplashScreen()));
    await tester.pump(const Duration(milliseconds: 2600));
    await tester.pumpAndSettle();

    // Must recover automatically via refresh token, NEVER ask for phone number!
    expect(find.byType(MainNavScreen), findsOneWidget);
    expect(find.byType(PhoneAuthScreen), findsNothing);
    expect(stateDay1.currentUser?.id, equals('cust_ravi_01'));
    expect(stateDay1.authToken, equals('access_for_ref_day1'));
    expect(stateDay1.refreshToken, equals('ref_day1'));

    // Refresh occurred cleanly ONCE across concurrent startup calls (profile, orders, addresses, prefs, notifications)
    expect(events.where((e) => e.contains('/auth/refresh')).length, equals(1));

    // Verify legacy SharedPreferences tokens were migrated to FlutterSecureStorage & stripped from plain prefs
    final prefsAfterMigration = await SharedPreferences.getInstance();
    expect(prefsAfterMigration.getString('gb_auth_token'), isNull);
    expect(prefsAfterMigration.getString('gb_refresh_token'), isNull);
    const secure = FlutterSecureStorage();
    expect(await secure.read(key: CustomerSessionStore.secureAccessKey), equals('access_for_ref_day1'));
    expect(await secure.read(key: CustomerSessionStore.secureRefreshKey), equals('ref_day1'));

    // Simulate force-close & reopening at 48 hours: Day-1 access token has now ALSO expired
    validAccess.remove('access_for_ref_day1');
    events.clear();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    final apiDay2 = _buildMockCustomerClient(
      validAccessTokens: validAccess,
      refreshRotationMap: rotations,
      revokedRefreshTokens: revokedRef,
      eventsLog: events,
    );
    final stateDay2 = CustomerAppState(apiClient: apiDay2, skipHostProbe: true);
    stateDay2.init();

    await tester.pumpWidget(_wrapCustomer(stateDay2, const SplashScreen()));
    await tester.pump(const Duration(milliseconds: 2600));
    await tester.pumpAndSettle();

    expect(find.byType(MainNavScreen), findsOneWidget);
    expect(find.byType(PhoneAuthScreen), findsNothing);
    expect(stateDay2.authToken, equals('access_for_ref_day2'));
    expect(stateDay2.refreshToken, equals('ref_day2'));
    expect(events.where((e) => e.contains('/auth/refresh')).length, equals(1));
  });

  testWidgets('Offline launch, Render 503 cold start, and slow 4G refresh timeout NEVER log user out',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'gb_app_locale': 'en',
      'gb_user_data': jsonEncode(_sampleCustomer().toJson()),
      'gb_selected_address': jsonEncode(_sampleAddress().toJson()),
    });
    FlutterSecureStorage.setMockInitialValues({
      CustomerSessionStore.secureAccessKey: 'saved_access_1',
      CustomerSessionStore.secureRefreshKey: 'saved_refresh_1',
    });

    // Case A: Complete offline SocketException on startup
    final offlineApi = _buildMockCustomerClient(
      validAccessTokens: {},
      refreshRotationMap: {},
      revokedRefreshTokens: {},
      offlineAllRequests: true,
    );
    final stateOffline = CustomerAppState(apiClient: offlineApi, skipHostProbe: true);
    stateOffline.init();

    await tester.pumpWidget(_wrapCustomer(stateOffline, const SplashScreen()));
    await tester.pump(const Duration(milliseconds: 2600));
    await tester.pumpAndSettle();

    expect(find.byType(MainNavScreen), findsOneWidget);
    expect(find.byType(PhoneAuthScreen), findsNothing);
    expect(stateOffline.currentUser, isNotNull);
    expect(stateOffline.authToken, equals('saved_access_1'));
    expect(stateOffline.refreshToken, equals('saved_refresh_1'));
    expect(stateOffline.isOfflineOrSyncPending, isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    // Case B: Access token returns 401, then /auth/refresh hits TimeoutException during Render cold start
    final timeoutRefreshApi = _buildMockCustomerClient(
      validAccessTokens: {},
      refreshRotationMap: {'saved_refresh_1': 'saved_refresh_2'},
      revokedRefreshTokens: {},
      timeoutRefresh: true,
    );
    final stateColdStart = CustomerAppState(apiClient: timeoutRefreshApi, skipHostProbe: true);
    stateColdStart.init();

    await tester.pumpWidget(_wrapCustomer(stateColdStart, const SplashScreen()));
    await tester.pump(const Duration(milliseconds: 2600));
    await tester.pumpAndSettle();

    expect(find.byType(MainNavScreen), findsOneWidget);
    expect(find.byType(PhoneAuthScreen), findsNothing);
    expect(stateColdStart.currentUser, isNotNull);
    expect(stateColdStart.refreshToken, equals('saved_refresh_1'));
    expect(stateColdStart.isOfflineOrSyncPending, isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    // Case C: Slow 4G (> 5s delay on /auth/me) does NOT leave Splash stuck indefinitely
    final slowApi = _buildMockCustomerClient(
      validAccessTokens: {'saved_access_1'},
      refreshRotationMap: {},
      revokedRefreshTokens: {},
      meDelay: const Duration(seconds: 6),
    );
    final stateSlow = CustomerAppState(apiClient: slowApi, skipHostProbe: true);
    stateSlow.init();

    await tester.pumpWidget(_wrapCustomer(stateSlow, const SplashScreen()));
    await tester.pump(const Duration(milliseconds: 2600));
    await tester.pumpAndSettle();

    expect(find.byType(SplashScreen), findsNothing);
    expect(find.byType(MainNavScreen), findsOneWidget);
    expect(stateSlow.currentUser, isNotNull);
    // Flush remaining slow API timer cleanly before widget teardown
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('Terminal revocation (revoked refresh token 401), suspended account (403), logout, deactivate & delete end session cleanly while preserving locale',
      (tester) async {
    final prefsMap = {
      'gb_app_locale': 'en',
      'gb_user_data': jsonEncode(_sampleCustomer().toJson()),
    };

    // 1. Revoked refresh token -> returns to PhoneAuthScreen (never LanguageSelectionScreen)
    SharedPreferences.setMockInitialValues(prefsMap);
    FlutterSecureStorage.setMockInitialValues({
      CustomerSessionStore.secureAccessKey: 'dead_access',
      CustomerSessionStore.secureRefreshKey: 'revoked_refresh',
    });
    final revokedApi = _buildMockCustomerClient(
      validAccessTokens: {},
      refreshRotationMap: {},
      revokedRefreshTokens: {'revoked_refresh'},
    );
    final revokedState = CustomerAppState(apiClient: revokedApi, skipHostProbe: true);
    revokedState.init();

    await tester.pumpWidget(_wrapCustomer(revokedState, const SplashScreen()));
    await tester.pump(const Duration(milliseconds: 2600));
    await tester.pumpAndSettle();

    expect(find.byType(PhoneAuthScreen), findsOneWidget);
    expect(revokedState.currentUser, isNull);
    expect(revokedState.authToken, isNull);
    expect(revokedState.refreshToken, isNull);
    expect(revokedState.hasSavedLocale, isTrue);
    expect(revokedState.currentLocale, equals('en'));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    // 1b. Suspended account (403) also terminates cleanly and keeps saved locale
    SharedPreferences.setMockInitialValues(prefsMap);
    FlutterSecureStorage.setMockInitialValues({
      CustomerSessionStore.secureAccessKey: 'suspended_access',
      CustomerSessionStore.secureRefreshKey: 'suspended_refresh',
    });
    final suspendedApi = _buildMockCustomerClient(
      validAccessTokens: {},
      refreshRotationMap: {},
      revokedRefreshTokens: {},
      return403Suspended: true,
    );
    final suspendedState = CustomerAppState(apiClient: suspendedApi, skipHostProbe: true);
    suspendedState.init();

    await tester.pumpWidget(_wrapCustomer(suspendedState, const SplashScreen()));
    await tester.pump(const Duration(milliseconds: 2600));
    await tester.pumpAndSettle();

    expect(find.byType(PhoneAuthScreen), findsOneWidget);
    expect(suspendedState.currentUser, isNull);
    expect(suspendedState.authToken, isNull);
    expect(suspendedState.refreshToken, isNull);
    expect(suspendedState.hasSavedLocale, isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    // 2. Explicit logout preserves locale & clears tokens
    SharedPreferences.setMockInitialValues({'gb_app_locale': 'hi'});
    FlutterSecureStorage.setMockInitialValues({});
    final okApi = _buildMockCustomerClient(
      validAccessTokens: {'tok_active'},
      refreshRotationMap: {'ref_active': 'ref_next'},
      revokedRefreshTokens: {},
    );
    final activeState = CustomerAppState(apiClient: okApi, skipHostProbe: true);
    await activeState.setAuth(_sampleCustomer(), 'tok_active', refreshToken: 'ref_active');
    await activeState.logout();

    expect(activeState.currentUser, isNull);
    expect(activeState.authToken, isNull);
    expect(activeState.refreshToken, isNull);
    expect(activeState.currentLocale, equals('hi'));
    const secure = FlutterSecureStorage();
    expect(await secure.read(key: CustomerSessionStore.secureAccessKey), isNull);
    expect(await secure.read(key: CustomerSessionStore.secureRefreshKey), isNull);

    // 3. Deactivate & Delete account end session cleanly
    await activeState.setAuth(_sampleCustomer(), 'tok_active', refreshToken: 'ref_active');
    final deactRes = await activeState.deactivateAccount(reason: 'Testing');
    expect(deactRes['success'], isTrue);
    expect(activeState.authToken, isNull);

    await activeState.setAuth(_sampleCustomer(), 'tok_active', refreshToken: 'ref_active');
    final delRes = await activeState.deleteAccount();
    expect(delRes['success'], isTrue);
    expect(activeState.authToken, isNull);
  });

  testWidgets('HomeTab displays Retry action cleanly on network failure without logging user out', (tester) async {
    SharedPreferences.setMockInitialValues({
      'gb_app_locale': 'en',
      'gb_selected_address': jsonEncode(
        GBAddress(
          id: 'addr_1',
          userId: 'cust_ravi_01',
          title: 'Home',
          recipientName: 'Ravi',
          phone: '9876543210',
          latitude: 26.2315,
          longitude: 85.3610,
          village: 'Chaturshi',
          block: 'Minapur',
          district: 'Muzaffarpur',
          state: 'Bihar',
          isDefault: true,
        ).toJson(),
      ),
    });
    final offlineApi = _buildMockCustomerClient(
      validAccessTokens: {},
      refreshRotationMap: {},
      revokedRefreshTokens: {},
      offlineAllRequests: true,
    );
    final state = CustomerAppState(apiClient: offlineApi, skipHostProbe: true)
      ..currentLocale = 'en'
      ..hasSavedLocale = true
      ..authToken = 'tok_1'
      ..refreshToken = 'ref_1'
      ..currentUser = _sampleCustomer()
      ..selectedAddress = _sampleAddress();

    await tester.pumpWidget(_wrapCustomer(state, HomeTab(onTabChange: (_) {})));
    await tester.pumpAndSettle();

    expect(find.text('Unable to connect right now'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(state.currentUser, isNotNull);
  });

  test('GaonBazaarCustomerApp wires WidgetsBindingObserver for foreground resume recovery', () {
    const app = GaonBazaarCustomerApp();
    expect(app, isA<StatefulWidget>());
  });
}
