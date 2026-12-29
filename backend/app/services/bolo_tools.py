"""Dynamic authenticated application tools for Bolo across Gemini Live, Groq, and REST."""
import json
import re
import time as _mono_time
from typing import Any, Dict, List, Optional, Tuple

from sqlalchemy import func, or_
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.future import select
from sqlalchemy.orm import selectinload

from app.core.config import settings
from app.models.base import Address, GlobalCatalogItem, MonthlyRationList, Order, Store, StoreProduct, User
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


# Short read-only TTL cache storing plain immutable dicts (NEVER ORM instances).
_INVENTORY_CACHE_TTL_SEC = 25.0
_INVENTORY_TTL_CACHE: Dict[Tuple[str, Optional[float], Optional[float]], Tuple[float, List[Dict[str, Any]], List[Dict[str, Any]], Dict[str, Dict[str, Any]]]] = {}


def reset_bolo_inventory_cache() -> None:
    """Clears the read-only Bolo inventory TTL cache (used in tests or stock refreshes)."""
    _INVENTORY_TTL_CACHE.clear()


def normalize_whisper_shopping_text(text: str) -> str:
    """Normalizes common Whisper Hindi/Hinglish phonetic glitches cleanly without over-fitting."""
    s = (text or "").strip()
    if not s:
        return ""
    s = re.sub(r"एक\s*(?:केज़े|केजे|केजी|के\.?जी\.?|किलो)", "1 kg", s, flags=re.IGNORECASE)
    s = re.sub(r"(\d+(?:\.\d+)?)\s*(?:केज़े|केजे|केजी|के\.?जी\.?|किलो)", r"\1 kg", s, flags=re.IGNORECASE)
    s = re.sub(r"(?:केज़े|केजे|केजी|किलो)", "kg", s, flags=re.IGNORECASE)
    s = re.sub(r"चाई|चाइ|चाहिये", "chahiye", s, flags=re.IGNORECASE)
    s = re.sub(r"साट|शट", "shirt", s, flags=re.IGNORECASE)
    # Only normalize 'कार्ड' -> 'cart' when clearly shopping-cart context.
    s = re.sub(r"कार्ड\s*(में|मे|दिखा|खोल|से|खाली|चेक)", r"cart \1", s, flags=re.IGNORECASE)
    return re.sub(r"\s+", " ", s).strip()


_EXPLICIT_ADD_RE = re.compile(
    r"\b(add|add all|add it|add them|daal do|dal do|daalo|dalo|daal de|dal de|jod do|jodo|jod de|"
    r"rakh do|rakho|le lo|le lu|le loon|pack kar|pack karo|put in cart|to cart|in cart|"
    r"sab add|sab cart|sab daal|sab jod|haan daal|han daal|haan jod|han jod|haan add|yes add|ok add)\b|"
    r"जोड़\s*दो|जोड़ो|जोड़\s*दे|डाल\s*दो|डालो|डाल\s*दे|रख\s*दो|ले\s*लूँ|ले\s*लो|ऐड\s*कर|एड\s*कर|पैक\s*कर",
    re.IGNORECASE,
)
_BROWSE_ONLY_RE = re.compile(
    r"\b(dikhao|dikha|show|search|find|batao|dekho|dekhna|rate|price|kitne|kitna)\b|दिखाओ|दिखा|बताओ|देखना|कितने|दाम",
    re.IGNORECASE,
)
_SHORT_CONFIRM_RE = re.compile(
    r"^(yes|yeah|yep|haan|han|ha|ok|okay|sure|kar do|kardo|theek hai|thik hai|add|हाँ|हां|जी हाँ|जी|ठीक है|कर दो|हाँ जोड़ दो|हाँ डाल दो)[.!?। ]*$",
    re.IGNORECASE,
)


def has_explicit_add_command(text: str, *, has_pending_context: bool = False) -> bool:
    """True ONLY when customer explicitly commands adding to cart (never on bare 'chahiye'/'dikhao'/'1 kg atta')."""
    raw = normalize_whisper_shopping_text(text)
    if not raw:
        return False
    low = raw.lower().strip()
    if _EXPLICIT_ADD_RE.search(low):
        return True
    if has_pending_context and _SHORT_CONFIRM_RE.match(low):
        return True
    return False


def _extract_pack_signature(text: str) -> Optional[Tuple[str, float]]:
    """Extracts normalized `(family, base_value)` like `('mass', 1000.0)` for '1 kg' or `('vol', 500.0)` for '500 ml'."""
    low = normalize_whisper_shopping_text(text).lower()
    m = re.search(r"(\d+(?:\.\d+)?)\s*(kg|kilo|g|gm|gram|l|lt|ltr|litre|liter|ml)\b", low)
    if not m:
        return None
    val = float(m.group(1))
    unit = m.group(2)
    if unit in ("kg", "kilo"):
        return ("mass", val * 1000.0)
    if unit in ("g", "gm", "gram"):
        return ("mass", val)
    if unit in ("l", "lt", "ltr", "litre", "liter"):
        return ("vol", val * 1000.0)
    if unit == "ml":
        return ("vol", val)
    return None


def _pack_matches_request(requested_pack: Optional[str], product_unit: str) -> bool:
    if not requested_pack:
        return True
    req_sig = _extract_pack_signature(requested_pack)
    prod_sig = _extract_pack_signature(product_unit)
    if req_sig is None or prod_sig is None:
        return True
    return req_sig[0] == prod_sig[0] and abs(req_sig[1] - prod_sig[1]) < 1.0


def _sanitize_product_dict_from_row(row: Any) -> Dict[str, Any]:
    """Converts a pure scalar StoreProduct+Store+GlobalCatalogItem row into an immutable plain dict."""
    raw_dp = getattr(row, "display_price", None)
    cust_price = float(raw_dp if raw_dp is not None else (row.customer_price if row.customer_price is not None else row.price))
    img = (row.sp_image_url or "").strip()
    if is_legacy_bad_image_url(img) and (row.gc_image_url or "").strip():
        if not is_legacy_bad_image_url(row.gc_image_url):
            img = row.gc_image_url.strip()
    if is_legacy_bad_image_url(img):
        img = ""
    specs = _parse_json_dict(row.sp_specs_json) or _parse_json_dict(row.gc_specs_json)
    variants = _parse_json_list(row.sp_variants_json)
    stock_qty = int(row.stock_quantity or 0)
    return {
        "id": str(row.id),
        "global_product_id": row.global_product_id,
        "store_id": str(row.store_id),
        "store_name": str(row.shop_name or ""),
        "store_latitude": row.store_latitude,
        "store_longitude": row.store_longitude,
        "name_en": row.custom_name_en or row.gc_name_en or "Product",
        "name_hi": row.custom_name_hi or row.gc_name_hi or "उत्पाद",
        "category": row.sp_category or row.gc_category or "Grocery",
        "subcategory": row.sp_subcategory or row.gc_subcategory,
        "brand": row.sp_brand or row.gc_brand,
        "variant": row.sp_variant,
        "unit": row.unit or row.gc_default_unit or "1 unit",
        "price": cust_price,
        "display_price": cust_price,
        "mrp": float(row.mrp or cust_price),
        "image_url": img,
        "in_stock": bool(row.in_stock and (row.stock_quantity is None or stock_qty > 0)),
        "stock_quantity": stock_qty,
        "variants": variants[:8],
        "specifications": specs,
        "warranty_info": row.warranty_info,
        "return_policy_summary": row.return_policy_summary,
        "aliases": row.gc_aliases,
        "tags": row.gc_tags,
    }


def _compact_card_memory(p: Dict[str, Any], index: int) -> Dict[str, Any]:
    return {
        "index": index,
        "id": str(p.get("id") or ""),
        "store_id": str(p.get("store_id") or ""),
        "store_name": str(p.get("store_name") or ""),
        "name_en": str(p.get("name_en") or ""),
        "name_hi": str(p.get("name_hi") or ""),
        "unit": str(p.get("unit") or ""),
        "price": float(p.get("price") or 0.0),
        "stock_quantity": int(p.get("stock_quantity") or 0),
        "in_stock": bool(p.get("in_stock", True)),
        "category": str(p.get("category") or ""),
        "variants": p.get("variants") or [],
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
    """Per-session isolated context for dynamic Bolo tool invocations (plain dicts only, zero ORM refs)."""

    def __init__(
        self,
        *,
        user_payload: Dict[str, Any],
        latitude: Optional[float] = None,
        longitude: Optional[float] = None,
        cart_items: Optional[List[Dict[str, Any]]] = None,
        preferred_language: str = "en",
        history: Optional[List[Dict[str, Any]]] = None,
        session_state: Optional[Dict[str, Any]] = None,
        latest_user_query: str = "",
    ):
        self.user_payload = dict(user_payload or {})
        self.user_id = str(self.user_payload.get("sub") or "")
        self.latitude = latitude
        self.longitude = longitude
        self.preferred_language = preferred_language
        self.latest_user_query = normalize_whisper_shopping_text(latest_user_query)
        self.history: List[Dict[str, Any]] = [
            dict(h) for h in (history or []) if isinstance(h, dict)
        ]
        self.cart_items: List[Dict[str, Any]] = [
            dict(it) for it in (cart_items or []) if isinstance(it, dict)
        ]
        st = session_state if isinstance(session_state, dict) else {}
        self.last_shown_products: List[Dict[str, Any]] = [
            dict(p) for p in (st.get("last_shown_products") or []) if isinstance(p, dict)
        ][:12]
        self.shopping_list: List[Dict[str, Any]] = [
            dict(m) for m in (st.get("shopping_list") or st.get("mentioned_items") or []) if isinstance(m, dict)
        ][:30]
        self.active_filters: Dict[str, Any] = dict(st.get("active_filters") or {}) if isinstance(st.get("active_filters"), dict) else {}
        self.already_asked_slots: List[str] = [
            str(s) for s in (st.get("already_asked_slots") or []) if s
        ][:20]
        try:
            self.unclear_count: int = max(0, int(st.get("unclear_count") or 0))
        except Exception:
            self.unclear_count = 0
        self.ui_events: List[Dict[str, Any]] = []
        self._turn_inventory: Optional[Tuple[List[Dict[str, Any]], List[Dict[str, Any]], Dict[str, Dict[str, Any]]]] = None
        self.store_dist_cache: Dict[str, float] = {}

    def record_mentioned_item(
        self,
        query: str,
        *,
        pack_size: str = "",
        quantity: int = 1,
        status: str = "pending",
        matched_product: Optional[Dict[str, Any]] = None,
    ) -> None:
        clean_q = normalize_whisper_shopping_text(query).strip()
        if not clean_q:
            return
        key = clean_q.lower()
        for existing in self.shopping_list:
            if str(existing.get("query") or "").strip().lower() == key or (
                matched_product and existing.get("product_id") and existing.get("product_id") == matched_product.get("id")
            ):
                if pack_size:
                    existing["pack_size"] = pack_size
                if quantity and quantity > 0:
                    existing["quantity"] = int(quantity)
                if status:
                    existing["status"] = status
                if matched_product:
                    existing["product_id"] = str(matched_product.get("id") or "")
                    existing["name_en"] = str(matched_product.get("name_en") or clean_q)
                    existing["unit"] = str(matched_product.get("unit") or pack_size)
                    existing["price"] = float(matched_product.get("price") or 0.0)
                return
        entry: Dict[str, Any] = {
            "query": clean_q,
            "pack_size": pack_size or (str(matched_product.get("unit") or "") if matched_product else ""),
            "quantity": max(1, int(quantity or 1)),
            "status": status,
        }
        if matched_product:
            entry["product_id"] = str(matched_product.get("id") or "")
            entry["name_en"] = str(matched_product.get("name_en") or clean_q)
            entry["unit"] = str(matched_product.get("unit") or "")
            entry["price"] = float(matched_product.get("price") or 0.0)
        if len(self.shopping_list) >= 30:
            self.shopping_list.pop(0)
        self.shopping_list.append(entry)

    def mark_slot_asked(self, slot_key: str) -> None:
        clean = (slot_key or "").strip().lower()
        if clean and clean not in self.already_asked_slots:
            self.already_asked_slots.append(clean)

    def export_session_state(self) -> Dict[str, Any]:
        return {
            "last_shown_products": [
                _compact_card_memory(p, i + 1)
                for i, p in enumerate(self.last_shown_products[:12])
            ],
            "shopping_list": [dict(x) for x in self.shopping_list[:30]],
            "active_filters": dict(self.active_filters),
            "already_asked_slots": list(self.already_asked_slots[:20]),
            "unclear_count": self.unclear_count,
        }

    def format_memory_prompt(self) -> str:
        parts: List[str] = []
        if self.unclear_count > 0:
            parts.append(f"UNCLEAR_ATTEMPTS: {self.unclear_count}")
        if self.last_shown_products:
            cards = [
                f"#{i+1}: {p.get('name_en')} ({p.get('unit')}, ₹{float(p.get('price') or 0):.0f}, stock={p.get('stock_quantity', 0)}, id={p.get('id')})"
                for i, p in enumerate(self.last_shown_products[:6])
            ]
            parts.append("LAST_SHOWN_PRODUCTS: " + " | ".join(cards))
        if self.shopping_list:
            listed = [
                f"{m.get('name_en') or m.get('query')}"
                + (f" [{m.get('pack_size')}]" if m.get('pack_size') else "")
                + f" ({m.get('status', 'pending')})"
                for m in self.shopping_list[:20]
            ]
            parts.append("SESSION_SHOPPING_LIST (" + str(len(self.shopping_list)) + " items): " + ", ".join(listed))
        if self.active_filters:
            parts.append("ACTIVE_FILTERS: " + json.dumps(self.active_filters, ensure_ascii=False))
        if self.already_asked_slots:
            parts.append("ALREADY_ASKED_SLOTS (DO NOT repeat these questions): " + ", ".join(self.already_asked_slots))
        return "\n".join(parts)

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
            select(Address.latitude, Address.longitude)
            .where(Address.user_id == self.user_id, Address.is_deleted == False)
            .order_by(Address.is_default.desc(), Address.created_at.desc())
            .limit(1)
        )
        row = res.first()
        if row and has_valid_coordinates(row[0], row[1]):
            self.latitude = float(row[0])
            self.longitude = float(row[1])
        return self.latitude, self.longitude

    async def _load_serviceable_inventory(
        self,
        db: AsyncSession,
        *,
        force_refresh: bool = False,
    ) -> Tuple[List[Dict[str, Any]], List[Dict[str, Any]], Dict[str, Dict[str, Any]]]:
        """Pure-scalar query returning plain immutable dicts (never ORM instances), cached per turn + 25s TTL."""
        if not force_refresh and self._turn_inventory is not None:
            return self._turn_inventory

        lat, lng = await self._resolve_coordinates(db)
        viewer_rev = is_reviewer_payload(self.user_payload)
        viewer_pilot = is_pilot_payload(self.user_payload)
        cohort_key = "rev" if viewer_rev else ("pilot" if viewer_pilot else "prod")
        lat_k = round(float(lat), 3) if has_valid_coordinates(lat, lng) else None
        lng_k = round(float(lng), 3) if has_valid_coordinates(lat, lng) else None
        cache_key = (cohort_key, lat_k, lng_k)

        if not force_refresh:
            cached = _INVENTORY_TTL_CACHE.get(cache_key)
            if cached is not None and _mono_time.monotonic() < cached[0]:
                _, s_cached, p_cached, pb_cached = cached
                self._turn_inventory = (s_cached, p_cached, pb_cached)
                for s in s_cached:
                    if s.get("distance_km") is not None:
                        self.store_dist_cache[s["id"]] = float(s["distance_km"])
                return self._turn_inventory

        # Pure scalar columns (outer join User.is_active) — impossible to raise DetachedInstanceError!
        st_stmt = (
            select(
                Store.id,
                Store.shop_name,
                Store.category,
                Store.village,
                Store.latitude,
                Store.longitude,
                Store.is_online,
                Store.is_pilot,
                Store.delivery_radius_km,
                User.is_active.label("owner_is_active"),
            )
            .outerjoin(User, Store.owner_id == User.id)
            .where(Store.is_approved == True)
        )
        st_rows = (await db.execute(st_stmt)).all()

        stores_out: List[Dict[str, Any]] = []
        candidate_store_ids: List[str] = []
        ranked: List[Tuple[Optional[float], Any]] = []
        for s in st_rows:
            if s.owner_is_active is False:
                continue
            target_is_pilot = bool(getattr(s, "is_pilot", False))
            if not can_viewer_access_cohort(
                viewer_is_rev=viewer_rev,
                viewer_is_pilot=viewer_pilot,
                target_is_rev=is_reviewer_store_id(s.id),
                target_is_pilot=target_is_pilot,
            ):
                continue
            if not s.is_online:
                continue
            if has_valid_coordinates(lat, lng):
                if not has_valid_coordinates(s.latitude, s.longitude):
                    continue
                rad_km = float(s.delivery_radius_km) if s.delivery_radius_km else float(settings.DELIVERY_RADIUS_KM)
                ok, dist = is_within_service_radius(s.latitude, s.longitude, lat, lng, max_radius_km=rad_km)
                if ok:
                    ranked.append((float(dist), s))
            else:
                ranked.append((None, s))

        if has_valid_coordinates(lat, lng):
            ranked.sort(key=lambda pair: pair[0] if pair[0] is not None else 9999.0)
        for dist, s in ranked:
            sid = str(s.id)
            candidate_store_ids.append(sid)
            d_val = round(float(dist), 2) if dist is not None else None
            if d_val is not None:
                self.store_dist_cache[sid] = d_val
            stores_out.append({
                "id": sid,
                "shop_name": str(s.shop_name or ""),
                "category": str(s.category or ""),
                "village": str(s.village or ""),
                "is_online": True,
                "distance_km": d_val,
                "latitude": s.latitude,
                "longitude": s.longitude,
            })

        products_out: List[Dict[str, Any]] = []
        product_by_id: Dict[str, Dict[str, Any]] = {}
        if candidate_store_ids:
            sp_stmt = (
                select(
                    StoreProduct.id,
                    StoreProduct.global_product_id,
                    StoreProduct.store_id,
                    Store.shop_name,
                    Store.latitude.label("store_latitude"),
                    Store.longitude.label("store_longitude"),
                    StoreProduct.custom_name_en,
                    StoreProduct.custom_name_hi,
                    StoreProduct.category.label("sp_category"),
                    StoreProduct.subcategory.label("sp_subcategory"),
                    StoreProduct.brand.label("sp_brand"),
                    StoreProduct.variant.label("sp_variant"),
                    StoreProduct.unit,
                    StoreProduct.price,
                    StoreProduct.display_price,
                    StoreProduct.customer_price,
                    StoreProduct.mrp,
                    StoreProduct.image_url.label("sp_image_url"),
                    StoreProduct.in_stock,
                    StoreProduct.stock_quantity,
                    StoreProduct.variants_json.label("sp_variants_json"),
                    StoreProduct.specifications_json.label("sp_specs_json"),
                    StoreProduct.warranty_info,
                    StoreProduct.return_policy_summary,
                    GlobalCatalogItem.name_en.label("gc_name_en"),
                    GlobalCatalogItem.name_hi.label("gc_name_hi"),
                    GlobalCatalogItem.category.label("gc_category"),
                    GlobalCatalogItem.subcategory.label("gc_subcategory"),
                    GlobalCatalogItem.brand.label("gc_brand"),
                    GlobalCatalogItem.default_unit.label("gc_default_unit"),
                    GlobalCatalogItem.image_url.label("gc_image_url"),
                    GlobalCatalogItem.specifications_json.label("gc_specs_json"),
                    GlobalCatalogItem.aliases.label("gc_aliases"),
                    GlobalCatalogItem.tags.label("gc_tags"),
                )
                .join(Store, StoreProduct.store_id == Store.id)
                .outerjoin(GlobalCatalogItem, StoreProduct.global_product_id == GlobalCatalogItem.id)
                .where(
                    StoreProduct.store_id.in_(candidate_store_ids),
                    or_(func.lower(StoreProduct.approval_status) == "approved", StoreProduct.approval_status.is_(None)),
                )
            )
            for row in (await db.execute(sp_stmt)).all():
                d = _sanitize_product_dict_from_row(row)
                product_by_id[d["id"]] = d
                if d["in_stock"]:
                    products_out.append(d)

        result = (stores_out, products_out, product_by_id)
        if len(_INVENTORY_TTL_CACHE) >= 32:
            _INVENTORY_TTL_CACHE.pop(next(iter(_INVENTORY_TTL_CACHE)))
        _INVENTORY_TTL_CACHE[cache_key] = (_mono_time.monotonic() + _INVENTORY_CACHE_TTL_SEC, *result)
        self._turn_inventory = result
        return result

    async def _fetch_products_by_ids_targeted(
        self,
        db: AsyncSession,
        product_ids: List[str],
    ) -> Dict[str, Dict[str, Any]]:
        """Fast single targeted query for explicit product_id(s) — NEVER reloads the full 190-item catalog."""
        clean_ids = [str(pid).strip() for pid in product_ids if pid and str(pid).strip()]
        if not clean_ids:
            return {}
        lat, lng = await self._resolve_coordinates(db)
        viewer_rev = is_reviewer_payload(self.user_payload)
        viewer_pilot = is_pilot_payload(self.user_payload)
        stmt = (
            select(
                StoreProduct.id,
                StoreProduct.global_product_id,
                StoreProduct.store_id,
                Store.shop_name,
                Store.latitude.label("store_latitude"),
                Store.longitude.label("store_longitude"),
                Store.is_approved,
                Store.is_online,
                Store.is_pilot,
                Store.delivery_radius_km,
                StoreProduct.custom_name_en,
                StoreProduct.custom_name_hi,
                StoreProduct.category.label("sp_category"),
                StoreProduct.subcategory.label("sp_subcategory"),
                StoreProduct.brand.label("sp_brand"),
                StoreProduct.variant.label("sp_variant"),
                StoreProduct.unit,
                StoreProduct.price,
                StoreProduct.display_price,
                StoreProduct.customer_price,
                StoreProduct.mrp,
                StoreProduct.image_url.label("sp_image_url"),
                StoreProduct.in_stock,
                StoreProduct.stock_quantity,
                StoreProduct.variants_json.label("sp_variants_json"),
                StoreProduct.specifications_json.label("sp_specs_json"),
                StoreProduct.warranty_info,
                StoreProduct.return_policy_summary,
                GlobalCatalogItem.name_en.label("gc_name_en"),
                GlobalCatalogItem.name_hi.label("gc_name_hi"),
                GlobalCatalogItem.category.label("gc_category"),
                GlobalCatalogItem.subcategory.label("gc_subcategory"),
                GlobalCatalogItem.brand.label("gc_brand"),
                GlobalCatalogItem.default_unit.label("gc_default_unit"),
                GlobalCatalogItem.image_url.label("gc_image_url"),
                GlobalCatalogItem.specifications_json.label("gc_specs_json"),
                GlobalCatalogItem.aliases.label("gc_aliases"),
                GlobalCatalogItem.tags.label("gc_tags"),
            )
            .join(Store, StoreProduct.store_id == Store.id)
            .outerjoin(GlobalCatalogItem, StoreProduct.global_product_id == GlobalCatalogItem.id)
            .where(
                StoreProduct.id.in_(clean_ids),
                or_(func.lower(StoreProduct.approval_status) == "approved", StoreProduct.approval_status.is_(None)),
            )
        )
        out: Dict[str, Dict[str, Any]] = {}
        for row in (await db.execute(stmt)).all():
            if not row.is_approved or not row.is_online:
                continue
            if not can_viewer_access_cohort(
                viewer_is_rev=viewer_rev,
                viewer_is_pilot=viewer_pilot,
                target_is_rev=is_reviewer_store_id(row.store_id),
                target_is_pilot=bool(getattr(row, "is_pilot", False)),
            ):
                continue
            d = _sanitize_product_dict_from_row(row)
            if has_valid_coordinates(lat, lng) and has_valid_coordinates(row.store_latitude, row.store_longitude):
                dist = calculate_haversine_distance(row.store_latitude, row.store_longitude, lat, lng)
                self.store_dist_cache[d["store_id"]] = round(float(dist), 2)
            out[d["id"]] = d
        return out

    def _compute_cart_summary_fast(self, live_by_id: Optional[Dict[str, Dict[str, Any]]] = None) -> Dict[str, Any]:
        """Computes exact cart totals in memory without reloading the entire 190-product catalog."""
        product_by_id = live_by_id or {}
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
                "cart_item_id": f"{store_id}:{pid}:{raw_item.get('variant_id') or ''}",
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

        platform_fee = float(settings.PLATFORM_FEE) if enriched_items else 0.0
        delivery_fee: Optional[float] = 0.0 if not enriched_items else None
        total_amount = round(subtotal + platform_fee, 2) if enriched_items else 0.0
        if enriched_items and has_valid_coordinates(self.latitude, self.longitude):
            sum_delivery = 0.0
            all_known = True
            for sid in by_store.keys():
                dist = self.store_dist_cache.get(sid)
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
            "location_confirmed": has_valid_coordinates(self.latitude, self.longitude),
        }

    async def _compute_cart_summary(self, db: AsyncSession) -> Dict[str, Any]:
        _, _, product_by_id = await self._load_serviceable_inventory(db)
        return self._compute_cart_summary_fast(product_by_id)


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
            "description": (
                "Add ONE explicitly requested product to cart after verifying fresh live stock and exact pack size. "
                "ONLY call when customer explicitly says to add ('add karo', 'jod do', 'cart mein daalo', 'haan daal do', 'ye wala le lun'). "
                "NEVER call on 'chahiye', 'dikhao', or bare product queries like '1 kg atta'."
            ),
            "behavior": "NON_BLOCKING",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "product_id_or_name": {"type": "STRING"},
                    "quantity": {"type": "INTEGER", "description": "Pack count >= 1"},
                    "pack_size": {"type": "STRING", "description": "Requested pack size e.g. '1 kg', '5 kg', '500 g'"},
                    "variant_id": {"type": "STRING"},
                },
                "required": ["product_id_or_name"],
            },
        },
        {
            "name": "add_multiple_to_cart",
            "description": (
                "Batch-add multiple explicitly confirmed items from SESSION_SHOPPING_LIST or LAST_SHOWN_PRODUCTS "
                "when customer says 'sab cart mein daal do', 'add all', or lists multiple items to add at once. "
                "Reports added items, ambiguous pack-size confirmations, and out-of-stock items honestly."
            ),
            "behavior": "NON_BLOCKING",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "items": {
                        "type": "ARRAY",
                        "items": {"type": "STRING"},
                        "description": "Item names/IDs to add, or empty/['all'] to add all unambiguous items in SESSION_SHOPPING_LIST.",
                    },
                },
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
    already_asked_slots: Optional[List[str]] = None,
) -> Optional[Dict[str, Any]]:
    if max_budget is not None:
        return None
    target_cat = detect_broad_clarify_category(query, category)
    if not target_cat:
        return None
    slot_key = f"{target_cat.lower()}_audience"
    if already_asked_slots and slot_key in already_asked_slots:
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
        q = normalize_whisper_shopping_text(str(params.get("query") or "").strip())
        cat = str(params.get("category") or "").strip()
        _, products_out, _ = await ctx._load_serviceable_inventory(db)
        facets = compute_live_catalog_facets(products_out, query=q, category=cat)
        if facets.get("category"):
            slot_key = f"{str(facets['category']).lower()}_audience"
            if slot_key in ctx.already_asked_slots:
                facets["should_clarify"] = False
                facets["already_asked"] = True
            elif facets.get("should_clarify"):
                ctx.mark_slot_asked(slot_key)
        return facets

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
        q = normalize_whisper_shopping_text(str(params.get("query") or "").strip())
        max_budget = params.get("max_budget")
        cat = str(params.get("category") or "").strip().lower()
        pack = normalize_whisper_shopping_text(str(params.get("pack_size") or "").strip())
        if cat:
            ctx.active_filters["category"] = cat
        if max_budget is not None:
            ctx.active_filters["budget"] = float(max_budget)
        if q:
            ctx.record_mentioned_item(q, pack_size=pack, status="pending")
        _, products_out, product_by_id = await ctx._load_serviceable_inventory(db)
        # Dynamic Clarify-First: on Turn 1 of a broad multi-variant category with zero filters,
        # inspect live stock facets and ask AT MOST ONE concise question (0 premature cards).
        clarify_facets = _should_block_broad_turn1(
            query=q,
            category=cat,
            max_budget=max_budget,
            history=ctx.history,
            products_out=products_out,
            already_asked_slots=ctx.already_asked_slots,
        )
        if clarify_facets is not None:
            ctx.mark_slot_asked(f"{str(clarify_facets['category']).lower()}_audience")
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
        # Put exact pack-size matches first when a pack size was requested.
        if pack:
            exact_pack = [p for p in cands if _pack_matches_request(pack, str(p.get("unit") or ""))]
            other_pack = [p for p in cands if p not in exact_pack]
            cands = (exact_pack + other_pack)[:6]
            exact_pack_available = bool(exact_pack)
        else:
            exact_pack_available = True
        ctx.last_shown_products = cands
        if cands and q:
            ctx.record_mentioned_item(
                q,
                pack_size=pack or str(cands[0].get("unit") or ""),
                status="shown" if exact_pack_available else "needs_pack_choice",
                matched_product=cands[0] if exact_pack_available else None,
            )
        if cands:
            ctx.ui_events.append({"type": "product_cards", "query": full_q, "products": cands})
        return {
            "query": full_q,
            "requested_pack": pack or None,
            "exact_pack_available": exact_pack_available,
            "count": len(cands),
            "products": [
                {
                    "index": idx + 1,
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
                for idx, p in enumerate(cands)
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
        term = normalize_whisper_shopping_text(str(params.get("product_id_or_name") or "").strip())
        qty = max(1, min(99, int(params.get("quantity") or 1)))
        req_pack = normalize_whisper_shopping_text(str(params.get("pack_size") or "").strip()) or None
        variant_id = str(params.get("variant_id") or "").strip() or None

        # Hard show-before-add guard: NEVER auto-add on 'chahiye', 'dikhao', or bare '1 kg atta'.
        has_pending = bool(ctx.last_shown_products or ctx.shopping_list)
        if ctx.latest_user_query and not has_explicit_add_command(ctx.latest_user_query, has_pending_context=has_pending):
            return {
                "status": "needs_confirmation",
                "success": False,
                "added": False,
                "message": "Customer has not explicitly asked to add to cart yet. Show product cards first and ask to confirm pack size before adding.",
            }

        # Resolve ordinal references ("पहला वाला", "1st", "#1") from last_shown_products first!
        m: Optional[Dict[str, Any]] = None
        if re.search(r"\b(first|1st|pehla|pehli)\b|पहला|पहली|#1\b", term.lower()) and ctx.last_shown_products:
            m = ctx.last_shown_products[0]
        elif re.search(r"\b(second|2nd|doosra|dusra|doosri)\b|दूसरा|दूसरी|#2\b", term.lower()) and len(ctx.last_shown_products) > 1:
            m = ctx.last_shown_products[1]
        elif re.search(r"\b(third|3rd|teesra|tisra)\b|तीसरा|#3\b", term.lower()) and len(ctx.last_shown_products) > 2:
            m = ctx.last_shown_products[2]

        # Targeted single-row DB lookup first when product_id is already known (0 full-catalog reload!).
        target_id: Optional[str] = None
        if m is not None and m.get("id"):
            target_id = str(m["id"])
        else:
            for pool_mem in (ctx.last_shown_products, ctx.shopping_list):
                for entry in pool_mem:
                    eid = str(entry.get("id") or entry.get("product_id") or "").strip()
                    if eid and eid == term:
                        target_id = eid
                        break
                    if eid and term.lower() in (
                        str(entry.get("name_en") or "").lower(),
                        str(entry.get("name_hi") or "").lower(),
                        str(entry.get("query") or "").lower(),
                    ):
                        target_id = eid
                        break
                if target_id:
                    break
        if not target_id:
            # Also try exact ID lookup directly on StoreProduct before falling back to full catalog.
            direct_map = await ctx._fetch_products_by_ids_targeted(db, [term])
            if term in direct_map:
                m = direct_map[term]
                target_id = term
            else:
                # Try matching remembered last_shown_products / shopping_list names cleanly via targeted query.
                cand_from_mem = _find_product_match(term, [], ctx.last_shown_products)
                if cand_from_mem and cand_from_mem.get("id"):
                    target_id = str(cand_from_mem["id"])

        live_by_id: Dict[str, Dict[str, Any]] = {}
        if target_id:
            live_by_id = await ctx._fetch_products_by_ids_targeted(db, [target_id])
            m = live_by_id.get(target_id)
        else:
            _, products_out, product_by_id = await ctx._load_serviceable_inventory(db)
            m = product_by_id.get(term) or _find_product_match(term, products_out, ctx.last_shown_products)
            if m:
                live_by_id = {m["id"]: m}

        if not m:
            return {"status": "not_found", "success": False, "added": False, "error": "Product not found in nearby serviceable stores."}
        if not m.get("in_stock") or int(m.get("stock_quantity") or 0) <= 0:
            ctx.record_mentioned_item(m["name_en"], status="out_of_stock", matched_product=m)
            return {
                "status": "out_of_stock",
                "success": False,
                "added": False,
                "product": m["name_en"],
                "error": f"{m['name_en']} ({m['unit']}) is currently out of stock.",
            }
        # Never silently substitute 5 kg when customer explicitly requested 1 kg (or 500 g / 500 ml / 1 L)!
        eff_req_pack = req_pack
        if not eff_req_pack:
            m_sig = _extract_pack_signature(ctx.latest_user_query)
            if m_sig:
                fam, amt = m_sig
                if fam == "mass":
                    eff_req_pack = f"{amt/1000:g} kg" if amt >= 1000 else f"{amt:g} g"
                elif fam == "vol":
                    eff_req_pack = f"{amt/1000:g} L" if amt >= 1000 else f"{amt:g} ml"
        if eff_req_pack and not _pack_matches_request(eff_req_pack, str(m.get("unit") or "")):
            return {
                "status": "pack_mismatch",
                "success": False,
                "added": False,
                "requested_pack": eff_req_pack,
                "matched_product": {"id": m["id"], "name_en": m["name_en"], "unit": m["unit"], "price": m["price"]},
                "message": f"Requested pack ({eff_req_pack}) does not match {m['name_en']} ({m['unit']}). Ask customer to confirm exact pack size.",
            }
        variants = m.get("variants") or []
        if variants and not variant_id:
            return {
                "status": "needs_variant_selection",
                "success": False,
                "added": False,
                "needs_variant_selection": True,
                "product": {"id": m["id"], "name_en": m["name_en"], "variants": variants},
                "message": "Ask customer which size/variant they prefer before adding.",
            }
        stock_avail = int(m.get("stock_quantity") or 1)
        qty = min(qty, stock_avail)
        cart_item_id = f"{m['store_id']}:{m['id']}:{variant_id or ''}"
        existing = next(
            (c for c in ctx.cart_items if str(c.get("product_id") or c.get("id")) == m["id"] and (c.get("variant_id") or None) == variant_id),
            None,
        )
        if existing is not None:
            existing["quantity"] = min(stock_avail, int(existing.get("quantity") or 1) + qty)
            final_qty = existing["quantity"]
        else:
            final_qty = qty
            ctx.cart_items.append({
                "cart_item_id": cart_item_id,
                "product_id": m["id"],
                "variant_id": variant_id,
                "name_en": m["name_en"],
                "name_hi": m["name_hi"],
                "unit": m["unit"],
                "price": m["price"],
                "quantity": final_qty,
                "store_id": m["store_id"],
                "store_name": m["store_name"],
                "image_url": m["image_url"],
            })
        ctx.record_mentioned_item(m["name_en"], pack_size=m["unit"], quantity=final_qty, status="added", matched_product=m)
        summary = ctx._compute_cart_summary_fast(live_by_id)
        added_payload = {
            "cart_item_id": cart_item_id,
            "product_id": m["id"],
            "name": m["name_en"],
            "name_en": m["name_en"],
            "name_hi": m["name_hi"],
            "pack_size": m["unit"],
            "qty": final_qty,
            "unit_price": m["price"],
            "cart_total": summary["total_amount"],
        }
        ctx.ui_events.append({
            "type": "cart_mutation",
            "operation": "add",
            "product": m,
            "variant_id": variant_id,
            "quantity": qty,
            "cart": summary,
        })
        ctx.ui_events.append({
            "type": "cart_updated",
            "operation": "add",
            "added_items": [added_payload],
            "cart": summary,
        })
        ctx.ui_events.append({"type": "cart_snapshot", "cart": summary})
        return {
            "status": "added",
            "success": True,
            **added_payload,
            "added": added_payload,
            "cart": summary,
        }

    if tool_name == "add_multiple_to_cart":
        has_pending = bool(ctx.last_shown_products or ctx.shopping_list)
        if ctx.latest_user_query and not has_explicit_add_command(ctx.latest_user_query, has_pending_context=has_pending):
            return {
                "status": "needs_confirmation",
                "success": False,
                "added": [],
                "message": "Customer has not explicitly asked to add items yet. Show options first.",
            }
        raw_items = params.get("items") or []
        req_terms = [str(x).strip() for x in raw_items if x and str(x).strip()]
        use_all = (not req_terms) or (len(req_terms) == 1 and req_terms[0].lower() in ("all", "sab", "सब", "everything"))

        # Collect candidates from shopping_list (or last_shown_products when shopping_list empty)
        targets: List[Tuple[str, Optional[str], int, Optional[str]]] = []
        if use_all:
            if ctx.shopping_list:
                for entry in ctx.shopping_list:
                    if entry.get("status") == "added":
                        continue
                    targets.append((
                        str(entry.get("product_id") or entry.get("name_en") or entry.get("query") or ""),
                        entry.get("pack_size") or None,
                        max(1, int(entry.get("quantity") or 1)),
                        entry.get("product_id") or None,
                    ))
            else:
                for p in ctx.last_shown_products:
                    targets.append((str(p.get("id") or ""), p.get("unit") or None, 1, str(p.get("id") or "")))
        else:
            for t in req_terms[:15]:
                matched_id = None
                pack_h = None
                for entry in ctx.shopping_list:
                    if t.lower() in (str(entry.get("query") or "").lower(), str(entry.get("name_en") or "").lower()):
                        matched_id = entry.get("product_id") or None
                        pack_h = entry.get("pack_size") or None
                        break
                targets.append((t, pack_h, 1, matched_id))

        known_ids = [tid for (_, _, _, tid) in targets if tid]
        live_map: Dict[str, Dict[str, Any]] = {}
        if known_ids:
            live_map = await ctx._fetch_products_by_ids_targeted(db, known_ids)
        need_catalog = any(tid is None or tid not in live_map for (_, _, _, tid) in targets)
        products_out: List[Dict[str, Any]] = []
        if need_catalog:
            _, products_out, full_by_id = await ctx._load_serviceable_inventory(db)
            live_map.update(full_by_id)

        added_list: List[Dict[str, Any]] = []
        needs_confirm: List[Dict[str, Any]] = []
        out_of_stock: List[str] = []
        for term, req_pack, qty, tid in targets:
            prod = live_map.get(tid) if tid else None
            if prod is None:
                prod = live_map.get(term) or _find_product_match(term, products_out, ctx.last_shown_products)
            if prod is None:
                out_of_stock.append(term)
                continue
            if not prod.get("in_stock") or int(prod.get("stock_quantity") or 0) <= 0:
                out_of_stock.append(prod["name_en"])
                ctx.record_mentioned_item(prod["name_en"], status="out_of_stock", matched_product=prod)
                continue
            if prod.get("variants"):
                needs_confirm.append({"name": prod["name_en"], "reason": "variant_required", "variants": prod["variants"]})
                continue
            if req_pack and not _pack_matches_request(req_pack, str(prod.get("unit") or "")):
                needs_confirm.append({"name": prod["name_en"], "reason": "pack_mismatch", "requested": req_pack, "available_unit": prod["unit"]})
                continue
            stock_avail = int(prod.get("stock_quantity") or 1)
            add_q = min(qty, stock_avail)
            cid = f"{prod['store_id']}:{prod['id']}:"
            existing = next((c for c in ctx.cart_items if str(c.get("product_id") or c.get("id")) == prod["id"]), None)
            if existing is not None:
                existing["quantity"] = min(stock_avail, int(existing.get("quantity") or 1) + add_q)
                final_q = existing["quantity"]
            else:
                final_q = add_q
                ctx.cart_items.append({
                    "cart_item_id": cid,
                    "product_id": prod["id"],
                    "variant_id": None,
                    "name_en": prod["name_en"],
                    "name_hi": prod["name_hi"],
                    "unit": prod["unit"],
                    "price": prod["price"],
                    "quantity": final_q,
                    "store_id": prod["store_id"],
                    "store_name": prod["store_name"],
                    "image_url": prod["image_url"],
                })
            ctx.record_mentioned_item(prod["name_en"], pack_size=prod["unit"], quantity=final_q, status="added", matched_product=prod)
            rec = {
                "cart_item_id": cid,
                "product_id": prod["id"],
                "name": prod["name_en"],
                "name_en": prod["name_en"],
                "name_hi": prod["name_hi"],
                "pack_size": prod["unit"],
                "qty": final_q,
                "unit_price": prod["price"],
                "product": prod,
            }
            added_list.append(rec)
            ctx.ui_events.append({
                "type": "cart_mutation",
                "operation": "add",
                "product": prod,
                "variant_id": None,
                "quantity": add_q,
            })

        summary = ctx._compute_cart_summary_fast(live_map)
        public_added = [{k: v for k, v in a.items() if k != "product"} for a in added_list]
        if public_added:
            ctx.ui_events.append({
                "type": "cart_updated",
                "operation": "batch_add",
                "added_items": public_added,
                "cart": summary,
            })
            ctx.ui_events.append({"type": "cart_snapshot", "cart": summary})
        return {
            "status": "added" if public_added else ("needs_confirmation" if needs_confirm else "out_of_stock"),
            "success": bool(public_added),
            "added": public_added,
            "added_count": len(public_added),
            "needs_confirmation": needs_confirm,
            "out_of_stock": out_of_stock,
            "cart_total": summary["total_amount"],
            "cart": summary,
        }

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
        ctx.ui_events.append({
            "type": "cart_updated",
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
        ctx.ui_events.append({
            "type": "cart_updated",
            "operation": "remove",
            "product_id": target.get("product_id") or target.get("id"),
            "quantity": 0,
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
