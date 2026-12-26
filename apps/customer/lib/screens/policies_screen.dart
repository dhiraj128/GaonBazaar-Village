import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import 'faq_terms_documents.dart';
import 'privacy_security_screen.dart';
import 'support_hub_screen.dart';

/// Main FAQ & Terms screen accessed from Account -> FAQ & Terms.
/// Houses:
///   1. Browse Help (live keyword filter + category pills + clean link to Help & Support)
///   2. Expandable FAQs across all 16 genuine customer & platform topics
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
            ? 'अपना डिलीवरी पता या वर्तमान जीपीएस लोकेशन कन्फर्म करें, अपने 8.0 किमी दायरे की नजदीकी दुकान चुनें, कार्ट में सामान जोड़ें और चेकआउट पर UPI, कार्ड, नेट बैंकिंग, EMI या कैश ऑन डिलीवरी चुनकर ऑर्डर पूरा करें।'
            : 'Confirm your delivery location, pick any active neighborhood store within 8.0 km, add items to your cart, and complete checkout using UPI, Card, Net Banking, eligible EMI, or Cash on Delivery (COD).',
      },
      {
        'category': 'Orders',
        'q': isHi
            ? '2. मेरे गांव या पते पर डिलीवरी उपलब्ध है या नहीं, यह कैसे तय होता है?'
            : '2. How does the 8.0 km delivery serviceability check work?',
        'a': isHi
            ? 'ऐप हर खुली दुकान से आपके मैप पिन तक सही दूरी (ज्यादा से ज्यादा 8.0 किमी) जाँचता है। 8.0 किमी से दूर की दुकानें चेकआउट पर अपने-आप रुक जाती हैं।'
            : 'Serviceability is checked dynamically using Haversine distance from each local store to your confirmed map pin, up to a strict maximum radius of 8.0 km.',
      },
      {
        'category': 'Location',
        'q': isHi
            ? '3. अगर GPS में गाँव या पिनकोड थोड़ा गलत दिखे तो मैं क्या करूँ?'
            : '3. How can I adjust my map pin or fix my village, tola, and PIN code?',
        'a': isHi
            ? 'पता चुनें स्क्रीन पर आप अभी की GPS लोकेशन फिर से देख सकते हैं, मैप पर पिन को अपने घर तक खिसका सकते हैं, या नीचे बॉक्स में गाँव, टोला, पिनकोड और पास की पहचान खुद लिखकर सेव कर सकते हैं।'
            : 'On the location picker, use Current Location for fresh GPS coordinates, drag the map pin to your exact doorstep, search any Indian village or town, and edit your house, tola, village, landmark, or PIN code before saving.',
      },
      {
        'category': 'Payments',
        'q': isHi
            ? '4. प्लेटफ़ॉर्म चार्ज और दूरी के हिसाब से डिलीवरी चार्ज कितना लगता है?'
            : '4. What are the platform fee and delivery charges?',
        'a': isHi
            ? 'हर ऑर्डर पर ₹5 का तय प्लेटफ़ॉर्म चार्ज लगता है। मानक डिलीवरी चार्ज दुकान से दूरी पर तय है: 0–500 मी: ₹5 | 500 मी–1 किमी: ₹10 | 1–2 किमी: ₹15 | 2–4 किमी: ₹20 | 4–6 किमी: ₹25 | 6–8 किमी: ₹35 (ग्रैंड लॉन्च ऑफर के योग्य ऑर्डर पर मुफ़्त डिलीवरी)।'
            : 'A fixed ₹5 platform fee applies per order. Standard distance-based delivery fees are: 0–500 m: ₹5 | 500 m–1 km: ₹10 | 1–2 km: ₹15 | 2–4 km: ₹20 | 4–6 km: ₹25 | 6–8 km: ₹35, with zero surge pricing. Eligible orders also qualify for free delivery under our Grand Launch Offer.',
      },
      {
        'category': 'Payments',
        'q': isHi
            ? '5. मुफ़्त डिलीवरी का ग्रैंड लॉन्च ऑफर क्या है?'
            : '5. What is the Grand Launch Offer for free delivery?',
        'a': isHi
            ? '• पहला ऑर्डर मुफ़्त डिलीवरी: 3 किमी के भीतर ₹99+ के पहले पूर्ण ऑर्डर पर मुफ़्त डिलीवरी। रद्द या असफल ऑर्डर इस ऑफर को खर्च नहीं करते।\n• दोबारा ऑर्डर (सीमित समय): 2 किमी के भीतर ₹199+ और 2 किमी से 3 किमी के बीच ₹299+ के ऑर्डर पर मुफ़्त डिलीवरी।\n• मानक डिलीवरी शुल्क: इन न्यूनतम राशियों से कम या 3 किमी से बाहर मानक दूरी आधारित डिलीवरी शुल्क लागू होता है।\n• ऑफर शर्तें: यह एक सीमित समय का प्रचार ऑफर है और अपना गाँव बाज़ार इसे कभी भी बदलने या समाप्त करने का अधिकार रखता है।'
            : '• 1st Order Free Delivery: Free delivery on your 1st completed order of ₹99+ (within 3 km). Cancelled or failed orders do not consume the 1st-order offer.\n• Repeat Orders (Limited-Time Launch Offer): Free delivery on orders of ₹199+ (within 2 km) and ₹299+ (between 2 km and 3 km).\n• Standard Delivery Fees: Standard distance-based delivery fees apply below these minimums or beyond 3 km.\n• Offer Terms: The Launch Offer is a limited-time promotional offer and Apna GaonBazaar reserves the right to modify or end it at any time.',
      },
      {
        'category': 'Payments',
        'q': isHi
            ? '6. क्या UPI, डेबिट/क्रेडिट कार्ड, नेट बैंकिंग और EMI से पेमेंट चलता है?'
            : '6. Which payment methods are accepted (UPI, Cards, Net Banking, EMI, COD)?',
        'a': isHi
            ? 'चेकआउट पर UPI (GPay, PhonePe, Paytm, BHIM या UPI ID), डेबिट व क्रेडिट कार्ड, नेट बैंकिंग, योग्य ऑर्डर पर EMI (Razorpay क्षमता के हिसाब से) और कैश ऑन डिलीवरी (COD) चलते हैं। हम कभी आपका पूरा कार्ड नंबर या CVV सेव नहीं करते।'
            : 'Checkout supports UPI (Direct UPI app intent, PhonePe, GPay, Paytm, BHIM, or UPI IDs), Debit & Credit Cards, Net Banking, eligible EMI (as active in Razorpay capabilities), and Cash on Delivery (COD). Raw card numbers and CVVs are never stored.',
      },
      {
        'category': 'Payments',
        'q': isHi
            ? '7. कैश ऑन डिलीवरी (COD) पर ₹10 अलग चार्ज क्यों लगता है?'
            : '7. Why is there a ₹10 handling fee on Cash on Delivery (COD)?',
        'a': isHi
            ? 'घर पर कैश लेने और हिसाब संभालने के लिए सिर्फ COD ऑर्डर पर ₹10.00 चार्ज लगता है। UPI, कार्ड, नेट बैंकिंग या EMI से ऑनलाइन पेमेंट करने पर यह चार्ज ₹0 रहता है।'
            : 'Cash on Delivery orders include a ₹10.00 cash-handling fee. Choosing online payment (UPI, Card, Net Banking, or EMI) avoids this fee completely (₹0 handling charge).',
      },
      {
        'category': 'Payments',
        'q': isHi
            ? '8. सेव किए गए बैंक खाते और UPI ID कैसे काम करते हैं?'
            : '8. How do Saved Bank Accounts and Saved UPI IDs work?',
        'a': isHi
            ? 'खाता → पेमेंट सेटिंग्स के अंदर दो हिस्से हैं: बैंक खाते (सिर्फ रिफंड के पैसे पाने के लिए IFSC जाँच और मास्किंग के साथ) और UPI IDs (आसान UPI चेकआउट के लिए)।'
            : 'Under Account -> Saved Payment Methods, Bank Accounts store your masked IFSC-verified account strictly for refunds, while UPI IDs store and optionally verify your VPA for quicker UPI checkout.',
      },
      {
        'category': 'Payments',
        'q': isHi
            ? '9. अगर मेरा UPI या ऑनलाइन पेमेंट अटक जाए या फेल हो जाए तो क्या होगा?'
            : '9. What happens if my online payment fails or stays pending?',
        'a': isHi
            ? 'सफल Razorpay जाँच के बिना कोई ऑनलाइन ऑर्डर पक्का नहीं होता। अगर पेमेंट बाकी या फेल दिखे, तो आप तुरंत फिर से कोशिश कर सकते हैं या उसी ऑर्डर को कैश ऑन डिलीवरी (COD) में बदल सकते हैं।'
            : 'Orders never confirm prematurely on an incomplete payment attempt. If payment fails or remains pending, you can retry immediately or switch the pending order to Cash on Delivery (COD).',
      },
      {
        'category': 'Refunds',
        'q': isHi
            ? '10. मैं अपना ऑर्डर कितने समय में और कैसे कैंसिल कर सकता हूँ?'
            : '10. How do I cancel an order, and what is the cancellation window?',
        'a': isHi
            ? 'आप ऑर्डर देने के बाद 2 मिनट (120 सेकंड) के अंदर बिना किसी चार्ज के ऑर्डर ट्रैकिंग स्क्रीन से ऑर्डर कैंसिल कर सकते हैं, बशर्ते दुकानदार ने पैकिंग शुरू न की हो।'
            : 'You can cancel penalty-free directly from Order Tracking within 120 seconds (2 minutes) of placement, provided the store has not already started packing your items.',
      },
      {
        'category': 'Orders',
        'q': isHi
            ? '11. 4 अंकों का डिलीवरी पिन क्या है?'
            : '11. What is the 4-digit delivery verification PIN?',
        'a': isHi
            ? 'हर ऑर्डर पर एक सुरक्षित 4 अंकों का पिन बनता है। कृपया दरवाज़े पर अपना पूरा सामान जाँचने के बाद ही डिलीवरी साथी को यह पिन बताएं ताकि डिलीवरी सुरक्षित रूप से पूरी हो।'
            : 'Every order shows a unique 4-digit delivery PIN on Order Tracking. Verify your physical items at the doorstep first, then share the PIN with your delivery partner to complete handover.',
      },
      {
        'category': 'Refunds',
        'q': isHi
            ? '12. अलग-अलग श्रेणियों में सामान लौटाना, बदलना और रिफंड कैसे काम करते हैं?'
            : '12. How do category return/exchange windows and refunds work?',
        'a': isHi
            ? 'ताज़ा खाना/सब्ज़ी/फल/डेयरी के लिए डिलीवरी के 2 घंटे, ब्यूटी सामान के लिए 24 घंटे, तथा कपड़े, जूते-चप्पल, मोबाइल, लैपटॉप, इलेक्ट्रॉनिक्स व घर के बड़े सामान के लिए 48 घंटे के अंदर ऑर्डर स्क्रीन या मदद केंद्र से अर्जी दे सकते हैं। मंज़ूर रिफंड मूल पेमेंट माध्यम या आपके सेव किए बैंक खाते में आते हैं।'
            : 'Request returns or exchanges directly from Order Tracking or Help & Support: within 2 hours for Prepared Food & perishables, 24 hours for Beauty & Personal Care, and 48 hours for Fashion, Footwear, Mobiles, Laptops, Electronics & Appliances (with brand warranty and statutory rights preserved).',
      },
      {
        'category': 'Orders',
        'q': isHi
            ? '13. बोलकर खरीदारी और मासिक राशन लिस्ट कैसे इस्तेमाल करें?'
            : '13. How do Voice Shopping Assistant and Monthly Ration Lists work?',
        'a': isHi
            ? 'होम स्क्रीन के सर्च बार या बोलकर मदद बटन से आप हिंदी या अंग्रेजी में बोलकर कई सामान एक साथ कार्ट में जोड़ सकते हैं। आप रोज़ाना राशन लिस्ट को सेव करके एक टैप में दोबारा ऑर्डर भी कर सकते हैं।'
            : 'Use the microphone assistant in Hindi or English to dictate multiple groceries at once and match available nearby items, or save your recurring Monthly Ration list for one-tap reordering.',
      },
      {
        'category': 'Location',
        'q': isHi
            ? '14. भाषा बदलने (हिंदी / अंग्रेजी) पर क्या मेरा पता या कार्ट हट जाएगा?'
            : '14. Does switching between English and Hindi erase my saved location or cart?',
        'a': isHi
            ? 'नहीं। आप ऊपर दाईं ओर भाषा बटन या ऐप सेटिंग्स से जब चाहें हिंदी और अंग्रेजी बदल सकते हैं; आपका सेव पता, चुनी हुई लोकेशन, पेमेंट सेटिंग्स और कार्ट सुरक्षित रहते हैं।'
            : 'No. Switching between English and Hindi updates all screens immediately while keeping your confirmed delivery location, saved addresses, cart items, and account details intact.',
      },
      {
        'category': 'Location',
        'q': isHi
            ? '15. कुछ समय के लिए खाता बंद करने और अकाउंट डिलीट करने में क्या फर्क है?'
            : '15. What is the difference between Deactivate My Account and Delete My Account?',
        'a': isHi
            ? 'खाता कुछ समय के लिए बंद करने पर आपकी प्रोफाइल व सेव पते सुरक्षित रहते हैं और अगली बार OTP लॉगिन करने पर फिर चालू हो जाते हैं। अकाउंट डिलीट करने पर आपकी निजी जानकारी हमेशा के लिए मिटा दी जाती है।'
            : 'Temporary deactivation pauses your account while preserving your profile and addresses until you sign back in via OTP. Permanent deletion irreversibly erases personal details.',
      },
      {
        'category': 'Location',
        'q': isHi
            ? '16. अपना डेटा डाउनलोड करने, इजाज़त बदलने या प्राइवेसी शिकायत करने कहाँ जाएं?'
            : '16. Where can I request my data, manage consents, or file a grievance?',
        'a': isHi
            ? 'खाता → प्राइवेसी और सिक्योरिटी में जाकर प्राइवेसी केंद्र खोलें। वहाँ से आप अपना डेटा डाउनलोड कर सकते हैं, इजाज़त सेटिंग्स बदल सकते हैं, और ट्रैकिंग नंबर (GRV) के साथ शिकायत दर्ज कर सकते हैं।'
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
      {'id': 'Orders', 'label': isHi ? 'ऑर्डर और डिलीवरी' : 'Orders & Delivery'},
      {'id': 'Payments', 'label': isHi ? 'चार्ज और पेमेंट' : 'Fees & Payments'},
      {'id': 'Refunds', 'label': isHi ? 'कैंसिल और रिफंड' : 'Cancellations & Refunds'},
      {'id': 'Location', 'label': isHi ? 'GPS, भाषा और खाता' : 'GPS, Language & Account'},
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
                          ? 'सवाल खोजें (जैसे 8 किमी, ₹5, लॉन्च ऑफर, UPI, रिफ़ंड)'
                          : 'Search FAQs (e.g. Launch Offer, UPI, 8 km, ₹5, refund)',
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
                    title: isHi ? 'नियम और शर्तें' : 'Terms of Use',
                    subtitle: isHi
                        ? 'पात्रता, ऑर्डर नियम, 120s कैंसिल व 4 अंकों का पिन'
                        : 'Eligibility, order rules, fees, 120s cancellation & conduct',
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                          builder: (_) => const TermsOfUseScreen()),
                    ),
                  ),
                  Divider(height: 1, indent: 52, color: borderColor),
                  _LegalDocRow(
                    icon: Icons.privacy_tip_outlined,
                    title: isHi ? 'प्राइवेसी पॉलिसी' : 'Privacy Policy',
                    subtitle: isHi
                        ? 'डेटा सुरक्षा, GPS उपयोग, पेमेंट सुरक्षा व आपके हक'
                        : 'Data collection, location handling, payment security & rights',
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                          builder: (_) => const PrivacyPolicyScreen()),
                    ),
                  ),
                  Divider(height: 1, indent: 52, color: borderColor),
                  _LegalDocRow(
                    icon: Icons.policy_outlined,
                    title: isHi
                        ? 'बाज़ार के नियम'
                        : 'Applicable Marketplace Policies',
                    subtitle: isHi
                        ? '8 किमी दायरा, दुकानदार नियम, रिफंड व 2 दिन में पेआउट'
                        : '8.0 km serviceability, 0% vendor commission, refunds & T+2 payouts',
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                          builder: (_) => const MarketplacePoliciesScreen()),
                    ),
                  ),
                  Divider(height: 1, indent: 52, color: borderColor),
                  _LegalDocRow(
                    icon: Icons.code_outlined,
                    title: isHi ? 'बाहरी सॉफ्टवेयर लाइसेंस' : 'Third-Party Licenses',
                    subtitle: isHi
                        ? 'इस ऐप में उपयोग किए गए ओपन-सोर्स सॉफ्टवेयर लाइसेंस'
                        : 'Open-source software licenses included in Apna GaonBazaar',
                    onTap: () {
                      showLicensePage(
                        context: context,
                        applicationName:
                            isHi ? 'अपना गाँव बाज़ार' : 'Apna GaonBazaar',
                        applicationVersion: '1.0.4',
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
