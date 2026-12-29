import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import 'customer_catalog_helpers.dart';

enum ServiceCheckPhase {
  checkingLocation,
  checkingStores,
}

/// Branded full-screen loading view shown immediately after login (and while
/// re-checking serviceability for a newly selected location) so users never
/// see an empty Home screen, search bar, chips, banners, or flicker.
class ServiceCheckingView extends StatelessWidget {
  final ServiceCheckPhase phase;
  final bool embedded;

  const ServiceCheckingView({
    super.key,
    required this.phase,
    this.embedded = false,
  });

  @override
  Widget build(BuildContext context) {
    final loc = GBLocalizations.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final green = isDark ? GBColors.primaryLight : const Color(0xFF0D5C36);
    final pageBg = isDark ? GBColors.backgroundDark : const Color(0xFFF3F9F5);
    final cardBg = isDark ? GBColors.cardDark : Colors.white;
    final borderColor = isDark ? GBColors.borderDark : const Color(0xFFD5E9DC);
    final primaryText = isDark ? Colors.white : const Color(0xFF102A1C);
    final secondaryText = isDark ? GBColors.textSecondaryDark : const Color(0xFF4B5E52);
    final isCheckingStores = phase == ServiceCheckPhase.checkingStores;

    final body = Container(
      key: const ValueKey('service_checking_screen'),
      width: double.infinity,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: isDark
              ? const [Color(0xFF0C1C14), Color(0xFF11241A), Color(0xFF0F1713)]
              : const [Color(0xFFE4F4EB), Color(0xFFF4FBF7), Color(0xFFFFFCF6)],
        ),
      ),
      child: SafeArea(
        top: !embedded,
        bottom: !embedded,
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              padding: EdgeInsets.symmetric(
                horizontal: 24,
                vertical: embedded ? 28 : 32,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: (constraints.maxHeight - (embedded ? 56 : 64))
                      .clamp(0.0, double.infinity),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    if (!embedded) ...[
                      // Subtle branded wordmark pill at top
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF153826)
                              : const Color(0xFF0D5C36).withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(
                            color: isDark
                                ? const Color(0xFF286847)
                                : const Color(0xFF0D5C36).withValues(alpha: 0.16),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.storefront_rounded,
                              size: 14,
                              color: green,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                loc.isHindi ? 'अपना गाँवबाज़ार' : 'Apna GaonBazaar',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: green,
                                  letterSpacing: 0.2,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 30),
                    ],

                    // Circular Brand Emblem ringed by smooth progress arc
                    SizedBox(
                      width: 118,
                      height: 118,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          SizedBox(
                            width: 118,
                            height: 118,
                            child: CircularProgressIndicator(
                              key: const ValueKey('service_checking_spinner'),
                              strokeWidth: 4.0,
                              color: green,
                              backgroundColor: isDark
                                  ? const Color(0xFF1E4431)
                                  : const Color(0xFFCDE7D7),
                            ),
                          ),
                          Container(
                            width: 96,
                            height: 96,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: isDark
                                    ? const Color(0xFF2D6A4A)
                                    : const Color(0xFFE0EFE5),
                                width: 1.5,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: const Color(0xFF0D5C36).withValues(alpha: isDark ? 0.28 : 0.12),
                                  blurRadius: 18,
                                  offset: const Offset(0, 6),
                                ),
                              ],
                            ),
                            child: ClipOval(
                              child: Padding(
                                padding: const EdgeInsets.all(6),
                                child: Image.asset(
                                  'assets/images/apna_gaonbazaar_logo.jpg',
                                  fit: BoxFit.contain,
                                  gaplessPlayback: true,
                                  filterQuality: FilterQuality.high,
                                  errorBuilder: (_, __, ___) => Icon(
                                    Icons.location_on_rounded,
                                    size: 42,
                                    color: green,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            right: 6,
                            bottom: 8,
                            child: Container(
                              width: 30,
                              height: 30,
                              decoration: BoxDecoration(
                                color: green,
                                shape: BoxShape.circle,
                                border: Border.all(color: pageBg, width: 2.5),
                              ),
                              child: Icon(
                                isCheckingStores
                                    ? Icons.store_mall_directory_rounded
                                    : Icons.my_location_rounded,
                                size: 15,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 26),

                    // Bilingual Primary Title
                    Text(
                      loc.isHindi
                          ? 'आपके क्षेत्र में सेवा की जाँच हो रही है...'
                          : 'Checking service in your area...',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 19.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.2,
                        color: primaryText,
                        height: 1.25,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      loc.isHindi
                          ? 'Checking service in your area...'
                          : 'आपके क्षेत्र में सेवा की जाँच हो रही है...',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: green,
                        height: 1.3,
                      ),
                    ),

                    const SizedBox(height: 12),

                    // Subtitle
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 310),
                      child: Text(
                        loc.tr('service_checking_subtitle'),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12.8,
                          fontWeight: FontWeight.w500,
                          color: secondaryText,
                          height: 1.45,
                        ),
                      ),
                    ),

                    const SizedBox(height: 26),

                    // Compact 2-Step Live Status Card
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 340),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                        decoration: BoxDecoration(
                          color: cardBg,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: borderColor),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.045),
                              blurRadius: 14,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _CheckStepRow(
                              label: loc.isHindi
                                  ? 'आपका GPS स्थान खोजा जा रहा है'
                                  : 'Detecting your GPS location',
                              sublabel: loc.isHindi
                                  ? 'Detecting your GPS location'
                                  : 'आपका GPS स्थान खोजा जा रहा है',
                              isDone: isCheckingStores,
                              isActive: !isCheckingStores,
                              accentColor: green,
                              isDark: isDark,
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              child: Divider(
                                height: 1,
                                color: isDark
                                    ? GBColors.borderDark
                                    : const Color(0xFFE7F0EA),
                              ),
                            ),
                            _CheckStepRow(
                              label: loc.isHindi
                                  ? 'आसपास की पार्टनर दुकानों की जाँच'
                                  : 'Checking nearby partner stores',
                              sublabel: loc.isHindi
                                  ? 'Checking nearby partner stores'
                                  : 'आसपास की पार्टनर दुकानों की जाँच',
                              isDone: false,
                              isActive: isCheckingStores,
                              accentColor: green,
                              isDark: isDark,
                            ),
                          ],
                        ),
                      ),
                    ),

                    if (!embedded) ...[
                      const SizedBox(height: 28),
                      Text(
                        'Local Village Marketplace • गाँव की अपनी दुकान',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 11.2,
                          fontWeight: FontWeight.w500,
                          color: isDark ? Colors.white54 : const Color(0xFF6B7E72),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );

    if (embedded) return body;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: pageBg,
        body: body,
      ),
    );
  }
}

class _CheckStepRow extends StatelessWidget {
  final String label;
  final String sublabel;
  final bool isDone;
  final bool isActive;
  final Color accentColor;
  final bool isDark;

  const _CheckStepRow({
    required this.label,
    required this.sublabel,
    required this.isDone,
    required this.isActive,
    required this.accentColor,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    Widget statusIcon;
    if (isDone) {
      statusIcon = Container(
        width: 22,
        height: 22,
        decoration: BoxDecoration(
          color: accentColor,
          shape: BoxShape.circle,
        ),
        child: const Icon(Icons.check_rounded, size: 14, color: Colors.white),
      );
    } else if (isActive) {
      statusIcon = SizedBox(
        width: 20,
        height: 20,
        child: CircularProgressIndicator(
          strokeWidth: 2.3,
          color: accentColor,
        ),
      );
    } else {
      statusIcon = Container(
        width: 20,
        height: 20,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: isDark ? Colors.white30 : const Color(0xFFBFD4C7),
            width: 1.8,
          ),
        ),
      );
    }

    return Row(
      children: [
        SizedBox(width: 24, height: 24, child: Center(child: statusIcon)),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 13.0,
                  fontWeight: (isActive || isDone) ? FontWeight.w700 : FontWeight.w500,
                  color: (isActive || isDone)
                      ? (isDark ? Colors.white : const Color(0xFF132D1F))
                      : (isDark ? Colors.white54 : const Color(0xFF6B7E72)),
                ),
              ),
              const SizedBox(height: 1),
              Text(
                sublabel,
                style: TextStyle(
                  fontSize: 11.0,
                  fontWeight: FontWeight.w500,
                  color: isDark ? Colors.white38 : const Color(0xFF7B8E82),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Clean full-screen prompt shown when the user backs out of MapPickerScreen
/// without choosing a location (no empty Home chrome or infinite redirect loop).
class ServiceLocationPromptView extends StatelessWidget {
  final VoidCallback onSelectOnMap;
  final VoidCallback onRetryGps;
  final bool isNetworkError;

  const ServiceLocationPromptView({
    super.key,
    required this.onSelectOnMap,
    required this.onRetryGps,
    this.isNetworkError = false,
  });

  @override
  Widget build(BuildContext context) {
    final loc = GBLocalizations.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final headerBg = isDark ? GBColors.surfaceDark : CustomerPalette.homeHeaderTop;
    final pageBg = isDark ? GBColors.backgroundDark : const Color(0xFFF3F9F5);
    final green = isDark ? GBColors.primaryLight : const Color(0xFF0D5C36);

    return Scaffold(
      key: ValueKey(
        isNetworkError ? 'service_network_error_screen' : 'service_location_prompt_screen',
      ),
      backgroundColor: pageBg,
      body: Column(
        children: [
          Container(
            color: headerBg,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                child: Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                      ),
                      child: ClipOval(
                        child: Padding(
                          padding: const EdgeInsets.all(2),
                          child: Image.asset(
                            'assets/images/apna_gaonbazaar_logo.jpg',
                            fit: BoxFit.contain,
                            errorBuilder: (_, __, ___) => Icon(
                              Icons.storefront_rounded,
                              size: 22,
                              color: green,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        loc.isHindi ? 'अपना गाँवबाज़ार' : 'Apna GaonBazaar',
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 360),
                  padding: const EdgeInsets.all(22),
                  decoration: BoxDecoration(
                    color: isDark ? GBColors.cardDark : Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: isDark ? GBColors.borderDark : const Color(0xFFDCEBE2),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: isDark ? 0.22 : 0.05),
                        blurRadius: 14,
                        offset: const Offset(0, 5),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 68,
                        height: 68,
                        decoration: BoxDecoration(
                          color: (isNetworkError ? const Color(0xFFB45309) : green)
                              .withValues(alpha: 0.12),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          isNetworkError
                              ? Icons.wifi_off_rounded
                              : Icons.location_on_rounded,
                          size: 34,
                          color: isNetworkError ? const Color(0xFFB45309) : green,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        isNetworkError
                            ? (loc.isHindi
                                ? 'इंटरनेट या सर्वर से संपर्क नहीं हो सका'
                                : 'Unable to connect right now')
                            : loc.tr('service_location_prompt_title'),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 17.5,
                          fontWeight: FontWeight.w800,
                          color: isDark ? Colors.white : const Color(0xFF132D1F),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        isNetworkError
                            ? (loc.isHindi
                                ? 'आपका सत्र सुरक्षित है। नेटवर्क ठीक होने पर पुनः प्रयास करें।'
                                : 'Your session is saved safely. Please check your connection and retry.')
                            : loc.tr('service_location_prompt_body'),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13.0,
                          height: 1.45,
                          color: isDark ? GBColors.textSecondaryDark : const Color(0xFF4B5E52),
                        ),
                      ),
                      const SizedBox(height: 22),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          key: ValueKey(
                            isNetworkError
                                ? 'btn_service_network_retry'
                                : 'btn_service_select_location',
                          ),
                          onPressed: isNetworkError ? onRetryGps : onSelectOnMap,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: green,
                            foregroundColor: Colors.white,
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          icon: Icon(
                            isNetworkError ? Icons.refresh_rounded : Icons.map_outlined,
                            size: 19,
                          ),
                          label: Text(
                            isNetworkError
                                ? (loc.isHindi ? 'पुनः प्रयास करें' : 'Retry')
                                : loc.tr('service_location_prompt_btn'),
                            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          key: ValueKey(
                            isNetworkError
                                ? 'btn_service_network_change_address'
                                : 'btn_service_retry_gps',
                          ),
                          onPressed: isNetworkError ? onSelectOnMap : onRetryGps,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: green,
                            side: BorderSide(
                              color: isDark ? const Color(0xFF3E8C62) : const Color(0xFF9AC9AE),
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 11.5),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          icon: Icon(
                            isNetworkError
                                ? Icons.location_on_outlined
                                : Icons.my_location_rounded,
                            size: 17,
                          ),
                          label: Text(
                            isNetworkError
                                ? loc.tr('service_unreachable_change_address')
                                : loc.tr('service_location_retry_gps'),
                            style: const TextStyle(fontSize: 12.8, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
