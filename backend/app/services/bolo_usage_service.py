"""Daily IST 30-minute voice allowance & single-active-session guard for Bolo."""
from datetime import date, datetime, time, timedelta, timezone
from typing import Any, Dict, Optional
import uuid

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
_MAX_COMMIT_STEP_SECONDS = 30


def current_ist_now() -> datetime:
    return datetime.now(IST_TZ)


def current_ist_date() -> date:
    return current_ist_now().date()


def next_ist_midnight_utc(usage_day: Optional[date] = None) -> datetime:
    day = usage_day or current_ist_date()
    next_midnight_ist = datetime.combine(day + timedelta(days=1), time.min, tzinfo=IST_TZ)
    return next_midnight_ist.astimezone(timezone.utc)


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
    limit_sec = max(60, int(settings.BOLO_DAILY_VOICE_SECONDS_LIMIT or 1800))
    warn_sec = max(60, int(settings.BOLO_LOW_ALLOWANCE_WARNING_SECONDS or 300))
    today_ist = current_ist_date()
    used_sec = int(row.active_voice_seconds or 0) if row.usage_date == today_ist else 0
    remaining_sec = max(0, limit_sec - used_sec)
    next_midnight_utc = next_ist_midnight_utc(today_ist)
    next_midnight_ist = next_midnight_utc.astimezone(IST_TZ)
    return {
        "usage_date_ist": today_ist.isoformat(),
        "daily_limit_seconds": limit_sec,
        "used_seconds": used_sec,
        "remaining_seconds": remaining_sec,
        "warning_threshold_seconds": warn_sec,
        "warning_5min": 0 < remaining_sec <= warn_sec,
        "limit_reached": remaining_sec <= 0,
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
    Reserves single-active-session lock and checks 30-min IST daily allowance.
    Does NOT deduct seconds yet — failed connections cost 0 seconds.
    """
    row = await _ensure_usage_row(user_id, db)
    status = format_usage_status(row)
    if status["limit_reached"]:
        return {"ok": False, "reason": "limit_reached", **status}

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
    limit_sec = max(60, int(settings.BOLO_DAILY_VOICE_SECONDS_LIMIT or 1800))
    row.active_voice_seconds = min(limit_sec, int(row.active_voice_seconds or 0) + delta)
    row.active_session_id = session_id
    row.active_session_heartbeat_at = now_utc
    warn_sec = max(60, int(settings.BOLO_LOW_ALLOWANCE_WARNING_SECONDS or 300))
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
