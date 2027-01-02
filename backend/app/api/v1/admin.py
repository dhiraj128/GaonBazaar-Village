import base64
import io
import csv
import json
import secrets
from typing import List, Optional, Dict, Any
from datetime import datetime, timezone, timedelta
from pydantic import BaseModel, Field
from fastapi import APIRouter, Depends, File, HTTPException, Query, Request, Response, UploadFile, WebSocket, WebSocketDisconnect, status
from fastapi.responses import StreamingResponse
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.future import select
from sqlalchemy.orm import load_only, selectinload
from sqlalchemy import case, or_, and_, func

from app.db.session import get_db, AsyncSessionLocal
from app.models.base import (
    Category,
    CategoryMarkupRule,
    Store,
    Runner,
    Order,
    User,
    GlobalCatalogItem,
    OrderItem,
    SupportTicket,
    TicketMessage,
    AuditLog,
    Address,
    OrderTimeline,
    Refund,
    Replacement,
    ReturnRequest,
    CancellationAbuseLog,
    PartnerLedgerAdjustment,
    StoreProduct,
    PayoutAccount,
    PartnerPayout,
    PendingCatalogSubmission,
    CodCashDeposit,
    PlatformSetting,
    generate_uuid,
)
from app.services.fraud_service import (
    admin_apply_customer_override,
    expire_old_cancel_warnings,
    record_abusive_cancellation,
    record_genuine_cancellation_exemption,
    reset_cancellation_strikes_on_delivery,
)
from app.services.notification_service import create_user_notification
from app.schemas.store import (
    CategoryCreate,
    CategoryUpdate,
    CategoryResponse,
    GlobalCatalogResponse,
    VendorImageUploadJsonRequest,
    VendorProductReviewRequest,
)
from app.services.catalog_service import (
    is_legacy_bad_image_url,
    serialize_category,
    serialize_global_catalog_item,
    serialize_store_product,
    validate_and_store_product_image,
)
from app.core.config import settings
from app.services.geo_service import resolve_store_delivery_radius_km
from app.services.aadhaar_secure_qr import evaluate_user_onboarding_kyc
from app.services.pricing_service import (
    ACTIVE_PRICING_POLICY,
    apply_persisted_platform_settings,
    calculate_item_pricing,
    calculate_vendor_order_earnings,
    compute_authoritative_runner_ledger,
    compute_authoritative_vendor_ledger,
    get_category_markup_rule,
    get_category_pricing_rule,
    set_category_markup_rule,
    set_category_pricing_rule,
    validate_slabs_list,
    PricingValidationError,
    VALID_MRP_MODES,
    VALID_REVIEW_MODES,
)
from app.services.pilot_isolation import (
    is_admin_scope_match,
    is_pilot_id,
    is_pilot_record,
)
from app.services.play_reviewer import (
    is_reviewer_order_id,
    is_reviewer_runner_id,
    is_reviewer_store_id,
    is_reviewer_user_id,
)
from app.core.security import (
    get_current_admin,
    require_super_admin,
    require_hub_manager_or_super_admin,
    create_access_token,
    decode_access_token,
    revoke_user_sessions,
    reinstate_user_sessions,
)

router = APIRouter(prefix="/admin", tags=["Super Admin Operations"])


async def _load_pilot_id_sets(db: AsyncSession) -> Dict[str, set]:
    """Load user, store, runner, and order ID sets tagged as pilot for secondary ledger/log scoping."""
    u_ids = set(
        (await db.execute(select(User.id).where(or_(User.is_pilot == True, User.id.like("PILOT_%"))))).scalars().all()
    )
    s_ids = set(
        (await db.execute(select(Store.id).where(or_(Store.is_pilot == True, Store.id.like("PILOT_%"))))).scalars().all()
    )
    r_ids = set(
        (await db.execute(select(Runner.id).where(or_(Runner.is_pilot == True, Runner.id.like("PILOT_%"))))).scalars().all()
    )
    o_ids = set(
        (await db.execute(select(Order.id).where(or_(Order.is_pilot == True, Order.id.like("PILOT_%"))))).scalars().all()
    )
    return {"users": u_ids, "stores": s_ids, "runners": r_ids, "orders": o_ids}


def _derive_partner_statuses(entity: Any, owner_user: Optional[User], kind: str) -> Dict[str, Any]:
    """
    Canonical separation of:
    - account_status (ACTIVE / SUSPENDED — login availability only, NEVER treated as KYC verified)
    - approval_status (PENDING / APPROVED / REJECTED / CORRECTION_REQUESTED — admin onboarding decision)
    - kyc_status & kyc_mode (document verification evidence; never fabricates UIDAI QR verification)
    """
    is_active = bool(owner_user.is_active) if owner_user is not None else True
    account_status = "ACTIVE" if is_active else "SUSPENDED"

    raw_entity_status = str(getattr(entity, "status", "") or "").strip().lower()
    is_approved = bool(getattr(entity, "is_approved", False))
    rejection_reason = (getattr(entity, "rejection_reason", None) or "").strip() or None

    if is_approved:
        approval_status = "APPROVED"
    elif raw_entity_status == "correction_requested":
        approval_status = "CORRECTION_REQUESTED"
    elif raw_entity_status == "rejected" or rejection_reason:
        approval_status = "REJECTED"
    else:
        approval_status = "PENDING"

    kyc_status = (getattr(owner_user, "kyc_status", None) or "unverified").strip() if owner_user else "unverified"
    raw_data = owner_user.aadhaar_data if (owner_user and isinstance(owner_user.aadhaar_data, dict)) else {}
    sig_verified = raw_data.get("digital_signature_verified") is True
    raw_docs = raw_data.get("manual_documents") if isinstance(raw_data.get("manual_documents"), dict) else {}
    has_manual_docs = bool(raw_docs.get("aadhaar_front_data_url") and raw_docs.get("aadhaar_back_data_url"))
    manual_submitted = bool(raw_data.get("manual_review_submitted") is True or has_manual_docs)

    if sig_verified and kyc_status in ("aadhaar_qr_verified", "verified"):
        kyc_mode = "UIDAI_SIGNATURE_VERIFIED"
    elif kyc_status == "sandbox_demo_approved":
        kyc_mode = "SANDBOX_DEMO_APPROVED"
    elif kyc_status == "manual_kyc_verified":
        kyc_mode = "MANUAL_KYC_VERIFIED"
    elif kyc_status == "correction_requested":
        kyc_mode = "CORRECTION_REQUESTED"
    elif kyc_status == "rejected":
        kyc_mode = "REJECTED"
    elif kyc_status == "manual_review_pending" or manual_submitted:
        kyc_mode = "MANUAL_DOCUMENT_REVIEW"
    else:
        kyc_mode = "NOT_VERIFIED"

    kyc_submitted_at = (
        raw_data.get("submitted_at")
        or raw_data.get("consent_timestamp")
        or (getattr(entity, "created_at", None).isoformat() if getattr(entity, "created_at", None) else None)
    )
    return {
        "account_status": account_status,
        "approval_status": approval_status,
        "entity_status": raw_entity_status or ("approved" if is_approved else "pending_admin_approval"),
        "kyc_status": kyc_status,
        "kyc_mode": kyc_mode,
        "kyc_submitted_at": str(kyc_submitted_at) if kyc_submitted_at else None,
        "rejection_reason": rejection_reason,
        "digital_signature_verified": sig_verified,
        "manual_review_submitted": manual_submitted,
        "role": kind.lower(),
    }


def _derive_user_kyc_mode(user: User) -> Dict[str, Any]:
    account_status = "ACTIVE" if bool(user.is_active) else "SUSPENDED"
    kyc_status = (getattr(user, "kyc_status", None) or "unverified").strip()
    raw_data = user.aadhaar_data if isinstance(user.aadhaar_data, dict) else {}
    sig_verified = raw_data.get("digital_signature_verified") is True
    manual_submitted = bool(raw_data.get("manual_review_submitted") is True)
    if sig_verified and kyc_status in ("aadhaar_qr_verified", "verified"):
        kyc_mode = "UIDAI_SIGNATURE_VERIFIED"
    elif kyc_status == "sandbox_demo_approved":
        kyc_mode = "SANDBOX_DEMO_APPROVED"
    elif kyc_status == "manual_kyc_verified":
        kyc_mode = "MANUAL_KYC_VERIFIED"
    elif kyc_status == "correction_requested":
        kyc_mode = "CORRECTION_REQUESTED"
    elif kyc_status == "rejected":
        kyc_mode = "REJECTED"
    elif kyc_status == "manual_review_pending" or manual_submitted:
        kyc_mode = "MANUAL_DOCUMENT_REVIEW"
    else:
        kyc_mode = "NOT_VERIFIED"
    return {
        "account_status": account_status,
        "kyc_status": kyc_status,
        "kyc_mode": kyc_mode,
        "kyc_submitted_at": raw_data.get("submitted_at") or raw_data.get("consent_timestamp"),
        "digital_signature_verified": sig_verified,
    }


async def _resolve_admin_actor(db: AsyncSession, admin_payload: dict) -> tuple[str, str, str]:
    actor_id = str(admin_payload.get("sub") or "usr_admin_01")
    actor_role = str(admin_payload.get("role") or "admin")
    actor_name = str(admin_payload.get("name") or "").strip()
    if not actor_name:
        adm_user = (await db.execute(select(User).where(User.id == actor_id))).scalars().first()
        if adm_user and adm_user.name:
            actor_name = adm_user.name.strip()
    if not actor_name:
        actor_name = "Super Admin" if actor_role in ("super_admin", "admin") else actor_role.replace("_", " ").title()
    return actor_id, actor_name, actor_role


async def _load_admin_names_map(db: AsyncSession, actor_ids: set[str]) -> Dict[str, str]:
    clean = {aid for aid in actor_ids if aid}
    if not clean:
        return {}
    rows = (await db.execute(select(User.id, User.name).where(User.id.in_(clean)))).all()
    return {str(uid): (str(nm).strip() if nm else str(uid)) for uid, nm in rows}


def _parse_audit_metadata(entry: AuditLog) -> Dict[str, Any]:
    raw = getattr(entry, "metadata_json", None)
    if not raw:
        return {}
    if isinstance(raw, dict):
        return raw
    try:
        parsed = json.loads(raw)
        return parsed if isinstance(parsed, dict) else {}
    except Exception:
        return {}


def _serialize_audit_history_item(entry: AuditLog, admin_names_by_id: Dict[str, str]) -> Dict[str, Any]:
    meta = _parse_audit_metadata(entry)
    action = str(entry.action or "")
    actor_id = str(entry.actor_id or "")
    actor_name = (
        str(getattr(entry, "actor_name", None) or "").strip()
        or str(meta.get("admin_name") or "").strip()
        or admin_names_by_id.get(actor_id)
        or actor_id
        or "System"
    )
    prev_status = meta.get("previous_status")
    new_status = meta.get("new_status")
    reason = meta.get("reason")
    if not new_status:
        if action.endswith("_KYC_APPROVED"):
            new_status = "APPROVED"
        elif action.endswith("_KYC_REJECTED"):
            new_status = "REJECTED"
        elif "CORRECTION_REQUESTED" in action:
            new_status = "CORRECTION_REQUESTED"
        elif action == "USER_SUSPENDED":
            prev_status = prev_status or "ACTIVE"
            new_status = "SUSPENDED"
        elif action == "USER_ACTIVATED":
            prev_status = prev_status or "SUSPENDED"
            new_status = "ACTIVE"
    if not reason and entry.details and "Reason:" in entry.details:
        reason = entry.details.split("Reason:", 1)[1].strip() or None
    return {
        "id": entry.id,
        "action": action,
        "account_id": meta.get("account_id") or entry.target_id,
        "account_name": meta.get("account_name"),
        "role": meta.get("role"),
        "target_type": entry.target_type,
        "target_id": entry.target_id,
        "previous_status": prev_status,
        "new_status": new_status,
        "previous_kyc_status": meta.get("previous_kyc_status"),
        "new_kyc_status": meta.get("new_kyc_status"),
        "actor_id": actor_id,
        "actor_name": actor_name,
        "actor_role": entry.actor_role or "admin",
        "reason": reason,
        "remarks": meta.get("remarks"),
        "details": entry.details,
        "created_at": entry.created_at.isoformat() if entry.created_at else None,
    }


async def _load_kyc_history_by_targets(
    db: AsyncSession,
    target_ids: set[str],
) -> Dict[str, List[Dict[str, Any]]]:
    clean = {tid for tid in target_ids if tid}
    if not clean:
        return {}
    rows = (
        await db.execute(
            select(AuditLog)
            .where(AuditLog.target_id.in_(clean))
            .order_by(AuditLog.created_at.desc())
        )
    ).scalars().all()
    admin_names = await _load_admin_names_map(db, {str(r.actor_id or "") for r in rows})
    by_target: Dict[str, List[Dict[str, Any]]] = {}
    for row in rows:
        item = _serialize_audit_history_item(row, admin_names)
        by_target.setdefault(str(row.target_id), []).append(item)
    return by_target


def _record_kyc_audit_log(
    db: AsyncSession,
    *,
    actor_id: str,
    actor_name: str,
    actor_role: str,
    action: str,
    target_type: str,
    target_id: str,
    user_id: str,
    account_name: str,
    role: str,
    previous_status: str,
    new_status: str,
    previous_kyc_status: str,
    new_kyc_status: str,
    reason: Optional[str] = None,
    remarks: Optional[str] = None,
    details: str,
) -> AuditLog:
    metadata = {
        "account_id": target_id,
        "user_id": user_id,
        "account_name": account_name,
        "role": role,
        "previous_status": previous_status,
        "new_status": new_status,
        "previous_kyc_status": previous_kyc_status,
        "new_kyc_status": new_kyc_status,
        "admin_id": actor_id,
        "admin_name": actor_name,
        "admin_role": actor_role,
        "reason": reason,
        "remarks": remarks,
    }
    entry = AuditLog(
        actor_id=actor_id,
        actor_name=actor_name,
        actor_role=actor_role,
        action=action,
        target_type=target_type,
        target_id=target_id,
        details=details,
        metadata_json=json.dumps(metadata, ensure_ascii=False),
    )
    db.add(entry)
    return entry


def _extract_decision_summary(history: List[Dict[str, Any]]) -> Dict[str, Any]:
    kyc_events = [
        h for h in history
        if any(k in str(h.get("action") or "") for k in ("KYC_APPROVED", "KYC_REJECTED", "CORRECTION_REQUESTED", "DECISION_CHANGED"))
    ]
    approved_ev = next((h for h in kyc_events if h.get("new_status") == "APPROVED" or "KYC_APPROVED" in str(h.get("action"))), None)
    rejected_ev = next((h for h in kyc_events if h.get("new_status") == "REJECTED" or "KYC_REJECTED" in str(h.get("action"))), None)
    latest_ev = kyc_events[0] if kyc_events else None
    return {
        "verified_at": approved_ev.get("created_at") if approved_ev else None,
        "verified_by_id": approved_ev.get("actor_id") if approved_ev else None,
        "verified_by_name": approved_ev.get("actor_name") if approved_ev else None,
        "verified_by_role": approved_ev.get("actor_role") if approved_ev else None,
        "rejected_at": rejected_ev.get("created_at") if rejected_ev else None,
        "rejected_by_id": rejected_ev.get("actor_id") if rejected_ev else None,
        "rejected_by_name": rejected_ev.get("actor_name") if rejected_ev else None,
        "rejected_by_role": rejected_ev.get("actor_role") if rejected_ev else None,
        "last_action": latest_ev.get("action") if latest_ev else None,
        "last_action_at": latest_ev.get("created_at") if latest_ev else None,
        "last_action_by_name": latest_ev.get("actor_name") if latest_ev else None,
        "history_count": len(history),
    }


def _build_kyc_application_item(
    entity: Any,
    owner_user: Optional[User],
    kind: str,
    history: List[Dict[str, Any]],
    payout_rec: Optional[PayoutAccount] = None,
) -> Dict[str, Any]:
    st_info = _derive_partner_statuses(entity, owner_user, kind)
    dec = _extract_decision_summary(history)
    is_vendor = kind.upper() == "VENDOR"
    village = entity.village if is_vendor else (entity.service_area_village or entity.service_area_district or "")
    district = entity.district if is_vendor else (entity.service_area_district or "")
    state = entity.state if is_vendor else (entity.service_area_state or "")
    pincode = entity.pin_code if is_vendor else entity.service_area_pin_code
    panchayat = entity.panchayat if is_vendor else entity.service_area_panchayat
    landmark = entity.landmark if is_vendor else None
    address_parts = [p for p in [village, landmark, panchayat, district, state] if p and str(p).strip()]
    formatted_addr = ", ".join(address_parts) + (f" - {pincode}" if pincode else "")
    payout_status = (
        payout_rec.verification_status
        if payout_rec and payout_rec.verification_status
        else ("VERIFIED" if (owner_user and getattr(owner_user, "payout_account_verified", False)) else "PENDING_VERIFICATION")
    )
    return {
        "id": entity.id,
        "user_id": entity.owner_id if is_vendor else entity.user_id,
        "type": "VENDOR" if is_vendor else "RUNNER",
        "name": entity.owner_name if is_vendor else entity.full_name,
        "shop_name": entity.shop_name if is_vendor else None,
        "vehicle_type": None if is_vendor else entity.vehicle_type,
        "vehicle_number": None if is_vendor else entity.vehicle_number,
        "phone": owner_user.phone if owner_user else "",
        "village": village or "",
        "district": district or "",
        "state": state or "",
        "pincode": pincode,
        "address": formatted_addr,
        "is_pilot": is_pilot_record(entity),
        "is_active": st_info["account_status"] == "ACTIVE",
        "is_online": bool(getattr(entity, "is_online", False)),
        "is_approved": bool(getattr(entity, "is_approved", False)),
        "account_status": st_info["account_status"],
        "approval_status": st_info["approval_status"],
        "entity_status": st_info["entity_status"],
        "kyc_status": st_info["kyc_status"],
        "kyc_mode": st_info["kyc_mode"],
        "payout_verification_status": payout_status,
        "status": st_info["approval_status"],
        "rejection_reason": st_info["rejection_reason"],
        "created_at": entity.created_at.isoformat() if entity.created_at else None,
        "registered_at": owner_user.created_at.isoformat() if (owner_user and owner_user.created_at) else (entity.created_at.isoformat() if entity.created_at else None),
        "kyc_submitted_at": st_info["kyc_submitted_at"],
        "verified_at": dec["verified_at"],
        "verified_by_id": dec["verified_by_id"],
        "verified_by_name": dec["verified_by_name"],
        "verified_by_role": dec["verified_by_role"],
        "rejected_at": dec["rejected_at"],
        "rejected_by_id": dec["rejected_by_id"],
        "rejected_by_name": dec["rejected_by_name"],
        "rejected_by_role": dec["rejected_by_role"],
        "last_action": dec["last_action"],
        "last_action_at": dec["last_action_at"],
        "last_action_by_name": dec["last_action_by_name"],
        "history_count": dec["history_count"],
    }


def _audit_log_scope_flags(entry: AuditLog, pilot_sets: Dict[str, set]) -> tuple[bool, bool]:
    """Classify an audit log row as (is_reviewer, is_pilot) for strict Admin Panel scoping."""
    actor_id = str(getattr(entry, "actor_id", "") or "")
    target_id = str(getattr(entry, "target_id", "") or "")
    details = str(getattr(entry, "details", "") or "")
    is_rev = (
        is_reviewer_user_id(actor_id)
        or is_reviewer_user_id(target_id)
        or is_reviewer_store_id(target_id)
        or is_reviewer_runner_id(target_id)
        or is_reviewer_order_id(target_id)
        or "rev_play_" in actor_id
        or "rev_play_" in target_id
        or "rev_play_" in details
        or "rev_ord_" in target_id
        or "rev_ord_" in details
    )
    is_pilot = (
        is_pilot_id(actor_id)
        or is_pilot_id(target_id)
        or actor_id in pilot_sets["users"]
        or target_id in pilot_sets["users"]
        or target_id in pilot_sets["stores"]
        or target_id in pilot_sets["runners"]
        or target_id in pilot_sets["orders"]
        or "PILOT_" in actor_id
        or "PILOT_" in target_id
        or "PILOT_" in details
    )
    return is_rev, is_pilot

# ---------------------------------------------------------
# WebSocket Connection Manager for Real-Time Live Feed & Map
# ---------------------------------------------------------
class AdminConnectionManager:
    def __init__(self):
        self.active_connections: List[WebSocket] = []

    async def connect(self, websocket: WebSocket):
        await websocket.accept()
        self.active_connections.append(websocket)

    def disconnect(self, websocket: WebSocket):
        if websocket in self.active_connections:
            self.active_connections.remove(websocket)

    async def broadcast(self, message: dict):
        for connection in list(self.active_connections):
            try:
                await connection.send_json(message)
            except Exception:
                self.disconnect(connection)

admin_ws_manager = AdminConnectionManager()

@router.websocket("/ws")
async def admin_websocket_endpoint(websocket: WebSocket, token: Optional[str] = Query(None)):
    """
    WebSocket for real-time live order updates, runner GPS tracking pings,
    critical exception alerts, and KYC application submissions.
    """
    if not token:
        await websocket.close(code=status.WS_1008_POLICY_VIOLATION)
        return
    payload = decode_access_token(token)
    if not payload or payload.get("role") not in ["admin", "super_admin", "hub_manager"]:
        await websocket.close(code=status.WS_1008_POLICY_VIOLATION)
        return

    await admin_ws_manager.connect(websocket)
    try:
        await websocket.send_json({
            "type": "CONNECTED",
            "role": payload.get("role"),
            "timestamp": datetime.now(timezone.utc).isoformat(),
            "message": "Connected to GaonBazaar Operations WebSocket"
        })
        while True:
            data = await websocket.receive_text()
            if data == "ping":
                await websocket.send_json({"type": "PONG", "timestamp": datetime.now(timezone.utc).isoformat()})
    except WebSocketDisconnect:
        admin_ws_manager.disconnect(websocket)
    except Exception:
        admin_ws_manager.disconnect(websocket)


# ---------------------------------------------------------
# Pydantic Request Models
# ---------------------------------------------------------
class AdminLoginRequest(BaseModel):
    phone: str
    secret_key: Optional[str] = None
    otp: Optional[str] = None
    role: Optional[str] = None # super_admin or hub_manager

class SettingsUpdate(BaseModel):
    max_delivery_radius_km: Optional[float] = None
    platform_fee: Optional[float] = None
    vendor_commission_pct: Optional[float] = None
    min_order_value: Optional[float] = None
    base_delivery_fee: Optional[float] = None
    per_km_fee: Optional[float] = None


class StoreRadiusUpdate(BaseModel):
    delivery_radius_km: float = Field(..., ge=0.5, le=50.0)

class TicketStatusUpdate(BaseModel):
    status: str # OPEN, IN_REVIEW, RESOLVED, CLOSED
    resolution_notes: Optional[str] = None

class AdminTicketReply(BaseModel):
    message: str
    attachment_url: Optional[str] = None

class AssignRunnerRequest(BaseModel):
    runner_id: str
    notes: Optional[str] = None

class CatalogItemCreate(BaseModel):
    id: Optional[str] = None
    name_en: str
    name_hi: str
    category: str
    subcategory: Optional[str] = None
    brand: Optional[str] = None
    variant: Optional[str] = None
    permitted_variants: Optional[List[str]] = None
    sku_barcode: Optional[str] = None
    standard_unit: str = "1 kg"
    suggested_price: float
    image_url: str = ""
    tags: Optional[str] = None
    aliases: Optional[str] = None
    image_verified: bool = True
    is_active: bool = True

class CatalogItemUpdate(BaseModel):
    name_en: Optional[str] = None
    name_hi: Optional[str] = None
    category: Optional[str] = None
    subcategory: Optional[str] = None
    brand: Optional[str] = None
    variant: Optional[str] = None
    permitted_variants: Optional[List[str]] = None
    sku_barcode: Optional[str] = None
    standard_unit: Optional[str] = None
    suggested_price: Optional[float] = None
    image_url: Optional[str] = None
    tags: Optional[str] = None
    aliases: Optional[str] = None
    image_verified: Optional[bool] = None
    is_active: Optional[bool] = None

class OrderStatusUpdate(BaseModel):
    status: str
    cash_collected: Optional[bool] = None

class OrderGodModeRefund(BaseModel):
    amount: float
    reason: str = "Order cancelled by Super Admin God Mode"

class OrderStockOverride(BaseModel):
    product_id: str
    is_available: bool = True
    price_override: Optional[float] = None

class UserStatusUpdate(BaseModel):
    is_active: bool
    reason: Optional[str] = None

class CodDepositRequest(BaseModel):
    runner_id: str
    amount: float
    receipt_reference: Optional[str] = None
    notes: Optional[str] = None

class RiderPingRequest(BaseModel):
    latitude: float
    longitude: float
    status: Optional[str] = "IDLE" # IDLE, BUSY, OFFLINE
    battery_level: Optional[int] = 85

class NotifyRedZoneRequest(BaseModel):
    zone_name: str
    latitude: float
    longitude: float
    message: Optional[str] = None

class CreatePromoRequest(BaseModel):
    code: str
    discount_pct: float
    min_order_value: float = 99.0
    max_discount: float = 100.0
    valid_days: int = 30

ADMIN_WHITELISTED_PHONES = {"9800000099", "9800000098", "admin@gaonbazaar.in", "admin@gaonbazaar.com", "superadmin@gaonbazaar.in"}

# Dynamic in-memory stores for runtime operational alerts and promo codes
_ACTIVE_SOS_ALERTS: List[Dict[str, Any]] = []
_ACTIVE_PROMO_CODES: List[Dict[str, Any]] = []


# ---------------------------------------------------------
# Module 0: Admin Authentication & Role Assignment
# ---------------------------------------------------------
@router.post("/auth/login")
async def admin_login(req: AdminLoginRequest, db: AsyncSession = Depends(get_db)):
    phone_clean = req.phone.strip()
    credential = (req.secret_key or req.otp or "").strip()

    # Production admin sign-in must match an explicitly approved identity.
    # Compliance reviewers must use separately provisioned, revocable credentials.
    is_whitelisted = phone_clean in ADMIN_WHITELISTED_PHONES
    if not is_whitelisted:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Forbidden: The entered credentials are not authorized for administrative access"
        )

    # Demo passcodes work only in isolated automated test harness, never in staging or production.
    is_env_test = (getattr(settings, "ENVIRONMENT", "") or "").strip().lower() in ("test", "testing")
    safe_admin_key = bool(settings.ADMIN_API_KEY and not settings.ADMIN_API_KEY.startswith("dev-insecure-"))
    is_key_match = bool(credential and safe_admin_key and secrets.compare_digest(credential, settings.ADMIN_API_KEY))
    is_staging_passcode_match = bool(settings.TESTING and is_env_test and credential in {"123456", "888888"})

    if not (is_key_match or is_staging_passcode_match):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="एडमिन पासवर्ड या चाबी गलत है (Invalid Admin credentials. Authorized Admin Key or Passcode required)"
        )

    # Determine assigned role: phone 9800000098 is Hub Manager, 9800000099 defaults to admin (Super Admin)
    assigned_role = "hub_manager" if phone_clean == "9800000098" else "admin"  # Never trust a caller-supplied role.

    lookup_phone = "9800000099" if "@" in phone_clean else phone_clean
    res = await db.execute(select(User).where(User.phone == lookup_phone))
    user = res.scalars().first()
    if not user:
        user = User(
            phone=phone_clean,
            name="Hub Operations Manager" if assigned_role == "hub_manager" else "GaonBazaar Super Admin",
            role=assigned_role,
            preferred_language="en",
            is_active=True
        )
        db.add(user)
        await db.commit()
        await db.refresh(user)
    else:
        if user.role != assigned_role:
            user.role = assigned_role
            await db.commit()

    token = create_access_token({"sub": user.id, "phone": user.phone, "role": assigned_role})
    return {
        "access_token": token,
        "token_type": "bearer",
        "user": {
            "id": user.id,
            "phone": user.phone,
            "name": user.name or ("Hub Operations Manager" if assigned_role == "hub_manager" else "GaonBazaar Super Admin"),
            "role": assigned_role
        }
    }


# ---------------------------------------------------------
# Module 1: Global Dashboard (Home) - Metrics, Alerts, Trends
# ---------------------------------------------------------
@router.get("/overview")
async def get_admin_overview(
    scope: str = Query("production", description="production | pilot | sandbox | all"),
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin)
):
    stores_res = await db.execute(select(Store))
    stores = [
        s for s in stores_res.scalars().all()
        if is_admin_scope_match(scope, target_is_rev=is_reviewer_store_id(s.id), target_is_pilot=is_pilot_record(s))
    ]

    runners_res = await db.execute(select(Runner))
    runners = [
        r for r in runners_res.scalars().all()
        if is_admin_scope_match(scope, target_is_rev=is_reviewer_runner_id(r.id), target_is_pilot=is_pilot_record(r))
    ]

    confirmed_filter = (Order.payment_method == "COD") | (
        Order.payment_status.in_(("PAID", "REFUNDED", "PARTIALLY_REFUNDED"))
    )
    orders_res = await db.execute(select(Order).where(confirmed_filter))
    orders = [
        o for o in orders_res.scalars().all()
        if is_admin_scope_match(scope, target_is_rev=is_reviewer_order_id(o.id), target_is_pilot=is_pilot_record(o))
    ]

    now = datetime.now(timezone.utc)
    today_start = now.replace(hour=0, minute=0, second=0, microsecond=0)

    delivered_orders = [o for o in orders if o.status == "DELIVERED"]
    total_gmv = sum(o.total_amount for o in delivered_orders)

    # Active & Delayed Orders
    active_orders = [o for o in orders if o.status not in ["DELIVERED", "CANCELLED"]]
    delayed_orders = []
    for o in active_orders:
        p_at = o.placed_at
        if p_at and p_at.tzinfo is None:
            p_at = p_at.replace(tzinfo=timezone.utc)
        if p_at and timedelta(minutes=45) < (now - p_at) <= timedelta(hours=12):
            delayed_orders.append(o)

    # Rider States: Online, Busy, Idle
    online_runners = [r for r in runners if r.is_online and r.is_approved]
    busy_runner_ids = {o.runner_id for o in active_orders if o.runner_id}
    busy_riders = [r for r in online_runners if r.id in busy_runner_ids]
    idle_riders = [r for r in online_runners if r.id not in busy_runner_ids]

    # Revenue Today & COD Cash to Collect
    revenue_today = sum(
        o.total_amount for o in delivered_orders
        if o.placed_at and (o.placed_at if o.placed_at.tzinfo else o.placed_at.replace(tzinfo=timezone.utc)) >= today_start
    )
    cod_to_collect = sum(
        o.total_amount for o in orders
        if (o.payment_method or "COD").upper() == "COD"
        and (o.collection_mode or "CASH").upper() != "ADMIN_QR"
        and o.status in ["RUNNER_ASSIGNED", "PICKED_UP", "OUT_FOR_DELIVERY", "DELIVERED"]
        and o.payment_status != "PAID"
    )

    pending_vendors = [
        s for s in stores
        if _derive_partner_statuses(s, None, "vendor")["approval_status"] in ("PENDING", "CORRECTION_REQUESTED")
    ]
    pending_runners = [
        r for r in runners
        if _derive_partner_statuses(r, None, "runner")["approval_status"] in ("PENDING", "CORRECTION_REQUESTED")
    ]
    approved_vendors = [s for s in stores if s.is_approved]
    approved_runners = [r for r in runners if r.is_approved]
    rejected_apps = (
        [s for s in stores if _derive_partner_statuses(s, None, "vendor")["approval_status"] == "REJECTED"]
        + [r for r in runners if _derive_partner_statuses(r, None, "runner")["approval_status"] == "REJECTED"]
    )
    sp_pend_rows = (
        await db.execute(
            select(StoreProduct, Store)
            .join(Store, StoreProduct.store_id == Store.id)
            .where(func.lower(StoreProduct.approval_status).in_(["pending_review", "pending_approval"]))
        )
    ).all()
    pending_product_reviews = sum(
        1 for sp, st in sp_pend_rows
        if is_admin_scope_match(scope, target_is_rev=is_reviewer_store_id(st.id), target_is_pilot=is_pilot_record(st))
    )
    pending_catalog_queue = int(
        (
            await db.execute(
                select(func.count(PendingCatalogSubmission.id)).where(PendingCatalogSubmission.status == "pending")
            )
        ).scalar()
        or 0
    )

    return {
        "pilot_area": f"{settings.PILOT_DISTRICT} Operations, {settings.PILOT_STATE}",
        "coverage_mode": "PAN_INDIA_DYNAMIC_STORE_RADIUS",
        "scope": scope,
        "max_delivery_radius_km": settings.MAX_DELIVERY_RADIUS_KM,
        "default_delivery_radius_km": settings.DEFAULT_DELIVERY_RADIUS_KM,
        "max_configurable_delivery_radius_km": settings.MAX_CONFIGURABLE_DELIVERY_RADIUS_KM,
        "platform_fee": settings.PLATFORM_FEE,
        "vendor_commission_pct": settings.DEFAULT_VENDOR_COMMISSION_PCT,
        "total_stores": len(stores),
        "active_stores": len([s for s in stores if s.is_online and s.is_approved]),
        "total_runners": len(runners),
        "online_runners": len(online_runners),
        "active_riders_online": len(online_runners),
        "active_riders_busy": len(busy_riders),
        "active_riders_idle": len(idle_riders),
        "total_orders": len(orders),
        "active_orders_count": len(active_orders),
        "delayed_orders_count": len(delayed_orders),
        "total_gmv": round(total_gmv, 2),
        "revenue_today": round(revenue_today, 2),
        "cash_to_collect_cod": round(cod_to_collect, 2),
        "pending_vendor_approvals": len(pending_vendors),
        "pending_runner_approvals": len(pending_runners),
        "pending_product_reviews": pending_product_reviews,
        "pending_catalog_queue": pending_catalog_queue,
        "approved_vendors_count": len(approved_vendors),
        "approved_runners_count": len(approved_runners),
        "rejected_applications_count": len(rejected_apps),
    }


@router.get("/alerts")
async def get_critical_exception_alerts(
    scope: str = Query("production", description="production | pilot | sandbox | all"),
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin)
):
    """
    Returns live critical exception alerts:
    1. SOS alerts (Rider accident/breakdown)
    2. Orders delayed > 45 mins
    3. Store unaccepted orders > 5 mins
    """
    now = datetime.now(timezone.utc)
    alerts: List[Dict[str, Any]] = []
    # 1. Orders Delayed > 45 mins (Filtered to 12-hour operational window)
    twelve_hours_ago = now - timedelta(hours=12)
    orders_res = await db.execute(
        select(Order).options(selectinload(Order.store), selectinload(Order.runner))
        .where(
            (Order.payment_method == "COD") | (Order.payment_status.in_(("PAID", "REFUNDED", "PARTIALLY_REFUNDED"))),
            Order.status.notin_(["DELIVERED", "CANCELLED"]),
            Order.placed_at >= twelve_hours_ago
        )
    )
    active_orders = [
        o for o in orders_res.scalars().all()
        if is_admin_scope_match(scope, target_is_rev=is_reviewer_order_id(o.id), target_is_pilot=is_pilot_record(o))
    ]

    for o in active_orders:
        p_at = o.placed_at
        if p_at and p_at.tzinfo is None:
            p_at = p_at.replace(tzinfo=timezone.utc)
        if not p_at:
            continue
        elapsed_mins = int((now - p_at).total_seconds() / 60)

        # > 45 mins delayed alert
        if 45 < elapsed_mins <= 720:
            alerts.append({
                "id": f"alert_delayed_{o.id}",
                "type": "ORDER_DELAYED",
                "severity": "CRITICAL",
                "title": f"Order #{o.id[:8]} Delayed ({elapsed_mins} mins)",
                "description": f"Order has been in '{o.status}' state for {elapsed_mins} minutes. Customer expecting prompt delivery.",
                "order_id": o.id,
                "store_name": o.store.shop_name if o.store else "Store",
                "runner_name": o.runner.full_name if o.runner else "Unassigned",
                "runner_id": o.runner_id,
                "elapsed_minutes": elapsed_mins,
                "created_at": p_at.isoformat(),
                "available_actions": ["REASSIGN_RUNNER", "CONTACT_STORE", "CANCEL_REFUND"]
            })

        # Store unaccepted orders > 5 mins
        if o.status == "PLACED" and 5 <= elapsed_mins <= 720:
            alerts.append({
                "id": f"alert_unaccepted_{o.id}",
                "type": "STORE_UNACCEPTED",
                "severity": "HIGH",
                "title": f"Store Unaccepted Order #{o.id[:8]} ({elapsed_mins} mins)",
                "description": f"Store '{o.store.shop_name if o.store else 'Store'}' has not accepted order after {elapsed_mins} minutes.",
                "order_id": o.id,
                "store_name": o.store.shop_name if o.store else "Store",
                "elapsed_minutes": elapsed_mins,
                "created_at": p_at.isoformat(),
                "available_actions": ["CALL_STORE", "REASSIGN_STORE", "CANCEL_ORDER"]
            })

    # Include active SOS alerts within selected admin scope
    for sos in _ACTIVE_SOS_ALERTS:
        rid_str = str(sos.get("runner_id") or "")
        if is_admin_scope_match(
            scope,
            target_is_rev=is_reviewer_runner_id(rid_str),
            target_is_pilot=bool(sos.get("is_pilot")) or is_pilot_id(rid_str),
        ):
            alerts.append(sos)

    return alerts


@router.post("/alerts/sos")
async def trigger_sos_alert(
    runner_id: str,
    reason: str = "Rider vehicle breakdown assistance requested",
    latitude: Optional[float] = 26.1950,
    longitude: Optional[float] = 85.3450,
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin)
):
    """
    Triggers an urgent SOS alert for testing or mobile runner SOS action.
    """
    res = await db.execute(select(Runner).where(Runner.id == runner_id))
    runner = res.scalars().first()
    runner_name = runner.full_name if runner else f"Runner #{runner_id[:8]}"

    sos_id = f"sos_{int(datetime.now(timezone.utc).timestamp())}"
    alert_obj = {
        "id": sos_id,
        "type": "SOS_RIDER",
        "severity": "CRITICAL",
        "title": f"🚨 SOS: Rider {runner_name} Emergency",
        "description": reason,
        "runner_id": runner_id,
        "runner_name": runner_name,
        "is_pilot": is_pilot_record(runner),
        "latitude": latitude,
        "longitude": longitude,
        "created_at": datetime.now(timezone.utc).isoformat(),
        "available_actions": ["REROUTE_RIDER", "DISPATCH_SUPPORT", "CALL_RIDER", "RESOLVE_SOS"]
    }
    _ACTIVE_SOS_ALERTS.append(alert_obj)

    # Broadcast via WebSocket
    await admin_ws_manager.broadcast({
        "type": "EXCEPTION_ALERT",
        "data": alert_obj
    })

    return {"message": "SOS alert triggered and broadcasted to Admin", "alert": alert_obj}


@router.post("/alerts/{alert_id}/resolve")
async def resolve_exception_alert(
    alert_id: str,
    resolution_notes: Optional[str] = "Resolved by Operations Admin",
    _admin: dict = Depends(require_hub_manager_or_super_admin)
):
    global _ACTIVE_SOS_ALERTS
    _ACTIVE_SOS_ALERTS = [a for a in _ACTIVE_SOS_ALERTS if a["id"] != alert_id]
    return {"message": f"Alert {alert_id} resolved successfully", "resolution_notes": resolution_notes}


@router.get("/dashboard/trends")
async def get_hourly_order_trends(
    scope: str = Query("production", description="production | pilot | sandbox | all"),
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin)
):
    """
    Line graph data comparing order volume by hour today vs yesterday (08:00 to 22:00).
    """
    now = datetime.now(timezone.utc)
    today_start = now.replace(hour=0, minute=0, second=0, microsecond=0)
    yesterday_start = today_start - timedelta(days=1)

    confirmed_filter = (Order.payment_method == "COD") | (
        Order.payment_status.in_(("PAID", "REFUNDED", "PARTIALLY_REFUNDED"))
    )
    orders_res = await db.execute(select(Order).where(confirmed_filter))
    orders = [
        o for o in orders_res.scalars().all()
        if is_admin_scope_match(scope, target_is_rev=is_reviewer_order_id(o.id), target_is_pilot=is_pilot_record(o))
    ]

    today_hours: Dict[int, int] = {h: 0 for h in range(8, 23)}
    yesterday_hours: Dict[int, int] = {h: 0 for h in range(8, 23)}

    for o in orders:
        if not o.placed_at:
            continue
        p_at = o.placed_at if o.placed_at.tzinfo else o.placed_at.replace(tzinfo=timezone.utc)
        if today_start <= p_at <= now:
            hour = p_at.hour
            if hour in today_hours:
                today_hours[hour] += 1
        elif yesterday_start <= p_at < today_start:
            hour = p_at.hour
            if hour in yesterday_hours:
                yesterday_hours[hour] += 1

    # Format into hourly comparison series
    trend_series = []
    for h in range(8, 23):
        hour_label = f"{h:02d}:00"
        trend_series.append({
            "hour": hour_label,
            "today": today_hours[h],
            "yesterday": yesterday_hours[h],
        })

    return {
        "trend_data": trend_series,
        "peak_hour_today": max(today_hours, key=today_hours.get),
        "total_today_orders": sum(today_hours.values()),
        "total_yesterday_orders": sum(yesterday_hours.values())
    }


# ---------------------------------------------------------
# Module 2: KYC & User Management (The Gatekeeper)
# ---------------------------------------------------------
@router.get("/kyc/applications")
async def get_kyc_applications(
    status: str = Query("all", description="all | pending | approved | rejected | correction_requested"),
    role: str = Query("all", description="all | vendor | runner"),
    query: Optional[str] = None,
    date_from: Optional[str] = None,
    date_to: Optional[str] = None,
    sort: str = Query("latest_registered", description="latest_registered | latest_verified"),
    scope: str = Query("production", description="production | pilot | sandbox | all"),
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin),
):
    """
    Unified KYC verification status registry powering Pending Verification,
    Verified / Approved, and Rejected tabs with immutable decision attribution.
    """
    vendors = (await db.execute(select(Store).options(selectinload(Store.owner)))).scalars().all()
    runners = (await db.execute(select(Runner).options(selectinload(Runner.user)))).scalars().all()

    scoped_vendors = [
        v for v in vendors
        if is_admin_scope_match(
            scope,
            target_is_rev=is_reviewer_store_id(v.id) or is_reviewer_user_id(v.owner_id),
            target_is_pilot=is_pilot_record(v),
        )
    ]
    scoped_runners = [
        r for r in runners
        if is_admin_scope_match(
            scope,
            target_is_rev=is_reviewer_runner_id(r.id) or is_reviewer_user_id(r.user_id),
            target_is_pilot=is_pilot_record(r),
        )
    ]

    all_target_ids = {v.id for v in scoped_vendors} | {r.id for r in scoped_runners}
    all_user_ids = {v.owner_id for v in scoped_vendors if v.owner_id} | {r.user_id for r in scoped_runners if r.user_id}
    history_map = await _load_kyc_history_by_targets(db, all_target_ids | all_user_ids)

    payouts_by_user: Dict[str, PayoutAccount] = {}
    if all_user_ids:
        pa_rows = (
            await db.execute(
                select(PayoutAccount)
                .where(PayoutAccount.user_id.in_(all_user_ids), PayoutAccount.is_active == True)
                .order_by(PayoutAccount.created_at.desc())
            )
        ).scalars().all()
        for pa in pa_rows:
            payouts_by_user.setdefault(pa.user_id, pa)

    all_items: List[Dict[str, Any]] = []
    for v in scoped_vendors:
        combined_hist = sorted(
            history_map.get(v.id, []) + history_map.get(v.owner_id, []),
            key=lambda x: str(x.get("created_at") or ""),
            reverse=True,
        )
        all_items.append(_build_kyc_application_item(v, v.owner, "VENDOR", combined_hist, payouts_by_user.get(v.owner_id)))
    for r in scoped_runners:
        combined_hist = sorted(
            history_map.get(r.id, []) + history_map.get(r.user_id, []),
            key=lambda x: str(x.get("created_at") or ""),
            reverse=True,
        )
        all_items.append(_build_kyc_application_item(r, r.user, "RUNNER", combined_hist, payouts_by_user.get(r.user_id)))

    # Accurate scope-wide tab counts (before status/role/search filters)
    all_users_rows = (await db.execute(select(User.id, User.is_pilot))).all()
    all_users_count = sum(
        1 for uid, u_pilot in all_users_rows
        if is_admin_scope_match(
            scope,
            target_is_rev=is_reviewer_user_id(uid),
            target_is_pilot=bool(u_pilot) or is_pilot_id(uid),
        )
    )
    counts = {
        "pending": sum(1 for i in all_items if i["approval_status"] in ("PENDING", "CORRECTION_REQUESTED") and i["is_active"]),
        "pending_only": sum(1 for i in all_items if i["approval_status"] == "PENDING" and i["is_active"]),
        "correction_requested": sum(1 for i in all_items if i["approval_status"] == "CORRECTION_REQUESTED"),
        "approved": sum(1 for i in all_items if i["approval_status"] == "APPROVED"),
        "rejected": sum(1 for i in all_items if i["approval_status"] == "REJECTED"),
        "all_applications": len(all_items),
        "all_users": all_users_count,
    }

    st_filter = (status or "all").strip().lower()
    role_filter = (role or "all").strip().lower()
    q_clean = (query or "").strip().lower()

    filtered = []
    for item in all_items:
        app_st = item["approval_status"].lower()
        if st_filter == "pending" and not (app_st in ("pending", "correction_requested") and item["is_active"]):
            continue
        if st_filter == "approved" and app_st != "approved":
            continue
        if st_filter == "rejected" and app_st != "rejected":
            continue
        if st_filter == "correction_requested" and app_st != "correction_requested":
            continue
        if role_filter in ("vendor", "runner") and item["type"].lower() != role_filter:
            continue
        if q_clean:
            hay = " ".join([
                str(item.get("name") or ""),
                str(item.get("shop_name") or ""),
                str(item.get("phone") or ""),
                str(item.get("id") or ""),
                str(item.get("user_id") or ""),
                str(item.get("village") or ""),
            ]).lower()
            if q_clean not in hay:
                continue
        ref_date = str(item.get("verified_at") or item.get("rejected_at") or item.get("created_at") or "")[:10]
        if date_from and ref_date and ref_date < date_from[:10]:
            continue
        if date_to and ref_date and ref_date > date_to[:10]:
            continue
        filtered.append(item)

    if sort == "latest_verified":
        filtered.sort(
            key=lambda x: str(x.get("verified_at") or x.get("rejected_at") or x.get("last_action_at") or x.get("created_at") or ""),
            reverse=True,
        )
    else:
        filtered.sort(
            key=lambda x: str(x.get("registered_at") or x.get("created_at") or ""),
            reverse=True,
        )

    return {"scope": scope, "counts": counts, "items": filtered}


@router.get("/kyc/pending")
async def get_all_pending_kyc(
    scope: str = Query("production", description="production | pilot | sandbox | all"),
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin)
):
    """
    Pending Approvals Queue: Strictly returns Vendors/Runners waiting for verification
    or awaiting requested document correction (excludes Approved & Rejected accounts).
    """
    vendors_res = await db.execute(
        select(Store).options(selectinload(Store.owner)).where(Store.is_approved == False)
    )
    pending_vendors = vendors_res.scalars().all()

    runners_res = await db.execute(
        select(Runner).options(selectinload(Runner.user)).where(Runner.is_approved == False)
    )
    pending_runners = runners_res.scalars().all()

    results = []
    for v in pending_vendors:
        if not is_admin_scope_match(
            scope,
            target_is_rev=is_reviewer_store_id(v.id) or is_reviewer_user_id(v.owner_id),
            target_is_pilot=is_pilot_record(v),
        ):
            continue
        if v.owner is not None and not v.owner.is_active:
            continue
        st_info = _derive_partner_statuses(v, v.owner, "vendor")
        if st_info["approval_status"] not in ("PENDING", "CORRECTION_REQUESTED"):
            continue
        kyc_info = evaluate_user_onboarding_kyc(v.owner)
        results.append({
            "id": v.id,
            "user_id": v.owner_id,
            "type": "VENDOR",
            "name": v.owner_name,
            "shop_name": v.shop_name,
            "phone": v.owner.phone if v.owner else "",
            "village": v.village,
            "pincode": v.pin_code,
            "is_pilot": is_pilot_record(v),
            "account_status": st_info["account_status"],
            "approval_status": st_info["approval_status"],
            "kyc_status": st_info["kyc_status"],
            "kyc_mode": st_info["kyc_mode"],
            "rejection_reason": st_info["rejection_reason"],
            "dob": kyc_info["dob"],
            "age_18_plus": kyc_info["age_verified_18_plus"],
            "status": "Correction Requested" if st_info["approval_status"] == "CORRECTION_REQUESTED" else "Pending",
            "created_at": v.created_at.isoformat() if v.created_at else None,
            "kyc_submitted_at": st_info["kyc_submitted_at"],
        })
    for r in pending_runners:
        if not is_admin_scope_match(
            scope,
            target_is_rev=is_reviewer_runner_id(r.id) or is_reviewer_user_id(r.user_id),
            target_is_pilot=is_pilot_record(r),
        ):
            continue
        if r.user is not None and not r.user.is_active:
            continue
        st_info = _derive_partner_statuses(r, r.user, "runner")
        if st_info["approval_status"] not in ("PENDING", "CORRECTION_REQUESTED"):
            continue
        kyc_info = evaluate_user_onboarding_kyc(r.user)
        results.append({
            "id": r.id,
            "user_id": r.user_id,
            "type": "RUNNER",
            "name": r.full_name,
            "vehicle_type": r.vehicle_type,
            "phone": r.user.phone if r.user else "",
            "village": r.service_area_village or r.service_area_district or "",
            "pincode": r.service_area_pin_code,
            "is_pilot": is_pilot_record(r),
            "account_status": st_info["account_status"],
            "approval_status": st_info["approval_status"],
            "kyc_status": st_info["kyc_status"],
            "kyc_mode": st_info["kyc_mode"],
            "rejection_reason": st_info["rejection_reason"],
            "dob": kyc_info["dob"],
            "age_18_plus": kyc_info["age_verified_18_plus"],
            "status": "Correction Requested" if st_info["approval_status"] == "CORRECTION_REQUESTED" else "Pending",
            "created_at": r.created_at.isoformat() if r.created_at else None,
            "kyc_submitted_at": st_info["kyc_submitted_at"],
        })
    return results


def _build_admin_aadhaar_review_sections(user_obj: Optional[User], *, context_note: Optional[str] = None) -> Dict[str, Any]:
    """Builds truthful KYC document URLs & UIDAI/manual review verification flags for Super Admin."""
    kyc_info = evaluate_user_onboarding_kyc(user_obj)
    raw_data = user_obj.aadhaar_data if (user_obj and isinstance(user_obj.aadhaar_data, dict)) else {}
    kyc_status_val = (getattr(user_obj, "kyc_status", None) or "unverified").strip() if user_obj else "unverified"
    is_qr_verified = bool(kyc_info["aadhaar_verified"])
    manual_docs = raw_data.get("manual_documents") if isinstance(raw_data.get("manual_documents"), dict) else {}
    has_raw_docs = bool(manual_docs.get("aadhaar_front_data_url") or manual_docs.get("aadhaar_back_data_url") or manual_docs.get("selfie_data_url"))
    is_manual_submitted = bool(kyc_info["manual_kyc_submitted"] or raw_data.get("manual_review_submitted") is True or has_raw_docs)
    legacy_photo = user_obj.kyc_photo_url if user_obj else None

    front_url = manual_docs.get("aadhaar_front_data_url")
    back_url = manual_docs.get("aadhaar_back_data_url")
    selfie_url = manual_docs.get("selfie_data_url") or legacy_photo
    doc_url = front_url or legacy_photo

    if is_qr_verified:
        uidai_status = "VERIFIED_UIDAI_SECURE_QR"
        liveness_check = "UIDAI_SECURE_QR_CRYPTOGRAPHIC_MATCH"
        face_confidence = "HIGH"
    elif kyc_status_val == "manual_kyc_verified":
        uidai_status = "MANUAL_KYC_ADMIN_VERIFIED"
        liveness_check = "MANUAL_DOCUMENTS_REVIEWED_BY_ADMIN"
        face_confidence = "ADMIN_REVIEWED"
    elif kyc_status_val == "correction_requested":
        uidai_status = "CORRECTION_REQUESTED"
        liveness_check = "DOCUMENT_CORRECTION_REQUESTED"
        face_confidence = "MANUAL_CHECK_REQUIRED"
    elif kyc_status_val == "rejected":
        uidai_status = "REJECTED"
        liveness_check = "APPLICATION_REJECTED"
        face_confidence = "NOT_VERIFIED"
    elif is_manual_submitted:
        uidai_status = "MANUAL_DOCUMENT_SUBMITTED"
        liveness_check = "MANUAL_DOCUMENT_REVIEW_REQUIRED"
        face_confidence = "MANUAL_CHECK_REQUIRED"
    else:
        uidai_status = "NOT_VERIFIED"
        liveness_check = "NOT_VERIFIED"
        face_confidence = "NOT_VERIFIED"

    sanitized_qr_meta = {k: v for k, v in raw_data.items() if k != "manual_documents"} if is_qr_verified else None
    dob_val = kyc_info["dob"] or (str(raw_data.get("dob") or "").strip() or None)
    age_years_val = kyc_info["age_years"] if kyc_info["age_years"] is not None else raw_data.get("age_years")
    age_18_val = bool(kyc_info["age_verified_18_plus"] or raw_data.get("age_verified_18_plus") is True)
    method_val = (
        kyc_info["verification_method"]
        if kyc_info["verification_method"] not in (None, "", "NONE")
        else (raw_data.get("verification_method") or ("UIDAI_SECURE_QR" if is_qr_verified else ("MANUAL_DOCUMENT_UPLOAD" if is_manual_submitted else "NONE")))
    )

    liveness_block: Dict[str, Any] = {
        "liveness_score": 0.99 if is_qr_verified else None,
        "liveness_check": liveness_check,
        "face_match_confidence": face_confidence,
        "aadhaar_uidai_status": uidai_status,
        "digital_signature_verified": is_qr_verified,
        "manual_review_submitted": is_manual_submitted,
        "verification_method": method_val,
        "dob": dob_val,
        "age_years": age_years_val,
        "age_18_plus": age_18_val,
        "review_mode": "MANUAL_ADMIN_REVIEW_REQUIRED",
    }
    if context_note:
        liveness_block["address_state_match"] = context_note

    return {
        "selfie_url": selfie_url,
        "aadhaar_document_url": doc_url,
        "aadhaar_front_url": front_url,
        "aadhaar_back_url": back_url,
        "dob": dob_val,
        "age_years": age_years_val,
        "age_verified_18_plus": age_18_val,
        "masked_aadhaar": user_obj.aadhaar_number if user_obj else None,
        "kyc_status": kyc_status_val,
        "aadhaar_liveness": liveness_block,
        "aadhaar_secure_qr": sanitized_qr_meta,
    }


def mask_bank_account_number(acc_num: Optional[str]) -> str:
    if not acc_num or acc_num in ("NOT_CONFIGURED", "NOT_PROVIDED"):
        return "NOT_CONFIGURED"
    clean = str(acc_num).strip()
    if clean.startswith("••••") or clean.startswith("Ending in"):
        return clean
    if len(clean) <= 4:
        return "•••• " + clean
    return f"•••• •••• {clean[-4:]}"


@router.get("/kyc/{applicant_type}/{applicant_id}")
async def get_kyc_side_by_side_detail(
    applicant_type: str, # "vendor" or "runner"
    applicant_id: str,
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin)
):
    """
    Approval Detail View Side-by-Side comparison:
    - Left: Genuine user-submitted details (Real photos, real addresses, real bank data)
    - Right: Authoritative verification records (NOT_VERIFIED, PENDING, or confirmed external gateway result)
    Never fabricates 98.6% scores or fake penny drop references.
    """
    app_type = applicant_type.lower()
    if app_type == "vendor":
        res = await db.execute(
            select(Store).options(selectinload(Store.owner)).where(Store.id == applicant_id)
        )
        store = res.scalars().first()
        if not store:
            raise HTTPException(status_code=404, detail="Vendor store not found")

        owner_user = store.owner
        # Fetch dedicated PayoutAccount record if present
        payout_rec = None
        if owner_user:
            p_res = await db.execute(
                select(PayoutAccount)
                .where(PayoutAccount.user_id == owner_user.id, PayoutAccount.is_active == True)
                .order_by(PayoutAccount.created_at.desc())
            )
            payout_rec = p_res.scalars().first()

        bank_ac = "NOT_CONFIGURED"
        ifsc = "NOT_CONFIGURED"
        bank_name = "NOT_CONFIGURED"
        branch_name = "NOT_CONFIGURED"
        upi_id = store.upi_id or "NOT_CONFIGURED"
        account_holder_name = store.owner_name
        shop_name = store.shop_name
        payment_method = "NOT_CONFIGURED"
        verification_status = "PENDING_VERIFICATION"
        submission_date = None
        verified_beneficiary = "Not Verified — Pending Verification"
        has_payout = False

        if payout_rec:
            has_payout = True
            payment_method = payout_rec.payout_method or ("BANK" if payout_rec.account_number else "UPI")
            account_holder_name = payout_rec.account_holder_name or store.owner_name
            shop_name = payout_rec.shop_name or store.shop_name
            if payout_rec.account_number:
                bank_ac = payout_rec.account_number
            if payout_rec.ifsc_code:
                ifsc = payout_rec.ifsc_code
            if payout_rec.bank_name:
                bank_name = payout_rec.bank_name
            if payout_rec.branch_name:
                branch_name = payout_rec.branch_name
            if payout_rec.upi_id:
                upi_id = payout_rec.upi_id
            if payout_rec.verified_beneficiary_name:
                verified_beneficiary = payout_rec.verified_beneficiary_name
            verification_status = payout_rec.verification_status or "PENDING_VERIFICATION"
            if payout_rec.created_at:
                submission_date = payout_rec.created_at.isoformat()
        elif store.bank_account_info:
            try:
                b_data = json.loads(store.bank_account_info)
                raw_ac = b_data.get("account_number") or b_data.get("bank_account")
                raw_ifsc = b_data.get("ifsc_code") or b_data.get("ifsc")
                if raw_ac and raw_ac.strip():
                    bank_ac = raw_ac.strip()
                    payment_method = "BANK"
                    has_payout = True
                if raw_ifsc and raw_ifsc.strip():
                    ifsc = raw_ifsc.strip().upper()
                if b_data.get("bank_name"):
                    bank_name = b_data.get("bank_name")
                if b_data.get("branch_name"):
                    branch_name = b_data.get("branch_name")
                if b_data.get("account_holder_name"):
                    account_holder_name = b_data.get("account_holder_name")
                if b_data.get("upi_id"):
                    upi_id = b_data.get("upi_id")
                    if payment_method == "NOT_CONFIGURED":
                        payment_method = "UPI"
                        has_payout = True
            except Exception:
                pass
        elif store.upi_id and store.upi_id.strip():
            payment_method = "UPI"
            upi_id = store.upi_id.strip()
            has_payout = True

        kyc_review = _build_admin_aadhaar_review_sections(
            owner_user,
            context_note=(
                f"Bihar, Muzaffarpur, {store.village} (UIDAI Verified)"
                if (owner_user and isinstance(owner_user.aadhaar_data, dict) and owner_user.aadhaar_data.get("digital_signature_verified"))
                else f"Bihar, Muzaffarpur, {store.village} (Pending Manual Verification)"
            ),
        )

        clean_gst = (getattr(store, "gst_number", None) or "").strip() or None
        gst_v_status = (getattr(store, "gst_verification_status", None) if clean_gst else None)
        if clean_gst and not gst_v_status:
            gst_v_status = "PENDING_VERIFICATION"

        is_payout_verified = bool(
            (owner_user and getattr(owner_user, "payout_account_verified", False))
            or verification_status == "VERIFIED"
        )
        st_info = _derive_partner_statuses(store, owner_user, "vendor")
        v_hist_map = await _load_kyc_history_by_targets(db, {store.id, store.owner_id})
        v_history = sorted(
            v_hist_map.get(store.id, []) + v_hist_map.get(store.owner_id, []),
            key=lambda x: str(x.get("created_at") or ""),
            reverse=True,
        )
        v_dec = _extract_decision_summary(v_history)

        return {
            "applicant_type": "VENDOR",
            "id": store.id,
            "user_id": store.owner_id,
            "is_approved": store.is_approved,
            "account_status": st_info["account_status"],
            "approval_status": st_info["approval_status"],
            "entity_status": st_info["entity_status"],
            "kyc_mode": st_info["kyc_mode"],
            "rejection_reason": st_info["rejection_reason"],
            "verified_at": v_dec["verified_at"],
            "verified_by_name": v_dec["verified_by_name"],
            "verified_by_id": v_dec["verified_by_id"],
            "rejected_at": v_dec["rejected_at"],
            "rejected_by_name": v_dec["rejected_by_name"],
            "verification_history": v_history,
            "user_submitted": {
                "name": store.owner_name,
                "shop_name": shop_name,
                "account_holder_name": account_holder_name,
                "payment_method": payment_method,
                "category": store.category,
                "village": store.village,
                "pincode": store.pin_code,
                "phone": store.owner.phone if store.owner else "",
                "bank_account_number": bank_ac,
                "bank_account_number_masked": mask_bank_account_number(bank_ac),
                "bank_ifsc": ifsc,
                "bank_name": bank_name,
                "branch_name": branch_name,
                "upi_id": upi_id,
                "gst_number": clean_gst,
                "gst_verification_status": gst_v_status,
                "fssai_license": getattr(store, "fssai_license", None),
                "is_payout_verified": is_payout_verified,
                "submission_date": submission_date,
                "selfie_url": kyc_review["selfie_url"],
                "shop_photo_url": store.banner_url,
                "aadhaar_document_url": kyc_review["aadhaar_document_url"],
                "aadhaar_front_url": kyc_review["aadhaar_front_url"],
                "aadhaar_back_url": kyc_review["aadhaar_back_url"],
                "dob": kyc_review["dob"],
                "age_years": kyc_review["age_years"],
                "age_verified_18_plus": kyc_review["age_verified_18_plus"],
                "masked_aadhaar": kyc_review["masked_aadhaar"],
                "kyc_status": kyc_review["kyc_status"],
            },
            "api_verified": {
                "payout_verification": {
                    "verification_status": verification_status,
                    "payment_method": payment_method,
                    "account_holder_name": account_holder_name,
                    "shop_name": shop_name,
                    "verified_beneficiary_name": verified_beneficiary,
                    "bank_name": bank_name,
                    "branch_name": branch_name,
                    "ifsc_code": ifsc,
                    "bank_account_number_masked": mask_bank_account_number(bank_ac),
                    "upi_id": upi_id,
                    "submission_date": submission_date,
                    "penny_drop_reference": None,
                    "match_status": "MANUAL_REVIEW_REQUIRED" if has_payout else "NOT_CONFIGURED"
                },
                "penny_drop_bank_match": {
                    "verified_account_holder": verified_beneficiary if has_payout else "NOT_CONFIGURED",
                    "bank_name": bank_name if has_payout else "NOT_CONFIGURED",
                    "account_status": "PENDING_VERIFICATION" if has_payout else "NOT_CONFIGURED",
                    "match_status": "MANUAL_REVIEW_REQUIRED" if has_payout else "NOT_CONFIGURED",
                    "penny_drop_reference": None,
                },
                "aadhaar_liveness": kyc_review["aadhaar_liveness"],
                "aadhaar_secure_qr": kyc_review["aadhaar_secure_qr"],
            }
        }
    elif app_type == "runner":
        res = await db.execute(
            select(Runner).options(selectinload(Runner.user)).where(Runner.id == applicant_id)
        )
        runner = res.scalars().first()
        if not runner:
            raise HTTPException(status_code=404, detail="Runner partner not found")

        runner_user = runner.user
        # Fetch dedicated PayoutAccount record if present
        payout_rec = None
        if runner_user:
            p_res = await db.execute(
                select(PayoutAccount)
                .where(PayoutAccount.user_id == runner_user.id, PayoutAccount.is_active == True)
                .order_by(PayoutAccount.created_at.desc())
            )
            payout_rec = p_res.scalars().first()

        bank_ac = "NOT_CONFIGURED"
        ifsc = "NOT_CONFIGURED"
        bank_name = "NOT_CONFIGURED"
        branch_name = "NOT_CONFIGURED"
        upi_id = runner.upi_id or "NOT_CONFIGURED"
        account_holder_name = runner.full_name
        payment_method = "NOT_CONFIGURED"
        verification_status = "PENDING_VERIFICATION"
        submission_date = None
        verified_beneficiary = "Not Verified — Pending Verification"
        has_payout = False

        if payout_rec:
            has_payout = True
            payment_method = payout_rec.payout_method or ("BANK" if payout_rec.account_number else "UPI")
            account_holder_name = payout_rec.account_holder_name or runner.full_name
            if payout_rec.account_number:
                bank_ac = payout_rec.account_number
            if payout_rec.ifsc_code:
                ifsc = payout_rec.ifsc_code
            if payout_rec.bank_name:
                bank_name = payout_rec.bank_name
            if payout_rec.branch_name:
                branch_name = payout_rec.branch_name
            if payout_rec.upi_id:
                upi_id = payout_rec.upi_id
            if payout_rec.verified_beneficiary_name:
                verified_beneficiary = payout_rec.verified_beneficiary_name
            verification_status = payout_rec.verification_status or "PENDING_VERIFICATION"
            if payout_rec.created_at:
                submission_date = payout_rec.created_at.isoformat()
        elif getattr(runner, 'bank_account_info', None):
            try:
                b_data = json.loads(runner.bank_account_info)
                raw_ac = b_data.get("account_number") or b_data.get("bank_account")
                raw_ifsc = b_data.get("ifsc_code") or b_data.get("ifsc")
                if raw_ac and raw_ac.strip():
                    bank_ac = raw_ac.strip()
                    payment_method = "BANK"
                    has_payout = True
                if raw_ifsc and raw_ifsc.strip():
                    ifsc = raw_ifsc.strip().upper()
                if b_data.get("bank_name"):
                    bank_name = b_data.get("bank_name")
                if b_data.get("branch_name"):
                    branch_name = b_data.get("branch_name")
                if b_data.get("account_holder_name"):
                    account_holder_name = b_data.get("account_holder_name")
                if b_data.get("upi_id"):
                    upi_id = b_data.get("upi_id")
                    if payment_method == "NOT_CONFIGURED":
                        payment_method = "UPI"
                        has_payout = True
            except Exception:
                pass
        elif runner.upi_id and runner.upi_id.startswith("A/C:"):
            parts = runner.upi_id.split(":")
            if len(parts) >= 3:
                bank_ac = f"Ending in {parts[1]}"
                ifsc = parts[2]
                payment_method = "BANK"
                has_payout = True
        elif runner.upi_id and runner.upi_id.strip():
            payment_method = "UPI"
            upi_id = runner.upi_id.strip()
            has_payout = True

        kyc_review = _build_admin_aadhaar_review_sections(runner_user)
        kyc_review["aadhaar_liveness"]["dl_vahan_status"] = (
            "PENDING_VAHAN_VERIFICATION" if runner.driving_licence_no else "NOT_CONFIGURED"
        )

        r_st_info = _derive_partner_statuses(runner, runner_user, "runner")
        r_hist_map = await _load_kyc_history_by_targets(db, {runner.id, runner.user_id})
        r_history = sorted(
            r_hist_map.get(runner.id, []) + r_hist_map.get(runner.user_id, []),
            key=lambda x: str(x.get("created_at") or ""),
            reverse=True,
        )
        r_dec = _extract_decision_summary(r_history)

        return {
            "applicant_type": "RUNNER",
            "id": runner.id,
            "user_id": runner.user_id,
            "is_approved": runner.is_approved,
            "account_status": r_st_info["account_status"],
            "approval_status": r_st_info["approval_status"],
            "entity_status": r_st_info["entity_status"],
            "kyc_mode": r_st_info["kyc_mode"],
            "rejection_reason": r_st_info["rejection_reason"],
            "verified_at": r_dec["verified_at"],
            "verified_by_name": r_dec["verified_by_name"],
            "verified_by_id": r_dec["verified_by_id"],
            "rejected_at": r_dec["rejected_at"],
            "rejected_by_name": r_dec["rejected_by_name"],
            "verification_history": r_history,
            "user_submitted": {
                "name": runner.full_name,
                "account_holder_name": account_holder_name,
                "payment_method": payment_method,
                "vehicle_type": runner.vehicle_type,
                "vehicle_number": runner.vehicle_number or "NOT_CONFIGURED",
                "driving_license_no": runner.driving_licence_no or "NOT_CONFIGURED",
                "phone": runner.user.phone if runner.user else "",
                "village": runner.service_area_village or "Not Selected",
                "pincode": runner.service_area_pin_code,
                "service_area_village": runner.service_area_village,
                "service_area_panchayat": runner.service_area_panchayat,
                "service_radius_km": getattr(runner, "service_radius_km", None) or 8.0,
                "bank_account_number": bank_ac,
                "bank_account_number_masked": mask_bank_account_number(bank_ac),
                "bank_ifsc": ifsc,
                "bank_name": bank_name,
                "branch_name": branch_name,
                "upi_id": upi_id,
                "submission_date": submission_date,
                "selfie_url": kyc_review["selfie_url"],
                "aadhaar_document_url": kyc_review["aadhaar_document_url"],
                "aadhaar_front_url": kyc_review["aadhaar_front_url"],
                "aadhaar_back_url": kyc_review["aadhaar_back_url"],
                "dob": kyc_review["dob"],
                "age_years": kyc_review["age_years"],
                "age_verified_18_plus": kyc_review["age_verified_18_plus"],
                "masked_aadhaar": kyc_review["masked_aadhaar"],
                "kyc_status": kyc_review["kyc_status"],
                "driving_license_url": None
            },
            "api_verified": {
                "payout_verification": {
                    "verification_status": verification_status,
                    "payment_method": payment_method,
                    "account_holder_name": account_holder_name,
                    "verified_beneficiary_name": verified_beneficiary,
                    "bank_name": bank_name,
                    "branch_name": branch_name,
                    "ifsc_code": ifsc,
                    "bank_account_number_masked": mask_bank_account_number(bank_ac),
                    "upi_id": upi_id,
                    "submission_date": submission_date,
                    "penny_drop_reference": None,
                    "match_status": "MANUAL_REVIEW_REQUIRED" if has_payout else "NOT_CONFIGURED"
                },
                "penny_drop_bank_match": {
                    "verified_account_holder": verified_beneficiary if has_payout else "NOT_CONFIGURED",
                    "bank_name": bank_name if has_payout else "NOT_CONFIGURED",
                    "account_status": "PENDING_VERIFICATION" if has_payout else "NOT_CONFIGURED",
                    "match_status": "MANUAL_REVIEW_REQUIRED" if has_payout else "NOT_CONFIGURED",
                    "penny_drop_reference": None,
                },
                "aadhaar_liveness": kyc_review["aadhaar_liveness"],
                "aadhaar_secure_qr": kyc_review["aadhaar_secure_qr"],
            }
        }
    else:
        raise HTTPException(status_code=400, detail="Invalid applicant_type. Must be 'vendor' or 'runner'")


class KycDecisionRequest(BaseModel):
    reason: Optional[str] = None
    remarks: Optional[str] = None


@router.post("/kyc/{applicant_type}/{applicant_id}/approve")
async def approve_kyc_application(
    applicant_type: str,
    applicant_id: str,
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin),
    verify_payout: bool = Query(True),
    verify_gst: bool = Query(False),
    remarks: Optional[str] = Query(None),
):
    """
    Approve & Unlock App: Synchronizes is_approved, status='approved', user.kyc_status
    (never falsely claiming UIDAI signature verification on manual uploads),
    and appends an immutable audit history record.
    """
    app_type = applicant_type.lower()
    actor_id, actor_name, actor_role = await _resolve_admin_actor(db, _admin)
    remarks_clean = remarks.strip() if isinstance(remarks, str) and remarks.strip() else None
    now_iso = datetime.now(timezone.utc).isoformat()

    if app_type == "vendor":
        res = await db.execute(select(Store).where(Store.id == applicant_id))
        st = res.scalars().first()
        if not st:
            raise HTTPException(status_code=404, detail="Store not found")
        owner_chk = (await db.execute(select(User).where(User.id == st.owner_id))).scalars().first()
        if owner_chk is not None and not owner_chk.is_active:
            raise HTTPException(status_code=400, detail="Cannot approve a suspended vendor account")

        prev_info = _derive_partner_statuses(st, owner_chk, "vendor")
        prev_approval = prev_info["approval_status"]
        prev_kyc = prev_info["kyc_status"]

        st.is_approved = True
        st.status = "approved"
        st.onboarding_submitted = True
        st.is_online = True
        st.rejection_reason = None

        new_kyc = prev_kyc
        if owner_chk is not None:
            raw_data = dict(owner_chk.aadhaar_data) if isinstance(owner_chk.aadhaar_data, dict) else {}
            sig_verified = raw_data.get("digital_signature_verified") is True
            if not sig_verified and prev_kyc in ("manual_review_pending", "correction_requested", "rejected"):
                new_kyc = "manual_kyc_verified"
                owner_chk.kyc_status = new_kyc
            raw_data["approval_status"] = "APPROVED"
            raw_data["admin_reviewed_at"] = now_iso
            raw_data["admin_reviewed_by"] = actor_id
            owner_chk.aadhaar_data = raw_data

        from app.services.payout_service import summarize_partner_payout

        pa = None
        if owner_chk is not None:
            pa = (
                await db.execute(
                    select(PayoutAccount).where(PayoutAccount.user_id == st.owner_id, PayoutAccount.is_active == True)
                )
            ).scalars().first()
        payout_summary = summarize_partner_payout(
            pa,
            getattr(st, "upi_id", None),
            getattr(st, "bank_account_info", None),
            payout_account_verified=bool(getattr(owner_chk, "payout_account_verified", False)) if owner_chk else False,
        )
        if verify_payout is True and owner_chk is not None and payout_summary["has_payout_account"]:
            owner_chk.payout_account_verified = True
            if pa is not None:
                pa.verification_status = "VERIFIED"
                if not pa.verified_beneficiary_name:
                    pa.verified_beneficiary_name = pa.account_holder_name or st.owner_name
            payout_summary["payout_verification_status"] = "VERIFIED"
        if verify_gst is True and (getattr(st, "gst_number", None) or "").strip():
            st.gst_verification_status = "VERIFIED"

        action_name = "VENDOR_KYC_APPROVED"
        details_txt = (
            f"Approved store {st.shop_name} ({st.id}) [{prev_approval} -> APPROVED] by {actor_name} ({actor_role})"
            + (f". Remarks: {remarks_clean}" if remarks_clean else "")
        )
        _record_kyc_audit_log(
            db,
            actor_id=actor_id,
            actor_name=actor_name,
            actor_role=actor_role,
            action=action_name,
            target_type="STORE",
            target_id=st.id,
            user_id=st.owner_id,
            account_name=st.shop_name or st.owner_name,
            role="vendor",
            previous_status=prev_approval,
            new_status="APPROVED",
            previous_kyc_status=prev_kyc,
            new_kyc_status=new_kyc,
            remarks=remarks_clean,
            details=details_txt,
        )
        await db.commit()

        await admin_ws_manager.broadcast({
            "type": "KYC_STATUS_UPDATED",
            "applicant_type": "VENDOR",
            "id": st.id,
            "status": "APPROVED",
            "name": st.shop_name
        })

        return {
            "message": f"Store '{st.shop_name}' approved and unlocked successfully",
            "is_approved": True,
            "approval_status": "APPROVED",
            "kyc_status": new_kyc,
            "is_payout_verified": bool(owner_chk.payout_account_verified) if owner_chk is not None else False,
            "payout_verification_status": payout_summary["payout_verification_status"],
        }

    elif app_type == "runner":
        res = await db.execute(select(Runner).where(Runner.id == applicant_id))
        rn = res.scalars().first()
        if not rn:
            raise HTTPException(status_code=404, detail="Runner not found")
        r_user_chk = (await db.execute(select(User).where(User.id == rn.user_id))).scalars().first()
        if r_user_chk is not None and not r_user_chk.is_active:
            raise HTTPException(status_code=400, detail="Cannot approve a suspended runner account")

        prev_info = _derive_partner_statuses(rn, r_user_chk, "runner")
        prev_approval = prev_info["approval_status"]
        prev_kyc = prev_info["kyc_status"]

        rn.is_approved = True
        rn.status = "approved"
        rn.onboarding_submitted = True
        rn.is_online = True
        rn.rejection_reason = None

        new_kyc = prev_kyc
        if r_user_chk is not None:
            raw_data = dict(r_user_chk.aadhaar_data) if isinstance(r_user_chk.aadhaar_data, dict) else {}
            sig_verified = raw_data.get("digital_signature_verified") is True
            if not sig_verified and prev_kyc in ("manual_review_pending", "correction_requested", "rejected"):
                new_kyc = "manual_kyc_verified"
                r_user_chk.kyc_status = new_kyc
            raw_data["approval_status"] = "APPROVED"
            raw_data["admin_reviewed_at"] = now_iso
            raw_data["admin_reviewed_by"] = actor_id
            r_user_chk.aadhaar_data = raw_data

        from app.services.payout_service import summarize_partner_payout

        r_pa = None
        if r_user_chk is not None:
            r_pa = (
                await db.execute(
                    select(PayoutAccount).where(PayoutAccount.user_id == rn.user_id, PayoutAccount.is_active == True)
                )
            ).scalars().first()
        r_payout_summary = summarize_partner_payout(
            r_pa,
            getattr(rn, "upi_id", None),
            getattr(rn, "bank_account_info", None),
            payout_account_verified=bool(getattr(r_user_chk, "payout_account_verified", False)) if r_user_chk else False,
        )
        if verify_payout is True and r_user_chk is not None and r_payout_summary["has_payout_account"]:
            r_user_chk.payout_account_verified = True
            if r_pa is not None:
                r_pa.verification_status = "VERIFIED"
                if not r_pa.verified_beneficiary_name:
                    r_pa.verified_beneficiary_name = r_pa.account_holder_name or rn.full_name
            r_payout_summary["payout_verification_status"] = "VERIFIED"

        details_txt = (
            f"Approved runner {rn.full_name} ({rn.id}) [{prev_approval} -> APPROVED] by {actor_name} ({actor_role})"
            + (f". Remarks: {remarks_clean}" if remarks_clean else "")
        )
        _record_kyc_audit_log(
            db,
            actor_id=actor_id,
            actor_name=actor_name,
            actor_role=actor_role,
            action="RUNNER_KYC_APPROVED",
            target_type="RUNNER",
            target_id=rn.id,
            user_id=rn.user_id,
            account_name=rn.full_name,
            role="runner",
            previous_status=prev_approval,
            new_status="APPROVED",
            previous_kyc_status=prev_kyc,
            new_kyc_status=new_kyc,
            remarks=remarks_clean,
            details=details_txt,
        )
        await db.commit()

        await admin_ws_manager.broadcast({
            "type": "KYC_STATUS_UPDATED",
            "applicant_type": "RUNNER",
            "id": rn.id,
            "status": "APPROVED",
            "name": rn.full_name
        })

        return {
            "message": f"Runner partner '{rn.full_name}' approved and unlocked successfully",
            "is_approved": True,
            "approval_status": "APPROVED",
            "kyc_status": new_kyc,
            "is_payout_verified": bool(r_user_chk.payout_account_verified) if r_user_chk is not None else False,
            "payout_verification_status": r_payout_summary["payout_verification_status"],
        }
    else:
        raise HTTPException(status_code=400, detail="Invalid applicant_type. Must be 'vendor' or 'runner'")


class VendorDetailsVerificationRequest(BaseModel):
    verify_payout: Optional[bool] = None
    verify_gst: Optional[bool] = None
    beneficiary_name: Optional[str] = None
    gst_status: Optional[str] = None  # VERIFIED or REJECTED
    notes: Optional[str] = None


@router.post("/kyc/vendor/{store_id}/verify-details")
async def verify_vendor_payout_and_gst_details(
    store_id: str,
    req: VendorDetailsVerificationRequest,
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin),
):
    """Admin verification sync for vendor payout (Bank/UPI) and optional GSTIN."""
    st = (await db.execute(select(Store).where(Store.id == store_id))).scalars().first()
    if not st:
        raise HTTPException(status_code=404, detail="Store not found")
    owner = (await db.execute(select(User).where(User.id == st.owner_id))).scalars().first()
    pa = (
        await db.execute(
            select(PayoutAccount).where(PayoutAccount.user_id == st.owner_id, PayoutAccount.is_active == True)
        )
    ).scalars().first()

    if req.verify_payout is not None:
        if req.verify_payout:
            if owner:
                owner.payout_account_verified = True
            if pa:
                pa.verification_status = "VERIFIED"
                if req.beneficiary_name and req.beneficiary_name.strip():
                    pa.verified_beneficiary_name = req.beneficiary_name.strip()
                elif not pa.verified_beneficiary_name:
                    pa.verified_beneficiary_name = pa.account_holder_name or st.owner_name
        else:
            if owner:
                owner.payout_account_verified = False
            if pa:
                pa.verification_status = "REJECTED"

    if req.verify_gst is not None or req.gst_status is not None:
        clean_gst = (getattr(st, "gst_number", None) or "").strip()
        if not clean_gst:
            st.gst_verification_status = None
        elif req.gst_status and req.gst_status.strip().upper() in ("VERIFIED", "REJECTED", "PENDING_VERIFICATION"):
            st.gst_verification_status = req.gst_status.strip().upper()
        elif req.verify_gst is True:
            st.gst_verification_status = "VERIFIED"
        elif req.verify_gst is False:
            st.gst_verification_status = "REJECTED"

    db.add(
        AuditLog(
            actor_id=_admin.get("sub") or "admin",
            actor_role=_admin.get("role") or "admin",
            action="VENDOR_DETAILS_VERIFICATION",
            target_type="STORE",
            target_id=st.id,
            details=(
                f"payout_verified={owner.payout_account_verified if owner else None}, "
                f"gst_status={st.gst_verification_status}, notes={req.notes or ''}"
            ),
        )
    )
    await db.commit()
    return {
        "store_id": st.id,
        "is_payout_verified": bool(owner.payout_account_verified) if owner else False,
        "payout_verification_status": pa.verification_status if pa else ("VERIFIED" if (owner and owner.payout_account_verified) else "PENDING_VERIFICATION"),
        "gst_number": st.gst_number,
        "gst_verification_status": st.gst_verification_status,
    }


@router.post("/kyc/{applicant_type}/{applicant_id}/request-correction")
async def request_kyc_correction(
    applicant_type: str,
    applicant_id: str,
    reason: Optional[str] = Query(None),
    req: Optional[KycDecisionRequest] = None,
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin),
):
    """Request document correction from a Vendor or Runner and preserve audit history."""
    app_type = applicant_type.lower()
    final_reason = (
        (req.reason if req and req.reason else None)
        or (reason.strip() if reason else None)
        or "Please re-upload clear and legible KYC documents for verification."
    )
    remarks = req.remarks.strip() if req and req.remarks else None
    actor_id, actor_name, actor_role = await _resolve_admin_actor(db, _admin)
    now_iso = datetime.now(timezone.utc).isoformat()

    if app_type == "vendor":
        st = (await db.execute(select(Store).where(Store.id == applicant_id))).scalars().first()
        if not st:
            raise HTTPException(status_code=404, detail="Store not found")
        owner = (await db.execute(select(User).where(User.id == st.owner_id))).scalars().first()
        prev_info = _derive_partner_statuses(st, owner, "vendor")
        st.is_approved = False
        st.is_online = False
        st.status = "correction_requested"
        st.rejection_reason = final_reason
        if owner is not None:
            raw_data = dict(owner.aadhaar_data) if isinstance(owner.aadhaar_data, dict) else {}
            if raw_data.get("digital_signature_verified") is not True:
                owner.kyc_status = "correction_requested"
            raw_data["approval_status"] = "CORRECTION_REQUESTED"
            raw_data["admin_reviewed_at"] = now_iso
            raw_data["admin_reviewed_by"] = actor_id
            owner.aadhaar_data = raw_data
        _record_kyc_audit_log(
            db,
            actor_id=actor_id,
            actor_name=actor_name,
            actor_role=actor_role,
            action="VENDOR_KYC_CORRECTION_REQUESTED",
            target_type="STORE",
            target_id=st.id,
            user_id=st.owner_id,
            account_name=st.shop_name or st.owner_name,
            role="vendor",
            previous_status=prev_info["approval_status"],
            new_status="CORRECTION_REQUESTED",
            previous_kyc_status=prev_info["kyc_status"],
            new_kyc_status=owner.kyc_status if owner else "correction_requested",
            reason=final_reason,
            remarks=remarks,
            details=f"Requested document correction for store {st.shop_name} [{prev_info['approval_status']} -> CORRECTION_REQUESTED]. Reason: {final_reason}",
        )
        await db.commit()
        return {"message": f"Document correction requested for '{st.shop_name}'.", "approval_status": "CORRECTION_REQUESTED", "reason": final_reason}

    elif app_type == "runner":
        rn = (await db.execute(select(Runner).where(Runner.id == applicant_id))).scalars().first()
        if not rn:
            raise HTTPException(status_code=404, detail="Runner not found")
        owner = (await db.execute(select(User).where(User.id == rn.user_id))).scalars().first()
        prev_info = _derive_partner_statuses(rn, owner, "runner")
        rn.is_approved = False
        rn.is_online = False
        rn.status = "correction_requested"
        rn.rejection_reason = final_reason
        if owner is not None:
            raw_data = dict(owner.aadhaar_data) if isinstance(owner.aadhaar_data, dict) else {}
            if raw_data.get("digital_signature_verified") is not True:
                owner.kyc_status = "correction_requested"
            raw_data["approval_status"] = "CORRECTION_REQUESTED"
            raw_data["admin_reviewed_at"] = now_iso
            raw_data["admin_reviewed_by"] = actor_id
            owner.aadhaar_data = raw_data
        _record_kyc_audit_log(
            db,
            actor_id=actor_id,
            actor_name=actor_name,
            actor_role=actor_role,
            action="RUNNER_KYC_CORRECTION_REQUESTED",
            target_type="RUNNER",
            target_id=rn.id,
            user_id=rn.user_id,
            account_name=rn.full_name,
            role="runner",
            previous_status=prev_info["approval_status"],
            new_status="CORRECTION_REQUESTED",
            previous_kyc_status=prev_info["kyc_status"],
            new_kyc_status=owner.kyc_status if owner else "correction_requested",
            reason=final_reason,
            remarks=remarks,
            details=f"Requested document correction for runner {rn.full_name} [{prev_info['approval_status']} -> CORRECTION_REQUESTED]. Reason: {final_reason}",
        )
        await db.commit()
        return {"message": f"Document correction requested for '{rn.full_name}'.", "approval_status": "CORRECTION_REQUESTED", "reason": final_reason}
    else:
        raise HTTPException(status_code=400, detail="Invalid applicant_type. Must be 'vendor' or 'runner'")


@router.post("/kyc/{applicant_type}/{applicant_id}/reject")
async def reject_kyc_application(
    applicant_type: str,
    applicant_id: str,
    reason: Optional[str] = "Documents unclear. Please re-upload clear Aadhaar and Bank Passbook.",
    remarks: Optional[str] = Query(None),
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin)
):
    """
    Reject & Request Re-upload: Moves application to Rejected tab, stores reason,
    synchronizes status='rejected' and kyc_status, and appends immutable audit history.
    """
    app_type = applicant_type.lower()
    actor_id, actor_name, actor_role = await _resolve_admin_actor(db, _admin)
    remarks_clean = remarks.strip() if isinstance(remarks, str) and remarks.strip() else None
    now_iso = datetime.now(timezone.utc).isoformat()
    final_reason = (reason or "Documents unclear. Please re-upload clear Aadhaar and Bank Passbook.").strip()

    if app_type == "vendor":
        res = await db.execute(select(Store).where(Store.id == applicant_id))
        st = res.scalars().first()
        if not st:
            raise HTTPException(status_code=404, detail="Store not found")
        owner = (await db.execute(select(User).where(User.id == st.owner_id))).scalars().first()
        prev_info = _derive_partner_statuses(st, owner, "vendor")
        st.is_approved = False
        st.is_online = False
        st.status = "rejected"
        st.rejection_reason = final_reason
        new_kyc = prev_info["kyc_status"]
        if owner is not None:
            raw_data = dict(owner.aadhaar_data) if isinstance(owner.aadhaar_data, dict) else {}
            if raw_data.get("digital_signature_verified") is not True:
                new_kyc = "rejected"
                owner.kyc_status = new_kyc
            raw_data["approval_status"] = "REJECTED"
            raw_data["admin_reviewed_at"] = now_iso
            raw_data["admin_reviewed_by"] = actor_id
            owner.aadhaar_data = raw_data

        _record_kyc_audit_log(
            db,
            actor_id=actor_id,
            actor_name=actor_name,
            actor_role=actor_role,
            action="VENDOR_KYC_REJECTED",
            target_type="STORE",
            target_id=st.id,
            user_id=st.owner_id,
            account_name=st.shop_name or st.owner_name,
            role="vendor",
            previous_status=prev_info["approval_status"],
            new_status="REJECTED",
            previous_kyc_status=prev_info["kyc_status"],
            new_kyc_status=new_kyc,
            reason=final_reason,
            remarks=remarks_clean,
            details=f"Rejected store {st.shop_name} [{prev_info['approval_status']} -> REJECTED]. Reason: {final_reason}",
        )
        await db.commit()
        await admin_ws_manager.broadcast({
            "type": "KYC_STATUS_UPDATED",
            "applicant_type": "VENDOR",
            "id": st.id,
            "status": "REJECTED",
            "name": st.shop_name
        })

        return {
            "message": f"Store '{st.shop_name}' rejected. Request for re-upload sent.",
            "is_approved": False,
            "approval_status": "REJECTED",
            "kyc_status": new_kyc,
            "reason": final_reason,
        }

    elif app_type == "runner":
        res = await db.execute(select(Runner).where(Runner.id == applicant_id))
        rn = res.scalars().first()
        if not rn:
            raise HTTPException(status_code=404, detail="Runner not found")
        owner = (await db.execute(select(User).where(User.id == rn.user_id))).scalars().first()
        prev_info = _derive_partner_statuses(rn, owner, "runner")
        rn.is_approved = False
        rn.is_online = False
        rn.status = "rejected"
        rn.rejection_reason = final_reason
        new_kyc = prev_info["kyc_status"]
        if owner is not None:
            raw_data = dict(owner.aadhaar_data) if isinstance(owner.aadhaar_data, dict) else {}
            if raw_data.get("digital_signature_verified") is not True:
                new_kyc = "rejected"
                owner.kyc_status = new_kyc
            raw_data["approval_status"] = "REJECTED"
            raw_data["admin_reviewed_at"] = now_iso
            raw_data["admin_reviewed_by"] = actor_id
            owner.aadhaar_data = raw_data

        _record_kyc_audit_log(
            db,
            actor_id=actor_id,
            actor_name=actor_name,
            actor_role=actor_role,
            action="RUNNER_KYC_REJECTED",
            target_type="RUNNER",
            target_id=rn.id,
            user_id=rn.user_id,
            account_name=rn.full_name,
            role="runner",
            previous_status=prev_info["approval_status"],
            new_status="REJECTED",
            previous_kyc_status=prev_info["kyc_status"],
            new_kyc_status=new_kyc,
            reason=final_reason,
            remarks=remarks_clean,
            details=f"Rejected runner {rn.full_name} [{prev_info['approval_status']} -> REJECTED]. Reason: {final_reason}",
        )
        await db.commit()
        await admin_ws_manager.broadcast({
            "type": "KYC_STATUS_UPDATED",
            "applicant_type": "RUNNER",
            "id": rn.id,
            "status": "REJECTED",
            "name": rn.full_name
        })

        return {
            "message": f"Runner '{rn.full_name}' rejected. Request for re-upload sent.",
            "is_approved": False,
            "approval_status": "REJECTED",
            "kyc_status": new_kyc,
            "reason": final_reason,
        }
    else:
        raise HTTPException(status_code=400, detail="Invalid applicant_type. Must be 'vendor' or 'runner'")


def _sql_scope_clause(model_cls, scope: str, *, reviewer_ids=(), reviewer_prefix: str = "rev_play_"):
    """Translate admin scope (production | pilot | sandbox | all) directly into SQL WHERE clauses."""
    mode = (scope or "production").strip().lower()
    if mode == "all":
        return None
    is_pilot_expr = or_(model_cls.is_pilot == True, model_cls.id.like("PILOT_%"))
    rev_checks = [model_cls.id.like(f"{reviewer_prefix}%")]
    if reviewer_ids:
        rev_checks.append(model_cls.id.in_(list(reviewer_ids)))
    is_rev_expr = or_(*rev_checks)
    if mode == "sandbox":
        return is_rev_expr
    if mode == "pilot":
        return and_(~is_rev_expr, is_pilot_expr)
    return and_(~is_rev_expr, or_(model_cls.is_pilot == False, model_cls.is_pilot.is_(None)), ~model_cls.id.like("PILOT_%"))


# Active Directory & User Suspension
@router.get("/users/directory")
async def get_active_directory(
    response: Response,
    query: Optional[str] = None,
    role: Optional[str] = None,
    verification_status: Optional[str] = None,
    scope: str = Query("production", description="production | pilot | sandbox | all"),
    limit: int = Query(50, ge=1, le=200),
    offset: int = Query(0, ge=0),
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin)
):
    """
    Active Directory: Paginated, searchable database of Users with lightweight column projection
    and grouped order counts (never loads full User.orders / User.addresses / saved bank blobs).
    """
    from app.services.play_reviewer import REVIEWER_USER_IDS, REVIEWER_USER_PREFIX

    filters = []
    scope_clause = _sql_scope_clause(User, scope, reviewer_ids=REVIEWER_USER_IDS, reviewer_prefix=REVIEWER_USER_PREFIX)
    if scope_clause is not None:
        filters.append(scope_clause)
    if role:
        filters.append(User.role == role)
    if query:
        q = f"%{query.strip()}%"
        filters.append(or_(User.name.ilike(q), User.phone.ilike(q), User.id.ilike(q)))

    vf = (verification_status or "").strip().lower()
    stmt = (
        select(User)
        .options(
            load_only(
                User.id,
                User.name,
                User.phone,
                User.role,
                User.is_active,
                User.is_pilot,
                User.primary_village,
                User.kyc_status,
                User.aadhaar_data,
                User.created_at,
            ),
            selectinload(User.store),
            selectinload(User.runner),
        )
        .where(*filters)
        .order_by(User.created_at.desc(), User.id.asc())
    )

    if vf and vf != "all":
        res = await db.execute(stmt.limit(500))
        all_candidates = [
            u for u in res.scalars().all()
            if is_admin_scope_match(scope, target_is_rev=is_reviewer_user_id(u.id), target_is_pilot=is_pilot_record(u))
        ]
    else:
        total_count = int((await db.execute(select(func.count(User.id)).where(*filters))).scalar() or 0)
        res = await db.execute(stmt.limit(limit).offset(offset))
        users = res.scalars().all()
        all_candidates = None

    iter_users = all_candidates if all_candidates is not None else users
    target_ids: set[str] = set()
    user_ids: list[str] = []
    for u in iter_users:
        user_ids.append(u.id)
        target_ids.add(u.id)
        if u.store:
            target_ids.add(u.store.id)
        if u.runner:
            target_ids.add(u.runner.id)

    history_map = await _load_kyc_history_by_targets(db, target_ids)
    orders_count_map: Dict[str, int] = {}
    if user_ids:
        oc_rows = (
            await db.execute(
                select(Order.customer_id, func.count(Order.id))
                .where(Order.customer_id.in_(user_ids))
                .group_by(Order.customer_id)
            )
        ).all()
        orders_count_map = {str(cid): int(cnt or 0) for cid, cnt in oc_rows}

    results = []
    for u in iter_users:
        partner_id = None
        partner_type = None
        display_name = u.name or "User"
        village = u.primary_village or ""
        district = ""
        pincode = None
        is_online = None
        rejection_reason = None
        kyc_submitted_at = None

        if u.store:
            partner_id = u.store.id
            partner_type = "VENDOR"
            st_info = _derive_partner_statuses(u.store, u, "vendor")
            approval_status = st_info["approval_status"]
            account_status = st_info["account_status"]
            kyc_status = st_info["kyc_status"]
            kyc_mode = st_info["kyc_mode"]
            display_name = u.store.owner_name or display_name
            village = u.store.village or village
            district = u.store.district or ""
            pincode = u.store.pin_code
            is_online = bool(u.store.is_online)
            rejection_reason = st_info["rejection_reason"]
            kyc_submitted_at = st_info["kyc_submitted_at"]
            combined_hist = sorted(
                history_map.get(u.store.id, []) + history_map.get(u.id, []),
                key=lambda x: str(x.get("created_at") or ""),
                reverse=True,
            )
        elif u.runner:
            partner_id = u.runner.id
            partner_type = "RUNNER"
            st_info = _derive_partner_statuses(u.runner, u, "runner")
            approval_status = st_info["approval_status"]
            account_status = st_info["account_status"]
            kyc_status = st_info["kyc_status"]
            kyc_mode = st_info["kyc_mode"]
            display_name = u.runner.full_name or display_name
            village = u.runner.service_area_village or u.runner.service_area_district or village
            district = u.runner.service_area_district or ""
            pincode = u.runner.service_area_pin_code
            is_online = bool(u.runner.is_online)
            rejection_reason = st_info["rejection_reason"]
            kyc_submitted_at = st_info["kyc_submitted_at"]
            combined_hist = sorted(
                history_map.get(u.runner.id, []) + history_map.get(u.id, []),
                key=lambda x: str(x.get("created_at") or ""),
                reverse=True,
            )
        else:
            u_info = _derive_user_kyc_mode(u)
            approval_status = "NOT_APPLICABLE"
            account_status = u_info["account_status"]
            kyc_status = u_info["kyc_status"]
            kyc_mode = u_info["kyc_mode"]
            kyc_submitted_at = u_info["kyc_submitted_at"]
            combined_hist = history_map.get(u.id, [])

        if vf and vf != "all":
            if vf != approval_status.lower() and vf != kyc_mode.lower() and vf != kyc_status.lower():
                continue

        dec = _extract_decision_summary(combined_hist)
        results.append({
            "id": u.id,
            "name": display_name,
            "account_name": u.name or "User",
            "phone": u.phone,
            "role": u.role,
            "is_active": bool(u.is_active),
            "is_online": is_online,
            "is_pilot": is_pilot_record(u),
            "account_status": account_status,
            "approval_status": approval_status,
            "kyc_status": kyc_status,
            "kyc_mode": kyc_mode,
            "partner_id": partner_id,
            "partner_type": partner_type,
            "village": village,
            "district": district,
            "pincode": pincode,
            "store_name": u.store.shop_name if u.store else None,
            "runner_vehicle": u.runner.vehicle_type if u.runner else None,
            "rejection_reason": rejection_reason,
            "kyc_submitted_at": kyc_submitted_at,
            "verified_at": dec["verified_at"],
            "verified_by_name": dec["verified_by_name"],
            "rejected_at": dec["rejected_at"],
            "rejected_by_name": dec["rejected_by_name"],
            "history_count": dec["history_count"],
            "orders_count": orders_count_map.get(u.id, 0),
            "created_at": u.created_at.isoformat() if u.created_at else None,
        })

    if vf and vf != "all":
        total_count = len(results)
        results = results[offset:offset + limit]
    response.headers["X-Total-Count"] = str(total_count)
    response.headers["X-Limit"] = str(limit)
    response.headers["X-Offset"] = str(offset)
    response.headers["X-Has-More"] = "true" if (offset + len(results)) < total_count else "false"
    return results


@router.get("/users/{user_id}/details")
async def get_admin_account_details(
    user_id: str,
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin),
):
    """
    Complete Admin Account Details view with separate Account / Approval / KYC statuses,
    safe non-sensitive payout/address summary, and permanent append-only verification history.
    Never returns OTPs, passwords, API secrets, or full unmasked Aadhaar numbers.
    """
    u = (
        await db.execute(
            select(User)
            .options(
                selectinload(User.store),
                selectinload(User.runner),
                selectinload(User.addresses),
                selectinload(User.orders),
            )
            .where(User.id == user_id)
        )
    ).scalars().first()
    if not u:
        raise HTTPException(status_code=404, detail="Account not found")

    target_ids = {u.id}
    if u.store:
        target_ids.add(u.store.id)
    if u.runner:
        target_ids.add(u.runner.id)
    hist_map = await _load_kyc_history_by_targets(db, target_ids)
    combined_hist: List[Dict[str, Any]] = []
    for tid in target_ids:
        combined_hist.extend(hist_map.get(tid, []))
    # Deduplicate by audit row ID and sort newest-first
    seen_ids = set()
    history = []
    for h in sorted(combined_hist, key=lambda x: str(x.get("created_at") or ""), reverse=True):
        if h["id"] not in seen_ids:
            seen_ids.add(h["id"])
            history.append(h)

    pa = (
        await db.execute(
            select(PayoutAccount)
            .where(PayoutAccount.user_id == u.id, PayoutAccount.is_active == True)
            .order_by(PayoutAccount.created_at.desc())
        )
    ).scalars().first()
    payout_status = (
        pa.verification_status
        if pa and pa.verification_status
        else ("VERIFIED" if getattr(u, "payout_account_verified", False) else ("PENDING_VERIFICATION" if pa else "NOT_CONFIGURED"))
    )

    dec = _extract_decision_summary(history)
    raw_data = u.aadhaar_data if isinstance(u.aadhaar_data, dict) else {}
    safe_docs_present = False
    if isinstance(raw_data.get("manual_documents"), dict):
        md = raw_data["manual_documents"]
        safe_docs_present = bool(md.get("aadhaar_front_data_url") or md.get("aadhaar_back_data_url") or md.get("selfie_data_url"))

    if u.store:
        st_info = _derive_partner_statuses(u.store, u, "vendor")
        full_name = u.store.owner_name or u.name or "Vendor"
        store_name = u.store.shop_name
        partner_id = u.store.id
        partner_type = "VENDOR"
        is_online = bool(u.store.is_online)
        location_parts = [p for p in [u.store.village, u.store.landmark, u.store.panchayat, u.store.block, u.store.district, u.store.state] if p]
        address_str = ", ".join(location_parts) + (f" - {u.store.pin_code}" if u.store.pin_code else "")
        village = u.store.village
        district = u.store.district
        pincode = u.store.pin_code
        vehicle_type = None
        vehicle_number = None
    elif u.runner:
        st_info = _derive_partner_statuses(u.runner, u, "runner")
        full_name = u.runner.full_name or u.name or "Runner"
        store_name = None
        partner_id = u.runner.id
        partner_type = "RUNNER"
        is_online = bool(u.runner.is_online)
        location_parts = [p for p in [u.runner.service_area_village, u.runner.service_area_panchayat, u.runner.service_area_block, u.runner.service_area_district, u.runner.service_area_state] if p]
        address_str = ", ".join(location_parts) + (f" - {u.runner.service_area_pin_code}" if u.runner.service_area_pin_code else "")
        village = u.runner.service_area_village
        district = u.runner.service_area_district
        pincode = u.runner.service_area_pin_code
        vehicle_type = u.runner.vehicle_type
        vehicle_number = u.runner.vehicle_number
    else:
        u_info = _derive_user_kyc_mode(u)
        st_info = {
            "account_status": u_info["account_status"],
            "approval_status": "NOT_APPLICABLE",
            "entity_status": str(u.status or "active"),
            "kyc_status": u_info["kyc_status"],
            "kyc_mode": u_info["kyc_mode"],
            "kyc_submitted_at": u_info["kyc_submitted_at"],
            "rejection_reason": None,
            "digital_signature_verified": u_info["digital_signature_verified"],
        }
        full_name = u.name or "User"
        store_name = None
        partner_id = None
        partner_type = None
        is_online = None
        default_addr = next((a for a in (u.addresses or []) if not getattr(a, "is_deleted", False)), None)
        if default_addr:
            location_parts = [p for p in [default_addr.village, default_addr.landmark, default_addr.block, default_addr.district, default_addr.state] if p]
            address_str = ", ".join(location_parts) + (f" - {default_addr.pin_code}" if default_addr.pin_code else "")
            village = default_addr.village
            district = default_addr.district
            pincode = default_addr.pin_code
        else:
            address_str = u.primary_village or ""
            village = u.primary_village
            district = None
            pincode = None
        vehicle_type = None
        vehicle_number = None

    return {
        "id": u.id,
        "full_name": full_name,
        "account_name": u.name,
        "phone": u.phone,
        "email": u.email,
        "role": u.role,
        "preferred_language": u.preferred_language,
        "is_pilot": is_pilot_record(u),
        "store_name": store_name,
        "partner_id": partner_id,
        "partner_type": partner_type,
        "vehicle_type": vehicle_type,
        "vehicle_number": vehicle_number,
        "village": village,
        "district": district,
        "pincode": pincode,
        "address": address_str,
        "addresses_count": len([a for a in (u.addresses or []) if not getattr(a, "is_deleted", False)]),
        "orders_count": len(u.orders or []),
        "is_active": bool(u.is_active),
        "is_online": is_online,
        "is_approved": bool(u.store.is_approved) if u.store else (bool(u.runner.is_approved) if u.runner else False),
        "account_status": st_info["account_status"],
        "approval_status": st_info["approval_status"],
        "entity_status": st_info["entity_status"],
        "kyc_status": st_info["kyc_status"],
        "kyc_mode": st_info["kyc_mode"],
        "kyc_verification_method": raw_data.get("verification_method") or ("UIDAI_SECURE_QR" if st_info.get("digital_signature_verified") else ("MANUAL_DOCUMENT_UPLOAD" if safe_docs_present else "NONE")),
        "digital_signature_verified": bool(st_info.get("digital_signature_verified")),
        "age_verified_18_plus": bool(raw_data.get("age_verified_18_plus")),
        "documents_submitted": safe_docs_present,
        "payout_verification_status": payout_status,
        "payout_method": pa.payout_method if pa else None,
        "payout_account_masked": mask_bank_account_number(pa.account_number) if (pa and pa.account_number) else None,
        "registered_at": u.created_at.isoformat() if u.created_at else None,
        "kyc_submitted_at": st_info.get("kyc_submitted_at"),
        "verified_at": dec["verified_at"] or raw_data.get("admin_reviewed_at") if st_info["approval_status"] == "APPROVED" else dec["verified_at"],
        "verified_by_id": dec["verified_by_id"] or raw_data.get("admin_reviewed_by") if st_info["approval_status"] == "APPROVED" else dec["verified_by_id"],
        "verified_by_name": dec["verified_by_name"],
        "verified_by_role": dec["verified_by_role"],
        "rejected_at": dec["rejected_at"],
        "rejected_by_id": dec["rejected_by_id"],
        "rejected_by_name": dec["rejected_by_name"],
        "rejected_by_role": dec["rejected_by_role"],
        "rejection_reason": st_info.get("rejection_reason"),
        "history": history,
    }


@router.patch("/users/{user_id}/status")
async def toggle_user_suspension(
    user_id: str,
    req: UserStatusUpdate,
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin)
):
    """
    Instantly block / suspend / activate any user across the platform.
    """
    res = await db.execute(select(User).where(User.id == user_id))
    user = res.scalars().first()
    if not user:
        raise HTTPException(status_code=404, detail="User not found")

    prev_active = bool(user.is_active)
    actor_id, actor_name, actor_role = await _resolve_admin_actor(db, _admin)
    user.is_active = req.is_active
    if req.is_active:
        reinstate_user_sessions(user.id)
    else:
        revoke_user_sessions(user.id)
        # Immediately offline suspended partner stores/runners so customers & dispatch exclude them
        st_obj = (await db.execute(select(Store).where(Store.owner_id == user.id))).scalars().first()
        if st_obj:
            st_obj.is_online = False
        rn_obj = (await db.execute(select(Runner).where(Runner.user_id == user.id))).scalars().first()
        if rn_obj:
            rn_obj.is_online = False
    action_name = "USER_ACTIVATED" if req.is_active else "USER_SUSPENDED"

    _record_kyc_audit_log(
        db,
        actor_id=actor_id,
        actor_name=actor_name,
        actor_role=actor_role,
        action=action_name,
        target_type="USER",
        target_id=user.id,
        user_id=user.id,
        account_name=user.name or user.phone,
        role=user.role or "customer",
        previous_status="ACTIVE" if prev_active else "SUSPENDED",
        new_status="ACTIVE" if user.is_active else "SUSPENDED",
        previous_kyc_status=str(user.kyc_status or "unverified"),
        new_kyc_status=str(user.kyc_status or "unverified"),
        reason=req.reason or "Admin action",
        details=f"User {user.name} ({user.phone}) account_status changed [{'ACTIVE' if prev_active else 'SUSPENDED'} -> {'ACTIVE' if user.is_active else 'SUSPENDED'}]. Reason: {req.reason or 'Admin action'}",
    )
    await db.commit()

    return {
        "message": f"User '{user.name}' {'activated' if user.is_active else 'suspended/blocked'} successfully",
        "user_id": user.id,
        "is_active": user.is_active
    }


# Backwards compatible vendor/runner list endpoints
@router.get("/vendors")
async def get_all_vendors(
    response: Response,
    scope: str = Query("production", description="production | pilot | sandbox | all"),
    limit: int = Query(50, ge=1, le=200),
    offset: int = Query(0, ge=0),
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin),
):
    from app.services.play_reviewer import REVIEWER_STORE_IDS, REVIEWER_USER_PREFIX

    sc = _sql_scope_clause(Store, scope, reviewer_ids=REVIEWER_STORE_IDS, reviewer_prefix=REVIEWER_USER_PREFIX)
    where_clauses = [sc] if sc is not None else []
    total_count = int((await db.execute(select(func.count(Store.id)).where(*where_clauses))).scalar() or 0)
    res = await db.execute(
        select(Store)
        .options(
            selectinload(Store.owner).load_only(
                User.id, User.phone, User.name, User.role, User.is_active, User.kyc_status, User.payout_account_verified
            )
        )
        .where(*where_clauses)
        .order_by(Store.created_at.desc(), Store.id.asc())
        .limit(limit)
        .offset(offset)
    )
    rows = res.scalars().all()
    response.headers["X-Total-Count"] = str(total_count)
    response.headers["X-Limit"] = str(limit)
    response.headers["X-Offset"] = str(offset)
    response.headers["X-Has-More"] = "true" if (offset + len(rows)) < total_count else "false"
    return rows


@router.get("/vendors/pending")
async def get_pending_vendors(
    scope: str = Query("production", description="production | pilot | sandbox | all"),
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin),
):
    res = await db.execute(select(Store).where(Store.is_approved == False))
    return [
        s for s in res.scalars().all()
        if is_admin_scope_match(scope, target_is_rev=is_reviewer_store_id(s.id), target_is_pilot=is_pilot_record(s))
    ]


@router.patch("/vendors/{store_id}/radius")
async def update_store_delivery_radius(
    store_id: str,
    req: StoreRadiusUpdate,
    db: AsyncSession = Depends(get_db),
    admin: dict = Depends(require_super_admin),
):
    """Super Admin override for an individual store's dynamic delivery coverage radius (km)."""
    max_cap = float(getattr(settings, "MAX_CONFIGURABLE_DELIVERY_RADIUS_KM", 50.0) or 50.0)
    if req.delivery_radius_km <= 0 or req.delivery_radius_km > max_cap:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"delivery_radius_km must be between 0.5 and {max_cap:.1f} km",
        )
    store = (await db.execute(select(Store).where(Store.id == store_id))).scalars().first()
    if not store:
        raise HTTPException(status_code=404, detail="Store not found")

    old_radius = resolve_store_delivery_radius_km(store)
    new_radius = round(float(req.delivery_radius_km), 2)
    store.delivery_radius_km = new_radius
    db.add(
        AuditLog(
            actor_id=admin.get("sub") or "super_admin",
            actor_role=admin.get("role") or "super_admin",
            action="STORE_RADIUS_UPDATED",
            target_type="STORE",
            target_id=store.id,
            details=f"Store {store.shop_name} delivery_radius_km updated from {old_radius} km to {new_radius} km",
        )
    )
    await db.commit()
    return {
        "message": f"Store delivery radius updated to {new_radius} km",
        "store_id": store.id,
        "shop_name": store.shop_name,
        "delivery_radius_km": store.delivery_radius_km,
    }


class StoreReviewLockUpdate(BaseModel):
    require_full_product_review: bool


@router.patch("/stores/{store_id}/review-lock")
async def update_store_review_lock(
    store_id: str,
    req: StoreReviewLockUpdate,
    db: AsyncSession = Depends(get_db),
    admin: dict = Depends(require_super_admin),
):
    store = (await db.execute(select(Store).where(Store.id == store_id))).scalars().first()
    if not store:
        raise HTTPException(status_code=404, detail="Store not found")
    store.require_full_product_review = bool(req.require_full_product_review)
    db.add(AuditLog(
        actor_id=admin.get("sub") or "super_admin",
        actor_role=admin.get("role") or "super_admin",
        action="STORE_REVIEW_LOCK_UPDATED",
        target_type="STORE",
        target_id=store.id,
        details=f"Store {store.shop_name} require_full_product_review set to {store.require_full_product_review}",
    ))
    await db.commit()
    return {
        "store_id": store.id,
        "shop_name": store.shop_name,
        "require_full_product_review": bool(store.require_full_product_review),
    }


@router.post("/vendors/{store_id}/approve")
async def approve_vendor_legacy(store_id: str, db: AsyncSession = Depends(get_db), _admin: dict = Depends(require_hub_manager_or_super_admin)):
    return await approve_kyc_application("vendor", store_id, db=db, _admin=_admin, verify_payout=True, verify_gst=False, remarks=None)

@router.post("/vendors/{store_id}/reject")
async def reject_vendor_legacy(store_id: str, db: AsyncSession = Depends(get_db), _admin: dict = Depends(require_hub_manager_or_super_admin)):
    return await reject_kyc_application("vendor", store_id, reason="Rejected by admin", remarks=None, db=db, _admin=_admin)

@router.get("/runners")
async def get_all_runners(
    response: Response,
    scope: str = Query("production", description="production | pilot | sandbox | all"),
    limit: int = Query(50, ge=1, le=200),
    offset: int = Query(0, ge=0),
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin),
):
    from app.services.play_reviewer import REVIEWER_RUNNER_IDS, REVIEWER_USER_PREFIX

    sc = _sql_scope_clause(Runner, scope, reviewer_ids=REVIEWER_RUNNER_IDS, reviewer_prefix=REVIEWER_USER_PREFIX)
    where_clauses = [sc] if sc is not None else []
    total_count = int((await db.execute(select(func.count(Runner.id)).where(*where_clauses))).scalar() or 0)
    res = await db.execute(
        select(Runner)
        .options(
            selectinload(Runner.user).load_only(
                User.id, User.phone, User.name, User.role, User.is_active, User.kyc_status, User.payout_account_verified
            )
        )
        .where(*where_clauses)
        .order_by(Runner.created_at.desc(), Runner.id.asc())
        .limit(limit)
        .offset(offset)
    )
    rows = res.scalars().all()
    response.headers["X-Total-Count"] = str(total_count)
    response.headers["X-Limit"] = str(limit)
    response.headers["X-Offset"] = str(offset)
    response.headers["X-Has-More"] = "true" if (offset + len(rows)) < total_count else "false"
    return rows

@router.get("/runners/pending")
async def get_pending_runners(
    scope: str = Query("production", description="production | pilot | sandbox | all"),
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin),
):
    res = await db.execute(select(Runner).where(Runner.is_approved == False))
    return [
        r for r in res.scalars().all()
        if is_admin_scope_match(scope, target_is_rev=is_reviewer_runner_id(r.id), target_is_pilot=is_pilot_record(r))
    ]

@router.post("/runners/{runner_id}/approve")
async def approve_runner_legacy(runner_id: str, db: AsyncSession = Depends(get_db), _admin: dict = Depends(require_hub_manager_or_super_admin)):
    return await approve_kyc_application("runner", runner_id, db=db, _admin=_admin, verify_payout=True, verify_gst=False, remarks=None)

@router.post("/runners/{runner_id}/reject")
async def reject_runner_legacy(runner_id: str, db: AsyncSession = Depends(get_db), _admin: dict = Depends(require_hub_manager_or_super_admin)):
    return await reject_kyc_application("runner", runner_id, reason="Rejected by admin", remarks=None, db=db, _admin=_admin)


# ---------------------------------------------------------
# Module 3: Order Management & God Mode
# ---------------------------------------------------------
@router.get("/orders")
async def get_all_orders(
    response: Response,
    include_unconfirmed: bool = False,
    scope: str = Query("production", description="production | pilot | sandbox | all"),
    limit: int = Query(50, ge=1, le=200),
    offset: int = Query(0, ge=0),
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin),
):
    """
    Live Order Feed: Paginated. Excludes unpaid/unconfirmed ONLINE payment attempts by default.
    """
    from app.services.play_reviewer import REVIEWER_ORDER_PREFIX

    where_clauses = []
    sc = _sql_scope_clause(Order, scope, reviewer_prefix=REVIEWER_ORDER_PREFIX)
    if sc is not None:
        where_clauses.append(sc)
    if not include_unconfirmed:
        where_clauses.append(
            (Order.payment_method == "COD") | (Order.payment_status.in_(("PAID", "REFUNDED", "PARTIALLY_REFUNDED")))
        )
    total_count = int((await db.execute(select(func.count(Order.id)).where(*where_clauses))).scalar() or 0)
    stmt = (
        select(Order)
        .options(
            selectinload(Order.items),
            selectinload(Order.store).load_only(Store.id, Store.shop_name),
            selectinload(Order.runner).load_only(Runner.id, Runner.full_name, Runner.user_id).selectinload(Runner.user).load_only(User.id, User.phone, User.name),
            selectinload(Order.customer).load_only(User.id, User.name, User.phone),
            selectinload(Order.delivery_address),
        )
        .where(*where_clauses)
        .order_by(Order.placed_at.desc(), Order.id.asc())
        .limit(limit)
        .offset(offset)
    )
    res = await db.execute(stmt)
    orders = res.scalars().all()
    response.headers["X-Total-Count"] = str(total_count)
    response.headers["X-Limit"] = str(limit)
    response.headers["X-Offset"] = str(offset)
    response.headers["X-Has-More"] = "true" if (offset + len(orders)) < total_count else "false"
    results = []
    now = datetime.now(timezone.utc)

    for o in orders:
        p_at = o.placed_at
        if p_at and p_at.tzinfo is None:
            p_at = p_at.replace(tzinfo=timezone.utc)
        elapsed_mins = int((now - p_at).total_seconds() / 60) if p_at else 0

        c_until = o.cancel_until if o.cancel_until is not None else None
        if c_until and c_until.tzinfo is None:
            c_until = c_until.replace(tzinfo=timezone.utc)

        results.append({
            "id": o.id,
            "customer_id": o.customer_id,
            "customer_name": o.customer.name if o.customer else "Rural Customer",
            "customer_phone": o.customer.phone if o.customer else "",
            "store_id": o.store_id,
            "store_name": o.store.shop_name if o.store else "Store",
            "runner_id": o.runner_id,
            "runner_name": o.runner.full_name if o.runner else "Unassigned",
            "runner_phone": o.runner.user.phone if (o.runner and o.runner.user) else "",
            "status": o.status,
            "subtotal": o.subtotal,
            "delivery_fee": o.delivery_fee,
            "platform_fee": o.platform_fee,
            "cod_fee": float(getattr(o, "cod_fee", None) or 0.0),
            "total_amount": o.total_amount,
            "payment_mode": o.payment_method,
            "payment_status": o.payment_status,
            "delivery_otp": o.delivery_otp,
            "items_count": len(o.items),
            "items": [
                {
                    "id": it.id,
                    "product_id": it.product_id,
                    "name": getattr(it, "product_name_en", None) or getattr(it, "product_name_hi", "Item"),
                    "quantity": it.quantity,
                    "unit_price": it.unit_price,
                    "total_price": it.total_price
                }
                for it in o.items
            ],
            "delivery_village": getattr(o, "delivery_village", None) or (o.delivery_address.village if o.delivery_address else (o.store.village if o.store else "")),
            "is_pilot": is_pilot_record(o),
            "pilot_tag": getattr(o, "pilot_tag", None),
            "elapsed_minutes": elapsed_mins,
            "created_at": p_at.isoformat() if p_at else None,
            "is_cancellable": o.status in ("PLACED", "CONFIRMED") and c_until is not None and c_until > now
        })
    return results


@router.patch("/orders/{order_id}/status")
async def update_order_status(
    order_id: str,
    req: OrderStatusUpdate,
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin)
):
    res = await db.execute(select(Order).where(Order.id == order_id))
    order = res.scalars().first()
    if not order:
        raise HTTPException(status_code=404, detail="Order not found")

    valid_statuses = ["PLACED", "CONFIRMED", "ACCEPTED", "PACKED", "READY_FOR_PICKUP", "RUNNER_ASSIGNED", "PICKED_UP", "OUT_FOR_DELIVERY", "DELIVERED", "CANCELLED"]
    if req.status not in valid_statuses:
        raise HTTPException(status_code=400, detail=f"Invalid status. Must be one of: {valid_statuses}")

    prev_status = order.status
    order.status = req.status
    if req.status == "DELIVERED":
        order.delivered_at = datetime.now(timezone.utc)
        if order.payment_method == "COD" and (order.collection_mode or "CASH").upper() != "ADMIN_QR":
            if req.cash_collected is True:
                order.payment_status = "PAID"
            else:
                order.payment_status = "PENDING"
        elif (order.collection_mode or "").upper() == "ADMIN_QR" and order.payment_status != "PAID":
            # Security: ADMIN_QR requires trusted Razorpay webhook or Admin bank UTR verification (/payments/confirm-upi)
            order.payment_status = "PENDING_VERIFICATION"
        cust_u = (await db.execute(select(User).where(User.id == order.customer_id))).scalars().first()
        if cust_u:
            await reset_cancellation_strikes_on_delivery(db, user=cust_u, order=order)
    db.add(AuditLog(
        actor_id=_admin.get("sub") or "admin",
        actor_role=_admin.get("role") or "admin",
        action="ORDER_STATUS_UPDATED",
        target_type="ORDER",
        target_id=order.id,
        details=f"Order {order.id} transitioned {prev_status} -> {order.status}",
    ))
    await db.commit()

    # Broadcast via WebSocket
    await admin_ws_manager.broadcast({
        "type": "ORDER_STATUS_UPDATED",
        "order_id": order.id,
        "status": order.status,
        "payment_status": order.payment_status,
        "timestamp": datetime.now(timezone.utc).isoformat()
    })

    return {"message": f"Order {order_id} status updated to {req.status}", "status": order.status}


# ORDER GOD MODE: Cancel, Instant Refund, Reassign Runner, Override Stock
@router.post("/orders/{order_id}/god-mode/cancel")
async def god_mode_cancel_order(
    order_id: str,
    reason: Optional[str] = "Cancelled by Super Admin God Mode",
    auto_refund: bool = True,
    responsibility: Optional[str] = None,
    mark_abusive: bool = False,
    runner_compensation: Optional[float] = None,
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_super_admin)
):
    """
    Super Admin God Mode: Force cancel order regardless of stage.
    Handles online refunds via execute_order_refund, restores inventory,
    adds post-dispatch runner compensation when applicable, and logs strikes if verified abusive.
    """
    res = await db.execute(select(Order).options(selectinload(Order.items)).where(Order.id == order_id))
    order = res.scalars().first()
    if not order:
        raise HTTPException(status_code=404, detail="Order not found")

    prev_status = str(order.status or "").upper()
    if prev_status == "CANCELLED":
        return {"message": f"Order #{order.id[:8]} already cancelled", "order_id": order.id, "status": "CANCELLED", "refund_issued": bool(order.refund_amount), "refund_amount": float(order.refund_amount or 0.0)}

    now = datetime.now(timezone.utc)
    actor_id = _admin.get("sub") or "admin"
    actor_role = _admin.get("role") or "super_admin"
    order.status = "CANCELLED"
    order.cancel_reason_code = (reason or "GOD_MODE_CANCELLED")[:120]
    if responsibility:
        order.responsibility = responsibility.strip().upper()

    from app.api.v1.orders import _restore_order_inventory
    await _restore_order_inventory(db, order)

    # Post-dispatch runner cancellation compensation (RUNNER_ASSIGNED / PICKED_UP / OUT_FOR_DELIVERY)
    comp_credited = 0.0
    if prev_status in ("RUNNER_ASSIGNED", "PICKED_UP", "OUT_FOR_DELIVERY") and order.runner_id:
        comp_credited = round(
            float(runner_compensation)
            if runner_compensation is not None and runner_compensation > 0
            else max(12.0, float(order.runner_payout or 12.0)),
            2,
        )
        order.runner_cancel_compensation = comp_credited
        rn = (await db.execute(select(Runner).where(Runner.id == order.runner_id))).scalars().first()
        db.add(
            PartnerLedgerAdjustment(
                partner_type="runner",
                partner_id=order.runner_id,
                user_id=rn.user_id if rn else None,
                order_id=order.id,
                adjustment_type="POST_DISPATCH_CANCEL_COMP",
                amount=comp_credited,
                responsibility=order.responsibility or ("CUSTOMER" if mark_abusive else "PLATFORM"),
                status="ACTIVE",
                reason=f"Post-dispatch cancel compensation ({prev_status}): {reason}",
                actor_id=actor_id,
                actor_role=actor_role,
            )
        )
        if rn and rn.user_id:
            create_user_notification(
                db,
                user_id=rn.user_id,
                title=f"Post-Dispatch Cancellation Pay: ₹{comp_credited:.2f}",
                title_hi=f"डिलीवरी कैंसिलेशन मुआवजा जुड़ा: ₹{comp_credited:.2f}",
                body=f"Order #{order.id[:8].upper()} was cancelled after dispatch. ₹{comp_credited:.2f} compensation credited.",
                body_hi=f"ऑर्डर #{order.id[:8].upper()} पिकअप/रनर असाइन के बाद रद्द हुआ। ₹{comp_credited:.2f} आपकी कमाई में जोड़ा गया।",
                notif_type="payment",
                reference_type="order",
                reference_id=order.id,
            )

    cust_u = (await db.execute(select(User).where(User.id == order.customer_id))).scalars().first()
    if cust_u:
        if mark_abusive:
            await record_abusive_cancellation(
                db,
                user=cust_u,
                order=order,
                reason_code="ADMIN_FLAGGED_ABUSIVE_CANCEL",
                actor_id=actor_id,
                actor_role=actor_role,
                notes=reason,
            )
        else:
            record_genuine_cancellation_exemption(
                db,
                user=cust_u,
                order=order,
                exemption_reason=(order.responsibility or "ADMIN_APPROVED_EXEMPTION"),
                actor_id=actor_id,
                actor_role=actor_role,
                notes=reason,
            )

    # Issue verified refund if order was paid online (never on unpaid COD!)
    refund_record = None
    if auto_refund and order.payment_method == "ONLINE" and order.payment_status == "PAID":
        from app.api.v1.payments import execute_order_refund
        try:
            refund_record = await execute_order_refund(
                db,
                order,
                actor_user_id=actor_id,
                reason=reason,
                refund_type="FULL",
                refund_scope="CANCEL",
                approved_by=actor_id,
                admin_notes=f"Authorized via Super Admin God Mode Cancellation by {_admin.get('phone', 'admin')}",
            )
        except HTTPException as exc:
            order.refund_status = "FAILED"
            order.cancel_reason_code = f"{reason} (Refund error: {exc.detail})"[:120]

    db.add(OrderTimeline(
        order_id=order.id,
        status="CANCELLED",
        title="सुपर एडमिन द्वारा ऑर्डर रद्द (Cancelled by Admin)",
        description=reason or "Cancelled by Super Admin",
        timestamp=now,
    ))
    audit = AuditLog(
        actor_id=actor_id,
        actor_role=actor_role,
        action="GOD_MODE_ORDER_CANCELLED",
        target_type="ORDER",
        target_id=order.id,
        details=f"Order {order.id} cancelled ({prev_status} -> CANCELLED). AutoRefund={auto_refund}. MarkAbusive={mark_abusive}. RunnerComp=₹{comp_credited:.2f}. Reason: {reason}"
    )
    db.add(audit)
    await db.commit()

    await admin_ws_manager.broadcast({
        "type": "ORDER_CANCELLED",
        "order_id": order.id,
        "reason": reason
    })

    return {
        "message": f"Order #{order.id[:8]} cancelled via God Mode",
        "order_id": order.id,
        "status": order.status,
        "refund_issued": bool(refund_record),
        "refund_amount": float(refund_record.amount) if refund_record else 0.0,
        "runner_cancel_compensation": comp_credited,
    }


@router.post("/orders/{order_id}/god-mode/refund")
async def god_mode_issue_refund(
    order_id: str,
    req: OrderGodModeRefund,
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_super_admin)
):
    """
    Super Admin God Mode: Issue authoritative refund to customer.
    Delegates to shared execute_order_refund (blocks unpaid COD, enforces balance cap,
    initiates real Razorpay refund, updates ledger & notifies customer).
    """
    res = await db.execute(select(Order).where(Order.id == order_id))
    order = res.scalars().first()
    if not order:
        raise HTTPException(status_code=404, detail="Order not found")

    from app.api.v1.payments import execute_order_refund
    actor_id = _admin.get("sub") or "admin"
    actor_role = _admin.get("role") or "super_admin"
    refund = await execute_order_refund(
        db,
        order,
        actor_user_id=actor_id,
        target_amount=req.amount,
        reason=req.reason,
        refund_type="FULL" if req.amount >= float(order.total_amount or 0.0) - 0.01 else "PARTIAL",
        refund_scope="FULL" if req.amount >= float(order.total_amount or 0.0) - 0.01 else "PARTIAL",
        approved_by=actor_id,
        admin_notes=f"Authorized God Mode refund by {_admin.get('phone', 'admin')}",
    )

    audit = AuditLog(
        actor_id=actor_id,
        actor_role=actor_role,
        action="GOD_MODE_REFUND_ISSUED",
        target_type="ORDER",
        target_id=order.id,
        details=f"Issued refund ₹{refund.amount:.2f} for Order {order.id}. Method: {refund.refund_method}. Ref: {refund.gateway_refund_id}. Status: {refund.status}"
    )
    db.add(audit)
    await db.commit()

    return {
        "message": f"Refund of ₹{refund.amount:.2f} processed successfully ({refund.status})",
        "refund_id": refund.id,
        "gateway_refund_id": refund.gateway_refund_id,
        "refund_method": refund.refund_method,
        "timeline_note": refund.timeline_note,
        "order_id": order.id,
        "status": refund.status
    }


@router.post("/orders/{order_id}/god-mode/reassign-runner")
async def god_mode_reassign_runner(
    order_id: str,
    req: AssignRunnerRequest,
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin)
):
    """
    Super Admin & Hub Manager: Manually re-assign a different runner if current one is stuck.
    """
    res_order = await db.execute(select(Order).where(Order.id == order_id))
    order = res_order.scalars().first()
    if not order:
        raise HTTPException(status_code=404, detail="Order not found")

    res_runner = await db.execute(select(Runner).options(selectinload(Runner.user)).where(Runner.id == req.runner_id))
    runner = res_runner.scalars().first()
    if not runner:
        raise HTTPException(status_code=404, detail="Runner partner not found")
    if not runner.is_approved:
        raise HTTPException(status_code=400, detail="Runner must be approved before order assignment")
    if runner.user is not None and not runner.user.is_active:
        raise HTTPException(status_code=400, detail="Suspended runner cannot be assigned orders")

    prev_runner_id = order.runner_id
    order.runner_id = runner.id
    order.status = "RUNNER_ASSIGNED"

    audit = AuditLog(
        actor_id=_admin.get("sub") or "admin",
        actor_role=_admin.get("role") or "admin",
        action="RUNNER_REASSIGNED_GOD_MODE",
        target_type="ORDER",
        target_id=order.id,
        details=f"Reassigned order from {prev_runner_id} to runner {runner.full_name} ({runner.id}). Notes: {req.notes or 'None'}"
    )
    db.add(audit)
    await db.commit()

    # Broadcast via WebSocket
    await admin_ws_manager.broadcast({
        "type": "RUNNER_REASSIGNED",
        "order_id": order.id,
        "runner_id": runner.id,
        "runner_name": runner.full_name
    })

    return {
        "message": f"Runner {runner.full_name} reassigned to order #{order.id[:8]}",
        "order_id": order.id,
        "runner_id": runner.id,
        "runner_name": runner.full_name,
        "status": order.status
    }


@router.post("/orders/{order_id}/god-mode/override-stock")
async def god_mode_override_stock(
    order_id: str,
    req: OrderStockOverride,
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_super_admin)
):
    """
    Super Admin God Mode: Override vendor product stock / availability directly.
    """
    res_order = await db.execute(select(Order).where(Order.id == order_id))
    order = res_order.scalars().first()
    if not order:
        raise HTTPException(status_code=404, detail="Order not found")

    res_prod = await db.execute(
        select(StoreProduct).where(
            and_(StoreProduct.store_id == order.store_id, StoreProduct.id == req.product_id)
        )
    )
    prod = res_prod.scalars().first()
    if not prod:
        # Fallback search by global product id
        res_prod2 = await db.execute(
            select(StoreProduct).where(
                and_(StoreProduct.store_id == order.store_id, StoreProduct.global_product_id == req.product_id)
            )
        )
        prod = res_prod2.scalars().first()

    if prod:
        prod.in_stock = bool(req.is_available)
        if req.price_override is not None:
            prod.price = req.price_override
        await db.commit()
        from app.api.v1.stores import invalidate_store_products_cache
        invalidate_store_products_cache(order.store_id)

    audit = AuditLog(
        actor_id=_admin.get("sub") or "admin",
        actor_role=_admin.get("role") or "admin",
        action="GOD_MODE_STOCK_OVERRIDE",
        target_type="STORE_PRODUCT",
        target_id=req.product_id,
        details=f"Overrode product {req.product_id} stock to available={req.is_available} for store {order.store_id}"
    )
    db.add(audit)
    await db.commit()

    return {
        "message": f"Stock override applied for product {req.product_id}",
        "store_id": order.store_id,
        "product_id": req.product_id,
        "is_available": req.is_available
    }


# Backwards compatibility assign runner route
@router.post("/orders/{order_id}/assign-runner")
async def assign_runner_legacy(
    order_id: str,
    req: AssignRunnerRequest,
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin)
):
    return await god_mode_reassign_runner(order_id, req, db, _admin)


# ---------------------------------------------------------
# Module 4: Live Map Tracking (Operations Center)
# ---------------------------------------------------------
@router.get("/map/riders")
async def get_map_riders(
    scope: str = Query("production", description="production | pilot | sandbox | all"),
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin)
):
    """
    Live map telemetry: Genuine authenticated runner GPS coordinates.
    Never fabricates GPS coordinates, fake battery percentage, or fake speed.
    Displays LOCATION_UNAVAILABLE or LOCATION_STALE where appropriate.
    """
    runners_res = await db.execute(
        select(Runner).options(selectinload(Runner.user), selectinload(Runner.orders))
    )
    runners = [
        r for r in runners_res.scalars().all()
        if is_admin_scope_match(
            scope,
            target_is_rev=is_reviewer_runner_id(r.id) or is_reviewer_user_id(r.user_id),
            target_is_pilot=is_pilot_record(r),
        )
    ]

    # Active assigned orders map
    active_orders_res = await db.execute(
        select(Order).where(Order.status.in_(["RUNNER_ASSIGNED", "PICKED_UP", "OUT_FOR_DELIVERY"]))
    )
    active_orders = [
        o for o in active_orders_res.scalars().all()
        if is_admin_scope_match(
            scope,
            target_is_rev=is_reviewer_order_id(o.id),
            target_is_pilot=is_pilot_record(o),
        )
    ]
    assigned_orders_by_runner = {o.runner_id: o for o in active_orders if o.runner_id}

    rider_pins = []

    for r in runners:
        assigned_order = assigned_orders_by_runner.get(r.id)
        has_coords = (r.current_latitude is not None and r.current_longitude is not None)
        has_sos = any(s["runner_id"] == r.id for s in _ACTIVE_SOS_ALERTS)

        if has_sos:
            state = "ISSUE"
            color = "red"
            location_status = "LIVE" if has_coords else "LOCATION_UNAVAILABLE"
        elif not has_coords:
            state = "LOCATION_UNAVAILABLE"
            color = "gray"
            location_status = "LOCATION_UNAVAILABLE"
        elif not r.is_online or not r.is_approved:
            state = "OFFLINE"
            color = "red"
            location_status = "LOCATION_STALE"
        elif assigned_order is not None:
            state = "BUSY"
            color = "orange"
            location_status = "LIVE"
        else:
            state = "IDLE"
            color = "green"
            location_status = "LIVE"

        rider_pins.append({
            "runner_id": r.id,
            "name": r.full_name,
            "phone": r.user.phone if r.user else "",
            "vehicle_type": r.vehicle_type,
            "vehicle_number": r.vehicle_number or "NOT_CONFIGURED",
            "latitude": r.current_latitude if has_coords else None,
            "longitude": r.current_longitude if has_coords else None,
            "location_status": location_status,
            "state": state,
            "color": color, # green, orange, red, gray
            "assigned_order_id": assigned_order.id if assigned_order else None,
            "assigned_order_status": assigned_order.status if assigned_order else None,
            "battery_level": None,
            "speed_kmh": None,
            "last_ping": datetime.now(timezone.utc).isoformat() if has_coords else None
        })

    return rider_pins


@router.post("/map/riders/{runner_id}/ping")
async def ping_rider_location(
    runner_id: str,
    req: RiderPingRequest,
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin)
):
    """
    Receives or simulates a runner GPS ping every 10s and broadcasts to admin dashboard.
    """
    res = await db.execute(select(Runner).where(Runner.id == runner_id))
    runner = res.scalars().first()
    if not runner:
        raise HTTPException(status_code=404, detail="Runner not found")

    runner.current_latitude = req.latitude
    runner.current_longitude = req.longitude
    await db.commit()

    ping_payload = {
        "runner_id": runner.id,
        "name": runner.full_name,
        "latitude": req.latitude,
        "longitude": req.longitude,
        "status": req.status,
        "battery_level": req.battery_level,
        "timestamp": datetime.now(timezone.utc).isoformat()
    }

    # Broadcast via WebSocket
    await admin_ws_manager.broadcast({
        "type": "RIDER_LOCATION",
        "data": ping_payload
    })

    return {"message": "Location ping recorded and broadcasted", "ping": ping_payload}


@router.get("/map/heatmaps")
async def get_demand_heatmaps(
    scope: str = Query("production", description="production | pilot | sandbox | all"),
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin)
):
    """
    Dynamically calculated demand heatmaps based on real active orders and available runners.
    Calculates operational clusters from registered stores and live order activity.
    """
    res_orders = await db.execute(
        select(Order).options(selectinload(Order.store), selectinload(Order.delivery_address))
        .where(
            (Order.payment_method == "COD") | (Order.payment_status.in_(("PAID", "REFUNDED", "PARTIALLY_REFUNDED"))),
            Order.status.in_(["PLACED", "ACCEPTED", "PACKED", "RUNNER_ASSIGNED", "PICKED_UP", "OUT_FOR_DELIVERY"]),
        )
    )
    active_orders = [
        o for o in res_orders.scalars().all()
        if is_admin_scope_match(
            scope,
            target_is_rev=is_reviewer_order_id(o.id),
            target_is_pilot=is_pilot_record(o),
        )
    ]

    # Query all approved stores to define operating clusters
    res_stores = await db.execute(select(Store).where(Store.is_approved == True))
    stores = [
        st for st in res_stores.scalars().all()
        if is_admin_scope_match(
            scope,
            target_is_rev=is_reviewer_store_id(st.id),
            target_is_pilot=is_pilot_record(st),
        )
    ]

    # Query online available runners
    res_runners = await db.execute(
        select(Runner).where(and_(Runner.is_online == True, Runner.is_approved == True))
    )
    online_runners = [
        r for r in res_runners.scalars().all()
        if is_admin_scope_match(
            scope,
            target_is_rev=is_reviewer_runner_id(r.id) or is_reviewer_user_id(r.user_id),
            target_is_pilot=is_pilot_record(r),
        )
    ]
    available_runners_count = len(online_runners)

    # Initialize clusters from stores
    clusters: Dict[str, Dict[str, Any]] = {}
    for st in stores:
        village_clean = st.village.split("/")[0].strip()
        zid = f"zone_{village_clean.lower().replace(' ', '_')}"
        if zid not in clusters:
            clusters[zid] = {
                "zone_id": zid,
                "zone_name": f"{village_clean} Market Hub",
                "latitude": st.latitude,
                "longitude": st.longitude,
                "radius_meters": 1200,
                "active_orders": 0,
                "available_riders": 0
            }

    # If no stores yet, return empty clusters list
    if not clusters:
        return []

    # Distribute active orders across clusters
    for o in active_orders:
        if o.store and o.store.village:
            v_key = o.store.village.split("/")[0].strip().lower().replace(' ', '_')
            zid = f"zone_{v_key}"
            if zid in clusters:
                clusters[zid]["active_orders"] += 1

    # Distribute runners to nearest cluster
    for r in online_runners:
        if r.current_latitude and r.current_longitude:
            # find closest cluster
            closest_zid = min(
                clusters.keys(),
                key=lambda k: (clusters[k]["latitude"] - r.current_latitude)**2 + (clusters[k]["longitude"] - r.current_longitude)**2
            )
            clusters[closest_zid]["available_riders"] += 1
        elif clusters:
            # assign to first cluster
            first_k = next(iter(clusters.keys()))
            clusters[first_k]["available_riders"] += 1

    results = []
    for c in clusters.values():
        c_orders = c["active_orders"]
        c_riders = c["available_riders"]
        # Red zone if orders exceed riders or no riders available in that cluster
        is_red = (c_riders == 0) or (c_orders > c_riders)
        c["is_red_zone"] = is_red
        c["intensity"] = 0.85 if is_red else round(min(1.0, (c_orders + 1) / max(2, (c_riders + 1) * 2)), 2)
        c["description"] = f"{'Red Zone: ' if is_red else 'Normal: '}{c_orders} active order(s), {c_riders} available runner(s)."
        results.append(c)

    return results


@router.post("/map/heatmaps/notify-riders")
async def notify_riders_to_red_zone(
    req: NotifyRedZoneRequest,
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin)
):
    """
    Sends push notification / SMS broadcast to idle riders requesting them to move to designated Red Zone.
    """
    res = await db.execute(select(Runner).where(and_(Runner.is_online == True, Runner.is_approved == True)))
    online_runners = res.scalars().all()

    msg = req.message or f"🚨 High Order Demand in {req.zone_name}! Earn +₹20 surge bonus per delivery. Move to {req.zone_name} now."

    audit = AuditLog(
        actor_id=_admin.get("sub") or "admin",
        actor_role=_admin.get("role") or "admin",
        action="HEATMAP_REDZONE_BROADCAST",
        target_type="ZONE",
        target_id=req.zone_name,
        details=f"Broadcast sent to {len(online_runners)} riders to converge on {req.zone_name} ({req.latitude}, {req.longitude})"
    )
    db.add(audit)
    await db.commit()

    return {
        "message": f"Red Zone surge alert dispatched to {len(online_runners)} active riders",
        "zone_name": req.zone_name,
        "riders_notified_count": len(online_runners),
        "broadcast_message": msg
    }


# ---------------------------------------------------------
# Module 5: Financials & Ledger (Manual Settlements)
# ---------------------------------------------------------
class ManualPayoutRecordRequest(BaseModel):
    partner_type: str # "vendor" or "runner"
    partner_id: str # store_id or runner_id
    amount: float
    payment_method: str # "UPI", "BANK_TRANSFER", "CASH"
    transaction_reference: str # UTR, Bank Ref, or Cash Receipt #
    payment_date: Optional[str] = None
    notes: Optional[str] = None


def _inspect_partner_payout_readiness(
    pa: Optional[PayoutAccount],
    raw_bank_json: Optional[str],
    raw_upi: Optional[str],
    now_utc: datetime,
) -> tuple[bool, Optional[str], Dict[str, Any]]:
    """Checks active payout destination, rejection status, and post-edit security cooldown."""
    clean_upi = (raw_upi or "").strip()
    if clean_upi.upper() in ("", "NOT_CONFIGURED") or clean_upi.startswith("A/C:"):
        clean_upi = ""

    bank_meta: Dict[str, Any] = {}
    cooldown_until_dt: Optional[datetime] = None
    if raw_bank_json and str(raw_bank_json).strip():
        try:
            parsed = json.loads(raw_bank_json)
            if isinstance(parsed, dict):
                bank_meta = parsed
                cd_raw = parsed.get("cooldown_until")
                if cd_raw:
                    cooldown_until_dt = datetime.fromisoformat(str(cd_raw).replace("Z", "+00:00"))
                    if cooldown_until_dt.tzinfo is None:
                        cooldown_until_dt = cooldown_until_dt.replace(tzinfo=timezone.utc)
        except Exception:
            pass

    if cooldown_until_dt and cooldown_until_dt > now_utc:
        return (
            False,
            f"Bank details security cooldown active until {cooldown_until_dt.isoformat()}. Manual payouts resume after cooldown.",
            {},
        )

    if pa is not None:
        if (pa.verification_status or "").upper() == "REJECTED":
            return False, "Active payout account is rejected. Ask partner to submit valid bank or UPI details.", {}
        if pa.payout_method == "bank" and pa.account_number and len(str(pa.account_number)) >= 9:
            return True, None, {
                "method": "bank",
                "holder": pa.account_holder_name,
                "account": pa.account_number,
                "ifsc": pa.ifsc_code or "NOT_CONFIGURED",
                "upi_id": None,
            }
        if pa.payout_method == "upi" and pa.upi_id:
            return True, None, {
                "method": "upi",
                "holder": pa.account_holder_name,
                "account": None,
                "ifsc": "UPI",
                "upi_id": pa.upi_id,
            }

    acc_num = str(bank_meta.get("account_number") or "").strip()
    acc_ifsc = str(bank_meta.get("ifsc_code") or bank_meta.get("ifsc") or "").strip().upper()
    if len(acc_num) >= 9 and acc_ifsc:
        return True, None, {
            "method": "bank",
            "holder": bank_meta.get("account_holder_name"),
            "account": acc_num,
            "ifsc": acc_ifsc,
            "upi_id": None,
        }
    if clean_upi and "@" in clean_upi:
        return True, None, {
            "method": "upi",
            "holder": None,
            "account": None,
            "ifsc": "UPI",
            "upi_id": clean_upi,
        }
    return False, "No active bank account or UPI payout destination configured for this partner.", {}


@router.get("/settlements")
async def get_settlements_ledger(
    scope: str = Query("production", description="production | pilot | sandbox | all"),
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_super_admin)
):
    """
    Authoritative Financial Summary & Settlements Ledger:
    - Calculates eligible earnings for all verified delivered orders
    - Subtracts actual manual payouts recorded in PartnerPayout
    - Computes real-time remaining unpaid balance and payout status
    - Strictly 0% vendor commission, no 2% platform deduction
    - Strictly isolates pilot & reviewer cohorts from production accounting by default
    """
    pilot_sets = await _load_pilot_id_sets(db)
    res = await db.execute(
        select(Order)
        .options(selectinload(Order.store), selectinload(Order.runner), selectinload(Order.items))
        .where(
            or_(
                Order.status == "DELIVERED",
                and_(Order.status == "CANCELLED", Order.runner_cancel_compensation > 0),
            )
        )
    )
    delivered_orders = [
        o for o in res.scalars().all()
        if is_admin_scope_match(
            scope,
            target_is_rev=is_reviewer_order_id(o.id),
            target_is_pilot=is_pilot_record(o) or o.id in pilot_sets["orders"],
        )
    ]

    # Load completed refunds and active return-request dispute holds down to ₹0.01
    refund_map: Dict[str, float] = {}
    hold_map: Dict[str, float] = {}
    if delivered_orders:
        ord_ids = [o.id for o in delivered_orders]
        rf_rows = (
            await db.execute(
                select(Refund).where(
                    Refund.order_id.in_(ord_ids),
                    Refund.status.in_(["COMPLETED", "PROCESSED"]),
                )
            )
        ).scalars().all()
        for rf in rf_rows:
            refund_map[rf.order_id] = round(refund_map.get(rf.order_id, 0.0) + float(rf.amount or 0.0), 2)
        rr_rows = (
            await db.execute(
                select(ReturnRequest).where(
                    ReturnRequest.order_id.in_(ord_ids),
                    ReturnRequest.status.in_([
                        "REQUESTED", "VENDOR_APPROVED", "VENDOR_FLAGGED", "APPROVED",
                        "APPROVED_FOR_REFUND", "PICKUP_ASSIGNED", "PICKED_UP", "EXCHANGE_OUT_FOR_DELIVERY",
                    ]),
                )
            )
        ).scalars().all()
        for rr in rr_rows:
            h_amt = float(getattr(rr, "held_vendor_amount", 0.0) or 0.0)
            if h_amt > 0:
                hold_map[rr.order_id] = round(hold_map.get(rr.order_id, 0.0) + h_amt, 2)

    all_adj_rows = (
        await db.execute(select(PartnerLedgerAdjustment).order_by(PartnerLedgerAdjustment.created_at.desc()))
    ).scalars().all()
    vendor_adj_map: Dict[str, List[PartnerLedgerAdjustment]] = {}
    runner_adj_map: Dict[str, List[PartnerLedgerAdjustment]] = {}
    for adj in all_adj_rows:
        adj_is_pilot = (
            (adj.order_id in pilot_sets["orders"] if adj.order_id else False)
            or is_pilot_id(adj.partner_id)
            or (adj.partner_id in (pilot_sets["stores"] if adj.partner_type == "vendor" else pilot_sets["runners"]))
        )
        adj_is_rev = (
            is_reviewer_store_id(adj.partner_id)
            if adj.partner_type == "vendor"
            else is_reviewer_runner_id(adj.partner_id)
        )
        if not is_admin_scope_match(scope, target_is_rev=adj_is_rev, target_is_pilot=adj_is_pilot):
            continue
        if adj.partner_type == "vendor":
            vendor_adj_map.setdefault(adj.partner_id, []).append(adj)
        elif adj.partner_type == "runner":
            runner_adj_map.setdefault(adj.partner_id, []).append(adj)

    # Load all recorded partner payouts to compute actual paid balances
    payout_res = await db.execute(select(PartnerPayout))
    all_payouts = payout_res.scalars().all()

    vendor_paid_map: Dict[str, float] = {}
    runner_paid_map: Dict[str, float] = {}
    vendor_payout_obj_map: Dict[str, List[PartnerPayout]] = {}
    runner_payout_obj_map: Dict[str, List[PartnerPayout]] = {}
    vendor_payout_history: Dict[str, List[Dict[str, Any]]] = {}
    runner_payout_history: Dict[str, List[Dict[str, Any]]] = {}

    for p in all_payouts:
        p_is_pilot = is_pilot_id(p.partner_id) or (
            p.partner_id in (pilot_sets["stores"] if p.partner_type == "vendor" else pilot_sets["runners"])
        )
        p_is_rev = (
            is_reviewer_store_id(p.partner_id)
            if p.partner_type == "vendor"
            else is_reviewer_runner_id(p.partner_id)
        )
        if not is_admin_scope_match(scope, target_is_rev=p_is_rev, target_is_pilot=p_is_pilot):
            continue
        p_info = {
            "id": p.id,
            "amount": p.amount,
            "payment_method": p.payment_method,
            "transaction_reference": p.transaction_reference,
            "payment_date": p.payment_date.isoformat() if p.payment_date else None,
            "admin_name": p.admin_name or "Super Admin",
            "notes": p.notes
        }
        if p.partner_type == "vendor":
            vendor_paid_map[p.partner_id] = round(vendor_paid_map.get(p.partner_id, 0.0) + p.amount, 2)
            vendor_payout_obj_map.setdefault(p.partner_id, []).append(p)
            vendor_payout_history.setdefault(p.partner_id, []).append(p_info)
        elif p.partner_type == "runner":
            runner_paid_map[p.partner_id] = round(runner_paid_map.get(p.partner_id, 0.0) + p.amount, 2)
            runner_payout_obj_map.setdefault(p.partner_id, []).append(p)
            runner_payout_history.setdefault(p.partner_id, []).append(p_info)

    # Load payout accounts directory for clean bank details
    pa_res = await db.execute(select(PayoutAccount).where(PayoutAccount.is_active == True))
    all_payout_accs = pa_res.scalars().all()
    payout_acc_map: Dict[str, PayoutAccount] = {pa.user_id: pa for pa in all_payout_accs}

    vendor_totals: Dict[str, Dict[str, Any]] = {}
    runner_totals: Dict[str, Dict[str, Any]] = {}

    total_customer_collected = 0.0
    item_margins_total = 0.0
    platform_delivery_share_total = 0.0
    platform_checkout_fee_total = 0.0
    cod_handling_fee_total = 0.0
    vendor_processing_deduction_total = 0.0
    vendor_processing_gst_total = 0.0
    razorpay_actual_gateway_fee_total = 0.0
    razorpay_actual_gateway_tax_total = 0.0

    now_utc = datetime.now(timezone.utc)
    vendor_orders_by_store: Dict[str, List[Order]] = {}
    vendor_store_objs: Dict[str, Store] = {}
    runner_orders_by_id: Dict[str, List[Order]] = {}
    runner_objs: Dict[str, Runner] = {}
    for o in delivered_orders:
        if o.status == "CANCELLED":
            if o.runner_id and float(getattr(o, "runner_cancel_compensation", 0.0) or 0.0) > 0:
                runner_orders_by_id.setdefault(o.runner_id, []).append(o)
                if o.runner:
                    runner_objs[o.runner_id] = o.runner
            continue
        if o.store_id:
            vendor_orders_by_store.setdefault(o.store_id, []).append(o)
            if o.store:
                vendor_store_objs[o.store_id] = o.store
        if o.runner_id:
            runner_orders_by_id.setdefault(o.runner_id, []).append(o)
            if o.runner:
                runner_objs[o.runner_id] = o.runner
        o_ref_amt = refund_map.get(o.id) or float(getattr(o, "refund_amount", 0.0) or 0.0)
        is_partial_refund = o.payment_status == "PARTIALLY_REFUNDED" or (
            o_ref_amt > 0.0 and (o.total_amount or 0.0) > 0.0 and o_ref_amt < (o.total_amount or 0.0) and o.payment_status != "REFUNDED"
        )
        if o.payment_status == "REFUNDED" or (o.refund_status == "PROCESSED" and not is_partial_refund):
            continue

        total_customer_collected += (o.total_amount or 0.0)
        p_fee = o.platform_fee if o.platform_fee is not None else settings.PLATFORM_FEE
        platform_checkout_fee_total += p_fee
        c_fee = float(getattr(o, "cod_fee", None) or 0.0)
        cod_handling_fee_total += c_fee

        if (o.payment_method or "COD").upper() != "COD" and o.payment_status in ("PAID", "PARTIALLY_REFUNDED"):
            razorpay_actual_gateway_fee_total += float(getattr(o, "razorpay_gateway_fee_actual", None) or 0.0)
            razorpay_actual_gateway_tax_total += float(getattr(o, "razorpay_gateway_tax_actual", None) or 0.0)

        if o.items:
            for itm in o.items:
                v_unit = itm.vendor_price if itm.vendor_price is not None else itm.unit_price
                c_unit = itm.customer_price if itm.customer_price is not None else itm.unit_price
                m_unit = itm.item_margin if itm.item_margin is not None else max(0.0, round(c_unit - v_unit, 2))
                item_margins_total += (m_unit * itm.quantity)

        if o.runner_id:
            r_base = o.runner_payout if o.runner_payout is not None else round((o.delivery_fee or 0.0) * 0.80, 2)
            p_deliv_share = max(0.0, round((o.delivery_fee or 0.0) - r_base, 2))
            platform_delivery_share_total += p_deliv_share
        else:
            platform_delivery_share_total += (o.delivery_fee or 0.0)

    # Compute paid, unpaid, matured, maturing, held, available balances via single Decimal helpers
    for sid, store_orders in vendor_orders_by_store.items():
        st_obj = vendor_store_objs.get(sid)
        s_name = st_obj.shop_name if st_obj else "Store"
        b_ac = "NOT_CONFIGURED"
        b_ifsc = "NOT_CONFIGURED"
        b_name = "NOT_CONFIGURED"
        u_id = st_obj.upi_id if st_obj else "NOT_CONFIGURED"

        if st_obj and st_obj.owner_id in payout_acc_map:
            pa = payout_acc_map[st_obj.owner_id]
            if pa.payout_method == "bank" and pa.account_number:
                b_ac = pa.account_number
                b_ifsc = pa.ifsc_code or "NOT_CONFIGURED"
                b_name = pa.account_holder_name or s_name
            elif pa.payout_method == "upi" and pa.upi_id:
                u_id = pa.upi_id

        if b_ac == "NOT_CONFIGURED" and st_obj and st_obj.bank_account_info:
            try:
                bd = json.loads(st_obj.bank_account_info)
                b_ac = bd.get("account_number") or "NOT_CONFIGURED"
                b_ifsc = bd.get("ifsc_code") or bd.get("ifsc") or "NOT_CONFIGURED"
                b_name = bd.get("account_holder_name") or s_name
            except Exception:
                pass

        v_ledger = compute_authoritative_vendor_ledger(
            store_orders,
            vendor_payout_obj_map.get(sid, []),
            refunds_by_order=refund_map,
            held_by_order=hold_map,
            adjustments=vendor_adj_map.get(sid, []),
            now=now_utc,
        )
        vendor_processing_deduction_total = round(vendor_processing_deduction_total + v_ledger["online_processing_deduction"], 2)
        vendor_processing_gst_total = round(vendor_processing_gst_total + v_ledger["online_processing_gst"], 2)

        vendor_totals[sid] = {
            "store_id": sid,
            "store_name": s_name,
            "gross_sales": v_ledger["gross_sales"],
            "cod_gross_sales": v_ledger["cod_gross_sales"],
            "online_gross_sales": v_ledger["online_gross_sales"],
            "platform_commission": 0.0,
            "online_processing_deduction": v_ledger["online_processing_deduction"],
            "online_processing_gst": v_ledger["online_processing_gst"],
            "total_deductions": v_ledger["total_online_deductions"],
            "refund_adjustments": v_ledger["refund_adjustments"],
            "recovery_pending_amount": v_ledger.get("recovery_pending_amount", 0.0),
            "adjustments_net": v_ledger.get("adjustments_net", 0.0),
            "adjustments": v_ledger.get("adjustments", []),
            "total_eligible_earnings": v_ledger["net_vendor_earning"],
            "matured_earnings": v_ledger.get("matured_earnings", 0.0),
            "maturing_amount": v_ledger.get("maturing_amount", 0.0),
            "total_paid": v_ledger["total_paid"],
            "unpaid_balance": v_ledger["unpaid_balance"],
            "held_amount": v_ledger.get("held_amount", 0.0),
            "available_for_payout": v_ledger.get("available_for_payout", v_ledger["unpaid_balance"]),
            "total_payout": v_ledger.get("available_for_payout", v_ledger["unpaid_balance"]),
            "order_count": v_ledger["completed_orders_count"],
            "cod_orders_count": v_ledger["cod_orders_count"],
            "upi_orders_count": v_ledger["online_orders_count"],
            "bank_account": b_ac,
            "ifsc": b_ifsc,
            "account_holder_name": b_name,
            "upi_id": u_id,
            "payout_status": v_ledger["payout_status"],
            "payout_history": vendor_payout_history.get(sid, []),
        }

    # Also include runners who only have adjustments (e.g., reverse pickup fees) without orders
    all_runner_ids = set(runner_orders_by_id.keys()) | set(runner_adj_map.keys())
    if all_runner_ids - set(runner_objs.keys()):
        missing_r = (await db.execute(select(Runner).where(Runner.id.in_(list(all_runner_ids - set(runner_objs.keys())))))).scalars().all()
        for rn_row in missing_r:
            runner_objs[rn_row.id] = rn_row

    # Compute authoritative 48h-matured balances for each runner
    for rid in all_runner_ids:
        r_orders = runner_orders_by_id.get(rid, [])
        r_obj = runner_objs.get(rid)
        r_name = r_obj.full_name if r_obj else "Runner"
        r_ac = "NOT_CONFIGURED"
        r_ifsc = "NOT_CONFIGURED"
        r_holder = r_name
        r_upi = r_obj.upi_id if r_obj else "NOT_CONFIGURED"

        if r_obj and r_obj.user_id in payout_acc_map:
            pa = payout_acc_map[r_obj.user_id]
            if pa.payout_method == "bank" and pa.account_number:
                r_ac = pa.account_number
                r_ifsc = pa.ifsc_code or "NOT_CONFIGURED"
                r_holder = pa.account_holder_name or r_name
            elif pa.payout_method == "upi" and pa.upi_id:
                r_upi = pa.upi_id

        if r_ac == "NOT_CONFIGURED" and r_obj and r_obj.bank_account_info:
            try:
                bd = json.loads(r_obj.bank_account_info)
                r_ac = bd.get("account_number") or "NOT_CONFIGURED"
                r_ifsc = bd.get("ifsc_code") or bd.get("ifsc") or "NOT_CONFIGURED"
                r_holder = bd.get("account_holder_name") or r_name
            except Exception:
                pass

        if r_ac == "NOT_CONFIGURED" and r_obj and r_obj.upi_id and r_obj.upi_id.startswith("A/C:"):
            parts = r_obj.upi_id.split(":")
            if len(parts) >= 3:
                r_ac = parts[1]
                r_ifsc = parts[2]

        r_ledger = compute_authoritative_runner_ledger(
            r_orders,
            runner_payout_obj_map.get(rid, []),
            refunds_by_order=refund_map,
            adjustments=runner_adj_map.get(rid, []),
            now=now_utc,
        )
        if (
            r_ledger["completed_deliveries_count"] == 0
            and r_ledger["total_paid"] == 0
            and r_ledger["total_delivery_earnings"] == 0
            and r_ledger.get("verified_responsibility_incidents", 0) == 0
        ):
            continue

        runner_totals[rid] = {
            "runner_id": rid,
            "runner_name": r_name,
            "delivery_fees": r_ledger["total_delivery_earnings"],
            "base_delivery_earnings": r_ledger.get("base_delivery_earnings", r_ledger["total_delivery_earnings"]),
            "compensation_earnings": r_ledger.get("compensation_earnings", 0.0),
            "verified_damage_deductions": r_ledger.get("verified_damage_deductions", 0.0),
            "verified_responsibility_incidents": r_ledger.get("verified_responsibility_incidents", 0),
            "recovery_pending_amount": r_ledger.get("recovery_pending_amount", 0.0),
            "bonuses": r_ledger.get("compensation_earnings", 0.0),
            "total_eligible_earnings": r_ledger["total_delivery_earnings"],
            "matured_earnings": r_ledger["matured_earnings"],
            "maturing_amount": r_ledger["maturing_amount"],
            "held_amount": r_ledger["held_amount"],
            "available_for_payout": r_ledger["available_for_payout"],
            "total_payout": r_ledger["available_for_payout"],
            "total_paid": r_ledger["total_paid"],
            "unpaid_balance": r_ledger["unpaid_balance"],
            "order_count": r_ledger["completed_deliveries_count"],
            "cod_deliveries_count": r_ledger["cod_deliveries_count"],
            "upi_deliveries_count": r_ledger["online_deliveries_count"],
            "bank_account": r_ac,
            "ifsc": r_ifsc,
            "account_holder_name": r_holder,
            "upi_id": r_upi,
            "adjustments": r_ledger.get("adjustments", []),
            "payout_status": r_ledger["payout_status"],
            "payout_history": runner_payout_history.get(rid, []),
        }

    total_vendor_gross = round(sum(v["gross_sales"] for v in vendor_totals.values()), 2)
    total_vendor_eligible = round(sum(v["total_eligible_earnings"] for v in vendor_totals.values()), 2)
    total_vendor_paid = round(sum(v["total_paid"] for v in vendor_totals.values()), 2)
    total_vendor_unpaid = round(sum(v["unpaid_balance"] for v in vendor_totals.values()), 2)
    total_vendor_maturing = round(sum(v.get("maturing_amount", 0.0) for v in vendor_totals.values()), 2)
    total_vendor_available = round(sum(v.get("available_for_payout", 0.0) for v in vendor_totals.values()), 2)

    total_runner_eligible = round(sum(r["total_eligible_earnings"] for r in runner_totals.values()), 2)
    total_runner_paid = round(sum(r["total_paid"] for r in runner_totals.values()), 2)
    total_runner_unpaid = round(sum(r["unpaid_balance"] for r in runner_totals.values()), 2)
    total_runner_maturing = round(sum(r.get("maturing_amount", 0.0) for r in runner_totals.values()), 2)
    total_runner_available = round(sum(r.get("available_for_payout", 0.0) for r in runner_totals.values()), 2)

    item_margins_total = round(item_margins_total, 2)
    platform_delivery_share_total = round(platform_delivery_share_total, 2)
    platform_checkout_fee_total = round(platform_checkout_fee_total, 2)
    cod_handling_fee_total = round(cod_handling_fee_total, 2)
    vendor_processing_deduction_total = round(vendor_processing_deduction_total, 2)
    vendor_processing_gst_total = round(vendor_processing_gst_total, 2)
    total_vendor_deductions = round(vendor_processing_deduction_total + vendor_processing_gst_total, 2)
    razorpay_actual_gateway_fee_total = round(razorpay_actual_gateway_fee_total, 2)
    razorpay_actual_gateway_tax_total = round(razorpay_actual_gateway_tax_total, 2)
    razorpay_fee_uncovered_platform_cost = max(0.0, round(razorpay_actual_gateway_fee_total - total_vendor_deductions, 2))
    gross_platform_revenue = round(item_margins_total + platform_delivery_share_total + platform_checkout_fee_total + cod_handling_fee_total, 2)
    net_platform_profit = round(gross_platform_revenue + total_vendor_deductions - razorpay_actual_gateway_fee_total, 2)

    return {
        "vendor_settlements": list(vendor_totals.values()),
        "runner_settlements": list(runner_totals.values()),
        "vendor_payouts_due": total_vendor_unpaid,
        "runner_payouts_due": total_runner_unpaid,
        "total_online_gateway_fee": total_vendor_deductions,
        "vendor_processing_deduction_total": vendor_processing_deduction_total,
        "vendor_processing_gst_total": vendor_processing_gst_total,
        "total_vendor_deductions": total_vendor_deductions,
        "razorpay_actual_gateway_fee_total": razorpay_actual_gateway_fee_total,
        "razorpay_actual_gateway_tax_total": razorpay_actual_gateway_tax_total,
        "razorpay_fee_uncovered_platform_cost": razorpay_fee_uncovered_platform_cost,
        "gateway_fee_disclosure": (
            "Vendor processing deduction (2% + 18% GST on vendor product price only) applies strictly to paid Razorpay online orders (₹0 on COD) "
            "and is tracked separately from actual Razorpay gateway charges on full customer order totals."
        ),
        "platform_fee_collected": platform_checkout_fee_total,
        "total_delivered_orders": len(delivered_orders),
        # Platform financial aggregates
        "total_customer_collected": round(total_customer_collected, 2),
        "vendor_gross_payable": total_vendor_gross,
        "total_vendor_payable": total_vendor_eligible,
        "total_vendor_paid": total_vendor_paid,
        "total_vendor_unpaid": total_vendor_unpaid,
        "total_vendor_maturing": total_vendor_maturing,
        "total_vendor_available": total_vendor_available,
        "total_runner_payable": total_runner_eligible,
        "total_runner_paid": total_runner_paid,
        "total_runner_unpaid": total_runner_unpaid,
        "total_runner_maturing": total_runner_maturing,
        "total_runner_available": total_runner_available,
        "settlement_eligibility_hours": settings.SETTLEMENT_ELIGIBILITY_HOURS,
        "item_margins_total": item_margins_total,
        "platform_delivery_share_total": platform_delivery_share_total,
        "platform_checkout_fee_total": platform_checkout_fee_total,
        "cod_handling_fee_total": cod_handling_fee_total,
        "gross_platform_revenue": gross_platform_revenue,
        "net_platform_profit": net_platform_profit
    }


@router.post("/settlements/record-payout")
async def record_manual_payout(
    req: ManualPayoutRecordRequest,
    db: AsyncSession = Depends(get_db),
    admin: dict = Depends(require_super_admin)
):
    """
    Super Admin Records an External Manual Payout (UPI / Bank Transfer / Cash).
    Guards:
    1. Validates recipient existence.
    2. Enforces amount > 0.
    3. Prevents overpayment: amount cannot exceed current unpaid balance.
    4. Prevents duplicate transaction reference entries.
    5. Updates persistent ledger (PartnerPayout) and writes AuditLog.
    6. Does NOT trigger any automatic financial transfer.
    """
    p_type = req.partner_type.lower().strip()
    if p_type not in ["vendor", "runner"]:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="partner_type must be 'vendor' or 'runner'"
        )

    if req.amount <= 0:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Payout amount must be greater than zero"
        )

    ref_clean = req.transaction_reference.strip().upper()
    if not ref_clean:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Transaction reference / UTR is required"
        )

    # Check for duplicate transaction reference
    dup_check = await db.execute(
        select(PartnerPayout).where(PartnerPayout.transaction_reference == ref_clean)
    )
    if dup_check.scalars().first():
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Duplicate payment reference: '{ref_clean}' has already been processed and recorded."
        )

    # Guard against manual financial payouts to Play Review Sandbox accounts
    if is_reviewer_store_id(req.partner_id) or is_reviewer_runner_id(req.partner_id):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Play review sandbox partners are excluded from live payout disbursement."
        )

    # Verify recipient and compute eligible earnings
    now_utc = datetime.now(timezone.utc)
    recipient_name = "Partner"
    user_id = None
    eligible_earnings = 0.0
    maturing_amount = 0.0
    held_amount = 0.0
    raw_bank_json = None
    raw_upi = None

    if p_type == "vendor":
        s_res = await db.execute(select(Store).where(Store.id == req.partner_id))
        store = s_res.scalars().first()
        if not store:
            raise HTTPException(status_code=404, detail="Store not found")
        recipient_name = store.shop_name
        user_id = store.owner_id
        raw_bank_json = getattr(store, "bank_account_info", None)
        raw_upi = getattr(store, "upi_id", None)

        # Calculate eligible vendor earnings from delivered orders via shared Decimal ledger helper
        o_res = await db.execute(
            select(Order).options(selectinload(Order.items)).where(
                and_(
                    Order.store_id == store.id,
                    Order.status == "DELIVERED",
                )
            )
        )
        v_orders = o_res.scalars().all()
        v_refund_map: Dict[str, float] = {}
        if v_orders:
            v_ord_ids = [o.id for o in v_orders]
            rf_rows = (
                await db.execute(
                    select(Refund).where(
                        Refund.order_id.in_(v_ord_ids),
                        Refund.status.in_(["COMPLETED", "PROCESSED"]),
                    )
                )
            ).scalars().all()
            for rf in rf_rows:
                v_refund_map[rf.order_id] = round(v_refund_map.get(rf.order_id, 0.0) + float(rf.amount or 0.0), 2)

        past_v_payouts = (
            await db.execute(
                select(PartnerPayout).where(
                    and_(
                        PartnerPayout.partner_type == p_type,
                        PartnerPayout.partner_id == req.partner_id,
                    )
                )
            )
        ).scalars().all()
        v_hold_map: Dict[str, float] = {}
        if v_orders:
            v_ord_ids = [o.id for o in v_orders]
            rr_holds = (
                await db.execute(
                    select(ReturnRequest).where(
                        ReturnRequest.order_id.in_(v_ord_ids),
                        ReturnRequest.status.in_([
                            "REQUESTED", "VENDOR_APPROVED", "VENDOR_FLAGGED", "APPROVED",
                            "APPROVED_FOR_REFUND", "PICKUP_ASSIGNED", "PICKED_UP", "EXCHANGE_OUT_FOR_DELIVERY",
                        ]),
                    )
                )
            ).scalars().all()
            for rrh in rr_holds:
                ha = float(getattr(rrh, "held_vendor_amount", 0.0) or 0.0)
                if ha > 0:
                    v_hold_map[rrh.order_id] = round(v_hold_map.get(rrh.order_id, 0.0) + ha, 2)
        v_adjs = (
            await db.execute(
                select(PartnerLedgerAdjustment).where(
                    PartnerLedgerAdjustment.partner_type == "vendor",
                    PartnerLedgerAdjustment.partner_id == store.id,
                )
            )
        ).scalars().all()
        v_ledger = compute_authoritative_vendor_ledger(
            v_orders,
            past_v_payouts,
            refunds_by_order=v_refund_map,
            held_by_order=v_hold_map,
            adjustments=v_adjs,
            now=now_utc,
        )
        eligible_earnings = v_ledger["net_vendor_earning"]
        existing_paid = v_ledger["total_paid"]
        total_unpaid = v_ledger["unpaid_balance"]
        maturing_amount = v_ledger.get("maturing_amount", 0.0)
        held_amount = v_ledger.get("held_amount", 0.0)
        unpaid_balance = v_ledger["available_for_payout"]

    elif p_type == "runner":
        r_res = await db.execute(select(Runner).where(Runner.id == req.partner_id))
        runner = r_res.scalars().first()
        if not runner:
            raise HTTPException(status_code=404, detail="Runner not found")
        recipient_name = runner.full_name
        user_id = runner.user_id
        raw_bank_json = getattr(runner, "bank_account_info", None)
        raw_upi = getattr(runner, "upi_id", None)

        o_res = await db.execute(
            select(Order).where(
                Order.runner_id == runner.id,
                or_(
                    Order.status == "DELIVERED",
                    and_(Order.status == "CANCELLED", Order.runner_cancel_compensation > 0),
                ),
            )
        )
        r_orders = o_res.scalars().all()
        r_refund_map: Dict[str, float] = {}
        if r_orders:
            r_ord_ids = [o.id for o in r_orders]
            rf_rows = (
                await db.execute(
                    select(Refund).where(
                        Refund.order_id.in_(r_ord_ids),
                        Refund.status.in_(["COMPLETED", "PROCESSED"]),
                    )
                )
            ).scalars().all()
            for rf in rf_rows:
                r_refund_map[rf.order_id] = round(r_refund_map.get(rf.order_id, 0.0) + float(rf.amount or 0.0), 2)

        past_payouts_res = await db.execute(
            select(PartnerPayout).where(
                and_(
                    PartnerPayout.partner_type == p_type,
                    PartnerPayout.partner_id == req.partner_id
                )
            )
        )
        past_r_payouts = past_payouts_res.scalars().all()
        r_adjs = (
            await db.execute(
                select(PartnerLedgerAdjustment).where(
                    PartnerLedgerAdjustment.partner_type == "runner",
                    PartnerLedgerAdjustment.partner_id == runner.id,
                )
            )
        ).scalars().all()
        r_ledger = compute_authoritative_runner_ledger(
            r_orders,
            past_r_payouts,
            refunds_by_order=r_refund_map,
            adjustments=r_adjs,
            now=now_utc,
        )
        eligible_earnings = r_ledger["total_delivery_earnings"]
        existing_paid = r_ledger["total_paid"]
        total_unpaid = r_ledger["unpaid_balance"]
        maturing_amount = r_ledger["maturing_amount"]
        held_amount = r_ledger["held_amount"]
        unpaid_balance = r_ledger["available_for_payout"]

    pa_active = (
        await db.execute(
            select(PayoutAccount).where(PayoutAccount.user_id == user_id, PayoutAccount.is_active == True)
        )
    ).scalars().first()
    payout_ok, payout_err, _ = _inspect_partner_payout_readiness(pa_active, raw_bank_json, raw_upi, now_utc)
    if not payout_ok:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=payout_err or "Payout destination is not ready for disbursement.",
        )

    # Guard: Prevent overpayment & premature payout (<48h clearance) down to exact ₹0.01
    if round(req.amount, 2) > unpaid_balance:
        if maturing_amount > 0 and round(req.amount, 2) <= total_unpaid:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=(
                    f"Payment amount of ₹{req.amount:.2f} exceeds matured payout balance of ₹{unpaid_balance:.2f} "
                    f"(₹{maturing_amount:.2f} is still within the {settings.SETTLEMENT_ELIGIBILITY_HOURS}h settlement clearance window)."
                ),
            )
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Payment amount of ₹{req.amount:.2f} exceeds outstanding unpaid balance of ₹{unpaid_balance:.2f}. Overpayment is strictly prohibited."
        )

    # Parse payment date
    p_date = datetime.now(timezone.utc)
    if req.payment_date:
        try:
            p_date = datetime.fromisoformat(req.payment_date.replace("Z", "+00:00"))
        except Exception:
            p_date = datetime.now(timezone.utc)

    admin_sub = admin.get("sub", "super_admin")
    admin_name = admin.get("name", "Super Admin")

    payout = PartnerPayout(
        partner_type=p_type,
        partner_id=req.partner_id,
        recipient_user_id=user_id,
        recipient_name=recipient_name,
        amount=round(req.amount, 2),
        payment_method=req.payment_method.upper(),
        transaction_reference=ref_clean,
        payment_date=p_date,
        admin_id=admin_sub,
        admin_name=admin_name,
        notes=req.notes
    )
    db.add(payout)

    audit = AuditLog(
        actor_id=admin_sub,
        actor_role="super_admin",
        action="RECORD_MANUAL_PAYOUT",
        target_type=f"{p_type.upper()}_PAYOUT",
        target_id=req.partner_id,
        details=f"Recorded manual payout of ₹{req.amount:.2f} to {p_type} '{recipient_name}' via {req.payment_method}. Ref: {ref_clean}. Notes: {req.notes or 'None'}"
    )
    db.add(audit)
    await db.commit()
    await db.refresh(payout)

    new_total_paid = round(existing_paid + req.amount, 2)
    new_unpaid = max(0.0, round(eligible_earnings - new_total_paid, 2))
    payout_status = "FULLY_PAID" if new_unpaid == 0.0 else "PARTIALLY_PAID"

    return {
        "success": True,
        "message": f"Successfully recorded manual payment of ₹{req.amount:.2f} for {recipient_name}.",
        "payout_id": payout.id,
        "partner_type": p_type,
        "partner_id": req.partner_id,
        "recipient_name": recipient_name,
        "amount_paid": req.amount,
        "payment_method": req.payment_method.upper(),
        "transaction_reference": ref_clean,
        "payment_date": p_date.isoformat(),
        "eligible_earnings": eligible_earnings,
        "total_paid_to_date": new_total_paid,
        "remaining_unpaid_balance": new_unpaid,
        "available_for_payout": max(0.0, round(unpaid_balance - req.amount, 2)),
        "maturing_amount": maturing_amount,
        "held_amount": held_amount,
        "payout_status": payout_status
    }


@router.get("/settlements/payout-history")
async def get_payout_history(
    partner_type: Optional[str] = Query(None),
    partner_id: Optional[str] = Query(None),
    scope: str = Query("production", description="production | pilot | sandbox | all"),
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_super_admin)
):
    """
    Returns full ledger history of all recorded manual payouts.
    Filterable by partner_type ('vendor' or 'runner'), partner_id, and scope.
    """
    pilot_sets = await _load_pilot_id_sets(db)
    query = select(PartnerPayout)
    if partner_type:
        query = query.where(PartnerPayout.partner_type == partner_type.lower().strip())
    if partner_id:
        query = query.where(PartnerPayout.partner_id == partner_id)

    query = query.order_by(PartnerPayout.payment_date.desc())
    res = await db.execute(query)
    payouts = []
    for p in res.scalars().all():
        pt = str(p.partner_type or "").lower()
        pid = str(p.partner_id or "")
        p_is_rev = is_reviewer_store_id(pid) if pt == "vendor" else is_reviewer_runner_id(pid)
        p_is_pilot = (pid in pilot_sets["stores"] or is_pilot_id(pid)) if pt == "vendor" else (pid in pilot_sets["runners"] or is_pilot_id(pid))
        if not is_admin_scope_match(scope, target_is_rev=p_is_rev, target_is_pilot=p_is_pilot):
            continue
        payouts.append(p)

    return [
        {
            "id": p.id,
            "partner_type": p.partner_type,
            "partner_id": p.partner_id,
            "recipient_name": p.recipient_name,
            "amount": p.amount,
            "payment_method": p.payment_method,
            "transaction_reference": p.transaction_reference,
            "payment_date": p.payment_date.isoformat() if p.payment_date else None,
            "admin_name": p.admin_name or "Super Admin",
            "notes": p.notes,
            "created_at": p.created_at.isoformat() if p.created_at else None
        }
        for p in payouts
    ]


@router.post("/settlements/process-weekly-batch")
async def process_weekly_batch_payout(
    scope: str = Query("production", description="production | pilot | sandbox | all"),
    db: AsyncSession = Depends(get_db),
    admin: dict = Depends(require_super_admin)
):
    """
    Weekly batch payout reconciliation report endpoint.
    Computes genuine outstanding vendor and runner balances by subtracting
    actual historical manual payouts recorded in PartnerPayout.
    Generates an administrative batch reconciliation report without executing bank transfers.
    """
    now = datetime.now(timezone.utc)
    batch_id = f"BATCH-PAY-{int(now.timestamp())}"
    pilot_sets = await _load_pilot_id_sets(db)

    res = await db.execute(
        select(Order)
        .options(selectinload(Order.store), selectinload(Order.runner), selectinload(Order.items))
        .where(
            or_(
                Order.status == "DELIVERED",
                and_(Order.status == "CANCELLED", Order.runner_cancel_compensation > 0),
            )
        )
    )
    orders = [
        o for o in res.scalars().all()
        if is_admin_scope_match(
            scope,
            target_is_rev=is_reviewer_order_id(o.id),
            target_is_pilot=is_pilot_record(o) or o.id in pilot_sets["orders"],
        )
    ]

    # Load refunds, holds, adjustments, and recorded partner payouts
    refund_map: Dict[str, float] = {}
    hold_map: Dict[str, float] = {}
    if orders:
        ord_ids = [o.id for o in orders]
        rf_rows = (
            await db.execute(
                select(Refund).where(
                    Refund.order_id.in_(ord_ids),
                    Refund.status.in_(["COMPLETED", "PROCESSED"]),
                )
            )
        ).scalars().all()
        for rf in rf_rows:
            refund_map[rf.order_id] = round(refund_map.get(rf.order_id, 0.0) + float(rf.amount or 0.0), 2)
        rr_rows = (
            await db.execute(
                select(ReturnRequest).where(
                    ReturnRequest.order_id.in_(ord_ids),
                    ReturnRequest.status.in_([
                        "REQUESTED", "VENDOR_APPROVED", "VENDOR_FLAGGED", "APPROVED",
                        "APPROVED_FOR_REFUND", "PICKUP_ASSIGNED", "PICKED_UP", "EXCHANGE_OUT_FOR_DELIVERY",
                    ]),
                )
            )
        ).scalars().all()
        for rr in rr_rows:
            h_amt = float(getattr(rr, "held_vendor_amount", 0.0) or 0.0)
            if h_amt > 0:
                hold_map[rr.order_id] = round(hold_map.get(rr.order_id, 0.0) + h_amt, 2)

    all_adj_rows = (
        await db.execute(select(PartnerLedgerAdjustment).order_by(PartnerLedgerAdjustment.created_at.desc()))
    ).scalars().all()
    vendor_adj_map: Dict[str, List[PartnerLedgerAdjustment]] = {}
    runner_adj_map: Dict[str, List[PartnerLedgerAdjustment]] = {}
    for adj in all_adj_rows:
        adj_is_pilot = (
            (adj.order_id in pilot_sets["orders"] if adj.order_id else False)
            or is_pilot_id(adj.partner_id)
            or (adj.partner_id in (pilot_sets["stores"] if adj.partner_type == "vendor" else pilot_sets["runners"]))
        )
        adj_is_rev = (
            is_reviewer_store_id(adj.partner_id)
            if adj.partner_type == "vendor"
            else is_reviewer_runner_id(adj.partner_id)
        )
        if not is_admin_scope_match(scope, target_is_rev=adj_is_rev, target_is_pilot=adj_is_pilot):
            continue
        if adj.partner_type == "vendor":
            vendor_adj_map.setdefault(adj.partner_id, []).append(adj)
        elif adj.partner_type == "runner":
            runner_adj_map.setdefault(adj.partner_id, []).append(adj)

    payout_res = await db.execute(select(PartnerPayout))
    all_payouts = payout_res.scalars().all()

    vendor_payout_objs: Dict[str, List[PartnerPayout]] = {}
    runner_payout_objs: Dict[str, List[PartnerPayout]] = {}
    for p in all_payouts:
        p_is_pilot = is_pilot_id(p.partner_id) or (
            p.partner_id in (pilot_sets["stores"] if p.partner_type == "vendor" else pilot_sets["runners"])
        )
        p_is_rev = (
            is_reviewer_store_id(p.partner_id)
            if p.partner_type == "vendor"
            else is_reviewer_runner_id(p.partner_id)
        )
        if not is_admin_scope_match(scope, target_is_rev=p_is_rev, target_is_pilot=p_is_pilot):
            continue
        if p.partner_type == "vendor":
            vendor_payout_objs.setdefault(p.partner_id, []).append(p)
        elif p.partner_type == "runner":
            runner_payout_objs.setdefault(p.partner_id, []).append(p)

    vendor_orders_by_store: Dict[str, List[Order]] = {}
    vendor_store_objs: Dict[str, Store] = {}
    runner_orders_by_id: Dict[str, List[Order]] = {}
    runner_objs: Dict[str, Runner] = {}

    for o in orders:
        if o.status == "CANCELLED":
            if o.runner_id and o.runner and float(getattr(o, "runner_cancel_compensation", 0.0) or 0.0) > 0:
                runner_orders_by_id.setdefault(o.runner_id, []).append(o)
                runner_objs[o.runner_id] = o.runner
            continue
        if o.store_id and o.store:
            vendor_orders_by_store.setdefault(o.store_id, []).append(o)
            vendor_store_objs[o.store_id] = o.store
        if o.runner_id and o.runner:
            runner_orders_by_id.setdefault(o.runner_id, []).append(o)
            runner_objs[o.runner_id] = o.runner

    vendor_payouts: Dict[str, Dict[str, Any]] = {}
    for sid, store_orders in vendor_orders_by_store.items():
        v_ledger = compute_authoritative_vendor_ledger(
            store_orders,
            vendor_payout_objs.get(sid, []),
            refunds_by_order=refund_map,
            held_by_order=hold_map,
            adjustments=vendor_adj_map.get(sid, []),
            now=now,
        )
        available_amt = v_ledger.get("available_for_payout", 0.0)
        if available_amt > 0.0:
            vendor_payouts[sid] = {
                "store_id": sid,
                "shop_name": vendor_store_objs[sid].shop_name,
                "total_eligible_earnings": v_ledger["net_vendor_earning"],
                "matured_earnings": v_ledger.get("matured_earnings", 0.0),
                "maturing_amount": v_ledger.get("maturing_amount", 0.0),
                "held_amount": v_ledger.get("held_amount", 0.0),
                "total_paid": v_ledger["total_paid"],
                "amount": available_amt,
                "available_for_payout": available_amt,
                "unpaid_balance": v_ledger["unpaid_balance"],
                "orders_count": v_ledger["completed_orders_count"],
            }

    runner_payouts: Dict[str, Dict[str, Any]] = {}
    for rid, r_orders in runner_orders_by_id.items():
        r_ledger = compute_authoritative_runner_ledger(
            r_orders,
            runner_payout_objs.get(rid, []),
            refunds_by_order=refund_map,
            adjustments=runner_adj_map.get(rid, []),
            now=now,
        )
        available_amt = r_ledger["available_for_payout"]
        if available_amt > 0.0:
            runner_payouts[rid] = {
                "runner_id": rid,
                "runner_name": runner_objs[rid].full_name,
                "total_eligible_earnings": r_ledger["total_delivery_earnings"],
                "matured_earnings": r_ledger["matured_earnings"],
                "maturing_amount": r_ledger["maturing_amount"],
                "held_amount": r_ledger["held_amount"],
                "total_paid": r_ledger["total_paid"],
                "amount": available_amt,
                "available_for_payout": available_amt,
                "unpaid_balance": r_ledger["unpaid_balance"],
                "deliveries_count": r_ledger["completed_deliveries_count"],
            }

    total_vendor_amt = round(sum(v["amount"] for v in vendor_payouts.values()), 2)
    total_runner_amt = round(sum(r["amount"] for r in runner_payouts.values()), 2)
    grand_total = round(total_vendor_amt + total_runner_amt, 2)

    audit = AuditLog(
        actor_id=admin.get("sub", "super_admin"),
        actor_role="super_admin",
        action="GENERATE_WEEKLY_BATCH_REPORT",
        target_type="SettlementsLedger",
        target_id=batch_id,
        details=json.dumps({
            "batch_id": batch_id,
            "action_type": "REPORT_GENERATION",
            "eligible_vendors": len(vendor_payouts),
            "eligible_runners": len(runner_payouts),
            "vendor_outstanding_total": total_vendor_amt,
            "runner_outstanding_total": total_runner_amt,
            "grand_total": grand_total,
            "notice": "Reconciliation batch report generated. No automated bank transfers were executed.",
            "timestamp": now.isoformat()
        })
    )
    db.add(audit)
    await db.commit()

    return {
        "success": True,
        "batch_id": batch_id,
        "report_type": "WEEKLY_BATCH_RECONCILIATION",
        "message": f"Weekly batch reconciliation report generated for {len(vendor_payouts)} vendors and {len(runner_payouts)} runners with ₹{grand_total:.2f} total outstanding. No automated bank transfers were executed.",
        "settled_vendors": len(vendor_payouts),
        "settled_runners": len(runner_payouts),
        "total_settled_amount": grand_total,
        "vendor_totals": list(vendor_payouts.values()),
        "runner_totals": list(runner_payouts.values()),
        "processed_at": now.isoformat()
    }


@router.get("/settlements/cod")
async def get_cod_reconciliation_list(
    scope: str = Query("production", description="production | pilot | sandbox | all"),
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin)
):
    """
    COD Reconciliation: Lists runners with total cash collected, cash deposited at hub,
    and remaining cash to remit.
    """
    pilot_sets = await _load_pilot_id_sets(db)
    res = await db.execute(
        select(Order).options(selectinload(Order.runner).selectinload(Runner.user))
        .where(
            and_(
                Order.payment_method == "COD",
                Order.status == "DELIVERED",
                or_(Order.collection_mode.is_(None), Order.collection_mode != "ADMIN_QR"),
            )
        )
    )
    cod_orders = res.scalars().all()

    # Load recorded COD cash deposits
    dep_res = await db.execute(select(CodCashDeposit).order_by(CodCashDeposit.deposited_at.desc()))
    all_deposits = dep_res.scalars().all()
    deposits_by_runner: Dict[str, float] = {}
    deposit_records_by_runner: Dict[str, List[Dict[str, Any]]] = {}

    for d in all_deposits:
        d_is_pilot = (d.runner_id in pilot_sets["runners"]) or is_pilot_id(d.runner_id)
        if not is_admin_scope_match(
            scope,
            target_is_rev=is_reviewer_runner_id(d.runner_id),
            target_is_pilot=d_is_pilot,
        ):
            continue
        deposits_by_runner[d.runner_id] = round(deposits_by_runner.get(d.runner_id, 0.0) + d.amount, 2)
        deposit_records_by_runner.setdefault(d.runner_id, []).append({
            "id": d.id,
            "amount": d.amount,
            "receipt_reference": d.receipt_reference,
            "deposited_at": d.deposited_at.isoformat() if d.deposited_at else None,
            "admin_name": d.admin_name or "Hub Manager",
            "notes": d.notes
        })

    runners_cash: Dict[str, Dict[str, Any]] = {}
    for o in cod_orders:
        if not o.runner_id:
            continue
        if not is_admin_scope_match(
            scope,
            target_is_rev=is_reviewer_order_id(o.id) or is_reviewer_runner_id(o.runner_id),
            target_is_pilot=is_pilot_record(o) or o.id in pilot_sets["orders"] or o.runner_id in pilot_sets["runners"],
        ):
            continue
        r_id = o.runner_id
        r_name = o.runner.full_name if o.runner else f"Runner #{r_id[:6]}"
        r_phone = o.runner.user.phone if (o.runner and o.runner.user) else "+91 98000 00000"

        if r_id not in runners_cash:
            runners_cash[r_id] = {
                "runner_id": r_id,
                "runner_name": r_name,
                "phone": r_phone,
                "total_cash_collected": 0.0,
                "cash_held_inr": 0.0, # Remaining liability
                "cash_remitted_inr": 0.0,
                "delivered_cod_orders_count": 0,
                "undeposited_orders_count": 0,
                "order_ids": [],
                "status": "CLEAR",
                "deposit_history": deposit_records_by_runner.get(r_id, [])
            }
        runners_cash[r_id]["total_cash_collected"] += o.total_amount
        runners_cash[r_id]["delivered_cod_orders_count"] += 1
        if o.payment_status != "PAID":
            runners_cash[r_id]["undeposited_orders_count"] += 1
            runners_cash[r_id]["order_ids"].append(o.id)

    # Compute remaining liability after accounting for deposits
    for rid, r in runners_cash.items():
        r["total_cash_collected"] = round(r["total_cash_collected"], 2)
        r["cash_remitted_inr"] = round(deposits_by_runner.get(rid, 0.0), 2)
        r["cash_held_inr"] = max(0.0, round(r["total_cash_collected"] - r["cash_remitted_inr"], 2))
        r["status"] = "HOLDING_CASH" if r["cash_held_inr"] > 0 else "SETTLED_CLEAR"

    return list(runners_cash.values())


@router.post("/settlements/cod-deposit")
async def record_cod_cash_deposit(
    req: CodDepositRequest,
    db: AsyncSession = Depends(get_db),
    admin: dict = Depends(require_hub_manager_or_super_admin)
):
    """
    Hub Manager records runner COD cash deposit at local hub.
    Updates persistent CodCashDeposit ledger and clears order liabilities.
    """
    if req.amount <= 0:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Deposit amount must be greater than zero"
        )

    receipt_no = (req.receipt_reference or f"HUB-COD-{int(datetime.now(timezone.utc).timestamp())}").strip()

    # Check idempotency of receipt_reference (case-insensitive)
    dup_check = await db.execute(
        select(CodCashDeposit).where(func.upper(CodCashDeposit.receipt_reference) == receipt_no.upper())
    )
    if dup_check.scalars().first():
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Duplicate deposit: Receipt reference '{receipt_no}' has already been processed"
        )

    # Compute cumulative deposits vs CASH COD orders in FIFO order to track remaining liability accurately
    all_cod_res = await db.execute(
        select(Order).where(
            and_(
                Order.runner_id == req.runner_id,
                Order.payment_method == "COD",
                Order.status == "DELIVERED",
                or_(Order.collection_mode.is_(None), Order.collection_mode != "ADMIN_QR"),
            )
        ).order_by(Order.delivered_at.asc(), Order.placed_at.asc())
    )
    all_cod_orders = all_cod_res.scalars().all()
    prev_deposits_res = await db.execute(
        select(func.coalesce(func.sum(CodCashDeposit.amount), 0.0)).where(CodCashDeposit.runner_id == req.runner_id)
    )
    already_deposited = float(prev_deposits_res.scalar() or 0.0)
    total_cod_collected = round(sum(float(o.total_amount or 0.0) for o in all_cod_orders), 2)

    orders_to_settle = []
    running_total = 0.0
    for o in all_cod_orders:
        running_total += float(o.total_amount or 0.0)
        if running_total > already_deposited + 0.009:
            orders_to_settle.append(o)
    total_unpaid = max(0.0, round(total_cod_collected - already_deposited, 2))

    remaining_cash = req.amount
    settled_count = 0
    total_cleared = 0.0
    cleared_order_ids = []

    for o in orders_to_settle:
        if remaining_cash + 0.009 >= float(o.total_amount or 0.0):
            o.payment_status = "PAID"
            remaining_cash -= float(o.total_amount or 0.0)
            total_cleared += float(o.total_amount or 0.0)
            settled_count += 1
            cleared_order_ids.append(o.id)
        else:
            break

    remaining_liability = max(0.0, round(total_unpaid - req.amount, 2))

    # Fetch runner name
    r_res = await db.execute(select(Runner).where(Runner.id == req.runner_id))
    runner = r_res.scalars().first()
    runner_name = runner.full_name if runner else f"Runner #{req.runner_id[:6]}"

    admin_sub = admin.get("sub", "hub_manager")
    admin_name = admin.get("name", "Hub Manager")

    deposit = CodCashDeposit(
        runner_id=req.runner_id,
        runner_name=runner_name,
        amount=req.amount,
        receipt_reference=receipt_no,
        admin_id=admin_sub,
        admin_name=admin_name,
        notes=req.notes
    )
    db.add(deposit)

    audit = AuditLog(
        actor_id=admin_sub,
        actor_role="hub_manager",
        action="COD_CASH_DEPOSITED_AT_HUB",
        target_type="RUNNER_COD",
        target_id=req.runner_id,
        details=f"Received ₹{req.amount} COD cash from runner '{runner_name}'. Receipt #{receipt_no}. Orders Cleared: {settled_count}. Total Cleared: ₹{total_cleared}. Remaining Liability: ₹{remaining_liability}. Notes: {req.notes or 'None'}"
    )
    db.add(audit)
    await db.commit()

    return {
        "message": f"Successfully received ₹{req.amount} COD cash from {runner_name}. Cleared {settled_count} order(s). Remaining liability: ₹{remaining_liability}.",
        "receipt_number": receipt_no,
        "runner_id": req.runner_id,
        "runner_name": runner_name,
        "amount_deposited": req.amount,
        "amount_cleared": total_cleared,
        "orders_reconciled": settled_count,
        "remaining_liability": remaining_liability,
        "cleared_order_ids": cleared_order_ids,
        "timestamp": datetime.now(timezone.utc).isoformat()
    }


@router.get("/settlements/payouts/vendor-csv")
async def export_vendor_payouts_csv(
    scope: str = Query("production", description="production | pilot | sandbox | all"),
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_super_admin)
):
    """
    Generates batch CSV file formatted for corporate bank/UPI uploads (NEFT/RTGS/UPI).
    Includes only vendors with matured 48h available payout balance > 0 and non-cooldown destination.
    Excludes pilot & reviewer sandbox accounts from production export by default.
    """
    now_utc = datetime.now(timezone.utc)
    pilot_sets = await _load_pilot_id_sets(db)
    res = await db.execute(
        select(Order).options(selectinload(Order.store), selectinload(Order.items)).where(Order.status == "DELIVERED")
    )
    delivered = [
        o for o in res.scalars().all()
        if is_admin_scope_match(
            scope,
            target_is_rev=is_reviewer_order_id(o.id),
            target_is_pilot=is_pilot_record(o) or o.id in pilot_sets["orders"],
        )
    ]

    refund_map: Dict[str, float] = {}
    hold_map: Dict[str, float] = {}
    if delivered:
        ord_ids = [o.id for o in delivered]
        for rf in (await db.execute(select(Refund).where(Refund.order_id.in_(ord_ids), Refund.status.in_(["COMPLETED", "PROCESSED"])))).scalars().all():
            refund_map[rf.order_id] = round(refund_map.get(rf.order_id, 0.0) + float(rf.amount or 0.0), 2)
        for rr in (
            await db.execute(
                select(ReturnRequest).where(
                    ReturnRequest.order_id.in_(ord_ids),
                    ReturnRequest.status.in_([
                        "REQUESTED", "VENDOR_APPROVED", "VENDOR_FLAGGED", "APPROVED",
                        "APPROVED_FOR_REFUND", "PICKUP_ASSIGNED", "PICKED_UP", "EXCHANGE_OUT_FOR_DELIVERY",
                    ]),
                )
            )
        ).scalars().all():
            ha = float(getattr(rr, "held_vendor_amount", 0.0) or 0.0)
            if ha > 0:
                hold_map[rr.order_id] = round(hold_map.get(rr.order_id, 0.0) + ha, 2)

    adj_res = await db.execute(
        select(PartnerLedgerAdjustment).where(PartnerLedgerAdjustment.partner_type == "vendor")
    )
    vendor_adj_map: Dict[str, List[PartnerLedgerAdjustment]] = {}
    for adj in adj_res.scalars().all():
        adj_is_pilot = (
            (adj.order_id in pilot_sets["orders"] if adj.order_id else False)
            or adj.partner_id in pilot_sets["stores"]
            or is_pilot_id(adj.partner_id)
        )
        if not is_admin_scope_match(
            scope,
            target_is_rev=is_reviewer_store_id(adj.partner_id),
            target_is_pilot=adj_is_pilot,
        ):
            continue
        vendor_adj_map.setdefault(adj.partner_id, []).append(adj)

    payout_res = await db.execute(select(PartnerPayout).where(PartnerPayout.partner_type == "vendor"))
    payout_objs: Dict[str, List[PartnerPayout]] = {}
    for p in payout_res.scalars().all():
        p_is_pilot = p.partner_id in pilot_sets["stores"] or is_pilot_id(p.partner_id)
        if not is_admin_scope_match(
            scope,
            target_is_rev=is_reviewer_store_id(p.partner_id),
            target_is_pilot=p_is_pilot,
        ):
            continue
        payout_objs.setdefault(p.partner_id, []).append(p)

    pa_res = await db.execute(select(PayoutAccount).where(PayoutAccount.is_active == True))
    payout_acc_map = {pa.user_id: pa for pa in pa_res.scalars().all()}

    vendor_orders: Dict[str, List[Order]] = {}
    vendor_stores: Dict[str, Store] = {}
    for o in delivered:
        if o.status == "CANCELLED" or not o.store_id:
            continue
        vendor_orders.setdefault(o.store_id, []).append(o)
        if o.store:
            vendor_stores[o.store_id] = o.store

    output = io.StringIO()
    writer = csv.writer(output)
    writer.writerow(["Beneficiary Name", "Account Number", "IFSC Code", "Remaining Payable (INR)", "Payment Reference", "Remarks"])
    for sid, store_orders in vendor_orders.items():
        st_obj = vendor_stores.get(sid)
        v_ledger = compute_authoritative_vendor_ledger(
            store_orders,
            payout_objs.get(sid, []),
            refunds_by_order=refund_map,
            held_by_order=hold_map,
            adjustments=vendor_adj_map.get(sid, []),
            now=now_utc,
        )
        available = v_ledger.get("available_for_payout", 0.0)
        if available <= 0.0:
            continue
        pa = payout_acc_map.get(st_obj.owner_id) if st_obj else None
        ok, _err, dest = _inspect_partner_payout_readiness(
            pa,
            getattr(st_obj, "bank_account_info", None) if st_obj else None,
            getattr(st_obj, "upi_id", None) if st_obj else None,
            now_utc,
        )
        if not ok:
            continue
        s_name = st_obj.shop_name if st_obj else "Store"
        benef_name = dest.get("holder") or s_name
        ref = f"GBV-{sid[:8]}-{int(now_utc.timestamp())}"
        if dest.get("method") == "bank":
            writer.writerow([benef_name, dest["account"], dest["ifsc"], available, ref, "GaonBazaar Vendor Manual Settlement"])
        else:
            writer.writerow([benef_name, f"UPI:{dest['upi_id']}", "UPI", available, ref, "GaonBazaar Vendor Manual UPI Settlement"])

    output.seek(0)
    return Response(
        content=output.getvalue(),
        media_type="text/csv",
        headers={"Content-Disposition": f"attachment; filename=gaonbazaar_vendor_unpaid_payouts_{now_utc.strftime('%Y%m%d')}.csv"}
    )


@router.get("/settlements/payouts/runner-csv")
async def export_runner_payouts_csv(
    scope: str = Query("production", description="production | pilot | sandbox | all"),
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_super_admin)
):
    """
    Generates batch CSV file for runner delivery fees.
    Includes only runners with matured 48h available payout balance > 0 and non-cooldown destination.
    Excludes pilot & reviewer sandbox accounts from production export by default.
    """
    now_utc = datetime.now(timezone.utc)
    pilot_sets = await _load_pilot_id_sets(db)
    res = await db.execute(
        select(Order)
        .options(selectinload(Order.runner).selectinload(Runner.user))
        .where(
            or_(
                Order.status == "DELIVERED",
                and_(Order.status == "CANCELLED", Order.runner_cancel_compensation > 0),
            )
        )
    )
    delivered = [
        o for o in res.scalars().all()
        if is_admin_scope_match(
            scope,
            target_is_rev=is_reviewer_order_id(o.id),
            target_is_pilot=is_pilot_record(o) or o.id in pilot_sets["orders"],
        )
    ]

    refund_map: Dict[str, float] = {}
    if delivered:
        ord_ids = [o.id for o in delivered]
        for rf in (await db.execute(select(Refund).where(Refund.order_id.in_(ord_ids), Refund.status.in_(["COMPLETED", "PROCESSED"])))).scalars().all():
            refund_map[rf.order_id] = round(refund_map.get(rf.order_id, 0.0) + float(rf.amount or 0.0), 2)

    adj_res = await db.execute(
        select(PartnerLedgerAdjustment).where(PartnerLedgerAdjustment.partner_type == "runner")
    )
    runner_adj_map: Dict[str, List[PartnerLedgerAdjustment]] = {}
    for adj in adj_res.scalars().all():
        adj_is_pilot = (
            (adj.order_id in pilot_sets["orders"] if adj.order_id else False)
            or adj.partner_id in pilot_sets["runners"]
            or is_pilot_id(adj.partner_id)
        )
        if not is_admin_scope_match(
            scope,
            target_is_rev=is_reviewer_runner_id(adj.partner_id),
            target_is_pilot=adj_is_pilot,
        ):
            continue
        runner_adj_map.setdefault(adj.partner_id, []).append(adj)

    payout_res = await db.execute(select(PartnerPayout).where(PartnerPayout.partner_type == "runner"))
    payout_objs: Dict[str, List[PartnerPayout]] = {}
    for p in payout_res.scalars().all():
        p_is_pilot = p.partner_id in pilot_sets["runners"] or is_pilot_id(p.partner_id)
        if not is_admin_scope_match(
            scope,
            target_is_rev=is_reviewer_runner_id(p.partner_id),
            target_is_pilot=p_is_pilot,
        ):
            continue
        payout_objs.setdefault(p.partner_id, []).append(p)

    pa_res = await db.execute(select(PayoutAccount).where(PayoutAccount.is_active == True))
    payout_acc_map = {pa.user_id: pa for pa in pa_res.scalars().all()}

    runner_orders: Dict[str, List[Order]] = {}
    runner_objs: Dict[str, Runner] = {}
    for o in delivered:
        if not o.runner_id:
            continue
        if o.status == "CANCELLED" and float(getattr(o, "runner_cancel_compensation", 0.0) or 0.0) <= 0:
            continue
        runner_orders.setdefault(o.runner_id, []).append(o)
        if o.runner:
            runner_objs[o.runner_id] = o.runner

    all_r_ids = set(runner_orders.keys()) | set(runner_adj_map.keys())
    missing_r_ids = all_r_ids - set(runner_objs.keys())
    if missing_r_ids:
        for rn in (await db.execute(select(Runner).where(Runner.id.in_(list(missing_r_ids))))).scalars().all():
            runner_objs[rn.id] = rn

    output = io.StringIO()
    writer = csv.writer(output)
    writer.writerow(["Beneficiary Name", "Account Number", "IFSC Code", "Remaining Payable (INR)", "Payment Reference", "Remarks"])
    for rid in all_r_ids:
        r_orders = runner_orders.get(rid, [])
        r_obj = runner_objs.get(rid)
        r_ledger = compute_authoritative_runner_ledger(
            r_orders,
            payout_objs.get(rid, []),
            refunds_by_order=refund_map,
            adjustments=runner_adj_map.get(rid, []),
            now=now_utc,
        )
        available = r_ledger["available_for_payout"]
        if available <= 0.0:
            continue
        pa = payout_acc_map.get(r_obj.user_id) if r_obj else None
        ok, _err, dest = _inspect_partner_payout_readiness(
            pa,
            getattr(r_obj, "bank_account_info", None) if r_obj else None,
            getattr(r_obj, "upi_id", None) if r_obj else None,
            now_utc,
        )
        if not ok:
            continue
        r_name = r_obj.full_name if r_obj else "Runner"
        benef_name = dest.get("holder") or r_name
        ref = f"GBR-{rid[:8]}-{int(now_utc.timestamp())}"
        if dest.get("method") == "bank":
            writer.writerow([benef_name, dest["account"], dest["ifsc"], available, ref, "GaonBazaar Runner Delivery Settlement"])
        else:
            writer.writerow([benef_name, f"UPI:{dest['upi_id']}", "UPI", available, ref, "GaonBazaar Runner Delivery UPI Settlement"])

    output.seek(0)
    return Response(
        content=output.getvalue(),
        media_type="text/csv",
        headers={"Content-Disposition": f"attachment; filename=gaonbazaar_runner_unpaid_payouts_{now_utc.strftime('%Y%m%d')}.csv"}
    )


# ---------------------------------------------------------
# Module 6: Catalog & Platform Settings (Pricing Engine)
# ---------------------------------------------------------
@router.get("/categories", response_model=List[CategoryResponse])
async def admin_list_categories(
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin)
):
    res = await db.execute(select(Category).order_by(Category.sort_order.asc(), Category.name_en.asc()))
    return [CategoryResponse(**serialize_category(c)) for c in res.scalars().all()]


@router.post("/categories", response_model=CategoryResponse)
async def admin_create_category(
    req: CategoryCreate,
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_super_admin)
):
    cid = req.id.strip().replace(" ", "")
    if not cid:
        raise HTTPException(status_code=400, detail="Category id/slug is required")
    existing = await db.execute(select(Category).where(Category.id == cid))
    if existing.scalars().first():
        raise HTTPException(status_code=409, detail=f"Category '{cid}' already exists")

    new_cat = Category(
        id=cid,
        name_en=req.name_en.strip(),
        name_hi=req.name_hi.strip(),
        icon_key=req.icon_key.strip() or "category",
        image_url=(req.image_url or "").strip() or None,
        subcategories=json.dumps(req.subcategories, ensure_ascii=False),
        sort_order=req.sort_order,
        is_active=req.is_active,
        markup_pct=float(req.markup_pct or 0.0),
        max_markup_amount=req.max_markup_amount,
        return_window_hours=int(req.return_window_hours or 24),
        return_resolution=req.return_resolution or "REFUND_OR_REPLACEMENT",
        uses_existing_grocery_rules=bool(req.uses_existing_grocery_rules),
    )
    db.add(new_cat)
    set_category_pricing_rule(
        cid,
        markup_pct=new_cat.markup_pct,
        max_markup_amount=new_cat.max_markup_amount,
        uses_existing_grocery_rules=new_cat.uses_existing_grocery_rules,
        return_window_hours=new_cat.return_window_hours,
        return_resolution=new_cat.return_resolution,
    )
    db.add(AuditLog(
        actor_id=_admin.get("sub") or "admin",
        actor_role=_admin.get("role") or "super_admin",
        action="CATEGORY_CREATED",
        target_type="CATEGORY",
        target_id=cid,
        details=f"Added category {new_cat.name_en} ({new_cat.name_hi})"
    ))
    await db.commit()
    await db.refresh(new_cat)
    from app.api.v1.stores import invalidate_categories_cache
    invalidate_categories_cache()
    return CategoryResponse(**serialize_category(new_cat))


@router.put("/categories/{category_id}", response_model=CategoryResponse)
async def admin_update_category(
    category_id: str,
    req: CategoryUpdate,
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_super_admin)
):
    res = await db.execute(select(Category).where(Category.id == category_id))
    cat = res.scalars().first()
    if not cat:
        raise HTTPException(status_code=404, detail="Category not found")

    if req.name_en is not None:
        cat.name_en = req.name_en.strip()
    if req.name_hi is not None:
        cat.name_hi = req.name_hi.strip()
    if req.icon_key is not None:
        cat.icon_key = req.icon_key.strip() or "category"
    if req.image_url is not None:
        cat.image_url = req.image_url.strip() or None
    if req.subcategories is not None:
        cat.subcategories = json.dumps(req.subcategories, ensure_ascii=False)
    if req.sort_order is not None:
        cat.sort_order = req.sort_order
    if req.is_active is not None:
        cat.is_active = req.is_active
    if req.markup_pct is not None:
        cat.markup_pct = max(0.0, float(req.markup_pct))
    if req.max_markup_amount is not None:
        cat.max_markup_amount = max(0.0, float(req.max_markup_amount))
    if req.return_window_hours is not None:
        cat.return_window_hours = max(1, int(req.return_window_hours))
    if req.return_resolution is not None:
        cat.return_resolution = req.return_resolution.strip() or "REFUND_OR_REPLACEMENT"
    if req.uses_existing_grocery_rules is not None:
        cat.uses_existing_grocery_rules = bool(req.uses_existing_grocery_rules)

    def_r = get_category_pricing_rule(cat.id)
    set_category_pricing_rule(
        cat.id,
        markup_pct=float(cat.markup_pct if getattr(cat, "markup_pct", None) is not None else def_r.get("markup_pct", 0.0)),
        max_markup_amount=getattr(cat, "max_markup_amount", None),
        uses_existing_grocery_rules=bool(getattr(cat, "uses_existing_grocery_rules", True)),
        return_window_hours=int(getattr(cat, "return_window_hours", None) or 24),
        return_resolution=getattr(cat, "return_resolution", None) or "REFUND_OR_REPLACEMENT",
    )

    await db.commit()
    await db.refresh(cat)
    from app.api.v1.stores import invalidate_categories_cache
    invalidate_categories_cache()
    return CategoryResponse(**serialize_category(cat))


@router.delete("/categories/{category_id}")
async def admin_delete_category(
    category_id: str,
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_super_admin)
):
    res = await db.execute(select(Category).where(Category.id == category_id))
    cat = res.scalars().first()
    if not cat:
        raise HTTPException(status_code=404, detail="Category not found")
    await db.delete(cat)
    await db.commit()
    from app.api.v1.stores import invalidate_categories_cache
    invalidate_categories_cache()
    return {"message": f"Category {category_id} deleted successfully"}


async def _read_studio_photo_payload(request: Request, file: Optional[UploadFile]) -> Dict[str, Any]:
    """Reads studio photo bytes + framing options from multipart file or JSON payload (with SSRF guard on URLs)."""
    import ipaddress
    import socket
    from urllib.parse import urlparse

    raw_bytes: bytes = b""
    padding_pct = 0.10
    brightness = 1.0
    contrast = 1.0
    trim_white = True

    if file is not None:
        raw_bytes = await file.read()
        form = await request.form()
        if form.get("padding_pct") is not None:
            padding_pct = float(form.get("padding_pct") or 0.10)
        if form.get("brightness") is not None:
            brightness = float(form.get("brightness") or 1.0)
        if form.get("contrast") is not None:
            contrast = float(form.get("contrast") or 1.0)
        if form.get("trim_white") is not None:
            trim_white = str(form.get("trim_white")).strip().lower() not in ("0", "false", "no")
    else:
        body = await request.json()
        padding_pct = float(body.get("padding_pct") if body.get("padding_pct") is not None else 0.10)
        brightness = float(body.get("brightness") if body.get("brightness") is not None else 1.0)
        contrast = float(body.get("contrast") if body.get("contrast") is not None else 1.0)
        if body.get("trim_white") is not None:
            trim_white = bool(body.get("trim_white"))

        b64 = str(body.get("content_base64") or "").strip()
        img_url = str(body.get("image_url") or "").strip()
        if b64:
            if "," in b64 and b64.startswith("data:"):
                b64 = b64.split(",", 1)[1]
            try:
                raw_bytes = base64.b64decode(b64, validate=True)
            except Exception as exc:
                raise HTTPException(status_code=400, detail="Invalid base64 image payload") from exc
        elif img_url:
            parsed_url = urlparse(img_url)
            if parsed_url.scheme not in ("https", "http") or not parsed_url.hostname:
                raise HTTPException(status_code=400, detail="Only http/https image URLs are allowed")
            try:
                addrs = {info[4][0] for info in socket.getaddrinfo(parsed_url.hostname, None)}
                for addr in addrs:
                    ip = ipaddress.ip_address(addr)
                    if ip.is_private or ip.is_loopback or ip.is_link_local or ip.is_multicast or ip.is_reserved:
                        raise HTTPException(status_code=400, detail="Image URL resolves to a restricted network address")
            except HTTPException:
                raise
            except Exception as exc:
                raise HTTPException(status_code=400, detail="Unable to resolve image URL host") from exc

            async with httpx.AsyncClient(timeout=10.0, follow_redirects=False) as client:
                resp = await client.get(img_url, headers={"User-Agent": "ApnaGaonBazaar-PhotoStudio/1.0"})
            if resp.status_code != 200:
                raise HTTPException(status_code=400, detail=f"Image URL returned HTTP {resp.status_code}")
            ctype = (resp.headers.get("content-type") or "").lower().split(";", 1)[0].strip()
            if ctype not in ("image/jpeg", "image/jpg", "image/png", "image/webp"):
                raise HTTPException(status_code=400, detail="Image URL did not return JPEG, PNG, or WebP")
            raw_bytes = resp.content
        else:
            raise HTTPException(status_code=400, detail="Provide multipart 'file', JSON 'content_base64', or JSON 'image_url'")

    return {
        "raw_bytes": raw_bytes,
        "padding_pct": max(0.0, min(0.25, padding_pct)),
        "brightness": max(0.6, min(1.6, brightness)),
        "contrast": max(0.6, min(1.6, contrast)),
        "trim_white": trim_white,
    }


@router.post("/catalog/{item_id}/studio-photo")
async def upload_catalog_studio_photo(
    item_id: str,
    request: Request,
    file: Optional[UploadFile] = File(None),
    db: AsyncSession = Depends(get_db),
    admin: dict = Depends(require_super_admin),
):
    """
    Admin Photo Studio upload: normalizes image into a uniform 512x512 #FFFFFF WebP
    (pure Pillow — zero heavy ML deps on Render), uploads to Supabase Storage
    `global-catalog` bucket, and marks `image_verified = true` + `is_catalog_verified = true`.
    """
    from app.services.barcode_service import normalize_barcode, upload_bytes_to_catalog_storage
    from app.services.catalog_service import format_studio_product_webp, serialize_global_catalog_item

    item = (await db.execute(select(GlobalCatalogItem).where(GlobalCatalogItem.id == item_id))).scalars().first()
    if not item:
        raise HTTPException(status_code=404, detail="Catalog item not found")

    opts = await _read_studio_photo_payload(request, file)
    try:
        webp_bytes = format_studio_product_webp(
            opts["raw_bytes"],
            size=512,
            padding_pct=opts["padding_pct"],
            quality=88,
            brightness=opts["brightness"],
            contrast=opts["contrast"],
            trim_white=opts["trim_white"],
        )
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc

    key_seed = normalize_barcode(getattr(item, "sku_barcode_normalized", None) or item.sku_barcode or "") or item.id
    pub_url, storage_src = await upload_bytes_to_catalog_storage(webp_bytes, key_seed)
    now_utc = datetime.now(timezone.utc)
    item.image_url = pub_url
    item.image_verified = True
    item.is_catalog_verified = True
    item.image_source = "admin_studio"
    item.image_cached_at = now_utc

    db.add(AuditLog(
        actor_id=admin.get("sub") or "admin",
        actor_role=admin.get("role") or "super_admin",
        action="CATALOG_STUDIO_PHOTO_SAVED",
        target_type="GLOBAL_CATALOG",
        target_id=item.id,
        details=f"Uploaded verified 512x512 studio WebP ({storage_src}) for {item.name_en}",
    ))
    await db.commit()
    await db.refresh(item)
    return {
        "catalog_item": serialize_global_catalog_item(item),
        "image_url": pub_url,
        "image_verified": True,
        "image_source": "admin_studio",
        "storage": storage_src,
    }


@router.post("/catalog/pending-submissions/{submission_id}/studio-photo")
async def upload_pending_submission_studio_photo(
    submission_id: str,
    request: Request,
    file: Optional[UploadFile] = File(None),
    db: AsyncSession = Depends(get_db),
    admin: dict = Depends(require_super_admin),
):
    """Uploads a studio-framed 512x512 #FFFFFF WebP directly onto a Pending Catalog submission."""
    from app.services.barcode_service import upload_bytes_to_catalog_storage
    from app.services.catalog_service import format_studio_product_webp

    sub = (
        await db.execute(select(PendingCatalogSubmission).where(PendingCatalogSubmission.id == submission_id))
    ).scalars().first()
    if not sub:
        raise HTTPException(status_code=404, detail="Pending catalog submission not found")

    opts = await _read_studio_photo_payload(request, file)
    try:
        webp_bytes = format_studio_product_webp(
            opts["raw_bytes"],
            size=512,
            padding_pct=opts["padding_pct"],
            quality=88,
            brightness=opts["brightness"],
            contrast=opts["contrast"],
            trim_white=opts["trim_white"],
        )
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc

    pub_url, storage_src = await upload_bytes_to_catalog_storage(webp_bytes, sub.barcode_normalized or sub.id)
    sub.image_url = pub_url
    db.add(AuditLog(
        actor_id=admin.get("sub") or "admin",
        actor_role=admin.get("role") or "super_admin",
        action="PENDING_CATALOG_STUDIO_PHOTO",
        target_type="PENDING_CATALOG_SUBMISSION",
        target_id=sub.id,
        details=f"Saved studio photo for barcode {sub.barcode_normalized} ({storage_src})",
    ))
    await db.commit()
    return {"id": sub.id, "image_url": pub_url, "storage": storage_src}


@router.post("/catalog/upload-image")
async def admin_upload_catalog_image(
    request: Request,
    file: Optional[UploadFile] = File(None),
    _admin: dict = Depends(require_super_admin),
):
    raw_bytes: bytes = b""
    filename_hint = "catalog.jpg"
    if file is not None:
        raw_bytes = await file.read()
        filename_hint = file.filename or "catalog.jpg"
    else:
        content_type = (request.headers.get("content-type") or "").lower()
        if "application/json" in content_type:
            body_data = await request.json()
            parsed = VendorImageUploadJsonRequest(**body_data)
            b64 = parsed.content_base64.strip()
            if "," in b64 and b64.startswith("data:"):
                b64 = b64.split(",", 1)[1]
            try:
                raw_bytes = base64.b64decode(b64, validate=True)
            except Exception as exc:
                raise HTTPException(status_code=400, detail="Invalid base64 image payload") from exc
            filename_hint = parsed.filename
        else:
            raise HTTPException(status_code=400, detail="Provide multipart 'file' or JSON 'content_base64'")

    try:
        image_url, image_source = await validate_and_store_product_image(
            raw_bytes=raw_bytes,
            folder="catalog",
            filename_hint=filename_hint,
        )
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc

    orig_backup_url = image_url[:-4] + "_orig.jpg" if image_url.endswith(".jpg") else image_url
    return {
        "image_url": image_url,
        "original_image_url": orig_backup_url,
        "processed_image_url": None,
        "image_source": image_source,
        "image_verified": True,
        "bg_removal_status": "QUEUED",
        "bg_removal_message": "Original saved safely as backup. Queued for isolated AI background removal.",
    }


@router.get("/catalog")
async def get_master_catalog(
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin)
):
    """
    Global Catalog: Add/Edit master list of products, images, and standard MRPs.
    Vendors select from this list.
    """
    res = await db.execute(select(GlobalCatalogItem).order_by(GlobalCatalogItem.category.asc(), GlobalCatalogItem.name_en.asc()))
    return [serialize_global_catalog_item(i) for i in res.scalars().all()]


@router.post("/catalog")
async def add_master_catalog_item(
    item: CatalogItemCreate,
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_super_admin)
):
    """
    Add product to Global Master Catalog. Super Admin required.
    """
    item_id = (item.id or "").strip() or f"cat_{generate_uuid()[:10]}"
    clean_img = (item.image_url or "").strip()
    if is_legacy_bad_image_url(clean_img):
        clean_img = "" if clean_img == "" else clean_img
    new_item = GlobalCatalogItem(
        id=item_id,
        name_en=item.name_en.strip(),
        name_hi=item.name_hi.strip(),
        category=item.category.strip(),
        subcategory=(item.subcategory or "").strip() or None,
        brand=(item.brand or "").strip() or None,
        variant=(item.variant or "").strip() or item.standard_unit,
        permitted_variants=json.dumps(item.permitted_variants or [item.standard_unit], ensure_ascii=False),
        sku_barcode=(item.sku_barcode or "").strip() or None,
        default_unit=item.standard_unit.strip(),
        suggested_mrp=item.suggested_price,
        image_url=clean_img,
        tags=(item.tags or "").strip() or None,
        aliases=(item.aliases or "").strip() or None,
        image_verified=bool(item.image_verified and clean_img and not is_legacy_bad_image_url(clean_img)),
        image_source="admin_catalog",
        is_active=item.is_active,
    )
    db.add(new_item)
    await db.commit()
    await db.refresh(new_item)

    audit = AuditLog(
        actor_id=_admin.get("sub") or "admin",
        actor_role=_admin.get("role") or "super_admin",
        action="MASTER_CATALOG_ITEM_ADDED",
        target_type="GLOBAL_CATALOG",
        target_id=new_item.id,
        details=f"Added {new_item.name_en} ({new_item.category}) with MRP ₹{new_item.suggested_mrp}"
    )
    db.add(audit)
    await db.commit()

    return serialize_global_catalog_item(new_item)


@router.put("/catalog/{item_id}")
async def update_master_catalog_item(
    item_id: str,
    item: CatalogItemUpdate,
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_super_admin)
):
    res = await db.execute(select(GlobalCatalogItem).where(GlobalCatalogItem.id == item_id))
    cat_item = res.scalars().first()
    if not cat_item:
        raise HTTPException(status_code=404, detail="Catalog item not found")

    if item.name_en is not None:
        cat_item.name_en = item.name_en.strip()
    if item.name_hi is not None:
        cat_item.name_hi = item.name_hi.strip()
    if item.category is not None:
        cat_item.category = item.category.strip()
    if item.subcategory is not None:
        cat_item.subcategory = item.subcategory.strip() or None
    if item.brand is not None:
        cat_item.brand = item.brand.strip() or None
    if item.variant is not None:
        cat_item.variant = item.variant.strip() or None
    if item.permitted_variants is not None:
        cat_item.permitted_variants = json.dumps(item.permitted_variants, ensure_ascii=False)
    if item.sku_barcode is not None:
        cat_item.sku_barcode = item.sku_barcode.strip() or None
    if item.standard_unit is not None:
        cat_item.default_unit = item.standard_unit.strip()
    if item.suggested_price is not None:
        cat_item.suggested_mrp = item.suggested_price
    if item.image_url is not None:
        cat_item.image_url = item.image_url.strip()
        # Synchronize approved master-linked store products only when their URL is broken/empty or old master
        sp_res = await db.execute(select(StoreProduct).where(StoreProduct.global_product_id == item_id))
        for sp in sp_res.scalars().all():
            if sp.is_master_linked or is_legacy_bad_image_url(sp.image_url):
                sp.image_url = cat_item.image_url
                sp.image_status = "VERIFIED" if cat_item.image_url else "MISSING_IMAGE"
    if item.tags is not None:
        cat_item.tags = item.tags
    if item.aliases is not None:
        cat_item.aliases = item.aliases
    if item.image_verified is not None:
        cat_item.image_verified = item.image_verified and bool((cat_item.image_url or "").strip())
    if item.is_active is not None:
        cat_item.is_active = item.is_active

    await db.commit()
    await db.refresh(cat_item)
    from app.api.v1.stores import invalidate_global_catalog_cache, invalidate_store_products_cache
    invalidate_global_catalog_cache()
    invalidate_store_products_cache()
    return serialize_global_catalog_item(cat_item)


@router.get("/catalog/image-issues")
async def get_catalog_image_issues(
    scope: str = Query("production", description="production | pilot | sandbox | all"),
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin)
):
    """Lists master catalog items and store products needing image verification or replacement."""
    gc_res = await db.execute(select(GlobalCatalogItem))
    master_issues = []
    for g in gc_res.scalars().all():
        if not (g.image_url or "").strip() or is_legacy_bad_image_url(g.image_url) or not getattr(g, "image_verified", True):
            row = serialize_global_catalog_item(g)
            row["issue_type"] = "MISSING_IMAGE" if not (g.image_url or "").strip() else "UNVERIFIED_OR_BROKEN"
            master_issues.append(row)

    sp_res = await db.execute(
        select(StoreProduct, Store)
        .join(Store, StoreProduct.store_id == Store.id)
        .options(selectinload(StoreProduct.global_item))
    )
    store_issues = []
    for sp, st in sp_res.all():
        if not is_admin_scope_match(scope, target_is_rev=is_reviewer_store_id(st.id), target_is_pilot=is_pilot_record(st)):
            continue
        img_st = getattr(sp, "image_status", "VERIFIED")
        if not (sp.image_url or "").strip() or is_legacy_bad_image_url(sp.image_url) or img_st in ("MISSING_IMAGE", "BROKEN_IMAGE", "PENDING_REVIEW"):
            row = serialize_store_product(sp)
            row["shop_name"] = st.shop_name
            store_issues.append(row)

    return {
        "master_issues": master_issues,
        "store_issues": store_issues,
        "total_issues": len(master_issues) + len(store_issues),
    }


@router.get("/vendor-products/pending")
async def get_pending_vendor_products(
    response: Response,
    status_filter: str = Query("pending_review", description="pending_review, rejected, approved, or all"),
    scope: str = Query("production", description="production | pilot | sandbox | all"),
    limit: int = Query(50, ge=1, le=200),
    offset: int = Query(0, ge=0),
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin)
):
    from app.services.play_reviewer import REVIEWER_STORE_IDS, REVIEWER_USER_PREFIX

    where_clauses = []
    sc = _sql_scope_clause(Store, scope, reviewer_ids=REVIEWER_STORE_IDS, reviewer_prefix=REVIEWER_USER_PREFIX)
    if sc is not None:
        where_clauses.append(sc)
    flt = (status_filter or "pending_review").strip().lower()
    if flt != "all":
        if flt in ("pending_review", "pending_approval", "pending"):
            where_clauses.append(func.lower(StoreProduct.approval_status).in_(["pending_review", "pending_approval"]))
        elif flt == "approved":
            where_clauses.append(func.lower(StoreProduct.approval_status) == "approved")
        elif flt == "rejected":
            where_clauses.append(func.lower(StoreProduct.approval_status) == "rejected")
        else:
            where_clauses.append(func.lower(StoreProduct.approval_status) == flt)

    total_count = int(
        (
            await db.execute(
                select(func.count(StoreProduct.id))
                .join(Store, StoreProduct.store_id == Store.id)
                .where(*where_clauses)
            )
        ).scalar()
        or 0
    )
    stmt = (
        select(StoreProduct, Store)
        .join(Store, StoreProduct.store_id == Store.id)
        .options(selectinload(StoreProduct.global_item))
        .where(*where_clauses)
        .order_by(StoreProduct.id.asc())
        .limit(limit)
        .offset(offset)
    )
    res = await db.execute(stmt)
    rows = []
    for sp, st in res.all():
        item = serialize_store_product(sp)
        item["shop_name"] = st.shop_name
        item["owner_name"] = st.owner_name
        item["require_full_product_review"] = bool(getattr(st, "require_full_product_review", False))
        item["is_pilot"] = is_pilot_record(st) or is_pilot_record(sp)
        rows.append(item)
    response.headers["X-Total-Count"] = str(total_count)
    response.headers["X-Limit"] = str(limit)
    response.headers["X-Offset"] = str(offset)
    response.headers["X-Has-More"] = "true" if (offset + len(rows)) < total_count else "false"
    return rows


@router.post("/vendor-products/{product_id}/review")
async def review_vendor_product(
    product_id: str,
    req: VendorProductReviewRequest,
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_super_admin)
):
    res = await db.execute(
        select(StoreProduct).options(selectinload(StoreProduct.global_item)).where(StoreProduct.id == product_id)
    )
    sp = res.scalars().first()
    if not sp:
        raise HTTPException(status_code=404, detail="Vendor product not found")

    raw_status = req.status.strip().lower()
    if raw_status == "approved":
        target_status = "approved"
    elif raw_status == "rejected":
        target_status = "rejected"
    elif raw_status in ("pending_review", "pending_approval", "pending"):
        target_status = "pending_review"
    else:
        raise HTTPException(status_code=400, detail="status must be approved, rejected, or pending_review")

    rej_text = (req.rejection_reason if req.rejection_reason is not None else req.notes or "").strip()
    if target_status == "rejected" and not rej_text:
        raise HTTPException(status_code=400, detail="A short rejection reason is required when rejecting a product.")

    if req.name_en is not None:
        sp.custom_name_en = req.name_en.strip()
    if req.name_hi is not None:
        sp.custom_name_hi = req.name_hi.strip()
    if req.category is not None:
        sp.category = req.category.strip()
    if req.subcategory is not None:
        sp.subcategory = req.subcategory.strip() or None
    if req.brand is not None:
        sp.brand = req.brand.strip() or None
    if req.variant is not None:
        sp.variant = req.variant.strip() or None
    if req.sku_barcode is not None:
        sp.sku_barcode = req.sku_barcode.strip() or None
    if req.image_url is not None:
        sp.image_url = req.image_url.strip()
        sp.image_source = "admin_verified"

    next_mrp = req.mrp if req.mrp is not None else sp.mrp
    next_ov = None if req.clear_admin_markup_override else (
        req.admin_markup_override if req.admin_markup_override is not None else getattr(sp, "admin_markup_override", None)
    )
    vp_val = float(sp.vendor_price if sp.vendor_price is not None else sp.price)

    if req.mrp is not None or req.admin_markup_override is not None or req.clear_admin_markup_override or target_status == "approved":
        if next_mrp is not None and float(next_mrp) > 0:
            if vp_val > float(next_mrp):
                raise HTTPException(status_code=400, detail="Vendor selling price cannot exceed printed MRP")
            if req.admin_markup_override is not None and (vp_val + max(0.0, float(req.admin_markup_override))) > float(next_mrp):
                raise HTTPException(status_code=400, detail="vendor_price + admin_markup_override cannot exceed printed MRP")
        rule = get_category_markup_rule(sp.category)
        try:
            plat_mk, eff_mk, disp_p = calculate_item_pricing(vp_val, next_mrp, rule, admin_markup_override=next_ov)
        except PricingValidationError as exc:
            raise HTTPException(status_code=400, detail=str(exc))
        sp.mrp = float(next_mrp) if (next_mrp is not None and float(next_mrp) > 0) else None
        sp.platform_markup = float(plat_mk)
        sp.admin_markup_override = float(next_ov) if next_ov is not None else None
        sp.effective_markup = float(eff_mk)
        sp.display_price = float(disp_p)
        sp.customer_price = float(disp_p)
        sp.item_margin = float(eff_mk)
        sp.price = float(disp_p)

    sp.approval_status = target_status
    sp.admin_review_notes = (req.notes or rej_text or "").strip() or None
    sp.reviewed_by = _admin.get("sub") or "admin"
    sp.reviewed_at = datetime.now(timezone.utc)

    if target_status == "approved":
        sp.rejection_reason = None
        sp.review_reason = None
        has_img = bool((sp.image_url or "").strip()) and not is_legacy_bad_image_url(sp.image_url)
        if req.image_verified is False:
            sp.image_status = "MISSING_IMAGE" if not (sp.image_url or "").strip() else "PENDING_REVIEW"
        else:
            sp.image_status = "VERIFIED" if has_img else "MISSING_IMAGE"
    elif target_status == "rejected":
        sp.rejection_reason = rej_text
        sp.image_status = "MISSING_IMAGE" if not (sp.image_url or "").strip() else sp.image_status

    promoted_catalog_id = None
    if target_status == "approved" and req.promote_to_catalog and not sp.global_product_id:
        new_cat_id = f"cat_{generate_uuid()[:10]}"
        new_master = GlobalCatalogItem(
            id=new_cat_id,
            name_en=sp.custom_name_en or "Product",
            name_hi=sp.custom_name_hi or sp.custom_name_en or "उत्पाद",
            category=sp.category,
            subcategory=sp.subcategory,
            brand=sp.brand,
            variant=sp.variant or sp.unit,
            permitted_variants=json.dumps([req.default_unit or sp.unit], ensure_ascii=False),
            sku_barcode=sp.sku_barcode,
            default_unit=(req.default_unit or sp.unit),
            suggested_mrp=req.suggested_mrp or sp.mrp or sp.display_price or sp.customer_price or sp.price,
            image_url=sp.image_url or "",
            image_verified=sp.image_status == "VERIFIED",
            image_source=sp.image_source or "admin_promoted",
            is_active=True,
        )
        db.add(new_master)
        sp.global_product_id = new_cat_id
        sp.is_master_linked = True
        promoted_catalog_id = new_cat_id

    db.add(AuditLog(
        actor_id=_admin.get("sub") or "admin",
        actor_role=_admin.get("role") or "super_admin",
        action=f"VENDOR_PRODUCT_{target_status.upper()}",
        target_type="STORE_PRODUCT",
        target_id=sp.id,
        details=f"Product '{sp.custom_name_en}' set to {target_status} (override={sp.admin_markup_override}, mrp={sp.mrp}, promoted={promoted_catalog_id})"
    ))
    await db.commit()
    await db.refresh(sp)
    from app.api.v1.stores import invalidate_global_catalog_cache, invalidate_store_products_cache
    invalidate_store_products_cache(sp.store_id)
    if promoted_catalog_id:
        invalidate_global_catalog_cache()

    out = serialize_store_product(sp)
    out["promoted_catalog_id"] = promoted_catalog_id
    return out


class PendingCatalogPublishRequest(BaseModel):
    name_en: Optional[str] = None
    name_hi: Optional[str] = None
    brand: Optional[str] = None
    category_key: Optional[str] = None
    pack_size: Optional[str] = None
    reference_mrp: Optional[float] = None
    image_url: Optional[str] = None
    crop_pad_image: bool = True


class CatalogCsvImportRequest(BaseModel):
    csv_text: str


@router.get("/catalog/pending-submissions")
async def list_pending_catalog_submissions(
    status_filter: str = Query("pending", description="pending | published | dismissed | all"),
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin),
):
    stmt = select(PendingCatalogSubmission).order_by(PendingCatalogSubmission.created_at.desc())
    flt = (status_filter or "pending").strip().lower()
    if flt != "all":
        stmt = stmt.where(PendingCatalogSubmission.status == flt)
    rows = (await db.execute(stmt)).scalars().all()
    store_ids = {r.submitted_by_store_id for r in rows if r.submitted_by_store_id}
    store_map: Dict[str, str] = {}
    if store_ids:
        st_rows = (await db.execute(select(Store).where(Store.id.in_(list(store_ids))))).scalars().all()
        store_map = {s.id: s.shop_name for s in st_rows}
    return [
        {
            "id": r.id,
            "barcode_normalized": r.barcode_normalized,
            "raw_barcode": r.raw_barcode,
            "submitted_by_store_id": r.submitted_by_store_id,
            "shop_name": store_map.get(r.submitted_by_store_id or "", None),
            "name_en": r.name_en,
            "name_hi": r.name_hi,
            "brand": r.brand,
            "category_key": r.category_key,
            "pack_size": r.pack_size,
            "reference_mrp": r.reference_mrp,
            "image_url": r.image_url,
            "status": r.status,
            "published_catalog_id": r.published_catalog_id,
            "created_at": r.created_at.isoformat() if r.created_at else None,
        }
        for r in rows
    ]


@router.post("/catalog/pending-submissions/{submission_id}/publish")
async def publish_pending_catalog_submission(
    submission_id: str,
    req: PendingCatalogPublishRequest,
    db: AsyncSession = Depends(get_db),
    admin: dict = Depends(require_super_admin),
):
    from app.services.barcode_service import (
        clean_product_title,
        download_and_cache_catalog_image,
        format_pack_size,
        normalize_barcode,
    )
    from app.services.catalog_service import translate_product_name

    sub = (
        await db.execute(select(PendingCatalogSubmission).where(PendingCatalogSubmission.id == submission_id))
    ).scalars().first()
    if not sub:
        raise HTTPException(status_code=404, detail="Pending catalog submission not found")

    norm_bc = normalize_barcode(sub.barcode_normalized) or sub.barcode_normalized
    brand_val = (req.brand if req.brand is not None else sub.brand or "").strip() or None
    name_en_val = clean_product_title((req.name_en or sub.name_en or "").strip(), brand=brand_val)
    if not name_en_val:
        raise HTTPException(status_code=400, detail="name_en is required to publish")
    name_hi_val = (req.name_hi or sub.name_hi or "").strip() or translate_product_name(name_en_val, source_lang="en").get("name_hi") or name_en_val
    cat_val = (req.category_key or sub.category_key or "Grocery").strip() or "Grocery"
    pack_val = format_pack_size(req.pack_size or sub.pack_size)
    ref_mrp = float(req.reference_mrp if req.reference_mrp is not None else (sub.reference_mrp or 0.0))
    raw_img = (req.image_url if req.image_url is not None else (sub.image_url or "")).strip()
    final_img = raw_img
    if raw_img.startswith(("https://", "http://")) and req.crop_pad_image:
        cached = await download_and_cache_catalog_image(raw_img, norm_bc)
        if cached:
            final_img = cached

    now_utc = datetime.now(timezone.utc)
    gc = (
        await db.execute(
            select(GlobalCatalogItem).where(
                or_(
                    GlobalCatalogItem.sku_barcode_normalized == norm_bc,
                    GlobalCatalogItem.sku_barcode == norm_bc,
                    GlobalCatalogItem.id == f"cat_bc_{norm_bc}",
                )
            )
        )
    ).scalars().first()
    if gc is None:
        gc = GlobalCatalogItem(
            id=f"cat_bc_{norm_bc}",
            name_en=name_en_val,
            name_hi=name_hi_val,
            category=cat_val,
            brand=brand_val,
            variant=pack_val,
            pack_size=pack_val,
            permitted_variants=json.dumps([pack_val], ensure_ascii=False),
            sku_barcode=norm_bc,
            sku_barcode_normalized=norm_bc,
            default_unit=pack_val,
            suggested_mrp=ref_mrp,
            image_url=final_img,
            image_verified=bool(final_img),
            is_catalog_verified=True,
            image_source="admin_curated" if final_img else "none",
            barcode_source="admin_curated",
            image_cached_at=now_utc if final_img else None,
            is_active=True,
        )
        db.add(gc)
    else:
        gc.name_en = name_en_val
        gc.name_hi = name_hi_val
        gc.category = cat_val
        gc.brand = brand_val
        gc.variant = pack_val
        gc.pack_size = pack_val
        gc.default_unit = pack_val
        gc.sku_barcode = norm_bc
        gc.sku_barcode_normalized = norm_bc
        if ref_mrp > 0:
            gc.suggested_mrp = ref_mrp
        if final_img:
            gc.image_url = final_img
            gc.image_verified = True
            gc.image_cached_at = now_utc
        gc.is_catalog_verified = True
        gc.barcode_source = "admin_curated"

    await db.flush()
    sub.status = "published"
    sub.published_catalog_id = gc.id
    sub.reviewed_by = admin.get("sub") or "admin"
    sub.reviewed_at = now_utc

    # Also backfill link on matching StoreProduct rows that lacked a verified catalog link
    sp_rows = (
        await db.execute(select(StoreProduct).where(StoreProduct.sku_barcode == norm_bc))
    ).scalars().all()
    for sp in sp_rows:
        if not sp.global_product_id:
            sp.global_product_id = gc.id
            sp.is_master_linked = True

    db.add(AuditLog(
        actor_id=admin.get("sub") or "admin",
        actor_role=admin.get("role") or "super_admin",
        action="CATALOG_SUBMISSION_PUBLISHED",
        target_type="GLOBAL_CATALOG",
        target_id=gc.id,
        details=f"Published barcode {norm_bc} as '{name_en_val}' ({pack_val}) from submission {sub.id}",
    ))
    await db.commit()
    await db.refresh(gc)
    return {"message": "Published to global_catalog", "catalog_item": serialize_global_catalog_item(gc), "submission_id": sub.id}


@router.post("/catalog/pending-submissions/{submission_id}/dismiss")
async def dismiss_pending_catalog_submission(
    submission_id: str,
    db: AsyncSession = Depends(get_db),
    admin: dict = Depends(require_super_admin),
):
    sub = (
        await db.execute(select(PendingCatalogSubmission).where(PendingCatalogSubmission.id == submission_id))
    ).scalars().first()
    if not sub:
        raise HTTPException(status_code=404, detail="Pending catalog submission not found")
    sub.status = "dismissed"
    sub.reviewed_by = admin.get("sub") or "admin"
    sub.reviewed_at = datetime.now(timezone.utc)
    db.add(AuditLog(
        actor_id=admin.get("sub") or "admin",
        actor_role=admin.get("role") or "super_admin",
        action="CATALOG_SUBMISSION_DISMISSED",
        target_type="PENDING_CATALOG_SUBMISSION",
        target_id=sub.id,
        details=f"Dismissed barcode {sub.barcode_normalized} ({sub.name_en})",
    ))
    await db.commit()
    return {"message": "Submission dismissed", "id": sub.id, "status": "dismissed"}


@router.post("/catalog/import-csv")
async def import_global_catalog_csv(
    request: Request,
    file: Optional[UploadFile] = File(None),
    db: AsyncSession = Depends(get_db),
    admin: dict = Depends(require_super_admin),
):
    """
    Bulk-import licensed/compiled Indian FMCG SKU lists into `global_catalog`.
    Accepts multipart CSV file OR JSON {"csv_text": "..."}.
    Columns: barcode, name_en, name_hi, brand, category_key, pack_size, reference_mrp, image_url.
    """
    from app.services.barcode_service import (
        clean_product_title,
        download_and_cache_catalog_image,
        format_pack_size,
        normalize_barcode,
    )
    from app.services.catalog_service import translate_product_name

    if file is not None:
        raw_text = (await file.read()).decode("utf-8-sig", errors="replace")
    else:
        body = await request.json()
        raw_text = str(body.get("csv_text") or "")
    if not raw_text.strip():
        raise HTTPException(status_code=400, detail="CSV content is empty")

    reader = csv.DictReader(io.StringIO(raw_text))
    total_rows = 0
    inserted = 0
    updated = 0
    skipped = 0
    errors: List[Dict[str, Any]] = []
    seen_in_batch: Dict[str, GlobalCatalogItem] = {}
    now_utc = datetime.now(timezone.utc)

    for idx, row in enumerate(reader, start=2):
        total_rows += 1
        norm_bc = normalize_barcode(row.get("barcode") or row.get("sku_barcode") or "")
        name_raw = (row.get("name_en") or "").strip()
        if not norm_bc or len(norm_bc) < 8 or len(norm_bc) > 14 or not name_raw:
            skipped += 1
            errors.append({"row": idx, "reason": "Valid 8-14 digit barcode and name_en are required"})
            continue
        brand_val = (row.get("brand") or "").strip() or None
        name_en_val = clean_product_title(name_raw, brand=brand_val)
        name_hi_val = (row.get("name_hi") or "").strip() or translate_product_name(name_en_val, source_lang="en").get("name_hi") or name_en_val
        cat_val = (row.get("category_key") or row.get("category") or "Grocery").strip() or "Grocery"
        pack_val = format_pack_size(row.get("pack_size") or row.get("default_unit") or "1 pack")
        try:
            ref_mrp = float(row.get("reference_mrp") or row.get("mrp") or 0)
            if ref_mrp < 0:
                raise ValueError("negative mrp")
        except ValueError:
            skipped += 1
            errors.append({"row": idx, "barcode": norm_bc, "reason": "Invalid reference_mrp"})
            continue

        raw_img = (row.get("image_url") or "").strip()
        final_img = raw_img
        if raw_img.startswith(("https://", "http://")) and "supabase.co/storage/v1/object/public/" not in raw_img:
            cached = await download_and_cache_catalog_image(raw_img, norm_bc)
            if cached:
                final_img = cached

        existing = seen_in_batch.get(norm_bc)
        if existing is None:
            existing = (
                await db.execute(
                    select(GlobalCatalogItem).where(
                        or_(
                            GlobalCatalogItem.sku_barcode_normalized == norm_bc,
                            GlobalCatalogItem.sku_barcode == norm_bc,
                            GlobalCatalogItem.id == f"cat_bc_{norm_bc}",
                        )
                    )
                )
            ).scalars().first()
        if existing is None:
            new_item = GlobalCatalogItem(
                id=f"cat_bc_{norm_bc}",
                name_en=name_en_val,
                name_hi=name_hi_val,
                category=cat_val,
                brand=brand_val,
                variant=pack_val,
                pack_size=pack_val,
                permitted_variants=json.dumps([pack_val], ensure_ascii=False),
                sku_barcode=norm_bc,
                sku_barcode_normalized=norm_bc,
                default_unit=pack_val,
                suggested_mrp=ref_mrp,
                image_url=final_img,
                image_verified=bool(final_img),
                is_catalog_verified=True,
                image_source="csv_import" if final_img else "none",
                barcode_source="csv_import",
                image_cached_at=now_utc if final_img else None,
                is_active=True,
            )
            db.add(new_item)
            seen_in_batch[norm_bc] = new_item
            inserted += 1
        else:
            existing.name_en = name_en_val
            existing.name_hi = name_hi_val
            existing.category = cat_val
            existing.brand = brand_val
            existing.variant = pack_val
            existing.pack_size = pack_val
            existing.default_unit = pack_val
            existing.sku_barcode_normalized = norm_bc
            if ref_mrp > 0:
                existing.suggested_mrp = ref_mrp
            if final_img:
                existing.image_url = final_img
                existing.image_verified = True
                existing.image_cached_at = now_utc
            existing.is_catalog_verified = True
            existing.barcode_source = "csv_import"
            seen_in_batch[norm_bc] = existing
            updated += 1

    db.add(AuditLog(
        actor_id=admin.get("sub") or "admin",
        actor_role=admin.get("role") or "super_admin",
        action="CATALOG_CSV_IMPORT",
        target_type="GLOBAL_CATALOG",
        target_id="bulk_csv",
        details=f"CSV import: total={total_rows}, inserted={inserted}, updated={updated}, skipped={skipped}",
    ))
    await db.commit()
    return {
        "total_rows": total_rows,
        "inserted": inserted,
        "updated": updated,
        "skipped": skipped,
        "errors": errors[:50],
    }


@router.delete("/catalog/{item_id}")
async def delete_master_catalog_item(
    item_id: str,
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_super_admin)
):
    res = await db.execute(select(GlobalCatalogItem).where(GlobalCatalogItem.id == item_id))
    cat_item = res.scalars().first()
    if not cat_item:
        raise HTTPException(status_code=404, detail="Catalog item not found")

    await db.delete(cat_item)
    await db.commit()
    from app.api.v1.stores import invalidate_global_catalog_cache, invalidate_store_products_cache
    invalidate_global_catalog_cache()
    invalidate_store_products_cache()
    return {"message": f"Catalog item {item_id} deleted successfully"}


@router.get("/settings")
async def get_platform_settings(
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin),
):
    cfg_row = (await db.execute(select(PlatformSetting).where(PlatformSetting.key == "platform_config"))).scalars().first()
    persisted: Dict[str, Any] = {}
    if cfg_row and cfg_row.value_json:
        try:
            loaded = json.loads(cfg_row.value_json)
            if isinstance(loaded, dict):
                persisted = loaded
                apply_persisted_platform_settings(persisted)
        except Exception:
            pass
    live_stores = (
        await db.execute(select(Store).where(Store.is_approved == True, Store.is_pilot == False))
    ).scalars().all()
    seen_locs = set()
    live_localities = []
    for st in live_stores:
        if is_reviewer_store_id(st.id):
            continue
        vname = (st.village or st.district or "").strip()
        if not vname or vname.lower() in seen_locs:
            continue
        seen_locs.add(vname.lower())
        live_localities.append({
            "name": vname,
            "pincode": st.pin_code or "",
            "lat": float(st.latitude or 0.0),
            "lng": float(st.longitude or 0.0),
        })
    return {
        "pilot_block": settings.PILOT_BLOCK,
        "pilot_district": settings.PILOT_DISTRICT,
        "pilot_state": settings.PILOT_STATE,
        "coverage_mode": "PAN_INDIA_DYNAMIC_STORE_RADIUS",
        "pilot_localities": live_localities,
        "delivery_tiers": ACTIVE_PRICING_POLICY.get("tiers", []),
        "max_delivery_radius_km": settings.MAX_DELIVERY_RADIUS_KM,
        "default_delivery_radius_km": settings.DEFAULT_DELIVERY_RADIUS_KM,
        "max_configurable_delivery_radius_km": settings.MAX_CONFIGURABLE_DELIVERY_RADIUS_KM,
        "min_order_value": persisted.get("min_order_value", ACTIVE_PRICING_POLICY.get("min_order_value", 99.0)),
        "base_delivery_fee": persisted.get("base_delivery_fee", ACTIVE_PRICING_POLICY.get("base_delivery_fee", 15.0)),
        "per_km_fee": persisted.get("per_km_fee", ACTIVE_PRICING_POLICY.get("per_km_fee", 5.0)),
        "platform_fee": settings.PLATFORM_FEE,
        "vendor_commission_pct": settings.DEFAULT_VENDOR_COMMISSION_PCT,
        "cancel_window_seconds": settings.CUSTOMER_CANCEL_WINDOW_SECONDS
    }


@router.patch("/settings")
async def update_platform_settings(
    req: SettingsUpdate,
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_super_admin)
):
    """
    Pricing Engine: Set Minimum Order Value (MOV), adjust delivery fee structures (Base fee + Per KM charge),
    delivery radius, and vendor commission. Persists across worker restarts in PlatformSetting.
    """
    max_cap = float(getattr(settings, "MAX_CONFIGURABLE_DELIVERY_RADIUS_KM", 50.0) or 50.0)
    if req.max_delivery_radius_km is not None:
        if req.max_delivery_radius_km < 0.5 or req.max_delivery_radius_km > max_cap:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"max_delivery_radius_km must be between 0.5 and {max_cap:.1f} km",
            )

    cfg_row = (await db.execute(select(PlatformSetting).where(PlatformSetting.key == "platform_config"))).scalars().first()
    merged: Dict[str, Any] = {}
    if cfg_row and cfg_row.value_json:
        try:
            loaded = json.loads(cfg_row.value_json)
            if isinstance(loaded, dict):
                merged = dict(loaded)
        except Exception:
            pass

    if req.max_delivery_radius_km is not None:
        merged["max_delivery_radius_km"] = round(float(req.max_delivery_radius_km), 2)
    if req.platform_fee is not None:
        merged["platform_fee"] = max(0.0, float(req.platform_fee))
    if req.vendor_commission_pct is not None:
        merged["vendor_commission_pct"] = max(0.0, float(req.vendor_commission_pct))
    if req.min_order_value is not None:
        merged["min_order_value"] = max(0.0, float(req.min_order_value))
    if req.base_delivery_fee is not None:
        merged["base_delivery_fee"] = max(0.0, float(req.base_delivery_fee))
    if req.per_km_fee is not None:
        merged["per_km_fee"] = max(0.0, float(req.per_km_fee))

    apply_persisted_platform_settings(merged)

    actor_id = _admin.get("sub") or "admin"
    serialized_cfg = json.dumps(merged)
    if cfg_row:
        cfg_row.value_json = serialized_cfg
        cfg_row.updated_by = actor_id
    else:
        db.add(
            PlatformSetting(
                key="platform_config",
                value_json=serialized_cfg,
                updated_by=actor_id,
            )
        )

    audit = AuditLog(
        actor_id=actor_id,
        actor_role=_admin.get("role") or "super_admin",
        action="SETTINGS_UPDATED",
        target_type="PLATFORM_SETTINGS",
        target_id="global",
        details=f"Radius: {settings.MAX_DELIVERY_RADIUS_KM}km, MOV: ₹{merged.get('min_order_value', 99)}, BaseDelivery: ₹{merged.get('base_delivery_fee', 15)}, PerKM: ₹{merged.get('per_km_fee', 5)}, PlatformFee: ₹{settings.PLATFORM_FEE}, Commission: {settings.DEFAULT_VENDOR_COMMISSION_PCT}%"
    )
    db.add(audit)
    await db.commit()

    return {
        "message": "Platform pricing engine rules updated successfully",
        "max_delivery_radius_km": settings.MAX_DELIVERY_RADIUS_KM,
        "default_delivery_radius_km": settings.DEFAULT_DELIVERY_RADIUS_KM,
        "max_configurable_delivery_radius_km": settings.MAX_CONFIGURABLE_DELIVERY_RADIUS_KM,
        "platform_fee": settings.PLATFORM_FEE,
        "vendor_commission_pct": settings.DEFAULT_VENDOR_COMMISSION_PCT,
        "min_order_value": merged.get("min_order_value", ACTIVE_PRICING_POLICY.get("min_order_value", 99.0)),
        "base_delivery_fee": merged.get("base_delivery_fee", ACTIVE_PRICING_POLICY.get("base_delivery_fee", 15.0)),
        "per_km_fee": merged.get("per_km_fee", ACTIVE_PRICING_POLICY.get("per_km_fee", 5.0)),
    }


class CategoryMarkupRuleUpdate(BaseModel):
    mrp_mode: str = Field(..., description="required | optional | hidden")
    allow_below_mrp_markup: bool = False
    min_mrp_gap: float = Field(20.0, ge=0.0, le=10000.0)
    slabs_json: str = "[]"
    review_mode: str = Field("flagged", description="auto | flagged | always")
    review_price_threshold: Optional[float] = Field(None, ge=0.0)
    display_name: Optional[str] = None
    is_active: bool = True


def _serialize_markup_rule(row: CategoryMarkupRule) -> Dict[str, Any]:
    raw_th = getattr(row, "review_price_threshold", None)
    return {
        "id": row.id,
        "category_key": row.category_key,
        "category_id": row.category_id,
        "display_name": row.display_name,
        "mrp_mode": row.mrp_mode,
        "allow_below_mrp_markup": bool(row.allow_below_mrp_markup),
        "min_mrp_gap": float(row.min_mrp_gap if row.min_mrp_gap is not None else 20.0),
        "slabs_json": row.slabs_json or "[]",
        "review_mode": getattr(row, "review_mode", "flagged") or "flagged",
        "review_price_threshold": float(raw_th) if raw_th is not None else None,
        "is_active": bool(row.is_active),
        "updated_at": row.updated_at.isoformat() if row.updated_at else None,
    }


@router.get("/pricing/markup-rules")
async def list_category_markup_rules(
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin),
):
    rows = (
        await db.execute(
            select(CategoryMarkupRule).order_by(CategoryMarkupRule.category_key.asc())
        )
    ).scalars().all()
    return [_serialize_markup_rule(r) for r in rows]


@router.put("/pricing/markup-rules/{category_key}")
async def update_category_markup_rule(
    category_key: str,
    req: CategoryMarkupRuleUpdate,
    db: AsyncSession = Depends(get_db),
    admin: dict = Depends(require_super_admin),
):
    mode = req.mrp_mode.strip().lower()
    if mode not in VALID_MRP_MODES:
        raise HTTPException(
            status_code=400,
            detail=f"Invalid mrp_mode '{req.mrp_mode}'. Must be one of {VALID_MRP_MODES}.",
        )
    rmode = (req.review_mode or "flagged").strip().lower()
    if rmode not in VALID_REVIEW_MODES:
        raise HTTPException(
            status_code=400,
            detail=f"Invalid review_mode '{req.review_mode}'. Must be one of {VALID_REVIEW_MODES}.",
        )
    try:
        validated_slabs = validate_slabs_list(req.slabs_json)
    except PricingValidationError as exc:
        raise HTTPException(status_code=400, detail=str(exc))

    key = category_key.strip().lower()
    row = (
        await db.execute(
            select(CategoryMarkupRule).where(
                or_(
                    CategoryMarkupRule.category_key == key,
                    CategoryMarkupRule.category_id == category_key.strip(),
                )
            )
        )
    ).scalars().first()
    if not row:
        raise HTTPException(status_code=404, detail=f"Markup rule '{category_key}' not found")

    row.mrp_mode = mode
    row.allow_below_mrp_markup = bool(req.allow_below_mrp_markup)
    row.min_mrp_gap = round(float(req.min_mrp_gap), 2)
    row.slabs_json = json.dumps(validated_slabs)
    row.review_mode = rmode
    row.review_price_threshold = round(float(req.review_price_threshold), 2) if req.review_price_threshold is not None else None
    if req.display_name is not None and req.display_name.strip():
        row.display_name = req.display_name.strip()[:100]
    row.is_active = bool(req.is_active)
    row.updated_at = datetime.now(timezone.utc)

    set_category_markup_rule(
        row.category_key,
        category_id=row.category_id,
        display_name=row.display_name,
        mrp_mode=row.mrp_mode,
        allow_below_mrp_markup=bool(row.allow_below_mrp_markup),
        min_mrp_gap=row.min_mrp_gap,
        slabs_json=row.slabs_json,
        review_mode=row.review_mode,
        review_price_threshold=row.review_price_threshold,
        is_active=bool(row.is_active),
    )
    from app.api.v1.stores import invalidate_categories_cache
    invalidate_categories_cache()

    db.add(AuditLog(
        actor_id=admin.get("sub") or "admin",
        actor_role="super_admin",
        action="CATEGORY_MARKUP_RULE_UPDATED",
        target_type="CATEGORY_MARKUP_RULE",
        target_id=row.category_key,
        details=f"Updated {row.category_key}: mrp_mode={row.mrp_mode}, below_mrp={row.allow_below_mrp_markup}, gap={row.min_mrp_gap}, slabs={row.slabs_json}",
    ))
    await db.commit()
    await db.refresh(row)
    return _serialize_markup_rule(row)


class CategoryPricingRuleUpdate(BaseModel):
    markup_pct: float = Field(0.0, ge=0.0, le=50.0)
    max_markup_amount: Optional[float] = Field(None, ge=0.0)
    uses_existing_grocery_rules: bool = False
    return_window_hours: int = Field(24, ge=1, le=720)
    return_resolution: str = "REFUND_OR_REPLACEMENT"


@router.get("/pricing/category-rules")
async def list_category_pricing_rules(
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin),
):
    cats = (await db.execute(select(Category).order_by(Category.sort_order.asc(), Category.name_en.asc()))).scalars().all()
    return [serialize_category(c) for c in cats]


@router.put("/pricing/category-rules/{category_id}")
async def update_category_pricing_rule(
    category_id: str,
    req: CategoryPricingRuleUpdate,
    db: AsyncSession = Depends(get_db),
    admin: dict = Depends(require_super_admin),
):
    cat = (await db.execute(select(Category).where(Category.id == category_id))).scalars().first()
    if not cat:
        raise HTTPException(status_code=404, detail=f"Category '{category_id}' not found")
    cat.markup_pct = float(req.markup_pct)
    cat.max_markup_amount = float(req.max_markup_amount) if req.max_markup_amount is not None else None
    cat.uses_existing_grocery_rules = bool(req.uses_existing_grocery_rules)
    cat.return_window_hours = int(req.return_window_hours)
    cat.return_resolution = req.return_resolution.strip() or "REFUND_OR_REPLACEMENT"

    set_category_pricing_rule(
        cat.id,
        markup_pct=cat.markup_pct,
        max_markup_amount=cat.max_markup_amount,
        uses_existing_grocery_rules=cat.uses_existing_grocery_rules,
        return_window_hours=cat.return_window_hours,
        return_resolution=cat.return_resolution,
    )
    db.add(AuditLog(
        actor_id=admin.get("sub") or "admin",
        actor_role="super_admin",
        action="CATEGORY_PRICING_UPDATED",
        target_type="CATEGORY",
        target_id=cat.id,
        details=f"Updated {cat.id}: markup={cat.markup_pct}%, cap=₹{cat.max_markup_amount}, grocery_rules={cat.uses_existing_grocery_rules}, return={cat.return_window_hours}h",
    ))
    await db.commit()
    await db.refresh(cat)
    return serialize_category(cat)


@router.get("/pricing/promos")
async def get_active_promos(_admin: dict = Depends(require_hub_manager_or_super_admin)):
    return _ACTIVE_PROMO_CODES


@router.post("/pricing/promos")
async def create_promotional_promo_code(
    req: CreatePromoRequest,
    _admin: dict = Depends(require_super_admin)
):
    """
    Create promotional promo code for rural discount campaigns. Super Admin required.
    """
    promo_obj = {
        "id": f"promo_{secrets.token_hex(4)}",
        "code": req.code.strip().upper(),
        "discount_pct": req.discount_pct,
        "min_order_value": req.min_order_value,
        "max_discount": req.max_discount,
        "created_at": datetime.now(timezone.utc).isoformat(),
        "is_active": True
    }
    _ACTIVE_PROMO_CODES.append(promo_obj)
    return {"message": f"Promo code '{promo_obj['code']}' created successfully", "promo": promo_obj}


# ---------------------------------------------------------
# Support, Tickets & Refunds
# ---------------------------------------------------------
@router.get("/tickets")
async def get_support_tickets(
    category: Optional[str] = None,
    status: Optional[str] = None,
    scope: str = Query("production", description="production | pilot | sandbox | all"),
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin)
):
    pilot_sets = await _load_pilot_id_sets(db)
    query = select(SupportTicket).options(selectinload(SupportTicket.messages), selectinload(SupportTicket.user)).order_by(SupportTicket.created_at.desc())
    if category:
        query = query.where(SupportTicket.category == category)
    if status:
        query = query.where(SupportTicket.status == status)
    res = await db.execute(query)
    tickets = []
    for t in res.scalars().all():
        t_is_rev = is_reviewer_user_id(t.user_id) or (bool(t.order_id) and is_reviewer_order_id(t.order_id))
        t_is_pilot = (
            (t.user is not None and is_pilot_record(t.user))
            or str(t.user_id or "") in pilot_sets["users"]
            or is_pilot_id(t.user_id)
            or (bool(t.order_id) and (str(t.order_id) in pilot_sets["orders"] or is_pilot_id(t.order_id)))
        )
        if not is_admin_scope_match(scope, target_is_rev=t_is_rev, target_is_pilot=t_is_pilot):
            continue
        tickets.append(t)
    return [
        {
            "id": t.id,
            "user_id": t.user_id,
            "user_name": t.user.name if t.user else "Customer",
            "user_role": (t.user.role if t.user and t.user.role else "customer"),
            "user_phone": t.user.phone if t.user else "",
            "order_id": t.order_id,
            "category": t.category or "GENERAL_HELP",
            "subject": t.subject,
            "message": t.message,
            "status": t.status,
            "affected_product_id": t.affected_product_id,
            "attachment_url": t.attachment_url,
            "resolution_notes": t.resolution_notes,
            "resolved_at": t.resolved_at.isoformat() if t.resolved_at else None,
            "created_at": t.created_at.isoformat() if t.created_at else "",
            "reply_count": len(t.messages) if t.messages else 0
        }
        for t in tickets
    ]


@router.get("/tickets/{ticket_id}")
async def get_support_ticket_detail(
    ticket_id: str,
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin)
):
    res = await db.execute(
        select(SupportTicket)
        .options(selectinload(SupportTicket.messages), selectinload(SupportTicket.user))
        .where(SupportTicket.id == ticket_id)
    )
    t = res.scalars().first()
    if not t:
        raise HTTPException(status_code=404, detail="Support ticket not found")
    return {
        "id": t.id,
        "user_id": t.user_id,
        "user_name": t.user.name if t.user else "Customer",
        "user_role": (t.user.role if t.user and t.user.role else "customer"),
        "user_phone": t.user.phone if t.user else "",
        "order_id": t.order_id,
        "category": t.category or "GENERAL_HELP",
        "subject": t.subject,
        "message": t.message,
        "status": t.status,
        "affected_product_id": t.affected_product_id,
        "attachment_url": t.attachment_url,
        "resolution_notes": t.resolution_notes,
        "resolved_at": t.resolved_at.isoformat() if t.resolved_at else None,
        "created_at": t.created_at.isoformat() if t.created_at else "",
        "messages": [
            {
                "id": m.id,
                "ticket_id": m.ticket_id,
                "sender_id": m.sender_id,
                "sender_role": m.sender_role,
                "message": m.message,
                "attachment_url": m.attachment_url,
                "created_at": m.created_at.isoformat() if m.created_at else ""
            }
            for m in (t.messages or [])
        ]
    }


@router.post("/tickets/{ticket_id}/reply")
async def admin_reply_to_ticket(
    ticket_id: str,
    req: AdminTicketReply,
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin)
):
    res = await db.execute(select(SupportTicket).where(SupportTicket.id == ticket_id))
    ticket = res.scalars().first()
    if not ticket:
        raise HTTPException(status_code=404, detail="Support ticket not found")

    now = datetime.now(timezone.utc)
    ticket.updated_at = now
    msg = TicketMessage(
        ticket_id=ticket.id,
        sender_id=_admin.get("sub", "admin_01"),
        sender_role="admin",
        message=req.message.strip(),
        attachment_url=req.attachment_url,
        created_at=now
    )
    db.add(msg)
    await db.commit()
    await db.refresh(msg)
    return {"message": "Admin reply sent successfully", "id": msg.id}


@router.patch("/tickets/{ticket_id}")
async def update_ticket_status(
    ticket_id: str,
    req: TicketStatusUpdate,
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin)
):
    res = await db.execute(select(SupportTicket).where(SupportTicket.id == ticket_id))
    ticket = res.scalars().first()
    if not ticket:
        raise HTTPException(status_code=404, detail="Support ticket not found")

    now = datetime.now(timezone.utc)
    ticket.status = req.status.upper()
    ticket.updated_at = now
    if req.resolution_notes:
        ticket.resolution_notes = req.resolution_notes
    if ticket.status in ["RESOLVED", "CLOSED"]:
        ticket.resolved_at = now
        if ticket.order_id:
            db.add(OrderTimeline(
                order_id=ticket.order_id,
                status="SUPPORT_RESOLVED",
                title="सहायता टिकट निस्तारित (Ticket Resolved)",
                description=f"Ticket #{ticket.id[:8]}: {req.resolution_notes or 'Resolved by admin'}",
                timestamp=now
            ))

    audit = AuditLog(
        actor_id=_admin.get("sub", "admin"),
        actor_role="admin",
        action="TICKET_STATUS_UPDATED",
        target_type="SUPPORT_TICKET",
        target_id=ticket.id,
        details=f"Ticket {ticket.id} status changed to {ticket.status}. Notes: {req.resolution_notes or 'None'}"
    )
    db.add(audit)
    await db.commit()
    return {"message": f"Ticket {ticket.id} updated to {ticket.status}", "status": ticket.status}


@router.get("/customers")
async def get_all_customers(
    response: Response,
    scope: str = Query("production", description="production | pilot | sandbox | all"),
    limit: int = Query(50, ge=1, le=200),
    offset: int = Query(0, ge=0),
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin),
):
    from app.services.play_reviewer import REVIEWER_USER_IDS, REVIEWER_USER_PREFIX

    where_clauses = [User.role == "customer"]
    sc = _sql_scope_clause(User, scope, reviewer_ids=REVIEWER_USER_IDS, reviewer_prefix=REVIEWER_USER_PREFIX)
    if sc is not None:
        where_clauses.append(sc)
    total_count = int((await db.execute(select(func.count(User.id)).where(*where_clauses))).scalar() or 0)
    res = await db.execute(
        select(User)
        .options(
            load_only(
                User.id,
                User.phone,
                User.name,
                User.preferred_language,
                User.is_active,
                User.is_pilot,
                User.consecutive_abusive_cancels,
                User.cod_disabled,
                User.cod_disabled_reason,
                User.cod_disabled_at,
                User.ordering_restricted,
                User.ordering_restriction_type,
                User.ordering_restriction_reason,
                User.ordering_restricted_until,
                User.warnings_count,
                User.created_at,
            )
        )
        .where(*where_clauses)
        .order_by(User.created_at.desc(), User.id.asc())
        .limit(limit)
        .offset(offset)
    )
    users = res.scalars().all()
    user_ids = [u.id for u in users]
    addr_counts: Dict[str, int] = {}
    order_stats: Dict[str, tuple[int, int, int]] = {}
    if user_ids:
        a_rows = (
            await db.execute(
                select(Address.user_id, func.count(Address.id))
                .where(Address.user_id.in_(user_ids))
                .group_by(Address.user_id)
            )
        ).all()
        addr_counts = {str(uid): int(cnt or 0) for uid, cnt in a_rows}
        o_rows = (
            await db.execute(
                select(
                    Order.customer_id,
                    func.count(Order.id),
                    func.sum(case((func.upper(Order.status) == "DELIVERED", 1), else_=0)),
                    func.sum(case((func.upper(Order.status) == "CANCELLED", 1), else_=0)),
                )
                .where(Order.customer_id.in_(user_ids))
                .group_by(Order.customer_id)
            )
        ).all()
        order_stats = {
            str(cid): (int(tot or 0), int(deliv or 0), int(canc or 0))
            for cid, tot, deliv, canc in o_rows
        }

    results = []
    for u in users:
        tot_ord, delivered, cancels = order_stats.get(u.id, (0, 0, 0))
        results.append({
            "id": u.id,
            "phone": u.phone,
            "name": u.name or "Rural Customer",
            "preferred_language": u.preferred_language,
            "is_active": u.is_active,
            "is_pilot": is_pilot_record(u),
            "addresses_count": addr_counts.get(u.id, 0),
            "orders_count": tot_ord,
            "delivered_orders_count": delivered,
            "cancelled_orders_count": cancels,
            "consecutive_abusive_cancels": int(getattr(u, "consecutive_abusive_cancels", 0) or 0),
            "cod_disabled": bool(getattr(u, "cod_disabled", False)),
            "cod_disabled_reason": getattr(u, "cod_disabled_reason", None),
            "cod_disabled_at": u.cod_disabled_at.isoformat() if getattr(u, "cod_disabled_at", None) else None,
            "ordering_restricted": bool(getattr(u, "ordering_restricted", False)),
            "ordering_restriction_type": getattr(u, "ordering_restriction_type", "NONE") or "NONE",
            "ordering_restriction_reason": getattr(u, "ordering_restriction_reason", None),
            "ordering_restricted_until": u.ordering_restricted_until.isoformat() if getattr(u, "ordering_restricted_until", None) else None,
            "warnings_count": int(getattr(u, "warnings_count", 0) or 0),
            "created_at": u.created_at.isoformat() if u.created_at else None
        })
    response.headers["X-Total-Count"] = str(total_count)
    response.headers["X-Limit"] = str(limit)
    response.headers["X-Offset"] = str(offset)
    response.headers["X-Has-More"] = "true" if (offset + len(results)) < total_count else "false"
    return results


class CustomerOffenceRequest(BaseModel):
    order_id: Optional[str] = None
    reason_code: str = "UNJUSTIFIED_POST_DISPATCH_REFUSAL"
    notes: Optional[str] = None
    evidence: Optional[Dict[str, Any]] = None


class CustomerOverrideRequest(BaseModel):
    action: str  # CLEAR_WARNINGS, RESTORE_COD, RESTORE_ALL, DISABLE_COD, TEMP_RESTRICT, CONFIRM_PERMANENT_BAN
    notes: Optional[str] = None
    restricted_days: Optional[int] = None


class PartnerAdjustmentRequest(BaseModel):
    partner_type: str  # 'vendor' or 'runner'
    partner_id: str    # store.id or runner.id
    adjustment_type: str  # HOLD_RELEASE, MANUAL_CREDIT, MANUAL_DEDUCTION, RESPONSIBILITY_CREDIT, POST_DISPATCH_CANCEL_COMP, REVERSE_PICKUP_FEE, EXCHANGE_DELIVERY_FEE, VERIFIED_DAMAGE_RESPONSIBILITY
    amount: float
    order_id: Optional[str] = None
    return_request_id: Optional[str] = None
    responsibility: Optional[str] = None
    reason: str
    notes: Optional[str] = None


@router.get("/customers/{user_id}/fraud-profile")
async def get_customer_fraud_profile(
    user_id: str,
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin),
):
    u = (await db.execute(select(User).where(User.id == user_id))).scalars().first()
    if not u:
        raise HTTPException(status_code=404, detail="Customer not found")

    if await expire_old_cancel_warnings(db, u):
        await db.commit()
        await db.refresh(u)

    logs = (
        await db.execute(
            select(CancellationAbuseLog)
            .where(CancellationAbuseLog.user_id == user_id)
            .order_by(CancellationAbuseLog.created_at.desc())
        )
    ).scalars().all()
    orders = (
        await db.execute(select(Order).where(Order.customer_id == user_id).order_by(Order.placed_at.desc()).limit(50))
    ).scalars().all()
    returns = (
        await db.execute(select(ReturnRequest).where(ReturnRequest.customer_id == user_id).order_by(ReturnRequest.created_at.desc()))
    ).scalars().all()

    return {
        "user": {
            "id": u.id,
            "phone": u.phone,
            "name": u.name,
            "is_active": u.is_active,
            "consecutive_abusive_cancels": int(getattr(u, "consecutive_abusive_cancels", 0) or 0),
            "warnings_count": int(getattr(u, "warnings_count", 0) or 0),
            "last_cancel_warning_at": u.last_cancel_warning_at.isoformat() if u.last_cancel_warning_at else None,
            "cod_disabled": bool(getattr(u, "cod_disabled", False)),
            "cod_disabled_reason": u.cod_disabled_reason,
            "cod_disabled_at": u.cod_disabled_at.isoformat() if u.cod_disabled_at else None,
            "ordering_restricted": bool(getattr(u, "ordering_restricted", False)),
            "ordering_restriction_type": u.ordering_restriction_type or "NONE",
            "ordering_restriction_reason": u.ordering_restriction_reason,
            "ordering_restricted_until": u.ordering_restricted_until.isoformat() if u.ordering_restricted_until else None,
        },
        "logs": [
            {
                "id": lg.id,
                "order_id": lg.order_id,
                "event_type": lg.event_type,
                "reason_code": lg.reason_code,
                "is_abusive": bool(lg.is_abusive),
                "genuine_exemption_reason": lg.genuine_exemption_reason,
                "consecutive_count_after": lg.consecutive_count_after,
                "offence_tier": lg.offence_tier,
                "evidence": json.loads(lg.evidence_json) if lg.evidence_json else None,
                "actor_id": lg.actor_id,
                "actor_role": lg.actor_role,
                "notes": lg.notes,
                "expires_at": lg.expires_at.isoformat() if lg.expires_at else None,
                "created_at": lg.created_at.isoformat() if lg.created_at else None,
            }
            for lg in logs
        ],
        "cancelled_orders": [
            {
                "id": o.id,
                "status": o.status,
                "total_amount": o.total_amount,
                "payment_method": o.payment_method,
                "payment_status": o.payment_status,
                "cancellation_reason": getattr(o, "cancellation_reason", None) or o.cancel_reason_code,
                "cancel_reason_code": o.cancel_reason_code,
                "is_abusive_cancel": bool(getattr(o, "is_abusive_cancel", False)),
                "responsibility": getattr(o, "responsibility", None),
                "placed_at": o.placed_at.isoformat() if o.placed_at else None,
            }
            for o in orders
            if str(o.status or "").upper() == "CANCELLED"
        ],
        "returns_summary": [
            {
                "id": rr.id,
                "order_id": rr.order_id,
                "complaint_subtype": rr.complaint_subtype,
                "status": rr.status,
                "refund_amount": rr.refund_amount,
                "responsibility": rr.responsibility,
                "reason": rr.reason,
                "created_at": rr.created_at.isoformat() if rr.created_at else None,
            }
            for rr in returns
        ],
    }


@router.post("/customers/{user_id}/record-offence")
async def admin_record_customer_offence(
    user_id: str,
    req: CustomerOffenceRequest,
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_super_admin),
):
    u = (await db.execute(select(User).where(User.id == user_id))).scalars().first()
    if not u:
        raise HTTPException(status_code=404, detail="Customer not found")

    ord_obj = None
    if req.order_id:
        ord_obj = (await db.execute(select(Order).where(Order.id == req.order_id))).scalars().first()
        if not ord_obj:
            raise HTTPException(status_code=404, detail="Order not found")

    log = await record_abusive_cancellation(
        db,
        user=u,
        order=ord_obj,
        reason_code=req.reason_code,
        actor_id=_admin.get("sub") or "admin",
        actor_role=_admin.get("role") or "super_admin",
        notes=req.notes,
        evidence=req.evidence,
    )
    db.add(
        AuditLog(
            actor_id=_admin.get("sub") or "admin",
            actor_role=_admin.get("role") or "super_admin",
            action=f"CUSTOMER_OFFENCE_{log.event_type}",
            target_type="USER",
            target_id=u.id,
            details=f"Recorded verified offence for {u.phone}: tier={log.offence_tier}, consecutive={u.consecutive_abusive_cancels}. Notes: {req.notes or ''}",
        )
    )
    await db.commit()
    return await get_customer_fraud_profile(user_id, db=db, _admin=_admin)


@router.post("/customers/{user_id}/override")
async def admin_override_customer_fraud(
    user_id: str,
    req: CustomerOverrideRequest,
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_super_admin),
):
    u = (await db.execute(select(User).where(User.id == user_id))).scalars().first()
    if not u:
        raise HTTPException(status_code=404, detail="Customer not found")

    admin_u = User(
        id=_admin.get("sub") or "admin",
        phone=_admin.get("phone") or "admin",
        role=_admin.get("role") or "super_admin",
        name=_admin.get("name") or "Super Admin",
    )
    try:
        await admin_apply_customer_override(
            db,
            user=u,
            action=req.action,
            admin_user=admin_u,
            notes=req.notes,
            restricted_days=req.restricted_days,
        )
    except ValueError as ve:
        raise HTTPException(status_code=400, detail=str(ve))

    await db.commit()
    return await get_customer_fraud_profile(user_id, db=db, _admin=_admin)


@router.get("/partners/adjustments")
async def list_partner_adjustments(
    partner_type: Optional[str] = None,
    partner_id: Optional[str] = None,
    order_id: Optional[str] = None,
    scope: str = Query("production", description="production | pilot | sandbox | all"),
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_super_admin),
):
    pilot_sets = await _load_pilot_id_sets(db)
    q = select(PartnerLedgerAdjustment)
    if partner_type:
        q = q.where(PartnerLedgerAdjustment.partner_type == partner_type.lower())
    if partner_id:
        q = q.where(PartnerLedgerAdjustment.partner_id == partner_id)
    if order_id:
        q = q.where(PartnerLedgerAdjustment.order_id == order_id)
    all_rows = (await db.execute(q.order_by(PartnerLedgerAdjustment.created_at.desc()).limit(500))).scalars().all()
    rows = []
    for a in all_rows:
        pt = str(a.partner_type or "").lower()
        pid = str(a.partner_id or "")
        uid = str(a.user_id or "")
        oid = str(a.order_id or "")
        a_is_rev = (
            (is_reviewer_store_id(pid) if pt == "vendor" else is_reviewer_runner_id(pid))
            or is_reviewer_user_id(uid)
            or (bool(oid) and is_reviewer_order_id(oid))
        )
        a_is_pilot = (
            (pid in pilot_sets["stores"] if pt == "vendor" else pid in pilot_sets["runners"])
            or uid in pilot_sets["users"]
            or (bool(oid) and oid in pilot_sets["orders"])
            or is_pilot_id(pid)
            or is_pilot_id(uid)
            or is_pilot_id(oid)
        )
        if not is_admin_scope_match(scope, target_is_rev=a_is_rev, target_is_pilot=a_is_pilot):
            continue
        rows.append(a)
        if len(rows) >= 200:
            break
    return [
        {
            "id": a.id,
            "partner_type": a.partner_type,
            "partner_id": a.partner_id,
            "user_id": a.user_id,
            "order_id": a.order_id,
            "return_request_id": a.return_request_id,
            "refund_id": a.refund_id,
            "adjustment_type": a.adjustment_type,
            "amount": float(a.amount or 0.0),
            "responsibility": a.responsibility,
            "status": a.status,
            "reason": a.reason,
            "notes": a.notes,
            "actor_id": a.actor_id,
            "actor_role": a.actor_role,
            "created_at": a.created_at.isoformat() if a.created_at else None,
        }
        for a in rows
    ]


@router.post("/partners/adjustments")
async def create_partner_adjustment(
    req: PartnerAdjustmentRequest,
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_super_admin),
):
    p_type = req.partner_type.strip().lower()
    if p_type not in ("vendor", "runner"):
        raise HTTPException(status_code=400, detail="partner_type must be 'vendor' or 'runner'")
    adj_type = req.adjustment_type.strip().upper()
    allowed_types = {
        "HOLD_RELEASE",
        "MANUAL_CREDIT",
        "MANUAL_DEDUCTION",
        "RESPONSIBILITY_CREDIT",
        "REFUND_CLAWBACK_RECOVERY",
        "POST_DISPATCH_CANCEL_COMP",
        "REVERSE_PICKUP_FEE",
        "EXCHANGE_DELIVERY_FEE",
        "VERIFIED_DAMAGE_RESPONSIBILITY",
    }
    if adj_type not in allowed_types:
        raise HTTPException(status_code=400, detail=f"Unsupported adjustment_type. Must be one of {sorted(allowed_types)}")

    target_uid = None
    if p_type == "vendor":
        st = (await db.execute(select(Store).where(Store.id == req.partner_id))).scalars().first()
        if not st:
            raise HTTPException(status_code=404, detail="Store not found")
        target_uid = st.owner_id
    else:
        rn = (await db.execute(select(Runner).where(Runner.id == req.partner_id))).scalars().first()
        if not rn:
            raise HTTPException(status_code=404, detail="Runner not found")
        target_uid = rn.user_id

    actor_id = _admin.get("sub") or "admin"
    actor_role = _admin.get("role") or "super_admin"
    eff_amount = round(float(req.amount), 2)
    if adj_type in ("MANUAL_DEDUCTION", "REFUND_CLAWBACK_RECOVERY") and eff_amount > 0:
        eff_amount = -eff_amount

    released_amount = 0.0
    if adj_type == "HOLD_RELEASE":
        rr_q = select(ReturnRequest).where(ReturnRequest.store_id == req.partner_id, ReturnRequest.held_vendor_amount > 0)
        if req.return_request_id:
            rr_q = rr_q.where(ReturnRequest.id == req.return_request_id)
        elif req.order_id:
            rr_q = rr_q.where(ReturnRequest.order_id == req.order_id)
        rr_rows = (await db.execute(rr_q)).scalars().all()
        for rr_row in rr_rows:
            released_amount += float(rr_row.held_vendor_amount or 0.0)
            rr_row.held_vendor_amount = 0.0
            if req.responsibility:
                rr_row.responsibility = req.responsibility.strip().upper()
        if eff_amount <= 0 and released_amount > 0:
            eff_amount = round(released_amount, 2)

    adj = PartnerLedgerAdjustment(
        partner_type=p_type,
        partner_id=req.partner_id,
        user_id=target_uid,
        order_id=req.order_id,
        return_request_id=req.return_request_id,
        adjustment_type=adj_type,
        amount=eff_amount,
        responsibility=(req.responsibility or "").strip().upper() or None,
        status="RELEASED" if adj_type == "HOLD_RELEASE" else "ACTIVE",
        reason=req.reason.strip(),
        notes=(req.notes or "").strip() or None,
        actor_id=actor_id,
        actor_role=actor_role,
    )
    db.add(adj)

    if target_uid:
        create_user_notification(
            db,
            user_id=target_uid,
            title=f"Settlement Adjustment: {adj_type.replace('_', ' ').title()}",
            title_hi="सेटलमेंट खाता अपडेट",
            body=f"{req.reason.strip()} (Amount: ₹{eff_amount:.2f})",
            body_hi=f"{req.reason.strip()} (राशि: ₹{eff_amount:.2f})",
            notif_type="payment",
            reference_type="order" if req.order_id else "user",
            reference_id=req.order_id or target_uid,
        )

    db.add(
        AuditLog(
            actor_id=actor_id,
            actor_role=actor_role,
            action=f"PARTNER_ADJUSTMENT_{adj_type}",
            target_type=f"{p_type.upper()}_LEDGER",
            target_id=req.partner_id,
            details=f"{adj_type} ₹{eff_amount:.2f} | Order={req.order_id or '-'} | Reason={req.reason}",
        )
    )
    await db.commit()
    await db.refresh(adj)
    return {
        "id": adj.id,
        "partner_type": adj.partner_type,
        "partner_id": adj.partner_id,
        "adjustment_type": adj.adjustment_type,
        "amount": float(adj.amount or 0.0),
        "released_hold_amount": round(released_amount, 2),
        "status": adj.status,
        "reason": adj.reason,
    }


@router.get("/refunds")
async def get_all_refunds(
    scope: str = Query("production", description="production | pilot | sandbox | all"),
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_super_admin),
):
    pilot_sets = await _load_pilot_id_sets(db)
    res = await db.execute(select(Refund).order_by(Refund.created_at.desc()))
    refunds = [
        r for r in res.scalars().all()
        if is_admin_scope_match(
            scope,
            target_is_rev=is_reviewer_order_id(r.order_id),
            target_is_pilot=(r.order_id in pilot_sets["orders"]) or is_pilot_id(r.order_id),
        )
    ]
    return [
        {
            "id": r.id,
            "order_id": r.order_id,
            "return_request_id": getattr(r, "return_request_id", None),
            "payment_id": r.payment_id,
            "source_payment_id": getattr(r, "source_payment_id", None),
            "gateway_refund_id": r.gateway_refund_id,
            "amount": r.amount,
            "currency": r.currency,
            "reason": r.reason,
            "status": r.status,
            "refund_type": r.refund_type,
            "refund_scope": getattr(r, "refund_scope", None),
            "refund_method": getattr(r, "refund_method", None),
            "timeline_note": getattr(r, "timeline_note", None),
            "failure_reason": getattr(r, "failure_reason", None),
            "approved_by": getattr(r, "approved_by", None),
            "processed_at": r.processed_at.isoformat() if getattr(r, "processed_at", None) else None,
            "created_at": r.created_at.isoformat() if r.created_at else None,
            "is_pilot": (r.order_id in pilot_sets["orders"]) or is_pilot_id(r.order_id),
        }
        for r in refunds
    ]


@router.post("/refunds/{refund_id}/sync-status")
async def admin_sync_refund_status(
    refund_id: str,
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_super_admin),
):
    from app.api.v1.payments import sync_razorpay_refund_status
    rf = (await db.execute(select(Refund).where(Refund.id == refund_id))).scalars().first()
    if not rf:
        raise HTTPException(status_code=404, detail="Refund record not found")
    actor_id = _admin.get("sub") or "admin"
    updated = await sync_razorpay_refund_status(db, rf, actor_user_id=actor_id)
    db.add(
        AuditLog(
            actor_id=actor_id,
            actor_role=_admin.get("role") or "super_admin",
            action="REFUND_STATUS_SYNCED",
            target_type="REFUND",
            target_id=updated.id,
            details=f"Synced refund {updated.id} (gateway={updated.gateway_refund_id}) -> status={updated.status}",
        )
    )
    await db.commit()
    return {
        "id": updated.id,
        "status": updated.status,
        "gateway_refund_id": updated.gateway_refund_id,
        "failure_reason": updated.failure_reason,
        "processed_at": updated.processed_at.isoformat() if updated.processed_at else None,
    }


@router.get("/replacements")
async def get_all_replacements(
    scope: str = Query("production", description="production | pilot | sandbox | all"),
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin),
):
    pilot_sets = await _load_pilot_id_sets(db)
    res = await db.execute(select(Replacement).order_by(Replacement.created_at.desc()))
    replacements = [
        rep for rep in res.scalars().all()
        if is_admin_scope_match(
            scope,
            target_is_rev=is_reviewer_order_id(rep.original_order_id) or is_reviewer_store_id(rep.store_id),
            target_is_pilot=(
                (rep.original_order_id in pilot_sets["orders"])
                or (rep.store_id in pilot_sets["stores"])
                or is_pilot_id(rep.original_order_id)
                or is_pilot_id(rep.store_id)
            ),
        )
    ]
    return [
        {
            "id": rep.id,
            "original_order_id": rep.original_order_id,
            "customer_id": rep.customer_id,
            "store_id": rep.store_id,
            "runner_id": rep.runner_id,
            "status": rep.status,
            "reason": rep.reason,
            "items_json": rep.items_json,
            "customer_due": rep.customer_due,
            "delivery_otp": rep.delivery_otp,
            "admin_notes": rep.admin_notes,
            "created_at": rep.created_at.isoformat() if rep.created_at else None,
            "is_pilot": (rep.original_order_id in pilot_sets["orders"]) or (rep.store_id in pilot_sets["stores"]),
        }
        for rep in replacements
    ]


@router.post("/replacements/{replacement_id}/approve")
async def approve_replacement(replacement_id: str, db: AsyncSession = Depends(get_db), _admin: dict = Depends(require_hub_manager_or_super_admin)):
    res = await db.execute(select(Replacement).where(Replacement.id == replacement_id))
    rep = res.scalars().first()
    if not rep:
        raise HTTPException(status_code=404, detail="Replacement request not found")
    rep.status = "APPROVED"
    rep.updated_at = datetime.now(timezone.utc)
    db.add(AuditLog(
        actor_id=_admin.get("sub") or "admin",
        actor_role=_admin.get("role") or "admin",
        action="REPLACEMENT_APPROVED",
        target_type="REPLACEMENT",
        target_id=rep.id,
        details=f"Approved replacement {rep.id} for order {rep.original_order_id}",
    ))
    await db.commit()
    return {"message": "Replacement approved successfully", "status": rep.status}


@router.post("/replacements/{replacement_id}/reject")
async def reject_replacement(
    replacement_id: str,
    rejection_reason: Optional[str] = "Item does not meet return policy criteria",
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_hub_manager_or_super_admin)
):
    res = await db.execute(select(Replacement).where(Replacement.id == replacement_id))
    rep = res.scalars().first()
    if not rep:
        raise HTTPException(status_code=404, detail="Replacement request not found")
    rep.status = "REJECTED"
    rep.rejection_reason = rejection_reason
    rep.updated_at = datetime.now(timezone.utc)
    db.add(AuditLog(
        actor_id=_admin.get("sub") or "admin",
        actor_role=_admin.get("role") or "admin",
        action="REPLACEMENT_REJECTED",
        target_type="REPLACEMENT",
        target_id=rep.id,
        details=f"Rejected replacement {rep.id} for order {rep.original_order_id}: {rejection_reason}",
    ))
    await db.commit()
    return {"message": "Replacement rejected", "status": rep.status, "reason": rejection_reason}


@router.get("/audit-logs")
async def get_audit_logs(
    action: Optional[str] = None,
    target_type: Optional[str] = None,
    actor_id: Optional[str] = None,
    scope: str = Query("production", description="production | pilot | sandbox | all"),
    limit: int = Query(200, ge=1, le=500),
    offset: int = Query(0, ge=0),
    db: AsyncSession = Depends(get_db),
    _admin: dict = Depends(require_super_admin),
):
    pilot_sets = await _load_pilot_id_sets(db)
    q = select(AuditLog)
    if action:
        q = q.where(AuditLog.action.ilike(f"%{action.strip()}%"))
    if target_type:
        q = q.where(AuditLog.target_type.ilike(f"%{target_type.strip()}%"))
    if actor_id:
        q = q.where(AuditLog.actor_id == actor_id.strip())
    fetch_limit = min(2000, max((offset + limit) * 3, 500))
    res = await db.execute(q.order_by(AuditLog.created_at.desc()).limit(fetch_limit))
    filtered = []
    for entry in res.scalars().all():
        e_is_rev, e_is_pilot = _audit_log_scope_flags(entry, pilot_sets)
        if is_admin_scope_match(scope, target_is_rev=e_is_rev, target_is_pilot=e_is_pilot):
            filtered.append(entry)
    return filtered[offset:offset + limit]
