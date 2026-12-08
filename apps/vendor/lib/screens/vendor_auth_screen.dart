import 'dart:async';
import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:url_launcher/url_launcher.dart';
import '../state/vendor_state.dart';
import 'splash_screen.dart';
import 'vendor_language_selection_screen.dart';

class VendorAuthScreen extends StatefulWidget {
  const VendorAuthScreen({super.key});

  @override
  State<VendorAuthScreen> createState() => _VendorAuthScreenState();
}

class _VendorAuthScreenState extends State<VendorAuthScreen> {
  final TextEditingController _phoneController = TextEditingController();
  final TextEditingController _otpController = TextEditingController();
  String? _sessionId;
  bool _otpSent = false;
  bool _isLoading = false;
  int _resendSecondsRemaining = 0;
  Timer? _resendTimer;
  Timer? _slowTimer;
  String? _errorMessage;
  String? _slowNotice;
  String? _pendingRequestPhone;
  String? _pendingRequestId;
  int _requestCounter = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(VendorStateProvider.of(context).apiClient.probeAndSelectHost());
    });
  }

  @override
  void dispose() {
    _resendTimer?.cancel();
    _slowTimer?.cancel();
    _phoneController.dispose();
    _otpController.dispose();
    super.dispose();
  }

  void _startResendCooldown([int seconds = 30]) {
    _resendTimer?.cancel();
    setState(() => _resendSecondsRemaining = seconds);
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_resendSecondsRemaining <= 1) {
        timer.cancel();
        setState(() => _resendSecondsRemaining = 0);
      } else {
        setState(() => _resendSecondsRemaining -= 1);
      }
    });
  }

  Future<void> _handleSendOtp({bool isResend = false}) async {
    if (_isLoading) return;
    final state = VendorStateProvider.of(context);
    final phone = _phoneController.text.trim();
    final loc = GBLocalizations.of(context);
    if (!RegExp(r'^[6-9]\d{9}$').hasMatch(phone)) {
      setState(() => _errorMessage = loc.isHindi
          ? 'कृपया 10 अंकों का वैध भारतीय मोबाइल नंबर दर्ज करें'
          : 'Please enter a valid 10-digit Indian mobile number');
      return;
    }

    if (isResend || _pendingRequestPhone != phone || _pendingRequestId == null) {
      _requestCounter += 1;
      _pendingRequestPhone = phone;
      _pendingRequestId = 'vnd_${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}_$_requestCounter';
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
      final res = await state.apiClient.sendOtp(
        phone: phone,
        role: 'vendor',
        clientRequestId: clientRequestId,
      );

      if (!mounted) return;
      if (res.isSuccess) {
        _pendingRequestId = null;
        _pendingRequestPhone = null;
        _sessionId = res.data?['session_id'] as String?;
        setState(() => _otpSent = true);
        _startResendCooldown();
      } else {
        if (res.statusCode == 429 && res.retryAfterSeconds != null) {
          _startResendCooldown(res.retryAfterSeconds!);
        }
        setState(() => _errorMessage = res.errorMessage ?? (loc.isHindi ? 'ओटीपी भेजने में विफल' : 'Failed to send OTP'));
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

  Future<void> _handleVerifyOtp() async {
    if (_isLoading) return;
    final state = VendorStateProvider.of(context);
    final phone = _phoneController.text.trim();
    final otp = _otpController.text.trim();
    final loc = GBLocalizations.of(context);

    if (otp.length != 6 || !RegExp(r'^\d{6}$').hasMatch(otp)) {
      setState(() => _errorMessage = loc.isHindi ? 'कृपया मान्य 6-अंकीय ओटीपी दर्ज करें' : 'Please enter a valid 6-digit OTP');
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
      final res = await state.apiClient.verifyOtp(
        phone: phone,
        otp: otp,
        sessionId: _sessionId,
        role: 'vendor',
        preferredLanguage: state.currentLocale,
      );

      if (!mounted) return;
      if (res.isSuccess) {
        final data = res.data!;
        final user = GBUser.fromJson(data['user'] as Map<String, dynamic>);
        final token = data['access_token'] as String;
        final refreshToken = data['refresh_token'] as String?;

        await state.setAuth(user, token, refreshToken: refreshToken);
        if (!mounted) return;

        final target = resolveVendorStartScreen(state);
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => target),
        );
      } else {
        setState(() => _errorMessage = res.errorMessage ?? (loc.isHindi ? 'ओटीपी सत्यापन विफल' : 'OTP verification failed'));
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
    final isHi = loc.isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        leading: _otpSent
            ? IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: () {
                  _resendTimer?.cancel();
                  setState(() {
                    _otpSent = false;
                    _resendSecondsRemaining = 0;
                    _otpController.clear();
                    _errorMessage = null;
                  });
                },
              )
            : null,
        automaticallyImplyLeading: false,
        title: Text(
          _otpSent
              ? (isHi ? 'OTP जाँच' : 'OTP Verification')
              : (isHi ? 'दुकानदार लॉगिन' : 'Vendor Login'),
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
        ),
        actions: [
          if (!_otpSent)
            IconButton(
              icon: const Icon(Icons.language_outlined),
              tooltip: isHi ? 'भाषा बदलें' : 'Change Language',
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const VendorLanguageSelectionScreen(fromSettings: true),
                  ),
                );
              },
            ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _otpSent
                    ? (isHi ? 'मोबाइल नंबर की जाँच करें' : 'Verify Mobile Number')
                    : (isHi ? 'मोबाइल नंबर लिखें' : 'Mobile Number Verification'),
                style: GBTypography.displayLarge(context),
              ),
              const SizedBox(height: 8),
              Text(
                _otpSent
                    ? (isHi
                        ? '+91 ${_phoneController.text} पर भेजा गया 6 अंकों का OTP लिखें'
                        : 'Enter the 6-digit OTP sent to +91 ${_phoneController.text}')
                    : (isHi
                        ? 'अपने 10 अंकों के मोबाइल नंबर से लॉगिन करें या अपनी दुकान जोड़ें।'
                        : 'Sign in or register your store with your 10-digit mobile number.'),
                style: GBTypography.bodyMedium(context),
              ),
              const SizedBox(height: 28),
              if (!_otpSent) ...[
                Container(
                  decoration: BoxDecoration(
                    color: isDark ? GBColors.surfaceDark : Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isDark ? GBColors.borderDark : GBColors.borderLight,
                      width: 1.5,
                    ),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                  child: Row(
                    children: [
                      const Text('🇮🇳 +91', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          key: const Key('vendor_phone_input'),
                          controller: _phoneController,
                          keyboardType: TextInputType.phone,
                          maxLength: 10,
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600, letterSpacing: 1.0),
                          decoration: InputDecoration(
                            hintText: isHi ? '10-अंकीय मोबाइल नंबर' : '10-Digit Mobile Number',
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            counterText: '',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
                GBPrimaryButton(
                  label: isHi ? 'ओटीपी भेजें' : 'Send OTP',
                  isLoading: _isLoading,
                  onPressed: (_isLoading || _resendSecondsRemaining > 0) ? null : _handleSendOtp,
                ),
              ] else ...[
                Container(
                  decoration: BoxDecoration(
                    color: isDark ? GBColors.surfaceDark : Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isDark ? GBColors.borderDark : GBColors.borderLight,
                      width: 1.5,
                    ),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: TextField(
                    key: const Key('vendor_otp_input'),
                    controller: _otpController,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: 10),
                    decoration: const InputDecoration(
                      hintText: '------',
                      border: InputBorder.none,
                      counterText: '',
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                GBPrimaryButton(
                  label: isHi ? 'सत्यापित करें और आगे बढ़ें' : 'Verify & Continue',
                  isLoading: _isLoading,
                  onPressed: _handleVerifyOtp,
                ),
                const SizedBox(height: 12),
                Center(
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 4,
                    children: [
                      TextButton(
                        onPressed: (_isLoading || _resendSecondsRemaining > 0) ? null : () => _handleSendOtp(isResend: true),
                        child: Text(
                          _resendSecondsRemaining > 0
                              ? (isHi
                                  ? 'पुनः ओटीपी भेजें (${_resendSecondsRemaining}s)'
                                  : 'Resend OTP (${_resendSecondsRemaining}s)')
                              : (isHi ? 'पुनः ओटीपी भेजें' : 'Resend OTP'),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      const Text('•', style: TextStyle(color: Colors.grey)),
                      TextButton(
                        onPressed: () {
                          _resendTimer?.cancel();
                          setState(() {
                            _otpSent = false;
                            _resendSecondsRemaining = 0;
                            _otpController.clear();
                            _errorMessage = null;
                          });
                        },
                        child: Text(
                          isHi ? 'नंबर बदलें' : 'Edit Number',
                          style: const TextStyle(color: GBColors.primary, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (_isLoading && _slowNotice != null) ...[
                const SizedBox(height: 10),
                Text(
                  _slowNotice!,
                  style: TextStyle(color: isDark ? GBColors.textSecondaryDark : GBColors.textSecondaryLight, fontSize: 12, fontWeight: FontWeight.w500),
                ),
              ],
              if (_errorMessage != null) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: GBColors.error.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: GBColors.error.withValues(alpha: 0.3)),
                  ),
                  child: Text(
                    _errorMessage!,
                    style: const TextStyle(color: GBColors.error, fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
              const SizedBox(height: 24),
              GBLegalAuthFooter(
                isHindi: isHi,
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
    );
  }
}
