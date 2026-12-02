import math
import re
from typing import Optional, Dict, Any, List

# Master Catalog dictionary for Village Hyperlocal shopping
ITEM_DICTIONARY = [
    {
        "id": "cat_atta",
        "name_en": "Chakki Fresh Atta",
        "name_hi": "चक्की फ्रेश आटा",
        "unit": "1 kg",
        "price": 38.0,
        "image_url": "https://vxewgvrjhjpntfvsmuez.supabase.co/storage/v1/object/public/product-images/cat_atta.jpg",
        "keywords": ["atta", "aata", "aashirvaad", "gehu", "wheat", "flour", "आटा", "गेहूं", "चक्की आटा"]
    },
    {
        "id": "cat_mustard_oil",
        "name_en": "Kachhi Ghani Mustard Oil",
        "name_hi": "कच्ची घानी सरसों तेल",
        "unit": "1 L",
        "price": 145.0,
        "image_url": "https://vxewgvrjhjpntfvsmuez.supabase.co/storage/v1/object/public/product-images/cat_mustard_oil.jpg",
        "keywords": ["mustard oil", "sarson tel", "sarson", "mustard", "oil", "tel", "सरसों तेल", "तेल", "सरसों का तेल"]
    },
    {
        "id": "cat_milk",
        "name_en": "Fresh Pure Cow Milk",
        "name_hi": "ताज़ा गाय का दूध",
        "unit": "1 L",
        "price": 56.0,
        "image_url": "https://vxewgvrjhjpntfvsmuez.supabase.co/storage/v1/object/public/product-images/cat_milk.jpg",
        "keywords": ["milk", "doodh", "dudh", "cow milk", "taaza", "दूध", "गाय का दूध"]
    },
    {
        "id": "cat_sugar",
        "name_en": "Pure Refined Sugar (Cheeni)",
        "name_hi": "शुद्ध सफेद चीनी",
        "unit": "1 kg",
        "price": 45.0,
        "image_url": "https://vxewgvrjhjpntfvsmuez.supabase.co/storage/v1/object/public/product-images/cat_sugar.jpg",
        "keywords": ["sugar", "cheeni", "chini", "shakkar", "चीनी", "शक्कर"]
    },
    {
        "id": "cat_biscuits",
        "name_en": "Parle-G Glucose Biscuits",
        "name_hi": "पारले-जी ग्लूकोज बिस्कुट",
        "unit": "1 packet",
        "price": 25.0,
        "image_url": "https://vxewgvrjhjpntfvsmuez.supabase.co/storage/v1/object/public/product-images/cat_biscuits.jpg",
        "keywords": ["parle-g", "parleg", "parle", "biscuit", "biscuits", "बिस्कुट", "बिस्कुट"]
    },
    {
        "id": "cat_detergent",
        "name_en": "Surf Excel Detergent Powder",
        "name_hi": "सर्फ एक्सेल डिटर्जेंट पाउडर",
        "unit": "1 kg",
        "price": 115.0,
        "image_url": "https://vxewgvrjhjpntfvsmuez.supabase.co/storage/v1/object/public/product-images/cat_detergent.jpg",
        "keywords": ["surf excel", "surf", "detergent", "washing powder", "ghadi", "सर्फ", "सर्फ एक्सेल", "डिटर्जेंट"]
    },
    {
        "id": "cat_salt",
        "name_en": "Tata Iodized Salt (Namak)",
        "name_hi": "टाटा आयोडाइज्ड नमक",
        "unit": "1 kg",
        "price": 28.0,
        "image_url": "https://vxewgvrjhjpntfvsmuez.supabase.co/storage/v1/object/public/product-images/cat_salt.jpg",
        "keywords": ["tata salt", "salt", "namak", "टाटा नमक", "नमक"]
    },
    {
        "id": "cat_tea",
        "name_en": "Tata Tea Premium",
        "name_hi": "टाटा टी प्रीमियम चायपत्ती",
        "unit": "250 g",
        "price": 110.0,
        "image_url": "https://vxewgvrjhjpntfvsmuez.supabase.co/storage/v1/object/public/product-images/cat_tea.jpg",
        "keywords": ["tea", "chai", "chaipatti", "chai patti", "चाय", "चायपत्ती"]
    },
    {
        "id": "cat_rice",
        "name_en": "Sonam Rice",
        "name_hi": "सोनम चावल",
        "unit": "1 kg",
        "price": 54.0,
        "image_url": "https://vxewgvrjhjpntfvsmuez.supabase.co/storage/v1/object/public/product-images/cat_rice.jpg",
        "keywords": ["rice", "chawal", "sonam rice", "चावल", "सोनम चावल"]
    },
    {
        "id": "cat_dal",
        "name_en": "Toor / Arhar Dal",
        "name_hi": "अरहर / तूर दाल",
        "unit": "1 kg",
        "price": 145.0,
        "image_url": "https://vxewgvrjhjpntfvsmuez.supabase.co/storage/v1/object/public/product-images/cat_toor_dal.jpg",
        "keywords": ["dal", "arhar", "toor", "masoor", "moong", "दाल", "अरहर दाल"]
    },
    {
        "id": "cat_potato",
        "name_en": "Fresh Local Potato (Aloo)",
        "name_hi": "ताज़ा आलू",
        "unit": "1 kg",
        "price": 24.0,
        "image_url": "https://vxewgvrjhjpntfvsmuez.supabase.co/storage/v1/object/public/product-images/cat_potato.jpg",
        "keywords": ["potato", "potatoes", "aloo", "alu", "aalu", "आलू"]
    },
    {
        "id": "cat_onion",
        "name_en": "Red Onion (Pyaz)",
        "name_hi": "लाल प्याज़",
        "unit": "1 kg",
        "price": 32.0,
        "image_url": "https://vxewgvrjhjpntfvsmuez.supabase.co/storage/v1/object/public/product-images/cat_onion.jpg",
        "keywords": ["onion", "pyaz", "pyaaz", "प्याज़", "कांदा"]
    },
    {
        "id": "cat_tomato",
        "name_en": "Desi Tomato (Tamatar)",
        "name_hi": "देसी टमाटर",
        "unit": "1 kg",
        "price": 28.0,
        "image_url": "https://vxewgvrjhjpntfvsmuez.supabase.co/storage/v1/object/public/product-images/cat_tomato.jpg",
        "keywords": ["tomato", "tamatar", "टमाटर"]
    },
    {
        "id": "cat_toor_dal",
        "name_en": "Desi Toor / Arhar Dal",
        "name_hi": "देसी अरहर / तूर दाल",
        "unit": "1 kg",
        "price": 135.0,
        "image_url": "https://vxewgvrjhjpntfvsmuez.supabase.co/storage/v1/object/public/product-images/cat_toor_dal.jpg",
        "keywords": ["dal", "toor", "arhar", "दाल", "तूर दाल", "अरहर दाल"]
    },
    {
        "id": "cat_bath_soap",
        "name_en": "Dettol Original Bath Soap",
        "name_hi": "डेटॉल ओरिजिनल साबुन",
        "unit": "1 pack",
        "price": 125.0,
        "image_url": "https://vxewgvrjhjpntfvsmuez.supabase.co/storage/v1/object/public/product-images/cat_bath_soap.jpg",
        "keywords": ["soap", "dettol", "bath soap", "साबुन", "डेटॉल"]
    },
    {
        "id": "cat_led_bulb",
        "name_en": "9W LED Energy Saver Bulb",
        "name_hi": "9 वाट एलईडी बल्ब",
        "unit": "1 piece",
        "price": 85.0,
        "image_url": "https://vxewgvrjhjpntfvsmuez.supabase.co/storage/v1/object/public/product-images/cat_led_bulb.jpg",
        "keywords": ["bulb", "led", "light", "bijli", "बल्ब", "एलईडी"]
    },
    {
        "id": "cat_pooja_agarbatti",
        "name_en": "Chandan Agarbatti Incense",
        "name_hi": "चंदन अगरबत्ती",
        "unit": "1 pack",
        "price": 20.0,
        "image_url": "https://vxewgvrjhjpntfvsmuez.supabase.co/storage/v1/object/public/product-images/cat_pooja_agarbatti.jpg",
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
        "place order", "place my order", "confirm order", "confirm my order", "complete checkout",
        "pay now", "submit order", "ऑर्डर बुक", "ऑर्डर कन्फर्म",
    ],
    "account": [
        "otp", "login", "sign in", "delete account", "change address", "edit address",
        "customer care", "support desk", "callback", "call back", "complaint", "shikayat",
        "लॉगिन", "ओटीपी", "पता बदल", "कस्टमर केयर", "शिकायत", "हेल्प", "सहायता",
    ],
}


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
    quantity = 1.0
    digit_match = re.search(r"\b(\d+(?:\.\d+)?)\b", clause_lowered)
    if digit_match:
        quantity = max(0.25, float(digit_match.group(1)))
    else:
        tokens = re.findall(r"[\w\u0900-\u097F]+", clause_lowered)
        for token in tokens:
            if token in WORD_NUMBERS:
                quantity = float(WORD_NUMBERS[token])
                break

    requested_unit = None
    if re.search(r"(?:\b|\d)ml\b|millilit", clause_lowered):
        requested_unit = "ml"
    elif re.search(r"(?:\b|\d)(?:litre|litres|liter|liters|ltr|l)\b|लीटर", clause_lowered):
        requested_unit = "Litre"
    elif re.search(r"(?:\b|\d)(?:kilo|kilos|kg|kgs)\b|किलो", clause_lowered):
        requested_unit = "kg"
    elif re.search(r"(?:\b|\d)(?:packet|packets|pkt|pkts|pack|packs)\b|पैकेट", clause_lowered):
        requested_unit = "packet"
    elif re.search(r"(?:\b|\d)(?:gram|grams|gm|gms|g)\b|ग्राम", clause_lowered):
        requested_unit = "g"
    elif re.search(r"(?:\b|\d)(?:piece|pieces|pc|pcs)\b|पीस", clause_lowered):
        requested_unit = "piece"
    return quantity, requested_unit


def _rank_products_for_clause(
    clause_lowered: str,
    requested_qty: float,
    requested_unit: Optional[str],
    items_to_search: List[Dict[str, Any]],
) -> List[tuple[int, Dict[str, Any]]]:
    query_tokens = set(re.findall(r"[\w\u0900-\u097F]+", clause_lowered))
    stop_words = {"1", "2", "5", "kg", "g", "l", "ml", "fresh", "pure", "pack", "packet", "and", "of", "the", "with"}
    ranked: List[tuple[int, Dict[str, Any]]] = []

    for item in items_to_search:
        keywords = item.get("keywords", [])
        name_en = (item.get("name_en") or "").lower()
        name_hi = (item.get("name_hi") or "").lower()
        name_tokens = set(re.findall(r"[\w\u0900-\u097F]+", f"{name_en} {name_hi}"))
        candidate_phrases = [kw.strip().lower() for kw in (list(keywords) + [name_en, name_hi]) if kw and kw.strip()]
        for tok in name_tokens:
            if len(tok) >= 3 and tok not in stop_words:
                candidate_phrases.append(tok)

        item_best = 0
        for kw_clean in candidate_phrases:
            if not kw_clean:
                continue
            matched = False
            score = 0
            if kw_clean in clause_lowered:
                matched = True
                score = len(kw_clean)
                if kw_clean in query_tokens:
                    score += 12
            elif kw_clean.endswith("o") and f"{kw_clean}es" in clause_lowered:
                matched = True
                score = len(kw_clean) + 8
            elif f"{kw_clean}s" in clause_lowered or (kw_clean.endswith("s") and kw_clean[:-1] in query_tokens):
                matched = True
                score = len(kw_clean) + 6

            if matched and score > item_best:
                item_best = score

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

    ranked.sort(key=lambda pair: pair[0], reverse=True)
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


def parse_ai_shopping_query(query: str, store_products: Optional[List[Dict[str, Any]]] = None) -> Dict[str, Any]:
    """
    Parses speech or text shopping input in Hindi, English, or Hinglish.
    Supports multi-item voice commands, quantity & unit extraction, ambiguity
    candidate suggestions, and strict separation from customer support queries.
    """
    raw_text = query.strip()
    lowered = raw_text.lower()

    # 0. Strict separation: redirect order/payment/refund/login/support queries to Help & Support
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
            "reply_hi": "मैं आपका स्मार्ट शॉपिंग सहायक हूँ और केवल सामान खोजने व कार्ट में जोड़ने में मदद कर सकता हूँ। ऑर्डर, भुगतान, रिफंड, लॉगिन या सहायता के लिए कृपया अकाउंट → सहायता और समर्थन → सपोर्ट चैट पर जाएं।",
            "reply_en": "I am your Smart Shopping Assistant and only help with finding products and adding items to your cart. For orders, payments, refunds, login, address, or support help, please go to Account → Help & Support → Support Chat.",
            "confidence": 0.98,
        }

    # 1. Cart View / Clear Intent (only if not an add/remove item command)
    is_add_or_remove = any(k in lowered for k in ["add", "daal", "dal do", "daal do", "जोड़", "डाल", "remove", "hata", "हटा", "chahiye", "चाहिए"])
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
            "reply_hi": "आपका शॉपिंग कार्ट और कुल विवरण यहाँ है।",
            "reply_en": "Here is your shopping cart.",
            "confidence": 0.98,
        }

    # 2. Remove / Search Intent
    is_remove = any(k in lowered for k in [
        "remove", "delete", "hata do", "hatao", "hataiye", "कम करो", "हटा दो", "हटाओ", "हटा दीजिए"
    ])
    is_search_intent = any(k in lowered for k in ["search", "khojo", "dhundo", "find", "available", "सर्च करो", "खोजो", "ढूंढो", "dikhao", "दिखाओ"])

    if store_products is not None and len(store_products) == 0:
        return {
            "intent": "UNAVAILABLE_ITEM",
            "query": raw_text,
            "quantity": 0,
            "matched_product": None,
            "items": [],
            "candidate_products": [],
            "unavailable_items": [raw_text],
            "reply_hi": "नजदीकी दुकानों में अभी कोई उपलब्ध सामान नहीं मिला। कृपया अपना पता जांचें या बाद में प्रयास करें।",
            "reply_en": "No stocked products were found at approved nearby stores right now.",
            "confidence": 0.90,
        }

    items_to_search = store_products if store_products is not None else ITEM_DICTIONARY

    # 3. Split multi-item conjunctions ("Add 1L milk and 2 packets of biscuits", "do kilo chawal aur ek litre tel")
    clauses = [
        c.strip()
        for c in re.split(r"\s*(?:\band\b|\baur\b|\bplus\b|\btatha\b|और|तथा|,|;|\+)\s*", raw_text, flags=re.IGNORECASE)
        if c and c.strip()
    ]
    if not clauses:
        clauses = [raw_text]

    resolved_items: List[Dict[str, Any]] = []
    unavailable_clauses: List[str] = []
    candidate_pool: List[Dict[str, Any]] = []
    seen_candidate_ids: set[str] = set()

    for clause in clauses:
        clause_low = clause.lower()
        req_qty, req_unit = _extract_qty_and_unit(clause_low)
        ranked = _rank_products_for_clause(clause_low, req_qty, req_unit, items_to_search)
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

        # If user asked an explicit single ambiguous generic search (or explicit search query), provide candidates too
        if len(resolved_items) == 1 and is_search_intent:
            intent = "SEARCH"
            reply_hi = f"'{first_prod['name_hi']}' उपलब्ध है (मूल्य ₹{first_prod['price']:.2f})।"
            reply_en = f"Found {first_prod['name_en']} (Rs {first_prod['price']:.2f})."
        elif is_remove:
            intent = "REMOVE_FROM_CART"
            names_en = ", ".join(r["product"]["name_en"] for r in resolved_items)
            names_hi = ", ".join(r["product"]["name_hi"] for r in resolved_items)
            reply_hi = f"{names_hi} कार्ट से हटा दिया गया है।"
            reply_en = f"Removed {names_en} from your cart."
        elif len(resolved_items) == 1 and first_entry.get("ambiguous") and len(candidate_pool) > 1 and store_products:
            intent = "NEEDS_CLARIFICATION"
            names = ", ".join(c["name_en"] for c in candidate_pool[:3])
            reply_hi = f"कई मिलते-जुलते उत्पाद मिले ({names})। कृपया नीचे से सही सामान चुनें।"
            reply_en = f"I found multiple matching options ({names}). Please pick the exact item below to add."
        else:
            intent = "ADD_TO_CART"
            if len(resolved_items) == 1 and not unavailable_clauses:
                reply_hi = f"{first_qty} {display_unit} {first_prod['name_hi']} कार्ट में जोड़ दिया गया है।"
                reply_en = f"Added {first_qty} {display_unit} of {first_prod['name_en']} to your cart."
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
                    reply_hi += f" ध्यान दें: {miss_str} अभी उपलब्ध नहीं मिला।"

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

    # No products matched at all
    if store_products:
        return {
            "intent": "UNAVAILABLE_ITEM",
            "query": raw_text,
            "quantity": 0,
            "matched_product": None,
            "items": [],
            "candidate_products": [],
            "unavailable_items": [raw_text],
            "reply_hi": f"'{raw_text}' नजदीकी दुकानों में अभी उपलब्ध नहीं है। कृपया कोई अन्य सामान बोलें या लिखें।",
            "reply_en": f"'{raw_text}' is currently not available in your nearby stores. Try searching another grocery or household item.",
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
