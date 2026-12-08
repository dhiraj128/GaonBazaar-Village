import json
import secrets
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, Depends, HTTPException, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from pydantic import BaseModel, Field
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.future import select

from app.core.security import get_current_user_payload, revoke_token, revoke_user_sessions
from app.db.session import get_db
from app.models.base import (
    Address,
    AuditLog,
    Order,
    PrivacyGrievance,
    Runner,
    Store,
    User,
)

router = APIRouter(prefix="/privacy", tags=["Privacy Center & Compliance"])
security_bearer = HTTPBearer(auto_error=False)

ACTIVE_ORDER_STATUSES = [
    "PLACED",
    "CONFIRMED",
    "ACCEPTED",
    "PACKED",
    "READY_FOR_PICKUP",
    "RUNNER_ASSIGNED",
    "PICKED_UP",
    "OUT_FOR_DELIVERY",
]

ALLOWED_GRIEVANCE_CATEGORIES = {
    "DATA_ACCESS",
    "DATA_CORRECTION",
    "CONSENT_WITHDRAWAL",
    "ACCOUNT_DEACTIVATION",
    "PRIVACY_CONCERN",
    "OTHER",
}

DEFAULT_CONSENT_PREFS: Dict[str, bool] = {
    "promotional_updates": False,
    "personalized_suggestions": True,
    "analytics_diagnostics": False,
}


def _iso_utc(dt: Optional[datetime]) -> Optional[str]:
    if dt is None:
        return None
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    else:
        dt = dt.astimezone(timezone.utc)
    return dt.isoformat().replace("+00:00", "Z")


def _parse_consents(user: User) -> Dict[str, Any]:
    stored: Dict[str, Any] = {}
    raw = getattr(user, "consent_preferences", None)
    if raw:
        try:
            parsed = json.loads(raw) if isinstance(raw, str) else raw
            if isinstance(parsed, dict):
                stored = parsed
        except Exception:
            stored = {}
    return {
        "promotional_updates": bool(
            stored.get("promotional_updates", DEFAULT_CONSENT_PREFS["promotional_updates"])
        ),
        "personalized_suggestions": bool(
            stored.get("personalized_suggestions", DEFAULT_CONSENT_PREFS["personalized_suggestions"])
        ),
        "analytics_diagnostics": bool(
            stored.get("analytics_diagnostics", DEFAULT_CONSENT_PREFS["analytics_diagnostics"])
        ),
        "updated_at": stored.get("updated_at"),
    }


def _mandatory_processing_notices() -> List[Dict[str, Any]]:
    return [
        {
            "key": "order_fulfillment_and_delivery",
            "title_en": "Order Fulfillment & GPS Delivery Verification",
            "title_hi": "ऑर्डर पहुँचाना और GPS डिलीवरी जाँच",
            "description_en": "Required to match stores within 8 km, assign delivery partners, and verify doorstep delivery PINs.",
            "description_hi": "8 किमी के अंदर की दुकानें दिखाने, डिलीवरी साथी भेजने और डिलीवरी पिन जाँचने के लिए जरूरी।",
            "required": True,
            "editable": False,
        },
        {
            "key": "otp_authentication_and_security",
            "title_en": "SMS OTP Authentication & Fraud Prevention",
            "title_hi": "SMS OTP जाँच और खाते की सुरक्षा",
            "description_en": "Required to verify your mobile number securely and prevent unauthorized account access.",
            "description_hi": "मोबाइल नंबर की पक्की जाँच करने और किसी अनजान को खाता खोलने से रोकने के लिए जरूरी।",
            "required": True,
            "editable": False,
        },
        {
            "key": "statutory_tax_and_refund_records",
            "title_en": "Order Payment, Refund & Tax Compliance Records",
            "title_hi": "ऑर्डर पेमेंट, रिफंड और जरूरी कानूनी हिसाब",
            "description_en": "Completed order invoices, refund trails, and tax records are retained strictly per Indian financial regulations.",
            "description_hi": "पूरे हुए ऑर्डर के बिल, रिफंड और टैक्स के कागज़ भारतीय कानून के हिसाब से सुरक्षित रखे जाते हैं।",
            "required": True,
            "editable": False,
        },
    ]


class ConsentUpdateRequest(BaseModel):
    promotional_updates: Optional[bool] = None
    personalized_suggestions: Optional[bool] = None
    analytics_diagnostics: Optional[bool] = None


class GrievanceCreateRequest(BaseModel):
    category: str = Field(default="PRIVACY_CONCERN", max_length=60)
    subject: str = Field(..., min_length=4, max_length=160)
    description: str = Field(..., min_length=10, max_length=2500)
    contact_email: Optional[str] = Field(default=None, max_length=120)


class DeactivateAccountRequest(BaseModel):
    reason: Optional[str] = Field(default="Temporary deactivation requested by customer", max_length=500)
    confirm: bool = True


async def _build_data_export_payload(user: User, db: AsyncSession, record_request: bool = False) -> Dict[str, Any]:
    from app.api.v1.auth import parse_saved_upi_ids
    from app.api.v1.payments import _parse_saved_bank_accounts
    from app.models.base import SavedCardToken

    now = datetime.now(timezone.utc)
    if record_request:
        user.data_export_requested_at = now
        db.add(
            AuditLog(
                actor_id=user.id,
                actor_role=user.role,
                action="PRIVACY_DATA_EXPORT_REQUESTED",
                target_type="user",
                target_id=user.id,
                details="Customer accessed personal data export report",
                created_at=now,
            )
        )
        await db.commit()
        await db.refresh(user)

    addr_rows = (
        await db.execute(select(Address).where(Address.user_id == user.id))
    ).scalars().all()
    order_rows = (
        await db.execute(
            select(Order)
            .where(Order.customer_id == user.id)
            .order_by(Order.placed_at.desc())
            .limit(50)
        )
    ).scalars().all()
    grievance_rows = (
        await db.execute(
            select(PrivacyGrievance)
            .where(PrivacyGrievance.user_id == user.id)
            .order_by(PrivacyGrievance.created_at.desc())
        )
    ).scalars().all()

    saved_upis = parse_saved_upi_ids(user)
    saved_banks = _parse_saved_bank_accounts(user)
    saved_card_rows = (
        await db.execute(
            select(SavedCardToken)
            .where(SavedCardToken.user_id == user.id, SavedCardToken.is_active == True)
            .order_by(SavedCardToken.created_at.desc())
        )
    ).scalars().all()
    consents = _parse_consents(user)

    return {
        "request_id": f"EXP-{now.strftime('%Y%m%d')}-{secrets.token_hex(3).upper()}",
        "status": "READY",
        "requested_at": _iso_utc(getattr(user, "data_export_requested_at", None) or now),
        "profile": {
            "id": user.id,
            "name": user.name,
            "phone": user.phone,
            "email": user.email,
            "role": user.role,
            "preferred_language": user.preferred_language or "hi",
            "is_active": bool(user.is_active),
            "created_at": _iso_utc(user.created_at),
        },
        "addresses": [
            {
                "id": a.id,
                "title": a.title,
                "recipient_name": a.recipient_name,
                "village": a.village,
                "tola": a.tola,
                "street": a.street,
                "landmark": a.landmark,
                "block": a.block,
                "district": a.district,
                "state": a.state,
                "pin_code": a.pin_code,
                "latitude": a.latitude,
                "longitude": a.longitude,
                "is_default": bool(a.is_default),
            }
            for a in addr_rows
        ],
        "payment_references": {
            "saved_upi_ids": [
                {
                    "id": u.get("id"),
                    "masked_vpa": u.get("masked_vpa"),
                    "label": u.get("label"),
                    "is_default": bool(u.get("is_default", False)),
                }
                for u in saved_upis
            ],
            "saved_bank_accounts": [
                {
                    "id": b.get("id"),
                    "masked_account": b.get("masked_account"),
                    "ifsc_code": b.get("ifsc_code"),
                    "bank_name": b.get("bank_name"),
                    "account_holder_name": b.get("account_holder_name"),
                    "purpose": "refunds_only",
                }
                for b in saved_banks
            ],
            "preferred_netbanking_bank": getattr(user, "preferred_netbanking_bank", None),
            "saved_cards_tokenized": [
                {
                    "id": sc.id,
                    "network": sc.network,
                    "card_type": sc.card_type,
                    "issuer": sc.issuer,
                    "masked_card": f"•••• {sc.last4}",
                    "last4": sc.last4,
                    "expiry_month": sc.expiry_month,
                    "expiry_year": sc.expiry_year,
                }
                for sc in saved_card_rows
            ],
        },
        "orders_summary": {
            "total_orders": len(order_rows),
            "recent_orders": [
                {
                    "id": o.id,
                    "status": o.status,
                    "payment_method": o.payment_method,
                    "payment_status": o.payment_status,
                    "total_amount": float(o.total_amount or 0.0),
                    "placed_at": _iso_utc(o.placed_at),
                }
                for o in order_rows[:20]
            ],
        },
        "consents": consents,
        "grievances_count": len(grievance_rows),
    }


@router.get("/data-export")
async def get_my_data_export(
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """Returns only the authenticated user's own personal data summary and request metadata."""
    user_id = payload.get("sub")
    user = (await db.execute(select(User).where(User.id == user_id))).scalars().first()
    if not user:
        raise HTTPException(status_code=404, detail="User not found")
    return await _build_data_export_payload(user, db, record_request=False)


@router.post("/data-export")
async def request_my_data_export(
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """Records a user-scoped personal data request and returns the sanitized JSON data summary."""
    user_id = payload.get("sub")
    user = (await db.execute(select(User).where(User.id == user_id))).scalars().first()
    if not user:
        raise HTTPException(status_code=404, detail="User not found")
    return await _build_data_export_payload(user, db, record_request=True)


@router.get("/consents")
async def get_privacy_consents(
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    user_id = payload.get("sub")
    user = (await db.execute(select(User).where(User.id == user_id))).scalars().first()
    if not user:
        raise HTTPException(status_code=404, detail="User not found")
    return {
        "optional_consents": _parse_consents(user),
        "mandatory_processing": _mandatory_processing_notices(),
    }


@router.put("/consents")
async def update_privacy_consents(
    req: ConsentUpdateRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    user_id = payload.get("sub")
    user = (await db.execute(select(User).where(User.id == user_id))).scalars().first()
    if not user:
        raise HTTPException(status_code=404, detail="User not found")

    current = _parse_consents(user)
    now_iso = _iso_utc(datetime.now(timezone.utc))
    updated = {
        "promotional_updates": (
            bool(req.promotional_updates)
            if req.promotional_updates is not None
            else current["promotional_updates"]
        ),
        "personalized_suggestions": (
            bool(req.personalized_suggestions)
            if req.personalized_suggestions is not None
            else current["personalized_suggestions"]
        ),
        "analytics_diagnostics": (
            bool(req.analytics_diagnostics)
            if req.analytics_diagnostics is not None
            else current["analytics_diagnostics"]
        ),
        "updated_at": now_iso,
    }
    user.consent_preferences = json.dumps(updated)
    await db.commit()
    await db.refresh(user)
    return {
        "optional_consents": updated,
        "mandatory_processing": _mandatory_processing_notices(),
    }


def _serialize_grievance(g: PrivacyGrievance) -> Dict[str, Any]:
    return {
        "id": g.id,
        "reference_number": g.reference_number,
        "category": g.category,
        "subject": g.subject,
        "description": g.description,
        "contact_email": g.contact_email,
        "status": g.status,
        "resolution_notes": g.resolution_notes,
        "created_at": _iso_utc(g.created_at),
        "updated_at": _iso_utc(g.updated_at),
    }


@router.get("/grievances")
async def list_privacy_grievances(
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    user_id = payload.get("sub")
    rows = (
        await db.execute(
            select(PrivacyGrievance)
            .where(PrivacyGrievance.user_id == user_id)
            .order_by(PrivacyGrievance.created_at.desc())
        )
    ).scalars().all()
    return {
        "grievance_officer": {
            "designation": "Privacy & Grievance Desk — Apna GaonBazaar",
            "email": "contact@apnagaonbazaar.in",
            "response_window": "Up to 48 hours acknowledgement; statutory resolution within 15 days",
        },
        "grievances": [_serialize_grievance(g) for g in rows],
    }


@router.post("/grievances", status_code=status.HTTP_201_CREATED)
async def create_privacy_grievance(
    req: GrievanceCreateRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    user_id = payload.get("sub")
    user = (await db.execute(select(User).where(User.id == user_id))).scalars().first()
    if not user:
        raise HTTPException(status_code=404, detail="User not found")

    cat = (req.category or "PRIVACY_CONCERN").strip().upper()
    if cat not in ALLOWED_GRIEVANCE_CATEGORIES:
        cat = "OTHER"

    now = datetime.now(timezone.utc)
    ref_num = f"GRV-{now.strftime('%Y%m%d')}-{secrets.token_hex(3).upper()}"
    grievance = PrivacyGrievance(
        reference_number=ref_num,
        user_id=user_id,
        category=cat,
        subject=req.subject.strip(),
        description=req.description.strip(),
        contact_email=(req.contact_email.strip() if req.contact_email and req.contact_email.strip() else user.email),
        status="SUBMITTED",
        created_at=now,
        updated_at=now,
    )
    db.add(grievance)
    db.add(
        AuditLog(
            actor_id=user_id,
            actor_role=user.role,
            action="PRIVACY_GRIEVANCE_SUBMITTED",
            target_type="privacy_grievance",
            target_id=ref_num,
            details=f"Category: {cat} | Subject: {req.subject.strip()[:100]}",
            created_at=now,
        )
    )
    await db.commit()
    await db.refresh(grievance)
    return {
        "grievance": _serialize_grievance(grievance),
        "message": f"Grievance registered with reference {ref_num}. Track status inside Grievance Redressal.",
    }


@router.post("/deactivate")
async def deactivate_my_account(
    req: Optional[DeactivateAccountRequest] = None,
    credentials: Optional[HTTPAuthorizationCredentials] = Depends(security_bearer),
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """
    Temporary self-deactivation distinct from permanent account deletion:
    - Blocks admin/platform operational accounts & active in-transit orders.
    - Preserves profile, saved addresses, and order history.
    - Sets is_active=False and records deactivated_at timestamp.
    - Revokes active JWT sessions; logging back in via verified SMS OTP restores the account automatically.
    """
    if req is not None and not req.confirm:
        raise HTTPException(status_code=400, detail="Explicit confirmation is required to deactivate account.")

    user_id = payload.get("sub")
    user = (await db.execute(select(User).where(User.id == user_id))).scalars().first()
    if not user:
        raise HTTPException(status_code=404, detail="User not found")

    if user.role in {"admin", "super_admin", "hub_manager"} or user.phone in {"9800000099", "9800000098"}:
        raise HTTPException(status_code=403, detail="Administrator accounts cannot be self-deactivated.")

    confirmed_filter = (Order.payment_method == "COD") | (
        Order.payment_status.in_(("PAID", "REFUNDED", "PARTIALLY_REFUNDED"))
    )
    active_cust_order = (
        await db.execute(
            select(Order).where(
                Order.customer_id == user_id,
                Order.status.in_(ACTIVE_ORDER_STATUSES),
                confirmed_filter,
            )
        )
    ).scalars().first()
    if active_cust_order:
        raise HTTPException(
            status_code=400,
            detail="Cannot deactivate account while an order is active or in delivery. Complete or cancel active orders first.",
        )

    if user.role == "vendor":
        store = (await db.execute(select(Store).where(Store.owner_id == user_id))).scalars().first()
        if store:
            active_store_order = (
                await db.execute(
                    select(Order).where(
                        Order.store_id == store.id,
                        Order.status.in_(ACTIVE_ORDER_STATUSES),
                    )
                )
            ).scalars().first()
            if active_store_order:
                raise HTTPException(
                    status_code=400,
                    detail="Cannot deactivate account while store has active orders in progress.",
                )
            store.is_online = False
    elif user.role == "runner":
        runner = (await db.execute(select(Runner).where(Runner.user_id == user_id))).scalars().first()
        if runner:
            active_runner_job = (
                await db.execute(
                    select(Order).where(
                        Order.runner_id == runner.id,
                        Order.status.in_(ACTIVE_ORDER_STATUSES),
                    )
                )
            ).scalars().first()
            if active_runner_job:
                raise HTTPException(
                    status_code=400,
                    detail="Cannot deactivate account while an active delivery is assigned.",
                )
            runner.is_online = False

    now = datetime.now(timezone.utc)
    user.is_active = False
    user.deactivated_at = now
    db.add(
        AuditLog(
            actor_id=user_id,
            actor_role=user.role,
            action="ACCOUNT_DEACTIVATED_SELF",
            target_type="user",
            target_id=user_id,
            details=(req.reason if req and req.reason else "Customer temporary deactivation")[:400],
            created_at=now,
        )
    )

    revoke_user_sessions(user_id)
    if credentials and credentials.credentials:
        revoke_token(credentials.credentials)

    await db.commit()
    return {
        "status": "DEACTIVATED",
        "deactivated_at": _iso_utc(now),
        "reactivation_rule": "Sign in anytime with SMS OTP on your registered phone number to reactivate your account automatically.",
        "message": "Your account has been temporarily deactivated and your session has ended. Sign in again with SMS OTP whenever you want to restore access.",
    }
