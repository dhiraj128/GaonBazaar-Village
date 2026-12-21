"""Dynamic authenticated application tools for Bolo across Gemini Live, Groq, and REST."""
import json
import re
from typing import Any, Dict, List, Optional, Tuple

from sqlalchemy import or_
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.future import select
from sqlalchemy.orm import selectinload

from app.core.config import settings
from app.models.base import Address, MonthlyRationList, Order, Store, StoreProduct
from app.services.ai_service import parse_ai_shopping_query
from app.services.bolo_knowledge import get_platform_info, retrieve_gaonbazaar_knowledge
from app.services.catalog_service import _parse_json_dict, _parse_json_list, is_legacy_bad_image_url
from app.services.geo_service import (
    calculate_haversine_distance,
    estimate_delivery_minutes,
    has_valid_coordinates,
    is_within_service_radius,
    resolve_store_delivery_radius_km,
)
from app.services.pilot_isolation import can_viewer_access_cohort, is_pilot_payload, is_pilot_record
from app.services.play_reviewer import is_reviewer_payload, is_reviewer_store_id
from app.services.pricing_service import calculate_delivery_fee, calculate_order_totals

FORBIDDEN_PAYMENT_TOOLS = frozenset({
    "place_order",
    "confirm_order",
    "checkout",
    "submit_order",
    "complete_payment",
    "authorize_payment",
    "process_upi",
    "verify_otp",
    "submit_otp",
    "confirm_checkout",
    "delete_account",
})

ALLOWED_NAV_SCREENS = frozenset({
    "cart",
    "checkout",
    "orders",
    "stores",
    "monthly_ration",
    "support",
    "home",
    "categories",
})


def _sanitize_product_dict(
    sp: StoreProduct,
    store_name_map: Dict[str, str],
    store_coords_map: Dict[str, Tuple[Optional[float], Optional[float]]],
) -> Dict[str, Any]:
    cust_price = float(sp.customer_price if getattr(sp, "customer_price", None) is not None else sp.price)
    img = (sp.image_url or "").strip()
    if is_legacy_bad_image_url(img) and sp.global_item and (sp.global_item.image_url or "").strip():
        if not is_legacy_bad_image_url(sp.global_item.image_url):
            img = sp.global_item.image_url.strip()
    if is_legacy_bad_image_url(img):
        img = ""
    specs = _parse_json_dict(getattr(sp, "specifications_json", None))
    if not specs and sp.global_item:
        specs = _parse_json_dict(getattr(sp.global_item, "specifications_json", None))
    variants = _parse_json_list(getattr(sp, "variants_json", None))
    coords = store_coords_map.get(sp.store_id) or (None, None)
    return {
        "id": sp.id,
        "global_product_id": sp.global_product_id,
        "store_id": sp.store_id,
        "store_name": store_name_map.get(sp.store_id, ""),
        "store_latitude": coords[0],
        "store_longitude": coords[1],
        "name_en": sp.custom_name_en or (sp.global_item.name_en if sp.global_item else "Product"),
        "name_hi": sp.custom_name_hi or (sp.global_item.name_hi if sp.global_item else "उत्पाद"),
        "category": sp.category or (sp.global_item.category if sp.global_item else "Grocery"),
        "subcategory": getattr(sp, "subcategory", None) or (getattr(sp.global_item, "subcategory", None) if sp.global_item else None),
        "brand": getattr(sp, "brand", None) or (getattr(sp.global_item, "brand", None) if sp.global_item else None),
        "variant": getattr(sp, "variant", None) or (getattr(sp.global_item, "variant", None) if sp.global_item else None),
        "unit": sp.unit or (sp.global_item.default_unit if sp.global_item else "1 unit"),
        "price": cust_price,
        "mrp": float(sp.mrp or cust_price),
        "image_url": img,
        "in_stock": bool(sp.in_stock and (sp.stock_quantity is None or sp.stock_quantity > 0)),
        "stock_quantity": int(sp.stock_quantity or 0),
        "variants": variants[:8],
        "specifications": specs,
        "warranty_info": getattr(sp, "warranty_info", None),
        "return_policy_summary": getattr(sp, "return_policy_summary", None),
        "aliases": (getattr(sp.global_item, "aliases", None) if sp.global_item else None),
        "tags": (getattr(sp.global_item, "tags", None) if sp.global_item else None),
    }


def _extract_specs_summary(item: Dict[str, Any]) -> str:
    bits = []
    if item.get("brand"):
        bits.append(f"Brand: {item['brand']}")
    if item.get("variant"):
        bits.append(f"Variant: {item['variant']}")
    specs = item.get("specifications") or {}
    if isinstance(specs, dict):
        for k, v in list(specs.items())[:5]:
            if v is not None and str(v).strip():
                bits.append(f"{k}: {v}")
    if item.get("warranty_info"):
        bits.append(f"Warranty: {item['warranty_info']}")
    return "; ".join(bits)


class BoloToolContext:
    """Per-session isolated context for dynamic Bolo tool invocations."""

    def __init__(
        self,
        *,
        user_payload: Dict[str, Any],
        latitude: Optional[float] = None,
        longitude: Optional[float] = None,
        cart_items: Optional[List[Dict[str, Any]]] = None,
        preferred_language: str = "en",
        history: Optional[List[Dict[str, Any]]] = None,
    ):
        self.user_payload = user_payload
        self.user_id = str(user_payload.get("sub") or "")
        self.latitude = latitude
        self.longitude = longitude
        self.preferred_language = preferred_language
        self.history: List[Dict[str, Any]] = [
            dict(h) for h in (history or []) if isinstance(h, dict)
        ]
        self.cart_items: List[Dict[str, Any]] = [
            dict(it) for it in (cart_items or []) if isinstance(it, dict)
        ]
        self.last_shown_products: List[Dict[str, Any]] = []
        self.ui_events: List[Dict[str, Any]] = []

    def pop_ui_events(self) -> List[Dict[str, Any]]:
        events = list(self.ui_events)
        self.ui_events.clear()
        return events

    async def _resolve_coordinates(self, db: AsyncSession) -> Tuple[Optional[float], Optional[float]]:
        if has_valid_coordinates(self.latitude, self.longitude):
            return self.latitude, self.longitude
        if not self.user_id:
            return None, None
        res = await db.execute(
            select(Address)
            .where(Address.user_id == self.user_id, Address.is_deleted == False)
            .order_by(Address.is_default.desc(), Address.created_at.desc())
            .limit(1)
        )
        addr = res.scalars().first()
        if addr and has_valid_coordinates(addr.latitude, addr.longitude):
            self.latitude = addr.latitude
            self.longitude = addr.longitude
        return self.latitude, self.longitude

    async def _load_serviceable_inventory(
        self,
        db: AsyncSession,
    ) -> Tuple[List[Dict[str, Any]], List[Dict[str, Any]], Dict[str, Dict[str, Any]]]:
        lat, lng = await self._resolve_coordinates(db)
        viewer_rev = is_reviewer_payload(self.user_payload)
        viewer_pilot = is_pilot_payload(self.user_payload)

        res = await db.execute(
            select(Store).options(selectinload(Store.owner)).where(Store.is_approved == True)
        )
        all_stores = [
            s for s in res.scalars().all()
            if (s.owner is None or s.owner.is_active)
            and can_viewer_access_cohort(
                viewer_is_rev=viewer_rev,
                viewer_is_pilot=viewer_pilot,
                target_is_rev=is_reviewer_store_id(s.id),
                target_is_pilot=is_pilot_record(s),
            )
        ]

        stores_out: List[Dict[str, Any]] = []
        store_name_map: Dict[str, str] = {}
        store_coords_map: Dict[str, Tuple[Optional[float], Optional[float]]] = {}
        candidate_store_ids: List[str] = []

        if has_valid_coordinates(lat, lng):
            ranked = []
            for s in all_stores:
                if not s.is_online or not has_valid_coordinates(s.latitude, s.longitude):
                    continue
                ok, dist = is_within_service_radius(
                    s.latitude, s.longitude, lat, lng, max_radius_km=resolve_store_delivery_radius_km(s)
                )
                if ok:
                    ranked.append((dist, s))
            ranked.sort(key=lambda pair: pair[0])
            for dist, s in ranked:
                candidate_store_ids.append(s.id)
                store_name_map[s.id] = s.shop_name
                store_coords_map[s.id] = (s.latitude, s.longitude)
                stores_out.append({
                    "id": s.id,
                    "shop_name": s.shop_name,
                    "category": s.category,
                    "village": s.village,
                    "is_online": True,
                    "distance_km": round(float(dist), 2),
                    "latitude": s.latitude,
                    "longitude": s.longitude,
                })
        else:
            for s in all_stores:
                if not s.is_online:
                    continue
                candidate_store_ids.append(s.id)
                store_name_map[s.id] = s.shop_name
                store_coords_map[s.id] = (s.latitude, s.longitude)
                stores_out.append({
                    "id": s.id,
                    "shop_name": s.shop_name,
                    "category": s.category,
                    "village": s.village,
                    "is_online": True,
                    "distance_km": None,
                    "latitude": s.latitude,
                    "longitude": s.longitude,
                })

        products_out: List[Dict[str, Any]] = []
        product_by_id: Dict[str, Dict[str, Any]] = {}
        if candidate_store_ids:
            sp_res = await db.execute(
                select(StoreProduct)
                .options(selectinload(StoreProduct.global_item))
                .where(
                    StoreProduct.store_id.in_(candidate_store_ids),
                    or_(StoreProduct.approval_status == "APPROVED", StoreProduct.approval_status.is_(None)),
                )
            )
            for sp in sp_res.scalars().all():
                d = _sanitize_product_dict(sp, store_name_map, store_coords_map)
                product_by_id[sp.id] = d
                if d["in_stock"]:
                    products_out.append(d)

        return stores_out, products_out, product_by_id

    async def _compute_cart_summary(self, db: AsyncSession) -> Dict[str, Any]:
        stores_out, _, product_by_id = await self._load_serviceable_inventory(db)
        lat, lng = await self._resolve_coordinates(db)
        store_dist_map = {s["id"]: s.get("distance_km") for s in stores_out}

        enriched_items: List[Dict[str, Any]] = []
        by_store: Dict[str, float] = {}
        subtotal = 0.0
        total_qty = 0
        for raw_item in self.cart_items:
            pid = str(raw_item.get("product_id") or raw_item.get("id") or "").strip()
            qty = max(1, int(raw_item.get("quantity") or 1))
            live = product_by_id.get(pid)
            price = float(live["price"]) if live else float(raw_item.get("price") or 0.0)
            name_en = live["name_en"] if live else str(raw_item.get("name_en") or raw_item.get("name") or "Item")
            name_hi = live["name_hi"] if live else str(raw_item.get("name_hi") or name_en)
            unit = str(raw_item.get("unit") or (live["unit"] if live else ""))
            variant_label = raw_item.get("variant_label") or raw_item.get("selected_size") or raw_item.get("variant")
            store_id = str(raw_item.get("store_id") or (live["store_id"] if live else ""))
            store_name = str(raw_item.get("store_name") or (live["store_name"] if live else ""))
            img = (live["image_url"] if live else "") or str(raw_item.get("image_url") or "")
            line_total = round(price * qty, 2)
            subtotal = round(subtotal + line_total, 2)
            total_qty += qty
            if store_id:
                by_store[store_id] = round(by_store.get(store_id, 0.0) + line_total, 2)
            enriched_items.append({
                "product_id": pid,
                "variant_id": raw_item.get("variant_id"),
                "variant_label": variant_label,
                "name_en": name_en,
                "name_hi": name_hi,
                "unit": unit,
                "price": price,
                "quantity": qty,
                "line_total": line_total,
                "image_url": img,
                "store_id": store_id,
                "store_name": store_name,
            })

        delivery_fee: Optional[float] = 0.0 if not enriched_items else None
        platform_fee = float(settings.PLATFORM_FEE) if enriched_items else 0.0
        total_amount = round(subtotal + platform_fee, 2) if enriched_items else 0.0
        if enriched_items and has_valid_coordinates(lat, lng):
            sum_delivery = 0.0
            all_known = True
            for sid in by_store.keys():
                dist = store_dist_map.get(sid)
                if dist is None:
                    all_known = False
                    break
                sum_delivery += calculate_delivery_fee(float(dist))
            if all_known:
                delivery_fee = round(sum_delivery, 2)
                total_amount = round(subtotal + delivery_fee + platform_fee, 2)

        return {
            "items": enriched_items,
            "item_count": total_qty,
            "subtotal": subtotal,
            "delivery_fee": delivery_fee,
            "platform_fee": platform_fee,
            "total_amount": total_amount,
            "location_confirmed": has_valid_coordinates(lat, lng),
        }


def get_tool_declarations_for_gemini() -> List[Dict[str, Any]]:
    """Gemini Live `functionDeclarations` matching OpenAI/Groq schemas."""
    return [
        {
            "name": "search_products",
            "description": (
                "Search approved, in-stock products from nearby serviceable stores. "
                "Call ONLY when the customer asks for a product, category, price, recommendation, or variant — never on greetings."
            ),
            "behavior": "NON_BLOCKING",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "query": {"type": "STRING", "description": "Product name, type, color, occasion, brand, or Hindi/English term"},
                    "category": {"type": "STRING", "description": "Optional category filter such as Fashion, Footwear, Electronics, Grocery"},
                    "max_budget": {"type": "NUMBER", "description": "Optional maximum price in INR"},
                    "pack_size": {"type": "STRING", "description": "Optional pack size or quantity e.g. '1 kg', '500 g', 'L'"},
                },
                "required": ["query"],
            },
        },
        {
            "name": "compare_products",
            "description": "Compare 2 to 4 products by price, unit, brand, stock, specifications, and warranty.",
            "behavior": "NON_BLOCKING",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "queries_or_ids": {
                        "type": "ARRAY",
                        "items": {"type": "STRING"},
                        "description": "Product IDs or names to compare",
                    },
                },
                "required": ["queries_or_ids"],
            },
        },
        {
            "name": "get_product_details",
            "description": "Get verified specifications, variants/sizes/colors, and warranty info for a specific product.",
            "behavior": "NON_BLOCKING",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "product_id_or_name": {"type": "STRING"},
                },
                "required": ["product_id_or_name"],
            },
        },
        {
            "name": "find_nearby_stores",
            "description": "Find approved local stores delivering to the customer's selected location.",
            "behavior": "NON_BLOCKING",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "category": {"type": "STRING", "description": "Optional category filter"},
                },
            },
        },
        {
            "name": "get_cart",
            "description": "Inspect and display the customer's current shopping cart with itemized prices, delivery charge, ₹3 platform fee, and total.",
            "behavior": "NON_BLOCKING",
            "parameters": {"type": "OBJECT", "properties": {}},
        },
        {
            "name": "add_to_cart",
            "description": "Add a confirmed product to the customer's shopping cart after checking real stock. Only call when user confirms or explicitly asks to add.",
            "behavior": "NON_BLOCKING",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "product_id_or_name": {"type": "STRING"},
                    "quantity": {"type": "INTEGER", "description": "Pack count >= 1"},
                    "variant_id": {"type": "STRING"},
                },
                "required": ["product_id_or_name"],
            },
        },
        {
            "name": "update_cart_item",
            "description": "Update quantity of an item already in the customer's cart.",
            "behavior": "NON_BLOCKING",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "product_id_or_name": {"type": "STRING"},
                    "quantity": {"type": "INTEGER"},
                },
                "required": ["product_id_or_name", "quantity"],
            },
        },
        {
            "name": "remove_cart_item",
            "description": "Remove an item from the customer's cart.",
            "behavior": "NON_BLOCKING",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "product_id_or_name": {"type": "STRING"},
                },
                "required": ["product_id_or_name"],
            },
        },
        {
            "name": "get_monthly_grocery_plan",
            "description": "Fetch the customer's saved Monthly Grocery / Ration plan lists and current prices.",
            "behavior": "NON_BLOCKING",
            "parameters": {"type": "OBJECT", "properties": {}},
        },
        {
            "name": "track_order",
            "description": "Fetch ONLY this signed-in customer's real order history, active order status, item count, total, delivery PIN, and runner ETA.",
            "behavior": "NON_BLOCKING",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "order_id": {"type": "STRING", "description": "Optional order ID"},
                },
            },
        },
        {
            "name": "get_order_status",
            "description": "Alias for track_order: check this customer's live order status, item count, total, delivery PIN, and shop/rider names.",
            "behavior": "NON_BLOCKING",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "order_id": {"type": "STRING", "description": "Optional order ID"},
                },
            },
        },
        {
            "name": "repeat_last_order",
            "description": "Fetch items from the customer's most recent delivered order and show currently available in-stock cards for easy re-adding. Never places an order.",
            "behavior": "NON_BLOCKING",
            "parameters": {"type": "OBJECT", "properties": {}},
        },
        {
            "name": "get_platform_info",
            "description": (
                "Fast local lookup of verified Apna GaonBazaar facts from apna_gaonbazaar_kb.json. "
                "Topics: overview, gaon_dukaan, gaon_mitra, categories, delivery_area_fees, ordering_cart, "
                "tracking, payments, cancellations, returns_refunds, login_privacy_deletion, support_grievance, bolo_capabilities."
            ),
            "behavior": "NON_BLOCKING",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "topic": {"type": "STRING", "description": "Topic ID or natural question about Apna GaonBazaar"},
                },
                "required": ["topic"],
            },
        },
        {
            "name": "check_catalog_facets",
            "description": (
                "Lightweight live catalog facet check for broad multi-variant categories "
                "(Fashion/shirts/t-shirts/jeans/kurtis/sarees/clothing, Footwear/shoes/slippers, Mobiles/phones, Laptops, Electronics). "
                "Call FIRST before search_products on broad queries with no audience/color/size/budget filter to discover which "
                "audience groups (Men, Women, Kids), colors, sizes, and price range are actually in stock. Shows ZERO cards."
            ),
            "behavior": "NON_BLOCKING",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "query": {"type": "STRING", "description": "Broad item or category word e.g. 'shirt', 'shoes', 'clothes', 'phone'"},
                    "category": {"type": "STRING", "description": "Optional category e.g. 'Fashion', 'Footwear', 'Mobiles'"},
                },
                "required": ["query"],
            },
        },
        {
            "name": "get_gaonbazaar_knowledge",
            "description": "Look up verified Apna GaonBazaar policies, delivery rules, payment methods, 120s cancellation policy, Vendor/Runner onboarding, or app guidance.",
            "behavior": "NON_BLOCKING",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "query": {"type": "STRING"},
                },
                "required": ["query"],
            },
        },
        {
            "name": "open_app_screen",
            "description": "Navigate user to checkout, cart, orders, stores, monthly_ration, or support screen for manual review. Never places an order.",
            "behavior": "NON_BLOCKING",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "screen": {
                        "type": "STRING",
                        "enum": ["cart", "checkout", "orders", "stores", "monthly_ration", "support"],
                    },
                },
                "required": ["screen"],
            },
        },
    ]


def get_tool_declarations_for_openai() -> List[Dict[str, Any]]:
    """OpenAI/Groq-compatible tool schema generated from single source of truth."""
    def _lower_schema(node: Any) -> Any:
        if isinstance(node, dict):
            out = {}
            for k, v in node.items():
                if k == "type" and isinstance(v, str):
                    out[k] = v.lower()
                else:
                    out[k] = _lower_schema(v)
            return out
        if isinstance(node, list):
            return [_lower_schema(x) for x in node]
        return node

    tools = []
    for fd in get_tool_declarations_for_gemini():
        tools.append({
            "type": "function",
            "function": {
                "name": fd["name"],
                "description": fd["description"],
                "parameters": _lower_schema(fd["parameters"]),
            },
        })
    return tools


def _find_product_match(
    term: str,
    products: List[Dict[str, Any]],
    shown: Optional[List[Dict[str, Any]]] = None,
) -> Optional[Dict[str, Any]]:
    raw = (term or "").strip()
    if not raw:
        return None
    for pool in (shown or [], products):
        for p in pool:
            if str(p.get("id")) == raw:
                return p
    parsed = parse_ai_shopping_query(raw, products)
    cand = parsed.get("matched_product")
    if isinstance(cand, dict) and cand.get("id"):
        return cand
    low = raw.lower()
    for p in products:
        if low in str(p.get("name_en") or "").lower() or low in str(p.get("name_hi") or "").lower():
            return p
    return None


_BROAD_FAMILY_MAP: List[Tuple[re.Pattern, str]] = [
    (
        re.compile(
            r"\b(shirt|shirts|t-?shirt|tshirts?|top|tops|kurti|kurtis|kurta|kurtas|saree|sarees|sari|"
            r"jeans|pant|pants|trouser|clothes|clothing|apparel|fashion|wear|kapde|kapda|dress|dresses)\b|"
            r"शर्ट|साट|टी-?शर्ट|टीशर्ट|कुर्ती|कुर्ता|साड़ी|जींस|कपड़े|कपड़ा|फ़ैशन|फैशन|पोशाक",
            re.IGNORECASE,
        ),
        "Fashion",
    ),
    (
        re.compile(
            r"\b(shoe|shoes|sandal|sandals|slipper|slippers|chappal|footwear|boot|boots|juta|joota|jooti)\b|"
            r"जूते|जूता|चप्पल|सैंडल|फुटवियर",
            re.IGNORECASE,
        ),
        "Footwear",
    ),
    (
        re.compile(
            r"\b(phone|phones|mobile|mobiles|smartphone|smartphones|handset)\b|मोबाइल|फोन|स्मार्टफोन",
            re.IGNORECASE,
        ),
        "Mobiles",
    ),
    (
        re.compile(
            r"\b(laptop|laptops|computer|notebook)\b|लैपटॉप|कंप्यूटर",
            re.IGNORECASE,
        ),
        "Laptops",
    ),
    (
        re.compile(
            r"\b(tv|television|speaker|electronics|gadget|inverter|camera|cctv)\b|टीवी|इलेक्ट्रॉनिक्स|स्पीकर",
            re.IGNORECASE,
        ),
        "Electronics",
    ),
]

_AUDIENCE_FILTER_RE = re.compile(
    r"\b(men|mens|men's|man|male|gent|gents|boy|boys|aadmi|ladke|purush|"
    r"women|womens|women's|woman|female|lady|ladies|girl|girls|aurat|mahila|ladki|"
    r"kid|kids|kids'|child|children|bacche|bachche|bacchon|unisex)\b|"
    r"आदमी|पुरुष|लड़के|महिला|औरत|लड़की|बच्चे|बच्चों|किड्स|मेन|वुमन|विमेन",
    re.IGNORECASE,
)

_SPECIFIC_FILTER_RE = re.compile(
    r"\b(black|white|blue|red|green|yellow|pink|navy|grey|gray|brown|indigo|orange|gold|silver|"
    r"size\s*[xsml0-9]|uk\s*\d|small|medium|large|xl|xxl|30|32|34|36|38|40|42|"
    r"under|below|upto|up to|within|less than|rs\.?|inr|₹|show all|all|sab|sari|sabhi|any|anything|koi bhi)\b|"
    r"काला|काले|सफेद|सफ़ेद|नीला|लाल|हरा|पीला|गुलाबी|ब्राउन|भूरा|साइज़|साइज|रंग|अंडर|कम|तक|"
    r"सब दिखाओ|सारे दिखाओ|सभी दिखाओ|सब|सभी|कोई भी",
    re.IGNORECASE,
)


def detect_broad_clarify_category(query: str, explicit_category: str = "") -> Optional[str]:
    text = f"{query or ''} {explicit_category or ''}".strip()
    if not text:
        return None
    for pat, cat in _BROAD_FAMILY_MAP:
        if pat.search(text):
            return cat
    low_cat = (explicit_category or "").strip().lower()
    if low_cat in ("fashion", "clothing", "footwear", "mobiles", "laptops", "electronics"):
        return explicit_category.strip().capitalize()
    return None


def _has_already_clarified_recently(history: Optional[List[Dict[str, Any]]]) -> bool:
    """Guarantees at most ONE round of clarification (never interrogate 2-4 rounds in a row)."""
    for h in (history or [])[-4:]:
        if h.get("role") == "assistant":
            txt = str(h.get("text") or "").lower()
            if ("?" in txt or "？" in txt) and any(
                tok in txt
                for tok in ("men", "women", "kids", "budget", "color", "colour", "size", "बजट", "रंग", "साइज़", "साइज", "बच्चों", "महिला", "पुरुष", "किसके")
            ):
                return True
    return False


def _detect_item_audiences(item: Dict[str, Any]) -> List[str]:
    blob = " ".join([
        str(item.get("name_en") or ""),
        str(item.get("name_hi") or ""),
        str(item.get("subcategory") or ""),
        str(item.get("tags") or ""),
    ]).lower()
    found: List[str] = []
    if re.search(r"\b(men|men's|mens|gents|male)\b|पुरुष|मेन", blob):
        found.append("Men")
    if re.search(r"\b(women|women's|womens|ladies|saree|kurti|female)\b|महिला|साड़ी|कुर्ती|विमेन|वुमन", blob):
        found.append("Women")
    if re.search(r"\b(kid|kids|kids'|child|children|boy|boys|girl|girls)\b|बच्चों|किड्स", blob):
        found.append("Kids")
    return found


def compute_live_catalog_facets(
    products_out: List[Dict[str, Any]],
    *,
    query: str,
    category: str = "",
) -> Dict[str, Any]:
    target_cat = detect_broad_clarify_category(query, category)
    if not target_cat:
        return {"should_clarify": False, "category": None, "matched_count": 0, "audience_groups": []}

    cat_low = target_cat.lower()
    cat_items = [
        p for p in products_out
        if str(p.get("category") or "").strip().lower() == cat_low
    ]
    if not cat_items:
        return {"should_clarify": False, "category": target_cat, "matched_count": 0, "audience_groups": []}

    audiences_set: set[str] = set()
    colors_set: set[str] = set()
    sizes_set: set[str] = set()
    prices: List[float] = []
    for p in cat_items:
        for aud in _detect_item_audiences(p):
            audiences_set.add(aud)
        price_val = float(p.get("price") or 0.0)
        if price_val > 0:
            prices.append(price_val)
        for v in (p.get("variants") or []):
            if isinstance(v, dict):
                col = str(v.get("colour") or v.get("color") or "").strip()
                sz = str(v.get("size") or v.get("ram") or v.get("storage") or "").strip()
                if col:
                    colors_set.add(col)
                if sz:
                    sizes_set.add(sz)

    # Canonical display order while ONLY including audiences actually present in stock!
    aud_order = [a for a in ("Men", "Women", "Kids") if a in audiences_set]
    colors = sorted(colors_set)[:6]
    sizes = sorted(sizes_set)[:6]
    price_range = {"min": round(min(prices)), "max": round(max(prices))} if prices else None
    should_clarify = len(aud_order) >= 2 or len(cat_items) >= 4

    if aud_order:
        if len(aud_order) == 2:
            aud_label_hi = f"{aud_order[0]} या {aud_order[1]}"
            aud_label_en = f"{aud_order[0]} or {aud_order[1]}"
        else:
            aud_label_hi = ", ".join(aud_order[:-1]) + f" या {aud_order[-1]}"
            aud_label_en = ", ".join(aud_order[:-1]) + f", or {aud_order[-1]}"
        q_hi = f"{aud_label_hi} के लिए देख रहे हैं — कोई color, size या budget भी बताएँ?"
        q_en = f"Is that for {aud_label_en} — any color, size, or budget in mind?"
    else:
        q_hi = "कोई खास budget, color या size चाहिए?"
        q_en = "Any budget, brand, or size preference in mind?"

    return {
        "category": target_cat,
        "matched_count": len(cat_items),
        "audience_groups": aud_order,
        "colors": colors,
        "sizes": sizes,
        "price_range": price_range,
        "should_clarify": should_clarify,
        "suggested_question_hi": q_hi,
        "suggested_question_en": q_en,
    }


def _should_block_broad_turn1(
    *,
    query: str,
    category: str,
    max_budget: Any,
    history: Optional[List[Dict[str, Any]]],
    products_out: List[Dict[str, Any]],
) -> Optional[Dict[str, Any]]:
    if max_budget is not None:
        return None
    target_cat = detect_broad_clarify_category(query, category)
    if not target_cat:
        return None
    q_low = (query or "").strip().lower()
    if _AUDIENCE_FILTER_RE.search(q_low) or _SPECIFIC_FILTER_RE.search(q_low):
        return None
    if _has_already_clarified_recently(history):
        return None
    facets = compute_live_catalog_facets(products_out, query=query, category=target_cat)
    if not facets.get("should_clarify"):
        return None
    return facets


async def execute_bolo_tool(
    *,
    name: str,
    args: Optional[Dict[str, Any]],
    ctx: BoloToolContext,
    db: AsyncSession,
) -> Dict[str, Any]:
    """Executes an authorized Bolo tool and appends corresponding UI events onto ctx.ui_events."""
    tool_name = (name or "").strip()
    params = args if isinstance(args, dict) else {}

    # Strict backend enforcement: Bolo can NEVER place orders, pay, or submit OTPs.
    if tool_name in FORBIDDEN_PAYMENT_TOOLS or any(k in tool_name for k in ("pay", "checkout_submit", "otp", "place_order")):
        return {
            "allowed": False,
            "error": "autonomous_order_forbidden",
            "message": "Customer must personally review checkout and authorize payment or order placement.",
        }

    if tool_name == "get_platform_info":
        topic = str(params.get("topic") or params.get("query") or "overview")
        return get_platform_info(topic, max_items=3)

    if tool_name == "check_catalog_facets":
        q = str(params.get("query") or "").strip()
        cat = str(params.get("category") or "").strip()
        _, products_out, product_by_id = await ctx._load_serviceable_inventory(db)
        return compute_live_catalog_facets(products_out, query=q, category=cat)

    if tool_name == "get_gaonbazaar_knowledge":
        q = str(params.get("query") or "")
        facts = retrieve_gaonbazaar_knowledge(q, max_items=3)
        return {
            "facts": [{"title": f["title"], "en": f["fact_en"], "hi": f["fact_hi"]} for f in facts],
        }

    if tool_name == "find_nearby_stores":
        stores_out, _, _ = await ctx._load_serviceable_inventory(db)
        cat = str(params.get("category") or "").strip().lower()
        filtered = [
            s for s in stores_out
            if not cat or cat in str(s.get("category") or "").lower() or cat in str(s.get("shop_name") or "").lower()
        ]
        show = (filtered or stores_out)[:8]
        if show:
            ctx.ui_events.append({"type": "store_cards", "stores": show})
        return {"stores": show, "count": len(show)}

    if tool_name == "search_products":
        q = str(params.get("query") or "").strip()
        max_budget = params.get("max_budget")
        cat = str(params.get("category") or "").strip().lower()
        pack = str(params.get("pack_size") or "").strip()
        _, products_out, product_by_id = await ctx._load_serviceable_inventory(db)
        # Dynamic Clarify-First: on Turn 1 of a broad multi-variant category with zero filters,
        # inspect live stock facets and ask AT MOST ONE concise question (0 premature cards).
        clarify_facets = _should_block_broad_turn1(
            query=q,
            category=cat,
            max_budget=max_budget,
            history=ctx.history,
            products_out=products_out,
        )
        if clarify_facets is not None:
            return {
                "needs_clarification": True,
                "category": clarify_facets["category"],
                "audience_groups": clarify_facets["audience_groups"],
                "colors": clarify_facets["colors"],
                "sizes": clarify_facets["sizes"],
                "price_range": clarify_facets["price_range"],
                "suggested_question_hi": clarify_facets["suggested_question_hi"],
                "suggested_question_en": clarify_facets["suggested_question_en"],
                "count": 0,
                "products": [],
                "instruction": "Do NOT list products yet. Ask ONE short warm clarifying question mentioning ALL available audience_groups (and optional color/size/budget).",
            }
        pool = [
            p for p in products_out
            if (not cat or cat in str(p.get("category") or "").lower() or cat in str(p.get("subcategory") or "").lower())
            and (max_budget is None or float(p.get("price") or 0.0) <= float(max_budget))
        ]
        full_q = re.sub(r"साट", "shirt", f"{q} {pack}".strip())
        parsed = parse_ai_shopping_query(full_q, pool)
        cands = [
            c for c in (parsed.get("candidate_products") or [])
            if isinstance(c, dict) and c.get("id")
        ]
        if not cands and isinstance(parsed.get("matched_product"), dict):
            cands = [parsed["matched_product"]]
        if not cands and q:
            low_q = re.sub(r"साट", "shirt", q.lower())
            cands = [
                p for p in pool
                if low_q in str(p.get("name_en") or "").lower()
                or low_q in str(p.get("name_hi") or "").lower()
                or low_q in str(p.get("aliases") or "").lower()
                or low_q in str(p.get("brand") or "").lower()
                or low_q in str(p.get("subcategory") or "").lower()
            ][:6]
        if not cands and re.search(r"\b(show all|all|sab|sabhi|any)\b|सब दिखाओ|सारे दिखाओ|सभी दिखाओ|कोई भी", q.lower()):
            cands = pool[:6]
        cands = [product_by_id.get(str(c["id"]), c) for c in cands[:6]]
        ctx.last_shown_products = cands
        if cands:
            ctx.ui_events.append({"type": "product_cards", "query": full_q, "products": cands})
        return {
            "query": full_q,
            "count": len(cands),
            "products": [
                {
                    "id": p["id"],
                    "name_en": p["name_en"],
                    "name_hi": p["name_hi"],
                    "price": p["price"],
                    "unit": p["unit"],
                    "brand": p.get("brand"),
                    "category": p.get("category"),
                    "store_name": p.get("store_name"),
                    "stock_quantity": p.get("stock_quantity"),
                    "variants": p.get("variants") or [],
                    "specifications": _extract_specs_summary(p),
                    "warranty_info": p.get("warranty_info"),
                }
                for p in cands
            ],
        }

    if tool_name == "compare_products":
        terms = params.get("queries_or_ids") or []
        _, products_out, product_by_id = await ctx._load_serviceable_inventory(db)
        compared = []
        seen = set()
        for t in terms[:4]:
            m = product_by_id.get(str(t)) or _find_product_match(str(t), products_out, ctx.last_shown_products)
            if m and m["id"] not in seen:
                seen.add(m["id"])
                compared.append(m)
        if compared:
            ctx.last_shown_products = compared
            ctx.ui_events.append({"type": "product_cards", "query": "compare", "products": compared})
        return {
            "compared": [
                {
                    "id": p["id"],
                    "name_en": p["name_en"],
                    "price": p["price"],
                    "unit": p["unit"],
                    "brand": p.get("brand"),
                    "stock_quantity": p.get("stock_quantity"),
                    "specifications": p.get("specifications") or {},
                    "warranty_info": p.get("warranty_info"),
                    "store_name": p.get("store_name"),
                }
                for p in compared
            ]
        }

    if tool_name == "get_product_details":
        term = str(params.get("product_id_or_name") or "").strip()
        _, products_out, product_by_id = await ctx._load_serviceable_inventory(db)
        m = product_by_id.get(term) or _find_product_match(term, products_out, ctx.last_shown_products)
        if not m:
            return {"found": False}
        ctx.ui_events.append({"type": "product_cards", "query": m["name_en"], "products": [m]})
        return {
            "found": True,
            "product": {
                "id": m["id"],
                "name_en": m["name_en"],
                "name_hi": m["name_hi"],
                "price": m["price"],
                "mrp": m.get("mrp"),
                "unit": m["unit"],
                "brand": m.get("brand"),
                "category": m.get("category"),
                "stock_quantity": m.get("stock_quantity"),
                "variants": m.get("variants") or [],
                "specifications": m.get("specifications") or {},
                "warranty_info": m.get("warranty_info"),
                "return_policy_summary": m.get("return_policy_summary"),
                "store_name": m.get("store_name"),
            },
        }

    if tool_name == "get_cart":
        summary = await ctx._compute_cart_summary(db)
        ctx.ui_events.append({"type": "cart_snapshot", "cart": summary})
        return summary

    if tool_name == "add_to_cart":
        term = str(params.get("product_id_or_name") or "").strip()
        qty = max(1, min(99, int(params.get("quantity") or 1)))
        variant_id = str(params.get("variant_id") or "").strip() or None
        _, products_out, product_by_id = await ctx._load_serviceable_inventory(db)
        m = product_by_id.get(term) or _find_product_match(term, products_out, ctx.last_shown_products)
        if not m or not m.get("in_stock") or int(m.get("stock_quantity") or 0) <= 0:
            return {"success": False, "error": "Product unavailable or out of stock."}
        variants = m.get("variants") or []
        if variants and not variant_id:
            return {
                "success": False,
                "needs_variant_selection": True,
                "product": {"id": m["id"], "name_en": m["name_en"], "variants": variants},
                "message": "Ask customer which size/variant they prefer before adding.",
            }
        stock_avail = int(m.get("stock_quantity") or 1)
        qty = min(qty, stock_avail)
        existing = next(
            (c for c in ctx.cart_items if str(c.get("product_id") or c.get("id")) == m["id"] and (c.get("variant_id") or None) == variant_id),
            None,
        )
        if existing is not None:
            existing["quantity"] = min(stock_avail, int(existing.get("quantity") or 1) + qty)
        else:
            ctx.cart_items.append({
                "product_id": m["id"],
                "variant_id": variant_id,
                "name_en": m["name_en"],
                "name_hi": m["name_hi"],
                "unit": m["unit"],
                "price": m["price"],
                "quantity": qty,
                "store_id": m["store_id"],
                "store_name": m["store_name"],
                "image_url": m["image_url"],
            })
        summary = await ctx._compute_cart_summary(db)
        ctx.ui_events.append({
            "type": "cart_mutation",
            "operation": "add",
            "product": m,
            "variant_id": variant_id,
            "quantity": qty,
            "cart": summary,
        })
        ctx.ui_events.append({"type": "cart_snapshot", "cart": summary})
        return {"success": True, "added": {"name_en": m["name_en"], "quantity": qty, "price": m["price"]}, "cart": summary}

    if tool_name == "update_cart_item":
        term = str(params.get("product_id_or_name") or "").strip().lower()
        qty = int(params.get("quantity") or 1)
        target = next(
            (c for c in ctx.cart_items if str(c.get("product_id") or c.get("id")).lower() == term or term in str(c.get("name_en") or "").lower() or term in str(c.get("name_hi") or "").lower()),
            None,
        )
        if not target:
            return {"success": False, "error": "Item not currently in cart."}
        if qty <= 0:
            ctx.cart_items.remove(target)
        else:
            target["quantity"] = min(99, qty)
        summary = await ctx._compute_cart_summary(db)
        ctx.ui_events.append({
            "type": "cart_mutation",
            "operation": "update",
            "product_id": target.get("product_id") or target.get("id"),
            "quantity": max(0, qty),
            "cart": summary,
        })
        ctx.ui_events.append({"type": "cart_snapshot", "cart": summary})
        return {"success": True, "cart": summary}

    if tool_name == "remove_cart_item":
        term = str(params.get("product_id_or_name") or "").strip().lower()
        target = next(
            (c for c in ctx.cart_items if str(c.get("product_id") or c.get("id")).lower() == term or term in str(c.get("name_en") or "").lower() or term in str(c.get("name_hi") or "").lower()),
            None,
        )
        if not target:
            return {"success": False, "error": "Item not found in cart."}
        ctx.cart_items.remove(target)
        summary = await ctx._compute_cart_summary(db)
        ctx.ui_events.append({
            "type": "cart_mutation",
            "operation": "remove",
            "product_id": target.get("product_id") or target.get("id"),
            "cart": summary,
        })
        ctx.ui_events.append({"type": "cart_snapshot", "cart": summary})
        return {"success": True, "cart": summary}

    if tool_name == "get_monthly_grocery_plan":
        if not ctx.user_id:
            return {"lists": []}
        res = await db.execute(
            select(MonthlyRationList)
            .options(selectinload(MonthlyRationList.items))
            .where(MonthlyRationList.user_id == ctx.user_id)
        )
        lists_out = [
            {
                "id": rl.id,
                "name": rl.name,
                "item_count": len(rl.items),
                "items": [
                    {
                        "name": getattr(it, "product_name", None) or getattr(it, "item_name", None) or "Item",
                        "quantity": getattr(it, "quantity", 1),
                    }
                    for it in (rl.items or [])[:12]
                ],
            }
            for rl in res.scalars().all()
        ]
        return {"lists": lists_out}

    if tool_name in ("track_order", "get_order_status"):
        if not ctx.user_id:
            return {"orders": [], "count": 0}
        target_order_id = str(params.get("order_id") or "").strip()
        stmt = (
            select(Order)
            .options(selectinload(Order.store), selectinload(Order.runner), selectinload(Order.items))
            .where(
                Order.customer_id == ctx.user_id,
                (Order.payment_method == "COD") | (Order.payment_status.in_(("PAID", "REFUNDED", "PARTIALLY_REFUNDED"))),
            )
            .order_by(Order.placed_at.desc())
            .limit(5)
        )
        res = await db.execute(stmt)
        orders_out = []
        for o in res.scalars().all():
            if target_order_id and target_order_id not in (str(o.id), str(o.order_id or "")):
                continue
            eta_min = None
            if o.runner and has_valid_coordinates(o.runner.current_latitude, o.runner.current_longitude) and has_valid_coordinates(ctx.latitude, ctx.longitude):
                d = calculate_haversine_distance(o.runner.current_latitude, o.runner.current_longitude, ctx.latitude, ctx.longitude)
                eta_min = estimate_delivery_minutes(d)
            item_cnt = sum(int(getattr(it, "quantity", 1) or 1) for it in (o.items or []))
            orders_out.append({
                "id": o.id,
                "order_id": o.order_id or o.id,
                "store_name": o.store.shop_name if o.store else None,
                "runner_name": o.runner.full_name if o.runner else None,
                "item_count": item_cnt,
                "status": o.status,
                "total_amount": o.total_amount,
                "payment_method": o.payment_method,
                "payment_status": o.payment_status,
                "delivery_otp": o.delivery_otp if str(o.status or "").upper() in ("OUT_FOR_DELIVERY", "PICKED_UP", "RUNNER_ASSIGNED") else None,
                "eta_minutes": eta_min,
            })
        if orders_out:
            ctx.ui_events.append({"type": "order_cards", "orders": orders_out})
        return {"orders": orders_out, "count": len(orders_out)}

    if tool_name == "repeat_last_order":
        if not ctx.user_id:
            return {"found": False, "items": []}
        res = await db.execute(
            select(Order)
            .options(selectinload(Order.items), selectinload(Order.store))
            .where(
                Order.customer_id == ctx.user_id,
                Order.status == "DELIVERED",
            )
            .order_by(Order.placed_at.desc())
            .limit(1)
        )
        last_ord = res.scalars().first()
        if not last_ord or not last_ord.items:
            return {"found": False, "items": []}
        _, _, product_by_id = await ctx._load_serviceable_inventory(db)
        cards: List[Dict[str, Any]] = []
        unavailable: List[str] = []
        for oi in last_ord.items[:6]:
            pid = str(getattr(oi, "product_id", "") or "")
            live = product_by_id.get(pid)
            if live and live.get("in_stock"):
                cards.append({**live, "requested_count": int(getattr(oi, "quantity", 1) or 1)})
            else:
                unavailable.append(str(getattr(oi, "product_name", None) or "Item"))
        if cards:
            ctx.last_shown_products = cards
            ctx.ui_events.append({"type": "product_cards", "query": "repeat_last_order", "products": cards})
        return {
            "found": True,
            "order_id": last_ord.order_id or last_ord.id,
            "store_name": last_ord.store.shop_name if last_ord.store else "",
            "available_count": len(cards),
            "unavailable_items": unavailable,
            "products": [
                {"name_en": p["name_en"], "price": p["price"], "unit": p["unit"]}
                for p in cards
            ],
        }

    if tool_name == "open_app_screen":
        scr = str(params.get("screen") or "").strip().lower()
        if scr not in ALLOWED_NAV_SCREENS:
            return {"success": False, "error": "Unsupported navigation target"}
        ctx.ui_events.append({"type": "navigate", "screen": scr})
        return {
            "success": True,
            "screen": scr,
            "note": "If checkout opened, customer must personally review and confirm the order.",
        }

    return {"error": f"Unknown tool: {tool_name}"}
