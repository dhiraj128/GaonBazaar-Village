from __future__ import annotations

import json
import random
from datetime import datetime, timedelta, timezone
from decimal import Decimal, ROUND_HALF_UP
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy import update
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.future import select
from sqlalchemy.orm import selectinload

from app.api.v1.payments import (
    _expected_refund_timeline,
    _resolve_refund_method,
    execute_order_refund,
)
from app.core.config import settings
from app.core.security import (
    get_current_user_payload,
    require_hub_manager_or_super_admin,
    require_super_admin,
)
from app.services.geo_service import calculate_haversine_distance, has_valid_coordinates, resolve_store_delivery_radius_km
from app.services.play_reviewer import is_reviewer_order_id, is_reviewer_payload, is_reviewer_runner_id
from app.services.pilot_isolation import can_viewer_access_cohort, is_admin_scope_match, is_pilot_payload, is_pilot_record
from app.db.session import get_db
from app.models.base import (
    Address,
    AuditLog,
    Order,
    OrderItem,
    OrderTimeline,
    PartnerLedgerAdjustment,
    Refund,
    Replacement,
    ReturnRequest,
    Runner,
    Store,
    StoreProduct,
    User,
    generate_uuid,
)
from app.schemas.order import (
    AdminReturnDecisionSchema,
    CreateReturnRequestSchema,
    ExecuteReturnRefundSchema,
    RunnerReturnActionSchema,
    VendorReturnReviewSchema,
)
from app.services.catalog_service import _parse_json_list
from app.services.geo_service import calculate_haversine_distance
from app.services.notification_service import create_user_notification
from app.services.play_reviewer import (
    is_reviewer_order_id,
    is_reviewer_payload,
    is_reviewer_runner_id,
    is_reviewer_store_id,
)
from app.services.pricing_service import (
    _canon_category_key,
    calculate_runner_payout,
    get_category_pricing_rule,
)

router = APIRouter(tags=["Returns, Exchanges & Refunds"])

ALLOWED_COMPLAINT_SUBTYPES = {
    "MISSING_ITEM",
    "QUANTITY_MISMATCH",
    "WRONG_ITEM",
    "DAMAGED_ITEM",
    "EXPIRED_ITEM",
    "DELIVERY_ISSUE",
    "SIZE_MISMATCH",
    "QUALITY_ISSUE",
    "OTHER",
}
ALLOWED_RESPONSIBILITIES = {"VENDOR", "RUNNER", "PLATFORM", "CUSTOMER", "NEUTRAL"}


def _infer_complaint_subtype(subtype: Optional[str], reason: str) -> str:
    raw = (subtype or "").strip().upper()
    if raw in ALLOWED_COMPLAINT_SUBTYPES:
        return raw
    r = (reason or "").lower()
    if "missing" in r or "not delivered" in r or "गायब" in r or "नहीं मिला" in r:
        return "MISSING_ITEM"
    if "quantity" in r or "less qty" in r or "कम मात्रा" in r or "कम वजन" in r:
        return "QUANTITY_MISMATCH"
    if "wrong" in r or "गलत" in r:
        return "WRONG_ITEM"
    if "expir" in r or "spoil" in r or "stale" in r or "खराब" in r or "एक्सपायर" in r:
        return "EXPIRED_ITEM"
    if "damag" in r or "broken" in r or "spill" in r or "टूटा" in r or "खराबी" in r:
        return "DAMAGED_ITEM"
    if "delivery" in r or "late" in r or "runner" in r or "डिलीवरी" in r:
        return "DELIVERY_ISSUE"
    if "size" in r or "fit" in r or "साइज" in r:
        return "SIZE_MISMATCH"
    return "QUALITY_ISSUE"

NO_PICKUP_CATEGORIES = {"food", "vegetables", "fruits", "dairy"}
HOLD_ACTIVE_RETURN_STATUSES = (
    "REQUESTED",
    "VENDOR_APPROVED",
    "VENDOR_FLAGGED",
    "APPROVED",
    "APPROVED_FOR_REFUND",
    "PICKUP_ASSIGNED",
    "PICKED_UP",
    "EXCHANGE_OUT_FOR_DELIVERY",
)


def _ensure_utc(dt: Optional[datetime]) -> Optional[datetime]:
    if dt is None:
        return None
    return dt.replace(tzinfo=timezone.utc) if dt.tzinfo is None else dt.astimezone(timezone.utc)


async def get_open_return_holds_by_order(
    db: AsyncSession,
    order_ids: List[str],
) -> Dict[str, float]:
    """Sums pending vendor settlement holds for orders with active return/refund disputes."""
    if not order_ids:
        return {}
    rows = (
        await db.execute(
            select(ReturnRequest).where(
                ReturnRequest.order_id.in_(order_ids),
                ReturnRequest.status.in_(HOLD_ACTIVE_RETURN_STATUSES),
            )
        )
    ).scalars().all()
    holds: Dict[str, float] = {}
    for rr in rows:
        amt = float(getattr(rr, "held_vendor_amount", 0.0) or 0.0)
        if amt > 0:
            holds[rr.order_id] = round(holds.get(rr.order_id, 0.0) + amt, 2)
    return holds


def _serialize_return_request(
    rr: ReturnRequest,
    *,
    order: Optional[Order] = None,
    store: Optional[Store] = None,
    item: Optional[OrderItem] = None,
    customer_user: Optional[User] = None,
    runner_obj: Optional[Runner] = None,
    expose_otp: bool = False,
) -> Dict[str, Any]:
    return {
        "id": rr.id,
        "order_id": rr.order_id,
        "order_item_id": rr.order_item_id,
        "product_id": rr.product_id,
        "product_name_en": item.product_name_en if item else None,
        "product_name_hi": item.product_name_hi if item else None,
        "customer_id": rr.customer_id,
        "customer_name": customer_user.name if customer_user else None,
        "store_id": rr.store_id,
        "store_name": store.shop_name if store else None,
        "runner_id": rr.runner_id,
        "runner_name": runner_obj.full_name if runner_obj else None,
        "category": rr.category,
        "quantity": rr.quantity,
        "request_type": rr.request_type,
        "complaint_subtype": rr.complaint_subtype,
        "reason": rr.reason,
        "notes": rr.notes,
        "evidence_urls": [str(u) for u in _parse_json_list(rr.evidence_urls_json)],
        "requested_variant_id": rr.requested_variant_id,
        "requested_variant_label": rr.requested_variant_label,
        "requested_size": rr.requested_size,
        "requested_colour": rr.requested_colour,
        "no_pickup_required": bool(rr.no_pickup_required),
        "statutory_exception": bool(rr.statutory_exception),
        "return_window_hours": rr.return_window_hours,
        "status": rr.status,
        "vendor_status": rr.vendor_status,
        "vendor_notes": rr.vendor_notes,
        "admin_status": rr.admin_status,
        "admin_notes": rr.admin_notes,
        "rejection_reason": rr.rejection_reason,
        "responsibility": rr.responsibility,
        "responsibility_notes": rr.responsibility_notes,
        "responsibility_decided_by": rr.responsibility_decided_by,
        "responsibility_decided_at": _ensure_utc(rr.responsibility_decided_at).isoformat() if rr.responsibility_decided_at else None,
        "runner_compensation_amount": round(float(rr.runner_compensation_amount or 0.0), 2),
        "pickup_otp": rr.pickup_otp if expose_otp else None,
        "exchange_delivery_otp": rr.exchange_delivery_otp if expose_otp else None,
        "pickup_completed_at": _ensure_utc(rr.pickup_completed_at).isoformat() if rr.pickup_completed_at else None,
        "refund_id": rr.refund_id,
        "refund_status": rr.refund_status,
        "gateway_refund_id": rr.gateway_refund_id,
        "refund_method": rr.refund_method or (_resolve_refund_method(order) if order else None),
        "refund_timeline": rr.refund_timeline or (_expected_refund_timeline(_resolve_refund_method(order)) if order else None),
        "refunded_at": _ensure_utc(rr.refunded_at).isoformat() if rr.refunded_at else None,
        "replacement_id": rr.replacement_id,
        "refund_amount": round(float(rr.refund_amount or 0.0), 2),
        "held_vendor_amount": round(float(rr.held_vendor_amount or 0.0), 2),
        "restock_applied": bool(rr.restock_applied),
        "order_payment_method": order.payment_method if order else None,
        "order_payment_status": order.payment_status if order else None,
        "created_at": _ensure_utc(rr.created_at).isoformat() if rr.created_at else None,
        "updated_at": _ensure_utc(rr.updated_at).isoformat() if rr.updated_at else None,
    }


async def _load_return_enriched(db: AsyncSession, rr: ReturnRequest, *, expose_otp: bool = True) -> Dict[str, Any]:
    order = (
        await db.execute(select(Order).options(selectinload(Order.items)).where(Order.id == rr.order_id))
    ).scalars().first()
    store = (await db.execute(select(Store).where(Store.id == rr.store_id))).scalars().first()
    cust = (await db.execute(select(User).where(User.id == rr.customer_id))).scalars().first()
    runner_obj = (await db.execute(select(Runner).where(Runner.id == rr.runner_id))).scalars().first() if rr.runner_id else None
    item = None
    if order and order.items:
        for oi in order.items:
            if (rr.order_item_id and oi.id == rr.order_item_id) or (rr.product_id and oi.product_id == rr.product_id):
                item = oi
                break
    return _serialize_return_request(
        rr,
        order=order,
        store=store,
        item=item,
        customer_user=cust,
        runner_obj=runner_obj,
        expose_otp=expose_otp,
    )


async def _restock_returned_item(db: AsyncSession, rr: ReturnRequest) -> None:
    if rr.restock_applied or not rr.product_id or rr.quantity <= 0:
        return
    prod = (
        await db.execute(select(StoreProduct).where(StoreProduct.id == rr.product_id))
    ).scalars().first()
    if not prod:
        return
    order_item = None
    if rr.order_item_id:
        order_item = (await db.execute(select(OrderItem).where(OrderItem.id == rr.order_item_id))).scalars().first()
    selected_vid = getattr(order_item, "selected_variant_id", None) if order_item else None
    if selected_vid and prod.variants_json:
        variants = [v for v in _parse_json_list(prod.variants_json) if isinstance(v, dict)]
        changed = False
        for v in variants:
            if str(v.get("id") or "") == selected_vid:
                v["stock_quantity"] = int(v.get("stock_quantity") or 0) + int(rr.quantity)
                v["in_stock"] = v["stock_quantity"] > 0
                changed = True
                break
        if changed:
            prod.variants_json = json.dumps(variants, ensure_ascii=False)
    if prod.stock_quantity is not None:
        prod.stock_quantity = int(prod.stock_quantity) + int(rr.quantity)
    prod.in_stock = True
    rr.restock_applied = True


@router.post("/orders/{order_id}/returns", status_code=status.HTTP_201_CREATED)
async def create_order_return_request(
    order_id: str,
    data: CreateReturnRequestSchema,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    user_id = payload.get("sub")
    role = (payload.get("role") or "").lower()
    order = (
        await db.execute(
            select(Order).options(selectinload(Order.items)).where((Order.id == order_id) | (Order.order_id == order_id))
        )
    ).scalars().first()
    if not order:
        raise HTTPException(status_code=404, detail="Order not found")

    if order.customer_id != user_id and role not in ("admin", "super_admin", "hub_manager"):
        raise HTTPException(status_code=403, detail="Not authorized to create return request for this order")
    if is_reviewer_payload(payload) != is_reviewer_order_id(order.id):
        raise HTTPException(status_code=403, detail="Sandbox/production scope mismatch")
    subtype = _infer_complaint_subtype(data.complaint_subtype, data.reason)
    if order.status != "DELIVERED" and not (
        subtype == "DELIVERY_ISSUE"
        and order.status in ("RUNNER_ASSIGNED", "PICKED_UP", "OUT_FOR_DELIVERY", "CANCELLED")
    ):
        raise HTTPException(status_code=400, detail="Returns or exchanges can only be requested after delivery.")

    req_type = (data.request_type or "REFUND").strip().upper()
    if req_type == "RETURN":
        req_type = "REFUND"
    if req_type not in ("REFUND", "REPLACEMENT", "EXCHANGE"):
        raise HTTPException(status_code=400, detail="request_type must be REFUND, REPLACEMENT, or EXCHANGE")

    target_item: Optional[OrderItem] = None
    if order.items:
        for oi in order.items:
            if data.order_item_id and oi.id == data.order_item_id:
                target_item = oi
                break
            if data.product_id and oi.product_id == data.product_id:
                target_item = oi
                break
        if target_item is None and not data.order_item_id and not data.product_id and (
            len(order.items) == 1 or subtype == "DELIVERY_ISSUE"
        ):
            if len(order.items) == 1:
                target_item = order.items[0]

    if target_item is None and order.items and subtype != "DELIVERY_ISSUE":
        raise HTTPException(status_code=400, detail="Specify a valid order_item_id or product_id from this order.")

    # Resolve category & request window
    item_cat = getattr(target_item, "category", None) if target_item else None
    prod_obj = None
    if target_item and target_item.product_id:
        prod_obj = (
            await db.execute(select(StoreProduct).where(StoreProduct.id == target_item.product_id))
        ).scalars().first()
        if not item_cat and prod_obj:
            item_cat = prod_obj.category
    rule = get_category_pricing_rule(item_cat or "Grocery")
    win_hours = int(
        (getattr(target_item, "return_window_hours_snapshot", None) if target_item else None)
        or rule.get("return_window_hours")
        or 24
    )

    now = datetime.now(timezone.utc)
    delivered_ref = _ensure_utc(order.delivered_at or order.placed_at or now)
    if not data.statutory_exception and now > delivered_ref + timedelta(hours=win_hours):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=(
                f"The standard {win_hours}-hour request window has elapsed for this category. "
                "For manufacturer warranty or statutory consumer issues, select the warranty/statutory claim option."
            ),
        )

    # Check deliverable remaining quantity across existing non-rejected requests
    max_qty = int(target_item.quantity) if target_item else 1
    existing_reqs = (
        await db.execute(
            select(ReturnRequest).where(
                ReturnRequest.order_id == order.id,
                ReturnRequest.status != "REJECTED",
            )
        )
    ).scalars().all()
    if target_item:
        used_qty = sum(
            int(r.quantity or 0)
            for r in existing_reqs
            if r.order_item_id == target_item.id or (not r.order_item_id and r.product_id == target_item.product_id)
        )
        if used_qty + data.quantity > max_qty:
            raise HTTPException(
                status_code=400,
                detail=f"Requested quantity ({data.quantity}) exceeds remaining eligible quantity ({max(0, max_qty - used_qty)}).",
            )

    # Verify replacement variant availability for Fashion / Footwear exchange requests
    canon_cat = _canon_category_key(item_cat)
    req_var_label = (data.requested_variant_label or "").strip() or None
    if req_type == "EXCHANGE" and canon_cat in ("fashion", "footwear") and prod_obj:
        variants = [v for v in _parse_json_list(prod_obj.variants_json) if isinstance(v, dict)]
        if variants:
            matched_v = None
            for v in variants:
                vid_match = data.requested_variant_id and str(v.get("id") or "") == data.requested_variant_id
                sz_match = (
                    (not data.requested_size or str(v.get("size") or "").lower() == data.requested_size.strip().lower())
                    and (not data.requested_colour or str(v.get("colour") or "").lower() == data.requested_colour.strip().lower())
                )
                if vid_match or (not data.requested_variant_id and sz_match and (data.requested_size or data.requested_colour)):
                    matched_v = v
                    break
            if not matched_v:
                raise HTTPException(status_code=400, detail="Requested exchange size/colour variant was not found.")
            if not bool(matched_v.get("in_stock")) or int(matched_v.get("stock_quantity") or 0) < data.quantity:
                raise HTTPException(status_code=400, detail="Requested exchange size/colour is currently out of stock.")
            req_var_label = req_var_label or str(matched_v.get("label") or "")

    if not req_var_label and (data.requested_size or data.requested_colour):
        req_var_label = " / ".join([p for p in (data.requested_size, data.requested_colour) if p])

    # Compute proportional refund / vendor hold amount cleanly without deducting delivery/cancellation/gateway fees
    if target_item:
        unit_cust = Decimal(str(target_item.customer_price or target_item.unit_price or 0.0))
        unit_vend = Decimal(str(target_item.vendor_price or target_item.unit_price or 0.0))
        item_refund_dec = (unit_cust * Decimal(str(data.quantity))).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
        held_amt = float((unit_vend * Decimal(str(data.quantity))).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP))
        total_units_in_order = sum(int(oi.quantity or 0) for oi in (order.items or []))
        is_full_order_claim = (
            req_type == "REFUND"
            and total_units_in_order > 0
            and int(data.quantity) == total_units_in_order
            and len(order.items or []) == 1
            and subtype in ("MISSING_ITEM", "WRONG_ITEM", "DAMAGED_ITEM", "EXPIRED_ITEM", "DELIVERY_ISSUE")
        )
        if is_full_order_claim:
            refund_amt = round(max(0.0, float(order.total_amount or 0.0) - float(order.refund_amount or 0.0)), 2)
        else:
            # Attribute proportional share of platform fee/taxes if subtotal > 0 (never penalizing customer)
            sub_dec = Decimal(str(order.subtotal or 0.0))
            fee_extra_dec = Decimal(str(order.platform_fee or 0.0))
            if sub_dec > Decimal("0.00") and fee_extra_dec > Decimal("0.00"):
                prop_fee = (fee_extra_dec * (item_refund_dec / sub_dec)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
            else:
                prop_fee = Decimal("0.00")
            max_rem = Decimal(str(max(0.0, float(order.total_amount or 0.0) - float(order.refund_amount or 0.0))))
            refund_amt = float(min(max_rem, (item_refund_dec + prop_fee).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)))
    else:
        refund_amt = round(max(0.0, float(order.total_amount or 0.0) - float(order.refund_amount or 0.0)), 2)
        held_amt = round(float(order.subtotal or 0.0), 2)

    no_pickup = (
        canon_cat in NO_PICKUP_CATEGORIES or subtype in ("MISSING_ITEM", "QUANTITY_MISMATCH")
    ) and req_type != "EXCHANGE"
    pickup_otp = None if no_pickup else str(random.randint(1000, 9999))
    exch_otp = str(random.randint(1000, 9999)) if req_type in ("EXCHANGE", "REPLACEMENT") else None

    rr = ReturnRequest(
        id=generate_uuid(),
        order_id=order.id,
        order_item_id=target_item.id if target_item else None,
        product_id=target_item.product_id if target_item else data.product_id,
        customer_id=order.customer_id,
        store_id=order.store_id,
        runner_id=order.runner_id if subtype == "DELIVERY_ISSUE" else None,
        category=item_cat or rule.get("category_id"),
        quantity=data.quantity,
        request_type=req_type,
        complaint_subtype=subtype,
        reason=data.reason.strip(),
        notes=(data.notes or "").strip() or None,
        evidence_urls_json=json.dumps([u.strip() for u in (data.evidence_urls or []) if str(u).strip()]),
        requested_variant_id=data.requested_variant_id,
        requested_variant_label=req_var_label,
        requested_size=data.requested_size,
        requested_colour=data.requested_colour,
        no_pickup_required=no_pickup,
        statutory_exception=bool(data.statutory_exception),
        return_window_hours=win_hours,
        status="REQUESTED",
        vendor_status="PENDING",
        admin_status="PENDING",
        pickup_otp=pickup_otp,
        exchange_delivery_otp=exch_otp,
        refund_method=_resolve_refund_method(order),
        refund_timeline=_expected_refund_timeline(_resolve_refund_method(order)),
        refund_amount=refund_amt if req_type == "REFUND" else 0.0,
        held_vendor_amount=held_amt if req_type == "REFUND" else 0.0,
        created_at=now,
        updated_at=now,
    )
    db.add(rr)
    if rr.held_vendor_amount > 0:
        db.add(
            PartnerLedgerAdjustment(
                partner_type="vendor",
                partner_id=order.store_id,
                user_id=order.vendor_id,
                order_id=order.id,
                return_request_id=rr.id,
                adjustment_type="REFUND_HOLD",
                amount=-float(rr.held_vendor_amount),
                status="ACTIVE",
                reason=f"Pending dispute hold ({subtype}): {data.reason.strip()}",
                actor_id=user_id,
                actor_role=role or "customer",
            )
        )
    create_user_notification(
        db,
        user_id=order.vendor_id,
        title=f"Customer Complaint/Return ({subtype}): Order #{order.id[:8].upper()}",
        title_hi=f"ग्राहक शिकायत/वापसी ({subtype}): ऑर्डर #{order.id[:8].upper()}",
        body=f"Customer reported {data.reason.strip()} (Qty {data.quantity}). Review request & evidence in your dashboard.",
        body_hi=f"ग्राहक ने '{data.reason.strip()}' (मात्रा {data.quantity}) दर्ज की है। कृपया डैशबोर्ड में जांचें।",
        notif_type="order",
        reference_type="return_request",
        reference_id=rr.id,
        metadata={"order_id": order.id, "return_request_id": rr.id, "subtype": subtype},
    )
    adm_res = await db.execute(select(User.id).where(User.role.in_(["admin", "super_admin"]), User.is_active == True))
    for (adm_id,) in adm_res.all():
        create_user_notification(
            db,
            user_id=adm_id,
            title=f"New Return/Complaint Review: Order #{order.id[:8].upper()}",
            title_hi=f"नई वापसी/शिकायत समीक्षा: ऑर्डर #{order.id[:8].upper()}",
            body=f"{subtype} | Request: {req_type} | ₹{refund_amt:.2f} | {data.reason.strip()}",
            body_hi=f"{subtype} | प्रकार: {req_type} | ₹{refund_amt:.2f} | {data.reason.strip()}",
            notif_type="refund",
            reference_type="return_request",
            reference_id=rr.id,
        )
    db.add(
        OrderTimeline(
            order_id=order.id,
            status=order.status,
            title=f"वापसी/बदलाव अनुरोध ({req_type.title()} Requested)",
            description=f"[{subtype}] {data.reason.strip()} (Qty: {data.quantity})",
            timestamp=now,
        )
    )
    await db.commit()
    await db.refresh(rr)
    return await _load_return_enriched(db, rr, expose_otp=True)


@router.get("/orders/{order_id}/returns")
async def list_order_returns(
    order_id: str,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    user_id = payload.get("sub")
    role = (payload.get("role") or "").lower()
    order = (
        await db.execute(select(Order).where((Order.id == order_id) | (Order.order_id == order_id)))
    ).scalars().first()
    if not order:
        raise HTTPException(status_code=404, detail="Order not found")
    is_admin = role in ("admin", "super_admin", "hub_manager")
    if not is_admin and order.customer_id != user_id and order.vendor_id != user_id:
        store = (await db.execute(select(Store).where(Store.owner_id == user_id))).scalars().first()
        if not store or store.id != order.store_id:
            raise HTTPException(status_code=403, detail="Not authorized to view returns for this order")

    rows = (
        await db.execute(
            select(ReturnRequest)
            .where(ReturnRequest.order_id == order.id)
            .order_by(ReturnRequest.created_at.desc())
        )
    ).scalars().all()
    expose = is_admin or order.customer_id == user_id
    return [await _load_return_enriched(db, rr, expose_otp=expose) for rr in rows]


@router.get("/returns/my")
async def list_my_returns(
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    user_id = payload.get("sub")
    rows = (
        await db.execute(
            select(ReturnRequest)
            .where(ReturnRequest.customer_id == user_id)
            .order_by(ReturnRequest.created_at.desc())
        )
    ).scalars().all()
    return [await _load_return_enriched(db, rr, expose_otp=True) for rr in rows]


@router.get("/vendor/returns")
async def list_vendor_returns(
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    user_id = payload.get("sub")
    st = (await db.execute(select(Store).where(Store.owner_id == user_id))).scalars().first()
    if not st:
        raise HTTPException(status_code=404, detail="Store not found")
    rows = (
        await db.execute(
            select(ReturnRequest)
            .where(ReturnRequest.store_id == st.id)
            .order_by(ReturnRequest.created_at.desc())
        )
    ).scalars().all()
    return [await _load_return_enriched(db, rr, expose_otp=False) for rr in rows]


@router.post("/vendor/returns/{return_id}/review")
async def vendor_review_return(
    return_id: str,
    data: VendorReturnReviewSchema,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    user_id = payload.get("sub")
    st = (await db.execute(select(Store).where(Store.owner_id == user_id))).scalars().first()
    if not st:
        raise HTTPException(status_code=404, detail="Store not found")
    rr = (
        await db.execute(select(ReturnRequest).where(ReturnRequest.id == return_id, ReturnRequest.store_id == st.id))
    ).scalars().first()
    if not rr:
        raise HTTPException(status_code=404, detail="Return request not found")

    v_stat = (data.status or "").strip().upper()
    if v_stat not in ("APPROVED", "FLAGGED"):
        raise HTTPException(status_code=400, detail="Vendor review status must be APPROVED or FLAGGED")

    now = datetime.now(timezone.utc)
    rr.vendor_status = v_stat
    rr.vendor_notes = (data.vendor_notes or "").strip() or None
    if rr.status == "REQUESTED":
        rr.status = "VENDOR_APPROVED" if v_stat == "APPROVED" else "VENDOR_FLAGGED"
    rr.updated_at = now
    db.add(
        OrderTimeline(
            order_id=rr.order_id,
            status="RETURN_REVIEW",
            title=f"दुकानदार समीक्षा: {v_stat}",
            description=rr.vendor_notes or "Vendor reviewed return/exchange request",
            timestamp=now,
        )
    )
    create_user_notification(
        db,
        user_id=rr.customer_id,
        title=f"Store Review Update: {v_stat}",
        title_hi="दुकानदार ने आपके अनुरोध की समीक्षा की",
        body=f"Your {rr.request_type.lower()} request is marked {v_stat} by the store and is now with Super Admin for final decision.",
        body_hi="दुकानदार की समीक्षा पूरी हो गई है। अब सुपर एडमिन द्वारा अंतिम निर्णय लिया जाएगा।",
        notif_type="refund",
        reference_type="return_request",
        reference_id=rr.id,
    )
    await db.commit()
    return await _load_return_enriched(db, rr, expose_otp=False)


@router.get("/admin/returns")
async def admin_list_returns(
    scope: Optional[str] = "all",
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin),
):
    rows = (await db.execute(select(ReturnRequest).order_by(ReturnRequest.created_at.desc()))).scalars().all()
    if scope and scope != "all":
        rows = [
            rr for rr in rows
            if is_admin_scope_match(
                scope,
                target_is_rev=is_reviewer_order_id(rr.order_id),
                target_is_pilot=is_pilot_record(rr),
            )
        ]
    return [await _load_return_enriched(db, rr, expose_otp=True) for rr in rows]


async def _release_vendor_hold_if_needed(
    db: AsyncSession,
    rr: ReturnRequest,
    order: Optional[Order],
    *,
    actor_id: Optional[str],
    actor_role: str,
    reason: str,
) -> float:
    old_hold = round(float(rr.held_vendor_amount or 0.0), 2)
    rr.held_vendor_amount = 0.0
    if old_hold <= 0:
        return 0.0
    db.add(
        PartnerLedgerAdjustment(
            partner_type="vendor",
            partner_id=rr.store_id,
            user_id=order.vendor_id if order else None,
            order_id=rr.order_id,
            return_request_id=rr.id,
            adjustment_type="HOLD_RELEASE",
            amount=old_hold,
            responsibility=rr.responsibility,
            status="RELEASED",
            reason=reason,
            actor_id=actor_id,
            actor_role=actor_role,
        )
    )
    if order and order.vendor_id:
        create_user_notification(
            db,
            user_id=order.vendor_id,
            title=f"Settlement Hold Released: ₹{old_hold:.2f}",
            title_hi=f"सेटलमेंट होल्ड जारी: ₹{old_hold:.2f}",
            body=f"₹{old_hold:.2f} hold on Order #{rr.order_id[:8].upper()} was released ({reason}).",
            body_hi=f"ऑर्डर #{rr.order_id[:8].upper()} पर ₹{old_hold:.2f} का होल्ड हटा दिया गया है।",
            notif_type="payment",
            reference_type="return_request",
            reference_id=rr.id,
        )
    return old_hold


async def _credit_runner_return_fee(
    db: AsyncSession,
    rr: ReturnRequest,
    order: Optional[Order],
    *,
    runner_id: Optional[str],
    fee_type: str,
    actor_id: Optional[str],
    actor_role: str,
) -> float:
    if not runner_id:
        return 0.0
    dup = (
        await db.execute(
            select(PartnerLedgerAdjustment).where(
                PartnerLedgerAdjustment.return_request_id == rr.id,
                PartnerLedgerAdjustment.adjustment_type == fee_type,
            )
        )
    ).scalars().first()
    if dup:
        return float(dup.amount or 0.0)

    fee = round(float(rr.runner_compensation_amount or 0.0), 2)
    if fee <= 0:
        dist = float(getattr(order, "distance_km", 0.0) or 0.0) if order else 0.0
        fee = float(calculate_runner_payout(dist)) if dist > 0 else 16.0

    runner_obj = (await db.execute(select(Runner).where(Runner.id == runner_id))).scalars().first()
    rr.runner_compensation_amount = fee
    db.add(
        PartnerLedgerAdjustment(
            partner_type="runner",
            partner_id=runner_id,
            user_id=runner_obj.user_id if runner_obj else None,
            order_id=rr.order_id,
            return_request_id=rr.id,
            adjustment_type=fee_type,
            amount=fee,
            responsibility=rr.responsibility or "PLATFORM",
            status="ACTIVE",
            reason=f"{fee_type.replace('_', ' ').title()} for return/exchange #{rr.id[:8].upper()}",
            actor_id=actor_id,
            actor_role=actor_role,
        )
    )
    if runner_obj and runner_obj.user_id:
        create_user_notification(
            db,
            user_id=runner_obj.user_id,
            title=f"Return/Exchange Delivery Credit: ₹{fee:.2f}",
            title_hi=f"वापसी/बदलाव डिलीवरी शुल्क जुड़ा: ₹{fee:.2f}",
            body=f"₹{fee:.2f} credited for completing {fee_type.replace('_', ' ').lower()} on Order #{rr.order_id[:8].upper()}.",
            body_hi=f"ऑर्डर #{rr.order_id[:8].upper()} की वापसी/बदलाव सेवा के लिए ₹{fee:.2f} आपकी कमाई में जोड़े गए हैं।",
            notif_type="payment",
            reference_type="return_request",
            reference_id=rr.id,
        )
    return fee


@router.post("/admin/returns/{return_id}/decision")
async def admin_decide_return(
    return_id: str,
    data: AdminReturnDecisionSchema,
    db: AsyncSession = Depends(get_db),
    admin: dict = Depends(require_hub_manager_or_super_admin),
):
    rr = (await db.execute(select(ReturnRequest).where(ReturnRequest.id == return_id))).scalars().first()
    if not rr:
        raise HTTPException(status_code=404, detail="Return request not found")

    dec = (data.decision or "").strip().upper()
    if dec not in ("APPROVED", "REJECTED"):
        raise HTTPException(status_code=400, detail="decision must be APPROVED or REJECTED")

    resp_choice = (data.responsibility or "").strip().upper() or None
    if resp_choice and resp_choice not in ALLOWED_RESPONSIBILITIES:
        raise HTTPException(
            status_code=400,
            detail=f"responsibility must be one of {sorted(ALLOWED_RESPONSIBILITIES)}",
        )

    order = (await db.execute(select(Order).where(Order.id == rr.order_id))).scalars().first()
    now = datetime.now(timezone.utc)
    actor_id = admin.get("sub") or "admin"
    actor_role = admin.get("role") or "admin"
    rr.admin_status = dec
    rr.admin_notes = (data.admin_notes or "").strip() or rr.admin_notes
    if resp_choice:
        rr.responsibility = resp_choice
        rr.responsibility_notes = (data.responsibility_notes or "").strip() or rr.responsibility_notes
        rr.responsibility_decided_by = actor_id
        rr.responsibility_decided_at = now
        if order:
            order.responsibility = resp_choice
    rr.updated_at = now

    if dec == "REJECTED":
        rr.status = "REJECTED"
        rr.rejection_reason = (data.rejection_reason or "Request did not meet return eligibility criteria").strip()
        await _release_vendor_hold_if_needed(
            db,
            rr,
            order,
            actor_id=actor_id,
            actor_role=actor_role,
            reason=f"Return rejected: {rr.rejection_reason}",
        )
        create_user_notification(
            db,
            user_id=rr.customer_id,
            title=f"Return/Complaint Update: Rejected",
            title_hi="वापसी/शिकायत अनुरोध अस्वीकृत",
            body=f"Your request for Order #{rr.order_id[:8].upper()} was reviewed and rejected: {rr.rejection_reason}",
            body_hi=f"ऑर्डर #{rr.order_id[:8].upper()} का अनुरोध समीक्षा के बाद अस्वीकार किया गया: {rr.rejection_reason}",
            notif_type="refund",
            reference_type="return_request",
            reference_id=rr.id,
        )
        db.add(
            OrderTimeline(
                order_id=rr.order_id,
                status="RETURN_REJECTED",
                title="वापसी अनुरोध अस्वीकृत (Return Rejected)",
                description=rr.rejection_reason,
                timestamp=now,
            )
        )
        db.add(
            AuditLog(
                actor_id=actor_id,
                actor_role=actor_role,
                action="RETURN_DECISION_REJECTED",
                target_type="return_request",
                target_id=rr.id,
                details=f"Rejected {rr.request_type} for order {rr.order_id}: {rr.rejection_reason}",
                created_at=now,
            )
        )
        await db.commit()
        return await _load_return_enriched(db, rr, expose_otp=True)

    # APPROVED flow
    if data.runner_id:
        rr.runner_id = data.runner_id
    if data.runner_compensation_amount is not None and data.runner_compensation_amount > 0:
        rr.runner_compensation_amount = round(float(data.runner_compensation_amount), 2)

    if rr.responsibility in ("RUNNER", "PLATFORM", "CUSTOMER"):
        await _release_vendor_hold_if_needed(
            db,
            rr,
            order,
            actor_id=actor_id,
            actor_role=actor_role,
            reason=f"Responsibility attributed to {rr.responsibility}; vendor hold released",
        )

    eff_runner_id = rr.runner_id or (order.runner_id if order else None)
    if rr.responsibility == "RUNNER" and eff_runner_id:
        dup_resp = (
            await db.execute(
                select(PartnerLedgerAdjustment).where(
                    PartnerLedgerAdjustment.return_request_id == rr.id,
                    PartnerLedgerAdjustment.adjustment_type == "VERIFIED_DAMAGE_RESPONSIBILITY",
                )
            )
        ).scalars().first()
        if not dup_resp:
            runner_obj = (await db.execute(select(Runner).where(Runner.id == eff_runner_id))).scalars().first()
            db.add(
                PartnerLedgerAdjustment(
                    partner_type="runner",
                    partner_id=eff_runner_id,
                    user_id=runner_obj.user_id if runner_obj else None,
                    order_id=rr.order_id,
                    return_request_id=rr.id,
                    adjustment_type="VERIFIED_DAMAGE_RESPONSIBILITY",
                    amount=0.0,
                    responsibility="RUNNER",
                    status="ACTIVE",
                    reason=rr.responsibility_notes or f"Verified Runner fault on return #{rr.id[:8].upper()}: {rr.reason}",
                    actor_id=actor_id,
                    actor_role=actor_role,
                )
            )

    if rr.no_pickup_required and rr.request_type == "REFUND":
        rr.status = "APPROVED_FOR_REFUND"
    elif rr.no_pickup_required and rr.request_type in ("REPLACEMENT", "EXCHANGE"):
        rr.status = "EXCHANGE_OUT_FOR_DELIVERY"
    else:
        rr.status = "PICKUP_ASSIGNED"

    db.add(
        OrderTimeline(
            order_id=rr.order_id,
            status="RETURN_APPROVED",
            title="एडमिन द्वारा वापसी स्वीकृत (Return Approved)",
            description=(rr.admin_notes or f"Resolution: {rr.request_type}") + (f" | Responsibility: {rr.responsibility}" if rr.responsibility else ""),
            timestamp=now,
        )
    )
    db.add(
        AuditLog(
            actor_id=actor_id,
            actor_role=actor_role,
            action="RETURN_DECISION_APPROVED",
            target_type="return_request",
            target_id=rr.id,
            details=f"Approved {rr.request_type} for order {rr.order_id} (responsibility={rr.responsibility or 'UNASSIGNED'})",
            created_at=now,
        )
    )
    await db.commit()

    # Automatically initiate Razorpay online refund immediately when Super Admin approves without pickup
    if rr.status == "APPROVED_FOR_REFUND" and rr.request_type == "REFUND" and not rr.refund_id and order and order.payment_method == "ONLINE":
        rf = await execute_order_refund(
            db,
            order,
            actor_user_id=actor_id,
            target_amount=rr.refund_amount,
            reason=rr.reason,
            refund_type="PARTIAL" if rr.refund_amount < order.total_amount - 0.01 else "FULL",
            refund_scope="PARTIAL" if rr.refund_amount < order.total_amount - 0.01 else "FULL",
            return_request_id=rr.id,
            approved_by=actor_id,
            admin_notes=rr.admin_notes,
        )
        rr.refund_id = rf.id
        rr.refund_status = rf.status
        rr.gateway_refund_id = rf.gateway_refund_id
        rr.refund_method = rf.refund_method
        rr.refund_timeline = rf.timeline_note
        if rf.status == "COMPLETED":
            rr.status = "COMPLETED"
            rr.held_vendor_amount = 0.0
            rr.refunded_at = rf.processed_at or now
        else:
            rr.status = "APPROVED_FOR_REFUND"
        await db.commit()
    else:
        msg_en = (
            f"Your {rr.request_type.lower()} request for Order #{rr.order_id[:8].upper()} is approved."
            + (" Pickup is scheduled." if rr.status == "PICKUP_ASSIGNED" else " Refund processing is queued.")
        )
        msg_hi = (
            f"ऑर्डर #{rr.order_id[:8].upper()} के लिए आपका अनुरोध स्वीकृत हो गया है।"
            + (" रनर जल्द पिकअप करेगा।" if rr.status == "PICKUP_ASSIGNED" else " रिफंड प्रक्रिया जल्द पूरी होगी।")
        )
        create_user_notification(
            db,
            user_id=rr.customer_id,
            title="Return/Complaint Approved",
            title_hi="वापसी/शिकायत अनुरोध स्वीकृत",
            body=msg_en,
            body_hi=msg_hi,
            notif_type="refund",
            reference_type="return_request",
            reference_id=rr.id,
        )
        await db.commit()

    return await _load_return_enriched(db, rr, expose_otp=True)


@router.post("/admin/returns/{return_id}/execute-refund")
async def admin_execute_return_refund(
    return_id: str,
    data: ExecuteReturnRefundSchema,
    db: AsyncSession = Depends(get_db),
    admin: dict = Depends(require_super_admin),
):
    rr = (await db.execute(select(ReturnRequest).where(ReturnRequest.id == return_id))).scalars().first()
    if not rr:
        raise HTTPException(status_code=404, detail="Return request not found")
    if rr.admin_status != "APPROVED":
        raise HTTPException(status_code=400, detail="Admin must approve the return request before executing a refund.")
    if not rr.no_pickup_required and rr.status == "PICKUP_ASSIGNED":
        raise HTTPException(
            status_code=400,
            detail="Physical pickup must be completed by runner before releasing online/COD refund.",
        )
    if rr.refund_id and rr.status == "COMPLETED":
        return await _load_return_enriched(db, rr, expose_otp=True)

    order = (await db.execute(select(Order).where(Order.id == rr.order_id))).scalars().first()
    if not order:
        raise HTTPException(status_code=404, detail="Associated order not found")

    actor_id = admin.get("sub") or "admin"
    actor_role = admin.get("role") or "admin"
    now = datetime.now(timezone.utc)
    if data.responsibility:
        resp_u = data.responsibility.strip().upper()
        if resp_u not in ALLOWED_RESPONSIBILITIES:
            raise HTTPException(status_code=400, detail=f"responsibility must be one of {sorted(ALLOWED_RESPONSIBILITIES)}")
        rr.responsibility = resp_u
        rr.responsibility_notes = (data.responsibility_notes or "").strip() or rr.responsibility_notes
        rr.responsibility_decided_by = actor_id
        rr.responsibility_decided_at = now
        order.responsibility = resp_u

    eff_amt = data.amount if data.amount is not None else rr.refund_amount
    rf = await execute_order_refund(
        db,
        order,
        actor_user_id=actor_id,
        target_amount=eff_amt,
        reason=data.reason or rr.reason,
        refund_type="PARTIAL" if (eff_amt or 0.0) < order.total_amount - 0.01 else "FULL",
        refund_scope="PARTIAL" if (eff_amt or 0.0) < order.total_amount - 0.01 else "FULL",
        return_request_id=rr.id,
        approved_by=actor_id,
        admin_notes=data.admin_notes or rr.admin_notes,
        manual_refund_reference=data.manual_refund_reference,
        manual_refund_method=data.manual_refund_method,
        require_cod_reference=(order.payment_method == "COD"),
    )
    rr.refund_id = rf.id
    rr.refund_status = rf.status
    rr.gateway_refund_id = rf.gateway_refund_id
    rr.refund_method = rf.refund_method
    rr.refund_timeline = rf.timeline_note
    if rf.status == "COMPLETED":
        rr.status = "COMPLETED"
        rr.held_vendor_amount = 0.0
        rr.refunded_at = rf.processed_at or now
    else:
        rr.status = "APPROVED_FOR_REFUND"
    rr.updated_at = now
    db.add(
        AuditLog(
            actor_id=actor_id,
            actor_role=actor_role,
            action="RETURN_REFUND_EXECUTED",
            target_type="return_request",
            target_id=rr.id,
            details=f"Executed refund ₹{rf.amount:.2f} ({rf.refund_method}) for order {rr.order_id} | Ref: {rf.gateway_refund_id}",
            created_at=now,
        )
    )
    await db.commit()
    return await _load_return_enriched(db, rr, expose_otp=True)


@router.get("/runner/returns")
async def list_runner_returns(
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    user_id = payload.get("sub")
    role = (payload.get("role") or "").lower()
    runner = (await db.execute(select(Runner).where(Runner.user_id == user_id))).scalars().first()
    if role not in ("admin", "super_admin", "hub_manager") and (not runner or not runner.is_approved):
        raise HTTPException(status_code=403, detail="Approved runner profile required")
    if runner:
        rows = (
            await db.execute(
                select(ReturnRequest)
                .where(
                    (ReturnRequest.runner_id == runner.id)
                    | ((ReturnRequest.runner_id.is_(None)) & (ReturnRequest.status.in_(["PICKUP_ASSIGNED", "EXCHANGE_OUT_FOR_DELIVERY"])))
                )
                .order_by(ReturnRequest.updated_at.desc())
            )
        ).scalars().all()
        viewer_rev = bool(is_reviewer_payload(payload) or is_reviewer_runner_id(runner.id))
        viewer_pilot = (not viewer_rev) and bool(is_pilot_payload(payload) or is_pilot_record(runner))
        ref_lat = runner.service_area_latitude if getattr(runner, "service_area_latitude", None) is not None else runner.current_latitude
        ref_lng = runner.service_area_longitude if getattr(runner, "service_area_longitude", None) is not None else runner.current_longitude
        max_km = max(float(getattr(runner, "service_radius_km", None) or settings.MAX_DELIVERY_RADIUS_KM), float(settings.MAX_DELIVERY_RADIUS_KM))
        filtered = []
        ord_ids = [r.order_id for r in rows]
        ord_map = {}
        st_map = {}
        if ord_ids:
            for o in (await db.execute(select(Order).options(selectinload(Order.store)).where(Order.id.in_(ord_ids)))).scalars().all():
                ord_map[o.id] = o
                if o.store:
                    st_map[o.id] = o.store
        for rr in rows:
            ord_obj = ord_map.get(rr.order_id)
            if not can_viewer_access_cohort(
                viewer_is_rev=viewer_rev,
                viewer_is_pilot=viewer_pilot,
                target_is_rev=is_reviewer_order_id(rr.order_id),
                target_is_pilot=bool(ord_obj and is_pilot_record(ord_obj)),
            ):
                continue
            if rr.runner_id is None and has_valid_coordinates(ref_lat, ref_lng):
                st_obj = st_map.get(rr.order_id)
                if st_obj and has_valid_coordinates(st_obj.latitude, st_obj.longitude):
                    store_lim = max(max_km, resolve_store_delivery_radius_km(st_obj))
                    if calculate_haversine_distance(st_obj.latitude, st_obj.longitude, ref_lat, ref_lng) > store_lim:
                        continue
            filtered.append(rr)
        rows = filtered
    else:
        rows = (
            await db.execute(
                select(ReturnRequest)
                .where(ReturnRequest.status.in_(["PICKUP_ASSIGNED", "PICKED_UP", "EXCHANGE_OUT_FOR_DELIVERY"]))
                .order_by(ReturnRequest.updated_at.desc())
            )
        ).scalars().all()
    return [await _load_return_enriched(db, rr, expose_otp=False) for rr in rows]


@router.post("/runner/returns/{return_id}/action")
async def runner_action_return(
    return_id: str,
    data: RunnerReturnActionSchema,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    user_id = payload.get("sub")
    role = (payload.get("role") or "").lower()
    is_admin = role in ("admin", "super_admin", "hub_manager")
    runner = (await db.execute(select(Runner).where(Runner.user_id == user_id))).scalars().first()
    if not is_admin and (not runner or not runner.is_approved):
        raise HTTPException(status_code=403, detail="Approved runner profile required")

    rr = (await db.execute(select(ReturnRequest).where(ReturnRequest.id == return_id))).scalars().first()
    if not rr:
        raise HTTPException(status_code=404, detail="Return task not found")

    if not is_admin and runner and rr.runner_id and rr.runner_id != runner.id:
        raise HTTPException(status_code=403, detail="Return task is assigned to another runner")

    order = (await db.execute(select(Order).options(selectinload(Order.store)).where(Order.id == rr.order_id))).scalars().first()
    if not is_admin and not can_viewer_access_cohort(
        viewer_is_rev=bool(is_reviewer_payload(payload) or (runner and is_reviewer_runner_id(runner.id))),
        viewer_is_pilot=bool(is_pilot_payload(payload) or (runner and is_pilot_record(runner))),
        target_is_rev=is_reviewer_order_id(rr.order_id),
        target_is_pilot=bool(order and is_pilot_record(order)),
    ):
        raise HTTPException(status_code=403, detail="Return task belongs to a separate cohort")
    act = (data.action or "").strip().upper()
    now = datetime.now(timezone.utc)
    if act == "ACCEPT_PICKUP":
        if not is_admin and runner and not runner.is_approved:
            raise HTTPException(status_code=403, detail="Runner account is pending admin approval")
        if rr.runner_id and runner and rr.runner_id != runner.id and not is_admin:
            raise HTTPException(status_code=409, detail="Return task already claimed by another runner")
        if rr.status in ("PICKED_UP", "EXCHANGE_OUT_FOR_DELIVERY", "COMPLETED", "REJECTED"):
            raise HTTPException(status_code=409, detail=f"Return task cannot be accepted in status '{rr.status}'")
        if not is_admin and runner and order and order.store and has_valid_coordinates(order.store.latitude, order.store.longitude):
            ref_lat = runner.service_area_latitude if getattr(runner, "service_area_latitude", None) is not None else runner.current_latitude
            ref_lng = runner.service_area_longitude if getattr(runner, "service_area_longitude", None) is not None else runner.current_longitude
            if has_valid_coordinates(ref_lat, ref_lng):
                lim = max(float(getattr(runner, "service_radius_km", None) or settings.MAX_DELIVERY_RADIUS_KM), resolve_store_delivery_radius_km(order.store))
                dist_km = calculate_haversine_distance(order.store.latitude, order.store.longitude, ref_lat, ref_lng)
                if dist_km > lim:
                    raise HTTPException(status_code=400, detail=f"Out of delivery service area ({dist_km:.1f} km > {lim:g} km).")
        if runner:
            from sqlalchemy import update
            target_rid = runner.id
            stmt_claim = (
                update(ReturnRequest)
                .where(
                    ReturnRequest.id == rr.id,
                    ReturnRequest.status.notin_(["PICKED_UP", "EXCHANGE_OUT_FOR_DELIVERY", "COMPLETED", "REJECTED"]),
                    (ReturnRequest.runner_id.is_(None) | (ReturnRequest.runner_id == target_rid)),
                )
                .values(runner_id=target_rid, status="PICKUP_ASSIGNED", updated_at=now)
            )
            claim_res = await db.execute(stmt_claim)
            if claim_res.rowcount == 0 and not is_admin:
                raise HTTPException(status_code=409, detail="Return task already claimed by another runner")
            rr.runner_id = target_rid
        if rr.status not in ("PICKUP_ASSIGNED", "EXCHANGE_OUT_FOR_DELIVERY"):
            rr.status = "PICKUP_ASSIGNED"
    elif act == "PICKUP_COMPLETE":
        if not is_admin and runner and rr.runner_id and rr.runner_id != runner.id:
            raise HTTPException(status_code=403, detail="Return task is assigned to another runner")
        if rr.status in ("PICKED_UP", "EXCHANGE_OUT_FOR_DELIVERY", "COMPLETED"):
            raise HTTPException(status_code=409, detail="Return pickup has already been completed")
        if rr.pickup_otp and (data.otp or "").strip() != rr.pickup_otp.strip():
            raise HTTPException(status_code=400, detail="Invalid return pickup verification PIN")
        next_pickup_status = "EXCHANGE_OUT_FOR_DELIVERY" if rr.request_type in ("EXCHANGE", "REPLACEMENT") else "PICKED_UP"
        from sqlalchemy import update
        stmt_pickup = (
            update(ReturnRequest)
            .where(
                ReturnRequest.id == rr.id,
                ReturnRequest.status.notin_(["PICKED_UP", "EXCHANGE_OUT_FOR_DELIVERY", "COMPLETED"]),
            )
            .values(
                runner_id=runner.id if (runner and not rr.runner_id) else rr.runner_id,
                pickup_completed_at=now,
                status=next_pickup_status,
                updated_at=now,
            )
        )
        p_res = await db.execute(stmt_pickup)
        if p_res.rowcount == 0:
            raise HTTPException(status_code=409, detail="Return pickup has already been completed")
        if runner and not rr.runner_id:
            rr.runner_id = runner.id
        rr.pickup_completed_at = now
        if data.restock_item:
            await _restock_returned_item(db, rr)
        rr.status = next_pickup_status
        if rr.request_type == "REFUND" and rr.runner_id:
            await _credit_runner_return_fee(
                db,
                rr,
                order,
                runner_id=rr.runner_id,
                fee_type="REVERSE_PICKUP_FEE",
                actor_id=user_id,
                actor_role=role or "runner",
            )
    elif act == "EXCHANGE_OUT_FOR_DELIVERY":
        if not is_admin and runner and rr.runner_id and rr.runner_id != runner.id:
            raise HTTPException(status_code=403, detail="Return task is assigned to another runner")
        if rr.status == "COMPLETED":
            raise HTTPException(status_code=409, detail="Exchange delivery has already been completed")
        if runner and not rr.runner_id:
            rr.runner_id = runner.id
        rr.status = "EXCHANGE_OUT_FOR_DELIVERY"
    elif act == "EXCHANGE_DELIVERED":
        if not is_admin and runner and rr.runner_id and rr.runner_id != runner.id:
            raise HTTPException(status_code=403, detail="Return task is assigned to another runner")
        if rr.status == "COMPLETED":
            raise HTTPException(status_code=409, detail="Exchange delivery has already been completed")
        if rr.exchange_delivery_otp and (data.otp or "").strip() != rr.exchange_delivery_otp.strip():
            raise HTTPException(status_code=400, detail="Invalid exchange delivery PIN")
        from sqlalchemy import update
        stmt_ex = (
            update(ReturnRequest)
            .where(ReturnRequest.id == rr.id, ReturnRequest.status != "COMPLETED")
            .values(status="COMPLETED", held_vendor_amount=0.0, updated_at=now)
        )
        ex_res = await db.execute(stmt_ex)
        if ex_res.rowcount == 0:
            raise HTTPException(status_code=409, detail="Exchange delivery has already been completed")
        rr.status = "COMPLETED"
        rr.held_vendor_amount = 0.0
        if rr.runner_id:
            await _credit_runner_return_fee(
                db,
                rr,
                order,
                runner_id=rr.runner_id,
                fee_type="EXCHANGE_DELIVERY_FEE",
                actor_id=user_id,
                actor_role=role or "runner",
            )
        # Adjust variant stock cleanly when completing a Fashion/Footwear exchange
        if rr.product_id and rr.requested_variant_id:
            prod = (await db.execute(select(StoreProduct).where(StoreProduct.id == rr.product_id))).scalars().first()
            if prod and prod.variants_json:
                variants = [v for v in _parse_json_list(prod.variants_json) if isinstance(v, dict)]
                for v in variants:
                    if str(v.get("id") or "") == rr.requested_variant_id:
                        nxt = max(0, int(v.get("stock_quantity") or 0) - int(rr.quantity or 1))
                        v["stock_quantity"] = nxt
                        v["in_stock"] = nxt > 0
                        break
                prod.variants_json = json.dumps(variants, ensure_ascii=False)
                if prod.stock_quantity is not None:
                    prod.stock_quantity = max(0, int(prod.stock_quantity) - int(rr.quantity or 1))
    else:
        raise HTTPException(status_code=400, detail="Unsupported runner return action")

    rr.updated_at = now
    db.add(
        OrderTimeline(
            order_id=rr.order_id,
            status=rr.status,
            title=f"रनर वापसी अपडेट ({act.replace('_', ' ').title()})",
            description=(data.notes or "").strip() or None,
            timestamp=now,
        )
    )
    await db.commit()
    from app.api.v1.stores import invalidate_store_products_cache
    invalidate_store_products_cache(rr.store_id)

    # After physical return pickup for an approved online refund order, auto-initiate Razorpay refund
    if act == "PICKUP_COMPLETE" and rr.request_type == "REFUND" and rr.admin_status == "APPROVED" and not rr.refund_id and order and order.payment_method == "ONLINE":
        rf = await execute_order_refund(
            db,
            order,
            actor_user_id=rr.responsibility_decided_by or user_id,
            target_amount=rr.refund_amount,
            reason=rr.reason,
            refund_type="PARTIAL" if rr.refund_amount < order.total_amount - 0.01 else "FULL",
            refund_scope="PARTIAL" if rr.refund_amount < order.total_amount - 0.01 else "FULL",
            return_request_id=rr.id,
            approved_by=rr.responsibility_decided_by or user_id,
            admin_notes=rr.admin_notes,
        )
        rr.refund_id = rf.id
        rr.refund_status = rf.status
        rr.gateway_refund_id = rf.gateway_refund_id
        rr.refund_method = rf.refund_method
        rr.refund_timeline = rf.timeline_note
        if rf.status == "COMPLETED":
            rr.status = "COMPLETED"
            rr.held_vendor_amount = 0.0
            rr.refunded_at = rf.processed_at or now
        else:
            rr.status = "APPROVED_FOR_REFUND"
        await db.commit()

    return await _load_return_enriched(db, rr, expose_otp=False)
