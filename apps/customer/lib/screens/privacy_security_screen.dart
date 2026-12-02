import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import '../state/app_state.dart';
import 'language_selection_screen.dart';
import 'policies_screen.dart';
import 'support_chat_screen.dart';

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
    final userPhone = state.currentUser?.phone ?? '';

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
          // 1. Privacy Information
          _SectionHeader(title: isHi ? 'गोपनीयता जानकारी' : 'Privacy Information'),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: _cardDecoration(isDark),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _InfoTile(
                  icon: Icons.verified_user_outlined,
                  title: isHi ? 'कौन-सा डेटा सहेजा जाता है' : 'Data We Collect & Store',
                  body: isHi
                      ? 'ऑर्डर व डिलीवरी के लिए आपका मोबाइल नंबर, नाम, वैकल्पिक ईमेल, डिलीवरी पते और ऑर्डर इतिहास सहेजे जाते हैं।'
                      : 'We store only what is needed to fulfill deliveries and support: your mobile number, name, optional email, delivery addresses, and order history.',
                ),
                const Divider(height: 22),
                _InfoTile(
                  icon: Icons.location_on_outlined,
                  title: isHi ? 'लोकेशन का उपयोग' : 'Location Usage',
                  body: isHi
                      ? 'जीपीएस या चुना हुआ पता केवल नजदीकी उपलब्ध दुकानें दिखाने और ऑर्डर डिलीवरी के लिए उपयोग होता है।'
                      : 'Location is used strictly to check nearby available stores and deliver your orders accurately.',
                ),
                const Divider(height: 22),
                _InfoTile(
                  icon: Icons.lock_outline,
                  title: isHi ? 'भुगतान गोपनीयता' : 'Payment Protection',
                  body: isHi
                      ? 'कार्ड नंबर, CVV या UPI पिन कभी भी हमारे सर्वर या फ़ोन में सहेजे नहीं जाते। ऑनलाइन भुगतान सुरक्षित गेटवे के माध्यम से होता है।'
                      : 'Raw card numbers, CVVs, and UPI PINs are never collected or stored by the app. Online payments are processed securely by Razorpay.',
                ),
                const Divider(height: 22),
                _InfoTile(
                  icon: Icons.mail_outline,
                  title: isHi ? 'डेटा और सहायता संपर्क' : 'Data & Privacy Inquiries',
                  body: isHi
                      ? 'गोपनीयता संबंधी किसी प्रश्न के लिए contact@apnagaonbazaar.in पर संपर्क करें।'
                      : 'For any privacy questions or data inquiries, write to contact@apnagaonbazaar.in.',
                ),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const PoliciesScreen()),
                      );
                    },
                    icon: const Icon(Icons.policy_outlined, size: 18),
                    label: Text(isHi ? 'पूरी नीतियां व शर्तें पढ़ें' : 'View Full Policies & Terms'),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 20),

          // 2. Account & Login Security
          _SectionHeader(title: isHi ? 'खाता और लॉगिन सुरक्षा' : 'Account & Login Security'),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: _cardDecoration(isDark),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(9),
                      decoration: BoxDecoration(
                        color: GBColors.primary.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.phonelink_lock_outlined, color: GBColors.primary, size: 22),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isHi ? 'OTP सत्यापित मोबाइल सत्र' : 'OTP-Verified Mobile Session',
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            userPhone.isNotEmpty
                                ? (isHi ? 'साइन-इन नंबर: +91 $userPhone' : 'Signed-in phone: +91 $userPhone')
                                : (isHi ? 'मोबाइल OTP लॉगिन सक्रिय' : 'Mobile OTP login active'),
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark ? GBColors.textSecondaryDark : GBColors.textSecondaryLight,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  isHi
                      ? 'अपने खाते की सुरक्षा के लिए अपना OTP किसी के साथ साझा न करें। यदि आपको अनधिकृत गतिविधि का संदेह हो तो तुरंत नीचे से लॉग आउट करें या सहायता चैट पर संपर्क करें।'
                      : 'Never share your SMS OTP with anyone, including delivery or store staff. If you notice unfamiliar activity, log out below or reach Support Chat immediately.',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.4,
                    color: isDark ? GBColors.textSecondaryDark : GBColors.textSecondaryLight,
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const SupportChatScreen()),
                    );
                  },
                  icon: const Icon(Icons.support_agent_outlined, size: 18),
                  label: Text(isHi ? 'लॉगिन / सुरक्षा सहायता खोलें' : 'Contact Support Chat'),
                ),
              ],
            ),
          ),

          const SizedBox(height: 20),

          // 3. Session Control (Logout)
          _SectionHeader(title: isHi ? 'सत्र नियंत्रण' : 'Session Controls'),
          Material(
            color: isDark ? GBColors.cardDark : Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: isDark ? GBColors.borderDark : GBColors.borderLight),
            ),
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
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

          const SizedBox(height: 28),

          // 4. Delete Account & Data (Safely at bottom with clear warning)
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

  BoxDecoration _cardDecoration(bool isDark) {
    return BoxDecoration(
      color: isDark ? GBColors.cardDark : Colors.white,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: isDark ? GBColors.borderDark : GBColors.borderLight),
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
              const SizedBox(height: 3),
              Text(
                body,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.4,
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
