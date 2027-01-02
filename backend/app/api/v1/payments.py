import asyncio
import html
import json
import logging
import os
import time
from urllib.parse import urlparse, quote
logger = logging.getLogger(__name__)
import re
import hmac
import hashlib
import secrets
from types import SimpleNamespace
from typing import Any, Dict, List, Optional
import importlib.util
import httpx
razorpay = None
_RAZORPAY_CHECKED = False


def _get_razorpay_sdk():
    """Lazy-load Razorpay SDK only when online payment routes are invoked."""
    global razorpay, _RAZORPAY_CHECKED
    if not _RAZORPAY_CHECKED:
        _RAZORPAY_CHECKED = True
        if importlib.util.find_spec("razorpay") is not None:
            try:
                import razorpay as _rzp
                razorpay = _rzp
            except ImportError:
                razorpay = None
    return razorpay
from fastapi import APIRouter, Depends, HTTPException, Request, Header, status
from fastapi.responses import HTMLResponse
from pydantic import BaseModel
from sqlalchemy import case, update
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.future import select
from sqlalchemy.orm import selectinload
from app.db.session import get_db
from app.models.base import (
    AuditLog,
    Address,
    Order,
    OrderTimeline,
    PartnerLedgerAdjustment,
    PartnerPayout,
    PayoutAccount,
    Refund,
    ReturnRequest,
    Runner,
    SavedCardToken,
    Store,
    StoreProduct,
    User,
)
from app.core.security import get_current_user_payload, require_super_admin
from app.core.config import settings
from app.core.ws import ws_manager
from app.services.fraud_service import expire_old_cancel_warnings, is_user_ordering_blocked
from app.services.geo_service import calculate_haversine_distance
from app.services.notification_service import create_user_notification, notify_refund_lifecycle
from app.services.sms import is_isolated_test_harness
from app.services.play_reviewer import (
    is_play_review_enabled,
    is_reviewer_order_id,
    is_reviewer_payload,
    is_reviewer_user_id,
)
from app.services.pricing_service import (
    calculate_delivery_fee,
    calculate_runner_payout,
    compute_authoritative_vendor_ledger,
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
    payment_method_detail: Optional[str] = None,
    razorpay_method_detail_json: Optional[str] = None,
) -> tuple[bool, Order]:
    """Atomically marks an unpaid online order PAID once across concurrent verify/webhook calls."""
    calc_proxy = SimpleNamespace(
        items=getattr(order, "items", None),
        subtotal=order.subtotal,
        total_amount=order.total_amount,
        payment_method="ONLINE",
        payment_submethod=getattr(order, "payment_submethod", None),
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
        payment_method_detail=payment_method_detail,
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
    if payment_method_detail:
        values["payment_submethod"] = payment_method_detail.strip().upper()[:40]
    if razorpay_method_detail_json:
        values["razorpay_method_detail"] = razorpay_method_detail_json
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
    create_user_notification(
        db,
        user_id=order.customer_id,
        title=f"Payment Confirmed: #{order.id[:8].upper()}",
        title_hi=f"ऑनलाइन भुगतान सफल: #{order.id[:8].upper()}",
        body=f"Payment of ₹{float(order.total_amount or 0):.2f} confirmed. Your order is now confirmed.",
        body_hi=f"₹{float(order.total_amount or 0):.2f} का भुगतान सफल रहा और ऑर्डर कन्फर्म हो गया है।",
        notif_type="payment",
        reference_type="order",
        reference_id=order.id,
    )
    if order.vendor_id:
        create_user_notification(
            db,
            user_id=order.vendor_id,
            title=f"New Paid Order: #{order.id[:8].upper()}",
            title_hi=f"नया भुगतानित ऑर्डर: #{order.id[:8].upper()}",
            body=f"Online paid order of ₹{float(order.total_amount or 0):.2f} ready for acceptance.",
            body_hi=f"₹{float(order.total_amount or 0):.2f} का नया ऑनलाइन भुगतानित ऑर्डर प्राप्त हुआ है।",
            notif_type="order",
            reference_type="order",
            reference_id=order.id,
        )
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
            "is_pilot": bool(getattr(final_ord, "is_pilot", False)),
            "is_reviewer": is_reviewer_order_id(final_ord.id),
        })
    except Exception:
        pass
    return True, final_ord


_RAZORPAY_HTTP_TIMEOUT = httpx.Timeout(connect=5.0, read=12.0, write=8.0, pool=5.0)
_RAZORPAY_FAST_TIMEOUT = httpx.Timeout(connect=4.0, read=6.0, write=5.0, pool=4.0)
_RZP_CLIENT_BY_LOOP: tuple[Optional[asyncio.AbstractEventLoop], Optional[httpx.AsyncClient]] = (None, None)


def _get_razorpay_http_client() -> httpx.AsyncClient:
    """Reuses a persistent keep-alive TLS pool to api.razorpay.com per active event loop."""
    global _RZP_CLIENT_BY_LOOP
    loop = asyncio.get_running_loop()
    cached_loop, cached_client = _RZP_CLIENT_BY_LOOP
    if cached_loop is loop and cached_client is not None and not cached_client.is_closed:
        return cached_client
    client = httpx.AsyncClient(
        base_url="https://api.razorpay.com/v1",
        timeout=_RAZORPAY_HTTP_TIMEOUT,
        limits=httpx.Limits(max_connections=20, max_keepalive_connections=10, keepalive_expiry=45.0),
    )
    _RZP_CLIENT_BY_LOOP = (loop, client)
    return client


def _extract_razorpay_error_info(resp: httpx.Response) -> tuple[str, str, str]:
    req_id = resp.headers.get("x-razorpay-request-id") or resp.headers.get("request-id") or "-"
    err_code = ""
    err_desc = ""
    try:
        body = resp.json()
        if isinstance(body, dict) and isinstance(body.get("error"), dict):
            err_code = str(body["error"].get("code") or "")
            err_desc = str(body["error"].get("description") or "")
    except Exception:
        pass
    return err_code, err_desc[:220], req_id


async def _razorpay_http_request(
    method: str,
    path: str,
    *,
    json_body: Optional[dict] = None,
    params: Optional[dict] = None,
    timeout: Optional[httpx.Timeout] = None,
) -> httpx.Response:
    """Non-blocking Razorpay REST call over keep-alive TLS pool with explicit timeouts and secret-free logs."""
    started = time.monotonic()
    try:
        client = _get_razorpay_http_client()
        resp = await client.request(
            method,
            path,
            auth=(settings.RESOLVED_RAZORPAY_KEY_ID, settings.RESOLVED_RAZORPAY_KEY_SECRET),
            json=json_body,
            params=params,
            timeout=timeout or _RAZORPAY_HTTP_TIMEOUT,
        )
    except httpx.TimeoutException as exc:
        elapsed_ms = int((time.monotonic() - started) * 1000)
        logger.warning("[Razorpay] %s %s timeout elapsed_ms=%d err=%s", method, path, elapsed_ms, type(exc).__name__)
        raise
    except httpx.RequestError as exc:
        elapsed_ms = int((time.monotonic() - started) * 1000)
        logger.warning("[Razorpay] %s %s net_error elapsed_ms=%d err=%s", method, path, elapsed_ms, type(exc).__name__)
        raise
    elapsed_ms = int((time.monotonic() - started) * 1000)
    req_id = resp.headers.get("x-razorpay-request-id") or resp.headers.get("request-id") or "-"
    if resp.status_code >= 400:
        err_code, err_desc, req_id = _extract_razorpay_error_info(resp)
        logger.warning(
            "[Razorpay] %s %s status=%d req_id=%s elapsed_ms=%d err_code=%s err_desc=%s",
            method, path, resp.status_code, req_id, elapsed_ms, err_code or "-", err_desc or "-",
        )
    elif elapsed_ms >= 1500:
        logger.info(
            "[Razorpay] %s %s slow status=%d req_id=%s elapsed_ms=%d",
            method, path, resp.status_code, req_id, elapsed_ms,
        )
    return resp


async def fetch_razorpay_order_payments(razorpay_order_id: str, *, timeout_read: float = 8.0) -> dict:
    """Non-blocking fetch of payments attached to a Razorpay order (keeps FakeRazorpayClient in tests)."""
    if not razorpay_order_id or not is_razorpay_configured():
        return {}
    if settings.TESTING and _get_razorpay_sdk():
        client = get_razorpay_client()
        return (await asyncio.to_thread(client.order.payments, razorpay_order_id)) or {}
    resp = await _razorpay_http_request(
        "GET",
        f"/orders/{razorpay_order_id}/payments",
        timeout=httpx.Timeout(connect=4.0, read=timeout_read, write=4.0, pool=4.0),
    )
    if resp.status_code == 200 and isinstance(resp.json(), dict):
        return resp.json()
    return {}


async def create_razorpay_order_inline_for_new_order(
    *,
    order_id: str,
    amount_paise: int,
    payment_submethod: Optional[str] = None,
    customer_id_existing: Optional[str] = None,
    customer_name: str = "Customer",
    customer_phone: str = "",
    customer_email: Optional[str] = None,
) -> Optional[dict]:
    """Creates a Razorpay order inline for a brand-new ONLINE order without holding a DB session.
    Skips Razorpay /v1/customers creation for one-time UPI orders to eliminate an extra RTT."""
    if not is_razorpay_configured() or amount_paise <= 0:
        return None
    sub_u = (payment_submethod or "").strip().upper()
    is_upi_only = sub_u == "UPI" or sub_u.startswith("UPI_")
    rzp_cust_id = None if is_upi_only else customer_id_existing
    new_rzp_cust_id: Optional[str] = None
    if not is_upi_only and not rzp_cust_id and not settings.TESTING:
        rzp_cust_id, _ = await _create_razorpay_customer_remote(
            name=customer_name,
            phone=customer_phone,
            email=customer_email,
        )
        new_rzp_cust_id = rzp_cust_id

    order_payload: Dict[str, Any] = {
        "amount": amount_paise,
        "currency": "INR",
        "receipt": f"rcpt_{order_id[:8]}",
        "payment_capture": 1,
        "notes": {"order_id": order_id},
    }
    if rzp_cust_id:
        order_payload["customer_id"] = rzp_cust_id

    rzp_req_id = "-"
    if settings.TESTING and _get_razorpay_sdk():
        try:
            client = get_razorpay_client()
            rzp_order = await asyncio.to_thread(client.order.create, order_payload)
            rzp_order_id = rzp_order.get("id")
        except Exception as exc:
            logger.warning("[Razorpay] inline SDK test order.create failed order_id=%s err=%s", order_id, exc)
            return None
    else:
        try:
            resp = await _razorpay_http_request("POST", "/orders", json_body=order_payload)
            if resp.status_code == 400 and "customer_id" in order_payload:
                _ec, err_desc, rzp_req_id = _extract_razorpay_error_info(resp)
                if "customer" in err_desc.lower():
                    order_payload.pop("customer_id", None)
                    rzp_cust_id = None
                    new_rzp_cust_id = None
                    resp = await _razorpay_http_request("POST", "/orders", json_body=order_payload)
            if resp.status_code != 200:
                return None
            rzp_req_id = resp.headers.get("x-razorpay-request-id") or resp.headers.get("request-id") or "-"
            rzp_order_id = resp.json().get("id")
        except Exception as exc:
            logger.warning("[Razorpay] inline order.create skipped order_id=%s err=%s", order_id, type(exc).__name__)
            return None

    if not rzp_order_id:
        return None
    logger.info(
        "[Razorpay] inline order.create ok order_id=%s rzp_order_id=%s amount_paise=%d upi_fast=%s req_id=%s",
        order_id, rzp_order_id, amount_paise, is_upi_only, rzp_req_id,
    )
    return {
        "razorpay_order_id": rzp_order_id,
        "razorpay_key_id": settings.RESOLVED_RAZORPAY_KEY_ID,
        "razorpay_amount_paise": amount_paise,
        "razorpay_currency": "INR",
        "razorpay_customer_id": rzp_cust_id,
        "new_razorpay_customer_id": new_rzp_cust_id,
    }


def get_razorpay_client():
    sdk = _get_razorpay_sdk()
    if not sdk:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Razorpay Python SDK is not installed or available."
        )
    return sdk.Client(auth=(settings.RESOLVED_RAZORPAY_KEY_ID, settings.RESOLVED_RAZORPAY_KEY_SECRET))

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

_DEFAULT_NETBANKING_BANKS = [
    {"code": "SBIN", "name": "State Bank of India (SBI)"},
    {"code": "HDFC", "name": "HDFC Bank"},
    {"code": "ICIC", "name": "ICICI Bank"},
    {"code": "UTIB", "name": "Axis Bank"},
    {"code": "KKBK", "name": "Kotak Mahindra Bank"},
    {"code": "BARB_R", "name": "Bank of Baroda"},
    {"code": "PUNB_R", "name": "Punjab National Bank (PNB)"},
    {"code": "CNRB", "name": "Canara Bank"},
    {"code": "UBIN", "name": "Union Bank of India"},
    {"code": "IDIB", "name": "Indian Bank"},
    {"code": "YESB", "name": "Yes Bank"},
    {"code": "INDB", "name": "IndusInd Bank"},
    {"code": "IDFB", "name": "IDFC FIRST Bank"},
    {"code": "FDRL", "name": "Federal Bank"},
    {"code": "IOBA", "name": "Indian Overseas Bank"},
    {"code": "BKID", "name": "Bank of India"},
    {"code": "CBIN", "name": "Central Bank of India"},
    {"code": "MAHB", "name": "Bank of Maharashtra"},
    {"code": "UCBA", "name": "UCO Bank"},
    {"code": "PSIB", "name": "Punjab & Sind Bank"},
    {"code": "BDBL", "name": "Bandhan Bank"},
    {"code": "KARB", "name": "Karnataka Bank"},
    {"code": "SIBL", "name": "South Indian Bank"},
    {"code": "RATN", "name": "RBL Bank"},
    {"code": "KVBL", "name": "Karur Vysya Bank"},
    {"code": "CIUB", "name": "City Union Bank"},
    {"code": "TMBL", "name": "Tamilnad Mercantile Bank"},
    {"code": "JAKA", "name": "Jammu & Kashmir Bank"},
    {"code": "IBKL", "name": "IDBI Bank"},
]

_CAPABILITIES_CACHE: Dict[str, Any] = {"ts": None, "data": None}


async def resolve_razorpay_capabilities(force_refresh: bool = False) -> Dict[str, Any]:
    """
    Resolves verified Razorpay account payment method capabilities without exposing unavailable EMI or tokenization features.
    Queries Razorpay GET /v1/methods cleanly in live/non-test runtimes and caches safely.
    """
    configured = is_razorpay_configured()
    mode = settings.RAZORPAY_MODE
    now = datetime.now(timezone.utc)

    if (
        not force_refresh
        and _CAPABILITIES_CACHE["data"] is not None
        and _CAPABILITIES_CACHE["ts"] is not None
        and (now - _CAPABILITIES_CACHE["ts"]).total_seconds() < 600
        and _CAPABILITIES_CACHE["data"].get("online_enabled") == configured
    ):
        cached = dict(_CAPABILITIES_CACHE["data"])
        cached["saved_cards_enabled"] = bool(configured and settings.RAZORPAY_SAVED_CARDS_ENABLED)
        return cached

    cards_on = bool(configured and settings.RAZORPAY_CARDS_ENABLED)
    debit_on = cards_on
    credit_on = cards_on
    nb_on = bool(configured and settings.RAZORPAY_NETBANKING_ENABLED)
    emi_on = bool(configured and settings.RAZORPAY_EMI_ENABLED)
    cardless_on = bool(configured and settings.RAZORPAY_CARDLESS_EMI_ENABLED)
    nb_banks = list(_DEFAULT_NETBANKING_BANKS) if nb_on else []
    emi_providers: List[str] = ["Credit/Debit Card EMI"] if emi_on else []
    cardless_providers: List[str] = []
    source = "config_fallback"

    if configured and not settings.TESTING:
        try:
            async with httpx.AsyncClient(timeout=6.0) as client:
                resp = await client.get(
                    "https://api.razorpay.com/v1/methods",
                    params={"key_id": settings.RESOLVED_RAZORPAY_KEY_ID},
                )
            if resp.status_code == 200 and isinstance(resp.json(), dict):
                mdata = resp.json()
                source = "razorpay_methods_api"
                cards_on = bool(settings.RAZORPAY_CARDS_ENABLED and mdata.get("card", True))
                card_nets = mdata.get("card_networks") or {}
                debit_on = bool(cards_on and mdata.get("debit_card", True))
                credit_on = bool(cards_on and mdata.get("credit_card", True))
                nb_raw = mdata.get("netbanking")
                if isinstance(nb_raw, dict):
                    nb_on = bool(settings.RAZORPAY_NETBANKING_ENABLED and len(nb_raw) > 0)
                    priority_order = {b["code"]: idx for idx, b in enumerate(_DEFAULT_NETBANKING_BANKS)}
                    parsed_banks = [
                        {"code": str(code), "name": str(label)}
                        for code, label in nb_raw.items()
                    ]
                    parsed_banks.sort(
                        key=lambda b: (priority_order.get(b["code"], 999), b["name"].lower())
                    )
                    nb_banks = parsed_banks[:120] if nb_on else []
                elif nb_raw is False:
                    nb_on = False
                    nb_banks = []
                emi_raw = mdata.get("emi")
                emi_on = bool(settings.RAZORPAY_EMI_ENABLED and bool(emi_raw))
                if isinstance(emi_raw, dict):
                    emi_providers = [str(k) for k, enabled in emi_raw.items() if enabled]
                emi_plans: List[Dict[str, Any]] = []
                raw_emi_plans = mdata.get("emi_plans")
                if emi_on and isinstance(raw_emi_plans, dict):
                    for issuer_code, plan_info in raw_emi_plans.items():
                        if not isinstance(plan_info, dict):
                            continue
                        plans_dict = plan_info.get("plans") if isinstance(plan_info.get("plans"), dict) else {}
                        tenures: List[Dict[str, Any]] = []
                        for months_key, t_data in plans_dict.items():
                            if not isinstance(t_data, dict):
                                continue
                            try:
                                m_val = int(months_key)
                            except (TypeError, ValueError):
                                continue
                            rate_val = t_data.get("rate")
                            min_amt_val = t_data.get("min_amount")
                            tenures.append({
                                "months": m_val,
                                "interest_rate_pct": float(rate_val) if rate_val is not None else None,
                                "min_amount_inr": round(float(min_amt_val) / 100.0, 2) if min_amt_val is not None else None,
                            })
                        tenures.sort(key=lambda t: t["months"])
                        if tenures:
                            emi_plans.append({
                                "issuer": str(issuer_code),
                                "min_amount_inr": round(float(plan_info["min_amount"]) / 100.0, 2) if plan_info.get("min_amount") is not None else 3000.0,
                                "tenures": tenures,
                            })
                cl_raw = mdata.get("cardless_emi")
                if isinstance(cl_raw, dict):
                    cardless_providers = [str(k) for k, enabled in cl_raw.items() if enabled]
                    cardless_on = bool(settings.RAZORPAY_CARDLESS_EMI_ENABLED and len(cardless_providers) > 0)
                else:
                    cardless_on = False
                    cardless_providers = []
        except Exception as exc:
            logger.debug("Razorpay /methods capability probe fallback cleanly: %s", type(exc).__name__)

    supported_methods = ["COD"]
    if configured:
        supported_methods = ["UPI_GPAY", "UPI_PHONEPE", "UPI_PAYTM", "UPI_OTHER", "UPI_STANDARD"]
        if cards_on:
            supported_methods.extend(["CARD", "DEBIT_CARD", "CREDIT_CARD"])
        if nb_on:
            supported_methods.append("NETBANKING")
        if emi_on:
            supported_methods.append("EMI")
        if cardless_on and cardless_providers:
            supported_methods.append("CARDLESS_EMI")
        supported_methods.append("COD")

    s2s_v2_on = bool(configured and settings.RAZORPAY_S2S_JSON_V2_ENABLED)
    result = {
        "online_enabled": configured,
        "cod_enabled": True,
        "mode": mode,
        "upi_intent_enabled": configured,
        "upi_qr_enabled": configured,
        "s2s_json_v2_enabled": s2s_v2_on,
        "s2s_upi_intent_enabled": s2s_v2_on,
        "s2s_netbanking_enabled": s2s_v2_on and nb_on,
        "cards_enabled": cards_on,
        "debit_card_enabled": debit_on,
        "credit_card_enabled": credit_on,
        "netbanking_enabled": nb_on,
        "netbanking_banks": nb_banks,
        "emi_enabled": emi_on,
        "credit_card_emi_enabled": bool(emi_on and credit_on),
        "debit_card_emi_enabled": bool(emi_on and debit_on),
        "emi_min_amount_inr": 3000,
        "emi_providers": emi_providers,
        "emi_plans": locals().get("emi_plans", []),
        "cardless_emi_enabled": cardless_on and len(cardless_providers) > 0,
        "cardless_emi_providers": cardless_providers,
        "saved_cards_enabled": bool(configured and settings.RAZORPAY_SAVED_CARDS_ENABLED),
        "saved_cards_status": (
            "ACTIVE" if (configured and settings.RAZORPAY_SAVED_CARDS_ENABLED) else "PENDING_PROVIDER_ACTIVATION"
        ),
        "no_cost_emi_enabled": bool(configured and settings.RAZORPAY_NO_COST_EMI_ENABLED and emi_on),
        "split_payments_enabled": False,
        "supported_methods": supported_methods,
        "source": source,
    }
    _CAPABILITIES_CACHE["ts"] = now
    _CAPABILITIES_CACHE["data"] = dict(result)
    return result


@router.get("/capabilities")
async def get_payment_capabilities(force_refresh: bool = False):
    """Returns verified Razorpay payment method capabilities and tokenization activation status."""
    return await resolve_razorpay_capabilities(force_refresh=force_refresh)


@router.get("/status")
async def get_payment_gateway_status():
    """
    Status endpoint for frontend payment gateway availability check.
    Exposes gateway availability, public Key ID, and verified method capabilities.
    """
    caps = await resolve_razorpay_capabilities()
    configured = caps["online_enabled"]
    mode = caps["mode"]
    return {
        **caps,
        "default_method": "COD",
        "is_live_mode": mode == "live",
        "webhook_configured": is_razorpay_webhook_configured(),
        "key_id": settings.RESOLVED_RAZORPAY_KEY_ID if configured else None,
        "merchant_upi_id": None,
        "merchant_name": settings.MERCHANT_NAME,
        "message": (
            f"Online payment gateway active ({mode} mode)"
            if configured
            else "Online payments unconfigured. Cash on Delivery (COD) is 100% operational."
        ),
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

def _is_safe_razorpay_poll_url(url: str) -> bool:
    try:
        parsed = urlparse((url or "").strip())
        return (
            parsed.scheme == "https"
            and parsed.hostname == "api.razorpay.com"
            and parsed.path.startswith("/v1/payments/")
        )
    except Exception:
        return False


def _parse_s2s_next_actions(body: dict) -> Dict[str, Optional[str]]:
    """Extracts dynamic next actions (intent / poll / redirect) from Razorpay S2S JSON V2 responses."""
    intent_url: Optional[str] = None
    poll_url: Optional[str] = None
    redirect_url: Optional[str] = None
    next_items = body.get("next") if isinstance(body.get("next"), list) else []
    for item in next_items:
        if not isinstance(item, dict):
            continue
        action = str(item.get("action") or "").strip().lower()
        raw_url = str(item.get("url") or "").strip()
        if not raw_url:
            continue
        low_url = raw_url.lower()
        if action == "intent" and (low_url.startswith("upi://") or low_url.startswith("intent://")):
            intent_url = raw_url
        elif action == "poll" and _is_safe_razorpay_poll_url(raw_url):
            poll_url = raw_url
        elif action == "redirect" and low_url.startswith("https://"):
            redirect_url = raw_url
    # Some legacy V1 /create/upi responses return a top-level link field.
    if not intent_url:
        legacy_link = (
            body.get("link")
            or body.get("intent_url")
            or (body["data"].get("link") if isinstance(body.get("data"), dict) else None)
        )
        if isinstance(legacy_link, str):
            low_l = legacy_link.strip().lower()
            if low_l.startswith("upi://") or low_l.startswith("intent://"):
                intent_url = legacy_link.strip()
    return {
        "intent_url": intent_url,
        "poll_url": poll_url,
        "redirect_url": redirect_url,
    }


def _read_s2s_meta(order: Order) -> Dict[str, Any]:
    raw = getattr(order, "razorpay_method_detail", None)
    if not raw or not isinstance(raw, str):
        return {}
    try:
        parsed = json.loads(raw)
        return parsed if isinstance(parsed, dict) else {}
    except Exception:
        return {}


def _merge_s2s_meta(order: Order, patch: Dict[str, Any]) -> str:
    merged = _read_s2s_meta(order)
    merged.update(patch)
    return json.dumps(merged, ensure_ascii=False)


def _derive_public_callback_base(request: Request) -> str:
    env_base = (os.getenv("PUBLIC_API_BASE_URL") or "").strip().rstrip("/")
    if env_base.startswith("https://"):
        return env_base
    proto = (request.headers.get("x-forwarded-proto") or request.url.scheme or "https").split(",")[0].strip()
    host = (request.headers.get("x-forwarded-host") or request.headers.get("host") or request.url.netloc or "").split(",")[0].strip()
    if host and not host.startswith(("127.0.0.1", "localhost")):
        return f"https://{host}"
    return "https://gaonbazaar-village-1.onrender.com"


async def _run_single_s2s_probe(client: httpx.AsyncClient, key_id: str, key_secret: str, path: str, payload: dict) -> Dict[str, Any]:
    probe_out: Dict[str, Any] = {"endpoint": path, "supported": False}
    p_res = await client.post(
        f"https://api.razorpay.com/v1{path}",
        auth=(key_id, key_secret),
        json=payload,
    )
    probe_out["http_status"] = p_res.status_code
    probe_out["req_id"] = p_res.headers.get("x-razorpay-request-id") or p_res.headers.get("request-id") or "-"
    p_body = p_res.json() if p_res.headers.get("content-type", "").startswith("application/json") else {}
    if isinstance(p_body, dict):
        probe_out["response_keys"] = sorted(p_body.keys())
        actions = _parse_s2s_next_actions(p_body)
        next_names = [
            str(x.get("action") or "").lower()
            for x in (p_body.get("next") or [])
            if isinstance(x, dict) and x.get("action")
        ]
        if next_names:
            probe_out["next_actions"] = next_names
        if actions["intent_url"]:
            probe_out["has_upi_link"] = True
            probe_out["link_scheme"] = actions["intent_url"].lower().split(":", 1)[0] + "://"
            probe_out["supported"] = True
        else:
            probe_out["has_upi_link"] = False
        if actions["poll_url"]:
            probe_out["has_poll_url"] = True
        if actions["redirect_url"]:
            probe_out["has_redirect_url"] = True
            probe_out["supported"] = True
        err_obj = p_body.get("error") if isinstance(p_body.get("error"), dict) else None
        if err_obj:
            probe_out["error_code"] = err_obj.get("code")
            probe_out["error_description"] = err_obj.get("description")
            probe_out["error_reason"] = err_obj.get("reason")
    return probe_out


@router.get("/diagnostic")
async def get_payment_gateway_diagnostic(
    probe_s2s_upi: bool = False,
    probe_s2s_v2: bool = False,
    x_admin_key: Optional[str] = Header(None, alias="X-Admin-Key"),
    authorization: Optional[str] = Header(None)
):
    """Admin-only diagnostic endpoint to check gateway presence, handshake, and optional S2S UPI Intent support without exposing secrets."""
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
    s2s_upi_probe: Optional[Dict[str, Any]] = None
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

                if probe_s2s_upi or probe_s2s_v2:
                    s2s_upi_probe = {"supported": False}
                    try:
                        probe_order_res = await client.post(
                            "https://api.razorpay.com/v1/orders",
                            auth=(key_id, key_secret),
                            json={
                                "amount": 100,
                                "currency": "INR",
                                "receipt": "s2s_upi_probe",
                                "payment_capture": 0,
                                "notes": {"purpose": "s2s_upi_intent_diagnostic"},
                            },
                        )
                        s2s_upi_probe["order_create_status"] = probe_order_res.status_code
                        if probe_order_res.status_code in (200, 201):
                            probe_oid = probe_order_res.json().get("id")
                            legacy_upi_probe = await _run_single_s2s_probe(
                                client,
                                key_id,
                                key_secret,
                                "/payments/create/upi",
                                {
                                    "amount": 100,
                                    "currency": "INR",
                                    "order_id": probe_oid,
                                    "email": "probe@apnagaonbazaar.in",
                                    "contact": "9999999999",
                                    "method": "upi",
                                    "upi": {"flow": "intent"},
                                },
                            )
                            s2s_upi_probe.update(legacy_upi_probe)
                            if probe_s2s_v2:
                                v2_upi_probe = await _run_single_s2s_probe(
                                    client,
                                    key_id,
                                    key_secret,
                                    "/payments/create/json",
                                    {
                                        "amount": 100,
                                        "currency": "INR",
                                        "order_id": probe_oid,
                                        "email": "probe@apnagaonbazaar.in",
                                        "contact": "9999999999",
                                        "method": "upi",
                                        "description": "S2S V2 UPI probe",
                                        "upi": {"flow": "intent", "expiry_time": 5},
                                    },
                                )
                                v2_nb_probe = await _run_single_s2s_probe(
                                    client,
                                    key_id,
                                    key_secret,
                                    "/payments/create/json",
                                    {
                                        "amount": 100,
                                        "currency": "INR",
                                        "order_id": probe_oid,
                                        "email": "probe@apnagaonbazaar.in",
                                        "contact": "9999999999",
                                        "callback_url": "https://gaonbazaar-village-1.onrender.com/api/v1/payments/s2s/callback",
                                        "ip": "127.0.0.1",
                                        "method": "netbanking",
                                        "bank": "SBIN",
                                    },
                                )
                                s2s_upi_probe["v2_json_upi_intent"] = v2_upi_probe
                                s2s_upi_probe["v2_json_netbanking_sbin"] = v2_nb_probe
                                s2s_upi_probe["v2_fully_supported"] = bool(
                                    v2_upi_probe.get("supported") and v2_nb_probe.get("supported")
                                )
                        else:
                            err_c, err_d, req_i = _extract_razorpay_error_info(probe_order_res)
                            s2s_upi_probe["error_code"] = err_c
                            s2s_upi_probe["error_description"] = err_d
                            s2s_upi_probe["req_id"] = req_i
                    except Exception as pe:
                        s2s_upi_probe["exception"] = type(pe).__name__
        except Exception as e:
            gateway_handshake = f"error_{type(e).__name__}"

    out = {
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
    if s2s_upi_probe is not None:
        out["s2s_upi_probe"] = s2s_upi_probe
    return out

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
        resp = await _razorpay_http_request(
            "POST",
            "/customers",
            json_body=payload,
            timeout=_RAZORPAY_FAST_TIMEOUT,
        )
        if resp.status_code in (200, 201):
            cust_id = resp.json().get("id")
            if cust_id:
                user.razorpay_customer_id = str(cust_id)
                await db.commit()
                return str(cust_id), None
        _err_code, err_desc, _req_id = _extract_razorpay_error_info(resp)
        return None, f"HTTP {resp.status_code}{(': ' + err_desc) if err_desc else ''}"
    except Exception as exc:
        return None, f"network_error: {type(exc).__name__}"


async def _create_razorpay_customer_remote(
    *,
    name: str,
    phone: str,
    email: Optional[str],
) -> tuple[Optional[str], Optional[str]]:
    """Creates/fetches a Razorpay customer ID without holding any DB session open."""
    if not is_razorpay_configured():
        return None, "gateway_unconfigured"
    phone_digits = re.sub(r"\D", "", phone or "")[-10:]
    payload = {
        "name": (name or "Customer").strip() or "Customer",
        "contact": f"+91{phone_digits}" if phone_digits else "",
        "fail_existing": "0",
    }
    if email:
        payload["email"] = email
    try:
        resp = await _razorpay_http_request(
            "POST",
            "/customers",
            json_body=payload,
            timeout=_RAZORPAY_FAST_TIMEOUT,
        )
        if resp.status_code in (200, 201):
            cust_id = resp.json().get("id")
            if cust_id:
                return str(cust_id), None
        _err_code, err_desc, _req_id = _extract_razorpay_error_info(resp)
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

    if order.customer_id != user_id and payload.get("role") not in ("admin", "super_admin"):
        raise HTTPException(status_code=403, detail="Not authorized to pay for this order")

    if order.customer_id == user_id:
        u_res = await db.execute(select(User).where(User.id == user_id))
        cust_user = u_res.scalars().first()
        if cust_user:
            await expire_old_cancel_warnings(db, cust_user)
            blocked, _rtype, r_reason = is_user_ordering_blocked(cust_user)
            if blocked:
                raise HTTPException(
                    status_code=status.HTTP_403_FORBIDDEN,
                    detail=r_reason or "New order placement is temporarily restricted on your account. Active orders and support remain available.",
                )

    if is_reviewer_payload(payload) or is_reviewer_order_id(order.id):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Live Razorpay charges are disabled for the Play review sandbox account. Use the isolated Reviewer Demo Online Payment flow."
        )

    if order.payment_status == "PAID":
        raise HTTPException(status_code=400, detail="Order is already paid")

    if order.status in ["CANCELLED", "DELIVERED"]:
        raise HTTPException(status_code=400, detail=f"Cannot create payment for {order.status.lower()} order")

    # Geofence check & Order Total Recalculation (Part 1 & Part 3)
    store_lat = order.store.latitude if order.store else None
    store_lon = order.store.longitude if order.store else None
    addr_lat = order.delivery_latitude if getattr(order, "delivery_latitude", None) is not None else (order.delivery_address.latitude if order.delivery_address else None)
    addr_lon = order.delivery_longitude if getattr(order, "delivery_longitude", None) is not None else (order.delivery_address.longitude if order.delivery_address else None)

    if store_lat is not None and store_lon is not None and addr_lat is not None and addr_lon is not None:
        from app.services.geo_service import is_within_service_radius, resolve_store_delivery_radius_km
        max_km = resolve_store_delivery_radius_km(order.store, fallback_km=settings.MAX_DELIVERY_RADIUS_KM)
        max_km_label = int(max_km) if float(max_km).is_integer() else max_km
        is_serv, dist_km = is_within_service_radius(store_lat, store_lon, addr_lat, addr_lon, max_radius_km=max_km)
        if not is_serv:
            raise HTTPException(
                status_code=400,
                detail=f"Out of delivery area. We currently deliver within {max_km_label} km of the store."
            )
        # Recalculate subtotal, delivery fee, platform fee, and online total amount (₹0 COD handling fee)
        # Keep in local variables so no dirty DB writes are flushed before Razorpay responds.
        subtotal = sum((itm.customer_price if itm.customer_price is not None else itm.unit_price) * itm.quantity for itm in order.items) if order.items else order.subtotal
        calc_subtotal = round(subtotal, 2)
        if getattr(order, "offer_tag", None) and float(order.delivery_fee or 0.0) == 0.0:
            calc_delivery_fee = 0.0
        else:
            calc_delivery_fee = calculate_delivery_fee(dist_km)
        calc_platform_fee = float(order.platform_fee if order.platform_fee is not None else 5.0)
        calc_total_amount = round(calc_subtotal + calc_delivery_fee + calc_platform_fee, 2)
        calc_runner_payout = calculate_runner_payout(dist_km)
    else:
        calc_subtotal = round(float(order.subtotal or 0.0), 2)
        calc_delivery_fee = float(order.delivery_fee or 0.0)
        calc_platform_fee = float(order.platform_fee if order.platform_fee is not None else 5.0)
        calc_total_amount = round(calc_subtotal + calc_delivery_fee + calc_platform_fee, 2)
        calc_runner_payout = order.runner_payout

    amount_paise = int(round(calc_total_amount * 100))
    if amount_paise <= 0:
        raise HTTPException(status_code=400, detail="Invalid order amount for online payment")

    ord_id = order.id
    ord_customer_id = order.customer_id
    ord_submethod_u = (getattr(order, "payment_submethod", None) or "").strip().upper()
    is_upi_order = ord_submethod_u == "UPI" or ord_submethod_u.startswith("UPI_")
    prior_rzp_order_id = order.payment_order_id
    cust_for_rzp = None
    if ord_customer_id and not is_upi_order:
        cust_for_rzp = (await db.execute(select(User).where(User.id == ord_customer_id))).scalars().first()
    existing_rzp_cust_id = getattr(cust_for_rzp, "razorpay_customer_id", None) if cust_for_rzp else None
    cust_name_snap = (getattr(cust_for_rzp, "name", None) or "Customer") if cust_for_rzp else "Customer"
    cust_phone_snap = (getattr(cust_for_rzp, "phone", None) or "") if cust_for_rzp else ""
    cust_email_snap = getattr(cust_for_rzp, "email", None) if cust_for_rzp else None

    # Release the read-only DB connection back to QueuePool before any outbound Razorpay HTTP call.
    await db.commit()

    # Prevent duplicate charge if a prior pending payment order already captured via Razorpay
    if prior_rzp_order_id:
        try:
            existing_payments = await fetch_razorpay_order_payments(prior_rzp_order_id, timeout_read=6.0)
            items_list = existing_payments.get("items") if isinstance(existing_payments, dict) else []
            for p_ent in (items_list or []):
                if p_ent.get("status") == "captured" and int(p_ent.get("amount") or 0) == amount_paise and (p_ent.get("currency") or "INR") == "INR":
                    now = datetime.now(timezone.utc)
                    ord_re = (
                        await db.execute(select(Order).options(selectinload(Order.items)).where(Order.id == ord_id))
                    ).scalars().first()
                    if ord_re and ord_re.payment_status != "PAID":
                        ord_re.payment_status = "PAID"
                        ord_re.payment_method = "ONLINE"
                        ord_re.collection_mode = "RAZORPAY"
                        ord_re.transaction_id = p_ent.get("id")
                        rzp_m = (p_ent.get("method") or "").strip().upper()[:40] or None
                        if rzp_m:
                            ord_re.payment_submethod = rzp_m
                        if ord_re.status == "PLACED":
                            ord_re.status = "CONFIRMED"
                        apply_vendor_online_deduction(
                            ord_re,
                            razorpay_fee_paise=p_ent.get("fee"),
                            razorpay_tax_paise=p_ent.get("tax"),
                            payment_method_detail=p_ent.get("method"),
                        )
                        db.add(OrderTimeline(
                            order_id=ord_re.id,
                            status=ord_re.status,
                            title="ऑनलाइन भुगतान पुष्ट (Payment Reconciled from Razorpay)",
                            description=f"Existing captured Razorpay Payment ID: {p_ent.get('id')}",
                            timestamp=now,
                        ))
                        await db.commit()
                    raise HTTPException(status_code=400, detail="Order is already paid")
        except HTTPException:
            raise
        except Exception as exc:
            logger.warning("[Razorpay] prior payment check skipped order_id=%s err=%s", ord_id, type(exc).__name__)

    rzp_cust_id = existing_rzp_cust_id
    new_rzp_cust_id: Optional[str] = None
    if ord_customer_id and not rzp_cust_id and cust_for_rzp is not None and not settings.TESTING:
        rzp_cust_id, cust_err = await _create_razorpay_customer_remote(
            name=cust_name_snap,
            phone=cust_phone_snap,
            email=cust_email_snap,
        )
        if rzp_cust_id:
            new_rzp_cust_id = rzp_cust_id
        elif cust_err:
            logger.info("[Razorpay] customer ensure skipped order_id=%s reason=%s", ord_id, cust_err)

    rzp_order_id = None
    rzp_req_id = "-"
    order_payload = {
        "amount": amount_paise,
        "currency": "INR",
        "receipt": f"rcpt_{ord_id[:8]}",
        "payment_capture": 1,
        "notes": {"order_id": ord_id},
    }
    if rzp_cust_id:
        order_payload["customer_id"] = rzp_cust_id

    if settings.TESTING and _get_razorpay_sdk():
        try:
            client = get_razorpay_client()
            rzp_order = await asyncio.to_thread(client.order.create, order_payload)
            rzp_order_id = rzp_order.get("id")
        except Exception as e:
            logger.warning("[Razorpay] SDK test order.create error order_id=%s err=%s", ord_id, e)
            raise HTTPException(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                detail="Payment gateway communication failed. Please choose Cash on Delivery (COD)."
            )
    else:
        try:
            resp = await _razorpay_http_request("POST", "/orders", json_body=order_payload)
            if resp.status_code == 400 and "customer_id" in order_payload:
                err_code, err_desc, rzp_req_id = _extract_razorpay_error_info(resp)
                if "customer" in err_desc.lower() or "customer_id" in err_desc.lower():
                    logger.warning(
                        "[Razorpay] retrying order.create without customer_id order_id=%s req_id=%s err=%s",
                        ord_id, rzp_req_id, err_desc,
                    )
                    order_payload.pop("customer_id", None)
                    rzp_cust_id = None
                    new_rzp_cust_id = None
                    resp = await _razorpay_http_request("POST", "/orders", json_body=order_payload)
            if resp.status_code != 200:
                err_code, err_desc, rzp_req_id = _extract_razorpay_error_info(resp)
                upstream_status = (
                    status.HTTP_502_BAD_GATEWAY
                    if 400 <= resp.status_code < 500
                    else status.HTTP_503_SERVICE_UNAVAILABLE
                )
                detail_msg = (
                    f"Payment gateway rejected the request ({err_desc}). Please retry or choose Cash on Delivery (COD)."
                    if 400 <= resp.status_code < 500 and err_desc
                    else "Payment gateway communication failed. Please retry or choose Cash on Delivery (COD)."
                )
                raise HTTPException(status_code=upstream_status, detail=detail_msg)
            rzp_req_id = resp.headers.get("x-razorpay-request-id") or resp.headers.get("request-id") or "-"
            rzp_data = resp.json()
            rzp_order_id = rzp_data["id"]
        except HTTPException:
            raise
        except httpx.TimeoutException:
            raise HTTPException(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                detail="Online payment gateway timed out. Please retry or choose Cash on Delivery (COD)."
            )
        except httpx.RequestError:
            raise HTTPException(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                detail="Online payment gateway unreachable. Please choose Cash on Delivery (COD)."
            )

    logger.info(
        "[Razorpay] order.create ok order_id=%s rzp_order_id=%s amount_paise=%d req_id=%s",
        ord_id, rzp_order_id, amount_paise, rzp_req_id,
    )

    if new_rzp_cust_id and ord_customer_id:
        await db.execute(
            update(User)
            .where(User.id == ord_customer_id, User.razorpay_customer_id.is_(None))
            .values(razorpay_customer_id=new_rzp_cust_id)
        )

    res_init = await db.execute(
        update(Order)
        .where(
            Order.id == ord_id,
            Order.payment_status != "PAID",
            ~Order.status.in_(["CANCELLED", "DELIVERED"]),
        )
        .values(
            payment_order_id=rzp_order_id,
            payment_method="ONLINE",
            collection_mode="RAZORPAY",
            subtotal=calc_subtotal,
            delivery_fee=calc_delivery_fee,
            platform_fee=calc_platform_fee,
            cod_fee=0.0,
            total_amount=calc_total_amount,
            runner_payout=calc_runner_payout,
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
        order_id=ord_id,
        amount=amount_paise,
        currency="INR",
        key_id=settings.RESOLVED_RAZORPAY_KEY_ID,
        name="Apna GaonBazaar",
        description=f"Order #{ord_id[:8]} payment",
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
    if settings.TESTING and _get_razorpay_sdk():
        try:
            client = get_razorpay_client()
            fetched = await asyncio.to_thread(client.payment.fetch, razorpay_payment_id)
            if isinstance(fetched, dict) and fetched.get("status") == "authorized":
                fetched = await asyncio.to_thread(
                    client.payment.capture,
                    razorpay_payment_id,
                    expected_amount_paise,
                    {"currency": "INR"},
                )
        except HTTPException:
            raise
        except Exception as e:
            logger.warning("[Razorpay] SDK test payment fetch failed payment_id=%s err=%s", razorpay_payment_id, e)
            raise HTTPException(
                status_code=status.HTTP_502_BAD_GATEWAY,
                detail="Unable to verify payment status with Razorpay gateway."
            )
    else:
        try:
            resp = await _razorpay_http_request("GET", f"/payments/{razorpay_payment_id}")
            if resp.status_code != 200:
                raise HTTPException(
                    status_code=status.HTTP_502_BAD_GATEWAY,
                    detail="Unable to verify payment status with Razorpay gateway."
                )
            fetched = resp.json()
            if fetched.get("status") == "authorized":
                cap_res = await _razorpay_http_request(
                    "POST",
                    f"/payments/{razorpay_payment_id}/capture",
                    json_body={"amount": expected_amount_paise, "currency": "INR"},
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

    rzp_method = (fetched.get("method") or "").strip().lower() or None
    method_meta = {
        "method": rzp_method,
        "card_type": (fetched.get("card") or {}).get("type") if isinstance(fetched.get("card"), dict) else None,
        "card_network": (fetched.get("card") or {}).get("network") if isinstance(fetched.get("card"), dict) else None,
        "bank": fetched.get("bank"),
        "emi": fetched.get("emi"),
        "emi_plan_id": (fetched.get("emi") or {}).get("plan_id") if isinstance(fetched.get("emi"), dict) else None,
    }
    return {
        "fee_paise": fetched.get("fee"),
        "tax_paise": fetched.get("tax"),
        "method": rzp_method,
        "method_detail_json": json.dumps({k: v for k, v in method_meta.items() if v is not None}),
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
    if order.customer_id != user_id and role not in ("admin", "super_admin"):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Not authorized to verify payment for this order"
        )
    if is_reviewer_payload(payload) or is_reviewer_order_id(order.id):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Live Razorpay payment verification is disabled for the Play review sandbox account."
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
    if _get_razorpay_sdk():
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
    await db.commit()  # Release read connection back to QueuePool before outbound Razorpay HTTP
    gateway_meta = await _fetch_and_validate_razorpay_payment(
        razorpay_payment_id=data.razorpay_payment_id,
        expected_order_id=data.razorpay_order_id,
        expected_amount_paise=expected_paise,
    )
    logger.info(
        "[Razorpay] verify captured order_id=%s rzp_order_id=%s rzp_payment_id=%s method=%s",
        order.id, data.razorpay_order_id, data.razorpay_payment_id, gateway_meta.get("method") or "-",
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
        payment_method_detail=gateway_meta.get("method"),
        razorpay_method_detail_json=gateway_meta.get("method_detail_json"),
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
        select(Order).options(selectinload(Order.items)).where((Order.id == data.order_id) | (Order.order_id == data.order_id))
    )
    order = res.scalars().first()
    if not order:
        raise HTTPException(status_code=404, detail="Order not found")

    if order.status == "CANCELLED":
        raise HTTPException(status_code=400, detail="Cannot confirm payment for cancelled order")

    is_admin_qr_cod = (
        (order.payment_method or "").upper() == "COD"
        and (order.collection_mode or "").upper() == "ADMIN_QR"
    )
    if (order.payment_method or "").upper() == "COD" and not is_admin_qr_cod:
        raise HTTPException(
            status_code=400,
            detail="Order is Cash on Delivery (CASH). Confirm digital UPI/QR only for ADMIN_QR or online orders.",
        )

    clean_bank_ref = (data.bank_reference or "").strip().upper()
    if len(clean_bank_ref) < 6:
        raise HTTPException(
            status_code=400,
            detail="Verified bank transaction reference / UTR (at least 6 characters) is required to confirm payment.",
        )
    if data.verified_amount is not None and abs(float(data.verified_amount) - float(order.total_amount or 0.0)) > 0.01:
        raise HTTPException(
            status_code=400,
            detail=f"Verified amount mismatch: expected ₹{order.total_amount:.2f}, got ₹{data.verified_amount:.2f}",
        )

    now = datetime.now(timezone.utc)
    if is_admin_qr_cod:
        order.payment_status = "PAID"
        order.payment_method = "COD"
        order.collection_mode = "ADMIN_QR"
        order.transaction_id = clean_bank_ref
        order.online_gateway_fee = 0.0
        order.vendor_processing_deduction = 0.0
        order.vendor_processing_gst = 0.0
        order.deduction_policy_version = None
        timeline_title = "Admin QR भुगतान बैंक द्वारा सत्यापित (Admin QR Payment Confirmed by Admin/Bank)"
    else:
        order.payment_status = "PAID"
        order.payment_method = "ONLINE"
        order.collection_mode = order.collection_mode or "RAZORPAY"
        order.status = "CONFIRMED" if order.status == "PLACED" else order.status
        order.transaction_id = clean_bank_ref
        apply_vendor_online_deduction(order)
        timeline_title = "UPI भुगतान बैंक द्वारा पुष्ट (UPI Payment Confirmed by Admin/Bank)"

    timeline_entry = OrderTimeline(
        order_id=order.id,
        status=order.status,
        title=timeline_title,
        description=f"Verified credit: ₹{order.total_amount:.2f}. Ref: {clean_bank_ref}. Notes: {data.notes or 'Bank statement verified'}",
        timestamp=now
    )
    db.add(timeline_entry)
    db.add(AuditLog(
        actor_id=payload.get("sub") or "admin",
        actor_role=payload.get("role") or "admin",
        action="ADMIN_QR_PAYMENT_CONFIRMED" if is_admin_qr_cod else "UPI_PAYMENT_CONFIRMED",
        target_type="ORDER",
        target_id=order.id,
        details=f"Confirmed {order.collection_mode} payment ₹{order.total_amount:.2f} with ref {clean_bank_ref}",
    ))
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


async def _reconcile_order_with_razorpay(
    db: AsyncSession,
    order: Order,
    *,
    verified_payment_id: Optional[str] = None,
) -> Order:
    """Safely reconciles an unpaid online order via returned S2S poll URL (if SSRF-safe), verified payment id, or Orders Payments API."""
    if (
        (order.payment_method or "COD").upper() == "COD"
        or (order.payment_status or "").upper() in ("PAID", "REFUNDED", "PARTIALLY_REFUNDED")
        or is_reviewer_order_id(order.id)
        or not order.payment_order_id
        or str(order.payment_order_id or "").startswith("rev_demo_")
        or not is_razorpay_configured()
    ):
        return order

    try:
        rzp_order_id = order.payment_order_id
        s2s_meta = _read_s2s_meta(order)
        poll_url = str(s2s_meta.get("s2s_poll_url") or "").strip()
        fallback_pay_id = str(verified_payment_id or s2s_meta.get("s2s_payment_id") or "").strip()
        expected_paise = int(round((order.total_amount or 0.0) * 100))
        now = datetime.now(timezone.utc)
        await db.commit()  # Release read connection back to QueuePool before outbound Razorpay HTTP

        poll_path: Optional[str] = None
        if poll_url and _is_safe_razorpay_poll_url(poll_url):
            poll_path = urlparse(poll_url).path.removeprefix("/v1")
        elif fallback_pay_id and re.fullmatch(r"pay_[A-Za-z0-9]+", fallback_pay_id):
            poll_path = f"/payments/{fallback_pay_id}"

        if poll_path and poll_path.startswith("/payments/"):
            p_resp = await _razorpay_http_request("GET", poll_path, timeout=_RAZORPAY_FAST_TIMEOUT)
            if p_resp.status_code == 200 and isinstance(p_resp.json(), dict):
                p_ent = p_resp.json()
                p_status = (p_ent.get("status") or "").lower()
                p_oid = p_ent.get("order_id")
                if (
                    (not p_oid or p_oid == rzp_order_id)
                    and int(p_ent.get("amount") or 0) == expected_paise
                    and (p_ent.get("currency") or "INR") == "INR"
                ):
                    if p_status == "authorized":
                        cap_res = await _razorpay_http_request(
                            "POST",
                            f"/payments/{p_ent.get('id')}/capture",
                            json_body={"amount": expected_paise, "currency": "INR"},
                            timeout=_RAZORPAY_FAST_TIMEOUT,
                        )
                        if cap_res.status_code in (200, 201) and isinstance(cap_res.json(), dict):
                            p_ent = cap_res.json()
                            p_status = (p_ent.get("status") or "").lower()
                    if p_status == "captured":
                        _upd, final_ord = await _mark_order_paid_atomic(
                            db,
                            order,
                            razorpay_payment_id=p_ent.get("id"),
                            razorpay_order_id=rzp_order_id,
                            timeline_title="ऑनलाइन भुगतान पुष्ट (Verified via Razorpay S2S Poll)",
                            timeline_description=f"Captured Razorpay Payment ID: {p_ent.get('id')}",
                            now=now,
                            fee_paise=p_ent.get("fee"),
                            tax_paise=p_ent.get("tax"),
                            payment_method_detail=(p_ent.get("method") or "").strip().lower() or None,
                        )
                        return final_ord
                    if p_status == "failed":
                        if order.payment_status != "FAILED":
                            order.payment_status = "FAILED"
                            await db.commit()
                        return order

        rzp_res = await fetch_razorpay_order_payments(rzp_order_id, timeout_read=6.0)
        items_list = rzp_res.get("items") if isinstance(rzp_res, dict) else []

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
                    razorpay_order_id=rzp_order_id,
                    timeline_title="ऑनलाइन भुगतान पुष्ट (Reconciled via Razorpay)",
                    timeline_description=f"Captured Razorpay Payment ID: {p_ent.get('id')}",
                    now=now,
                    fee_paise=p_ent.get("fee"),
                    tax_paise=p_ent.get("tax"),
                    payment_method_detail=(p_ent.get("method") or "").strip().lower() or None,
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
        logger.warning("[Razorpay] reconcile skipped order_id=%s err=%s", order.id, exc)
    return order


class S2SUpiIntentRequest(BaseModel):
    order_id: str


class S2SNetbankingRequest(BaseModel):
    order_id: str
    bank_code: str


async def _ensure_order_rzp_id_for_s2s(db: AsyncSession, order: Order, customer_user: Optional[User]) -> str:
    if order.payment_order_id:
        return order.payment_order_id
    amount_paise = int(round(float(order.total_amount or 0.0) * 100))
    if amount_paise <= 0:
        raise HTTPException(status_code=400, detail="Invalid order amount for online payment")
    ord_id = order.id
    await db.commit()  # Release DB connection before outbound Razorpay HTTP
    inline = await create_razorpay_order_inline_for_new_order(
        order_id=ord_id,
        amount_paise=amount_paise,
        payment_submethod="UPI",
        customer_id_existing=getattr(customer_user, "razorpay_customer_id", None) if customer_user else None,
        customer_name=(getattr(customer_user, "name", None) or "Customer") if customer_user else "Customer",
        customer_phone=(getattr(customer_user, "phone", None) or "") if customer_user else "",
        customer_email=getattr(customer_user, "email", None) if customer_user else None,
    )
    if not inline or not inline.get("razorpay_order_id"):
        raise HTTPException(status_code=502, detail="Unable to create Razorpay order for S2S payment.")
    rzp_oid = str(inline["razorpay_order_id"])
    await db.execute(update(Order).where(Order.id == ord_id).values(payment_order_id=rzp_oid))
    await db.commit()
    order.payment_order_id = rzp_oid
    return rzp_oid


@router.post("/s2s/upi-intent")
async def create_s2s_upi_intent(
    req: S2SUpiIntentRequest,
    request: Request,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """Documented Razorpay S2S JSON V2 direct UPI Intent initiation (gated by RAZORPAY_S2S_JSON_V2_ENABLED)."""
    if not settings.RAZORPAY_S2S_JSON_V2_ENABLED:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="S2S_JSON_V2_NOT_ENABLED: Razorpay S2S JSON V2 is awaiting activation on this merchant account.",
        )
    if not is_razorpay_configured():
        raise HTTPException(status_code=503, detail="Razorpay gateway is not configured.")

    user_id = payload.get("sub")
    order = (
        await db.execute(
            select(Order).options(selectinload(Order.items)).where((Order.id == req.order_id) | (Order.order_id == req.order_id))
        )
    ).scalars().first()
    if not order:
        raise HTTPException(status_code=404, detail="Order not found")
    if order.customer_id != user_id and payload.get("role") not in ("admin", "super_admin"):
        raise HTTPException(status_code=403, detail="Not authorized to pay for this order")
    if is_reviewer_payload(payload) or is_reviewer_order_id(order.id):
        raise HTTPException(status_code=400, detail="Live Razorpay charges are disabled for reviewer sandbox.")
    if (order.payment_status or "").upper() == "PAID":
        raise HTTPException(status_code=400, detail="Order is already paid")
    if order.status in ("CANCELLED", "DELIVERED"):
        raise HTTPException(status_code=400, detail=f"Cannot pay for {order.status.lower()} order")
    if (order.payment_method or "COD").upper() == "COD":
        raise HTTPException(status_code=400, detail="COD order cannot initiate S2S UPI Intent directly.")

    cust_user = (await db.execute(select(User).where(User.id == order.customer_id))).scalars().first()
    rzp_oid = await _ensure_order_rzp_id_for_s2s(db, order, cust_user)
    amount_paise = int(round(float(order.total_amount or 0.0) * 100))
    raw_phone = "".join(ch for ch in (getattr(cust_user, "phone", None) or "") if ch.isdigit())
    contact = raw_phone[-10:] if len(raw_phone) >= 10 else "9999999999"
    email = (getattr(cust_user, "email", None) or "").strip()
    if "@" not in email:
        email = "customer@apnagaonbazaar.in"

    s2s_payload: Dict[str, Any] = {
        "amount": amount_paise,
        "currency": "INR",
        "order_id": rzp_oid,
        "email": email,
        "contact": contact,
        "method": "upi",
        "description": f"Order #{order.id[:8].upper()}",
        "upi": {"flow": "intent", "expiry_time": 5},
        "ip": (request.headers.get("x-forwarded-for") or (request.client.host if request.client else "127.0.0.1")).split(",")[0].strip(),
        "user_agent": (request.headers.get("user-agent") or "ApnaGaonBazaarAndroid/1.0")[:200],
    }
    resp = await _razorpay_http_request("POST", "/payments/create/json", json_body=s2s_payload, timeout=_RAZORPAY_HTTP_TIMEOUT)
    if resp.status_code not in (200, 201):
        err_c, err_d, req_i = _extract_razorpay_error_info(resp)
        raise HTTPException(
            status_code=502,
            detail=f"Razorpay S2S UPI Intent failed ({err_c or resp.status_code}): {err_d or 'Gateway rejected request'} [req_id={req_i}]",
        )
    body = resp.json() if isinstance(resp.json(), dict) else {}
    rzp_pay_id = str(body.get("razorpay_payment_id") or "").strip()
    actions = _parse_s2s_next_actions(body)
    if not rzp_pay_id or not actions["intent_url"] or not actions["poll_url"]:
        raise HTTPException(
            status_code=502,
            detail="Razorpay S2S JSON V2 response missing required next intent/poll action.",
        )

    meta_json = _merge_s2s_meta(
        order,
        {
            "s2s_flow": "upi_intent",
            "s2s_payment_id": rzp_pay_id,
            "s2s_poll_url": actions["poll_url"],
        },
    )
    await db.execute(
        update(Order)
        .where(Order.id == order.id, Order.payment_status != "PAID")
        .values(
            payment_status="PENDING_VERIFICATION",
            razorpay_method_detail=meta_json,
        )
    )
    await db.commit()
    return {
        "order_id": order.id,
        "razorpay_order_id": rzp_oid,
        "razorpay_payment_id": rzp_pay_id,
        "intent_url": actions["intent_url"],
        "poll_available": True,
        "amount_paise": amount_paise,
        "currency": "INR",
    }


@router.post("/s2s/netbanking")
async def create_s2s_netbanking(
    req: S2SNetbankingRequest,
    request: Request,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """Documented Razorpay S2S JSON V2 Netbanking initiation directly to selected bank (e.g. SBIN)."""
    if not settings.RAZORPAY_S2S_JSON_V2_ENABLED:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="S2S_JSON_V2_NOT_ENABLED: Razorpay S2S JSON V2 is awaiting activation on this merchant account.",
        )
    if not is_razorpay_configured():
        raise HTTPException(status_code=503, detail="Razorpay gateway is not configured.")

    bank_code = (req.bank_code or "").strip().upper()
    if not bank_code:
        raise HTTPException(status_code=400, detail="A valid bank_code (e.g. SBIN) is required.")

    caps = await resolve_razorpay_capabilities(force_refresh=bool(settings.TESTING))
    allowed_codes = {str(b.get("code") or "").upper() for b in (caps.get("netbanking_banks") or [])}
    if not caps.get("netbanking_enabled") or (allowed_codes and bank_code not in allowed_codes):
        raise HTTPException(status_code=400, detail=f"Bank '{bank_code}' is not supported by Razorpay Netbanking.")

    user_id = payload.get("sub")
    order = (
        await db.execute(
            select(Order).options(selectinload(Order.items)).where((Order.id == req.order_id) | (Order.order_id == req.order_id))
        )
    ).scalars().first()
    if not order:
        raise HTTPException(status_code=404, detail="Order not found")
    if order.customer_id != user_id and payload.get("role") not in ("admin", "super_admin"):
        raise HTTPException(status_code=403, detail="Not authorized to pay for this order")
    if is_reviewer_payload(payload) or is_reviewer_order_id(order.id):
        raise HTTPException(status_code=400, detail="Live Razorpay charges are disabled for reviewer sandbox.")
    if (order.payment_status or "").upper() == "PAID":
        raise HTTPException(status_code=400, detail="Order is already paid")
    if order.status in ("CANCELLED", "DELIVERED"):
        raise HTTPException(status_code=400, detail=f"Cannot pay for {order.status.lower()} order")
    if (order.payment_method or "COD").upper() == "COD":
        raise HTTPException(status_code=400, detail="COD order cannot initiate S2S Netbanking directly.")

    cust_user = (await db.execute(select(User).where(User.id == order.customer_id))).scalars().first()
    rzp_oid = await _ensure_order_rzp_id_for_s2s(db, order, cust_user)
    amount_paise = int(round(float(order.total_amount or 0.0) * 100))
    raw_phone = "".join(ch for ch in (getattr(cust_user, "phone", None) or "") if ch.isdigit())
    contact = raw_phone[-10:] if len(raw_phone) >= 10 else "9999999999"
    email = (getattr(cust_user, "email", None) or "").strip()
    if "@" not in email:
        email = "customer@apnagaonbazaar.in"

    cb_base = _derive_public_callback_base(request)
    callback_url = f"{cb_base}/api/v1/payments/s2s/callback?order_id={quote(order.id)}"
    s2s_payload: Dict[str, Any] = {
        "amount": amount_paise,
        "currency": "INR",
        "email": email,
        "contact": contact,
        "order_id": rzp_oid,
        "callback_url": callback_url,
        "ip": (request.headers.get("x-forwarded-for") or (request.client.host if request.client else "127.0.0.1")).split(",")[0].strip(),
        "user_agent": (request.headers.get("user-agent") or "ApnaGaonBazaarAndroid/1.0")[:200],
        "method": "netbanking",
        "bank": bank_code,
    }
    resp = await _razorpay_http_request("POST", "/payments/create/json", json_body=s2s_payload, timeout=_RAZORPAY_HTTP_TIMEOUT)
    if resp.status_code not in (200, 201):
        err_c, err_d, req_i = _extract_razorpay_error_info(resp)
        raise HTTPException(
            status_code=502,
            detail=f"Razorpay S2S Netbanking failed ({err_c or resp.status_code}): {err_d or 'Gateway rejected request'} [req_id={req_i}]",
        )
    body = resp.json() if isinstance(resp.json(), dict) else {}
    rzp_pay_id = str(body.get("razorpay_payment_id") or "").strip()
    actions = _parse_s2s_next_actions(body)
    if not rzp_pay_id or not actions["redirect_url"]:
        raise HTTPException(
            status_code=502,
            detail="Razorpay S2S JSON V2 Netbanking response missing required redirect URL.",
        )

    meta_json = _merge_s2s_meta(
        order,
        {
            "s2s_flow": "netbanking",
            "s2s_bank": bank_code,
            "s2s_payment_id": rzp_pay_id,
            "s2s_poll_url": actions["poll_url"],
        },
    )
    await db.execute(
        update(Order)
        .where(Order.id == order.id, Order.payment_status != "PAID")
        .values(
            payment_submethod="NETBANKING",
            payment_status="PENDING_VERIFICATION",
            razorpay_method_detail=meta_json,
        )
    )
    await db.commit()
    return {
        "order_id": order.id,
        "razorpay_order_id": rzp_oid,
        "razorpay_payment_id": rzp_pay_id,
        "bank_code": bank_code,
        "redirect_url": actions["redirect_url"],
        "amount_paise": amount_paise,
        "currency": "INR",
    }


def _s2s_callback_html(order_id: str, pay_status: str, message: str) -> HTMLResponse:
    safe_oid = html.escape(order_id)
    safe_status = html.escape(pay_status)
    safe_msg = html.escape(message)
    deep_link = f"apnagaonbazaar://payment-result?order_id={quote(order_id)}&status={quote(pay_status)}"
    safe_link = html.escape(deep_link)
    color = "#0C8346" if pay_status == "PAID" else ("#B45309" if pay_status == "PENDING_VERIFICATION" else "#DC2626")
    return HTMLResponse(
        content=(
            "<!doctype html><html><head><meta charset='utf-8'>"
            "<meta name='viewport' content='width=device-width,initial-scale=1'>"
            "<title>Apna GaonBazaar Payment</title></head>"
            "<body style='font-family:system-ui,sans-serif;text-align:center;padding:40px 20px;background:#f9fafb'>"
            f"<div style='max-width:420px;margin:0 auto;background:#fff;border-radius:16px;padding:28px;border:1px solid #e5e7eb'>"
            f"<h2 style='color:{color};margin-top:0'>Payment {safe_status}</h2>"
            f"<p style='color:#374151'>{safe_msg}</p>"
            f"<p style='font-size:12px;color:#6b7280'>Order #{safe_oid[:8].upper()}</p>"
            f"<a href='{safe_link}' style='display:inline-block;margin-top:16px;background:#0C8346;color:#fff;padding:12px 24px;border-radius:10px;text-decoration:none;font-weight:700'>Return to Apna GaonBazaar</a>"
            "</div>"
            f"<script>setTimeout(function(){{window.location.href={json.dumps(deep_link)};}},300);</script>"
            "</body></html>"
        ),
        status_code=200,
    )


@router.get("/s2s/callback", response_class=HTMLResponse)
@router.post("/s2s/callback", response_class=HTMLResponse)
async def s2s_payment_callback(
    request: Request,
    order_id: Optional[str] = None,
    db: AsyncSession = Depends(get_db),
):
    """Receives Razorpay S2S Netbanking callback, verifies HMAC-SHA256 signature & server capture, never trusting redirect params alone."""
    params: Dict[str, Any] = dict(request.query_params)
    if request.method == "POST":
        ct = (request.headers.get("content-type") or "").lower()
        try:
            if "application/json" in ct:
                body = await request.json()
                if isinstance(body, dict):
                    params.update(body)
            else:
                form = await request.form()
                for k, v in form.multi_items():
                    params[k] = v
        except Exception:
            pass

    target_oid = (order_id or str(params.get("order_id") or "")).strip()
    rzp_pay_id = str(params.get("razorpay_payment_id") or "").strip()
    rzp_order_id = str(params.get("razorpay_order_id") or "").strip()
    rzp_sig = str(params.get("razorpay_signature") or "").strip()

    order = None
    if target_oid:
        order = (
            await db.execute(select(Order).options(selectinload(Order.items)).where((Order.id == target_oid) | (Order.order_id == target_oid)))
        ).scalars().first()
    elif rzp_order_id:
        order = (
            await db.execute(select(Order).options(selectinload(Order.items)).where(Order.payment_order_id == rzp_order_id))
        ).scalars().first()
    if not order:
        return _s2s_callback_html(target_oid or "unknown", "FAILED", "Order not found. Please return to the app.")

    if (order.payment_status or "").upper() == "PAID":
        return _s2s_callback_html(order.id, "PAID", "Payment verified. Returning to Apna GaonBazaar...")

    if rzp_order_id and order.payment_order_id and rzp_order_id != order.payment_order_id:
        return _s2s_callback_html(order.id, "FAILED", "Payment order mismatch. Please return to the app.")

    if rzp_pay_id and rzp_order_id and rzp_sig and order.payment_order_id:
        expected_sig = hmac.new(
            settings.RESOLVED_RAZORPAY_KEY_SECRET.encode("utf-8"),
            f"{order.payment_order_id}|{rzp_pay_id}".encode("utf-8"),
            hashlib.sha256,
        ).hexdigest()
        if not hmac.compare_digest(expected_sig, rzp_sig):
            order.payment_status = "PENDING_VERIFICATION"
            await db.commit()
            return _s2s_callback_html(order.id, "FAILED", "Payment signature could not be verified.")

    # Never mark paid solely from callback parameters — reconcile authoritatively with Razorpay API.
    final_ord = await _reconcile_order_with_razorpay(db, order, verified_payment_id=rzp_pay_id or None)
    final_status = (final_ord.payment_status or "PENDING_VERIFICATION").upper()
    msg = (
        "Payment verified and order confirmed!"
        if final_status == "PAID"
        else (
            "Bank confirmation is still pending. Please check order status in the app."
            if final_status == "PENDING_VERIFICATION"
            else "Payment was cancelled or failed. No charge confirmed."
        )
    )
    return _s2s_callback_html(order.id, final_status, msg)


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
    if final_status == "CANCELLED":
        from app.api.v1.stores import invalidate_store_products_cache
        invalidate_store_products_cache(order.store_id)
    return {
        "order_id": final_order_id,
        "payment_status": next_payment_status,
        "status": final_status,
        "already_paid": False,
    }


class ReviewerDemoPaymentRequest(BaseModel):
    order_id: str
    outcome: str = "SUCCESS"  # SUCCESS | FAILED | CANCELLED | PENDING
    payment_submethod: Optional[str] = "UPI"
    upi_app: Optional[str] = None
    reason: Optional[str] = None


@router.post("/reviewer-demo/simulate")
async def simulate_reviewer_demo_payment(
    req: ReviewerDemoPaymentRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """
    Isolated online payment simulator strictly for verified Play Reviewer sandbox sessions.
    Never calls Razorpay SDK, never alters PartnerPayout/settlement ledgers, and blocks any
    non-reviewer caller or non-reviewer order with HTTP 403.
    """
    if not is_play_review_enabled():
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Play reviewer sandbox mode is disabled.",
        )

    user_id = payload.get("sub")
    role = (payload.get("role") or "").strip().lower()
    if not is_reviewer_payload(payload) or not is_reviewer_user_id(user_id) or role != "customer":
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Forbidden: Reviewer demo payment simulator is restricted to verified Play reviewer customer sessions.",
        )

    res = await db.execute(
        select(Order)
        .options(selectinload(Order.items), selectinload(Order.store))
        .where((Order.id == req.order_id) | (Order.order_id == req.order_id))
    )
    order = res.scalars().first()
    if not order:
        raise HTTPException(status_code=404, detail="Order not found")

    if not is_reviewer_order_id(order.id) or order.customer_id != user_id:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Forbidden: Online payment simulation is allowed only for reviewer sandbox orders.",
        )

    if order.status == "DELIVERED":
        raise HTTPException(status_code=400, detail="Cannot simulate payment on a delivered order")
    if (order.payment_status or "").upper() == "PAID":
        return {
            "status": "SUCCESS",
            "payment_status": "PAID",
            "order_status": order.status,
            "order_id": order.id,
            "payment_id": order.transaction_id,
            "demo_mode": True,
            "already_paid": True,
            "message": "Order payment is already marked PAID in sandbox.",
        }
    if (order.payment_method or "").upper() == "COD":
        raise HTTPException(status_code=400, detail="Order is set to Cash on Delivery (COD).")

    outcome = (req.outcome or "SUCCESS").strip().upper()
    if outcome not in ("SUCCESS", "FAILED", "CANCELLED", "PENDING"):
        raise HTTPException(
            status_code=400,
            detail="Unsupported simulation outcome. Use SUCCESS, FAILED, CANCELLED, or PENDING.",
        )

    allowed_submethods = {"UPI", "CARD", "DEBIT_CARD", "CREDIT_CARD", "NETBANKING", "EMI", "CARDLESS_EMI"}
    raw_sub = (req.payment_submethod or order.payment_submethod or "UPI").strip().upper()
    if raw_sub.startswith("UPI"):
        submethod = raw_sub[:40]
    elif raw_sub in allowed_submethods:
        submethod = raw_sub
    else:
        submethod = "UPI"
    upi_note = f" ({req.upi_app.strip()})" if req.upi_app and req.upi_app.strip() else ""
    now = datetime.now(timezone.utc)
    demo_rzp_order_id = order.payment_order_id or f"rev_demo_ord_{secrets.token_hex(6)}"

    if outcome == "SUCCESS":
        if order.status == "CANCELLED":
            raise HTTPException(status_code=400, detail="Cannot mark a cancelled order as paid")
        demo_pay_id = f"rev_demo_pay_{secrets.token_hex(6)}"
        next_status = "CONFIRMED" if order.status == "PLACED" else order.status
        order.payment_status = "PAID"
        order.status = next_status
        order.payment_method = "ONLINE"
        order.collection_mode = "REVIEWER_SANDBOX"
        order.transaction_id = demo_pay_id
        order.payment_order_id = demo_rzp_order_id
        order.payment_submethod = submethod
        order.vendor_processing_deduction = 0.0
        order.vendor_processing_gst = 0.0
        order.online_gateway_fee = 0.0
        order.deduction_policy_version = "reviewer_sandbox_exempt"
        db.add(OrderTimeline(
            order_id=order.id,
            status=next_status,
            title="समीक्षा डेमो ऑनलाइन भुगतान सफल (Reviewer Sandbox Payment Success)",
            description=f"Demo Payment ID: {demo_pay_id}, Method: {submethod}{upi_note}, Amount: ₹{float(order.total_amount or 0):.2f} (Zero real charge)",
            timestamp=now,
        ))
        create_user_notification(
            db,
            user_id=order.customer_id,
            title=f"Sandbox Payment Confirmed: #{order.id[:8].upper()}",
            title_hi=f"डेमो ऑनलाइन भुगतान सफल: #{order.id[:8].upper()}",
            body=f"Isolated demo payment ({submethod}{upi_note}) of ₹{float(order.total_amount or 0):.2f} succeeded.",
            body_hi=f"₹{float(order.total_amount or 0):.2f} का डेमो ऑनलाइन भुगतान सफल रहा।",
            notif_type="payment",
            reference_type="order",
            reference_id=order.id,
        )
        if order.vendor_id:
            create_user_notification(
                db,
                user_id=order.vendor_id,
                title=f"New Sandbox Paid Order: #{order.id[:8].upper()}",
                title_hi=f"नया डेमो भुगतानित ऑर्डर: #{order.id[:8].upper()}",
                body=f"Sandbox online order of ₹{float(order.total_amount or 0):.2f} ready for acceptance.",
                body_hi=f"₹{float(order.total_amount or 0):.2f} का डेमो ऑनलाइन ऑर्डर स्वीकार करने के लिए तैयार है।",
                notif_type="order",
                reference_type="order",
                reference_id=order.id,
            )
        await db.commit()
        try:
            await ws_manager.emit_new_order({
                "order_id": order.id,
                "status": order.status,
                "store_id": order.store_id,
                "store_name": order.store.shop_name if order.store else "Store",
                "total_amount": order.total_amount,
                "distance_km": order.distance_km,
                "items_count": len(order.items or []),
                "placed_at": (order.placed_at or now).isoformat(),
                "is_pilot": False,
                "is_reviewer": True,
            })
        except Exception:
            pass
        return {
            "status": "SUCCESS",
            "payment_status": "PAID",
            "order_status": order.status,
            "order_id": order.id,
            "payment_id": demo_pay_id,
            "demo_mode": True,
            "message": "Reviewer demo online payment confirmed (zero real financial charge).",
        }

    if outcome == "PENDING":
        order.payment_status = "PENDING_VERIFICATION"
        order.payment_order_id = demo_rzp_order_id
        order.payment_submethod = submethod
        reason_text = (req.reason or "").strip() or f"Sandbox pending bank/UPI confirmation{upi_note}"
        db.add(OrderTimeline(
            order_id=order.id,
            status=order.status,
            title="डेमो भुगतान प्रतीक्षारत (Sandbox Payment Pending)",
            description=reason_text[:240],
            timestamp=now,
        ))
        create_user_notification(
            db,
            user_id=order.customer_id,
            title=f"Sandbox Payment Pending: #{order.id[:8].upper()}",
            title_hi=f"डेमो भुगतान प्रतीक्षारत: #{order.id[:8].upper()}",
            body="Demo payment is pending confirmation. Complete payment or switch to COD.",
            body_hi="डेमो भुगतान की पुष्टि प्रतीक्षारत है। आप पुनः प्रयास करें या COD चुनें।",
            notif_type="payment",
            reference_type="order",
            reference_id=order.id,
        )
        await db.commit()
        return {
            "status": "PENDING",
            "payment_status": "PENDING_VERIFICATION",
            "order_status": order.status,
            "order_id": order.id,
            "payment_id": None,
            "demo_mode": True,
            "message": "Simulated pending payment state. You can retry payment or switch to COD.",
        }

    # FAILED or CANCELLED
    reason_text = (req.reason or "").strip() or (
        f"Reviewer simulated cancelled online payment{upi_note}"
        if outcome == "CANCELLED"
        else f"Reviewer simulated failed online payment{upi_note}"
    )
    order.payment_status = "FAILED"
    order.payment_order_id = demo_rzp_order_id
    order.payment_submethod = submethod
    if outcome == "CANCELLED" and order.status != "CANCELLED":
        order.status = "CANCELLED"
        for itm in (order.items or []):
            await db.execute(
                update(StoreProduct)
                .where(StoreProduct.id == itm.product_id, StoreProduct.stock_quantity.is_not(None))
                .values(stock_quantity=StoreProduct.stock_quantity + itm.quantity, in_stock=True)
            )
    db.add(OrderTimeline(
        order_id=order.id,
        status=order.status,
        title="डेमो भुगतान रद्द (Sandbox Payment Cancelled)" if outcome == "CANCELLED" else "डेमो भुगतान असफल (Sandbox Payment Failed)",
        description=reason_text[:240],
        timestamp=now,
    ))
    create_user_notification(
        db,
        user_id=order.customer_id,
        title=f"Sandbox Payment {outcome.title()}: #{order.id[:8].upper()}",
        title_hi=f"डेमो भुगतान {('रद्द' if outcome == 'CANCELLED' else 'असफल')}: #{order.id[:8].upper()}",
        body=reason_text,
        body_hi=reason_text,
        notif_type="payment",
        reference_type="order",
        reference_id=order.id,
    )
    await db.commit()
    if outcome == "CANCELLED":
        from app.api.v1.stores import invalidate_store_products_cache
        invalidate_store_products_cache(order.store_id)
    return {
        "status": outcome,
        "payment_status": "FAILED",
        "order_status": order.status,
        "order_id": order.id,
        "payment_id": None,
        "demo_mode": True,
        "message": reason_text,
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
    if _get_razorpay_sdk():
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
        logger.info("[Razorpay Webhook] received event=%s", event or "-")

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

                is_admin_qr_cod_wh = (
                    order.payment_method == "COD"
                    and (
                        (order.collection_mode or "").upper() == "ADMIN_QR"
                        or str((payment_entity.get("notes") or {}).get("collection_mode") or "").upper() == "ADMIN_QR"
                    )
                )

                # If order was already switched to physical CASH COD, do not overwrite COD collection mode blindly
                if order.payment_method == "COD" and not is_admin_qr_cod_wh and order.payment_order_id != rzp_order_id:
                    db.add(OrderTimeline(
                        order_id=order.id,
                        status=order.status,
                        title="विलंबित ऑनलाइन भुगतान चेतावनी (Superseded Online Payment Notice)",
                        description=f"Webhook received {rzp_payment_id} for superseded Razorpay order {rzp_order_id} after COD switch; review for refund if debited.",
                        timestamp=now
                    ))
                    await db.commit()
                    return {"status": "ignored_cod_switched"}

                if is_admin_qr_cod_wh:
                    if order.payment_status == "PAID":
                        return {"status": "ok"}
                    if order.status == "CANCELLED":
                        order.refund_status = order.refund_status or "MANUAL_REVIEW_REQUIRED"
                        if rzp_payment_id and not order.transaction_id:
                            order.transaction_id = rzp_payment_id
                        await db.commit()
                        return {"status": "ok"}
                    if event == "payment.authorized":
                        await _fetch_and_validate_razorpay_payment(
                            razorpay_payment_id=rzp_payment_id,
                            expected_order_id=rzp_order_id or order.payment_order_id or "",
                            expected_amount_paise=expected_paise,
                        )
                    order.collection_mode = "ADMIN_QR"
                    order.payment_method = "COD"
                    order.payment_status = "PAID"
                    order.transaction_id = rzp_payment_id
                    order.online_gateway_fee = 0.0
                    order.vendor_processing_deduction = 0.0
                    order.vendor_processing_gst = 0.0
                    order.deduction_policy_version = None
                    db.add(OrderTimeline(
                        order_id=order.id,
                        status=order.status,
                        title="Admin QR भुगतान सत्यापित (Confirmed via Razorpay Webhook)",
                        description=f"Verified Admin QR Razorpay Payment ID: {rzp_payment_id}",
                        timestamp=now,
                    ))
                    await db.commit()
                    return {"status": "ok"}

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
                        wh_method_backfill = (payment_entity.get("method") or "").strip().lower() or None
                        changed_backfill = False
                        if wh_method_backfill and not order.payment_submethod:
                            order.payment_submethod = wh_method_backfill.upper()[:40]
                            changed_backfill = True
                        if fee_paise is not None and order.razorpay_gateway_fee_actual is None:
                            order.razorpay_gateway_fee_actual = round(float(fee_paise) / 100.0, 2)
                            changed_backfill = True
                        if tax_paise is not None and order.razorpay_gateway_tax_actual is None:
                            order.razorpay_gateway_tax_actual = round(float(tax_paise) / 100.0, 2)
                            changed_backfill = True
                        if (
                            order.deduction_policy_version is None
                            or (fee_paise is not None and wh_method_backfill and wh_method_backfill.upper() in ("CARD", "NETBANKING", "EMI"))
                        ) and order.deduction_policy_version != "legacy_exempt":
                            apply_vendor_online_deduction(
                                order,
                                razorpay_fee_paise=fee_paise,
                                razorpay_tax_paise=tax_paise,
                                payment_method_detail=wh_method_backfill,
                            )
                            changed_backfill = True
                        if changed_backfill:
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

                wh_method = (payment_entity.get("method") or "").strip().lower() or None
                wh_meta = {
                    "method": wh_method,
                    "card_type": (payment_entity.get("card") or {}).get("type") if isinstance(payment_entity.get("card"), dict) else None,
                    "card_network": (payment_entity.get("card") or {}).get("network") if isinstance(payment_entity.get("card"), dict) else None,
                    "bank": payment_entity.get("bank"),
                    "emi": payment_entity.get("emi"),
                }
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
                    payment_method_detail=wh_method,
                    razorpay_method_detail_json=json.dumps({k: v for k, v in wh_meta.items() if v is not None}),
                )
                if not updated:
                    if order.payment_status == "PAID":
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
                    if order.status == "CANCELLED" and order.payment_method != "COD":
                        order.refund_status = order.refund_status or "MANUAL_REVIEW_REQUIRED"
                        if rzp_payment_id and not order.transaction_id:
                            order.transaction_id = rzp_payment_id
                        db.add(OrderTimeline(
                            order_id=order.id,
                            status=order.status,
                            title="रद्द ऑर्डर पर विलंबित भुगतान (Late Payment After Cancel)",
                            description=f"Webhook captured Razorpay payment {rzp_payment_id} after order cancellation/abandonment; flagged for refund review.",
                            timestamp=now,
                        ))
                        await db.commit()
                        return {"status": "late_capture_flagged_for_refund"}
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
            notes = refund_entity.get("notes", {}) or {}
            notes_oid = notes.get("order_id")

            order = None
            if notes_oid:
                res = await db.execute(select(Order).where((Order.id == notes_oid) | (Order.order_id == notes_oid)))
                order = res.scalars().first()
            if not order and payment_id:
                res = await db.execute(select(Order).where(Order.transaction_id == payment_id))
                order = res.scalars().first()

            if order:
                existing_ref = None
                if rfnd_id:
                    dup_res = await db.execute(select(Refund).where(Refund.gateway_refund_id == rfnd_id))
                    existing_ref = dup_res.scalars().first()
                if not existing_ref:
                    proc_res = await db.execute(
                        select(Refund)
                        .where(Refund.order_id == order.id, Refund.status.in_(["PROCESSING", "PENDING"]))
                        .order_by(Refund.created_at.desc())
                    )
                    existing_ref = proc_res.scalars().first()

                resolved_method = _resolve_refund_method(order)
                timeline = _expected_refund_timeline(resolved_method)
                if existing_ref:
                    if rfnd_amount and rfnd_amount > 0:
                        existing_ref.amount = rfnd_amount
                    if rfnd_id:
                        existing_ref.gateway_refund_id = rfnd_id
                    existing_ref.source_payment_id = existing_ref.source_payment_id or payment_id or order.transaction_id
                    existing_ref.refund_method = existing_ref.refund_method or resolved_method
                    existing_ref.timeline_note = existing_ref.timeline_note or timeline
                    existing_ref.status = "COMPLETED"
                    existing_ref.failure_reason = None
                    existing_ref.processed_at = existing_ref.processed_at or now
                    existing_ref.updated_at = now
                    target_refund = existing_ref
                else:
                    eff_amt = rfnd_amount or float(order.total_amount or 0.0)
                    target_refund = Refund(
                        order_id=order.id,
                        return_request_id=notes.get("return_request_id"),
                        payment_id=payment_id or order.transaction_id or f"rfnd_{order.id}",
                        source_payment_id=payment_id or order.transaction_id,
                        gateway_refund_id=rfnd_id,
                        amount=eff_amt,
                        currency="INR",
                        reason=notes.get("reason", "Refund processed via Razorpay Webhook"),
                        status="COMPLETED",
                        refund_type="FULL" if eff_amt >= (order.total_amount or 0.0) - 0.01 else "PARTIAL",
                        refund_scope="FULL" if eff_amt >= (order.total_amount or 0.0) - 0.01 else "PARTIAL",
                        refund_method=resolved_method,
                        timeline_note=timeline,
                        created_by="system_webhook",
                        initiated_by="system_webhook",
                        processed_at=now,
                        created_at=now,
                        updated_at=now,
                    )
                    db.add(target_refund)
                    await db.flush()

                completed_res = await db.execute(
                    select(Refund).where(Refund.order_id == order.id, Refund.status == "COMPLETED")
                )
                total_completed = round(sum(float(r.amount or 0.0) for r in completed_res.scalars().all()), 2)
                order.refund_amount = total_completed
                order.refund_status = "PROCESSED"
                order.payment_status = "REFUNDED" if total_completed >= float(order.total_amount or 0.0) - 0.01 else "PARTIALLY_REFUNDED"
                if rfnd_id:
                    order.razorpay_refund_id = rfnd_id

                await _sync_return_request_refund_state(db, order, target_refund, completed_status="COMPLETED", now=now)
                await _record_vendor_refund_clawback_if_needed(db, order, target_refund, actor_role="system_webhook")
                notify_refund_lifecycle(
                    db,
                    customer_id=order.customer_id,
                    order_id=order.id,
                    amount=float(target_refund.amount or 0.0),
                    status="COMPLETED",
                    refund_method=target_refund.refund_method or resolved_method,
                    gateway_refund_id=rfnd_id or target_refund.gateway_refund_id,
                    timeline_note=target_refund.timeline_note or timeline,
                    return_request_id=target_refund.return_request_id,
                )
                db.add(OrderTimeline(
                    order_id=order.id,
                    status=order.status,
                    title="रिफ़ंड सफल (Refund Processed via Webhook)",
                    description=f"Refund of ₹{float(target_refund.amount or 0.0):.2f} processed. Razorpay Refund ID: {rfnd_id}",
                    timestamp=now
                ))
                await db.commit()

        elif event == "refund.failed":
            refund_entity = payload_data.get("payload", {}).get("refund", {}).get("entity", {})
            rfnd_id = refund_entity.get("id")
            payment_id = refund_entity.get("payment_id")
            notes = refund_entity.get("notes", {}) or {}
            notes_oid = notes.get("order_id")
            failure_reason = (
                refund_entity.get("error_description")
                or refund_entity.get("failure_reason")
                or notes.get("failure_reason")
                or "Razorpay refund failed"
            )
            order = None
            if notes_oid:
                res = await db.execute(select(Order).where((Order.id == notes_oid) | (Order.order_id == notes_oid)))
                order = res.scalars().first()
            if not order and payment_id:
                res = await db.execute(select(Order).where(Order.transaction_id == payment_id))
                order = res.scalars().first()

            if order:
                target_refund = None
                if rfnd_id:
                    r_res = await db.execute(select(Refund).where(Refund.gateway_refund_id == rfnd_id))
                    target_refund = r_res.scalars().first()
                if not target_refund:
                    r_res = await db.execute(
                        select(Refund)
                        .where(Refund.order_id == order.id, Refund.status.in_(["PROCESSING", "PENDING"]))
                        .order_by(Refund.created_at.desc())
                    )
                    target_refund = r_res.scalars().first()
                if target_refund:
                    target_refund.status = "FAILED"
                    target_refund.failure_reason = failure_reason
                    target_refund.updated_at = now
                    await _sync_return_request_refund_state(db, order, target_refund, completed_status="FAILED", now=now)

                completed_res = await db.execute(
                    select(Refund).where(Refund.order_id == order.id, Refund.status == "COMPLETED")
                )
                if not completed_res.scalars().all():
                    order.refund_status = "FAILED"
                notify_refund_lifecycle(
                    db,
                    customer_id=order.customer_id,
                    order_id=order.id,
                    amount=float((target_refund.amount if target_refund else None) or ((refund_entity.get("amount") or 0) / 100.0) or 0.0),
                    status="FAILED",
                    refund_method=(target_refund.refund_method if target_refund else _resolve_refund_method(order)),
                    gateway_refund_id=rfnd_id,
                    failure_reason=failure_reason,
                    return_request_id=target_refund.return_request_id if target_refund else None,
                )
                db.add(OrderTimeline(
                    order_id=order.id,
                    status=order.status,
                    title="रिफ़ंड विफल (Refund Failed via Webhook)",
                    description=f"Razorpay refund failed: {rfnd_id} ({failure_reason})",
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

def _resolve_refund_method(order: Order, manual_refund_method: Optional[str] = None) -> str:
    if (order.payment_method or "COD").upper() == "COD":
        cleaned = (manual_refund_method or "").strip().upper()
        return f"COD_{cleaned}" if cleaned and not cleaned.startswith("COD_") else (cleaned or "COD_MANUAL")
    sub = (getattr(order, "payment_submethod", None) or "").upper()
    detail = (getattr(order, "razorpay_method_detail", None) or "").upper()
    combined = f"{sub} {detail}"
    if "UPI" in combined or "GPAY" in combined or "PHONEPE" in combined or "PAYTM" in combined:
        return "RAZORPAY_UPI"
    if "CARDLESS" in combined or "EMI" in combined:
        return "RAZORPAY_EMI"
    if "CARD" in combined or "DEBIT" in combined or "CREDIT" in combined:
        return "RAZORPAY_CARD"
    if "NETBANKING" in combined or "BANK" in combined:
        return "RAZORPAY_NETBANKING"
    if "WALLET" in combined:
        return "RAZORPAY_WALLET"
    return "RAZORPAY_SOURCE"


def _expected_refund_timeline(refund_method: str) -> str:
    m = (refund_method or "").upper()
    if m == "RAZORPAY_UPI":
        return "Instant to 24 hours (max 3-5 business days)"
    if m.startswith("COD"):
        return "Settled manually by Admin"
    return "3-5 business days via Razorpay"


async def _sync_return_request_refund_state(
    db: AsyncSession,
    order: Order,
    refund: Refund,
    *,
    completed_status: str,
    now: datetime,
) -> None:
    rr = None
    if refund.return_request_id:
        res = await db.execute(select(ReturnRequest).where(ReturnRequest.id == refund.return_request_id))
        rr = res.scalars().first()
    if not rr and refund.gateway_refund_id:
        res = await db.execute(select(ReturnRequest).where(ReturnRequest.gateway_refund_id == refund.gateway_refund_id))
        rr = res.scalars().first()
    if not rr:
        res = await db.execute(
            select(ReturnRequest)
            .where(ReturnRequest.order_id == order.id, ReturnRequest.refund_id == refund.id)
        )
        rr = res.scalars().first()
    if rr:
        rr.refund_id = refund.id
        rr.gateway_refund_id = refund.gateway_refund_id
        rr.refund_method = refund.refund_method
        rr.refund_timeline = refund.timeline_note
        rr.refund_status = completed_status
        if completed_status == "COMPLETED":
            rr.refund_amount = float(refund.amount or 0.0)
            rr.held_vendor_amount = 0.0
            rr.status = "COMPLETED"
            rr.refunded_at = now
        rr.updated_at = now


async def _record_vendor_refund_clawback_if_needed(
    db: AsyncSession,
    order: Order,
    refund: Refund,
    *,
    actor_id: Optional[str] = None,
    actor_role: str = "system",
) -> None:
    """Record a clawback recovery adjustment against future vendor settlements if payouts already exceeded net earnings."""
    if str(getattr(order, "status", "") or "").upper() != "DELIVERED":
        return
    if str(getattr(order, "responsibility", "") or "").upper() in ("RUNNER", "PLATFORM"):
        return
    if not order.store_id:
        return

    dup_adj = await db.execute(
        select(PartnerLedgerAdjustment).where(
            PartnerLedgerAdjustment.refund_id == refund.id,
            PartnerLedgerAdjustment.adjustment_type == "REFUND_CLAWBACK_RECOVERY",
        )
    )
    if dup_adj.scalars().first():
        return

    o_res = await db.execute(
        select(Order)
        .options(selectinload(Order.items))
        .where(Order.store_id == order.store_id, Order.status == "DELIVERED")
    )
    store_orders = o_res.scalars().all()
    p_res = await db.execute(
        select(PartnerPayout).where(
            PartnerPayout.partner_id == order.store_id,
            PartnerPayout.partner_type == "vendor",
        )
    )
    payouts = p_res.scalars().all()
    if not payouts:
        return

    ledger = compute_authoritative_vendor_ledger(store_orders, payouts)
    recovery_amt = round(float(ledger.get("recovery_pending_amount") or 0.0), 2)
    if recovery_amt > 0.0:
        db.add(
            PartnerLedgerAdjustment(
                partner_type="vendor",
                partner_id=order.store_id,
                user_id=order.vendor_id,
                order_id=order.id,
                return_request_id=refund.return_request_id,
                refund_id=refund.id,
                adjustment_type="REFUND_CLAWBACK_RECOVERY",
                amount=-recovery_amt,
                responsibility=getattr(order, "responsibility", None) or "VENDOR",
                status="ACTIVE",
                reason=f"Post-settlement refund clawback for order #{order.id[:8].upper()} (₹{refund.amount:.2f})",
                actor_id=actor_id,
                actor_role=actor_role,
            )
        )
        create_user_notification(
            db,
            user_id=order.vendor_id,
            title=f"Settlement Recovery Adjustment: ₹{recovery_amt:.2f}",
            title_hi=f"सेटलमेंट रिकवरी समायोजन: ₹{recovery_amt:.2f}",
            body=(
                f"Order #{order.id[:8].upper()} was refunded after payout release. "
                f"₹{recovery_amt:.2f} will be automatically adjusted against your future settlements."
            ),
            body_hi=(
                f"पेमेंट जारी होने के बाद ऑर्डर #{order.id[:8].upper()} का रिफंड हुआ है। "
                f"₹{recovery_amt:.2f} की राशि आपके आगामी सेटलमेंट से अपने-आप समायोजित की जाएगी।"
            ),
            notif_type="payment",
            reference_type="order",
            reference_id=order.id,
            metadata={"order_id": order.id, "recovery_amount": recovery_amt},
        )


async def execute_order_refund(
    db: AsyncSession,
    order: Order,
    *,
    actor_user_id: str,
    target_amount: Optional[float] = None,
    reason: Optional[str] = "Customer refund request",
    refund_type: Optional[str] = None,
    refund_scope: Optional[str] = None,
    return_request_id: Optional[str] = None,
    approved_by: Optional[str] = None,
    admin_notes: Optional[str] = None,
    manual_refund_reference: Optional[str] = None,
    manual_refund_method: Optional[str] = None,
    require_cod_reference: bool = False,
) -> Refund:
    """Shared authoritative order refund executor for Gateway (Razorpay) and Verified Manual COD Refunds."""
    # Lock order row on Postgres to serialize concurrent refund invocations
    bind_dialect = ""
    try:
        bind_dialect = db.bind.dialect.name if db.bind else ""
    except Exception:
        bind_dialect = ""
    if "postgres" in bind_dialect.lower():
        await db.execute(select(Order.id).where(Order.id == order.id).with_for_update())

    # Guard 1: Never generate a monetary refund for an unpaid Cash on Delivery (COD) order
    pm = str(order.payment_method or "COD").upper()
    ps = str(order.payment_status or "PENDING").upper()
    o_status_u = str(order.status or "").upper()
    if pm == "COD" and (
        ps == "FAILED"
        or (ps not in ("PAID", "PARTIALLY_REFUNDED", "REFUNDED") and not (o_status_u == "DELIVERED" and require_cod_reference and (manual_refund_reference or "").strip()))
    ):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Cannot issue a monetary refund for an unpaid Cash on Delivery (COD) order."
        )

    # Guard 2: Prevent duplicate active/completed refunds on the same ReturnRequest
    if return_request_id:
        dup_rr = await db.execute(
            select(Refund).where(
                Refund.return_request_id == return_request_id,
                Refund.status.in_(["COMPLETED", "PROCESSING", "PENDING"]),
            )
        )
        if dup_rr.scalars().first():
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="A refund is already active or completed for this return/complaint request."
            )

    res_ref = await db.execute(
        select(Refund).where(
            Refund.order_id == order.id,
            Refund.status.in_(["COMPLETED", "PROCESSING", "PENDING"])
        )
    )
    existing_refunds = res_ref.scalars().all()
    total_already_refunded = round(sum(float(r.amount or 0.0) for r in existing_refunds), 2)
    remaining_refundable = round(float(order.total_amount or 0.0) - total_already_refunded, 2)

    if remaining_refundable <= 0:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Order has already been fully refunded"
        )

    refund_amount = round(target_amount if target_amount is not None else remaining_refundable, 2)
    if refund_amount <= 0:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Refund amount must be greater than zero"
        )
    if refund_amount > remaining_refundable + 0.01:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Refund amount (₹{refund_amount}) exceeds remaining refundable balance (₹{remaining_refundable})"
        )
    refund_amount = min(refund_amount, remaining_refundable)

    resolved_method = _resolve_refund_method(order, manual_refund_method=manual_refund_method)
    timeline = _expected_refund_timeline(resolved_method)
    gateway_refund_id = None
    refund_status = "COMPLETED"
    failure_reason = None

    if pm == "ONLINE" and order.transaction_id:
        txn_l = order.transaction_id.lower()
        is_rev_sandbox_txn = (
            is_reviewer_order_id(order.id)
            or str(getattr(order, "collection_mode", "") or "").upper() == "REVIEWER_SANDBOX"
            or txn_l.startswith("rev_demo_pay_")
        )
        is_test_txn = settings.TESTING and (
            txn_l.startswith(("pay_test", "pay_mock", "pay_fake", "pay_demo", "pay_sample"))
            or any(k in txn_l for k in ("_test", "_mock", "_fake", "_demo", "_sample"))
        )
        if is_rev_sandbox_txn:
            gateway_refund_id = f"rev_demo_rfnd_{secrets.token_hex(6)}"
            refund_status = "COMPLETED"
        elif is_razorpay_configured() and not is_test_txn:
            amount_paise = int(round(refund_amount * 100))
            if settings.TESTING and _get_razorpay_sdk():
                try:
                    client = get_razorpay_client()
                    rzp_refund = await asyncio.to_thread(
                        client.payment.refund,
                        order.transaction_id,
                        {
                            "amount": amount_paise,
                            "notes": {
                                "order_id": order.id,
                                "return_request_id": return_request_id or "",
                                "reason": reason or "Super Admin approved refund",
                            },
                        },
                    )
                    gateway_refund_id = rzp_refund.get("id")
                    rzp_state = str(rzp_refund.get("status") or "").lower()
                    refund_status = "COMPLETED" if rzp_state in ("processed", "completed") else "PROCESSING"
                except Exception as e:
                    logger.warning(f"Razorpay SDK test refund fallback to direct HTTP: {e}")

            if not gateway_refund_id:
                try:
                    resp = await _razorpay_http_request(
                        "POST",
                        f"/payments/{order.transaction_id}/refund",
                        json_body={
                            "amount": amount_paise,
                            "notes": {
                                "order_id": order.id,
                                "return_request_id": return_request_id or "",
                                "reason": reason or "Customer refund",
                            },
                        },
                    )
                    if resp.status_code in (200, 201):
                        rzp_refund = resp.json()
                        gateway_refund_id = rzp_refund.get("id")
                        rzp_state = str(rzp_refund.get("status") or "").lower()
                        refund_status = "COMPLETED" if rzp_state in ("processed", "completed") else "PROCESSING"
                    elif settings.TESTING and settings.ENVIRONMENT.lower() != "production" and ("does not exist" in resp.text.lower() or resp.status_code == 400):
                        import secrets
                        logger.warning(f"Test-mode simulated refund for local test order {order.transaction_id}: {resp.text}")
                        gateway_refund_id = f"rfnd_test_{secrets.token_hex(6)}"
                        refund_status = "COMPLETED"
                    else:
                        _ec, ed, _rid = _extract_razorpay_error_info(resp)
                        raise HTTPException(
                            status_code=status.HTTP_502_BAD_GATEWAY,
                            detail=f"Payment gateway refund failed: {ed or resp.status_code}"
                        )
                except HTTPException:
                    raise
                except httpx.RequestError as e:
                    raise HTTPException(
                        status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                        detail=f"Payment gateway unreachable: {type(e).__name__}"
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
    elif pm == "ONLINE" and not order.transaction_id:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Cannot refund online order without a captured payment transaction ID."
        )
    else:
        cleaned_ref = (manual_refund_reference or "").strip()
        if require_cod_reference and not cleaned_ref:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Manual COD refund confirmation reference (UPI/Bank/Cash receipt) is required."
            )
        gateway_refund_id = cleaned_ref or f"cod_disb_{order.id[:8]}"
        refund_status = "COMPLETED"

    now = datetime.now(timezone.utc)
    eff_type = refund_type or ("FULL" if (total_already_refunded + refund_amount) >= float(order.total_amount or 0.0) - 0.01 else "PARTIAL")
    note_bits = [b for b in (admin_notes, f"Method: {resolved_method}" if resolved_method else None) if b]
    new_refund = Refund(
        order_id=order.id,
        return_request_id=return_request_id,
        payment_id=order.transaction_id or f"cod_{order.id}",
        source_payment_id=order.transaction_id,
        gateway_refund_id=gateway_refund_id,
        amount=refund_amount,
        currency="INR",
        reason=reason,
        status=refund_status,
        refund_type=eff_type,
        refund_scope=refund_scope or ("CANCEL" if order.status == "CANCELLED" else eff_type),
        refund_method=resolved_method,
        created_by=actor_user_id,
        initiated_by=actor_user_id,
        approved_by=approved_by or actor_user_id,
        admin_notes=" | ".join(note_bits) if note_bits else None,
        timeline_note=timeline,
        failure_reason=failure_reason,
        processed_at=now if refund_status == "COMPLETED" else None,
        created_at=now,
        updated_at=now,
    )
    db.add(new_refund)
    await db.flush()

    if refund_status == "COMPLETED":
        order.refund_amount = round(total_already_refunded + refund_amount, 2)
        order.refund_status = "PROCESSED"
        if (total_already_refunded + refund_amount) >= float(order.total_amount or 0.0) - 0.01:
            order.payment_status = "REFUNDED"
        else:
            order.payment_status = "PARTIALLY_REFUNDED"
        await _sync_return_request_refund_state(db, order, new_refund, completed_status="COMPLETED", now=now)
        await _record_vendor_refund_clawback_if_needed(db, order, new_refund, actor_id=actor_user_id, actor_role="admin")
    else:
        order.refund_status = "PROCESSING"
        await _sync_return_request_refund_state(db, order, new_refund, completed_status="PROCESSING", now=now)
    order.razorpay_refund_id = gateway_refund_id

    notify_refund_lifecycle(
        db,
        customer_id=order.customer_id,
        order_id=order.id,
        amount=refund_amount,
        status=refund_status,
        refund_method=resolved_method,
        gateway_refund_id=gateway_refund_id,
        timeline_note=timeline,
        return_request_id=return_request_id,
    )

    timeline_entry = OrderTimeline(
        order_id=order.id,
        status=order.status,
        title="रिफ़ंड सफल (Refund Processed)" if refund_status == "COMPLETED" else "रिफ़ंड प्रक्रिया में (Refund Processing)",
        description=(
            f"Refund of ₹{refund_amount:.2f} {'processed' if refund_status == 'COMPLETED' else 'initiated via Razorpay'} "
            f"({resolved_method}). Reference: {gateway_refund_id}"
        ),
        timestamp=now,
    )
    db.add(timeline_entry)
    await db.commit()
    await db.refresh(new_refund)
    return new_refund


async def sync_razorpay_refund_status(
    db: AsyncSession,
    refund: Refund,
    *,
    actor_user_id: Optional[str] = None,
) -> Refund:
    """Poll Razorpay Refunds API to synchronize PROCESSING/PENDING refunds and update order/return/notifications."""
    if not refund.gateway_refund_id or refund.gateway_refund_id.startswith(("cod_", "rfnd_test_")):
        return refund
    if not is_razorpay_configured():
        return refund

    res_o = await db.execute(select(Order).where(Order.id == refund.order_id))
    order = res_o.scalars().first()
    if not order:
        return refund

    rzp_data: Optional[Dict[str, Any]] = None
    try:
        async with httpx.AsyncClient(timeout=10.0) as client:
            resp = await client.get(
                f"https://api.razorpay.com/v1/refunds/{refund.gateway_refund_id}",
                auth=(settings.RESOLVED_RAZORPAY_KEY_ID, settings.RESOLVED_RAZORPAY_KEY_SECRET),
            )
            if resp.status_code == 200:
                rzp_data = resp.json()
    except Exception as exc:
        logger.warning(f"Razorpay refund sync failed for {refund.gateway_refund_id}: {exc}")
        return refund

    if not rzp_data:
        return refund

    now = datetime.now(timezone.utc)
    rzp_status = str(rzp_data.get("status") or "").lower()
    if rzp_status == "processed" and refund.status != "COMPLETED":
        refund.status = "COMPLETED"
        refund.processed_at = now
        refund.failure_reason = None
        refund.updated_at = now
        comp_res = await db.execute(
            select(Refund).where(Refund.order_id == order.id, Refund.status == "COMPLETED")
        )
        completed_sum = round(sum(float(r.amount or 0.0) for r in comp_res.scalars().all()), 2)
        order.refund_amount = completed_sum
        order.refund_status = "PROCESSED"
        order.payment_status = "REFUNDED" if completed_sum >= float(order.total_amount or 0.0) - 0.01 else "PARTIALLY_REFUNDED"
        await _sync_return_request_refund_state(db, order, refund, completed_status="COMPLETED", now=now)
        await _record_vendor_refund_clawback_if_needed(db, order, refund, actor_id=actor_user_id, actor_role="admin")
        notify_refund_lifecycle(
            db,
            customer_id=order.customer_id,
            order_id=order.id,
            amount=float(refund.amount or 0.0),
            status="COMPLETED",
            refund_method=refund.refund_method or _resolve_refund_method(order),
            gateway_refund_id=refund.gateway_refund_id,
            timeline_note=refund.timeline_note,
            return_request_id=refund.return_request_id,
        )
        await db.commit()
        await db.refresh(refund)
    elif rzp_status == "failed" and refund.status != "FAILED":
        refund.status = "FAILED"
        refund.failure_reason = rzp_data.get("error_description") or "Razorpay refund failed"
        refund.updated_at = now
        order.refund_status = "FAILED"
        await _sync_return_request_refund_state(db, order, refund, completed_status="FAILED", now=now)
        notify_refund_lifecycle(
            db,
            customer_id=order.customer_id,
            order_id=order.id,
            amount=float(refund.amount or 0.0),
            status="FAILED",
            refund_method=refund.refund_method or _resolve_refund_method(order),
            gateway_refund_id=refund.gateway_refund_id,
            failure_reason=refund.failure_reason,
            return_request_id=refund.return_request_id,
        )
        await db.commit()
        await db.refresh(refund)
    return refund


@router.post("/refund", response_model=RefundDetailResponse)
async def process_refund(
    data: CreateRefundRequest,
    payload: dict = Depends(require_super_admin),
    db: AsyncSession = Depends(get_db)
):
    """
    Processes authoritative order refund (Super Admin only).
    Customers must cancel within the 120s window or file a return/complaint request for Admin approval.
    """
    user_id = payload.get("sub")
    role = payload.get("role")

    if role not in ("admin", "super_admin"):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Only Super Admin can process direct monetary refunds. Submit a return/complaint request or cancel within 120 seconds."
        )

    res = await db.execute(select(Order).where((Order.id == data.order_id) | (Order.order_id == data.order_id)))
    order = res.scalars().first()
    if not order:
        raise HTTPException(status_code=404, detail="Order not found")
    if is_reviewer_payload(payload) or is_reviewer_order_id(order.id):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Live payment refunds are disabled for the Play review sandbox account."
        )

    target_amount = data.refund_amount if data.refund_amount is not None else data.amount
    new_refund = await execute_order_refund(
        db,
        order,
        actor_user_id=user_id,
        target_amount=target_amount,
        reason=data.reason,
        refund_type=data.refund_type,
        admin_notes=data.admin_notes,
        approved_by=user_id,
    )

    db.add(AuditLog(
        actor_id=user_id,
        actor_role=role,
        action="PROCESS_DIRECT_REFUND",
        target_type="order",
        target_id=order.id,
        details=f"Refunded ₹{new_refund.amount:.2f} ({new_refund.refund_method or 'SOURCE'}) | Ref: {new_refund.gateway_refund_id}",
    ))
    await db.commit()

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

    if order.customer_id != user_id and order.vendor_id != user_id and role not in ("admin", "super_admin"):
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
            "return_request_id": r.return_request_id,
            "payment_id": r.payment_id,
            "source_payment_id": r.source_payment_id,
            "gateway_refund_id": r.gateway_refund_id,
            "amount": r.amount,
            "currency": r.currency,
            "reason": r.reason,
            "status": r.status,
            "refund_type": r.refund_type,
            "refund_scope": r.refund_scope,
            "refund_method": r.refund_method or _resolve_refund_method(order),
            "timeline_note": r.timeline_note or _expected_refund_timeline(r.refund_method or _resolve_refund_method(order)),
            "failure_reason": r.failure_reason,
            "processed_at": r.processed_at.isoformat() if r.processed_at else None,
            "created_at": r.created_at.isoformat() if r.created_at else None
        }
        for r in refunds
    ]


@router.post("/refunds/{refund_id}/sync")
async def sync_refund_endpoint(
    refund_id: str,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    role = payload.get("role")
    if role not in ("admin", "super_admin"):
        raise HTTPException(status_code=403, detail="Super Admin access required")
    res = await db.execute(select(Refund).where(Refund.id == refund_id))
    refund = res.scalars().first()
    if not refund:
        raise HTTPException(status_code=404, detail="Refund not found")
    updated = await sync_razorpay_refund_status(db, refund, actor_user_id=payload.get("sub"))
    return {
        "id": updated.id,
        "status": updated.status,
        "gateway_refund_id": updated.gateway_refund_id,
        "failure_reason": updated.failure_reason,
        "processed_at": updated.processed_at.isoformat() if updated.processed_at else None,
    }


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

    bank_name = None
    branch_name = None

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

        # Genuine IFSC lookup (leave bank_name None if unresolved instead of inventing one)
        try:
            async with httpx.AsyncClient(timeout=6.0) as client:
                ifsc_resp = await client.get(f"https://ifsc.razorpay.com/{ifsc}")
                if ifsc_resp.status_code == 200:
                    ifsc_json = ifsc_resp.json()
                    bank_name = ifsc_json.get("BANK") or None
                    branch_name = ifsc_json.get("BRANCH") or None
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
            "ifsc_code": ifsc,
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

    # 1. Persist directly to local database PayoutAccount table & models (canonical single active record per user)
    from app.services.payout_service import upsert_partner_payout_account

    now_utc = datetime.now(timezone.utc)
    payout_rec = await upsert_partner_payout_account(
        db,
        user_id=user_id,
        role=role,
        method=method,
        account_holder_name=holder_name,
        shop_name=shop_name,
        account_number=acc if method == "bank" else None,
        ifsc_code=ifsc if method == "bank" else None,
        bank_name=bank_name if method == "bank" else None,
        branch_name=branch_name if method == "bank" else None,
        upi_id=vpa if method == "upi" else None,
        verification_status="PENDING_VERIFICATION",
    )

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

    u_res = await db.execute(select(User).where(User.id == user_id))
    u_row = u_res.scalars().first()
    if u_row:
        u_row.payout_account_verified = False

    try:
        await db.commit()
    except Exception:
        await db.rollback()
        raise

    # 2. Update Supabase public.payout_accounts & users table (preserve existing record ID or 36-char UUID)
    supabase_headers = {
        "apikey": settings.SUPABASE_ANON_KEY,
        "Authorization": f"Bearer {settings.SUPABASE_ANON_KEY}",
        "Content-Type": "application/json",
        "Prefer": "resolution=merge-duplicates"
    }

    payout_record_id = payout_rec.id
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

    if not settings.TESTING and not is_isolated_test_harness():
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
        message="Details Saved. Pending Verification.",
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
        status="PENDING_VERIFICATION",
        verified=False,
        penny_drop="PENDING_VERIFICATION",
        message="Details Saved. Pending Verification.",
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

    is_rev_partner = is_reviewer_payload(payload) or is_reviewer_user_id(user_id)
    if method == "upi":
        upi = (req.upi_id or "").strip().lower()
        import re
        if not re.match(r"^[a-zA-Z0-9.\-_]{2,256}@[a-zA-Z]{2,64}$", upi) or "example" in upi or upi in ("vendor@upi", "runner@upi"):
            raise HTTPException(status_code=400, detail="Invalid UPI ID format (e.g. name@bank, 9876543210@paytm)")

        if is_razorpay_configured() and not is_rev_partner:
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

        razorpayx_account = (os.getenv("RAZORPAYX_ACCOUNT_NUMBER") or "").strip()
        if is_razorpay_configured() and not is_rev_partner and (razorpayx_account or settings.TESTING or getattr(settings, "ENVIRONMENT", "").lower() != "production"):
            try:
                async with httpx.AsyncClient(timeout=12.0) as client:
                    resp = await client.post(
                        "https://api.razorpay.com/v1/fund_accounts/validations",
                        auth=(settings.RESOLVED_RAZORPAY_KEY_ID, settings.RESOLVED_RAZORPAY_KEY_SECRET),
                        json={
                            "account_number": razorpayx_account or settings.RESOLVED_RAZORPAY_KEY_ID,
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
                        results_obj = data.get("results") if isinstance(data.get("results"), dict) else {}
                        candidate = (results_obj.get("registered_name") or data.get("registered_name") or data.get("name") or "").strip()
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
            message="Details Saved. Pending Verification.",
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
    preferred_netbanking_bank: Optional[str] = None
    saved_upi_id: Optional[str] = None
    saved_upi_ids: Optional[List[Dict[str, Any]]] = None


class CustomerPaymentPreferenceResponse(BaseModel):
    preferred_payment_method: Optional[str] = None
    preferred_netbanking_bank: Optional[str] = None
    saved_upi_id: Optional[str] = None
    saved_upi_ids: List[Dict[str, Any]] = []
    online_gateway_configured: bool = False
    cards_enabled: bool = False
    netbanking_enabled: bool = False
    emi_enabled: bool = False
    credit_card_emi_enabled: bool = False
    debit_card_emi_enabled: bool = False
    emi_min_amount_inr: int = 3000
    cardless_emi_enabled: bool = False
    saved_cards_enabled: bool = False
    saved_cards_status: str = "PENDING_PROVIDER_ACTIVATION"
    no_cost_emi_enabled: bool = False
    split_payments_enabled: bool = False
    netbanking_banks: List[Dict[str, str]] = []
    emi_providers: List[str] = []
    cardless_emi_providers: List[str] = []
    supported_methods: list[str] = []


class UpiVpaValidateRequest(BaseModel):
    vpa: str


async def _verify_upi_vpa_via_razorpay(vpa: str) -> tuple[bool, Optional[str], bool, str]:
    """
    Performs real server-side UPI VPA verification via Razorpay Validate API when configured.
    Returns (verified, registered_name, gateway_checked, detail_message).
    """
    if not is_razorpay_configured():
        return False, None, False, "UPI VPA format valid. Live bank VPA verification requires online gateway credentials."
    try:
        async with httpx.AsyncClient(timeout=8.0) as client:
            resp = await client.post(
                "https://api.razorpay.com/v1/payments/validate/account",
                auth=(settings.RESOLVED_RAZORPAY_KEY_ID, settings.RESOLVED_RAZORPAY_KEY_SECRET),
                json={"entity": "vpa", "value": vpa},
            )
        if resp.status_code == 200:
            data = resp.json() or {}
            reg_name = (data.get("customer_name") or data.get("name") or "").strip() or None
            is_valid = bool(data.get("success") is True or reg_name)
            if is_valid:
                return True, reg_name, True, (
                    f"Verified with UPI registry ({reg_name})" if reg_name else "Verified with UPI registry."
                )
            return False, None, True, "UPI ID could not be confirmed by UPI registry."
        if resp.status_code == 400:
            err = ""
            try:
                err = str(((resp.json().get("error") or {}).get("description")) or "")
            except Exception:
                err = ""
            return False, None, True, err or "Invalid or unverified UPI ID."
        return False, None, False, "Automated VPA verification unavailable on this merchant account; format validated cleanly."
    except Exception as exc:
        logger.warning("Customer UPI VPA validate notice for %s: %s", vpa, type(exc).__name__)
        return False, None, False, "Automated VPA verification temporarily unreachable; format validated cleanly."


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

    caps = await resolve_razorpay_capabilities()
    pref_val = getattr(user, "preferred_payment_method", None)
    return CustomerPaymentPreferenceResponse(
        preferred_payment_method=pref_val,
        preferred_netbanking_bank=getattr(user, "preferred_netbanking_bank", None),
        saved_upi_id=getattr(user, "saved_upi_id", None),
        saved_upi_ids=parse_saved_upi_ids(user),
        online_gateway_configured=caps["online_enabled"],
        cards_enabled=caps["cards_enabled"],
        netbanking_enabled=caps["netbanking_enabled"],
        emi_enabled=caps["emi_enabled"],
        credit_card_emi_enabled=caps.get("credit_card_emi_enabled", caps["emi_enabled"]),
        debit_card_emi_enabled=caps.get("debit_card_emi_enabled", False),
        emi_min_amount_inr=int(caps.get("emi_min_amount_inr", 3000)),
        cardless_emi_enabled=caps["cardless_emi_enabled"],
        saved_cards_enabled=caps["saved_cards_enabled"],
        saved_cards_status=caps.get("saved_cards_status", "PENDING_PROVIDER_ACTIVATION"),
        no_cost_emi_enabled=bool(caps.get("no_cost_emi_enabled", False)),
        split_payments_enabled=bool(caps.get("split_payments_enabled", False)),
        netbanking_banks=caps["netbanking_banks"],
        emi_providers=caps["emi_providers"],
        cardless_emi_providers=caps["cardless_emi_providers"],
        supported_methods=caps["supported_methods"],
    )


@router.post("/customer-upi/validate")
async def validate_customer_upi_vpa(
    req: UpiVpaValidateRequest,
    payload: dict = Depends(get_current_user_payload),
):
    from app.api.v1.auth import _UPI_VPA_RE, mask_upi_vpa

    raw_vpa = (req.vpa or "").strip().lower()
    if not _UPI_VPA_RE.fullmatch(raw_vpa):
        raise HTTPException(status_code=400, detail="Invalid UPI ID (VPA) format. Example: name@okaxis")
    verified, reg_name, supported, msg = await _verify_upi_vpa_via_razorpay(raw_vpa)
    return {
        "valid_format": True,
        "masked_vpa": mask_upi_vpa(raw_vpa),
        "verified": verified,
        "registered_name": reg_name,
        "verification_supported": supported,
        "message": msg,
    }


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
            raise HTTPException(status_code=400, detail="Unsupported payment preference.")
    if req.preferred_netbanking_bank is not None:
        cbank = req.preferred_netbanking_bank.strip().upper()
        user.preferred_netbanking_bank = cbank[:32] if cbank else None

    if req.saved_upi_ids is not None:
        existing_entries = parse_saved_upi_ids(user)
        processed_items: List[Dict[str, Any]] = []
        for raw_item in req.saved_upi_ids:
            if not isinstance(raw_item, dict):
                continue
            item_copy = dict(raw_item)
            raw_vpa = str(item_copy.get("vpa") or item_copy.get("upi_id") or "").strip().lower()
            item_copy.pop("_server_verified", None)
            if raw_vpa and _UPI_VPA_RE.fullmatch(raw_vpa) and bool(item_copy.get("verify", False)):
                verified_ok, _, _, _ = await _verify_upi_vpa_via_razorpay(raw_vpa)
                item_copy["_server_verified"] = verified_ok
            processed_items.append(item_copy)
        normalized_list, primary_masked = normalize_saved_upi_entries(processed_items, existing_entries)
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

    caps = await resolve_razorpay_capabilities()
    return CustomerPaymentPreferenceResponse(
        preferred_payment_method=user.preferred_payment_method,
        preferred_netbanking_bank=getattr(user, "preferred_netbanking_bank", None),
        saved_upi_id=user.saved_upi_id,
        saved_upi_ids=parse_saved_upi_ids(user),
        online_gateway_configured=caps["online_enabled"],
        cards_enabled=caps["cards_enabled"],
        netbanking_enabled=caps["netbanking_enabled"],
        emi_enabled=caps["emi_enabled"],
        credit_card_emi_enabled=caps.get("credit_card_emi_enabled", caps["emi_enabled"]),
        debit_card_emi_enabled=caps.get("debit_card_emi_enabled", False),
        emi_min_amount_inr=int(caps.get("emi_min_amount_inr", 3000)),
        cardless_emi_enabled=caps["cardless_emi_enabled"],
        saved_cards_enabled=caps["saved_cards_enabled"],
        saved_cards_status=caps.get("saved_cards_status", "PENDING_PROVIDER_ACTIVATION"),
        no_cost_emi_enabled=bool(caps.get("no_cost_emi_enabled", False)),
        split_payments_enabled=bool(caps.get("split_payments_enabled", False)),
        netbanking_banks=caps["netbanking_banks"],
        emi_providers=caps["emi_providers"],
        cardless_emi_providers=caps["cardless_emi_providers"],
        supported_methods=caps["supported_methods"],
    )


def _pending_saved_card_tokenization_response():
    raise HTTPException(
        status_code=410,
        detail="Saved-card tokenization is pending Razorpay activation. Regular debit/credit card payments work directly via Razorpay Checkout.",
    )


class CardEnrollmentCreateRequest(BaseModel):
    consent_given: bool = False


class CardEnrollmentVerifyRequest(BaseModel):
    razorpay_order_id: str
    razorpay_payment_id: str
    razorpay_signature: str
    consent_given: bool = True


@router.get("/saved-cards")
async def get_customer_saved_cards(
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    if not settings.RAZORPAY_SAVED_CARDS_ENABLED:
        _pending_saved_card_tokenization_response()
    user_id = payload.get("sub")
    rows = (
        await db.execute(
            select(SavedCardToken)
            .where(SavedCardToken.user_id == user_id, SavedCardToken.is_active == True)
            .order_by(SavedCardToken.created_at.desc())
        )
    ).scalars().all()
    return {
        "saved_cards_enabled": True,
        "cards": [
            {
                "id": c.id,
                "token_id": c.token_id,
                "network": c.network,
                "card_type": c.card_type,
                "issuer": c.issuer,
                "last4": c.last4,
                "expiry_month": c.expiry_month,
                "expiry_year": c.expiry_year,
            }
            for c in rows
        ],
    }


@router.delete("/saved-cards/{token_id}")
async def delete_customer_saved_card(
    token_id: str,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    if not settings.RAZORPAY_SAVED_CARDS_ENABLED:
        _pending_saved_card_tokenization_response()
    user_id = payload.get("sub")
    tok = (
        await db.execute(
            select(SavedCardToken).where(
                SavedCardToken.user_id == user_id,
                (SavedCardToken.token_id == token_id) | (SavedCardToken.id == token_id),
            )
        )
    ).scalars().first()
    if not tok:
        raise HTTPException(status_code=404, detail="Saved card token not found")
    if is_razorpay_configured() and tok.razorpay_customer_id and not settings.TESTING:
        try:
            async with httpx.AsyncClient(timeout=8.0) as client:
                await client.delete(
                    f"https://api.razorpay.com/v1/customers/{tok.razorpay_customer_id}/tokens/{tok.token_id}",
                    auth=(settings.RESOLVED_RAZORPAY_KEY_ID, settings.RESOLVED_RAZORPAY_KEY_SECRET),
                )
        except Exception as exc:
            logger.warning("Razorpay token delete notice: %s", type(exc).__name__)
    tok.is_active = False
    await db.commit()
    return {"status": "DELETED", "token_id": tok.token_id}


@router.post("/card-enrollment/create")
async def create_card_enrollment_order(
    req: Optional[CardEnrollmentCreateRequest] = None,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    if not settings.RAZORPAY_SAVED_CARDS_ENABLED:
        _pending_saved_card_tokenization_response()
    if not req or not req.consent_given:
        raise HTTPException(status_code=400, detail="Explicit customer consent is required before tokenizing a card.")
    user_id = payload.get("sub")
    user = (await db.execute(select(User).where(User.id == user_id))).scalars().first()
    if not user:
        raise HTTPException(status_code=404, detail="User not found")
    if not is_razorpay_configured():
        raise HTTPException(status_code=503, detail="Razorpay credentials required for card tokenization.")
    cust_id, err = await _ensure_razorpay_customer_id(user, db)
    if not cust_id:
        raise HTTPException(status_code=502, detail=f"Unable to prepare Razorpay Vault customer: {err}")
    enroll_order_id = None
    if not settings.TESTING:
        try:
            async with httpx.AsyncClient(timeout=8.0) as client:
                o_resp = await client.post(
                    "https://api.razorpay.com/v1/orders",
                    auth=(settings.RESOLVED_RAZORPAY_KEY_ID, settings.RESOLVED_RAZORPAY_KEY_SECRET),
                    json={
                        "amount": 100,
                        "currency": "INR",
                        "receipt": f"card_enroll_{user.id[:12]}_{int(datetime.now(timezone.utc).timestamp())}",
                        "notes": {"purpose": "rbi_coft_card_tokenization", "user_id": user.id},
                    },
                )
            if o_resp.status_code in (200, 201):
                enroll_order_id = o_resp.json().get("id")
        except Exception as exc:
            logger.warning("Card enrollment order creation notice: %s", type(exc).__name__)
    return {
        "key_id": settings.RESOLVED_RAZORPAY_KEY_ID,
        "order_id": enroll_order_id,
        "customer_id": cust_id,
        "amount": 100,
        "currency": "INR",
        "save": 1,
        "description": "Apna GaonBazaar Card Verification (RBI COFT)",
    }


@router.post("/card-enrollment/verify")
async def verify_card_enrollment(
    req: CardEnrollmentVerifyRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    if not settings.RAZORPAY_SAVED_CARDS_ENABLED:
        _pending_saved_card_tokenization_response()
    if not req.consent_given:
        raise HTTPException(status_code=400, detail="Explicit consent is required to store tokenized card metadata.")
    if not is_razorpay_configured():
        raise HTTPException(status_code=503, detail="Razorpay credentials required.")
    secret = settings.RESOLVED_RAZORPAY_KEY_SECRET
    expected_sig = hmac.new(
        secret.encode("utf-8"),
        f"{req.razorpay_order_id}|{req.razorpay_payment_id}".encode("utf-8"),
        hashlib.sha256,
    ).hexdigest()
    if not hmac.compare_digest(expected_sig, req.razorpay_signature):
        raise HTTPException(status_code=400, detail="Invalid Razorpay signature for card enrollment.")

    user_id = payload.get("sub")
    user = (await db.execute(select(User).where(User.id == user_id))).scalars().first()
    token_id = f"tok_{req.razorpay_payment_id[-12:]}"
    network = "CARD"
    card_type = "card"
    issuer = None
    last4 = "0000"
    exp_m = None
    exp_y = None
    try:
        async with httpx.AsyncClient(timeout=8.0) as client:
            p_res = await client.get(
                f"https://api.razorpay.com/v1/payments/{req.razorpay_payment_id}",
                auth=(settings.RESOLVED_RAZORPAY_KEY_ID, secret),
            )
            if p_res.status_code == 200:
                pdata = p_res.json()
                token_id = str(pdata.get("token_id") or token_id)
                card_obj = pdata.get("card") if isinstance(pdata.get("card"), dict) else {}
                network = str(card_obj.get("network") or network)
                card_type = str(card_obj.get("type") or card_type)
                issuer = card_obj.get("issuer")
                last4 = str(card_obj.get("last4") or last4)[-4:]
                exp_m = str(card_obj.get("expiry_month") or "") or None
                exp_y = str(card_obj.get("expiry_year") or "") or None
    except Exception as exc:
        logger.warning("Card enrollment metadata lookup notice: %s", type(exc).__name__)

    existing_tok = (
        await db.execute(select(SavedCardToken).where(SavedCardToken.token_id == token_id))
    ).scalars().first()
    now = datetime.now(timezone.utc)
    if existing_tok is not None:
        if existing_tok.user_id != user_id:
            raise HTTPException(
                status_code=409,
                detail="This tokenized card is already associated with another customer account.",
            )
        existing_tok.razorpay_customer_id = getattr(user, "razorpay_customer_id", None) if user else existing_tok.razorpay_customer_id
        existing_tok.network = network
        existing_tok.card_type = card_type
        existing_tok.issuer = issuer
        existing_tok.last4 = last4
        existing_tok.expiry_month = exp_m
        existing_tok.expiry_year = exp_y
        existing_tok.consent_given_at = now
        existing_tok.is_active = True
        await db.commit()
        return {"status": "SAVED", "token_id": existing_tok.token_id, "network": existing_tok.network, "last4": existing_tok.last4}

    rec = SavedCardToken(
        user_id=user_id,
        razorpay_customer_id=getattr(user, "razorpay_customer_id", None) if user else None,
        token_id=token_id,
        network=network,
        card_type=card_type,
        issuer=issuer,
        last4=last4,
        expiry_month=exp_m,
        expiry_year=exp_y,
        consent_given_at=now,
        is_active=True,
        created_at=now,
    )
    db.add(rec)
    await db.commit()
    return {"status": "SAVED", "token_id": rec.token_id, "network": rec.network, "last4": rec.last4}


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
    return {"valid": False, "resolved": False, "status": "UNAVAILABLE", "ifsc": ifsc, "bank": "", "branch": "", "city": "", "state": ""}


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
    note: str = "Saved bank accounts are used strictly for supported refund credits. Checkout supports UPI, Cards, NetBanking, EMI, and Cash on Delivery (COD)."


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

