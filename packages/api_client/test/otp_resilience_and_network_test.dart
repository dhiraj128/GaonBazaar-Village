import 'dart:async';
import 'dart:convert';
import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  group('GBApiClient weak-network & OTP resilience', () {
    test('concurrent sendOtp taps coalesce to single POST dispatch', () async {
      var postCount = 0;
      final mockHttp = MockClient((request) async {
        postCount++;
        await Future<void>.delayed(const Duration(milliseconds: 60));
        return http.Response(
          jsonEncode({
            'status': 'sent',
            'session_id': 'sess_shared_1',
            'expires_in': 300,
          }),
          200,
        );
      });

      final client = GBApiClient(
        customBaseUrl: 'https://gaonbazaar-village.onrender.com/api/v1',
        httpClient: mockHttp,
      );

      final results = await Future.wait([
        client.sendOtp(phone: '9876543210', role: 'vendor'),
        client.sendOtp(phone: '9876543210', role: 'vendor'),
        client.sendOtp(phone: '9876543210', role: 'vendor'),
      ]);

      expect(postCount, 1);
      for (final res in results) {
        expect(res.isSuccess, isTrue);
        expect(res.data?['session_id'], 'sess_shared_1');
      }
    });

    test('probeAndSelectHost on HTTPS never probes LAN candidates and caches warm check', () async {
      final hitHosts = <String>[];
      final mockHttp = MockClient((request) async {
        hitHosts.add(request.url.toString());
        return http.Response('{"status":"ok"}', 200);
      });

      final client = GBApiClient(
        customBaseUrl: 'https://gaonbazaar-village.onrender.com/api/v1',
        httpClient: mockHttp,
      );

      await client.probeAndSelectHost();
      await client.probeAndSelectHost();

      expect(hitHosts, ['https://gaonbazaar-village.onrender.com/health']);
      expect(client.baseUrl, 'https://gaonbazaar-village.onrender.com/api/v1');
    });

    test('idempotent GET retries once on transient timeout on weak 4G', () async {
      var attempts = 0;
      final mockHttp = MockClient((request) async {
        attempts++;
        if (attempts == 1) {
          throw TimeoutException('Simulated weak 4G timeout');
        }
        return http.Response('[]', 200);
      });

      final client = GBApiClient(
        customBaseUrl: 'https://gaonbazaar-village.onrender.com/api/v1',
        httpClient: mockHttp,
      );

      final res = await client.getCategories();
      expect(attempts, 2);
      expect(res.isSuccess, isTrue);
    });

    test('sendOtp forwards clientRequestId, parses 429 Retry-After, and formats timeout cleanly', () async {
      Map<String, dynamic>? capturedBody;
      var mode = 'ok';
      final mockHttp = MockClient((request) async {
        capturedBody = jsonDecode(request.body) as Map<String, dynamic>;
        if (mode == '429') {
          return http.Response(
            jsonEncode({'detail': 'Please wait 22 seconds before requesting another OTP'}),
            429,
            headers: {'retry-after': '22'},
          );
        }
        if (mode == 'timeout') {
          throw TimeoutException('Exceeded 40s');
        }
        return http.Response(jsonEncode({'status': 'sent', 'session_id': 'sess_1'}), 200);
      });

      final client = GBApiClient(
        customBaseUrl: 'https://gaonbazaar-village.onrender.com/api/v1',
        httpClient: mockHttp,
      );

      final okRes = await client.sendOtp(phone: '9876543210', role: 'customer', clientRequestId: 'req-retry-1');
      expect(okRes.isSuccess, isTrue);
      expect(capturedBody?['client_request_id'], 'req-retry-1');

      mode = '429';
      final coolRes = await client.sendOtp(phone: '9876543210', role: 'customer', clientRequestId: 'req-retry-2');
      expect(coolRes.isSuccess, isFalse);
      expect(coolRes.statusCode, 429);
      expect(coolRes.retryAfterSeconds, 22);

      mode = 'timeout';
      final timeoutRes = await client.sendOtp(phone: '9876543210', role: 'customer', clientRequestId: 'req-retry-3');
      expect(timeoutRes.isSuccess, isFalse);
      expect(timeoutRes.errorMessage, 'Server response timeout. Please try again.');
    });
  });
}
