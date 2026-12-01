from datetime import datetime, timezone
import re
import secrets
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, Depends, Header, HTTPException, status
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.future import select
from sqlalchemy.orm import selectinload

from app.core.config import settings
from app.core.security import decode_access_token, security_bearer, HTTPAuthorizationCredentials
from app.db.session import get_db
from app.models.base import Address, MonthlyRationList, Order, Store, StoreProduct
from app.schemas.ai import AIQueryRequest, AIQueryResponse, MatchedProductInfo
from app.services.ai_service import parse_ai_shopping_query
from app.services.gemini_service import (
    generate_structured_shopping_response,
    get_gemini_diagnostic,
)
from app.services.geo_service import is_within_service_radius

router = APIRouter(prefix="/ai", tags=["AI Voice Assistant"])


@router.get("/diagnostic")
async def gemini_ai_diagnostic(
    x_admin_key: Optional[str] = Header(None, alias="X-Admin-Key"),
    credentials: Optional[HTTPAuthorizationCredentials] = Depends(security_bearer),
):
    is_authorized = False
    if x_admin_key and secrets.compare_digest(x_admin_key.strip(), settings.ADMIN_API_KEY.strip()):
        is_authorized = True
    elif credentials and credentials.credentials:
        payload = decode_access_token(credentials.credentials)
        if payload and payload.get("role") == "admin":
            is_authorized = True
    if not is_authorized:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Forbidden: Administrative access required",
        )
    return get_gemini_diagnostic()


def _tokenize_product_keywords(p: StoreProduct) -> List[str]:
    parts: List[str] = []
    for raw in [
        p.custom_name_en,
        p.custom_name_hi,
        p.global_item.name_en if p.global_item else None,
        p.global_item.name_hi if p.global_item else None,
        p.global_item.tags if p.global_item else None,
        p.category,
    ]:
        if raw:
            parts.append(raw.lower())
            parts.extend(tok for tok in re.split(r"[,;/|\s()]+", raw.lower()) if len(tok) >= 2)
    return list(dict.fromkeys(parts))


def _serialize_store_product(p: StoreProduct, store_name_map: Dict[str, str]) -> Dict[str, Any]:
    cust_price = float(p.customer_price if getattr(p, "customer_price", None) is not None else p.price)
    return {
        "id": p.id,
        "global_product_id": p.global_product_id,
        "store_id": p.store_id,
        "store_name": store_name_map.get(p.store_id, ""),
        "name_en": p.custom_name_en or (p.global_item.name_en if p.global_item else "Product"),
        "name_hi": p.custom_name_hi or (p.global_item.name_hi if p.global_item else "उत्पाद"),
        "unit": p.unit or (p.global_item.default_unit if p.global_item else "1 unit"),
        "price": cust_price,
        "mrp": float(p.mrp or cust_price),
        "image_url": p.image_url or (p.global_item.image_url if p.global_item else ""),
        "in_stock": bool(p.in_stock and (p.stock_quantity is None or p.stock_quantity > 0)),
        "stock_quantity": int(p.stock_quantity or 0),
        "keywords": _tokenize_product_keywords(p),
    }


def _to_matched_info(m: Dict[str, Any]) -> MatchedProductInfo:
    return MatchedProductInfo(
        id=str(m["id"]),
        name_en=str(m.get("name_en") or "Product"),
        name_hi=str(m.get("name_hi") or "उत्पाद"),
        unit=str(m.get("unit") or ""),
        price=float(m.get("price") or 0.0),
        image_url=str(m.get("image_url") or ""),
        store_id=m.get("store_id"),
        store_name=m.get("store_name"),
        in_stock=bool(m.get("in_stock", True)),
        stock_quantity=int(m.get("stock_quantity") or 0),
    )


@router.post("/query", response_model=AIQueryResponse)
async def process_ai_query(
    data: AIQueryRequest,
    credentials: Optional[HTTPAuthorizationCredentials] = Depends(security_bearer),
    db: AsyncSession = Depends(get_db),
):
    raw_query = (data.query or "").strip()
    lowered = raw_query.lower()
    lang = (data.preferred_language or data.language_code or "hi").lower()
    if lang == "auto":
        lang = "hi" if any("\u0900" <= ch <= "\u097f" for ch in raw_query) else "en"
    is_hi = lang == "hi"

    user_id: Optional[str] = None
    if credentials and credentials.credentials:
        payload = decode_access_token(credentials.credentials)
        if payload:
            user_id = payload.get("sub")

    lat = data.latitude
    lng = data.longitude
    saved_addresses: List[Dict[str, Any]] = []
    recent_orders: List[Dict[str, Any]] = []
    ration_summary: List[Dict[str, Any]] = []

    if user_id:
        addr_res = await db.execute(
            select(Address)
            .where(Address.user_id == user_id)
            .order_by(Address.is_default.desc(), Address.created_at.desc())
        )
        addrs = addr_res.scalars().all()
        for a in addrs:
            saved_addresses.append(
                {
                    "id": a.id,
                    "title": a.title,
                    "village": a.village,
                    "is_default": a.is_default,
                }
            )
            if (lat is None or lng is None) and a.is_default:
                lat = a.latitude
                lng = a.longitude
        if (lat is None or lng is None) and addrs:
            lat = addrs[0].latitude
            lng = addrs[0].longitude

        ord_res = await db.execute(
            select(Order)
            .options(selectinload(Order.store))
            .where(Order.customer_id == user_id)
            .order_by(Order.placed_at.desc())
            .limit(3)
        )
        now = datetime.now(timezone.utc)
        for o in ord_res.scalars().all():
            rem_sec = 0
            if o.cancel_until:
                cu = o.cancel_until if o.cancel_until.tzinfo else o.cancel_until.replace(tzinfo=timezone.utc)
                rem_sec = max(0, int((cu - now).total_seconds()))
            recent_orders.append(
                {
                    "order_id": o.order_id or o.id,
                    "id": o.id,
                    "status": o.status,
                    "payment_method": o.payment_method,
                    "payment_status": o.payment_status,
                    "total_amount": o.total_amount,
                    "store_name": o.store.shop_name if o.store else None,
                    "cancel_seconds_remaining": rem_sec,
                }
            )

        rl_res = await db.execute(
            select(MonthlyRationList)
            .options(selectinload(MonthlyRationList.items))
            .where(MonthlyRationList.user_id == user_id)
        )
        for rl in rl_res.scalars().all():
            ration_summary.append({"id": rl.id, "name": rl.name, "item_count": len(rl.items)})

    # Determine serviceable online stores strictly within MAX_DELIVERY_RADIUS_KM (8.0 km)
    store_query = select(Store).where(Store.is_approved == True)
    all_stores = (await db.execute(store_query)).scalars().all()
    nearby_stores: List[Dict[str, Any]] = []
    store_name_map: Dict[str, str] = {s.id: s.shop_name for s in all_stores}
    candidate_store_ids: List[str] = []

    if data.store_id:
        candidate_store_ids = [data.store_id]
        for s in all_stores:
            if s.id == data.store_id:
                dist = (
                    is_within_service_radius(s.latitude, s.longitude, lat, lng)[1]
                    if lat is not None and lng is not None
                    else 0.0
                )
                nearby_stores.append({"id": s.id, "shop_name": s.shop_name, "is_online": s.is_online, "distance_km": dist})
    elif lat is not None and lng is not None:
        ranked = []
        for s in all_stores:
            if not s.is_online:
                continue
            ok, dist = is_within_service_radius(s.latitude, s.longitude, lat, lng)
            if ok:
                ranked.append((dist, s))
        ranked.sort(key=lambda pair: pair[0])
        for dist, s in ranked:
            candidate_store_ids.append(s.id)
            nearby_stores.append({"id": s.id, "shop_name": s.shop_name, "is_online": True, "distance_km": dist})
    else:
        for s in all_stores:
            if s.is_online:
                candidate_store_ids.append(s.id)
                nearby_stores.append({"id": s.id, "shop_name": s.shop_name, "is_online": True, "distance_km": None})

    serialized_products: List[Dict[str, Any]] = []
    product_by_id: Dict[str, Dict[str, Any]] = {}
    if candidate_store_ids:
        sp_res = await db.execute(
            select(StoreProduct)
            .options(selectinload(StoreProduct.global_item))
            .where(StoreProduct.store_id.in_(candidate_store_ids))
        )
        for sp in sp_res.scalars().all():
            item_dict = _serialize_store_product(sp, store_name_map)
            product_by_id[sp.id] = item_dict
            if item_dict["in_stock"]:
                serialized_products.append(item_dict)

    cart_snapshot = data.cart_items or []

    # Fast deterministic checks for non-catalog account questions & empty 8km serviceability
    if any(k in lowered for k in ["payment failed", "payment fail", "payment issue", "पैसा कट", "भुगतान विफल", "पेमेंट फेल"]):
        if recent_orders:
            latest = recent_orders[0]
            oid_short = str(latest["order_id"])[-6:]
            reply_en = (
                f"Your latest order (#{oid_short}) from {latest['store_name'] or 'the store'} has payment status "
                f"{latest['payment_status']} ({latest['payment_method']}, Rs {latest['total_amount']:.2f}). "
                "If online payment failed, retry payment safely from My Orders or place the order using Cash on Delivery."
            )
            reply_hi = (
                f"आपके अंतिम ऑर्डर (#{oid_short}) का भुगतान स्टेटस {latest['payment_status']} "
                f"({latest['payment_method']}, ₹{latest['total_amount']:.2f}) है। "
                "असफल ऑनलाइन भुगतान के लिए 'मेरे ऑर्डर' से दोबारा प्रयास करें या कैश ऑन डिलीवरी चुनें।"
            )
        else:
            reply_en = "No recent orders were found on your account. If a payment attempt failed before order confirmation, retry payment or choose Cash on Delivery at checkout."
            reply_hi = "आपके खाते में कोई हालिया ऑर्डर नहीं मिला। यदि भुगतान विफल हुआ है तो चेकआउट पर दोबारा प्रयास करें या कैश ऑन डिलीवरी चुनें।"
        return AIQueryResponse(
            intent="CHECK_PAYMENT_STATUS",
            query=raw_query,
            quantity=0,
            reply=reply_hi if is_hi else reply_en,
            reply_hi=reply_hi,
            reply_en=reply_en,
            confidence=0.95,
            action_payload={"open_tab": "orders"},
            follow_up_suggestions=["Where is my order?", "Show my cart"],
            ai_provider="deterministic",
        )

    if any(k in lowered for k in ["where is my order", "track order", "order status", "mera order", "मेरा ऑर्डर", "ऑर्डर कहाँ"]):
        if recent_orders:
            latest = recent_orders[0]
            oid_short = str(latest["order_id"])[-6:]
            reply_en = f"Your latest order (#{oid_short}) is currently {latest['status'].replace('_', ' ')} (Total Rs {latest['total_amount']:.2f}, Payment: {latest['payment_status']})."
            reply_hi = f"आपका अंतिम ऑर्डर (#{oid_short}) अभी {latest['status']} स्थिति में है (कुल ₹{latest['total_amount']:.2f}, भुगतान: {latest['payment_status']})।"
        else:
            reply_en = "You do not have any placed orders yet. Browse nearby stores on Home to place an order."
            reply_hi = "अभी आपका कोई ऑर्डर दर्ज नहीं है। होम स्क्रीन से नजदीकी दुकान चुनकर ऑर्डर करें।"
        return AIQueryResponse(
            intent="CHECK_ORDER_STATUS",
            query=raw_query,
            quantity=0,
            reply=reply_hi if is_hi else reply_en,
            reply_hi=reply_hi,
            reply_en=reply_en,
            confidence=0.95,
            action_payload={"open_tab": "orders"},
            follow_up_suggestions=["Show my cart", "Monthly Ration List"],
            ai_provider="deterministic",
        )

    # Try Gemini Interactions API when configured (strictly validated against real DB inventory)
    if settings.RESOLVED_GEMINI_API_KEY:
        gem_res = await generate_structured_shopping_response(
            query=raw_query,
            preferred_language="hi" if is_hi else "en",
            history=data.history,
            context_payload={
                "location_known": lat is not None and lng is not None,
                "max_delivery_radius_km": settings.MAX_DELIVERY_RADIUS_KM,
                "platform_fee_inr": settings.PLATFORM_FEE,
                "nearby_stores": nearby_stores[:8],
                "available_products": [
                    {
                        "product_id": p["id"],
                        "store_id": p["store_id"],
                        "store_name": p["store_name"],
                        "name_en": p["name_en"],
                        "name_hi": p["name_hi"],
                        "unit": p["unit"],
                        "price": p["price"],
                        "stock_quantity": p["stock_quantity"],
                    }
                    for p in serialized_products[:45]
                ],
                "cart_items": cart_snapshot,
                "recent_orders": recent_orders,
                "saved_addresses": saved_addresses,
                "ration_lists": ration_summary,
            },
        )
        if gem_res:
            gem_intent = str(gem_res.get("intent") or "GENERAL_HELP").upper()
            valid_items: List[Dict[str, Any]] = []
            first_matched: Optional[MatchedProductInfo] = None
            first_qty = 1
            for req_item in gem_res.get("items") or []:
                pid = str(req_item.get("product_id") or "")
                db_prod = product_by_id.get(pid)
                if not db_prod or not db_prod.get("in_stock"):
                    continue
                qty = max(1, min(int(req_item.get("quantity") or 1), max(1, int(db_prod.get("stock_quantity") or 20))))
                if first_matched is None:
                    first_matched = _to_matched_info(db_prod)
                    first_qty = qty
                valid_items.append(
                    {
                        "product": db_prod,
                        "quantity": qty,
                    }
                )

            if gem_intent in ("ADD_TO_CART", "UPDATE_QUANTITY") and not valid_items:
                reply_en = "That item is currently not available or out of stock in stores within 8 km of your location."
                reply_hi = "यह सामान आपके 8 किमी दायरे की सक्रिय दुकानों में अभी उपलब्ध नहीं है।"
                gem_intent = "UNAVAILABLE_ITEM"
            else:
                reply_en = str(gem_res.get("reply_en") or "").strip()
                reply_hi = str(gem_res.get("reply_hi") or reply_en).strip()

            return AIQueryResponse(
                intent=gem_intent,
                query=raw_query,
                quantity=first_qty,
                matched_product=first_matched,
                reply=reply_hi if is_hi else reply_en,
                reply_hi=reply_hi,
                reply_en=reply_en,
                confidence=0.96,
                items=valid_items,
                action_payload={"cart_count": len(cart_snapshot)},
                follow_up_suggestions=[str(s) for s in (gem_res.get("follow_up_suggestions") or [])[:4]],
                ai_provider="gemini",
            )

    # Grounded deterministic resolver fallback
    if lat is not None and lng is not None and not candidate_store_ids:
        reply_en = "No approved online stores are currently delivering within 8 km of your location."
        reply_hi = "आपके स्थान के 8 किमी दायरे में अभी कोई सक्रिय दुकान डिलीवरी के लिए उपलब्ध नहीं है।"
        return AIQueryResponse(
            intent="UNAVAILABLE_ITEM",
            query=raw_query,
            quantity=0,
            matched_product=None,
            reply=reply_hi if is_hi else reply_en,
            reply_hi=reply_hi,
            reply_en=reply_en,
            confidence=0.90,
            follow_up_suggestions=["Change delivery address", "Show my cart"],
            ai_provider="deterministic",
        )

    store_products_arg = serialized_products if (data.store_id or (lat is not None and lng is not None) or serialized_products) else None
    result = parse_ai_shopping_query(raw_query, store_products_arg)

    if result["intent"] == "SHOW_CART":
        if cart_snapshot:
            total_qty = sum(int(it.get("quantity") or 1) for it in cart_snapshot)
            total_val = sum(float(it.get("price") or 0.0) * int(it.get("quantity") or 1) for it in cart_snapshot)
            reply_en = f"You have {total_qty} item(s) in your cart worth Rs {total_val:.2f}."
            reply_hi = f"आपके कार्ट में {total_qty} सामान हैं जिनका कुल मूल्य ₹{total_val:.2f} है।"
        else:
            reply_en = "Your shopping cart is currently empty."
            reply_hi = "आपका शॉपिंग कार्ट अभी खाली है।"
        result["reply_en"] = reply_en
        result["reply_hi"] = reply_hi

    matched = _to_matched_info(result["matched_product"]) if result.get("matched_product") else None
    if result.get("matched_product") and serialized_products and result["intent"] == "ADD_TO_CART":
        m = result["matched_product"]
        max_avail = int(m.get("stock_quantity") or 0)
        if not m.get("in_stock", True) or (max_avail > 0 and result["quantity"] > max_avail):
            qty_adj = max(1, max_avail) if max_avail > 0 else 0
            if qty_adj == 0:
                matched = None
                result["intent"] = "UNAVAILABLE_ITEM"
                result["reply_en"] = f"{m['name_en']} is currently out of stock at nearby stores."
                result["reply_hi"] = f"{m['name_hi']} अभी नजदीकी दुकान में स्टॉक में नहीं है।"
            else:
                result["quantity"] = qty_adj

    reply_text = result["reply_hi"] if is_hi else result["reply_en"]
    return AIQueryResponse(
        intent=result["intent"],
        query=result["query"],
        quantity=result["quantity"],
        matched_product=matched,
        reply=reply_text,
        reply_hi=result["reply_hi"],
        reply_en=result["reply_en"],
        confidence=result["confidence"],
        items=[{"product": result["matched_product"], "quantity": result["quantity"]}]
        if result.get("matched_product") and result["intent"] == "ADD_TO_CART"
        else [],
        follow_up_suggestions=["Show my cart", "Where is my order?"],
        ai_provider="deterministic",
    )
