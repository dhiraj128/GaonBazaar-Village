import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import '../state/app_state.dart';
import 'profile_screen.dart';
import 'map_picker_screen.dart';
import 'payment_settings_screen.dart';
import 'app_settings_screen.dart';
import 'support_hub_screen.dart';
import 'policies_screen.dart';
import 'privacy_security_screen.dart';
import 'about_gaonbazaar_screen.dart';
import 'language_selection_screen.dart';
import 'orders_tab.dart';

class AccountTab extends StatelessWidget {
  final Function(int)? onTabChange;

  const AccountTab({super.key, this.onTabChange});

  @override
  Widget build(BuildContext context) {
    final state = AppStateProvider.of(context);
    final loc = GBLocalizations.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final currentName = state.currentUser?.name;
    final userName = (currentName != null && currentName.trim().isNotEmpty)
        ? currentName.trim()
        : (loc.isHindi ? 'गाँव बाज़ार ग्राहक' : 'GaonBazaar Customer');

    final userPhone = state.currentUser?.phone.trim() ?? '';

    final userEmail = state.currentUser?.email;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: loc.isHindi ? 'होम पर वापस जाएं' : 'Back to Home',
          onPressed: () {
            if (onTabChange != null) {
              onTabChange!(0);
            } else if (Navigator.of(context).canPop()) {
              Navigator.of(context).pop();
            }
          },
        ),
        title: Text(
          loc.tr('tab_account'),
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          children: [
            // User Header Profile Card
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: isDark ? GBColors.cardDark : Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: isDark ? GBColors.borderDark : GBColors.borderLight,
                ),
              ),
              child: Row(
                children: [
                  Builder(
                    builder: (_) {
                      final avatarUrl = state.currentUser?.avatarUrl ?? '';
                      ImageProvider? avatarImg;
                      if (avatarUrl.startsWith('data:image')) {
                        try {
                          final idx = avatarUrl.indexOf(',');
                          if (idx != -1) avatarImg = MemoryImage(base64Decode(avatarUrl.substring(idx + 1)));
                        } catch (_) {}
                      } else if (avatarUrl.startsWith('http')) {
                        avatarImg = NetworkImage(avatarUrl);
                      }
                      return CircleAvatar(
                        radius: 28,
                        backgroundColor: GBColors.primary.withValues(alpha: 0.12),
                        backgroundImage: avatarImg,
                        child: avatarImg == null
                            ? const Icon(Icons.person, size: 32, color: GBColors.primary)
                            : null,
                      );
                    },
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          userName,
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          userPhone.isNotEmpty
                              ? '+91 $userPhone'
                              : (loc.isHindi ? 'मोबाइल नंबर उपलब्ध नहीं' : 'Mobile number not linked'),
                          style: TextStyle(
                            fontSize: 13,
                            color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight,
                          ),
                        ),
                        if (userEmail != null && userEmail.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            userEmail,
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight,
                            ),
                          ),
                        ],
                        const SizedBox(height: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: GBColors.primary.withOpacity(0.1),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            loc.isHindi ? 'गाँव बाज़ार सदस्य' : 'GaonBazaar Member',
                            style: const TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: GBColors.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.edit_outlined, size: 20, color: GBColors.primary),
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const ProfileScreen()),
                      );
                    },
                  ),
                ],
              ),
            ),

            const SizedBox(height: 14),

            if (state.currentUser?.orderingRestricted == true ||
                state.currentUser?.codDisabled == true ||
                (state.currentUser?.consecutiveAbusiveCancels ?? 0) > 0) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 14),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: state.currentUser?.orderingRestricted == true
                      ? GBColors.error.withValues(alpha: 0.08)
                      : Colors.amber.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: state.currentUser?.orderingRestricted == true
                        ? GBColors.error.withValues(alpha: 0.35)
                        : Colors.amber.shade400,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            state.currentUser?.orderingRestricted == true
                                ? loc.tr('ordering_restricted_title')
                                : state.currentUser?.codDisabled == true
                                    ? loc.tr('cod_disabled_title')
                                    : (loc.isHindi
                                        ? 'ऑर्डर कैंसिलेशन चेतावनी'
                                        : 'Cancellation Warning'),
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 13,
                              color: state.currentUser?.orderingRestricted == true
                                  ? GBColors.error
                                  : Colors.amber.shade900,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            '${state.currentUser?.consecutiveAbusiveCancels ?? 0}/3',
                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      state.currentUser?.orderingRestricted == true
                          ? loc.tr('ordering_restricted_desc')
                          : state.currentUser?.codDisabled == true
                              ? loc.tr('cod_disabled_desc')
                              : (loc.isHindi
                                  ? 'ऑर्डर पूरा होने पर चेतावनी अपने-आप रीसेट हो जाती है।'
                                  : 'Warning strike count resets automatically on a delivered order.'),
                      style: const TextStyle(fontSize: 12),
                    ),
                    const SizedBox(height: 6),
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const SupportHubScreen()),
                        );
                      },
                      icon: const Icon(Icons.support_agent_outlined, size: 15),
                      label: Text(
                        loc.isHindi ? 'सहायता टीम से बात करें' : 'Contact Support / Review',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            // Orders quick-access card right at the top of Account
            Material(
              key: const ValueKey('account_orders_card'),
              color: isDark ? GBColors.cardDark : Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(
                  color: GBColors.primary.withValues(alpha: 0.35),
                  width: 1.2,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (routeCtx) => OrdersTab(
                        onTabChange: (idx) {
                          Navigator.of(routeCtx).pop();
                          if (idx != 0 && onTabChange != null) {
                            onTabChange!(idx == 2 ? 3 : idx);
                          }
                        },
                      ),
                    ),
                  );
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                  child: Row(
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: GBColors.primary.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Icon(
                          Icons.receipt_long_rounded,
                          color: GBColors.primary,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              loc.isHindi ? 'मेरे ऑर्डर' : 'My Orders',
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 15,
                                color: isDark ? Colors.white : const Color(0xFF111827),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              loc.isHindi
                                  ? 'सक्रिय व पुराने ऑर्डर और लाइव ट्रैकिंग'
                                  : 'Track active deliveries & past orders',
                              style: TextStyle(
                                fontSize: 12,
                                color: isDark ? Colors.grey.shade400 : const Color(0xFF6B7280),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.chevron_right_rounded, color: GBColors.primary),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 14),

            // REMAINING PRIMARY ENTRIES LINKED TO DEDICATED FULL SCREENS
            Material(
              color: isDark ? GBColors.cardDark : Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(
                  color: isDark ? GBColors.borderDark : GBColors.borderLight,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  // 1. My Profile
                  _buildMenuItem(
                    context: context,
                    icon: Icons.person_outline_rounded,
                    title: loc.tr('menu_profile'),
                    subtitle: loc.isHindi ? 'यूज़रनेम और ईमेल पता' : 'Username and email address',
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const ProfileScreen()),
                      );
                    },
                  ),
                  const Divider(height: 1, indent: 56),

                  // 2. My Addresses
                  _buildMenuItem(
                    context: context,
                    icon: Icons.location_on_outlined,
                    title: loc.tr('menu_addresses'),
                    subtitle: state.hasConfirmedAddress
                        ? '${state.selectedAddress.village}${state.selectedAddress.block.isNotEmpty ? ", ${state.selectedAddress.block}" : ""}'
                        : (loc.isHindi ? 'अपना डिलीवरी पता जोड़ें' : 'Add your delivery address'),
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const MapPickerScreen()),
                      );
                    },
                  ),
                  const Divider(height: 1, indent: 56),

                  // 3. Payment Settings (Saved Cards — visible only when Razorpay COFT tokenization is active)
                  if (state.paymentCapabilities.onlineEnabled &&
                      state.paymentCapabilities.savedCardsEnabled) ...[
                    _buildMenuItem(
                      context: context,
                      icon: Icons.credit_card_outlined,
                      title: loc.tr('saved_cards_title'),
                      subtitle: loc.tr('saved_cards_subtitle'),
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const PaymentSettingsScreen()),
                        );
                      },
                    ),
                    const Divider(height: 1, indent: 56),
                  ],

                  // Help & Support
                  _buildMenuItem(
                    context: context,
                    icon: Icons.headset_mic_outlined,
                    title: loc.tr('menu_help'),
                    subtitle: loc.isHindi
                        ? 'सपोर्ट चैट, टिकट व ग्राहक सेवा'
                        : 'Support Chat, tickets & assistance',
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const SupportHubScreen()),
                      );
                    },
                  ),
                  const Divider(height: 1, indent: 56),

                  // 6. App Settings
                  _buildMenuItem(
                    context: context,
                    icon: Icons.settings_outlined,
                    title: loc.tr('menu_app_settings'),
                    subtitle: loc.isHindi
                        ? 'भाषा: हिंदी • थीम: ${isDark ? "डार्क" : "लाइट"}'
                        : 'Language: English • Theme: ${isDark ? "Dark" : "Light"}',
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const AppSettingsScreen()),
                      );
                    },
                  ),
                  const Divider(height: 1, indent: 56),

                  // 7. FAQ & Terms
                  _buildMenuItem(
                    context: context,
                    icon: Icons.policy_outlined,
                    title: loc.tr('menu_policies'),
                    subtitle: loc.isHindi
                        ? 'सवाल-जवाब, सहायता विषय, शर्तें व लाइसेंस'
                        : 'FAQs, help topics, terms, policies & licenses',
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const PoliciesScreen()),
                      );
                    },
                  ),
                  const Divider(height: 1, indent: 56),

                  // 8. Privacy & Security
                  _buildMenuItem(
                    context: context,
                    icon: Icons.security_outlined,
                    title: loc.tr('menu_privacy'),
                    subtitle: loc.isHindi
                        ? 'प्राइवेसी केंद्र, डेटा, इजाज़त और खाता सेटिंग'
                        : 'Privacy Center, data, consents & account controls',
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const PrivacySecurityScreen()),
                      );
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Material(
              color: isDark ? GBColors.cardDark : Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(
                  color: isDark ? GBColors.borderDark : GBColors.borderLight,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  _buildMenuItem(
                    key: const Key('menu_about_gaonbazaar'),
                    context: context,
                    icon: Icons.info_outline_rounded,
                    iconColor: GBColors.primary,
                    title: loc.isHindi ? 'अपना गाँवबाज़ार के बारे में' : 'About Apna GaonBazaar',
                    subtitle: loc.isHindi
                        ? 'ऐप जानकारी, नियम, FAQ (सवाल-जवाब) और सहायता'
                        : 'Platform overview, FAQs, policies & support',
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const AboutGaonBazaarScreen()),
                      );
                    },
                  ),
                  const Divider(height: 1, indent: 56),
                  _buildMenuItem(
                    context: context,
                    icon: Icons.logout_rounded,
                    iconColor: GBColors.primary,
                    title: loc.tr('menu_logout'),
                    subtitle: loc.isHindi
                        ? 'इस फ़ोन से बाहर निकलें (लॉग आउट)'
                        : 'Sign out of your current session on this device',
                    onTap: () => _confirmLogout(context, state, loc),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  void _confirmLogout(
    BuildContext context,
    CustomerAppState state,
    GBLocalizations loc,
  ) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(loc.tr('menu_logout')),
        content: Text(
          loc.isHindi
              ? 'क्या आप अपने खाते से लॉग आउट करना चाहते हैं? आपका खाता, पते व पुराने ऑर्डर सुरक्षित रहेंगे।'
              : 'Are you sure you want to log out? Your saved account, addresses, and order history will remain safe.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(loc.tr('cancel')),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: GBColors.primary,
              foregroundColor: Colors.white,
            ),
            onPressed: () {
              Navigator.of(ctx).pop();
              state.logout();
              Navigator.of(context).pushAndRemoveUntil(
                MaterialPageRoute(builder: (_) => const LanguageSelectionScreen()),
                (r) => false,
              );
            },
            child: Text(loc.tr('menu_logout')),
          ),
        ],
      ),
    );
  }

  Widget _buildMenuItem({
    Key? key,
    required BuildContext context,
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    Color? textColor,
    Color? iconColor,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return ListTile(
      key: key,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: (iconColor ?? GBColors.primary).withOpacity(0.1),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(icon, color: iconColor ?? GBColors.primary, size: 22),
      ),
      title: Text(
        title,
        style: TextStyle(
          fontWeight: FontWeight.w700,
          fontSize: 15,
          color: textColor,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: TextStyle(
          fontSize: 12,
          color: textColor?.withOpacity(0.7) ??
              (isDark ? GBColors.textMutedDark : GBColors.textMutedLight),
        ),
      ),
      trailing: Icon(
        Icons.chevron_right,
        size: 20,
        color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight,
      ),
      onTap: onTap,
    );
  }
}
