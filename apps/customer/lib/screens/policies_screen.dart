import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import 'faq_terms_documents.dart';
import 'privacy_security_screen.dart';
import 'support_hub_screen.dart';

/// Main FAQ & Terms screen accessed from Account -> FAQ & Terms.
/// Houses:
///   1. Browse Help (live keyword filter + category pills + clean link to Help & Support)
///   2. Expandable FAQs across all 15 genuine customer & platform topics
///   3. Terms, Policies & Licenses (Terms of Use, Privacy Policy, Applicable Marketplace Policies, Third-Party Licenses)
class PoliciesScreen extends StatefulWidget {
  const PoliciesScreen({super.key});

  @override
  State<PoliciesScreen> createState() => _PoliciesScreenState();
}

class _PoliciesScreenState extends State<PoliciesScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _selectedCategory = 'All';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<Map<String, String>> _buildFaqList(bool isHi) {
    return [
      {
        'category': 'Orders',
        'q': isHi
            ? '1. अपना गाँव बाज़ार पर ऑर्डर कैसे करें?'
            : '1. How do I place an order on Apna GaonBazaar?',
        'a': isHi
            ? 'अपना डिलीवरी पता या वर्तमान जीपीएस लोकेशन कन्फर्म करें, अपने 8.0 किमी दायरे की नजदीकी दुकान चुनें, कार्ट में सामान जोड़ें और चेकआउट पर UPI या कैश ऑन डिलीवरी चुनकर ऑर्डर पूरा करें।'
            : 'Confirm your delivery location, pick any active neighborhood store within 8.0 km, add items to your cart, and complete checkout using UPI or Cash on Delivery (COD).',
      },
      {
        'category': 'Orders',
        'q': isHi
            ? '2. मेरे गांव या पते पर डिलीवरी उपलब्ध है या नहीं, यह कैसे तय होता है?'
            : '2. How does the 8.0 km delivery serviceability check work?',
        'a': isHi
            ? 'ऐप प्रत्येक सक्रिय दुकान से आपके पिन किए गए डिलीवरी निर्देशांक तक सटीक हैवर्सिन दूरी (अधिकतम 8.0 किमी) की जांच करता है। 8.0 किमी से अधिक दूरी वाली दुकानें चेकआउट पर स्वतः ब्लॉक रहती हैं।'
            : 'Serviceability is checked dynamically using Haversine distance from each local store to your confirmed map pin, up to a strict maximum radius of 8.0 km.',
      },
      {
        'category': 'Location',
        'q': isHi
            ? '3. यदि जीपीएस में गांव या पिनकोड थोड़ा गलत दिखे तो मैं क्या करूँ?'
            : '3. How can I adjust my map pin or fix my village, tola, and PIN code?',
        'a': isHi
            ? 'पता चुनें स्क्रीन पर आप वर्तमान जीपीएस स्थान पुनः जांच सकते हैं, मानचित्र पर पिन को अपने घर तक खिसका सकते हैं, या नीचे दिए गए बॉक्स में गांव, टोला, पिनकोड और लैंडमार्क मैन्युअल रूप से सुधार कर सहेज सकते हैं।'
            : 'On the location picker, use Current Location for fresh GPS coordinates, drag the map pin to your exact doorstep, search any Indian village or town, and edit your house, tola, village, landmark, or PIN code before saving.',
      },
      {
        'category': 'Payments',
        'q': isHi
            ? '4. प्लेटफ़ॉर्म शुल्क और दूरी आधारित डिलीवरी शुल्क कितना लगता है?'
            : '4. What are the platform fee and delivery charges?',
        'a': isHi
            ? 'हर ऑर्डर पर ₹3.00 का निश्चित प्लेटफ़ॉर्म शुल्क लगता है। डिलीवरी शुल्क दुकान से दूरी पर आधारित है: 0–2 किमी: ₹15 | 2–4 किमी: ₹20 | 4–6 किमी: ₹25 | 6–8 किमी: ₹35।'
            : 'A fixed ₹3.00 platform fee applies per order. Distance-based delivery fees are: 0–2 km: ₹15 | 2–4 km: ₹20 | 4–6 km: ₹25 | 6–8 km: ₹35, with zero surge pricing.',
      },
      {
        'category': 'Payments',
        'q': isHi
            ? '5. क्या डेबिट या क्रेडिट कार्ड से भुगतान उपलब्ध है?'
            : '5. Which payment methods are accepted? Are debit or credit cards supported?',
        'a': isHi
            ? 'वर्तमान में चेकआउट पर केवल UPI (GPay, PhonePe, Paytm, BHIM, अन्य UPI ऐप या सत्यापित UPI ID) और कैश ऑन डिलीवरी (COD) उपलब्ध हैं। डेबिट और क्रेडिट कार्ड भुगतान समर्थित नहीं हैं।'
            : 'Checkout supports strictly UPI (GPay, PhonePe, Paytm, BHIM, saved UPI IDs, or Razorpay UPI Checkout) and Cash on Delivery (COD). Debit and Credit Card payments are not supported.',
      },
      {
        'category': 'Payments',
        'q': isHi
            ? '6. कैश ऑन डिलीवरी (COD) पर ₹10 अतिरिक्त शुल्क क्यों लगता है?'
            : '6. Why is there a ₹10 handling fee on Cash on Delivery (COD)?',
        'a': isHi
            ? 'नकद संग्रह व डोरस्टेप सेटलमेंट प्रबंधन के लिए केवल COD ऑर्डर पर ₹10.00 नकद हैंडलिंग शुल्क लागू होता है। यदि आप UPI से ऑनलाइन भुगतान करते हैं, तो हैंडलिंग शुल्क ₹0 रहता है।'
            : 'Cash on Delivery orders include a ₹10.00 cash-handling fee. Choosing UPI online payment avoids this fee completely (₹0 handling charge).',
      },
      {
        'category': 'Payments',
        'q': isHi
            ? '7. सहेजे गए बैंक खाते और UPI ID कैसे काम करते हैं?'
            : '7. How do Saved Bank Accounts and Saved UPI IDs work?',
        'a': isHi
            ? 'खाता → सहेजे गए भुगतान तरीके के अंतर्गत दो अनुभाग हैं: बैंक खाते (केवल रिफ़ंड प्राप्त करने हेतु IFSC सत्यापन व सुरक्षित मास्किंग के साथ) और UPI IDs (ऑनलाइन चेकआउट व सत्यापन स्थिति के साथ)।'
            : 'Under Account -> Saved Payment Methods, Bank Accounts store your masked IFSC-verified account strictly for refunds, while UPI IDs store and optionally verify your VPA for quicker UPI checkout.',
      },
      {
        'category': 'Payments',
        'q': isHi
            ? '8. यदि मेरा UPI भुगतान अटक जाए या असफल हो जाए तो क्या होगा?'
            : '8. What happens if my online UPI payment fails or stays pending?',
        'a': isHi
            ? 'सफल Razorpay सत्यापन के बिना कोई ऑनलाइन ऑर्डर कन्फर्म नहीं होता। यदि UPI भुगतान लंबित या असफल हो जाए, तो आप तुरंत पुनः प्रयास कर सकते हैं या उसी ऑर्डर को कैश ऑन डिलीवरी (COD) में बदल सकते हैं।'
            : 'Orders never confirm prematurely on an incomplete UPI attempt. If payment fails or remains pending, you can retry UPI immediately or switch the pending order to Cash on Delivery (COD).',
      },
      {
        'category': 'Refunds',
        'q': isHi
            ? '9. मैं अपना ऑर्डर कितने समय में और कैसे रद्द कर सकता हूँ?'
            : '9. How do I cancel an order, and what is the cancellation window?',
        'a': isHi
            ? 'आप ऑर्डर देने के बाद 180 सेकंड (3 मिनट) के भीतर बिना किसी शुल्क के ऑर्डर ट्रैकिंग स्क्रीन से रद्द कर सकते हैं, बशर्ते दुकानदार ने पैकिंग शुरू न की हो।'
            : 'You can cancel penalty-free directly from Order Tracking within 180 seconds (3 minutes) of placement, provided the store has not already started packing your items.',
      },
      {
        'category': 'Orders',
        'q': isHi
            ? '10. 4-अंकीय डिलीवरी सत्यापन पिन क्या है?'
            : '10. What is the 4-digit delivery verification PIN?',
        'a': isHi
            ? 'प्रत्येक ऑर्डर पर एक सुरक्षित 4-अंकीय पिन बनता है। कृपया दरवाज़े पर अपना पूरा सामान जांचने के बाद ही डिलीवरी साथी को यह पिन बताएं ताकि डिलीवरी सुरक्षित रूप से पूरी हो।'
            : 'Every order shows a unique 4-digit delivery PIN on Order Tracking. Verify your physical items at the doorstep first, then share the PIN with your delivery partner to complete handover.',
      },
      {
        'category': 'Refunds',
        'q': isHi
            ? '11. सामान गायब होने, गलत आने या खराब होने पर रिफ़ंड कैसे मिलता है?'
            : '11. How do missing/damaged item reports and refunds work?',
        'a': isHi
            ? 'खाता → सहायता केंद्र खोलकर अपने ऑर्डर की शिकायत दर्ज करें। स्वीकृत रिफ़ंड ऑनलाइन भुगतान वाले ऑर्डर के लिए मूल UPI खाते में या आपके सहेजे गए बैंक खाते में भेजे जाते हैं।'
            : 'Report missing, wrong, or damaged goods under Help & Support. Approved refunds credit back to your original UPI payment source or your saved refund bank account.',
      },
      {
        'category': 'Orders',
        'q': isHi
            ? '12. बोलकर खरीदारी और मासिक राशन सूची का उपयोग कैसे करें?'
            : '12. How do Voice Shopping Assistant and Monthly Ration Lists work?',
        'a': isHi
            ? 'होम स्क्रीन के सर्च बार या स्मार्ट सहायता बटन से आप हिंदी या अंग्रेजी में बोलकर कई सामान एक साथ कार्ट में जोड़ सकते हैं। आप नियमित राशन सूची को सहेजकर एक टैप में दोबारा ऑर्डर भी कर सकते हैं।'
            : 'Use the microphone assistant in Hindi or English to dictate multiple groceries at once and match available nearby items, or save your recurring Monthly Ration list for one-tap reordering.',
      },
      {
        'category': 'Location',
        'q': isHi
            ? '13. भाषा बदलने (हिंदी / अंग्रेजी) पर क्या मेरा पता या कार्ट हट जाएगा?'
            : '13. Does switching between English and Hindi erase my saved location or cart?',
        'a': isHi
            ? 'नहीं। आप ऊपर दाईं ओर भाषा बटन या ऐप सेटिंग्स से जब चाहें हिंदी और अंग्रेजी के बीच स्विच कर सकते हैं; आपका सहेजा गया पता, चयनित लोकेशन, भुगतान विकल्प और कार्ट सुरक्षित रहते हैं।'
            : 'No. Switching between English and Hindi updates all screens immediately while keeping your confirmed delivery location, saved addresses, cart items, and account details intact.',
      },
      {
        'category': 'Location',
        'q': isHi
            ? '14. अस्थायी खाता निष्क्रियण और स्थायी खाता विलोपन में क्या अंतर है?'
            : '14. What is the difference between Deactivate My Account and Delete My Account?',
        'a': isHi
            ? 'खाता अस्थायी रूप से बंद करने पर आपका प्रोफाइल व सहेजे गए पते सुरक्षित रहते हैं और अगली बार OTP लॉगिन करने पर पुनः सक्रिय हो जाते हैं। खाता स्थायी रूप से हटाने पर व्यक्तिगत पहचान डेटा स्थायी रूप से मिटा दिया जाता है।'
            : 'Temporary deactivation pauses your account while preserving your profile and addresses until you sign back in via OTP. Permanent deletion irreversibly erases personal details.',
      },
      {
        'category': 'Location',
        'q': isHi
            ? '15. डेटा निर्यात, सहमति नियंत्रण या गोपनीयता शिकायत कहाँ दर्ज करें?'
            : '15. Where can I request my data, manage consents, or file a grievance?',
        'a': isHi
            ? 'खाता → गोपनीयता और सुरक्षा में जाकर गोपनीयता केंद्र खोलें। वहाँ से आप अपना डेटा निर्यात कर सकते हैं, सहमति सेटिंग्स बदल सकते हैं, और ट्रैकिंग नंबर (GRV) के साथ शिकायत दर्ज कर सकते हैं।'
            : 'Open Account -> Privacy & Security to access Privacy Center, where you can download a copy of your account data, adjust optional consents, and file tracked grievances (GRV reference ID).',
      },
    ];
  }

  @override
  Widget build(BuildContext context) {
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final categories = [
      {'id': 'All', 'label': isHi ? 'सभी' : 'All'},
      {'id': 'Orders', 'label': isHi ? 'ऑर्डर व डिलीवरी' : 'Orders & Delivery'},
      {'id': 'Payments', 'label': isHi ? 'शुल्क व UPI/COD' : 'Fees & UPI/COD'},
      {'id': 'Refunds', 'label': isHi ? 'रद्दीकरण व रिफ़ंड' : 'Cancellations & Refunds'},
      {'id': 'Location', 'label': isHi ? 'GPS, भाषा व खाता' : 'GPS, Language & Account'},
    ];

    final allFaqs = _buildFaqList(isHi);
    final q = _searchCtrl.text.trim().toLowerCase();
    final filteredFaqs = allFaqs.where((f) {
      if (_selectedCategory != 'All' && f['category'] != _selectedCategory) {
        return false;
      }
      if (q.isEmpty) return true;
      return f['q']!.toLowerCase().contains(q) || f['a']!.toLowerCase().contains(q);
    }).toList();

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
          loc.tr('policies_title'),
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // Section 1: Browse Help (Search + Category Filter + Support Link)
            Text(
              isHi ? 'सहायता विषय खोजें' : 'Browse Help',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: subtitleColor,
              ),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: cardColor,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: borderColor),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: _searchCtrl,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      hintText: isHi
                          ? 'सवाल खोजें (जैसे 8 किमी, ₹3, UPI, रिफ़ंड, पिन)'
                          : 'Search FAQs & help topics (e.g. UPI, 8 km, ₹3, refund)',
                      prefixIcon: const Icon(Icons.search, size: 20),
                      suffixIcon: _searchCtrl.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear, size: 18),
                              onPressed: () => setState(() => _searchCtrl.clear()),
                            )
                          : null,
                      filled: true,
                      fillColor: isDark
                          ? const Color(0xFF0F172A)
                          : Colors.grey.shade100,
                      contentPadding: const EdgeInsets.symmetric(
                        vertical: 0,
                        horizontal: 14,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 36,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: categories.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 8),
                      itemBuilder: (context, idx) {
                        final cat = categories[idx];
                        final selected = _selectedCategory == cat['id'];
                        return FilterChip(
                          label: Text(
                            cat['label']!,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: selected
                                  ? Colors.white
                                  : (isDark ? Colors.white70 : Colors.black87),
                            ),
                          ),
                          selected: selected,
                          selectedColor: GBColors.primary,
                          backgroundColor: isDark
                              ? const Color(0xFF0F172A)
                              : Colors.grey.shade100,
                          checkmarkColor: Colors.white,
                          onSelected: (_) =>
                              setState(() => _selectedCategory = cat['id']!),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 12),
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                            builder: (_) => const SupportHubScreen()),
                      );
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 11,
                      ),
                      decoration: BoxDecoration(
                        color: GBColors.primary.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: GBColors.primary.withValues(alpha: 0.25),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.support_agent_outlined,
                            color: GBColors.primary,
                            size: 20,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  isHi
                                      ? 'ऑर्डर सहायता या रिफ़ंड स्टेटस चाहिए?'
                                      : 'Need order help or refund tracking?',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  isHi
                                      ? 'सीधे सहायता केंद्र व टिकट पोर्टल खोलें'
                                      : 'Open Help & Support for live order tickets and refunds',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: subtitleColor,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Icon(
                            Icons.chevron_right_rounded,
                            color: GBColors.primary,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 22),

            // Section 2: Frequently Asked Questions
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  isHi
                      ? 'अक्सर पूछे जाने वाले सवाल'
                      : 'Frequently Asked Questions',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: subtitleColor,
                  ),
                ),
                Text(
                  '${filteredFaqs.length}/${allFaqs.length}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: subtitleColor,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),

            if (filteredFaqs.isEmpty)
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: cardColor,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: borderColor),
                ),
                child: Column(
                  children: [
                    const Icon(
                      Icons.search_off_rounded,
                      size: 34,
                      color: GBColors.primary,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      isHi
                          ? 'इस खोज से जुड़ा कोई सवाल नहीं मिला।'
                          : 'No matching FAQs found for your query.',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                              builder: (_) => const SupportHubScreen()),
                        );
                      },
                      icon: const Icon(Icons.support_agent_outlined, size: 18),
                      label: Text(
                        isHi ? 'सहायता केंद्र खोलें' : 'Go to Help & Support',
                      ),
                    ),
                  ],
                ),
              )
            else
              Material(
                color: cardColor,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(color: borderColor),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: List.generate(filteredFaqs.length, (i) {
                    final item = filteredFaqs[i];
                    return Column(
                      children: [
                        if (i > 0) Divider(height: 1, color: borderColor),
                        Theme(
                          data: Theme.of(context).copyWith(
                            dividerColor: Colors.transparent,
                          ),
                          child: ExpansionTile(
                            tilePadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 4,
                            ),
                            childrenPadding: const EdgeInsets.fromLTRB(
                              14,
                              0,
                              14,
                              14,
                            ),
                            iconColor: GBColors.primary,
                            collapsedIconColor: subtitleColor,
                            title: Text(
                              item['q']!,
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            children: [
                              Align(
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  item['a']!,
                                  style: TextStyle(
                                    fontSize: 13,
                                    height: 1.48,
                                    color: subtitleColor,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    );
                  }),
                ),
              ),

            const SizedBox(height: 22),

            // Section 3: Terms, Policies & Licenses
            Text(
              isHi ? 'शर्तें, नीतियां और लाइसेंस' : 'Terms, Policies & Licenses',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: subtitleColor,
              ),
            ),
            const SizedBox(height: 8),
            Material(
              color: cardColor,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: borderColor),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  _LegalDocRow(
                    icon: Icons.description_outlined,
                    title: isHi ? 'उपयोग की शर्तें' : 'Terms of Use',
                    subtitle: isHi
                        ? 'पात्रता, ऑर्डर नियम, 180s रद्दीकरण व 4-अंकीय पिन'
                        : 'Eligibility, order rules, fees, 180s cancellation & conduct',
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                          builder: (_) => const TermsOfUseScreen()),
                    ),
                  ),
                  Divider(height: 1, indent: 52, color: borderColor),
                  _LegalDocRow(
                    icon: Icons.privacy_tip_outlined,
                    title: isHi ? 'गोपनीयता नीति' : 'Privacy Policy',
                    subtitle: isHi
                        ? 'डेटा संग्रह, GPS उपयोग, UPI सुरक्षा व डेटा अधिकार'
                        : 'Data collection, location handling, UPI security & rights',
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                          builder: (_) => const PrivacyPolicyScreen()),
                    ),
                  ),
                  Divider(height: 1, indent: 52, color: borderColor),
                  _LegalDocRow(
                    icon: Icons.policy_outlined,
                    title: isHi
                        ? 'लागू बाज़ार नीतियां'
                        : 'Applicable Marketplace Policies',
                    subtitle: isHi
                        ? '8 किमी दायरा, दुकानदार नियम, रिफ़ंड व पार्टनर पेआउट'
                        : '8.0 km serviceability, 0% vendor commission, refunds & payouts',
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                          builder: (_) => const MarketplacePoliciesScreen()),
                    ),
                  ),
                  Divider(height: 1, indent: 52, color: borderColor),
                  _LegalDocRow(
                    icon: Icons.code_outlined,
                    title: isHi ? 'तृतीय-पक्ष लाइसेंस' : 'Third-Party Licenses',
                    subtitle: isHi
                        ? 'इस ऐप में उपयोग किए गए ओपन-सोर्स पैकेज लाइसेंस'
                        : 'Open-source software licenses included in Apna GaonBazaar',
                    onTap: () {
                      showLicensePage(
                        context: context,
                        applicationName:
                            isHi ? 'अपना गाँव बाज़ार' : 'Apna GaonBazaar',
                        applicationVersion: '1.0.0+1',
                        applicationLegalese: '© 2026 Apna GaonBazaar',
                      );
                    },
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
}

class _LegalDocRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _LegalDocRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      leading: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: GBColors.primary.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(icon, color: GBColors.primary, size: 20),
      ),
      title: Text(
        title,
        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
      ),
      subtitle: Text(
        subtitle,
        style: TextStyle(
          fontSize: 12,
          color: isDark ? GBColors.textSecondaryDark : GBColors.textSecondaryLight,
        ),
      ),
      trailing: const Icon(Icons.chevron_right_rounded, size: 20),
      onTap: onTap,
    );
  }
}
