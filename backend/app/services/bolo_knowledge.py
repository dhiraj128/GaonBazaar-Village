"""Grounded, retrieval-backed Apna GaonBazaar application knowledge base."""
import re
from typing import Any, Dict, List

from app.core.config import settings


def _build_knowledge_entries() -> List[Dict[str, Any]]:
    radius_km = int(settings.DEFAULT_DELIVERY_RADIUS_KM)
    base_fee = int(settings.BASE_DELIVERY_FEE)
    per_km = int(settings.PER_KM_DELIVERY_FEE)
    platform_fee = int(settings.PLATFORM_FEE)
    cancel_sec = int(settings.CUSTOMER_CANCEL_WINDOW_SECONDS)
    return [
        {
            "id": "overview",
            "title": "About Apna GaonBazaar",
            "keywords": {
                "gaonbazaar", "apna", "app", "what", "about", "purpose", "benefit", "benefits",
                "how", "works", "marketplace", "village", "rural", "kya", "hai", "kaise", "kaam",
            },
            "fact_en": (
                "Apna GaonBazaar is a rural hyperlocal marketplace connecting village and semi-urban customers "
                "with approved local neighborhood shops and verified delivery partners for groceries, vegetables, "
                "dairy, cooked food, fashion, footwear, electronics, appliances, and daily essentials."
            ),
            "fact_hi": (
                "अपना गाँवबाज़ार एक ग्रामीण लोकल मार्केटप्लेस है जो ग्राहकों को पास की मंज़ूर स्थानीय दुकानों "
                "और डिलीवरी पार्टनर से जोड़ता है, ताकि किराना, सब्ज़ी, दूध, खाना, कपड़े, जूते और इलेक्ट्रॉनिक्स आसानी से मिल सकें।"
            ),
        },
        {
            "id": "delivery_serviceability",
            "title": "Delivery Area & Charges",
            "keywords": {
                "delivery", "radius", "area", "km", "distance", "charge", "charges", "fee", "fees",
                "platform", "serviceable", "address", "location", "village", "panchayat", "kitna", "door", "charge",
            },
            "fact_en": (
                f"Stores typically deliver within a {radius_km} km radius (each store may have a configured radius). "
                f"Customer delivery fee starts at Rs {base_fee} plus Rs {per_km} per km beyond base distance when an address "
                f"is selected, plus a strict Rs {platform_fee} platform fee."
            ),
            "fact_hi": (
                f"दुकानें आमतौर पर {radius_km} किमी के दायरे में डिलीवरी करती हैं। पता चुनने पर डिलीवरी शुल्क "
                f"₹{base_fee} बेस शुल्क और उसके बाद ₹{per_km}/किमी के हिसाब से तय होता है, साथ में ₹{platform_fee} प्लेटफ़ॉर्म शुल्क लगता है।"
            ),
        },
        {
            "id": "categories",
            "title": "Product Categories",
            "keywords": {
                "category", "categories", "grocery", "vegetables", "fruits", "dairy", "milk", "food",
                "restaurant", "fashion", "footwear", "electronics", "appliances", "beauty", "kitchen",
                "cleaning", "stationery", "puja", "items", "saman", "kya", "milta",
            },
            "fact_en": (
                "Apna GaonBazaar offers 12 main categories: Grocery & Essentials, Fruits & Vegetables, "
                "Dairy & Milk, Food & Restaurants, Fashion & Footwear, Electronics & Electricals, "
                "Home Appliances, Beauty & Personal Care, Home & Kitchen, Cleaning & Laundry, "
                "Stationery & School Supplies, and Puja & Religious Items."
            ),
            "fact_hi": (
                "अपना गाँवबाज़ार में 12 मुख्य श्रेणियाँ हैं: किराना व ज़रूरी सामान, फल व सब्ज़ियाँ, दूध व डेयरी, "
                "भोजन व रेस्टोरेंट, फ़ैशन व जूते-चप्पल, इलेक्ट्रॉनिक्स व इलेक्ट्रिकल, होम अप्लायंसेज, ब्यूटी व पर्सनल केयर, "
                "घर व रसोई, सफाई व लॉन्ड्री, स्टेशनरी और पूजा सामग्री।"
            ),
        },
        {
            "id": "payments",
            "title": "Payment Methods",
            "keywords": {
                "pay", "payment", "upi", "gpay", "google pay", "phonepe", "paytm", "card", "debit",
                "credit", "netbanking", "net banking", "emi", "cod", "cash", "on delivery", "paisa",
            },
            "fact_en": (
                "Supported checkout payment options include UPI (Google Pay, PhonePe, Paytm, and other installed UPI apps), "
                "Credit / Debit Card, Net Banking, eligible EMI, and Cash on Delivery (COD). Customers always review and "
                "confirm checkout and payment themselves."
            ),
            "fact_hi": (
                "चेकआउट पर UPI (Google Pay, PhonePe, Paytm और अन्य UPI ऐप्स), क्रेडिट/डेबिट कार्ड, नेट बैंकिंग, "
                "पात्र EMI और कैश ऑन डिलीवरी (COD) उपलब्ध हैं। भुगतान और ऑर्डर कन्फर्म ग्राहक स्वयं करते हैं।"
            ),
        },
        {
            "id": "cancellations_returns_refunds",
            "title": "Cancellation, Returns & Refunds",
            "keywords": {
                "cancel", "cancellation", "120", "return", "returns", "exchange", "refund", "refunds",
                "policy", "policies", "window", "money back", "wapas", "radd",
            },
            "fact_en": (
                f"Customers get a strict {cancel_sec}-second (2-minute) zero-fee cancellation window right after placing an order. "
                "Returns and exchanges follow category-specific eligibility and inspection rules, and verified online refunds are "
                "processed back to the original payment method."
            ),
            "fact_hi": (
                f"ऑर्डर देने के तुरंत बाद {cancel_sec} सेकंड (2 मिनट) के भीतर बिना किसी शुल्क के ऑर्डर रद्द करने की सुविधा मिलती है। "
                "रिटर्न व एक्सचेंज श्रेणी के नियमों के अनुसार होते हैं और पात्र रिफंड मूल भुगतान माध्यम में वापस भेजे जाते हैं।"
            ),
        },
        {
            "id": "vendor_runner_apps",
            "title": "Vendor (Gaon Dukaan) & Delivery Partner (Gaon Mitra)",
            "keywords": {
                "vendor", "shopkeeper", "dukaan", "gaon dukaan", "seller", "partner", "runner", "delivery partner",
                "mitra", "gaon mitra", "join", "register", "onboarding", "aadhaar", "admin approval",
            },
            "fact_en": (
                "Local shopkeepers join via the Gaon Dukaan app and delivery partners join via the Gaon Mitra app. "
                "Both complete mandatory digital Aadhaar Secure QR KYC verification and go live after final Super Admin approval."
            ),
            "fact_hi": (
                "स्थानीय दुकानदार Gaon Dukaan ऐप से और डिलीवरी पार्टनर Gaon Mitra ऐप से जुड़ सकते हैं। "
                "दोनों के लिए आधार सिक्योर QR KYC सत्यापन और सुपर एडमिन की अंतिम स्वीकृति अनिवार्य है।"
            ),
        },
        {
            "id": "navigation_support",
            "title": "App Navigation & Customer Support",
            "keywords": {
                "navigate", "navigation", "home", "categories", "bolo", "cart", "account", "orders",
                "track", "tracking", "support", "help", "contact", "email", "chat", "pin", "otp", "madad",
            },
            "fact_en": (
                "Main tabs are Home, Categories, Bolo, Cart, and Account. Orders & live delivery tracking (with delivery PIN, "
                "map route, Chat, and Call) are in Account -> My Orders. For order, payment, or account help, open "
                "Account -> Help & Support -> Support Chat or write to contact@apnagaonbazaar.in."
            ),
            "fact_hi": (
                "ऐप में मुख्य टैब हैं: होम, श्रेणियाँ, बोलो, कार्ट और अकाउंट। लाइव ऑर्डर ट्रैकिंग, डिलीवरी PIN, चैट और कॉल "
                "अकाउंट -> मेरे ऑर्डर में मिलते हैं। किसी भी सहायता के लिए अकाउंट -> मदद और सहायता -> सपोर्ट चैट खोलें या contact@apnagaonbazaar.in पर लिखें।"
            ),
        },
    ]


def retrieve_gaonbazaar_knowledge(query: str, max_items: int = 3) -> List[Dict[str, Any]]:
    """Scores verified Apna GaonBazaar facts against the user's question without hardcoding dialogue scripts."""
    raw = (query or "").strip().lower()
    tokens = set(re.findall(r"[a-z0-9\u0900-\u097f]+", raw))
    entries = _build_knowledge_entries()
    if not tokens:
        return entries[:1]

    scored: List[tuple[int, Dict[str, Any]]] = []
    for entry in entries:
        score = 0
        kws = entry["keywords"]
        for tok in tokens:
            if tok in kws:
                score += 3
            elif any(tok in kw or kw in tok for kw in kws if len(tok) >= 3):
                score += 1
        title_low = entry["title"].lower()
        if any(tok in title_low for tok in tokens if len(tok) >= 3):
            score += 2
        if score > 0:
            scored.append((score, entry))

    scored.sort(key=lambda pair: pair[0], reverse=True)
    if not scored:
        return [entries[0], entries[6]]
    return [pair[1] for pair in scored[:max_items]]
