import json
import logging
logger = logging.getLogger(__name__)
import re
import hmac
import hashlib
from types import SimpleNamespace
from typing import Any, Dict, List, Optional
import httpx
try:
    import razorpay
except ImportError:
    razorpay = None
from fastapi import APIRouter, Depends, HTTPException, Request, Header, status
from pydantic import BaseModel
from sqlalchemy import case, update
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.future import select
from sqlalchemy.orm import selectinload
from app.db.session import get_db
from app.models.base import Order, OrderTimeline, Refund, Store, StoreProduct, Address, User, Runner, PayoutAccount
from app.core.security import get_current_user_payload
from app.core.config import settings
from app.core.ws import ws_manager
from app.services.geo_service import calculate_haversine_distance
from app.services.pricing_service import (
    calculate_delivery_fee,
    calculate_runner_payout,
    calculate_platform_delivery_share,
    is_distance_deliverable,
    apply_vendor_online_deduction,
)
from datetime import datetime, timedelta, timezone

router = APIRouter(prefix="/payments", tags=["Payments & Checkout"])

def _resolve_authorized_partner_target(
    req_user_id: Optional[str],
    req_role: Optional[str],
    payload: dict,
) -> tuple[str, str]:
    """Enforces authenticated partner/admin ownership for payout setup & verification."""
    caller_id = payload.get("sub")
    caller_phone = payload.get("phone")
    caller_role = (payload.get("role") or "").lower()
    is_admin = caller_role in ("admin", "super_admin", "hub_manager")
    if not caller_id or (not is_admin and caller_role not in ("vendor", "runner")):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Partner (vendor/runner) or admin authorization required for payout settings"
        )
    requested_uid = (req_user_id or "").strip()
    if requested_uid and requested_uid not in (caller_id, caller_phone) and not is_admin:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Not authorized to modify another partner's payout account"
        )
    target_uid = requested_uid if (is_admin and requested_uid) else caller_id
    requested_role = (req_role or caller_role or "vendor").lower().strip()
    target_role = (
        requested_role
        if (is_admin and requested_role in ("vendor", "runner"))
        else (caller_role if caller_role in ("vendor", "runner") else requested_role)
    )
    return target_uid, target_role


async def _mark_order_paid_atomic(
    db: AsyncSession,
    order: Order,
    *,
    razorpay_payment_id: Optional[str],
    razorpay_order_id: Optional[str],
    timeline_title: str,
    timeline_description: str,
    now: datetime,
    fee_paise: Optional[int] = None,
    tax_paise: Optional[int] = None,
) -> tuple[bool, Order]:
    """Atomically marks an unpaid online order PAID once across concurrent verify/webhook calls."""
    calc_proxy = SimpleNamespace(
        items=getattr(order, "items", None),
        subtotal=order.subtotal,
        payment_method="ONLINE",
        payment_status="PAID",
        deduction_policy_version=getattr(order, "deduction_policy_version", None),
        vendor_processing_deduction=getattr(order, "vendor_processing_deduction", None),
        vendor_processing_gst=getattr(order, "vendor_processing_gst", None),
        razorpay_gateway_fee_actual=getattr(order, "razorpay_gateway_fee_actual", None),
        razorpay_gateway_tax_actual=getattr(order, "razorpay_gateway_tax_actual", None),
        online_gateway_fee=0.0,
    )
    apply_vendor_online_deduction(
        calc_proxy,
        razorpay_fee_paise=fee_paise,
        razorpay_tax_paise=tax_paise,
    )
    next_status = "CONFIRMED" if order.status == "PLACED" else order.status
    values: Dict[str, Any] = {
        "payment_status": "PAID",
        "status": case((Order.status == "PLACED", "CONFIRMED"), else_=Order.status),
        "transaction_id": razorpay_payment_id,
        "payment_method": "ONLINE",
        "collection_mode": "RAZORPAY",
        "vendor_processing_deduction": calc_proxy.vendor_processing_deduction,
        "vendor_processing_gst": calc_proxy.vendor_processing_gst,
        "deduction_policy_version": calc_proxy.deduction_policy_version,
        "online_gateway_fee": 0.0,
        "razorpay_gateway_fee_actual": calc_proxy.razorpay_gateway_fee_actual,
        "razorpay_gateway_tax_actual": calc_proxy.razorpay_gateway_tax_actual,
    }
    if razorpay_order_id:
        values["payment_order_id"] = razorpay_order_id

    res_upd = await db.execute(
        update(Order)
        .where(
            Order.id == order.id,
            Order.payment_status != "PAID",
            Order.payment_method != "COD",
            Order.status != "CANCELLED",
        )
        .values(**values)
    )
    if res_upd.rowcount == 0:
        refreshed = (
            await db.execute(select(Order).options(selectinload(Order.items)).where(Order.id == order.id))
        ).scalars().first()
        return False, (refreshed or order)

    db.add(OrderTimeline(
        order_id=order.id,
        status=next_status,
        title=timeline_title,
        description=timeline_description,
        timestamp=now,
    ))
    await db.commit()
    refreshed = (
        await db.execute(
            select(Order)
            .options(selectinload(Order.items), selectinload(Order.store))
            .where(Order.id == order.id)
        )
    ).scalars().first()
    final_ord = refreshed or order
    try:
        placed_iso = final_ord.placed_at.isoformat() if final_ord.placed_at else now.isoformat()
        await ws_manager.emit_new_order({
            "order_id": final_ord.id,
            "status": final_ord.status,
            "store_id": final_ord.store_id,
            "store_name": final_ord.store.shop_name if final_ord.store else "Store",
            "total_amount": final_ord.total_amount,
            "distance_km": final_ord.distance_km,
            "items_count": len(final_ord.items or []),
            "placed_at": placed_iso,
        })
    except Exception:
        pass
    return True, final_ord


def get_razorpay_client():
    if not razorpay:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Razorpay Python SDK is not installed or available."
        )
    return razorpay.Client(auth=(settings.RESOLVED_RAZORPAY_KEY_ID, settings.RESOLVED_RAZORPAY_KEY_SECRET))

class RazorpayOrderRequest(BaseModel):
    order_id: str

class RazorpayOrderResponse(BaseModel):
    id: str
    amount: int  # in paise
    currency: str
    key_id: str
    name: str = "GaonBazaar Village"
    description: str = "GaonBazaar Order Payment"
    razorpay_order_id: Optional[str] = None
    order_id: Optional[str] = None
    customer_id: Optional[str] = None

class RazorpayVerifyRequest(BaseModel):
    order_id: str
    razorpay_order_id: str
    razorpay_payment_id: str
    razorpay_signature: str

class RazorpayVerifyResponse(BaseModel):
    status: str
    order_id: str
    payment_id: str

class UpiVerifyRequest(BaseModel):
    order_id: str
    utr_number: Optional[str] = None
    upi_app: Optional[str] = "upi"
    amount: Optional[float] = None

class UpiVerifyResponse(BaseModel):
    status: str
    order_id: str
    utr_number: Optional[str] = None
    payment_status: str
    message: str

class UpiStatusResponse(BaseModel):
    order_id: str
    payment_status: str
    payment_method: str
    amount: float
    transaction_id: Optional[str] = None
    message: str

class ConfirmUpiPaymentRequest(BaseModel):
    order_id: str
    verified_amount: Optional[float] = None
    bank_reference: Optional[str] = None
    notes: Optional[str] = "Verified via merchant bank credit"

def is_razorpay_configured() -> bool:
    """
    Checks if active, genuine Razorpay merchant credentials are configured via environment variables.
    Returns False for empty or template/placeholder values.
    """
    key_id = (settings.RESOLVED_RAZORPAY_KEY_ID or "").strip()
    key_secret = (settings.RESOLVED_RAZORPAY_KEY_SECRET or "").strip()
    if not key_id or not key_secret:
        return False
    if not (key_id.startswith("rzp_live_") or key_id.startswith("rzp_test_")):
        return False
    lower_id = key_id.lower()
    lower_sec = key_secret.lower()
    if (
        "gaonbazaarvillage" in lower_id
        or "your_key" in lower_id
        or "placeholder" in lower_id
        or "test_secret_gaonbazaar" in lower_sec
        or "your_razorpay" in lower_sec
        or "placeholder" in lower_sec
    ):
        return False
    return True


def is_razorpay_webhook_configured() -> bool:
    """Checks if a genuine Razorpay webhook secret is configured."""
    sec = (settings.RESOLVED_RAZORPAY_WEBHOOK_SECRET or "").strip()
    if not sec:
        return False
    lower_sec = sec.lower()
    if "webhook_secret_gaonbazaar" in lower_sec or "your_razorpay" in lower_sec or "placeholder" in lower_sec:
        return False
    return True

@router.get("/status")
async def get_payment_gateway_status():
    """
    Status endpoint for frontend payment gateway availability check.
    Exposes gateway availability and public Key ID only (never secrets or hardcoded VPA bypasses).
    """
    configured = is_razorpay_configured()
    mode = settings.RAZORPAY_MODE
    return {
        "online_enabled": configured,
        "cod_enabled": True,
        "default_method": "COD",
        "mode": mode,
        "is_live_mode": mode == "live",
        "webhook_configured": is_razorpay_webhook_configured(),
        "key_id": settings.RESOLVED_RAZORPAY_KEY_ID if configured else None,
        "merchant_upi_id": None,
        "merchant_name": settings.MERCHANT_NAME,
        "message": (
            f"Online payment gateway active ({mode} mode)"
            if configured
            else "Online payments unconfigured. Cash on Delivery (COD) is 100% operational."
        )
    }

@router.get("/merchant-config")
async def get_merchant_config():
    """Returns confirmed merchant display configuration (direct unverified UPI VPAs removed)."""
    configured = is_razorpay_configured()
    return {
        "merchant_upi_id": None,
        "merchant_name": settings.MERCHANT_NAME,
        "online_enabled": configured,
        "mode": settings.RAZORPAY_MODE,
        "webhook_configured": is_razorpay_webhook_configured(),
        "cod_enabled": True
    }

@router.get("/diagnostic")
async def get_payment_gateway_diagnostic(
    x_admin_key: Optional[str] = Header(None, alias="X-Admin-Key"),
    authorization: Optional[str] = Header(None)
):
    """Admin-only diagnostic endpoint to check gateway presence and handshake without exposing secrets."""
    import secrets
    is_authorized = False
    if x_admin_key and secrets.compare_digest(x_admin_key.strip(), settings.ADMIN_API_KEY.strip()):
        is_authorized = True
    elif authorization and authorization.startswith("Bearer "):
        token = authorization.split("Bearer ", 1)[1]
        try:
            from app.core.security import decode_access_token
            p = decode_access_token(token)
            if p and p.get("role") in ["admin", "super_admin", "hub_manager"]:
                is_authorized = True
        except Exception:
            pass

    if not is_authorized:
        raise HTTPException(status_code=403, detail="Forbidden: Admin access required")

    key_id = settings.RESOLVED_RAZORPAY_KEY_ID
    key_secret = settings.RESOLVED_RAZORPAY_KEY_SECRET
    has_key_id = bool(key_id)
    has_key_secret = bool(key_secret)
    configured = is_razorpay_configured()
    is_placeholder = (has_key_id or has_key_secret) and not configured

    prefix = key_id[:8] if len(key_id) >= 8 else ("unconfigured" if not key_id else "too_short")
    gateway_handshake = "untested"
    settlements_api_status = "untested"
    if configured:
        try:
            async with httpx.AsyncClient(timeout=8.0) as client:
                res = await client.get("https://api.razorpay.com/v1/orders", auth=(key_id, key_secret), params={"count": 1})
                if res.status_code == 200:
                    gateway_handshake = "authenticated_200"
                    try:
                        s_res = await client.get("https://api.razorpay.com/v1/settlements", auth=(key_id, key_secret), params={"count": 1})
                        if s_res.status_code == 200:
                            s_items = s_res.json().get("items") or []
                            settlements_api_status = f"accessible_count_{len(s_items)}"
                        else:
                            settlements_api_status = f"status_{s_res.status_code}"
                    except Exception as se:
                        settlements_api_status = f"error_{type(se).__name__}"
                elif res.status_code == 401:
                    gateway_handshake = "auth_failed_401"
                else:
                    gateway_handshake = f"status_{res.status_code}"
        except Exception as e:
            gateway_handshake = f"error_{type(e).__name__}"

    return {
        "has_key_id": has_key_id,
        "key_prefix": prefix,
        "key_id_length": len(key_id),
        "mode": settings.RAZORPAY_MODE,
        "has_key_secret": has_key_secret,
        "key_secret_length": len(key_secret),
        "has_webhook_secret": is_razorpay_webhook_configured(),
        "is_placeholder": is_placeholder,
        "configured": configured,
        "gateway_handshake": gateway_handshake,
        "settlements_api_status": settlements_api_status,
    }

async def _ensure_razorpay_customer_id(user: User, db: AsyncSession) -> tuple[Optional[str], Optional[str]]:
    """Create or fetch a Razorpay Customer ID so tokenization/Vault API can be probed cleanly."""
    existing_id = getattr(user, "razorpay_customer_id", None)
    if existing_id:
        return existing_id, None

    if not is_razorpay_configured():
        return None, "gateway_unconfigured"

    phone_digits = re.sub(r"\D", "", user.phone or "")[-10:]
    payload = {
        "name": (user.name or "Customer").strip() or "Customer",
        "contact": f"+91{phone_digits}" if phone_digits else "",
        "fail_existing": "0",
    }
    if getattr(user, "email", None):
        payload["email"] = user.email

    try:
        async with httpx.AsyncClient(timeout=8.0) as client:
            resp = await client.post(
                "https://api.razorpay.com/v1/customers",
                auth=(settings.RESOLVED_RAZORPAY_KEY_ID, settings.RESOLVED_RAZORPAY_KEY_SECRET),
                json=payload,
            )
        if resp.status_code in (200, 201):
            cust_id = resp.json().get("id")
            if cust_id:
                user.razorpay_customer_id = str(cust_id)
                await db.commit()
                return str(cust_id), None
        err_desc = ""
        try:
            err_body = resp.json()
            err_desc = str(((err_body.get("error") or {}).get("description")) or "")
        except Exception:
            err_desc = ""
        return None, f"HTTP {resp.status_code}{(': ' + err_desc) if err_desc else ''}"
    except Exception as exc:
        return None, f"network_error: {type(exc).__name__}"


@router.post("/create-order", response_model=RazorpayOrderResponse)
@router.post("/razorpay/order", response_model=RazorpayOrderResponse)
async def create_razorpay_order(
    data: RazorpayOrderRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Creates a genuine Razorpay payment order via Razorpay Python SDK / API.
    Recalculates exact order total and enforces 9.0 km geofence limit.
    If credentials are unconfigured or absent, cleanly returns 503 prompting Cash on Delivery (COD).
    """
    if not is_razorpay_configured():
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Online payment gateway is not configured with active merchant credentials. Please choose Cash on Delivery (COD)."
        )

    user_id = payload.get("sub")
    res = await db.execute(
        select(Order)
        .options(selectinload(Order.items), selectinload(Order.store), selectinload(Order.delivery_address))
        .where((Order.id == data.order_id) | (Order.order_id == data.order_id))
    )
    order = res.scalars().first()
    if not order:
        raise HTTPException(status_code=404, detail="Order not found")

    if order.customer_id != user_id and payload.get("role") != "admin":
        raise HTTPException(status_code=403, detail="Not authorized to pay for this order")

    if order.payment_status == "PAID":
        raise HTTPException(status_code=400, detail="Order is already paid")

    if order.status in ["CANCELLED", "DELIVERED"]:
        raise HTTPException(status_code=400, detail=f"Cannot create payment for {order.status.lower()} order")

    # Geofence check & Order Total Recalculation (Part 1 & Part 3)
    store_lat = order.store.latitude if order.store else None
    store_lon = order.store.longitude if order.store else None
    addr_lat = order.delivery_address.latitude if order.delivery_address else None
    addr_lon = order.delivery_address.longitude if order.delivery_address else None

    if store_lat is not None and store_lon is not None and addr_lat is not None and addr_lon is not None:
        max_km = settings.MAX_DELIVERY_RADIUS_KM
        max_km_label = int(max_km) if float(max_km).is_integer() else max_km
        dist_km = calculate_haversine_distance(store_lat, store_lon, addr_lat, addr_lon)
        if dist_km > max_km:
            raise HTTPException(
                status_code=400,
                detail=f"Out of delivery area. We currently deliver within {max_km_label} km of the store."
            )
        # Recalculate subtotal, delivery fee, platform fee, and online total amount (₹0 COD handling fee)
        subtotal = sum((itm.customer_price if itm.customer_price is not None else itm.unit_price) * itm.quantity for itm in order.items) if order.items else order.subtotal
        delivery_fee = calculate_delivery_fee(dist_km)
        platform_fee = float(order.platform_fee if order.platform_fee is not None else 3.0)
        recalculated_total = round(subtotal + delivery_fee + platform_fee, 2)
        order.subtotal = round(subtotal, 2)
        order.delivery_fee = delivery_fee
        order.platform_fee = platform_fee
        order.cod_fee = 0.0
        order.total_amount = recalculated_total
        order.runner_payout = calculate_runner_payout(dist_km)
        order.platform_delivery_share = calculate_platform_delivery_share(dist_km)
    else:
        platform_fee = float(order.platform_fee if order.platform_fee is not None else 3.0)
        order.cod_fee = 0.0
        order.total_amount = round(float(order.subtotal or 0.0) + float(order.delivery_fee or 0.0) + platform_fee, 2)

    amount_paise = int(round(order.total_amount * 100))
    if amount_paise <= 0:
        raise HTTPException(status_code=400, detail="Invalid order amount for online payment")

    # Prevent duplicate charge if a prior pending payment order already captured via Razorpay
    if order.payment_order_id and razorpay:
        try:
            client = get_razorpay_client()
            existing_payments = client.order.payments(order.payment_order_id) or {}
            items_list = existing_payments.get("items") if isinstance(existing_payments, dict) else []
            for p_ent in (items_list or []):
                if p_ent.get("status") == "captured" and int(p_ent.get("amount") or 0) == amount_paise and (p_ent.get("currency") or "INR") == "INR":
                    now = datetime.now(timezone.utc)
                    order.payment_status = "PAID"
                    order.payment_method = "ONLINE"
                    order.collection_mode = "RAZORPAY"
                    order.transaction_id = p_ent.get("id")
                    if order.status == "PLACED":
                        order.status = "CONFIRMED"
                    apply_vendor_online_deduction(order, razorpay_fee_paise=p_ent.get("fee"), razorpay_tax_paise=p_ent.get("tax"))
                    db.add(OrderTimeline(
                        order_id=order.id,
                        status=order.status,
                        title="ऑनलाइन भुगतान पुष्ट (Payment Reconciled from Razorpay)",
                        description=f"Existing captured Razorpay Payment ID: {p_ent.get('id')}",
                        timestamp=now,
                    ))
                    await db.commit()
                    raise HTTPException(status_code=400, detail="Order is already paid")
        except HTTPException:
            raise
        except Exception:
            pass

    rzp_cust_id, _ = await _ensure_razorpay_customer_id(
        (await db.execute(select(User).where(User.id == order.customer_id))).scalars().first(),
        db,
    ) if order.customer_id else (None, None)

    rzp_order_id = None
    order_payload = {
        "amount": amount_paise,
        "currency": "INR",
        "receipt": f"rcpt_{order.id[:8]}",
        "payment_capture": 1,
        "notes": {"order_id": order.id},
    }
    if rzp_cust_id:
        order_payload["customer_id"] = rzp_cust_id

    if razorpay:
        try:
            client = get_razorpay_client()
            rzp_order = client.order.create(order_payload)
            rzp_order_id = rzp_order.get("id")
        except Exception as e:
            logger.warning(f"Razorpay SDK order create error: {e}")
            raise HTTPException(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                detail="Payment gateway communication failed. Please choose Cash on Delivery (COD)."
            )
    else:
        try:
            async with httpx.AsyncClient(timeout=10.0) as client:
                resp = await client.post(
                    "https://api.razorpay.com/v1/orders",
                    auth=(settings.RESOLVED_RAZORPAY_KEY_ID, settings.RESOLVED_RAZORPAY_KEY_SECRET),
                    json=order_payload,
                )
                if resp.status_code != 200:
                    raise HTTPException(
                        status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                        detail="Payment gateway communication failed. Please choose Cash on Delivery (COD)."
                    )
                rzp_data = resp.json()
                rzp_order_id = rzp_data["id"]
        except httpx.RequestError:
            raise HTTPException(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                detail="Online payment gateway unreachable. Please choose Cash on Delivery (COD)."
            )

    res_init = await db.execute(
        update(Order)
        .where(
            Order.id == order.id,
            Order.payment_status != "PAID",
            ~Order.status.in_(["CANCELLED", "DELIVERED"]),
        )
        .values(
            payment_order_id=rzp_order_id,
            payment_method="ONLINE",
            collection_mode="RAZORPAY",
            cod_fee=0.0,
            total_amount=order.total_amount,
            payment_status=case((Order.payment_status == "FAILED", "PENDING"), else_=Order.payment_status),
            transaction_id=None,
        )
    )
    if res_init.rowcount == 0:
        raise HTTPException(status_code=409, detail="Order payment state changed concurrently and is already paid or closed")
    await db.commit()

    return RazorpayOrderResponse(
        id=rzp_order_id,
        razorpay_order_id=rzp_order_id,
        order_id=order.id,
        amount=amount_paise,
        currency="INR",
        key_id=settings.RESOLVED_RAZORPAY_KEY_ID,
        name="Apna GaonBazaar",
        description=f"Order #{order.id[:8]} payment",
        customer_id=rzp_cust_id,
    )

async def _fetch_and_validate_razorpay_payment(
    razorpay_payment_id: str,
    expected_order_id: str,
    expected_amount_paise: int,
) -> dict:
    """
    Server-side verification against Razorpay Payments API.
    Ensures the payment exists, belongs to expected_order_id, is INR, matches expected_amount_paise,
    captures if currently 'authorized', and rejects non-captured payments.
    Returns fee/tax paise tuple dict from Razorpay entity.
    """
    if not is_razorpay_configured():
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Razorpay credentials are not configured cleanly for server-side verification."
        )

    fetched = None
    if razorpay:
        try:
            client = get_razorpay_client()
            fetched = client.payment.fetch(razorpay_payment_id)
            if isinstance(fetched, dict) and fetched.get("status") == "authorized":
                fetched = client.payment.capture(
                    razorpay_payment_id,
                    expected_amount_paise,
                    {"currency": "INR"}
                )
        except HTTPException:
            raise
        except Exception as e:
            logger.warning(f"Razorpay SDK server-side payment fetch failed: {e}")
            raise HTTPException(
                status_code=status.HTTP_502_BAD_GATEWAY,
                detail="Unable to verify payment status with Razorpay gateway."
            )
    else:
        try:
            async with httpx.AsyncClient(timeout=10.0) as client:
                resp = await client.get(
                    f"https://api.razorpay.com/v1/payments/{razorpay_payment_id}",
                    auth=(settings.RESOLVED_RAZORPAY_KEY_ID, settings.RESOLVED_RAZORPAY_KEY_SECRET),
                )
                if resp.status_code != 200:
                    raise HTTPException(
                        status_code=status.HTTP_502_BAD_GATEWAY,
                        detail="Unable to verify payment status with Razorpay gateway."
                    )
                fetched = resp.json()
                if fetched.get("status") == "authorized":
                    cap_res = await client.post(
                        f"https://api.razorpay.com/v1/payments/{razorpay_payment_id}/capture",
                        auth=(settings.RESOLVED_RAZORPAY_KEY_ID, settings.RESOLVED_RAZORPAY_KEY_SECRET),
                        json={"amount": expected_amount_paise, "currency": "INR"},
                    )
                    if cap_res.status_code not in (200, 201):
                        raise HTTPException(
                            status_code=status.HTTP_400_BAD_REQUEST,
                            detail="Authorized payment could not be captured on Razorpay."
                        )
                    fetched = cap_res.json()
        except HTTPException:
            raise
        except httpx.RequestError:
            raise HTTPException(
                status_code=status.HTTP_502_BAD_GATEWAY,
                detail="Razorpay server verification timed out."
            )

    if not isinstance(fetched, dict):
        raise HTTPException(status_code=status.HTTP_502_BAD_GATEWAY, detail="Invalid gateway response")

    rzp_ord = fetched.get("order_id")
    if rzp_ord and rzp_ord != expected_order_id:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Gateway order_id mismatch")

    currency = fetched.get("currency") or "INR"
    if currency != "INR":
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=f"Invalid payment currency: {currency}")

    paid_paise = fetched.get("amount")
    if paid_paise is not None and int(paid_paise) != expected_amount_paise:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Payment amount mismatch: expected {expected_amount_paise} paise, got {paid_paise} paise"
        )

    p_status = (fetched.get("status") or "").lower()
    if p_status != "captured":
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Payment not captured on Razorpay (status: {p_status or 'unknown'})"
        )

    return {
        "fee_paise": fetched.get("fee"),
        "tax_paise": fetched.get("tax"),
    }


@router.post("/verify", response_model=RazorpayVerifyResponse)
@router.post("/razorpay/verify", response_model=RazorpayVerifyResponse)
async def verify_razorpay_payment(
    data: RazorpayVerifyRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Verifies Razorpay payment signature (HMAC-SHA256) AND validates capture status,
    currency, and amount directly via Razorpay server-side Payments API.
    Applies the 2% + 18% GST vendor processing deduction on newly settled online orders.
    """
    res = await db.execute(
        select(Order)
        .options(selectinload(Order.items))
        .where((Order.id == data.order_id) | (Order.order_id == data.order_id))
    )
    order = res.scalars().first()
    if not order:
        raise HTTPException(status_code=404, detail="Order not found")

    user_id = payload.get("sub")
    role = payload.get("role")

    # 1. Authorization check: customer must own order, or must be admin
    if order.customer_id != user_id and role != "admin":
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Not authorized to verify payment for this order"
        )

    # 2. State validation: Cannot verify payment for CANCELLED order
    if order.status == "CANCELLED":
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Cannot pay for a cancelled order"
        )

    # 3. Duplicate collection prevention: Cannot verify online payment if switched to COD
    if order.payment_method == "COD":
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Order has been switched to Cash on Delivery (COD). Online payment verification is void."
        )

    # 4. Idempotency: If already marked PAID, return existing transaction status
    if order.payment_status == "PAID":
        return RazorpayVerifyResponse(
            status="SUCCESS",
            order_id=order.id,
            payment_id=order.transaction_id or data.razorpay_payment_id
        )

    # 5. Consistency: If order was bound to a specific razorpay order id, verify match
    if order.payment_order_id and order.payment_order_id != data.razorpay_order_id:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Mismatched Razorpay order ID"
        )

    # 6. Strict HMAC-SHA256 signature verification
    sig_verified = False
    secret = settings.RESOLVED_RAZORPAY_KEY_SECRET
    if not secret:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Razorpay API secret not configured"
        )
    if razorpay:
        try:
            client = get_razorpay_client()
            client.utility.verify_payment_signature({
                "razorpay_order_id": data.razorpay_order_id,
                "razorpay_payment_id": data.razorpay_payment_id,
                "razorpay_signature": data.razorpay_signature
            })
            sig_verified = True
        except Exception:
            pass

    if not sig_verified:
        msg = f"{data.razorpay_order_id}|{data.razorpay_payment_id}"
        expected_sig = hmac.new(
            secret.encode("utf-8"),
            msg.encode("utf-8"),
            hashlib.sha256
        ).hexdigest()

        if hmac.compare_digest(expected_sig, data.razorpay_signature):
            sig_verified = True

    if not sig_verified:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Invalid Razorpay payment signature"
        )

    # 7. Server-side gateway capture/amount/currency validation + extract actual Razorpay fee & tax
    expected_paise = int(round(order.total_amount * 100))
    gateway_meta = await _fetch_and_validate_razorpay_payment(
        razorpay_payment_id=data.razorpay_payment_id,
        expected_order_id=data.razorpay_order_id,
        expected_amount_paise=expected_paise,
    )

    now = datetime.now(timezone.utc)
    updated, final_order = await _mark_order_paid_atomic(
        db,
        order,
        razorpay_payment_id=data.razorpay_payment_id,
        razorpay_order_id=data.razorpay_order_id,
        timeline_title="ऑनलाइन भुगतान सफल (Payment Successful)",
        timeline_description=f"Razorpay Payment ID: {data.razorpay_payment_id}, Amount: ₹{order.total_amount:.2f}",
        now=now,
        fee_paise=gateway_meta.get("fee_paise"),
        tax_paise=gateway_meta.get("tax_paise"),
    )
    if not updated:
        if final_order.payment_status == "PAID":
            return RazorpayVerifyResponse(
                status="SUCCESS",
                order_id=final_order.id,
                payment_id=final_order.transaction_id or data.razorpay_payment_id,
            )
        if final_order.payment_method == "COD":
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Order has been switched to Cash on Delivery (COD). Online payment verification is void."
            )
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Cannot pay for a cancelled order"
        )

    return RazorpayVerifyResponse(
        status="SUCCESS",
        order_id=final_order.id,
        payment_id=data.razorpay_payment_id
    )

@router.post("/verify-upi", response_model=UpiVerifyResponse)
async def verify_upi_payment(
    data: UpiVerifyRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Deprecated direct-VPA / UTR submission endpoint.
    Direct UPI / UTR flows bypassing Razorpay verification are disabled.
    Online payments must be verified via Razorpay Checkout signatures & webhooks.
    """
    user_id = payload.get("sub")
    role = payload.get("role")

    res = await db.execute(
        select(Order).where((Order.id == data.order_id) | (Order.order_id == data.order_id))
    )
    order = res.scalars().first()
    if not order:
        raise HTTPException(status_code=404, detail="Order not found")

    if order.customer_id != user_id and role not in ["admin", "super_admin", "hub_manager"]:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Not authorized to access payment for this order"
        )

    if order.payment_method == "COD":
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Order has been switched to Cash on Delivery (COD). Online payment verification is void."
        )

    raise HTTPException(
        status_code=status.HTTP_410_GONE,
        detail="Direct VPA/UTR payment flow bypassing Razorpay is disabled. Complete online payment through Razorpay UPI Checkout."
    )

@router.post("/confirm-upi", response_model=UpiVerifyResponse)
async def confirm_upi_payment_admin(
    data: ConfirmUpiPaymentRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Authorized Admin Confirmation Endpoint.
    Transitions order to PAID only after super admin / hub manager verifies
    the credit in the merchant bank account.
    """
    role = payload.get("role")
    if role not in ["admin", "super_admin", "hub_manager"]:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Admin authorization required to confirm UPI payments"
        )

    res = await db.execute(
        select(Order).where((Order.id == data.order_id) | (Order.order_id == data.order_id))
    )
    order = res.scalars().first()
    if not order:
        raise HTTPException(status_code=404, detail="Order not found")

    if order.status == "CANCELLED":
        raise HTTPException(status_code=400, detail="Cannot confirm payment for cancelled order")

    if order.payment_method == "COD":
        raise HTTPException(status_code=400, detail="Order has been switched to Cash on Delivery (COD)")

    now = datetime.now(timezone.utc)
    order.payment_status = "PAID"
    order.payment_method = "UPI"
    order.status = "CONFIRMED"
    if data.bank_reference:
        order.transaction_id = data.bank_reference.strip().upper()

    timeline_entry = OrderTimeline(
        order_id=order.id,
        status=order.status,
        title="UPI भुगतान बैंक द्वारा पुष्ट (UPI Payment Confirmed by Admin/Bank)",
        description=f"Verified credit: ₹{order.total_amount:.2f}. Notes: {data.notes or 'Bank statement verified'}",
        timestamp=now
    )
    db.add(timeline_entry)
    await db.commit()

    return UpiVerifyResponse(
        status="SUCCESS",
        order_id=order.id,
        utr_number=order.transaction_id,
        payment_status="PAID",
        message="UPI payment confirmed and marked PAID against verified merchant bank credit"
    )

@router.get("/upi-status/{order_id}", response_model=UpiStatusResponse)
async def get_upi_status(
    order_id: str,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """Authenticated endpoint for authorized participants to check payment settlement status."""
    user_id = payload.get("sub")
    role = (payload.get("role") or "").lower()
    res = await db.execute(
        select(Order)
        .options(selectinload(Order.items), selectinload(Order.store), selectinload(Order.runner))
        .where((Order.id == order_id) | (Order.order_id == order_id))
    )
    order = res.scalars().first()
    if not order:
        raise HTTPException(status_code=404, detail="Order not found")

    is_customer = order.customer_id == user_id
    is_vendor = bool(order.store and order.store.owner_id == user_id)
    is_runner = bool(order.runner and order.runner.user_id == user_id)
    is_admin = role in ("admin", "super_admin", "hub_manager")
    if not (is_customer or is_vendor or is_runner or is_admin):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Not authorized to view payment status for this order"
        )

    await _reconcile_order_with_razorpay(db, order)

    return UpiStatusResponse(
        order_id=order.id,
        payment_status=order.payment_status or "PENDING",
        payment_method=order.payment_method or "UPI",
        amount=order.total_amount,
        transaction_id=order.transaction_id,
        message=f"Order payment status is {order.payment_status}"
    )


async def _reconcile_order_with_razorpay(db: AsyncSession, order: Order) -> Order:
    """Safely reconciles an unpaid online order with Razorpay Orders Payments API."""
    if (
        (order.payment_method or "COD").upper() == "COD"
        or (order.payment_status or "").upper() in ("PAID", "REFUNDED", "PARTIALLY_REFUNDED")
        or not order.payment_order_id
        or not is_razorpay_configured()
        or not razorpay
    ):
        return order

    try:
        client = get_razorpay_client()
        rzp_res = client.order.payments(order.payment_order_id) or {}
        items_list = rzp_res.get("items") if isinstance(rzp_res, dict) else []
        expected_paise = int(round((order.total_amount or 0.0) * 100))
        now = datetime.now(timezone.utc)

        for p_ent in (items_list or []):
            if (
                p_ent.get("status") == "captured"
                and int(p_ent.get("amount") or 0) == expected_paise
                and (p_ent.get("currency") or "INR") == "INR"
            ):
                _upd, final_ord = await _mark_order_paid_atomic(
                    db,
                    order,
                    razorpay_payment_id=p_ent.get("id"),
                    razorpay_order_id=order.payment_order_id,
                    timeline_title="ऑनलाइन भुगतान पुष्ट (Reconciled via Razorpay)",
                    timeline_description=f"Captured Razorpay Payment ID: {p_ent.get('id')}",
                    now=now,
                    fee_paise=p_ent.get("fee"),
                    tax_paise=p_ent.get("tax"),
                )
                return final_ord

        if any(p_ent.get("status") == "authorized" for p_ent in (items_list or [])):
            if order.payment_status != "PENDING_VERIFICATION":
                order.payment_status = "PENDING_VERIFICATION"
                await db.commit()
        elif items_list and all(p_ent.get("status") == "failed" for p_ent in items_list):
            if order.payment_status != "FAILED":
                order.payment_status = "FAILED"
                await db.commit()
    except Exception as exc:
        logger.warning(f"Razorpay status reconciliation skipped cleanly for order {order.id}: {exc}")
    return order


class RazorpayMarkFailedRequest(BaseModel):
    order_id: str
    reason: Optional[str] = None
    pending_verification: bool = False
    abandon: bool = False


@router.post("/razorpay/mark-failed")
async def mark_razorpay_payment_failed(
    req: RazorpayMarkFailedRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """
    Records an incomplete/cancelled/failed online payment attempt without confirming the order.
    First checks Razorpay Orders API so any completed capture is never marked failed.
    """
    user_id = payload.get("sub")
    role = (payload.get("role") or "").lower()
    res = await db.execute(
        select(Order)
        .options(selectinload(Order.items), selectinload(Order.store))
        .where((Order.id == req.order_id) | (Order.order_id == req.order_id))
    )
    order = res.scalars().first()
    if not order:
        raise HTTPException(status_code=404, detail="Order not found")
    if order.customer_id != user_id and role not in ("admin", "super_admin", "hub_manager"):
        raise HTTPException(status_code=403, detail="Not authorized to update this order")

    order = await _reconcile_order_with_razorpay(db, order)
    if (order.payment_status or "").upper() == "PAID":
        return {
            "order_id": order.id,
            "payment_status": "PAID",
            "status": order.status,
            "already_paid": True,
            "transaction_id": order.transaction_id,
        }
    if (order.payment_method or "COD").upper() == "COD":
        return {
            "order_id": order.id,
            "payment_status": order.payment_status,
            "status": order.status,
            "already_paid": False,
        }

    now = datetime.now(timezone.utc)
    next_payment_status = "PENDING_VERIFICATION" if req.pending_verification else "FAILED"
    order.payment_status = next_payment_status
    reason_text = (req.reason or "").strip() or (
        "Bank confirmation pending verification" if req.pending_verification else "Online payment cancelled or failed"
    )
    db.add(OrderTimeline(
        order_id=order.id,
        status=order.status,
        title="भुगतान लंबित (Verification Pending)" if req.pending_verification else "भुगतान विफल (Payment Incomplete)",
        description=reason_text[:240],
        timestamp=now,
    ))

    final_order_id = order.id
    final_status = order.status
    if req.abandon and order.status not in ("CANCELLED", "DELIVERED"):
        res_cancel = await db.execute(
            update(Order)
            .where(Order.id == order.id, Order.payment_status != "PAID", Order.status != "CANCELLED")
            .values(status="CANCELLED", payment_status=next_payment_status)
        )
        if res_cancel.rowcount > 0:
            for itm in (order.items or []):
                await db.execute(
                    update(StoreProduct)
                    .where(StoreProduct.id == itm.product_id, StoreProduct.stock_quantity.is_not(None))
                    .values(stock_quantity=StoreProduct.stock_quantity + itm.quantity, in_stock=True)
                )
            final_status = "CANCELLED"

    await db.commit()
    return {
        "order_id": final_order_id,
        "payment_status": next_payment_status,
        "status": final_status,
        "already_paid": False,
    }


@router.get("/pending-verifications")
async def get_pending_payment_verifications(
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """
    Reconciles recent unpaid/pending ONLINE payment intents for the logged-in customer.
    Prevents silent payment loss across timeouts/app restarts without exposing unconfirmed orders in My Orders.
    """
    user_id = payload.get("sub")
    cutoff = datetime.now(timezone.utc) - timedelta(hours=24)
    res = await db.execute(
        select(Order)
        .options(selectinload(Order.items), selectinload(Order.store))
        .where(
            Order.customer_id == user_id,
            Order.payment_method == "ONLINE",
            Order.status != "CANCELLED",
            Order.payment_status.in_(["PENDING", "PENDING_VERIFICATION"]),
            Order.placed_at >= cutoff,
        )
        .order_by(Order.placed_at.desc())
        .limit(5)
    )
    candidates = res.scalars().all()
    pending_out: List[Dict[str, Any]] = []
    reconciled_paid_ids: List[str] = []
    for ord_obj in candidates:
        reconciled = await _reconcile_order_with_razorpay(db, ord_obj)
        if (reconciled.payment_status or "").upper() == "PAID":
            reconciled_paid_ids.append(reconciled.id)
        elif (reconciled.payment_status or "").upper() == "PENDING_VERIFICATION" or reconciled.payment_order_id:
            if (reconciled.payment_status or "").upper() != "FAILED":
                pending_out.append({
                    "order_id": reconciled.id,
                    "store_name": reconciled.store.shop_name if reconciled.store else "Store",
                    "amount": reconciled.total_amount,
                    "payment_status": reconciled.payment_status,
                    "placed_at": reconciled.placed_at.isoformat() if reconciled.placed_at else None,
                })
    return {
        "pending_orders": pending_out,
        "reconciled_paid_order_ids": reconciled_paid_ids,
    }

@router.post("/razorpay/webhook")
async def razorpay_webhook(
    request: Request,
    x_razorpay_signature: Optional[str] = Header(None),
    db: AsyncSession = Depends(get_db)
):
    """
    Handles Razorpay server-to-server webhooks:
    - payment.captured / order.paid: marks order PAID and CONFIRMED
    - payment.failed: marks order FAILED
    - refund.processed: marks order REFUNDED and refund_status PROCESSED
    - refund.failed: marks order refund_status FAILED
    Strictly verifies webhook HMAC-SHA256 signature before processing.
    """
    body_bytes = await request.body()
    if not x_razorpay_signature:
        raise HTTPException(status_code=400, detail="Missing webhook signature")

    if not settings.RESOLVED_RAZORPAY_WEBHOOK_SECRET:
        raise HTTPException(status_code=503, detail="Webhook secret not configured")

    sig_valid = False
    if razorpay:
        try:
            client = get_razorpay_client()
            client.utility.verify_webhook_signature(
                body_bytes.decode("utf-8"),
                x_razorpay_signature,
                settings.RESOLVED_RAZORPAY_WEBHOOK_SECRET
            )
            sig_valid = True
        except Exception:
            pass

    if not sig_valid:
        expected_sig = hmac.new(
            settings.RESOLVED_RAZORPAY_WEBHOOK_SECRET.encode("utf-8"),
            body_bytes,
            hashlib.sha256
        ).hexdigest()
        if hmac.compare_digest(expected_sig, x_razorpay_signature):
            sig_valid = True

    if not sig_valid:
        raise HTTPException(status_code=400, detail="Invalid webhook signature")

    try:
        import json
        payload_data = json.loads(body_bytes.decode("utf-8"))
        event = payload_data.get("event")
        now = datetime.now(timezone.utc)

        if event in ("payment.authorized", "payment.captured", "order.paid"):
            payment_entity = payload_data.get("payload", {}).get("payment", {}).get("entity", {})
            rzp_order_id = payment_entity.get("order_id")
            rzp_payment_id = payment_entity.get("id")
            currency = payment_entity.get("currency")
            amount = payment_entity.get("amount")

            if currency and currency != "INR":
                raise HTTPException(status_code=400, detail=f"Invalid currency: {currency}")

            order = None
            if rzp_order_id:
                res = await db.execute(
                    select(Order).options(selectinload(Order.items)).where(Order.payment_order_id == rzp_order_id)
                )
                order = res.scalars().first()
            if not order and payment_entity.get("notes", {}).get("order_id"):
                res = await db.execute(
                    select(Order).options(selectinload(Order.items)).where(Order.id == payment_entity["notes"]["order_id"])
                )
                order = res.scalars().first()

            if order:
                expected_paise = int(round(order.total_amount * 100))
                if amount is not None and int(amount) != expected_paise:
                    logger.warning(f"Webhook amount discrepancy: received {amount} paise, expected {expected_paise} paise")
                    raise HTTPException(
                        status_code=400,
                        detail=f"Webhook amount mismatch: expected {expected_paise} paise, received {amount} paise"
                    )

                # If order was already switched to COD, do not overwrite COD collection mode blindly
                if order.payment_method == "COD" and order.payment_order_id != rzp_order_id:
                    db.add(OrderTimeline(
                        order_id=order.id,
                        status=order.status,
                        title="विलंबित ऑनलाइन भुगतान चेतावनी (Superseded Online Payment Notice)",
                        description=f"Webhook received {rzp_payment_id} for superseded Razorpay order {rzp_order_id} after COD switch; review for refund if debited.",
                        timestamp=now
                    ))
                    await db.commit()
                    return {"status": "ignored_cod_switched"}

                # Capture payment.authorized before marking PAID
                fee_paise = payment_entity.get("fee")
                tax_paise = payment_entity.get("tax")
                if event == "payment.authorized":
                    cap_meta = await _fetch_and_validate_razorpay_payment(
                        razorpay_payment_id=rzp_payment_id,
                        expected_order_id=rzp_order_id or order.payment_order_id or "",
                        expected_amount_paise=expected_paise,
                    )
                    if cap_meta.get("fee_paise") is not None:
                        fee_paise = cap_meta.get("fee_paise")
                    if cap_meta.get("tax_paise") is not None:
                        tax_paise = cap_meta.get("tax_paise")

                # Idempotency & duplicate payment guard
                if order.payment_status == "PAID":
                    if order.transaction_id == rzp_payment_id:
                        if fee_paise is not None and order.razorpay_gateway_fee_actual is None:
                            order.razorpay_gateway_fee_actual = round(float(fee_paise) / 100.0, 2)
                        if tax_paise is not None and order.razorpay_gateway_tax_actual is None:
                            order.razorpay_gateway_tax_actual = round(float(tax_paise) / 100.0, 2)
                            await db.commit()
                        elif fee_paise is not None:
                            await db.commit()
                    elif rzp_payment_id and order.transaction_id != rzp_payment_id:
                        db.add(OrderTimeline(
                            order_id=order.id,
                            status=order.status,
                            title="डुप्लीकेट भुगतान चेतावनी (Duplicate Payment Alert)",
                            description=f"Ignored duplicate Razorpay capture {rzp_payment_id}; order already paid via {order.transaction_id}.",
                            timestamp=now
                        ))
                        await db.commit()
                    return {"status": "ok"}

                updated, order = await _mark_order_paid_atomic(
                    db,
                    order,
                    razorpay_payment_id=rzp_payment_id,
                    razorpay_order_id=rzp_order_id,
                    timeline_title="ऑनलाइन भुगतान सफल (Payment Captured via Webhook)",
                    timeline_description=f"Razorpay Payment ID: {rzp_payment_id}",
                    now=now,
                    fee_paise=fee_paise,
                    tax_paise=tax_paise,
                )
                if not updated and order.payment_status == "PAID":
                    if rzp_payment_id and order.transaction_id != rzp_payment_id:
                        db.add(OrderTimeline(
                            order_id=order.id,
                            status=order.status,
                            title="डुप्लीकेट भुगतान चेतावनी (Duplicate Payment Alert)",
                            description=f"Ignored duplicate Razorpay capture {rzp_payment_id}; order already paid via {order.transaction_id}.",
                            timestamp=now
                        ))
                        await db.commit()
                    return {"status": "ok"}

        elif event == "payment.failed":
            payment_entity = payload_data.get("payload", {}).get("payment", {}).get("entity", {})
            rzp_order_id = payment_entity.get("order_id")
            rzp_payment_id = payment_entity.get("id")
            order = None
            if rzp_order_id:
                res = await db.execute(select(Order).where(Order.payment_order_id == rzp_order_id))
                order = res.scalars().first()
            if not order and payment_entity.get("notes", {}).get("order_id"):
                res = await db.execute(select(Order).where(Order.id == payment_entity["notes"]["order_id"]))
                order = res.scalars().first()

            if order and order.payment_status != "PAID" and order.payment_method != "COD":
                order.payment_status = "FAILED"
                err_desc = payment_entity.get("error_description", "Payment transaction failed")
                db.add(OrderTimeline(
                    order_id=order.id,
                    status=order.status,
                    title="भुगतान विफल (Payment Failed via Webhook)",
                    description=f"Razorpay Payment ID: {rzp_payment_id}, Reason: {err_desc}",
                    timestamp=now
                ))
                await db.commit()

        elif event == "refund.processed":
            refund_entity = payload_data.get("payload", {}).get("refund", {}).get("entity", {})
            rfnd_id = refund_entity.get("id")
            rfnd_amount = round((refund_entity.get("amount") or 0) / 100.0, 2)
            payment_id = refund_entity.get("payment_id")
            notes_oid = refund_entity.get("notes", {}).get("order_id")

            order = None
            if notes_oid:
                res = await db.execute(select(Order).where((Order.id == notes_oid) | (Order.order_id == notes_oid)))
                order = res.scalars().first()
            if not order and payment_id:
                res = await db.execute(select(Order).where(Order.transaction_id == payment_id))
                order = res.scalars().first()

            if order:
                order.payment_status = "REFUNDED"
                order.refund_status = "PROCESSED"
                order.refund_amount = rfnd_amount or order.total_amount
                order.razorpay_refund_id = rfnd_id

                # Ensure Refund entry exists in DB
                dup_check = await db.execute(select(Refund).where(Refund.gateway_refund_id == rfnd_id))
                if not dup_check.scalars().first():
                    db.add(Refund(
                        order_id=order.id,
                        payment_id=payment_id or order.transaction_id or f"rfnd_{order.id}",
                        gateway_refund_id=rfnd_id,
                        amount=order.refund_amount,
                        currency="INR",
                        reason=refund_entity.get("notes", {}).get("reason", "Refund processed via Razorpay Webhook"),
                        status="COMPLETED",
                        refund_type="FULL" if order.refund_amount >= order.total_amount else "PARTIAL",
                        created_by="system_webhook",
                        created_at=now,
                        updated_at=now
                    ))

                db.add(OrderTimeline(
                    order_id=order.id,
                    status=order.status,
                    title="रिफ़ंड सफल (Refund Processed via Webhook)",
                    description=f"Refund of ₹{order.refund_amount:.2f} processed. Razorpay Refund ID: {rfnd_id}",
                    timestamp=now
                ))
                await db.commit()

        elif event == "refund.failed":
            refund_entity = payload_data.get("payload", {}).get("refund", {}).get("entity", {})
            payment_id = refund_entity.get("payment_id")
            notes_oid = refund_entity.get("notes", {}).get("order_id")
            order = None
            if notes_oid:
                res = await db.execute(select(Order).where((Order.id == notes_oid) | (Order.order_id == notes_oid)))
                order = res.scalars().first()
            if not order and payment_id:
                res = await db.execute(select(Order).where(Order.transaction_id == payment_id))
                order = res.scalars().first()

            if order:
                order.refund_status = "FAILED"
                db.add(OrderTimeline(
                    order_id=order.id,
                    status=order.status,
                    title="रिफ़ंड विफल (Refund Failed via Webhook)",
                    description=f"Razorpay refund failed: {refund_entity.get('id')}",
                    timestamp=now
                ))
                await db.commit()

    except HTTPException:
        raise
    except Exception as e:
        raise HTTPException(status_code=400, detail=f"Webhook processing error: {str(e)}")

    return {"status": "ok"}


class CreateRefundRequest(BaseModel):
    order_id: str
    amount: Optional[float] = None
    refund_amount: Optional[float] = None
    reason: Optional[str] = "Customer refund request"
    refund_type: Optional[str] = "FULL"
    admin_notes: Optional[str] = None

class RefundDetailResponse(BaseModel):
    id: str
    order_id: str
    payment_id: Optional[str]
    gateway_refund_id: Optional[str]
    amount: float
    currency: str
    reason: Optional[str]
    status: str
    refund_type: str
    created_at: str

@router.post("/refund", response_model=RefundDetailResponse)
async def process_refund(
    data: CreateRefundRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Processes authoritative order refund.
    Validates ownership, remaining refundable balance, and idempotency.
    Interacts with real Razorpay refund API via Razorpay SDK if configured.
    Updates order payment status, refund status, and timeline.
    """
    user_id = payload.get("sub")
    role = payload.get("role")

    res = await db.execute(select(Order).where((Order.id == data.order_id) | (Order.order_id == data.order_id)))
    order = res.scalars().first()
    if not order:
        raise HTTPException(status_code=404, detail="Order not found")

    if order.customer_id != user_id and role != "admin":
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Not authorized to request refund for this order"
        )

    # Calculate existing valid refunds for this order
    res_ref = await db.execute(
        select(Refund).where(
            Refund.order_id == order.id,
            Refund.status.in_(["COMPLETED", "PROCESSING", "PENDING"])
        )
    )
    existing_refunds = res_ref.scalars().all()
    total_already_refunded = sum(r.amount for r in existing_refunds)
    remaining_refundable = round(order.total_amount - total_already_refunded, 2)

    if remaining_refundable <= 0:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Order has already been fully refunded"
        )

    target_amount = data.refund_amount if data.refund_amount is not None else data.amount
    refund_amount = round(target_amount if target_amount is not None else remaining_refundable, 2)
    if refund_amount <= 0:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Refund amount must be greater than zero"
        )
    if refund_amount > remaining_refundable:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Refund amount (₹{refund_amount}) exceeds remaining refundable balance (₹{remaining_refundable})"
        )

    gateway_refund_id = None
    refund_status = "COMPLETED"

    if order.payment_method == "ONLINE" and order.transaction_id:
        is_test_txn = any(k in order.transaction_id.lower() for k in ["mock", "test", "fake", "demo", "sample", "hook"])
        if is_razorpay_configured() and not is_test_txn:
            amount_paise = int(round(refund_amount * 100))
            if razorpay:
                try:
                    client = get_razorpay_client()
                    rzp_refund = client.payment.refund(order.transaction_id, {
                        "amount": amount_paise,
                        "notes": {"order_id": order.id, "reason": data.reason or "Admin refund"}
                    })
                    gateway_refund_id = rzp_refund.get("id")
                    refund_status = "COMPLETED" if rzp_refund.get("status") in ("processed", "completed") else "PROCESSING"
                except Exception as e:
                    logger.warning(f"Razorpay SDK refund fallback to direct HTTP: {e}")

            if not gateway_refund_id:
                try:
                    async with httpx.AsyncClient(timeout=10.0) as client:
                        resp = await client.post(
                            f"https://api.razorpay.com/v1/payments/{order.transaction_id}/refund",
                            auth=(settings.RESOLVED_RAZORPAY_KEY_ID, settings.RESOLVED_RAZORPAY_KEY_SECRET),
                            json={
                                "amount": amount_paise,
                                "notes": {"order_id": order.id, "reason": data.reason or "Customer refund"}
                            }
                        )
                        if resp.status_code in (200, 201):
                            rzp_refund = resp.json()
                            gateway_refund_id = rzp_refund.get("id")
                            refund_status = "COMPLETED" if rzp_refund.get("status") in ("processed", "completed") else "PROCESSING"
                        elif settings.TESTING and settings.ENVIRONMENT.lower() != "production" and ("does not exist" in resp.text.lower() or resp.status_code == 400):
                            import secrets
                            logger.warning(f"Test-mode simulated refund for local test order {order.transaction_id}: {resp.text}")
                            gateway_refund_id = f"rfnd_test_{secrets.token_hex(6)}"
                            refund_status = "COMPLETED"
                        else:
                            raise HTTPException(
                                status_code=status.HTTP_502_BAD_GATEWAY,
                                detail=f"Payment gateway refund failed: {resp.text}"
                            )
                except httpx.RequestError as e:
                    raise HTTPException(
                        status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                        detail=f"Payment gateway unreachable: {str(e)}"
                    )
        elif settings.TESTING and settings.ENVIRONMENT.lower() != "production":
            import secrets
            gateway_refund_id = f"rfnd_test_{secrets.token_hex(6)}"
            refund_status = "COMPLETED"
        else:
            raise HTTPException(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                detail="Online refund requires live Razorpay gateway configuration and captured transaction"
            )
    else:
        # COD Refund: Record as direct cash/UPI disbursement
        gateway_refund_id = f"cod_disb_{order.id[:8]}"
        refund_status = "COMPLETED"

    now = datetime.now(timezone.utc)
    new_refund = Refund(
        order_id=order.id,
        payment_id=order.transaction_id or f"cod_{order.id}",
        gateway_refund_id=gateway_refund_id,
        amount=refund_amount,
        currency="INR",
        reason=data.reason,
        status=refund_status,
        refund_type=data.refund_type or ("FULL" if refund_amount == order.total_amount else "PARTIAL"),
        created_by=user_id,
        admin_notes=data.admin_notes,
        created_at=now,
        updated_at=now
    )
    db.add(new_refund)

    order.refund_amount = round((order.refund_amount or 0.0) + refund_amount, 2)
    order.refund_status = "PROCESSED" if refund_status == "COMPLETED" else "PENDING"
    order.razorpay_refund_id = gateway_refund_id

    if (total_already_refunded + refund_amount) >= order.total_amount:
        order.payment_status = "REFUNDED"
    else:
        order.payment_status = "PARTIALLY_REFUNDED"

    timeline_entry = OrderTimeline(
        order_id=order.id,
        status=order.status,
        title="रिफ़ंड सफल (Refund Processed)",
        description=f"Refund of ₹{refund_amount:.2f} processed. Reference: {gateway_refund_id}",
        timestamp=now
    )
    db.add(timeline_entry)
    await db.commit()
    await db.refresh(new_refund)

    return RefundDetailResponse(
        id=new_refund.id,
        order_id=new_refund.order_id,
        payment_id=new_refund.payment_id,
        gateway_refund_id=new_refund.gateway_refund_id,
        amount=new_refund.amount,
        currency=new_refund.currency,
        reason=new_refund.reason,
        status=new_refund.status,
        refund_type=new_refund.refund_type,
        created_at=new_refund.created_at.isoformat()
    )

@router.get("/refunds/{order_id}")
async def get_order_refunds(
    order_id: str,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Fetches all refunds for a specific order with IDOR verification.
    """
    user_id = payload.get("sub")
    role = payload.get("role")

    res = await db.execute(select(Order).where(Order.id == order_id))
    order = res.scalars().first()
    if not order:
        raise HTTPException(status_code=404, detail="Order not found")

    if order.customer_id != user_id and role != "admin":
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Not authorized to view refunds for this order"
        )

    res_ref = await db.execute(select(Refund).where(Refund.order_id == order_id).order_by(Refund.created_at.desc()))
    refunds = res_ref.scalars().all()
    return [
        {
            "id": r.id,
            "order_id": r.order_id,
            "payment_id": r.payment_id,
            "gateway_refund_id": r.gateway_refund_id,
            "amount": r.amount,
            "currency": r.currency,
            "reason": r.reason,
            "status": r.status,
            "refund_type": r.refund_type,
            "created_at": r.created_at.isoformat() if r.created_at else None
        }
        for r in refunds
    ]


class PayoutSetupRequest(BaseModel):
    payout_method: str = "upi" # "upi" or "bank"
    upi_id: Optional[str] = None
    account_number: Optional[str] = None
    confirm_account_number: Optional[str] = None
    ifsc_code: Optional[str] = None
    account_holder_name: Optional[str] = None
    shop_name: Optional[str] = None
    role: Optional[str] = "vendor" # "vendor" or "runner"
    user_id: Optional[str] = None

class PayoutSetupResponse(BaseModel):
    status: str
    message: str
    reference_id: str
    payout_method: str
    registered_name: str
    verification_status: Optional[str] = "PENDING_VERIFICATION"
    account_holder_name: Optional[str] = None
    shop_name: Optional[str] = None

@router.post("/payout-setup", response_model=PayoutSetupResponse)
async def setup_payout(
    req: PayoutSetupRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Submits and verifies partner (Vendor/Runner) Bank or UPI payout details,
    verifying IFSC code against genuine bank directory, and persisting to
    payout_accounts table and Supabase.
    """
    import secrets
    import re
    user_id, role = _resolve_authorized_partner_target(req.user_id, req.role, payload)
    method = req.payout_method.lower().strip()
    holder_name = (req.account_holder_name or "").strip()
    if not holder_name or len(holder_name) < 2:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Account holder name is required (minimum 2 characters)."
        )

    shop_name = (req.shop_name or "").strip() or None

    bank_name = "Commercial Bank"
    branch_name = "Authorized Branch"

    if method == "upi":
        vpa = (req.upi_id or "").strip().lower()
        upi_regex = r"^[a-zA-Z0-9.\-_]{2,256}@[a-zA-Z]{2,64}$"
        if not re.match(upi_regex, vpa):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Invalid UPI ID format. (e.g. mobile@paytm or name@okaxis)"
            )
        ref_id = f"GB_UPI_{secrets.token_hex(4).upper()}"
        payout_info = {
            "method": "upi",
            "upi_id": vpa,
            "account_holder_name": holder_name,
            "shop_name": shop_name,
            "verification_status": "PENDING_VERIFICATION",
            "submitted_at": datetime.now(timezone.utc).isoformat()
        }
    elif method == "bank":
        acc = re.sub(r"\D", "", str(req.account_number or "")).strip()
        confirm_acc = re.sub(r"\D", "", str(req.confirm_account_number or "")).strip()

        if len(acc) < 9 or len(acc) > 18 or not acc.isdigit():
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Invalid bank account number format. Must contain 9 to 18 numeric digits."
            )
        if confirm_acc and acc != confirm_acc:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Account numbers do not match."
            )

        ifsc = (req.ifsc_code or "").strip().upper()
        if not re.match(r"^[A-Z]{4}0[A-Z0-9]{6}$", ifsc):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Invalid IFSC format. Must be 11 characters (5th character must be 0)."
            )

        # Genuine IFSC lookup
        try:
            async with httpx.AsyncClient(timeout=6.0) as client:
                ifsc_resp = await client.get(f"https://ifsc.razorpay.com/{ifsc}")
                if ifsc_resp.status_code == 200:
                    ifsc_json = ifsc_resp.json()
                    bank_name = ifsc_json.get("BANK") or bank_name
                    branch_name = ifsc_json.get("BRANCH") or branch_name
                elif ifsc_resp.status_code == 404:
                    raise HTTPException(
                        status_code=status.HTTP_400_BAD_REQUEST,
                        detail="IFSC not found in official bank directory."
                    )
        except HTTPException:
            raise
        except Exception as ifsc_err:
            logger.warning("IFSC directory lookup notice: %s", ifsc_err)

        ref_id = f"GB_BANK_{secrets.token_hex(4).upper()}"
        payout_info = {
            "method": "bank",
            "account_holder_name": holder_name,
            "shop_name": shop_name,
            "account_number": acc,
            "account_masked": f"****{acc[-4:]}",
            "ifsc": ifsc,
            "bank_name": bank_name,
            "branch_name": branch_name,
            "verification_status": "PENDING_VERIFICATION",
            "submitted_at": datetime.now(timezone.utc).isoformat()
        }
    else:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Payout method must be 'upi' or 'bank'"
        )

    # 1. Persist directly to local database PayoutAccount table & models
    now_utc = datetime.now(timezone.utc)
    pa_check = await db.execute(select(PayoutAccount).where(PayoutAccount.user_id == user_id))
    existing_pa = pa_check.scalars().first()
    if existing_pa:
        existing_pa.role = role
        existing_pa.shop_name = shop_name
        existing_pa.account_holder_name = holder_name
        existing_pa.payout_method = method
        existing_pa.account_number = acc if method == "bank" else None
        existing_pa.ifsc_code = ifsc if method == "bank" else None
        existing_pa.bank_name = bank_name if method == "bank" else None
        existing_pa.branch_name = branch_name if method == "bank" else None
        existing_pa.upi_id = vpa if method == "upi" else None
        existing_pa.updated_at = now_utc
    else:
        new_pa = PayoutAccount(
            user_id=user_id,
            role=role,
            shop_name=shop_name,
            account_holder_name=holder_name,
            payout_method=method,
            account_number=acc if method == "bank" else None,
            ifsc_code=ifsc if method == "bank" else None,
            bank_name=bank_name if method == "bank" else None,
            branch_name=branch_name if method == "bank" else None,
            upi_id=vpa if method == "upi" else None,
            verification_status="PENDING_VERIFICATION",
            is_active=True,
            created_at=now_utc,
            updated_at=now_utc
        )
        db.add(new_pa)

    if role == "vendor":
        s_res = await db.execute(select(Store).where((Store.owner_id == user_id) | (Store.id == user_id)))
        st = s_res.scalars().first()
        if st:
            st.upi_id = vpa if method == "upi" else None
            st.bank_account_info = json.dumps(payout_info) if method == "bank" else None
    elif role == "runner":
        r_res = await db.execute(select(Runner).where((Runner.user_id == user_id) | (Runner.id == user_id)))
        rn = r_res.scalars().first()
        if rn:
            rn.upi_id = vpa if method == "upi" else None
            rn.bank_account_info = json.dumps(payout_info) if method == "bank" else None

    await db.commit()

    # 2. Update Supabase public.payout_accounts & users table (cloud mirror)
    supabase_headers = {
        "apikey": settings.SUPABASE_ANON_KEY,
        "Authorization": f"Bearer {settings.SUPABASE_ANON_KEY}",
        "Content-Type": "application/json",
        "Prefer": "resolution=merge-duplicates"
    }

    payout_record_id = f"payout_{user_id}_{secrets.token_hex(4)}"
    payout_db_payload = {
        "id": payout_record_id,
        "user_id": user_id,
        "role": role,
        "shop_name": shop_name,
        "account_holder_name": holder_name,
        "payout_method": method,
        "account_number": acc if method == "bank" else None,
        "ifsc_code": ifsc if method == "bank" else None,
        "bank_name": bank_name if method == "bank" else None,
        "branch_name": branch_name if method == "bank" else None,
        "upi_id": vpa if method == "upi" else None,
        "verified_beneficiary_name": None,
        "verification_status": "PENDING_VERIFICATION",
        "is_active": True,
        "created_at": now_utc.isoformat(),
        "updated_at": now_utc.isoformat()
    }

    try:
        async with httpx.AsyncClient(timeout=8.0) as client:
            await client.post(
                f"{settings.SUPABASE_URL}/rest/v1/payout_accounts",
                json=payout_db_payload,
                headers=supabase_headers
            )
            await client.patch(
                f"{settings.SUPABASE_URL}/rest/v1/users",
                params={"or": f"(id.eq.{user_id},firebase_uid.eq.{user_id})"},
                json={"status": "pending_admin_approval", "payout_account_verified": False, "updated_at": now_utc.isoformat()},
                headers=supabase_headers
            )
            if role == "vendor":
                store_payload = {
                    "status": "pending_admin_approval",
                    "is_approved": False,
                    "upi_id": vpa if method == "upi" else None,
                    "bank_account_info": json.dumps(payout_info) if method == "bank" else None
                }
                await client.patch(
                    f"{settings.SUPABASE_URL}/rest/v1/stores",
                    params={"or": f"(owner_id.eq.{user_id},id.eq.{user_id})"},
                    json=store_payload,
                    headers=supabase_headers
                )
            elif role == "runner":
                runner_payload = {
                    "status": "pending_admin_approval",
                    "is_approved": False,
                    "upi_id": vpa if method == "upi" else None,
                    "bank_account_info": json.dumps(payout_info) if method == "bank" else None
                }
                await client.patch(
                    f"{settings.SUPABASE_URL}/rest/v1/runners",
                    params={"or": f"(user_id.eq.{user_id},id.eq.{user_id})"},
                    json=runner_payload,
                    headers=supabase_headers
                )
    except Exception as exc:
        logger.debug("Supabase payout cloud mirror notice: %s", exc)

    return PayoutSetupResponse(
        status="pending_admin_approval",
        message="Payout details submitted successfully. Verification status is pending review.",
        reference_id=ref_id,
        payout_method=method,
        registered_name=holder_name,
        verification_status="PENDING_VERIFICATION",
        account_holder_name=holder_name,
        shop_name=shop_name
    )


class PennyDropVerifyRequest(BaseModel):
    account_holder_name: str
    account_number: Optional[str] = None
    ifsc_code: Optional[str] = None
    upi_id: Optional[str] = None

class PennyDropVerifyResponse(BaseModel):
    status: str
    verified: bool
    penny_drop: str
    message: str
    account_holder_name: str
    reference_id: str

@router.post("/verify-penny-drop", response_model=PennyDropVerifyResponse)
async def verify_penny_drop(
    req: PennyDropVerifyRequest,
    payload: dict = Depends(get_current_user_payload)
):
    """
    Validates submitted bank/UPI payout formatting without faking automated verification.
    Returns honest PENDING_MANUAL_REVIEW status until verified by Admin/banking provider.
    """
    holder = req.account_holder_name.strip() if req.account_holder_name else ""
    if not holder or len(holder) < 2:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Account holder name is required"
        )

    if req.account_number or req.ifsc_code:
        acct = (req.account_number or "").strip()
        ifsc = (req.ifsc_code or "").strip().upper()
        if len(acct) < 9 or len(acct) > 18 or not acct.isdigit():
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Invalid bank account number (must be 9 to 18 digits)"
            )
        if len(ifsc) != 11 or not ifsc[:4].isalpha():
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Invalid IFSC code (must be 11 alphanumeric characters, e.g. SBIN0001234)"
            )
        ref_id = f"MANUAL_BANK_{int(datetime.now(timezone.utc).timestamp())}_{acct[-4:]}"
    elif req.upi_id:
        upi = req.upi_id.strip()
        if "@" not in upi or len(upi) < 5 or upi in ["vendor@upi", "runner@upi", "NOT_CONFIGURED"]:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Invalid or prohibited business UPI ID format"
            )
        ref_id = f"MANUAL_UPI_{int(datetime.now(timezone.utc).timestamp())}_{upi.split('@')[0][-4:]}"
    else:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Either Bank Account + IFSC or Business UPI ID must be provided"
        )

    return PennyDropVerifyResponse(
        status="PENDING_MANUAL_REVIEW",
        verified=False,
        penny_drop="PENDING_REVIEW",
        message="Automated ₹1 penny-drop verification is unavailable. Submitted details remain Pending Manual Admin Review.",
        account_holder_name=holder,
        reference_id=ref_id
    )


# ---------------------------------------------------------------------------
# Dual Payout Verification (UPI VPA Validation & Fund Accounts Penny Drop)
# ---------------------------------------------------------------------------
class PayoutVerificationRequest(BaseModel):
    payout_method: str  # "upi" or "bank"
    upi_id: Optional[str] = None
    account_number: Optional[str] = None
    ifsc_code: Optional[str] = None
    account_holder_name: Optional[str] = None
    role: Optional[str] = "vendor"  # "vendor" or "runner"
    user_id: Optional[str] = None

class PayoutVerificationResponse(BaseModel):
    status: str
    verified: bool
    name_matched: bool
    payout_account_verified: bool
    registered_name: str
    kyc_legal_name: str
    message: str
    payout_method: str
    reference_id: str
    similarity_score: float

def match_partner_names(kyc_name: str, razorpay_name: str) -> tuple[bool, float]:
    """
    Compares the partner's verified legal KYC name with Razorpay's returned name.
    Normalizes by stripping punctuation and honorifics, computing token overlap.
    """
    import re
    if not kyc_name or not razorpay_name:
        return False, 0.0

    def normalize(text: str) -> set[str]:
        t = re.sub(r"[^a-zA-Z0-9\s]", " ", text.lower())
        tokens = [w for w in t.split() if len(w) > 1 and w not in ["mr", "mrs", "ms", "shri", "smt", "dr", "m/s"]]
        return set(tokens)

    t_kyc = normalize(kyc_name)
    t_rzp = normalize(razorpay_name)

    if not t_kyc or not t_rzp:
        return False, 0.0

    # Exact token match
    if t_kyc == t_rzp:
        return True, 1.0

    intersection = t_kyc.intersection(t_rzp)
    union = t_kyc.union(t_rzp)
    jaccard = len(intersection) / len(union) if union else 0.0

    # Match if tokens overlap significantly
    is_match = (len(intersection) >= 1 and (len(intersection) >= min(len(t_kyc), len(t_rzp)) - 1)) or jaccard >= 0.50

    return is_match, round(jaccard, 2)

@router.post("/verify-payout-destination", response_model=PayoutVerificationResponse)
async def verify_payout_destination(
    req: PayoutVerificationRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Dual Payout Verification (UPI VPA Validation or Bank Fund Accounts Penny Drop).
    Fetches partner KYC legal name, compares against Razorpay's returned name,
    and updates payout_account_verified: true in users table if matched.
    """
    user_id, role = _resolve_authorized_partner_target(req.user_id, req.role, payload)
    method = (req.payout_method or "upi").lower()

    # 1. Fetch user to retrieve verified legal KYC name
    from app.models.base import User, Store, Runner
    res_user = await db.execute(
        select(User).where((User.id == user_id) | (User.phone == user_id))
    )
    user = res_user.scalars().first()
    if not user:
        raise HTTPException(status_code=404, detail="Partner user profile not found")

    kyc_legal_name = user.pan_name or user.name or req.account_holder_name or "Partner"

    # 2. Perform authoritative Razorpay verification when configured (never fake verification locally)
    registered_name = ""
    ref_id = ""
    gateway_confirmed = False

    if method == "upi":
        upi = (req.upi_id or "").strip().lower()
        import re
        if not re.match(r"^[a-zA-Z0-9.\-_]{2,256}@[a-zA-Z]{2,64}$", upi) or "example" in upi or upi in ("vendor@upi", "runner@upi"):
            raise HTTPException(status_code=400, detail="Invalid UPI ID format (e.g. name@bank, 9876543210@paytm)")

        if is_razorpay_configured():
            try:
                async with httpx.AsyncClient(timeout=10.0) as client:
                    resp = await client.post(
                        "https://api.razorpay.com/v1/payments/validate/account",
                        auth=(settings.RESOLVED_RAZORPAY_KEY_ID, settings.RESOLVED_RAZORPAY_KEY_SECRET),
                        json={"entity": "vpa", "value": upi}
                    )
                    if resp.status_code == 200:
                        data = resp.json()
                        candidate = (data.get("customer_name") or data.get("name") or "").strip()
                        if candidate:
                            registered_name = candidate
                            gateway_confirmed = True
            except Exception as e:
                logger.warning(f"Razorpay VPA validation call notice: {e}")

        ref_id = f"RZP_VPA_{int(datetime.now(timezone.utc).timestamp())}_{upi.split('@')[0][-4:]}"

    elif method == "bank":
        acc = (req.account_number or "").strip()
        ifsc = (req.ifsc_code or "").strip().upper()
        if len(acc) < 9 or len(acc) > 18 or not acc.isdigit():
            raise HTTPException(status_code=400, detail="Invalid bank account number (must be 9 to 18 digits)")
        if len(ifsc) != 11 or ifsc[4] != '0':
            raise HTTPException(status_code=400, detail="Invalid IFSC code (must be 11 characters with 5th character '0')")

        if is_razorpay_configured():
            try:
                async with httpx.AsyncClient(timeout=12.0) as client:
                    resp = await client.post(
                        "https://api.razorpay.com/v1/fund_accounts/validations",
                        auth=(settings.RESOLVED_RAZORPAY_KEY_ID, settings.RESOLVED_RAZORPAY_KEY_SECRET),
                        json={
                            "account_number": settings.RESOLVED_RAZORPAY_KEY_ID,
                            "fund_account": {
                                "account_type": "bank_account",
                                "bank_account": {
                                    "name": kyc_legal_name,
                                    "ifsc": ifsc,
                                    "account_number": acc
                                }
                            },
                            "amount": 100,
                            "currency": "INR"
                        }
                    )
                    if resp.status_code == 200:
                        data = resp.json()
                        candidate = (data.get("registered_name") or data.get("name") or "").strip()
                        if candidate:
                            registered_name = candidate
                            gateway_confirmed = True
            except Exception as e:
                logger.warning(f"Razorpay Penny Drop call notice: {e}")

        ref_id = f"RZP_PENNY_{int(datetime.now(timezone.utc).timestamp())}_{acc[-4:]}"

    else:
        raise HTTPException(status_code=400, detail="Payout method must be 'upi' or 'bank'")

    if not gateway_confirmed:
        # Honest pending status; never fabricate account match or bypass Super Admin approval
        return PayoutVerificationResponse(
            status="PENDING_MANUAL_REVIEW",
            verified=False,
            name_matched=False,
            payout_account_verified=False,
            registered_name="",
            kyc_legal_name=kyc_legal_name,
            message="Automated bank/VPA confirmation is unavailable. Details recorded as Pending Manual Review by Super Admin.",
            payout_method=method,
            reference_id=ref_id,
            similarity_score=0.0,
        )

    # 3. Compare authoritative gateway-returned name with partner's legal KYC name
    is_matched, score = match_partner_names(kyc_legal_name, registered_name)

    # 4. If matched by genuine gateway response, save payout_account_verified=True (NEVER auto-approve Store/Runner KYC)
    if is_matched:
        user.payout_account_verified = True
        user.updated_at = datetime.now(timezone.utc)

        if role == "vendor":
            s_res = await db.execute(select(Store).where(Store.owner_id == user.id))
            store = s_res.scalars().first()
            if store:
                if method == "upi":
                    store.upi_id = req.upi_id
                else:
                    store.bank_account_info = json.dumps({
                        "account_holder_name": registered_name,
                        "account_number": (req.account_number or "").strip(),
                        "ifsc_code": (req.ifsc_code or "").strip().upper(),
                    })
        elif role == "runner":
            r_res = await db.execute(select(Runner).where(Runner.user_id == user.id))
            runner = r_res.scalars().first()
            if runner:
                if method == "upi":
                    runner.upi_id = req.upi_id
                else:
                    runner.bank_account_info = json.dumps({
                        "account_holder_name": registered_name,
                        "account_number": (req.account_number or "").strip(),
                        "ifsc_code": (req.ifsc_code or "").strip().upper(),
                    })

        await db.commit()

        return PayoutVerificationResponse(
            status="VERIFIED",
            verified=True,
            name_matched=True,
            payout_account_verified=True,
            registered_name=registered_name,
            kyc_legal_name=kyc_legal_name,
            message="Payout destination verified via gateway and matched with legal KYC profile (partner activation still requires Super Admin approval).",
            payout_method=method,
            reference_id=ref_id,
            similarity_score=score
        )
    else:
        return PayoutVerificationResponse(
            status="NAME_MISMATCH",
            verified=False,
            name_matched=False,
            payout_account_verified=False,
            registered_name=registered_name,
            kyc_legal_name=kyc_legal_name,
            message=f"Name verification failed. Account holder name '{registered_name}' does not match legal KYC name '{kyc_legal_name}'.",
            payout_method=method,
            reference_id=ref_id,
            similarity_score=score
        )


class CustomerPaymentPreferenceRequest(BaseModel):
    preferred_payment_method: Optional[str] = None
    saved_upi_id: Optional[str] = None
    saved_upi_ids: Optional[List[Dict[str, Any]]] = None


class CustomerPaymentPreferenceResponse(BaseModel):
    preferred_payment_method: Optional[str] = None
    saved_upi_id: Optional[str] = None
    saved_upi_ids: List[Dict[str, Any]] = []
    online_gateway_configured: bool = False
    supported_methods: list[str] = []


class SavedCardTokenItem(BaseModel):
    token_id: str
    network: str
    last4: str
    expiry_month: Optional[int] = None
    expiry_year: Optional[int] = None
    issuer: Optional[str] = None
    card_type: Optional[str] = None


class SavedCardsResponse(BaseModel):
    cards: List[SavedCardTokenItem] = []
    tokenized_cards_supported: bool = True
    standalone_enrollment_supported: bool = False
    razorpay_customer_id: Optional[str] = None
    note: Optional[str] = None


@router.get("/customer-preferences", response_model=CustomerPaymentPreferenceResponse)
async def get_customer_payment_preferences(
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    from app.api.v1.auth import parse_saved_upi_ids

    user_id = payload.get("sub")
    res = await db.execute(select(User).where(User.id == user_id))
    user = res.scalars().first()
    if not user:
        raise HTTPException(status_code=404, detail="User not found")

    online_ok = is_razorpay_configured()
    supported = ["UPI_GPAY", "UPI_PHONEPE", "UPI_PAYTM", "UPI_OTHER", "CARD", "NETBANKING", "COD"] if online_ok else ["COD"]
    return CustomerPaymentPreferenceResponse(
        preferred_payment_method=getattr(user, "preferred_payment_method", None),
        saved_upi_id=getattr(user, "saved_upi_id", None),
        saved_upi_ids=parse_saved_upi_ids(user),
        online_gateway_configured=online_ok,
        supported_methods=supported,
    )


@router.put("/customer-preferences", response_model=CustomerPaymentPreferenceResponse)
async def update_customer_payment_preferences(
    req: CustomerPaymentPreferenceRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    from app.api.v1.auth import (
        _ALLOWED_PREF_METHODS,
        _UPI_VPA_RE,
        mask_upi_vpa,
        normalize_saved_upi_entries,
        parse_saved_upi_ids,
    )

    user_id = payload.get("sub")
    res = await db.execute(select(User).where(User.id == user_id))
    user = res.scalars().first()
    if not user:
        raise HTTPException(status_code=404, detail="User not found")

    if req.preferred_payment_method is not None:
        pref = req.preferred_payment_method.strip().upper()
        if pref == "":
            user.preferred_payment_method = None
        elif pref in _ALLOWED_PREF_METHODS:
            user.preferred_payment_method = pref
        else:
            raise HTTPException(status_code=400, detail="Unsupported payment preference")

    if req.saved_upi_ids is not None:
        existing_entries = parse_saved_upi_ids(user)
        normalized_list, primary_masked = normalize_saved_upi_entries(req.saved_upi_ids, existing_entries)
        user.saved_upi_ids = json.dumps(normalized_list)
        user.saved_upi_id = primary_masked
    elif req.saved_upi_id is not None:
        raw_upi = req.saved_upi_id.strip().lower()
        if raw_upi == "":
            user.saved_upi_id = None
            user.saved_upi_ids = json.dumps([])
        else:
            if not _UPI_VPA_RE.fullmatch(raw_upi):
                raise HTTPException(status_code=400, detail="Invalid UPI ID (VPA) format. Example: name@okaxis")
            masked = mask_upi_vpa(raw_upi)
            user.saved_upi_id = masked
            existing_entries = [e for e in parse_saved_upi_ids(user) if not e.get("is_default")]
            for e in existing_entries:
                e["is_default"] = False
            existing_entries.insert(
                0,
                {
                    "id": "upi_primary",
                    "masked_vpa": masked,
                    "label": None,
                    "verified": False,
                    "is_default": True,
                },
            )
            user.saved_upi_ids = json.dumps(existing_entries[:10])

    await db.commit()
    await db.refresh(user)

    online_ok = is_razorpay_configured()
    supported = ["UPI_GPAY", "UPI_PHONEPE", "UPI_PAYTM", "UPI_OTHER", "CARD", "NETBANKING", "COD"] if online_ok else ["COD"]
    return CustomerPaymentPreferenceResponse(
        preferred_payment_method=user.preferred_payment_method,
        saved_upi_id=user.saved_upi_id,
        saved_upi_ids=parse_saved_upi_ids(user),
        online_gateway_configured=online_ok,
        supported_methods=supported,
    )


@router.get("/saved-cards", response_model=SavedCardsResponse)
async def get_customer_saved_cards(
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """Returns Razorpay-tokenized saved cards (masked metadata only; zero raw PAN/CVV storage)."""
    user_id = payload.get("sub")
    res = await db.execute(select(User).where(User.id == user_id))
    user = res.scalars().first()
    if not user:
        raise HTTPException(status_code=404, detail="User not found")

    if not is_razorpay_configured():
        return SavedCardsResponse(
            cards=[],
            tokenized_cards_supported=False,
            standalone_enrollment_supported=False,
            note="Saved cards are unavailable because online payment credentials are not configured.",
        )

    cust_id, cust_err = await _ensure_razorpay_customer_id(user, db)
    if not cust_id:
        return SavedCardsResponse(
            cards=[],
            tokenized_cards_supported=False,
            standalone_enrollment_supported=False,
            note=(
                "Card tokenization / customer vault is not enabled on the current Razorpay merchant account"
                + (f" ({cust_err})." if cust_err else ".")
            ),
        )

    cards: List[SavedCardTokenItem] = []
    try:
        async with httpx.AsyncClient(timeout=8.0) as client:
            resp = await client.get(
                f"https://api.razorpay.com/v1/customers/{cust_id}/tokens",
                auth=(settings.RESOLVED_RAZORPAY_KEY_ID, settings.RESOLVED_RAZORPAY_KEY_SECRET),
            )
        if resp.status_code == 200:
            items = resp.json().get("items") or []
            for tk in items:
                if tk.get("method") != "card":
                    continue
                c = tk.get("card") or {}
                cards.append(
                    SavedCardTokenItem(
                        token_id=str(tk.get("id") or ""),
                        network=str(c.get("network") or "Card"),
                        last4=str(c.get("last4") or "****"),
                        expiry_month=int(c["expiry_month"]) if c.get("expiry_month") else None,
                        expiry_year=int(c["expiry_year"]) if c.get("expiry_year") else None,
                        issuer=c.get("issuer"),
                        card_type=c.get("type"),
                    )
                )
            return SavedCardsResponse(
                cards=cards,
                tokenized_cards_supported=True,
                standalone_enrollment_supported=True,
                razorpay_customer_id=cust_id,
                note=None if cards else "No tokenized cards saved yet. Authorize via Razorpay (₹1 auto-refunded) to save a card securely.",
            )

        err_desc = ""
        try:
            err_body = resp.json()
            err_desc = str(((err_body.get("error") or {}).get("description")) or "")
        except Exception:
            err_desc = ""
        return SavedCardsResponse(
            cards=[],
            tokenized_cards_supported=False,
            standalone_enrollment_supported=False,
            razorpay_customer_id=cust_id,
            note=(
                "Card tokenization is currently disabled or unsupported on the Razorpay merchant account"
                + (f" (HTTP {resp.status_code}: {err_desc})." if err_desc else f" (HTTP {resp.status_code}).")
            ),
        )
    except Exception as exc:
        logger.warning("Failed fetching Razorpay customer tokens: %s", exc)
        return SavedCardsResponse(
            cards=[],
            tokenized_cards_supported=False,
            standalone_enrollment_supported=False,
            razorpay_customer_id=cust_id,
            note="Could not verify saved card tokenization status right now. Try again shortly.",
        )


class CardEnrollmentVerifyRequest(BaseModel):
    razorpay_order_id: str
    razorpay_payment_id: str
    razorpay_signature: str


@router.get("/ifsc/{ifsc_code}")
async def lookup_ifsc_directory(
    ifsc_code: str,
    payload: dict = Depends(get_current_user_payload),
):
    """Validates and resolves bank & branch metadata from Razorpay IFSC directory."""
    ifsc = (ifsc_code or "").strip().upper()
    if not _IFSC_CODE_RE.fullmatch(ifsc):
        raise HTTPException(status_code=400, detail="Invalid IFSC format (e.g. SBIN0001234)")
    try:
        async with httpx.AsyncClient(timeout=6.0) as client:
            resp = await client.get(f"https://ifsc.razorpay.com/{ifsc}")
        if resp.status_code == 200:
            meta = resp.json() or {}
            return {
                "valid": True,
                "ifsc": ifsc,
                "bank": meta.get("BANK") or "",
                "branch": meta.get("BRANCH") or "",
                "city": meta.get("CITY") or "",
                "state": meta.get("STATE") or "",
            }
        if resp.status_code == 404:
            raise HTTPException(status_code=404, detail="IFSC code not found in bank directory.")
    except HTTPException:
        raise
    except Exception as exc:
        logger.warning("IFSC lookup error for %s: %s", ifsc, exc)
    return {"valid": True, "ifsc": ifsc, "bank": "", "branch": "", "city": "", "state": ""}


@router.post("/card-enrollment/create")
async def create_card_enrollment_order(
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """Creates a consent-based ₹1 refundable card-tokenization order when Customer Vault is enabled."""
    if not is_razorpay_configured():
        raise HTTPException(status_code=503, detail="Online payment gateway is not configured.")

    user_id = payload.get("sub")
    user = (await db.execute(select(User).where(User.id == user_id))).scalars().first()
    if not user:
        raise HTTPException(status_code=404, detail="User not found")

    cust_id, cust_err = await _ensure_razorpay_customer_id(user, db)
    if not cust_id:
        raise HTTPException(
            status_code=400,
            detail=f"Standalone card enrollment is unsupported on this Razorpay merchant account ({cust_err or 'vault disabled'}).",
        )

    try:
        async with httpx.AsyncClient(timeout=10.0) as client:
            tok_probe = await client.get(
                f"https://api.razorpay.com/v1/customers/{cust_id}/tokens",
                auth=(settings.RESOLVED_RAZORPAY_KEY_ID, settings.RESOLVED_RAZORPAY_KEY_SECRET),
            )
            if tok_probe.status_code >= 400:
                raise HTTPException(
                    status_code=400,
                    detail="Standalone card saving is disabled on the current Razorpay merchant account.",
                )
            ord_resp = await client.post(
                "https://api.razorpay.com/v1/orders",
                auth=(settings.RESOLVED_RAZORPAY_KEY_ID, settings.RESOLVED_RAZORPAY_KEY_SECRET),
                json={
                    "amount": 100,
                    "currency": "INR",
                    "receipt": f"cardtok_{user.id[:8]}_{int(datetime.now(timezone.utc).timestamp())}",
                    "notes": {"purpose": "rbi_coft_card_enrollment", "customer_id": cust_id},
                },
            )
        if ord_resp.status_code not in (200, 201):
            raise HTTPException(status_code=502, detail="Could not initialize Razorpay card verification order.")
        rzp_order = ord_resp.json()
        return {
            "key_id": settings.RESOLVED_RAZORPAY_KEY_ID,
            "razorpay_order_id": rzp_order.get("id"),
            "razorpay_customer_id": cust_id,
            "amount": 100,
            "currency": "INR",
        }
    except HTTPException:
        raise
    except Exception as exc:
        logger.warning("Card enrollment order error: %s", exc)
        raise HTTPException(status_code=502, detail="Card tokenization service temporarily unavailable.")


@router.post("/card-enrollment/verify")
async def verify_card_enrollment(
    req: CardEnrollmentVerifyRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """Verifies Razorpay signature, checks generated CoFT token_id, and auto-refunds the ₹1 authorization charge."""
    if not is_razorpay_configured():
        raise HTTPException(status_code=503, detail="Online payment gateway is not configured.")

    expected_sig = hmac.new(
        settings.RESOLVED_RAZORPAY_KEY_SECRET.encode("utf-8"),
        f"{req.razorpay_order_id}|{req.razorpay_payment_id}".encode("utf-8"),
        hashlib.sha256,
    ).hexdigest()
    if not hmac.compare_digest(expected_sig, (req.razorpay_signature or "").strip()):
        raise HTTPException(status_code=400, detail="Invalid Razorpay signature for card verification.")

    token_id = None
    refunded = False
    refund_id = None
    try:
        async with httpx.AsyncClient(timeout=10.0) as client:
            pay_resp = await client.get(
                f"https://api.razorpay.com/v1/payments/{req.razorpay_payment_id}",
                auth=(settings.RESOLVED_RAZORPAY_KEY_ID, settings.RESOLVED_RAZORPAY_KEY_SECRET),
            )
            if pay_resp.status_code == 200:
                pay_data = pay_resp.json() or {}
                token_id = pay_data.get("token_id")
            ref_resp = await client.post(
                f"https://api.razorpay.com/v1/payments/{req.razorpay_payment_id}/refund",
                auth=(settings.RESOLVED_RAZORPAY_KEY_ID, settings.RESOLVED_RAZORPAY_KEY_SECRET),
                json={"amount": 100, "notes": {"purpose": "card_enrollment_auto_refund"}},
            )
            if ref_resp.status_code in (200, 201):
                refunded = True
                refund_id = ref_resp.json().get("id")
    except Exception as exc:
        logger.warning("Card enrollment verify/refund warning: %s", exc)

    if token_id:
        return {
            "status": "SAVED",
            "token_saved": True,
            "token_id": token_id,
            "refunded": refunded,
            "refund_id": refund_id,
            "message": "Card tokenized securely via Razorpay. Your ₹1 verification charge has been refunded.",
        }
    return {
        "status": "TOKENIZATION_UNAVAILABLE",
        "token_saved": False,
        "token_id": None,
        "refunded": refunded,
        "refund_id": refund_id,
        "message": "Razorpay merchant account did not generate a reusable CoFT card token. Your ₹1 authorization has been refunded.",
    }


@router.delete("/saved-cards/{token_id}")
async def delete_customer_saved_card(
    token_id: str,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    user_id = payload.get("sub")
    res = await db.execute(select(User).where(User.id == user_id))
    user = res.scalars().first()
    if not user:
        raise HTTPException(status_code=404, detail="User not found")

    cust_id = getattr(user, "razorpay_customer_id", None)
    if not cust_id or not is_razorpay_configured():
        raise HTTPException(status_code=404, detail="Saved card not found")

    try:
        async with httpx.AsyncClient(timeout=6.0) as client:
            resp = await client.delete(
                f"https://api.razorpay.com/v1/customers/{cust_id}/tokens/{token_id}",
                auth=(settings.RESOLVED_RAZORPAY_KEY_ID, settings.RESOLVED_RAZORPAY_KEY_SECRET),
            )
        if resp.status_code >= 400:
            raise HTTPException(status_code=404, detail="Could not remove saved card")
    except HTTPException:
        raise
    except Exception as exc:
        logger.warning("Error deleting Razorpay token %s: %s", token_id, exc)
        raise HTTPException(status_code=502, detail="Could not remove saved card right now")

    return {"status": "deleted", "token_id": token_id}


_IFSC_CODE_RE = re.compile(r"^[A-Z]{4}0[A-Z0-9]{6}$")


class SavedBankAccountCreateRequest(BaseModel):
    account_holder_name: str
    account_number: str
    ifsc_code: str
    bank_name: Optional[str] = None
    account_type: str = "SAVINGS"
    is_default: bool = False


class SavedBankAccountItem(BaseModel):
    id: str
    account_holder_name: str
    masked_account: str
    last4: str
    ifsc_code: str
    bank_name: Optional[str] = None
    account_type: str = "SAVINGS"
    verified: bool = False
    is_default: bool = False
    purpose: str = "refunds_only"


class SavedBankAccountsResponse(BaseModel):
    banks: List[SavedBankAccountItem] = []
    supported_purpose: str = "refunds_only"
    note: str = "Saved bank accounts can be used for supported refund credits. Checkout online payments use UPI or Debit/Credit Cards."


def _parse_saved_bank_accounts(user: User) -> List[Dict[str, Any]]:
    raw = getattr(user, "saved_bank_accounts", None)
    if not raw:
        return []
    try:
        parsed = json.loads(raw) if isinstance(raw, str) else raw
        if not isinstance(parsed, list):
            return []
        entries: List[Dict[str, Any]] = []
        for idx, item in enumerate(parsed):
            if not isinstance(item, dict):
                continue
            masked = str(item.get("masked_account") or "").strip()
            last4 = str(item.get("last4") or "").strip()
            ifsc = str(item.get("ifsc_code") or "").strip().upper()
            holder = str(item.get("account_holder_name") or "").strip()
            if not masked or not last4 or not ifsc or not holder:
                continue
            entries.append(
                {
                    "id": str(item.get("id") or f"bank_{idx + 1}"),
                    "account_holder_name": holder,
                    "masked_account": masked,
                    "last4": last4,
                    "ifsc_code": ifsc,
                    "bank_name": (str(item.get("bank_name")).strip()[:80] if item.get("bank_name") else None),
                    "account_type": "CURRENT" if str(item.get("account_type") or "").upper() == "CURRENT" else "SAVINGS",
                    "verified": False,
                    "is_default": bool(item.get("is_default", False)),
                    "purpose": "refunds_only",
                }
            )
        if entries and not any(e["is_default"] for e in entries):
            entries[0]["is_default"] = True
        return entries
    except Exception:
        return []


@router.get("/saved-banks", response_model=SavedBankAccountsResponse)
async def get_customer_saved_banks(
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """Returns masked customer bank accounts saved for refund/supported purposes (never stores full account numbers)."""
    user_id = payload.get("sub")
    user = (await db.execute(select(User).where(User.id == user_id))).scalars().first()
    if not user:
        raise HTTPException(status_code=404, detail="User not found")
    return SavedBankAccountsResponse(
        banks=[SavedBankAccountItem(**b) for b in _parse_saved_bank_accounts(user)],
    )


@router.post("/saved-banks", response_model=SavedBankAccountsResponse)
async def add_customer_saved_bank(
    req: SavedBankAccountCreateRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """Validates IFSC and account digits, stores strictly masked bank metadata for supported refund purposes."""
    import secrets

    user_id = payload.get("sub")
    user = (await db.execute(select(User).where(User.id == user_id))).scalars().first()
    if not user:
        raise HTTPException(status_code=404, detail="User not found")

    holder = (req.account_holder_name or "").strip()
    if len(holder) < 2:
        raise HTTPException(status_code=400, detail="Please enter the account holder name.")

    digits = re.sub(r"\s+", "", req.account_number or "")
    if not digits.isdigit() or len(digits) < 9 or len(digits) > 18:
        raise HTTPException(status_code=400, detail="Bank account number must be 9 to 18 digits.")

    ifsc = (req.ifsc_code or "").strip().upper()
    if not _IFSC_CODE_RE.fullmatch(ifsc):
        raise HTTPException(status_code=400, detail="Invalid IFSC code (must be 11 characters, e.g. SBIN0001234).")

    resolved_bank_name = (req.bank_name or "").strip() or None
    try:
        async with httpx.AsyncClient(timeout=4.0) as client:
            ifsc_resp = await client.get(f"https://ifsc.razorpay.com/{ifsc}")
        if ifsc_resp.status_code == 404:
            raise HTTPException(status_code=400, detail="IFSC code not recognized by RBI bank directory.")
        if ifsc_resp.status_code == 200:
            bank_meta = ifsc_resp.json()
            if isinstance(bank_meta, dict) and bank_meta.get("BANK"):
                resolved_bank_name = str(bank_meta.get("BANK")).strip()[:80]
    except HTTPException:
        raise
    except Exception:
        # Offline fallback: preserve validated syntax cleanly without blocking when directory lookup times out
        pass

    existing = _parse_saved_bank_accounts(user)
    if len(existing) >= 5:
        raise HTTPException(status_code=400, detail="You can save up to 5 bank accounts.")

    last4 = digits[-4:]
    masked_acc = f"••••{last4}"
    make_default = bool(req.is_default or not existing)
    if make_default:
        for entry in existing:
            entry["is_default"] = False

    new_entry = {
        "id": f"bank_{secrets.token_hex(4)}",
        "account_holder_name": holder[:100],
        "masked_account": masked_acc,
        "last4": last4,
        "ifsc_code": ifsc,
        "bank_name": resolved_bank_name,
        "account_type": "CURRENT" if (req.account_type or "").strip().upper() == "CURRENT" else "SAVINGS",
        "verified": False,
        "is_default": make_default,
        "purpose": "refunds_only",
    }
    existing.append(new_entry)
    user.saved_bank_accounts = json.dumps(existing)
    await db.commit()
    await db.refresh(user)

    return SavedBankAccountsResponse(
        banks=[SavedBankAccountItem(**b) for b in _parse_saved_bank_accounts(user)],
    )


@router.delete("/saved-banks/{bank_id}", response_model=SavedBankAccountsResponse)
async def delete_customer_saved_bank(
    bank_id: str,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    user_id = payload.get("sub")
    user = (await db.execute(select(User).where(User.id == user_id))).scalars().first()
    if not user:
        raise HTTPException(status_code=404, detail="User not found")

    existing = _parse_saved_bank_accounts(user)
    filtered = [b for b in existing if b.get("id") != bank_id]
    if len(filtered) == len(existing):
        raise HTTPException(status_code=404, detail="Saved bank account not found")

    if filtered and not any(b["is_default"] for b in filtered):
        filtered[0]["is_default"] = True

    user.saved_bank_accounts = json.dumps(filtered)
    await db.commit()
    await db.refresh(user)
    return SavedBankAccountsResponse(
        banks=[SavedBankAccountItem(**b) for b in _parse_saved_bank_accounts(user)],
    )

