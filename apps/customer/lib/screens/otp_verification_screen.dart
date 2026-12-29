import 'dart:async';
import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import '../state/app_state.dart';
import 'main_nav_screen.dart';

class OtpVerificationScreen extends StatefulWidget {
  final String phone;
  final String? sessionId;

  const OtpVerificationScreen({
    super.key,
    required this.phone,
    this.sessionId,
  });

  @override
  State<OtpVerificationScreen> createState() => _OtpVerificationScreenState();
}

class _OtpVerificationScreenState extends State<OtpVerificationScreen> {
  final TextEditingController _otpController = TextEditingController();
  late String? _sessionId = widget.sessionId;
  bool _isLoading = false;
  bool _isResending = false;
  String? _errorMessage;
  String? _slowNotice;
  int _secondsRemaining = 60;
  Timer? _timer;
  Timer? _slowTimer;
  String? _pendingResendRequestId;
  int _resendCounter = 0;

  @override
  void initState() {
    super.initState();
    _startCountdown();
  }

  void _startCountdown([int seconds = 60]) {
    _timer?.cancel();
    setState(() => _secondsRemaining = seconds);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_secondsRemaining > 0) {
        setState(() => _secondsRemaining--);
      } else {
        t.cancel();
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _slowTimer?.cancel();
    _otpController.dispose();
    super.dispose();
  }

  Future<void> _handleVerify() async {
    if (_isLoading || _isResending) return;
    final loc = GBLocalizations.of(context);
    final otp = _otpController.text.trim();
    if (otp.length != 6 || !RegExp(r'^\d{6}$').hasMatch(otp)) {
      setState(() => _errorMessage = loc.tr('otp_invalid'));
      return;
    }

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
            ? 'ओटीपी सत्यापित हो रहा है, कृपया प्रतीक्षा करें...'
            : 'Verifying OTP, please wait...';
      });
    });

    try {
      final state = AppStateProvider.of(context);
      final response = await state.apiClient.verifyOtp(
        phone: widget.phone,
        otp: otp,
        sessionId: _sessionId,
        role: 'customer',
        preferredLanguage: state.currentLocale,
      );

      if (!mounted) return;
      if (response.isSuccess) {
        final data = response.data!;
        final userJson = data['user'] as Map<String, dynamic>;
        final user = GBUser.fromJson(userJson);
        final token = data['access_token'] as String;
        final refreshToken = data['refresh_token'] as String?;

        state.setAuth(user, token, refreshToken: refreshToken);

        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(
            builder: (_) => const MainNavScreen(startWithServiceCheck: true),
          ),
          (route) => false,
        );
      } else {
        setState(() {
          _errorMessage = response.errorMessage ?? loc.tr('otp_invalid');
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

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  loc.tr('verify_otp'),
                  style: GBTypography.displayLarge(context),
                ),
                const SizedBox(height: 8),
                Text(
                  '${loc.tr('otp_sent_to')} +91 ${widget.phone}',
                  style: GBTypography.bodyMedium(context),
                ),
                const SizedBox(height: 28),
                // OTP Input field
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
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: TextField(
                    controller: _otpController,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 10,
                    ),
                    decoration: const InputDecoration(
                      hintText: '------',
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      counterText: '',
                    ),
                  ),
                ),
                if (_errorMessage != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _errorMessage!,
                    style: const TextStyle(color: GBColors.error, fontSize: 13, fontWeight: FontWeight.w500),
                  ),
                ],
                if ((_isLoading || _isResending) && _slowNotice != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _slowNotice!,
                    style: TextStyle(color: isDark ? GBColors.textSecondaryDark : GBColors.textSecondaryLight, fontSize: 12, fontWeight: FontWeight.w500),
                  ),
                ],
                const SizedBox(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        _secondsRemaining > 0
                            ? '${loc.tr('resend_in')} ${_secondsRemaining} ${loc.tr('seconds')}'
                            : (loc.isHindi ? 'ओटीपी नहीं मिला?' : 'Didn\'t receive OTP?'),
                        style: GBTypography.bodySmall(context),
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: (_secondsRemaining == 0 && !_isResending && !_isLoading)
                          ? () async {
                              if (_pendingResendRequestId == null) {
                                _resendCounter += 1;
                                _pendingResendRequestId = 'cust_resend_${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}_$_resendCounter';
                              }
                              setState(() {
                                _isResending = true;
                                _errorMessage = null;
                                _slowNotice = null;
                              });
                              _slowTimer?.cancel();
                              _slowTimer = Timer(const Duration(seconds: 4), () {
                                if (!mounted || !_isResending) return;
                                setState(() {
                                  _slowNotice = loc.isHindi
                                      ? 'सर्वर तैयार हो रहा है, कृपया प्रतीक्षा करें...'
                                      : 'Waking up server, please wait...';
                                });
                              });
                              try {
                                final resendRes = await AppStateProvider.of(context).apiClient.sendOtp(
                                      phone: widget.phone,
                                      role: 'customer',
                                      clientRequestId: _pendingResendRequestId,
                                    );
                                if (!mounted) return;
                                if (resendRes.isSuccess) {
                                  _pendingResendRequestId = null;
                                  final newSession = resendRes.data?['session_id'] as String?;
                                  if (newSession != null && newSession.isNotEmpty) {
                                    _sessionId = newSession;
                                  }
                                  _otpController.clear();
                                  _startCountdown();
                                } else {
                                  if (resendRes.statusCode == 429 && resendRes.retryAfterSeconds != null) {
                                    _startCountdown(resendRes.retryAfterSeconds!);
                                  }
                                  setState(() {
                                    _errorMessage = resendRes.errorMessage ?? loc.tr('network_error');
                                  });
                                }
                              } finally {
                                _slowTimer?.cancel();
                                if (mounted) {
                                  setState(() {
                                    _isResending = false;
                                    _slowNotice = null;
                                  });
                                }
                              }
                            }
                          : null,
                      child: Text(
                        _isResending ? '...' : loc.tr('resend_otp'),
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: (_secondsRemaining == 0 && !_isResending) ? GBColors.primary : Colors.grey,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: GBColors.primary.withOpacity(0.08),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: GBColors.primary.withOpacity(0.2)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.shield_outlined, size: 18, color: GBColors.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          loc.tr('otp_dev_note'),
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: GBColors.primary),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
                GBPrimaryButton(
                  label: loc.tr('verify_and_proceed'),
                  isLoading: _isLoading,
                  onPressed: _handleVerify,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
