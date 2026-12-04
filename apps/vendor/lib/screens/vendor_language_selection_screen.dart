import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import '../state/vendor_state.dart';
import 'splash_screen.dart';

class VendorLanguageSelectionScreen extends StatefulWidget {
  final bool fromSettings;
  const VendorLanguageSelectionScreen({super.key, this.fromSettings = false});

  @override
  State<VendorLanguageSelectionScreen> createState() => _VendorLanguageSelectionScreenState();
}

class _VendorLanguageSelectionScreenState extends State<VendorLanguageSelectionScreen> {
  String selected = 'hi';
  bool _didInitLocale = false;
  bool _isContinuing = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_didInitLocale) {
      _didInitLocale = true;
      final state = VendorStateProvider.of(context);
      selected = state.currentLocale == 'en' ? 'en' : 'hi';
    }
  }

  Future<void> _handleContinue(VendorAppState state) async {
    if (_isContinuing) return;
    _isContinuing = true;
    await state.setLocale(selected);
    if (!mounted) return;

    if (widget.fromSettings) {
      Navigator.of(context).pop(true);
      return;
    }

    final Widget nextScreen = resolveVendorStartScreen(state);
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => nextScreen),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = VendorStateProvider.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: widget.fromSettings
          ? AppBar(
              title: Text(
                selected == 'hi' ? 'ऐप भाषा बदलें' : 'Change App Language',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
              ),
            )
          : null,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: (constraints.maxHeight - 40).clamp(0.0, double.infinity),
                ),
                child: IntrinsicHeight(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: GBColors.primary.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Icon(Icons.storefront_rounded, color: GBColors.primary, size: 36),
                      ),
                      const SizedBox(height: 20),
                      Text(
                        selected == 'hi' ? 'दुकानदार भाषा चुनें' : 'Select Shop Language',
                        style: GBTypography.displayLarge(context),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        selected == 'hi'
                            ? 'गाँव बाज़ार विक्रेता पोर्टल में आपका स्वागत है। अपनी कार्य भाषा चुनें:'
                            : 'Welcome to GaonBazaar Vendor Portal. Choose your working language:',
                        style: GBTypography.bodyMedium(context),
                      ),
                      const SizedBox(height: 28),
                      _buildLangCard(
                        langCode: 'hi',
                        title: 'हिंदी',
                        subtitle: 'दुकानदार पोर्टल और इन्वेंट्री हिंदी में प्रबंधित करें',
                        isSelected: selected == 'hi',
                        isDark: isDark,
                      ),
                      const SizedBox(height: 16),
                      _buildLangCard(
                        langCode: 'en',
                        title: 'English',
                        subtitle: 'Manage your store catalog and orders in English',
                        isSelected: selected == 'en',
                        isDark: isDark,
                      ),
                      const Spacer(),
                      const SizedBox(height: 24),
                      GBPrimaryButton(
                        label: selected == 'hi' ? 'आगे बढ़ें' : 'Continue',
                        onPressed: () => _handleContinue(state),
                      ),
                      const SizedBox(height: 12),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildLangCard({
    required String langCode,
    required String title,
    required String subtitle,
    required bool isSelected,
    required bool isDark,
  }) {
    return InkWell(
      onTap: () => setState(() => selected = langCode),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1E293B) : Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isSelected ? GBColors.primary : (isDark ? Colors.white12 : Colors.black12),
            width: isSelected ? 2.5 : 1,
          ),
          boxShadow: isSelected
              ? [
                  BoxShadow(
                    color: GBColors.primary.withOpacity(0.12),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  )
                ]
              : null,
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
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: isSelected ? GBColors.primary : (isDark ? Colors.white : Colors.black87),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 13,
                      color: isDark ? Colors.white60 : Colors.black54,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              isSelected ? Icons.check_circle_rounded : Icons.radio_button_off_rounded,
              color: isSelected ? GBColors.primary : Colors.grey,
              size: 24,
            ),
          ],
        ),
      ),
    );
  }
}
