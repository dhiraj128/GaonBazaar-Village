import math
import re
from typing import Optional, Dict, Any, List

# Master Catalog dictionary for Village Hyperlocal shopping
ITEM_DICTIONARY = [
    {
        "id": "cat_atta",
        "name_en": "Chakki Atta",
        "name_hi": "चक्की आटा",
        "unit": "1 kg",
        "price": 38.0,
        "image_url": "/product-images/cat_atta.jpg",
        "keywords": ["atta", "aata", "chakki atta", "whole wheat flour", "aashirvaad", "gehu", "wheat", "flour", "आटा", "गेहूं", "चक्की आटा"]
    },
    {
        "id": "cat_mustard_oil",
        "name_en": "Kachhi Ghani Mustard Oil",
        "name_hi": "कच्ची घानी सरसों तेल",
        "unit": "1 L",
        "price": 145.0,
        "image_url": "/product-images/cat_mustard_oil.jpg",
        "keywords": ["mustard oil", "sarson tel", "sarson", "mustard", "oil", "tel", "सरसों तेल", "तेल", "सरसों का तेल"]
    },
    {
        "id": "cat_milk",
        "name_en": "Milk 1 L",
        "name_hi": "दूध 1 लीटर",
        "unit": "1 L",
        "price": 56.0,
        "image_url": "/product-images/cat_milk.jpg",
        "keywords": ["milk", "doodh", "dudh", "fresh milk", "taaza", "दूध", "ताज़ा दूध"]
    },
    {
        "id": "cat_sugar",
        "name_en": "Cheeni (Sugar)",
        "name_hi": "सफ़ेद चीनी",
        "unit": "1 kg",
        "price": 45.0,
        "image_url": "/product-images/cat_sugar.jpg",
        "keywords": ["sugar", "cheeni", "chini", "shakkar", "चीनी", "शक्कर"]
    },
    {
        "id": "cat_biscuits",
        "name_en": "Parle-G Glucose Biscuits",
        "name_hi": "पारले-जी ग्लूकोज बिस्कुट",
        "unit": "1 packet",
        "price": 25.0,
        "image_url": "/product-images/cat_biscuits.jpg",
        "keywords": ["parle-g", "parleg", "parle", "biscuit", "biscuits", "बिस्कुट", "बिस्कुट"]
    },
    {
        "id": "cat_detergent",
        "name_en": "Surf Excel Detergent Powder",
        "name_hi": "सर्फ एक्सेल डिटर्जेंट पाउडर",
        "unit": "1 kg",
        "price": 115.0,
        "image_url": "/product-images/cat_detergent.jpg",
        "keywords": ["surf excel", "surf", "detergent", "washing powder", "ghadi", "सर्फ", "सर्फ एक्सेल", "डिटर्जेंट"]
    },
    {
        "id": "cat_salt",
        "name_en": "Tata Salt",
        "name_hi": "टाटा नमक",
        "unit": "1 kg",
        "price": 28.0,
        "image_url": "/product-images/cat_salt.jpg",
        "keywords": ["tata salt", "salt", "namak", "टाटा नमक", "नमक"]
    },
    {
        "id": "cat_tea",
        "name_en": "Tata Tea Gold",
        "name_hi": "टाटा टी गोल्ड चायपत्ती",
        "unit": "250 g",
        "price": 110.0,
        "image_url": "/product-images/cat_tea.jpg",
        "keywords": ["tea", "chai", "chaipatti", "chai patti", "चाय", "चायपत्ती"]
    },
    {
        "id": "cat_rice",
        "name_en": "Sonam Rice",
        "name_hi": "सोनम चावल",
        "unit": "1 kg",
        "price": 54.0,
        "image_url": "/product-images/cat_rice.jpg",
        "keywords": ["rice", "chawal", "sonam rice", "चावल", "सोनम चावल"]
    },
    {
        "id": "cat_dal",
        "name_en": "Toor / Arhar Dal",
        "name_hi": "अरहर / तूर दाल",
        "unit": "1 kg",
        "price": 145.0,
        "image_url": "/product-images/cat_toor_dal.jpg",
        "keywords": ["dal", "arhar", "toor", "masoor", "moong", "दाल", "अरहर दाल"]
    },
    {
        "id": "cat_potato",
        "name_en": "Aloo",
        "name_hi": "आलू",
        "unit": "1 kg",
        "price": 24.0,
        "image_url": "/product-images/cat_potato.jpg",
        "keywords": ["potato", "potatoes", "aloo", "alu", "aalu", "आलू"]
    },
    {
        "id": "cat_onion",
        "name_en": "Pyaaz",
        "name_hi": "प्याज़",
        "unit": "1 kg",
        "price": 32.0,
        "image_url": "/product-images/cat_onion.jpg",
        "keywords": ["onion", "pyaz", "pyaaz", "प्याज़", "कांदा"]
    },
    {
        "id": "cat_tomato",
        "name_en": "Tamatar",
        "name_hi": "टमाटर",
        "unit": "1 kg",
        "price": 28.0,
        "image_url": "/product-images/cat_tomato.jpg",
        "keywords": ["tomato", "tamatar", "टमाटर"]
    },
    {
        "id": "cat_toor_dal",
        "name_en": "Arhar Dal",
        "name_hi": "अरहर दाल",
        "unit": "1 kg",
        "price": 135.0,
        "image_url": "/product-images/cat_toor_dal.jpg",
        "keywords": ["dal", "toor", "arhar", "दाल", "तूर दाल", "अरहर दाल"]
    },
    {
        "id": "cat_bath_soap",
        "name_en": "Dettol Original Bath Soap",
        "name_hi": "डेटॉल ओरिजिनल साबुन",
        "unit": "1 pack",
        "price": 125.0,
        "image_url": "/product-images/cat_bath_soap.jpg",
        "keywords": ["soap", "dettol", "bath soap", "साबुन", "डेटॉल"]
    },
    {
        "id": "cat_led_bulb",
        "name_en": "9W LED Bulb",
        "name_hi": "9 वाट एलईडी बल्ब",
        "unit": "1 piece",
        "price": 85.0,
        "image_url": "/product-images/cat_led_bulb.jpg",
        "keywords": ["bulb", "led", "light", "bijli", "बल्ब", "एलईडी"]
    },
    {
        "id": "cat_pooja_agarbatti",
        "name_en": "Chandan Agarbatti",
        "name_hi": "चंदन अगरबत्ती",
        "unit": "1 pack",
        "price": 20.0,
        "image_url": "/product-images/cat_pooja_agarbatti.jpg",
        "keywords": ["agarbatti", "dhoop", "incense", "अगरबत्ती", "धूप", "पूजा"]
    }
]

WORD_NUMBERS = {
    "ek": 1, "do": 2, "teen": 3, "char": 4, "paanch": 5, "panch": 5,
    "एक": 1, "दो": 2, "तीन": 3, "चार": 4, "पांच": 5,
    "one": 1, "two": 2, "three": 3, "four": 4, "five": 5
}

SUPPORT_REDIRECT_KEYWORDS = {
    "payment": [
        "payment failed", "payment fail", "payment issue", "payment status", "payment pending",
        "debited", "deducted", "paisa kat", "paise kat", "money cut", "refund", "failed payment",
        "भुगतान", "पेमेंट", "पैसा कट", "पैसे कट", "रिफंड", "रिफ़ंड", "वापस",
    ],
    "order": [
        "where is my order", "track order", "track my order", "order status", "mera order",
        "cancel order", "cancel my order", "order cancel", "late delivery", "delivery boy",
        "delivery partner", "runner", "missing item", "wrong item", "damaged item",
        "ऑर्डर कहाँ", "ऑर्डर स्थिति", "रद्द", "कब आएगा", "डिलीवरी बॉय", "राइडर",
    ],
    "checkout": [
        "place order", "place my order", "place an order", "confirm order", "confirm my order",
        "complete checkout", "checkout now", "start checkout", "proceed to checkout", "checkout karo",
        "order place", "order book", "order kar do", "order karo", "order de do", "order kara", "order kar da",
        "pay now", "start payment", "make payment", "complete payment",
        "pay via upi", "pay with upi", "pay by card", "payment karo", "payment kar do",
        "ऑर्डर बुक", "ऑर्डर कन्फर्म", "ऑर्डर करो", "ऑर्डर कर दो", "ऑर्डर दे दो", "ऑर्डर कर द",
        "ऑर्डर लगा दो", "ऑर्डर प्लेस", "पेमेंट करो", "पेमेंट कर दो", "चेकआउट करो", "भुगतान करो",
    ],
    "account": [
        "otp", "login", "sign in", "delete account", "change address", "edit address",
        "customer care", "support desk", "callback", "call back", "complaint", "shikayat",
        "लॉगिन", "ओटीपी", "पता बदल", "कस्टमर केयर", "शिकायत", "हेल्प", "सहायता",
    ],
}

GREETING_ONLY_PHRASES = {
    "hi", "hii", "hello", "hey", "helo", "namaste", "namaskar", "pranam",
    "good morning", "good afternoon", "good evening", "how are you", "how are you today",
    "how are you doing", "kaise ho", "kaise hain", "kya haal hai", "what can you do",
    "who are you", "what is your name", "kya kar sakte ho", "aap kaun ho", "thanks",
    "thank you", "ok", "okay", "theek hai", "shukriya", "dhanyawad", "suno", "suniye",
    "sunno", "sunna", "bolo", "suno na", "hey bolo", "hello bolo", "hi bolo",
    "i'm good", "im good", "i am good", "i'm fine", "im fine", "i am fine",
    "doing good", "doing well", "all good", "sab theek", "sab theek hai",
    "main theek hoon", "mai theek hu", "theek hoon", "thik hu", "badhiya", "badiya",
    "सुनो", "सुनिए", "सुनो ना", "बोलो", "नमस्ते", "नमस्कार", "हेलो", "हैलो",
    "हाय", "प्रणाम", "कैसे हो", "कैसे हैं", "क्या हाल है", "ठीक है", "मैं ठीक हूँ",
    "सब ठीक है", "बढ़िया", "धन्यवाद", "शुक्रिया", "आप कौन हैं", "क्या कर सकते हैं",
}

GENERAL_CHAT_PATTERNS = re.compile(
    r"\b(how are you|how r u|hows it going|how's it going|whats up|what's up|kaise ho|kaise hain|kya haal|"
    r"i'?m good|im good|i am good|i'?m fine|im fine|i am fine|doing (?:good|well|great)|all good|"
    r"main theek|mai theek|sab theek|theek hoon|thik hu|badhiya|badiya|"
    r"what can you do|who are you|your name|nice to meet|what time is it)\b|"
    r"कैसे हो|कैसे हैं|क्या हाल|मैं ठीक|सब ठीक|बढ़िया हूँ|क्या कर सकते|आप कौन",
    re.IGNORECASE,
)

GREETING_FILLER_WORDS = {
    "ji", "bhai", "bhaiya", "didi", "na", "sir", "madam", "haan", "हां", "हाँ", "जी",
}

NOISE_OR_FILLER_TOKENS = {
    "uh", "uhh", "um", "umm", "hmm", "hm", "mm", "mmm", "ah", "ahh", "er", "err",
    "oh", "ooh", "blah", "shh", "kuch nahi", "nothing", "wait", "ruko", "ek minute",
    "one second", "hold on", "just a second",
}


def is_noise_or_filler(lowered: str) -> bool:
    raw = re.sub(r"['’]", "", (lowered or "").lower())
    clean = re.sub(r"[^a-z0-9\u0900-\u097f\s]", " ", raw)
    clean = re.sub(r"\s+", " ", clean).strip()
    if len(clean) < 2:
        return True
    if clean in NOISE_OR_FILLER_TOKENS:
        return True
    words = clean.split()
    return len(words) <= 2 and all(w in NOISE_OR_FILLER_TOKENS for w in words)


def is_greeting_or_chat_only(lowered: str) -> bool:
    raw = re.sub(r"['’]", "", (lowered or "").lower())
    clean = re.sub(r"[^a-z0-9\u0900-\u097f\s]", " ", raw)
    clean = re.sub(r"\s+", " ", clean).strip()
    if not clean:
        return True
    if re.search(r"\b(tell me a joke|joke)\b", clean):
        return False
    if clean in GREETING_ONLY_PHRASES or GENERAL_CHAT_PATTERNS.search(clean):
        return True
    words = clean.split()
    return (
        len(words) <= 3
        and any(w in GREETING_ONLY_PHRASES for w in words)
        and all(w in GREETING_ONLY_PHRASES or w in GREETING_FILLER_WORDS for w in words)
    )


def is_voice_checkout_or_payment_attempt(lowered: str) -> bool:
    clean = (lowered or "").strip().lower()
    if not clean:
        return False
    if re.search(r"\bcheckout\b", clean):
        return True
    return any(kw in clean for kw in SUPPORT_REDIRECT_KEYWORDS["checkout"])


OFF_TOPIC_REFUSAL_HI = "माफ़ कीजिए, मैं सिर्फ Apna GaonBazaar से जुड़ी मदद कर सकता हूँ। बताइए, आज क्या ढूँढूँ?"
OFF_TOPIC_REFUSAL_EN = "Sorry, I can only help with Apna GaonBazaar. What can I look for today?"
OFF_TOPIC_REFUSAL_BHOJPURI = "माफ़ करब, हम खाली Apna GaonBazaar से जुड़ल मदद कर सकत बानी। बताईं, आज का देखीं?"

_UNSUPPORTED_FEATURE_PATTERN = re.compile(
    r"\b(?:promo\s*codes?|coupon\s*codes?|have a coupon|apply coupon|gift\s*cards?|gift\s*wrap(?:ping)?|"
    r"international\s*(?:shipping|delivery)|ship\s*(?:abroad|internationally|overseas)|overseas\s*delivery|"
    r"paypal|afterpay|klarna|loyalty\s*(?:points?|program)|reward\s*points?|referral\s*(?:bonus|program)|"
    r"price\s*match(?:ing)?|guest\s*checkout|wholesale\s*orders?|subscription\s*(?:service|plan)s?|"
    r"recurring\s*(?:order|subscription)s?)\b|"
    r"गिफ्ट\s*कार्ड|अंतर्राष्ट्रीय\s*(?:डिलीवरी|शिपिंग)|कूपन\s*कोड|प्रोमो\s*कोड|लॉयल्टी\s*पॉइंट|रेफरल\s*बोनस|गेस्ट\s*चेकआउट|पेपल",
    re.IGNORECASE,
)


def is_unsupported_feature_query(text: str) -> bool:
    """True for features explicitly not supported on Apna GaonBazaar (gift cards, PayPal, coupons, etc.)."""
    raw = (text or "").strip()
    if not raw:
        return False
    return bool(_UNSUPPORTED_FEATURE_PATTERN.search(raw))


def get_unsupported_feature_reply(lang: str) -> str:
    """Single-source-of-truth concise reply across EN, HI, Hinglish, and Bhojpuri."""
    if lang == "bhojpuri":
        return (
            "अपना गाँवबाज़ार में अभी gift card, promo code, PayPal, international delivery, loyalty point भा guest checkout नइखे। "
            "OTP login के बाद लाइव Grand Launch Offer Cart में देख सकत बानी।"
        )
    if lang == "hi":
        return (
            "अपना गाँवबाज़ार में अभी gift card, promo code, PayPal, international delivery, loyalty points या guest checkout उपलब्ध नहीं हैं। "
            "OTP login के बाद लाइव Grand Launch Offer Cart में देख सकते हैं।"
        )
    if lang == "hinglish":
        return (
            "Apna GaonBazaar mein abhi gift card, promo code, PayPal, international delivery, loyalty points ya guest checkout available nahi hai. "
            "OTP login ke baad live Grand Launch Offer seedhe Cart mein dikhta hai."
        )
    return (
        "Apna GaonBazaar doesn't currently support gift cards, promo codes, PayPal, international delivery, loyalty points, or guest checkout. "
        "Please sign in with SMS OTP and check live Grand Launch Offer eligibility in Cart."
    )

_ON_TOPIC_ALLOW_PATTERN = re.compile(
    r"\b(gaonbazaar|apna\s*gaon|gaon\s*dukaan|gaon\s*mitra|apnagaonbazaar|bolo|"
    r"cart|checkout|order|orders|delivery|deliver|rider|runner|vendor|dukaan|shop|store|"
    r"payment|upi|gpay|phonepe|paytm|card|netbanking|emi|cod|refund|return|exchange|cancel|"
    r"otp|login|privacy|account|support|grievance|policy|fee|charge|radius|km|category|categories|"
    r"grocery|groceries|vegetable|vegetables|fruit|fruits|dairy|milk|rice|chawal|atta|aata|dal|"
    r"onion|pyaaz|pyaz|potato|aloo|tomato|tamatar|bhindi|salt|namak|oil|tel|sugar|cheeni|soap|"
    r"shirt|t-shirt|tshirt|jeans|kurti|kurta|saree|sari|shoe|shoes|slipper|footwear|clothes|clothing|fashion|"
    r"phone|mobile|laptop|tv|speaker|inverter|bulb|charger|earbud|fridge|fan|iron|stationery|pooja|biscuit|snack)\b|"
    r"गाँवबाज़ार|गांवबाजार|गाँव\s*दुकान|गाँव\s*मित्र|बोलो|कार्ट|ऑर्डर|डिलीवरी|पेमेंट|भुगतान|रिफंड|वापस|कैंसिल|रद्द|"
    r"दुकान|किराना|सब्ज़ी|सब्जी|फल|दूध|चावल|आटा|दाल|प्याज|प्याज़|आलू|टमाटर|भिंडी|नमक|तेल|चीनी|साबुन|"
    r"शर्ट|साट|कुर्ती|कुर्ता|साड़ी|कपड़े|जूते|चप्पल|मोबाइल|लैपटॉप|बल्ब|पूजा|स्टेशनरी|राशन",
    re.IGNORECASE,
)

_OFF_TOPIC_PATTERN = re.compile(
    r"\b(weather|forecast|temperature|rain tomorrow|climate|"
    r"politics|election|elections|vote|modi|rahul|bjp|congress|rjd|jdu|president|prime minister|parliament|news|headline|breaking news|"
    r"cricket|ipl|football|fifa|world cup|match score|virat|dhoni|"
    r"python|javascript|java code|c\+\+|html code|css code|sql query|write (?:a )?code|write (?:a )?program|coding|debug|algorithm|homework|essay|poem|math problem|solve \d|"
    r"joke|tell me a joke|riddle|shayari|story|movie|movies|film|bollywood|hollywood|song|songs|music|netflix|youtube|instagram|facebook|whatsapp chat|"
    r"doctor|medical advice|symptom|prescription|fever medicine|lawyer|legal advice|court case|divorce|stock market|bitcoin|crypto|share price|"
    r"blinkit|zepto|swiggy|zomato|bigbasket|jiomart|instamart|meesho|amazon|flipkart|myntra)\b|"
    r"मौसम|बारिश|तापमान|चुनाव|राजनीति|प्रधानमंत्री|मोदी|नेता|समाचार|खबर|क्रिकेट|मैच|स्कोर|"
    r"कोड|कोडिंग|पायथन|प्रोग्राम|होमवर्क|निबंध|कविता|चुटकुला|जोक|शायरी|कहानी|फिल्म|मूवी|गाना|संगीत|"
    r"डॉक्टर|बीमारी|इलाज|वकील|कानून|शेयर बाजार|क्रिप्टो|बिटकॉइन|"
    r"ब्लिंकिट|ज़ेप्टो|जेप्टो|स्विगी|ज़ोमैटो|जोमैटो|अमेज़न|फ्लिपकार्ट|मीशो|बिगबास्केट|जियोमार्ट",
    re.IGNORECASE,
)


def is_off_topic_query(text: str) -> bool:
    """True for clearly off-topic questions outside Apna GaonBazaar (never blocks real shopping queries)."""
    raw = (text or "").strip()
    if not raw:
        return False
    low = raw.lower()
    if is_greeting_or_chat_only(low) and "joke" not in low:
        return False
    if not _OFF_TOPIC_PATTERN.search(low):
        return False
    # Allow explicit competitor comparison only if user says it isn't about shopping? No — prompt asks to refuse competitor/other-app questions.
    if re.search(r"\b(blinkit|zepto|swiggy|zomato|bigbasket|jiomart|instamart|meesho|amazon|flipkart|myntra)\b|ब्लिंकिट|ज़ेप्टो|जेप्टो|स्विगी|ज़ोमैटो|जोमैटो|अमेज़न|फ्लिपकार्ट|मीशो|बिगबास्केट|जियोमार्ट", low):
        return True
    # Allow genuine product queries that happen to contain ambiguous words (e.g. "mobile medicine box", "movie snacks")
    if re.search(r"\b(buy|price|order|cart|show|available|stock|under\s*₹?\d|kg|pack)\b|चाहिए|दिखा|दाम|स्टॉक", low) and _ON_TOPIC_ALLOW_PATTERN.search(low):
        return False
    return True


def is_support_or_out_of_scope_query(lowered: str) -> Optional[str]:
    """Returns category string if query belongs to Customer Support rather than Shopping Assistant."""
    clean = lowered.strip()
    if not clean:
        return None
    for category, kws in SUPPORT_REDIRECT_KEYWORDS.items():
        for kw in kws:
            if kw in ("otp", "login", "refund"):
                if re.search(rf"\b{re.escape(kw)}\b", clean):
                    return category
            elif kw in clean:
                return category
    return None


_BUDGET_PATTERN = re.compile(
    r"(under|below|less than|up to|upto|within|max|कम|नीचे|अंदर|तक)\s*(?:rs\.?|₹|रुपये|रुपए)?\s*(\d+(?:\.\d+)?)"
    r"|(?:₹\s*)?(\d+(?:\.\d+)?)\s*(?:rs\.?|rupees|rupaye|रुपये|रुपए)?\s*(?:के |से |ke |se )?(कम|नीचे|अंदर|तक|kam|neeche|andar|tak)",
    re.IGNORECASE,
)


def _extract_budget_limit(text: str) -> Optional[tuple[float, bool]]:
    low = (text or "").lower()
    match = _BUDGET_PATTERN.search(low)
    if not match:
        return None
    limit = float(match.group(2) or match.group(3))
    op = (match.group(1) or match.group(4) or "").strip()
    inclusive = op in {"up to", "upto", "within", "max", "तक", "tak", "अंदर", "andar"}
    return limit, inclusive


def _parse_measure(unit_text: Optional[str], fallback_qty: float = 1.0) -> tuple[str, float]:
    """Convert unit expression (e.g. '500 ml', '5 kg', '1.5 L') into (family, base_amount)."""
    raw = (unit_text or "").strip().lower()
    if not raw:
        return ("count", fallback_qty)

    num_match = re.search(r"(\d+(?:\.\d+)?)", raw)
    val = float(num_match.group(1)) if num_match else fallback_qty

    if re.search(r"\b(?:kg|kgs|kilo|kilos)\b|किलो", raw):
        return ("weight", val * 1000.0)
    if re.search(r"\b(?:gm|gms|gram|grams|g)\b|ग्राम", raw):
        return ("weight", val)
    if re.search(r"\b(?:l|ltr|ltrs|litre|litres|liter|liters)\b|लीटर", raw):
        return ("volume", val * 1000.0)
    if re.search(r"\b(?:ml|millilitre|milliliter)\b", raw):
        return ("volume", val)
    return ("count", val)


def _compute_pack_count(req_qty: float, req_unit: Optional[str], prod_unit: Optional[str]) -> int:
    """Compute exact pack quantity needed for a requested quantity+unit given SKU pack unit."""
    if not req_unit or req_unit in ("packet", "piece"):
        return max(1, int(math.ceil(req_qty)))

    req_family, req_base = _parse_measure(f"{req_qty} {req_unit}", fallback_qty=req_qty)
    pack_family, pack_base = _parse_measure(prod_unit, fallback_qty=1.0)
    if req_family == pack_family and req_family in ("weight", "volume") and pack_base > 0:
        ratio = req_base / pack_base
        if ratio <= 1.05:
            return 1
        return max(1, int(math.ceil(ratio - 1e-6)))
    return max(1, int(math.ceil(req_qty)))


def _extract_qty_and_unit(clause_lowered: str) -> tuple[float, Optional[str]]:
    clean_clause = _BUDGET_PATTERN.sub(" ", clause_lowered or "")
    quantity = 1.0
    digit_match = re.search(r"\b(\d+(?:\.\d+)?)\b", clean_clause)
    if digit_match:
        quantity = max(0.25, float(digit_match.group(1)))
    else:
        tokens = re.findall(r"[\w\u0900-\u097F]+", clean_clause)
        for token in tokens:
            if token in WORD_NUMBERS:
                quantity = float(WORD_NUMBERS[token])
                break

    requested_unit = None
    if re.search(r"(?:\b|\d)ml\b|millilit", clean_clause):
        requested_unit = "ml"
    elif re.search(r"(?:\b|\d)(?:litre|litres|liter|liters|ltr|l)\b|लीटर", clean_clause):
        requested_unit = "Litre"
    elif re.search(r"(?:\b|\d)(?:kilo|kilos|kg|kgs)\b|किलो", clean_clause):
        requested_unit = "kg"
    elif re.search(r"(?:\b|\d)(?:packet|packets|pkt|pkts|pack|packs)\b|पैकेट", clean_clause):
        requested_unit = "packet"
    elif re.search(r"(?:\b|\d)(?:gram|grams|gm|gms|g)\b|ग्राम", clean_clause):
        requested_unit = "g"
    elif re.search(r"(?:\b|\d)(?:piece|pieces|pc|pcs)\b|पीस", clean_clause):
        requested_unit = "piece"
    return quantity, requested_unit


_NOISE_WORDS = {
    "show", "me", "find", "search", "please", "pls", "kindly", "give", "want", "need",
    "under", "below", "less", "than", "within", "upto", "up", "to", "max",
    "rs", "rupee", "rupees", "inr", "price", "cost", "budget",
    "add", "remove", "delete", "put", "buy", "make", "change", "update", "set",
    "that", "it", "this", "these", "those", "one", "two", "three", "four", "five",
    "pack", "packs", "packet", "packets", "cart", "my", "the", "a", "an", "of",
    "for", "in", "on", "with", "into", "from", "and", "or", "available",
    "isko", "isse", "usko", "usse", "kar", "karo", "do", "de", "dijiye",
    "dikhao", "dikha", "batao", "khojo", "dhundo", "chahiye", "hata", "hatao", "hataiye",
    "mujhe", "mere", "liye", "ek", "tak", "andar", "ke", "mein", "me",
    "दिखाओ", "चाहिए", "हटाओ", "हटा", "करो", "कर", "दो", "डाल", "डालो", "जोड़", "जोड़ो",
    "इसे", "इसको", "उसे", "उसको", "एक", "तक", "अंदर", "के", "में", "से", "को",
    "first", "1st", "second", "2nd", "third", "3rd", "fourth", "4th", "last",
    "pehla", "pehli", "doosra", "dusra", "doosri", "dusri", "teesra", "tisra",
    "chautha", "aakhri", "पहला", "पहली", "दूसरा", "दूसरी", "तीसरा", "तीसरी", "चौथा", "आखिरी",
}
_UNIT_NOISE_WORDS = {
    "kg", "kgs", "kilo", "kilos", "g", "gm", "gms", "gram", "grams",
    "l", "lt", "ltr", "ltrs", "litre", "litres", "liter", "liters",
    "ml", "pc", "pcs", "piece", "pieces", "unit", "units", "dozen",
}


def _extract_ordinal_index(text: str) -> Optional[int]:
    low = (text or "").lower()
    if re.search(r"\b(first|1st|pehla|pehli)\b|पहला|पहली", low):
        return 0
    if re.search(r"\b(second|2nd|doosra|dusra|doosri|dusri)\b|दूसरा|दूसरी", low):
        return 1
    if re.search(r"\b(third|3rd|teesra|tisra|teesri)\b|तीसरा|तीसरी", low):
        return 2
    if re.search(r"\b(fourth|4th|chautha|chauthi)\b|चौथा|चौथी", low):
        return 3
    if re.search(r"\b(last|aakhri|akhri)\b|आखिरी", low):
        return -1
    return None


def _strip_search_noise(text: str) -> str:
    cleaned = _BUDGET_PATTERN.sub(" ", (text or "").lower())
    cleaned = re.sub(r"\b(?:daal|dal)\s+(?:do|de|dijiye)\b", " ", cleaned)
    tokens = re.findall(r"[\w\u0900-\u097F]+", cleaned)
    kept = [
        tok for tok in tokens
        if tok not in _NOISE_WORDS
        and tok not in _UNIT_NOISE_WORDS
        and not tok.isdigit()
        and len(tok) >= 2
    ]
    return " ".join(kept)


def _word_token_matches(tok: str, token_set: set[str]) -> bool:
    if tok in token_set:
        return True
    if tok.endswith("o") and f"{tok}es" in token_set:
        return True
    if f"{tok}s" in token_set:
        return True
    if tok.endswith("s") and len(tok) > 3 and tok[:-1] in token_set:
        return True
    return False


def _rank_products_for_clause(
    clause_lowered: str,
    requested_qty: float,
    requested_unit: Optional[str],
    items_to_search: List[Dict[str, Any]],
) -> List[tuple[int, Dict[str, Any]]]:
    from app.services.catalog_service import _expand_query_tokens

    clean_clause = _strip_search_noise(clause_lowered)
    if not clean_clause:
        return []

    clean_tokens = set(re.findall(r"[\w\u0900-\u097F]+", clean_clause))
    expanded_query = set(_expand_query_tokens(clean_clause)) - _NOISE_WORDS - _UNIT_NOISE_WORDS
    query_tokens = clean_tokens | expanded_query
    ranked: List[tuple[int, Dict[str, Any]]] = []

    for item in items_to_search:
        keywords = item.get("keywords", [])
        name_en = (item.get("name_en") or "").strip().lower()
        name_hi = (item.get("name_hi") or "").strip().lower()
        brand = (item.get("brand") or "").strip().lower()

        primary_tokens = {
            tok for tok in re.findall(r"[\w\u0900-\u097F]+", f"{name_en} {name_hi}")
            if len(tok) >= 2 and tok not in _NOISE_WORDS and tok not in _UNIT_NOISE_WORDS and not tok.isdigit()
        }
        brand_tokens = {
            tok for tok in re.findall(r"[\w\u0900-\u097F]+", brand)
            if len(tok) >= 2 and tok not in _NOISE_WORDS and not tok.isdigit()
        }

        item_best = 0
        # Full name phrase match
        for full_name in (name_en, name_hi):
            if full_name and len(full_name) >= 3 and re.search(rf"(?<!\w){re.escape(full_name)}(?!\w)", clean_clause):
                item_best = max(item_best, 44 + len(full_name))

        # Word-level matches in product name (en/hi) take strong priority over secondary tags
        exact_primary_score = 0
        exact_primary_hits = 0
        expanded_primary_score = 0
        for tok in primary_tokens:
            if _word_token_matches(tok, clean_tokens):
                exact_primary_hits += 1
                exact_primary_score += 28 + len(tok)
            elif tok in expanded_query:
                expanded_primary_score = max(expanded_primary_score, 22 + len(tok))
        if exact_primary_hits > 0:
            item_best = max(item_best, exact_primary_score + (exact_primary_hits - 1) * 6)
        if expanded_primary_score > 0:
            item_best = max(item_best, expanded_primary_score)

        # Brand token match
        for btok in brand_tokens:
            if _word_token_matches(btok, clean_tokens):
                item_best = max(item_best, 16 + len(btok))

        # Explicit keywords/aliases fallback using whole-word boundaries only (never category/subcategory substrings)
        for kw in keywords:
            kw_clean = str(kw).strip().lower()
            if not kw_clean or kw_clean in _NOISE_WORDS or kw_clean in _UNIT_NOISE_WORDS or kw_clean.isdigit():
                continue
            if " " in kw_clean:
                if len(kw_clean) >= 4 and re.search(rf"(?<!\w){re.escape(kw_clean)}(?!\w)", clean_clause):
                    item_best = max(item_best, 18 + min(len(kw_clean), 20))
            elif len(kw_clean) >= 3:
                if _word_token_matches(kw_clean, clean_tokens):
                    item_best = max(item_best, 12 + len(kw_clean))
                elif kw_clean in expanded_query:
                    item_best = max(item_best, 10 + len(kw_clean))

        if item_best > 0:
            unit_str = (item.get("unit") or "").lower()
            if requested_unit:
                req_low = requested_unit.lower()
                req_fam, req_base = _parse_measure(f"{requested_qty} {requested_unit}", fallback_qty=requested_qty)
                pack_fam, pack_base = _parse_measure(unit_str, fallback_qty=1.0)
                if req_fam == pack_fam and pack_base > 0:
                    if abs(req_base - pack_base) < 1e-3:
                        item_best += 14
                    elif req_base > pack_base and abs((req_base / pack_base) - round(req_base / pack_base)) < 1e-3:
                        item_best += 10
                    else:
                        item_best += 6
                elif req_low in unit_str:
                    item_best += 6
            if item.get("in_stock", True) and int(item.get("stock_quantity") or 1) > 0:
                item_best += 3
            ranked.append((item_best, item))

    ranked.sort(key=lambda pair: (pair[0], -float(pair[1].get("price") or 0.0)), reverse=True)
    return ranked


def _serialize_matched(item: Dict[str, Any]) -> Dict[str, Any]:
    return {
        "id": item.get("id"),
        "name_en": item.get("name_en"),
        "name_hi": item.get("name_hi"),
        "unit": item.get("unit", ""),
        "price": item.get("price", 0.0),
        "image_url": item.get("image_url"),
        "store_id": item.get("store_id"),
        "store_name": item.get("store_name"),
        "in_stock": item.get("in_stock", True),
        "stock_quantity": item.get("stock_quantity", 0),
    }


def parse_ai_shopping_query(
    query: str,
    store_products: Optional[List[Dict[str, Any]]] = None,
    history: Optional[List[Dict[str, Any]]] = None,
    cart_items: Optional[List[Dict[str, Any]]] = None,
) -> Dict[str, Any]:
    """
    Parses speech or text shopping input in Hindi, English, or Hinglish.
    Supports conversational greetings, multi-turn item/pack/budget context,
    quantity updates, cart removal, multi-item voice commands, ambiguity
    clarification, and strict separation from checkout/payment/support queries.
    """
    raw_text = query.strip()
    lowered = raw_text.lower()

    # 0. Strict separation: never place orders or start payment via voice/assistant,
    # and redirect support queries to Help & Support.
    if is_voice_checkout_or_payment_attempt(lowered):
        return {
            "intent": "CANNOT_PLACE_ORDER",
            "query": raw_text,
            "quantity": 0,
            "matched_product": None,
            "items": [],
            "candidate_products": [],
            "unavailable_items": [],
            "reply_hi": "मैं ऑर्डर नहीं दे सकता।",
            "reply_en": "I can’t place an order.",
            "confidence": 0.99,
        }

    support_cat = is_support_or_out_of_scope_query(lowered)
    if support_cat:
        return {
            "intent": "REDIRECT_SUPPORT",
            "query": raw_text,
            "quantity": 0,
            "matched_product": None,
            "items": [],
            "candidate_products": [],
            "unavailable_items": [],
            "reply_hi": "मैं आपका शॉपिंग साथी हूँ — सिर्फ़ सामान ढूँढने और कार्ट में डालने में मदद कर सकता हूँ। ऑर्डर, पेमेंट, रिफंड, लॉगिन या दूसरी मदद के लिए अकाउंट → मदद और सहायता → सपोर्ट चैट पर जाएं।",
            "reply_en": "I am your Smart Shopping Assistant and only help with finding products and adding items to your cart. For orders, payments, refunds, login, address, or support help, please go to Account → Help & Support → Support Chat.",
            "confidence": 0.98,
        }

    # 0b. Pure greetings must get a warm conversational reply without product search
    if is_greeting_or_chat_only(lowered):
        is_attention_call = any(w in lowered for w in ("suno", "suniye", "sunno", "bolo", "सुनो", "सुनिए", "बोलो"))
        return {
            "intent": "GENERAL_HELP",
            "query": raw_text,
            "quantity": 0,
            "matched_product": None,
            "items": [],
            "candidate_products": [],
            "unavailable_items": [],
            "reply_hi": "हाँ, बोलिए! बताइए आज आपको कौन-सा सामान चाहिए?" if is_attention_call else "नमस्ते! मैं अपना गाँवबाज़ार शॉपिंग सहायक हूँ। बताइए, आज आपको कौन-सा सामान देखना या कार्ट में जोड़ना है?",
            "reply_en": "Yes, I'm listening! What can I help you find today?" if is_attention_call else "Hello! How can I help you shop today? Ask me to find items, check prices, or update your cart.",
            "confidence": 0.98,
        }

    # 1. Cart View / Clear Intent (only if not an add/remove item command)
    is_add_cmd = bool(re.search(r"\b(add|daal|dal do|daal do|put|buy)\b|जोड़|डाल", lowered))
    is_update_qty = bool(
        re.search(
            r"\b(make it|change(?: quantity)?(?: to)?|update(?: quantity)?(?: to)?|set(?: quantity)?(?: to)?)\b|"
            r"\bkar do\b|\bkaro\b.*?\bpack\b|कर दो|पैकेट कर",
            lowered,
        )
    )
    is_remove = any(k in lowered for k in [
        "remove", "delete", "hata do", "hatao", "hataiye", "कम करो", "हटा दो", "हटाओ", "हटा दीजिए"
    ])
    is_add_or_remove = is_add_cmd or is_remove or is_update_qty or any(k in lowered for k in ["chahiye", "चाहिए"])
    if any(k in lowered for k in ["clear cart", "empty cart", "cart khali", "कार्ट खाली"]):
        return {
            "intent": "CLEAR_CART",
            "query": raw_text,
            "quantity": 0,
            "matched_product": None,
            "items": [],
            "reply_hi": "आपका कार्ट खाली कर दिया गया है।",
            "reply_en": "Your cart has been cleared.",
            "confidence": 0.96,
        }
    if not is_add_or_remove and any(k in lowered for k in ["cart dikhao", "show cart", "show my cart", "view cart", "mera cart", "my cart", "open cart", "in my cart", "कार्ट दिखाओ", "कार्ट खोलो", "कार्ट देखें"]):
        return {
            "intent": "SHOW_CART",
            "query": raw_text,
            "quantity": 0,
            "matched_product": None,
            "items": [],
            "reply_hi": "यह रहा आपका शॉपिंग कार्ट और कुल बिल।",
            "reply_en": "Here is your shopping cart.",
            "confidence": 0.98,
        }

    # 2. Search / Pronoun / Multi-turn Context Resolution
    is_search_intent = any(k in lowered for k in ["search", "khojo", "dhundo", "find", "available", "show", "सर्च करो", "खोजो", "ढूंढो", "dikhao", "दिखाओ"])

    if store_products is not None and len(store_products) == 0:
        return {
            "intent": "UNAVAILABLE_ITEM",
            "query": raw_text,
            "quantity": 0,
            "matched_product": None,
            "items": [],
            "candidate_products": [],
            "unavailable_items": [raw_text],
            "reply_hi": "पास की दुकानों में अभी कोई सामान स्टॉक में नहीं मिला। कृपया अपना पता जाँचें या थोड़ी देर बाद देखें।",
            "reply_en": "No stocked products were found at approved nearby stores right now.",
            "confidence": 0.90,
        }

    items_to_search = store_products if store_products is not None else ITEM_DICTIONARY
    budget = _extract_budget_limit(raw_text)
    hist_list = list(history or [])
    cart_list = list(cart_items or [])

    # Handle explicit quantity update ("Make it one pack", "Change rice to 2")
    if is_update_qty and not is_remove:
        req_qty, req_unit = _extract_qty_and_unit(lowered)
        target_qty = max(1, int(round(req_qty)))
        cleaned_target = re.sub(
            r"\b(make|it|that|this|change|update|set|quantity|to|pack|packs|packet|packets|kar|do|ek|one|two|three|four|five|\d+(?:\.\d+)?)\b|एक|दो|तीन|कर",
            " ",
            lowered,
        ).strip()
        resolved_cart_entry = None
        if not cleaned_target and len(cart_list) == 1:
            resolved_cart_entry = cart_list[0]
        elif cleaned_target:
            for c in cart_list:
                cname = str(c.get("name") or c.get("name_en") or "").lower()
                if cleaned_target in cname or any(tok in cname for tok in cleaned_target.split() if len(tok) >= 2):
                    resolved_cart_entry = c
                    break
        elif len(cart_list) > 1:
            names = ", ".join(str(c.get("name") or c.get("name_en") or "") for c in cart_list[:3])
            return {
                "intent": "NEEDS_CLARIFICATION",
                "query": raw_text,
                "quantity": target_qty,
                "matched_product": None,
                "items": [],
                "candidate_products": [],
                "unavailable_items": [],
                "reply_hi": f"आपके कार्ट में कई सामान हैं ({names})। किस सामान की मात्रा {target_qty} करनी है?",
                "reply_en": f"You have multiple items in your cart ({names}). Which item should I change to {target_qty}?",
                "confidence": 0.90,
            }
        if resolved_cart_entry:
            pid = str(resolved_cart_entry.get("product_id") or resolved_cart_entry.get("id") or "")
            matched = next((p for p in items_to_search if str(p.get("id")) == pid), None)
            if not matched:
                matched = {
                    "id": pid,
                    "name_en": resolved_cart_entry.get("name_en") or resolved_cart_entry.get("name") or "Item",
                    "name_hi": resolved_cart_entry.get("name_hi") or resolved_cart_entry.get("name") or "सामान",
                    "unit": resolved_cart_entry.get("unit") or "1 pack",
                    "price": float(resolved_cart_entry.get("price") or 0.0),
                    "image_url": resolved_cart_entry.get("image_url") or "",
                    "store_id": resolved_cart_entry.get("store_id"),
                    "store_name": resolved_cart_entry.get("store_name"),
                    "in_stock": True,
                    "stock_quantity": int(resolved_cart_entry.get("stock_quantity") or max(10, target_qty)),
                }
            ser = _serialize_matched(matched)
            return {
                "intent": "UPDATE_QUANTITY",
                "query": raw_text,
                "quantity": target_qty,
                "matched_product": ser,
                "items": [{"product": ser, "quantity": target_qty}],
                "candidate_products": [],
                "unavailable_items": [],
                "reply_hi": f"{ser['name_hi']} की मात्रा {target_qty} कर दी गई है।",
                "reply_en": f"Updated {ser['name_en']} quantity to {target_qty}.",
                "confidence": 0.95,
            }
        # Fallback if cart empty: ask or search item
        if not cart_list and not cleaned_target:
            return {
                "intent": "NEEDS_CLARIFICATION",
                "query": raw_text,
                "quantity": 0,
                "matched_product": None,
                "items": [],
                "candidate_products": [],
                "unavailable_items": [],
                "reply_hi": "आपका कार्ट अभी खाली है। पहले कौन-सा सामान जोड़ना है?",
                "reply_en": "Your cart is currently empty. Which product would you like to add?",
                "confidence": 0.90,
            }

    # Empty cart guard for remove commands when caller supplies cart state
    if is_remove and cart_items is not None and len(cart_list) == 0:
        return {
            "intent": "NEEDS_CLARIFICATION",
            "query": raw_text,
            "quantity": 0,
            "matched_product": None,
            "items": [],
            "candidate_products": [],
            "unavailable_items": [],
            "reply_hi": "आपका कार्ट अभी खाली है, हटाने के लिए कोई सामान नहीं है।",
            "reply_en": "Your cart is currently empty, so there is nothing to remove.",
            "confidence": 0.90,
        }

    # Resolve pronouns ("Add that", "Remove it"), ordinals ("Add the first one"), or standalone budget follow-up ("Under ₹100") from context
    ordinal_idx = _extract_ordinal_index(lowered)
    ordinal_selected_item: Optional[Dict[str, Any]] = None
    has_pronoun_ref = bool(
        re.search(r"\b(that|it|this|these|those|isko|isse|usko|usse)\b|इसे|इसको|उसे|उसको", lowered)
    ) or (ordinal_idx is not None)
    if not budget and has_pronoun_ref and is_add_cmd:
        for prev in reversed(hist_list):
            b = _extract_budget_limit(str(prev.get("text") or ""))
            if b:
                budget = b
                break

    effective_query = raw_text
    inherited_qty_unit: Optional[str] = None
    has_explicit_product_match = bool(_rank_products_for_clause(lowered, 1.0, None, items_to_search))
    if (budget and not has_explicit_product_match) or (has_pronoun_ref and not has_explicit_product_match):
        if is_remove and len(cart_list) == 1:
            cname = str(cart_list[0].get("name_en") or cart_list[0].get("name") or "")
            if cname:
                effective_query = cname
        elif is_remove and len(cart_list) > 1:
            if ordinal_idx is not None:
                c_idx = (len(cart_list) - 1) if ordinal_idx < 0 else min(ordinal_idx, len(cart_list) - 1)
                cname = str(cart_list[c_idx].get("name_en") or cart_list[c_idx].get("name") or "")
                if cname:
                    effective_query = cname
            else:
                names = ", ".join(str(c.get("name") or c.get("name_en") or "") for c in cart_list[:3])
                return {
                    "intent": "NEEDS_CLARIFICATION",
                    "query": raw_text,
                    "quantity": 0,
                    "matched_product": None,
                    "items": [],
                    "candidate_products": [],
                    "unavailable_items": [],
                    "reply_hi": f"आपके कार्ट में कई सामान हैं ({names})। किसे हटाना है?",
                    "reply_en": f"You have multiple items in your cart ({names}). Which one should I remove?",
                    "confidence": 0.90,
                }
        else:
            ordered_hist = sorted(
                reversed(hist_list),
                key=lambda h: 0 if h.get("role") == "user" else 1,
            )
            for prev in ordered_hist:
                ptxt = str(prev.get("text") or "").strip()
                if not ptxt:
                    continue
                if prev.get("role") == "user" and is_greeting_or_chat_only(ptxt.lower()):
                    continue
                pq, pu = _extract_qty_and_unit(ptxt.lower())
                prev_ranked = _rank_products_for_clause(ptxt.lower(), pq, pu, items_to_search)
                if prev_ranked and budget is not None:
                    lim, is_inc = budget
                    within = [
                        (sc, it)
                        for sc, it in prev_ranked
                        if (
                            (float(it.get("price") or 0.0) * _compute_pack_count(pq, pu, it.get("unit")) <= lim)
                            if is_inc
                            else (float(it.get("price") or 0.0) * _compute_pack_count(pq, pu, it.get("unit")) < lim)
                        )
                    ]
                    if within:
                        prev_ranked = within
                if prev_ranked:
                    if pu:
                        inherited_qty_unit = f"{int(pq) if pq == int(pq) else pq} {pu}"
                    pick_idx = 0
                    if ordinal_idx is not None:
                        pick_idx = (len(prev_ranked) - 1) if ordinal_idx < 0 else min(ordinal_idx, len(prev_ranked) - 1)
                        ordinal_selected_item = prev_ranked[pick_idx][1]
                    effective_query = f"{prev_ranked[pick_idx][1].get('name_en', ptxt)}"
                    if inherited_qty_unit and not _extract_qty_and_unit(lowered)[1]:
                        effective_query = f"{inherited_qty_unit} {effective_query}"
                    break
            # Inherit pack/unit from an earlier user search turn if recent product turn omitted unit
            if not inherited_qty_unit:
                for prev in reversed(hist_list):
                    if prev.get("role") == "user":
                        ptxt = str(prev.get("text") or "").strip()
                        pq, pu = _extract_qty_and_unit(ptxt.lower())
                        if pu and _rank_products_for_clause(ptxt.lower(), pq, pu, items_to_search):
                            inherited_qty_unit = f"{int(pq) if pq == int(pq) else pq} {pu}"
                            if not _extract_qty_and_unit(lowered)[1]:
                                effective_query = f"{inherited_qty_unit} {effective_query}"
                            break

    # Check if explicit add/remove had no product target and no context
    stripped_target = _strip_search_noise(lowered).strip()
    ambiguous_pronouns = {"it", "that", "this", "one", "them", "item", "product", "use", "ise", "isko", "usko", "ye", "wo", "इसे", "उसे", "वो", "यह"}
    if (
        (is_add_cmd or is_remove)
        and effective_query == raw_text
        and not has_explicit_product_match
        and (not stripped_target or stripped_target in ambiguous_pronouns)
    ):
        return {
            "intent": "NEEDS_CLARIFICATION",
            "query": raw_text,
            "quantity": 0,
            "matched_product": None,
            "items": [],
            "candidate_products": [],
            "unavailable_items": [],
            "reply_hi": "कृपया बताएं कि आप किस सामान को कार्ट में जोड़ना या हटाना चाहते हैं?",
            "reply_en": "Which item would you like me to add or remove?",
            "confidence": 0.90,
        }

    # 3. Split multi-item conjunctions ("Add 1L milk and 2 packets of biscuits", "do kilo chawal aur ek litre tel")
    clauses = [
        c.strip()
        for c in re.split(r"\s*(?:\band\b|\baur\b|\bplus\b|\btatha\b|और|तथा|,|;|\+)\s*", effective_query, flags=re.IGNORECASE)
        if c and c.strip()
    ]
    if not clauses:
        clauses = [effective_query]

    resolved_items: List[Dict[str, Any]] = []
    unavailable_clauses: List[str] = []
    candidate_pool: List[Dict[str, Any]] = []
    seen_candidate_ids: set[str] = set()
    budget_alternatives: List[Dict[str, Any]] = []

    remove_pool = items_to_search
    if is_remove and cart_list:
        cart_ids = {str(c.get("product_id") or c.get("id") or "") for c in cart_list}
        matched_from_catalog = [it for it in items_to_search if str(it.get("id") or "") in cart_ids]
        if matched_from_catalog:
            remove_pool = matched_from_catalog

    for clause in clauses:
        clause_low = clause.lower()
        req_qty, req_unit = _extract_qty_and_unit(clause_low)
        if ordinal_selected_item is not None and not is_remove and len(clauses) == 1:
            ranked = [(100, ordinal_selected_item)]
        else:
            ranked = _rank_products_for_clause(clause_low, req_qty, req_unit, remove_pool if is_remove else items_to_search)
        if not ranked:
            cleaned_missing = re.sub(
                r"\b(add|karo|chahiye|please|mujhe|mere|liye|cart|me|mein|daal|dal|do|remove|search|find|the|a|an|of)\b",
                "",
                clause,
                flags=re.IGNORECASE,
            ).strip(" ,.-")
            if cleaned_missing and len(clauses) > 1:
                unavailable_clauses.append(cleaned_missing)
            continue

        if budget is not None:
            limit_val, is_inc = budget
            filtered_ranked = []
            for sc, it in ranked:
                p_qty = _compute_pack_count(req_qty, req_unit, it.get("unit"))
                total_cost = float(it.get("price") or 0.0) * p_qty
                if (total_cost <= limit_val) if is_inc else (total_cost < limit_val):
                    filtered_ranked.append((sc, it))
                else:
                    if it.get("in_stock", True) and int(it.get("stock_quantity") or 0) > 0:
                        budget_alternatives.append(_serialize_matched(it))
            ranked = filtered_ranked
            if not ranked:
                continue

        top_score, top_item = ranked[0]
        top_ser = _serialize_matched(top_item)
        pack_qty = _compute_pack_count(req_qty, req_unit, top_ser.get("unit"))

        for _, cand in ranked[:4]:
            cid = str(cand.get("id") or "")
            if cid and cid not in seen_candidate_ids:
                seen_candidate_ids.add(cid)
                candidate_pool.append(_serialize_matched(cand))

        if store_products and (not top_ser.get("in_stock", True) or int(top_ser.get("stock_quantity") or 0) <= 0):
            unavailable_clauses.append(top_ser["name_en"])
            continue

        resolved_items.append(
            {
                "product": top_ser,
                "quantity": pack_qty,
                "requested_unit": req_unit,
                "ambiguous": (
                    store_products is not None
                    and len(ranked) > 1
                    and (top_score - ranked[1][0]) <= 2
                    and (ranked[1][1].get("name_en") != top_item.get("name_en"))
                ),
            }
        )

    if resolved_items:
        first_entry = resolved_items[0]
        first_prod = first_entry["product"]
        first_qty = first_entry["quantity"]
        display_unit = first_entry["requested_unit"] or first_prod["unit"]

        # Search / filter queries MUST NOT change the cart
        if len(resolved_items) == 1 and (is_search_intent or (budget is not None and not is_add_cmd and not is_remove)):
            intent = "SEARCH"
            total_cost = float(first_prod["price"]) * first_qty
            stock_avail = int(first_prod.get("stock_quantity") or 0)
            reply_hi = (
                f"'{first_prod['name_hi']}' ({first_prod['unit']}, स्टॉक में {stock_avail} पैक उपलब्ध) "
                f"की कीमत ₹{total_cost:.2f} है ({first_qty} पैक)।"
            )
            reply_en = (
                f"Found {first_prod['name_en']}, {first_prod['unit']} pack "
                f"({first_qty} pack(s), ₹{total_cost:.2f} total, {stock_avail} available in stock)."
            )
        elif is_remove:
            intent = "REMOVE_FROM_CART"
            names_en = ", ".join(r["product"]["name_en"] for r in resolved_items)
            names_hi = ", ".join(r["product"]["name_hi"] for r in resolved_items)
            reply_hi = f"{names_hi} कार्ट से हटा दिया गया है।"
            reply_en = f"Removed {names_en} from your cart."
        elif len(resolved_items) == 1 and first_entry.get("ambiguous") and len(candidate_pool) > 1 and store_products and not is_add_cmd:
            intent = "NEEDS_CLARIFICATION"
            names = ", ".join(c["name_en"] for c in candidate_pool[:3])
            reply_hi = f"मिलते-जुलते कई सामान मिले ({names})। कृपया नीचे से सही सामान चुनें।"
            reply_en = f"I found multiple matching options ({names}). Please pick the exact item below."
        elif len(resolved_items) == 1 and first_entry.get("ambiguous") and len(candidate_pool) > 1 and store_products and is_add_cmd:
            intent = "NEEDS_CLARIFICATION"
            names = ", ".join(f"{c['name_en']} ({c['unit']}, ₹{c['price']:.0f})" for c in candidate_pool[:3])
            reply_hi = f"एक से ज़्यादा विकल्प मिले हैं: {names}। कृपया बताएं कि कौन-सा सामान कार्ट में जोड़ना है?"
            reply_en = f"I found multiple matching items: {names}. Which one should I add to your cart?"
        elif is_add_cmd or any(k in lowered for k in ["chahiye", "चाहिए"]):
            intent = "ADD_TO_CART"
            if len(resolved_items) == 1 and not unavailable_clauses:
                total_cost = float(first_prod["price"]) * first_qty
                reply_hi = f"{first_qty} x {first_prod['name_hi']} ({first_prod['unit']}, ₹{total_cost:.2f}) कार्ट में जोड़ दिया गया है।"
                reply_en = f"Added {first_qty} x {first_prod['name_en']} ({first_prod['unit']}, ₹{total_cost:.2f}) to your cart."
            else:
                parts_en = [
                    f"{r['quantity']} x {r['product']['name_en']}"
                    for r in resolved_items
                ]
                parts_hi = [
                    f"{r['quantity']} x {r['product']['name_hi']}"
                    for r in resolved_items
                ]
                reply_en = f"Added {', '.join(parts_en)} to your cart."
                reply_hi = f"{', '.join(parts_hi)} कार्ट में जोड़ दिया गया है।"
                if unavailable_clauses:
                    miss_str = ", ".join(unavailable_clauses)
                    reply_en += f" Note: {miss_str} could not be found in nearby stores."
                    reply_hi += f" ध्यान दें: {miss_str} अभी स्टॉक में नहीं मिला।"
        else:
            intent = "SEARCH"
            reply_hi = f"'{first_prod['name_hi']}' स्टॉक में है (कीमत ₹{first_prod['price']:.2f})।"
            reply_en = f"Found {first_prod['name_en']} ({first_prod['unit']}, ₹{first_prod['price']:.2f})."

        return {
            "intent": intent,
            "query": raw_text,
            "quantity": first_qty,
            "matched_product": first_prod,
            "items": [{"product": r["product"], "quantity": r["quantity"]} for r in resolved_items],
            "candidate_products": candidate_pool[:4],
            "unavailable_items": unavailable_clauses,
            "reply_hi": reply_hi,
            "reply_en": reply_en,
            "confidence": 0.95,
        }

    # No exact products matched (e.g. budget too low or item missing) -> offer real alternatives if available!
    if budget is not None and budget_alternatives:
        budget_alternatives.sort(key=lambda it: float(it.get("price") or 0.0))
        top_alts = budget_alternatives[:3]
        alt_text_en = ", ".join(
            f"{a['name_en']} ({a['unit']}, ₹{float(a['price']):.0f}, {a.get('stock_quantity', 0)} in stock)"
            for a in top_alts
        )
        alt_text_hi = ", ".join(
            f"{a['name_hi']} ({a['unit']}, ₹{float(a['price']):.0f}, {a.get('stock_quantity', 0)} उपलब्ध)"
            for a in top_alts
        )
        return {
            "intent": "UNAVAILABLE_ITEM",
            "query": raw_text,
            "quantity": 0,
            "matched_product": None,
            "items": [],
            "candidate_products": top_alts,
            "unavailable_items": [raw_text],
            "reply_hi": f"इस बजट में पूरा मैच नहीं मिला, लेकिन स्टॉक में ये विकल्प उपलब्ध हैं: {alt_text_hi}।",
            "reply_en": f"Nothing matched that exact budget, but here are available options in stock: {alt_text_en}.",
            "confidence": 0.88,
        }

    if store_products:
        return {
            "intent": "UNAVAILABLE_ITEM",
            "query": raw_text,
            "quantity": 0,
            "matched_product": None,
            "items": [],
            "candidate_products": [],
            "unavailable_items": [raw_text],
            "reply_hi": "माफ़ कीजिए, यह सामान अभी स्टॉक में नहीं है।",
            "reply_en": "Sorry, this product is currently unavailable.",
            "confidence": 0.85,
        }

    return {
        "intent": "SEARCH",
        "query": raw_text,
        "quantity": 1,
        "matched_product": None,
        "items": [],
        "candidate_products": [],
        "unavailable_items": [],
        "reply_hi": f"'{raw_text}' के लिए उत्पाद खोजे जा रहे हैं...",
        "reply_en": f"Searching products for '{raw_text}'...",
        "confidence": 0.60,
    }


def detect_turn_language(text: str, preferred_language: str = "en") -> str:
    raw = (text or "").strip()
    if not raw:
        return preferred_language if preferred_language in ("en", "hi", "hinglish", "bhojpuri") else "en"
    has_devanagari = bool(re.search(r"[\u0900-\u097f]", raw))
    low = raw.lower()
    has_bhojpuri = bool(
        re.search(
            r"\b(raua|raura|hamra|hamke|tohra|ketna|kawan|kavno|kahiya|chahin|batain|batawa|"
            r"karba|karab|hoi|hoee|bhail|baate|baani|bani|bade|badan|hamni|rakh da|daal da|"
            r"dekh da|ka haal ba|kya haal ba|thik ba|theek ba|mil jaai|na ba|nai khe|naikhe)\b|"
            r"रउआ|रउरा|हमरा|हमके|तोहरा|केतना|कवन|कवनो|कहिया|चाहीं|बताईं|देखीं|बाटे|बाड़न|"
            r"बानी|भइल|नइखे|होई|करब|हमनी|का हाल बा|ठीक बा|मिल जाई|रख द|डाल द",
            low,
        )
    )
    if has_bhojpuri:
        return "bhojpuri"
    has_hinglish_words = bool(
        re.search(
            r"\b(mujhe|dikhao|dikha|chahiye|wala|wali|wale|rupaye|doodh|dudh|chawal|aata|atta|aloo|"
            r"pyaaz|pyaz|bhindi|tamatar|karo|kardo|hata|hatao|jodo|daalo|nikalo|isko|isse|usko|"
            r"batao|bata|kitna|kitne|kaise|kya|hai|hain|namaste|namaskar|theek|accha|achha|haan|"
            r"nahi|nahin|pehle|suno|suniye|bolo|mera|meri|hum|aap|mere|kahan|dukaan|sarson|tel|"
            r"cheeni|namak|sabzi|fal|kapde|saman|saaman|dekhna|bhai|didi|bhaiyya|milega|milegi|"
            r"bahut|abhi|yahan|kuch|bhi)\b",
            low,
        )
    )
    has_english_words = bool(
        re.search(
            r"\b(the|and|show|find|add|please|price|rice|milk|oil|order|track|store|nearby|"
            r"cart|remove|update|change|pack|kilo|litre|yes|ok|checkout|recommend|monthly|ration|"
            r"hello|hi|hey)\b",
            low,
        )
    )
    if has_hinglish_words or (has_devanagari and has_english_words):
        return "hinglish"
    if has_devanagari:
        return "hi"
    if has_english_words:
        return "en"
    if preferred_language in ("hi", "hinglish", "bhojpuri"):
        return preferred_language
    return "en"


def build_deterministic_conversation_response(
    *,
    query: str,
    turn_type: str,
    preferred_language: str = "en",
    history: Optional[List[Dict[str, Any]]] = None,
    cart_items: Optional[List[Dict[str, Any]]] = None,
    active_search: Optional[Dict[str, Any]] = None,
    unclear_attempt: int = 1,
) -> Dict[str, Any]:
    """
    Context-aware multilingual fallback for Bolo when live Gemini/Groq is unreachable or input is unclear.
    Automatically detects English / Hindi / Hinglish / Bhojpuri per turn and preserves context.
    """
    raw = (query or "").strip()
    low = raw.lower()
    lang = preferred_language if turn_type == "greeting" else detect_turn_language(raw, preferred_language)

    def _msg(en: str, hi: str, hinglish: str, bhojpuri: Optional[str] = None) -> str:
        if lang == "bhojpuri":
            return bhojpuri or hi
        if lang == "hi":
            return hi
        if lang == "hinglish":
            return hinglish
        return en

    if turn_type == "greeting" or is_greeting_or_chat_only(low):
        no_apos = re.sub(r"['’]", "", low)
        if re.search(r"\b(im good|i am good|im fine|i am fine|doing (?:good|well|great)|all good|main theek|sab theek|theek hoon|thik hu|badhiya|badiya|thik ba|theek ba)\b|मैं ठीक|सब ठीक|बढ़िया|ठीक बा", no_apos):
            reply = _msg(
                "That's great! How can I help you today?",
                "बहुत बढ़िया! बताइए आज मैं आपकी क्या मदद कर सकता हूँ?",
                "Bahut badhiya! Bataiye aaj main aapki kya madad kar sakta hoon?",
                "बहुत नीक बा! बताईं आज हम रउआ के का मदद करीं?",
            )
        elif GENERAL_CHAT_PATTERNS.search(low) or "ka haal ba" in no_apos or "का हाल बा" in no_apos:
            reply = _msg(
                "I'm doing great, thank you! How are you today?",
                "मैं बिल्कुल ठीक हूँ, धन्यवाद! बताइए आप कैसे हैं और आज क्या मदद करूँ?",
                "Main bilkul theek hoon, shukriya! Bataiye aap kaise hain aur aaj kya madad chahiye?",
                "हम बिल्कुल ठीक बानी, धन्यवाद! रउआ बताईं, आज का सेवा करीं?",
            )
        else:
            reply = _msg(
                "Hello! How can I help you today?",
                "नमस्ते! बताइए आज मैं आपकी क्या मदद कर सकता हूँ?",
                "Namaste! Bataiye aaj main aapki kya madad kar sakta hoon?",
                "प्रणाम! बताईं आज हम रउआ के का मदद कर सकींला?",
            )
        return {
            "action": "conversation",
            "reply": reply,
            "catalog_query": "",
            "detected_language": lang,
        }

    # Explicit order placement / checkout navigation (never auto-submits order or payment)
    if is_voice_checkout_or_payment_attempt(low):
        return {
            "action": "open_cart",
            "reply": _msg(
                "I can't place the final order or payment directly, but I can help you add items to your cart. Tap the product -> Add to Cart, then open the Cart tab to review and checkout.",
                "मैं सीधे final order या payment confirm नहीं कर सकता, लेकिन सामान Cart में जोड़ने में मदद कर सकता हूँ। कृपया Open Cart दबाकर जाँचें और खुद checkout करें।",
                "Main aapke liye direct order place nahi kar sakta, lekin sahi samaan dhoondh kar Add to Cart mein madad kar sakta hoon. Open Cart dabayein aur Cart tab se checkout kar lein.",
                "हम सीधे final order या payment ना कर सकींला, लेकिन सामान Cart में जोड़े में मदद कर सकींला। Open Cart दबाके जाँच लीं आ खुद checkout कर लीं।",
            ),
            "catalog_query": "",
            "detected_language": lang,
        }

    # Unsupported features & strict off-topic parity with fast-path router
    if is_unsupported_feature_query(raw):
        return {
            "action": "conversation",
            "reply": get_unsupported_feature_reply(lang),
            "catalog_query": "",
            "detected_language": lang,
        }

    if is_off_topic_query(raw):
        return {
            "action": "conversation",
            "reply": (
                OFF_TOPIC_REFUSAL_BHOJPURI
                if lang == "bhojpuri"
                else OFF_TOPIC_REFUSAL_HI
                if lang in ("hi", "hinglish")
                else OFF_TOPIC_REFUSAL_EN
            ),
            "catalog_query": "",
            "detected_language": lang,
        }

    # Order tracking
    if re.search(
        r"\b(track|order status|where is my order|my order|kahan hai|delivery status)\b|ऑर्डर कहाँ|ऑर्डर ट्रैक|मेरा ऑर्डर",
        low,
    ):
        return {
            "action": "track_order",
            "reply": _msg(
                "Checking your orders now.",
                "मैं आपके ऑर्डर की जानकारी देख रहा हूँ।",
                "Main aapke order ki jankari dekh raha hoon.",
                "हम रउआ के ऑर्डर के स्थिति अभी देख रहल बानी।",
            ),
            "catalog_query": "",
            "detected_language": lang,
        }

    # Nearby stores
    if re.search(
        r"\b(nearby store|nearby shop|stores near|shops near|find store|paas ki dukaan|dukaan)\b|नज़दीकी दुकान|पास की दुकान",
        low,
    ):
        return {
            "action": "find_stores",
            "reply": _msg(
                "Showing nearby stores open for delivery.",
                "आपके पास खुली दुकानें दिखा रहा हूँ।",
                "Aapke paas khuli dukanein dikha raha hoon.",
                "रउआ के नज़दीक खुली दुकान देखावत बानी।",
            ),
            "catalog_query": "",
            "detected_language": lang,
        }

    # Monthly ration / grocery list
    if re.search(
        r"\b(monthly grocery|monthly ration|ration list|rashan)\b|मासिक राशन|महीने का राशन",
        low,
    ):
        return {
            "action": "monthly_ration",
            "reply": _msg(
                "Opening your Monthly Grocery List.",
                "आपकी मासिक राशन सूची खोल रहा हूँ।",
                "Aapki monthly ration list khol raha hoon.",
                "रउआ के महीना वाला राशन लिस्ट खोल रहल बानी।",
            ),
            "catalog_query": "",
            "detected_language": lang,
        }

    # Recommendations
    if re.search(
        r"\b(recommend|suggestion|suggestions|suggest|popular|sujhao)\b|सुझाव|अच्छा सामान",
        low,
    ) and not re.search(r"\b(add|remove|update)\b", low):
        return {
            "action": "recommend_products",
            "reply": _msg(
                "Here are popular fresh picks from nearby stores.",
                "यहाँ नज़दीकी दुकानों के लोकप्रिय सामान हैं।",
                "Yahan paas ki dukaanon ke popular items hain.",
                "इहाँ नज़दीकी दुकान के बढ़िया आ पॉपुलर सामान बा।",
            ),
            "catalog_query": raw,
            "detected_language": lang,
        }

    # Cart show / clear
    if re.search(r"\b(show cart|my cart|view cart|cart total|cart dikhao|kitna hua)\b|मेरा कार्ट|कार्ट दिखाओ", low):
        return {"action": "cart_show", "reply": "", "catalog_query": "", "detected_language": lang}
    if re.search(r"\b(clear cart|empty cart|khali karo)\b|कार्ट खाली", low):
        return {"action": "cart_clear", "reply": "", "catalog_query": "", "detected_language": lang}

    # Affirmative add ("Yes", "Yes add them", "Haan jod do") using active_search
    shown = (active_search or {}).get("shown_items") if isinstance(active_search, dict) else None
    is_affirmative_add = bool(
        re.match(r"^(yes|yeah|yep|ok|okay|sure|haan|ha|hanji|ji)\b", low)
        or re.search(r"\b(add them|add it|add both|add all|jod do|daal do)\b", low)
    )
    if is_affirmative_add and isinstance(shown, list) and len(shown) > 0:
        first_name = str(shown[0].get("name_en") or shown[0].get("name") or "").strip()
        target = first_name
        ord_idx = _extract_ordinal_index(low)
        if ord_idx is not None and 0 <= ord_idx < len(shown):
            target = str(shown[ord_idx].get("name_en") or shown[ord_idx].get("name") or first_name).strip()
        return {
            "action": "cart_add",
            "reply": "",
            "catalog_query": "",
            "target_query": target or None,
            "pack_size": (active_search or {}).get("pack_size"),
            "detected_language": lang,
        }

    # Delegate shopping intents + multi-turn history resolution cleanly to parse_ai_shopping_query
    parsed = parse_ai_shopping_query(raw, None, history=history, cart_items=cart_items)
    p_intent = parsed.get("intent")
    if p_intent == "ADD_TO_CART":
        return {
            "action": "cart_add",
            "reply": "",
            "catalog_query": "",
            "target_query": raw,
            "quantity": parsed.get("quantity") if isinstance(parsed.get("quantity"), int) and parsed["quantity"] > 0 else None,
            "detected_language": lang,
        }
    if p_intent == "UPDATE_QUANTITY":
        return {
            "action": "cart_update",
            "reply": "",
            "catalog_query": "",
            "target_query": raw,
            "quantity": parsed.get("quantity") if isinstance(parsed.get("quantity"), int) and parsed["quantity"] > 0 else None,
            "detected_language": lang,
        }
    if p_intent == "REMOVE_FROM_CART":
        return {
            "action": "cart_remove",
            "reply": "",
            "catalog_query": "",
            "target_query": raw,
            "detected_language": lang,
        }

    if is_noise_or_filler(low) and not (
        re.match(r"^(haan|ha|yes)\b", low) and isinstance((active_search or {}).get("shown_items"), list) and len((active_search or {}).get("shown_items", [])) > 0
    ):
        from app.services.bolo_knowledge import get_unclear_recovery_message
        return {
            "action": "conversation",
            "reply": get_unclear_recovery_message(lang, attempt=unclear_attempt),
            "catalog_query": "",
            "detected_language": lang,
            "is_unclear": True,
        }

    # Budget / follow-up refinement on active_search
    active_term = str((active_search or {}).get("query") or "").strip() if isinstance(active_search, dict) else ""
    if active_term and _extract_budget_limit(low) is not None and active_term.lower() not in low:
        combined_q = f"{active_term} {raw}".strip()[:300]
    else:
        combined_q = raw[:300]

    stripped_target = _strip_search_noise(low)
    has_budget = _extract_budget_limit(low) is not None
    if not stripped_target and not has_budget:
        from app.services.bolo_knowledge import get_unclear_recovery_message
        return {
            "action": "conversation",
            "reply": get_unclear_recovery_message(lang, attempt=unclear_attempt),
            "catalog_query": "",
            "detected_language": lang,
            "is_unclear": True,
        }

    return {
        "action": "catalog_search",
        "reply": "",
        "catalog_query": combined_q,
        "pack_size": (active_search or {}).get("pack_size") if isinstance(active_search, dict) else None,
        "detected_language": lang,
    }
