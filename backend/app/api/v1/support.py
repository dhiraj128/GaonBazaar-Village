import os
import re
import uuid
import base64
from fastapi.responses import FileResponse
from typing import List, Optional
from datetime import datetime, timezone
from pydantic import BaseModel
from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.future import select
from sqlalchemy.orm import selectinload
from app.db.session import get_db
from app.models.base import SupportTicket, TicketMessage, Order, OrderItem, OrderTimeline, User, Store, Runner, Refund, Replacement
from app.core.security import get_current_user_payload
from app.services.geo_service import is_within_service_radius, resolve_store_delivery_radius_km
from app.services.play_reviewer import is_reviewer_payload, is_reviewer_store_id
from app.services.pilot_isolation import can_viewer_access_cohort, is_pilot_payload, is_pilot_record

router = APIRouter(prefix="/support", tags=["Customer Support & Help Desk"])


class EvidenceUploadRequest(BaseModel):
    data_url: str  # Base64 data URL e.g. "data:image/jpeg;base64,..."
    file_name: Optional[str] = None
    order_id: Optional[str] = None

class EvidenceUploadResponse(BaseModel):
    evidence_id: str
    attachment_url: str
    file_name: str
    content_type: str
    size_bytes: int

class TicketCreate(BaseModel):
    order_id: Optional[str] = None
    category: str = "GENERAL_HELP"  # WHERE_IS_MY_ORDER, REPORT_ISSUE, REFUND_REQUEST, DAMAGED_ITEM, MISSING_ITEM, GENERAL_HELP
    subject: str
    message: str
    affected_product_id: Optional[str] = None
    attachment_url: Optional[str] = None

class TicketReplyCreate(BaseModel):
    message: str
    attachment_url: Optional[str] = None

class TicketStatusUpdate(BaseModel):
    status: str  # OPEN, IN_REVIEW, RESOLVED, CLOSED
    resolution_notes: Optional[str] = None

class TicketMessageResponse(BaseModel):
    id: str
    ticket_id: str
    sender_id: str
    sender_role: str
    message: str
    attachment_url: Optional[str] = None
    created_at: str

class TicketResponse(BaseModel):
    id: str
    order_id: Optional[str] = None
    category: str
    subject: str
    message: str
    status: str
    affected_product_id: Optional[str] = None
    attachment_url: Optional[str] = None
    resolution_notes: Optional[str] = None
    resolved_at: Optional[str] = None
    created_at: str
    updated_at: Optional[str] = None
    reply_count: int = 0

class TicketDetailResponse(BaseModel):
    id: str
    order_id: Optional[str] = None
    category: str
    subject: str
    message: str
    status: str
    affected_product_id: Optional[str] = None
    attachment_url: Optional[str] = None
    resolution_notes: Optional[str] = None
    resolved_at: Optional[str] = None
    created_at: str
    updated_at: Optional[str] = None
    messages: List[TicketMessageResponse] = []

class RefundStatusItem(BaseModel):
    order_id: str
    ticket_id: Optional[str] = None
    status: str
    refund_amount: float
    reason: str
    created_at: str
    expected_credit_days: str = "3-5 business days"

class SupportChatRequest(BaseModel):
    query: str
    language: str = "hi"  # hi or en
    preferred_language: Optional[str] = None
    order_id: Optional[str] = None
    latitude: Optional[float] = None
    longitude: Optional[float] = None
    history: Optional[List[dict]] = None

class SupportChatResponse(BaseModel):
    reply: str
    intent: str
    order_id: Optional[str] = None
    ticket_id: Optional[str] = None
    suggested_actions: List[str] = []
    ai_provider: str = "deterministic"


EVIDENCE_DIR = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "..", "storage", "evidence"))
os.makedirs(EVIDENCE_DIR, exist_ok=True)

@router.post("/upload-evidence", response_model=EvidenceUploadResponse)
async def upload_support_evidence(
    req: EvidenceUploadRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Secure authenticated upload for damaged/wrong product photos.
    Validates MIME type, file size (max 5MB), and magic bytes.
    Saves file to secure private directory with server-generated UUID.
    """
    user_id = payload.get("sub")
    if not user_id:
        raise HTTPException(status_code=401, detail="Authentication required")
        
    data = req.data_url.strip()
    match = re.match(r"^data:(image\/(jpeg|png|webp));base64,(.+)$", data, re.I)
    if not match:
        raise HTTPException(
            status_code=400,
            detail="Invalid image format. Supported formats: JPEG, PNG, WEBP."
        )
        
    content_type = match.group(1).lower()
    ext = match.group(2).lower()
    if ext == "jpeg":
        ext = "jpg"
        
    try:
        image_bytes = base64.b64decode(match.group(3))
    except Exception:
        raise HTTPException(status_code=400, detail="Invalid base64 payload")
        
    if len(image_bytes) > 5 * 1024 * 1024:
        raise HTTPException(status_code=400, detail="Image size exceeds maximum 5MB limit")
        
    # Check magic bytes
    if ext in ["jpg", "jpeg"] and not image_bytes.startswith(b"\xff\xd8\xff"):
        raise HTTPException(status_code=400, detail="File content does not match JPEG signature")
    elif ext == "png" and not image_bytes.startswith(b"\x89PNG\r\n\x1a\n"):
        raise HTTPException(status_code=400, detail="File content does not match PNG signature")
    elif ext == "webp" and not (image_bytes.startswith(b"RIFF") and b"WEBP" in image_bytes[:16]):
        raise HTTPException(status_code=400, detail="File content does not match WEBP signature")
        
    evidence_id = f"ev_{uuid.uuid4().hex[:16]}"
    safe_filename = f"{evidence_id}.{ext}"
    filepath = os.path.join(EVIDENCE_DIR, safe_filename)
    
    with open(filepath, "wb") as f:
        f.write(image_bytes)
    with open(f"{filepath}.owner", "w", encoding="utf-8") as mf:
        mf.write(str(user_id))
        
    rel_url = f"/api/v1/support/evidence/{safe_filename}"
    return EvidenceUploadResponse(
        evidence_id=evidence_id,
        attachment_url=rel_url,
        file_name=safe_filename,
        content_type=content_type,
        size_bytes=len(image_bytes)
    )

@router.get("/evidence/{filename}")
async def get_support_evidence(
    filename: str,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """
    Secure file retrieval for uploaded damage/wrong product evidence.
    Access restricted to uploader, associated store/runner/customer, and admins.
    """
    if not re.match(r"^ev_[a-zA-Z0-9_\-]+\.(jpg|jpeg|png|webp)$", filename):
        raise HTTPException(status_code=400, detail="Invalid evidence file reference")

    filepath = os.path.join(EVIDENCE_DIR, filename)
    if not os.path.exists(filepath):
        raise HTTPException(status_code=404, detail="Evidence photo not found")

    user_id = payload.get("sub")
    role = (payload.get("role") or "").lower()
    is_authorized = role in ("admin", "super_admin", "hub_manager")

    owner_sidecar = f"{filepath}.owner"
    if not is_authorized and os.path.exists(owner_sidecar):
        try:
            with open(owner_sidecar, "r", encoding="utf-8") as mf:
                if mf.read().strip() == str(user_id):
                    is_authorized = True
        except Exception:
            pass

    if not is_authorized:
        from app.models.base import ReturnRequest
        ref_url = f"/api/v1/support/evidence/{filename}"
        t_res = await db.execute(
            select(SupportTicket).where(SupportTicket.attachment_url.contains(filename))
        )
        for t in t_res.scalars().all():
            if t.customer_id == user_id:
                is_authorized = True
                break
        if not is_authorized:
            rr_res = await db.execute(
                select(ReturnRequest).where(ReturnRequest.evidence_urls_json.contains(filename))
            )
            for rr in rr_res.scalars().all():
                if rr.customer_id == user_id:
                    is_authorized = True
                    break
                st = (await db.execute(select(Store).where(Store.id == rr.store_id))).scalars().first()
                if st and st.owner_id == user_id:
                    is_authorized = True
                    break
                if rr.runner_id:
                    rn = (await db.execute(select(Runner).where(Runner.id == rr.runner_id))).scalars().first()
                    if rn and rn.user_id == user_id:
                        is_authorized = True
                        break

    if not is_authorized:
        raise HTTPException(status_code=403, detail="Not authorized to access this evidence file")

    ext = filename.split(".")[-1].lower()
    media_type = "image/jpeg" if ext in ["jpg", "jpeg"] else f"image/{ext}"
    return FileResponse(filepath, media_type=media_type)

@router.post("/tickets", response_model=TicketResponse, status_code=status.HTTP_201_CREATED)
async def create_ticket(
    req: TicketCreate,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Submits a genuine support ticket linked to an order, category, affected item, and optional photo.
    Persists initial message and ticket in database.
    """
    user_id = payload.get("sub")
    
    # If order_id provided, verify order belongs to customer, vendor store owner, or assigned runner
    if req.order_id:
        o_res = await db.execute(select(Order).where(Order.id == req.order_id))
        order = o_res.scalars().first()
        is_admin = str(payload.get("role") or "").lower() in ("admin", "super_admin", "hub_manager")
        authorized_order = bool(order and (order.customer_id == user_id or is_admin))
        if order and not authorized_order:
            st_res = await db.execute(select(Store).where(Store.id == order.store_id, Store.owner_id == user_id))
            if st_res.scalars().first():
                authorized_order = True
        if order and not authorized_order and order.runner_id:
            rn_res = await db.execute(select(Runner).where(Runner.id == order.runner_id, Runner.user_id == user_id))
            if rn_res.scalars().first():
                authorized_order = True
        if not authorized_order:
            raise HTTPException(status_code=404, detail="Order not found for current user")

    now = datetime.now(timezone.utc)
    ticket = SupportTicket(
        user_id=user_id,
        order_id=req.order_id,
        category=req.category,
        subject=req.subject,
        message=req.message,
        affected_product_id=req.affected_product_id,
        attachment_url=req.attachment_url,
        status="OPEN",
        created_at=now,
        updated_at=now
    )
    db.add(ticket)
    await db.flush()

    # Create initial conversation thread message
    init_msg = TicketMessage(
        ticket_id=ticket.id,
        sender_id=user_id,
        sender_role=payload.get("role", "customer"),
        message=req.message,
        attachment_url=req.attachment_url,
        created_at=now
    )
    db.add(init_msg)
    await db.commit()
    await db.refresh(ticket)
    
    return TicketResponse(
        id=ticket.id,
        order_id=ticket.order_id,
        category=ticket.category or "GENERAL_HELP",
        subject=ticket.subject,
        message=ticket.message,
        status=ticket.status,
        affected_product_id=ticket.affected_product_id,
        attachment_url=ticket.attachment_url,
        resolution_notes=ticket.resolution_notes,
        resolved_at=ticket.resolved_at.isoformat() if ticket.resolved_at else None,
        created_at=ticket.created_at.isoformat() if ticket.created_at else now.isoformat(),
        updated_at=ticket.updated_at.isoformat() if ticket.updated_at else now.isoformat(),
        reply_count=1
    )

@router.get("/tickets", response_model=List[TicketResponse])
async def list_customer_tickets(
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Lists all support tickets raised by the current customer, with status, dates, and order references.
    """
    user_id = payload.get("sub")
    res = await db.execute(
        select(SupportTicket)
        .options(selectinload(SupportTicket.messages))
        .where(SupportTicket.user_id == user_id)
        .order_by(SupportTicket.created_at.desc())
    )
    tickets = res.scalars().all()
    return [
        TicketResponse(
            id=t.id,
            order_id=t.order_id,
            category=t.category or "GENERAL_HELP",
            subject=t.subject,
            message=t.message,
            status=t.status,
            affected_product_id=t.affected_product_id,
            attachment_url=t.attachment_url,
            resolution_notes=t.resolution_notes,
            resolved_at=t.resolved_at.isoformat() if t.resolved_at else None,
            created_at=t.created_at.isoformat() if t.created_at else "",
            updated_at=t.updated_at.isoformat() if t.updated_at else None,
            reply_count=len(t.messages) if t.messages else 0
        )
        for t in tickets
    ]

@router.get("/tickets/{ticket_id}", response_model=TicketDetailResponse)
async def get_ticket_details(
    ticket_id: str,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Returns full details of a ticket including complete conversation history.
    Guarded against IDOR: checks customer ownership or admin role.
    """
    user_id = payload.get("sub")
    role = payload.get("role")

    res = await db.execute(
        select(SupportTicket)
        .options(selectinload(SupportTicket.messages))
        .where(SupportTicket.id == ticket_id)
    )
    ticket = res.scalars().first()
    if not ticket:
        raise HTTPException(status_code=404, detail="Support ticket not found")

    if ticket.user_id != user_id and str(role or "").lower() not in ("admin", "super_admin", "hub_manager"):
        raise HTTPException(status_code=403, detail="Not authorized to view this support ticket")

    messages_resp = [
        TicketMessageResponse(
            id=m.id,
            ticket_id=m.ticket_id,
            sender_id=m.sender_id,
            sender_role=m.sender_role,
            message=m.message,
            attachment_url=m.attachment_url,
            created_at=m.created_at.isoformat() if m.created_at else ""
        )
        for m in (ticket.messages or [])
    ]

    return TicketDetailResponse(
        id=ticket.id,
        order_id=ticket.order_id,
        category=ticket.category or "GENERAL_HELP",
        subject=ticket.subject,
        message=ticket.message,
        status=ticket.status,
        affected_product_id=ticket.affected_product_id,
        attachment_url=ticket.attachment_url,
        resolution_notes=ticket.resolution_notes,
        resolved_at=ticket.resolved_at.isoformat() if ticket.resolved_at else None,
        created_at=ticket.created_at.isoformat() if ticket.created_at else "",
        updated_at=ticket.updated_at.isoformat() if ticket.updated_at else None,
        messages=messages_resp
    )

@router.post("/tickets/{ticket_id}/reply", response_model=TicketMessageResponse)
async def reply_to_ticket(
    ticket_id: str,
    req: TicketReplyCreate,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Appends a new message to an existing support ticket thread.
    If ticket was CLOSED, customer reply reopens ticket (Reopening Rule).
    """
    user_id = payload.get("sub")
    role = payload.get("role", "customer")

    res = await db.execute(select(SupportTicket).where(SupportTicket.id == ticket_id))
    ticket = res.scalars().first()
    if not ticket:
        raise HTTPException(status_code=404, detail="Support ticket not found")

    if ticket.user_id != user_id and str(role or "").lower() not in ("admin", "super_admin", "hub_manager"):
        raise HTTPException(status_code=403, detail="Not authorized to reply to this ticket")

    now = datetime.now(timezone.utc)

    is_admin_role = str(role or "").lower() in ("admin", "super_admin", "hub_manager")

    # Reopening rule: customer replying to closed/resolved ticket reopens it
    if not is_admin_role and ticket.status in ["CLOSED", "RESOLVED"]:
        ticket.status = "OPEN"

    ticket.updated_at = now

    msg = TicketMessage(
        ticket_id=ticket.id,
        sender_id=user_id,
        sender_role="admin" if is_admin_role else str(role or "customer"),
        message=req.message.strip(),
        attachment_url=req.attachment_url,
        created_at=now
    )
    db.add(msg)
    await db.commit()
    await db.refresh(msg)

    return TicketMessageResponse(
        id=msg.id,
        ticket_id=msg.ticket_id,
        sender_id=msg.sender_id,
        sender_role=msg.sender_role,
        message=msg.message,
        attachment_url=msg.attachment_url,
        created_at=msg.created_at.isoformat()
    )

@router.patch("/tickets/{ticket_id}/status")
async def update_customer_ticket_status(
    ticket_id: str,
    req: TicketStatusUpdate,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Allows customer to close/reopen their ticket, or admin to resolve/close it with resolution notes.
    """
    user_id = payload.get("sub")
    role = payload.get("role", "customer")

    res = await db.execute(select(SupportTicket).where(SupportTicket.id == ticket_id))
    ticket = res.scalars().first()
    if not ticket:
        raise HTTPException(status_code=404, detail="Support ticket not found")

    if ticket.user_id != user_id and str(role or "").lower() not in ("admin", "super_admin", "hub_manager"):
        raise HTTPException(status_code=403, detail="Not authorized to modify this ticket")

    now = datetime.now(timezone.utc)
    new_status = req.status.upper()
    if new_status not in ["OPEN", "IN_REVIEW", "RESOLVED", "CLOSED"]:
        raise HTTPException(status_code=400, detail="Invalid ticket status")

    ticket.status = new_status
    ticket.updated_at = now
    if req.resolution_notes:
        ticket.resolution_notes = req.resolution_notes
    if new_status in ["RESOLVED", "CLOSED"]:
        ticket.resolved_at = now

    await db.commit()
    return {"message": f"Ticket status updated to {new_status}", "status": new_status}

@router.get("/refund-status", response_model=List[RefundStatusItem])
async def get_refund_and_replacement_status(
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Fetches genuine refund and replacement records from database tables for the customer.
    """
    user_id = payload.get("sub")
    results = []

    # 1. Fetch from Refund table
    res_refunds = await db.execute(
        select(Refund)
        .join(Order, Refund.order_id == Order.id)
        .where(Order.customer_id == user_id)
        .order_by(Refund.created_at.desc())
    )
    refunds = res_refunds.scalars().all()
    seen_orders = set()
    for r in refunds:
        seen_orders.add(r.order_id)
        timeline = getattr(r, "timeline_note", None) or (
            "Manual Admin COD Settlement" if (getattr(r, "refund_method", "") or "").startswith("COD") else "3-5 business days (UPI usually within 24h)"
        )
        results.append(RefundStatusItem(
            order_id=r.order_id,
            status=r.status,
            refund_amount=r.amount,
            reason=r.reason or "Order refund processed",
            created_at=r.created_at.isoformat() if r.created_at else datetime.now(timezone.utc).isoformat(),
            expected_credit_days=f"{timeline} | Ref: {r.gateway_refund_id or 'Pending'}"
        ))

    # 2. Fetch from Replacement table
    res_rep = await db.execute(
        select(Replacement)
        .where(Replacement.customer_id == user_id)
        .order_by(Replacement.created_at.desc())
    )
    reps = res_rep.scalars().all()
    for rep in reps:
        results.append(RefundStatusItem(
            order_id=rep.original_order_id,
            status=f"REPLACEMENT_{rep.status}",
            refund_amount=rep.customer_due, # ₹0
            reason=f"Replacement: {rep.reason}",
            created_at=rep.created_at.isoformat() if rep.created_at else datetime.now(timezone.utc).isoformat(),
            expected_credit_days="Free Replacement Delivery (OTP: " + (rep.delivery_otp or "Pending") + ")"
        ))

    # 3. Fallback to paid/refund-flagged cancelled or returned orders not yet in Refund table (NEVER fake refunds for unpaid COD)
    res_orders = await db.execute(
        select(Order)
        .where(Order.customer_id == user_id, Order.status.in_(["CANCELLED", "REFUNDED", "RETURNED"]))
        .order_by(Order.placed_at.desc())
    )
    orders = res_orders.scalars().all()
    for o in orders:
        if o.id in seen_orders:
            continue
        p_stat = str(o.payment_status or "").upper()
        p_meth = str(o.payment_method or "").upper()
        r_stat = str(getattr(o, "refund_status", "") or "").upper()
        if p_meth == "COD" and p_stat not in ("PAID", "REFUNDED", "PARTIALLY_REFUNDED"):
            results.append(RefundStatusItem(
                order_id=o.id,
                status="NO_REFUND_NEEDED_UNPAID_COD",
                refund_amount=0.0,
                reason="Order cancelled before payment (Unpaid COD)",
                created_at=o.placed_at.isoformat() if o.placed_at else datetime.now(timezone.utc).isoformat(),
                expected_credit_days="No monetary charge was collected"
            ))
            continue
        if p_stat in ("PAID", "REFUNDED", "PARTIALLY_REFUNDED") or r_stat in ("PENDING", "PROCESSING", "FAILED", "PROCESSED"):
            results.append(RefundStatusItem(
                order_id=o.id,
                status="REFUNDED" if p_stat == "REFUNDED" else (r_stat or "PROCESSING"),
                refund_amount=float(getattr(o, "refund_amount", None) or o.total_amount or 0.0),
                reason="Customer cancellation within 120s window" if o.status == "CANCELLED" else "Refund approved / queued",
                created_at=o.placed_at.isoformat() if o.placed_at else datetime.now(timezone.utc).isoformat(),
                expected_credit_days="3-5 business days via Razorpay" if p_meth == "ONLINE" else "Admin Manual COD Settlement"
            ))

    return results

@router.post("/ai-chat", response_model=SupportChatResponse)
async def ai_support_chat(
    req: SupportChatRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Grounded AI Support Assistant.
    Uses Gemini Interactions API (when configured) + live DB order/refund/serviceability state.
    Never invents ticket IDs, refunds, or claims human agents were alerted unless a ticket is saved.
    """
    from app.core.config import settings
    from app.models.base import Address, Replacement, Store
    from app.services.gemini_service import generate_structured_support_response
    from app.services.geo_service import is_within_service_radius

    user_id = payload.get("sub")
    raw_q = (req.query or "").strip()
    q = raw_q.lower()
    lang_pref = (req.preferred_language or req.language or "hi").lower()
    is_hi = lang_pref == "hi" or any(w in q for w in ["ऑर्डर", "कहाँ", "कब", "सामान", "मदद", "पैसा", "शिकायत", "रद्द"])

    o_res = await db.execute(
        select(Order)
        .options(selectinload(Order.store), selectinload(Order.runner), selectinload(Order.refunds))
        .where(Order.customer_id == user_id)
        .order_by(Order.placed_at.desc())
        .limit(5)
    )
    recent_orders = o_res.scalars().all()
    latest_order = None
    if req.order_id:
        latest_order = next((o for o in recent_orders if o.id == req.order_id or o.order_id == req.order_id), None)
    if latest_order is None and recent_orders:
        latest_order = recent_orders[0]

    now = datetime.now(timezone.utc)
    cancel_secs_left = 0
    if latest_order and latest_order.cancel_until:
        cu = latest_order.cancel_until if latest_order.cancel_until.tzinfo else latest_order.cancel_until.replace(tzinfo=timezone.utc)
        cancel_secs_left = max(0, int((cu - now).total_seconds()))

    # Ticket creation when user explicitly requests human care / callback / escalation
    if any(k in q for k in [
        "callback", "call back", "call care", "customer care", "human", "agent",
        "support desk", "escalate", "create ticket", "कस्टमर केयर", "बात करनी है",
        "कॉल करो", "कॉल बैक", "मदद चाहिए", "सहायता टीम", "टिकट बनाओ",
    ]):
        is_callback_kw = any(k in q for k in ["callback", "call back", "कॉल बैक", "कॉल करो"])
        cat = "CUSTOMER_CARE_CALLBACK" if is_callback_kw else "SUPPORT_DESK"
        subj = "Customer Care Callback Request" if is_callback_kw else "Customer Support Assistance Request"
        intent = "CALLBACK_REQUESTED" if is_callback_kw else "SUPPORT_TICKET_CREATED"
        ticket = SupportTicket(
            user_id=user_id,
            order_id=latest_order.id if latest_order else None,
            category=cat,
            subject=subj,
            message=raw_q,
            status="OPEN",
            created_at=now,
            updated_at=now,
        )
        db.add(ticket)
        await db.commit()
        await db.refresh(ticket)
        if is_callback_kw:
            reply = (
                f"आपका कॉलबैक अनुरोध दर्ज कर लिया गया है (टिकट #{ticket.id[-6:]})। हमारी सहायता टीम टिकट थ्रेड या contact@apnagaonbazaar.in के माध्यम से समीक्षा करेगी।"
                if is_hi else
                f"Your callback request has been submitted (Ticket #{ticket.id[-6:]}). You can track replies in My Support Tickets or contact contact@apnagaonbazaar.in."
            )
        else:
            reply = (
                f"आपकी सहायता टिकट दर्ज कर ली गई है (टिकट #{ticket.id[-6:]})। 'मेरे टिकट' में उत्तर देखें।"
                if is_hi else
                f"Your support ticket has been created (Ticket #{ticket.id[-6:]}). Watch for updates in My Support Tickets."
            )
        return SupportChatResponse(
            reply=reply,
            intent=intent,
            ticket_id=ticket.id,
            order_id=latest_order.id if latest_order else None,
            suggested_actions=["मेरे टिकट देखें", "ऑर्डर ट्रैक करें"] if is_hi else ["My Support Tickets", "Track Order"],
            ai_provider="deterministic",
        )

    # Fetch addresses, nearby store coverage, replacements & open tickets for grounded replies
    addr_res = await db.execute(select(Address).where(Address.user_id == user_id).order_by(Address.is_default.desc()))
    addrs = addr_res.scalars().all()
    lat = req.latitude if req.latitude is not None else (addrs[0].latitude if addrs else None)
    lng = req.longitude if req.longitude is not None else (addrs[0].longitude if addrs else None)

    nearby_online_count = None
    if lat is not None and lng is not None:
        v_rev = is_reviewer_payload(payload)
        v_pilot = is_pilot_payload(payload)
        st_res = await db.execute(select(Store).where(Store.is_approved == True, Store.is_online == True))
        nearby_online_count = sum(
            1
            for s in st_res.scalars().all()
            if s.latitude is not None
            and s.longitude is not None
            and can_viewer_access_cohort(
                viewer_is_rev=v_rev,
                viewer_is_pilot=v_pilot,
                target_is_rev=is_reviewer_store_id(s.id),
                target_is_pilot=is_pilot_record(s),
            )
            and is_within_service_radius(
                s.latitude, s.longitude, lat, lng, max_radius_km=resolve_store_delivery_radius_km(s)
            )[0]
        )

    rep_res = await db.execute(select(Replacement).where(Replacement.customer_id == user_id).order_by(Replacement.created_at.desc()).limit(3))
    recent_replacements = rep_res.scalars().all()

    if settings.RESOLVED_GEMINI_API_KEY:
        orders_ctx = [
            {
                "order_id": o.order_id or o.id,
                "id": o.id,
                "status": o.status,
                "payment_method": o.payment_method,
                "payment_status": o.payment_status,
                "total_amount": o.total_amount,
                "store_name": o.store.shop_name if o.store else None,
                "can_cancel_within_120s": o.status in ("PLACED", "ACCEPTED", "CONFIRMED") and o.cancel_until is not None and (o.cancel_until if o.cancel_until.tzinfo else o.cancel_until.replace(tzinfo=timezone.utc)) > now,
                "refunds": [
                    {"amount": rf.amount, "status": rf.status, "reason": rf.reason}
                    for rf in (o.refunds or [])
                ],
            }
            for o in recent_orders
        ]
        gem = await generate_structured_support_response(
            query=raw_q,
            preferred_language="hi" if is_hi else "en",
            history=req.history,
            context_payload={
                "recent_orders": orders_ctx,
                "recent_replacements": [
                    {"status": rp.status, "reason": rp.reason}
                    for rp in recent_replacements
                ],
                "nearby_online_stores_within_8km": nearby_online_count,
                "saved_addresses_count": len(addrs),
                "created_ticket_id": None,
            },
        )
        if gem and gem.get("reply"):
            return SupportChatResponse(
                reply=str(gem["reply"]),
                intent=str(gem.get("intent") or "GENERAL_HELP"),
                order_id=latest_order.id if latest_order else None,
                suggested_actions=[str(a) for a in (gem.get("suggested_actions") or [])[:4]],
                ai_provider="gemini",
            )

    # 1. Payment failures, deducted amount reconciliation & retry guidance
    if any(k in q for k in ["payment", "paid", "upi", "failed", "debited", "deducted", "kat gaya", "भुगतान", "पेमेंट", "फेल", "पैसा कट"]):
        from app.api.v1.payments import is_razorpay_configured
        import httpx

        reconciliation_note_en = ""
        reconciliation_note_hi = ""
        if (
            latest_order
            and getattr(latest_order, "payment_order_id", None)
            and latest_order.payment_status in ("PENDING", "FAILED")
            and is_razorpay_configured()
        ):
            try:
                async with httpx.AsyncClient(timeout=5.0) as client:
                    rzp_resp = await client.get(
                        f"https://api.razorpay.com/v1/orders/{latest_order.payment_order_id}/payments",
                        auth=(settings.RESOLVED_RAZORPAY_KEY_ID, settings.RESOLVED_RAZORPAY_KEY_SECRET),
                    )
                if rzp_resp.status_code == 200:
                    rzp_items = rzp_resp.json().get("items") or []
                    captured = next((p for p in rzp_items if p.get("status") == "captured"), None)
                    if captured:
                        pid = captured.get("id")
                        reconciliation_note_en = f" Live gateway check found captured payment {pid}; please create a ticket or retry sync from My Orders."
                        reconciliation_note_hi = f" गेटवे जांच में कैप्चर भुगतान {pid} मिला है; कृपया 'मेरे ऑर्डर' रीफ्रेश करें या टिकट दर्ज करें।"
                    elif rzp_items:
                        st = rzp_items[-1].get("status")
                        reconciliation_note_en = f" Gateway check shows latest attempt status '{st}' (not captured)."
                        reconciliation_note_hi = f" गेटवे जांच में अंतिम प्रयास स्थिति '{st}' दिखी (कैप्चर नहीं)।"
            except Exception:
                pass

        if latest_order:
            oid_short = (latest_order.order_id or latest_order.id)[-6:]
            if latest_order.payment_status in ("FAILED", "PENDING") and latest_order.payment_method != "COD":
                reply = (
                    f"आपके ऑर्डर #{oid_short} (₹{latest_order.total_amount:.2f}) का ऑनलाइन भुगतान अभी {latest_order.payment_status} है।{reconciliation_note_hi} आप 'मेरे ऑर्डर' से सुरक्षित भुगतान पुनः प्रयास कर सकते हैं या नया ऑर्डर COD पर कर सकते हैं।"
                    if is_hi else
                    f"Payment for order #{oid_short} (Rs {latest_order.total_amount:.2f}) is currently {latest_order.payment_status}.{reconciliation_note_en} You can safely retry online payment from My Orders or place a COD order."
                )
            else:
                reply = (
                    f"ऑर्डर #{oid_short} का भुगतान ({latest_order.payment_method}) स्थिति '{latest_order.payment_status}' पर है।{reconciliation_note_hi} यदि बैंक से राशि कटने के बाद ऑर्डर विफल दिखा तो 3-5 कार्यदिवसों में बैंक द्वारा स्वतः वापसी होती है, या टिकट दर्ज करें।"
                    if is_hi else
                    f"Order #{oid_short} ({latest_order.payment_method}) payment status is {latest_order.payment_status}.{reconciliation_note_en} If money was debited for an unconfirmed attempt, banks normally auto-refund in 3-5 business days, or create a support ticket."
                )
        else:
            reply = (
                "कोई हालिया ऑर्डर नहीं मिला। यदि ऑनलाइन भुगतान विफल हुआ है तो दोबारा भुगतान प्रयास करें या चेकआउट पर कैश ऑन डिलीवरी चुनें।"
                if is_hi else
                "No recent orders found. If an online payment failed before order creation, retry at checkout or choose Cash on Delivery."
            )
        return SupportChatResponse(
            reply=reply,
            intent="PAYMENT_HELP",
            order_id=latest_order.id if latest_order else None,
            suggested_actions=["मेरे ऑर्डर देखें", "सहायता टिकट बनाएं"] if is_hi else ["My Orders", "Create Ticket"],
            ai_provider="deterministic",
        )

    # 1b. Login / OTP / Account help
    if any(k in q for k in ["otp", "login", "sign in", "account", "लॉगिन", "ओटीपी", "खाता"]):
        reply = (
            "लॉगिन के लिए अपना 10-अंकीय मोबाइल नंबर दर्ज करें और 6-अंकीय SMS OTP सत्यापित करें। यदि OTP देर से आए तो 30 सेकंड बाद 'Resend OTP' दबाएं, या संपर्क करें contact@apnagaonbazaar.in।"
            if is_hi else
            "Enter your 10-digit mobile number and verify the 6-digit SMS OTP to sign in. If SMS is delayed, wait 30 seconds and tap Resend OTP, or email contact@apnagaonbazaar.in."
        )
        return SupportChatResponse(
            reply=reply,
            intent="LOGIN_HELP",
            suggested_actions=["सहायता टिकट बनाएं"] if is_hi else ["Create Ticket"],
            ai_provider="deterministic",
        )

    # 2. Where is my order / late delivery?
    if any(k in q for k in ["where", "status", "track", "late", "delay", "eta", "कहाँ", "कब तक", "देर", "ट्रैक", "स्थिति"]):
        if not latest_order:
            reply = "आपके खाते में अभी कोई सक्रिय ऑर्डर नहीं मिला।" if is_hi else "No orders found in your account."
            return SupportChatResponse(reply=reply, intent="ORDER_STATUS", ai_provider="deterministic")

        status_map_hi = {
            "PLACED": "दुकानदार द्वारा स्वीकार किए जाने की प्रतीक्षा में है",
            "ACCEPTED": "दुकानदार ने स्वीकार कर लिया है और सामान तैयार कर रहे हैं",
            "PACKED": "सामान पैक हो चुका है, डिलीवरी साथी को सौंपा जा रहा है",
            "RUNNER_ASSIGNED": f"डिलीवरी साथी {latest_order.runner.full_name if latest_order.runner else ''} दुकान पहुँच रहे हैं",
            "PICKED_UP": "डिलीवरी साथी सामान लेकर निकल चुके हैं",
            "OUT_FOR_DELIVERY": "डिलीवरी साथी आपके पते के रास्ते में हैं",
            "DELIVERED": "सफलतापूर्वक डिलीवर हो चुका है",
            "CANCELLED": "ऑर्डर रद्द कर दिया गया है",
        }
        status_desc = status_map_hi.get(latest_order.status, latest_order.status) if is_hi else f"is currently {latest_order.status.replace('_', ' ').title()}"
        oid_short = (latest_order.order_id or latest_order.id)[-6:]
        reply = (
            f"आपका ऑर्डर (#{oid_short}) {status_desc}। कुल राशि ₹{latest_order.total_amount:.2f} ({latest_order.payment_status}) है।"
            if is_hi else
            f"Your order (#{oid_short}) {status_desc}. Total is Rs {latest_order.total_amount:.2f} (Payment: {latest_order.payment_status})."
        )
        return SupportChatResponse(
            reply=reply,
            intent="ORDER_STATUS",
            order_id=latest_order.id,
            suggested_actions=["ऑर्डर ट्रैक करें", "समस्या दर्ज करें"] if is_hi else ["Track Order", "Report Issue"],
            ai_provider="deterministic",
        )

    # 3. Missing / Damaged / Spoiled Item
    if any(k in q for k in ["missing", "damaged", "spoiled", "rotten", "wrong", "गायब", "टूटा", "खराब", "गलत सामान", "सड़ा"]):
        reply = (
            "हमें असुविधा के लिए खेद है। कृपया नीचे 'समस्या दर्ज करें' पर जाकर ऑर्डर चुनें और यदि संभव हो तो फोटो अपलोड कर टिकट दर्ज करें—हमारी टीम रिप्लेसमेंट या रिफ़ंड की समीक्षा करेगी।"
            if is_hi else
            "We apologize for the inconvenience. Please tap 'Report Issue' to pick your order, upload a photo if available, and submit a ticket so our team can verify a replacement or refund."
        )
        return SupportChatResponse(
            reply=reply,
            intent="REPORT_ISSUE",
            order_id=latest_order.id if latest_order else None,
            suggested_actions=["समस्या दर्ज करें", "मेरे टिकट देखें"] if is_hi else ["Report Issue", "My Tickets"],
            ai_provider="deterministic",
        )

    # 4. Cancellation (120s live check) / Real Refund status
    if any(k in q for k in ["cancel", "refund", "120", "वापस", "रिफ़ंड", "रिफंड", "रद्द", "कैंसिल"]):
        real_refunds = []
        for o in recent_orders:
            for rf in (o.refunds or []):
                real_refunds.append((o, rf))

        if "refund" in q or "रिफ़ंड" in q or "रिफंड" in q or "वापस" in q:
            if real_refunds:
                ord_ref, latest_rf = real_refunds[0]
                oid_short = (ord_ref.order_id or ord_ref.id)[-6:]
                reply = (
                    f"ऑर्डर #{oid_short} पर ₹{latest_rf.amount:.2f} का रिफंड रिकॉर्ड मिला है (स्थिति: {latest_rf.status})।"
                    if is_hi else
                    f"Refund for order #{oid_short} of Rs {latest_rf.amount:.2f} is currently {latest_rf.status}."
                )
            else:
                reply = (
                    "आपके हाल के ऑर्डर पर अभी कोई रिफंड की अर्जी नहीं है। खराब या कम सामान के लिए 'समस्या दर्ज करें' में जाकर शिकायत लिख सकते हैं।"
                    if is_hi else
                    "No refund record exists on your recent orders yet. If an item was missing or damaged, please report an issue with the order."
                )
            return SupportChatResponse(
                reply=reply,
                intent="REFUND_STATUS",
                order_id=latest_order.id if latest_order else None,
                suggested_actions=["रिफंड स्थिति देखें", "समस्या दर्ज करें"] if is_hi else ["Refund Status", "Report Issue"],
                ai_provider="deterministic",
            )

        if latest_order and latest_order.status in ("PLACED", "ACCEPTED", "CONFIRMED") and cancel_secs_left > 0:
            oid_short = (latest_order.order_id or latest_order.id)[-6:]
            reply = (
                f"ऑर्डर #{oid_short} अभी 2 मिनट (120 सेकंड) के अंदर बिना किसी चार्ज के कैंसिल हो सकता है ({cancel_secs_left} सेकंड बाकी हैं)। आप ऑर्डर ट्रैकिंग स्क्रीन से तुरंत ऑर्डर कैंसिल कर सकते हैं।"
                if is_hi else
                f"Order #{oid_short} is still inside the 120-second (2-minute) free cancellation window ({cancel_secs_left}s remaining). You can cancel it immediately from Order Tracking."
            )
        else:
            reply = (
                "गाँव बाज़ार में ऑर्डर देने के 2 मिनट (120 सेकंड) के अंदर बिना किसी चार्ज के ऑर्डर कैंसिल कर सकते हैं। 120 सेकंड के बाद कैंसिल करना बंद हो जाता है।"
                if is_hi else
                "Orders can be cancelled with zero fee strictly within 120 seconds (2 minutes) of placement. Once 120 seconds pass or packing starts, automatic cancellation is closed."
            )
        return SupportChatResponse(
            reply=reply,
            intent="CANCEL_POLICY",
            order_id=latest_order.id if latest_order else None,
            suggested_actions=["ऑर्डर ट्रैक करें", "टिकट बनाओ"] if is_hi else ["Track Order", "Create Ticket"],
            ai_provider="deterministic",
        )

    # 5. Serviceability / delivery coverage
    if any(k in q for k in ["address", "area", "deliver", "radius", "पता", "डिलीवरी क्षेत्र", "दुकान"]):
        if nearby_online_count is not None:
            reply = (
                f"आपके चुने गए पते पर अभी {nearby_online_count} खुली दुकान(ें) डिलीवरी के लिए तैयार हैं।"
                if is_hi else
                f"There are currently {nearby_online_count} active approved store(s) available for your selected delivery address."
            )
        else:
            reply = (
                "कृपया अपना डिलीवरी पता जोड़ें या चुनें ताकि हम आपके पते पर खुली दुकानें दिखा सकें।"
                if is_hi else
                "Please add or select a delivery address so we can check active stores delivering there."
            )
        return SupportChatResponse(
            reply=reply,
            intent="DELIVERY_AREA",
            suggested_actions=["पता बदलें", "होम पर जाएं"] if is_hi else ["Change Address", "Browse Home"],
            ai_provider="deterministic",
        )

    # Default general guidance
    reply = (
        "नमस्ते! मैं अपना गाँव बाज़ार मदद चैट हूँ। ऑर्डर का हाल, 2 मिनट में ऑर्डर कैंसिल करना, फेल पेमेंट, कम/खराब सामान, या रिफंड के बारे में पूछें, या contact@apnagaonbazaar.in पर लिखें।"
        if is_hi else
        "Hello! I am your Apna GaonBazaar Support Assistant. Ask about order status, 120s (2-minute) cancellation, failed payments, missing/damaged items, or refunds, or email contact@apnagaonbazaar.in."
    )
    return SupportChatResponse(
        reply=reply,
        intent="GENERAL_HELP",
        order_id=latest_order.id if latest_order else None,
        suggested_actions=["मेरा ऑर्डर कहाँ है?", "भुगतान समस्या", "सामान खराब आया", "मदद चाहिए"] if is_hi else ["Where is my order?", "Payment failed", "Damaged item", "Need Help"],
        ai_provider="deterministic",
    )
