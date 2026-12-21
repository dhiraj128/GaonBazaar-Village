import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/services.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import '../services/assistant_search.dart';
import '../services/bolo_vad_helper.dart';
import '../services/verified_product_images.dart';
import '../services/voice_service.dart';
import '../state/app_state.dart';
import '../widgets/customer_catalog_helpers.dart';
import 'checkout_screen.dart';
import 'monthly_ration_screen.dart';
import 'order_tracking_screen.dart';
import 'product_details_screen.dart';
import 'store_details_screen.dart';
import 'support_chat_screen.dart';

const _assistantChannel = MethodChannel('com.gaonbazaar.customer/tts');
const _boloLiveChannel = MethodChannel('com.gaonbazaar.customer/bolo_live');
const _boloMicEventChannel = EventChannel('com.gaonbazaar.customer/bolo_mic');

const Duration kBoloIdleResetDuration = Duration(minutes: 30);
const String kBoloLastActivityMsKey = 'gb_bolo_last_activity_ms';
const String kBoloLastActivityIstDayKey = 'gb_bolo_last_activity_ist_day';

/// Returns `YYYY-MM-DD` in IST (UTC+05:30) without extra timezone packages.
String boloIstDayKey(DateTime now) {
  final ist = now.toUtc().add(const Duration(hours: 5, minutes: 30));
  final m = ist.month.toString().padLeft(2, '0');
  final d = ist.day.toString().padLeft(2, '0');
  return '${ist.year}-$m-$d';
}

/// True when >= 30 min elapsed since the last turn OR the IST calendar date rolled over.
bool shouldResetBoloChat({
  required int? lastActivityMs,
  required String? lastActivityIstDay,
  required DateTime now,
}) {
  if (lastActivityMs == null || lastActivityMs <= 0) return false;
  final currentDay = boloIstDayKey(now);
  if (lastActivityIstDay != null &&
      lastActivityIstDay.isNotEmpty &&
      lastActivityIstDay != currentDay) {
    return true;
  }
  final elapsedMs = now.millisecondsSinceEpoch - lastActivityMs;
  return elapsedMs >= kBoloIdleResetDuration.inMilliseconds;
}

enum _AssistantBusyState { idle, thinking, searchingStores, updatingCart }

typedef BoloVoiceSessionCallback = void Function({
  required bool active,
  required bool listening,
  required bool speaking,
  required bool busy,
  required String statusLabel,
  VoidCallback? onEnd,
});

class AiAssistantTab extends StatefulWidget {
  final void Function(int) onTabChange;
  final bool active;
  final BoloVoiceSessionCallback? onVoiceSessionChanged;
  const AiAssistantTab({
    super.key,
    this.active = true,
    required this.onTabChange,
    this.onVoiceSessionChanged,
  });

  @override
  State<AiAssistantTab> createState() => _AiAssistantTabState();
}

class _AiAssistantTabState extends State<AiAssistantTab>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  final TextEditingController _textController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  late final AnimationController _pulseController;

  bool _isListening = false;
  _AssistantBusyState _busyState = _AssistantBusyState.idle;
  bool get _isProcessing => _busyState != _AssistantBusyState.idle;
  bool _session = false;
  bool _isSpeaking = false;
  bool _isPaused = false;
  bool _isMuted = false;
  bool _showTextComposer = false;
  bool _limitReached = false;
  String _limitMessageEn = '';
  String _limitMessageHi = '';
  String _liveCaption = '';
  int _generation = 0;
  AssistantSearch _search = AssistantSearch();
  List<AssistantSearchMatch> _focusedMatches = const [];
  String? _lastCartTargetKey;
  final bool _voiceOutputEnabled = true;
  String _voiceErrorHint = '';
  String _voiceUsageWarning = '';
  String? _previewingVoice;
  String _selectedLocaleId = 'hi_IN';
  String? _syncedAppLocale;
  Map<String, dynamic>? _voiceSpotlight;
  String _lastSpokenReply = '';
  DateTime _lastSpokenEndedAt = DateTime.fromMillisecondsSinceEpoch(0);

  // Silent PCM VAD capture state (free_hybrid, beep-free) & optional live WS state
  WebSocket? _liveWs;
  StreamSubscription? _liveWsSub;
  StreamSubscription? _micStreamSub;
  bool _usingLiveAudio = false;
  bool _usingVadCapture = false;
  bool _vadSendingTurn = false;
  bool _liveAudioStarted = false;
  double _liveRms = 0.0;
  int _silenceTimeoutSec = 25;
  int _consecutiveBlankTurns = 0;
  BoloVadDetector _vad = BoloVadDetector(trailingSilenceMs: 1200, silenceTimeoutMs: 25000);
  final Map<String, Uint8List> _staticClipCache = <String, Uint8List>{};
  final Set<String> _warmedSpeakers = <String>{};
  final StringBuffer _liveUserBuf = StringBuffer();
  final StringBuffer _liveAssistantBuf = StringBuffer();
  bool _fillerPlaying = false;
  bool _turnFillerPlayed = false;

  // Per-turn timing & cost telemetry state (zero API keys logged)
  int _lastTurnWavBytes = 0;
  int _lastTurnDurationSec = 0;
  int _lastTurnSttMs = 0;
  int _lastTurnLlmMs = 0;
  int _lastTurnR1Ms = 0;
  int _lastTurnDbToolMs = 0;
  int _lastTurnR2Ms = 0;
  String _lastTurnTools = '';
  String _lastTurnTranscript = '';
  String _lastTurnLlmProvider = '';
  String _lastTurnLlmModel = '';
  DateTime? _lastTurnStartAt;

  final List<Map<String, dynamic>> _messages = [];
  final List<Map<String, dynamic>> _voiceHistory = [];
  Map<String, dynamic>? _boloSessionState;

  @visibleForTesting
  Map<String, dynamic>? get debugBoloSessionState => _boloSessionState;

  @visibleForTesting
  set debugBoloSessionState(Map<String, dynamic>? v) => _boloSessionState = v;

  @visibleForTesting
  Future<void> debugApplyUiEvent(Map<String, dynamic> ev) => _applyLiveUiEvent(ev);

  @visibleForTesting
  List<Map<String, dynamic>> debugBuildVoiceHistoryPayload() => _buildVoiceHistoryPayload();

  @visibleForTesting
  void debugAddVoiceHistory(String role, String text) =>
      _voiceHistory.add({'role': role, 'text': text});

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final state = AppStateProvider.of(context);
      _selectedLocaleId = state.isHindi ? 'hi_IN' : 'en_IN';
      unawaited(_checkAndApplyIdleReset());
      unawaited(_syncUsageLimits(state));
    });
  }

  Future<void> _checkAndApplyIdleReset() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final lastMs = prefs.getInt(kBoloLastActivityMsKey);
      final lastDay = prefs.getString(kBoloLastActivityIstDayKey);
      if (shouldResetBoloChat(
        lastActivityMs: lastMs,
        lastActivityIstDay: lastDay,
        now: DateTime.now(),
      )) {
        _resetBoloChatState();
      }
    } catch (_) {}
  }

  Future<void> _touchBoloActivity() async {
    try {
      final now = DateTime.now();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(kBoloLastActivityMsKey, now.millisecondsSinceEpoch);
      await prefs.setString(kBoloLastActivityIstDayKey, boloIstDayKey(now));
    } catch (_) {}
  }

  void _resetBoloChatState({bool clearActivityPrefs = false}) {
    if (!mounted) return;
    setState(() {
      _messages.clear();
      _voiceHistory.clear();
      _boloSessionState = null;
      _voiceSpotlight = null;
      _focusedMatches = const [];
      _search = AssistantSearch();
      _lastCartTargetKey = null;
      _liveCaption = '';
      _voiceErrorHint = '';
      _consecutiveBlankTurns = 0;
    });
    if (clearActivityPrefs) {
      unawaited(() async {
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.remove(kBoloLastActivityMsKey);
          await prefs.remove(kBoloLastActivityIstDayKey);
        } catch (_) {}
      }());
    }
  }

  Future<void> _syncUsageLimits(CustomerAppState state) async {
    await state.refreshBoloUsage();
    if (!mounted) return;
    final usage = state.boloUsage;
    if (usage != null) {
      final t = (usage['silence_timeout_sec'] as num?)?.toInt();
      if (t != null && t >= 10) {
        _silenceTimeoutSec = t;
        _vad = BoloVadDetector(
          trailingSilenceMs: 1200,
          silenceTimeoutMs: _silenceTimeoutSec * 1000,
        );
      }
      if (usage['limit_reached'] == true) {
        _applyLimitReachedState(usage);
      }
    }
  }

  void _applyLimitReachedState(Map<String, dynamic>? info) {
    final msgEn = (info?['message_en']?.toString().trim().isNotEmpty == true)
        ? info!['message_en'].toString().trim()
        : "Today's Bolo voice limit is reached. It resets tomorrow at 12:00 AM IST — continue in chat or search.";
    final msgHi = (info?['message_hi']?.toString().trim().isNotEmpty == true)
        ? info!['message_hi'].toString().trim()
        : 'आज की बोलो वॉइस सीमा पूरी हो गई है। यह कल रीसेट होगी — आप लिखकर चैट और सर्च जारी रख सकते हैं।';
    ++_generation;
    if (_session) {
      unawaited(_closeLiveVoiceResources());
      unawaited(_cancelNative());
      unawaited(VoiceService.instance.stopSpeaking());
    }
    _stopPulse();
    if (!mounted) return;
    setState(() {
      _limitReached = true;
      _limitMessageEn = msgEn;
      _limitMessageHi = msgHi;
      _session = false;
      _isListening = false;
      _isSpeaking = false;
      _isPaused = false;
      _busyState = _AssistantBusyState.idle;
      _showTextComposer = true;
      _voiceErrorHint = '';
    });
    _emitVoiceSessionState();
  }

  String _effectiveConversationLang(CustomerAppState state) {
    final pref = state.boloLanguage;
    if (pref == 'hi' || pref == 'en') return pref;
    return 'auto';
  }

  String _effectiveTtsLocale(CustomerAppState state, TurnLanguage detected) {
    final pref = state.boloLanguage;
    if (pref == 'hi') return 'hi';
    if (pref == 'en') return 'en';
    return detected == TurnLanguage.english ? 'en' : 'hi';
  }

  Future<void> _showVoiceSettingsSheet() async {
    final state = AppStateProvider.of(context);
    final isHiUi = state.isHindi || state.boloLanguage == 'hi';
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final curVoice = state.preferredVoice;
            final curLang = state.boloLanguage;
            final isDark = Theme.of(ctx).brightness == Brightness.dark;
            final sheetBg = isDark ? GBColors.cardDark : Colors.white;
            final txtMain = isDark ? GBColors.textPrimaryDark : CustomerPalette.darkText;
            final txtMuted = isDark ? GBColors.textMutedDark : CustomerPalette.mutedText;

            Widget voiceOption(String id, String title, String subtitle, IconData icon) {
              final selected = curVoice == id;
              return Expanded(
                child: InkWell(
                  key: Key('bolo_voice_$id'),
                  borderRadius: BorderRadius.circular(14),
                  onTap: () async {
                    await state.setPreferredVoice(id);
                    if (ctx.mounted) setSheetState(() {});
                    if (mounted) setState(() {});
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                    decoration: BoxDecoration(
                      color: selected
                          ? CustomerPalette.primaryGreen.withValues(alpha: 0.1)
                          : (isDark ? GBColors.surfaceDark : const Color(0xFFF6F8F6)),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: selected
                            ? CustomerPalette.primaryGreen
                            : (isDark ? GBColors.borderDark : const Color(0xFFDDE5DE)),
                        width: selected ? 1.8 : 1.0,
                      ),
                    ),
                    child: Column(
                      children: [
                        Icon(
                          icon,
                          size: 26,
                          color: selected ? CustomerPalette.primaryGreen : txtMuted,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: selected ? CustomerPalette.primaryGreen : txtMain,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 11, color: txtMuted),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }

            Widget langTile(String code, String title, String sub) {
              final sel = curLang == code;
              return InkWell(
                key: Key('bolo_lang_$code'),
                borderRadius: BorderRadius.circular(12),
                onTap: () async {
                  await state.setBoloLanguage(code);
                  if (ctx.mounted) setSheetState(() {});
                  if (mounted) {
                    setState(() {
                      _selectedLocaleId = code == 'en' ? 'en_IN' : 'hi_IN';
                    });
                  }
                },
                child: Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                  decoration: BoxDecoration(
                    color: sel
                        ? CustomerPalette.primaryGreen.withValues(alpha: 0.08)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: sel
                          ? CustomerPalette.primaryGreen
                          : (isDark ? GBColors.borderDark : const Color(0xFFE3E7E3)),
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: sel ? CustomerPalette.primaryGreen : txtMain,
                              ),
                            ),
                            Text(sub, style: TextStyle(fontSize: 11.5, color: txtMuted)),
                          ],
                        ),
                      ),
                      Icon(
                        sel ? Icons.radio_button_checked : Icons.radio_button_off,
                        size: 20,
                        color: sel ? CustomerPalette.primaryGreen : txtMuted,
                      ),
                    ],
                  ),
                ),
              );
            }

            return Container(
              key: const Key('bolo_voice_settings_sheet'),
              decoration: BoxDecoration(
                color: sheetBg,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
              ),
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.grey.shade400,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      isHiUi ? 'आवाज़ और भाषा' : 'Voice & Language',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: txtMain,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      isHiUi ? 'बोलो की आवाज़ चुनें' : 'Assistant Voice',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: txtMuted,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        voiceOption(
                          'female',
                          isHiUi ? 'महिला' : 'Female',
                          isHiUi ? 'स्वाभाविक भारतीय आवाज़' : 'Warm Indian voice',
                          Icons.face_3_rounded,
                        ),
                        const SizedBox(width: 12),
                        voiceOption(
                          'male',
                          isHiUi ? 'पुरुष' : 'Male',
                          isHiUi ? 'शांत भारतीय आवाज़' : 'Calm Indian voice',
                          Icons.face_rounded,
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        key: const Key('bolo_preview_voice_btn'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: CustomerPalette.primaryGreen,
                          side: const BorderSide(color: CustomerPalette.primaryGreen),
                          padding: const EdgeInsets.symmetric(vertical: 11),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: _previewingVoice != null
                            ? null
                            : () async {
                                setSheetState(() {});
                                await _previewVoiceGender(state.preferredVoice);
                                if (ctx.mounted) setSheetState(() {});
                              },
                        icon: Icon(
                          _previewingVoice != null
                              ? Icons.graphic_eq_rounded
                              : Icons.volume_up_rounded,
                          size: 18,
                        ),
                        label: Text(
                          _previewingVoice != null
                              ? (isHiUi ? 'आवाज़ बज रही है…' : 'Playing Preview…')
                              : (isHiUi ? 'आवाज़ सुनकर जाँचें' : 'Preview Voice'),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      isHiUi ? 'बातचीत की भाषा' : 'Conversation Language',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: txtMuted,
                      ),
                    ),
                    const SizedBox(height: 8),
                    langTile(
                      'auto',
                      'Auto (Hindi / English / Hinglish)',
                      isHiUi
                          ? 'आपकी भाषा अपने-आप पहचानता है'
                          : 'Automatically mirrors your language',
                    ),
                    langTile(
                      'hi',
                      'Hindi (हिन्दी)',
                      isHiUi ? 'हमेशा हिन्दी में उत्तर दें' : 'Always reply in Hindi',
                    ),
                    langTile(
                      'en',
                      'English',
                      isHiUi ? 'हमेशा अंग्रेज़ी में उत्तर दें' : 'Always reply in Indian English',
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppStateProvider.of(context);
    if (_syncedAppLocale != state.preferredLanguage) {
      _syncedAppLocale = state.preferredLanguage;
      _selectedLocaleId = state.isHindi ? 'hi_IN' : 'en_IN';
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && _session) _endVoice();
  }

  bool _isDisposing = false;

  @override
  void didUpdateWidget(AiAssistantTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Keep active voice session running seamlessly across Home, Categories, and Cart tabs.
    // On re-entering Bolo tab, auto-reset chat/filters if >= 30 min idle or new IST day.
    if (!oldWidget.active && widget.active) {
      unawaited(_checkAndApplyIdleReset());
    }
  }

  void _emitVoiceSessionState() {
    final cb = widget.onVoiceSessionChanged;
    if (cb == null || _isDisposing || !mounted) return;
    final isHi = AppStateProvider.of(context).isHindi;
    final String statusLabel;
    if (_busyState != _AssistantBusyState.idle) {
      statusLabel = isHi ? 'बोलो • सक्रिय' : 'Bolo • Active';
    } else if (_isPaused) {
      statusLabel = isHi ? 'बोलो • रुका हुआ' : 'Bolo • Paused';
    } else if (_isMuted) {
      statusLabel = isHi ? 'बोलो • म्यूट' : 'Bolo • Muted';
    } else if (_isSpeaking) {
      statusLabel = isHi ? 'बोलो • बोल रहे हैं' : 'Bolo • Speaking';
    } else if (_isListening) {
      statusLabel = isHi ? 'बोलो • सुन रहे हैं…' : 'Bolo • Listening';
    } else {
      statusLabel = isHi ? 'बोलो • सक्रिय' : 'Bolo • Active';
    }
    cb(
      active: _session,
      listening: _isListening,
      speaking: _isSpeaking,
      busy: _isProcessing,
      statusLabel: statusLabel,
      onEnd: _endVoice,
    );
  }

  void _startPulse() {
    if (!_pulseController.isAnimating) {
      _pulseController.repeat(reverse: true);
    }
  }

  void _stopPulse() {
    if (_pulseController.isAnimating) {
      _pulseController.stop();
    }
    _pulseController.reset();
  }

  @override
  void dispose() {
    _isDisposing = true;
    WidgetsBinding.instance.removeObserver(this);
    _stopPulse();
    _pulseController.dispose();
    _generation++;
    if (_session) {
      unawaited(_closeLiveVoiceResources());
      unawaited(_cancelNative());
    }
    VoiceService.instance.stopSpeaking();
    _textController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent + 180,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOut,
        );
      }
    });
  }

  List<Map<String, dynamic>> _buildHistoryPayload() {
    return _messages
        .skip(_messages.length > 6 ? _messages.length - 6 : 0)
        .map((m) {
      return {
        'role': m['sender'] == 'user' ? 'user' : 'assistant',
        'text': m['text'] ?? '',
      };
    }).toList();
  }

  List<Map<String, dynamic>> _buildVoiceHistoryPayload() {
    return _voiceHistory
        .skip(_voiceHistory.length > 24 ? _voiceHistory.length - 24 : 0)
        .toList();
  }

  List<Map<String, dynamic>> _cartSnapshotPayload(
      CustomerAppState state, bool isHi) {
    return state.cartItems
        .map((c) => {
              'product_id': c.product.id,
              if (c.selectedVariant != null) 'variant_id': c.selectedVariant!.id,
              'name': isHi ? c.product.nameHi : c.product.nameEn,
              'name_en': c.product.nameEn,
              'name_hi': c.product.nameHi,
              'unit': c.selectedVariant?.size ?? c.product.unit,
              'quantity': c.quantity,
              'price': c.effectiveUnitPrice,
              'store_id': c.product.storeId,
              'stock_quantity':
                  c.selectedVariant?.stockQuantity ?? c.product.stockQuantity,
            })
        .toList();
  }

  Future<Map<String, dynamic>?> _syncAuthenticatedCartIfLoggedIn(
    CustomerAppState state, {
    required String storeId,
  }) async {
    if ((state.authToken ?? '').trim().isEmpty || storeId.trim().isEmpty) {
      return null;
    }
    try {
      final res = await state.apiClient.syncCart(
        storeId: storeId,
        deliveryLatitude:
            state.hasConfirmedAddress ? state.selectedAddress.latitude : null,
        deliveryLongitude:
            state.hasConfirmedAddress ? state.selectedAddress.longitude : null,
        items: state.cartItems.map((c) => c.toJson()).toList(),
      );
      if (res.isSuccess && res.data != null) {
        return res.data;
      }
    } catch (_) {
      // Fall back cleanly to local CustomerAppState calculation when offline or mocked.
    }
    return null;
  }

  String _localized(TurnLanguage lang, String en, String hi, String mixed) =>
      switch (lang) {
        TurnLanguage.english => en,
        TurnLanguage.hindi => hi,
        TurnLanguage.hinglish => mixed,
      };

  String _revisedCartTotalText(
    CustomerAppState state,
    TurnLanguage lang, {
    Map<String, dynamic>? syncData,
  }) {
    if (state.cartItems.isEmpty) {
      return _localized(
        lang,
        'Your cart is now empty. Cart total is ₹0.00.',
        'अब आपका कार्ट खाली है। कुल बिल: ₹0.00।',
        'Ab aapka cart khali hai. Cart total ₹0.00 hai.',
      );
    }
    final syncedTotal = (syncData?['total_amount'] as num?)?.toDouble();
    final hasFee = syncData != null
        ? (syncData['delivery_fee'] != null &&
            syncData['is_serviceable'] == true &&
            syncedTotal != null)
        : state.hasValidCartDistance;
    final total = hasFee
        ? (syncedTotal ?? state.cartTotal)
        : state.cartSubtotal;
    final count = state.cartCount;
    if (hasFee) {
      return _localized(
        lang,
        'Revised cart total ($count item${count == 1 ? '' : 's'}): ₹${total.toStringAsFixed(2)}.',
        'अपडेटेड कार्ट कुल बिल ($count सामान): ₹${total.toStringAsFixed(2)}।',
        'Revised cart total ($count item${count == 1 ? '' : 's'}): ₹${total.toStringAsFixed(2)}.',
      );
    }
    return _localized(
      lang,
      'Revised cart subtotal ($count item${count == 1 ? '' : 's'}): ₹${total.toStringAsFixed(2)}.',
      'अपडेटेड कार्ट उप-योग ($count सामान): ₹${total.toStringAsFixed(2)}।',
      'Revised cart subtotal ($count item${count == 1 ? '' : 's'}): ₹${total.toStringAsFixed(2)}.',
    );
  }

  Future<void> _addSingleProductMap(
      Map<String, dynamic> p, int reqQty, bool isHi) async {
    final state = AppStateProvider.of(context);
    final pStoreId = (p['store_id'] ?? '').toString().trim();
    final stockQty = (p['stock_quantity'] as num?)?.toInt() ?? 0;
    final inStock = p['in_stock'] != false && stockQty > 0;
    if (pStoreId.isEmpty || !inStock) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isHi
                  ? '${p['name_hi'] ?? p['name_en'] ?? 'सामान'} अभी नजदीकी दुकान में स्टॉक में नहीं है।'
                  : '${p['name_en'] ?? 'Item'} is currently out of stock.',
            ),
            backgroundColor: GBColors.warning,
          ),
        );
      }
      return;
    }

    final pStoreName = (p['store_name'] ?? 'Nearby Store').toString();

    final prod = GBProduct(
      id: p['id'].toString(),
      storeId: pStoreId,
      nameEn: p['name_en']?.toString() ?? 'Item',
      nameHi: p['name_hi']?.toString() ?? (p['name_en']?.toString() ?? 'सामान'),
      category: 'Grocery',
      unit: p['unit']?.toString() ?? '1 unit',
      price: (p['price'] as num?)?.toDouble() ?? 0.0,
      mrp: (p['mrp'] as num?)?.toDouble() ??
          ((p['price'] as num?)?.toDouble() ?? 0.0),
      imageUrl: p['image_url']?.toString() ?? '',
      inStock: true,
      stockQuantity: stockQty,
    );
    final rawVar = p['variant'];
    final GBProductVariant? variant = rawVar is Map
        ? GBProductVariant.fromJson(Map<String, dynamic>.from(rawVar))
        : null;
    final storeLat = (p['store_latitude'] as num?)?.toDouble();
    final storeLng = (p['store_longitude'] as num?)?.toDouble();
    final beforeQty = variant != null
        ? state.getVariantQuantity(prod.id, variant.id)
        : state.getItemQuantity(prod.id);
    final effStock = variant != null ? variant.stockQuantity : stockQty;
    final addTimes = reqQty.clamp(1, effStock > 0 ? effStock : 1);
    for (int i = 0; i < addTimes; i++) {
      if (!state.addToCart(prod, pStoreName,
          storeLatitude: storeLat, storeLongitude: storeLng, variant: variant)) {
        break;
      }
    }
    final afterQty = variant != null
        ? state.getVariantQuantity(prod.id, variant.id)
        : state.getItemQuantity(prod.id);
    final actualAdded = afterQty - beforeQty;
    final verified = actualAdded > 0 && state.currentCartStoreId == pStoreId;
    if (verified) {
      _lastCartTargetKey = '${prod.id}__${variant?.id ?? 'base'}__';
      unawaited(_syncAuthenticatedCartIfLoggedIn(state, storeId: pStoreId));
    }

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            verified
                ? (isHi
                    ? '${prod.nameHi} ($actualAdded) कार्ट में जोड़ा गया'
                    : 'Added $actualAdded x ${prod.nameEn} to cart')
                : (isHi
                    ? '${prod.nameHi} की अधिकतम स्टॉक सीमा कार्ट में पहले से है।'
                    : 'Could not add more ${prod.nameEn} (stock limit reached).'),
          ),
          backgroundColor: verified ? GBColors.success : GBColors.warning,
        ),
      );
    }
  }

  _AssistantBusyState _inferTextBusyState(String cleanQuery) {
    final low = cleanQuery.toLowerCase();
    if (RegExp(r'\b(add|remove|delete|update|change|make it|clear cart|empty cart|hata|hatao|daal do|daalo)\b|जोड़|हटा|कर दो')
        .hasMatch(low)) {
      return _AssistantBusyState.updatingCart;
    }
    if (_isPureGreetingUtterance(cleanQuery) ||
        RegExp(r'^(hi|hello|hey|namaste|namaskar|hola|good morning|good evening|how are you|thanks|thank you|ok|okay|bye)[!.? ]*$|^(नमस्ते|नमस्कार|धन्यवाद|ठीक है)[!।? ]*$')
            .hasMatch(low) ||
        RegExp(r'\b(place( my| an)? order|confirm( my)? order|checkout|pay (now|via|with|by)|start payment)\b')
            .hasMatch(low)) {
      return _AssistantBusyState.thinking;
    }
    return _AssistantBusyState.searchingStores;
  }

  static const Set<String> _greetingTokens = {
    'hi', 'hii', 'hello', 'hey', 'helo', 'suno', 'suniye', 'sunno', 'sunna',
    'bolo', 'namaste', 'namaskar', 'pranam', 'good', 'morning', 'afternoon',
    'evening', 'thanks', 'thank', 'you', 'ok', 'okay', 'bye',
    'सुनो', 'सुनिए', 'बोलो', 'नमस्ते', 'नमस्कार', 'हेलो', 'हैलो', 'हाय',
    'प्रणाम', 'धन्यवाद', 'शुक्रिया', 'ठीक', 'है',
  };

  static const Set<String> _greetingFillers = {
    'ji', 'na', 'bhai', 'bhaiya', 'didi', 'sir', 'madam', 'haan', 'जी', 'ना', 'हाँ', 'हां',
  };

  bool _isPureGreetingUtterance(String text) {
    final clean = text
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\u0900-\u097f\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (clean.isEmpty) return false;
    final words = clean.split(' ').where((w) => w.isNotEmpty).toList();
    if (words.isEmpty || words.length > 3) return false;
    return words.any(_greetingTokens.contains) &&
        words.every((w) => _greetingTokens.contains(w) || _greetingFillers.contains(w));
  }

  bool _hasExplicitVoiceAddIntent(String text) {
    final low = text.toLowerCase();
    return RegExp(
      r'\b(add|put|daal|dal do|daal do|cart mein)\b|जोड़|डाल',
      caseSensitive: false,
    ).hasMatch(low);
  }

  bool _isPlaceOrderRequest(String text) {
    final low = text.toLowerCase();
    return RegExp(
      r'\b(place( my| an)? order|confirm( my)? order|order place|order confirm|order kar\s*do|order karo|order de\s*do|order book|complete checkout|checkout|start checkout|proceed to checkout)\b|ऑर्डर\s*(कर\s*दो|करो|दे\s*दो|दे|दें|बुक|कन्फर्म|लगा\s*दो|लगाओ|प्लेस)|चेकआउट\s*(कर\s*दो|करो)',
      caseSensitive: false,
    ).hasMatch(low);
  }

  bool _isDirectPaymentRequest(String text) {
    final low = text.toLowerCase();
    return RegExp(
      r'\b(pay now|start payment|make payment|complete payment|pay via|pay with|pay by|payment kar\s*do|payment karo)\b|पेमेंट\s*(कर\s*दो|करो)|भुगतान\s*(कर\s*दो|करो)',
      caseSensitive: false,
    ).hasMatch(low);
  }

  String _openCartRefusalReply(TurnLanguage lang) => _localized(
        lang,
        "I can add everything to your cart, but I can't confirm final orders or payments. Please tap Open Cart below to review and place your order.",
        "मैं सामान आपके cart में जोड़ सकता हूँ, लेकिन final order या payment मैं confirm नहीं कर सकता। कृपया नीचे Open Cart दबाकर अपना order review और confirm कर लें।",
        "मैं सामान आपके cart में जोड़ सकता हूँ, लेकिन final order या payment मैं confirm नहीं कर सकता। कृपया नीचे Open Cart दबाकर अपना order review और confirm कर लें।",
      );

  bool _isTrackOrderRequest(String text) {
    final low = text.toLowerCase();
    return RegExp(
      r'\b(track( my)? order|order status|where is my order|my orders?|delivery status)\b|ऑर्डर कहाँ|ऑर्डर ट्रैक|मेरा ऑर्डर',
      caseSensitive: false,
    ).hasMatch(low);
  }

  bool _isFindStoresRequest(String text) {
    final low = text.toLowerCase();
    return RegExp(
      r'\b(nearby stores?|stores? near|shops? near|find stores?)\b|पास की दुकान|नज़दीकी दुकान',
      caseSensitive: false,
    ).hasMatch(low);
  }

  bool _isMonthlyRationRequest(String text) {
    final low = text.toLowerCase();
    return RegExp(
      r'\b(monthly grocery|monthly ration|ration list|rashan)\b|मासिक राशन',
      caseSensitive: false,
    ).hasMatch(low);
  }

  bool _isRecommendRequest(String text) {
    final low = text.toLowerCase();
    return RegExp(
      r'\b(recommend|suggestions?|suggest|popular items?)\b|सुझाव|अच्छा सामान',
      caseSensitive: false,
    ).hasMatch(low) && !RegExp(r'\b(add|remove|update)\b', caseSensitive: false).hasMatch(low);
  }

  String _orderNotAllowedReply(TurnLanguage lang) => _localized(
        lang,
        'I can’t place an order.',
        'मैं ऑर्डर नहीं दे सकता।',
        'Main order place nahi kar sakta.',
      );

  Future<void> _handleUserMessage(String query) async {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty) return;
    if (_session) _endVoice();
    if (_isProcessing) return;

    final state = AppStateProvider.of(context);
    final detectedLang = turnLanguage(cleanQuery, null);
    final isHi = detectedLang != TurnLanguage.english || state.isHindi;

    setState(() {
      _messages.add({
        'sender': 'user',
        'text': cleanQuery,
        'type': 'text',
        'time': DateTime.now(),
      });
      _voiceHistory.add({'role': 'user', 'text': cleanQuery});
      _textController.clear();
      _voiceErrorHint = '';
      _busyState = _inferTextBusyState(cleanQuery);
    });
    _scrollToBottom();

    if (_isDirectPaymentRequest(cleanQuery) || _isPlaceOrderRequest(cleanQuery)) {
      final refusal = _openCartRefusalReply(detectedLang);
      _voiceHistory.add({'role': 'assistant', 'text': refusal});
      setState(() {
        _busyState = _AssistantBusyState.idle;
        _messages.add({
          'sender': 'assistant',
          'text': refusal,
          'type': 'open_cart',
          'intent': 'CANNOT_PLACE_ORDER',
          'time': DateTime.now(),
        });
      });
      _scrollToBottom();
      if (widget.active && _voiceOutputEnabled) {
        VoiceService.instance.speak(refusal, isHindi: detectedLang != TurnLanguage.english);
      }
      return;
    }

    if (_isTrackOrderRequest(cleanQuery)) {
      setState(() => _busyState = _AssistantBusyState.idle);
      await _handleTrackOrderAction(0, detectedLang, spokenMode: false);
      return;
    }

    if (_isFindStoresRequest(cleanQuery)) {
      setState(() => _busyState = _AssistantBusyState.idle);
      await _handleFindStoresAction(0, detectedLang, spokenMode: false);
      return;
    }

    if (_isMonthlyRationRequest(cleanQuery)) {
      setState(() => _busyState = _AssistantBusyState.idle);
      await _handleMonthlyRationAction(0, detectedLang, spokenMode: false);
      return;
    }

    if (_isRecommendRequest(cleanQuery)) {
      setState(() => _busyState = _AssistantBusyState.idle);
      await _handleRecommendProductsAction(0, detectedLang, spokenMode: false);
      return;
    }

    final cartSnapshot = _cartSnapshotPayload(state, isHi);

    final res = await state.apiClient.querySmartAssistant(
      query: cleanQuery,
      storeId: state.currentCartStoreId,
      preferredLanguage: detectedLang == TurnLanguage.hindi
          ? 'hi'
          : (detectedLang == TurnLanguage.english ? 'en' : 'auto'),
      latitude:
          state.hasConfirmedAddress ? state.selectedAddress.latitude : null,
      longitude:
          state.hasConfirmedAddress ? state.selectedAddress.longitude : null,
      history: _buildVoiceHistoryPayload().isNotEmpty
          ? _buildVoiceHistoryPayload()
          : _buildHistoryPayload(),
      cartItems: cartSnapshot,
    );

    if (!mounted) return;

    if (!res.isSuccess && res.statusCode == 429) {
      _applyLimitReachedState(res.data);
      return;
    }
    if (res.isSuccess && res.data != null) {
      // handled below
    } else {
      await _handleTypedCatalogFallback(cleanQuery, detectedLang, state);
      return;
    }

    final loc = GBLocalizations.of(context);
    final data = res.data!;
    final intent = (data['intent']?.toString() ?? 'GENERAL_HELP').toUpperCase();
    final replyText = (data['reply']?.toString() ??
            (isHi
                ? data['reply_hi']?.toString()
                : data['reply_en']?.toString()) ??
            '')
        .trim();
    final rawItems =
        (data['items'] as List? ?? []).cast<Map<String, dynamic>>();
    final candidates = (data['candidate_products'] as List? ?? [])
        .cast<Map<String, dynamic>>();
    final matchedProdMap = data['matched_product'] as Map<String, dynamic>?;
    final singleQty = (data['quantity'] as num?)?.toInt() ?? 1;

    final List<Map<String, dynamic>> addedItemsSummary = [];
    String displayMessage = replyText;
    String cardType = 'text';

    if (intent == 'ADD_TO_CART') {
      final List<Map<String, dynamic>> itemsToProcess = rawItems.isNotEmpty
          ? rawItems
          : (matchedProdMap != null
              ? [
                  {'product': matchedProdMap, 'quantity': singleQty}
                ]
              : <Map<String, dynamic>>[]);

      final List<String> skippedReasons = [];

      for (final entry in itemsToProcess) {
        final p = (entry['product'] as Map?)?.cast<String, dynamic>();
        if (p == null) continue;
        final pName =
            (isHi ? (p['name_hi'] ?? p['name_en']) : (p['name_en'] ?? 'Item'))
                .toString();
        final pStoreId = (p['store_id'] ?? '').toString().trim();
        final stockQty = (p['stock_quantity'] as num?)?.toInt() ?? 0;
        final inStock = p['in_stock'] != false && stockQty > 0;

        if (pStoreId.isEmpty || !inStock) {
          skippedReasons.add(
            isHi
                ? '$pName अभी स्टॉक में नहीं है'
                : '$pName is currently out of stock',
          );
          continue;
        }

        final pStoreName = (p['store_name'] ?? 'Nearby Store').toString();

        final reqQty =
            ((entry['quantity'] as num?)?.toInt() ?? 1).clamp(1, stockQty);
        final prod = GBProduct(
          id: p['id'].toString(),
          storeId: pStoreId,
          nameEn: p['name_en']?.toString() ?? 'Item',
          nameHi:
              p['name_hi']?.toString() ?? (p['name_en']?.toString() ?? 'सामान'),
          category: p['category']?.toString() ?? 'Grocery',
          subcategory: p['subcategory']?.toString(),
          brand: p['brand']?.toString(),
          unit: p['unit']?.toString() ?? '1 unit',
          price: (p['price'] as num?)?.toDouble() ?? 0.0,
          mrp: (p['mrp'] as num?)?.toDouble() ??
              ((p['price'] as num?)?.toDouble() ?? 0.0),
          imageUrl: p['image_url']?.toString() ?? '',
          inStock: true,
          stockQuantity: stockQty,
        );

        final storeLat = (p['store_latitude'] as num?)?.toDouble();
        final storeLng = (p['store_longitude'] as num?)?.toDouble();
        final int beforeQty = state.getItemQuantity(prod.id);
        for (int i = 0; i < reqQty; i++) {
          if (!state.addToCart(prod, pStoreName,
              storeLatitude: storeLat, storeLongitude: storeLng)) {
            break;
          }
        }
        final int afterQty = state.getItemQuantity(prod.id);
        final int actualAdded = afterQty - beforeQty;

        if (actualAdded > 0 && state.currentCartStoreId == pStoreId) {
          addedItemsSummary.add({
            'cart_key': '${prod.id}__base__',
            'name': isHi ? prod.nameHi : prod.nameEn,
            'qty': actualAdded,
            'total_in_cart': afterQty,
            'unit': prod.unit,
            'price': prod.price,
            'store_name': pStoreName,
          });
          if (actualAdded < reqQty) {
            skippedReasons.add(
              isHi
                  ? '$pName की केवल $stockQty इकाई स्टॉक में है (कुल कार्ट: $afterQty)'
                  : '$pName capped at available stock ($afterQty in cart)',
            );
          }
        } else {
          skippedReasons.add(
            isHi
                ? '$pName कार्ट में नहीं जुड़ पाया (स्टॉक खत्म या दूसरी दुकान का सामान)'
                : 'Could not add $pName (stock limit reached)',
          );
        }
      }

      if (addedItemsSummary.isNotEmpty) {
        cardType = 'added_items';
        final firstAddedKey = addedItemsSummary.first['cart_key']?.toString();
        if (firstAddedKey != null && firstAddedKey.isNotEmpty) {
          _lastCartTargetKey = firstAddedKey;
        }
        final synced = state.currentCartStoreId != null
            ? await _syncAuthenticatedCartIfLoggedIn(
                state,
                storeId: state.currentCartStoreId!,
              )
            : null;
        if (!mounted) return;
        final verifiedList = addedItemsSummary
            .map((a) => '${a['qty']} x ${a['name']} (${a['unit']})')
            .join(', ');
        final totalSuffix = _revisedCartTotalText(
          state,
          isHi ? TurnLanguage.hindi : TurnLanguage.english,
          syncData: synced,
        );
        displayMessage = isHi
            ? 'कार्ट में जोड़ा गया: $verifiedList। $totalSuffix'
            : 'Added to cart: $verifiedList. $totalSuffix';
        if (skippedReasons.isNotEmpty) {
          displayMessage = '$displayMessage\n${skippedReasons.join('. ')}';
        }
      } else {
        cardType = 'text';
        displayMessage = skippedReasons.isNotEmpty
            ? skippedReasons.join('. ')
            : (isHi
                ? 'कार्ट में कोई सामान नहीं जुड़ पाया। कृपया जो सामान स्टॉक में है वह चुनें।'
                : 'No items were added to your cart. Please choose an available item.');
      }
    } else if (intent == 'UPDATE_QUANTITY') {
      final firstEntry = rawItems.isNotEmpty
          ? rawItems.first
          : (matchedProdMap != null
              ? {'product': matchedProdMap, 'quantity': singleQty}
              : null);
      final targetMap = (firstEntry?['product'] as Map?)?.cast<String, dynamic>() ??
          matchedProdMap;
      final desiredQty =
          (firstEntry?['quantity'] as num?)?.toInt() ?? singleQty;
      final targetId = targetMap?['id']?.toString() ?? '';
      final targetName =
          (targetMap?['name_en'] ?? '').toString().toLowerCase();
      final matchInCart = state.cartItems.cast<GBCartItem?>().firstWhere(
            (c) =>
                (targetId.isNotEmpty && c?.product.id == targetId) ||
                (targetName.isNotEmpty &&
                    (c?.product.nameEn.toLowerCase().contains(targetName) ??
                        false)),
            orElse: () =>
                state.cartItems.length == 1 ? state.cartItems.first : null,
          );
      if (matchInCart != null && desiredQty >= 1) {
        final effStock = matchInCart.selectedVariant?.stockQuantity ??
            matchInCart.product.stockQuantity;
        final storeId = state.currentCartStoreId ?? matchInCart.product.storeId;
        final name = isHi ? matchInCart.product.nameHi : matchInCart.product.nameEn;
        if (desiredQty > effStock) {
          displayMessage = isHi
              ? '$name के केवल $effStock पैक स्टॉक में उपलब्ध हैं।'
              : 'Only $effStock pack(s) of $name are available in stock.';
        } else {
          final prevQty = matchInCart.quantity;
          while (matchInCart.quantity < desiredQty) {
            final before = matchInCart.quantity;
            state.incrementItem(matchInCart.uniqueKey);
            if (matchInCart.quantity == before) break;
          }
          while (matchInCart.quantity > desiredQty) {
            final before = matchInCart.quantity;
            state.decrementItem(matchInCart.uniqueKey);
            if (state.getItemQuantity(matchInCart.product.id) == 0 ||
                matchInCart.quantity == before) {
              break;
            }
          }
          _lastCartTargetKey = matchInCart.uniqueKey;
          final synced =
              await _syncAuthenticatedCartIfLoggedIn(state, storeId: storeId);
          if (!mounted) return;
          final totalSuffix = _revisedCartTotalText(
            state,
            isHi ? TurnLanguage.hindi : TurnLanguage.english,
            syncData: synced,
          );
          displayMessage = isHi
              ? '$name की मात्रा $prevQty से बदलकर ${matchInCart.quantity} कर दी गई है। $totalSuffix'
              : 'Updated $name from $prevQty to ${matchInCart.quantity} pack(s). $totalSuffix';
        }
      }
    } else if (intent == 'REMOVE_FROM_CART' &&
        (matchedProdMap != null || rawItems.isNotEmpty)) {
      final firstTarget = matchedProdMap ??
          (rawItems.first['product'] as Map?)?.cast<String, dynamic>();
      final targetId = firstTarget?['id']?.toString() ?? '';
      final targetName =
          (firstTarget?['name_en'] ?? '').toString().toLowerCase();
      final matchInCart = state.cartItems.cast<GBCartItem?>().firstWhere(
            (c) =>
                (targetId.isNotEmpty && c?.product.id == targetId) ||
                (targetName.isNotEmpty &&
                    (c?.product.nameEn.toLowerCase().contains(targetName) ??
                        false)),
            orElse: () => null,
          );
      if (matchInCart != null) {
        final prevStoreId =
            state.currentCartStoreId ?? matchInCart.product.storeId;
        final removedName =
            isHi ? matchInCart.product.nameHi : matchInCart.product.nameEn;
        final count = matchInCart.quantity;
        for (int i = 0; i < count; i++) {
          state.decrementItem(matchInCart.uniqueKey);
        }
        if (_lastCartTargetKey == matchInCart.uniqueKey) {
          _lastCartTargetKey = null;
        }
        final synced = await _syncAuthenticatedCartIfLoggedIn(
          state,
          storeId: prevStoreId,
        );
        if (!mounted) return;
        final totalSuffix = _revisedCartTotalText(
          state,
          isHi ? TurnLanguage.hindi : TurnLanguage.english,
          syncData: synced,
        );
        displayMessage = isHi
            ? '$removedName कार्ट से हटा दिया गया है। $totalSuffix'
            : 'Removed $removedName from your cart. $totalSuffix';
      }
    } else if (intent == 'CLEAR_CART') {
      final prevStoreId = state.currentCartStoreId;
      state.clearCart();
      _lastCartTargetKey = null;
      if (prevStoreId != null && prevStoreId.isNotEmpty) {
        await _syncAuthenticatedCartIfLoggedIn(state, storeId: prevStoreId);
        if (!mounted) return;
      }
    } else if (intent == 'SHOW_CART') {
      cardType = 'cart_summary';
    } else if (intent == 'UNAVAILABLE_ITEM') {
      cardType = candidates.isNotEmpty ? 'candidates' : 'text';
      displayMessage = replyText.isNotEmpty
          ? replyText
          : loc.tr('product_unavailable_exact');
    } else if ((intent == 'NEEDS_CLARIFICATION' || intent == 'SEARCH') &&
        candidates.isNotEmpty) {
      cardType = 'candidates';
    } else if (intent == 'CANNOT_PLACE_ORDER') {
      cardType = 'text';
      displayMessage = _orderNotAllowedReply(turnLanguage(cleanQuery, null));
    } else if (intent == 'REDIRECT_SUPPORT') {
      cardType = 'redirect_support';
    }

    setState(() {
      _busyState = _AssistantBusyState.idle;
      _voiceHistory.add({'role': 'assistant', 'text': displayMessage});
      _messages.add({
        'sender': 'assistant',
        'text': displayMessage,
        'type': cardType,
        'intent': intent,
        if (addedItemsSummary.isNotEmpty) 'added_items': addedItemsSummary,
        if (candidates.isNotEmpty) 'candidates': candidates,
        'time': DateTime.now(),
      });
    });
    _scrollToBottom();
    if (widget.active && _voiceOutputEnabled && displayMessage.isNotEmpty) {
      VoiceService.instance.speak(
        displayMessage,
        isHindi: isHi,
        voiceGender: state.preferredVoice,
      );
    }
  }

  bool _current(int id) => mounted && id == _generation && _session;

  Future<void> _closeLiveVoiceResources() async {
    _usingLiveAudio = false;
    _usingVadCapture = false;
    _vadSendingTurn = false;
    _fillerPlaying = false;
    _turnFillerPlayed = false;
    _vad.reset();
    _liveRms = 0.0;
    try {
      await _micStreamSub?.cancel();
    } catch (_) {}
    _micStreamSub = null;
    try {
      await _liveWsSub?.cancel();
    } catch (_) {}
    _liveWsSub = null;
    try {
      _liveWs?.add(jsonEncode({'type': 'end'}));
      await _liveWs?.close();
    } catch (_) {}
    _liveWs = null;
    if (_liveAudioStarted) {
      _liveAudioStarted = false;
      try {
        await _boloLiveChannel
            .invokeMethod<void>('stopLiveAudio')
            .timeout(const Duration(milliseconds: 500));
      } catch (_) {}
    }
  }

  void _endVoice({String hint = ''}) {
    ++_generation;
    if (_session || _liveAudioStarted) {
      unawaited(_closeLiveVoiceResources());
      unawaited(_cancelNative());
      unawaited(VoiceService.instance.stopSpeaking());
    }
    _liveUserBuf.clear();
    _liveAssistantBuf.clear();
    _voiceHistory.clear();
    _focusedMatches = const [];
    _stopPulse();
    setState(() {
      _busyState = _AssistantBusyState.idle;
      _session = _isSpeaking = _isListening = _isPaused = _usingLiveAudio = _usingVadCapture = false;
      _liveRms = 0.0;
      _liveCaption = '';
      _voiceErrorHint = hint;
    });
    _emitVoiceSessionState();
  }

  Future<bool> _ensureMicPermissionGracefully(bool isHi) async {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return true;
    try {
      final has = await _boloLiveChannel
          .invokeMethod<bool>('hasMicPermission')
          .timeout(const Duration(seconds: 2));
      if (has == true) return true;
      final req = await _boloLiveChannel
          .invokeMethod<bool>('requestMicPermission')
          .timeout(const Duration(seconds: 15));
      if (req == true) return true;
      if (mounted) {
        setState(() {
          _showTextComposer = true;
          _voiceErrorHint = VoiceService.formatFriendlySpeechError('permission', isHi: isHi);
        });
      }
      return false;
    } on MissingPluginException {
      return true;
    } catch (_) {
      return true;
    }
  }

  Future<bool> _startSilentVadSession(int id) async {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return false;
    final state = AppStateProvider.of(context);
    if ((state.authToken ?? '').trim().isEmpty) return false;
    final caps = state.boloUsage;
    if (caps != null && caps['limit_reached'] == true) {
      _applyLimitReachedState(caps);
      return true;
    }
    try {
      await _boloLiveChannel
          .invokeMapMethod<String, dynamic>('startLiveAudio')
          .timeout(const Duration(seconds: 2));
      _liveAudioStarted = true;
      if (!_current(id)) {
        await _closeLiveVoiceResources();
        return false;
      }
      _usingVadCapture = true;
      _vad.reset(keepNoiseFloor: false);
      _micStreamSub = _boloMicEventChannel.receiveBroadcastStream().listen((raw) {
        if (!_current(id) || !_usingVadCapture) return;
        if (_isSpeaking || _vadSendingTurn || _isMuted || _isPaused || _isProcessing) {
          return;
        }
        if (raw is! Map) return;
        final pcm = raw['pcm'];
        final rms = (raw['rms'] as num?)?.toDouble() ?? 0.0;
        if (mounted) setState(() => _liveRms = rms);
        if (pcm is! Uint8List || pcm.isEmpty) return;

        final ev = _vad.addFrame(pcm, rms, frameMs: 100);
        if (ev == BoloVadEvent.speechStart && mounted) {
          setState(() {
            _liveCaption = state.isHindi || state.boloLanguage == 'hi'
                ? 'सुन रहे हैं…'
                : 'Hearing you…';
          });
        } else if (ev == BoloVadEvent.silenceTimeout && mounted) {
          _stopPulse();
          setState(() {
            _isPaused = true;
            _isListening = false;
            _liveRms = 0.0;
            _liveCaption = state.isHindi || state.boloLanguage == 'hi'
                ? '${_silenceTimeoutSec}s चुप्पी के बाद रुका — जारी रखने के लिए टैप करें'
                : 'Paused after ${_silenceTimeoutSec}s silence — tap orb to resume';
          });
          _emitVoiceSessionState();
        } else if (ev == BoloVadEvent.utteranceReady) {
          final utt = _vad.takeWavAndReset();
          debugPrint('[BoloDiag] vad=utteranceReady wavBytes=${utt.wavBytes.length} secs=${utt.activeSeconds} peakRms=${utt.peakRms.toStringAsFixed(3)} floor=${_vad.currentNoiseFloor.toStringAsFixed(3)} thresh=${_vad.currentThreshold.toStringAsFixed(3)}');
          unawaited(_submitVadUtterance(id, utt.wavBytes, utt.activeSeconds, utt.peakRms));
        }
      });
      return true;
    } on PlatformException catch (e) {
      await _closeLiveVoiceResources();
      if (e.code == 'permission' && mounted) {
        final isHi = state.isHindi || state.boloLanguage == 'hi';
        setState(() {
          _showTextComposer = true;
          _voiceErrorHint = VoiceService.formatFriendlySpeechError('permission', isHi: isHi);
        });
      }
      return false;
    } on MissingPluginException {
      await _closeLiveVoiceResources();
      return false;
    } catch (_) {
      await _closeLiveVoiceResources();
      return false;
    }
  }

  Future<void> _submitVadUtterance(
      int id, Uint8List wavBytes, int activeSeconds, double peakRms) async {
    if (!_current(id) || _vadSendingTurn) return;
    _vadSendingTurn = true;
    _turnFillerPlayed = false;
    _fillerPlaying = false;
    final vadWatch = Stopwatch()..start();
    final state = AppStateProvider.of(context);
    final isHi = state.isHindi || state.boloLanguage == 'hi';
    if (mounted) {
      setState(() {
        _isListening = false;
        _busyState = _AssistantBusyState.thinking;
        _liveRms = 0.0;
        _liveCaption = '';
      });
      _emitVoiceSessionState();
    }
    try {
      final hint = state.boloLanguage == 'auto' ? null : state.boloLanguage;
      final prefLang = _effectiveConversationLang(state);
      final voiceGender = state.preferredVoice;
      final history = _buildVoiceHistoryPayload();
      final cartSnapshot = _cartSnapshotPayload(state, state.isHindi);
      final searchSnapshot = _search.toContextJson(_focusedMatches);

      _lastTurnStartAt = DateTime.now();
      _lastTurnWavBytes = wavBytes.length;
      _lastTurnDurationSec = activeSeconds;
      _lastTurnSttMs = 0;
      _lastTurnLlmMs = 0;
      _lastTurnR1Ms = 0;
      _lastTurnDbToolMs = 0;
      _lastTurnR2Ms = 0;
      _lastTurnTools = '';
      _lastTurnTranscript = '';
      _lastTurnLlmProvider = '';
      _lastTurnLlmModel = '';

      final uploadStartMs = vadWatch.elapsedMilliseconds;
      int httpHeadersMs = -1;
      int firstSseMs = -1;
      int fillerPlayMs = -1;
      int audioBytesDoneMs = -1;
      int playerPrepareMs = -1;
      int playbackStartMs = -1;
      bool keepAliveReused = false;
      bool fillerEventEmitted = false;
      int errStatus = 0;
      Map<String, dynamic>? limitInfoErr;
      Map<String, dynamic>? audioEv;
      Map<String, dynamic>? finalEv;
      String spoken = '';
      String? detLangStr;

      await for (final ev in state.apiClient.streamAssistantVoiceTurn(
        audioBytes: wavBytes,
        preferredLanguage: prefLang,
        preferredVoice: voiceGender,
        languageHint: hint,
        voiceSeconds: activeSeconds,
        latitude: state.hasConfirmedAddress ? state.selectedAddress.latitude : null,
        longitude: state.hasConfirmedAddress ? state.selectedAddress.longitude : null,
        history: history,
        cartItems: cartSnapshot.isNotEmpty ? cartSnapshot : null,
        activeSearch: searchSnapshot,
        sessionState: _boloSessionState,
      )) {
        if (!_current(id)) return;
        final evType = ev['type']?.toString() ?? '';
        if (evType == '_http_meta') {
          httpHeadersMs = (ev['httpHeadersMs'] as num?)?.toInt() ?? -1;
          keepAliveReused = ev['keepAliveReused'] == true;
        } else if (evType == '_first_sse') {
          firstSseMs = (ev['firstSseMs'] as num?)?.toInt() ?? -1;
        } else if (evType == 'transcript') {
          spoken = (ev['text']?.toString() ?? '').trim();
          detLangStr = state.boloLanguage == 'hi'
              ? 'hi'
              : (state.boloLanguage == 'en'
                  ? 'en'
                  : ev['detected_language']?.toString());
          _lastTurnTranscript = spoken;
          _lastTurnSttMs = (ev['stt_ms'] as num?)?.toInt() ?? 0;
          debugPrint(
            '[BoloDiag] voice-turn stt_ms=$_lastTurnSttMs wav_bytes=${wavBytes.length} '
            'duration_sec=$activeSeconds peakRms=${peakRms.toStringAsFixed(3)} '
            'lang=${detLangStr ?? "auto"} text="$spoken"',
          );
        } else if (evType == 'status' && ev['status'] == 'searching') {
          fillerEventEmitted = true;
          if (!_turnFillerPlayed && _voiceOutputEnabled && !_isMuted) {
            _turnFillerPlayed = true;
            fillerPlayMs = vadWatch.elapsedMilliseconds;
            final fLang = detLangStr == 'en'
                ? TurnLanguage.english
                : (detLangStr == 'hi' || detLangStr == 'hinglish'
                    ? TurnLanguage.hindi
                    : (isHi ? TurnLanguage.hindi : TurnLanguage.english));
            unawaited(_playSearchFillerIfAvailable(id, fLang));
          }
        } else if (evType == 'audio') {
          audioEv = ev;
          audioBytesDoneMs = vadWatch.elapsedMilliseconds;
          if (_fillerPlaying) {
            _fillerPlaying = false;
            await _boloLiveChannel.invokeMethod<void>('stopMp3').catchError((_) {});
          }
        } else if (evType == 'final') {
          finalEv = ev;
        } else if (evType == 'error') {
          errStatus = (ev['statusCode'] as num?)?.toInt() ?? 500;
          if (ev['limit_info'] is Map) {
            limitInfoErr = Map<String, dynamic>.from(ev['limit_info'] as Map);
          }
        }
      }

      if (!_current(id)) return;
      if (_fillerPlaying) {
        _fillerPlaying = false;
        await _boloLiveChannel.invokeMethod<void>('stopMp3').catchError((_) {});
      }

      if (finalEv == null) {
        if (errStatus == 429) {
          _applyLimitReachedState(limitInfoErr);
          return;
        }
        if (errStatus == 404 || errStatus == 405) {
          // Safe fallback only if backend revision doesn't expose /voice-turn/stream yet.
          debugPrint('[BoloDiag] voice-turn/stream unavailable ($errStatus); keeping VAD alive.');
        }
        if (mounted) {
          setState(() {
            _busyState = _AssistantBusyState.idle;
            _isListening = true;
            _liveCaption = errStatus == 503
                ? (isHi
                    ? 'आवाज़ सेवा अभी व्यस्त है — दोबारा बोलें या लिखें'
                    : 'Voice service busy — speak again or type')
                : (isHi
                    ? 'नेटवर्क कमजोर है — दोबारा बोलें या लिखें'
                    : 'Weak signal — speak again or type');
            _showTextComposer = true;
          });
          _emitVoiceSessionState();
        }
        _vad.reset();
        _startPulse();
        return;
      }

      if (finalEv['empty_transcript'] == true || spoken.isEmpty) {
        _consecutiveBlankTurns++;
        debugPrint('[BoloDiag] voice-turn empty text count=$_consecutiveBlankTurns');
        if (_consecutiveBlankTurns >= 2) {
          _consecutiveBlankTurns = 0;
          _stopPulse();
          if (mounted) {
            setState(() {
              _busyState = _AssistantBusyState.idle;
              _isListening = false;
              _isPaused = true;
              _liveCaption = '';
            });
            _emitVoiceSessionState();
          }
          _vad.reset();
          return;
        }
        final nudge = isHi ? 'एक बार फिर बोलिए?' : 'Could you say that once more?';
        if (mounted) {
          setState(() {
            _busyState = _AssistantBusyState.idle;
            _isListening = true;
            _liveCaption = nudge;
          });
          _emitVoiceSessionState();
        }
        unawaited(_continueVoiceWithReply(
          id,
          nudge,
          isHi ? TurnLanguage.hindi : TurnLanguage.english,
          addBubble: false,
        ));
        return;
      }

      _consecutiveBlankTurns = 0;
      unawaited(_touchBoloActivity());
      if (finalEv['session_state'] is Map) {
        _boloSessionState = Map<String, dynamic>.from(finalEv['session_state'] as Map);
      }

      final wf = finalEv['waterfall'] is Map
          ? Map<String, dynamic>.from(finalEv['waterfall'] as Map)
          : const <String, dynamic>{};
      final backendLang = finalEv['detected_language']?.toString() ?? detLangStr;
      final effLang = state.boloLanguage == 'hi'
          ? TurnLanguage.hindi
          : (state.boloLanguage == 'en'
              ? TurnLanguage.english
              : switch (backendLang) {
                  'hi' => TurnLanguage.hindi,
                  'hinglish' => TurnLanguage.hinglish,
                  'en' => TurnLanguage.english,
                  _ => (isHi ? TurnLanguage.hindi : TurnLanguage.english),
                });
      _selectedLocaleId = effLang == TurnLanguage.english ? 'en_IN' : 'hi_IN';
      _voiceHistory.add({'role': 'user', 'text': spoken});

      if (finalEv['ui_events'] is List) {
        for (final rawEv in (finalEv['ui_events'] as List)) {
          if (rawEv is Map) {
            await _applyLiveUiEvent(Map<String, dynamic>.from(rawEv));
          }
        }
        if (!_current(id)) return;
      }

      final action = finalEv['action']?.toString() ?? 'conversation';
      final replyText = (finalEv['reply']?.toString() ?? '').trim();
      final isOpenCartRefusal = action == 'open_cart' || action == 'navigate_checkout';
      if (isOpenCartRefusal &&
          !(finalEv['ui_events'] is List && (finalEv['ui_events'] as List).isNotEmpty)) {
        await _applyLiveUiEvent({'type': 'open_cart'});
      }
      if (replyText.isNotEmpty) {
        _voiceHistory.add({'role': 'assistant', 'text': replyText});
      }
      if (mounted) {
        setState(() {
          _busyState = _AssistantBusyState.idle;
          _isSpeaking = _voiceOutputEnabled && !_isMuted && replyText.isNotEmpty;
          _liveCaption = replyText;
        });
        _emitVoiceSessionState();
      }

      // Play inline SSE Sarvam MP3 directly (no extra /ai/speak round-trip).
      _lastTurnR1Ms = (wf['llm_r1_ms'] as num?)?.toInt() ?? (finalEv['gemini_r1_ms'] as num?)?.toInt() ?? 0;
      _lastTurnDbToolMs = (wf['db_tool_ms'] as num?)?.toInt() ?? (finalEv['db_tool_ms'] as num?)?.toInt() ?? 0;
      _lastTurnR2Ms = (wf['llm_r2_ms'] as num?)?.toInt() ?? (finalEv['gemini_r2_ms'] as num?)?.toInt() ?? 0;
      _lastTurnTools = finalEv['tool_names'] is List ? (finalEv['tool_names'] as List).join(',') : '';
      _lastTurnLlmProvider = finalEv['ai_provider']?.toString() ?? '';
      _lastTurnLlmModel = finalEv['llm_model']?.toString() ?? '';

      final b64Audio = audioEv?['audio_b64']?.toString() ?? '';
      final engine = audioEv?['engine']?.toString() ?? 'device_tts';
      final speaker = audioEv?['voice']?.toString() ?? voiceGender;
      final ttsMs = (audioEv?['tts_ms'] as num?)?.toInt() ?? (wf['tts_ms'] as num?)?.toInt() ?? 0;
      final ttsChars = (audioEv?['chars'] as num?)?.toInt() ?? replyText.length;
      final costInr = (audioEv?['cost_inr'] as num?)?.toDouble() ?? 0.0;
      final mp3BytesLen = (audioEv?['mp3_bytes'] as num?)?.toInt() ?? 0;
      final cacheHit = audioEv?['cache_hit'] == true || wf['cache_hit'] == true;
      final fastLane = finalEv['fast_lane'] == true || wf['fast_lane'] == true;
      final fallbackR = audioEv?['fallback_reason']?.toString() ?? '';
      var playedNeural = false;

      if (_voiceOutputEnabled && !_isMuted && replyText.isNotEmpty) {
        if (audioEv?['available'] == true && b64Audio.isNotEmpty) {
          try {
            final mp3 = base64Decode(b64Audio);
            if (mp3.length > 44) {
              playbackStartMs = vadWatch.elapsedMilliseconds;
              final playFut = _boloLiveChannel
                  .invokeMethod<bool>('playMp3Bytes', {'mp3': mp3})
                  .timeout(const Duration(seconds: 30));
              await Future<void>.delayed(const Duration(milliseconds: 60));
              final prep = await _boloLiveChannel
                  .invokeMethod<int>('getLastMp3PrepareMs')
                  .catchError((_) => -1);
              playerPrepareMs = prep ?? -1;
              debugPrint(
                '[BoloWaterfall] vad_end_ms=0 wav_bytes=${wavBytes.length} upload_start_ms=$uploadStartMs '
                'http_headers_ms=$httpHeadersMs first_sse_ms=$firstSseMs filler_play_ms=$fillerPlayMs '
                'audio_bytes_done_ms=$audioBytesDoneMs player_prepare_ms=$playerPrepareMs '
                'playback_start_ms=$playbackStartMs total_user_wait_ms=$playbackStartMs '
                'keep_alive_reused=$keepAliveReused fast_lane=$fastLane cache_hit=$cacheHit '
                'filler_event_emitted=$fillerEventEmitted '
                'server_auth_quota_ms=${wf['auth_quota_ms'] ?? -1} server_stt_ms=$_lastTurnSttMs '
                'server_r1_ms=$_lastTurnR1Ms server_db_tool_ms=$_lastTurnDbToolMs server_r2_ms=$_lastTurnR2Ms '
                'server_tts_ms=$ttsMs server_total_ms=${wf['total_server_ms'] ?? -1} '
                'tools="$_lastTurnTools" provider=$_lastTurnLlmProvider model=$_lastTurnLlmModel '
                'tts_provider=$engine tts_speaker=$speaker tts_chars=$ttsChars '
                'cost_inr=${costInr.toStringAsFixed(4)} mp3_bytes=${mp3.length} '
                'fallback=$fallbackR query="$spoken" reply="$replyText"',
              );
              final ok = await playFut;
              playedNeural = ok == true;
            }
          } catch (e) {
            debugPrint('[BoloDiag] inline mp3 playback err=$e');
          }
        }
        if (!_current(id)) return;
        if (!playedNeural) {
          playbackStartMs = vadWatch.elapsedMilliseconds;
          final effLocale = _effectiveTtsLocale(state, effLang);
          debugPrint(
            '[BoloWaterfall] vad_end_ms=0 wav_bytes=${wavBytes.length} upload_start_ms=$uploadStartMs '
            'http_headers_ms=$httpHeadersMs first_sse_ms=$firstSseMs filler_play_ms=$fillerPlayMs '
            'audio_bytes_done_ms=$audioBytesDoneMs player_prepare_ms=-1 '
            'playback_start_ms=$playbackStartMs total_user_wait_ms=$playbackStartMs '
            'keep_alive_reused=$keepAliveReused fast_lane=$fastLane cache_hit=$cacheHit '
            'filler_event_emitted=$fillerEventEmitted '
            'server_auth_quota_ms=${wf['auth_quota_ms'] ?? -1} server_stt_ms=$_lastTurnSttMs '
            'server_r1_ms=$_lastTurnR1Ms server_db_tool_ms=$_lastTurnDbToolMs server_r2_ms=$_lastTurnR2Ms '
            'server_tts_ms=$ttsMs server_total_ms=${wf['total_server_ms'] ?? -1} '
            'tts_provider=device_tts mp3_bytes=$mp3BytesLen fallback=$fallbackR query="$spoken" reply="$replyText"',
          );
          await _assistantChannel.invokeMethod<bool>('speak', {
            'text': replyText,
            'isHindi': effLocale == 'hi',
            'voiceGender': voiceGender,
          }).timeout(const Duration(seconds: 40));
        }
      }

      if (!_current(id)) return;
      _lastSpokenReply = replyText;
      _lastSpokenEndedAt = DateTime.now();
      if (mounted) {
        setState(() {
          _busyState = _AssistantBusyState.idle;
          _isSpeaking = false;
          _isListening = !_isMuted && !_isPaused;
        });
        _emitVoiceSessionState();
      }
      await Future<void>.delayed(const Duration(milliseconds: 220));
      if (_current(id) && !_isPaused && !_isMuted) {
        _vad.reset();
        _startPulse();
      }
    } catch (e) {
      debugPrint('[BoloDiag] voice-turn exception=$e');
      if (_current(id)) {
        _fillerPlaying = false;
        _vad.reset();
        _startPulse();
        if (mounted) {
          setState(() {
            _busyState = _AssistantBusyState.idle;
            _isSpeaking = false;
            _isListening = !_isMuted && !_isPaused;
          });
        }
      }
    } finally {
      _fillerPlaying = false;
      _vadSendingTurn = false;
    }
  }

  Future<void> _previewVoiceGender(String gender) async {
    final state = AppStateProvider.of(context);
    final isHi = state.isHindi;
    final clean = gender == 'male' ? 'male' : 'female';
    await state.setPreferredVoice(clean);
    if (!mounted) return;
    setState(() => _previewingVoice = clean);

    final sampleText = isHi
        ? (clean == 'female'
            ? 'नमस्ते, मैं बोलो हूँ। आज मैं आपकी क्या मदद कर सकती हूँ?'
            : 'नमस्ते, मैं बोलो हूँ। बताइए आज मैं आपकी क्या मदद कर सकता हूँ?')
        : "Hi! I'm Bolo, and I'm ready to chat and help you shop.";

    try {
      await VoiceService.instance.stopSpeaking();
      unawaited(_boloLiveChannel.invokeMethod<void>('clearPlayback').catchError((_) {}));
      final prev = await state.apiClient.fetchAssistantVoicePreview(
        voice: clean,
        lang: state.currentLocale,
      );
      if (!mounted) return;
      final engine = prev['engine']?.toString() ?? 'device_tts';
      final voiceName = prev['voice']?.toString() ?? clean;
      final mime = (prev['mimeType']?.toString() ?? '').toLowerCase();
      final rawAudio = prev['audioBytes'] ?? prev['wavBytes'];
      final errReason = prev['errorReason']?.toString() ?? '';
      debugPrint(
        '[BoloDiag] voice-preview available=${prev['available']} engine=$engine '
        'voice=$voiceName mime=$mime bytes=${rawAudio is List ? rawAudio.length : 0} err=$errReason',
      );
      if (prev['available'] == true && rawAudio is Uint8List && rawAudio.isNotEmpty) {
        try {
          if (mime.contains('mpeg') || mime.contains('mp3') || engine == 'edge_tts' || engine == 'sarvam') {
            await _boloLiveChannel.invokeMethod<bool>('playMp3Bytes', {'mp3': rawAudio});
          } else {
            await _boloLiveChannel.invokeMethod<void>('playWavPreview', {'wav': rawAudio});
          }
          if (mounted) setState(() => _previewingVoice = null);
          return;
        } catch (e) {
          debugPrint('[BoloDiag] voice-preview playback err=$e — falling back to device_tts');
        }
      }
      await _assistantChannel.invokeMethod<bool>('speak', {
        'text': sampleText,
        'isHindi': isHi,
        'voiceGender': clean,
      }).timeout(const Duration(seconds: 12));
    } catch (e) {
      debugPrint('[BoloDiag] voice-preview exception=$e');
    } finally {
      if (mounted) setState(() => _previewingVoice = null);
    }
  }

  Future<void> _cancelNative() async {
    try {
      await _assistantChannel.invokeMethod<void>('assistantCancel');
    } on PlatformException {
      // Native cancellation is best-effort.
    } on MissingPluginException {
      // Native cancellation is unavailable in headless widget tests.
    }
  }

  Future<void> _toggleVoiceRecognition() async {
    final state = AppStateProvider.of(context);
    final isHi = state.isHindi || state.boloLanguage == 'hi';
    if (_limitReached) {
      setState(() => _showTextComposer = true);
      return;
    }
    if (_session && _isPaused) {
      _vad.reset();
      _startPulse();
      setState(() {
        _isPaused = false;
        _isMuted = false;
        _isListening = true;
        _liveCaption = isHi ? 'सुन रहे हैं…' : 'Listening…';
      });
      _emitVoiceSessionState();
      if (!_usingVadCapture && !_usingLiveAudio) {
        final id = _generation;
        if (_current(id)) await _listen(id);
      }
      return;
    }
    if (_session && (_isSpeaking || _isProcessing)) {
      if (_usingLiveAudio) {
        try {
          await _boloLiveChannel.invokeMethod<void>('clearPlayback');
        } catch (_) {}
        setState(() {
          _isSpeaking = false;
          _isListening = true;
          _busyState = _AssistantBusyState.idle;
          _liveCaption = isHi ? 'सुन रहे हैं…' : 'Listening…';
        });
        _emitVoiceSessionState();
        return;
      }
      // Natural barge-in / interrupt without ending the call
      final id = ++_generation;
      _lastSpokenEndedAt = DateTime.now();
      _vad.reset();
      setState(() {
        _busyState = _AssistantBusyState.idle;
        _isSpeaking = false;
        _isPaused = false;
        _isListening = true;
        _liveCaption = isHi ? 'सुन रहे हैं…' : 'Listening…';
      });
      _emitVoiceSessionState();
      await VoiceService.instance.stopSpeaking();
      unawaited(_boloLiveChannel.invokeMethod<void>('clearPlayback').catchError((_) {}));
      if (_usingVadCapture) {
        _startPulse();
        return;
      }
      if (_current(id)) await _listen(id);
      return;
    }
    if (_session) {
      _endVoice();
      return;
    }
    _search = AssistantSearch();
    _focusedMatches = const [];
    _voiceHistory.clear();
    _liveUserBuf.clear();
    _liveAssistantBuf.clear();
    final id = ++_generation;
    setState(() {
      _session = true;
      _isPaused = false;
      _isMuted = false;
      _isListening = false;
      _busyState = _AssistantBusyState.thinking;
      _voiceErrorHint = '';
      _voiceUsageWarning = '';
      _liveCaption = isHi ? 'कॉल शुरू हो रही है…' : 'Connecting…';
    });
    _emitVoiceSessionState();
    await VoiceService.instance.cancelListening();
    await VoiceService.instance.stopSpeaking();
    if (!_current(id)) return;

    final permOk = await _ensureMicPermissionGracefully(isHi);
    if (!_current(id)) return;
    if (!permOk) {
      _endVoice(hint: VoiceService.formatFriendlySpeechError('permission', isHi: isHi));
      setState(() => _showTextComposer = true);
      return;
    }

    final available = await VoiceService.instance.initialize();
    if (!_current(id)) return;
    if (!available) {
      _endVoice(
        hint: VoiceService.formatFriendlySpeechError(
          'permission',
          isHi: isHi,
        ),
      );
      setState(() => _showTextComposer = true);
      return;
    }

    // Attempt full-duplex Gemini Live Audio only when explicitly enabled on backend.
    if ((state.authToken ?? '').trim().isNotEmpty) {
      final liveStarted = await _startLiveVoiceSession(id);
      if (!_current(id)) return;
      if (liveStarted) return;
      // Default free_hybrid mode: silent beep-free VOICE_COMMUNICATION + VAD capture
      final vadStarted = await _startSilentVadSession(id);
      if (!_current(id)) return;
      if (vadStarted) {
        await _startVoiceGreeting(id);
        return;
      }
    }

    await _startVoiceGreeting(id);
  }

  Future<bool> _startLiveVoiceSession(int id) async {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return false;
    final state = AppStateProvider.of(context);
    final isHi = state.isHindi;
    try {
      // Check cached or live backend capabilities BEFORE opening AudioRecord/MODE_IN_COMMUNICATION
      // so free_hybrid mode enters MODE_IN_COMMUNICATION strictly ONCE inside _startSilentVadSession().
      final cachedCaps = state.boloCapabilities;
      if (cachedCaps != null && cachedCaps['gemini_live_configured'] == false) {
        debugPrint('[BoloDiag] startLive skipped via cached caps (provider=${cachedCaps['voice_provider']} tts=${cachedCaps['tts_provider']})');
        return false;
      }

      final ticketRes = await state.apiClient.createAssistantLiveTicket();
      if (!_current(id)) return false;
      if (!ticketRes.isSuccess) {
        debugPrint('[BoloDiag] live/ticket status=${ticketRes.statusCode} err=${ticketRes.errorMessage ?? ""}');
        if (ticketRes.statusCode == 429) {
          _endVoice(hint: _voiceErrorFor(isHi ? TurnLanguage.hindi : TurnLanguage.english, statusCode: 429));
          return true;
        }
        return false;
      }
      final capsRaw = ticketRes.data?['capabilities'];
      if (capsRaw is Map) {
        state.boloCapabilities = Map<String, dynamic>.from(capsRaw);
        if (capsRaw['gemini_live_configured'] == false) {
          debugPrint('[BoloDiag] live/ticket reports gemini_live=false (provider=${capsRaw['voice_provider']} tts=${capsRaw['tts_provider']})');
          return false;
        }
      }
      final usage = ticketRes.data?['usage'] as Map?;
      if (usage != null && usage['warning_5min'] == true && mounted) {
        final minsLeft = ((usage['remaining_seconds'] as num?)?.toInt() ?? 300) ~/ 60;
        setState(() {
          _voiceUsageWarning = isHi
              ? 'आज की बोलो कॉल सीमा में लगभग $minsLeft मिनट शेष हैं।'
              : 'About $minsLeft min of your daily Bolo voice limit remaining today.';
        });
      }

      // Open full-duplex AudioRecord ONLY after confirming Gemini Live WS is configured on backend.
      await _boloLiveChannel
          .invokeMapMethod<String, dynamic>('startLiveAudio')
          .timeout(const Duration(seconds: 2));
      _liveAudioStarted = true;
      if (!_current(id)) {
        await _closeLiveVoiceResources();
        return false;
      }

      final ticket = ticketRes.data?['ticket']?.toString();
      final wsUri = state.apiClient.buildAssistantLiveWsUri(
        voice: state.preferredVoice,
        lang: state.currentLocale,
        ticket: ticket,
        latitude: state.hasConfirmedAddress ? state.selectedAddress.latitude : null,
        longitude: state.hasConfirmedAddress ? state.selectedAddress.longitude : null,
      );
      final ws = await WebSocket.connect(
        wsUri.toString(),
        headers: {'Authorization': 'Bearer ${state.authToken}'},
      ).timeout(const Duration(seconds: 12));
      if (!_current(id)) {
        await ws.close();
        await _closeLiveVoiceResources();
        return false;
      }

      _liveWs = ws;
      _usingLiveAudio = true;

      // Push initial cart context into live relay
      final cartSnap = _cartSnapshotPayload(state, isHi);
      if (cartSnap.isNotEmpty) {
        ws.add(jsonEncode({
          'type': 'context',
          'cart_items': cartSnap,
          if (state.hasConfirmedAddress) 'latitude': state.selectedAddress.latitude,
          if (state.hasConfirmedAddress) 'longitude': state.selectedAddress.longitude,
        }));
      }

      // Continuous microphone PCM stream (no repeated restarts between turns)
      _micStreamSub = _boloMicEventChannel.receiveBroadcastStream().listen((raw) {
        if (!_current(id) || !_usingLiveAudio || _liveWs == null) return;
        if (raw is Map) {
          final pcm = raw['pcm'];
          final rms = (raw['rms'] as num?)?.toDouble() ?? 0.0;
          if (mounted) setState(() => _liveRms = rms);
          if (pcm is Uint8List && pcm.isNotEmpty) {
            try {
              _liveWs?.add(pcm);
            } catch (_) {}
          }
        }
      });

      final setupCompleter = Completer<bool>();
      _liveWsSub = ws.listen(
        (frame) {
          if (!_current(id)) return;
          _handleLiveServerMessage(id, frame, setupCompleter);
        },
        onError: (_) {
          if (!setupCompleter.isCompleted) setupCompleter.complete(false);
          if (_current(id) && _usingLiveAudio) {
            unawaited(_switchLiveToFallback(id));
          }
        },
        onDone: () {
          if (!setupCompleter.isCompleted) setupCompleter.complete(false);
          if (_current(id) && _usingLiveAudio) {
            unawaited(_switchLiveToFallback(id));
          }
        },
      );

      final ready = await setupCompleter.future.timeout(
        const Duration(seconds: 12),
        onTimeout: () => false,
      );
      if (!ready || !_current(id)) {
        await _closeLiveVoiceResources();
        return false;
      }
      _startPulse();
      return true;
    } on MissingPluginException {
      await _closeLiveVoiceResources();
      return false;
    } catch (_) {
      await _closeLiveVoiceResources();
      return false;
    }
  }

  Future<void> _switchLiveToFallback(int id) async {
    await _closeLiveVoiceResources();
    if (!_current(id)) return;
    if (mounted) {
      setState(() {
        _isSpeaking = false;
        _isListening = false;
        _busyState = _AssistantBusyState.idle;
      });
      _emitVoiceSessionState();
    }
    await _listen(id);
  }

  void _handleLiveServerMessage(
    int id,
    dynamic rawFrame,
    Completer<bool> setupCompleter,
  ) {
    if (rawFrame is! String) return;
    Map<String, dynamic> msg;
    try {
      msg = jsonDecode(rawFrame) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    final mType = msg['type']?.toString() ?? '';
    if (mType == 'session_ready') {
      if (!setupCompleter.isCompleted) setupCompleter.complete(true);
      if (mounted) {
        setState(() {
          _busyState = _AssistantBusyState.idle;
          _isListening = true;
        });
        _emitVoiceSessionState();
      }
      return;
    }
    if (mType == 'mode_switch') {
      if (!setupCompleter.isCompleted) setupCompleter.complete(false);
      if (_current(id)) unawaited(_switchLiveToFallback(id));
      return;
    }
    if (mType == 'audio') {
      final b64 = msg['data']?.toString() ?? '';
      if (b64.isNotEmpty) {
        try {
          final bytes = base64Decode(b64);
          unawaited(_boloLiveChannel.invokeMethod<void>('playPcm24k', {'pcm': bytes}));
        } catch (_) {}
        if (!_isSpeaking && mounted) {
          setState(() => _isSpeaking = true);
          _emitVoiceSessionState();
        }
      }
      return;
    }
    if (mType == 'interrupted') {
      _liveAssistantBuf.clear();
      unawaited(_boloLiveChannel.invokeMethod<void>('clearPlayback'));
      if (mounted) {
        setState(() {
          _isSpeaking = false;
          _isListening = true;
        });
        _emitVoiceSessionState();
      }
      return;
    }
    if (mType == 'transcript') {
      final role = msg['role']?.toString() ?? 'assistant';
      final t = msg['text']?.toString() ?? '';
      if (t.isNotEmpty) {
        if (role == 'user') {
          _liveUserBuf.write(t);
        } else {
          _liveAssistantBuf.write(t);
        }
      }
      return;
    }
    if (mType == 'turn_complete') {
      final uTxt = _liveUserBuf.toString().trim();
      final aTxt = _liveAssistantBuf.toString().trim();
      if (uTxt.isNotEmpty) _voiceHistory.add({'role': 'user', 'text': uTxt});
      if (aTxt.isNotEmpty) _voiceHistory.add({'role': 'assistant', 'text': aTxt});
      _liveUserBuf.clear();
      _liveAssistantBuf.clear();
      if (mounted) {
        setState(() {
          _isSpeaking = false;
          _isListening = true;
          _busyState = _AssistantBusyState.idle;
        });
        _emitVoiceSessionState();
      }
      return;
    }
    if (mType == 'ui_event' && msg['event'] is Map) {
      unawaited(_applyLiveUiEvent(Map<String, dynamic>.from(msg['event'] as Map)));
      return;
    }
    if (mType == 'usage_warning') {
      final rem = ((msg['remaining_seconds'] as num?)?.toInt() ?? 300) ~/ 60;
      final isHi = AppStateProvider.of(context).isHindi;
      if (mounted) {
        setState(() {
          _voiceUsageWarning = isHi
              ? 'आज की बोलो कॉल सीमा में लगभग $rem मिनट शेष हैं।'
              : 'About $rem min remaining in your 30-min daily Bolo allowance.';
        });
      }
      return;
    }
    if (mType == 'error') {
      if (!setupCompleter.isCompleted) setupCompleter.complete(false);
      final code = msg['code']?.toString();
      final isHi = AppStateProvider.of(context).isHindi;
      _endVoice(
        hint: code == 'limit_reached'
            ? _voiceErrorFor(isHi ? TurnLanguage.hindi : TurnLanguage.english, statusCode: 429)
            : (msg['message']?.toString() ?? ''),
      );
    }
  }

  Future<void> _applyLiveUiEvent(Map<String, dynamic> ev) async {
    if (!mounted) return;
    final state = AppStateProvider.of(context);
    final isHi = state.isHindi;
    final evType = ev['type']?.toString() ?? '';

    if (evType == 'product_cards' && ev['products'] is List) {
      final list = (ev['products'] as List).whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
      if (list.isEmpty) return;
      setState(() {
        _voiceSpotlight = {
          'text': isHi
              ? 'आस-पास की दुकानों से चुने गए उत्पाद:'
              : 'Available products from nearby stores:',
          'type': 'candidates',
          'candidates': list,
        };
      });
    } else if (evType == 'cart_mutation') {
      final op = ev['operation']?.toString();
      if (op == 'add' && ev['product'] is Map) {
        final p = Map<String, dynamic>.from(ev['product'] as Map);
        final qty = (ev['quantity'] as num?)?.toInt() ?? 1;
        await _addSingleProductMap(p, qty, isHi);
      } else if (op == 'update') {
        final pid = ev['product_id']?.toString() ?? '';
        final qty = (ev['quantity'] as num?)?.toInt() ?? 1;
        final item = state.cartItems.cast<GBCartItem?>().firstWhere(
              (c) => c?.product.id == pid,
              orElse: () => null,
            );
        if (item != null) {
          while (item.quantity < qty) {
            final prev = item.quantity;
            state.incrementItem(item.uniqueKey);
            if (item.quantity == prev) break;
          }
          while (item.quantity > qty) {
            final prev = item.quantity;
            state.decrementItem(item.uniqueKey);
            if (state.getItemQuantity(pid) == 0 || item.quantity == prev) break;
          }
        }
      } else if (op == 'remove') {
        final pid = ev['product_id']?.toString() ?? '';
        final item = state.cartItems.cast<GBCartItem?>().firstWhere(
              (c) => c?.product.id == pid,
              orElse: () => null,
            );
        if (item != null) {
          final cnt = item.quantity;
          for (int i = 0; i < cnt; i++) {
            state.decrementItem(item.uniqueKey);
          }
        }
      }
      if (mounted) setState(() {});
    } else if (evType == 'cart_updated') {
      // Reconcile verified server cart state without double-adding items already applied by cart_mutation.
      final rawAdded = ev['added_items'];
      if (rawAdded is List) {
        for (final entry in rawAdded) {
          if (entry is! Map) continue;
          final pid = entry['product_id']?.toString() ?? '';
          if (pid.isEmpty) continue;
          final vid = entry['variant_id']?.toString();
          final targetQty = (entry['qty'] as num?)?.toInt() ?? 1;
          final curQty = (vid != null && vid.isNotEmpty)
              ? state.getVariantQuantity(pid, vid)
              : state.getItemQuantity(pid);
          if (curQty == 0 && entry['product'] is Map) {
            await _addSingleProductMap(Map<String, dynamic>.from(entry['product'] as Map), targetQty, isHi);
          } else if (curQty > 0 && curQty < targetQty && ev['reconcile'] == true) {
            final item = state.cartItems.cast<GBCartItem?>().firstWhere(
                  (c) => c?.product.id == pid && ((vid == null || vid.isEmpty) || c?.selectedVariant?.id == vid),
                  orElse: () => null,
                );
            if (item != null) {
              while (item.quantity < targetQty) {
                final prev = item.quantity;
                state.incrementItem(item.uniqueKey);
                if (item.quantity == prev) break;
              }
            }
          }
        }
      }
      if (mounted) setState(() {});
    } else if (evType == 'cart_snapshot') {
      setState(() {
        _voiceSpotlight = {
          'text': isHi ? 'आपका मौजूदा कार्ट:' : 'Your current shopping cart:',
          'type': 'cart_summary',
        };
      });
    } else if (evType == 'store_cards' && ev['stores'] is List) {
      final stores = (ev['stores'] as List)
          .whereType<Map>()
          .map((m) => GBStore.fromJson(Map<String, dynamic>.from(m)))
          .toList();
      setState(() {
        _voiceSpotlight = {
          'text': isHi ? 'आस-पास की दुकानें:' : 'Nearby approved stores:',
          'type': 'stores',
          'stores': stores,
        };
      });
    } else if (evType == 'order_cards' && ev['orders'] is List) {
      final rawOrders = (ev['orders'] as List).whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
      setState(() {
        _voiceSpotlight = {
          'text': isHi ? 'आपके ऑर्डर:' : 'Your recent orders:',
          'type': 'orders',
          'orders': rawOrders,
        };
      });
    } else if (evType == 'navigate') {
      final scr = ev['screen']?.toString() ?? '';
      if (scr == 'checkout') {
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CheckoutScreen()));
      } else if (scr == 'cart') {
        widget.onTabChange(2);
      } else if (scr == 'monthly_ration') {
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => MonthlyRationScreen(onNavigateTab: widget.onTabChange)));
      } else if (scr == 'support') {
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SupportChatScreen()));
      }
    } else if (evType == 'open_cart') {
      setState(() {
        _voiceSpotlight = {
          'text': _openCartRefusalReply(isHi ? TurnLanguage.hindi : TurnLanguage.english),
          'type': 'open_cart',
        };
      });
    }
  }

  Future<Uint8List?> _getOrFetchStaticClip(
    CustomerAppState state, {
    required String kind,
    required String voice,
    required String lang,
  }) async {
    if (Platform.environment.containsKey('FLUTTER_TEST') || !state.isAuthenticated) {
      return null;
    }
    final normLang = lang.startsWith('hi') ? 'hi' : 'en';
    final key = '$kind|$voice|$normLang';
    final hit = _staticClipCache[key];
    if (hit != null && hit.isNotEmpty) return hit;
    final res = await state.apiClient.fetchAssistantStaticClip(
      kind: kind,
      voice: voice,
      lang: normLang,
    );
    final raw = res['audioBytes'];
    if (res['available'] == true && raw is List<int> && raw.length > 44) {
      final u8 = raw is Uint8List ? raw : Uint8List.fromList(raw);
      _staticClipCache[key] = u8;
      return u8;
    }
    return null;
  }

  void _prewarmStaticClips(CustomerAppState state, String voice, String lang) {
    final key = '$voice|both';
    if (!_warmedSpeakers.add(key)) return;
    if (Platform.environment.containsKey('FLUTTER_TEST') || !state.isAuthenticated) {
      return;
    }
    // Pre-cache both HI and EN static clips for this voice once (₹0 repeat cost & instant EN<->HI switch).
    for (final l in const ['hi', 'en']) {
      for (final k in const ['fast_greeting', 'search_filler', 'off_topic_refusal', 'place_order_refusal']) {
        unawaited(_getOrFetchStaticClip(state, kind: k, voice: voice, lang: l));
      }
    }
  }

  Future<void> _playSearchFillerIfAvailable(int id, TurnLanguage lang) async {
    if (!_current(id) || !_voiceOutputEnabled || _isMuted) return;
    final state = AppStateProvider.of(context);
    final effLang = _effectiveTtsLocale(state, lang);
    final key = 'search_filler|${state.preferredVoice}|$effLang';
    final cached = _staticClipCache[key];
    if (cached == null || cached.isEmpty) return;
    _fillerPlaying = true;
    try {
      debugPrint('[BoloDiag] playing cached search_filler bytes=${cached.length} lang=$effLang');
      await _boloLiveChannel.invokeMethod<bool>('playMp3Bytes', {'mp3': cached});
    } catch (_) {
    } finally {
      _fillerPlaying = false;
    }
  }

  Future<void> _startVoiceGreeting(int id) async {
    _lastTurnStartAt = null;
    _lastTurnWavBytes = 0;
    _lastTurnDurationSec = 0;
    _lastTurnSttMs = 0;
    _lastTurnLlmMs = 0;
    _lastTurnR1Ms = 0;
    _lastTurnDbToolMs = 0;
    _lastTurnR2Ms = 0;
    _lastTurnTools = '';
    _lastTurnTranscript = '';
    _lastTurnLlmProvider = 'fast_greeting';
    _lastTurnLlmModel = '';
    _consecutiveBlankTurns = 0;
    final state = AppStateProvider.of(context);
    final prefEff = _effectiveConversationLang(state);
    final language = (prefEff == 'hi' || prefEff == 'hinglish' || (prefEff == 'auto' && state.isHindi))
        ? TurnLanguage.hindi
        : TurnLanguage.english;
    final effLangCode = language == TurnLanguage.english ? 'en' : 'hi';
    final localGreet = language == TurnLanguage.english
        ? 'Hello! How can I help?'
        : 'Hello! हाँ बोलो, क्या चाहिए?';
    final serverTtsActive =
        state.boloCapabilities?['uses_server_tts'] == true ||
            state.boloUsage?['uses_server_tts'] == true;
    // Instant pre-cached Sarvam greeting clip (0 ms wait on SSE round-trip!)
    if (serverTtsActive && !Platform.environment.containsKey('FLUTTER_TEST') && state.isAuthenticated) {
      final cachedClip = await _getOrFetchStaticClip(
        state,
        kind: 'greeting',
        voice: state.preferredVoice,
        lang: effLangCode,
      );
      _prewarmStaticClips(state, state.preferredVoice, effLangCode);
      if (!_current(id)) return;
      if (cachedClip != null && cachedClip.isNotEmpty) {
        _voiceHistory.add({'role': 'assistant', 'text': localGreet});
        if (mounted) {
          setState(() {
            _liveCaption = localGreet;
            _busyState = _AssistantBusyState.idle;
            _isSpeaking = _voiceOutputEnabled && !_isMuted;
          });
          _emitVoiceSessionState();
        }
        try {
          await _boloLiveChannel
              .invokeMethod<bool>('playMp3Bytes', {'mp3': cachedClip})
              .timeout(const Duration(seconds: 12));
        } catch (_) {}
        if (!_current(id)) return;
        if (mounted) {
          setState(() {
            _isSpeaking = false;
            _isListening = !_isMuted && !_isPaused;
          });
          _emitVoiceSessionState();
        }
        _lastSpokenReply = localGreet;
        _lastSpokenEndedAt = DateTime.now();
        if (_usingVadCapture) {
          _vad.reset();
          _startPulse();
        } else {
          unawaited(_listen(id));
        }
        return;
      }
    }
    Map<String, dynamic>? finalData;
    String? streamedErr;
    int? streamedErrCode;

    await for (final ev in state.apiClient.streamAssistantConversation(
      query: '',
      turnType: 'greeting',
      preferredLanguage: _effectiveConversationLang(state),
      preferredVoice: state.preferredVoice,
      latitude: state.hasConfirmedAddress ? state.selectedAddress.latitude : null,
      longitude: state.hasConfirmedAddress ? state.selectedAddress.longitude : null,
      history: const [],
    )) {
      if (!_current(id)) return;
      if (ev['type'] == 'final') {
        finalData = ev;
      } else if (ev['type'] == 'error') {
        streamedErrCode = (ev['statusCode'] as num?)?.toInt();
        streamedErr = ev['errorMessage']?.toString();
        if (streamedErrCode == 429) {
          final lim = ev['limit_info'] is Map
              ? Map<String, dynamic>.from(ev['limit_info'] as Map)
              : null;
          _applyLimitReachedState(lim);
          return;
        }
      }
    }
    if (!_current(id)) return;
    if (finalData == null && streamedErrCode != null && streamedErrCode != 404 && streamedErrCode < 500) {
      _endVoice(
        hint: _voiceErrorFor(
          language,
          statusCode: streamedErrCode,
          errorMessage: streamedErr,
          isGreetingStart: true,
        ),
      );
      return;
    }
    final reply = (finalData?['reply']?.toString().trim().isNotEmpty == true)
        ? finalData!['reply'].toString().trim()
        : _localized(
            language,
            'Hello! How can I help you today?',
            'नमस्ते! बताइए आज मैं आपकी क्या मदद कर सकता हूँ?',
            'Hello! Bataiye aaj kya madad karoon?',
          );
    await _continueVoiceWithReply(id, reply, language, addBubble: false);
  }

  // Language helper is `_effectiveConversationLang(state)` so manual Hindi/English lock is respected.

  String _voiceErrorFor(
    TurnLanguage language, {
    int? statusCode,
    String? errorMessage,
    bool isGreetingStart = false,
  }) {
    if (statusCode == 401 || statusCode == 403) {
      return _localized(
        language,
        'Please sign in with your customer account to continue.',
        'जारी रखने के लिए कृपया अपने ग्राहक खाते से साइन इन करें।',
        'Continue karne ke liye customer account se sign in karein.',
      );
    }
    if (statusCode == 404) {
      return _localized(
        language,
        'The voice conversation route is not available on this backend.',
        'इस बैकएंड पर वॉइस बातचीत सेवा उपलब्ध नहीं है।',
        'Is backend par voice conversation route उपलब्ध नहीं है।',
      );
    }
    if (statusCode == 429) {
      return _localized(
        language,
        'Daily voice limit reached for today. Please try again later or type below.',
        'आज की वॉइस सीमा पूरी हो गई है। आप नीचे लिखकर भी पूछ सकते हैं।',
        'Aaj ki voice limit poori ho gayi hai. Neeche type karke puchh sakte hain.',
      );
    }
    if (statusCode == 503 || statusCode == 502 || statusCode == 504) {
      return _localized(
        language,
        'Assistant is momentarily busy. Please tap the mic to try again or type below.',
        'सहायक अभी व्यस्त है। कृपया माइक दबाकर फिर कोशिश करें या नीचे लिखें।',
        'Assistant abhi busy hai. Mic dabakar phir try karein ya type karein.',
      );
    }
    return isGreetingStart
        ? _localized(
            language,
            'Could not connect to the backend. Check your connection and try again.',
            'बैकएंड से संपर्क नहीं हो सका। कनेक्शन जाँचकर फिर कोशिश करें।',
            'Backend se connection nahi hua. Network check karke phir try karein.',
          )
        : _localized(
            language,
            'Request failed. Check your connection and try again.',
            'अनुरोध पूरा नहीं हो सका। कनेक्शन जाँचकर फिर कोशिश करें।',
            'Request fail ho gayi. Connection check karke try karein.',
          );
  }

  Future<void> _continueVoiceWithReply(
    int id,
    String reply,
    TurnLanguage language, {
    String type = 'text',
    String? intent,
    List<Map<String, dynamic>> addedItems = const [],
    List<Map<String, dynamic>> candidates = const [],
    bool addBubble = true,
  }) async {
    if (!_current(id)) return;
    setState(() {
      if (addBubble) {
        _messages.add({
          'sender': 'assistant',
          'text': reply,
          'type': type,
          if (intent != null) 'intent': intent,
          if (addedItems.isNotEmpty) 'added_items': addedItems,
          'candidates': candidates,
          'time': DateTime.now(),
        });
      } else if (candidates.isNotEmpty || addedItems.isNotEmpty || type == 'cart_summary' || type == 'orders' || type == 'stores' || type == 'open_cart') {
        _voiceSpotlight = {
          'text': reply,
          'type': type,
          'candidates': candidates,
          'added_items': addedItems,
        };
      }
      _voiceHistory.add({'role': 'assistant', 'text': reply});
      _liveCaption = reply;
      _busyState = _AssistantBusyState.idle;
      _isSpeaking = _voiceOutputEnabled && !_isMuted;
    });
    _emitVoiceSessionState();
    if (addBubble) _scrollToBottom();
    await _speakAndListen(id, reply, language);
  }

  Future<void> _handleTypedCatalogFallback(
    String cleanQuery,
    TurnLanguage lang,
    CustomerAppState state,
  ) async {
    String reply;
    String cardType = 'text';
    List<Map<String, dynamic>> cards = [];

    if (_isPureGreetingUtterance(cleanQuery)) {
      reply = _localized(
        lang,
        'Hello! How can I help you find groceries or daily essentials today?',
        'नमस्ते! आज मैं आपके लिए कौन सा सामान खोजने में मदद करूँ?',
        'Hello! Aaj main aapke liye kaun sa samaan dhoondhne mein madad karoon?',
      );
    } else if (!state.hasConfirmedAddress) {
      reply = _localized(
        lang,
        'Please select your delivery address to search nearby stores.',
        'आस-पास का सामान खोजने के लिए डिलीवरी पता चुनें।',
        'Nearby stores देखने के लिए delivery address चुनें।',
      );
    } else {
      final incomplete = state.browseStores.any(
        (s) => !state.browseProductsByStore.containsKey(s.id),
      );
      try {
        await state
            .refreshBrowseCatalogIfNeeded(force: incomplete)
            .timeout(const Duration(seconds: 20));
      } catch (_) {}
      if (!mounted) return;

      final allProducts =
          state.browseProductsByStore.values.expand((p) => p).toList();
      if (allProducts.isEmpty) {
        reply = _localized(
          lang,
          'Unable to load nearby store items right now. Please check your internet and try again.',
          'अभी नज़दीकी दुकानों का सामान लोड नहीं हो पाया। कृपया नेटवर्क जाँचकर फिर प्रयास करें।',
          'Abhi nearby stores ka catalog load nahi ho paaya. Network check karke fir try karein.',
        );
      } else {
        final clauses = cleanQuery
            .split(RegExp(r'\s*(?:\band\b|\baur\b|\btatha\b|और|,)\s*', caseSensitive: false))
            .map((c) => c.trim())
            .where((c) => c.isNotEmpty)
            .toList();
        List<AssistantSearchMatch>? matches;
        if (clauses.length > 1) {
          final combined = <AssistantSearchMatch>[];
          final seenIds = <String>{};
          for (final cl in clauses) {
            final partSearch = AssistantSearch();
            final partMatches = partSearch.findMatches(cl, allProducts);
            if (partMatches != null && partMatches.isNotEmpty) {
              for (final pm in partMatches.take(2)) {
                if (seenIds.add(pm.product.id)) combined.add(pm);
              }
            }
          }
          if (combined.isNotEmpty) matches = combined;
        }
        matches ??= _search.findMatches(cleanQuery, allProducts);
        if (matches == null) {
          reply = _localized(
            lang,
            'Which product and quantity would you like?',
            'आपको कौन सा सामान और कितनी मात्रा चाहिए?',
            'Aapko kaun sa product aur kitni quantity chahiye?',
          );
        } else if (matches.isEmpty) {
          final alts = _search.alternatives(allProducts);
          if (alts.isEmpty) {
            reply = _localized(
              lang,
              'No matching product is available nearby.',
              'आस-पास ऐसा कोई सामान उपलब्ध नहीं मिला।',
              'Nearby कोई matching product उपलब्ध नहीं मिला।',
            );
          } else {
            _focusedMatches = alts;
            cards = _cardsFromMatches(alts, state);
            cardType = 'candidates';
            final altText =
                alts.take(2).map((m) => _matchSpeakSummary(m, state, lang)).join('; ');
            reply = _localized(
              lang,
              'No exact match found, but these nearby items are in stock: $altText.',
              'पूरा मैच नहीं मिला, लेकिन स्टॉक में ये विकल्प उपलब्ध हैं: $altText।',
              'Exact match nahi mila, lekin stock mein ye options hain: $altText.',
            );
          }
        } else {
          _focusedMatches = matches;
          cards = _cardsFromMatches(matches, state);
          cardType = 'candidates';
          final summary = matches
              .take(2)
              .map((m) => _matchSpeakSummary(m, state, lang))
              .join(' • ');
          reply = _localized(
            lang,
            'Here are the available products from nearby stores: $summary.',
            'नज़दीकी दुकानों में यह उपलब्ध है: $summary।',
            'Paas ki dukaanon mein ye mila: $summary.',
          );
        }
      }
    }

    if (!mounted) return;
    _voiceHistory.add({'role': 'assistant', 'text': reply});
    setState(() {
      _busyState = _AssistantBusyState.idle;
      _messages.add({
        'sender': 'assistant',
        'text': reply,
        'type': cardType,
        'candidates': cards,
        'time': DateTime.now(),
      });
    });
    _scrollToBottom();
  }

  static bool _isNoiseOrUnrecognizedUtterance(String text) {
    final cleaned = text
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\u0900-\u097f\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    // Preserve short/accented Hindi/English words (2+ chars like 'साट', 'जी', 'hi', 'ok', 'no').
    if (cleaned.length < 2) return true;
    const fillers = {
      'uh', 'uhh', 'um', 'umm', 'hmm', 'hm', 'mm', 'mmm', 'ah', 'ahh',
      'er', 'err', 'oh', 'ooh', 'blah', 'shh',
    };
    final words = cleaned.split(' ');
    return words.length <= 2 && words.every((w) => fillers.contains(w));
  }

  static const Set<String> _shortAffirmations = {
    'yes', 'yeah', 'yep', 'ok', 'okay', 'no', 'haan', 'han', 'ha', 'nahi',
    'add', 'remove', 'cancel', 'stop', 'hello', 'hi', 'hey', 'good', 'fine',
    'namaste', 'suno', 'rice', 'chawal', 'aata', 'atta', 'milk', 'doodh',
    'dal', 'daal', 'sugar', 'cheeni', 'oil', 'tel', 'aloo', 'potato',
    'onion', 'pyaz', 'bread', 'salt', 'namak', 'chai', 'tea',
    'हाँ', 'नहीं', 'ठीक', 'नमस्ते', 'सुनो', 'चावल', 'आटा', 'दूध', 'दाल',
  };

  bool _isLikelySelfEcho(String candidate) {
    if (_lastSpokenReply.trim().isEmpty) return false;
    // Hardware AEC is active during VOICE_COMMUNICATION; only guard tight tail bleed.
    if (DateTime.now().difference(_lastSpokenEndedAt).inMilliseconds > 2000) {
      return false;
    }
    final candTokens = candidate
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\u0900-\u097f\s]'), ' ')
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    if (candTokens.isEmpty) return true;
    if (candTokens.length <= 4 && candTokens.any(_shortAffirmations.contains)) {
      return false;
    }
    final echoTokens = _lastSpokenReply
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\u0900-\u097f\s]'), ' ')
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toSet();
    if (echoTokens.isEmpty) return false;
    final matches = candTokens.where(echoTokens.contains).length;
    return candTokens.length >= 5 && (matches / candTokens.length) >= 0.85;
  }

  Future<void> _speakAndListen(
      int id, String reply, TurnLanguage language, {bool alreadySpokenPrefix = false}) async {
    if (!_current(id)) return;
    if (reply.trim().isNotEmpty) {
      _lastSpokenReply = reply;
    }
    _lastSpokenEndedAt = DateTime.now();
    if (!_voiceOutputEnabled || _isMuted) {
      await Future<void>.delayed(const Duration(milliseconds: 120));
      if (_current(id) && !_isPaused && !_isMuted) {
        if (_usingVadCapture) {
          _vad.reset();
          _startPulse();
        } else {
          unawaited(_listen(id));
        }
      }
      return;
    }

    // Pause recognition before TTS playback so device speaker never triggers self-recognition.
    await _cancelNative();
    await VoiceService.instance.cancelListening();
    if (!_current(id)) return;

    try {
      if (reply.trim().isNotEmpty) {
        if (!mounted) return;
        final state = AppStateProvider.of(context);
        final voiceGender = state.preferredVoice;
        final effLocale = _effectiveTtsLocale(state, language);
        var playedNeural = false;
        var usedTtsProvider = 'device_tts';
        var usedTtsSpeaker = '';
        var usedTtsMs = 0;
        var usedTtsChars = reply.trim().length;
        var usedCostInr = 0.0;
        var usedAudioBytes = 0;
        var usedFallback = '';
        final serverTtsActive =
            state.boloCapabilities?['uses_server_tts'] == true ||
                state.boloUsage?['uses_server_tts'] == true;
        if (serverTtsActive &&
            !Platform.environment.containsKey('FLUTTER_TEST') &&
            state.isAuthenticated &&
            reply.trim().length <= 360) {
          final tTts = Stopwatch()..start();
          final trimmedReply = reply.trim();
          final String? matchedClipKind = switch (trimmedReply) {
            'Hello! हाँ बोलो, क्या चाहिए?' || 'Hello! How can I help?' => 'greeting',
            'नमस्ते जी! बताइए, आज क्या चाहिए?' ||
            'Hello! Tell me, what can I help you find today?' =>
              'fast_greeting',
            'माफ़ कीजिए, मैं सिर्फ Apna GaonBazaar से जुड़ी मदद कर सकता हूँ। बताइए, आज क्या ढूँढूँ?' ||
            'Sorry, I can only help with Apna GaonBazaar. What can I look for today?' =>
              'off_topic_refusal',
            'मैं सामान cart में जोड़ सकती हूँ, पर final order या payment आप खुद करें। नीचे Open Cart दबाएँ।' ||
            'मैं सामान cart में जोड़ सकता हूँ, पर final order या payment आप खुद करें। नीचे Open Cart दबाएँ।' ||
            'I can add items to your cart, but please confirm the order yourself. Tap Open Cart below.' =>
              'place_order_refusal',
            _ => null,
          };
          final Map<String, dynamic> synth;
          final Uint8List? cachedStatic = matchedClipKind != null
              ? _staticClipCache['$matchedClipKind|$voiceGender|$effLocale']
              : null;
          if (cachedStatic != null && cachedStatic.length > 44) {
            synth = {
              'available': true,
              'engine': 'sarvam_cache',
              'voice': voiceGender,
              'langCode': effLocale == 'hi' ? 'hi-IN' : 'en-IN',
              'ttsMs': 0,
              'ttsChars': trimmedReply.length,
              'costInr': 0.0,
              'fallbackReason': '',
              'mimeType': 'audio/mpeg',
              'audioBytes': cachedStatic,
              'errorReason': '',
            };
          } else {
            synth = await state.apiClient.synthesizeAssistantSpeech(
              text: trimmedReply,
              voice: voiceGender,
              lang: effLocale,
            );
          }
          tTts.stop();
          if (!_current(id)) return;
          final engine = synth['engine']?.toString() ?? 'device_tts';
          final voiceName = synth['voice']?.toString() ?? '';
          final mime = (synth['mimeType']?.toString() ?? '').toLowerCase();
          final audioBytes = synth['audioBytes'];
          final errReason = synth['errorReason']?.toString() ?? '';
          final fallbackReason = synth['fallbackReason']?.toString() ?? '';
          final srvTtsMs = (synth['ttsMs'] as num?)?.toInt() ?? 0;
          usedTtsProvider = engine;
          usedTtsSpeaker = voiceName;
          usedTtsMs = srvTtsMs > 0 ? srvTtsMs : tTts.elapsedMilliseconds;
          usedTtsChars = (synth['ttsChars'] as num?)?.toInt() ?? reply.trim().length;
          usedCostInr = (synth['costInr'] as num?)?.toDouble() ?? 0.0;
          usedAudioBytes = audioBytes is List ? audioBytes.length : 0;
          usedFallback = fallbackReason.isNotEmpty ? fallbackReason : errReason;
          debugPrint(
            '[BoloDiag] tts available=${synth['available']} engine=$engine '
            'voice=$voiceName lang=${synth['langCode'] ?? effLocale} mime=$mime '
            'bytes=$usedAudioBytes tts_ms=$usedTtsMs chars=$usedTtsChars '
            'cost_inr=${usedCostInr.toStringAsFixed(4)} fallback=$usedFallback',
          );
          if (synth['available'] == true &&
              audioBytes is List<int> &&
              audioBytes.length > 44) {
            final u8 = audioBytes is Uint8List ? audioBytes : Uint8List.fromList(audioBytes);
            if (mime.contains('mpeg') || mime.contains('mp3') || engine == 'edge_tts' || engine == 'sarvam') {
              final ok = await _boloLiveChannel
                  .invokeMethod<bool>('playMp3Bytes', {'mp3': u8})
                  .timeout(const Duration(seconds: 30));
              if (!_current(id)) return;
              playedNeural = ok == true;
              if (!playedNeural) {
                debugPrint('[BoloDiag] playMp3Bytes returned $ok — falling back to IN device_tts');
              }
            } else {
              await _boloLiveChannel.invokeMethod<void>(
                'playWavPreview',
                {'wav': u8},
              );
              playedNeural = true;
              final durationMs = ((u8.length - 44) * 1000 ~/ 48000) + 250;
              final steps = (durationMs / 120).ceil().clamp(1, 220);
              for (int step = 0; step < steps; step++) {
                if (!_current(id) || !_voiceOutputEnabled) {
                  unawaited(_boloLiveChannel.invokeMethod<void>('clearPlayback'));
                  return;
                }
                await Future<void>.delayed(const Duration(milliseconds: 120));
              }
            }
          }
        }
        if (!playedNeural) {
          usedTtsProvider = 'device_tts';
          debugPrint('[BoloDiag] tts fallback=device_tts locale=$effLocale gender=$voiceGender');
          final ok = await _assistantChannel.invokeMethod<bool>('speak', {
            'text': reply,
            'isHindi': effLocale == 'hi',
            'voiceGender': voiceGender,
            if (alreadySpokenPrefix) 'queue': true,
          }).timeout(const Duration(seconds: 40));
          if (!_current(id)) return;
          if (ok != true && ok != null) {
            debugPrint('[BoloDiag] device_tts returned non-true ($ok); continuing conversation loop.');
          }
        }
        final totalTurnMs = _lastTurnStartAt != null
            ? DateTime.now().difference(_lastTurnStartAt!).inMilliseconds
            : (_lastTurnSttMs + _lastTurnLlmMs + usedTtsMs);
        debugPrint(
          '[BoloTurn] wav_bytes=$_lastTurnWavBytes duration_sec=$_lastTurnDurationSec '
          'stt_ms=$_lastTurnSttMs r1_ms=$_lastTurnR1Ms db_tool_ms=$_lastTurnDbToolMs r2_ms=$_lastTurnR2Ms '
          'llm_ms=$_lastTurnLlmMs tts_ms=$usedTtsMs total_turn_ms=$totalTurnMs '
          'tools="$_lastTurnTools" '
          'stt_transcript="${_lastTurnTranscript.replaceAll('"', "'")}" '
          'llm_provider=$_lastTurnLlmProvider llm_model=$_lastTurnLlmModel tts_provider=$usedTtsProvider '
          'tts_speaker=$usedTtsSpeaker tts_chars=$usedTtsChars '
          'cost_inr=${usedCostInr.toStringAsFixed(4)} mp3_bytes=$usedAudioBytes '
          'fallback=$usedFallback',
        );
      }
      if (mounted) {
        setState(() {
          _busyState = _AssistantBusyState.idle;
          _isSpeaking = false;
          _isListening = !_isMuted && !_isPaused;
          if (reply.trim().isNotEmpty) {
            _liveCaption = reply.trim();
          }
        });
        _emitVoiceSessionState();
      }
      _lastSpokenEndedAt = DateTime.now();
      await Future<void>.delayed(const Duration(milliseconds: 240));
      if (_current(id) && !_isPaused && !_isMuted) {
        if (_usingVadCapture) {
          _vad.reset();
          _startPulse();
        } else {
          unawaited(_listen(id));
        }
      }
    } catch (error) {
      debugPrint('Assistant voice playback failed: $error');
      _lastSpokenEndedAt = DateTime.now();
      if (_current(id) && !_isPaused && !_isMuted) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        if (_current(id)) {
          if (_usingVadCapture) {
            _vad.reset();
            _startPulse();
          } else {
            unawaited(_listen(id));
          }
        }
      }
    }
  }

  Future<void> _listen(int id) async {
    if (_usingVadCapture) {
      debugPrint('[BoloDiag] blocked _listen() while _usingVadCapture=true');
      return;
    }
    if (!_current(id)) return;
    final isHi = AppStateProvider.of(context).isHindi;
    setState(() {
      _isSpeaking = false;
      _isListening = true;
    });
    _emitVoiceSessionState();
    _startPulse();
    try {
      final turn = await _assistantChannel
          .invokeMapMethod<String, dynamic>('assistantListen', {
        'locale': _selectedLocaleId.replaceAll('_', '-'),
      }).timeout(const Duration(seconds: 55));
      if (!_current(id)) return;
      _stopPulse();
      if (turn == null) {
        await Future<void>.delayed(const Duration(milliseconds: 360));
        if (_current(id)) unawaited(_listen(id));
        return;
      }
      await _acceptTurn(id, turn);
    } on PlatformException catch (e) {
      if (!_current(id)) return;
      _stopPulse();
      if (e.code == 'speech_9' || e.code == 'speech_3') {
        _endVoice(
          hint: VoiceService.formatFriendlySpeechError(
            e.code == 'speech_9' ? 'permission' : 'audio',
            isHi: isHi,
          ),
        );
        return;
      }
      await _listenViaVoiceServiceFallback(id, isHi);
    } on MissingPluginException {
      if (!_current(id)) return;
      _stopPulse();
      await _listenViaVoiceServiceFallback(id, isHi);
    } catch (_) {
      if (_current(id)) {
        _stopPulse();
        await _listenViaVoiceServiceFallback(id, isHi);
      }
    }
  }

  Future<void> _listenViaVoiceServiceFallback(int id, bool isHi) async {
    if (!_current(id)) return;
    final completer = Completer<String>();
    var latest = '';
    final ok = await VoiceService.instance.startListening(
      localeId: _selectedLocaleId,
      listenMode: stt.ListenMode.dictation,
      listenFor: const Duration(seconds: 15),
      pauseFor: const Duration(seconds: 3),
      onResult: (txt, isFinal) {
        if (txt.trim().isNotEmpty) latest = txt.trim();
        if (isFinal && !completer.isCompleted) {
          completer.complete(latest);
        }
      },
      onStatus: (s) {
        if ((s == 'done' || s == 'notListening') && !completer.isCompleted) {
          completer.complete(latest);
        }
      },
      onError: (_) {
        if (!completer.isCompleted) completer.complete(latest);
      },
    );
    if (!ok) {
      if (_current(id)) {
        _endVoice(
          hint: VoiceService.formatFriendlySpeechError('unavailable', isHi: isHi),
        );
      }
      return;
    }
    final spokenText = await completer.future.timeout(
      const Duration(seconds: 18),
      onTimeout: () => latest,
    );
    if (!_current(id)) return;
    await _acceptTurn(id, {'text': spokenText});
  }

  Future<void> _acceptTurn(int id, Map<String, dynamic> turn) async {
    final text = (turn['text'] as String? ?? '').trim();
    final isNoise = _isNoiseOrUnrecognizedUtterance(text);
    final isEcho = text.isNotEmpty && !isNoise && _isLikelySelfEcho(text);
    if (text.isEmpty || isNoise || isEcho) {
      debugPrint(
        '[BoloDiag] acceptTurn dropped text="$text" '
        'reason=${text.isEmpty ? "empty" : (isNoise ? "noise" : "self_echo")} '
        'vad=$_usingVadCapture',
      );
      await Future<void>.delayed(const Duration(milliseconds: 220));
      if (!_current(id)) return;
      // Single mic owner: never launch SpeechRecognizer while BoloLiveAudioEngine owns the mic.
      if (_usingVadCapture) {
        if (mounted) {
          setState(() {
            _busyState = _AssistantBusyState.idle;
            _isSpeaking = false;
            _isListening = !_isMuted && !_isPaused;
            _liveCaption = '';
          });
          _emitVoiceSessionState();
        }
        _vad.reset();
        _startPulse();
        return;
      }
      unawaited(_listen(id));
      return;
    }
    final state = AppStateProvider.of(context);
    final lang = state.boloLanguage == 'hi'
        ? TurnLanguage.hindi
        : (state.boloLanguage == 'en'
            ? TurnLanguage.english
            : turnLanguage(text, turn['language'] as String?));
    _selectedLocaleId = lang == TurnLanguage.english ? 'en_IN' : 'hi_IN';
    setState(() {
      _isListening = false;
      _isSpeaking = false;
      _busyState = _AssistantBusyState.thinking;
    });
    _emitVoiceSessionState();

    if (_isDirectPaymentRequest(text) || _isPlaceOrderRequest(text)) {
      _voiceHistory.add({'role': 'user', 'text': text});
      _lastTurnLlmProvider = 'policy_guard';
      _lastTurnLlmModel = '';
      await _continueVoiceWithReply(
        id,
        _openCartRefusalReply(lang),
        lang,
        type: 'open_cart',
        intent: 'CANNOT_PLACE_ORDER',
        addBubble: false,
      );
      return;
    }

    final serverTtsActive =
        state.boloCapabilities?['uses_server_tts'] == true ||
            state.boloUsage?['uses_server_tts'] == true;
    final history = _buildVoiceHistoryPayload();
    final cartSnapshot = _cartSnapshotPayload(state, state.isHindi);
    final searchSnapshot = _search.toContextJson(_focusedMatches);

    Map<String, dynamic>? data;
    int errStatus = 0;
    String? errMsg;
    var sentenceBuf = '';
    var streamedSentences = 0;
    var lastSpokenLen = 0;
    final tLlm = Stopwatch()..start();

    await for (final ev in state.apiClient.streamAssistantConversation(
      query: text,
      turnType: 'user',
      preferredLanguage: _effectiveConversationLang(state),
      preferredVoice: state.preferredVoice,
      latitude: state.hasConfirmedAddress ? state.selectedAddress.latitude : null,
      longitude: state.hasConfirmedAddress ? state.selectedAddress.longitude : null,
      history: history,
      cartItems: cartSnapshot.isNotEmpty ? cartSnapshot : null,
      activeSearch: searchSnapshot,
      sessionState: _boloSessionState,
    )) {
      if (!_current(id)) return;
      final evType = ev['type']?.toString();
      if (evType == 'delta') {
        final chunk = ev['delta']?.toString() ?? '';
        if (chunk.isNotEmpty) {
          sentenceBuf += chunk;
          // Only stream-speak via device TTS when server neural TTS (edge_tts) is inactive,
          // preventing robotic device TTS from racing ahead of the neural MP3 reply.
          final splitMatch = !serverTtsActive
              ? RegExp(r'^(.{14,}?[.!?।])\s+(.*)$', dotAll: true).firstMatch(sentenceBuf)
              : null;
          if (splitMatch != null && _voiceOutputEnabled) {
            final toSpeak = splitMatch.group(1)!.trim();
            sentenceBuf = splitMatch.group(2) ?? '';
            if (toSpeak.isNotEmpty) {
              if (streamedSentences == 0 && mounted) {
                setState(() {
                  _busyState = _AssistantBusyState.idle;
                  _isSpeaking = true;
                });
                _emitVoiceSessionState();
              }
              streamedSentences++;
              lastSpokenLen += toSpeak.length;
              unawaited(_assistantChannel.invokeMethod<bool>('speak', {
                'text': toSpeak,
                'isHindi': lang != TurnLanguage.english,
                'voiceGender': state.preferredVoice,
                if (streamedSentences > 1) 'queue': true,
              }).catchError((_) => false));
            }
          }
        }
      } else if (evType == 'status' && ev['status'] == 'searching') {
        unawaited(_playSearchFillerIfAvailable(id, lang));
      } else if (evType == 'final') {
        data = ev;
      } else if (evType == 'error') {
        errStatus = (ev['statusCode'] as num?)?.toInt() ?? 500;
        errMsg = ev['errorMessage']?.toString();
      }
    }
    tLlm.stop();
    if (!_current(id)) return;
    _lastTurnLlmMs = tLlm.elapsedMilliseconds;
    _lastTurnR1Ms = (data?['gemini_r1_ms'] as num?)?.toInt() ?? 0;
    _lastTurnDbToolMs = (data?['db_tool_ms'] as num?)?.toInt() ?? 0;
    _lastTurnR2Ms = (data?['gemini_r2_ms'] as num?)?.toInt() ?? 0;
    _lastTurnTools = data?['tool_names'] is List
        ? (data!['tool_names'] as List).join(',')
        : '';
    _lastTurnLlmProvider = data?['ai_provider']?.toString() ?? 'none';
    _lastTurnLlmModel = data?['llm_model']?.toString() ?? '';
    debugPrint(
      '[BoloDiag] stream query="$text" errStatus=$errStatus r1_ms=$_lastTurnR1Ms db_tool_ms=$_lastTurnDbToolMs '
      'r2_ms=$_lastTurnR2Ms llm_ms=$_lastTurnLlmMs tools="$_lastTurnTools" '
      'provider=$_lastTurnLlmProvider model=$_lastTurnLlmModel action=${data?['action'] ?? "none"} '
      'reply="${(data?['reply']?.toString() ?? '').replaceAll('\n', ' ')}"',
    );

    final isServerOrNetworkFallback =
        data == null && (errStatus == 0 || errStatus >= 500);
    if (isServerOrNetworkFallback) {
      _voiceHistory.add({'role': 'user', 'text': text});
      if (_isPureGreetingUtterance(text)) {
        final greetReply = _localized(
          lang,
          'Hello! What would you like to order today?',
          'नमस्ते! आज आपको कौन सा सामान चाहिए?',
          'Namaste! Aaj aapko kaun sa samaan chahiye?',
        );
        await _continueVoiceWithReply(id, greetReply, lang, addBubble: false);
        return;
      }
      if (mounted) {
        setState(() => _busyState = _AssistantBusyState.searchingStores);
        _emitVoiceSessionState();
      }
      await _searchAndReply(id, text, lang);
      return;
    }
    if (data == null && errStatus == 429) {
      _applyLimitReachedState(null);
      return;
    }
    if (data == null) {
      _endVoice(
        hint: _voiceErrorFor(
          lang,
          statusCode: errStatus > 0 ? errStatus : 500,
          errorMessage: errMsg,
        ),
      );
      return;
    }
    if (data['action'] == 'limit_reached' || data['limit_reached'] == true) {
      final limInfo = data['limit_info'] is Map
          ? Map<String, dynamic>.from(data['limit_info'] as Map)
          : null;
      _applyLimitReachedState(limInfo);
      return;
    }
    _voiceHistory.add({'role': 'user', 'text': text});
    if (data['session_state'] is Map) {
      _boloSessionState = Map<String, dynamic>.from(data['session_state'] as Map);
    }

    if (data['ui_events'] is List) {
      for (final rawEv in (data['ui_events'] as List)) {
        if (rawEv is Map) {
          await _applyLiveUiEvent(Map<String, dynamic>.from(rawEv));
        }
      }
      if (!_current(id)) return;
    }

    final action = data['action']?.toString();
    final backendLangStr = data['detected_language']?.toString();
    final effLang = state.boloLanguage == 'hi'
        ? TurnLanguage.hindi
        : (state.boloLanguage == 'en'
            ? TurnLanguage.english
            : switch (backendLangStr) {
                'hi' => TurnLanguage.hindi,
                'hinglish' => TurnLanguage.hinglish,
                'en' => TurnLanguage.english,
                _ => lang,
              });
    _selectedLocaleId = effLang == TurnLanguage.english ? 'en_IN' : 'hi_IN';
    final targetQuery = data['target_query']?.toString().trim();
    final rawQty = data['quantity'];
    final quantity = rawQty is num ? rawQty.toInt() : int.tryParse('$rawQty');
    final packSize = data['pack_size']?.toString().trim();

    if (action == 'track_order') {
      await _handleTrackOrderAction(id, effLang, spokenMode: true);
      return;
    }
    if (action == 'find_stores') {
      await _handleFindStoresAction(id, effLang, spokenMode: true);
      return;
    }
    if (action == 'monthly_ration') {
      await _handleMonthlyRationAction(id, effLang, spokenMode: true);
      return;
    }
    if (action == 'recommend_products') {
      await _handleRecommendProductsAction(id, effLang, spokenMode: true);
      return;
    }
    if (action == 'open_cart') {
      final refusal = (data['reply']?.toString().trim().isNotEmpty == true)
          ? data['reply'].toString().trim()
          : _openCartRefusalReply(effLang);
      await _continueVoiceWithReply(
        id,
        refusal,
        effLang,
        type: 'open_cart',
        intent: 'CANNOT_PLACE_ORDER',
        addBubble: false,
      );
      return;
    }
    if (action == 'navigate_checkout') {
      await _continueVoiceWithReply(
        id,
        _openCartRefusalReply(effLang),
        effLang,
        type: 'open_cart',
        intent: 'CANNOT_PLACE_ORDER',
        addBubble: false,
      );
      return;
    }

    if (action == 'catalog_search' ||
        (action == 'cart_add' && !_hasExplicitVoiceAddIntent(text) && _focusedMatches.isEmpty)) {
      final catalogQuery = action == 'catalog_search'
          ? (data['catalog_query']?.toString().trim() ?? '')
          : (targetQuery?.isNotEmpty == true
              ? targetQuery!
              : (data['catalog_query']?.toString().trim() ?? text));
      if (catalogQuery.isEmpty) {
        _endVoice(hint: _voiceErrorFor(effLang));
        return;
      }
      if (mounted) {
        setState(() => _busyState = _AssistantBusyState.searchingStores);
        _emitVoiceSessionState();
      }
      await _searchAndReply(
        id,
        catalogQuery,
        effLang,
        packSizeHint: packSize,
      );
    } else if (action == 'cart_add' ||
        action == 'cart_update' ||
        action == 'cart_remove' ||
        action == 'cart_show' ||
        action == 'cart_clear') {
      if (mounted && action != 'cart_show') {
        setState(() => _busyState = _AssistantBusyState.updatingCart);
        _emitVoiceSessionState();
      }
      await _handleVoiceCartAction(
        id,
        action!,
        effLang,
        targetQuery: (targetQuery != null && targetQuery.isNotEmpty)
            ? targetQuery
            : data['catalog_query']?.toString().trim(),
        spokenText: text,
        quantity: quantity,
        packSize: packSize,
      );
    } else if (action == 'conversation') {
      final reply = data['reply']?.toString().trim() ?? '';
      if (reply.isEmpty) {
        _endVoice(hint: _voiceErrorFor(effLang));
        return;
      }
      if (streamedSentences > 0 && lastSpokenLen > 0) {
        // Speak remaining tail of streamed reply without repeating prefix, keeping full reply in history.
        final tail = sentenceBuf.trim().isNotEmpty ? sentenceBuf.trim() : '';
        setState(() {
          _voiceHistory.add({'role': 'assistant', 'text': reply});
          _busyState = _AssistantBusyState.idle;
          _isSpeaking = _voiceOutputEnabled;
        });
        _emitVoiceSessionState();
        await _speakAndListen(
          id,
          tail,
          effLang,
          alreadySpokenPrefix: tail.isNotEmpty,
        );
      } else {
        await _continueVoiceWithReply(id, reply, effLang, addBubble: false);
      }
    } else {
      _endVoice(hint: _voiceErrorFor(effLang));
    }
  }

  Future<void> _handleTrackOrderAction(int id, TurnLanguage lang, {required bool spokenMode}) async {
    final state = AppStateProvider.of(context);
    await state.fetchOrders();
    if (!mounted || (spokenMode && !_current(id))) return;
    final all = state.myOrders.where(state.isOrderConfirmedForDisplay).toList();
    final active = all.where((o) {
      final s = o.status.trim().toUpperCase();
      return s != 'DELIVERED' && s != 'CANCELLED' && s != 'REJECTED' && s != 'RETURNED';
    }).toList();
    final delivered = all.where((o) => o.status.trim().toUpperCase() == 'DELIVERED').toList();

    if (active.length == 1) {
      final ord = active.first;
      final reply = _localized(
        lang,
        'Opening live tracking for your order from ${ord.storeName}.',
        '${ord.storeName} से आपके ऑर्डर की लाइव ट्रैकिंग खोल रहा हूँ।',
        '${ord.storeName} ke order ki live tracking khol raha hoon.',
      );
      if (spokenMode) {
        if (_voiceOutputEnabled) {
          unawaited(_assistantChannel.invokeMethod<bool>('speak', {'text': reply, 'isHindi': lang != TurnLanguage.english}));
        }
        _endVoice();
      } else {
        setState(() => _messages.add({'sender': 'assistant', 'text': reply, 'type': 'text', 'time': DateTime.now()}));
      }
      if (!mounted) return;
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => OrderTrackingScreen(order: ord)));
      return;
    }

    if (active.length > 1) {
      final reply = _localized(
        lang,
        'You have ${active.length} active orders. Please select the order you want to track.',
        'आपके ${active.length} चालू ऑर्डर हैं। कृपया वह ऑर्डर चुनें जिसे ट्रैक करना है।',
        'Aapke ${active.length} active orders hain. Track karne ke liye select karein.',
      );
      final orderCards = active.map((o) => {
        'id': o.id,
        'store_name': o.storeName,
        'status': o.status,
        'total_amount': o.totalAmount,
        'item_count': o.items.length,
        'order_obj': o,
      }).toList();
      if (spokenMode) {
        setState(() {
          _voiceSpotlight = {'text': reply, 'type': 'orders', 'orders': orderCards};
          _busyState = _AssistantBusyState.idle;
        });
        await _continueVoiceWithReply(id, reply, lang, type: 'orders', addBubble: false);
      } else {
        setState(() => _messages.add({'sender': 'assistant', 'text': reply, 'type': 'orders', 'orders': orderCards, 'time': DateTime.now()}));
      }
      return;
    }

    if (delivered.isNotEmpty) {
      final ord = delivered.first;
      final reply = _localized(
        lang,
        'Opening details for your delivered order from ${ord.storeName}.',
        '${ord.storeName} से डिलीवर हो चुके ऑर्डर का विवरण खोल रहा हूँ।',
        '${ord.storeName} ke delivered order ki details khol raha hoon.',
      );
      if (spokenMode) {
        if (_voiceOutputEnabled) {
          unawaited(_assistantChannel.invokeMethod<bool>('speak', {'text': reply, 'isHindi': lang != TurnLanguage.english}));
        }
        _endVoice();
      } else {
        setState(() => _messages.add({'sender': 'assistant', 'text': reply, 'type': 'text', 'time': DateTime.now()}));
      }
      if (!mounted) return;
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => OrderTrackingScreen(order: ord)));
      return;
    }

    final emptyReply = _localized(
      lang,
      "You don't have any orders yet. Tell me what groceries you'd like to shop for!",
      'अभी आपका कोई ऑर्डर नहीं है। बताइए आज क्या सामान ढूँढें?',
      'Abhi aapka koi order nahi hai. Bataiye kya saaman chahiye?',
    );
    if (spokenMode) {
      await _continueVoiceWithReply(id, emptyReply, lang, addBubble: false);
    } else {
      setState(() => _messages.add({'sender': 'assistant', 'text': emptyReply, 'type': 'text', 'time': DateTime.now()}));
      if (_voiceOutputEnabled) VoiceService.instance.speak(emptyReply, isHindi: lang != TurnLanguage.english);
    }
  }

  Future<void> _handleFindStoresAction(int id, TurnLanguage lang, {required bool spokenMode}) async {
    final state = AppStateProvider.of(context);
    if (spokenMode) {
      if (!await _ensureCatalogLoaded(id, lang)) return;
    } else {
      await state.refreshBrowseCatalogIfNeeded();
    }
    if (!mounted || (spokenMode && !_current(id))) return;
    final openStores = state.browseStores.where((s) => s.isOnline).toList();
    final stores = openStores.isNotEmpty ? openStores : state.browseStores;
    if (stores.isEmpty) {
      final msg = _localized(
        lang,
        'No nearby stores were found for your selected address yet.',
        'आपके चुने पते के पास अभी कोई दुकान उपलब्ध नहीं मिली।',
        'Selected address ke paas abhi koi dukaan nahi mili.',
      );
      if (spokenMode) {
        await _continueVoiceWithReply(id, msg, lang, addBubble: false);
      } else {
        setState(() => _messages.add({'sender': 'assistant', 'text': msg, 'type': 'text', 'time': DateTime.now()}));
      }
      return;
    }
    final topNames = stores.take(3).map((s) => s.shopName).join(', ');
    final reply = _localized(
      lang,
      'Here are ${stores.length} nearby store(s): $topNames. Tap any store to browse items.',
      'यहाँ ${stores.length} नज़दीकी दुकानें हैं: $topNames।',
      'Paas mein ${stores.length} dukaan hain: $topNames.',
    );
    final storeList = stores.take(5).toList();
    if (spokenMode) {
      setState(() {
        _voiceSpotlight = {'text': reply, 'type': 'stores', 'stores': storeList};
        _busyState = _AssistantBusyState.idle;
      });
      await _continueVoiceWithReply(id, reply, lang, type: 'stores', addBubble: false);
    } else {
      setState(() => _messages.add({'sender': 'assistant', 'text': reply, 'type': 'stores', 'stores': storeList, 'time': DateTime.now()}));
    }
  }

  Future<void> _handleMonthlyRationAction(int id, TurnLanguage lang, {required bool spokenMode}) async {
    final reply = _localized(
      lang,
      'Opening your Monthly Grocery List.',
      'आपकी मासिक राशन सूची खोल रहा हूँ।',
      'Aapki Monthly Grocery List khol raha hoon.',
    );
    if (spokenMode) {
      if (_voiceOutputEnabled) {
        unawaited(_assistantChannel.invokeMethod<bool>('speak', {'text': reply, 'isHindi': lang != TurnLanguage.english}));
      }
      _endVoice();
    } else {
      setState(() => _messages.add({'sender': 'assistant', 'text': reply, 'type': 'text', 'time': DateTime.now()}));
    }
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => MonthlyRationScreen(onNavigateTab: widget.onTabChange)),
    );
  }

  Future<void> _handleRecommendProductsAction(int id, TurnLanguage lang, {required bool spokenMode}) async {
    final state = AppStateProvider.of(context);
    if (spokenMode) {
      if (!await _ensureCatalogLoaded(id, lang)) return;
    } else {
      await state.refreshBrowseCatalogIfNeeded();
    }
    if (!mounted || (spokenMode && !_current(id))) return;
    final inStock = state.browseProductsByStore.values
        .expand((list) => list)
        .where((p) => p.inStock && p.stockQuantity > 0)
        .take(6)
        .toList();
    final matches = inStock
        .map((p) => AssistantSearchMatch(
              product: p,
              packs: 1,
              effectiveUnit: p.unit,
              unitPrice: p.price,
              totalPrice: p.price,
              availableStock: p.stockQuantity,
            ))
        .toList();
    _focusedMatches = matches;
    final cards = _cardsFromMatches(matches, state);
    final summary = matches.take(2).map((m) => _matchSpeakSummary(m, state, lang)).join('; ');
    final reply = cards.isEmpty
        ? _localized(lang, 'No recommendations available nearby yet.', 'अभी पास में कोई सुझाव उपलब्ध नहीं है।', 'Abhi koi recommendation available nahi hai.')
        : _localized(
            lang,
            'Here are popular items nearby: $summary. Would you like me to add any to your cart?',
            'यहाँ नज़दीकी लोकप्रिय सामान हैं: $summary। क्या मैं इन्हें कार्ट में जोड़ दूँ?',
            'Ye popular items paas mein mil rahe hain: $summary. Kya cart mein add karoon?',
          );
    if (spokenMode) {
      await _continueVoiceWithReply(id, reply, lang, type: cards.isEmpty ? 'text' : 'candidates', candidates: cards, addBubble: false);
    } else {
      setState(() => _messages.add({'sender': 'assistant', 'text': reply, 'type': cards.isEmpty ? 'text' : 'candidates', 'candidates': cards, 'time': DateTime.now()}));
    }
  }

  List<Map<String, dynamic>> _cardsFromMatches(
    List<AssistantSearchMatch> matches,
    CustomerAppState state,
  ) {
    final stores = {for (final s in state.browseStores) s.id: s};
    return matches.take(8).map((m) {
      final st = stores[m.product.storeId];
      return {
        ...m.product.toJson(),
        'unit': m.effectiveUnit,
        'price': m.unitPrice,
        'stock_quantity': m.availableStock,
        'requested_count': m.packs,
        if (m.variant != null) 'variant': m.variant!.toJson(),
        'store_name': st?.shopName,
        'store_latitude': st?.latitude,
        'store_longitude': st?.longitude,
      };
    }).toList();
  }

  String _matchSpeakSummary(
    AssistantSearchMatch m,
    CustomerAppState state,
    TurnLanguage lang,
  ) {
    final name = state.isHindi ? m.product.nameHi : m.product.nameEn;
    final total = '₹${m.totalPrice.toStringAsFixed(2)}';
    final packText = '${m.packs > 1 ? "${m.packs} × " : ""}${m.effectiveUnit}';
    return switch (lang) {
      TurnLanguage.hindi =>
        '$name, $packText (स्टॉक में ${m.availableStock} पैक), $total',
      TurnLanguage.hinglish =>
        '$name, $packText (${m.availableStock} stock mein), $total',
      TurnLanguage.english =>
        '$name, $packText, ${m.availableStock} in stock, $total',
    };
  }

  Future<bool> _ensureCatalogLoaded(int id, TurnLanguage lang) async {
    final state = AppStateProvider.of(context);
    final incomplete = state.browseStores.any(
      (s) => !state.browseProductsByStore.containsKey(s.id),
    );
    try {
      await state
          .refreshBrowseCatalogIfNeeded(force: incomplete)
          .timeout(const Duration(seconds: 25));
    } catch (error, stackTrace) {
      debugPrint('Assistant catalog refresh failed: $error\n$stackTrace');
      if (!_current(id)) return false;
      _endVoice(
        hint: _localized(
          lang,
          'Could not load the catalog. Check your connection or type below.',
          'कैटलॉग लोड नहीं हुआ। कनेक्शन जाँचें या नीचे लिखें।',
          'Catalog load नहीं हुआ। Connection check करें या नीचे type करें।',
        ),
      );
      return false;
    }
    if (!_current(id)) return false;
    final catalog = state.browseProductsByStore;
    if (!state.hasCurrentBrowseCatalog ||
        state.browseStores.any((store) => !catalog.containsKey(store.id))) {
      _endVoice(
        hint: _localized(
          lang,
          'Could not load the catalog. Check your connection or type below.',
          'कैटलॉग लोड नहीं हुआ। कनेक्शन जाँचें या नीचे लिखें।',
          'Catalog load नहीं हुआ। Connection check करें या नीचे type करें।',
        ),
      );
      return false;
    }
    return true;
  }

  Future<void> _searchAndReply(
    int id,
    String text,
    TurnLanguage lang, {
    String? packSizeHint,
  }) async {
    final state = AppStateProvider.of(context);
    String reply;
    List<Map<String, dynamic>> cards = [];
    var queryText = text.trim();
    if (packSizeHint != null &&
        packSizeHint.isNotEmpty &&
        !queryText.toLowerCase().contains(packSizeHint.toLowerCase())) {
      queryText = '$packSizeHint $queryText';
    }

    if (queryText.isEmpty) {
      _focusedMatches = const [];
      reply = _localized(
        lang,
        'What product should I look for?',
        'कौन सा सामान ढूँढूँ?',
        'कौन सा product ढूँढूँ?',
      );
    } else if (!state.hasConfirmedAddress) {
      _focusedMatches = const [];
      reply = _localized(
        lang,
        'Please select your delivery address to search nearby stores.',
        'आस-पास का सामान खोजने के लिए डिलीवरी पता चुनें।',
        'Nearby stores देखने के लिए delivery address चुनें।',
      );
    } else {
      if (!await _ensureCatalogLoaded(id, lang)) return;
      final allProducts =
          state.browseProductsByStore.values.expand((p) => p).toList();
      final clauses = queryText
          .split(RegExp(r'\s*(?:\band\b|\baur\b|\btatha\b|और|,)\s*', caseSensitive: false))
          .map((c) => c.trim())
          .where((c) => c.isNotEmpty)
          .toList();
      List<AssistantSearchMatch>? matches;
      if (clauses.length > 1) {
        final combined = <AssistantSearchMatch>[];
        final seenIds = <String>{};
        for (final cl in clauses) {
          final partSearch = AssistantSearch();
          final partMatches = partSearch.findMatches(cl, allProducts);
          if (partMatches != null && partMatches.isNotEmpty) {
            for (final pm in partMatches.take(2)) {
              if (seenIds.add(pm.product.id)) combined.add(pm);
            }
          }
        }
        if (combined.isNotEmpty) matches = combined;
      }
      matches ??= _search.findMatches(queryText, allProducts);
      if (matches == null) {
        _focusedMatches = const [];
        reply = _localized(
          lang,
          'Which product and quantity would you like?',
          'आपको कौन सा सामान और कितनी मात्रा चाहिए?',
          'Aapko kaun sa product aur kitni quantity chahiye?',
        );
      } else if (matches.isEmpty) {
        final alts = _search.alternatives(allProducts);
        _focusedMatches = alts;
        if (alts.isEmpty) {
          reply = _localized(
            lang,
            'No matching product is available nearby.',
            'आस-पास ऐसा कोई सामान उपलब्ध नहीं मिला।',
            'Nearby कोई matching product उपलब्ध नहीं मिला।',
          );
        } else {
          cards = _cardsFromMatches(alts, state);
          final altText =
              alts.take(2).map((m) => _matchSpeakSummary(m, state, lang)).join('; ');
          reply = _localized(
            lang,
            'No exact match found for that size or budget, but available in-stock alternatives are: $altText. Would you like me to add any to your cart?',
            'उस पैक या बजट में पूरा मैच नहीं मिला, लेकिन स्टॉक में ये विकल्प उपलब्ध हैं: $altText। क्या मैं इनमें से किसी को कार्ट में जोड़ दूँ?',
            'Us pack ya budget mein exact match nahi mila, lekin stock mein ye options hain: $altText. Kya cart mein add karoon?',
          );
        }
      } else {
        _focusedMatches = matches;
        cards = _cardsFromMatches(matches, state);
        final topText = _matchSpeakSummary(matches.first, state, lang);
        if (matches.length > 1) {
          final secondText = _matchSpeakSummary(matches[1], state, lang);
          reply = _localized(
            lang,
            'Here are the available products from nearby stores: $topText, and $secondText. Would you like me to add them to your cart?',
            'नज़दीकी दुकानों में यह उपलब्ध है: $topText, और $secondText। क्या मैं इन्हें आपके कार्ट में जोड़ दूँ?',
            'Paas ki dukaanon mein ye mila: $topText, aur $secondText. Kya main inhein cart mein add kar doon?',
          );
        } else {
          reply = _localized(
            lang,
            'I found $topText. Would you like me to add it to your cart?',
            'यह मिला: $topText। क्या मैं इसे आपके कार्ट में जोड़ दूँ?',
            'Ye mila: $topText. Kya main isse cart mein add kar doon?',
          );
        }
      }
    }
    await _continueVoiceWithReply(
      id,
      reply,
      lang,
      type: cards.isEmpty ? 'text' : 'candidates',
      candidates: cards,
      addBubble: false,
    );
  }

  GBCartItem? _resolveCartTarget(
    CustomerAppState state,
    String? targetQuery,
    TurnLanguage lang, {
    required void Function(String clarification) onAmbiguous,
  }) {
    final items = state.cartItems;
    if (items.isEmpty) return null;
    final q = (targetQuery ?? '').trim().toLowerCase();
    final isPronounOnly = q.isEmpty ||
        RegExp(r'^(that|it|this|one|them|isko|isse|usko|usse|इसे|इसको|उसे)$')
            .hasMatch(q);

    if (!isPronounOnly) {
      final tokens = q
          .split(RegExp(r'[^a-z0-9\u0900-\u097f]+'))
          .where((t) => t.length >= 2)
          .toList();
      final hits = items.where((it) {
        final hay =
            '${it.product.nameEn} ${it.product.nameHi} ${it.product.brand ?? ''}'
                .toLowerCase();
        return hay.contains(q) ||
            (tokens.isNotEmpty && tokens.every(hay.contains));
      }).toList();
      if (hits.length == 1) return hits.first;
      if (hits.length > 1) {
        final names = hits
            .take(3)
            .map((e) => state.isHindi ? e.product.nameHi : e.product.nameEn)
            .join(', ');
        onAmbiguous(_localized(
          lang,
          'You have multiple matching items in your cart ($names). Which one do you mean?',
          'आपके कार्ट में इससे मिलते-जुलते कई सामान हैं ($names)। आपका मतलब किससे है?',
          'Cart mein multiple matching items hain ($names). Kaunsa item?',
        ));
        return null;
      }
      return null;
    }

    if (items.length == 1) return items.first;
    final names = items
        .take(3)
        .map((e) => state.isHindi ? e.product.nameHi : e.product.nameEn)
        .join(', ');
    onAmbiguous(_localized(
      lang,
      'You have multiple items in your cart ($names). Which item should I update?',
      'आपके कार्ट में कई सामान हैं ($names)। किस सामान को बदलना है?',
      'Aapke cart mein multiple items hain ($names). Kaunse item ko change karna hai?',
    ));
    return null;
  }

  Future<void> _handleVoiceCartAction(
    int id,
    String action,
    TurnLanguage lang, {
    String? targetQuery,
    String? spokenText,
    int? quantity,
    String? packSize,
  }) async {
    final state = AppStateProvider.of(context);
    final isHi = state.isHindi;

    if (action == 'cart_show') {
      final reply = _revisedCartTotalText(state, lang);
      await _continueVoiceWithReply(
        id,
        reply,
        lang,
        type: 'cart_summary',
        addBubble: false,
      );
      return;
    }

    if (action == 'cart_clear') {
      final prevStoreId = state.currentCartStoreId;
      state.clearCart();
      _lastCartTargetKey = null;
      final synced = prevStoreId != null
          ? await _syncAuthenticatedCartIfLoggedIn(state, storeId: prevStoreId)
          : null;
      if (!_current(id)) return;
      final reply = _revisedCartTotalText(state, lang, syncData: synced);
      await _continueVoiceWithReply(id, reply, lang, addBubble: false);
      return;
    }

    if (action == 'cart_add') {
      if (!state.hasConfirmedAddress) {
        await _continueVoiceWithReply(
          id,
          _localized(
            lang,
            'Please select your delivery address before adding items.',
            'सामान जोड़ने से पहले कृपया डिलीवरी पता चुनें।',
            'Items add करने से पहले delivery address चुनें।',
          ),
          lang,
        );
        return;
      }
      if (!await _ensureCatalogLoaded(id, lang)) return;
      final catalog = state.browseProductsByStore.values.expand((p) => p);
      List<AssistantSearchMatch> targets = const [];
      final cleanTarget = (targetQuery ?? '').trim();
      final isPronounTarget = cleanTarget.isEmpty ||
          RegExp(r'^(that|it|this|them|isko|isse|usko)$', caseSensitive: false)
              .hasMatch(cleanTarget);

      if (!isPronounTarget && _focusedMatches.isNotEmpty) {
        final ordinalIdx =
            AssistantSearch.resolveOrdinalIndex('$cleanTarget ${spokenText ?? ''}');
        if (ordinalIdx != null) {
          final clamped = ordinalIdx < 0
              ? _focusedMatches.length - 1
              : ordinalIdx.clamp(0, _focusedMatches.length - 1);
          targets = [_focusedMatches[clamped]];
        } else {
          final low = cleanTarget.toLowerCase();
          final focusedHits = _focusedMatches
              .where((m) =>
                  m.product.nameEn.toLowerCase().contains(low) ||
                  m.product.nameHi.toLowerCase().contains(low))
              .toList();
          targets = focusedHits.isNotEmpty
              ? focusedHits
              : _search.resolveTargetMatches(
                  cleanTarget,
                  catalog,
                  packSize: packSize,
                  explicitQty: quantity,
                );
        }
      } else if (!isPronounTarget) {
        targets = _search.resolveTargetMatches(
          cleanTarget,
          catalog,
          packSize: packSize,
          explicitQty: quantity,
        );
      } else {
        final ordinalIdx = AssistantSearch.resolveOrdinalIndex(spokenText ?? '');
        if (ordinalIdx != null && _focusedMatches.isNotEmpty) {
          final clamped = ordinalIdx < 0
              ? _focusedMatches.length - 1
              : ordinalIdx.clamp(0, _focusedMatches.length - 1);
          targets = [_focusedMatches[clamped]];
        } else {
          targets = _focusedMatches;
        }
      }

      if (targets.isEmpty) {
        await _continueVoiceWithReply(
          id,
          _localized(
            lang,
            'Which product would you like me to add to your cart?',
            'आप किस सामान को कार्ट में जोड़ना चाहते हैं?',
            'Kaunsa product cart mein add karna hai?',
          ),
          lang,
        );
        return;
      }

      final wantsBatchAdd = RegExp(
        r'\b(them|both|all|inhein|dono|sab)\b|सभी|दोनों|इन्हें',
        caseSensitive: false,
      ).hasMatch((spokenText ?? '').toLowerCase());
      if (targets.length > 1 && wantsBatchAdd) {
        final addedSummaries = <Map<String, dynamic>>[];
        final storesMap = {for (final s in state.browseStores) s.id: s};
        for (final m in targets.take(4)) {
          if (m.requiresVariantSelection || m.availableStock <= 0) continue;
          final st = storesMap[m.product.storeId];
          final sName = st?.shopName ?? 'Nearby Store';
          final addCount = m.packs.clamp(1, m.availableStock);
          final before = state.getItemQuantity(m.product.id);
          for (int i = 0; i < addCount; i++) {
            if (!state.addToCart(m.product, sName, storeLatitude: st?.latitude, storeLongitude: st?.longitude, variant: m.variant)) break;
          }
          final added = state.getItemQuantity(m.product.id) - before;
          if (added > 0) {
            addedSummaries.add({
              'name': isHi ? m.product.nameHi : m.product.nameEn,
              'qty': added,
              'unit': m.effectiveUnit,
              'price': m.unitPrice,
              'store_name': sName,
            });
          }
        }
        if (addedSummaries.isNotEmpty) {
          final synced = state.currentCartStoreId != null
              ? await _syncAuthenticatedCartIfLoggedIn(state, storeId: state.currentCartStoreId!)
              : null;
          if (!_current(id)) return;
          final names = addedSummaries.map((a) => '${a['qty']} × ${a['name']}').join(', ');
          final totalStr = _revisedCartTotalText(state, lang, syncData: synced);
          await _continueVoiceWithReply(
            id,
            _localized(
              lang,
              'Added $names to your cart. $totalStr',
              'कार्ट में $names जोड़ दिया गया है। $totalStr',
              'Cart mein $names add kar diya hai. $totalStr',
            ),
            lang,
            type: 'added_items',
            intent: 'ADD_TO_CART',
            addBubble: false,
            addedItems: addedSummaries,
          );
          return;
        }
      }

      if (targets.length > 1) {
        final cards = _cardsFromMatches(targets, state);
        final names = targets
            .take(3)
            .map((m) =>
                '${isHi ? m.product.nameHi : m.product.nameEn} (${m.effectiveUnit}, ₹${m.unitPrice.toStringAsFixed(0)})')
            .join(', ');
        await _continueVoiceWithReply(
          id,
          _localized(
            lang,
            'I found multiple matching options: $names. Which one should I add?',
            'कई विकल्प मिले हैं: $names। इनमें से किसे कार्ट में जोड़ूँ?',
            'Multiple options mile hain: $names. Kaunsa add karoon?',
          ),
          lang,
          type: 'candidates',
          candidates: cards,
        );
        return;
      }

      final m = targets.first;
      if (m.requiresVariantSelection) {
        final cards = _cardsFromMatches([m], state);
        await _continueVoiceWithReply(
          id,
          _localized(
            lang,
            'Please specify which pack size of ${isHi ? m.product.nameHi : m.product.nameEn} you want.',
            'कृपया बताएं कि ${m.product.nameHi} का कौन-सा पैक साइज जोड़ना है।',
            '${m.product.nameEn} ka kaunsa pack size add karna hai?',
          ),
          lang,
          type: 'candidates',
          candidates: cards,
        );
        return;
      }

      final samePackAsSearch = _search.activeUnit != null &&
          (packSize == null ||
              packSize.isEmpty ||
              packSize.toLowerCase() == _search.activeUnit!.toLowerCase());
      final desiredPacks = (samePackAsSearch &&
              _focusedMatches.contains(m) &&
              (quantity == null || quantity == 1))
          ? m.packs
          : (quantity != null && quantity > 0 ? quantity : m.packs);

      if (desiredPacks > m.availableStock) {
        await _continueVoiceWithReply(
          id,
          _localized(
            lang,
            'Only ${m.availableStock} pack(s) of ${isHi ? m.product.nameHi : m.product.nameEn} (${m.effectiveUnit}) are in stock.',
            '${m.product.nameHi} (${m.effectiveUnit}) के केवल ${m.availableStock} पैक स्टॉक में उपलब्ध हैं।',
            '${m.product.nameEn} (${m.effectiveUnit}) ke sirf ${m.availableStock} pack stock mein hain.',
          ),
          lang,
        );
        return;
      }

      final stores = {for (final s in state.browseStores) s.id: s};
      final st = stores[m.product.storeId];
      final storeName = st?.shopName ?? 'Nearby Store';

      final beforeQty = m.variant != null
          ? state.getVariantQuantity(m.product.id, m.variant!.id)
          : state.getItemQuantity(m.product.id);
      for (int i = 0; i < desiredPacks; i++) {
        if (!state.addToCart(
          m.product,
          storeName,
          storeLatitude: st?.latitude,
          storeLongitude: st?.longitude,
          variant: m.variant,
        )) {
          break;
        }
      }
      final afterQty = m.variant != null
          ? state.getVariantQuantity(m.product.id, m.variant!.id)
          : state.getItemQuantity(m.product.id);
      final addedCount = afterQty - beforeQty;
      if (addedCount <= 0) {
        await _continueVoiceWithReply(
          id,
          _localized(
            lang,
            'Could not add ${m.product.nameEn} because available stock limit (${m.availableStock}) is reached.',
            '${m.product.nameHi} की अधिकतम स्टॉक सीमा (${m.availableStock}) पूरी हो चुकी है।',
            '${m.product.nameEn} ki stock limit (${m.availableStock}) poori ho chuki hai.',
          ),
          lang,
        );
        return;
      }

      _lastCartTargetKey = '${m.product.id}__${m.variant?.id ?? 'base'}__';
      final synced = await _syncAuthenticatedCartIfLoggedIn(
        state,
        storeId: m.product.storeId,
      );
      if (!_current(id)) return;
      final itemName = isHi ? m.product.nameHi : m.product.nameEn;
      final totalStr = _revisedCartTotalText(state, lang, syncData: synced);
      final changeReply = _localized(
        lang,
        'Added $addedCount × $itemName (${m.effectiveUnit}) to your cart. $totalStr',
        'कार्ट में $addedCount × $itemName (${m.effectiveUnit}) जोड़ दिया गया है। $totalStr',
        'Cart mein $addedCount × $itemName (${m.effectiveUnit}) add kar diya hai. $totalStr',
      );
      await _continueVoiceWithReply(
        id,
        changeReply,
        lang,
        type: 'added_items',
        intent: 'ADD_TO_CART',
        addBubble: false,
        addedItems: [
          {
            'name': itemName,
            'qty': addedCount,
            'total_in_cart': afterQty,
            'unit': m.effectiveUnit,
            'price': m.unitPrice,
            'store_name': storeName,
          }
        ],
      );
      return;
    }

    if (action == 'cart_update') {
      if (state.cartItems.isEmpty) {
        await _continueVoiceWithReply(
          id,
          _localized(
            lang,
            'Your cart is currently empty. What would you like to add?',
            'आपका कार्ट अभी खाली है। कौन-सा सामान जोड़ना है?',
            'Aapka cart abhi khali hai. Kya add karna hai?',
          ),
          lang,
        );
        return;
      }
      String? ambiguityMsg;
      final target = _resolveCartTarget(
        state,
        targetQuery,
        lang,
        onAmbiguous: (msg) => ambiguityMsg = msg,
      );
      if (ambiguityMsg != null) {
        await _continueVoiceWithReply(id, ambiguityMsg!, lang);
        return;
      }
      if (target == null) {
        await _continueVoiceWithReply(
          id,
          _localized(
            lang,
            'I could not find that item in your cart.',
            'वह सामान आपके कार्ट में नहीं मिला।',
            'Wo item aapke cart mein nahi mila.',
          ),
          lang,
        );
        return;
      }
      if (quantity == null || quantity < 1) {
        await _continueVoiceWithReply(
          id,
          _localized(
            lang,
            'How many packs of ${isHi ? target.product.nameHi : target.product.nameEn} would you like in your cart?',
            '${target.product.nameHi} के कितने पैक कार्ट में रखने हैं?',
            '${target.product.nameEn} ke kitne pack rakhne hain?',
          ),
          lang,
        );
        return;
      }
      final effStock =
          target.selectedVariant?.stockQuantity ?? target.product.stockQuantity;
      final itemName = isHi ? target.product.nameHi : target.product.nameEn;
      if (quantity > effStock) {
        await _continueVoiceWithReply(
          id,
          _localized(
            lang,
            'Only $effStock pack(s) of $itemName are in stock.',
            '$itemName के केवल $effStock पैक स्टॉक में हैं।',
            '$itemName ke sirf $effStock pack stock mein hain.',
          ),
          lang,
        );
        return;
      }
      final prevQty = target.quantity;
      final itemUnit = target.selectedVariant?.size ?? target.product.unit;
      while (target.quantity < quantity) {
        final before = target.quantity;
        state.incrementItem(target.uniqueKey);
        if (target.quantity == before) break;
      }
      while (target.quantity > quantity) {
        final before = target.quantity;
        state.decrementItem(target.uniqueKey);
        if (state.getItemQuantity(target.product.id) == 0 ||
            target.quantity == before) {
          break;
        }
      }
      _lastCartTargetKey = target.uniqueKey;
      final synced = await _syncAuthenticatedCartIfLoggedIn(
        state,
        storeId: state.currentCartStoreId ?? target.product.storeId,
      );
      if (!_current(id)) return;
      final totalStr = _revisedCartTotalText(state, lang, syncData: synced);
      await _continueVoiceWithReply(
        id,
        _localized(
          lang,
          'Updated $itemName ($itemUnit) from $prevQty to ${target.quantity} pack(s). $totalStr',
          '$itemName ($itemUnit) की मात्रा $prevQty से बदलकर ${target.quantity} पैक कर दी गई है। $totalStr',
          '$itemName ($itemUnit) ko $prevQty se ${target.quantity} pack kar diya hai. $totalStr',
        ),
        lang,
        type: 'cart_summary',
        addBubble: false,
      );
      return;
    }

    if (action == 'cart_remove') {
      if (state.cartItems.isEmpty) {
        await _continueVoiceWithReply(
          id,
          _localized(
            lang,
            'Your cart is already empty.',
            'आपका कार्ट पहले से खाली है।',
            'Aapka cart pehle se khali hai.',
          ),
          lang,
          addBubble: false,
        );
        return;
      }
      String? ambiguityMsg;
      final target = _resolveCartTarget(
        state,
        targetQuery,
        lang,
        onAmbiguous: (msg) => ambiguityMsg = msg,
      );
      if (ambiguityMsg != null) {
        await _continueVoiceWithReply(id, ambiguityMsg!, lang, addBubble: false);
        return;
      }
      if (target == null) {
        await _continueVoiceWithReply(
          id,
          _localized(
            lang,
            'That item is not in your cart.',
            'वह सामान आपके कार्ट में नहीं है।',
            'Wo item aapke cart mein nahi hai.',
          ),
          lang,
          addBubble: false,
        );
        return;
      }
      final prevStoreId = state.currentCartStoreId ?? target.product.storeId;
      final itemName = isHi ? target.product.nameHi : target.product.nameEn;
      final itemUnit = target.selectedVariant?.size ?? target.product.unit;
      final removedQty = target.quantity;
      for (int i = 0; i < removedQty; i++) {
        state.decrementItem(target.uniqueKey);
      }
      if (_lastCartTargetKey == target.uniqueKey) {
        _lastCartTargetKey = null;
      }
      final synced = await _syncAuthenticatedCartIfLoggedIn(
        state,
        storeId: prevStoreId,
      );
      if (!_current(id)) return;
      final totalStr = _revisedCartTotalText(state, lang, syncData: synced);
      await _continueVoiceWithReply(
        id,
        _localized(
          lang,
          'Removed $removedQty × $itemName ($itemUnit) from your cart. $totalStr',
          'कार्ट से $removedQty × $itemName ($itemUnit) हटा दिया गया है। $totalStr',
          'Cart se $removedQty × $itemName ($itemUnit) hata diya hai. $totalStr',
        ),
        lang,
        type: 'cart_summary',
        addBubble: false,
      );
    }
  }

  Widget _buildGreenWaveform() {
    const heights = [0.35, 0.72, 1.0, 0.58, 0.94, 0.68, 0.42, 0.80, 0.36];
    return AnimatedBuilder(
      animation: _pulseController,
      builder: (context, _) {
        final active = _session && !_isPaused && !_isMuted && (_isListening || _isSpeaking || _isProcessing);
        final Color barColor = _isPaused
            ? Colors.amber.shade700
            : _isMuted
                ? Colors.grey.shade500
                : _isSpeaking
                    ? CustomerPalette.primaryGreenDeep
                    : _isProcessing
                        ? const Color(0xFF0E7A65)
                        : CustomerPalette.primaryGreen;
        final phase = _pulseController.value * 6.283185;
        final energyBoost = (_usingLiveAudio || _usingVadCapture) ? (_liveRms * 0.55) : 0.0;
        return SizedBox(
          key: const Key('bolo_green_waveform'),
          height: 28,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: List.generate(heights.length, (i) {
              final wave = active
                  ? (0.28 +
                      energyBoost +
                      0.68 *
                          ((heights[i] + 0.52 * ((phase + i * 0.85) % 2 - 1).abs())
                              .clamp(0.2, 1.0)))
                  : 0.2;
              return AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                width: 4,
                height: active ? (26.0 * wave).clamp(6.0, 26.0) : 5.0,
                margin: const EdgeInsets.symmetric(horizontal: 3),
                decoration: BoxDecoration(
                  color: active ? barColor : CustomerPalette.primaryGreen.withValues(alpha: 0.26),
                  borderRadius: BorderRadius.circular(4),
                ),
              );
            }),
          ),
        );
      },
    );
  }

  Widget _buildLimitReachedBanner(bool isHi, bool isDark) {
    final primaryMsg = isHi ? _limitMessageHi : _limitMessageEn;
    final secondaryMsg = isHi ? _limitMessageEn : _limitMessageHi;
    return Container(
      key: const Key('bolo_limit_reached_banner'),
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF3A2912) : const Color(0xFFFFF4E5),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDark ? const Color(0xFFB4782B) : const Color(0xFFF3C688),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.schedule_rounded,
            size: 20,
            color: isDark ? Colors.amber.shade300 : Colors.orange.shade800,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  primaryMsg,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    height: 1.32,
                    color: isDark ? Colors.amber.shade100 : const Color(0xFF7C3A00),
                  ),
                ),
                if (secondaryMsg.trim().isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    secondaryMsg,
                    style: TextStyle(
                      fontSize: 11.2,
                      height: 1.3,
                      color: isDark ? Colors.amber.shade200 : const Color(0xFF9A520B),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCenteredMicHero(GBLocalizations loc, bool isHi, bool isDark,
      {bool compact = false}) {
    final String statusLabel;
    final String subCaption;
    final Color orbColor;

    if (_limitReached) {
      statusLabel = isHi ? 'आज की वॉइस सीमा पूरी' : 'Voice Paused Today';
      subCaption = isHi
          ? 'नीचे लिखकर चैट या सर्च जारी रखें'
          : 'Resets tomorrow • Continue in chat below';
      orbColor = Colors.grey.shade600;
    } else if (_busyState != _AssistantBusyState.idle) {
      // Calm animated orb/pulse only during waits — no rotating Thinking / Understanding / Searching labels.
      statusLabel = '';
      subCaption = '';
      orbColor = CustomerPalette.primaryGreen;
    } else if (_isPaused) {
      statusLabel = isHi ? 'रुका हुआ' : 'Paused';
      subCaption = _liveCaption.isNotEmpty
          ? _liveCaption
          : (isHi ? 'जारी रखने के लिए ऑर्ब पर टैप करें' : 'Tap the orb to resume');
      orbColor = Colors.amber.shade800;
    } else if (_isMuted && _session) {
      statusLabel = isHi ? 'म्यूट' : 'Muted';
      subCaption = isHi ? 'दोबारा सुनने के लिए अनम्यूट करें' : 'Tap Mute to continue talking';
      orbColor = Colors.grey.shade600;
    } else if (_isSpeaking) {
      statusLabel = isHi ? 'बोल रहे हैं…' : 'Speaking…';
      subCaption = isHi ? 'बीच में बोलने के लिए ऑर्ब टैप करें' : 'Tap orb to interrupt';
      orbColor = CustomerPalette.primaryGreenDeep;
    } else if (_isListening) {
      statusLabel = isHi ? 'सुन रहे हैं…' : 'Listening…';
      subCaption = isHi ? 'सहजता से बोलें • बीप-मुक्त कॉल' : 'Speak naturally • Hands-free call';
      orbColor = CustomerPalette.primaryGreen;
    } else {
      statusLabel = loc.tr('tap_to_speak');
      subCaption = isHi
          ? 'हिन्दी, English या Hinglish में बात करें'
          : 'Talk in Hindi, English, or Hinglish';
      orbColor = CustomerPalette.primaryGreen;
    }

    final circleDiameter = compact ? 58.0 : 108.0;
    final outerBoxSize = compact ? 84.0 : 156.0;
    final iconSize = compact ? 26.0 : 44.0;
    final IconData orbIcon = _limitReached
        ? Icons.mic_off_rounded
        : _isPaused
            ? Icons.pause_rounded
            : _isMuted && _session
                ? Icons.mic_off_rounded
                : _isSpeaking
                    ? Icons.graphic_eq_rounded
                    : _isProcessing
                        ? Icons.auto_awesome_rounded
                        : Icons.mic_rounded;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(20, compact ? 14 : 24, 20, compact ? 12 : 18),
      decoration: compact
          ? BoxDecoration(
              color: isDark ? const Color(0xFF12231B) : const Color(0xFFEAF4EC),
              border: Border(
                bottom: BorderSide(
                  color: isDark ? GBColors.borderDark : const Color(0xFFD5E5D8),
                ),
              ),
            )
          : null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!compact && !_session && !_limitReached)
            Container(
              key: const Key('bolo_welcome_card'),
              margin: const EdgeInsets.only(bottom: 22),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: isDark ? GBColors.cardDark : Colors.white.withValues(alpha: 0.92),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: CustomerPalette.primaryGreen.withValues(alpha: 0.2),
                ),
              ),
              child: Text(
                isHi
                    ? 'नमस्ते! मैं बोलो हूँ। एक टैप करें और आराम से बातचीत शुरू करें।'
                    : "Hi! I'm Bolo. Tap once to start a natural voice call.",
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  height: 1.35,
                  color: isDark ? GBColors.textPrimaryDark : CustomerPalette.darkText,
                ),
              ),
            ),
          if (_voiceUsageWarning.isNotEmpty)
            Container(
              key: const Key('bolo_usage_warning_banner'),
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: CustomerPalette.primaryGreen.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                _voiceUsageWarning,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: CustomerPalette.primaryGreen,
                ),
              ),
            ),
          Center(
            child: GestureDetector(
              key: const Key('btn_assistant_mic'),
              onTap: _limitReached ? null : _toggleVoiceRecognition,
              child: AnimatedBuilder(
                animation: _pulseController,
                builder: (context, _) {
                  final pulseActive = _session && !_isPaused && !_isMuted &&
                      (_isListening || _isSpeaking || _isProcessing);
                  final scale1 = pulseActive ? 1.0 + (_pulseController.value * 0.18) : 1.0;
                  final scale2 = pulseActive ? 1.08 + (_pulseController.value * 0.22) : 1.0;
                  return SizedBox(
                    width: outerBoxSize,
                    height: outerBoxSize,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        if (pulseActive) ...[
                          Transform.scale(
                            scale: scale2,
                            child: Container(
                              width: circleDiameter + 28,
                              height: circleDiameter + 28,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: orbColor.withValues(
                                  alpha: (0.14 - (_pulseController.value * 0.08)).clamp(0.03, 0.14),
                                ),
                              ),
                            ),
                          ),
                          Transform.scale(
                            scale: scale1,
                            child: Container(
                              width: circleDiameter + 14,
                              height: circleDiameter + 14,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: orbColor.withValues(
                                  alpha: (0.28 - (_pulseController.value * 0.12)).clamp(0.08, 0.28),
                                ),
                              ),
                            ),
                          ),
                        ] else if (!compact) ...[
                          Container(
                            width: circleDiameter + 24,
                            height: circleDiameter + 24,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: orbColor.withValues(alpha: 0.1),
                            ),
                          ),
                        ],
                        Container(
                          width: circleDiameter,
                          height: circleDiameter,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                orbColor,
                                Color.lerp(orbColor, Colors.black, 0.22) ?? orbColor,
                              ],
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: orbColor.withValues(alpha: 0.34),
                                blurRadius: compact ? 12 : 24,
                                offset: const Offset(0, 6),
                              ),
                            ],
                          ),
                          child: Icon(orbIcon, color: Colors.white, size: iconSize),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
          SizedBox(height: compact ? 4 : 10),
          _buildGreenWaveform(),
          const SizedBox(height: 6),
          Text(
            statusLabel,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: compact ? 14 : 18,
              fontWeight: FontWeight.w800,
              color: _isPaused
                  ? Colors.amber.shade900
                  : (_limitReached
                      ? (isDark ? GBColors.textSecondaryDark : Colors.grey.shade700)
                      : (isDark ? GBColors.primaryLight : CustomerPalette.primaryGreenDeep)),
            ),
          ),
          const SizedBox(height: 3),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(
              compact && _liveCaption.isNotEmpty ? _liveCaption : subCaption,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: compact ? 12 : 12.5,
                fontWeight: FontWeight.w500,
                height: 1.32,
                color: isDark ? GBColors.textMutedDark : CustomerPalette.mutedText,
              ),
            ),
          ),
          if (!compact && _session && _liveCaption.isNotEmpty) ...[
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: isDark ? GBColors.cardDark : Colors.white.withValues(alpha: 0.85),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: CustomerPalette.primaryGreen.withValues(alpha: 0.16),
                ),
              ),
              child: Text(
                _liveCaption,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  height: 1.35,
                  color: isDark ? GBColors.textPrimaryDark : CustomerPalette.darkText,
                ),
              ),
            ),
          ],
          if (_voiceErrorHint.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: GBColors.warning.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                _voiceErrorHint,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.orange.shade900,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAssistantBubble(Map<String, dynamic> msg, CustomerAppState state,
      bool isDark, bool isHi) {
    final type = msg['type']?.toString() ?? 'text';
    final addedList =
        (msg['added_items'] as List? ?? []).cast<Map<String, dynamic>>();
    final candidates =
        (msg['candidates'] as List? ?? []).cast<Map<String, dynamic>>();

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? GBColors.cardDark : Colors.white,
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(16),
          topRight: Radius.circular(16),
          bottomRight: Radius.circular(16),
          bottomLeft: Radius.circular(4),
        ),
        border: Border.all(
            color: isDark ? GBColors.borderDark : GBColors.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            msg['text']?.toString() ?? '',
            style: const TextStyle(
                fontSize: 14, fontWeight: FontWeight.w600, height: 1.38),
          ),
          if (type == 'added_items' && addedList.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: GBColors.primary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
                border:
                    Border.all(color: GBColors.primary.withValues(alpha: 0.3)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final added in addedList)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        children: [
                          const Icon(Icons.check_circle,
                              color: GBColors.primary, size: 18),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${added['name']} (${added['qty']} x ${added['unit']}) • ₹${added['price']}',
                              style: const TextStyle(
                                  fontWeight: FontWeight.w700, fontSize: 12.5),
                            ),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 4),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: GBColors.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 8),
                      ),
                      onPressed: () => widget.onTabChange(2),
                      child: Text(isHi ? 'कार्ट खोलें' : 'Go to Cart',
                          style: const TextStyle(fontSize: 12)),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (_voiceUsageWarning.isNotEmpty)
            Container(
              key: const Key('bolo_usage_warning_banner'),
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: GBColors.primary.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                _voiceUsageWarning,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: GBColors.primary,
                ),
              ),
            ),
          if (type == 'candidates' && candidates.isNotEmpty) ...[
            const SizedBox(height: 10),
            for (final c in candidates)
              Builder(
                builder: (context) {
                  final prod = VerifiedProductImages.sanitizeProduct(
                    GBProduct.fromJson(c),
                  );
                  final thumb = (prod.thumbnailUrl ?? '').trim();
                  final imgUrl = thumb.isNotEmpty
                      ? thumb
                      : (VerifiedProductImages.resolveImageUrl(prod).isNotEmpty
                          ? VerifiedProductImages.resolveImageUrl(prod)
                          : prod.imageUrl);
                  final stockQty = (c['stock_quantity'] as num?)?.toInt() ?? prod.stockQuantity;
                  final isOos = c['in_stock'] == false || stockQty <= 0;
                  final isLowStock = !isOos && stockQty <= 5;
                  final reqCount = (c['requested_count'] as int? ?? 1).clamp(1, 99);
                  final unitLabel = (c['unit'] ?? prod.unit).toString().trim();
                  final displayPrice =
                      ((c['price'] as num?)?.toDouble() ?? prod.price) * reqCount;
                  return InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () {
                      final rawStoreId = (c['store_id'] ?? '').toString().trim();
                      if (rawStoreId.isEmpty) return;
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => ProductDetailsScreen(
                            product: prod,
                            storeName: (c['store_name'] ?? 'Nearby Store').toString(),
                            storeLatitude: (c['store_latitude'] as num?)?.toDouble(),
                            storeLongitude: (c['store_longitude'] as num?)?.toDouble(),
                          ),
                        ),
                      );
                    },
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(9),
                      decoration: BoxDecoration(
                        color: isDark ? GBColors.surfaceDark : CustomerPalette.productCardMintBg,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isDark ? GBColors.borderDark : CustomerPalette.productCardMintBorder,
                          width: 1.0,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: isDark ? 0.16 : 0.04),
                            blurRadius: 6,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 64,
                            height: 64,
                            child: Stack(
                              children: [
                                Container(
                                  width: 64,
                                  height: 64,
                                  decoration: BoxDecoration(
                                    color: isDark ? GBColors.surfaceDark : Colors.white,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: isDark ? GBColors.borderDark : const Color(0xFFE5E7EB),
                                    ),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  padding: const EdgeInsets.all(4),
                                  child: GBProductImage(
                                    imageUrl: imgUrl,
                                    width: double.infinity,
                                    height: double.infinity,
                                    borderRadius: 6,
                                    fit: BoxFit.contain,
                                    backgroundColor: Colors.transparent,
                                    showMissingLabel: false,
                                  ),
                                ),
                                if (isOos || isLowStock)
                                  Positioned(
                                    left: 2,
                                    right: 2,
                                    bottom: 2,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: (isOos ? GBColors.error : Colors.amber.shade900)
                                            .withValues(alpha: 0.92),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        isOos
                                            ? (isHi ? 'समाप्त' : 'Out of Stock')
                                            : (isHi ? 'केवल $stockQty बचे' : 'Only $stockQty left'),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(
                                          fontSize: 8.5,
                                          fontWeight: FontWeight.w800,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  isHi
                                      ? (c['name_hi'] ?? c['name_en']).toString()
                                      : (c['name_en'] ?? '').toString(),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                    color: isDark ? GBColors.textPrimaryDark : CustomerPalette.darkText,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  [
                                    if (unitLabel.isNotEmpty)
                                      '${reqCount > 1 ? "$reqCount × " : ""}$unitLabel',
                                    if (c['store_name'] != null &&
                                        c['store_name'].toString().trim().isNotEmpty)
                                      c['store_name'].toString().trim(),
                                  ].join(' • '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: isDark ? GBColors.textMutedDark : CustomerPalette.mutedText,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  '₹${displayPrice.toStringAsFixed(0)}',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w800,
                                    color: isDark ? GBColors.primaryLight : CustomerPalette.primaryGreenDeep,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            height: 34,
                            child: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                elevation: 0,
                                backgroundColor: isOos
                                    ? Colors.grey.shade300
                                    : CustomerPalette.primaryGreen,
                                disabledBackgroundColor: Colors.grey.shade300,
                                padding: const EdgeInsets.symmetric(horizontal: 12),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              onPressed: isOos
                                  ? null
                                  : () => _addSingleProductMap(c, reqCount, isHi),
                              child: Text(
                                isOos ? (isHi ? 'समाप्त' : 'ADD') : (isHi ? 'जोड़ें +' : 'ADD +'),
                                style: TextStyle(
                                  fontFamily: 'Roboto',
                                  fontFamilyFallback: const ['Mangal'],
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: isOos ? Colors.grey.shade700 : Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
          ],
          if (type == 'cart_summary') ...[
            const SizedBox(height: 10),
            if (state.cartItems.isEmpty)
              Text(isHi ? 'कार्ट अभी खाली है।' : 'Cart is currently empty.',
                  style: const TextStyle(fontSize: 12))
            else ...[
              ...state.cartItems.map(
                (it) {
                  final prod = VerifiedProductImages.sanitizeProduct(it.product);
                  final imgUrl = (prod.thumbnailUrl ?? '').trim().isNotEmpty
                      ? prod.thumbnailUrl!.trim()
                      : (VerifiedProductImages.resolveImageUrl(prod).isNotEmpty
                          ? VerifiedProductImages.resolveImageUrl(prod)
                          : prod.imageUrl);
                  final varLabel = it.selectedVariant?.size ?? it.product.unit;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        GBProductImage(
                          imageUrl: imgUrl,
                          width: 40,
                          height: 40,
                          borderRadius: 8,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                isHi ? it.product.nameHi : it.product.nameEn,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                              ),
                              Text(
                                '${it.quantity} × $varLabel',
                                style: const TextStyle(fontSize: 11, color: GBColors.textSecondaryLight),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          '₹${(it.effectiveUnitPrice * it.quantity).toStringAsFixed(0)}',
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                        ),
                      ],
                    ),
                  );
                },
              ),
              const Divider(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(isHi ? 'सामान योग' : 'Items Subtotal',
                      style: const TextStyle(fontSize: 11.5, color: GBColors.textSecondaryLight)),
                  Text('₹${state.cartSubtotal.toStringAsFixed(0)}',
                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
                ],
              ),
              if (state.hasValidCartDistance)
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(isHi ? 'डिलीवरी शुल्क' : 'Delivery Fee',
                          style: const TextStyle(fontSize: 11.5, color: GBColors.textSecondaryLight)),
                      Text('₹${state.cartDeliveryFee.toStringAsFixed(0)}',
                          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(top: 3, bottom: 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(isHi ? 'प्लेटफ़ॉर्म शुल्क' : 'Platform Fee',
                        style: const TextStyle(fontSize: 11.5, color: GBColors.textSecondaryLight)),
                    Text('₹${state.cartPlatformFee.toStringAsFixed(0)}',
                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(isHi ? 'कुल बिल:' : 'Cart Total:',
                      style: const TextStyle(
                          fontWeight: FontWeight.w800, fontSize: 13)),
                  Text(
                      '₹${(state.hasValidCartDistance ? state.cartTotal : (state.cartSubtotal + state.cartPlatformFee)).toStringAsFixed(0)}',
                      style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13.5,
                          color: GBColors.primary)),
                ],
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                      backgroundColor: GBColors.primary,
                      foregroundColor: Colors.white),
                  onPressed: () => widget.onTabChange(2),
                  child: Text(
                      isHi ? 'कार्ट व चेकआउट खोलें' : 'Go to Cart & Checkout'),
                ),
              ),
            ],
          ],
          if (type == 'orders' && (msg['orders'] is List)) ...[
            const SizedBox(height: 10),
            for (final ordMap in (msg['orders'] as List).whereType<Map>())
              Card(
                margin: const EdgeInsets.only(bottom: 6),
                child: ListTile(
                  dense: true,
                  leading: const Icon(Icons.local_shipping_outlined, color: GBColors.primary),
                  title: Text(
                    (ordMap['store_name'] ?? 'Order').toString(),
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                  ),
                  subtitle: Text(
                    '₹${((ordMap['total_amount'] as num?) ?? 0).toStringAsFixed(0)} • ${ordMap['status']}',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    final ord = ordMap['order_obj'];
                    if (ord is GBOrder) {
                      if (_session) _endVoice();
                      Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => OrderTrackingScreen(order: ord)),
                      );
                    }
                  },
                ),
              ),
          ],
          if (type == 'stores' && (msg['stores'] is List)) ...[
            const SizedBox(height: 10),
            for (final stObj in (msg['stores'] as List).whereType<GBStore>())
              Card(
                margin: const EdgeInsets.only(bottom: 6),
                child: ListTile(
                  dense: true,
                  leading: const Icon(Icons.storefront_outlined, color: GBColors.primary),
                  title: Text(
                    stObj.shopName,
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                  ),
                  subtitle: Text(
                    '${stObj.village} • ${stObj.isOnline ? (isHi ? "खुला है" : "Open") : (isHi ? "बंद" : "Closed")}',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    if (_session) _endVoice();
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => StoreDetailsScreen(store: stObj)),
                    );
                  },
                ),
              ),
          ],
          if (type == 'open_cart') ...[
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerLeft,
              child: ElevatedButton.icon(
                key: const Key('bolo_open_cart_chip'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: CustomerPalette.primaryGreen,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                ),
                onPressed: () {
                  if (_session) _endVoice();
                  widget.onTabChange(2);
                },
                icon: const Icon(Icons.shopping_cart_outlined, size: 17),
                label: const Text(
                  'Open Cart',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
          if (type == 'redirect_support') ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () {
                if (_session) _endVoice();
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const SupportChatScreen()),
                );
              },
              icon: const Icon(Icons.support_agent_outlined, size: 17),
              label: Text(isHi ? 'सपोर्ट चैट खोलें' : 'Open Support Chat'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildCallBottomControls(bool isHi, bool isDark) {
    Widget sideBtn({
      required Key key,
      required IconData icon,
      required String label,
      required bool active,
      required VoidCallback onTap,
    }) {
      return Expanded(
        child: InkWell(
          key: key,
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: active
                        ? CustomerPalette.primaryGreen.withValues(alpha: 0.14)
                        : (isDark ? GBColors.surfaceDark : const Color(0xFFF1F4F1)),
                    border: Border.all(
                      color: active
                          ? CustomerPalette.primaryGreen
                          : (isDark ? GBColors.borderDark : const Color(0xFFD9E1DA)),
                    ),
                  ),
                  child: Icon(
                    icon,
                    size: 21,
                    color: active
                        ? CustomerPalette.primaryGreen
                        : (isDark ? GBColors.textPrimaryDark : CustomerPalette.darkText),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: active
                        ? CustomerPalette.primaryGreen
                        : (isDark ? GBColors.textSecondaryDark : CustomerPalette.mutedText),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      key: const Key('bolo_call_bottom_bar'),
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      decoration: BoxDecoration(
        color: isDark ? GBColors.cardDark : Colors.white,
        border: Border(
          top: BorderSide(
            color: isDark ? GBColors.borderDark : const Color(0xFFE0E7E1),
          ),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            sideBtn(
              key: const Key('bolo_btn_mute'),
              icon: _isMuted ? Icons.mic_off_rounded : Icons.mic_none_rounded,
              label: isHi ? (_isMuted ? 'अनम्यूट' : 'म्यूट') : (_isMuted ? 'Unmute' : 'Mute'),
              active: _isMuted,
              onTap: () {
                setState(() {
                  _isMuted = !_isMuted;
                  if (_isMuted) {
                    _isListening = false;
                    _fillerPlaying = false;
                    unawaited(VoiceService.instance.stopSpeaking());
                    unawaited(_boloLiveChannel.invokeMethod<void>('clearPlayback').catchError((_) {}));
                  } else if (_session && !_isPaused && !_isSpeaking && !_isProcessing) {
                    _isListening = true;
                    _vad.reset();
                    _startPulse();
                  }
                });
                _emitVoiceSessionState();
              },
            ),
            Expanded(
              child: Center(
                child: _session
                    ? InkWell(
                        key: const Key('assistant_end'),
                        borderRadius: BorderRadius.circular(28),
                        onTap: _endVoice,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 56,
                              height: 56,
                              decoration: const BoxDecoration(
                                shape: BoxShape.circle,
                                color: GBColors.error,
                              ),
                              child: const Icon(Icons.call_end_rounded,
                                  color: Colors.white, size: 26),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              isHi ? 'समाप्त' : 'End',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                color: GBColors.error,
                              ),
                            ),
                          ],
                        ),
                      )
                    : InkWell(
                        borderRadius: BorderRadius.circular(28),
                        onTap: _limitReached ? null : _toggleVoiceRecognition,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 56,
                              height: 56,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: _limitReached
                                    ? Colors.grey.shade500
                                    : CustomerPalette.primaryGreen,
                              ),
                              child: const Icon(Icons.call_rounded,
                                  color: Colors.white, size: 25),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              isHi ? 'कॉल करें' : 'Call',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                color: _limitReached
                                    ? Colors.grey.shade600
                                    : CustomerPalette.primaryGreen,
                              ),
                            ),
                          ],
                        ),
                      ),
              ),
            ),
            sideBtn(
              key: const Key('bolo_btn_type'),
              icon: _showTextComposer ? Icons.keyboard_hide_rounded : Icons.keyboard_rounded,
              label: isHi ? 'लिखें' : 'Type',
              active: _showTextComposer,
              onTap: () => setState(() => _showTextComposer = !_showTextComposer),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final loc = GBLocalizations.of(context);
    final state = AppStateProvider.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isHi = state.isHindi || state.boloLanguage == 'hi';
    final voicePillLabel = state.preferredVoice == 'male'
        ? (isHi ? 'पुरुष' : 'Male')
        : (isHi ? 'महिला' : 'Female');
    final showComposer = _showTextComposer || _limitReached;

    return Scaffold(
      resizeToAvoidBottomInset: true,
      backgroundColor: isDark ? const Color(0xFF0E1A14) : const Color(0xFFF7F5EF),
      appBar: AppBar(
        backgroundColor: isDark ? const Color(0xFF0B291C) : CustomerPalette.primaryGreenDeep,
        foregroundColor: Colors.white,
        elevation: 0,
        title: Row(
          children: [
            const Icon(Icons.graphic_eq_rounded, color: Colors.white, size: 21),
            const SizedBox(width: 8),
            Text(
              isHi ? 'बोलो' : 'Bolo',
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w800,
                fontSize: 19,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            key: const Key('bolo_new_chat_btn'),
            tooltip: isHi ? 'नई चैट' : 'New chat',
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            icon: const Icon(Icons.add_comment_outlined, color: Colors.white, size: 20),
            onPressed: () {
              _resetBoloChatState(clearActivityPrefs: true);
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(isHi ? 'नई बातचीत शुरू हुई' : 'Started a fresh chat'),
                    duration: const Duration(milliseconds: 1200),
                  ),
                );
              }
            },
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12, left: 4),
            child: Center(
              child: InkWell(
                key: const Key('bolo_voice_dropdown_pill'),
                borderRadius: BorderRadius.circular(20),
                onTap: _showVoiceSettingsSheet,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.34)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.record_voice_over_rounded,
                          size: 15, color: Colors.white),
                      const SizedBox(width: 5),
                      Text(
                        voicePillLabel,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(width: 2),
                      const Icon(Icons.keyboard_arrow_down_rounded,
                          size: 17, color: Colors.white),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: isDark
                ? const [Color(0xFF0E1F17), Color(0xFF10241A)]
                : const [Color(0xFFF7F5EF), Color(0xFFEAF4EC)],
          ),
        ),
        child: Column(
          children: [
            if (_limitReached) _buildLimitReachedBanner(isHi, isDark),
            Expanded(
              child: _messages.isEmpty && _voiceSpotlight == null
                  ? Center(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: _buildCenteredMicHero(loc, isHi, isDark, compact: false),
                      ),
                    )
                  : Column(
                      children: [
                        _buildCenteredMicHero(loc, isHi, isDark, compact: true),
                        Expanded(
                          child: ListView(
                            controller: _scrollController,
                            padding: const EdgeInsets.all(14),
                            children: [
                              if (_voiceSpotlight != null)
                                _buildAssistantBubble(_voiceSpotlight!, state, isDark, isHi),
                              for (final msg in _messages)
                                msg['sender'] == 'user'
                                    ? Align(
                                        alignment: Alignment.centerRight,
                                        child: Container(
                                          margin: const EdgeInsets.only(bottom: 10),
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 14, vertical: 10),
                                          decoration: const BoxDecoration(
                                            color: CustomerPalette.primaryGreen,
                                            borderRadius: BorderRadius.only(
                                              topLeft: Radius.circular(16),
                                              topRight: Radius.circular(16),
                                              bottomLeft: Radius.circular(16),
                                              bottomRight: Radius.circular(4),
                                            ),
                                          ),
                                          child: Text(
                                            msg['text']?.toString() ?? '',
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontWeight: FontWeight.w600,
                                              fontSize: 13.5,
                                            ),
                                          ),
                                        ),
                                      )
                                    : _buildAssistantBubble(msg, state, isDark, isHi),
                            ],
                          ),
                        ),
                      ],
                    ),
            ),
            if (showComposer)
              Container(
                key: const Key('assistant_bottom_input_bar'),
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                decoration: BoxDecoration(
                  color: isDark ? GBColors.cardDark : Colors.white,
                  border: Border(
                    top: BorderSide(
                      color: isDark ? GBColors.borderDark : const Color(0xFFE0E7E1),
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('assistant_text_input'),
                        controller: _textController,
                        onSubmitted: _handleUserMessage,
                        decoration: InputDecoration(
                          hintText: isHi ? 'यहाँ लिखें…' : 'Type a message…',
                          hintStyle: const TextStyle(fontSize: 13),
                          prefixIcon: const Icon(Icons.chat_bubble_outline_rounded, size: 18),
                          isDense: true,
                          filled: true,
                          fillColor: isDark ? GBColors.surfaceDark : const Color(0xFFF6F8F6),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide: const BorderSide(color: Color(0xFFD5E1D7)),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide: const BorderSide(color: Color(0xFFD5E1D7)),
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    CircleAvatar(
                      backgroundColor: CustomerPalette.primaryGreen,
                      child: IconButton(
                        key: const Key('assistant_send_btn'),
                        icon: const Icon(Icons.send_rounded, color: Colors.white, size: 19),
                        onPressed: () => _handleUserMessage(_textController.text),
                      ),
                    ),
                  ],
                ),
              ),
            _buildCallBottomControls(isHi, isDark),
          ],
        ),
      ),
    );
  }
}
