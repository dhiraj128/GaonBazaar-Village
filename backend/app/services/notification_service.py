from __future__ import annotations

import json
from typing import Any, Dict, Optional

from sqlalchemy.ext.asyncio import AsyncSession

from app.models.base import Notification


def create_user_notification(
    db: AsyncSession,
    *,
    user_id: Optional[str],
    title: str,
    body: str,
    title_hi: Optional[str] = None,
    body_hi: Optional[str] = None,
    notif_type: str = "system",
    reference_type: Optional[str] = None,
    reference_id: Optional[str] = None,
    metadata: Optional[Dict[str, Any]] = None,
) -> Optional[Notification]:
    """Create and stage an in-app Notification row with EN+HI copy and deep-link metadata."""
    if not user_id:
        return None
    notif = Notification(
        user_id=user_id,
        title=title[:200],
        title_hi=(title_hi or title)[:200],
        body=body,
        body_hi=body_hi or body,
        type=notif_type,
        reference_type=reference_type,
        reference_id=reference_id,
        is_read=False,
        metadata_json=json.dumps(metadata, ensure_ascii=False) if metadata else None,
    )
    db.add(notif)
    return notif


def format_refund_method_label(refund_method: Optional[str], lang: str = "en") -> str:
    method = (refund_method or "").upper()
    mapping = {
        "RAZORPAY_UPI": ("Original UPI Account", "मूल UPI अकाउंट"),
        "RAZORPAY_CARD": ("Original Debit/Credit Card", "मूल डेबिट/क्रेडिट कार्ड"),
        "RAZORPAY_NETBANKING": ("Original Bank Account (NetBanking)", "मूल बैंक अकाउंट (नेटबैंकिंग)"),
        "RAZORPAY_WALLET": ("Original Wallet", "मूल वॉलेट"),
        "RAZORPAY_EMI": ("Original EMI Card/Account", "मूल EMI अकाउंट"),
        "RAZORPAY_SOURCE": ("Original Online Payment Source", "मूल ऑनलाइन पेमेंट स्रोत"),
        "COD_MANUAL": ("Admin Manual COD Settlement", "एडमिन द्वारा मैनुअल COD रिफंड"),
    }
    en_val, hi_val = mapping.get(method, ("Original Payment Source", "मूल पेमेंट माध्यम"))
    return hi_val if lang == "hi" else en_val


def notify_refund_lifecycle(
    db: AsyncSession,
    *,
    customer_id: Optional[str],
    order_id: str,
    amount: float,
    status: str,
    refund_method: Optional[str] = None,
    gateway_refund_id: Optional[str] = None,
    timeline_note: Optional[str] = None,
    failure_reason: Optional[str] = None,
    return_request_id: Optional[str] = None,
) -> Optional[Notification]:
    """Emit clear EN+HI customer notification for refund approved/initiated/processed/failed."""
    status_u = (status or "").upper()
    short_order = order_id[:8].upper()
    method_en = format_refund_method_label(refund_method, "en")
    method_hi = format_refund_method_label(refund_method, "hi")
    ref_part_en = f" Ref: {gateway_refund_id}." if gateway_refund_id else ""
    ref_part_hi = f" रेफरेंस ID: {gateway_refund_id}।" if gateway_refund_id else ""
    timeline_en = timeline_note or "3-5 business days (UPI usually within 24 hours)"
    timeline_hi = (
        "आमतौर पर तुरंत से 24 घंटे (कार्ड/बैंक में 3-5 कार्यदिवस)"
        if "UPI" in (refund_method or "").upper()
        else "3-5 कार्यदिवस"
    )

    if status_u == "COMPLETED":
        title = f"Refund Completed: ₹{amount:.2f}"
        title_hi = f"रिफंड पूरा हुआ: ₹{amount:.2f}"
        body = (
            f"₹{amount:.2f} for Order #{short_order} has been credited/processed via {method_en}."
            f"{ref_part_en}"
        )
        body_hi = (
            f"ऑर्डर #{short_order} के लिए ₹{amount:.2f} का रिफंड आपके {method_hi} में भेज दिया गया है।"
            f"{ref_part_hi}"
        )
    elif status_u == "FAILED":
        title = f"Refund Attention Needed: ₹{amount:.2f}"
        title_hi = f"रिफंड में तकनीकी समस्या: ₹{amount:.2f}"
        reason_txt = f" Reason: {failure_reason}." if failure_reason else ""
        body = (
            f"Your ₹{amount:.2f} refund for Order #{short_order} could not complete via {method_en}.{reason_txt} "
            f"Our team is notified to retry—no bank details needed again."
        )
        body_hi = (
            f"ऑर्डर #{short_order} का ₹{amount:.2f} रिफंड {method_hi} में पूरा नहीं हो सका। "
            f"हमारी टीम इसे दोबारा प्रोसेस करेगी, आपको दोबारा बैंक या UPI डिटेल देने की ज़रूरत नहीं है।"
        )
    elif status_u == "PROCESSING":
        title = f"Refund Approved & Initiated: ₹{amount:.2f}"
        title_hi = f"रिफंड मंजूर और शुरू: ₹{amount:.2f}"
        body = (
            f"Your refund of ₹{amount:.2f} for Order #{short_order} has been initiated to {method_en}.{ref_part_en} "
            f"Expected timeline: {timeline_en}."
        )
        body_hi = (
            f"ऑर्डर #{short_order} का ₹{amount:.2f} रिफंड मंजूर होकर आपके {method_hi} में भेज दिया गया है।{ref_part_hi} "
            f"संभावित समय: {timeline_hi}।"
        )
    else:
        title = f"Refund Approved: ₹{amount:.2f}"
        title_hi = f"रिफंड मंजूर: ₹{amount:.2f}"
        body = (
            f"Your refund of ₹{amount:.2f} for Order #{short_order} is approved via {method_en}. "
            f"Expected timeline: {timeline_en}."
        )
        body_hi = (
            f"ऑर्डर #{short_order} के लिए ₹{amount:.2f} का रिफंड ({method_hi}) मंजूर हो गया है। "
            f"संभावित समय: {timeline_hi}।"
        )

    return create_user_notification(
        db,
        user_id=customer_id,
        title=title,
        title_hi=title_hi,
        body=body,
        body_hi=body_hi,
        notif_type="refund",
        reference_type="return_request" if return_request_id else "order",
        reference_id=return_request_id or order_id,
        metadata={
            "order_id": order_id,
            "return_request_id": return_request_id,
            "amount": round(float(amount), 2),
            "status": status_u,
            "refund_method": refund_method,
            "gateway_refund_id": gateway_refund_id,
            "timeline": timeline_en,
        },
    )
