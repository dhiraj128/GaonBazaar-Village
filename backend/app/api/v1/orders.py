import asyncio
import hashlib
import json
import logging
import random
import time
from datetime import datetime, timedelta, timezone
from typing import List, Optional
from fastapi import APIRouter, Depends, Header, HTTPException, status
from sqlalchemy import and_, case, literal, or_, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.future import select
from sqlalchemy.orm import aliased, joinedload, selectinload
from sqlalchemy.orm.attributes import set_committed_value

logger = logging.getLogger(__name__)
from app.db.session import get_db
from pydantic import BaseModel
from app.models.base import (
    AuditLog, Replacement, Refund, ReturnRequest,
    Order, OrderItem, OrderTimeline, Store, StoreProduct, Address, User, Runner, SupportTicket, OrderMessage,
    PartnerLedgerAdjustment, PartnerPayout, CodCashDeposit, PayoutAccount, OtpChallenge, OrderIdempotencyKey, generate_uuid
)
from app.services.fraud_service import (
    expire_old_cancel_warnings,
    is_user_ordering_blocked,
    record_genuine_cancellation_exemption,
    reset_cancellation_strikes_on_delivery,
)
from app.services.notification_service import create_user_notification

class CreateTicketRequest(BaseModel):
    subject: str
    message: str
    order_id: Optional[str] = None

class RunnerLocationUpdate(BaseModel):
    latitude: float
    longitude: float
from app.schemas.order import (
    CartSyncRequest, CartPriceBreakdown, CreateOrderRequest, OrderResponse,
    OrderItemDetail, OrderTimelineDetail, OrderActionRequest, SendOrderMessageRequest, OrderMessageResponse
)
from app.core.security import get_current_user_payload, get_optional_user_payload
from app.services.aadhaar_secure_qr import evaluate_user_onboarding_kyc
from app.services.geo_service import (
    calculate_haversine_distance,
    calculate_road_route_details,
    calculate_road_route_distance,
    estimate_delivery_minutes,
    has_valid_coordinates,
    is_within_service_radius,
    resolve_store_delivery_radius_km,
    try_calculate_haversine_distance,
)
from app.services.pilot_isolation import (
    can_viewer_access_cohort,
    is_pilot_payload,
    is_pilot_phone,
    is_pilot_record,
)
from app.services.payout_service import (
    ensure_no_duplicate_payout,
    lookup_ifsc_directory,
    summarize_partner_payout,
    upsert_partner_payout_account,
    validate_and_normalize_bank,
    validate_and_normalize_upi,
)
from app.api.v1.app_config import fetch_active_app_config, is_launch_offer_effective
from app.services.pricing_service import (
    calculate_delivery_fee,
    calculate_order_totals,
    calculate_vendor_order_earnings,
    apply_vendor_online_deduction,
    calculate_runner_payout,
    compute_authoritative_runner_ledger,
    compute_authoritative_vendor_ledger,
    compute_item_pricing,
    evaluate_launch_offer_delivery,
    get_category_pricing_rule,
)


def _normalize_phone_10(raw_phone: Optional[str]) -> str:
    digits = "".join(ch for ch in str(raw_phone or "") if ch.isdigit())
    return digits[-10:] if len(digits) >= 10 else digits


async def _is_customer_first_order(
    db: AsyncSession,
    customer_id: Optional[str],
    phone: Optional[str] = None,
) -> bool:
    """Returns True unless this user account or phone number already has a completed or paid order.
    Cancelled, failed, abandoned, or unpaid pending attempts never consume the 1st-order offer."""
    if not customer_id and not phone:
        return True
    p10 = _normalize_phone_10(phone)
    user_ids = {customer_id} if customer_id else set()
    phone_variants = set()
    if p10:
        phone_variants.update({p10, f"+91{p10}", f"91{p10}", f"0{p10}"})
        if phone and str(phone).strip():
            phone_variants.add(str(phone).strip())
        u_rows = (await db.execute(select(User.id).where(User.phone.in_(list(phone_variants))))).scalars().all()
        user_ids.update(u_rows)

    match_clauses = []
    if user_ids:
        match_clauses.append(Order.customer_id.in_(list(user_ids)))
    if phone_variants:
        match_clauses.append(Order.delivery_phone.in_(list(phone_variants)))
    if not match_clauses:
        return True

    excluded_statuses = ("CANCELLED", "PAYMENT_FAILED", "FAILED", "ABANDONED")
    consumed_stmt = (
        select(Order.id)
        .where(
            or_(*match_clauses),
            Order.status.notin_(excluded_statuses),
            or_(
                Order.payment_status.in_(("PAID", "CAPTURED", "COMPLETED")),
                Order.status == "DELIVERED",
            ),
        )
        .limit(1)
    )
    existing = (await db.execute(consumed_stmt)).scalars().first()
    return existing is None
from app.services.catalog_service import _parse_json_dict, _parse_json_list
from app.core.config import settings
from app.core.ws import ws_manager
from app.services.play_reviewer import (
    REVIEWER_ORDER_PREFIX,
    is_reviewer_order_id,
    is_reviewer_payload,
    is_reviewer_runner_id,
    is_reviewer_store_id,
    is_reviewer_user_id,
)

router = APIRouter(tags=["Orders & Checkout"])

CONFIRMED_ONLINE_PAYMENT_STATUSES = ("PAID", "REFUNDED", "PARTIALLY_REFUNDED")


def _normalize_idempotency_key(raw_key: Optional[str]) -> Optional[str]:
    """Deterministically fits any client idempotency key inside VARCHAR(128)."""
    cleaned = (raw_key or "").strip()
    if not cleaned:
        return None
    if len(cleaned) <= 128:
        return cleaned
    return f"h256_{hashlib.sha256(cleaned.encode('utf-8')).hexdigest()}"


def _is_confirmed_order(order: Order) -> bool:
    """COD orders confirm on placement; online orders confirm only once paid."""
    pm = (getattr(order, "payment_method", None) or "COD").strip().upper()
    if pm == "COD":
        return True
    ps = (getattr(order, "payment_status", None) or "").strip().upper()
    return ps in CONFIRMED_ONLINE_PAYMENT_STATUSES


def _confirmed_order_filter():
    """SQLAlchemy filter excluding unconfirmed/unpaid online payment attempts."""
    return (Order.payment_method == "COD") | (Order.payment_status.in_(CONFIRMED_ONLINE_PAYMENT_STATUSES))


def _format_address_snapshot_text(address: Optional[Address]) -> Optional[str]:
    if not address:
        return None
    parts: List[str] = []
    village = (getattr(address, "village", None) or "").strip()
    landmark = (getattr(address, "landmark", None) or "").strip()
    block = (getattr(address, "block", None) or "").strip()
    district = (getattr(address, "district", None) or "").strip()
    pin_code = (getattr(address, "pin_code", None) or "").strip()
    if village:
        parts.append(village)
    if landmark:
        parts.append(landmark)
    if block:
        parts.append(block)
    if district:
        parts.append(district)
    if pin_code:
        parts.append(pin_code)
    return ", ".join(parts) if parts else None


def _short_order_code(order_id: str) -> str:
    raw = (order_id or "").strip()
    low = raw.lower()
    if (low.startswith("rev_ord_") or low.startswith("rev-")) and len(raw) > 8:
        return raw[-6:].upper()
    return raw[:8].upper()


def _order_addr_field(order: Order, snap_attr: str, rel_attr: str):
    """Read immutable snapshot column from Order first; fall back to joined Address only for legacy rows."""
    val = getattr(order, snap_attr, None)
    if val is not None and (not isinstance(val, str) or val.strip() != ""):
        return val
    rel = getattr(order, "delivery_address", None)
    return getattr(rel, rel_attr, None) if rel is not None else None


def _mask_serial_value(serial: Optional[str]) -> Optional[str]:
    if not serial:
        return None
    s = serial.strip()
    if not s:
        return None
    if len(s) <= 4:
        return "••••"
    return f"{'•' * max(4, len(s) - 4)}{s[-4:]}"


def _resolve_order_item_options(
    prod: StoreProduct,
    itm,
    *,
    strict: bool = False,
) -> dict:
    """Resolves selected variant, stock check, food add-ons, and pricing snapshot cleanly."""
    prod_label = prod.custom_name_en or prod.id
    prod_cat = getattr(prod, "category", None) or (
        prod.global_item.category if "global_item" in prod.__dict__ and prod.global_item else "Kirana"
    )
    variants = _parse_json_list(getattr(prod, "variants_json", None))
    selected_variant = None
    sel_vid = (getattr(itm, "variant_id", None) or getattr(itm, "selected_variant_id", None) or "").strip() or None
    sel_size = (getattr(itm, "selected_size", None) or "").strip() or None
    sel_colour = (getattr(itm, "selected_colour", None) or "").strip() or None

    if variants:
        if sel_vid:
            for v in variants:
                if str(v.get("id") or "").strip() == sel_vid:
                    selected_variant = v
                    break
            if selected_variant is None and strict:
                raise HTTPException(
                    status_code=400,
                    detail=f"Selected option '{sel_vid}' is no longer available for '{prod_label}'.",
                )
        elif sel_size or sel_colour:
            for v in variants:
                sz_match = (not sel_size) or str(v.get("size") or "").strip().lower() == sel_size.lower()
                cl_match = (not sel_colour) or str(v.get("colour") or v.get("color") or "").strip().lower() == sel_colour.lower()
                if sz_match and cl_match:
                    selected_variant = v
                    break
            if selected_variant is None and strict:
                raise HTTPException(
                    status_code=400,
                    detail=f"Selected size/colour is currently unavailable for '{prod_label}'.",
                )
        elif len(variants) == 1:
            selected_variant = variants[0]
        elif strict:
            raise HTTPException(
                status_code=400,
                detail=f"Please select a variant/size/option for '{prod_label}' before ordering.",
            )

    specs = _parse_json_dict(getattr(prod, "specifications_json", None))
    spec_addons = specs.get("addons") if isinstance(specs.get("addons"), list) else []
    addon_lookup = {}
    for sa in spec_addons:
        if isinstance(sa, dict) and str(sa.get("name") or "").strip():
            addon_lookup[str(sa.get("name")).strip().lower()] = sa

    addons_clean = []
    addon_vendor_total = 0.0
    for raw_a in (getattr(itm, "selected_addons", None) or []):
        if not isinstance(raw_a, dict):
            continue
        aname = str(raw_a.get("name") or "").strip()
        if not aname:
            continue
        matched = addon_lookup.get(aname.lower())
        if matched is not None:
            avp = max(0.0, float(matched.get("vendor_price", matched.get("price", 0.0)) or 0.0))
        elif spec_addons and strict:
            raise HTTPException(status_code=400, detail=f"Invalid add-on '{aname}' for '{prod_label}'.")
        else:
            avp = max(0.0, min(5000.0, float(raw_a.get("vendor_price", raw_a.get("price", 0.0)) or 0.0)))
        addon_vendor_total = round(addon_vendor_total + avp, 2)
        addons_clean.append({"name": matched.get("name", aname) if matched else aname, "price": avp})

    if selected_variant is not None:
        base_vend = float(selected_variant.get("vendor_price") or selected_variant.get("price") or prod.vendor_price or prod.price)
        base_cust = float(selected_variant.get("display_price") or selected_variant.get("customer_price") or selected_variant.get("price") or base_vend)
        base_mrp = selected_variant.get("mrp") if selected_variant.get("mrp") is not None else prod.mrp
        base_plat_markup = (
            selected_variant.get("platform_markup")
            if selected_variant.get("platform_markup") is not None
            else (
                selected_variant.get("item_margin")
                if selected_variant.get("item_margin") is not None
                else round(base_cust - base_vend, 2)
            )
        )
        base_admin_ov = getattr(prod, "admin_markup_override", None)
        base_eff_markup = (
            selected_variant.get("effective_markup")
            if selected_variant.get("effective_markup") is not None
            else round(base_cust - base_vend, 2)
        )
        v_id_out = str(selected_variant.get("id") or "")
        v_label_out = str(selected_variant.get("label") or "").strip() or None
        v_size_out = selected_variant.get("size") or sel_size
        v_colour_out = selected_variant.get("colour") or sel_colour
        v_in_stock = bool(selected_variant.get("in_stock", True))
        v_stock_qty = selected_variant.get("stock_quantity")
        v_img = selected_variant.get("image_url") or prod.image_url
    else:
        base_vend = float(prod.vendor_price if prod.vendor_price is not None else prod.price)
        base_cust = float(
            getattr(prod, "display_price", None)
            if getattr(prod, "display_price", None) is not None
            else (prod.customer_price if prod.customer_price is not None else prod.price)
        )
        base_mrp = prod.mrp
        base_plat_markup = float(
            getattr(prod, "platform_markup", None)
            if getattr(prod, "platform_markup", None) is not None
            else (prod.item_margin if prod.item_margin is not None else round(base_cust - base_vend, 2))
        )
        base_admin_ov = getattr(prod, "admin_markup_override", None)
        base_eff_markup = float(
            getattr(prod, "effective_markup", None)
            if getattr(prod, "effective_markup", None) is not None
            else (prod.platform_markup if getattr(prod, "platform_markup", None) is not None else round(base_cust - base_vend, 2))
        )
        v_id_out = None
        v_label_out = None
        v_size_out = sel_size
        v_colour_out = sel_colour
        v_in_stock = bool(prod.in_stock)
        v_stock_qty = prod.stock_quantity
        v_img = prod.image_url

    if addon_vendor_total > 0:
        pricing = compute_item_pricing(
            vendor_price=round(base_vend + addon_vendor_total, 2),
            mrp=round(base_mrp + addon_vendor_total, 2) if base_mrp is not None else None,
            category=prod_cat,
            admin_markup_override=base_admin_ov,
        )
        cust_p = pricing["display_price"]
        vend_p = pricing["vendor_price"]
        plat_mrg = pricing["platform_markup"]
        eff_mrg = pricing["effective_markup"]
        ov_mrg = pricing["admin_markup_override"]
        eff_mrp = pricing["mrp"]
    else:
        cust_p = round(base_cust, 2)
        vend_p = round(base_vend, 2)
        plat_mrg = round(base_plat_markup, 2)
        eff_mrg = round(base_eff_markup, 2)
        ov_mrg = base_admin_ov
        eff_mrp = base_mrp

    return {
        "category": prod_cat,
        "variants": variants,
        "selected_variant": selected_variant,
        "variant_id": v_id_out,
        "variant_label": v_label_out,
        "selected_size": v_size_out,
        "selected_colour": v_colour_out,
        "selected_addons": addons_clean,
        "in_stock": v_in_stock,
        "stock_quantity": v_stock_qty,
        "vendor_price": vend_p,
        "platform_markup": plat_mrg,
        "admin_markup_override": ov_mrg,
        "effective_markup": eff_mrg,
        "display_price": cust_p,
        "customer_price": cust_p,
        "item_margin": eff_mrg,
        "mrp": eff_mrp,
        "image_url": v_img,
    }


async def _restore_order_inventory(db: AsyncSession, order: Order) -> None:
    """Atomically restores store & variant inventory quantities for a cancelled/abandoned order."""
    items = getattr(order, "items", None) or []
    for itm in items:
        sel_vid = getattr(itm, "selected_variant_id", None)
        if sel_vid:
            prod = (
                await db.execute(select(StoreProduct).where(StoreProduct.id == itm.product_id))
            ).scalars().first()
            if prod and getattr(prod, "variants_json", None):
                variants = _parse_json_list(prod.variants_json)
                changed = False
                for v in variants:
                    if str(v.get("id") or "").strip() == sel_vid and v.get("stock_quantity") is not None:
                        v["stock_quantity"] = int(v.get("stock_quantity") or 0) + int(itm.quantity or 0)
                        v["in_stock"] = v["stock_quantity"] > 0
                        changed = True
                        break
                if changed:
                    total_qty = sum(int(v.get("stock_quantity") or 0) for v in variants if v.get("stock_quantity") is not None)
                    any_in_stock = any(bool(v.get("in_stock", True)) for v in variants)
                    await db.execute(
                        update(StoreProduct)
                        .where(StoreProduct.id == itm.product_id)
                        .values(
                            variants_json=json.dumps(variants, ensure_ascii=False),
                            stock_quantity=total_qty if any(v.get("stock_quantity") is not None for v in variants) else prod.stock_quantity,
                            in_stock=any_in_stock,
                        )
                    )
                    continue
        await db.execute(
            update(StoreProduct)
            .where(StoreProduct.id == itm.product_id, StoreProduct.stock_quantity.is_not(None))
            .values(
                stock_quantity=StoreProduct.stock_quantity + itm.quantity,
                in_stock=True,
            )
        )


@router.post("/cart/sync", response_model=CartPriceBreakdown)
async def sync_cart(
    data: CartSyncRequest,
    payload: Optional[dict] = Depends(get_optional_user_payload),
    db: AsyncSession = Depends(get_db),
):
    # 1. Fetch store & enforce cohort isolation
    res = await db.execute(select(Store).options(selectinload(Store.owner)).where(Store.id == data.store_id))
    store = res.scalars().first()
    if (
        not store
        or not can_viewer_access_cohort(
            viewer_is_rev=is_reviewer_payload(payload),
            viewer_is_pilot=is_pilot_payload(payload),
            target_is_rev=is_reviewer_store_id(store.id),
            target_is_pilot=is_pilot_record(store),
        )
    ):
        raise HTTPException(status_code=404, detail="Store not found")

    # 2. Check distance honestly from real coordinates using road-route calculation (with Haversine fallback)
    has_coords = (
        has_valid_coordinates(store.latitude, store.longitude)
        and has_valid_coordinates(data.delivery_latitude, data.delivery_longitude)
    )
    distance_km: Optional[float] = None
    distance_source = "approximate_straight_line"
    max_km = resolve_store_delivery_radius_km(store)
    is_serv = False
    if has_coords:
        is_serv, distance_km = is_within_service_radius(
            store.latitude,
            store.longitude,
            data.delivery_latitude,
            data.delivery_longitude,
            max_radius_km=max_km,
        )
        distance_source = "approximate_straight_line"

    # 3. Handle empty cart (allows customers to clear cart without error)
    if not data.items or len(data.items) == 0:
        return CartPriceBreakdown(
            subtotal=0.0,
            delivery_fee=0.0,
            platform_fee=0.0,
            cod_fee=0.0,
            total_amount=0.0,
            is_serviceable=is_serv,
            distance_km=distance_km,
            estimated_arrival_minutes=None,
            distance_type=distance_source if distance_km is not None else None,
            warning=(
                None
                if has_coords
                else "Select a confirmed delivery address to calculate distance and serviceability."
            ),
        )

    # 4. Calculate subtotal from products in store (supporting variants and food add-ons)
    subtotal = 0.0
    for itm in data.items:
        pres = await db.execute(
            select(StoreProduct).where(((StoreProduct.id == itm.product_id) | (StoreProduct.global_product_id == itm.product_id)), StoreProduct.store_id == data.store_id)
        )
        prod = pres.scalars().first()
        if prod:
            opt = _resolve_order_item_options(prod, itm, strict=False)
            subtotal = round(subtotal + opt["customer_price"] * itm.quantity, 2)

    sync_pm = (data.payment_method or "ONLINE").strip().upper()
    is_cod = sync_pm == "COD"

    cfg = await fetch_active_app_config(db)
    offer_eff = is_launch_offer_effective(cfg)
    viewer_uid = (payload or {}).get("sub")
    viewer_phone = (payload or {}).get("phone")
    if viewer_uid and not viewer_phone:
        v_user = (await db.execute(select(User.phone).where(User.id == viewer_uid))).scalars().first()
        viewer_phone = v_user
    is_first = await _is_customer_first_order(db, viewer_uid, viewer_phone) if offer_eff else False

    if not has_coords or distance_km is None:
        from app.services.pricing_service import ACTIVE_PRICING_POLICY, COD_HANDLING_FEE_PAISE
        subtotal_paise = int(round(subtotal * 100))
        platform_paise = int(round(float(cfg.get("platform_fee", 5.0)) * 100))
        cod_paise = int(round(ACTIVE_PRICING_POLICY.get("cod_fee_paise", COD_HANDLING_FEE_PAISE))) if is_cod else 0
        return CartPriceBreakdown(
            subtotal=round(subtotal_paise / 100.0, 2),
            delivery_fee=None,
            original_delivery_fee=None,
            platform_fee=round(platform_paise / 100.0, 2),
            cod_fee=round(cod_paise / 100.0, 2),
            total_amount=round((subtotal_paise + platform_paise + cod_paise) / 100.0, 2),
            is_serviceable=False,
            distance_km=None,
            estimated_arrival_minutes=None,
            distance_type=None,
            offer_tag=None,
            free_delivery_threshold=None,
            is_first_order=is_first,
            launch_offer_active=offer_eff,
            warning="Delivery distance and delivery fee require confirmed store and delivery coordinates.",
        )

    base_delivery_fee = calculate_delivery_fee(distance_km)
    offer_res = evaluate_launch_offer_delivery(
        subtotal=subtotal,
        distance_km=distance_km,
        base_delivery_fee=base_delivery_fee,
        is_first_order=is_first,
        app_config=cfg,
        offer_effective=offer_eff,
    )
    totals = calculate_order_totals(
        subtotal,
        distance_km,
        payment_method="COD" if is_cod else "ONLINE",
        delivery_fee_override=offer_res["delivery_fee"],
        platform_fee_override=float(cfg.get("platform_fee", 5.0)),
    )

    warning = None
    if not store.is_online or (store.owner is not None and not store.owner.is_active):
        is_serv = False
        warning = f"{store.shop_name} is currently offline."
    elif not is_serv:
        warning = f"Delivery address is {distance_km} km away, exceeding maximum {max_km:g} km policy."

    return CartPriceBreakdown(
        subtotal=totals["subtotal"],
        delivery_fee=totals["delivery_fee"],
        original_delivery_fee=offer_res["original_delivery_fee"],
        platform_fee=totals["platform_fee"],
        cod_fee=totals["cod_fee"],
        total_amount=totals["total_amount"],
        is_serviceable=is_serv,
        distance_km=distance_km,
        estimated_arrival_minutes=estimate_delivery_minutes(distance_km, include_prep_buffer=True) if is_serv else None,
        distance_type=distance_source,
        offer_tag=offer_res["offer_tag"],
        free_delivery_threshold=offer_res["free_delivery_threshold"],
        is_first_order=is_first,
        launch_offer_active=offer_eff,
        warning=warning,
    )

@router.post("/orders", response_model=OrderResponse, status_code=status.HTTP_201_CREATED)
async def create_order(
    data: CreateOrderRequest,
    x_idempotency_key: Optional[str] = Header(default=None, alias="X-Idempotency-Key"),
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    t_start = time.perf_counter()
    customer_id = payload.get("sub")
    if not data.items or len(data.items) == 0:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Cart cannot be empty. Please add items to your cart."
        )

    idem_key = _normalize_idempotency_key(x_idempotency_key or getattr(data, "idempotency_key", None))

    # Single combined round-trip fetching User, Store, Store.owner, Address, and optional Idempotency row.
    owner_alias = aliased(User)
    pre_stmt = (
        select(User, Store, owner_alias, Address, OrderIdempotencyKey)
        .select_from(User)
        .outerjoin(Store, Store.id == data.store_id)
        .outerjoin(owner_alias, owner_alias.id == Store.owner_id)
        .outerjoin(
            Address,
            and_(
                Address.id == data.delivery_address_id,
                Address.user_id == customer_id,
                Address.is_deleted == False,
            ),
        )
        .outerjoin(
            OrderIdempotencyKey,
            and_(
                OrderIdempotencyKey.customer_id == customer_id,
                OrderIdempotencyKey.idempotency_key == (idem_key or ""),
                literal(bool(idem_key)),
            ),
        )
        .where(User.id == customer_id)
    )
    pre_row = (await db.execute(pre_stmt)).first()
    if not pre_row or not pre_row[0]:
        raise HTTPException(status_code=404, detail="Customer account not found")

    cust_user, store, store_owner, address, existing_idem = pre_row
    if store is not None:
        set_committed_value(store, "owner", store_owner)
    t_pre_ms = (time.perf_counter() - t_start) * 1000.0

    await expire_old_cancel_warnings(db, cust_user)
    blocked, _r_type, r_reason = is_user_ordering_blocked(cust_user)
    if blocked:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=f"ACCOUNT_ORDERING_RESTRICTED: {r_reason or 'New order placement is restricted pending Admin review. Existing orders, refunds, and support remain accessible.'}",
        )

    if idem_key and existing_idem:
        existing_resp = await _format_order_response(existing_idem.order_id, db, current_user_id=customer_id, role="customer")
        if existing_resp:
            return existing_resp

    # Verify Store and enforce sandbox / pilot cohort boundaries
    is_rev = is_reviewer_payload(payload)
    viewer_is_pilot = is_pilot_payload(payload) or is_pilot_record(cust_user)
    if (
        not store
        or not can_viewer_access_cohort(
            viewer_is_rev=is_rev,
            viewer_is_pilot=viewer_is_pilot,
            target_is_rev=is_reviewer_store_id(store.id),
            target_is_pilot=is_pilot_record(store),
        )
    ):
        raise HTTPException(status_code=404, detail="Store not found")
    if not store.is_approved:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Store is pending administrative approval and cannot accept orders yet.",
        )
    if store_owner is not None and not store_owner.is_active:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Store account is currently suspended.",
        )
    if not store.is_online:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Store is currently closed/offline and not accepting orders right now.",
        )

    if not address:
        raise HTTPException(status_code=404, detail="Delivery address not found")

    # Check service radius distance limit (pure-Python Haversine — 0 ms)
    if not has_valid_coordinates(store.latitude, store.longitude) or not has_valid_coordinates(address.latitude, address.longitude):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Confirmed store and delivery GPS coordinates are required before placing an order."
        )
    max_km = resolve_store_delivery_radius_km(store)
    max_km_label = int(max_km) if float(max_km).is_integer() else max_km
    is_serv, dist_km = is_within_service_radius(
        store.latitude,
        store.longitude,
        address.latitude,
        address.longitude,
        max_radius_km=max_km,
    )
    if not is_serv:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Out of delivery area. We currently deliver within {max_km_label} km of the store."
        )

    # Batch-fetch ALL StoreProduct rows + global_item in ONE query instead of 2*N sequential queries.
    req_pids = list({itm.product_id for itm in data.items})
    t_items_start = time.perf_counter()
    prod_rows = (
        await db.execute(
            select(StoreProduct)
            .options(joinedload(StoreProduct.global_item))
            .where(
                StoreProduct.store_id == data.store_id,
                or_(StoreProduct.id.in_(req_pids), StoreProduct.global_product_id.in_(req_pids)),
            )
        )
    ).scalars().unique().all()
    prod_by_key = {}
    for p in prod_rows:
        if p.global_product_id and p.global_product_id not in prod_by_key:
            prod_by_key[p.global_product_id] = p
    for p in prod_rows:
        prod_by_key[p.id] = p

    # Calculate prices, validate stock, and prepare atomic stock UPDATE statements.
    subtotal = 0.0
    order_items_to_create = []
    variant_stock_updates = []
    simple_qty_by_pid = {}
    simple_label_by_pid = {}
    staged_variants_by_pid = {}

    for itm in data.items:
        prod = prod_by_key.get(itm.product_id)
        if not prod:
            raise HTTPException(status_code=400, detail=f"Product {itm.product_id} unavailable in selected store")
        prod_approval = str(getattr(prod, "approval_status", "approved") or "approved").strip().lower()
        if prod_approval != "approved":
            raise HTTPException(status_code=400, detail=f"Product '{prod.custom_name_en or prod.id}' is unavailable and cannot be ordered")
        if not prod.in_stock:
            raise HTTPException(status_code=400, detail=f"Product '{prod.custom_name_en or prod.id}' is currently out of stock")

        opt = _resolve_order_item_options(prod, itm, strict=True)
        if not opt["in_stock"]:
            v_lbl = opt["variant_label"] or opt["variant_id"] or ""
            raise HTTPException(
                status_code=400,
                detail=f"Product '{prod.custom_name_en or prod.id}' ({v_lbl}) is currently out of stock" if v_lbl else f"Product '{prod.custom_name_en or prod.id}' is currently out of stock"
            )
        if opt["stock_quantity"] is not None and opt["stock_quantity"] < itm.quantity:
            raise HTTPException(
                status_code=400,
                detail=f"Insufficient stock for '{prod.custom_name_en or prod.id}'. Requested {itm.quantity}, available: {opt['stock_quantity']}"
            )

        line_total = round(opt["customer_price"] * itm.quantity, 2)
        subtotal = round(subtotal + line_total, 2)

        prod_label = prod.custom_name_en or prod.id
        sel_var = opt["selected_variant"]
        if sel_var is not None and sel_var.get("stock_quantity") is not None:
            expected_variants_json = staged_variants_by_pid.get(prod.id, prod.variants_json)
            updated_variants = []
            for v in _parse_json_list(expected_variants_json):
                vc = dict(v)
                if str(vc.get("id") or "").strip() == opt["variant_id"]:
                    rem = max(0, int(vc.get("stock_quantity") or 0) - itm.quantity)
                    vc["stock_quantity"] = rem
                    vc["in_stock"] = rem > 0
                updated_variants.append(vc)
            next_variants_json = json.dumps(updated_variants, ensure_ascii=False)
            total_v_qty = sum(int(v.get("stock_quantity") or 0) for v in updated_variants if v.get("stock_quantity") is not None)
            any_v_in_stock = any(bool(v.get("in_stock", True)) for v in updated_variants)
            stmt_stock = (
                update(StoreProduct)
                .where(
                    StoreProduct.id == prod.id,
                    StoreProduct.store_id == data.store_id,
                    StoreProduct.in_stock == True,
                    StoreProduct.variants_json == expected_variants_json,
                )
                .values(
                    variants_json=next_variants_json,
                    stock_quantity=total_v_qty,
                    in_stock=any_v_in_stock,
                )
            )
            # Do NOT mutate tracked ORM prod.variants_json before final atomic write transaction;
            # staged_variants_by_pid chains multi-line same-product variant updates safely without
            # risking premature flush during the pre-write db.commit() before inline Razorpay HTTP.
            staged_variants_by_pid[prod.id] = next_variants_json
            variant_stock_updates.append((stmt_stock, prod_label, itm.quantity))
        else:
            agg_qty = simple_qty_by_pid.get(prod.id, 0) + itm.quantity
            if prod.stock_quantity is not None and prod.stock_quantity < agg_qty:
                raise HTTPException(
                    status_code=400,
                    detail=f"Insufficient stock for '{prod_label}'. Requested {agg_qty}, available: {prod.stock_quantity}"
                )
            simple_qty_by_pid[prod.id] = agg_qty
            simple_label_by_pid[prod.id] = prod_label

        name_en = prod.custom_name_en or (prod.global_item.name_en if prod.global_item else "Product")
        name_hi = prod.custom_name_hi or (prod.global_item.name_hi if prod.global_item else "उत्पाद")

        prod_cat = opt["category"]
        cat_rule = get_category_pricing_rule(prod_cat)
        ret_hours = int(
            (getattr(prod.global_item, "return_window_hours", None) if "global_item" in prod.__dict__ and prod.global_item else None)
            or cat_rule.get("return_window_hours")
            or 24
        )
        pricing_snap = {
            "category": prod_cat,
            "mrp_mode": cat_rule.get("mrp_mode"),
            "allow_below_mrp_markup": cat_rule.get("allow_below_mrp_markup"),
            "min_mrp_gap": cat_rule.get("min_mrp_gap"),
            "slabs_json": cat_rule.get("slabs_json"),
            "review_mode": cat_rule.get("review_mode"),
            "review_price_threshold": cat_rule.get("review_price_threshold"),
            "admin_markup_override": opt.get("admin_markup_override"),
            "effective_markup": opt.get("effective_markup"),
            "return_window_hours": ret_hours,
            "return_resolution": cat_rule.get("return_resolution"),
        }

        order_items_to_create.append(OrderItem(
            id=generate_uuid(),
            product_id=prod.id,
            product_name_en=name_en,
            product_name_hi=name_hi,
            unit=prod.unit,
            unit_price=opt["display_price"],
            quantity=itm.quantity,
            total_price=line_total,
            mrp=opt["mrp"],
            vendor_price=opt["vendor_price"],
            platform_markup=opt["platform_markup"],
            admin_markup_override=opt["admin_markup_override"],
            effective_markup=opt["effective_markup"],
            display_price=opt["display_price"],
            customer_price=opt["display_price"],
            item_margin=opt["effective_markup"],
            image_url=opt["image_url"],
            category=prod_cat,
            selected_variant_id=opt["variant_id"],
            selected_variant_label=opt["variant_label"],
            selected_size=opt["selected_size"],
            selected_colour=opt["selected_colour"],
            selected_addons_json=json.dumps(opt["selected_addons"], ensure_ascii=False) if opt["selected_addons"] else None,
            return_window_hours_snapshot=ret_hours,
            pricing_rule_snapshot=json.dumps(pricing_snap, ensure_ascii=False),
        ))
    t_items_ms = (time.perf_counter() - t_items_start) * 1000.0

    if subtotal <= 0:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Order subtotal must be greater than zero."
        )

    from app.api.v1.payments import is_razorpay_configured, resolve_razorpay_capabilities

    raw_method = (data.payment_method or "COD").strip().upper()
    raw_submethod = (getattr(data, "payment_submethod", None) or "").strip().upper()
    effective_method = raw_submethod if (raw_method == "ONLINE" and raw_submethod) else raw_method
    caps = None
    if effective_method in ("CARD", "DEBIT_CARD", "CREDIT_CARD", "NETBANKING", "EMI", "CARDLESS_EMI"):
        caps = await resolve_razorpay_capabilities(force_refresh=bool(settings.TESTING))

    if effective_method == "COD":
        payment_method = "COD"
        payment_submethod = "COD"
    elif effective_method in ["ONLINE", "UPI"] or effective_method.startswith("UPI_"):
        payment_method = "ONLINE"
        payment_submethod = effective_method
    elif effective_method in ["CARD", "DEBIT_CARD", "CREDIT_CARD"]:
        if not settings.RAZORPAY_CARDS_ENABLED or (is_razorpay_configured() and caps and not caps.get("cards_enabled", True)):
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Debit/Credit Cards are currently unavailable on Razorpay capabilities.")
        payment_method = "ONLINE"
        payment_submethod = effective_method
    elif effective_method == "NETBANKING":
        if not settings.RAZORPAY_NETBANKING_ENABLED or (is_razorpay_configured() and caps and not caps.get("netbanking_enabled", True)):
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Net Banking is currently unavailable on Razorpay capabilities.")
        payment_method = "ONLINE"
        payment_submethod = "NETBANKING"
    elif effective_method == "EMI":
        if not settings.RAZORPAY_EMI_ENABLED or (is_razorpay_configured() and caps and not caps.get("emi_enabled", False)):
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="EMI is currently unavailable on Razorpay capabilities.")
        payment_method = "ONLINE"
        payment_submethod = "EMI"
    elif effective_method == "CARDLESS_EMI":
        if not settings.RAZORPAY_CARDLESS_EMI_ENABLED or (is_razorpay_configured() and caps and not caps.get("cardless_emi_enabled", False)):
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Cardless EMI is not enabled for this merchant account.")
        payment_method = "ONLINE"
        payment_submethod = "CARDLESS_EMI"
    else:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Unsupported payment method '{effective_method}'. Use UPI, Card, Net Banking, EMI, or COD."
        )
    if payment_method == "COD" and getattr(cust_user, "cod_disabled", False):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=(
                "COD_DISABLED: Cash on Delivery is temporarily disabled on your account after repeated unjustified "
                "cancellations/refusals. You can still place orders using online UPI, Card, or NetBanking."
            ),
        )
    cfg = await fetch_active_app_config(db)
    offer_eff = is_launch_offer_effective(cfg)
    cust_phone = getattr(cust_user, "phone", None) or (address.phone if address else None)
    is_first = await _is_customer_first_order(db, customer_id, cust_phone) if offer_eff else False
    base_delivery_fee = calculate_delivery_fee(dist_km)
    offer_res = evaluate_launch_offer_delivery(
        subtotal=subtotal,
        distance_km=dist_km,
        base_delivery_fee=base_delivery_fee,
        is_first_order=is_first,
        app_config=cfg,
        offer_effective=offer_eff,
    )
    totals = calculate_order_totals(
        subtotal,
        dist_km,
        payment_method=payment_method,
        delivery_fee_override=offer_res["delivery_fee"],
        platform_fee_override=float(cfg.get("platform_fee", 5.0)),
    )
    
    now = datetime.now(timezone.utc)
    cancel_until = now + timedelta(seconds=settings.CUSTOMER_CANCEL_WINDOW_SECONDS)
    delivery_otp = str(random.randint(1000, 9999)) # 4-digit OTP
    # Legacy 3% column remains 0.0; Razorpay vendor deduction applies only upon confirmed payment capture
    online_gw_fee = 0.0

    new_order_uuid = (
        f"{REVIEWER_ORDER_PREFIX}{generate_uuid()[:28]}"
        if is_rev
        else generate_uuid()
    )
    has_food_item = any(str(getattr(oi, "category", "") or "").strip().lower() == "food" for oi in order_items_to_create)
    is_food_order = has_food_item or bool(getattr(store, "supports_prepared_food", False))

    pref_bank_clean = (getattr(data, "preferred_netbanking_bank", None) or "").strip().upper()[:32] or None
    method_meta_json = (
        json.dumps({"preferred_bank": pref_bank_clean})
        if (payment_submethod == "NETBANKING" and pref_bank_clean)
        else None
    )

    order_is_pilot = (not is_rev) and bool(viewer_is_pilot or is_pilot_record(store))
    # Create inline Razorpay order BEFORE opening the final write transaction (keeps DB locks zero during HTTP).
    t_rzp_ms = 0.0
    inline_rzp = None
    if payment_method == "ONLINE" and not is_rev:
        from app.api.v1.payments import create_razorpay_order_inline_for_new_order, is_razorpay_configured
        if is_razorpay_configured():
            await db.commit()  # release read transaction cleanly (expire_on_commit=False keeps ORM rows warm)
            t_rzp_start = time.perf_counter()
            amount_paise = int(round(float(totals["total_amount"]) * 100))
            inline_rzp = await create_razorpay_order_inline_for_new_order(
                order_id=new_order_uuid,
                amount_paise=amount_paise,
                payment_submethod=payment_submethod,
                customer_id_existing=getattr(cust_user, "razorpay_customer_id", None),
                customer_name=getattr(cust_user, "name", None) or "Customer",
                customer_phone=getattr(cust_user, "phone", None) or "",
                customer_email=getattr(cust_user, "email", None),
            )
            t_rzp_ms = (time.perf_counter() - t_rzp_start) * 1000.0

    # Single atomic write transaction: batched stock decrements + Order (+ inline payment_order_id) + items + timeline + idem + commit.
    t_write_start = time.perf_counter()
    if simple_qty_by_pid:
        if len(simple_qty_by_pid) == 1:
            single_pid, single_qty = next(iter(simple_qty_by_pid.items()))
            batch_stmt = (
                update(StoreProduct)
                .where(
                    StoreProduct.id == single_pid,
                    StoreProduct.store_id == data.store_id,
                    StoreProduct.in_stock == True,
                    (StoreProduct.stock_quantity.is_(None) | (StoreProduct.stock_quantity >= single_qty)),
                )
                .values(
                    stock_quantity=case(
                        (StoreProduct.stock_quantity.is_(None), None),
                        else_=StoreProduct.stock_quantity - single_qty,
                    ),
                    in_stock=case(
                        (StoreProduct.stock_quantity.is_(None), True),
                        ((StoreProduct.stock_quantity - single_qty) <= 0, False),
                        else_=True,
                    ),
                )
            )
        else:
            req_qty_expr = case(
                *[(StoreProduct.id == pid, qty) for pid, qty in simple_qty_by_pid.items()],
                else_=0,
            )
            batch_stmt = (
                update(StoreProduct)
                .where(
                    StoreProduct.store_id == data.store_id,
                    StoreProduct.id.in_(list(simple_qty_by_pid.keys())),
                    StoreProduct.in_stock == True,
                    (StoreProduct.stock_quantity.is_(None) | (StoreProduct.stock_quantity >= req_qty_expr)),
                )
                .values(
                    stock_quantity=case(
                        (StoreProduct.stock_quantity.is_(None), None),
                        else_=StoreProduct.stock_quantity - req_qty_expr,
                    ),
                    in_stock=case(
                        (StoreProduct.stock_quantity.is_(None), True),
                        ((StoreProduct.stock_quantity - req_qty_expr) <= 0, False),
                        else_=True,
                    ),
                )
            )
        res_batch = await db.execute(batch_stmt)
        if res_batch.rowcount != len(simple_qty_by_pid):
            await db.rollback()
            if idem_key:
                await asyncio.sleep(0.05)
                winner = (
                    await db.execute(
                        select(OrderIdempotencyKey).where(
                            OrderIdempotencyKey.customer_id == customer_id,
                            OrderIdempotencyKey.idempotency_key == idem_key,
                        )
                    )
                ).scalars().first()
                if winner:
                    winner_resp = await _format_order_response(winner.order_id, db, current_user_id=customer_id, role="customer")
                    if winner_resp:
                        return winner_resp
            fail_label = next(iter(simple_label_by_pid.values()))
            fail_qty = next(iter(simple_qty_by_pid.values()))
            if len(simple_qty_by_pid) > 1:
                cur_rows = (
                    await db.execute(
                        select(StoreProduct.id, StoreProduct.in_stock, StoreProduct.stock_quantity).where(
                            StoreProduct.store_id == data.store_id,
                            StoreProduct.id.in_(list(simple_qty_by_pid.keys())),
                        )
                    )
                ).all()
                seen_ids = {r[0] for r in cur_rows}
                for pid, r_qty in simple_qty_by_pid.items():
                    if pid not in seen_ids:
                        fail_label, fail_qty = simple_label_by_pid[pid], r_qty
                        break
                else:
                    for r_id, r_in_stock, r_stock in cur_rows:
                        r_qty = simple_qty_by_pid[r_id]
                        if (not r_in_stock) or (r_stock is not None and r_stock < r_qty):
                            fail_label, fail_qty = simple_label_by_pid[r_id], r_qty
                            break
            raise HTTPException(
                status_code=400,
                detail=f"Insufficient stock for '{fail_label}'. The product has just sold out or does not have {fail_qty} units remaining."
            )

    for stmt_stock, prod_label, req_qty in variant_stock_updates:
        res_stock = await db.execute(stmt_stock)
        if res_stock.rowcount == 0:
            await db.rollback()
            if idem_key:
                await asyncio.sleep(0.05)
                winner = (
                    await db.execute(
                        select(OrderIdempotencyKey).where(
                            OrderIdempotencyKey.customer_id == customer_id,
                            OrderIdempotencyKey.idempotency_key == idem_key,
                        )
                    )
                ).scalars().first()
                if winner:
                    winner_resp = await _format_order_response(winner.order_id, db, current_user_id=customer_id, role="customer")
                    if winner_resp:
                        return winner_resp
            raise HTTPException(
                status_code=400,
                detail=f"Insufficient stock for '{prod_label}'. The product has just sold out or does not have {req_qty} units remaining."
            )

    order = Order(
        id=new_order_uuid,
        order_id=new_order_uuid,
        customer_id=customer_id,
        vendor_id=store.owner_id if store else None,
        delivery_village=address.village if address else None,
        store_id=store.id,
        delivery_address_id=address.id,
        delivery_recipient_name=address.recipient_name if address else None,
        delivery_phone=address.phone if address else None,
        delivery_landmark=address.landmark if address else None,
        delivery_gram_panchayat=address.panchayat if address else None,
        delivery_block=address.block if address else None,
        delivery_district=address.district if address else None,
        delivery_state=address.state if address else None,
        delivery_pincode=address.pin_code if address else None,
        delivery_formatted_address=_format_address_snapshot_text(address),
        delivery_latitude=address.latitude if address else None,
        delivery_longitude=address.longitude if address else None,
        distance_km=round(dist_km, 2),
        is_pilot=order_is_pilot,
        pilot_tag=(getattr(store, "pilot_tag", None) or getattr(cust_user, "pilot_tag", None) or settings.PILOT_COHORT_TAG) if order_is_pilot else None,
        status="PLACED",
        subtotal=totals["subtotal"],
        delivery_fee=totals["delivery_fee"],
        original_delivery_fee=offer_res["original_delivery_fee"],
        offer_tag=offer_res["offer_tag"],
        runner_payout=calculate_runner_payout(dist_km),
        platform_fee=totals["platform_fee"], # Dynamic app_config platform fee (default ₹5.00)
        cod_fee=totals["cod_fee"], # Strict ₹10.00 only for COD
        total_amount=totals["total_amount"],
        payment_method=payment_method,
        payment_submethod=payment_submethod,
        payment_order_id=inline_rzp.get("razorpay_order_id") if inline_rzp else None,
        razorpay_method_detail=method_meta_json,
        payment_status="PENDING",
        food_prep_status="PLACED" if is_food_order else None,
        estimated_prep_minutes=(int(getattr(store, "default_prep_minutes", None) or 20) if is_food_order else None),
        delivery_otp=delivery_otp,
        placed_at=now,
        cancel_until=cancel_until,
        customer_notes=data.customer_notes,
        online_gateway_fee=online_gw_fee,
        vendor_processing_deduction=0.0,
        vendor_processing_gst=0.0,
        collection_mode="RAZORPAY" if payment_method == "ONLINE" else "CASH"
    )
    db.add(order)
    for oi in order_items_to_create:
        oi.order_id = order.id
    db.add_all(order_items_to_create)

    timeline_entry = OrderTimeline(
        id=generate_uuid(),
        order_id=order.id,
        status="PLACED",
        title="ऑर्डर दर्ज हुआ (Order Placed)",
        description=f"Store: {store.shop_name}, Amount: ₹{totals['total_amount']}",
        timestamp=now
    )
    db.add(timeline_entry)

    if idem_key:
        db.add(OrderIdempotencyKey(
            customer_id=customer_id,
            idempotency_key=idem_key,
            order_id=order.id,
            created_at=now,
        ))

    if inline_rzp and inline_rzp.get("new_razorpay_customer_id"):
        await db.execute(
            update(User)
            .where(User.id == customer_id, User.razorpay_customer_id.is_(None))
            .values(razorpay_customer_id=inline_rzp["new_razorpay_customer_id"])
        )

    if payment_method == "COD":
        create_user_notification(
            db,
            user_id=customer_id,
            title=f"Order Placed: #{_short_order_code(order.id)}",
            title_hi=f"ऑर्डर दर्ज हुआ: #{_short_order_code(order.id)}",
            body=f"Your COD order from {store.shop_name} (₹{totals['total_amount']:.2f}) has been placed.",
            body_hi=f"{store.shop_name} से आपका ₹{totals['total_amount']:.2f} का COD ऑर्डर दर्ज हो गया है।",
            notif_type="order",
            reference_type="order",
            reference_id=order.id,
        )
        if store.owner_id:
            create_user_notification(
                db,
                user_id=store.owner_id,
                title=f"New Order Received: #{_short_order_code(order.id)}",
                title_hi=f"नया ऑर्डर प्राप्त: #{_short_order_code(order.id)}",
                body=f"New COD order of ₹{totals['total_amount']:.2f} ({len(order_items_to_create)} items) awaiting acceptance.",
                body_hi=f"₹{totals['total_amount']:.2f} ({len(order_items_to_create)} आइटम) का नया COD ऑर्डर स्वीकृति की प्रतीक्षा में है।",
                notif_type="order",
                reference_type="order",
                reference_id=order.id,
            )

    try:
        await db.commit()
    except IntegrityError:
        await db.rollback()
        if idem_key:
            winner = (
                await db.execute(
                    select(OrderIdempotencyKey).where(
                        OrderIdempotencyKey.customer_id == customer_id,
                        OrderIdempotencyKey.idempotency_key == idem_key,
                    )
                )
            ).scalars().first()
            if winner:
                winner_resp = await _format_order_response(winner.order_id, db, current_user_id=customer_id, role="customer")
                if winner_resp:
                    return winner_resp
        raise HTTPException(status_code=409, detail="Duplicate order submission detected")
    t_write_ms = (time.perf_counter() - t_write_start) * 1000.0
    from app.api.v1.stores import invalidate_store_products_cache
    invalidate_store_products_cache(order.store_id)

    # Notify vendor / dispatch ONLY once an order is confirmed (COD on placement; ONLINE upon verified capture)
    if order.payment_method == "COD":
        try:
            await ws_manager.emit_new_order({
                "order_id": order.id,
                "status": order.status,
                "store_id": order.store_id,
                "store_name": store.shop_name,
                "total_amount": totals["total_amount"],
                "distance_km": dist_km,
                "items_count": len(order_items_to_create),
                "placed_at": now.isoformat(),
                "is_pilot": order.is_pilot,
                "is_reviewer": is_rev,
            })
        except Exception:
            pass

    # Build OrderResponse directly from already-loaded ORM objects (ZERO post-commit SELECT queries!).
    set_committed_value(store, "owner", store_owner)
    set_committed_value(order, "store", store)
    set_committed_value(order, "customer", cust_user)
    set_committed_value(order, "delivery_address", address)
    set_committed_value(order, "runner", None)
    set_committed_value(order, "items", order_items_to_create)
    set_committed_value(order, "timeline", [timeline_entry])
    resp = _build_order_response_obj(
        order,
        current_user_id=customer_id,
        role="customer",
        held_vendor_amount=0.0,
        latest_return_status=None,
        now=now,
    )
    if resp and inline_rzp:
        resp.razorpay_order_id = inline_rzp.get("razorpay_order_id")
        resp.razorpay_key_id = inline_rzp.get("razorpay_key_id")
        resp.razorpay_amount_paise = inline_rzp.get("razorpay_amount_paise")
        resp.razorpay_currency = inline_rzp.get("razorpay_currency")
        resp.razorpay_customer_id = inline_rzp.get("razorpay_customer_id")
    t_total_ms = (time.perf_counter() - t_start) * 1000.0
    logger.info(
        "[OrderCreateTiming] order_id=%s method=%s items=%d pre_ms=%.0f items_ms=%.0f rzp_ms=%.0f write_ms=%.0f total_ms=%.0f inline_rzp=%s",
        order.id, payment_submethod, len(order_items_to_create), t_pre_ms, t_items_ms, t_rzp_ms, t_write_ms, t_total_ms, bool(inline_rzp),
    )
    return resp

@router.get("/orders", response_model=List[OrderResponse])
async def list_customer_orders(
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    user_id = payload.get("sub")
    res = await db.execute(
        select(Order.id)
        .where(Order.customer_id == user_id, _confirmed_order_filter())
        .order_by(Order.placed_at.desc())
    )
    order_ids = res.scalars().all()
    return await _format_orders_batch(order_ids, db, current_user_id=user_id, role="customer")

@router.get("/orders/{order_id}", response_model=OrderResponse)
async def get_order_details(
    order_id: str,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    user_id = payload.get("sub")
    role = payload.get("role")

    res = await db.execute(
        select(Order)
        .options(selectinload(Order.store), selectinload(Order.runner))
        .where(Order.id == order_id)
    )
    order = res.scalars().first()
    if not order:
        raise HTTPException(status_code=404, detail="Order not found")

    is_cust = order.customer_id == user_id
    is_owner = order.store and order.store.owner_id == user_id
    is_runner = (
        (order.runner and order.runner.user_id == user_id) or
        (role == "runner" and order.runner_id is None)
    )
    is_admin = role in ("admin", "super_admin", "hub_manager")

    if not is_admin and not can_viewer_access_cohort(
        viewer_is_rev=is_reviewer_payload(payload),
        viewer_is_pilot=is_pilot_payload(payload),
        target_is_rev=is_reviewer_order_id(order.id),
        target_is_pilot=is_pilot_record(order),
    ):
        raise HTTPException(status_code=403, detail="Not authorized to access this order")
    if not (is_cust or is_owner or is_runner or is_admin):
        raise HTTPException(status_code=403, detail="Not authorized to access this order")

    resp = await _format_order_response(order_id, db, current_user_id=user_id, role=role)
    return resp

@router.get("/orders/{order_id}/delivery-otp")
async def get_order_delivery_otp(
    order_id: str,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Authenticated customer endpoint to securely reveal their 4-digit delivery verification code.
    Strictly isolated: Runner and Vendor are denied access (HTTP 403).
    """
    user_id = payload.get("sub")
    role = payload.get("role")
    res = await db.execute(select(Order).options(selectinload(Order.items)).where(Order.id == order_id))
    order = res.scalars().first()
    if not order:
        raise HTTPException(status_code=404, detail="Order not found")

    if role != "admin" and is_reviewer_payload(payload) != is_reviewer_order_id(order.id):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Forbidden: Order belongs to a separate sandbox/production scope.",
        )
    if order.customer_id != user_id and role != "admin":
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Forbidden: Only the verified order customer can view this delivery verification code"
        )
    if not _is_confirmed_order(order):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Delivery verification PIN is unavailable until online payment is confirmed."
        )
    return {
        "order_id": order.id,
        "delivery_otp": order.delivery_otp,
        "status": order.status
    }

@router.get("/orders/{order_id}/tracking")
async def track_order_delivery(
    order_id: str,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Authenticated live tracking endpoint.
    Only the customer who placed the order or an authorized admin can access tracking.
    Runner live coordinates are only shared during active delivery transit (PICKED_UP / OUT_FOR_DELIVERY).
    Computes dynamic straight-line Haversine remaining distance and dynamic arrival estimate
    without fabricating distances or ETAs when Runner GPS telemetry is missing or stale.
    """
    user_id = payload.get("sub")
    role = (payload.get("role") or "").lower()
    is_admin = role in ("admin", "super_admin", "hub_manager")

    res = await db.execute(
        select(Order)
        .options(
            selectinload(Order.runner).selectinload(Runner.user),
            selectinload(Order.store),
            selectinload(Order.delivery_address),
            selectinload(Order.timeline)
        )
        .where(Order.id == order_id)
    )
    order = res.scalars().first()
    if not order:
        raise HTTPException(status_code=404, detail="Order not found")

    runner = order.runner
    is_assigned_runner = bool(runner and runner.user_id == user_id)
    if order.customer_id != user_id and not is_admin and not is_assigned_runner:
        raise HTTPException(status_code=403, detail="Not authorized to track this order")
    if not _is_confirmed_order(order):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Live tracking is unavailable until online payment is confirmed."
        )

    now = datetime.now(timezone.utc)
    order_status_upper = (order.status or "").strip().upper()
    is_closed = order_status_upper in ("DELIVERED", "CANCELLED", "REJECTED", "RETURNED")
    is_stage2_delivery = (not is_closed) and order_status_upper in ("PICKED_UP", "OUT_FOR_DELIVERY") and runner is not None
    is_stage1_runner_pickup = (not is_closed) and is_assigned_runner and runner is not None and order_status_upper in ("RUNNER_ASSIGNED", "ASSIGNED", "PACKED")
    is_live = is_stage2_delivery or is_stage1_runner_pickup

    runner_phone = None
    if runner and runner.user and runner.user.phone:
        runner_phone = runner.user.phone
    elif runner and hasattr(runner, "phone"):
        runner_phone = getattr(runner, "phone", None)

    dest_lat = _order_addr_field(order, "delivery_latitude", "latitude")
    dest_lng = _order_addr_field(order, "delivery_longitude", "longitude")
    dest_village = _order_addr_field(order, "delivery_village", "village")
    dest_landmark = _order_addr_field(order, "delivery_landmark", "landmark")
    store_lat = order.store.latitude if order.store else None
    store_lng = order.store.longitude if order.store else None

    runner_lat = None
    runner_lng = None
    location_timestamp = None
    gps_age_seconds: Optional[int] = None
    remaining_distance_km: Optional[float] = None
    estimated_arrival_minutes: Optional[int] = None
    distance_type = "approximate_straight_line"
    distance_is_approximate = True
    route_points: List[List[float]] = []
    gps_status = "STOPPED"

    if order_status_upper == "DELIVERED":
        gps_status = "COMPLETED"
        remaining_distance_km = 0.0
        estimated_arrival_minutes = 0
    elif is_closed:
        gps_status = "STOPPED"
    elif is_live:
        raw_r_lat = getattr(runner, "current_latitude", None)
        raw_r_lng = getattr(runner, "current_longitude", None)
        raw_ts = getattr(runner, "last_location_updated_at", None)
        if raw_ts is not None:
            ts_utc = raw_ts.replace(tzinfo=timezone.utc) if raw_ts.tzinfo is None else raw_ts.astimezone(timezone.utc)
            location_timestamp = ts_utc.isoformat()
            gps_age_seconds = max(0, int((now - ts_utc).total_seconds()))

        if has_valid_coordinates(raw_r_lat, raw_r_lng):
            is_gps_fresh = gps_age_seconds is not None and gps_age_seconds <= 120
            gps_status = "LIVE" if is_gps_fresh else "STALE"
            target_lat = store_lat if is_stage1_runner_pickup else dest_lat
            target_lng = store_lng if is_stage1_runner_pickup else dest_lng
            # Never expose stale coordinates as live runner coordinates to the runner client
            if is_gps_fresh or not is_assigned_runner:
                runner_lat = float(raw_r_lat)
                runner_lng = float(raw_r_lng)
                if has_valid_coordinates(target_lat, target_lng):
                    route_info = await calculate_road_route_details(runner_lat, runner_lng, float(target_lat), float(target_lng))
                    remaining_distance_km = route_info.get("distance_km")
                    route_points = route_info.get("route_points") or []
                    distance_type = str(route_info.get("source") or "approximate_straight_line")
                    distance_is_approximate = (distance_type == "approximate_straight_line")
                    estimated_arrival_minutes = (
                        route_info.get("duration_minutes")
                        or estimate_delivery_minutes(remaining_distance_km, include_prep_buffer=False)
                    )
                else:
                    remaining_distance_km = try_calculate_haversine_distance(runner_lat, runner_lng, target_lat, target_lng)
                    estimated_arrival_minutes = estimate_delivery_minutes(remaining_distance_km, include_prep_buffer=False)
            elif is_stage2_delivery and has_valid_coordinates(store_lat, store_lng) and has_valid_coordinates(dest_lat, dest_lng):
                # Assigned runner with stale GPS after pickup: provide store -> customer road route instead of stale origin
                route_info = await calculate_road_route_details(float(store_lat), float(store_lng), float(dest_lat), float(dest_lng))
                route_points = route_info.get("route_points") or []
                distance_type = str(route_info.get("source") or "approximate_straight_line")
                distance_is_approximate = (distance_type == "approximate_straight_line")
                remaining_distance_km = None
                estimated_arrival_minutes = None
        else:
            gps_status = "UNAVAILABLE"
            is_live = False
    elif runner is not None or order_status_upper in ("RUNNER_ASSIGNED", "ASSIGNED"):
        gps_status = "AWAITING_PICKUP"
        order_dist = getattr(order, "distance_km", None)
        if has_valid_coordinates(store_lat, store_lng) and has_valid_coordinates(dest_lat, dest_lng):
            route_info = await calculate_road_route_details(float(store_lat), float(store_lng), float(dest_lat), float(dest_lng))
            route_points = route_info.get("route_points") or []
            if order_dist is None:
                order_dist = route_info.get("distance_km")
            distance_type = str(route_info.get("source") or "approximate_straight_line")
            distance_is_approximate = (distance_type == "approximate_straight_line")
        if order_dist is None:
            order_dist = try_calculate_haversine_distance(store_lat, store_lng, dest_lat, dest_lng)
        estimated_arrival_minutes = estimate_delivery_minutes(order_dist, include_prep_buffer=True)
    else:
        gps_status = "AWAITING_RUNNER"
        order_dist = getattr(order, "distance_km", None)
        if has_valid_coordinates(store_lat, store_lng) and has_valid_coordinates(dest_lat, dest_lng):
            route_info = await calculate_road_route_details(float(store_lat), float(store_lng), float(dest_lat), float(dest_lng))
            route_points = route_info.get("route_points") or []
            if order_dist is None:
                order_dist = route_info.get("distance_km")
            distance_type = str(route_info.get("source") or "approximate_straight_line")
            distance_is_approximate = (distance_type == "approximate_straight_line")
        if order_dist is None:
            order_dist = try_calculate_haversine_distance(store_lat, store_lng, dest_lat, dest_lng)
        estimated_arrival_minutes = estimate_delivery_minutes(order_dist, include_prep_buffer=True)

    timeline_items = [
        {
            "status": t.status,
            "title": t.title,
            "description": t.description,
            "timestamp": (
                (t.timestamp.replace(tzinfo=timezone.utc) if t.timestamp.tzinfo is None else t.timestamp.astimezone(timezone.utc)).isoformat()
                if t.timestamp else None
            )
        }
        for t in sorted(order.timeline, key=lambda x: x.timestamp or datetime.min)
    ]

    return {
        "order_id": order.id,
        "status": order.status,
        "is_live_tracking_active": bool(is_live and gps_status == "LIVE"),
        "gps_status": gps_status,
        "gps_age_seconds": gps_age_seconds,
        "runner_name": runner.full_name if runner else None,
        "runner_phone": runner_phone,
        "runner_vehicle": runner.vehicle_type if runner else None,
        "runner_latitude": runner_lat,
        "runner_longitude": runner_lng,
        "last_location_updated_at": location_timestamp,
        "order_distance_km": getattr(order, "distance_km", None),
        "remaining_distance_km": remaining_distance_km,
        "estimated_arrival_minutes": estimated_arrival_minutes,
        "distance_type": distance_type,
        "distance_is_approximate": distance_is_approximate,
        "route_points": route_points,
        "destination_latitude": dest_lat,
        "destination_longitude": dest_lng,
        "destination_address": f"{dest_village}, Near {dest_landmark}" if (dest_village and dest_landmark) else dest_village,
        "destination_village": dest_village,
        "destination_landmark": dest_landmark,
        "store_name": order.store.shop_name if order.store else None,
        "store_latitude": store_lat,
        "store_longitude": store_lng,
        "timeline": timeline_items
    }

@router.post("/orders/tickets")
async def create_support_ticket(
    req: CreateTicketRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    user_id = payload.get("sub")
    role = payload.get("role")
    
    if req.order_id:
        o_res = await db.execute(select(Order).where(Order.id == req.order_id))
        order = o_res.scalars().first()
        if not order:
            raise HTTPException(status_code=404, detail="Order not found")
        if order.customer_id != user_id and str(role or "").lower() not in ("admin", "super_admin", "hub_manager"):
            raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Not authorized to raise support ticket for another customer's order")

    ticket = SupportTicket(
        user_id=user_id,
        order_id=req.order_id,
        subject=req.subject,
        message=req.message,
        status="OPEN"
    )
    db.add(ticket)
    await db.commit()
    await db.refresh(ticket)
    return {
        "id": ticket.id,
        "subject": ticket.subject,
        "message": ticket.message,
        "status": ticket.status,
        "created_at": ticket.created_at.isoformat() if ticket.created_at else None
    }


@router.post("/orders/{order_id}/cancel")
async def cancel_order(
    order_id: str,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    user_id = payload.get("sub")
    role = (payload.get("role") or "").lower()
    is_admin = role in ("admin", "super_admin")
    res = await db.execute(select(Order).options(selectinload(Order.items)).where(Order.id == order_id))
    order = res.scalars().first()
    if not order:
        raise HTTPException(status_code=404, detail="Order not found")

    if order.customer_id != user_id and not is_admin:
        raise HTTPException(status_code=403, detail="Unauthorized")

    now = datetime.now(timezone.utc)
    # Ensure cancel_until is timezone-aware
    cancel_deadline = order.cancel_until.replace(tzinfo=timezone.utc) if order.cancel_until.tzinfo is None else order.cancel_until

    if order.status == "CANCELLED":
        return {"message": "Order successfully cancelled within 120s window", "status": "CANCELLED"}
    if order.status == "DELIVERED":
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Delivered orders cannot be cancelled."
        )

    if not is_admin:
        if now > cancel_deadline:
            diff = int((now - cancel_deadline).total_seconds())
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"ऑर्डर कैंसिल करने का 2 मिनट (120 सेकंड) का समय खत्म हो चुका है ({diff}s पहले)। सहायता (Support) से संपर्क करें।"
            )
        if str(order.status or "").upper() not in ("PLACED", "CONFIRMED"):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="ऑर्डर दुकान द्वारा स्वीकार/पैक हो चुका है, इसलिए सीधे कैंसिल नहीं किया जा सकता। कृपया सहायता (Support) से संपर्क करें।"
            )

    was_paid = (getattr(order, "payment_status", None) == "PAID")
    res_cancel = await db.execute(
        update(Order)
        .where(
            Order.id == order.id,
            Order.status != "CANCELLED",
            Order.status != "DELIVERED",
        )
        .values(
            status="CANCELLED",
        )
    )
    if res_cancel.rowcount == 0:
        return {"message": "Order successfully cancelled within 120s window", "status": "CANCELLED"}

    # Restore inventory atomically once upon winning transition to CANCELLED
    await _restore_order_inventory(db, order)

    # Record genuine 120s-window exemption (never penalized)
    cust_user = (await db.execute(select(User).where(User.id == order.customer_id))).scalars().first()
    if cust_user:
        record_genuine_cancellation_exemption(
            db,
            user=cust_user,
            order=order,
            exemption_reason="WITHIN_120S_WINDOW",
            actor_id=user_id,
            actor_role=role or "customer",
            notes="Free cancellation completed within 120-second window.",
        )

    db.add(OrderTimeline(
        order_id=order.id,
        status="CANCELLED",
        title="ऑर्डर कैंसिल किया गया (Cancelled)",
        description="Customer requested cancellation within 120-second window" + (" - Initiating refund" if was_paid and order.payment_method == "ONLINE" else ""),
        timestamp=now
    ))

    refund_result_status = None
    refund_id_out = None
    gateway_refund_id_out = None
    refund_error_out = None
    if was_paid and order.payment_method == "ONLINE":
        from app.api.v1.payments import execute_order_refund
        try:
            ref_obj = await execute_order_refund(
                db,
                order,
                actor_user_id=user_id,
                reason="Customer requested cancellation within 120-second window",
                refund_type="FULL",
                refund_scope="CANCEL",
                approved_by=user_id,
            )
            refund_result_status = ref_obj.status
            refund_id_out = ref_obj.id
            gateway_refund_id_out = ref_obj.gateway_refund_id
        except HTTPException as exc:
            order.refund_status = "FAILED"
            refund_result_status = "FAILED"
            refund_error_out = str(exc.detail)
            db.add(OrderTimeline(
                order_id=order.id,
                status="CANCELLED",
                title="रिफंड बाकी है (Refund Retry Required)",
                description=f"Auto-refund failed ({exc.detail}); marked FAILED for manual/retry processing",
                timestamp=now,
            ))
            await db.commit()
    else:
        create_user_notification(
            db,
            user_id=order.customer_id,
            title=f"Order Cancelled: #{_short_order_code(order.id)}",
            title_hi=f"ऑर्डर कैंसिल हुआ: #{_short_order_code(order.id)}",
            body="Your order was cancelled within the 2-minute free window. No penalty applies.",
            body_hi="आपका ऑर्डर 2 मिनट की समय-सीमा के अंदर मुफ्त में कैंसिल हो गया है।",
            notif_type="order",
            reference_type="order",
            reference_id=order.id,
        )
        if order.vendor_id:
            create_user_notification(
                db,
                user_id=order.vendor_id,
                title=f"Order Cancelled by Customer: #{_short_order_code(order.id)}",
                title_hi=f"ग्राहक द्वारा ऑर्डर रद्द: #{_short_order_code(order.id)}",
                body=f"Customer cancelled Order #{_short_order_code(order.id)} within the 2-minute window.",
                body_hi=f"ग्राहक ने ऑर्डर #{_short_order_code(order.id)} को 2 मिनट के भीतर रद्द कर दिया है।",
                notif_type="order",
                reference_type="order",
                reference_id=order.id,
            )
        await db.commit()

    from app.api.v1.stores import invalidate_store_products_cache
    invalidate_store_products_cache(order.store_id)

    resp = {"message": "Order successfully cancelled within 120s window", "status": "CANCELLED"}
    if refund_result_status is not None:
        resp["refund_status"] = refund_result_status
    if refund_id_out is not None:
        resp["refund_id"] = refund_id_out
    if gateway_refund_id_out is not None:
        resp["gateway_refund_id"] = gateway_refund_id_out
    if refund_error_out is not None:
        resp["refund_error"] = refund_error_out
    return resp

@router.get("/vendor/orders", response_model=List[OrderResponse])
async def list_vendor_orders(
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    if is_reviewer_payload(payload) and payload.get("role") != "vendor":
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Reviewer token is restricted to another application.")
    user_id = payload.get("sub")
    res = await db.execute(select(Store).where(Store.owner_id == user_id))
    store = res.scalars().first()
    if not store:
        return []
    
    orders_res = await db.execute(
        select(Order.id)
        .where(Order.store_id == store.id, _confirmed_order_filter())
        .order_by(Order.placed_at.desc())
    )
    order_ids = orders_res.scalars().all()
    return await _format_orders_batch(order_ids, db, current_user_id=user_id, role="vendor")

@router.get("/vendor/finances")
async def get_vendor_finances(
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    if is_reviewer_payload(payload) and payload.get("role") != "vendor":
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Reviewer token is restricted to another application.")
    user_id = payload.get("sub")
    res = await db.execute(select(Store).where(Store.owner_id == user_id))
    store = res.scalars().first()
    if not store:
        raise HTTPException(status_code=404, detail="Store not found")

    orders_res = await db.execute(
        select(Order)
        .options(selectinload(Order.items))
        .where(Order.store_id == store.id, Order.status == "DELIVERED")
        .order_by(Order.delivered_at.asc(), Order.placed_at.asc())
    )
    delivered_orders_asc = orders_res.scalars().all()

    refund_map: dict[str, float] = {}
    if delivered_orders_asc:
        order_ids = [o.id for o in delivered_orders_asc]
        ref_rows = (
            await db.execute(
                select(Refund).where(
                    Refund.order_id.in_(order_ids),
                    Refund.status.in_(["COMPLETED", "PROCESSED"]),
                )
            )
        ).scalars().all()
        for rf in ref_rows:
            refund_map[rf.order_id] = round(refund_map.get(rf.order_id, 0.0) + float(rf.amount or 0.0), 2)

    payouts_res = await db.execute(
        select(PartnerPayout).where(
            and_(
                PartnerPayout.partner_type == "vendor",
                PartnerPayout.partner_id == store.id,
            )
        ).order_by(PartnerPayout.payment_date.desc())
    )
    recorded_payouts = payouts_res.scalars().all()

    from app.api.v1.returns import get_open_return_holds_by_order
    held_map = await get_open_return_holds_by_order(db, [o.id for o in delivered_orders_asc])
    v_adj_rows = (
        await db.execute(
            select(PartnerLedgerAdjustment)
            .where(
                PartnerLedgerAdjustment.partner_type == "vendor",
                PartnerLedgerAdjustment.partner_id == store.id,
            )
            .order_by(PartnerLedgerAdjustment.created_at.desc())
        )
    ).scalars().all()
    ledger = compute_authoritative_vendor_ledger(
        delivered_orders_asc,
        recorded_payouts,
        refunds_by_order=refund_map,
        held_by_order=held_map,
        adjustments=v_adj_rows,
    )

    gross_sales = ledger["gross_sales"]
    cod_gross_sales = ledger["cod_gross_sales"]
    online_gross_sales = ledger["online_gross_sales"]
    cod_orders_count = ledger["cod_orders_count"]
    online_orders_count = ledger["online_orders_count"]
    completed_orders = ledger["completed_orders_count"]
    online_processing_deduction = ledger["online_processing_deduction"]
    online_processing_gst = ledger["online_processing_gst"]
    total_online_deductions = ledger["total_online_deductions"]
    refund_adjustments = ledger["refund_adjustments"]
    total_sales = ledger["total_sales"]
    total_paid = ledger["total_paid"]
    unpaid_balance = ledger["unpaid_balance"]
    held_amount = ledger.get("held_amount", 0.0)
    available_for_payout = ledger.get("available_for_payout", unpaid_balance)
    payout_status = ledger["payout_status"]

    now = datetime.now(timezone.utc)
    today_start = now.replace(hour=0, minute=0, second=0, microsecond=0)
    week_start = today_start - timedelta(days=now.weekday())

    def _is_after(dt, threshold):
        if not dt:
            return False
        aware = dt.replace(tzinfo=timezone.utc) if dt.tzinfo is None else dt
        return aware >= threshold

    eligible_rows = [row for row in ledger["per_order"] if row["eligible"]]
    today_sales = round(
        sum(
            row["net_vendor_earning"]
            for row in eligible_rows
            if _is_after(row["order"].delivered_at or row["order"].placed_at, today_start)
        ),
        2,
    )
    weekly_sales = round(
        sum(
            row["net_vendor_earning"]
            for row in eligible_rows
            if _is_after(row["order"].delivered_at or row["order"].placed_at, week_start)
        ),
        2,
    )
    today_orders_count = sum(
        1
        for row in eligible_rows
        if _is_after(row["order"].delivered_at or row["order"].placed_at, today_start)
    )

    # Compute deterministic FIFO settlement status per delivered order
    from decimal import Decimal, ROUND_HALF_UP
    rem_paid_dec = Decimal(str(total_paid)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
    fifo_status_by_id: dict[str, str] = {}
    for row in ledger["per_order"]:
        o = row["order"]
        if not row["eligible"]:
            fifo_status_by_id[o.id] = "Refunded"
            continue
        net_d = Decimal(str(row["net_vendor_earning"])).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
        if net_d <= Decimal("0.00"):
            fifo_status_by_id[o.id] = "Settled by Admin"
        elif rem_paid_dec >= net_d:
            fifo_status_by_id[o.id] = "Settled by Admin"
            rem_paid_dec -= net_d
        elif rem_paid_dec > Decimal("0.00"):
            fifo_status_by_id[o.id] = "Partially Settled"
            rem_paid_dec = Decimal("0.00")
        else:
            fifo_status_by_id[o.id] = "Awaiting Admin Payout"

    recent_settlements = []
    for row in reversed(ledger["per_order"][-25:]):
        o = row["order"]
        recent_settlements.append({
            "order_id": o.id,
            "date": o.delivered_at.strftime("%d %b %Y, %I:%M %p") if o.delivered_at else (o.placed_at.strftime("%d %b %Y") if o.placed_at else "-"),
            "gross_amount": f"₹{row['gross_vendor_price']:.2f}",
            "deduction_amount": f"₹{row['processing_deduction']:.2f}",
            "gst_amount": f"₹{row['processing_gst']:.2f}",
            "total_deduction": row["total_deduction"],
            "refund_adjustment": row["refund_adjustment"],
            "net_amount": f"₹{row['net_vendor_earning']:.2f}",
            "amount": f"₹{row['net_vendor_earning']:.2f}",
            "payment_method": o.payment_method,
            "payment_submethod": getattr(o, "payment_submethod", None),
            "deduction_policy_version": getattr(o, "deduction_policy_version", None),
            "held_amount": held_map.get(o.id, 0.0),
            "matured": row.get("matured", False),
            "payout_eligible_at": row.get("payout_eligible_at"),
            "customer_payment_status": (
                f"Paid (Razorpay {getattr(o, 'payment_submethod', None) or 'Online'})"
                if o.payment_status == "PAID" and o.payment_method != "COD"
                else ("Cash on Delivery (COD)" if o.payment_method == "COD" else "Payment Pending")
            ),
            "status": fifo_status_by_id.get(o.id, "Awaiting Admin Payout"),
        })

    payout_history = [
        {
            "id": p.id,
            "amount": p.amount,
            "payment_method": p.payment_method,
            "transaction_reference": p.transaction_reference,
            "payment_date": p.payment_date.isoformat() if p.payment_date else None,
            "admin_name": p.admin_name or "Super Admin",
            "notes": p.notes,
        }
        for p in recorded_payouts
    ]

    commission_rate = 0.0  # Strict 0% platform commission
    commission_deducted = 0.0

    return {
        "store_id": store.id,
        "gross_sales": gross_sales,
        "cod_gross_sales": cod_gross_sales,
        "online_gross_sales": online_gross_sales,
        "cod_orders_count": cod_orders_count,
        "online_orders_count": online_orders_count,
        "completed_orders": completed_orders,
        "online_processing_deduction": online_processing_deduction,
        "online_processing_gst": online_processing_gst,
        "total_online_deductions": total_online_deductions,
        "refund_adjustments": refund_adjustments,
        "total_sales": total_sales,
        "total_eligible_earnings": total_sales,
        "net_vendor_earning": total_sales,
        "total_paid": total_paid,
        "settled_amount": total_paid,
        "unpaid_balance": unpaid_balance,
        "pending_payout": unpaid_balance,
        "net_payout_due": unpaid_balance,
        "held_amount": held_amount,
        "held_vendor_amount": held_amount,
        "recovery_pending_amount": ledger.get("recovery_pending_amount", 0.0),
        "adjustments_net": ledger.get("adjustments_net", 0.0),
        "adjustments": ledger.get("adjustments", []),
        "matured_earnings": ledger.get("matured_earnings", 0.0),
        "maturing_amount": ledger.get("maturing_amount", 0.0),
        "settlement_eligibility_hours": ledger.get("settlement_eligibility_hours", settings.SETTLEMENT_ELIGIBILITY_HOURS),
        "available_for_payout": available_for_payout,
        "payout_status": payout_status,
        "today_sales": today_sales,
        "weekly_sales": weekly_sales,
        "today_orders_count": today_orders_count,
        "commission_rate": commission_rate,
        "commission_deducted": commission_deducted,
        "online_gateway_fee": total_online_deductions,
        "fee_label": "Razorpay Processing Deduction (2% + 18% GST on Online Orders Only; ₹0 on COD)",
        "total_delivered_orders": len(delivered_orders_asc),
        "upi_id": store.upi_id or "Not configured",
        "payout_history": payout_history,
        "recent_settlements": recent_settlements,
    }

@router.get("/runner/jobs", response_model=List[OrderResponse])
async def list_runner_jobs(
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    user_id = payload.get("sub")
    role = payload.get("role")
    r_res = await db.execute(select(Runner).where(Runner.user_id == user_id))
    runner = r_res.scalars().first()
    
    if role not in ("admin", "super_admin", "hub_manager"):
        r_user = (await db.execute(select(User).where(User.id == user_id))).scalars().first()
        if r_user is not None and not r_user.is_active:
            raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Account has been suspended by administration")
        if not runner:
            raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Runner profile required to access delivery jobs")
        if not runner.is_approved:
            raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Runner account is pending administrative approval")

    # Available jobs (PACKED / READY_FOR_PICKUP and unassigned ONLY if runner is online, OR assigned to this runner)
    # Strictly isolate Play Review Runner and Pilot Runners from real production orders (and vice versa).
    is_rev_runner = bool((runner and is_reviewer_runner_id(runner.id)) or is_reviewer_payload(payload))
    runner_is_pilot = (not is_rev_runner) and bool(is_pilot_payload(payload) or is_pilot_record(runner))
    sandbox_order_filter = (
        Order.id.like(f"{REVIEWER_ORDER_PREFIX}%")
        if is_rev_runner
        else (~Order.id.like(f"{REVIEWER_ORDER_PREFIX}%"))
    )
    pilot_order_filter = (
        (Order.is_pilot == True)
        if runner_is_pilot
        else (Order.is_pilot == False)
    )
    if runner:
        if runner.is_online:
            query = select(Order.id).where(
                _confirmed_order_filter(),
                sandbox_order_filter,
                pilot_order_filter,
                ((Order.status.in_(["PACKED", "READY_FOR_PICKUP"])) & (Order.runner_id.is_(None))) | (Order.runner_id == runner.id)
            ).order_by(Order.placed_at.desc())
        else:
            query = select(Order.id).where(
                _confirmed_order_filter(),
                sandbox_order_filter,
                pilot_order_filter,
                Order.runner_id == runner.id
            ).order_by(Order.placed_at.desc())
    else:
        query = select(Order.id).where(
            _confirmed_order_filter(),
            sandbox_order_filter,
            pilot_order_filter,
            (Order.status.in_(["PACKED", "READY_FOR_PICKUP"])) & (Order.runner_id.is_(None))
        ).order_by(Order.placed_at.desc())
        
    orders_res = await db.execute(query)
    order_ids = orders_res.scalars().all()
    out = []
    # Service-area centre is authoritative when configured, with live GPS fallback.
    ref_lat = (
        runner.service_area_latitude
        if (runner and getattr(runner, "service_area_latitude", None) is not None)
        else (runner.current_latitude if runner else None)
    )
    ref_lng = (
        runner.service_area_longitude
        if (runner and getattr(runner, "service_area_longitude", None) is not None)
        else (runner.current_longitude if runner else None)
    )
    max_radius = (
        float(getattr(runner, "service_radius_km", None) or settings.MAX_DELIVERY_RADIUS_KM)
        if runner else float(settings.MAX_DELIVERY_RADIUS_KM)
    )
    effective_radius = max(max_radius, float(settings.MAX_DELIVERY_RADIUS_KM)) if float(settings.MAX_DELIVERY_RADIUS_KM) > max_radius else max_radius

    formatted = await _format_orders_batch(order_ids, db, current_user_id=user_id, role="runner")
    store_radius_by_id: dict[str, float] = {}
    missing_store_ids = {r.store_id for r in formatted if r.runner_id is None and r.store_id}
    if missing_store_ids:
        st_rows = (await db.execute(select(Store).where(Store.id.in_(missing_store_ids)))).scalars().all()
        for st in st_rows:
            store_radius_by_id[st.id] = resolve_store_delivery_radius_km(st)

    for resp in formatted:
        # Enforce service-area eligibility for unassigned job broadcasts (matching pickup store & drop route)
        if runner and resp.runner_id is None:
            if ref_lat is not None and ref_lng is not None and resp.store_latitude is not None and resp.store_longitude is not None:
                store_lim = store_radius_by_id.get(resp.store_id, float(settings.MAX_DELIVERY_RADIUS_KM))
                job_radius = max(effective_radius, store_lim)
                dist_to_store = calculate_haversine_distance(resp.store_latitude, resp.store_longitude, ref_lat, ref_lng)
                if dist_to_store > job_radius:
                    continue
        out.append(resp)
    return out

@router.get("/runner/finances")
async def get_runner_finances(
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    if is_reviewer_payload(payload) and payload.get("role") != "runner":
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Reviewer token is restricted to another application.")
    user_id = payload.get("sub")
    r_res = await db.execute(select(Runner).where(Runner.user_id == user_id))
    runner = r_res.scalars().first()
    if not runner:
        raise HTTPException(status_code=404, detail="Runner profile not found")
        
    orders_res = await db.execute(
        select(Order)
        .options(selectinload(Order.store), selectinload(Order.delivery_address))
        .where(
            Order.runner_id == runner.id,
            (Order.status == "DELIVERED") | ((Order.status == "CANCELLED") & (Order.runner_cancel_compensation > 0)),
        )
        .order_by(Order.delivered_at.asc(), Order.placed_at.asc())
    )
    delivered_orders_asc = orders_res.scalars().all()

    refund_map: dict[str, float] = {}
    if delivered_orders_asc:
        ord_ids = [o.id for o in delivered_orders_asc]
        ref_rows = (
            await db.execute(
                select(Refund).where(
                    Refund.order_id.in_(ord_ids),
                    Refund.status.in_(["COMPLETED", "PROCESSED"]),
                )
            )
        ).scalars().all()
        for rf in ref_rows:
            refund_map[rf.order_id] = round(refund_map.get(rf.order_id, 0.0) + float(rf.amount or 0.0), 2)

    # Fetch recorded payouts from Admin & Runner adjustments
    payouts_res = await db.execute(
        select(PartnerPayout).where(
            and_(
                PartnerPayout.partner_type == "runner",
                PartnerPayout.partner_id == runner.id
            )
        ).order_by(PartnerPayout.payment_date.desc())
    )
    recorded_payouts = payouts_res.scalars().all()
    r_adj_rows = (
        await db.execute(
            select(PartnerLedgerAdjustment)
            .where(
                PartnerLedgerAdjustment.partner_type == "runner",
                PartnerLedgerAdjustment.partner_id == runner.id,
            )
            .order_by(PartnerLedgerAdjustment.created_at.desc())
        )
    ).scalars().all()

    ist_tz = timezone(timedelta(hours=5, minutes=30))
    now = datetime.now(timezone.utc)
    now_ist = now.astimezone(ist_tz)
    today_start = now_ist.replace(hour=0, minute=0, second=0, microsecond=0).astimezone(timezone.utc)
    week_start = (now_ist.replace(hour=0, minute=0, second=0, microsecond=0) - timedelta(days=now_ist.weekday())).astimezone(timezone.utc)

    def _is_after(dt, threshold):
        if not dt:
            return False
        aware = dt.replace(tzinfo=timezone.utc) if dt.tzinfo is None else dt
        return aware >= threshold

    r_ledger = compute_authoritative_runner_ledger(
        delivered_orders_asc,
        recorded_payouts,
        refunds_by_order=refund_map,
        adjustments=r_adj_rows,
        now=now,
    )
    total_delivery_fees = r_ledger["total_delivery_earnings"]
    matured_earnings = r_ledger["matured_earnings"]
    maturing_amount = r_ledger["maturing_amount"]
    held_amount = r_ledger["held_amount"]
    available_for_payout = r_ledger["available_for_payout"]
    total_paid = r_ledger["total_paid"]
    unpaid_balance = r_ledger["unpaid_balance"]
    payout_status = r_ledger["payout_status"]

    eligible_rows = [row for row in r_ledger["per_order"] if row["eligible"]]
    adj_credit_types = {"REVERSE_PICKUP_FEE", "EXCHANGE_DELIVERY_FEE", "MANUAL_CREDIT", "RESPONSIBILITY_CREDIT"}
    adj_deduct_types = {"VERIFIED_DAMAGE_RESPONSIBILITY", "MANUAL_DEDUCTION", "REFUND_CLAWBACK_RECOVERY"}

    def _adj_sum_since(threshold):
        tot = 0.0
        for adj in r_adj_rows:
            a_st = (adj.status or "ACTIVE").upper()
            if a_st not in ("ACTIVE", "SETTLED", "RECOVERED"):
                continue
            if not _is_after(adj.created_at, threshold):
                continue
            a_t = (adj.adjustment_type or "").upper()
            amt = float(adj.amount or 0.0)
            if a_t in adj_credit_types and a_st in ("ACTIVE", "SETTLED"):
                tot += max(0.0, amt)
            elif a_t in adj_deduct_types:
                tot -= abs(amt)
        return tot

    today_earnings = max(
        0.0,
        round(
            sum(
                row["runner_payout"]
                for row in eligible_rows
                if _is_after(row["order"].delivered_at or row["order"].placed_at, today_start)
            )
            + _adj_sum_since(today_start),
            2,
        ),
    )
    weekly_earnings = max(
        0.0,
        round(
            sum(
                row["runner_payout"]
                for row in eligible_rows
                if _is_after(row["order"].delivered_at or row["order"].placed_at, week_start)
            )
            + _adj_sum_since(week_start),
            2,
        ),
    )
    today_deliveries_count = sum(
        1
        for row in eligible_rows
        if _is_after(row["order"].delivered_at or row["order"].placed_at, today_start)
    )

    # Separate COD Cash Tracking: Collected vs Remitted (exclude digital doorstep ADMIN_QR)
    cod_collected_total = round(
        sum(
            float(row["order"].total_amount or 0.0)
            for row in eligible_rows
            if (row["order"].payment_method or "COD").upper() == "COD"
            and (row["order"].collection_mode or "CASH").upper() != "ADMIN_QR"
        ),
        2,
    )

    deposits_res = await db.execute(
        select(CodCashDeposit).where(CodCashDeposit.runner_id == runner.id).order_by(CodCashDeposit.deposited_at.desc())
    )
    recorded_deposits = deposits_res.scalars().all()
    cod_remitted_total = round(sum(d.amount for d in recorded_deposits), 2)
    remaining_cash_to_remit = max(0.0, round(cod_collected_total - cod_remitted_total, 2))

    recent_trips = [
        {
            "order_id": row["order"].id,
            "delivered_at": row["order"].delivered_at.isoformat() if row["order"].delivered_at else (row["order"].placed_at.isoformat() if row["order"].placed_at else None),
            "store_name": row["order"].store.shop_name if row["order"].store else "GaonBazaar Store",
            "customer_village": _order_addr_field(row["order"], "delivery_village", "village") or "Local Delivery",
            "distance_km": getattr(row["order"], "distance_km", None),
            "runner_payout": row["runner_payout"],
            "matured": row["matured"],
            "payout_eligible_at": row["payout_eligible_at"],
            "payment_method": row["order"].payment_method,
            "collection_mode": row["order"].collection_mode,
            "cod_amount": row["order"].total_amount if (row["order"].payment_method == "COD" and (row["order"].collection_mode or "CASH").upper() != "ADMIN_QR") else 0.0,
            "customer_payment_status": (
                "Paid via Admin QR"
                if (row["order"].collection_mode or "").upper() == "ADMIN_QR" and row["order"].payment_status in ("PAID", "PARTIALLY_REFUNDED")
                else (
                    "Admin QR Pending Verification"
                    if (row["order"].collection_mode or "").upper() == "ADMIN_QR"
                    else (
                        "Paid Online"
                        if row["order"].payment_status in ("PAID", "PARTIALLY_REFUNDED")
                        else ("Cash on Delivery (COD)" if row["order"].payment_method == "COD" else "Pending")
                    )
                )
            ),
        }
        for row in reversed(r_ledger["per_order"][-30:])
        if row["eligible"]
    ]

    payout_history = [
        {
            "id": p.id,
            "amount": p.amount,
            "payment_method": p.payment_method,
            "transaction_reference": p.transaction_reference,
            "payment_date": p.payment_date.isoformat() if p.payment_date else None,
            "admin_name": p.admin_name or "Super Admin",
            "notes": p.notes
        }
        for p in recorded_payouts
    ]

    deposit_history = [
        {
            "id": d.id,
            "amount": d.amount,
            "receipt_reference": d.receipt_reference,
            "deposited_at": d.deposited_at.isoformat() if d.deposited_at else None,
            "admin_name": d.admin_name or "Hub Manager",
            "notes": d.notes
        }
        for d in recorded_deposits
    ]

    return {
        "runner_id": runner.id,
        "total_delivery_earnings": total_delivery_fees,
        "gross_delivery_fees": total_delivery_fees,
        "base_delivery_earnings": r_ledger.get("base_delivery_earnings", total_delivery_fees),
        "compensation_earnings": r_ledger.get("compensation_earnings", 0.0),
        "verified_damage_deductions": r_ledger.get("verified_damage_deductions", 0.0),
        "verified_responsibility_incidents": r_ledger.get("verified_responsibility_incidents", 0),
        "recovery_pending_amount": r_ledger.get("recovery_pending_amount", 0.0),
        "matured_earnings": matured_earnings,
        "maturing_amount": maturing_amount,
        "held_amount": held_amount,
        "available_for_payout": available_for_payout,
        "settlement_eligibility_hours": r_ledger.get("settlement_eligibility_hours", settings.SETTLEMENT_ELIGIBILITY_HOURS),
        "total_paid": total_paid,
        "unpaid_balance": unpaid_balance,
        "net_payout_due": unpaid_balance, # Backward compatibility
        "payout_status": payout_status,
        "online_gateway_fee": 0.0,
        "fee_label": "Online Bank Settlement Fee",
        "today_earnings": today_earnings,
        "weekly_earnings": weekly_earnings,
        "total_deliveries_count": r_ledger["completed_deliveries_count"],
        "today_deliveries_count": today_deliveries_count,
        # Accurate separate COD cash ledger
        "cod_collected_total": cod_collected_total,
        "cod_remitted_total": cod_remitted_total,
        "cash_collected_to_remit": remaining_cash_to_remit,
        "cash_in_hand": remaining_cash_to_remit,
        "upi_id": runner.upi_id or "Not configured",
        "payout_history": payout_history,
        "deposit_history": deposit_history,
        "adjustments": r_ledger.get("adjustments", []),
        "trips": recent_trips
    }

class RunnerStatusUpdate(BaseModel):
    is_online: bool

class RunnerOnboardRequest(BaseModel):
    full_name: Optional[str] = None
    vehicle_type: str = "Motorcycle"
    vehicle_number: Optional[str] = None
    payout_method: Optional[str] = None
    upi_id: Optional[str] = None
    confirm_upi_id: Optional[str] = None
    latitude: Optional[float] = None
    longitude: Optional[float] = None
    service_area_latitude: Optional[float] = None
    service_area_longitude: Optional[float] = None
    service_area_village: Optional[str] = None
    service_area_panchayat: Optional[str] = None
    service_area_block: Optional[str] = None
    service_area_district: Optional[str] = None
    service_area_state: Optional[str] = None
    service_area_pin_code: Optional[str] = None
    father_name: Optional[str] = None
    emergency_contact: Optional[str] = None
    aadhaar_front_url: Optional[str] = None
    aadhaar_back_url: Optional[str] = None
    selfie_url: Optional[str] = None
    account_holder_name: Optional[str] = None
    account_number: Optional[str] = None
    confirm_account_number: Optional[str] = None
    ifsc_code: Optional[str] = None


class RunnerServiceAreaRequest(BaseModel):
    latitude: float
    longitude: float
    village: Optional[str] = None
    panchayat: Optional[str] = None
    block: Optional[str] = None
    district: Optional[str] = None
    state: Optional[str] = None
    pin_code: Optional[str] = None


def _serialize_runner_profile(
    runner: Runner,
    runner_user: Optional[User],
    payout_rec: Optional[PayoutAccount],
    today_earnings: float = 0.0,
    cash_to_remit: float = 0.0,
    completed_trips: int = 0,
    total_delivery_earnings: float = 0.0,
    matured_earnings: float = 0.0,
    maturing_amount: float = 0.0,
    held_amount: float = 0.0,
    available_for_payout: float = 0.0,
    unpaid_balance: float = 0.0,
    total_paid: float = 0.0,
) -> dict:
    payout_verified = bool(getattr(runner_user, "payout_account_verified", False)) if runner_user else False
    p_sum = summarize_partner_payout(
        payout_rec,
        runner.upi_id,
        getattr(runner, "bank_account_info", None),
        payout_account_verified=payout_verified,
    )
    kyc_info = evaluate_user_onboarding_kyc(runner_user)
    aadhaar_verified = kyc_info["aadhaar_verified"]
    verified_identity_name = kyc_info["verified_identity_name"]
    is_active = bool(runner_user.is_active) if runner_user is not None else True
    return {
        "id": runner.id,
        "user_id": runner.user_id,
        "full_name": runner.full_name,
        "vehicle_type": runner.vehicle_type,
        "vehicle_number": runner.vehicle_number,
        "is_online": bool(runner.is_online and is_active),
        "is_approved": bool(runner.is_approved),
        "onboarding_submitted": bool(getattr(runner, "onboarding_submitted", False)),
        "rejection_reason": getattr(runner, "rejection_reason", None),
        "is_suspended": not is_active,
        "rating": 4.9,
        "upi_id": p_sum["upi_id"],
        "payout_method": p_sum["payout_method"],
        "payout_verification_status": p_sum["payout_verification_status"],
        "payout_account_summary": p_sum["payout_account_summary"],
        "bank_account_configured": p_sum["bank_account_configured"],
        "has_payout_account": p_sum["has_payout_account"],
        "kyc_status": kyc_info["kyc_status"],
        "aadhaar_verified": aadhaar_verified,
        "manual_kyc_submitted": kyc_info["manual_kyc_submitted"],
        "aadhaar_dob": kyc_info["dob"],
        "verified_identity_name": verified_identity_name,
        "payout_account_verified": payout_verified,
        "today_earnings": today_earnings,
        "cash_to_remit": cash_to_remit,
        "completed_trips": completed_trips,
        "total_delivery_earnings": total_delivery_earnings,
        "matured_earnings": matured_earnings,
        "maturing_amount": maturing_amount,
        "held_amount": held_amount,
        "available_for_payout": available_for_payout,
        "unpaid_balance": unpaid_balance,
        "total_paid": total_paid,
        "current_latitude": runner.current_latitude,
        "current_longitude": runner.current_longitude,
        "latitude": runner.current_latitude,
        "longitude": runner.current_longitude,
        "service_area_latitude": getattr(runner, "service_area_latitude", None),
        "service_area_longitude": getattr(runner, "service_area_longitude", None),
        "service_area_village": getattr(runner, "service_area_village", None),
        "service_area_panchayat": getattr(runner, "service_area_panchayat", None),
        "service_area_block": getattr(runner, "service_area_block", None),
        "service_area_district": getattr(runner, "service_area_district", None),
        "service_area_state": getattr(runner, "service_area_state", None),
        "service_area_pin_code": getattr(runner, "service_area_pin_code", None),
        "service_radius_km": getattr(runner, "service_radius_km", None) or settings.MAX_DELIVERY_RADIUS_KM,
        "is_pilot": bool(getattr(runner, "is_pilot", False)),
        "pilot_tag": getattr(runner, "pilot_tag", None),
    }


@router.post("/runner/onboard")
@router.post("/runners/onboard")
async def onboard_runner(
    data: RunnerOnboardRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    user_id = payload.get("sub")
    if is_reviewer_payload(payload) or is_reviewer_user_id(user_id):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Play review sandbox runner onboarding is already configured with demo data.",
        )
    runner_user = (await db.execute(select(User).where(User.id == user_id))).scalars().first()
    if runner_user is not None and not runner_user.is_active:
        raise HTTPException(status_code=403, detail="Account has been suspended by administration.")

    r_res = await db.execute(select(Runner).where(Runner.user_id == user_id))
    runner = r_res.scalars().first()

    kyc_info = evaluate_user_onboarding_kyc(runner_user)
    if not kyc_info["eligible_for_onboarding"]:
        if kyc_info["age_reason"] in ("age_under_18", "age_unconfirmed_minor"):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="AGE_UNDER_18: You must be at least 18 years old to register as a Delivery Partner.",
            )
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Aadhaar Secure QR verification or manual Aadhaar document submission is mandatory before submitting runner registration.",
        )

    verified_name = kyc_info["verified_identity_name"] or ""
    submitted_name = kyc_info["submitted_identity_name"] or ""
    resolved_full_name = (
        verified_name
        or (data.full_name or "").strip()
        or submitted_name
        or (runner_user.name if runner_user else "")
        or "Delivery Partner"
    )

    method_pref = (data.payout_method or "").strip().lower()
    clean_upi = None
    if data.upi_id and data.upi_id.strip() not in ["", "runner@upi", "NOT_CONFIGURED"] and not data.upi_id.startswith("A/C:"):
        clean_upi = validate_and_normalize_upi(data.upi_id, data.confirm_upi_id)

    has_bank_input = bool(data.account_number and data.account_number.strip())
    if method_pref == "upi":
        if not clean_upi:
            raise HTTPException(status_code=400, detail="UPI ID is required.")
        has_bank_input = False
    elif method_pref == "bank":
        if not has_bank_input:
            raise HTTPException(status_code=400, detail="Bank Account Number and IFSC Code are required.")
        clean_upi = None

    bank_info_str = None
    bank_holder = None
    acct_digits = None
    ifsc_upper = None
    resolved_bank_name = None
    resolved_branch_name = None
    if has_bank_input:
        bank_holder, acct_digits, ifsc_upper = validate_and_normalize_bank(
            data.account_holder_name or resolved_full_name,
            data.account_number or "",
            data.ifsc_code or "",
            data.confirm_account_number,
        )
        ifsc_meta = await lookup_ifsc_directory(ifsc_upper)
        resolved_bank_name = ifsc_meta.get("bank")
        resolved_branch_name = ifsc_meta.get("branch")
        await ensure_no_duplicate_payout(db, user_id, account_number=acct_digits, ifsc_code=ifsc_upper)
        bank_info_str = json.dumps({
            "account_holder_name": bank_holder,
            "account_number": acct_digits,
            "ifsc_code": ifsc_upper,
            "bank_name": resolved_bank_name,
            "branch_name": resolved_branch_name,
        })
    elif clean_upi:
        await ensure_no_duplicate_payout(db, user_id, upi_id=clean_upi)

    sa_lat = data.service_area_latitude if data.service_area_latitude is not None else data.latitude
    sa_lng = data.service_area_longitude if data.service_area_longitude is not None else data.longitude
    if (sa_lat is not None and sa_lng is not None) and not has_valid_coordinates(sa_lat, sa_lng):
        raise HTTPException(status_code=400, detail="Invalid service area coordinates.")

    runner_is_pilot = bool(runner_user and (is_pilot_record(runner_user) or is_pilot_phone(runner_user.phone, role="runner")))
    resolved_pilot_tag = (getattr(runner_user, "pilot_tag", None) or settings.PILOT_COHORT_TAG) if runner_is_pilot else None
    try:
        if runner:
            runner.full_name = resolved_full_name
            runner.vehicle_type = (data.vehicle_type or "Motorcycle").strip()
            if data.vehicle_number is not None:
                runner.vehicle_number = data.vehicle_number.strip() or None
            if has_bank_input:
                runner.bank_account_info = bank_info_str
                runner.upi_id = None
            elif clean_upi:
                runner.upi_id = clean_upi
                runner.bank_account_info = None
            if sa_lat is not None and sa_lng is not None:
                runner.service_area_latitude = sa_lat
                runner.service_area_longitude = sa_lng
            if data.service_area_village is not None:
                runner.service_area_village = data.service_area_village.strip() or None
            if data.service_area_panchayat is not None:
                runner.service_area_panchayat = data.service_area_panchayat.strip() or None
            if data.service_area_block is not None:
                runner.service_area_block = data.service_area_block.strip() or None
            if data.service_area_district is not None:
                runner.service_area_district = data.service_area_district.strip() or None
            if data.service_area_state is not None:
                runner.service_area_state = data.service_area_state.strip() or None
            if data.service_area_pin_code is not None:
                runner.service_area_pin_code = data.service_area_pin_code.strip() or None
            runner.service_radius_km = settings.MAX_DELIVERY_RADIUS_KM
            runner.onboarding_submitted = True
            runner.rejection_reason = None
            runner.is_approved = False # Under Admin review
            runner.is_online = False
            if runner_is_pilot:
                runner.is_pilot = True
                runner.pilot_tag = getattr(runner, "pilot_tag", None) or resolved_pilot_tag
        else:
            runner = Runner(
                user_id=user_id,
                full_name=resolved_full_name,
                vehicle_type=(data.vehicle_type or "Motorcycle").strip(),
                vehicle_number=(data.vehicle_number or "").strip() or None,
                upi_id=clean_upi,
                bank_account_info=bank_info_str,
                is_approved=False,
                onboarding_submitted=True,
                is_online=False,
                is_pilot=runner_is_pilot,
                pilot_tag=(getattr(runner_user, "pilot_tag", None) or settings.PILOT_COHORT_TAG) if runner_is_pilot else None,
                service_area_latitude=sa_lat,
                service_area_longitude=sa_lng,
                service_area_village=(data.service_area_village or "").strip() or None,
                service_area_panchayat=(data.service_area_panchayat or "").strip() or None,
                service_area_block=(data.service_area_block or "").strip() or None,
                service_area_district=(data.service_area_district or "").strip() or None,
                service_area_state=(data.service_area_state or "").strip() or None,
                service_area_pin_code=(data.service_area_pin_code or "").strip() or None,
                service_radius_km=settings.MAX_DELIVERY_RADIUS_KM,
            )
            db.add(runner)

        await db.flush()

        pa = None
        if has_bank_input and acct_digits and ifsc_upper:
            pa = await upsert_partner_payout_account(
                db,
                user_id=user_id,
                role="runner",
                method="bank",
                account_holder_name=bank_holder or resolved_full_name,
                account_number=acct_digits,
                ifsc_code=ifsc_upper,
                bank_name=resolved_bank_name,
                branch_name=resolved_branch_name,
            )
            if runner_user:
                runner_user.payout_account_verified = False
        elif clean_upi:
            pa = await upsert_partner_payout_account(
                db,
                user_id=user_id,
                role="runner",
                method="upi",
                account_holder_name=resolved_full_name,
                upi_id=clean_upi,
            )
            if runner_user:
                runner_user.payout_account_verified = False

        await db.commit()
        await db.refresh(runner)
        if pa is not None:
            await db.refresh(pa)
        else:
            pa = (await db.execute(
                select(PayoutAccount).where(PayoutAccount.user_id == user_id, PayoutAccount.is_active == True)
            )).scalars().first()
    except HTTPException:
        await db.rollback()
        raise
    except Exception:
        await db.rollback()
        raise

    return _serialize_runner_profile(runner, runner_user, pa)


@router.put("/runner/service-area")
async def update_runner_service_area(
    data: RunnerServiceAreaRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """Updates Runner's registered 8km service-area centre independently of live GPS."""
    user_id = payload.get("sub")
    runner_user = (await db.execute(select(User).where(User.id == user_id))).scalars().first()
    if runner_user is not None and not runner_user.is_active:
        raise HTTPException(status_code=403, detail="Account has been suspended by administration.")
    runner = (await db.execute(select(Runner).where(Runner.user_id == user_id))).scalars().first()
    if not runner:
        raise HTTPException(status_code=404, detail="Runner profile not found")
    if not has_valid_coordinates(data.latitude, data.longitude):
        raise HTTPException(status_code=400, detail="Valid delivery area coordinates are required.")

    runner.service_area_latitude = data.latitude
    runner.service_area_longitude = data.longitude
    if data.village is not None:
        runner.service_area_village = data.village.strip() or None
    if data.panchayat is not None:
        runner.service_area_panchayat = data.panchayat.strip() or None
    if data.block is not None:
        runner.service_area_block = data.block.strip() or None
    if data.district is not None:
        runner.service_area_district = data.district.strip() or None
    if data.state is not None:
        runner.service_area_state = data.state.strip() or None
    if data.pin_code is not None:
        runner.service_area_pin_code = data.pin_code.strip() or None
    runner.service_radius_km = settings.MAX_DELIVERY_RADIUS_KM
    await db.commit()
    await db.refresh(runner)

    pa = (await db.execute(
        select(PayoutAccount).where(PayoutAccount.user_id == user_id, PayoutAccount.is_active == True)
    )).scalars().first()
    return _serialize_runner_profile(runner, runner_user, pa)


@router.get("/runner/service-area/check")
async def check_runner_service_area_eligibility(
    target_lat: float,
    target_lng: float,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """Checks strictly coordinate-based 8km radius eligibility around Runner's registered service-area centre."""
    user_id = payload.get("sub")
    runner = (await db.execute(select(Runner).where(Runner.user_id == user_id))).scalars().first()
    if not runner:
        raise HTTPException(status_code=404, detail="Runner profile not found")
    sa_lat = getattr(runner, "service_area_latitude", None)
    sa_lng = getattr(runner, "service_area_longitude", None)
    if not has_valid_coordinates(sa_lat, sa_lng) or not has_valid_coordinates(target_lat, target_lng):
        return {
            "eligible": False,
            "distance_km": None,
            "service_radius_km": settings.MAX_DELIVERY_RADIUS_KM,
            "reason": "Registered service area coordinates required",
        }
    dist_km = round(calculate_haversine_distance(sa_lat, sa_lng, target_lat, target_lng), 2)
    radius_km = min(float(getattr(runner, "service_radius_km", None) or settings.MAX_DELIVERY_RADIUS_KM), settings.MAX_DELIVERY_RADIUS_KM)
    return {
        "eligible": dist_km <= radius_km,
        "distance_km": dist_km,
        "service_radius_km": radius_km,
        "service_area_village": getattr(runner, "service_area_village", None),
        "service_area_panchayat": getattr(runner, "service_area_panchayat", None),
    }


@router.get("/runner/me")
@router.get("/runner/profile")
@router.get("/runners/profile")
async def get_runner_profile(
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    if is_reviewer_payload(payload) and payload.get("role") != "runner":
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Reviewer token is restricted to another application.")
    user_id = payload.get("sub")
    runner_user = (await db.execute(select(User).where(User.id == user_id))).scalars().first()
    r_res = await db.execute(select(Runner).where(Runner.user_id == user_id))
    runner = r_res.scalars().first()
    if not runner:
        raise HTTPException(status_code=404, detail="Runner profile not found")
    
    orders_res = await db.execute(
        select(Order).where(
            Order.runner_id == runner.id,
            (Order.status == "DELIVERED") | ((Order.status == "CANCELLED") & (Order.runner_cancel_compensation > 0)),
        )
    )
    delivered_orders = orders_res.scalars().all()
    refund_map: dict[str, float] = {}
    if delivered_orders:
        ref_rows = (
            await db.execute(
                select(Refund).where(
                    Refund.order_id.in_([o.id for o in delivered_orders]),
                    Refund.status.in_(["COMPLETED", "PROCESSED"]),
                )
            )
        ).scalars().all()
        for rf in ref_rows:
            refund_map[rf.order_id] = round(refund_map.get(rf.order_id, 0.0) + float(rf.amount or 0.0), 2)
    r_payouts = (
        await db.execute(
            select(PartnerPayout).where(
                PartnerPayout.partner_type == "runner",
                PartnerPayout.partner_id == runner.id,
            )
        )
    ).scalars().all()
    r_adj_rows = (
        await db.execute(
            select(PartnerLedgerAdjustment).where(
                PartnerLedgerAdjustment.partner_type == "runner",
                PartnerLedgerAdjustment.partner_id == runner.id,
            )
        )
    ).scalars().all()
    r_ledger = compute_authoritative_runner_ledger(
        delivered_orders,
        r_payouts,
        refunds_by_order=refund_map,
        adjustments=r_adj_rows,
    )
    eligible_rows_me = [row for row in r_ledger["per_order"] if row["eligible"]]
    eligible_orders = [row["order"] for row in eligible_rows_me]
    ist_tz = timezone(timedelta(hours=5, minutes=30))
    now_ist_me = datetime.now(timezone.utc).astimezone(ist_tz)
    today_start_me = now_ist_me.replace(hour=0, minute=0, second=0, microsecond=0).astimezone(timezone.utc)
    def _is_today_ist(dt):
        if not dt:
            return False
        aware = dt.replace(tzinfo=timezone.utc) if dt.tzinfo is None else dt
        return aware >= today_start_me
    today_earnings_me = max(
        0.0,
        round(
            sum(
                row["runner_payout"]
                for row in eligible_rows_me
                if _is_today_ist(row["order"].delivered_at or row["order"].placed_at)
            )
            + sum(
                float(adj.amount or 0.0)
                for adj in r_adj_rows
                if (adj.adjustment_type or "").upper() in ("REVERSE_PICKUP_FEE", "EXCHANGE_DELIVERY_FEE", "MANUAL_CREDIT", "RESPONSIBILITY_CREDIT")
                and (adj.status or "ACTIVE").upper() in ("ACTIVE", "SETTLED")
                and _is_today_ist(adj.created_at)
            ),
            2,
        ),
    )
    cod_collected = sum(
        float(o.total_amount or 0.0)
        for o in eligible_orders
        if (o.payment_method or "COD").upper() == "COD"
        and (o.collection_mode or "CASH").upper() != "ADMIN_QR"
    )
    r_deposits = (
        await db.execute(select(CodCashDeposit).where(CodCashDeposit.runner_id == runner.id))
    ).scalars().all()
    cash_to_remit = max(0.0, round(cod_collected - sum(float(d.amount or 0.0) for d in r_deposits), 2))
    pa = (await db.execute(
        select(PayoutAccount).where(PayoutAccount.user_id == user_id, PayoutAccount.is_active == True)
    )).scalars().first()
    return _serialize_runner_profile(
        runner,
        runner_user,
        pa,
        today_earnings=today_earnings_me,
        cash_to_remit=cash_to_remit,
        completed_trips=r_ledger["completed_deliveries_count"],
        total_delivery_earnings=r_ledger["total_delivery_earnings"],
        matured_earnings=r_ledger["matured_earnings"],
        maturing_amount=r_ledger["maturing_amount"],
        held_amount=r_ledger["held_amount"],
        available_for_payout=r_ledger["available_for_payout"],
        unpaid_balance=r_ledger["unpaid_balance"],
        total_paid=r_ledger["total_paid"],
    )

@router.patch("/runner/status")
async def update_runner_status(
    data: RunnerStatusUpdate,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    user_id = payload.get("sub")
    r_user = (await db.execute(select(User).where(User.id == user_id))).scalars().first()
    if r_user is not None and not r_user.is_active:
        raise HTTPException(status_code=403, detail="Account has been suspended by administration.")
    r_res = await db.execute(select(Runner).where(Runner.user_id == user_id))
    runner = r_res.scalars().first()
    if not runner:
        raise HTTPException(status_code=404, detail="Runner profile not found")
    if not runner.is_approved and data.is_online:
        raise HTTPException(status_code=400, detail="Runner must be approved by admin before going on duty")
    runner.is_online = data.is_online
    await db.commit()
    return {"message": f"Runner duty is now {'online' if runner.is_online else 'offline'}", "is_online": runner.is_online}

@router.put("/runner/location")
@router.post("/runner/location")
async def update_runner_location(
    data: RunnerLocationUpdate,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Live location update endpoint called by the Runner app.
    Updates ONLY runner's current live GPS coordinates; never alters registered service-area centre.
    """
    user_id = payload.get("sub")
    r_user = (await db.execute(select(User).where(User.id == user_id))).scalars().first()
    if r_user is not None and not r_user.is_active:
        raise HTTPException(status_code=403, detail="Account has been suspended by administration.")
    r_res = await db.execute(select(Runner).where(Runner.user_id == user_id))
    runner = r_res.scalars().first()
    if not runner:
        raise HTTPException(status_code=404, detail="Runner profile not found")
    if not runner.is_approved and payload.get("role") != "admin":
        raise HTTPException(status_code=403, detail="Runner account must be approved before sharing live location.")
    now = datetime.now(timezone.utc)
    runner.current_latitude = data.latitude
    runner.current_longitude = data.longitude
    runner.last_location_updated_at = now
    await db.commit()
    return {
        "status": "ok",
        "latitude": runner.current_latitude,
        "longitude": runner.current_longitude,
        "updated_at": now.isoformat()
    }

@router.post("/vendor/orders/{order_id}/action")
async def vendor_order_action(
    order_id: str,
    action_data: OrderActionRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    res = await db.execute(select(Order).options(selectinload(Order.items)).where(Order.id == order_id))
    order = res.scalars().first()
    if not order:
        raise HTTPException(status_code=404, detail="Order not found")

    vendor_user_id = payload.get("sub")
    is_admin = str(payload.get("role") or "").lower() in ("admin", "super_admin", "hub_manager")

    if not is_admin and not can_viewer_access_cohort(
        viewer_is_rev=is_reviewer_payload(payload),
        viewer_is_pilot=is_pilot_payload(payload),
        target_is_rev=is_reviewer_order_id(order.id),
        target_is_pilot=is_pilot_record(order),
    ):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Forbidden: Order belongs to a separate sandbox/pilot/production scope.",
        )

    if not is_admin:
        s_res = await db.execute(select(Store).where(Store.owner_id == vendor_user_id))
        store = s_res.scalars().first()
        if not store:
            raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="No store associated with this vendor account")
        if not store.is_approved:
            raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Store is pending administrative approval")
        if not store.is_online:
            raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Store is currently offline")
        if order.store_id != store.id:
            raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Forbidden: You cannot modify orders belonging to another vendor's store")

    if not _is_confirmed_order(order):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Cannot process an unconfirmed online order before payment confirmation."
        )

    act = action_data.action.upper()
    now = datetime.now(timezone.utc)
    
    if act in ["ACCEPT", "PREPARING", "PREPARE"]:
        if order.status not in ["PLACED", "PENDING", "CONFIRMED"]:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=f"Cannot ACCEPT order in status '{order.status}'. Order must be 'PENDING', 'PLACED', or 'CONFIRMED'.")
        order.status = "ACCEPTED"
        if getattr(order, "food_prep_status", None) is not None or action_data.food_prep_status:
            order.food_prep_status = (action_data.food_prep_status or "PREPARING").strip().upper()
        if action_data.estimated_prep_minutes is not None:
            order.estimated_prep_minutes = max(1, min(180, int(action_data.estimated_prep_minutes)))
        title = "दुकानदार ने स्वीकार किया (Accepted & Preparing)"
    elif act in ["FOOD_READY"]:
        if order.status not in ["PLACED", "PENDING", "CONFIRMED", "ACCEPTED", "PREPARING", "PACKED", "READY_FOR_PICKUP"]:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=f"Cannot mark food ready in status '{order.status}'.")
        order.food_prep_status = "READY_FOR_PICKUP"
        if order.status in ["PLACED", "PENDING", "CONFIRMED", "ACCEPTED", "PREPARING"]:
            order.status = "READY_FOR_PICKUP"
        title = "खाना तैयार है (Food Ready for Pickup)"
    elif act in ["PACK", "PACKED", "READY_FOR_PICKUP"]:
        if order.status not in ["ACCEPTED", "PREPARING", "PLACED", "PENDING", "CONFIRMED"]:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=f"Cannot PACK order in status '{order.status}'.")
        order.status = "PACKED" if act in ["PACK", "PACKED"] else "READY_FOR_PICKUP"
        if getattr(order, "food_prep_status", None) is not None:
            order.food_prep_status = "READY_FOR_PICKUP"
        title = "सामान पैक हो गया (Packed & Ready)"
    elif act in ["HANDOFF", "HANDED_OFF"]:
        if order.status not in ["PACKED", "READY_FOR_PICKUP", "RUNNER_ASSIGNED"]:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=f"Cannot hand off order from status '{order.status}'. Order must be 'PACKED', 'READY_FOR_PICKUP', or 'RUNNER_ASSIGNED'.")
        if not order.runner_id:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Wait for a delivery partner to accept the order before verifying handover PIN."
            )
        expected_code = str(sum(ord(ch) * (idx + 1) for idx, ch in enumerate(order.runner_id)) % 9000 + 1000)
        code = (action_data.handover_code or "").strip()
        if not code or code != expected_code:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="गलत रनर हैंडओवर कोड (Invalid Runner 4-Digit Handover Code)"
            )
        order.status = "PICKED_UP"
        if getattr(order, "food_prep_status", None) is not None:
            order.food_prep_status = "HANDED_OFF"
        title = "डिलीवरी साथी को सौंपा (Handed off to Runner)"
    elif act == "REJECT":
        if order.status not in ["PLACED", "PENDING", "CONFIRMED", "ACCEPTED"]:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=f"Cannot REJECT order in status '{order.status}'. Order must be 'PLACED', 'CONFIRMED', or 'ACCEPTED'.")
        order.status = "CANCELLED"
        order.responsibility = "VENDOR"
        reject_reason = (action_data.reason or "Rejected by store vendor").strip()
        order.cancel_reason_code = reject_reason[:120]
        await _restore_order_inventory(db, order)
        cust_u = (await db.execute(select(User).where(User.id == order.customer_id))).scalars().first()
        if cust_u:
            record_genuine_cancellation_exemption(
                db,
                user=cust_u,
                order=order,
                exemption_reason="VENDOR_CANCELLED",
                actor_id=vendor_user_id,
                actor_role=payload.get("role") or "vendor",
                notes=reject_reason,
            )
        was_paid_online = getattr(order, "payment_status", None) == "PAID" and str(order.payment_method or "").upper() == "ONLINE"
        if was_paid_online:
            from app.api.v1.payments import execute_order_refund
            try:
                await execute_order_refund(
                    db,
                    order,
                    actor_user_id=vendor_user_id,
                    reason=f"Store cancelled order: {reject_reason}",
                    refund_type="FULL",
                    refund_scope="CANCEL",
                    approved_by=vendor_user_id,
                )
            except HTTPException as exc:
                order.refund_status = "FAILED"
        elif getattr(order, "payment_status", None) == "PAID":
            order.refund_status = order.refund_status or "PENDING"
        create_user_notification(
            db,
            user_id=order.customer_id,
            title=f"Order Cancelled by Store: #{_short_order_code(order.id)}",
            title_hi=f"दुकानदार द्वारा ऑर्डर रद्द: #{_short_order_code(order.id)}",
            body=(
                f"Store cancelled Order #{_short_order_code(order.id)} ({reject_reason}). "
                + ("Full online refund has been initiated automatically." if was_paid_online else "")
            ),
            body_hi=(
                f"दुकानदार ने ऑर्डर #{_short_order_code(order.id)} रद्द कर दिया है। "
                + ("आपका पूरा ऑनलाइन रिफंड अपने-आप शुरू कर दिया गया है।" if was_paid_online else "")
            ),
            notif_type="order",
            reference_type="order",
            reference_id=order.id,
        )
        title = "दुकानदार द्वारा अस्वीकृत (Rejected)"
    else:
        raise HTTPException(status_code=400, detail="Invalid vendor action")

    if action_data.item_serials and act in ["PACK", "PACKED", "READY_FOR_PICKUP", "HANDOFF", "HANDED_OFF"]:
        oi_rows = (
            await db.execute(select(OrderItem).where(OrderItem.order_id == order.id))
        ).scalars().all()
        for oi in oi_rows:
            serial_val = (
                action_data.item_serials.get(oi.id)
                or action_data.item_serials.get(oi.product_id)
            )
            if isinstance(serial_val, str) and serial_val.strip():
                oi.device_serial_or_imei = serial_val.strip()[:120]
        
    db.add(OrderTimeline(order_id=order.id, status=order.status, title=title, timestamp=now))
    if act in ["ACCEPT", "PREPARING", "PREPARE", "FOOD_READY", "PACK", "PACKED", "READY_FOR_PICKUP", "HANDOFF", "HANDED_OFF"]:
        short_oid = _short_order_code(order.id)
        vendor_notif_copy = {
            "ACCEPTED": (
                f"Order Accepted: #{short_oid}",
                f"ऑर्डर स्वीकार हुआ: #{short_oid}",
                "The store accepted your order and started preparing it.",
                "दुकान ने आपका ऑर्डर स्वीकार कर लिया है और तैयार कर रही है।",
            ),
            "PACKED": (
                f"Order Packed & Ready: #{short_oid}",
                f"ऑर्डर पैक और तैयार: #{short_oid}",
                "Your order is packed and ready for delivery pickup.",
                "आपका ऑर्डर पैक होकर डिलीवरी पिकअप के लिए तैयार है।",
            ),
            "READY_FOR_PICKUP": (
                f"Order Ready for Pickup: #{short_oid}",
                f"ऑर्डर पिकअप के लिए तैयार: #{short_oid}",
                "Your order is ready for our delivery partner to pick up.",
                "आपका ऑर्डर डिलीवरी पार्टनर के पिकअप के लिए तैयार है।",
            ),
            "PICKED_UP": (
                f"Order Picked Up: #{short_oid}",
                f"ऑर्डर पिक हो गया: #{short_oid}",
                "A delivery partner picked up your order from the store.",
                "डिलीवरी पार्टनर ने दुकान से आपका ऑर्डर पिक कर लिया है।",
            ),
        }
        t_en, t_hi, b_en, b_hi = vendor_notif_copy.get(
            order.status,
            (
                f"Order Update: #{short_oid}",
                f"ऑर्डर अपडेट: #{short_oid}",
                f"Your order status is now {order.status.replace('_', ' ').title()}.",
                f"आपके ऑर्डर की वर्तमान स्थिति: {title}",
            ),
        )
        create_user_notification(
            db,
            user_id=order.customer_id,
            title=t_en,
            title_hi=t_hi,
            body=b_en,
            body_hi=b_hi,
            notif_type="order",
            reference_type="order",
            reference_id=order.id,
        )
    await db.commit()
    if act == "REJECT":
        from app.api.v1.stores import invalidate_store_products_cache
        invalidate_store_products_cache(order.store_id)

    try:
        await ws_manager.emit_order_update(order.id, order.status, {
            "store_id": order.store_id,
            "runner_id": order.runner_id
        })
        if order.status in ["PACKED", "READY_FOR_PICKUP"]:
            await ws_manager.emit_mission_assigned({
                "order_id": order.id,
                "store_id": order.store_id,
                "total_amount": order.total_amount,
                "delivery_fee": order.delivery_fee,
                "distance_km": getattr(order, "distance_km", None),
                "runner_payout": getattr(order, "runner_payout", None)
            })
    except Exception:
        pass

    return {"message": f"Order status updated to {order.status}", "status": order.status}

@router.post("/runner/jobs/{order_id}/action")
async def runner_job_action(
    order_id: str,
    action_data: OrderActionRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    runner_user_id = payload.get("sub")
    is_admin = str(payload.get("role") or "").lower() in ("admin", "super_admin", "hub_manager")
    runner = None
    if not is_admin:
        r_user = (await db.execute(select(User).where(User.id == runner_user_id))).scalars().first()
        if r_user is not None and not r_user.is_active:
            raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Account has been suspended by administration")
        r_res = await db.execute(select(Runner).where(Runner.user_id == runner_user_id))
        runner = r_res.scalars().first()
        if not runner:
            raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Runner profile required to accept delivery jobs")
        if not runner.is_approved:
            raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Runner account is pending administrative approval")
    
    res = await db.execute(select(Order).options(selectinload(Order.items)).where(Order.id == order_id))
    order = res.scalars().first()
    if not order:
        raise HTTPException(status_code=404, detail="Order not found")

    if not is_admin and not can_viewer_access_cohort(
        viewer_is_rev=is_reviewer_payload(payload),
        viewer_is_pilot=is_pilot_payload(payload),
        target_is_rev=is_reviewer_order_id(order.id),
        target_is_pilot=is_pilot_record(order),
    ):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Forbidden: Order belongs to a separate sandbox/pilot/production scope.",
        )

    if not _is_confirmed_order(order):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Cannot accept or update an unconfirmed online order before payment confirmation."
        )

    act = action_data.action.upper()
    now = datetime.now(timezone.utc)
    
    if act == "ACCEPT":
        if not is_admin and runner and not runner.is_online:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Please go On Duty before accepting delivery jobs."
            )
        # Enforce 8km service-area dispatch eligibility around Runner's registered service-area centre (fallback to current GPS if unconfigured in legacy tests)
        ref_lat = (
            runner.service_area_latitude
            if (runner and getattr(runner, "service_area_latitude", None) is not None)
            else (runner.current_latitude if runner else None)
        )
        ref_lng = (
            runner.service_area_longitude
            if (runner and getattr(runner, "service_area_longitude", None) is not None)
            else (runner.current_longitude if runner else None)
        )
        if not is_admin and runner and ref_lat is not None and ref_lng is not None:
            s_res = await db.execute(select(Store).where(Store.id == order.store_id))
            st = s_res.scalars().first()
            if st and st.latitude is not None and st.longitude is not None:
                store_radius = resolve_store_delivery_radius_km(st)
                runner_radius = float(getattr(runner, "service_radius_km", None) or settings.MAX_DELIVERY_RADIUS_KM)
                max_km = max(runner_radius, store_radius)
                max_km_label = int(max_km) if float(max_km).is_integer() else max_km
                dist_to_store = calculate_haversine_distance(st.latitude, st.longitude, ref_lat, ref_lng)
                if dist_to_store > max_km:
                    raise HTTPException(
                        status_code=status.HTTP_400_BAD_REQUEST,
                        detail=f"Out of delivery service area. Store is {dist_to_store:.1f} km away (max {max_km_label} km from your delivery area centre)."
                    )

        # Atomic conditional update to prevent concurrent claiming race conditions
        from sqlalchemy import update
        target_runner_id = runner.id if runner else None
        stmt_accept = (
            update(Order)
            .where(
                Order.id == order.id,
                Order.status.in_(["READY_FOR_PICKUP", "PACKED", "ACCEPTED", "PREPARING"]),
                (Order.runner_id.is_(None) | (Order.runner_id == target_runner_id))
            )
            .values(
                runner_id=target_runner_id,
                status="RUNNER_ASSIGNED"
            )
        )
        res_accept = await db.execute(stmt_accept)
        if res_accept.rowcount == 0 and not is_admin:
            # Check why it couldn't be claimed
            check_res = await db.execute(select(Order).where(Order.id == order_id))
            latest_order = check_res.scalars().first()
            if latest_order and (
                (latest_order.runner_id and runner and latest_order.runner_id != runner.id) or
                latest_order.status in ["RUNNER_ASSIGNED", "PICKED_UP", "OUT_FOR_DELIVERY", "DELIVERED"]
            ):
                raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail="Order has already been assigned to another delivery runner")
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=f"Cannot ACCEPT job in status '{latest_order.status if latest_order else order.status}'.")

        order.status = "RUNNER_ASSIGNED"
        if runner:
            order.runner_id = runner.id
        title = "डिलीवरी साथी तय हुआ (Runner Assigned)"
    elif act in ["PICKUP", "PICKED_UP"]:
        if not is_admin and runner and order.runner_id != runner.id:
            raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Forbidden: Order is assigned to another delivery runner")
        if order.status not in ["RUNNER_ASSIGNED", "PACKED"]:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=f"Cannot PICKUP order from status '{order.status}'. Order must be 'RUNNER_ASSIGNED' or 'PACKED'.")
        order.status = "PICKED_UP"
        title = "सामान दुकान से उठाया (Picked Up)"
    elif act in ["OUT_FOR_DELIVERY", "OUT"]:
        if not is_admin and runner and order.runner_id != runner.id:
            raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Forbidden: Order is assigned to another delivery runner")
        if order.status != "PICKED_UP":
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=f"Cannot transition to OUT_FOR_DELIVERY from status '{order.status}'. Order must be 'PICKED_UP'.")
        order.status = "OUT_FOR_DELIVERY"
        title = "डिलीवरी के लिए निकल चुके हैं (Out for Delivery)"
    elif act in ["DELIVER", "DELIVERED"]:
        if not is_admin and runner and order.runner_id != runner.id:
            raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Forbidden: Order is assigned to another delivery runner")
        if order.status != "OUT_FOR_DELIVERY":
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=f"Cannot DELIVER order from status '{order.status}'. Prerequisites not met: order must be 'OUT_FOR_DELIVERY'.")
        # Strict OTP verification
        if not action_data.delivery_otp or action_data.delivery_otp.strip() != order.delivery_otp.strip():
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="गलत डिलीवरी ओटीपी (Invalid Customer Delivery OTP)"
            )
        if order.payment_method == "ONLINE" and order.payment_status != "PAID":
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Online payment is not confirmed yet. Complete payment or ask customer to switch to COD first.",
            )

        from sqlalchemy import update
        next_coll_mode = order.collection_mode
        next_pay_status = order.payment_status
        next_ogf = order.online_gateway_fee
        next_vpd = order.vendor_processing_deduction
        next_vpg = order.vendor_processing_gst
        next_dpv = order.deduction_policy_version
        is_pending_admin_qr = False
        if (order.payment_method or "").upper() == "COD":
            raw_mode = action_data.collection_mode or ("ADMIN_QR" if getattr(action_data, 'reason', '') == 'ADMIN_QR' else "CASH")
            coll_mode = raw_mode.strip().upper() if isinstance(raw_mode, str) and raw_mode.strip() else "CASH"
            if coll_mode not in ("CASH", "ADMIN_QR"):
                coll_mode = "CASH"
            next_coll_mode = coll_mode
            if coll_mode == "ADMIN_QR":
                already_verified_paid = (
                    (order.payment_status or "").upper() == "PAID"
                    and bool(getattr(order, "transaction_id", None))
                )
                if already_verified_paid:
                    next_pay_status = "PAID"
                else:
                    next_pay_status = "PENDING_VERIFICATION"
                    is_pending_admin_qr = True
            elif action_data.cash_collected is False:
                next_pay_status = "PENDING"
            elif action_data.cash_collected is True or coll_mode == "CASH":
                next_pay_status = "PAID"
            else:
                next_pay_status = "PENDING"
            next_ogf = 0.0
            next_vpd = 0.0
            next_vpg = 0.0
            next_dpv = None

        deliver_conds = [Order.id == order.id, Order.status == "OUT_FOR_DELIVERY"]
        if not is_admin and runner:
            deliver_conds.append(Order.runner_id == runner.id)
        res_deliver = await db.execute(
            update(Order)
            .where(*deliver_conds)
            .values(
                status="DELIVERED",
                delivered_at=now,
                collection_mode=next_coll_mode,
                payment_status=next_pay_status,
                online_gateway_fee=next_ogf,
                vendor_processing_deduction=next_vpd,
                vendor_processing_gst=next_vpg,
                deduction_policy_version=next_dpv,
            )
        )
        if res_deliver.rowcount == 0:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="Delivery has already been completed or status changed.",
            )

        order.status = "DELIVERED"
        order.delivered_at = now
        order.collection_mode = next_coll_mode
        order.payment_status = next_pay_status
        order.online_gateway_fee = next_ogf
        order.vendor_processing_deduction = next_vpd
        order.vendor_processing_gst = next_vpg
        order.deduction_policy_version = next_dpv

        cust_u = (await db.execute(select(User).where(User.id == order.customer_id))).scalars().first()
        if cust_u:
            await reset_cancellation_strikes_on_delivery(db, user=cust_u, order=order)
        create_user_notification(
            db,
            user_id=order.customer_id,
            title=f"Order Delivered: #{_short_order_code(order.id)}",
            title_hi=f"ऑर्डर डिलीवर हो गया: #{_short_order_code(order.id)}",
            body=f"Your order #{_short_order_code(order.id)} has been delivered successfully.",
            body_hi=f"आपका ऑर्डर #{_short_order_code(order.id)} सफलतापूर्वक डिलीवर हो गया है।",
            notif_type="delivery",
            reference_type="order",
            reference_id=order.id,
        )

        title = (
            "डिलीवरी पूर्ण — Admin QR भुगतान सत्यापन लंबित (Delivered — Admin QR Verification Pending)"
            if is_pending_admin_qr
            else "सफलतापूर्वक डिलीवर हुआ (Delivered)"
        )
    else:
        raise HTTPException(status_code=400, detail="Invalid runner action")

    db.add(OrderTimeline(order_id=order.id, status=order.status, title=title, timestamp=now))
    if act in ["ACCEPT", "PICKUP", "PICKED_UP", "OUT_FOR_DELIVERY", "OUT"]:
        short_oid = _short_order_code(order.id)
        runner_notif_copy = {
            "RUNNER_ASSIGNED": (
                f"Delivery Partner Assigned: #{short_oid}",
                f"डिलीवरी पार्टनर तय हुआ: #{short_oid}",
                f"{runner.full_name if runner else 'A delivery partner'} has been assigned to deliver your order.",
                f"{runner.full_name if runner else 'डिलीवरी पार्टनर'} आपका ऑर्डर पहुंचाने के लिए तय हो गए हैं।",
            ),
            "PICKED_UP": (
                f"Order Picked Up: #{short_oid}",
                f"ऑर्डर पिक हो गया: #{short_oid}",
                "Your order has been picked up and will reach you soon.",
                "आपका ऑर्डर दुकान से पिक हो गया है और जल्द आप तक पहुंचेगा।",
            ),
            "OUT_FOR_DELIVERY": (
                f"Out for Delivery: #{short_oid}",
                f"ऑर्डर रास्ते में है: #{short_oid}",
                "Your delivery partner is on the way with your order.",
                "डिलीवरी पार्टनर आपका ऑर्डर लेकर रास्ते में हैं।",
            ),
        }
        t_en, t_hi, b_en, b_hi = runner_notif_copy.get(
            order.status,
            (
                f"Delivery Update: #{short_oid}",
                f"डिलीवरी अपडेट: #{short_oid}",
                f"Your delivery status is now {order.status.replace('_', ' ').title()}.",
                f"डिलीवरी स्थिति: {title}",
            ),
        )
        create_user_notification(
            db,
            user_id=order.customer_id,
            title=t_en,
            title_hi=t_hi,
            body=b_en,
            body_hi=b_hi,
            notif_type="delivery",
            reference_type="order",
            reference_id=order.id,
        )
        if act == "ACCEPT" and order.vendor_id:
            create_user_notification(
                db,
                user_id=order.vendor_id,
                title=f"Delivery Partner Assigned: #{short_oid}",
                title_hi=f"डिलीवरी पार्टनर तय: #{short_oid}",
                body=f"{runner.full_name if runner else 'Delivery partner'} accepted Order #{short_oid} for pickup.",
                body_hi=f"{runner.full_name if runner else 'डिलीवरी पार्टनर'} ने ऑर्डर #{short_oid} पिकअप के लिए स्वीकार किया।",
                notif_type="delivery",
                reference_type="order",
                reference_id=order.id,
            )
    elif act in ["DELIVER", "DELIVERED"] and order.vendor_id:
        create_user_notification(
            db,
            user_id=order.vendor_id,
            title=f"Order Delivered: #{_short_order_code(order.id)}",
            title_hi=f"ऑर्डर डिलीवर हुआ: #{_short_order_code(order.id)}",
            body=f"Order #{_short_order_code(order.id)} was delivered and OTP verified.",
            body_hi=f"ऑर्डर #{_short_order_code(order.id)} सफलतापूर्वक डिलीवर हो गया है।",
            notif_type="delivery",
            reference_type="order",
            reference_id=order.id,
        )
    await db.commit()

    try:
        await ws_manager.emit_order_update(order.id, order.status, {
            "runner_id": order.runner_id,
            "delivered_at": order.delivered_at.isoformat() if order.delivered_at else None
        })
    except Exception:
        pass

    return {
        "message": f"Order status updated to {order.status}",
        "status": order.status,
        "payment_status": order.payment_status,
        "collection_mode": order.collection_mode,
    }

def _build_order_response_obj(
    order: Order,
    *,
    current_user_id: Optional[str],
    role: Optional[str],
    held_vendor_amount: float,
    latest_return_status: Optional[str],
    now: datetime,
) -> OrderResponse:
    """Formats an eager-loaded Order ORM instance into an OrderResponse without extra DB round-trips."""
    def _ensure_utc(dt: datetime) -> datetime:
        return dt.replace(tzinfo=timezone.utc) if dt.tzinfo is None else dt.astimezone(timezone.utc)

    placed_utc = _ensure_utc(order.placed_at)
    cancel_deadline = _ensure_utc(order.cancel_until)

    seconds_remaining = max(0, int((cancel_deadline - now).total_seconds()))
    can_cancel = (order.status in ("PLACED", "CONFIRMED") and seconds_remaining > 0)

    # Security: Delivery PIN is strictly customer-only (never Vendor or Runner; dedicated /delivery-otp & Customer UI also gate on payment confirmation).
    is_cust = bool(current_user_id and order.customer_id == current_user_id)
    is_admin = (str(role or "").lower() in ("admin", "super_admin", "hub_manager"))
    is_vendor_owner = bool(role == "vendor" or (order.store and current_user_id and order.store.owner_id == current_user_id))
    exposed_otp = order.delivery_otp if (is_cust or is_admin) else None

    items_out = [
        OrderItemDetail(
            id=i.id,
            product_id=i.product_id,
            name_en=i.product_name_en,
            name_hi=i.product_name_hi,
            unit=i.unit,
            unit_price=i.unit_price,
            quantity=i.quantity,
            total_price=i.total_price,
            mrp=getattr(i, 'mrp', None),
            vendor_price=(getattr(i, 'vendor_price', None) or i.unit_price) if (is_admin or is_vendor_owner) else None,
            platform_markup=(getattr(i, 'platform_markup', None) if getattr(i, 'platform_markup', None) is not None else (getattr(i, 'item_margin', None) or 0.0)) if is_admin else None,
            display_price=(getattr(i, 'display_price', None) if getattr(i, 'display_price', None) is not None else (getattr(i, 'customer_price', None) or i.unit_price)) if not (is_vendor_owner and not is_admin) else None,
            customer_price=(getattr(i, 'display_price', None) if getattr(i, 'display_price', None) is not None else (getattr(i, 'customer_price', None) or i.unit_price)) if not (is_vendor_owner and not is_admin) else None,
            item_margin=(getattr(i, 'effective_markup', None) if getattr(i, 'effective_markup', None) is not None else (getattr(i, 'item_margin', None) or 0.0)) if is_admin else None,
            image_url=i.image_url,
            category=getattr(i, 'category', None),
            selected_variant_id=getattr(i, 'selected_variant_id', None),
            selected_variant_label=getattr(i, 'selected_variant_label', None),
            selected_size=getattr(i, 'selected_size', None),
            selected_colour=getattr(i, 'selected_colour', None),
            selected_addons=_parse_json_list(getattr(i, 'selected_addons_json', None)),
            return_window_hours=int(getattr(i, 'return_window_hours_snapshot', None) or 24),
            device_serial_masked=_mask_serial_value(getattr(i, 'device_serial_or_imei', None)),
            device_serial_or_imei=(
                getattr(i, 'device_serial_or_imei', None)
                if (is_cust or is_admin or is_vendor_owner)
                else None
            ),
        )
        for i in order.items
    ]

    timeline_out = [
        OrderTimelineDetail(
            status=t.status,
            title=t.title,
            description=t.description,
            timestamp=_ensure_utc(t.timestamp)
        )
        for t in order.timeline
    ]

    # Section 4 - Strict Runner Isolation & Privacy:
    # Runner cannot see customer's full address before accepting the order (minimal discovery info).
    # Once assigned, only the assigned runner sees the delivery address.
    is_assigned_runner = (
        order.runner and (
            order.runner.user_id == current_user_id or
            ("user" in order.runner.__dict__ and order.runner.user and order.runner.user.id == current_user_id)
        )
    )
    snap_village = _order_addr_field(order, "delivery_village", "village")
    snap_formatted = getattr(order, "delivery_formatted_address", None)
    snap_landmark = _order_addr_field(order, "delivery_landmark", "landmark")
    snap_block = _order_addr_field(order, "delivery_block", "block")
    snap_district = _order_addr_field(order, "delivery_district", "district")
    snap_lat = _order_addr_field(order, "delivery_latitude", "latitude")
    snap_lng = _order_addr_field(order, "delivery_longitude", "longitude")
    snap_phone = _order_addr_field(order, "delivery_phone", "phone")
    if role == "runner" and not is_assigned_runner and not is_admin:
        deliv_addr = (
            f"Village: {snap_village} (Full address visible upon accepting mission)"
            if snap_village else "Village: Local (Full address visible upon accepting mission)"
        )
    else:
        if snap_formatted and str(snap_formatted).strip():
            deliv_addr = str(snap_formatted).strip()
        elif snap_village:
            deliv_addr = f"{snap_village}, {snap_landmark + ', ' if snap_landmark else ''}{snap_block or ''}, {snap_district or ''}".strip(", ")
        else:
            deliv_addr = "Delivery address unavailable"

    runner_base = getattr(order, "runner_payout", None) if getattr(order, "runner_payout", None) is not None else round((order.delivery_fee or 0.0) * 0.80, 2)
    payout_val = round(runner_base, 2)
    from app.api.v1.payments import _expected_refund_timeline, _resolve_refund_method
    computed_handover = None
    if order.runner_id and (is_assigned_runner or is_vendor_owner or is_admin):
        computed_handover = str(sum(ord(ch) * (idx + 1) for idx, ch in enumerate(order.runner_id)) % 9000 + 1000)
    resolved_r_method = _resolve_refund_method(order) if getattr(order, "refund_status", None) or getattr(order, "refund_amount", None) else None

    return OrderResponse(
        id=order.id,
        order_id=getattr(order, "order_id", None) or order.id,
        customer_id=order.customer_id,
        vendor_id=getattr(order, "vendor_id", None) or (order.store.owner_id if order.store else None),
        delivery_village=snap_village,
        customer_name=getattr(order, "delivery_recipient_name", None) or (order.customer.name if order.customer else None),
        customer_phone=(snap_phone or (order.customer.phone if order.customer else None)) if (is_cust or is_assigned_runner or is_admin) else None,
        store_id=order.store_id,
        store_name=order.store.shop_name if order.store else "GaonBazaar Store",
        store_phone=(
            order.store.owner.phone
            if (order.store and order.store.owner and (is_vendor_owner or is_assigned_runner or is_admin))
            else None
        ),
        runner_id=order.runner_id,
        runner_name=order.runner.full_name if order.runner else None,
        runner_phone=(
            order.runner.user.phone
            if (order.runner and "user" in order.runner.__dict__ and order.runner.user and hasattr(order.runner.user, "phone"))
            else None
        ),
        delivery_address=deliv_addr,
        store_latitude=order.store.latitude if order.store else None,
        store_longitude=order.store.longitude if order.store else None,
        store_address=(
            f"{order.store.shop_name}, {order.store.village}" + (f", {order.store.landmark}" if order.store.landmark else "")
            if order.store else None
        ),
        delivery_latitude=snap_lat if (is_cust or is_assigned_runner or is_admin) else None,
        delivery_longitude=snap_lng if (is_cust or is_assigned_runner or is_admin) else None,
        distance_km=getattr(order, "distance_km", None),
        cancellation_reason=getattr(order, "cancellation_reason", None) or getattr(order, "cancel_reason_code", None),
        status=order.status,
        subtotal=order.subtotal,
        delivery_fee=order.delivery_fee,
        original_delivery_fee=getattr(order, "original_delivery_fee", None),
        platform_fee=order.platform_fee,
        cod_fee=float(getattr(order, "cod_fee", None) or 0.0),
        total_amount=order.total_amount,
        offer_tag=getattr(order, "offer_tag", None),
        payment_method=order.payment_method,
        payment_submethod=getattr(order, "payment_submethod", None),
        payment_status=order.payment_status,
        collection_mode=getattr(order, "collection_mode", None),
        food_prep_status=getattr(order, "food_prep_status", None),
        estimated_prep_minutes=getattr(order, "estimated_prep_minutes", None),
        active_return_status=latest_return_status,
        held_vendor_amount=held_vendor_amount,
        payment_order_id=getattr(order, "payment_order_id", None),
        transaction_id=getattr(order, "transaction_id", None),
        vendor_processing_deduction=getattr(order, "vendor_processing_deduction", None) or 0.0,
        vendor_processing_gst=getattr(order, "vendor_processing_gst", None) or 0.0,
        razorpay_gateway_fee_actual=getattr(order, "razorpay_gateway_fee_actual", None),
        razorpay_gateway_tax_actual=getattr(order, "razorpay_gateway_tax_actual", None),
        deduction_policy_version=getattr(order, "deduction_policy_version", None),
        refund_status=getattr(order, "refund_status", None),
        refund_amount=getattr(order, "refund_amount", None),
        razorpay_refund_id=getattr(order, "razorpay_refund_id", None),
        refund_method=resolved_r_method,
        refund_timeline=_expected_refund_timeline(resolved_r_method) if resolved_r_method else None,
        responsibility=getattr(order, "responsibility", None),
        cancel_reason_code=getattr(order, "cancel_reason_code", None),
        is_abusive_cancel=bool(getattr(order, "is_abusive_cancel", False)),
        runner_cancel_compensation=round(float(getattr(order, "runner_cancel_compensation", 0.0) or 0.0), 2),
        handover_code=computed_handover,
        delivery_otp=exposed_otp,
        runner_payout=payout_val,
        placed_at=placed_utc,
        delivered_at=_ensure_utc(order.delivered_at) if getattr(order, "delivered_at", None) else None,
        cancel_until=cancel_deadline,
        can_cancel=can_cancel,
        cancel_seconds_remaining=seconds_remaining,
        items=items_out,
        timeline=timeline_out
    )


async def _format_orders_batch(
    order_ids: List[str],
    db: AsyncSession,
    current_user_id: Optional[str] = None,
    role: Optional[str] = None,
) -> List[OrderResponse]:
    """Batch-loads orders and open return metadata in chunked queries, preserving order_ids sequence."""
    if not order_ids:
        return []

    from app.api.v1.returns import get_open_return_holds_by_order

    orders_by_id: dict[str, Order] = {}
    held_map: dict[str, float] = {}
    latest_return_map: dict[str, str] = {}

    chunk_size = 400
    for idx in range(0, len(order_ids), chunk_size):
        chunk = list(order_ids[idx:idx + chunk_size])
        res = await db.execute(
            select(Order)
            .options(
                selectinload(Order.store).selectinload(Store.owner),
                selectinload(Order.customer),
                selectinload(Order.runner).selectinload(Runner.user),
                selectinload(Order.delivery_address),
                selectinload(Order.items),
                selectinload(Order.timeline),
            )
            .where(Order.id.in_(chunk))
        )
        for o in res.scalars().all():
            orders_by_id[o.id] = o

        held_chunk = await get_open_return_holds_by_order(db, chunk)
        held_map.update(held_chunk)

        ret_rows = (
            await db.execute(
                select(ReturnRequest.order_id, ReturnRequest.status)
                .where(ReturnRequest.order_id.in_(chunk))
                .order_by(ReturnRequest.created_at.desc())
            )
        ).all()
        for ret_oid, ret_status in ret_rows:
            if ret_oid not in latest_return_map:
                latest_return_map[ret_oid] = ret_status

    now = datetime.now(timezone.utc)
    out: List[OrderResponse] = []
    for oid in order_ids:
        order = orders_by_id.get(oid)
        if order is None:
            continue
        out.append(
            _build_order_response_obj(
                order,
                current_user_id=current_user_id,
                role=role,
                held_vendor_amount=held_map.get(oid, 0.0),
                latest_return_status=latest_return_map.get(oid),
                now=now,
            )
        )
    return out


async def _format_order_response(
    order_id: str,
    db: AsyncSession,
    current_user_id: Optional[str] = None,
    role: Optional[str] = None
) -> Optional[OrderResponse]:
    batch = await _format_orders_batch([order_id], db, current_user_id=current_user_id, role=role)
    return batch[0] if batch else None

async def _authorize_order_messaging(order_id: str, payload: dict, db: AsyncSession, denied_detail: str):
    """Verifies caller is the customer, store owner, assigned/approved runner, or admin for order chat."""
    user_id = payload.get("sub")
    role = payload.get("role")

    res = await db.execute(
        select(Order)
        .options(selectinload(Order.store), selectinload(Order.runner))
        .where(Order.id == order_id)
    )
    order = res.scalars().first()
    if not order:
        raise HTTPException(status_code=404, detail="Order not found")

    is_cust = order.customer_id == user_id
    is_owner = bool(order.store and order.store.owner_id == user_id)
    is_runner = bool(order.runner and order.runner.user_id == user_id)
    if not is_runner and role == "runner" and order.runner_id is None:
        approved_runner = (
            await db.execute(
                select(Runner.id).where(Runner.user_id == user_id, Runner.is_approved == True)
            )
        ).scalars().first()
        is_runner = approved_runner is not None
    is_admin = role in ("admin", "super_admin", "hub_manager")

    if not is_admin and is_reviewer_payload(payload) != is_reviewer_order_id(order.id):
        raise HTTPException(status_code=403, detail=denied_detail)
    if not (is_cust or is_owner or is_runner or is_admin):
        raise HTTPException(status_code=403, detail=denied_detail)
    if not _is_confirmed_order(order):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Order communication is unavailable until online payment is confirmed."
        )
    return order, user_id, role or "customer", is_cust, is_runner


def _serialize_order_message(m: OrderMessage) -> OrderMessageResponse:
    return OrderMessageResponse(
        id=m.id,
        order_id=m.order_id,
        sender_id=m.sender_id,
        sender_role=m.sender_role,
        sender_name=m.sender_name,
        message_type=m.message_type,
        content=m.content,
        message=m.content,
        latitude=m.latitude,
        longitude=m.longitude,
        location_title=m.location_title,
        created_at=m.created_at,
    )


@router.get("/orders/{order_id}/messages", response_model=List[OrderMessageResponse])
async def get_order_messages(
    order_id: str,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    order, user_id, role, is_cust, _is_runner = await _authorize_order_messaging(
        order_id, payload, db, "Not authorized to access messages for this order"
    )
    is_assigned_runner = bool(order.runner and order.runner.user_id == user_id)
    is_admin = (role or "").lower() in ("admin", "super_admin", "hub_manager")

    msg_res = await db.execute(
        select(OrderMessage).where(OrderMessage.order_id == order_id).order_by(OrderMessage.created_at.asc())
    )
    msgs = msg_res.scalars().all()
    live_types = ("LIVE_LOCATION", "LIVE_LOCATION_START")
    if (order.status or "").upper() in ("DELIVERED", "CANCELLED", "REJECTED", "RETURNED"):
        msgs = [m for m in msgs if (m.message_type or "").upper() not in live_types]
    elif not (is_cust or is_assigned_runner or is_admin):
        msgs = [m for m in msgs if (m.message_type or "").upper() not in live_types]
    return [_serialize_order_message(m) for m in msgs]

@router.post("/orders/{order_id}/messages", response_model=OrderMessageResponse, status_code=status.HTTP_201_CREATED)
async def send_order_message(
    order_id: str,
    req: SendOrderMessageRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    _order, user_id, role, is_cust, is_runner = await _authorize_order_messaging(
        order_id, payload, db, "Not authorized to send messages for this order"
    )
    raw_content = req.content if req.content is not None else req.message
    msg_type = (req.message_type or "TEXT").strip().upper()
    lat = req.latitude
    lng = req.longitude
    loc_title = req.location_title

    # Support legacy encoded string messages (e.g., "LIVE_LOCATION_START:lat,lng|place") cleanly
    if raw_content and raw_content.startswith("LIVE_LOCATION_START:") and (lat is None or lng is None):
        payload_part = raw_content[len("LIVE_LOCATION_START:"):].strip()
        coords_str, _, title_str = payload_part.partition("|")
        c_parts = coords_str.split(",")
        if len(c_parts) == 2:
            try:
                lat = float(c_parts[0].strip())
                lng = float(c_parts[1].strip())
                msg_type = "LIVE_LOCATION"
                loc_title = loc_title or (title_str.strip() if title_str.strip() else "Live Location")
                raw_content = loc_title
            except ValueError:
                pass

    if msg_type in ("LIVE_LOCATION", "LIVE_LOCATION_START"):
        if (_order.status or "").upper() in ("DELIVERED", "CANCELLED", "REJECTED", "RETURNED"):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Live location sharing ends once the order is delivered or cancelled."
            )
        if not _order.runner_id:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Live location can only be shared once a delivery partner is assigned."
            )
        if not has_valid_coordinates(lat, lng):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Valid latitude and longitude are required to share location."
            )
        # Strict scoping: replace any previous active live-location pin so only latest live point exists for this active order
        await db.execute(
            update(OrderMessage)
            .where(
                OrderMessage.order_id == order_id,
                OrderMessage.message_type.in_(["LIVE_LOCATION", "LIVE_LOCATION_START"]),
            )
            .values(message_type="LIVE_LOCATION_EXPIRED")
        )
    elif msg_type == "LIVE_LOCATION_STOP":
        await db.execute(
            update(OrderMessage)
            .where(
                OrderMessage.order_id == order_id,
                OrderMessage.message_type.in_(["LIVE_LOCATION", "LIVE_LOCATION_START"]),
            )
            .values(message_type="LIVE_LOCATION_EXPIRED")
        )
    elif msg_type == "LOCATION_PIN":
        if not has_valid_coordinates(lat, lng):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Valid latitude and longitude are required for a location pin."
            )
    else:
        msg_type = "TEXT"
        if not (raw_content or "").strip():
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Message content cannot be empty."
            )

    u_res = await db.execute(select(User).where(User.id == user_id))
    user = u_res.scalars().first()
    sender_name = user.name if user and user.name else ("Customer" if is_cust else ("Runner" if is_runner else "Partner"))

    normalized_content = raw_content.strip() if isinstance(raw_content, str) else raw_content
    msg = OrderMessage(
        order_id=order_id,
        sender_id=user_id,
        sender_role=role,
        sender_name=sender_name,
        message_type=msg_type,
        content=normalized_content or loc_title,
        latitude=lat,
        longitude=lng,
        location_title=loc_title,
        created_at=datetime.now(timezone.utc)
    )
    db.add(msg)
    await db.commit()
    await db.refresh(msg)
    return _serialize_order_message(msg)

class RequestReplacementData(BaseModel):
    reason: str
    items_json: str
    ticket_id: Optional[str] = None

@router.post("/orders/{order_id}/replacement")
async def request_order_replacement(
    order_id: str,
    data: RequestReplacementData,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Customer requests a free replacement for damaged, missing, or wrong items.
    Must be reviewed and authorized by admin before vendor packing and runner dispatch.
    """
    user_id = payload.get("sub")
    res = await db.execute(select(Order).options(selectinload(Order.items)).where(Order.id == order_id))
    order = res.scalars().first()
    if not order:
        raise HTTPException(status_code=404, detail="Order not found")

    is_admin_caller = str(payload.get("role") or "").lower() in ("admin", "super_admin", "hub_manager")
    if not is_admin_caller and not can_viewer_access_cohort(
        viewer_is_rev=is_reviewer_payload(payload),
        viewer_is_pilot=is_pilot_payload(payload),
        target_is_rev=is_reviewer_order_id(order.id),
        target_is_pilot=is_pilot_record(order),
    ):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Forbidden: Order belongs to a separate sandbox/pilot/production scope.",
        )

    if order.customer_id != user_id and not is_admin_caller:
        raise HTTPException(status_code=403, detail="Not authorized to request replacement for this order")

    if order.status != "DELIVERED":
        raise HTTPException(status_code=400, detail="Replacement can only be requested for delivered orders")

    import random
    replacement_otp = str(random.randint(1000, 9999))
    now = datetime.now(timezone.utc)

    replacement = Replacement(
        original_order_id=order.id,
        ticket_id=data.ticket_id,
        customer_id=user_id,
        store_id=order.store_id,
        status="REQUESTED",
        reason=data.reason,
        items_json=data.items_json,
        customer_due=0.0, # Strictly ₹0 for approved free replacement
        delivery_otp=replacement_otp,
        created_at=now,
        updated_at=now
    )
    db.add(replacement)

    db.add(OrderTimeline(
        order_id=order.id,
        status=order.status,
        title="सामग्री प्रतिस्थापन अनुरोध (Replacement Requested)",
        description=f"Customer requested replacement: {data.reason}",
        timestamp=now
    ))
    await db.commit()
    await db.refresh(replacement)

    return {
        "id": replacement.id,
        "original_order_id": replacement.original_order_id,
        "status": replacement.status,
        "reason": replacement.reason,
        "customer_due": replacement.customer_due,
        "message": "Replacement request submitted. Super Admin will verify and dispatch free replacement."
    }

class RunnerUpdateBankRequest(BaseModel):
    account_holder_name: str
    account_number: str
    ifsc_code: str
    otp: str

@router.post("/runner/update-bank")
@router.post("/orders/runner/update-bank")
async def update_runner_bank(
    req: RunnerUpdateBankRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    user_id = payload.get("sub")
    if is_reviewer_payload(payload) or is_reviewer_user_id(user_id):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Play review sandbox runner payout details are fixed for safe demonstration.",
        )
    res = await db.execute(select(Runner).where(Runner.user_id == user_id))
    runner = res.scalars().first()
    if not runner:
        raise HTTPException(status_code=404, detail="Runner profile not found")

    from app.api.v1.auth import verify_active_phone_otp_challenge
    from app.services.sms import normalize_indian_phone

    user_res = await db.execute(select(User).where(User.id == user_id))
    runner_user = user_res.scalars().first()
    if not runner_user:
        raise HTTPException(status_code=404, detail="User not found")
    if not runner_user.is_active:
        raise HTTPException(status_code=403, detail="Account has been suspended by administration.")

    now_utc = datetime.now(timezone.utc)
    clean_phone = normalize_indian_phone(runner_user.phone)
    await verify_active_phone_otp_challenge(db=db, clean_phone=clean_phone, otp=req.otp.strip())

    holder, acct, ifsc = validate_and_normalize_bank(
        req.account_holder_name,
        req.account_number,
        req.ifsc_code,
    )
    await ensure_no_duplicate_payout(db, user_id, account_number=acct, ifsc_code=ifsc)
    ifsc_meta = await lookup_ifsc_directory(ifsc)

    cooldown_until = now_utc + timedelta(hours=24)
    runner.bank_account_info = json.dumps({
        "account_holder_name": holder,
        "account_number": acct,
        "ifsc_code": ifsc,
        "bank_name": ifsc_meta.get("bank"),
        "branch_name": ifsc_meta.get("branch"),
        "cooldown_until": cooldown_until.isoformat(),
        "updated_at": now_utc.isoformat(),
    })
    runner.upi_id = None
    runner_user.payout_account_verified = False
    await upsert_partner_payout_account(
        db,
        user_id=user_id,
        role="runner",
        method="bank",
        account_holder_name=holder,
        account_number=acct,
        ifsc_code=ifsc,
        bank_name=ifsc_meta.get("bank"),
        branch_name=ifsc_meta.get("branch"),
    )
    await db.commit()
    return {
        "success": True,
        "verification_status": "PENDING_VERIFICATION",
        "message": "Details Saved. Pending Verification. 24-hour security cooldown active before payouts resume.",
        "cooldown_hours": 24,
        "cooldown_until": cooldown_until.isoformat()
    }

class RunnerUpdateVehicleRequest(BaseModel):
    vehicle_type: str # Motorcycle, Bicycle
    vehicle_number: Optional[str] = None

@router.post("/runner/update-vehicle")
@router.post("/orders/runner/update-vehicle")
async def update_runner_vehicle(
    req: RunnerUpdateVehicleRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    user_id = payload.get("sub")
    res = await db.execute(select(Runner).where(Runner.user_id == user_id))
    runner = res.scalars().first()
    if not runner:
        raise HTTPException(status_code=404, detail="Runner profile not found")
    runner.vehicle_type = req.vehicle_type
    if req.vehicle_number:
        runner.vehicle_number = req.vehicle_number
    await db.commit()
    return {"success": True, "message": "Vehicle details updated successfully", "vehicle_type": runner.vehicle_type}


@router.post("/orders/{order_id}/switch-to-cod")
async def switch_order_to_cod(
    order_id: str,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Safely switches an unpaid online order to Cash on Delivery (COD).
    Ensures order is not paid, not cancelled, and not already delivered.
    """
    user_id = payload.get("sub")
    role = payload.get("role")
    res = await db.execute(
        select(Order)
        .options(selectinload(Order.items))
        .where((Order.id == order_id) | (Order.order_id == order_id))
    )
    order = res.scalars().first()
    if not order:
        raise HTTPException(status_code=404, detail="Order not found")

    if order.customer_id != user_id and role not in ("admin", "super_admin"):
        raise HTTPException(status_code=403, detail="Not authorized to modify this order")

    cust_u = (await db.execute(select(User).where(User.id == order.customer_id))).scalars().first()
    if cust_u and order.customer_id == user_id:
        await expire_old_cancel_warnings(db, cust_u)
        blocked, _r_type, r_reason = is_user_ordering_blocked(cust_u)
        if blocked:
            raise HTTPException(
                status_code=403,
                detail=f"ACCOUNT_ORDERING_RESTRICTED: {r_reason or 'New order modifications restricted pending Admin review.'}",
            )
        if getattr(cust_u, "cod_disabled", False):
            raise HTTPException(
                status_code=403,
                detail="COD_DISABLED: Cash on Delivery is temporarily disabled on your account. Please complete payment online via UPI, Card, or NetBanking.",
            )

    if (order.payment_status or "").upper() in ("PAID", "REFUNDED", "PARTIALLY_REFUNDED"):
        raise HTTPException(status_code=400, detail="Cannot switch paid or refunded order to COD")

    if order.status in ["CANCELLED", "DELIVERED", "REJECTED", "RETURNED"]:
        raise HTTPException(status_code=400, detail="Cannot modify closed order")

    if (order.payment_method or "").upper() == "COD":
        return {
            "success": True,
            "order_id": order.id,
            "payment_method": "COD",
            "payment_status": order.payment_status,
            "cod_fee": order.cod_fee,
            "total_amount": order.total_amount,
            "message": "Order is already set to Cash on Delivery"
        }

    # Duplicate collection guard: verify with Razorpay Orders API that pending payment didn't just capture
    if order.payment_order_id and not str(order.payment_order_id).startswith("rev_demo_"):
        try:
            from app.api.v1.payments import fetch_razorpay_order_payments, is_razorpay_configured
            if is_razorpay_configured():
                existing_payments = await fetch_razorpay_order_payments(order.payment_order_id, timeout_read=6.0)
                expected_paise = int(round(order.total_amount * 100))
                for p_ent in (existing_payments.get("items") or []):
                    if (
                        p_ent.get("status") == "captured"
                        and int(p_ent.get("amount") or 0) == expected_paise
                        and (p_ent.get("currency") or "INR") == "INR"
                    ):
                        order.payment_status = "PAID"
                        order.payment_method = "ONLINE"
                        order.collection_mode = "RAZORPAY"
                        order.transaction_id = p_ent.get("id")
                        rzp_m = (p_ent.get("method") or "").strip().upper()[:40] or None
                        if rzp_m:
                            order.payment_submethod = rzp_m
                        if order.status == "PLACED":
                            order.status = "CONFIRMED"
                        apply_vendor_online_deduction(
                            order,
                            razorpay_fee_paise=p_ent.get("fee"),
                            razorpay_tax_paise=p_ent.get("tax"),
                            payment_method_detail=p_ent.get("method"),
                        )
                        db.add(OrderTimeline(
                            order_id=order.id,
                            status=order.status,
                            title="ऑनलाइन भुगतान पहले ही सफल (Online Payment Already Captured)",
                            description=f"Captured Razorpay Payment {p_ent.get('id')} detected before COD switch.",
                            timestamp=datetime.now(timezone.utc),
                        ))
                        await db.commit()
                        raise HTTPException(
                            status_code=409,
                            detail="Online payment was already completed on Razorpay! Order marked PAID to avoid double collection."
                        )
        except HTTPException:
            raise
        except Exception as exc:
            import logging
            logging.getLogger(__name__).warning(f"switch-to-cod payment check failed cleanly: {exc}")

    # Invalidate any superseded online payment attempts to prevent duplicate collection
    from app.services.pricing_service import COD_HANDLING_FEE_PAISE

    previous_payment_method = order.payment_method
    subtotal_paise = int(round((order.subtotal or 0.0) * 100))
    delivery_paise = int(round((order.delivery_fee or 0.0) * 100))
    platform_paise = int(round((order.platform_fee if order.platform_fee is not None else settings.PLATFORM_FEE) * 100))
    cod_paise = COD_HANDLING_FEE_PAISE

    order.payment_method = "COD"
    order.payment_status = "PENDING"
    order.collection_mode = "CASH"
    order.cod_fee = round(cod_paise / 100.0, 2)
    order.total_amount = round((subtotal_paise + delivery_paise + platform_paise + cod_paise) / 100.0, 2)
    order.payment_order_id = None
    order.transaction_id = None
    order.vendor_processing_deduction = 0.0
    order.vendor_processing_gst = 0.0
    order.razorpay_gateway_fee_actual = None
    order.razorpay_gateway_tax_actual = None
    order.deduction_policy_version = None

    timeline_entry = OrderTimeline(
        order_id=order.id,
        status=order.status,
        title="भुगतान माध्यम बदलकर COD किया गया (Switched to COD)",
        description=f"Customer selected Cash on Delivery for fulfillment handover. COD handling fee ₹{order.cod_fee:.2f} applied; previous payment method ({previous_payment_method}) invalidated.",
        timestamp=datetime.now(timezone.utc)
    )
    db.add(timeline_entry)
    await db.commit()

    if previous_payment_method != "COD":
        try:
            cust_res = await db.execute(select(User.name).where(User.id == order.customer_id))
            cust_name = cust_res.scalars().first() or "Rural Customer"
            await ws_manager.emit_new_order({
                "id": order.id,
                "order_id": order.id,
                "store_id": order.store_id,
                "customer_name": cust_name,
                "total_amount": order.total_amount,
                "payment_method": order.payment_method,
                "status": order.status,
                "distance_km": order.distance_km,
            })
        except Exception:
            pass

    return {
        "success": True,
        "order_id": order.id,
        "payment_method": "COD",
        "payment_status": "PENDING",
        "cod_fee": order.cod_fee,
        "total_amount": order.total_amount,
        "message": "Order successfully switched to Cash on Delivery"
    }
