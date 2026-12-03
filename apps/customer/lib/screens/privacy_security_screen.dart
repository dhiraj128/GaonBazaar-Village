import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import '../state/app_state.dart';
import 'language_selection_screen.dart';
import 'policies_screen.dart';

class PrivacySecurityScreen extends StatefulWidget {
  const PrivacySecurityScreen({super.key});

  @override
  State<PrivacySecurityScreen> createState() => _PrivacySecurityScreenState();
}

class _PrivacySecurityScreenState extends State<PrivacySecurityScreen> {
  bool _deleting = false;

  void _confirmLogout(BuildContext context, CustomerAppState state, GBLocalizations loc) {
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

  void _confirmDeleteAccount(BuildContext context, CustomerAppState state, GBLocalizations loc) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(loc.isHindi ? 'खाता और डेटा हटाने की पुष्टि' : 'Delete Account & Data'),
        content: Text(
          loc.isHindi
              ? 'आपका नाम, ईमेल और सहेजे गए पते स्थायी रूप से हटा दिए जाएंगे और सत्र समाप्त हो जाएगा। कर एवं वित्तीय नियमों के अनुसार आवश्यक लेनदेन रिकॉर्ड कानून द्वारा निर्धारित अवधि तक सुरक्षित रखे जा सकते हैं। सक्रिय डिलीवरी चलने पर खाता नहीं हटाया जा सकता।'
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
                                (loc.isHindi ? 'खाता हटा दिया गया।' : 'Your account has been deleted.'),
                          ),
                          backgroundColor: GBColors.success,
                        ),
                      );
                      Navigator.of(context).pushAndRemoveUntil(
                        MaterialPageRoute(builder: (_) => const LanguageSelectionScreen()),
                        (r) => false,
                      );
                    } else {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(result['message']?.toString() ?? 'Could not delete account right now.'),
                          backgroundColor: GBColors.error,
                        ),
                      );
                    }
                  },
            child: Text(loc.isHindi ? 'स्थायी रूप से हटाएं' : 'Delete Permanently'),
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

    return Scaffold(
      appBar: AppBar(
        title: Text(
          isHi ? 'गोपनीयता और सुरक्षा' : 'Privacy & Security',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // 1. Privacy Policy (single clean clickable row opening dedicated document screen)
          Material(
            color: isDark ? GBColors.cardDark : Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: isDark ? GBColors.borderDark : GBColors.borderLight),
            ),
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              key: const Key('tile_privacy_policy'),
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              leading: Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: GBColors.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.privacy_tip_outlined, color: GBColors.primary),
              ),
              title: Text(
                isHi ? 'गोपनीयता नीति' : 'Privacy Policy',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const PrivacyPolicyScreen()),
                );
              },
            ),
          ),

          const SizedBox(height: 16),

          // 2. Session Control (Logout)
          Material(
            color: isDark ? GBColors.cardDark : Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: isDark ? GBColors.borderDark : GBColors.borderLight),
            ),
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              leading: Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: GBColors.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.logout_rounded, color: GBColors.primary),
              ),
              title: Text(
                loc.tr('menu_logout'),
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
              ),
              subtitle: Text(
                isHi
                    ? 'इस डिवाइस से साइन आउट करें (आपका खाता व ऑर्डर सुरक्षित रहेंगे)'
                    : 'Sign out of this device (keeps your account and order history intact)',
                style: TextStyle(
                  fontSize: 12,
                  color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight,
                ),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _confirmLogout(context, state, loc),
            ),
          ),

          const SizedBox(height: 24),

          // 3. Account & Data Deletion
          _SectionHeader(title: isHi ? 'खाता स्थायी रूप से हटाएं' : 'Danger Zone'),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: GBColors.error.withValues(alpha: isDark ? 0.12 : 0.05),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: GBColors.error.withValues(alpha: 0.35)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.warning_amber_rounded, color: GBColors.error, size: 22),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        isHi ? 'खाता और डेटा हटाएं' : 'Delete Account & Data',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                          color: GBColors.error,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  isHi
                      ? 'यह स्थायी कार्रवाई है। आपका व्यक्तिगत डेटा और सहेजे गए पते हटा दिए जाएंगे; कानून द्वारा आवश्यक लेनदेन व बिलिंग रिकॉर्ड अलग से सुरक्षित रह सकते हैं।'
                      : 'This permanently deletes your profile details and saved addresses. Legal/tax order records may be retained separately as required. This cannot be undone.',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.4,
                    color: isDark ? GBColors.textSecondaryDark : GBColors.textSecondaryLight,
                  ),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: GBColors.error,
                      side: const BorderSide(color: GBColors.error, width: 1.4),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: _deleting ? null : () => _confirmDeleteAccount(context, state, loc),
                    icon: _deleting
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2, color: GBColors.error),
                          )
                        : const Icon(Icons.delete_forever_outlined),
                    label: Text(
                      isHi ? 'खाता और डेटा हटाएं' : 'Delete Account & Data',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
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
        'title': isHi ? '1. एकत्र किया जाने वाला डेटा' : '1. Information We Collect',
        'body': isHi
            ? 'हम केवल आपके ऑर्डर और डिलीवरी सेवाओं के लिए आवश्यक जानकारी सहेजते हैं: आपका सत्यापित मोबाइल नंबर, नाम, वैकल्पिक ईमेल पता, सहेजे गए डिलीवरी पते, तथा ऑर्डर व सहायता इतिहास।'
            : 'Apna GaonBazaar collects only information required to provide local store discovery, order fulfillment, and customer support: your verified mobile number, username, optional email address, saved delivery addresses, and order history.',
      },
      {
        'icon': Icons.location_on_outlined,
        'title': isHi ? '2. लोकेशन व जीपीएस का उपयोग' : '2. Location & Delivery Coordinates',
        'body': isHi
            ? 'आपके डिवाइस की लोकेशन व मानचित्र पिन निर्देशांक का उपयोग केवल 8.0 किमी सेवा क्षेत्र के भीतर नजदीकी दुकानें दिखाने और डिलीवरी साथी को सटीक पते तक पहुँचाने के लिए किया जाता है। लाइव लोकेशन शेयरिंग आपकी स्पष्ट सहमति से ही चालू होती है और डिलीवरी पूर्ण होने पर स्वतः बंद हो जाती है।'
            : 'Device GPS and confirmed map-pin coordinates are used solely to show nearby serviceable stores within 8.0 km and to route assigned delivery runners accurately. Optional live location sharing activates only with your confirmation during active delivery and stops automatically once delivered.',
      },
      {
        'icon': Icons.lock_outline,
        'title': isHi ? '3. भुगतान और कार्ड सुरक्षा' : '3. Payment & Card Security',
        'body': isHi
            ? 'ऐप कभी भी आपका पूरा डेबिट/क्रेडिट कार्ड नंबर, CVV, बैंक खाता नंबर या UPI पिन संग्रहीत नहीं करता। सभी ऑनलाइन भुगतान RBI दिशानिर्देशों के अनुरूप अधिकृत भुगतान गेटवे (Razorpay) द्वारा एन्क्रिप्टेड तरीके से प्रोसेस होते हैं।'
            : 'Apna GaonBazaar never collects or stores raw Debit/Credit Card numbers, CVVs, full bank account numbers, or UPI PINs. Online transactions are processed securely through Razorpay in compliance with RBI tokenization rules.',
      },
      {
        'icon': Icons.shield_outlined,
        'title': isHi ? '4. डेटा साझा न करना एवं खाता हटाना' : '4. Data Protection & Deletion Rights',
        'body': isHi
            ? 'आपका व्यक्तिगत डेटा कभी किसी तीसरे पक्ष को बेचा या विपणन के लिए साझा नहीं किया जाता। आप गोपनीयता और सुरक्षा स्क्रीन से जब चाहें अपना खाता व पते स्थायी रूप से हटाने का अनुरोध कर सकते हैं।'
            : 'We never sell or rent your personal information to third-party advertisers. Legal billing and tax transaction records are retained only as mandated by Indian law. You may permanently delete your profile and saved addresses anytime from Privacy & Security.',
      },
      {
        'icon': Icons.mail_outline,
        'title': isHi ? '5. गोपनीयता संपर्क' : '5. Privacy Contact',
        'body': isHi
            ? 'डेटा सुरक्षा या गोपनीयता संबंधी प्रश्नों के लिए ईमेल करें: contact@apnagaonbazaar.in'
            : 'For privacy inquiries, data correction requests, or grievance redressal, contact: contact@apnagaonbazaar.in',
      },
    ];

    return Scaffold(
      appBar: AppBar(
        title: Text(
          isHi ? 'गोपनीयता नीति' : 'Privacy Policy',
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
              border: Border.all(color: GBColors.primary.withValues(alpha: 0.25)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isHi ? 'अपना गाँव बाज़ार — गोपनीयता नीति' : 'Apna GaonBazaar — Privacy Policy',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: GBColors.primary),
                ),
                const SizedBox(height: 4),
                Text(
                  isHi ? 'अंतिम अद्यतन: दिसंबर 2026' : 'Effective Date: December 2026',
                  style: TextStyle(fontSize: 12, color: isDark ? GBColors.textSecondaryDark : GBColors.textSecondaryLight),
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
                border: Border.all(color: isDark ? GBColors.borderDark : GBColors.borderLight),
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
                MaterialPageRoute(builder: (_) => const PoliciesScreen()),
              );
            },
            icon: const Icon(Icons.policy_outlined, size: 18),
            label: Text(isHi ? 'सभी सेवा शर्तें व नीतियां देखें' : 'View Full Marketplace Terms & Policies'),
          ),
          const SizedBox(height: 20),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  const _SectionHeader({required this.title});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w800,
          color: Theme.of(context).brightness == Brightness.dark
              ? GBColors.textSecondaryDark
              : GBColors.textSecondaryLight,
        ),
      ),
    );
  }
}

class _InfoTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String body;
  const _InfoTile({required this.icon, required this.title, required this.body});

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
              Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
              const SizedBox(height: 4),
              Text(
                body,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.45,
                  color: isDark ? GBColors.textSecondaryDark : GBColors.textSecondaryLight,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
