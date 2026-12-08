from __future__ import annotations

import json
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, Optional, Tuple

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.base import AuditLog, CancellationAbuseLog, Order, User
from app.services.notification_service import create_user_notification

WARNING_EXPIRY_DAYS = 30
CUSTOMER_CANCEL_WINDOW_SECONDS = 120

GENUINE_EXEMPT_REASONS = {
    "WITHIN_120S_WINDOW",
    "VENDOR_CANCELLED",
    "VENDOR_OUT_OF_STOCK",
    "WRONG_ITEM",
    "DAMAGED_ITEM",
    "EXPIRED_ITEM",
    "MISSING_ITEM",
    "QUANTITY_MISMATCH",
    "DELIVERY_ISSUE",
    "DELIVERY_DELAY",
    "TECHNICAL_ERROR",
    "PAYMENT_FAILURE",
    "ADMIN_APPROVED_EXEMPTION",
}


def _ensure_aware(dt: Optional[datetime]) -> Optional[datetime]:
    if dt is None:
        return None
    if dt.tzinfo is None:
        return dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc)


def is_user_ordering_blocked(user: User, now: Optional[datetime] = None) -> Tuple[bool, Optional[str], Optional[str]]:
    """Return (blocked, restriction_type, reason) cleanly respecting temporary expiry."""
    now = now or datetime.now(timezone.utc)
    if not getattr(user, "ordering_restricted", False):
        return False, "NONE", None
    r_type = (getattr(user, "ordering_restriction_type", "NONE") or "NONE").upper()
    until = _ensure_aware(getattr(user, "ordering_restricted_until", None))
    if r_type == "TEMPORARY_REVIEW" and until and now >= until:
        return False, "NONE", None
    return True, r_type, getattr(user, "ordering_restriction_reason", None)


async def expire_old_cancel_warnings(
    db: AsyncSession,
    user: User,
    now: Optional[datetime] = None,
) -> bool:
    """
    Expire rolling 30-day cancellation warnings cleanly.
    Permanent admin restrictions and pending 3rd-strike reviews remain reviewable unless an explicit expiry passed.
    """
    now = now or datetime.now(timezone.utc)
    changed = False

    # If a temporary admin review had an explicit until timestamp and it elapsed, lift it
    until = _ensure_aware(getattr(user, "ordering_restricted_until", None))
    if (
        getattr(user, "ordering_restricted", False)
        and (getattr(user, "ordering_restriction_type", "NONE") or "").upper() == "TEMPORARY_REVIEW"
        and until is not None
        and now >= until
    ):
        user.ordering_restricted = False
        user.ordering_restriction_type = "NONE"
        user.ordering_restriction_reason = None
        user.ordering_restricted_until = None
        user.consecutive_abusive_cancels = 0
        user.warnings_count = 0
        user.last_cancel_warning_at = None
        if not (user.cod_disabled_reason or "").startswith("[ADMIN_LOCKED]"):
            user.cod_disabled = False
            user.cod_disabled_reason = None
            user.cod_disabled_at = None
        db.add(
            CancellationAbuseLog(
                user_id=user.id,
                event_type="WARNING_EXPIRED",
                reason_code="TEMP_RESTRICTION_ELAPSED",
                is_abusive=False,
                consecutive_count_after=0,
                offence_tier=0,
                actor_role="system",
                notes="Temporary restriction expiry date elapsed automatically.",
            )
        )
        return True

    last_warn = _ensure_aware(getattr(user, "last_cancel_warning_at", None))
    if (
        last_warn is not None
        and (getattr(user, "consecutive_abusive_cancels", 0) or 0) > 0
        and not getattr(user, "ordering_restricted", False)
        and (getattr(user, "ordering_restriction_type", "NONE") or "").upper() != "PERMANENT_ADMIN"
        and (now - last_warn) >= timedelta(days=WARNING_EXPIRY_DAYS)
    ):
        user.consecutive_abusive_cancels = 0
        user.warnings_count = 0
        user.last_cancel_warning_at = None
        if getattr(user, "cod_disabled", False) and not (user.cod_disabled_reason or "").startswith("[ADMIN_LOCKED]"):
            user.cod_disabled = False
            user.cod_disabled_reason = None
            user.cod_disabled_at = None
        db.add(
            CancellationAbuseLog(
                user_id=user.id,
                event_type="WARNING_EXPIRED",
                reason_code="30_DAY_CLEAN_WINDOW",
                is_abusive=False,
                consecutive_count_after=0,
                offence_tier=0,
                actor_role="system",
                notes=f"No abusive cancellation for {WARNING_EXPIRY_DAYS} days; warnings expired.",
            )
        )
        create_user_notification(
            db,
            user_id=user.id,
            title="Cancellation Warning Expired",
            title_hi="ऑर्डर कैंसिलेशन चेतावनी समाप्त",
            body="Your previous cancellation warning has expired after 30 days with no new issues. All payment options are normal.",
            body_hi="30 दिनों तक कोई समस्या न होने के कारण आपकी पिछली चेतावनी समाप्त हो गई है। अब सभी पेमेंट विकल्प सामान्य हैं।",
            notif_type="system",
            reference_type="user",
            reference_id=user.id,
        )
        changed = True
    return changed


def record_genuine_cancellation_exemption(
    db: AsyncSession,
    *,
    user: User,
    order: Optional[Order],
    exemption_reason: str,
    actor_id: Optional[str] = None,
    actor_role: str = "customer",
    notes: Optional[str] = None,
) -> CancellationAbuseLog:
    """Record a genuine/exempt cancellation without adding any strike or penalty."""
    reason_u = (exemption_reason or "WITHIN_120S_WINDOW").upper()
    if order is not None:
        order.cancel_reason_code = reason_u
        order.is_abusive_cancel = False
    log = CancellationAbuseLog(
        user_id=user.id,
        order_id=order.id if order else None,
        event_type="GENUINE_EXEMPT",
        reason_code=reason_u,
        is_abusive=False,
        genuine_exemption_reason=reason_u,
        consecutive_count_after=int(getattr(user, "consecutive_abusive_cancels", 0) or 0),
        offence_tier=0,
        actor_id=actor_id,
        actor_role=actor_role,
        notes=notes or f"Genuine exempt cancellation ({reason_u}); no strike applied.",
    )
    db.add(log)
    return log


async def reset_cancellation_strikes_on_delivery(
    db: AsyncSession,
    *,
    user: User,
    order: Order,
) -> bool:
    """Reset consecutive abusive cancellation count cleanly when a genuine order is delivered."""
    prev_count = int(getattr(user, "consecutive_abusive_cancels", 0) or 0)
    was_cod_disabled = bool(getattr(user, "cod_disabled", False))
    admin_cod_locked = (getattr(user, "cod_disabled_reason", None) or "").startswith("[ADMIN_LOCKED]")
    if (getattr(user, "ordering_restriction_type", "NONE") or "").upper() == "PERMANENT_ADMIN":
        return False

    if prev_count == 0 and (not was_cod_disabled or admin_cod_locked):
        return False

    user.consecutive_abusive_cancels = 0
    restored_cod = False
    if was_cod_disabled and not admin_cod_locked and not getattr(user, "ordering_restricted", False):
        user.cod_disabled = False
        user.cod_disabled_reason = None
        user.cod_disabled_at = None
        restored_cod = True

    db.add(
        CancellationAbuseLog(
            user_id=user.id,
            order_id=order.id,
            event_type="ORDER_COMPLETED_RESET",
            reason_code="DELIVERED_ORDER_RESET",
            is_abusive=False,
            consecutive_count_after=0,
            offence_tier=0,
            actor_role="system",
            notes=(
                f"Order #{order.id[:8].upper()} delivered successfully; consecutive strike count "
                f"reset from {prev_count} to 0." + (" Auto-disabled COD restored." if restored_cod else "")
            ),
        )
    )
    if restored_cod:
        create_user_notification(
            db,
            user_id=user.id,
            title="Cash on Delivery Restored",
            title_hi="कैश ऑन डिलीवरी फिर से चालू हो गई",
            body=f"Thank you for completing Order #{order.id[:8].upper()}. Cash on Delivery is enabled again on your account.",
            body_hi=f"ऑर्डर #{order.id[:8].upper()} सफलतापूर्वक पूरा करने के लिए धन्यवाद। आपके खाते पर कैश ऑन डिलीवरी फिर से चालू कर दी गई है।",
            notif_type="system",
            reference_type="order",
            reference_id=order.id,
        )
    return True


async def record_abusive_cancellation(
    db: AsyncSession,
    *,
    user: User,
    order: Optional[Order] = None,
    reason_code: str = "UNJUSTIFIED_POST_DISPATCH_REFUSAL",
    actor_id: Optional[str] = None,
    actor_role: str = "admin",
    notes: Optional[str] = None,
    evidence: Optional[Dict[str, Any]] = None,
    now: Optional[datetime] = None,
) -> CancellationAbuseLog:
    """
    Apply consecutive abusive cancellation progression linked to verified user/phone:
      1st consecutive offence -> Warning notification only
      2nd consecutive offence -> Auto-disable COD (prepaid UPI/card allowed) + notify
      3rd+ consecutive offence -> Restrict new orders (TEMPORARY_REVIEW) + flag Super Admin
    Never charges monetary penalty and never disables login (existing orders/refunds/support remain open).
    """
    now = now or datetime.now(timezone.utc)
    await expire_old_cancel_warnings(db, user, now=now)

    if order is not None:
        order.cancel_reason_code = reason_code
        order.is_abusive_cancel = True

    new_count = int(getattr(user, "consecutive_abusive_cancels", 0) or 0) + 1
    user.consecutive_abusive_cancels = new_count
    user.warnings_count = int(getattr(user, "warnings_count", 0) or 0) + 1
    user.last_cancel_warning_at = now
    expires_at = now + timedelta(days=WARNING_EXPIRY_DAYS)
    short_order = f"#{order.id[:8].upper()}" if order else "your recent order"

    if new_count == 1:
        event_type = "WARNING_1"
        offence_tier = 1
        create_user_notification(
            db,
            user_id=user.id,
            title="Order Cancellation Warning (1/3)",
            title_hi="ऑर्डर कैंसिल करने की चेतावनी (1/3)",
            body=(
                f"Your late cancellation/refusal on {short_order} was recorded as a 1st warning. "
                f"Genuine issues or cancellations within 2 minutes are always exempt. Repeating this may disable Cash on Delivery."
            ),
            body_hi=(
                f"{short_order} पर बिना सही कारण देरी से कैंसिलेशन/मना करने पर यह पहली चेतावनी है। "
                f"2 मिनट के अंदर कैंसिलेशन या सही समस्या होने पर कोई असर नहीं पड़ता। दोबारा होने पर COD बंद हो सकता है।"
            ),
            notif_type="warning",
            reference_type="order" if order else "user",
            reference_id=order.id if order else user.id,
            metadata={"strike": 1, "expires_at": expires_at.isoformat()},
        )
    elif new_count == 2:
        event_type = "COD_DISABLED_2"
        offence_tier = 2
        user.cod_disabled = True
        user.cod_disabled_reason = notes or f"2nd consecutive unjustified cancellation/refusal ({reason_code})"
        user.cod_disabled_at = now
        create_user_notification(
            db,
            user_id=user.id,
            title="Cash on Delivery Temporarily Disabled",
            title_hi="कैश ऑन डिलीवरी अस्थायी रूप से बंद",
            body=(
                f"Cash on Delivery has been disabled after 2 consecutive unjustified cancellations/refusals ({short_order}). "
                f"You can still place orders using online UPI, Card, or NetBanking."
            ),
            body_hi=(
                f"लगातार 2 बार बिना सही कारण ऑर्डर कैंसिल/मना करने ({short_order}) पर कैश ऑन डिलीवरी बंद कर दी गई है। "
                f"आप अभी भी UPI, कार्ड या नेटबैंकिंग से ऑनलाइन पेमेंट करके ऑर्डर कर सकते हैं।"
            ),
            notif_type="warning",
            reference_type="order" if order else "user",
            reference_id=order.id if order else user.id,
            metadata={"strike": 2, "cod_disabled": True, "expires_at": expires_at.isoformat()},
        )
    else:
        event_type = "ACCOUNT_RESTRICTED_3"
        offence_tier = 3
        user.cod_disabled = True
        if not user.cod_disabled_at:
            user.cod_disabled_at = now
            user.cod_disabled_reason = f"3+ consecutive abusive cancellations ({reason_code})"
        user.ordering_restricted = True
        if (getattr(user, "ordering_restriction_type", "NONE") or "NONE").upper() != "PERMANENT_ADMIN":
            user.ordering_restriction_type = "TEMPORARY_REVIEW"
        user.ordering_restriction_reason = (
            notes or f"Account flagged after {new_count} consecutive abusive cancellations/refusals for Super Admin review."
        )
        create_user_notification(
            db,
            user_id=user.id,
            title="New Order Placement Temporarily Restricted",
            title_hi="नए ऑर्डर करने पर अस्थायी रोक",
            body=(
                f"New orders are temporarily paused for review due to {new_count} consecutive unjustified cancellations/refusals. "
                f"You can still track active orders, receive refunds, and contact Support."
            ),
            body_hi=(
                f"लगातार {new_count} बार बिना सही कारण ऑर्डर कैंसिल/मना करने के कारण नए ऑर्डर पर अस्थायी रोक लगी है (समीक्षा जारी)। "
                f"आप अपने मौजूदा ऑर्डर, रिफंड और सहायता (Support) का उपयोग जारी रख सकते हैं।"
            ),
            notif_type="restriction",
            reference_type="user",
            reference_id=user.id,
            metadata={"strike": new_count, "ordering_restricted": True, "review_required": True},
        )
        # Alert Super Admins
        adm_res = await db.execute(select(User.id).where(User.role.in_(["admin", "super_admin"]), User.is_active == True))
        for (adm_id,) in adm_res.all():
            create_user_notification(
                db,
                user_id=adm_id,
                title=f"Customer Fraud Review Required: {user.name or user.phone}",
                title_hi=f"ग्राहक फ्रॉड समीक्षा आवश्यक: {user.name or user.phone}",
                body=f"Customer {user.phone} reached {new_count} consecutive abusive cancellations. Review & approve/restore in Users panel.",
                body_hi=f"ग्राहक {user.phone} ने लगातार {new_count} बार गलत तरीके से ऑर्डर कैंसिल किए हैं। यूजर्स पैनल में जांच करें।",
                notif_type="restriction",
                reference_type="user",
                reference_id=user.id,
                metadata={"customer_id": user.id, "consecutive_abusive_cancels": new_count},
            )

    log = CancellationAbuseLog(
        user_id=user.id,
        order_id=order.id if order else None,
        event_type=event_type,
        reason_code=reason_code,
        is_abusive=True,
        consecutive_count_after=new_count,
        offence_tier=offence_tier,
        evidence_json=json.dumps(evidence, ensure_ascii=False) if evidence else None,
        actor_id=actor_id,
        actor_role=actor_role,
        notes=notes,
        expires_at=expires_at if offence_tier < 3 else None,
    )
    db.add(log)
    return log


async def admin_apply_customer_override(
    db: AsyncSession,
    *,
    user: User,
    action: str,
    admin_user: User,
    notes: Optional[str] = None,
    restricted_days: Optional[int] = None,
) -> CancellationAbuseLog:
    """Super Admin control to restore COD/ordering, clear wrongful strikes, restrict or confirm permanent ban."""
    act = (action or "").upper()
    now = datetime.now(timezone.utc)
    if act == "CLEAR_WARNINGS":
        user.consecutive_abusive_cancels = 0
        user.warnings_count = 0
        user.last_cancel_warning_at = None
        event_type = "ADMIN_CLEARED_STRIKES"
        title_en, title_hi = "Cancellation Strikes Cleared", "कैंसिलेशन चेतावनी हटाई गई"
        body_en = "Super Admin cleared your cancellation warnings. No active strikes remain."
        body_hi = "सुपर एडमिन द्वारा आपकी कैंसिलेशन चेतावनियां हटा दी गई हैं।"
    elif act == "RESTORE_COD":
        user.cod_disabled = False
        user.cod_disabled_reason = None
        user.cod_disabled_at = None
        event_type = "ADMIN_RESTORED_COD"
        title_en, title_hi = "Cash on Delivery Restored", "कैश ऑन डिलीवरी चालू की गई"
        body_en = "Cash on Delivery has been restored on your account by Super Admin."
        body_hi = "सुपर एडमिन द्वारा आपके खाते पर कैश ऑन डिलीवरी फिर से चालू कर दी गई है।"
    elif act == "RESTORE_ALL":
        user.consecutive_abusive_cancels = 0
        user.warnings_count = 0
        user.last_cancel_warning_at = None
        user.cod_disabled = False
        user.cod_disabled_reason = None
        user.cod_disabled_at = None
        user.ordering_restricted = False
        user.ordering_restriction_type = "NONE"
        user.ordering_restriction_reason = None
        user.ordering_restricted_until = None
        event_type = "ADMIN_RESTORED_ORDERING"
        title_en, title_hi = "Account Ordering & COD Restored", "खाता और कैश ऑन डिलीवरी बहाल"
        body_en = "Super Admin restored full ordering and Cash on Delivery access on your account."
        body_hi = "सुपर एडमिन द्वारा आपका पूरा ऑर्डर और कैश ऑन डिलीवरी एक्सेस बहाल कर दिया गया है।"
    elif act == "DISABLE_COD":
        user.cod_disabled = True
        user.cod_disabled_at = now
        user.cod_disabled_reason = f"[ADMIN_LOCKED] {notes or 'Disabled by Super Admin after abuse review'}"
        event_type = "COD_DISABLED_2"
        title_en, title_hi = "Cash on Delivery Disabled", "कैश ऑन डिलीवरी बंद"
        body_en = "Cash on Delivery was disabled after order history review. Prepaid online orders remain active."
        body_hi = "ऑर्डर इतिहास की समीक्षा के बाद कैश ऑन डिलीवरी बंद की गई है। ऑनलाइन पेमेंट विकल्प चालू हैं।"
    elif act == "TEMP_RESTRICT":
        user.cod_disabled = True
        user.cod_disabled_at = user.cod_disabled_at or now
        user.ordering_restricted = True
        user.ordering_restriction_type = "TEMPORARY_REVIEW"
        user.ordering_restriction_reason = notes or "Temporary ordering restriction applied by Super Admin."
        user.ordering_restricted_until = now + timedelta(days=restricted_days) if restricted_days and restricted_days > 0 else None
        event_type = "ACCOUNT_RESTRICTED_3"
        title_en, title_hi = "Temporary Ordering Restriction Applied", "ऑर्डर करने पर अस्थायी रोक"
        body_en = user.ordering_restriction_reason
        body_hi = "समीक्षा के कारण नए ऑर्डर करने पर अस्थायी रोक लगाई गई है। आप मौजूदा ऑर्डर, रिफंड और सहायता देख सकते हैं।"
    elif act == "CONFIRM_PERMANENT_BAN":
        user.cod_disabled = True
        user.cod_disabled_at = user.cod_disabled_at or now
        user.ordering_restricted = True
        user.ordering_restriction_type = "PERMANENT_ADMIN"
        user.ordering_restriction_reason = notes or "Confirmed repeated abuse/fraud by Super Admin."
        user.ordering_restricted_until = None
        event_type = "ADMIN_CONFIRMED_PERMANENT"
        title_en, title_hi = "Account Ordering Permanently Restricted", "ऑर्डर करने पर स्थायी रोक"
        body_en = (
            "Your account has been permanently restricted from placing new orders following Super Admin fraud verification. "
            "You retain access to existing orders, active refunds, and support."
        )
        body_hi = (
            "सुपर एडमिन द्वारा बार-बार दुरुपयोग की पुष्टि के बाद नए ऑर्डर करने पर स्थायी रोक लगाई गई है। "
            "आपके मौजूदा ऑर्डर, रिफंड और सहायता (Support) खुले रहेंगे।"
        )
    else:
        raise ValueError(f"Unsupported customer override action: {action}")

    tier_map = {
        "ADMIN_CLEARED_STRIKES": 0,
        "ADMIN_RESTORED_COD": 0,
        "ADMIN_RESTORED_ORDERING": 0,
        "COD_DISABLED_2": 2,
        "ACCOUNT_RESTRICTED_3": 3,
        "ADMIN_CONFIRMED_PERMANENT": 4,
    }
    log = CancellationAbuseLog(
        user_id=user.id,
        event_type=event_type,
        reason_code=act,
        is_abusive=event_type in ("COD_DISABLED_2", "ACCOUNT_RESTRICTED_3", "ADMIN_CONFIRMED_PERMANENT"),
        consecutive_count_after=int(user.consecutive_abusive_cancels or 0),
        offence_tier=tier_map.get(event_type, 0),
        actor_id=admin_user.id,
        actor_role=admin_user.role or "admin",
        notes=notes or f"Super Admin override: {act}",
    )
    db.add(log)
    create_user_notification(
        db,
        user_id=user.id,
        title=title_en,
        title_hi=title_hi,
        body=body_en,
        body_hi=body_hi,
        notif_type="restriction" if tier_map.get(event_type, 0) >= 3 else "warning" if tier_map.get(event_type, 0) == 2 else "system",
        reference_type="user",
        reference_id=user.id,
    )
    db.add(
        AuditLog(
            actor_id=admin_user.id,
            actor_role=admin_user.role or "admin",
            actor_name=admin_user.name,
            action=f"CUSTOMER_FRAUD_{act}",
            target_type="user",
            target_id=user.id,
            details=notes or f"Applied {act} to customer {user.phone}",
        )
    )
    return log
