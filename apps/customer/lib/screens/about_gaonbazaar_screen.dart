import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import 'policies_screen.dart';
import 'support_hub_screen.dart';

/// Full About Apna GaonBazaar screen placed directly above Logout in Customer Settings,
/// mirroring the Partner About/FAQ layout with real repo rules and official support info.
class AboutGaonBazaarScreen extends StatelessWidget {
  const AboutGaonBazaarScreen({super.key});

  static const String _appVersion =
      String.fromEnvironment('APP_VERSION', defaultValue: '1.0.9');

  static const List<Map<String, String>> _faqs = [
    {
      'titleEn': '1. What is Apna GaonBazaar?',
      'bodyEn':
          'Apna GaonBazaar (apnagaonbazaar.in) connects village and semi-urban customers directly with nearby approved local shops for groceries, vegetables, dairy, food, fashion, electronics, and household essentials.',
      'titleHi': '1. अपना गाँवबाज़ार क्या है?',
      'bodyHi':
          'अपना गाँवबाज़ार (apnagaonbazaar.in) गाँव और कस्बों के ग्राहकों को पास की सत्यापित स्थानीय दुकानों से जोड़कर किराना, सब्ज़ी, दूध, खाना और रोज़मर्रा का सामान घर तक पहुँचाता है।',
    },
    {
      'titleEn': '2. How does the 8 km delivery area work?',
      'bodyEn':
          'Each active local store delivers within an 8.0 km service radius from its shop pin to your confirmed delivery pin. You can choose any delivery address via map search, Saved Addresses, or GPS.',
      'titleHi': '2. 8 किमी डिलीवरी क्षेत्र कैसे काम करता है?',
      'bodyHi':
          'हर खुली दुकान अपने पिन से 8.0 किमी के दायरे में डिलीवरी करती है। आप मैप खोज, सहेजे गए पते या GPS से अपना कोई भी डिलीवरी पता चुन सकते हैं।',
    },
    {
      'titleEn': '3. What are the delivery and platform fees?',
      'bodyEn':
          'Orders include itemized store prices, a flat ₹3.00 platform fee, distance-tiered delivery fees (0–2 km: ₹15 | 2–4 km: ₹20 | 4–6 km: ₹25 | 6–8 km: ₹35), and ₹10.00 handling fee only if Cash on Delivery (COD) is selected.',
      'titleHi': '3. डिलीवरी और प्लेटफ़ॉर्म शुल्क क्या हैं?',
      'bodyHi':
          'बिल में सामान की कीमत, तय ₹3.00 प्लेटफ़ॉर्म शुल्क, दूरी आधारित डिलीवरी शुल्क (0–2 किमी: ₹15 | 2–4 किमी: ₹20 | 4–6 किमी: ₹25 | 6–8 किमी: ₹35), और केवल कैश ऑन डिलीवरी (COD) पर ₹10.00 शुल्क लगता है।',
    },
    {
      'titleEn': '4. What payment methods are supported?',
      'bodyEn':
          'You can pay via UPI (Google Pay, PhonePe, Paytm, BHIM, other UPI apps), Credit / Debit Cards, Net Banking, eligible EMI (where supported by Razorpay), or Cash on Delivery (COD).',
      'titleHi': '4. भुगतान के कौन-से तरीके उपलब्ध हैं?',
      'bodyHi':
          'आप UPI (Google Pay, PhonePe, Paytm, BHIM), क्रेडिट/डेबिट कार्ड, नेट बैंकिंग, योग्य EMI या कैश ऑन डिलीवरी (COD) से भुगतान कर सकते हैं।',
    },
    {
      'titleEn': '5. Can I cancel an order after placing it?',
      'bodyEn':
          'Yes. You may cancel free of charge within 120 seconds (2 minutes) of placing an order. Approved online refunds return 100% directly to your original payment source with ₹0 deduction.',
      'titleHi': '5. क्या ऑर्डर देने के बाद रद्द किया जा सकता है?',
      'bodyHi':
          'हाँ। ऑर्डर देने के 120 सेकंड (2 मिनट) के भीतर निःशुल्क रद्द किया जा सकता है। मंज़ूर ऑनलाइन रिफंड बिना किसी कटौती के सीधे आपके मूल भुगतान खाते में वापस आता है।',
    },
    {
      'titleEn': '6. How do I contact support?',
      'bodyEn':
          'Open Help & Support inside your Account tab, or email our official desk at contact@apnagaonbazaar.in.',
      'titleHi': '6. सहायता टीम से संपर्क कैसे करें?',
      'bodyHi':
          'अपने अकाउंट टैब में Help & Support खोलें या हमारे आधिकारिक ईमेल contact@apnagaonbazaar.in पर संपर्क करें।',
    },
  ];

  @override
  Widget build(BuildContext context) {
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          isHi ? 'अपना गाँवबाज़ार के बारे में' : 'About Apna GaonBazaar',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: GBColors.primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: GBColors.primary.withValues(alpha: 0.25)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isHi ? 'अपना गाँवबाज़ार' : 'Apna GaonBazaar',
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w900,
                    color: GBColors.primary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  isHi
                      ? 'स्थानीय गाँव और कस्बे का अपना डिजिटल बाज़ार'
                      : 'Your local village & town digital marketplace',
                  style: TextStyle(
                    fontSize: 13,
                    color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  'Version $_appVersion • apnagaonbazaar.in',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Support: contact@apnagaonbazaar.in',
                  style: TextStyle(fontSize: 12),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text(
            isHi ? 'अक्सर पूछे जाने वाले प्रश्न (FAQ)' : 'Frequently Asked Questions (FAQ)',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(
              color: isDark ? GBColors.cardDark : Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: isDark ? GBColors.borderDark : GBColors.borderLight,
              ),
            ),
            child: Column(
              children: [
                for (int i = 0; i < _faqs.length; i++) ...[
                  if (i > 0) const Divider(height: 1),
                  ExpansionTile(
                    initiallyExpanded: i == 0,
                    title: Text(
                      isHi ? _faqs[i]['titleHi']! : _faqs[i]['titleEn']!,
                      style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                    ),
                    childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                    children: [
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          isHi ? _faqs[i]['bodyHi']! : _faqs[i]['bodyEn']!,
                          style: const TextStyle(fontSize: 13, height: 1.45),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const PoliciesScreen()),
                    );
                  },
                  icon: const Icon(Icons.description_outlined, size: 18),
                  label: Text(isHi ? 'नियम व नीतियाँ' : 'Legal & Policies'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: GBColors.primary,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const SupportHubScreen()),
                    );
                  },
                  icon: const Icon(Icons.support_agent_outlined, size: 18),
                  label: Text(isHi ? 'सहायता' : 'Support'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}
