import 'dart:async';
import 'dart:convert';
import 'package:api_client/api_client.dart';
import 'package:customer/screens/ai_assistant_tab.dart';
import 'package:customer/services/assistant_search.dart';
import 'package:customer/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:localization/localization.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_models/shared_models.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('continuous conversation, interruption, catalog search and End',
      (tester) async {
    final requests = <Map<String, dynamic>>[];
    final apiClient = GBApiClient(
      httpClient: MockClient((request) async {
        expect(request.url.path, endsWith('/ai/conversation'));
        final payload = jsonDecode(request.body) as Map<String, dynamic>;
        requests.add(payload);
        final query = payload['query']?.toString() ?? '';
        final turnType = payload['turn_type']?.toString();
        final response = turnType == 'greeting'
            ? {
                'action': 'conversation',
                'reply':
                    'Hi there. I am here and listening. What would you like to talk about?',
              }
            : switch (query) {
                'Hello' => {
                    'action': 'conversation',
                    'reply':
                        'Hello! I am glad you are here. What can I help you with?',
                  },
                'पहले मेरी बात सुनो' => {
                    'action': 'conversation',
                    'reply': 'बिल्कुल, मैं सुन रहा हूँ। बताइए।',
                  },
                'चावल दिखाओ' => {
                    'action': 'catalog_search',
                    'catalog_query': 'rice',
                    'reply': '',
                  },
                '₹100 के अंदर वाला' => {
                    'action': 'catalog_search',
                    'catalog_query': 'rice under ₹100',
                    'reply': '',
                  },
                _ => throw StateError('Unexpected conversation turn: $query'),
              };
        return http.Response(jsonEncode(response), 200);
      }),
    );
    final state = CustomerAppState(apiClient: apiClient)
      ..currentLocale = 'en'
      ..selectedAddress = GBAddress.fromJson({
        'id': 'demo',
        'latitude': 26.1,
        'longitude': 85.4,
        'village': 'Minapur'
      });
    final store = GBStore.fromJson({
      'id': 'store',
      'shop_name': 'Test store',
      'latitude': 26.1,
      'longitude': 85.4,
      'village': 'Minapur',
      'category': 'Grocery'
    });
    state.cacheBrowseCatalog([
      store
    ], {
      'store': [
        GBProduct(
            id: 'milk',
            storeId: 'store',
            nameEn: 'Amul Milk',
            nameHi: 'अमूल दूध',
            brand: 'Amul',
            unit: '1 L',
            category: 'Dairy',
            price: 60,
            imageUrl: '',
            stockQuantity: 8),
        GBProduct(
            id: 'rice',
            storeId: 'store',
            nameEn: 'Basmati Rice',
            nameHi: 'बासमती चावल',
            unit: '1 kg',
            category: 'Grocery',
            price: 90,
            imageUrl: '',
            stockQuantity: 6),
        GBProduct(
            id: 'premium-rice',
            storeId: 'store',
            nameEn: 'Premium Rice',
            nameHi: 'प्रीमियम चावल',
            unit: '1 kg',
            category: 'Grocery',
            price: 150,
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
    final listens = <Completer<Map<String, dynamic>?>>[];
    final speeches = <Completer<bool?>>[];
    final spokenResponses = <Map>[];
    var cancelled = false;
    messenger.setMockMethodCallHandler(
        const MethodChannel('com.gaonbazaar.customer/tts'), (call) async {
      switch (call.method) {
        case 'assistantListen':
          final listen = Completer<Map<String, dynamic>?>();
          activeListen = listen;
          listens.add(listen);
          return listen.future;
        case 'assistantCancel':
          cancelled = true;
          if (activeListen != null && !activeListen!.isCompleted) {
            activeListen!.complete(null);
          }
          return null;
        case 'speak':
          spokenResponses.add(call.arguments as Map);
          final speech = Completer<bool?>();
          speeches.add(speech);
          return speech.future;
        case 'stop':
          if (speeches.isNotEmpty && !speeches.last.isCompleted) {
            speeches.last.complete(false);
          }
          return true;
      }
      return null;
    });
    await tester.pumpWidget(AppStateProvider(
        notifier: state,
        child: MaterialApp(
          localizationsDelegates: const [GBLocalizations.delegate],
          home: AiAssistantTab(onTabChange: (_) {}),
        )));
    await tester.pumpAndSettle();
    final mic = find.byKey(const Key('btn_assistant_mic'));
    Future<void> waitFor(bool Function() condition) async {
      for (var i = 0; i < 80; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        if (condition()) return;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      debugPrint(
        'Voice test state: '
        '${tester.widgetList<Text>(find.byType(Text)).map((widget) => widget.data).toList()}',
      );
      fail(
        'Timed out waiting for assistant state: '
        'requests=$requests, speeches=${spokenResponses.length}, '
        'listens=${listens.length}, activeComplete=${activeListen?.isCompleted}',
      );
    }

    Future<void> finishSpeech(int index) async {
      final previousListen = activeListen;
      speeches[index].complete(true);
      await waitFor(
          () => activeListen != null && activeListen != previousListen);
    }

    Future<void> sendTurn(String transcript, int expectedReplyCount) async {
      final listen = activeListen;
      expect(listen, isNotNull);
      listen!.complete({'text': transcript});
      await waitFor(() => spokenResponses.length >= expectedReplyCount);
    }

    await tester.tap(mic);
    await waitFor(() => spokenResponses.length == 1);
    expect(spokenResponses.first['text'], contains('listening'));
    await finishSpeech(0);

    await sendTurn('Hello', 2);
    expect(spokenResponses[1]['text'], contains('glad you are here'));
    expect(spokenResponses[1]['isHindi'], isFalse);

    final interruptListen = activeListen!;
    interruptListen
        .complete({'text': 'पहले मेरी बात सुनो', 'language': 'hi-IN'});
    speeches[1].complete(null);
    await waitFor(() => spokenResponses.length == 3);
    expect(spokenResponses[2]['text'], contains('सुन रहा हूँ'));
    expect(spokenResponses[2]['isHindi'], isTrue);
    await finishSpeech(2);

    await sendTurn('चावल दिखाओ', 4);
    expect(spokenResponses[3]['text'], contains('Basmati Rice'));
    expect(spokenResponses[3]['text'], contains('₹90.00'));
    await finishSpeech(3);

    await sendTurn('₹100 के अंदर वाला', 5);
    expect(spokenResponses[4]['text'], contains('Basmati Rice'));
    expect(spokenResponses[4]['text'], contains('₹90.00'));
    expect(requests, hasLength(5));
    expect(requests.map((r) => r['turn_type']).toList(), [
      'greeting',
      'user',
      'user',
      'user',
      'user',
    ]);
    expect(
      (requests[2]['history'] as List).any((entry) =>
          entry['role'] == 'assistant' &&
          entry['text'] == spokenResponses[1]['text']),
      isTrue,
    );
    expect(requests[3]['query'], 'चावल दिखाओ');
    expect(requests[4]['query'], '₹100 के अंदर वाला');
    expect(
      (requests[4]['history'] as List).any(
          (entry) => entry['role'] == 'user' && entry['text'] == 'चावल दिखाओ'),
      isTrue,
    );
    expect(requests.every((r) => r['history'] is List), isTrue);

    cancelled = false;
    await tester.tap(find.byKey(const Key('assistant_end')));
    await tester.pumpAndSettle();
    expect(find.text('Listening'), findsNothing);
    expect(cancelled, isTrue);
    expect(find.byKey(const Key('assistant_text_input')), findsOneWidget);
    await tester.tap(mic);
    await tester.pump(const Duration(milliseconds: 50));
    cancelled = false;
    await tester.pumpWidget(AppStateProvider(
        notifier: state,
        child: MaterialApp(
          localizationsDelegates: const [GBLocalizations.delegate],
          home: AiAssistantTab(active: false, onTabChange: (_) {}),
        )));
    await tester.pump();
    expect(cancelled, isTrue);
    expect(find.text('Listening'), findsNothing);
  });

  if (const bool.fromEnvironment('CHECK_ANDROID_VOICES')) {
    testWidgets(
        'Android speech engines play English, Hindi and Hinglish replies',
        (tester) async {
      const channel = MethodChannel('com.gaonbazaar.customer/tts');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      final playback = <bool?>[];
      for (final turn in [
        ('I found Amul Milk.', false),
        ('यह अमूल दूध मिला।', true),
        ('ये option मिला: Basmati Rice।', true)
      ]) {
        playback.add(await channel.invokeMethod<bool>('speak', {
          'text': turn.$1,
          'isHindi': turn.$2
        }).timeout(const Duration(seconds: 20)));
      }
      debugPrint('Android playback results: $playback');
      try {
        final listen =
            channel.invokeMapMethod('assistantListen', {'locale': 'en-IN'});
        await Future.any([
          listen.then<void>((_) {}),
          Future<void>.delayed(const Duration(seconds: 4))
        ]);
        await channel.invokeMethod<void>('assistantCancel');
        await listen;
      } on PlatformException catch (e) {
        debugPrint('Android recognizer probe: ${e.code}');
        rethrow;
      }
      expect(playback, [true, true, true]);
    });
  }

  if (const bool.fromEnvironment('CHECK_LIVE_CATALOG')) {
    testWidgets('searches products returned by nearby store API',
        (tester) async {
      final state = CustomerAppState()
        ..selectedAddress = GBAddress.fromJson({
          'id': 'test-area',
          'latitude': 26.2230,
          'longitude': 85.3520,
          'village': 'Minapur'
        });
      await state
          .refreshBrowseCatalogIfNeeded()
          .timeout(const Duration(seconds: 90));
      if (!state.hasCurrentBrowseCatalog) {
        final nearby = await state.apiClient.getNearbyStores(
          latitude: state.selectedAddress.latitude,
          longitude: state.selectedAddress.longitude,
          radiusKm: 8,
        );
        debugPrint(
          'Nearby catalog diagnostic: baseUrl=${state.apiClient.baseUrl}, '
          'success=${nearby.isSuccess}, status=${nearby.statusCode}, '
          'error=${nearby.errorMessage}, stores=${nearby.data?.length}',
        );
      }
      expect(
        state.hasCurrentBrowseCatalog,
        isTrue,
        reason:
            'Failed to load nearby inventory from ${state.apiClient.baseUrl}.',
      );
      final inventory = state.browseProductsByStore.values.expand((p) => p);
      final sample = inventory.firstWhere((p) =>
          p.inStock &&
          p.stockQuantity > 0 &&
          RegExp(r'^[a-zA-Z ]+$').hasMatch(p.nameEn));
      final matches = AssistantSearch().find(sample.nameEn, inventory)!;
      expect(matches.map((p) => p.id), contains(sample.id));
      debugPrint(
          'Checked catalog search against ${inventory.length} nearby product listings.');
    });
  }

  // Supply spoken samples through the connected device microphone when enabled.
  if (const bool.fromEnvironment('CHECK_ANDROID_MIC')) {
    testWidgets('Android recognizer transcribes spoken catalog queries',
        (tester) async {
      const channel = MethodChannel('com.gaonbazaar.customer/tts');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      final transcripts = <String>[];
      for (final language in ['English', 'Hindi', 'Hinglish']) {
        final listen = channel.invokeMapMethod<String, dynamic>(
            'assistantListen', {'locale': 'en-IN'});
        debugPrint('MIC_SAMPLE_$language');
        try {
          final result = await listen.timeout(const Duration(seconds: 18));
          transcripts.add(result?['text']?.toString() ?? '');
        } on PlatformException catch (e) {
          transcripts.add('error ${e.code}');
        } on TimeoutException {
          transcripts.add('timeout');
        } finally {
          await channel.invokeMethod<void>('assistantCancel');
        }
      }
      debugPrint('Native transcripts: $transcripts');
      expect(transcripts[0].toLowerCase(), contains('milk'));
      expect(transcripts[1], matches(RegExp('पचास|५०|50')));
      expect(transcripts[2].toLowerCase(), matches(RegExp('राइस|rice|चावल')));
    });
  }
}
