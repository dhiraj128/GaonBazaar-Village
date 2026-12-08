import 'dart:async';
import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import 'package:url_launcher/url_launcher.dart';
import '../state/app_state.dart';
import 'otp_verification_screen.dart';

class PhoneAuthScreen extends StatefulWidget {
  const PhoneAuthScreen({super.key});

  @override
  State<PhoneAuthScreen> createState() => _PhoneAuthScreenState();
}

class _PhoneAuthScreenState extends State<PhoneAuthScreen> {
  final TextEditingController _phoneController = TextEditingController();
  bool _isLoading = false;
  String? _errorMessage;
  String? _slowNotice;
  Timer? _slowTimer;
  Timer? _cooldownTimer;
  int _cooldownSeconds = 0;
  String? _pendingRequestPhone;
  String? _pendingRequestId;
  int _requestCounter = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(AppStateProvider.of(context).apiClient.probeAndSelectHost());
    });
  }

  @override
  void dispose() {
    _slowTimer?.cancel();
    _cooldownTimer?.cancel();
    _phoneController.dispose();
    super.dispose();
  }

  void _startCooldown([int seconds = 30]) {
    _cooldownTimer?.cancel();
    setState(() => _cooldownSeconds = seconds);
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_cooldownSeconds <= 1) {
        timer.cancel();
        setState(() => _cooldownSeconds = 0);
      } else {
        setState(() => _cooldownSeconds -= 1);
      }
    });
  }

  Future<void> _handleGetOtp() async {
    if (_isLoading || _cooldownSeconds > 0) return;
    final loc = GBLocalizations.of(context);
    final phone = _phoneController.text.trim();
    if (phone.length != 10 || !RegExp(r'^[6-9]\d{9}$').hasMatch(phone)) {
      setState(() {
        _errorMessage = loc.tr('invalid_phone');
      });
      return;
    }

    if (_pendingRequestPhone != phone || _pendingRequestId == null) {
      _requestCounter += 1;
      _pendingRequestPhone = phone;
      _pendingRequestId = 'cust_${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}_$_requestCounter';
    }
    final clientRequestId = _pendingRequestId!;

    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _slowNotice = null;
    });

    _slowTimer?.cancel();
    _slowTimer = Timer(const Duration(seconds: 4), () {
      if (!mounted || !_isLoading) return;
      setState(() {
        _slowNotice = loc.isHindi
            ? 'सर्वर तैयार हो रहा है, कृपया प्रतीक्षा करें...'
            : 'Waking up server, please wait...';
      });
    });

    try {
      final state = AppStateProvider.of(context);
      final response = await state.apiClient.sendOtp(
        phone: phone,
        role: 'customer',
        clientRequestId: clientRequestId,
      );

      if (!mounted) return;
      if (response.isSuccess) {
        _pendingRequestId = null;
        _pendingRequestPhone = null;
        final sessionId = response.data?['session_id'] as String?;
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => OtpVerificationScreen(
              phone: phone,
              sessionId: sessionId,
            ),
          ),
        );
      } else {
        if (response.statusCode == 429 && response.retryAfterSeconds != null) {
          _startCooldown(response.retryAfterSeconds!);
        }
        setState(() {
          _errorMessage = response.errorMessage ?? loc.tr('network_error');
        });
      }
    } finally {
      _slowTimer?.cancel();
      if (mounted) {
        setState(() {
          _isLoading = false;
          _slowNotice = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = GBLocalizations.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final canPop = Navigator.of(context).canPop();
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: canPop
            ? IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: () => Navigator.of(context).pop(),
              )
            : null,
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  loc.tr('enter_phone'),
                  style: GBTypography.displayLarge(context),
                ),
                const SizedBox(height: 8),
                Text(
                  loc.tr('phone_subtitle'),
                  style: GBTypography.bodyMedium(context),
                ),
                const SizedBox(height: 32),
                // Phone input container
                Container(
                  decoration: BoxDecoration(
                    color: isDark ? GBColors.surfaceDark : Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: _errorMessage != null
                          ? GBColors.error
                          : (isDark ? GBColors.borderDark : GBColors.borderLight),
                      width: 1.5,
                    ),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                  child: Row(
                    children: [
                      const Text(
                        '+91',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Container(
                        width: 1,
                        height: 24,
                        color: isDark ? GBColors.borderDark : GBColors.borderLight,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: _phoneController,
                          keyboardType: TextInputType.phone,
                          maxLength: 10,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 1.0,
                          ),
                          decoration: InputDecoration(
                            hintText: loc.tr('phone_hint'),
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            counterText: '',
                            contentPadding: EdgeInsets.zero,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (_errorMessage != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _errorMessage!,
                    style: const TextStyle(color: GBColors.error, fontSize: 13, fontWeight: FontWeight.w500),
                  ),
                ],
                if (_isLoading && _slowNotice != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _slowNotice!,
                    style: TextStyle(color: isDark ? GBColors.textSecondaryDark : GBColors.textSecondaryLight, fontSize: 12, fontWeight: FontWeight.w500),
                  ),
                ],
                const SizedBox(height: 24),
                GBPrimaryButton(
                  label: _cooldownSeconds > 0 ? '${loc.tr('get_otp')} (${_cooldownSeconds}s)' : loc.tr('get_otp'),
                  isLoading: _isLoading,
                  onPressed: (_isLoading || _cooldownSeconds > 0) ? null : _handleGetOtp,
                ),
                const SizedBox(height: 36),
                GBLegalAuthFooter(
                  isHindi: loc.isHindi,
                  onOpenUrl: (url) async {
                    final uri = Uri.parse(url);
                    if (await canLaunchUrl(uri)) {
                      await launchUrl(uri, mode: LaunchMode.externalApplication);
                    }
                  },
                ),
                const SizedBox(height: 12),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
