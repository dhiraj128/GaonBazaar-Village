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
        'title': isHi ? '1. ऐप के नियम और कौन इस्तेमाल कर सकता है' : '1. Acceptance & Eligibility',
        'body': isHi
            ? 'अपना गाँव बाज़ार गाँव के किराना, खेती और रोज़मर्रा के सामान घर पहुँचाने का ऐप है। खाता बनाने के लिए सही भारतीय मोबाइल नंबर और SMS OTP जाँच जरूरी है।'
            : 'Apna GaonBazaar connects village and semi-urban customers with nearby registered local shops. By creating an account via verified Indian mobile SMS OTP and placing orders, you agree to these Terms of Use.',
      },
      {
        'icon': Icons.location_on_outlined,
        'title': isHi ? '2. 8.0 किमी का इलाका और सही पता' : '2. 8.0 km Serviceability & Address Accuracy',
        'body': isHi
            ? 'हर खुली दुकान से 8.0 किमी तक के इलाके में डिलीवरी होती है। अपना सही गाँव, टोला, पिनकोड और पास की पहचान लिखने की जिम्मेदारी ग्राहक की है।'
            : 'Orders are serviceable strictly within an 8.0 km Haversine radius from each active local vendor to your confirmed map pin. Customers are responsible for confirming accurate pin coordinates, village, tola, landmark, and PIN code details.',
      },
      {
        'icon': Icons.currency_rupee_outlined,
        'title': isHi ? '3. दाम, ₹5 प्लेटफ़ॉर्म चार्ज और डिलीवरी चार्ज' : '3. Pricing, ₹5 Platform Fee & Delivery Tiers',
        'body': isHi
            ? 'बिल में सामान का दाम, तय ₹5 प्लेटफ़ॉर्म चार्ज, दूरी के हिसाब से मानक डिलीवरी चार्ज (0–500 मी: ₹5 | 500 मी–1 किमी: ₹10 | 1–2 किमी: ₹15 | 2–4 किमी: ₹20 | 4–6 किमी: ₹25 | 6–8 किमी: ₹35), और सिर्फ कैश ऑन डिलीवरी (COD) चुनने पर ₹10 COD चार्ज जुड़ता है।'
            : 'Order totals comprise itemized store prices, a fixed ₹5 platform fee, standard distance-based delivery fees (0–500 m: ₹5 | 500 m–1 km: ₹10 | 1–2 km: ₹15 | 2–4 km: ₹20 | 4–6 km: ₹25 | 6–8 km: ₹35), and a ₹10 Cash on Delivery handling fee when COD is chosen (₹0 handling fee on UPI/Online).',
      },
      {
        'icon': Icons.local_offer_outlined,
        'title': isHi ? '4. ग्रैंड लॉन्च ऑफर (मुफ़्त डिलीवरी नियम)' : '4. Grand Launch Offer (Limited-Time Delivery Promotion)',
        'body': isHi
            ? '• पहला ऑर्डर मुफ़्त डिलीवरी: 3 किमी के भीतर ₹99+ के पहले पूर्ण ऑर्डर पर मुफ़्त डिलीवरी। रद्द या असफल ऑर्डर इस ऑफर को खर्च नहीं करते।\n• दोबारा ऑर्डर (सीमित समय): 2 किमी के भीतर ₹199+ और 2 किमी से 3 किमी के बीच ₹299+ के ऑर्डर पर मुफ़्त डिलीवरी।\n• मानक शुल्क: इन न्यूनतम राशियों से कम या 3 किमी से बाहर मानक दूरी आधारित डिलीवरी शुल्क लागू होगा।\n• ऑफर शर्तें: यह सीमित समय का प्रचार ऑफर है और अपना गाँव बाज़ार इसे किसी भी समय बदलने या समाप्त करने का अधिकार रखता है।'
            : '• 1st Order Free Delivery: Free delivery on your 1st completed order of ₹99+ (within 3 km). Cancelled or failed orders do not consume the 1st-order offer.\n• Repeat Orders (Limited-Time): Free delivery on orders of ₹199+ (within 2 km) and ₹299+ (between 2 km and 3 km).\n• Standard Delivery Fees: Standard distance-based delivery fees apply below these minimums or beyond 3 km.\n• Offer Terms: The Launch Offer is a limited-time promotional offer and Apna GaonBazaar reserves the right to modify or end it at any time.',
      },
      {
        'icon': Icons.account_balance_wallet_outlined,
        'title': isHi ? '5. पेमेंट करने के तरीके (UPI, कार्ड, नेट बैंकिंग, EMI और COD)' : '5. Supported Payment Methods (UPI, Cards, Net Banking, EMI & COD)',
        'body': isHi
            ? 'चेकआउट पर UPI (GPay, PhonePe, Paytm, BHIM, दूसरे UPI ऐप या UPI ID), डेबिट व क्रेडिट कार्ड, नेट बैंकिंग, योग्य EMI (Razorpay क्षमता के हिसाब से) और कैश ऑन डिलीवरी (COD) चलते हैं। ऑनलाइन ऑर्डर तभी पक्का होता है जब Razorpay से पेमेंट पूरा हो जाए।'
            : 'Checkout supports UPI (Direct UPI app intent, PhonePe, GPay, Paytm, BHIM, and UPI IDs), Debit & Credit Cards, Net Banking, eligible EMI (per live Razorpay capabilities), and Cash on Delivery (COD). Online orders confirm strictly after Razorpay payment verification succeeds.',
      },
      {
        'icon': Icons.timer_outlined,
        'title': isHi ? '6. 2 मिनट (120 सेकंड) में ऑर्डर कैंसिल करना व डिलीवरी पिन' : '6. 120-Second (2-Min) Cancel Window & Fair-Use Rules',
        'body': isHi
            ? 'ऑर्डर देने के 2 मिनट (120 सेकंड) के अंदर बिना किसी चार्ज के ऑर्डर कैंसिल कर सकते हैं। 120 सेकंड के बाद या पैकिंग शुरू होने पर कैंसिल करने या गलत इस्तेमाल की वजह से 3-चेतावनी नियम (चेतावनी -> COD बंद -> अस्थायी समीक्षा रोक) लागू हो सकता है, हालांकि डिलीवरी पूरी होने पर चेतावनी रीसेट हो जाती है।'
            : 'Orders may be cancelled free of charge within 120 seconds (2 minutes) of placement with zero strike or penalty. Repeated post-120s abusive cancellations may trigger a progressive 3-strike safeguard (warning with 30-day expiry -> COD disabled [online allowed] -> temporary ordering review). No monetary penalty is charged and strikes reset upon a successful delivery.',
      },
      {
        'icon': Icons.replay_outlined,
        'title': isHi ? '7. पैसे वापसी (रिफंड) और शिकायत मदद' : '7. 100% Genuine Refunds & Consumer Grievance Desk',
        'body': isHi
            ? 'मंज़ूर ऑनलाइन रिफंड बिना किसी कैंसिलेशन या गेटवे कटौती के सीधे आपके मूल UPI, कार्ड या बैंक खाते में वापस आता है — इसके लिए दोबारा बैंक/UPI जानकारी नहीं माँगी जाती। COD में सिर्फ पहले से जमा कैश पर ही मैनुअल रिफंड होता है। मदद के लिए helpdesk या contact@apnagaonbazaar.in पर संपर्क करें।'
            : 'Approved full or eligible partial online refunds return 100% of eligible paid amount directly to your original UPI/Card/Bank source with ₹0 fee or penalty deduction—no re-entry of bank/UPI details is needed. COD refunds apply only to verified paid orders. Contact contact@apnagaonbazaar.in for support.',
      },
      {
        'icon': Icons.balance_outlined,
        'title': isHi ? '8. सही बर्ताव, जिम्मेदारी और कानून' : '8. User Conduct, Liability & Governing Law',
        'body': isHi
            ? 'गलत ऑर्डर देने, पक्के ऑर्डर पर कैश देने से मना करने या डिलीवरी साथी व दुकानदार से बदतमीज़ी करने पर खाता रोका जा सकता है। किसी भी विवाद में हमारी जिम्मेदारी उस ऑर्डर की रकम तक ही सीमित है और भारतीय कानून लागू होंगे।'
            : 'Fraudulent orders, refusal to pay confirmed COD amounts, or harassment of delivery partners or shopkeepers may result in account suspension. Subject to applicable Indian law, platform liability is capped at the respective order value.',
      },
    ];

    return Scaffold(
      appBar: AppBar(
        title: Text(
          isHi ? 'नियम और शर्तें' : 'Terms of Use',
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
                    isHi ? 'अपना गाँव बाज़ार — ग्राहक नियम और शर्तें' : 'Apna GaonBazaar — Terms of Use',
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
      {'id': 'Orders', 'label': isHi ? 'ऑर्डर और डिलीवरी' : 'Orders & Delivery'},
      {'id': 'Payments', 'label': isHi ? 'चार्ज और रिफंड' : 'Fees & Refunds'},
      {'id': 'Partner', 'label': isHi ? 'दुकानदार और साथी' : 'Vendor & Runner'},
      {'id': 'Privacy', 'label': isHi ? 'प्राइवेसी और कानून' : 'Privacy & Legal'},
    ];

    final allClauses = [
      {
        'category': 'Orders',
        'badge': isHi ? 'गाँव की दुकान मॉडल' : 'Marketplace Model',
        'icon': Icons.storefront_outlined,
        'title': isHi ? '1. गाँव की दुकानों से जुड़ा बाज़ार' : '1. Rural Marketplace Operations',
        'body': isHi
            ? 'अपना गाँव बाज़ार गाँव के दुकानदारों और स्थानीय डिलीवरी साथियों को ग्राहकों से जोड़ने वाला ऐप है। जुड़े हुए दुकानदार खुद सामान की लिस्ट और स्टॉक अपडेट करते हैं।'
            : 'Apna GaonBazaar connects verified neighborhood village shops and local delivery partners with customers. Product availability and stock levels are maintained by each participating store.',
        'bullets': isHi
            ? ['गाँव के दुकानदारों से 0% प्लेटफ़ॉर्म कमीशन', 'सही भारतीय मोबाइल नंबर से सुरक्षित OTP लॉगिन']
            : ['0% vendor commission charged to participating village shops', 'Secure verified Indian SMS OTP customer authentication'],
      },
      {
        'category': 'Orders',
        'badge': isHi ? '8.0 किमी सीमा' : '8.0 km Geofence',
        'icon': Icons.radar_outlined,
        'title': isHi ? '2. 8.0 किमी डिलीवरी दायरा' : '2. 8.0 km Haversine Service Area',
        'body': isHi
            ? 'हर खुली दुकान से आपके मैप पिन तक 8.0 किमी के अंदर ही डिलीवरी होती है। इस दायरे से बाहर के ऑर्डर चेकआउट से पहले अपने-आप रुक जाते हैं।'
            : 'Serviceability is validated using the exact Haversine distance between the selected vendor store and your pinned delivery coordinates, strictly capped at 8.0 km.',
        'bullets': isHi
            ? ['GPS लोकेशन या मैप पिन से सही जगह की जाँच', 'गाँव, टोला, पहचान और पिनकोड खुद बदल सकते हैं']
            : ['Verified via real device GPS and movable map pin coordinates', 'Manual editing supported for village, tola, landmark, and PIN code'],
      },
      {
        'category': 'Payments',
        'badge': isHi ? 'तय ₹5' : '₹5 Platform Fee',
        'icon': Icons.receipt_long_outlined,
        'title': isHi ? '3. साफ दाम, प्लेटफ़ॉर्म और डिलीवरी चार्ज' : '3. Pricing, Platform Fee & Distance Delivery Tiers',
        'body': isHi
            ? 'हर ऑर्डर पर ₹5 का तय प्लेटफ़ॉर्म चार्ज लगता है। दूरी के हिसाब से मानक डिलीवरी चार्ज: 0–500 मी: ₹5 | 500 मी–1 किमी: ₹10 | 1–2 किमी: ₹15 | 2–4 किमी: ₹20 | 4–6 किमी: ₹25 | 6–8 किमी: ₹35।'
            : 'Every order carries a fixed ₹5 platform fee and standard distance-based delivery fee: 0–500 m: ₹5 | 500 m–1 km: ₹10 | 1–2 km: ₹15 | 2–4 km: ₹20 | 4–6 km: ₹25 | 6–8 km: ₹35, with zero hidden surge charges.',
        'bullets': isHi
            ? ['UPI और ऑनलाइन पेमेंट पर ₹0 हैंडलिंग चार्ज', 'COD चुनने पर ₹10 कैश हैंडलिंग चार्ज लगता है']
            : ['₹0 payment handling fee on all online orders', '₹10 Cash on Delivery handling fee applies strictly to COD orders'],
      },
      {
        'category': 'Orders',
        'badge': isHi ? 'लॉन्च ऑफर' : 'Launch Offer',
        'icon': Icons.local_offer_outlined,
        'title': isHi ? '4. ग्रैंड लॉन्च ऑफर (सीमित समय मुफ़्त डिलीवरी)' : '4. Grand Launch Offer (Limited-Time Free Delivery)',
        'body': isHi
            ? 'यह एक सीमित समय का प्रचार ऑफर है। अपना गाँव बाज़ार इस लॉन्च ऑफर को किसी भी समय बदलने या समाप्त करने का अधिकार रखता है।'
            : 'The Grand Launch Offer is a limited-time promotional offer. Apna GaonBazaar reserves the right to modify or end it at any time.',
        'bullets': isHi
            ? [
                'पहला ऑर्डर मुफ़्त डिलीवरी: 3 किमी के भीतर ₹99+ के पहले पूर्ण ऑर्डर पर (रद्द या असफल ऑर्डर इस ऑफर को खर्च नहीं करते)',
                'दोबारा ऑर्डर: 2 किमी के भीतर ₹199+ और 2 से 3 किमी के बीच ₹299+ के ऑर्डर पर मुफ़्त डिलीवरी',
                'मानक डिलीवरी शुल्क: इन न्यूनतम राशियों से कम या 3 किमी से बाहर मानक दूरी आधारित शुल्क लागू होता है',
              ]
            : [
                '1st Order Free Delivery: Free delivery on your 1st completed order of ₹99+ within 3 km (cancelled or failed orders do not consume this offer)',
                'Repeat Orders: Free delivery on ₹199+ (within 2 km) and ₹299+ (between 2 km and 3 km)',
                'Standard Delivery Fees: Apply to orders below these minimums or beyond 3 km',
              ],
      },
      {
        'category': 'Payments',
        'badge': isHi ? 'UPI, कार्ड, बैंक और COD' : 'UPI, Card, NB, EMI & COD',
        'icon': Icons.account_balance_wallet_outlined,
        'title': isHi ? '5. पेमेंट और जाँच के नियम' : '5. Accepted Payments & Verification Rules',
        'body': isHi
            ? 'UPI (GPay, PhonePe, Paytm, BHIM, UPI ID), डेबिट/क्रेडिट कार्ड, नेट बैंकिंग, योग्य EMI (Razorpay क्षमता के हिसाब से) और कैश ऑन डिलीवरी (COD) चलते हैं। ऑनलाइन ऑर्डर सिर्फ Razorpay पेमेंट पूरा होने के बाद ही पक्का होता है।'
            : 'UPI (GPay, PhonePe, Paytm, BHIM, UPI IDs), Debit/Credit Cards, Net Banking, eligible EMI (where active in Razorpay capabilities), and Cash on Delivery (COD) are accepted. Online orders confirm only upon verified Razorpay payment success.',
        'bullets': isHi
            ? ['बैंक खाता जानकारी सिर्फ रिफंड पैसे पाने के लिए सेव होती है', 'कार्ड नंबर या CVV कभी सेव नहीं होता; कार्ड सेव करने की सुविधा RBI नियम चालू होने के बाद मिलेगी']
            : ['Bank accounts in Saved Payment Methods are strictly for refund payouts', 'Raw card numbers and CVVs are never stored; card saving remains gated on RBI COFT activation'],
      },
      {
        'category': 'Orders',
        'badge': isHi ? '2 मिनट (120 सेकंड)' : '120s (2-Min) Cancellation',
        'icon': Icons.cancel_schedule_send_outlined,
        'title': isHi ? '6. ऑर्डर कैंसिल करना व 3-चेतावनी नियम' : '6. 120s Cancellation Window & Fair-Use Safeguards',
        'body': isHi
            ? 'ऑर्डर देने के 2 मिनट (120 सेकंड) के अंदर ₹0 चार्ज और बिना किसी चेतावनी के ऑर्डर कैंसिल कर सकते हैं। 120 सेकंड के बाद लगातार बिना वजह कैंसिल करने पर 3-चरणीय सुरक्षा (1: 30 दिन की चेतावनी -> 2: COD बंद, ऑनलाइन पेमेंट चालू -> 3: अस्थायी ऑर्डर समीक्षा रोक) लागू होती है। डिलीवरी पूरी होने पर चेतावनी रीसेट हो जाती है।'
            : 'Free cancellation with zero strike applies within 120 seconds (2 minutes) of placing an order. Genuine issues (defect, vendor cancel, out of stock, delay) carry zero penalty. Repeated post-120s abusive cancellations follow a 3-strike safeguard (30-day warning -> COD disabled [online allowed] -> temporary ordering review). Strikes reset on successful delivery.',
        'bullets': isHi
            ? ['कोई नकद जुर्माना नहीं लिया जाता; पुराने ऑर्डर, रिफंड और सहायता हमेशा चालू रहते हैं', 'डिलीवरी के समय सामान जाँचकर 4 अंकों का डिलीवरी पिन बताएं']
            : ['Zero monetary fine is ever deducted; existing orders, refunds, and support stay open', '120s window locks automatically once packing starts or timer ends'],
      },
      {
        'category': 'Payments',
        'badge': isHi ? '100% बिना कटौती रिफंड' : 'Zero-Deduction Refunds',
        'icon': Icons.currency_exchange_outlined,
        'title': isHi ? '7. सामान वापस करना, बदलना और पैसे वापसी नियम' : '7. Category Return, Exchange & Genuine Refund Rules',
        'body': isHi
            ? 'डिलीवरी के बाद: ताज़ा खाना/सब्ज़ी/डेयरी (2 घंटे — बिना पिकअप के रिफंड), ब्यूटी (24 घंटे), कपड़े/जूते व इलेक्ट्रॉनिक्स/मोबाइल/लैपटॉप (48 घंटे) में शिकायत दर्ज कर सकते हैं। मंज़ूर ऑनलाइन रिफंड सीधे मूल UPI/कार्ड/बैंक में बिना किसी शुल्क कटौती के लौटता है।'
            : 'Post-delivery windows: 2h for Food/Perishables (refund without reverse pickup), 24h for Beauty, and 48h for Fashion/Footwear (exchange/return) and Electronics/Mobiles/Laptops/Appliances. Approved online refunds return 100% of eligible paid amount directly to original UPI/Card/Bank with ₹0 fee deduction and no re-entry of bank details.',
        'bullets': isHi
            ? ['ऑनलाइन रिफंड के लिए दोबारा बैंक या UPI डिटेल नहीं पूछी जाती', 'COD में सिर्फ चुकाए गए ऑर्डर पर एडमिन द्वारा मैनुअल रिफंड होता है']
            : ['Online refunds never ask you to re-enter bank account or UPI details', 'Unpaid COD orders never generate monetary refunds; paid COD refunds are processed manually'],
      },
      {
        'category': 'Partner',
        'badge': isHi ? '4-स्तर साथी पेआउट' : '4-Tier Payout & Protection',
        'icon': Icons.directions_bike_outlined,
        'title': isHi ? '8. दुकानदार व डिलीवरी साथी पेआउट एवं सुरक्षा' : '8. Vendor & Runner Settlements and Fault Protection',
        'body': isHi
            ? 'दुकानदारों से 0% कमीशन; विवादित ऑर्डर की रकम जांच तक होल्ड रहती है और दुकानदार की गलती न होने पर तुरंत रिलीज़ होती है। डिलीवरी साथी को हर डिलीवरी पर 4-स्तर (80% हिस्सा: ₹12/₹16/₹20/₹28) के साथ डिस्पैच के बाद कैंसिलेशन व रिवर्स पिकअप मुआवजा भी मिलता है।'
            : 'Vendors enjoy 0% commission; disputed holds release in full when resolved without vendor fault, and T+2 (48h) payouts protect markups. Delivery Runners earn fixed 4-tier (80% share: ₹12/₹16/₹20/₹28) even if a delivered order is later refunded, plus post-dispatch cancel & reverse pickup trip compensation.',
        'bullets': isHi
            ? ['डिलीवरी साथी के पास जमा कैश (COD) और हब रसीद का पूरा हिसाब', 'ऑनलाइन पेमेंट गेटवे चार्ज सिर्फ सफल Razorpay ऑनलाइन ऑर्डर पर लागू']
            : ['Completed delivery payouts are preserved for runners unless verified negligence occurs', 'Vendor UPI orders carry 2% + 18% GST gateway cost; Cards/NB/EMI carry actual Razorpay fee + 18% GST'],
      },
      {
        'category': 'Privacy',
        'badge': isHi ? 'DPDP और शिकायत मदद' : 'DPDP & Grievance',
        'icon': Icons.verified_user_outlined,
        'title': isHi ? '9. डेटा पर हक, खाता बंद करना और शिकायत' : '9. DPDP Data Rights, Deactivation & Grievance Desk',
        'body': isHi
            ? 'ग्राहक प्राइवेसी केंद्र से अपना डेटा देख/डाउनलोड कर सकते हैं, इजाज़त की सेटिंग्स बदल सकते हैं, खाता कुछ समय के लिए बंद कर सकते हैं या अकाउंट डिलीट कर सकते हैं। शिकायत मदद: contact@apnagaonbazaar.in (48 घंटे में जवाब, 15 दिन में पूरा हल)।'
            : 'Customers control data export requests, promotional consents, temporary account deactivation, and permanent deletion directly inside Privacy Center. Consumer Grievance Desk: contact@apnagaonbazaar.in (48-hour acknowledgement, 15-day resolution).',
        'bullets': isHi
            ? ['टैक्स और बिलिंग के रिकॉर्ड सिर्फ भारतीय कानून के हिसाब से सुरक्षित रखे जाते हैं', 'प्राइवेसी केंद्र में हर शिकायत के लिए अलग GRV शिकायत नंबर बनता है']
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
                          ? 'खोजें (8 किमी, ₹5, लॉन्च ऑफर, रिफ़ंड)'
                          : 'Search (8 km, ₹5, Launch Offer)',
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
