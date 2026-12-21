"""Daily IST voice minutes, global turns ceiling, text cap & upstream 429 guard for Bolo."""
from datetime import date, datetime, time, timedelta, timezone
from typing import Any, Dict, Optional
import uuid

from sqlalchemy import func
from sqlalchemy.dialects.postgresql import insert as postgresql_insert
from sqlalchemy.dialects.sqlite import insert as sqlite_insert
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.future import select

from app.core.config import settings
from app.models.base import AIConversationUsage

try:
    from zoneinfo import ZoneInfo
    IST_TZ = ZoneInfo("Asia/Kolkata")
except Exception:  # pragma: no cover
    IST_TZ = timezone(timedelta(hours=5, minutes=30))

_STALE_SESSION_HEARTBEAT_SECONDS = 45
_MAX_COMMIT_STEP_SECONDS = 60

# Process-level circuit breaker when upstream free-tier API returns 429 / RESOURCE_EXHAUSTED.
# Automatically clears when the IST calendar date rolls over to tomorrow.
_VOICE_PAUSED_IST_DATE: Optional[date] = None
_VOICE_PAUSED_REASON: Optional[str] = None

# Process-level Sarvam character spend guard per IST calendar day (default 5000 chars ~₹10/day).
_SARVAM_CHARS_IST_DATE: Optional[date] = None
_SARVAM_CHARS_USED: int = 0
SARVAM_COST_PER_CHAR_INR: float = 0.002


def estimate_sarvam_cost_inr(chars: int) -> float:
    return round(max(0, int(chars)) * SARVAM_COST_PER_CHAR_INR, 4)


def get_sarvam_chars_used_today() -> int:
    global _SARVAM_CHARS_IST_DATE, _SARVAM_CHARS_USED
    today = current_ist_date()
    if _SARVAM_CHARS_IST_DATE != today:
        _SARVAM_CHARS_IST_DATE = today
        _SARVAM_CHARS_USED = 0
    return _SARVAM_CHARS_USED


def can_spend_sarvam_chars(chars: int) -> tuple[bool, int, int]:
    used = get_sarvam_chars_used_today()
    cap = settings.RESOLVED_BOLO_SARVAM_DAILY_CHAR_CAP
    if cap <= 0:
        return False, used, cap
    return (used + max(0, int(chars))) <= cap, used, cap


def record_sarvam_chars(chars: int) -> int:
    global _SARVAM_CHARS_IST_DATE, _SARVAM_CHARS_USED
    today = current_ist_date()
    if _SARVAM_CHARS_IST_DATE != today:
        _SARVAM_CHARS_IST_DATE = today
        _SARVAM_CHARS_USED = 0
    _SARVAM_CHARS_USED += max(0, int(chars))
    return _SARVAM_CHARS_USED


def reset_sarvam_chars_usage() -> None:
    global _SARVAM_CHARS_IST_DATE, _SARVAM_CHARS_USED
    _SARVAM_CHARS_IST_DATE = None
    _SARVAM_CHARS_USED = 0


def current_ist_now() -> datetime:
    return datetime.now(IST_TZ)


def current_ist_date() -> date:
    return current_ist_now().date()


def next_ist_midnight_utc(usage_day: Optional[date] = None) -> datetime:
    day = usage_day or current_ist_date()
    next_midnight_ist = datetime.combine(day + timedelta(days=1), time.min, tzinfo=IST_TZ)
    return next_midnight_ist.astimezone(timezone.utc)


def mark_voice_paused_for_day(reason: str = "upstream_429") -> None:
    global _VOICE_PAUSED_IST_DATE, _VOICE_PAUSED_REASON
    _VOICE_PAUSED_IST_DATE = current_ist_date()
    _VOICE_PAUSED_REASON = reason


def clear_voice_daily_pause() -> None:
    global _VOICE_PAUSED_IST_DATE, _VOICE_PAUSED_REASON
    _VOICE_PAUSED_IST_DATE = None
    _VOICE_PAUSED_REASON = None


def is_voice_paused_for_day() -> bool:
    return _VOICE_PAUSED_IST_DATE == current_ist_date()


def get_voice_pause_reason() -> Optional[str]:
    return _VOICE_PAUSED_REASON if is_voice_paused_for_day() else None


def build_limit_reached_payload(
    *,
    reason: str = "daily_voice_limit",
    usage: Optional[Dict[str, Any]] = None,
) -> Dict[str, Any]:
    today_ist = current_ist_date()
    reset_utc = next_ist_midnight_utc(today_ist)
    reset_ist = reset_utc.astimezone(IST_TZ)
    if reason == "text_daily_limit":
        msg_en = (
            "Today's Bolo chat limit is reached. It resets tomorrow at 12:00 AM IST — "
            "you can continue browsing, searching, and ordering normally."
        )
        msg_hi = (
            "आज की बोलो चैट सीमा पूरी हो गई है। यह कल रात 12:00 बजे रीसेट होगी — "
            "आप सामान्य रूप से सर्च और ऑर्डर कर सकते हैं।"
        )
    elif reason == "upstream_429":
        msg_en = (
            "Bolo voice is paused for today because the free-tier limit was reached. "
            "It resets tomorrow — typing, search, and orders stay active."
        )
        msg_hi = (
            "मुफ़्त कोटा पूरा होने के कारण बोलो वॉइस आज के लिए रोकी गई है। "
            "यह कल रीसेट होगी — लिखकर चैट, सर्च और ऑर्डर चालू हैं।"
        )
    elif reason == "global_daily_turns":
        msg_en = (
            "Bolo has reached today's pilot limit. It resets tomorrow — "
            "search, cart, and orders stay active."
        )
        msg_hi = (
            "बोलो की आज की पायलट सीमा पूरी हो गई है। यह कल रीसेट होगी — "
            "सर्च, कार्ट और ऑर्डर चालू हैं।"
        )
    else:
        msg_en = (
            "Today's Bolo voice limit is reached. It resets tomorrow at 12:00 AM IST — "
            "you can keep typing, searching, and ordering normally."
        )
        msg_hi = (
            "आज की बोलो वॉइस सीमा पूरी हो गई है। यह कल रात 12:00 बजे रीसेट होगी — "
            "आप लिखकर चैट, सर्च और ऑर्डर जारी रख सकते हैं।"
        )
    return {
        "code": "limit_reached",
        "limit_reached": True,
        "reason": reason,
        "message_en": msg_en,
        "message_hi": msg_hi,
        "detail": msg_en,
        "resets_at_utc": reset_utc.isoformat(),
        "resets_at_ist": reset_ist.isoformat(),
        "text_fallback_active": reason != "text_daily_limit",
        "usage": usage or {},
    }


async def get_global_daily_turns(db: AsyncSession) -> int:
    today_ist = current_ist_date()
    res = await db.execute(
        select(func.coalesce(func.sum(AIConversationUsage.request_count), 0)).where(
            AIConversationUsage.usage_date == today_ist
        )
    )
    return int(res.scalar() or 0)


async def _ensure_usage_row(user_id: str, db: AsyncSession) -> AIConversationUsage:
    today_ist = current_ist_date()
    res = await db.execute(
        select(AIConversationUsage).where(AIConversationUsage.user_id == user_id)
    )
    row = res.scalars().first()
    if row is None:
        dialect = db.get_bind().dialect.name
        ins = sqlite_insert(AIConversationUsage) if dialect == "sqlite" else postgresql_insert(AIConversationUsage)
        stmt = ins.values(
            user_id=user_id,
            usage_date=today_ist,
            request_count=0,
            active_voice_seconds=0,
        ).on_conflict_do_nothing(index_elements=[AIConversationUsage.__table__.c.user_id])
        await db.execute(stmt)
        await db.commit()
        res = await db.execute(
            select(AIConversationUsage).where(AIConversationUsage.user_id == user_id)
        )
        row = res.scalars().first()

    if row is not None and row.usage_date != today_ist:
        row.usage_date = today_ist
        row.request_count = 0
        row.active_voice_seconds = 0
        row.last_warning_at = None
        row.active_session_id = None
        row.active_session_heartbeat_at = None
        await db.commit()
        await db.refresh(row)

    return row


def format_usage_status(row: AIConversationUsage) -> Dict[str, Any]:
    limit_sec = settings.RESOLVED_BOLO_DAILY_VOICE_SECONDS
    warn_sec = max(60, min(limit_sec // 2, int(settings.BOLO_LOW_ALLOWANCE_WARNING_SECONDS or 120)))
    today_ist = current_ist_date()
    used_sec = int(row.active_voice_seconds or 0) if row.usage_date == today_ist else 0
    used_turns = int(row.request_count or 0) if row.usage_date == today_ist else 0
    remaining_sec = max(0, limit_sec - used_sec)
    paused = is_voice_paused_for_day()
    next_midnight_utc = next_ist_midnight_utc(today_ist)
    next_midnight_ist = next_midnight_utc.astimezone(IST_TZ)
    return {
        "usage_date_ist": today_ist.isoformat(),
        "daily_limit_seconds": limit_sec,
        "daily_voice_minutes": limit_sec // 60,
        "silence_timeout_sec": settings.RESOLVED_BOLO_SILENCE_TIMEOUT_SEC,
        "global_daily_turns_limit": settings.RESOLVED_BOLO_GLOBAL_DAILY_TURNS,
        "text_daily_limit": settings.RESOLVED_BOLO_TEXT_DAILY_LIMIT,
        "used_seconds": used_sec,
        "used_turns": used_turns,
        "remaining_seconds": 0 if paused else remaining_sec,
        "warning_threshold_seconds": warn_sec,
        "warning_5min": (not paused) and (0 < remaining_sec <= warn_sec),
        "limit_reached": paused or remaining_sec <= 0,
        "voice_paused_for_day": paused,
        "voice_pause_reason": get_voice_pause_reason(),
        "reset_at_utc": next_midnight_utc.isoformat(),
        "reset_at_ist": next_midnight_ist.isoformat(),
        "active_session_id": row.active_session_id,
    }


async def get_voice_usage_status(user_id: str, db: AsyncSession) -> Dict[str, Any]:
    row = await _ensure_usage_row(user_id, db)
    return format_usage_status(row)


async def acquire_voice_session(
    user_id: str,
    db: AsyncSession,
    *,
    requested_session_id: Optional[str] = None,
    replace_stale_only: bool = True,
) -> Dict[str, Any]:
    """
    Reserves single-active-session lock and checks daily IST voice allowance.
    Does NOT deduct seconds yet — failed connections cost 0 seconds.
    """
    row = await _ensure_usage_row(user_id, db)
    status = format_usage_status(row)
    if status["limit_reached"]:
        return {
            "ok": False,
            "reason": status["voice_pause_reason"] or "limit_reached",
            **status,
        }

    now_utc = datetime.now(timezone.utc)
    if row.active_session_id and row.active_session_id != requested_session_id:
        hb = row.active_session_heartbeat_at
        if hb is not None and hb.tzinfo is None:
            hb = hb.replace(tzinfo=timezone.utc)
        is_fresh = hb is not None and (now_utc - hb).total_seconds() < _STALE_SESSION_HEARTBEAT_SECONDS
        if is_fresh and replace_stale_only:
            return {"ok": False, "reason": "concurrent_session", **status}

    session_id = (requested_session_id or uuid.uuid4().hex)[:64]
    row.active_session_id = session_id
    row.active_session_heartbeat_at = now_utc
    await db.commit()
    await db.refresh(row)
    out = format_usage_status(row)
    out.update({"ok": True, "session_id": session_id})
    return out


async def commit_voice_seconds(
    user_id: str,
    session_id: str,
    elapsed_seconds: int,
    db: AsyncSession,
) -> Dict[str, Any]:
    """Accrues only active conversation seconds after successful audio exchange."""
    row = await _ensure_usage_row(user_id, db)
    if row.active_session_id and row.active_session_id != session_id:
        status = format_usage_status(row)
        return {"ok": False, "reason": "session_superseded", **status}

    now_utc = datetime.now(timezone.utc)
    delta = max(0, min(int(elapsed_seconds), _MAX_COMMIT_STEP_SECONDS))
    limit_sec = settings.RESOLVED_BOLO_DAILY_VOICE_SECONDS
    row.active_voice_seconds = min(limit_sec, int(row.active_voice_seconds or 0) + delta)
    row.active_session_id = session_id
    row.active_session_heartbeat_at = now_utc
    warn_sec = max(60, min(limit_sec // 2, int(settings.BOLO_LOW_ALLOWANCE_WARNING_SECONDS or 120)))
    remaining = max(0, limit_sec - int(row.active_voice_seconds or 0))
    should_emit_warning = False
    if 0 < remaining <= warn_sec and row.last_warning_at is None:
        row.last_warning_at = now_utc
        should_emit_warning = True
    await db.commit()
    await db.refresh(row)
    out = format_usage_status(row)
    out.update({"ok": not out["limit_reached"], "emit_5min_warning": should_emit_warning})
    return out


async def commit_voice_turn_seconds(
    user_id: str,
    elapsed_seconds: int,
    db: AsyncSession,
) -> Dict[str, Any]:
    """Accrues active voice-turn audio duration for free_hybrid STT turns (no browsing penalty)."""
    row = await _ensure_usage_row(user_id, db)
    delta = max(0, min(int(elapsed_seconds), _MAX_COMMIT_STEP_SECONDS))
    limit_sec = settings.RESOLVED_BOLO_DAILY_VOICE_SECONDS
    row.active_voice_seconds = min(limit_sec, int(row.active_voice_seconds or 0) + delta)
    await db.commit()
    await db.refresh(row)
    return format_usage_status(row)


async def release_voice_session(
    user_id: str,
    session_id: str,
    db: AsyncSession,
) -> None:
    res = await db.execute(
        select(AIConversationUsage).where(AIConversationUsage.user_id == user_id)
    )
    row = res.scalars().first()
    if row is not None and row.active_session_id == session_id:
        row.active_session_id = None
        row.active_session_heartbeat_at = None
        await db.commit()
