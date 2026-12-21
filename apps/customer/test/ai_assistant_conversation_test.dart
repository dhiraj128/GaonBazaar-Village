import 'dart:async';
import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:customer/screens/ai_assistant_tab.dart';
import 'package:customer/services/assistant_search.dart';
import 'package:customer/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
      'Voice 6-turn shopping conversation: greeting -> 2kg rice -> under ₹100 -> add -> make it 1 pack -> remove -> verify persisted cart',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final requests = <Map<String, dynamic>>[];
    final syncCalls = <Map<String, dynamic>>[];

    final apiClient = GBApiClient(
      httpClient: MockClient((request) async {
        final payload = jsonDecode(request.body) as Map<String, dynamic>;
        if (request.url.path.endsWith('/cart/sync')) {
          syncCalls.add(payload);
          final items = (payload['items'] as List? ?? []);
          double subtotal = 0;
          for (final raw in items) {
            final map = raw as Map<String, dynamic>;
            final pid = map['product_id']?.toString();
            final qty = (map['quantity'] as num?)?.toInt() ?? 0;
            final unitPrice = pid == 'sonam-rice' ? 45.0 : 90.0;
            subtotal += unitPrice * qty;
          }
          final isEmpty = items.isEmpty;
          return http.Response(
            jsonEncode({
              'subtotal': subtotal,
              'delivery_fee': isEmpty ? 0.0 : 15.0,
              'platform_fee': isEmpty ? 0.0 : 3.0,
              'cod_fee': 0.0,
              'total_amount': isEmpty ? 0.0 : subtotal + 18.0,
              'is_serviceable': true,
              'distance_km': 0.5,
            }),
            200,
          );
        }

        expect(request.url.path, endsWith('/ai/conversation'));
        requests.add(payload);
        final query = payload['query']?.toString() ?? '';
        final turnType = payload['turn_type']?.toString();
        final response = turnType == 'greeting'
            ? {
                'action': 'conversation',
                'reply':
                    'Hello! I am your Apna GaonBazaar assistant. How can I help today?',
                'catalog_query': '',
              }
            : switch (query) {
                'Hello' => {
                    'action': 'conversation',
                    'reply': 'Hi there! Tell me what groceries you need.',
                    'catalog_query': '',
                  },
                'Show 2 kg of rice' => {
                    'action': 'catalog_search',
                    'reply': '',
                    'catalog_query': '2 kg rice',
                    'pack_size': '2 kg',
                  },
                'Under ₹100' => {
                    'action': 'catalog_search',
                    'reply': '',
                    'catalog_query': 'rice under ₹100',
                  },
                'Add that' => {
                    'action': 'cart_add',
                    'reply': '',
                    'catalog_query': '',
                    'target_query': 'that',
                    'pack_size': '2 kg',
                  },
                'Make it one pack' => {
                    'action': 'cart_update',
                    'reply': '',
                    'catalog_query': '',
                    'target_query': 'it',
                    'quantity': 1,
                  },
                'Remove it.' => {
                    'action': 'cart_remove',
                    'reply': '',
                    'catalog_query': '',
                    'target_query': 'it',
                  },
                'Place my order now' => {
                    'action': 'conversation',
                    'reply':
                        'I cannot place an order or start a payment from a voice command. Please complete checkout in the Cart tab.',
                    'catalog_query': '',
                  },
                _ => throw StateError('Unexpected turn: $query'),
              };
        return http.Response.bytes(
          utf8.encode(jsonEncode(response)),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );

    final state = CustomerAppState(apiClient: apiClient)
      ..currentLocale = 'en'
      ..authToken = 'test-cust-jwt'
      ..currentUser = GBUser(
        id: 'cust-1',
        phone: '9912345678',
        name: 'Test Customer',
        role: 'customer',
      )
      ..selectedAddress = GBAddress.fromJson({
        'id': 'addr-1',
        'latitude': 26.2230,
        'longitude': 85.3520,
        'village': 'Minapur',
      });
    final store = GBStore.fromJson({
      'id': 'store-1',
      'shop_name': 'Kisan Kirana',
      'latitude': 26.2230,
      'longitude': 85.3520,
      'village': 'Minapur',
      'category': 'Grocery',
    });
    state.cacheBrowseCatalog([
      store
    ], {
      'store-1': [
        GBProduct(
          id: 'sonam-rice',
          storeId: 'store-1',
          nameEn: 'Sonam Rice',
          nameHi: 'सोनम चावल',
          unit: '1 kg',
          category: 'Grocery',
          price: 45,
          imageUrl: '',
          stockQuantity: 6,
        ),
        GBProduct(
          id: 'basmati-rice',
          storeId: 'store-1',
          nameEn: 'Basmati Rice',
          nameHi: 'बासमती चावल',
          unit: '1 kg',
          category: 'Grocery',
          price: 90,
          imageUrl: '',
          stockQuantity: 5,
        ),
      ],
    });

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
        const MethodChannel('plugin.csdcorp.com/speech_to_text'),
        (call) async => true);

    Completer<Map<String, dynamic>?>? activeListen;
    final listens = <Completer<Map<String, dynamic>?>>[];
    final speeches = <Completer<bool?>>[];
    final spoken = <Map>[];
    messenger.setMockMethodCallHandler(
        const MethodChannel('com.gaonbazaar.customer/tts'), (call) async {
      switch (call.method) {
        case 'assistantListen':
          final c = Completer<Map<String, dynamic>?>();
          activeListen = c;
          listens.add(c);
          return c.future;
        case 'assistantCancel':
          if (activeListen != null && !activeListen!.isCompleted) {
            activeListen!.complete(null);
          }
          return null;
        case 'speak':
          spoken.add(call.arguments as Map);
          final c = Completer<bool?>();
          speeches.add(c);
          return c.future;
        case 'stop':
          if (speeches.isNotEmpty && !speeches.last.isCompleted) {
            speeches.last.complete(false);
          }
          return true;
      }
      return null;
    });

    await tester.pumpWidget(
      AppStateProvider(
        notifier: state,
        child: MaterialApp(
          localizationsDelegates: const [GBLocalizations.delegate],
          home: AiAssistantTab(onTabChange: (_) {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> waitFor(bool Function() cond) async {
      for (var i = 0; i < 100; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        if (cond()) return;
      }
      fail('Timed out waiting for voice state. spoken=${spoken.length}');
    }

    Future<void> finishSpeechAndAwaitNextListen(int idx) async {
      final prev = activeListen;
      speeches[idx].complete(true);
      await waitFor(() => activeListen != null && activeListen != prev);
    }

    Future<void> sendVoice(String transcript, int expectedSpokenCount) async {
      final c = activeListen!;
      c.complete({'text': transcript});
      await waitFor(() => spoken.length >= expectedSpokenCount);
    }

    // Start conversation session with single mic tap
    await tester.tap(find.byKey(const Key('btn_assistant_mic')));
    await waitFor(() => spoken.length == 1);
    await finishSpeechAndAwaitNextListen(0);

    // 1. "Hello" -> normal spoken reply, NO search, NO cart mutation
    await sendVoice('Hello', 2);
    expect(spoken[1]['text'], contains('groceries'));
    expect(state.cartItems, isEmpty);
    await finishSpeechAndAwaitNextListen(1);

    // 2. "Show 2 kg of rice" -> real catalog match, pack & stock spoken, NO cart mutation
    await sendVoice('Show 2 kg of rice', 3);
    expect(spoken[2]['text'], contains('Sonam Rice'));
    expect(spoken[2]['text'], contains('2 × 1 kg'));
    expect(spoken[2]['text'], contains('6 in stock'));
    expect(spoken[2]['text'], contains('₹90.00'));
    expect(state.cartItems, isEmpty);
    await finishSpeechAndAwaitNextListen(2);

    // 3. "Under ₹100" -> keeps 2 kg constraint, excludes Basmati (₹180), keeps Sonam (₹90)
    await sendVoice('Under ₹100', 4);
    expect(spoken[3]['text'], contains('Sonam Rice'));
    expect(spoken[3]['text'], contains('₹90.00'));
    expect(spoken[3]['text'], isNot(contains('Basmati Rice')));
    expect(state.cartItems, isEmpty);
    await finishSpeechAndAwaitNextListen(3);

    // 4. "Add that" -> adds 2 packs of 1 kg Sonam Rice via CustomerAppState + syncCart + SharedPreferences
    await sendVoice('Add that', 5);
    expect(state.cartCount, 2);
    expect(state.cartSubtotal, 90.0);
    expect(state.cartTotal, 108.0); // 90 + 15 delivery + 3 platform
    expect(spoken[4]['text'], contains('Added 2 × Sonam Rice'));
    expect(spoken[4]['text'], contains('₹108.00'));
    final prefsAfterAdd = await SharedPreferences.getInstance();
    final persistedAfterAdd =
        jsonDecode(prefsAfterAdd.getString('gb_cart_v1')!) as Map<String, dynamic>;
    expect((persistedAfterAdd['items'] as List).first['quantity'], 2);
    expect(syncCalls.last['items'], hasLength(1));
    await finishSpeechAndAwaitNextListen(4);

    // 5. "Make it one pack" -> decrements cart to 1 pack, persists, syncs, speaks revised total
    await sendVoice('Make it one pack', 6);
    expect(state.cartCount, 1);
    expect(state.cartSubtotal, 45.0);
    expect(state.cartTotal, 63.0); // 45 + 15 delivery + 3 platform
    expect(spoken[5]['text'], contains('Updated Sonam Rice'));
    expect(spoken[5]['text'], contains('from 2 to 1'));
    expect(spoken[5]['text'], contains('₹63.00'));
    final persistedAfterUpdate =
        jsonDecode(prefsAfterAdd.getString('gb_cart_v1')!) as Map<String, dynamic>;
    expect((persistedAfterUpdate['items'] as List).first['quantity'], 1);
    await finishSpeechAndAwaitNextListen(5);

    // 6. "Remove it." -> clears item via CustomerAppState, removes persisted cart, syncs empty items
    await sendVoice('Remove it.', 7);
    expect(state.cartItems, isEmpty);
    expect(state.cartTotal, 0.0);
    expect(spoken[6]['text'], contains('Removed 1 × Sonam Rice'));
    expect(spoken[6]['text'], contains('₹0.00'));
    expect(prefsAfterAdd.getString('gb_cart_v1'), isNull);
    expect(syncCalls.last['items'], isEmpty);
    await finishSpeechAndAwaitNextListen(6);

    // 7. Direct voice payment must never happen, and must offer warm cart-only refusal with Open Cart chip
    await sendVoice('Pay via UPI', 8);
    expect(
      spoken[7]['text'],
      "I can add everything to your cart, but I can't confirm final orders or payments. Please tap Open Cart below to review and place your order.",
    );
    expect(find.text('Open Support Chat'), findsNothing);
    expect(find.byKey(const Key('bolo_open_cart_chip')), findsOneWidget);
    expect(state.cartItems, isEmpty);

    await tester.tap(find.byKey(const Key('assistant_end')));
    await tester.pumpAndSettle();
  });

  testWidgets(
      'Voice ambiguity check asks before mutating cart when multiple products match',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final apiClient = GBApiClient(
      httpClient: MockClient((request) async {
        final payload = jsonDecode(request.body) as Map<String, dynamic>;
        final turnType = payload['turn_type']?.toString();
        final query = payload['query']?.toString() ?? '';
        final resp = turnType == 'greeting'
            ? {'action': 'conversation', 'reply': 'Hi!', 'catalog_query': ''}
            : switch (query) {
                'Show rice' => {
                    'action': 'catalog_search',
                    'reply': '',
                    'catalog_query': 'rice',
                  },
                'Add that' => {
                    'action': 'cart_add',
                    'reply': '',
                    'catalog_query': '',
                    'target_query': 'that',
                  },
                _ => {'action': 'conversation', 'reply': 'Okay', 'catalog_query': ''},
              };
        return http.Response(jsonEncode(resp), 200);
      }),
    );

    final state = CustomerAppState(apiClient: apiClient)
      ..currentLocale = 'en'
      ..authToken = 'test-cust-jwt'
      ..currentUser =
          GBUser(id: 'cust-1', phone: '9912345678', role: 'customer')
      ..selectedAddress = GBAddress.fromJson({
        'id': 'addr-1',
        'latitude': 26.2230,
        'longitude': 85.3520,
        'village': 'Minapur',
      });
    state.cacheBrowseCatalog([
      GBStore.fromJson({
        'id': 'store-1',
        'shop_name': 'Kisan Kirana',
        'latitude': 26.2230,
        'longitude': 85.3520,
        'village': 'Minapur',
        'category': 'Grocery',
      })
    ], {
      'store-1': [
        GBProduct(
            id: 'r1',
            storeId: 'store-1',
            nameEn: 'Sonam Rice',
            nameHi: 'सोनम चावल',
            unit: '1 kg',
            category: 'Grocery',
            price: 45,
            imageUrl: '',
            stockQuantity: 6),
        GBProduct(
            id: 'r2',
            storeId: 'store-1',
            nameEn: 'Basmati Rice',
            nameHi: 'बासमती चावल',
            unit: '1 kg',
            category: 'Grocery',
            price: 90,
            imageUrl: '',
            stockQuantity: 6),
      ]
    });

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
        const MethodChannel('plugin.csdcorp.com/speech_to_text'),
        (call) async => true);
    Completer<Map<String, dynamic>?>? activeListen;
    final speeches = <Completer<bool?>>[];
    final spoken = <Map>[];
    messenger.setMockMethodCallHandler(
        const MethodChannel('com.gaonbazaar.customer/tts'), (call) async {
      if (call.method == 'assistantListen') {
        final c = Completer<Map<String, dynamic>?>();
        activeListen = c;
        return c.future;
      }
      if (call.method == 'assistantCancel') {
        if (activeListen != null && !activeListen!.isCompleted) {
          activeListen!.complete(null);
        }
        return null;
      }
      if (call.method == 'speak') {
        spoken.add(call.arguments as Map);
        final c = Completer<bool?>();
        speeches.add(c);
        return c.future;
      }
      if (call.method == 'stop') {
        if (speeches.isNotEmpty && !speeches.last.isCompleted) {
          speeches.last.complete(false);
        }
        return true;
      }
      return null;
    });

    await tester.pumpWidget(
      AppStateProvider(
        notifier: state,
        child: MaterialApp(
          localizationsDelegates: const [GBLocalizations.delegate],
          home: AiAssistantTab(onTabChange: (_) {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> waitFor(bool Function() cond) async {
      for (var i = 0; i < 100; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        if (cond()) return;
      }
      fail('Timed out waiting for voice ambiguity flow.');
    }

    await tester.tap(find.byKey(const Key('btn_assistant_mic')));
    await waitFor(() => spoken.length == 1);
    var prev = activeListen;
    speeches[0].complete(true);
    await waitFor(() => activeListen != null && activeListen != prev);

    activeListen!.complete({'text': 'Show rice'});
    await waitFor(() => spoken.length == 2);
    prev = activeListen;
    speeches[1].complete(true);
    await waitFor(() => activeListen != null && activeListen != prev);

    activeListen!.complete({'text': 'Add that'});
    await waitFor(() => spoken.length == 3);
    expect(spoken[2]['text'], contains('Which one should I add'));
    expect(state.cartItems, isEmpty);

    await tester.tap(find.byKey(const Key('assistant_end')));
    await tester.pumpAndSettle();
  });

  testWidgets(
      'Text fallback 6-turn flow supports greeting, search, under ₹100, add, make it 1 pack, remove, and persisted cart',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final apiClient = GBApiClient(
      httpClient: MockClient((request) async {
        final payload = jsonDecode(request.body) as Map<String, dynamic>;
        if (request.url.path.endsWith('/cart/sync')) {
          final items = (payload['items'] as List? ?? []);
          double subtotal = 0;
          for (final raw in items) {
            final map = raw as Map<String, dynamic>;
            subtotal += 45.0 * ((map['quantity'] as num?)?.toInt() ?? 0);
          }
          return http.Response(
            jsonEncode({
              'subtotal': subtotal,
              'delivery_fee': items.isEmpty ? 0.0 : 15.0,
              'platform_fee': items.isEmpty ? 0.0 : 3.0,
              'cod_fee': 0.0,
              'total_amount': items.isEmpty ? 0.0 : subtotal + 18.0,
              'is_serviceable': true,
              'distance_km': 0.5,
            }),
            200,
          );
        }
        expect(request.url.path, endsWith('/ai/query'));
        final query = payload['query']?.toString() ?? '';
        final sonamProd = {
          'id': 'sonam-rice',
          'store_id': 'store-1',
          'store_name': 'Kisan Kirana',
          'store_latitude': 26.2230,
          'store_longitude': 85.3520,
          'name_en': 'Sonam Rice',
          'name_hi': 'सोनम चावल',
          'unit': '1 kg',
          'price': 45.0,
          'mrp': 50.0,
          'in_stock': true,
          'stock_quantity': 6,
        };
        final resp = switch (query) {
          'Hello' => {
              'intent': 'GENERAL_HELP',
              'query': query,
              'quantity': 0,
              'reply_en': 'Hello! How can I help you shop today?',
              'reply_hi': 'नमस्ते!',
              'confidence': 0.98,
            },
          'Show 2 kg of rice' => {
              'intent': 'SEARCH',
              'query': query,
              'quantity': 2,
              'matched_product': sonamProd,
              'candidate_products': [sonamProd],
              'reply_en': 'Found Sonam Rice (1 kg, ₹45.00, 6 in stock).',
              'reply_hi': 'सोनम चावल मिला।',
              'confidence': 0.95,
            },
          'Under ₹100' => {
              'intent': 'SEARCH',
              'query': query,
              'quantity': 2,
              'matched_product': sonamProd,
              'candidate_products': [sonamProd],
              'reply_en': 'Found Sonam Rice (2 packs = ₹90.00 under ₹100).',
              'reply_hi': 'सोनम चावल ₹90 में मिला।',
              'confidence': 0.95,
            },
          'Add that' => {
              'intent': 'ADD_TO_CART',
              'query': query,
              'quantity': 2,
              'matched_product': sonamProd,
              'items': [
                {'product': sonamProd, 'quantity': 2}
              ],
              'reply_en': 'Added 2 × Sonam Rice to your cart.',
              'reply_hi': 'सोनम चावल जोड़ा गया।',
              'confidence': 0.95,
            },
          'Make it one pack' => {
              'intent': 'UPDATE_QUANTITY',
              'query': query,
              'quantity': 1,
              'matched_product': sonamProd,
              'items': [
                {'product': sonamProd, 'quantity': 1}
              ],
              'reply_en': 'Updated Sonam Rice quantity to 1.',
              'reply_hi': 'सोनम चावल 1 पैक कर दिया गया।',
              'confidence': 0.95,
            },
          'Remove it.' => {
              'intent': 'REMOVE_FROM_CART',
              'query': query,
              'quantity': 1,
              'matched_product': sonamProd,
              'items': [
                {'product': sonamProd, 'quantity': 1}
              ],
              'reply_en': 'Removed Sonam Rice from your cart.',
              'reply_hi': 'सोनम चावल हटाया गया।',
              'confidence': 0.95,
            },
          _ => throw StateError('Unexpected query: $query'),
        };
        return http.Response.bytes(
          utf8.encode(jsonEncode(resp)),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );

    final state = CustomerAppState(apiClient: apiClient)
      ..currentLocale = 'en'
      ..authToken = 'test-cust-jwt'
      ..currentUser =
          GBUser(id: 'cust-1', phone: '9912345678', role: 'customer')
      ..selectedAddress = GBAddress.fromJson({
        'id': 'addr-1',
        'latitude': 26.2230,
        'longitude': 85.3520,
        'village': 'Minapur',
      });

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
        const MethodChannel('com.gaonbazaar.customer/tts'),
        (call) async => true);

    await tester.pumpWidget(
      AppStateProvider(
        notifier: state,
        child: MaterialApp(
          localizationsDelegates: const [GBLocalizations.delegate],
          home: AiAssistantTab(onTabChange: (_) {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> submitText(String msg) async {
      if (find.byKey(const Key('assistant_text_input')).evaluate().isEmpty) {
        await tester.tap(find.byKey(const Key('bolo_btn_type')));
        await tester.pumpAndSettle();
      }
      await tester.enterText(find.byKey(const Key('assistant_text_input')), msg);
      await tester.tap(find.byKey(const Key('assistant_send_btn')));
      await tester.pumpAndSettle();
    }

    await submitText('Hello');
    expect(find.textContaining('How can I help you shop today'), findsOneWidget);
    expect(state.cartItems, isEmpty);

    await submitText('Show 2 kg of rice');
    expect(state.cartItems, isEmpty);

    await submitText('Under ₹100');
    expect(state.cartItems, isEmpty);

    await submitText('Add that');
    expect(state.cartCount, 2);
    expect(state.cartTotal, 108.0);
    expect(find.textContaining('₹108.00'), findsWidgets);

    await submitText('Make it one pack');
    expect(state.cartCount, 1);
    expect(state.cartTotal, 63.0);
    expect(find.textContaining('Updated Sonam Rice from 2 to 1'), findsOneWidget);

    await submitText('Remove it.');
    expect(state.cartItems, isEmpty);
    expect(state.cartTotal, 0.0);
    expect(find.textContaining('Removed Sonam Rice from your cart'), findsOneWidget);

    await submitText('Pay via UPI');
    expect(
      find.text(
        "I can add everything to your cart, but I can't confirm final orders or payments. Please tap Open Cart below to review and place your order.",
      ),
      findsOneWidget,
    );
    expect(find.text('Open Support Chat'), findsNothing);
    expect(find.byKey(const Key('bolo_open_cart_chip')), findsOneWidget);

    await submitText('Place my order');
    expect(find.text('Place my order'), findsOneWidget);
    expect(
      find.text(
        "I can add everything to your cart, but I can't confirm final orders or payments. Please tap Open Cart below to review and place your order.",
      ),
      findsWidgets,
    );
    expect(find.byKey(const Key('bolo_open_cart_chip')), findsWidgets);
  });

  test('AssistantSearch ordinal helper and local catalog alias matching', () {
    expect(AssistantSearch.resolveOrdinalIndex('Add the first one'), 0);
    expect(AssistantSearch.resolveOrdinalIndex('Second option please'), 1);
    expect(AssistantSearch.resolveOrdinalIndex('Pehla wala add karo'), 0);

    final search = AssistantSearch();
    final aloo = GBProduct(
      id: 'prd_aloo',
      storeId: 'str_1',
      nameEn: 'Aloo',
      nameHi: 'आलू',
      category: 'Vegetables',
      unit: '1 kg',
      price: 30.0,
      mrp: 35.0,
      imageUrl: '',
      inStock: true,
      stockQuantity: 10,
    );
    final dhaniya = GBProduct(
      id: 'prd_dhaniya',
      storeId: 'str_1',
      nameEn: 'Hara Dhaniya',
      nameHi: 'हरा धनिया',
      category: 'Vegetables',
      unit: '100 g',
      price: 15.0,
      mrp: 20.0,
      imageUrl: '',
      inStock: true,
      stockQuantity: 10,
    );
    expect(search.findMatches('potato', [aloo, dhaniya])?.first.product.id, 'prd_aloo');
    expect(search.findMatches('coriander', [aloo, dhaniya])?.first.product.id, 'prd_dhaniya');
  });

  test('GBApiClient preserves custom localhost test URL on transient failure', () async {
    final client = GBApiClient(
      customBaseUrl: 'http://127.0.0.1:8765/api/v1',
      httpClient: MockClient((_) async => throw Exception('Connection refused')),
    );
    await client.probeAndSelectHost();
    expect(client.baseUrl, 'http://127.0.0.1:8765/api/v1');
  });

  testWidgets(
      'Bolo clean green mic UI, waveform, End Call only red, SSE streaming, self-echo filter, and interruption',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final requests = <Map<String, dynamic>>[];

    final apiClient = GBApiClient(
      httpClient: MockClient.streaming((request, bodyStream) async {
        final bodyBytes = await bodyStream.toBytes();
        final payload = jsonDecode(utf8.decode(bodyBytes)) as Map<String, dynamic>;
        requests.add(payload);
        final query = payload['query']?.toString() ?? '';
        final turnType = payload['turn_type']?.toString();
        final sse = StringBuffer();
        if (turnType == 'greeting') {
          sse.writeln('data: ${jsonEncode({'type': 'delta', 'delta': 'Hello! How are you today?'})}');
          sse.writeln('data: ${jsonEncode({'type': 'final', 'action': 'conversation', 'reply': 'Hello! How are you today?', 'detected_language': 'en'})}');
        } else if (query == "I'm good.") {
          sse.writeln('data: ${jsonEncode({'type': 'delta', 'delta': "That's great! "})}');
          sse.writeln('data: ${jsonEncode({'type': 'delta', 'delta': 'How can I help you?'})}');
          sse.writeln('data: ${jsonEncode({'type': 'final', 'action': 'conversation', 'reply': "That's great! How can I help you?", 'detected_language': 'en'})}');
        } else {
          sse.writeln('data: ${jsonEncode({'type': 'final', 'action': 'conversation', 'reply': 'Okay!', 'detected_language': 'en'})}');
        }
        return http.StreamedResponse(
          Stream.fromIterable([utf8.encode(sse.toString())]),
          200,
          headers: {'content-type': 'text/event-stream; charset=utf-8'},
        );
      }),
    );

    final state = CustomerAppState(apiClient: apiClient)
      ..currentLocale = 'en'
      ..authToken = 'test-cust-jwt'
      ..currentUser = GBUser(id: 'cust-1', phone: '9912345678', role: 'customer');

    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
        const MethodChannel('plugin.csdcorp.com/speech_to_text'),
        (call) async => true);

    Completer<Map<String, dynamic>?>? activeListen;
    final speeches = <Completer<bool?>>[];
    final spoken = <Map>[];
    messenger.setMockMethodCallHandler(
        const MethodChannel('com.gaonbazaar.customer/tts'), (call) async {
      switch (call.method) {
        case 'assistantListen':
          final c = Completer<Map<String, dynamic>?>();
          activeListen = c;
          return c.future;
        case 'assistantCancel':
          if (activeListen != null && !activeListen!.isCompleted) {
            activeListen!.complete(null);
          }
          return null;
        case 'speak':
          spoken.add(call.arguments as Map);
          final c = Completer<bool?>();
          speeches.add(c);
          return c.future;
        case 'stop':
          if (speeches.isNotEmpty && !speeches.last.isCompleted) {
            speeches.last.complete(false);
          }
          return true;
      }
      return null;
    });

    await tester.pumpWidget(
      AppStateProvider(
        notifier: state,
        child: MaterialApp(
          localizationsDelegates: const [GBLocalizations.delegate],
          home: AiAssistantTab(onTabChange: (_) {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Speak to find products'), findsNothing);
    expect(find.textContaining('Tap mic to interrupt'), findsNothing);
    expect(find.textContaining('Tap to Interrupt'), findsNothing);
    expect(find.byKey(const Key('bolo_green_waveform')), findsOneWidget);

    Future<void> waitFor(bool Function() cond) async {
      for (var i = 0; i < 100; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        if (cond()) return;
      }
      fail('Timed out waiting for voice state: spoken=${spoken.length} reqs=${requests.length} endBtn=${find.byKey(const Key('assistant_end')).evaluate().length} err=${find.textContaining('Could not').evaluate().length}');
    }

    // Start conversation -> speaks greeting -> resumes listening with green mic (never red stop icon)
    await tester.tap(find.byKey(const Key('btn_assistant_mic')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await waitFor(() => spoken.length == 1);
    expect(find.byIcon(Icons.stop_rounded), findsNothing);
    expect(find.byKey(const Key('assistant_end')), findsOneWidget);

    // Tap mic while Speaking -> interrupts TTS and resumes listening without ending call
    await tester.tap(find.byKey(const Key('btn_assistant_mic')));
    await waitFor(() => activeListen != null);
    expect(find.byKey(const Key('assistant_end')), findsOneWidget);

    // Self-echo equal to Bolo's last spoken greeting must be ignored without hitting backend
    final reqsBeforeEcho = requests.length;
    final prevListen = activeListen;
    activeListen!.complete({'text': 'Hello How are you today'});
    await waitFor(() => activeListen != null && activeListen != prevListen);
    expect(requests.length, reqsBeforeEcho);

    // Real customer follow-up "I'm good." streams multi-sentence reply -> speaks sentence 1 progressively!
    activeListen!.complete({'text': "I'm good."});
    await waitFor(() => spoken.length >= 2);
    expect(spoken[1]['text'], contains("That's great!"));

    await tester.tap(find.byKey(const Key('assistant_end')));
    await tester.pumpAndSettle();
  });

  testWidgets('Bolo Female/Male voice selector persists preference, previews voice & renders detailed cart card',
      (tester) async {
    SharedPreferences.setMockInitialValues({'gb_preferred_voice': 'female'});
    final voicePrefCalls = <Map<String, dynamic>>[];
    final ttsSpeeches = <Map>[];

    final apiClient = GBApiClient(
      httpClient: MockClient((request) async {
        if (request.url.path.endsWith('/ai/usage')) {
          return http.Response(
            jsonEncode({
              'preferred_voice': 'female',
              'usage': {
                'usage_date_ist': '2026-12-14',
                'daily_limit_seconds': 1800,
                'used_seconds': 120,
                'remaining_seconds': 1680,
                'warning_5min': false,
                'limit_reached': false,
              },
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/ai/voice-preference')) {
          voicePrefCalls.add(jsonDecode(request.body) as Map<String, dynamic>);
          return http.Response(jsonEncode({'preferred_voice': 'male'}), 200);
        }
        if (request.url.path.endsWith('/ai/voice-preview')) {
          return http.Response(
            jsonEncode({'available': false, 'engine': 'device_tts', 'voice': 'male'}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path.endsWith('/ai/query')) {
          return http.Response.bytes(
            utf8.encode(jsonEncode({
              'intent': 'SHOW_CART',
              'query': 'show cart',
              'quantity': 1,
              'reply_en': 'Here is your shopping cart.',
              'reply_hi': 'यह आपका कार्ट है।',
              'confidence': 0.99,
            })),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('{}', 200);
      }),
    );

    final state = CustomerAppState(apiClient: apiClient, skipHostProbe: true)
      ..currentLocale = 'en'
      ..authToken = 'test-cust-jwt'
      ..currentUser = GBUser(id: 'cust-1', phone: '9912345678', role: 'customer')
      ..selectedAddress = GBAddress.fromJson({
        'id': 'addr-1',
        'latitude': 26.2230,
        'longitude': 85.3520,
        'village': 'Minapur',
      });
    state.addToCart(
      GBProduct(
        id: 'kurta-1',
        storeId: 'store-1',
        nameEn: 'Cotton Kurta',
        nameHi: 'कॉटन कुर्ता',
        category: 'Fashion',
        unit: '1 pc',
        price: 1200,
        imageUrl: '',
        inStock: true,
        stockQuantity: 10,
      ),
      'Village Textile',
      storeLatitude: 26.2230,
      storeLongitude: 85.3520,
      variant: const GBProductVariant(
        id: 'v-l',
        label: 'L • Cream',
        size: 'L',
        colour: 'Cream',
        vendorPrice: 1150,
        customerPrice: 1200,
        stockQuantity: 10,
        inStock: true,
      ),
    );

    await tester.binding.setSurfaceSize(const Size(412, 915));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('com.gaonbazaar.customer/tts'), (call) async {
      if (call.method == 'speak') {
        ttsSpeeches.add(call.arguments as Map);
      }
      return true;
    });

    await tester.pumpWidget(
      AppStateProvider(
        notifier: state,
        child: MaterialApp(
          localizationsDelegates: const [GBLocalizations.delegate],
          home: AiAssistantTab(onTabChange: (_) {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Open top-right compact Female/Male & Language bottom sheet
    expect(find.byKey(const Key('bolo_voice_dropdown_pill')), findsOneWidget);
    await tester.tap(find.byKey(const Key('bolo_voice_dropdown_pill')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('bolo_voice_settings_sheet')), findsOneWidget);
    expect(find.byKey(const Key('bolo_voice_female')), findsOneWidget);
    expect(find.byKey(const Key('bolo_voice_male')), findsOneWidget);
    expect(find.byKey(const Key('bolo_lang_auto')), findsOneWidget);
    expect(find.byKey(const Key('bolo_lang_hi')), findsOneWidget);
    expect(find.byKey(const Key('bolo_lang_en')), findsOneWidget);
    expect(state.preferredVoice, 'female');

    // Select Male, preview via device TTS, select Hindi lock & verify persistence
    await tester.tap(find.byKey(const Key('bolo_voice_male')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('bolo_preview_voice_btn')));
    await tester.pumpAndSettle();
    expect(state.preferredVoice, 'male');
    expect(voicePrefCalls.last['preferred_voice'], 'male');
    expect(ttsSpeeches.isNotEmpty, isTrue);
    expect(ttsSpeeches.last['voiceGender'], 'male');

    await tester.tap(find.byKey(const Key('bolo_lang_en')));
    await tester.pumpAndSettle();
    expect(state.boloLanguage, 'en');

    Navigator.of(tester.element(find.byKey(const Key('bolo_voice_settings_sheet')))).pop();
    await tester.pumpAndSettle();

    // Ask to show cart via Type toggle -> renders real Cart Card directly inside Bolo with variant + fees + total
    await tester.tap(find.byKey(const Key('bolo_btn_type')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('assistant_text_input')), 'Show my cart');
    await tester.tap(find.byKey(const Key('assistant_send_btn')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Cotton Kurta'), findsOneWidget);
    expect(find.textContaining('1 × L'), findsOneWidget);
    expect(find.text('Items Subtotal'), findsOneWidget);
    expect(find.text('Platform Fee'), findsOneWidget);
    expect(find.text('₹1218'), findsOneWidget);
  });

  testWidgets('Bolo hard-blocks order placement with warm refusal and clickable Open Cart chip at 390dp', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    int? navigatedTab;
    final state = CustomerAppState(
      apiClient: GBApiClient(
        httpClient: MockClient((_) async => http.Response('{}', 200)),
      ),
    )
      ..currentLocale = 'hi'
      ..authToken = 'test-cust-jwt'
      ..currentUser = GBUser(id: 'cust-1', phone: '9912345678', name: 'Test', role: 'customer');

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.gaonbazaar.customer/tts'), (_) async => true);

    await tester.pumpWidget(
      AppStateProvider(
        notifier: state,
        child: MaterialApp(
          localizationsDelegates: const [GBLocalizations.delegate],
          home: AiAssistantTab(onTabChange: (idx) => navigatedTab = idx),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('bolo_btn_type')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('assistant_text_input')), 'अरे अभी ऑर्डर कर दो');
    await tester.tap(find.byKey(const Key('assistant_send_btn')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('bolo_open_cart_chip')), findsOneWidget);
    expect(find.text('Open Cart'), findsOneWidget);
    expect(find.textContaining('cart'), findsWidgets);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const Key('bolo_open_cart_chip')));
    await tester.pumpAndSettle();
    expect(navigatedTab, 2);
  });
}
