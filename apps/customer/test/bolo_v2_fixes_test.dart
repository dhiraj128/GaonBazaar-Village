import 'dart:async';
import 'package:api_client/api_client.dart';
import 'package:customer/screens/ai_assistant_tab.dart';
import 'package:customer/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localization/localization.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeVoiceStreamApiClient extends GBApiClient {
  Stream<Map<String, dynamic>> Function()? onStream;
  _FakeVoiceStreamApiClient() : super(customBaseUrl: 'http://localhost:8000/api/v1');

  @override
  Stream<Map<String, dynamic>> streamAssistantConversation({
    required String query,
    required String turnType,
    required String preferredLanguage,
    String preferredVoice = 'female',
    String inputMode = 'voice',
    double? latitude,
    double? longitude,
    List<Map<String, dynamic>>? history,
    List<Map<String, dynamic>>? cartItems,
    Map<String, dynamic>? activeSearch,
    Map<String, dynamic>? sessionState,
  }) {
    if (onStream != null) return onStream!();
    return const Stream.empty();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('30-minute idle chat auto-reset logic', () {
    test('does not reset under 30 min on same IST day', () {
      final now = DateTime.utc(2026, 12, 21, 10, 30);
      final last = now.subtract(const Duration(minutes: 29, seconds: 59));
      expect(
        shouldResetBoloChat(
          lastActivityMs: last.millisecondsSinceEpoch,
          lastActivityIstDay: boloIstDayKey(last),
          now: now,
        ),
        isFalse,
      );
    });

    test('resets at or after 30 minutes idle', () {
      final now = DateTime.utc(2026, 12, 21, 10, 30);
      final last = now.subtract(const Duration(minutes: 30));
      expect(
        shouldResetBoloChat(
          lastActivityMs: last.millisecondsSinceEpoch,
          lastActivityIstDay: boloIstDayKey(last),
          now: now,
        ),
        isTrue,
      );
    });

    test('resets when IST calendar date rolls over even under 30 min', () {
      // 18:25 UTC = 23:55 IST Dec 21; 18:35 UTC = 00:05 IST Dec 22
      final last = DateTime.utc(2026, 12, 21, 18, 25);
      final now = DateTime.utc(2026, 12, 21, 18, 35);
      expect(boloIstDayKey(last), '2026-12-21');
      expect(boloIstDayKey(now), '2026-12-22');
      expect(
        shouldResetBoloChat(
          lastActivityMs: last.millisecondsSinceEpoch,
          lastActivityIstDay: boloIstDayKey(last),
          now: now,
        ),
        isTrue,
      );
    });
  });

  group('Bolo AppBar 390 dp layout & manual New Chat safety', () {
    testWidgets('New Chat button fits at 390 dp without overflow and preserves voice/lang prefs',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final fakeClient = _FakeVoiceStreamApiClient();
      final state = CustomerAppState(apiClient: fakeClient, skipHostProbe: true);
      await state.setPreferredVoice('male');
      await state.setBoloLanguage('hi');

      await tester.pumpWidget(
        AppStateProvider(
          notifier: state,
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: const [GBLocalizations.delegate],
            supportedLocales: const [Locale('en'), Locale('hi')],
            home: AiAssistantTab(
              active: true,
              onTabChange: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('bolo_new_chat_btn')), findsOneWidget);
      expect(find.byKey(const Key('bolo_voice_dropdown_pill')), findsOneWidget);

      await tester.tap(find.byKey(const Key('bolo_new_chat_btn')));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(state.preferredVoice, 'male');
      expect(state.boloLanguage, 'hi');
    });

    testWidgets('No slow-reply filler plays during >2 s non-search wait', (tester) async {
      final playedMethods = <String>[];
      const liveCh = MethodChannel('com.gaonbazaar.customer/bolo_live');
      const ttsCh = MethodChannel('com.gaonbazaar.customer/tts');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(liveCh, (call) async {
        playedMethods.add(call.method);
        return true;
      });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(ttsCh, (call) async => true);
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(liveCh, null);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(ttsCh, null);
      });

      final fakeClient = _FakeVoiceStreamApiClient()
        ..onStream = () async* {
          await Future<void>.delayed(const Duration(milliseconds: 2400));
          yield {'type': 'delta', 'delta': 'Hello! How can I help?'};
          yield {
            'type': 'final',
            'action': 'conversation',
            'reply': 'Hello! How can I help?',
            'detected_language': 'en',
          };
        };

      final state = CustomerAppState(apiClient: fakeClient, skipHostProbe: true);
      await tester.pumpWidget(
        AppStateProvider(
          notifier: state,
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: const [GBLocalizations.delegate],
            supportedLocales: const [Locale('en'), Locale('hi')],
            home: AiAssistantTab(
              active: true,
              onTabChange: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();
      // Non-search wait >2s emits zero playMp3Bytes filler calls.
      await tester.pump(const Duration(milliseconds: 2600));
      expect(playedMethods.where((m) => m == 'playMp3Bytes'), isEmpty);
    });
  });

  group('Bolo v3 cart_updated sync & session_state reset', () {
    testWidgets('cart_mutation + cart_updated syncs cart badge once with no double-add',
        (tester) async {
      final prod = {
        'id': 'p_atta_1k',
        'store_id': 'st_1',
        'store_name': 'Test Kirana',
        'name_en': 'Chakki Atta',
        'name_hi': 'चक्की आटा',
        'unit': '1 kg',
        'price': 45.0,
        'mrp': 50.0,
        'in_stock': true,
        'stock_quantity': 10,
      };
      final fakeClient = _FakeVoiceStreamApiClient()
        ..onStream = () async* {
          yield {
            'type': 'final',
            'action': 'conversation',
            'reply': 'Added 1 kg Chakki Atta to your cart.',
            'detected_language': 'en',
            'session_state': {
              'shopping_list': [
                {'query': 'atta', 'name_en': 'Chakki Atta', 'status': 'added'},
              ],
            },
            'ui_events': [
              {'type': 'cart_mutation', 'operation': 'add', 'product': prod, 'quantity': 1},
              {
                'type': 'cart_updated',
                'operation': 'add',
                'added_items': [
                  {'product_id': 'p_atta_1k', 'qty': 1, 'product': prod},
                ],
              },
            ],
          };
        };

      final state = CustomerAppState(apiClient: fakeClient, skipHostProbe: true);
      await tester.pumpWidget(
        AppStateProvider(
          notifier: state,
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: const [GBLocalizations.delegate],
            supportedLocales: const [Locale('en'), Locale('hi')],
            home: AiAssistantTab(
              active: true,
              onTabChange: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Exercise the real _applyLiveUiEvent path with cart_mutation followed by cart_updated.
      final dynamic tabState = tester.state(find.byType(AiAssistantTab));
      tabState.debugBoloSessionState = {
        'shopping_list': [
          {'query': 'atta', 'name_en': 'Chakki Atta', 'status': 'added'},
        ],
      };
      for (int i = 0; i < 30; i++) {
        tabState.debugAddVoiceHistory(i.isEven ? 'user' : 'assistant', 'turn $i');
      }
      expect((tabState.debugBuildVoiceHistoryPayload() as List).length, 24);

      expect(state.cartCount, 0);
      await tabState.debugApplyUiEvent({
        'type': 'cart_mutation',
        'operation': 'add',
        'product': prod,
        'quantity': 1,
      });
      await tabState.debugApplyUiEvent({
        'type': 'cart_updated',
        'operation': 'add',
        'added_items': [
          {'product_id': 'p_atta_1k', 'qty': 1, 'product': prod},
        ],
      });
      await tester.pump();
      // Cart badge synced to exactly 1 (zero double-add!).
      expect(state.cartCount, 1);

      // New Chat clears session memory + voice history cleanly.
      await tester.tap(find.byKey(const Key('bolo_new_chat_btn')));
      await tester.pump();
      expect(tabState.debugBoloSessionState, isNull);
      expect((tabState.debugBuildVoiceHistoryPayload() as List), isEmpty);
      expect(tester.takeException(), isNull);
    });
  });
}
