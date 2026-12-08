import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import 'package:url_launcher/url_launcher.dart';
import '../state/app_state.dart';
import 'faq_terms_documents.dart';
import 'language_selection_screen.dart';
import 'privacy_center_subscreens.dart';

/// Privacy Center screen accessed from Account -> Privacy & Security.
/// Houses strictly the 6 required privacy & account-control rows:
///   1. Privacy Policy
///   2. Request My Data
///   3. Consent Management
///   4. Grievance Redressal
///   5. Deactivate My Account
///   6. Delete My Account
class PrivacySecurityScreen extends StatefulWidget {
  const PrivacySecurityScreen({super.key});

  @override
  State<PrivacySecurityScreen> createState() => _PrivacySecurityScreenState();
}

class _PrivacySecurityScreenState extends State<PrivacySecurityScreen> {
  bool _deleting = false;

  void _confirmDeleteAccount(
    BuildContext context,
    CustomerAppState state,
    GBLocalizations loc,
  ) {
    final isHi = loc.isHindi;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          isHi ? 'खाता और डेटा स्थायी रूप से हटाएं?' : 'Delete Account & Data',
        ),
        content: Text(
          isHi
              ? 'आपका नाम, ईमेल और सहेजे गए पते स्थायी रूप से हटा दिए जाएंगे और सत्र समाप्त हो जाएगा। कर व वित्तीय नियमों के अनुसार आवश्यक लेनदेन रिकॉर्ड कानून द्वारा निर्धारित अवधि तक सुरक्षित रखे जा सकते हैं। सक्रिय डिलीवरी चलने पर खाता नहीं हटाया जा सकता।'
              : 'Your profile details and saved addresses will be permanently erased and your session will end. Essential accounting and completed transaction records may be retained as required by law. Accounts with active deliveries cannot be deleted until orders finish.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(loc.tr('cancel')),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: GBColors.error,
              foregroundColor: Colors.white,
            ),
            onPressed: _deleting
                ? null
                : () async {
                    Navigator.of(ctx).pop();
                    setState(() => _deleting = true);
                    final result = await state.deleteAccount();
                    if (!context.mounted) return;
                    setState(() => _deleting = false);
                    if (result['success'] == true) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            result['message']?.toString() ??
                                (isHi
                                    ? 'आपका खाता हटा दिया गया है।'
                                    : 'Your account has been deleted.'),
                          ),
                          backgroundColor: GBColors.success,
                        ),
                      );
                      Navigator.of(context).pushAndRemoveUntil(
                        MaterialPageRoute(
                            builder: (_) => const LanguageSelectionScreen()),
                        (r) => false,
                      );
                    } else {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            result['message']?.toString() ??
                                (isHi
                                    ? 'अभी खाता हटाया नहीं जा सका।'
                                    : 'Could not delete account right now.'),
                          ),
                          backgroundColor: GBColors.error,
                        ),
                      );
                    }
                  },
            child: Text(isHi ? 'स्थायी रूप से हटाएं' : 'Delete Permanently'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = AppStateProvider.of(context);
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardColor = isDark ? GBColors.cardDark : Colors.white;
    final borderColor = isDark ? GBColors.borderDark : GBColors.borderLight;
    final subtitleColor =
        isDark ? GBColors.textSecondaryDark : GBColors.textSecondaryLight;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: isHi ? 'पीछे जाएं' : 'Back',
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          isHi ? 'प्राइवेसी केंद्र' : 'Privacy Center',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Material(
            color: cardColor,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: borderColor),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                _PrivacyRow(
                  icon: Icons.policy_outlined,
                  iconColor: GBColors.primary,
                  title: isHi ? 'प्राइवेसी पॉलिसी' : 'Privacy Policy',
                  subtitle: isHi
                      ? 'डेटा सुरक्षा, GPS उपयोग और पेमेंट सुरक्षा के नियम'
                      : 'How we handle your profile, location & payment security',
                  subtitleColor: subtitleColor,
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const PrivacyPolicyScreen(),
                      ),
                    );
                  },
                ),
                Divider(height: 1, indent: 56, color: borderColor),
                _PrivacyRow(
                  icon: Icons.download_for_offline_outlined,
                  iconColor: GBColors.primary,
                  title: isHi ? 'मेरा डेटा मांगें' : 'Request My Data',
                  subtitle: isHi
                      ? 'अपने प्रोफाइल, पते, पेमेंट और ऑर्डर का पूरा ब्योरा डाउनलोड करें'
                      : 'View and export a copy of your account data summary',
                  subtitleColor: subtitleColor,
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const RequestMyDataScreen(),
                      ),
                    );
                  },
                ),
                Divider(height: 1, indent: 56, color: borderColor),
                _PrivacyRow(
                  icon: Icons.tune_outlined,
                  iconColor: GBColors.primary,
                  title: isHi ? 'इजाज़त सेटिंग्स' : 'Consent Management',
                  subtitle: isHi
                      ? 'अपनी मर्ज़ी की इजाज़त बदलें व जरूरी नियम देखें'
                      : 'Manage optional consents and view mandatory notices',
                  subtitleColor: subtitleColor,
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const ConsentManagementScreen(),
                      ),
                    );
                  },
                ),
                Divider(height: 1, indent: 56, color: borderColor),
                _PrivacyRow(
                  icon: Icons.mark_email_read_outlined,
                  iconColor: GBColors.primary,
                  title: isHi ? 'शिकायत और हल' : 'Grievance Redressal',
                  subtitle: isHi
                      ? 'GRV नंबर के साथ प्राइवेसी शिकायत दर्ज करें और ट्रैक करें'
                      : 'Submit & track grievances with contact@apnagaonbazaar.in',
                  subtitleColor: subtitleColor,
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const GrievanceRedressalScreen(),
                      ),
                    );
                  },
                ),
                Divider(height: 1, indent: 56, color: borderColor),
                _PrivacyRow(
                  icon: Icons.pause_circle_outline,
                  iconColor: Colors.orange.shade700,
                  title: isHi ? 'कुछ समय के लिए खाता बंद करें' : 'Deactivate My Account',
                  subtitle: isHi
                      ? 'डेटा बचाकर रखें (अगली बार OTP लॉगिन से फिर चालू हो जाएगा)'
                      : 'Temporarily pause account; reactivates on next SMS OTP login',
                  subtitleColor: subtitleColor,
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const DeactivateAccountScreen(),
                      ),
                    );
                  },
                ),
                Divider(height: 1, indent: 56, color: borderColor),
                _PrivacyRow(
                  icon: Icons.delete_forever_outlined,
                  iconColor: GBColors.error,
                  titleColor: GBColors.error,
                  title: isHi ? 'अकाउंट डिलीट करना' : 'Delete My Account',
                  subtitle: isHi
                      ? 'व्यक्तिगत जानकारी व सेव पते हमेशा के लिए हटाएं'
                      : 'Permanently erase personal details and saved addresses',
                  subtitleColor: subtitleColor,
                  trailing: _deleting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: GBColors.error,
                          ),
                        )
                      : null,
                  onTap: _deleting
                      ? null
                      : () => _confirmDeleteAccount(context, state, loc),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          GBLegalLinksCard(
            isHindi: isHi,
            onOpenUrl: (url) async {
              final uri = Uri.parse(url);
              if (await canLaunchUrl(uri)) {
                await launchUrl(uri, mode: LaunchMode.externalApplication);
              }
            },
          ),
        ],
      ),
    );
  }
}

class _PrivacyRow extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final Color? titleColor;
  final String title;
  final String subtitle;
  final Color subtitleColor;
  final Widget? trailing;
  final VoidCallback? onTap;

  const _PrivacyRow({
    required this.icon,
    required this.iconColor,
    this.titleColor,
    required this.title,
    required this.subtitle,
    required this.subtitleColor,
    this.trailing,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      leading: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: iconColor.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(icon, color: iconColor, size: 22),
      ),
      title: Text(
        title,
        style: TextStyle(
          fontWeight: FontWeight.w700,
          fontSize: 15,
          color: titleColor,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: TextStyle(fontSize: 12, color: subtitleColor),
      ),
      trailing: trailing ?? const Icon(Icons.chevron_right_rounded, size: 20),
      onTap: onTap,
    );
  }
}

class PrivacyPolicyScreen extends StatelessWidget {
  const PrivacyPolicyScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final sections = [
      {
        'icon': Icons.verified_user_outlined,
        'title': isHi ? '1. हम क्या जानकारी लेते हैं' : '1. Information We Collect',
        'body': isHi
            ? 'हम सिर्फ ऑर्डर और डिलीवरी की सुविधा के लिए जरूरी जानकारी रखते हैं: आपका मोबाइल नंबर, नाम, ईमेल (जरूरी नहीं), सेव किए गए डिलीवरी पते, तथा ऑर्डर और मदद रिकॉर्ड।'
            : 'Apna GaonBazaar collects only information required to provide local store discovery, order fulfillment, and customer support: your verified mobile number, username, optional email address, saved delivery addresses, and order history.',
      },
      {
        'icon': Icons.location_on_outlined,
        'title': isHi ? '2. लोकेशन व GPS का इस्तेमाल' : '2. Location & Delivery Coordinates',
        'body': isHi
            ? 'आपके फ़ोन की लोकेशन व मैप पिन का इस्तेमाल सिर्फ 8.0 किमी के अंदर नजदीकी दुकानें दिखाने और डिलीवरी साथी को सही पते तक पहुँचाने के लिए होता है। लाइव लोकेशन शेयरिंग आपकी साफ इजाज़त से ही चालू होती है और डिलीवरी पूरी होते ही अपने-आप बंद हो जाती है।'
            : 'Device GPS and confirmed map-pin coordinates are used solely to show nearby serviceable stores within 8.0 km and to route assigned delivery runners accurately. Optional live location sharing activates only with your confirmation during active delivery and stops automatically once delivered.',
      },
      {
        'icon': Icons.lock_outline,
        'title': isHi ? '3. पेमेंट सुरक्षा' : '3. Payment Security',
        'body': isHi
            ? 'चेकआउट पर UPI, डेबिट/क्रेडिट कार्ड, नेट बैंकिंग, योग्य EMI (Razorpay क्षमता के हिसाब से) और कैश ऑन डिलीवरी (COD) से पेमेंट होता है। ऐप कभी आपका पूरा कार्ड नंबर, CVV, UPI पिन या नेट बैंकिंग पासवर्ड सेव नहीं करता। सेव किए गए कार्ड की सुविधा RBI नियमों के चालू होने तक बंद है।'
            : 'Checkout supports UPI, Debit & Credit Cards, Net Banking, eligible EMI (per live Razorpay capabilities), and Cash on Delivery (COD). Apna GaonBazaar never stores raw card numbers, CVVs, net banking passwords, or UPI PINs; saved-card tokenization stays disabled until RBI COFT provider activation.',
      },
      {
        'icon': Icons.shield_outlined,
        'title': isHi ? '4. डेटा सुरक्षा और आपके कंट्रोल' : '4. Data Protection & Your Controls',
        'body': isHi
            ? 'आपका निजी डेटा किसी भी विज्ञापन कंपनी को बेचा या दिया नहीं जाता। आप प्राइवेसी केंद्र से अपना डेटा देख/डाउनलोड कर सकते हैं, मर्ज़ी की इजाज़त बदल सकते हैं, कुछ समय के लिए खाता बंद कर सकते हैं या अकाउंट डिलीट कर सकते हैं।'
            : 'We never sell or rent your personal information to third-party advertisers. Legal billing and tax records are retained only as mandated by Indian law. You can export your data, update optional consents, deactivate temporarily, or permanently delete your account inside Privacy Center.',
      },
      {
        'icon': Icons.mail_outline,
        'title': isHi ? '5. प्राइवेसी संपर्क' : '5. Privacy Contact',
        'body': isHi
            ? 'डेटा सुरक्षा, सुधार या शिकायत के हल के लिए प्राइवेसी केंद्र का इस्तेमाल करें या मेल करें: contact@apnagaonbazaar.in'
            : 'For privacy inquiries, data correction requests, or grievance redressal, use Privacy Center in-app or contact: contact@apnagaonbazaar.in',
      },
    ];

    return Scaffold(
      appBar: AppBar(
        title: Text(
          isHi ? 'प्राइवेसी पॉलिसी' : 'Privacy Policy',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: GBColors.primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: GBColors.primary.withValues(alpha: 0.25),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isHi
                      ? 'अपना गाँव बाज़ार — प्राइवेसी पॉलिसी'
                      : 'Apna GaonBazaar — Privacy Policy',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
                    color: GBColors.primary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  isHi ? 'लागू होने की तारीख: दिसंबर 2026' : 'Effective Date: December 2026',
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark
                        ? GBColors.textSecondaryDark
                        : GBColors.textSecondaryLight,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          ...sections.map(
            (s) => Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: isDark ? GBColors.cardDark : Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: isDark ? GBColors.borderDark : GBColors.borderLight,
                ),
              ),
              child: _InfoTile(
                icon: s['icon'] as IconData,
                title: s['title'] as String,
                body: s['body'] as String,
              ),
            ),
          ),
          const SizedBox(height: 6),
          OutlinedButton.icon(
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const MarketplacePoliciesScreen(),
                ),
              );
            },
            icon: const Icon(Icons.policy_outlined, size: 18),
            label: Text(
              isHi
                  ? 'लागू बाज़ार नीतियां देखें'
                  : 'View Applicable Marketplace Policies',
            ),
          ),
          const SizedBox(height: 20),
        ],
      ),
    );
  }
}

class _InfoTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String body;
  const _InfoTile({
    required this.icon,
    required this.title,
    required this.body,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: GBColors.primary),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 13.5,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                body,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.45,
                  color: isDark
                      ? GBColors.textSecondaryDark
                      : GBColors.textSecondaryLight,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
