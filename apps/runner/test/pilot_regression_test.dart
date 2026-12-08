import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:localization/localization.dart';
import 'package:runner/screens/runner_pending_approval_screen.dart';
import 'package:runner/state/runner_state.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _wrapRunner(RunnerAppState state, Widget child) {
  return RunnerStateProvider(
    notifier: state,
    child: MaterialApp(
      locale: const Locale('en'),
      supportedLocales: const [Locale('hi'), Locale('en')],
      localizationsDelegates: const [
        GBLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: GBTheme.lightTheme,
      home: child,
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({'gb_runner_locale': 'en'});
  });

  testWidgets('RunnerPendingApprovalScreen shows dynamic radius without logout buttons', (tester) async {
    final client = GBApiClient(
      customBaseUrl: 'https://gaonbazaar-village.onrender.com/api/v1',
      httpClient: MockClient((request) async => http.Response(jsonEncode({}), 200)),
    );

    final state = RunnerAppState(apiClient: client, skipHostProbe: true)
      ..currentLocale = 'en'
      ..authToken = 'tok_pending_r'
      ..currentUser = GBUser(
        id: 'u_pend_r',
        phone: '9876543299',
        name: 'Raju Rathore',
        role: 'runner',
        preferredLanguage: 'en',
        isActive: true,
        aadhaarVerified: true,
      )
      ..runnerProfile = {
        'id': 'rn_pend_1',
        'user_id': 'u_pend_r',
        'full_name': 'Raju Rathore',
        'vehicle_type': 'Motorcycle',
        'is_approved': false,
        'onboarding_submitted': true,
        'aadhaar_verified': true,
        'service_area_village': 'Malviya Nagar',
        'service_area_district': 'Jaipur',
        'service_radius_km': 12.0,
      };

    await tester.pumpWidget(_wrapRunner(state, const RunnerPendingApprovalScreen()));
    await tester.pump();

    expect(find.text('Malviya Nagar (12 km)'), findsOneWidget);
    expect(find.byIcon(Icons.logout_rounded), findsNothing);
    expect(find.byIcon(Icons.logout), findsNothing);
    expect(find.textContaining('Check Approval Status'), findsOneWidget);
  });

  test('RunnerAppState parses pan-India service area fields without Minapur fallback', () {
    final state = RunnerAppState(skipHostProbe: true)
      ..runnerProfile = {
        'service_area_latitude': 19.0760,
        'service_area_longitude': 72.8777,
        'service_area_village': 'Powai',
        'service_area_district': 'Mumbai Suburban',
        'service_radius_km': 9.5,
      };
    expect(state.serviceAreaVillage, 'Powai');
    expect(state.serviceAreaDistrict, 'Mumbai Suburban');
    expect(state.serviceAreaRadiusKm, 9.5);
  });
}
