import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';

/// Dedicated readable Terms of Use document grounded strictly in live
/// Apna GaonBazaar customer rules and backend configuration.
class TermsOfUseScreen extends StatelessWidget {
  const TermsOfUseScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final clauses = [
      {
        'icon': Icons.gavel_outlined,
        'title': isHi ? '1. सेवा की स्वीकृति और पात्रता' : '1. Acceptance & Eligibility',
        'body': isHi
            ? 'अपना गाँव बाज़ार स्थानीय ग्राम-स्तरीय किराना, कृषि और दैनिक आवश्यकताओं की डिलीवरी हेतु एक डिजिटल बाज़ार मंच है। खाता पंजीकरण के लिए वैध भारतीय मोबाइल नंबर पर SMS OTP सत्यापन आवश्यक है।'
            : 'Apna GaonBazaar connects village and semi-urban customers with nearby registered local shops. By creating an account via verified Indian mobile SMS OTP and placing orders, you agree to these Terms of Use.',
      },
      {
        'icon': Icons.location_on_outlined,
        'title': isHi ? '2. 8.0 किमी सेवा क्षेत्र और पता सटीकता' : '2. 8.0 km Serviceability & Address Accuracy',
        'body': isHi
            ? 'डिलीवरी सेवा प्रत्येक सक्रिय दुकान से ग्राहक के पिन किए गए पते तक अधिकतम 8.0 किमी के हैवर्सिन दायरे में उपलब्ध है। सही गांव, टोला, पिनकोड और लैंडमार्क दर्ज करने की जिम्मेदारी ग्राहक की है।'
            : 'Orders are serviceable strictly within an 8.0 km Haversine radius from each active local vendor to your confirmed map pin. Customers are responsible for confirming accurate pin coordinates, village, tola, landmark, and PIN code details.',
      },
      {
        'icon': Icons.currency_rupee_outlined,
        'title': isHi ? '3. मूल्य, ₹3.00 प्लेटफ़ॉर्म शुल्क व डिलीवरी शुल्क' : '3. Pricing, ₹3.00 Platform Fee & Delivery Tiers',
        'body': isHi
            ? 'ऑर्डर कुल राशि में वस्तु का मूल्य, ₹3.00 स्थिर प्लेटफ़ॉर्म शुल्क, दूरी आधारित डिलीवरी शुल्क (0–2 किमी: ₹15 | 2–4 किमी: ₹20 | 4–6 किमी: ₹25 | 6–8 किमी: ₹35), और केवल कैश ऑन डिलीवरी (COD) चुनने पर ₹10.00 COD शुल्क शामिल होता है।'
            : 'Order totals comprise itemized store prices, a fixed ₹3.00 platform fee, distance-based delivery fees (0–2 km: ₹15 | 2–4 km: ₹20 | 4–6 km: ₹25 | 6–8 km: ₹35), and a ₹10.00 Cash on Delivery handling fee when COD is chosen (₹0 handling fee on UPI).',
      },
      {
        'icon': Icons.account_balance_wallet_outlined,
        'title': isHi ? '4. अनुमत भुगतान तरीके (केवल UPI और COD)' : '4. Supported Payment Methods (UPI & COD Only)',
        'body': isHi
            ? 'चेकआउट पर केवल UPI (GPay, PhonePe, Paytm, BHIM, अन्य UPI ऐप या UPI ID) और कैश ऑन डिलीवरी (COD) उपलब्ध हैं। डेबिट या क्रेडिट कार्ड भुगतान उपलब्ध नहीं हैं। ऑनलाइन ऑर्डर केवल सफल UPI भुगतान सत्यापन के बाद ही कन्फर्म होता है।'
            : 'Checkout supports strictly UPI (GPay, PhonePe, Paytm, BHIM, verified UPI IDs, or Razorpay UPI Checkout) and Cash on Delivery (COD). Debit and Credit Card payments are not supported. Online orders are confirmed only after Razorpay payment verification succeeds.',
      },
      {
        'icon': Icons.timer_outlined,
        'title': isHi ? '5. 180-सेकंड रद्दीकरण व डिलीवरी पिन नियम' : '5. 180-Second Cancellation & 4-Digit Delivery PIN',
        'body': isHi
            ? 'ऑर्डर देने के बाद 180 सेकंड (3 मिनट) के भीतर बिना किसी शुल्क के रद्द किया जा सकता है, बशर्ते दुकानदार ने पैकिंग शुरू न की हो। सामान प्राप्त करते समय डिलीवरी पार्टनर को केवल ऑर्डर स्क्रीन पर दिखने वाला 4-अंकीय डिलीवरी पिन जांच के बाद ही बताएं।'
            : 'Orders may be cancelled free of charge within 180 seconds (3 minutes) of placement, provided the store has not yet started packing. Handover requires sharing the 4-digit delivery verification PIN with the runner upon physical inspection of items.',
      },
      {
        'icon': Icons.replay_outlined,
        'title': isHi ? '6. रिफ़ंड व ग्राहक शिकायत निवारण' : '6. Refunds & Consumer Grievance Redressal',
        'body': isHi
            ? 'पात्र रिफ़ंड मूल UPI खाते या सहेजे गए रिफ़ंड बैंक खाते में भेजे जाते हैं। किसी भी उत्पाद, भुगतान या डेटा गोपनीयता समस्या के लिए ऐप में सहायता केंद्र या गोपनीयता केंद्र में शिकायत दर्ज करें अथवा contact@apnagaonbazaar.in पर संपर्क करें।'
            : 'Eligible refunds are processed to the original UPI source or a customer-saved refund bank account. You may raise order issues in Help & Support, privacy grievances in Privacy Center, or email contact@apnagaonbazaar.in.',
      },
      {
        'icon': Icons.balance_outlined,
        'title': isHi ? '7. आचरण, देयता और प्रभावी अधिकार क्षेत्र' : '7. User Conduct, Liability & Governing Law',
        'body': isHi
            ? 'गलत या धोखाधड़ी वाले ऑर्डर, नकद भुगतान से इनकार या डिलीवरी पार्टनर से दुर्व्यवहार पर खाता निलंबित किया जा सकता है। प्लेटफ़ॉर्म की मौद्रिक देयता संबंधित ऑर्डर मूल्य तक सीमित है और ये शर्तें भारतीय कानून के अधीन हैं।'
            : 'Fraudulent orders, refusal to pay confirmed COD amounts, or harassment of delivery partners or shopkeepers may result in account suspension. Subject to applicable Indian law, platform liability is capped at the respective order value.',
      },
    ];

    return Scaffold(
      appBar: AppBar(
        title: Text(
          isHi ? 'उपयोग की शर्तें' : 'Terms of Use',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: SafeArea(
        child: ListView(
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
                    isHi ? 'अपना गाँव बाज़ार — ग्राहक उपयोग की शर्तें' : 'Apna GaonBazaar — Terms of Use',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                      color: GBColors.primary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    isHi ? 'प्रभावी तिथि: दिसंबर 2026' : 'Effective Date: December 2026',
                    style: TextStyle(
                      fontSize: 12,
                      color: isDark ? GBColors.textSecondaryDark : GBColors.textSecondaryLight,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            ...clauses.map(
              (c) => Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: isDark ? GBColors.cardDark : Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: isDark ? GBColors.borderDark : GBColors.borderLight,
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(c['icon'] as IconData, size: 20, color: GBColors.primary),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            c['title'] as String,
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            c['body'] as String,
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
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Complete searchable marketplace operational policies across customers,
/// local village vendors (0% commission), delivery partners, and payouts.
class MarketplacePoliciesScreen extends StatefulWidget {
  const MarketplacePoliciesScreen({super.key});

  @override
  State<MarketplacePoliciesScreen> createState() => _MarketplacePoliciesScreenState();
}

class _MarketplacePoliciesScreenState extends State<MarketplacePoliciesScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _selectedCategory = 'All';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final categories = [
      {'id': 'All', 'label': isHi ? 'सभी' : 'All'},
      {'id': 'Orders', 'label': isHi ? 'ऑर्डर व डिलीवरी' : 'Orders & Delivery'},
      {'id': 'Payments', 'label': isHi ? 'शुल्क व रिफ़ंड' : 'Fees & Refunds'},
      {'id': 'Partner', 'label': isHi ? 'विक्रेता व रनर' : 'Vendor & Runner'},
      {'id': 'Privacy', 'label': isHi ? 'गोपनीयता व कानून' : 'Privacy & Legal'},
    ];

    final allClauses = [
      {
        'category': 'Orders',
        'badge': isHi ? 'स्थानीय दुकान मॉडल' : 'Marketplace Model',
        'icon': Icons.storefront_outlined,
        'title': isHi ? '1. स्थानीय डिजिटल बाज़ार संरचना' : '1. Rural Marketplace Operations',
        'body': isHi
            ? 'अपना गाँव बाज़ार स्थानीय ग्राम दुकानदारों और स्वतंत्र डिलीवरी साथियों को ग्राहकों से जोड़ने वाला डिजिटल प्लेटफ़ॉर्म है। उत्पाद सूची और उपलब्धता संबंधित पंजीकृत दुकानदार द्वारा अद्यतन की जाती है।'
            : 'Apna GaonBazaar connects verified neighborhood village shops and local delivery partners with customers. Product availability and stock levels are maintained by each participating store.',
        'bullets': isHi
            ? ['स्थानीय दुकानदारों से 0% प्लेटफ़ॉर्म कमीशन', 'पंजीकृत भारतीय मोबाइल नंबर से सुरक्षित OTP लॉगिन']
            : ['0% vendor commission charged to participating village shops', 'Secure verified Indian SMS OTP customer authentication'],
      },
      {
        'category': 'Orders',
        'badge': isHi ? '8.0 किमी सीमा' : '8.0 km Geofence',
        'icon': Icons.radar_outlined,
        'title': isHi ? '2. 8.0 किमी हैवर्सिन सेवा क्षेत्र' : '2. 8.0 km Haversine Service Area',
        'body': isHi
            ? 'प्रत्येक पंजीकृत दुकान से ग्राहक के सहेजे गए मानचित्र पिन तक अधिकतम 8.0 किमी के हैवर्सिन दायरे में डिलीवरी सेवा उपलब्ध है। इस सीमा से बाहर के ऑर्डर चेकआउट से पहले स्वतः रोके जाते हैं।'
            : 'Serviceability is validated using the exact Haversine distance between the selected vendor store and your pinned delivery coordinates, strictly capped at 8.0 km.',
        'bullets': isHi
            ? ['जीपीएस लोकेशन या मानचित्र पिन द्वारा सटीक निर्देशांक सत्यापन', 'गांव, टोला, लैंडमार्क और पिनकोड मैन्युअल रूप से संपादन योग्य']
            : ['Verified via real device GPS and movable map pin coordinates', 'Manual editing supported for village, tola, landmark, and PIN code'],
      },
      {
        'category': 'Payments',
        'badge': isHi ? '₹3.00 स्थिर' : '₹3.00 Platform Fee',
        'icon': Icons.receipt_long_outlined,
        'title': isHi ? '3. पारदर्शी मूल्य, प्लेटफ़ॉर्म व डिलीवरी शुल्क' : '3. Pricing, Platform Fee & Distance Delivery Tiers',
        'body': isHi
            ? 'प्रति ऑर्डर ₹3.00 का निश्चित प्लेटफ़ॉर्म शुल्क लागू होता है। दूरी आधारित 4-स्तरीय डिलीवरी शुल्क लागू है: 0–2 किमी: ₹15 | 2–4 किमी: ₹20 | 4–6 किमी: ₹25 | 6–8 किमी: ₹35।'
            : 'Every order carries a fixed ₹3.00 platform fee and distance-based 4-tier delivery fee: 0–2 km: ₹15 | 2–4 km: ₹20 | 4–6 km: ₹25 | 6–8 km: ₹35, with zero hidden surge charges.',
        'bullets': isHi
            ? ['UPI भुगतान पर ₹0 हैंडलिंग शुल्क', 'COD चुनने पर ₹10.00 नकद हैंडलिंग शुल्क लागू']
            : ['₹0 payment handling fee on all UPI orders', '₹10.00 Cash on Delivery handling fee applies strictly to COD orders'],
      },
      {
        'category': 'Payments',
        'badge': isHi ? 'केवल UPI व COD' : 'UPI & COD Only',
        'icon': Icons.account_balance_wallet_outlined,
        'title': isHi ? '4. स्वीकृत भुगतान व सत्यापन नियम' : '4. Accepted Payments & Verification Rules',
        'body': isHi
            ? 'केवल UPI (GPay, PhonePe, Paytm, BHIM, अन्य UPI ID) और कैश ऑन डिलीवरी (COD) समर्थित हैं। डेबिट या क्रेडिट कार्ड भुगतान उपलब्ध नहीं हैं। ऑनलाइन ऑर्डर केवल सफल UPI भुगतान सत्यापन के बाद ही कन्फर्म होता है।'
            : 'Only UPI (GPay, PhonePe, Paytm, BHIM, saved UPI IDs, and Razorpay UPI Checkout) and Cash on Delivery (COD) are accepted. Debit/Credit Card payments are unavailable. UPI orders confirm only upon verified payment success.',
        'bullets': isHi
            ? ['बैंक खाता विवरण केवल रिफ़ंड वापस पाने हेतु वैकल्पिक रूप से सहेजा जा सकता है', 'UPI भुगतान असफल या लंबित रहने पर ऑर्डर स्वतः कन्फर्म नहीं होता']
            : ['Bank accounts in Saved Payment Methods are strictly for refund payouts', 'Pending or failed UPI attempts never mark an order as paid or confirmed'],
      },
      {
        'category': 'Orders',
        'badge': isHi ? '180 सेकंड' : '180s Cancellation',
        'icon': Icons.cancel_schedule_send_outlined,
        'title': isHi ? '5. रद्दीकरण व 4-अंकीय डिलीवरी पिन' : '5. Cancellation Window & 4-Digit Delivery PIN',
        'body': isHi
            ? 'ऑर्डर प्लेसमेंट के 180 सेकंड (3 मिनट) के भीतर बिना किसी जुर्माने के ऑर्डर रद्द किया जा सकता है। डिलीवरी के समय सामान की जांच करके रनर को 4-अंकीय डिलीवरी पिन साझा करें।'
            : 'Free cancellation is available for 180 seconds after order placement unless store packing begins earlier. Doorstep handover requires verifying your goods and sharing the 4-digit delivery PIN with the runner.',
        'bullets': isHi
            ? ['180 सेकंड के बाद या पैक होने के बाद रद्दीकरण विकल्प स्वतः लॉक हो जाता है', 'ग्राहक सहमति बिना कोई लाइव लोकेशन साझा नहीं होती']
            : ['Cancellation locks after 180 seconds or once store packing starts', 'Runner delivery completes only after matching 4-digit delivery PIN entry'],
      },
      {
        'category': 'Payments',
        'badge': isHi ? 'सीधा रिफ़ंड' : 'Refund Policy',
        'icon': Icons.currency_exchange_outlined,
        'title': isHi ? '6. रिफ़ंड व क्षतिग्रस्त/गायब सामान नीति' : '6. Refunds, Missing Items & Perishables',
        'body': isHi
            ? 'गायब, गलत या खराब नाशवान सामग्री की सूचना डिलीवरी के 2 घंटे के भीतर सहायता केंद्र में दी जा सकती है। स्वीकृत रिफ़ंड मूल UPI स्रोत या ग्राहक के सहेजे गए रिफ़ंड बैंक खाते में भेजे जाते हैं।'
            : 'Missing, wrong, or damaged perishable items can be reported in Help & Support within 2 hours of delivery. Approved refunds credit to your original UPI account or verified refund bank account.',
        'bullets': isHi
            ? ['सहायता केंद्र में प्रत्येक रिफ़ंड की स्थिति लाइव देखी जा सकती है', 'डोरस्टेप पर सीलबंद सामान व एक्सपायरी जांच की सलाह दी जाती है']
            : ['Refund progress is tracked transparently under Help & Support -> Refunds', 'Customers should inspect fresh and packaged goods prior to PIN handover'],
      },
      {
        'category': 'Partner',
        'badge': isHi ? '4-स्तरीय रनर पेआउट' : '4-Tier Payout',
        'icon': Icons.directions_bike_outlined,
        'title': isHi ? '7. स्थानीय दुकानदार व डिलीवरी पार्टनर नीति' : '7. Vendor Standards & 4-Tier Partner Payouts',
        'body': isHi
            ? 'दुकानदार ताज़ा व शुद्ध सामग्री एमआरपी नियमों के अनुसार प्रदान करने के लिए प्रतिबद्ध हैं। रनर पार्टनर का एकल-ऑर्डर पेआउट 4 दूरी स्तरों में तय है: 0–2 किमी: ₹12 | 2–4 किमी: ₹16 | 4–6 किमी: ₹20 | 6–8 किमी: ₹28।'
            : 'Registered vendors supply authentic goods within printed MRP rules at 0% platform commission. Single-order runner payouts follow a fixed 4-tier schedule: 0–2 km: ₹12 | 2–4 km: ₹16 | 4–6 km: ₹20 | 6–8 km: ₹28.',
        'bullets': isHi
            ? ['डिलीवरी पार्टनर द्वारा एकत्र नकद राशि की दैनिक हिसाब प्रणाली', 'मिलावटी या नकली सामान बेचने पर दुकान स्थायी रूप से निलंबित']
            : ['Live COD cash-in-hand accountability tracked for delivery partners', 'Zero tolerance for expired, counterfeit, or adulterated items'],
      },
      {
        'category': 'Privacy',
        'badge': isHi ? 'DPDP व शिकायत डेस्क' : 'DPDP & Grievance',
        'icon': Icons.verified_user_outlined,
        'title': isHi ? '8. डेटा अधिकार, खाता निष्क्रियण व शिकायत निवारण' : '8. DPDP Data Rights, Deactivation & Grievance Desk',
        'body': isHi
            ? 'ग्राहक गोपनीयता केंद्र से अपना डेटा निर्यात मांग सकते हैं, सहमति प्राथमिकताएं बदल सकते हैं, अस्थायी खाता निष्क्रियण चुन सकते हैं या स्थायी खाता विलोपन कर सकते हैं। शिकायत सहायता: contact@apnagaonbazaar.in (48 घंटे में पावती, 15 दिनों में समाधान)।'
            : 'Customers control data export requests, promotional consents, temporary account deactivation, and permanent deletion directly inside Privacy Center. Consumer Grievance Desk: contact@apnagaonbazaar.in (48-hour acknowledgement, 15-day resolution).',
        'bullets': isHi
            ? ['कानूनी कर व बिलिंग रिकॉर्ड लागू भारतीय कानून के अनुसार सुरक्षित', 'गोपनीयता केंद्र में सभी शिकायतों के लिए विशिष्ट GRV संदर्भ संख्या']
            : ['Tax and ledger audit logs are retained solely as required by Indian law', 'Every submitted grievance generates a unique trackable GRV reference ID'],
      },
    ];

    final q = _searchCtrl.text.trim().toLowerCase();
    final filtered = allClauses.where((c) {
      if (_selectedCategory != 'All' && c['category'] != _selectedCategory) {
        return false;
      }
      if (q.isEmpty) return true;
      final t = (c['title'] as String).toLowerCase();
      final b = (c['body'] as String).toLowerCase();
      final badge = (c['badge'] as String).toLowerCase();
      return t.contains(q) || b.contains(q) || badge.contains(q);
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: Text(
          isHi ? 'बाज़ार नियम व नीतियां' : 'Applicable Marketplace Policies',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              color: isDark ? const Color(0xFF1E293B) : Colors.grey.shade100,
              child: Column(
                children: [
                  TextField(
                    controller: _searchCtrl,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      hintText: isHi
                          ? 'नियम खोजें (जैसे 8 किमी, ₹3, रिफ़ंड, COD)'
                          : 'Search policies (e.g. 8 km, ₹3, refund, COD)',
                      prefixIcon: const Icon(Icons.search, size: 20),
                      suffixIcon: _searchCtrl.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear, size: 18),
                              onPressed: () => setState(() => _searchCtrl.clear()),
                            )
                          : null,
                      filled: true,
                      fillColor: Theme.of(context).cardColor,
                      contentPadding:
                          const EdgeInsets.symmetric(vertical: 0, horizontal: 16),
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
                          backgroundColor: isDark ? GBColors.cardDark : Colors.white,
                          checkmarkColor: Colors.white,
                          onSelected: (_) => setState(() => _selectedCategory = cat['id']!),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Text(
                        isHi ? 'कोई मेल खाती नीति नहीं मिली।' : 'No matching policies found.',
                        style: TextStyle(
                          color: isDark
                              ? GBColors.textSecondaryDark
                              : GBColors.textSecondaryLight,
                        ),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.all(16),
                      itemCount: filtered.length,
                      itemBuilder: (context, idx) {
                        final c = filtered[idx];
                        final bullets = c['bullets'] as List<String>;
                        return Container(
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: isDark ? GBColors.cardDark : Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: isDark ? GBColors.borderDark : GBColors.borderLight,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(8),
                                    decoration: BoxDecoration(
                                      color: GBColors.primary.withValues(alpha: 0.1),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Icon(
                                      c['icon'] as IconData,
                                      size: 20,
                                      color: GBColors.primary,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          c['title'] as String,
                                          style: const TextStyle(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 8, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: GBColors.primary.withValues(alpha: 0.12),
                                            borderRadius: BorderRadius.circular(4),
                                          ),
                                          child: Text(
                                            c['badge'] as String,
                                            style: const TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w700,
                                              color: GBColors.primary,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Text(
                                c['body'] as String,
                                style: const TextStyle(fontSize: 13.5, height: 1.48),
                              ),
                              if (bullets.isNotEmpty) ...[
                                const SizedBox(height: 10),
                                ...bullets.map(
                                  (b) => Padding(
                                    padding: const EdgeInsets.only(bottom: 4),
                                    child: Row(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const Text(
                                          '• ',
                                          style: TextStyle(
                                            color: GBColors.primary,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                        Expanded(
                                          child: Text(
                                            b,
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              color: isDark
                                                  ? GBColors.textSecondaryDark
                                                  : GBColors.textSecondaryLight,
                                              height: 1.4,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
