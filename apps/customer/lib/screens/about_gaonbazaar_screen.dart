import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import 'policies_screen.dart';
import 'privacy_security_screen.dart';
import 'support_hub_screen.dart';

/// Comprehensive bilingual (English & Hindi) About Apna GaonBazaar screen
/// grounded strictly in real platform operations, fee rules, and policies.
/// Designed as a full 8–10 minute handbook covering story, ecosystem,
/// categories, rural maps, pricing, payments, Bolo AI, returns, privacy,
/// community impact, and 20 detailed FAQs.
class AboutGaonBazaarScreen extends StatefulWidget {
  const AboutGaonBazaarScreen({super.key});

  @override
  State<AboutGaonBazaarScreen> createState() => _AboutGaonBazaarScreenState();
}

class _AboutGaonBazaarScreenState extends State<AboutGaonBazaarScreen> {
  static const String _appVersion =
      String.fromEnvironment('APP_VERSION', defaultValue: '1.0.9');

  final ScrollController _scrollCtrl = ScrollController();
  final Map<String, GlobalKey> _sectionKeys = {
    'story': GlobalKey(),
    'ecosystem': GlobalKey(),
    'categories': GlobalKey(),
    'delivery': GlobalKey(),
    'pricing': GlobalKey(),
    'payments': GlobalKey(),
    'features': GlobalKey(),
    'returns': GlobalKey(),
    'safety': GlobalKey(),
    'impact': GlobalKey(),
    'faq': GlobalKey(),
    'contact': GlobalKey(),
  };

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _jumpTo(String key) {
    final ctx = _sectionKeys[key]?.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 380),
        curve: Curves.easeInOut,
        alignment: 0.04,
      );
    }
  }

  static const List<Map<String, String>> _faqs = [
    {
      'titleEn': '1. What is Apna GaonBazaar?',
      'bodyEn':
          'Apna GaonBazaar (apnagaonbazaar.in) is a rural and semi-urban hyperlocal digital marketplace built for Indian villages and towns. It connects households directly with nearby verified local shops so you can order groceries, fresh vegetables, fruits, milk, meals, fashion, footwear, electronics, appliances, personal care, stationery, and puja essentials straight to your doorstep.',
      'titleHi': '1. अपना गाँवबाज़ार क्या है?',
      'bodyHi':
          'अपना गाँवबाज़ार (apnagaonbazaar.in) भारत के गाँवों और कस्बों के लिए बनाया गया एक स्थानीय डिजिटल बाज़ार है। यह आपके परिवार को सीधे पास की सत्यापित दुकानों से जोड़ता है ताकि आप किराना, ताज़ी सब्ज़ी, फल, दूध, भोजन, कपड़े, जूते-चप्पल, इलेक्ट्रॉनिक्स, घरेलू उपकरण, पर्सनल केयर, पढ़ाई का सामान और पूजा सामग्री सीधे अपने घर मँगवा सकें।',
    },
    {
      'titleEn': '2. Which locations are serviceable and how does the 8 km rule work?',
      'bodyEn':
          'Apna GaonBazaar is not restricted to one city or one block. Wherever approved local shops join the platform across India, each store serves customers within an 8.0 km service radius from the shop pin to the customer’s confirmed map pin. Distance is checked dynamically before checkout so you always see accurate availability and delivery pricing.',
      'titleHi': '2. डिलीवरी किन जगहों पर होती है और 8 किमी नियम कैसे काम करता है?',
      'bodyHi':
          'अपना गाँवबाज़ार किसी एक शहर या एक ब्लॉक तक सीमित नहीं है। भारत में जहाँ भी सत्यापित स्थानीय दुकानें जुड़ती हैं, हर दुकान अपने मैप पिन से ग्राहक के पक्के मैप पिन तक 8.0 किमी के दायरे में डिलीवरी करती है। चेकआउट से पहले दूरी अपने-आप जाँची जाती है ताकि आपको सही उपलब्धता और सही डिलीवरी शुल्क ही दिखे।',
    },
    {
      'titleEn': '3. Why is my exact village name, landmark, and PIN code important?',
      'bodyEn':
          'Rural areas often have similar village names or smaller tolas/wards inside a Gram Panchayat. Confirming your exact pin on Google Maps (Normal or Satellite view) along with your village, tola/mohalla, nearby landmark, and 6-digit PIN code helps your delivery partner reach your exact doorstep quickly without extra calls or confusion.',
      'titleHi': '3. मेरा सही गाँव, पहचान (लैंडमार्क) और पिन कोड क्यों ज़रूरी है?',
      'bodyHi':
          'ग्रामीण इलाकों में अक्सर एक ग्राम पंचायत के अंदर कई टोले, वार्ड या मिलते-जुलते गाँव के नाम होते हैं। गूगल मैप (सामान्य या सैटेलाइट व्यू) पर अपना सही पिन लगाकर गाँव, टोला/वार्ड, पास का लैंडमार्क और 6 अंकों का पिन कोड लिखने से डिलीवरी साथी बिना भटके सीधे आपके दरवाज़े तक जल्दी पहुँच पाता है।',
    },
    {
      'titleEn': '4. What if GPS or search shows a nearby place instead of my village?',
      'bodyEn':
          'Tap Satellite view to recognize your house, road, or school rooftop, drag the map pin directly over your location, or use Search with your village or 6-digit PIN code. Inside Edit Address, you can also freely type or refine your Village/Locality, Tola/Ward, Landmark, Gram Panchayat, Post Office, Block, District, State, and PIN Code before saving.',
      'titleHi': '4. अगर GPS या खोज में मेरे गाँव की जगह पास का स्थान दिखे तो क्या करें?',
      'bodyHi':
          'सैटेलाइट व्यू चालू करके अपनी सड़क, स्कूल या छत पहचानें और पिन को सीधे अपने घर पर ले जाएं, या खोज बॉक्स में अपने गाँव का नाम अथवा 6 अंकों का पिन कोड डालें। पता सुधारें (Edit Address) में आप गाँव, टोला, लैंडमार्क, ग्राम पंचायत, पोस्ट ऑफिस, ब्लॉक, जिला, राज्य और पिन कोड खुद भी सही लिखकर सहेज सकते हैं।',
    },
    {
      'titleEn': '5. Exactly how much are platform fee, delivery fee, and COD fee?',
      'bodyEn':
          'We keep pricing completely open and predictable:\n• Item prices: Set by participating local stores (with transparent category rules).\n• Platform fee: Flat ₹5 per order.\n• Standard delivery fee (by distance): 0–500 m: ₹5 | 500 m–1 km: ₹10 | 1–2 km: ₹15 | 2–4 km: ₹20 | 4–6 km: ₹25 | 6–8 km: ₹35.\n• Grand Launch Offer (limited-time): Free delivery on 1st completed order of ₹99+ (within 3 km; cancelled/failed orders do not consume it), plus repeat orders of ₹199+ (within 2 km) and ₹299+ (2–3 km). Standard fees apply below these minimums or beyond 3 km. Apna GaonBazaar reserves the right to modify or end this offer at any time.\n• Online payment handling: ₹0 (free).\n• Cash on Delivery (COD) handling: ₹10.00 only when you pick COD.\nThere are no hidden surge fees.',
      'titleHi': '5. प्लेटफ़ॉर्म शुल्क, डिलीवरी शुल्क और COD शुल्क कितना लगता है?',
      'bodyHi':
          'हमारा हर शुल्क बिल्कुल साफ़ और तय है:\n• सामान का दाम: पास की स्थानीय दुकान द्वारा तय।\n• प्लेटफ़ॉर्म शुल्क: हर ऑर्डर पर तय ₹5।\n• मानक दूरी आधारित डिलीवरी शुल्क: 0–500 मी: ₹5 | 500 मी–1 किमी: ₹10 | 1–2 किमी: ₹15 | 2–4 किमी: ₹20 | 4–6 किमी: ₹25 | 6–8 किमी: ₹35।\n• ग्रैंड लॉन्च ऑफर (सीमित समय): 3 किमी के भीतर ₹99+ के पहले पूर्ण ऑर्डर पर मुफ़्त डिलीवरी (रद्द/असफल ऑर्डर इसे खर्च नहीं करते), तथा दोबारा ऑर्डर पर ₹199+ (2 किमी तक) और ₹299+ (2–3 किमी) पर मुफ़्त डिलीवरी। इनसे कम राशि या 3 किमी से बाहर मानक डिलीवरी शुल्क लागू होता है। अपना गाँवबाज़ार इस ऑफर को कभी भी बदलने या समाप्त करने का अधिकार रखता है।\n• ऑनलाइन पेमेंट चार्ज: ₹0 (बिल्कुल मुफ़्त)।\n• कैश ऑन डिलीवरी (COD) चार्ज: केवल COD चुनने पर ₹10.00।\nकोई छिपा हुआ सर्ज चार्ज नहीं है।',
    },
    {
      'titleEn': '6. Which payment methods can I use at checkout?',
      'bodyEn':
          'You can choose UPI (Google Pay, PhonePe, Paytm, BHIM, any other UPI app, or your UPI ID), Credit or Debit Card, Net Banking, eligible EMI (where active via Razorpay), or Cash on Delivery (COD). Online orders are confirmed strictly after the payment is verified by our server and Razorpay.',
      'titleHi': '6. चेकआउट पर भुगतान के कौन-से तरीके उपलब्ध हैं?',
      'bodyHi':
          'आप UPI (Google Pay, PhonePe, Paytm, BHIM, अन्य UPI ऐप या अपनी UPI ID), क्रेडिट/डेबिट कार्ड, नेट बैंकिंग, योग्य EMI (Razorpay द्वारा उपलब्ध होने पर) या कैश ऑन डिलीवरी (COD) से भुगतान कर सकते हैं। ऑनलाइन ऑर्डर केवल तभी पक्का होता है जब सर्वर और Razorpay से भुगतान की पुष्टि हो जाए।',
    },
    {
      'titleEn': '7. What if my UPI or online payment gets stuck on Pending or Fails?',
      'bodyEn':
          'Never pay twice for the same attempt. If an app closes mid-payment or stays pending, Apna GaonBazaar keeps checking the exact same payment transaction with the backend. If it confirms, you move directly to Order Confirmed and Track Order. If it fails or cancels, your cart remains intact and you can safely retry or switch to COD.',
      'titleHi': '7. अगर मेरा UPI या ऑनलाइन भुगतान अटक जाए या विफल हो जाए तो क्या होगा?',
      'bodyHi':
          'एक ही ऑर्डर के लिए कभी दो बार भुगतान न करें। अगर पेमेंट के बीच में ऐप बंद हो जाए या स्थिति Pending रहे, तो अपना गाँवबाज़ार सर्वर पर उसी ट्रांज़ैक्शन की जाँच करता रहता है। पुष्टि होते ही सीधे Order Confirmed और Track Order खुलता है। विफल या रद्द होने पर आपका कार्ट सुरक्षित रहता है और आप फिर से कोशिश या COD चुन सकते हैं।',
    },
    {
      'titleEn': '8. Why is there a ₹10 handling fee only for Cash on Delivery?',
      'bodyEn':
          'Collecting, counting, reconciling, and safely depositing physical cash across village routes involves extra operational effort for delivery partners and local hubs. To stay fair to everyone, ₹10.00 applies strictly to COD orders—while paying via UPI, Card, Net Banking, or EMI keeps that handling fee at ₹0.',
      'titleHi': '8. कैश ऑन डिलीवरी (COD) पर ही ₹10 हैंडलिंग शुल्क क्यों लगता है?',
      'bodyHi':
          'ग्रामीण रास्तों पर नकद पैसे लेने, गिनने, मिलान करने और सुरक्षित जमा करने में अतिरिक्त मेहनत व ज़िम्मेदारी लगती है। इसलिए ₹10.00 शुल्क केवल COD ऑर्डर पर लगता है, जबकि UPI, कार्ड, नेट बैंकिंग या EMI से ऑनलाइन भुगतान करने पर यह शुल्क ₹0 रहता है।',
    },
    {
      'titleEn': '9. Can I add products from multiple local stores to my Cart at once?',
      'bodyEn':
          'Yes. You do not lose existing items or face disruptive "Replace Cart" popups when shopping across stores. Your cart cleanly groups items by each neighborhood shop while calculating each store’s distance, delivery fee, and serviceability separately so checkout stays accurate.',
      'titleHi': '9. क्या मैं एक साथ अलग-अलग दुकानों का सामान कार्ट में जोड़ सकता हूँ?',
      'bodyHi':
          'हाँ। किसी दूसरी दुकान का सामान जोड़ने पर आपका पुराना सामान हटाया नहीं जाता और न ही बार-बार "कार्ट बदलें" का पॉपअप आता है। आपका कार्ट हर दुकान के सामान को अलग-अलग समूह में साफ दिखाता है और हर दुकान के लिए सही दूरी व डिलीवरी शुल्क की गणना करता है।',
    },
    {
      'titleEn': '10. How does Bolo AI voice shopping assistant work?',
      'bodyEn':
          'Bolo AI is a two-way conversational shopping companion that understands Hindi, English, and Hinglish. One tap starts a voice conversation where you can chat naturally, ask about nearby items, check prices and pack sizes, and confirm adding, updating, or removing items in your cart. For your safety, Bolo never places an order or initiates a payment from a voice command—final checkout is always in your hands.',
      'titleHi': '10. बोलो AI (Bolo AI) वॉइस असिस्टेंट कैसे काम करता है?',
      'bodyHi':
          'बोलो AI एक स्वाभाविक दो-तरफ़ा बातचीत वाला सहायक है जो हिंदी, अंग्रेज़ी और हिंग्लिश समझता है। एक टैप में बातचीत शुरू करें, सामान्य सवाल पूछें, पास की दुकानों के सामान व दाम जानें, और साफ़ अनुमति देकर कार्ट में सामान जोड़ें, बदलें या हटाएं। आपकी सुरक्षा के लिए बोलो कभी भी आवाज़ से ऑर्डर नहीं लगाता और न ही भुगतान शुरू करता है—अंतिम चेकआउट हमेशा आपके हाथ में रहता है।',
    },
    {
      'titleEn': '11. How is the Home search microphone different from Bolo AI?',
      'bodyEn':
          'The microphone inside the Home search bar is strictly for quick one-tap product search—say what you need in Hindi or English and matching products appear immediately. Bolo AI (in the bottom bar) is for full multi-turn voice conversation and assisted cart management.',
      'titleHi': '11. होम सर्च का माइक बोलो AI से अलग कैसे है?',
      'bodyHi':
          'होम स्क्रीन के सर्च बार वाला माइक केवल तेज़ उत्पाद खोजने के लिए है—हिंदी या अंग्रेज़ी में सामान का नाम बोलें और तुरंत परिणाम देखें। जबकि नीचे टैब में मौजूद बोलो AI पूरी बातचीत और कार्ट प्रबंधन के लिए बनाया गया है।',
    },
    {
      'titleEn': '12. How do I track my order and what is the 4-digit delivery PIN?',
      'bodyEn':
          'Open Orders → Track Order to see live store status, real Google Maps roads and route, your delivery partner’s live location (once assigned), ETA and estimated clock time, plus direct Call and Chat with location sharing. Every order carries a unique 4-digit delivery PIN: inspect your items at the doorstep first, then share the PIN only when you receive them.',
      'titleHi': '12. ऑर्डर लाइव कैसे ट्रैक करें और 4 अंकों का डिलीवरी पिन क्या है?',
      'bodyHi':
          'ऑर्डर → ट्रैक ऑर्डर में जाकर आप असली गूगल मैप पर सड़क मार्ग, डिलीवरी साथी की लाइव लोकेशन (असाइन होने के बाद), अनुमानित समय (ETA) और सीधी कॉल व चैट देख सकते हैं। हर ऑर्डर का एक सुरक्षित 4 अंकों का डिलीवरी पिन होता है: पहले दरवाज़े पर सामान जाँच लें, फिर सही मिलने पर ही पिन साझा करें।',
    },
    {
      'titleEn': '13. Can I cancel my order after placing it?',
      'bodyEn':
          'Yes. You can cancel completely free of charge with zero penalty within 120 seconds (2 minutes) of placing the order, as long as packing has not already begun. After 120 seconds, repeated unexcused cancellations follow a fair 3-strike safeguard (30-day warning → temporary COD restriction while online stays active → temporary review) with zero cash fines, and strikes reset on a successful delivery.',
      'titleHi': '13. ऑर्डर लगाने के बाद क्या मैं इसे रद्द कर सकता हूँ?',
      'bodyHi':
          'हाँ। ऑर्डर देने के 120 सेकंड (2 मिनट) के अंदर बिना किसी चार्ज या चेतावनी के ऑर्डर रद्द किया जा सकता है, बशर्ते दुकान ने पैकिंग शुरू न की हो। 120 सेकंड के बाद लगातार बिना वजह रद्द करने पर 3-चरणीय निष्पक्ष सुरक्षा (चेतावनी → केवल ऑनलाइन भुगतान चालू → अस्थायी समीक्षा) लागू होती है। कोई नकद जुर्माना नहीं है और एक सफल डिलीवरी के बाद चेतावनी रीसेट हो जाती है।',
    },
    {
      'titleEn': '14. What are the return, exchange, and warranty windows?',
      'bodyEn':
          'Category-specific windows protect every purchase:\n• Prepared Food, Vegetables, Fruits & Dairy: 2 hours from delivery (refund without reverse pickup for genuine spoilage/wrong items).\n• Beauty & Personal Care: 24 hours from delivery.\n• Fashion & Footwear: 48 hours for exchange or return.\n• Mobiles, Laptops, Electronics & Home Appliances: 48 hours defect/damage reporting alongside manufacturer brand warranty and statutory rights.',
      'titleHi': '14. सामान लौटाने, बदलने और वारंटी की समय-सीमा क्या है?',
      'bodyHi':
          'हर श्रेणी के लिए स्पष्ट नियम तय हैं:\n• तैयार भोजन, सब्ज़ी, फल और दूध/डेयरी: डिलीवरी के 2 घंटे के भीतर (खराब या गलत सामान पर बिना पिकअप के रिफंड)।\n• ब्यूटी और पर्सनल केयर: 24 घंटे के भीतर।\n• कपड़े और जूते-चप्पल: 48 घंटे के भीतर बदलना या वापस करना।\n• मोबाइल, लैपटॉप, इलेक्ट्रॉनिक्स और घरेलू उपकरण: 48 घंटे में खराबी की सूचना, साथ ही ब्रांड वारंटी और कानूनी अधिकार सुरक्षित।',
    },
    {
      'titleEn': '15. How do refunds work for Online and COD orders?',
      'bodyEn':
          'Approved full or eligible partial online refunds return 100% of the eligible paid amount directly to your original UPI, card, or bank payment source with ₹0 fee or gateway deduction—you never have to re-enter bank details for online refunds. For COD, refunds apply only to orders where payment was actually collected and are processed transparently by the support/admin desk.',
      'titleHi': '15. ऑनलाइन और COD ऑर्डर में रिफंड कैसे मिलता है?',
      'bodyHi':
          'मंज़ूर पूरा या आंशिक ऑनलाइन रिफंड बिना किसी कटौती (₹0 चार्ज) के सीधे आपके उसी UPI, कार्ड या बैंक खाते में लौटता है जिससे भुगतान हुआ था—इसके लिए दोबारा बैंक जानकारी भरने की ज़रूरत नहीं। COD में रिफंड केवल तभी बनता है जब नकद भुगतान वास्तव में लिया गया हो और इसे सहायता/एडमिन टीम द्वारा पारदर्शी ढंग से पूरा किया जाता है।',
    },
    {
      'titleEn': '16. How are local vendors and delivery partners verified?',
      'bodyEn':
          'Every shop (Gaon Dukaan) and delivery partner (Gaon Mitra) must complete mandatory Aadhaar Secure QR cryptographic verification (confirming UIDAI digital signature—manual bypasses are not allowed) followed by Super Admin review and approval before going live on the marketplace.',
      'titleHi': '16. स्थानीय दुकानदारों और डिलीवरी साथियों का सत्यापन कैसे होता है?',
      'bodyHi':
          'हर दुकानदार (गाँव दुकान) और डिलीवरी साथी (गाँव मित्र) को अनिवार्य Aadhaar Secure QR डिजिटल हस्ताक्षर सत्यापन पूरा करना होता है (कोई मैनुअल बाईपास नहीं है), जिसके बाद सुपर एडमिन की जाँच व मंज़ूरी मिलने पर ही वे प्लेटफॉर्म पर सक्रिय होते हैं।',
    },
    {
      'titleEn': '17. How much commission does Apna GaonBazaar take from village shops?',
      'bodyEn':
          'Apna GaonBazaar charges 0% commission to participating village shopkeepers so local businesses keep their true earnings. Completed vendor payouts follow a clear T+2 (48-hour) maturation schedule, and delivery partners earn a fixed 80% share of the delivery fee tier (₹12 / ₹16 / ₹20 / ₹28) plus applicable post-dispatch cancellation and reverse-pickup trip compensation.',
      'titleHi': '17. अपना गाँवबाज़ार स्थानीय दुकानदारों से कितना कमीशन लेता है?',
      'bodyHi':
          'हम गाँव के दुकानदारों से 0% कमीशन लेते हैं ताकि उनकी असली कमाई उन्हीं के पास रहे। दुकानदारों के पेआउट T+2 (48 घंटे) के साफ़ नियम से भेजे जाते हैं, और डिलीवरी साथियों को डिलीवरी शुल्क का 80% हिस्सा (₹12 / ₹16 / ₹20 / ₹28) तथा लागू होने पर डिस्पैच के बाद रद्द व रिवर्स पिकअप मुआवज़ा मिलता है।',
    },
    {
      'titleEn': '18. Does switching between Hindi and English delete my cart or address?',
      'bodyEn':
          'No. Switch languages anytime from App Settings—every label switches immediately between Hindi and English while keeping your confirmed delivery location, saved addresses, active cart items, and order history safe.',
      'titleHi': '18. हिंदी और अंग्रेज़ी बदलने से क्या मेरा पता या कार्ट मिट जाएगा?',
      'bodyHi':
          'बिल्कुल नहीं। आप ऐप सेटिंग्स से कभी भी हिंदी या अंग्रेज़ी चुन सकते हैं—सारे बटन व जानकारी तुरंत बदल जाएगी, जबकि आपका सहेजा गया पता, कार्ट का सामान और पुराने ऑर्डर पूरी तरह सुरक्षित रहेंगे।',
    },
    {
      'titleEn': '19. How is my personal data protected and can I delete my account?',
      'bodyEn':
          'We never store raw card numbers or CVVs, mask refund bank account numbers, and respect Indian DPDP privacy rights. Inside Account → Privacy & Security, you can request a copy of your account data, adjust optional consents, temporarily deactivate your account (reversible on OTP sign-in), permanently delete your account, or raise a tracked grievance (GRV ID).',
      'titleHi': '19. मेरा निजी डेटा कैसे सुरक्षित रहता है और क्या मैं खाता हटा सकता हूँ?',
      'bodyHi':
          'हम कभी आपका पूरा कार्ड नंबर या CVV सेव नहीं करते, रिफंड बैंक खाता नंबर को मास्किंग में रखते हैं और भारतीय DPDP डेटा अधिकारों का सम्मान करते हैं। अकाउंट → प्राइवेसी और सिक्योरिटी में जाकर आप अपना डेटा डाउनलोड कर सकते हैं, अनुमति बदल सकते हैं, खाता कुछ समय के लिए बंद कर सकते हैं, स्थायी रूप से हटा सकते हैं या GRV नंबर के साथ शिकायत दर्ज कर सकते हैं।',
    },
    {
      'titleEn': '20. How do I reach official support or file a grievance?',
      'bodyEn':
          'Tap Support right from this screen or Account → Help & Support to raise an order ticket, or email our official desk at contact@apnagaonbazaar.in. Every formal consumer grievance receives a trackable GRV reference ID with a 48-hour acknowledgement target and 15-day resolution target.',
      'titleHi': '20. आधिकारिक सहायता या शिकायत के लिए संपर्क कैसे करें?',
      'bodyHi':
          'इसी स्क्रीन पर "सहायता" बटन दबाएं या अकाउंट → Help & Support से टिकट बनाएं, अथवा हमें contact@apnagaonbazaar.in पर ईमेल करें। हर औपचारिक शिकायत पर एक ट्रैक होने वाला GRV नंबर मिलता है, जिस पर 48 घंटे में जवाब और 15 दिन में समाधान का लक्ष्य रखा गया है।',
    },
  ];

  @override
  Widget build(BuildContext context) {
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? GBColors.cardDark : Colors.white;
    final border = isDark ? GBColors.borderDark : GBColors.borderLight;
    final muted = isDark ? GBColors.textMutedDark : GBColors.textMutedLight;

    final tocItems = [
      ('story', isHi ? 'हमारी कहानी' : 'Our Story'),
      ('ecosystem', isHi ? 'कैसे काम करता है' : 'How It Works'),
      ('categories', isHi ? '12 श्रेणियाँ' : 'Categories'),
      ('delivery', isHi ? 'मैप व 8 किमी' : 'Maps & 8 km'),
      ('pricing', isHi ? 'शुल्क व दाम' : 'Pricing'),
      ('payments', isHi ? 'भुगतान' : 'Payments'),
      ('features', isHi ? 'बोलो AI व फीचर्स' : 'Smart Tools'),
      ('returns', isHi ? 'रिटर्न व रिफंड' : 'Returns'),
      ('safety', isHi ? 'सुरक्षा व गोपनीयता' : 'Safety & Privacy'),
      ('impact', isHi ? 'गाँव का फायदा' : 'Local Impact'),
      ('faq', isHi ? '20 सवाल-जवाब' : '20 FAQs'),
      ('contact', isHi ? 'संपर्क' : 'Contact'),
    ];

    return Scaffold(
      appBar: AppBar(
        title: Text(
          isHi ? 'अपना गाँवबाज़ार के बारे में' : 'About Apna GaonBazaar',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: ListView(
        controller: _scrollCtrl,
        padding: const EdgeInsets.all(16),
        children: [
          // HERO BRAND CARD
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  GBColors.primary,
                  GBColors.primary.withValues(alpha: 0.82),
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(18),
              boxShadow: [
                BoxShadow(
                  color: GBColors.primary.withValues(alpha: 0.22),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.storefront_rounded, color: Colors.white, size: 28),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isHi ? 'अपना गाँवबाज़ार' : 'Apna GaonBazaar',
                            style: const TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w900,
                              color: Colors.white,
                            ),
                          ),
                          Text(
                            isHi
                                ? 'स्थानीय गाँव और कस्बे का अपना डिजिटल बाज़ार'
                                : 'Your village & town’s own digital marketplace',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: Colors.white.withValues(alpha: 0.92),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  isHi
                      ? 'यह संपूर्ण मार्गदर्शिका बताती है कि अपना गाँवबाज़ार कैसे काम करता है, ग्रामीण पतों और 8 किमी डिलीवरी को कैसे संभालता है, हर शुल्क कितना है, भुगतान व रिफंड कैसे सुरक्षित हैं, और हम स्थानीय दुकानदारों व ग्रामीण युवाओं को कैसे सशक्त बनाते हैं।'
                      : 'This complete handbook explains how Apna GaonBazaar works—from exact rural locations and 8 km hyperlocal delivery to transparent pricing, safe payments, Bolo AI voice shopping, returns, privacy rights, and how we support local shops and youth.',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.5,
                    color: Colors.white.withValues(alpha: 0.95),
                  ),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    _heroChip('Version $_appVersion'),
                    _heroChip('apnagaonbazaar.in'),
                    _heroChip(isHi ? '8–10 मिनट का पाठ' : '8–10 min read'),
                    _heroChip(isHi ? '0% दुकान कमीशन' : '0% Shop Commission'),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 14),

          // QUICK JUMP TABLE OF CONTENTS
          Text(
            isHi ? 'सीधे विषय पर जाएं' : 'Quick Jump to Section',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: muted),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 36,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: tocItems.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, idx) {
                final item = tocItems[idx];
                return ActionChip(
                  label: Text(
                    item.$2,
                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                  ),
                  backgroundColor: cardBg,
                  side: BorderSide(color: border),
                  onPressed: () => _jumpTo(item.$1),
                );
              },
            ),
          ),

          const SizedBox(height: 18),

          // 1. OUR STORY & VISION
          _sectionCard(
            key: _sectionKeys['story'],
            icon: Icons.auto_stories_outlined,
            badge: isHi ? 'अध्याय 1' : 'Chapter 1',
            title: isHi ? 'हमारी कहानी और उद्देश्य' : 'Our Story & Mission',
            cardBg: cardBg,
            border: border,
            paragraphs: isHi
                ? [
                    'भारत के बड़े शहरों में ऑनलाइन डिलीवरी और डिजिटल भुगतान वर्षों से रोज़मर्रा की सुविधा बन चुके हैं, लेकिन लाखों गाँवों और छोटे कस्बों में आज भी परिवारों को छोटी-सी ज़रूरत के लिए बाज़ार आने-जाने, समय निकालने और सामान ढोने की परेशानी उठानी पड़ती है।',
                    'अपना गाँवबाज़ार इसी दूरी को मिटाने की सोच के साथ शुरू किया गया है। हमारा विश्वास है कि ग्रामीण इलाकों में डिजिटल सुविधा लाने का मतलब स्थानीय दुकानदारों को खत्म करना नहीं है—बल्कि उन्हीं भरोसेमंद पड़ोस की दुकानों को तकनीक की ताक़त देना है ताकि ग्राहक, दुकानदार और गाँव के युवा तीनों साथ आगे बढ़ें।',
                    'चाहे बुज़ुर्ग माता-पिता के लिए सुबह का दूध और सब्ज़ी हो, बच्चों के लिए कॉपी-किताबें हों, त्यौहार की पूजा सामग्री हो, रसोई का मासिक राशन हो या मोबाइल चार्जर—अपना गाँवबाज़ार आपकी जानी-पहचानी स्थानीय दुकान को सीधे आपके फ़ोन से जोड़ता है।',
                  ]
                : [
                    'In metro cities, doorstep delivery and digital ordering have been part of daily life for years. Yet across millions of Indian villages and semi-urban towns, families still spend valuable time travelling to the nearest market for everyday staples, fresh produce, school supplies, or small household essentials.',
                    'Apna GaonBazaar was created with a simple conviction: bringing digital commerce to rural India should never replace local neighborhood shops. Instead, it should empower trusted kiranas, dairies, restaurants, clothing shops, and electronics dealers with simple technology so customers, shopkeepers, and local youth all grow together.',
                    'From morning milk and vegetables for elders to notebooks for school, festival puja items, monthly ration bags, or a replacement phone charger, Apna GaonBazaar connects your household straight to the stores you already know and trust.',
                  ],
            bullets: isHi
                ? [
                    'स्थानीय भरोसा, आधुनिक डिजिटल सुविधा के साथ।',
                    'पूरे भारत के गाँवों और कस्बों के लिए स्केलेबल प्लेटफॉर्म (किसी एक जिले तक सीमित नहीं)।',
                    'साफ़ नियम, हिंदी और अंग्रेज़ी दोनों में सरल भाषा।',
                  ]
                : [
                    'Neighborhood trust combined with modern doorstep convenience.',
                    'Built to work anywhere in India—not limited to a single city or block.',
                    'Plain-language transparency in both English and Hindi.',
                  ],
          ),

          // 2. THREE-PILLAR ECOSYSTEM
          _sectionCard(
            key: _sectionKeys['ecosystem'],
            icon: Icons.hub_outlined,
            badge: isHi ? 'अध्याय 2' : 'Chapter 2',
            title: isHi ? 'हमारा तीन-स्तरीय परिवार कैसे काम करता है' : 'How the Three-Pillar Ecosystem Works',
            cardBg: cardBg,
            border: border,
            paragraphs: isHi
                ? [
                    'अपना गाँवबाज़ार तीन आपस में जुड़े ऐप और एक सत्यापन प्रबंधन प्रणाली (सुपर एडमिन) की मदद से चलता है, ताकि हर ऑर्डर तेज़, सुरक्षित और पारदर्शी रहे:',
                  ]
                : [
                    'Apna GaonBazaar runs on three connected mobile applications supported by Super Admin quality oversight so every order stays accurate, safe, and accountable:',
                  ],
            bullets: isHi
                ? [
                    'अपना गाँवबाज़ार (ग्राहक ऐप): पास की खुली दुकानों के उत्पाद देखें, बोलो AI से बातचीत करें, कार्ट बनाएं, सुरक्षित भुगतान करें और लाइव मैप पर ऑर्डर ट्रैक करें।',
                    'गाँव दुकान (विक्रेता ऐप): स्थानीय दुकानदार अपना स्टॉक, दाम, खुलने-बंद होने का समय और नए ऑर्डर संभालते हैं—0% प्लेटफ़ॉर्म कमीशन के साथ।',
                    'गाँव मित्र (डिलीवरी साथी ऐप): स्थानीय युवा अपने चुने हुए 8 किमी इलाके में ऑन ड्यूटी होकर ऑर्डर पिक करते हैं, टर्न-बाय-टर्न गूगल मैप नेविगेशन का उपयोग करते हैं और पिन जाँचकर सुरक्षित डिलीवरी पूरी करते हैं।',
                    'सुपर एडमिन निगरानी: हर दुकान और डिलीवरी साथी के Aadhaar Secure QR सत्यापन, ग्राहक शिकायतों, रिफंड और पेआउट की अंतिम समीक्षा।',
                  ]
                : [
                    'Apna GaonBazaar (Customer App): Discover nearby open shops, talk naturally with Bolo AI, manage multi-store carts, pay safely, and track deliveries live on Google Maps.',
                    'Gaon Dukaan (Vendor App): Local shopkeepers manage live stock, prices, opening hours, temporary closures, and incoming orders—at 0% platform commission.',
                    'Gaon Mitra (Runner App): Local delivery partners work inside their chosen 8 km service area with live GPS, turn-by-turn Google Maps navigation, and PIN-verified handovers.',
                    'Super Admin Oversight: Final approval of Aadhaar Secure QR–verified partners, fair dispute handling, refund auditing, and timely settlements.',
                  ],
          ),

          // 3. CATEGORIES
          _sectionCard(
            key: _sectionKeys['categories'],
            icon: Icons.category_outlined,
            badge: isHi ? 'अध्याय 3' : 'Chapter 3',
            title: isHi ? 'आप क्या-क्या मँगवा सकते हैं (12 मुख्य श्रेणियाँ)' : 'What You Can Order (All 12 Main Categories)',
            cardBg: cardBg,
            border: border,
            paragraphs: isHi
                ? [
                    'आसान खोज के लिए पूरा बाज़ार 12 साफ़ मुख्य श्रेणियों में व्यवस्थित है। उत्पाद आपके चुने हुए पते के 8 किमी दायरे की खुली दुकानों के अनुसार दिखते हैं—जहाँ कोई दुकानदार किसी श्रेणी में स्टॉक जोड़ता है, वह श्रेणी तुरंत वहाँ उपलब्ध हो जाती है।',
                  ]
                : [
                    'To make browsing effortless for every family member, the catalog is organized into 12 clear main categories. Availability dynamically reflects the live inventory of approved open stores within 8 km of your selected delivery pin.',
                  ],
            bullets: isHi
                ? [
                    'किराना व राशन (Grocery & Essentials): आटा, चावल, दाल, तेल, मसाले, चीनी, नमक, बिस्कुट, नमकीन और पैकेट स्नैक्स।',
                    'फल व सब्ज़ी (Fruits & Vegetables): रोज़ाना की ताज़ी स्थानीय सब्ज़ियाँ और मौसमी फल।',
                    'दूध व डेयरी (Dairy & Milk): दूध, दही, पनीर, मक्खन और शुद्ध घी।',
                    'भोजन व रेस्तरां (Food & Restaurants): ताज़ा बना खाना, नाश्ता, समोसे, चाय-स्नैक्स और स्थानीय व्यंजन।',
                    'कपड़े व जूते-चप्पल (Fashion & Footwear): पुरुष, महिला व बच्चों के कपड़े, चप्पल और जूते।',
                    'इलेक्ट्रॉनिक्स व बिजली (Electronics & Electricals): मोबाइल, टैबलेट, लैपटॉप, टीवी, चार्जर, केबल, बल्ब और वायरिंग सामान।',
                    'घरेलू उपकरण (Home Appliances): मिक्सर, पंखा, आयरन, हीटर और रोज़मर्रा के उपयोगी उपकरण।',
                    'ब्यूटी व पर्सनल केयर (Beauty & Personal Care): साबुन, शैंपू, तेल, टूथपेस्ट, फ़ेसवॉश और त्वचा की देखभाल।',
                    'घर व रसोई (Home & Kitchen): बर्तन, टिफ़िन, बोतल, डिब्बे और रसोई के सहायक सामान।',
                    'सफ़ाई व लॉन्ड्री (Cleaning & Laundry): डिटर्जेंट, बर्तन धोने का साबुन, फ़िनाइल और झाड़ू-पोंछा।',
                    'स्टेशनरी व स्कूल सामान (Stationery & School Supplies): कॉपी, पेन, पेंसिल, ज्योमेट्री बॉक्स और पढ़ाई की ज़रूरतें।',
                    'पूजा व धार्मिक सामग्री (Puja & Religious Items): अगरबत्ती, कपूर, दीया, रुई, रोली और त्यौहार का सामान।',
                  ]
                : [
                    'Grocery & Essentials: Chakki atta, rice, dals, cooking oils, spices, sugar, salt, biscuits, namkeen, and packaged snacks.',
                    'Fruits & Vegetables: Fresh daily farm produce and seasonal fruits.',
                    'Dairy & Milk: Milk packs, curd, paneer, butter, and ghee.',
                    'Food & Restaurants: Freshly prepared meals, snacks, sweets, and local kitchen dishes.',
                    'Fashion & Footwear: Everyday clothing, sarees, shirts, sandals, slippers, and shoes.',
                    'Electronics & Electricals: Mobiles, tablets, laptops, TVs, chargers, cables, LED bulbs, and electrical supplies.',
                    'Home Appliances: Mixers, fans, irons, kettles, and practical household appliances.',
                    'Beauty & Personal Care: Soaps, shampoos, hair oils, toothpaste, face wash, and grooming essentials.',
                    'Home & Kitchen: Bottles, lunch boxes, storage jars, utensils, and kitchen helpers.',
                    'Cleaning & Laundry: Detergents, dishwash bars/liquids, floor cleaners, and brushes.',
                    'Stationery & School Supplies: Notebooks, pens, pencils, art & exam essentials.',
                    'Puja & Religious Items: Incense sticks, camphor, diyas, cotton wicks, and festival needs.',
                  ],
          ),

          // 4. MAPS & 8 KM DELIVERY MODEL
          _sectionCard(
            key: _sectionKeys['delivery'],
            icon: Icons.location_on_outlined,
            badge: isHi ? 'अध्याय 4' : 'Chapter 4',
            title: isHi ? 'सटीक ग्रामीण लोकेशन, मैप और 8 किमी डिलीवरी' : 'Exact Rural Location, Google Maps & 8 km Delivery',
            cardBg: cardBg,
            border: border,
            paragraphs: isHi
                ? [
                    'गांवों में घर ढूँढना शहरों जैसा आसान नहीं होता क्योंकि वहाँ गली-मकान नंबर से अधिक गाँव, टोला, वार्ड, चौक, मंदिर या स्कूल की पहचान काम आती है। इसीलिए अपना गाँवबाज़ार केवल एक टेक्स्ट पते पर निर्भर नहीं रहता।',
                    'आप Google Maps पर सामान्य सड़क मैप और सैटेलाइट व्यू दोनों के बीच स्विच करके अपने घर की असली लोकेशन देख सकते हैं, अपने आसपास का कोई भी गाँव या 6 अंकों का पिन कोड खोज सकते हैं, या "Use My Current Location" दबाकर सीधे GPS पिन सेट कर सकते हैं।',
                    'हमारे सर्वर पर दूरी जाँचने के लिए दो स्तर काम करते हैं: तेज़ उपलब्धता जाँच के लिए 8.0 किमी त्रिज्या नियम, और लाइव डिलीवरी के दौरान Google Routes के ज़रिए असली सड़क मार्ग, दूरी, ETA और अनुमानित पहुँच समय (जैसे "Arriving in 12 mins · Est. 06:45 PM")।',
                  ]
                : [
                    'Finding a doorstep in rural India is different from finding an apartment tower in a metro city—landmarks like a mandir, school, chowk, tola, or general store matter just as much as a road name. That is why Apna GaonBazaar never relies on vague single-line text addresses.',
                    'You can switch freely between Google Maps Normal and Hybrid Satellite views to spot real rooftops and lanes, search villages across India or any 6-digit PIN code, or tap Use My Current Location to lock your exact GPS pin. Every field—Village, Tola/Ward, Landmark, Gram Panchayat, Post Office, Block, District, State, and PIN Code—remains fully editable.',
                    'Our backend combines a fast 8.0 km service-radius check with real road-route calculation (Google Compute Routes for two-wheelers) during live deliveries so your tracking map shows actual roads, ETA countdown, estimated IST arrival clock time, and a live moving rider marker once GPS updates arrive.',
                  ],
            bullets: isHi
                ? [
                    'डिलीवरी के समय दरवाज़े पर 4 अंकों का सुरक्षित पिन जांच कर ही ऑर्डर पूरा होता है।',
                    'चैट में एक टैप से लाइव लोकेशन कार्ड शेयर करने की सुविधा—ताकि डिलीवरी साथी को रास्ता बताने में आसानी हो।',
                    'अगर GPS सिग्नल पुराना हो जाए तो ऐप साफ़ सूचना देता है; कोई नकली चाल नहीं दिखाई जाती।',
                  ]
                : [
                    'Every delivery closes securely with a unique 4-digit doorstep verification PIN.',
                    'In-order Chat supports one-tap live location preview & sharing plus direct Call.',
                    'Stale GPS updates are clearly labelled—the app never fabricates fake rider movement.',
                  ],
          ),

          // 5. TRANSPARENT PRICING
          Container(
            key: _sectionKeys['pricing'],
            margin: const EdgeInsets.only(bottom: 14),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _sectionHeader(
                  Icons.receipt_long_outlined,
                  isHi ? 'अध्याय 5' : 'Chapter 5',
                  isHi ? 'पारदर्शी दाम और शुल्क तालिका' : 'Transparent Pricing & Delivery Fee Table',
                ),
                const SizedBox(height: 10),
                Text(
                  isHi
                      ? 'ऑर्डर देने से पहले चेकआउट पर आपको हर रुपये का साफ़ हिसाब दिखाई देता है। कोई छिपा हुआ शुल्क या त्यौहारी सर्ज चार्ज नहीं है:'
                      : 'Before you confirm any order, checkout shows every rupee itemized clearly. There are no hidden charges or surge multipliers:',
                  style: const TextStyle(fontSize: 13.5, height: 1.5),
                ),
                const SizedBox(height: 12),
                _feeRow(isHi ? 'प्लेटफ़ॉर्म शुल्क (हर ऑर्डर पर तय)' : 'Platform Fee (fixed per order)', '₹5.00', isDark),
                _feeRow(isHi ? 'दूरी 0–500 मी डिलीवरी शुल्क' : 'Delivery Fee (0–500 m)', '₹5.00', isDark),
                _feeRow(isHi ? 'दूरी 500 मी–1 किमी डिलीवरी शुल्क' : 'Delivery Fee (500 m–1 km)', '₹10.00', isDark),
                _feeRow(isHi ? 'दूरी 1–2 किमी डिलीवरी शुल्क' : 'Delivery Fee (1–2 km)', '₹15.00', isDark),
                _feeRow(isHi ? 'दूरी 2–4 किमी डिलीवरी शुल्क' : 'Delivery Fee (2–4 km)', '₹20.00', isDark),
                _feeRow(isHi ? 'दूरी 4–6 किमी डिलीवरी शुल्क' : 'Delivery Fee (4–6 km)', '₹25.00', isDark),
                _feeRow(isHi ? 'दूरी 6–8 किमी डिलीवरी शुल्क' : 'Delivery Fee (6–8 km)', '₹35.00', isDark),
                _feeRow(isHi ? 'ऑनलाइन भुगतान हैंडलिंग शुल्क' : 'Online Payment Handling Fee', isHi ? '₹0 (मुफ़्त)' : '₹0 (Free)', isDark),
                _feeRow(isHi ? 'COD शुल्क (केवल कैश ऑन डिलीवरी पर)' : 'COD Handling Fee (only for COD)', '₹10.00', isDark),
                _feeRow(isHi ? 'गाँव के दुकानदारों से कमीशन' : 'Commission on Village Shops', isHi ? '0%' : '0%', isDark),
                _feeRow(isHi ? 'लॉन्च ऑफर (सीमित समय)' : 'Grand Launch Offer (Limited-Time)', isHi ? '1st ₹99+ • ₹199+ (2km) • ₹299+ (3km)' : '1st ₹99+ • ₹199+ (2 km) • ₹299+ (3 km)', isDark),
              ],
            ),
          ),

          // 6. PAYMENTS
          _sectionCard(
            key: _sectionKeys['payments'],
            icon: Icons.account_balance_wallet_outlined,
            badge: isHi ? 'अध्याय 6' : 'Chapter 6',
            title: isHi ? 'सुरक्षित और लचीले भुगतान के तरीके' : 'Safe & Flexible Payments',
            cardBg: cardBg,
            border: border,
            paragraphs: isHi
                ? [
                    'चाहे आप डिजिटल भुगतान पसंद करें या घर पर नकद देना चाहें, अपना गाँवबाज़ार हर ग्राहक के लिए आसान विकल्प देता है। सभी ऑनलाइन भुगतान सुरक्षित Razorpay सत्यापन के साथ पूरे होते हैं।',
                  ]
                : [
                    'Whether you prefer instant UPI from your phone or paying cash at the doorstep, Apna GaonBazaar gives you dependable options backed by server-verified Razorpay checks.',
                  ],
            bullets: isHi
                ? [
                    'UPI: Google Pay, PhonePe, Paytm, BHIM, अन्य UPI ऐप और UPI ID द्वारा सीधा भुगतान। चयनित ऐप के अंदर ही "Pay ₹[amount]" बटन दिखता है।',
                    'क्रेडिट / डेबिट कार्ड: प्रमुख RuPay, Visa और Mastercard कार्ड से सुरक्षित भुगतान। हम कभी भी आपका पूरा कार्ड नंबर या CVV सेव नहीं करते।',
                    'नेट बैंकिंग और योग्य EMI: समर्थित बैंकों से नेट बैंकिंग और योग्य ऑर्डरों पर EMI विकल्प।',
                    'कैश ऑन डिलीवरी (COD): दरवाज़े पर सामान प्राप्त करते समय नकद भुगतान (₹10 हैंडलिंग शुल्क लागू)।',
                    'दोहरे ऑर्डर से सुरक्षा: UPI ऐप से वापस लौटने पर सर्वर उसी ट्रांज़ैक्शन की जाँच करता है ताकि गलती से दो बार पैसे न कटें।',
                  ]
                : [
                    'UPI: Direct app handoff for Google Pay, PhonePe, Paytm, BHIM, other UPI apps, or UPI ID—with Pay ₹[amount] placed clearly inside your selected row.',
                    'Credit & Debit Cards: Secure checkout via Razorpay without ever storing raw card numbers or CVVs on our servers.',
                    'Net Banking & Eligible EMI: Pay directly through supported banks or eligible installment options where active.',
                    'Cash on Delivery (COD): Pay cash comfortably at your doorstep (₹10.00 handling fee applies).',
                    'Duplicate-Order Protection: Returning from a UPI app always verifies the exact same payment intent before confirming or allowing retry.',
                  ],
          ),

          // 7. SMART FEATURES
          _sectionCard(
            key: _sectionKeys['features'],
            icon: Icons.mic_none_rounded,
            badge: isHi ? 'अध्याय 7' : 'Chapter 7',
            title: isHi ? 'बोलो AI और ग्रामीण भारत के लिए बने स्मार्ट फ़ीचर' : 'Bolo AI & Smart Rural-Friendly Features',
            cardBg: cardBg,
            border: border,
            paragraphs: isHi
                ? [
                    'हमने हर फ़ीचर इस सोच से बनाया है कि पहली बार स्मार्टफोन इस्तेमाल करने वाले ग्राहक से लेकर युवा परिवार तक सभी आसानी से खरीदारी कर सकें।',
                  ]
                : [
                    'Every feature is thoughtfully designed so first-time smartphone shoppers and experienced families alike can browse, ask, and order effortlessly.',
                  ],
            bullets: isHi
                ? [
                    'बोलो AI (Bolo AI): हिंदी, अंग्रेज़ी और हिंग्लिश में स्वाभाविक दो-तरफ़ा बातचीत। एक टैप में बात शुरू करें, सामान पूछें, दाम व पैक साइज जानें और पुष्टि करके कार्ट अपडेट करें।',
                    'होम वॉइस सर्च माइक: तुरंत सामान खोजने के लिए सर्च बार में एक अलग त्वरित माइक।',
                    'सरल और जाने-पहचाने नाम: कठिन अंग्रेज़ी शब्दों की जगह रोज़मर्रा के समझ आने वाले नाम जैसे धनिया, हल्दी पाउडर, जीरा, फूलगोभी, भिंडी और चक्की आटा—दोनों भाषाओं में।',
                    'मल्टी-स्टोर कार्ट: अलग-अलग दुकानों का सामान बिना हटाए एक ही कार्ट में साफ़ समूह के रूप में देखें।',
                    'द्विभाषी अनुभव व थीम: एक टैप में हिंदी ↔ अंग्रेज़ी और लाइट ↔ डार्क मोड बिना डेटा खोए।',
                    'ऑर्डर इतिहास व रिपीट ऑर्डर: एक टैप में "Buy Again", साफ़ रसीद (Receipt) और अलग-अलग फ़िल्टर (All / Active / Delivered / Cancelled)।',
                  ]
                : [
                    'Bolo AI Voice Companion: Natural two-way conversation in Hindi, English, and Hinglish—ask questions, check real nearby store prices/pack sizes, and manage your cart hands-free while final checkout always requires you.',
                    'Quick Home Voice Search: A separate fast microphone inside the Home search bar for instant product lookup.',
                    'Familiar Local Product Names: Everyday rural-friendly names like Dhania, Haldi Powder, Jeera, Phool Gobhi, Bhindi, and Chakki Atta—with searchable English synonyms.',
                    'Multi-Store Cart Grouping: Add items from multiple neighborhood shops without disruptive "Replace Cart" warnings.',
                    'Instant Bilingual & Theme Controls: Switch Hindi ↔ English and Light ↔ Dark themes anytime without losing your cart or address.',
                    'Orders, Receipts & Buy Again: Track Active, Delivered, and Cancelled orders cleanly with itemized receipts and quick reordering on delivered items.',
                  ],
          ),

          // 8. RETURNS & REFUNDS
          _sectionCard(
            key: _sectionKeys['returns'],
            icon: Icons.currency_exchange_outlined,
            badge: isHi ? 'अध्याय 8' : 'Chapter 8',
            title: isHi ? 'कैंसिलेशन, रिटर्न, वारंटी और 100% असली रिफंड' : 'Cancellations, Returns, Warranties & Genuine Refunds',
            cardBg: cardBg,
            border: border,
            paragraphs: isHi
                ? [
                    'आपका विश्वास ही हमारी सबसे बड़ी पूंजी है। इसलिए गलत, खराब या क्षतिग्रस्त सामान मिलने पर साफ़ और न्यायपूर्ण वापसी नीति लागू होती है।',
                  ]
                : [
                    'Your trust matters more than any single transaction. Clear, category-appropriate cancellation, return, exchange, and refund protections back every order.',
                  ],
            bullets: isHi
                ? [
                    '120 सेकंड (2 मिनट) मुफ़्त कैंसिलेशन: ऑर्डर देने के 2 मिनट के भीतर पैकिंग शुरू होने से पहले बिना किसी शुल्क या चेतावनी के रद्द करें।',
                    '3-चरणीय निष्पक्ष सुरक्षा: लगातार बिना वजह 120 सेकंड के बाद ऑर्डर रद्द करने पर ही चेतावनी लगती है; कोई नकद जुर्माना कभी नहीं काटा जाता और सफल डिलीवरी पर चेतावनी हट जाती है।',
                    'ताज़ा सामान (2 घंटे): खाना, सब्ज़ी, फल और दूध/डेयरी के लिए डिलीवरी के 2 घंटे में शिकायत—सही पाए जाने पर बिना रिवर्स पिकअप के रिफंड।',
                    'ब्यूटी व पर्सनल केयर (24 घंटे): सही स्थिति में डिलीवरी के 24 घंटे के भीतर।',
                    'फ़ैशन, जूते व इलेक्ट्रॉनिक्स (48 घंटे): कपड़े-जूते बदलने/वापस करने तथा मोबाइल, लैपटॉप, टीवी व उपकरणों में खराबी की सूचना 48 घंटे में—ब्रांड वारंटी और कानूनी अधिकारों के साथ।',
                    '₹0 कटौती रिफंड: मंज़ूर ऑनलाइन रिफंड सीधे आपके मूल UPI, कार्ड या बैंक स्रोत में बिना किसी गेटवे या कैंसिलेशन कटौती के वापस भेजा जाता है।',
                  ]
                : [
                    '120-Second Free Cancellation: Cancel penalty-free within 2 minutes of ordering before packing starts, with zero strike.',
                    'Fair 3-Strike Safeguard: Applies only to repeated post-120s unexcused cancellations (warning → COD disabled with online open → temporary review). Zero monetary fine is ever deducted, and strikes reset on successful delivery.',
                    'Perishables & Food (2-Hour Window): Fresh food, vegetables, fruits, and dairy qualify for refund without reverse pickup on verified spoilage or wrong items.',
                    'Beauty & Personal Care (24-Hour Window): Eligible complaints accepted within 24 hours of delivery.',
                    'Fashion, Footwear & Electronics (48-Hour Window): Exchanges/returns for fashion & footwear, and defect/damage reporting for mobiles, laptops, electronics & appliances—preserving manufacturer warranties and statutory rights.',
                    'Zero-Deduction Refunds: Approved online refunds return 100% of the eligible paid amount straight to your original UPI, card, or bank source with ₹0 fee deduction.',
                  ],
          ),

          // 9. SAFETY & PRIVACY
          _sectionCard(
            key: _sectionKeys['safety'],
            icon: Icons.verified_user_outlined,
            badge: isHi ? 'अध्याय 9' : 'Chapter 9',
            title: isHi ? 'सुरक्षा, सत्यापन और डेटा गोपनीयता (DPDP)' : 'Safety, Verification & DPDP Privacy Rights',
            cardBg: cardBg,
            border: border,
            paragraphs: isHi
                ? [
                    'हम आपकी पहचान, आपके पते और आपके भुगतान की सुरक्षा को सबसे ऊपर रखते हैं। हर साझेदार का डिजिटल सत्यापन अनिवार्य है और आपके डेटा पर हमेशा आपका अधिकार रहता है।',
                  ]
                : [
                    'Protecting your personal information, addresses, and payments is non-negotiable. Every marketplace partner passes strict digital identity checks, and you remain in control of your data.',
                  ],
            bullets: isHi
                ? [
                    'Aadhaar Secure QR सत्यापन: सभी दुकानदारों और डिलीवरी साथियों के लिए वास्तविक UIDAI डिजिटल हस्ताक्षर जाँच अनिवार्य है—कोई मैनुअल बाईपास नहीं।',
                    'OTP आधारित सुरक्षित लॉगिन: हर सत्र सुरक्षित टोकन और एन्क्रिप्टेड कनेक्शन (HTTPS) से चलता है।',
                    'भुगतान डेटा सुरक्षा: पूरा कार्ड नंबर या CVV कभी सेव नहीं होता; रिफंड के लिए जोड़े गए बैंक खाते मास्क्ड रूप में रहते हैं।',
                    'आपका डेटा, आपका नियंत्रण: प्राइवेसी केंद्र से डेटा कॉपी डाउनलोड, अनुमति बदलाव, अस्थायी खाता निष्क्रियता (Deactivate) और स्थायी खाता विलोपन (Delete) उपलब्ध।',
                    'GRV शिकायत ट्रैकिंग: हर औपचारिक शिकायत पर अलग ट्रैकिंग नंबर (48 घंटे में जवाब, 15 दिन में समाधान का लक्ष्य)।',
                  ]
                : [
                    'Mandatory Aadhaar Secure QR KYC: Every Vendor and Runner must pass cryptographic UIDAI digital-signature verification—no manual bypasses are permitted.',
                    'Secure OTP Sessions: Authenticated access with encrypted HTTPS transport and token protection.',
                    'Payment Privacy: Raw card numbers and CVVs are never stored; refund bank accounts remain masked.',
                    'Full DPDP Controls: Export your data, manage optional consents, temporarily deactivate (reversible via OTP), or permanently delete your account inside Privacy Center.',
                    'Tracked Grievance Desk: Every formal complaint generates a GRV reference ID (48-hour acknowledgement target, 15-day resolution target).',
                  ],
          ),

          // 10. LOCAL COMMUNITY IMPACT
          _sectionCard(
            key: _sectionKeys['impact'],
            icon: Icons.groups_outlined,
            badge: isHi ? 'अध्याय 10' : 'Chapter 10',
            title: isHi ? 'स्थानीय दुकानदारों और ग्रामीण युवाओं को समर्थन' : 'Our Promise to Local Shops & Village Youth',
            cardBg: cardBg,
            border: border,
            paragraphs: isHi
                ? [
                    'अपना गाँवबाज़ार केवल सामान पहुँचाने वाला ऐप नहीं है—यह ग्रामीण अर्थव्यवस्था को मज़बूत बनाने का एक सामुदायिक प्रयास है। जब आप यहाँ से ऑर्डर करते हैं, तो आपका पैसा आपके ही गाँव और पास के बाज़ार में घूमता है।',
                  ]
                : [
                    'Apna GaonBazaar is more than a delivery app—it is built to keep spending circulating inside rural communities. Every order helps a local family shop grow digitally and creates dependable earning opportunities close to home.',
                  ],
            bullets: isHi
                ? [
                    'दुकानदारों के लिए 0% कमीशन: कोई भारी मार्केटप्लेस कटौती नहीं—पूरी दुकान की बिक्री सीधे विक्रेता की कमाई।',
                    'T+2 (48 घंटे) पारदर्शी पेआउट: बिना देरी व साफ़ लेज़र हिसाब के साथ बैंक खाते या UPI में भुगतान।',
                    'डिलीवरी साथियों को 80% हिस्सा: ₹15→₹12, ₹20→₹16, ₹25→₹20, ₹35→₹28 तय डिलीवरी कमाई—साथ में डिस्पैच के बाद रद्द ऑर्डर व रिवर्स पिकअप मुआवज़ा।',
                    'न्यायपूर्ण दोष सुरक्षा: यदि किसी ऑर्डर में दुकानदार या डिलीवरी साथी की गलती नहीं है, तो उनकी मेहनत की कमाई सुरक्षित रहती है।',
                  ]
                : [
                    '0% Commission for Local Shops: Village shopkeepers keep their margins without steep marketplace commission cuts.',
                    'Clear T+2 (48-Hour) Payouts: Maturing earnings settle cleanly with a full itemized ledger.',
                    '80% Runner Delivery Share: Fixed tier earnings (₹12 / ₹16 / ₹20 / ₹28 per trip) plus post-dispatch cancellation and reverse-pickup trip compensation.',
                    'Fair Fault Protection: Completed partner earnings are protected when an issue is not caused by that partner.',
                  ],
          ),

          const SizedBox(height: 6),

          // 20 EXPANDABLE FAQS
          Container(
            key: _sectionKeys['faq'],
            margin: const EdgeInsets.only(bottom: 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  isHi ? 'अक्सर पूछे जाने वाले सवाल (20 FAQ)' : 'Frequently Asked Questions (20 FAQs)',
                  style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w900),
                ),
                Text(
                  '${_faqs.length}',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: muted),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: border),
            ),
            child: Column(
              children: [
                for (int i = 0; i < _faqs.length; i++) ...[
                  if (i > 0) Divider(height: 1, color: border),
                  ExpansionTile(
                    initiallyExpanded: i == 0,
                    tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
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
                          style: const TextStyle(fontSize: 13, height: 1.5),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),

          const SizedBox(height: 18),

          // CONTACT, POLICIES & LICENSES
          Container(
            key: _sectionKeys['contact'],
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _sectionHeader(
                  Icons.support_agent_outlined,
                  isHi ? 'संपर्क और सहायता' : 'Official Support & Legal',
                  isHi ? 'हम आपकी मदद के लिए उपलब्ध हैं' : 'We’re Here to Help',
                ),
                const SizedBox(height: 10),
                Text(
                  isHi
                      ? '• वेबसाइट: apnagaonbazaar.in\n• आधिकारिक सहायता व शिकायत ईमेल: contact@apnagaonbazaar.in\n• औपचारिक शिकायत लक्ष्य: 48 घंटे में जवाब • 15 दिन में समाधान\n• ऐप संस्करण: $_appVersion'
                      : '• Website: apnagaonbazaar.in\n• Official Support & Grievance Email: contact@apnagaonbazaar.in\n• Formal Grievance SLA: 48-hour acknowledgement • 15-day resolution\n• App Version: $_appVersion',
                  style: const TextStyle(fontSize: 13, height: 1.55),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(builder: (_) => const PoliciesScreen()),
                          );
                        },
                        icon: const Icon(Icons.description_outlined, size: 17),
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
                        icon: const Icon(Icons.headset_mic_outlined, size: 17),
                        label: Text(isHi ? 'सहायता केंद्र' : 'Help & Support'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(builder: (_) => const PrivacySecurityScreen()),
                          );
                        },
                        icon: const Icon(Icons.privacy_tip_outlined, size: 17),
                        label: Text(isHi ? 'प्राइवेसी केंद्र' : 'Privacy Center'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          showLicensePage(
                            context: context,
                            applicationName: isHi ? 'अपना गाँवबाज़ार' : 'Apna GaonBazaar',
                            applicationVersion: _appVersion,
                            applicationLegalese: '© 2026 Apna GaonBazaar (apnagaonbazaar.in)',
                          );
                        },
                        icon: const Icon(Icons.code_outlined, size: 17),
                        label: Text(isHi ? 'लाइसेंस' : 'Licenses'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),
          Center(
            child: Text(
              isHi
                  ? '© 2026 अपना गाँवबाज़ार • विश्वास के साथ गाँव से गाँव तक'
                  : '© 2026 Apna GaonBazaar • Connecting Villages With Trust',
              style: TextStyle(fontSize: 11.5, color: muted, fontWeight: FontWeight.w600),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _heroChip(String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.28)),
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: Colors.white,
        ),
      ),
    );
  }

  Widget _sectionHeader(IconData icon, String badge, String title) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: GBColors.primary.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, size: 20, color: GBColors.primary),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                badge.toUpperCase(),
                style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: GBColors.primary,
                  letterSpacing: 0.4,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                title,
                style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w900),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _feeRow(String label, String value, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
      margin: const EdgeInsets.only(bottom: 5),
      decoration: BoxDecoration(
        color: isDark ? Colors.white.withValues(alpha: 0.04) : const Color(0xFFF6FAF7),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: const TextStyle(fontSize: 12.8, fontWeight: FontWeight.w600)),
          ),
          Text(
            value,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w900,
              color: GBColors.primary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionCard({
    Key? key,
    required IconData icon,
    required String badge,
    required String title,
    required Color cardBg,
    required Color border,
    required List<String> paragraphs,
    required List<String> bullets,
  }) {
    return Container(
      key: key,
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionHeader(icon, badge, title),
          const SizedBox(height: 10),
          for (final p in paragraphs) ...[
            Text(p, style: const TextStyle(fontSize: 13.5, height: 1.54)),
            const SizedBox(height: 8),
          ],
          for (final b in bullets)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 2),
                    child: Icon(Icons.check_circle_outline, size: 15, color: GBColors.primary),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(b, style: const TextStyle(fontSize: 13, height: 1.46)),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
