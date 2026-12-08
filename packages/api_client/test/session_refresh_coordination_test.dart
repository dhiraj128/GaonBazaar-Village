import 'dart:async';
import 'dart:convert';
import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  group('GBApiClient single-flight 401 refresh & retry coordination', () {
    test('concurrent 401 responses trigger exactly ONE onUnauthorizedRefresh and retry each request once', () async {
      var refreshInvokeCount = 0;
      var ordersCalls = 0;
      var addressesCalls = 0;
      var notifsCalls = 0;
      var userCalls = 0;

      final seenAuthHeaders = <String>[];

      late GBApiClient client;
      final mockHttp = MockClient((request) async {
        final path = request.url.path;
        final auth = request.headers['Authorization'] ?? '';
        seenAuthHeaders.add('$path:$auth');

        if (auth == 'Bearer expired_access_token') {
          return http.Response(jsonEncode({'detail': 'Invalid or expired authentication token'}), 401);
        }

        if (path.endsWith('/auth/me')) {
          userCalls++;
          return http.Response(
            jsonEncode({
              'id': 'u_cust_1',
              'phone': '9876543210',
              'name': 'Ravi Kumar',
              'role': 'customer',
              'preferred_language': 'hi',
              'is_active': true,
            }),
            200,
          );
        }
        if (path.endsWith('/orders')) {
          ordersCalls++;
          return http.Response(jsonEncode([]), 200);
        }
        if (path.endsWith('/addresses')) {
          addressesCalls++;
          return http.Response(jsonEncode([]), 200);
        }
        if (path.endsWith('/notifications')) {
          notifsCalls++;
          return http.Response(jsonEncode([]), 200);
        }
        return http.Response('{}', 200);
      });

      client = GBApiClient(
        customBaseUrl: 'https://gaonbazaar-village.onrender.com/api/v1',
        httpClient: mockHttp,
        onUnauthorizedRefresh: () async {
          refreshInvokeCount++;
          await Future<void>.delayed(const Duration(milliseconds: 50));
          client.setAuthToken('fresh_rotated_access');
          return true;
        },
      )..setAuthToken('expired_access_token');

      final results = await Future.wait([
        client.getCurrentUser(),
        client.getCustomerOrders(),
        client.getSavedAddresses(),
        client.getNotifications(),
      ]);

      expect(refreshInvokeCount, equals(1));
      expect(userCalls, equals(1));
      expect(ordersCalls, equals(1));
      expect(addressesCalls, equals(1));
      expect(notifsCalls, equals(1));
      expect((results[0] as ApiResponse).isSuccess, isTrue);
      expect((results[1] as ApiResponse).isSuccess, isTrue);
      expect((results[2] as ApiResponse).isSuccess, isTrue);
      expect((results[3] as ApiResponse).isSuccess, isTrue);
      expect(
        seenAuthHeaders.where((e) => e.endsWith('Bearer fresh_rotated_access')).length,
        equals(4),
      );
    });

    test('POST mutation retries once after 401 refresh while preserving X-Idempotency-Key header', () async {
      var refreshCount = 0;
      final idempotencyHeadersSeen = <String?>[];
      final authHeadersSeen = <String?>[];

      late GBApiClient client;
      final mockHttp = MockClient((request) async {
        idempotencyHeadersSeen.add(request.headers['X-Idempotency-Key']);
        authHeadersSeen.add(request.headers['Authorization']);

        if (request.headers['Authorization'] == 'Bearer old_tok') {
          return http.Response(jsonEncode({'detail': 'Expired'}), 401);
        }
        return http.Response(
          jsonEncode({
            'id': 'ord_1',
            'customer_id': 'u_cust_1',
            'store_id': 'str_1',
            'store_name': 'Kisan Kirana',
            'delivery_address': 'Chaturshi',
            'status': 'PLACED',
            'subtotal': 100.0,
            'delivery_fee': 15.0,
            'platform_fee': 3.0,
            'total_amount': 128.0,
            'payment_method': 'COD',
            'payment_status': 'PENDING',
            'placed_at': '2026-12-06T10:00:00Z',
            'items': [],
          }),
          201,
        );
      });

      client = GBApiClient(
        customBaseUrl: 'https://gaonbazaar-village.onrender.com/api/v1',
        httpClient: mockHttp,
        onUnauthorizedRefresh: () async {
          refreshCount++;
          client.setAuthToken('rotated_tok_2');
          return true;
        },
      )..setAuthToken('old_tok');

      final res = await client.createOrder(
        storeId: 'str_1',
        deliveryAddressId: 'addr_1',
        paymentMethod: 'COD',
        items: [
          {'product_id': 'p1', 'quantity': 1},
        ],
        idempotencyKey: 'idem_key_xyz',
      );

      expect(res.isSuccess, isTrue);
      expect(refreshCount, equals(1));
      expect(authHeadersSeen, equals(['Bearer old_tok', 'Bearer rotated_tok_2']));
      expect(idempotencyHeadersSeen, equals(['idem_key_xyz', 'idem_key_xyz']));
    });

    test('refresh failure caused by timeout returns error without infinite retry loop', () async {
      var refreshCalls = 0;
      var meCalls = 0;
      final mockHttp = MockClient((request) async {
        meCalls++;
        return http.Response(jsonEncode({'detail': 'Expired'}), 401);
      });

      final client = GBApiClient(
        customBaseUrl: 'https://gaonbazaar-village.onrender.com/api/v1',
        httpClient: mockHttp,
        onUnauthorizedRefresh: () async {
          refreshCalls++;
          return false;
        },
      )..setAuthToken('old_tok');

      final res = await client.getCurrentUser();
      expect(res.statusCode, equals(401));
      expect(refreshCalls, equals(1));
      expect(meCalls, equals(1));
    });
  });
}
