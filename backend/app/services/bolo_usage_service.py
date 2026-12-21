"""Daily IST voice minutes, global turns ceiling, text cap & upstream 429 guard for Bolo."""
import asyncio
from datetime import date, datetime, time, timedelta, timezone
import logging
import time as _mono_time
from typing import Any, Callable, Dict, Optional
import uuid
import weakref

from sqlalchemy import case, func, or_
from sqlalchemy.dialects.postgresql import insert as postgresql_insert
from sqlalchemy.dialects.sqlite import insert as sqlite_insert
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.future import select

from app.core.config import settings
from app.models.base import AIConversationUsage, User

logger = logging.getLogger("gaonbazaar.bolo.usage")

try:
    from zoneinfo import ZoneInfo
    IST_TZ = ZoneInfo("Asia/Kolkata")
except Exception:  # pragma: no cover
    IST_TZ = timezone(timedelta(hours=5, minutes=30))

_STALE_SESSION_HEARTBEAT_SECONDS = 45
_MAX_COMMIT_STEP_SECONDS = 60

# Tracked background tasks so asyncio never drops references or leaks silent exceptions.
_BACKGROUND_TASKS: set[asyncio.Task] = set()

# Process-level customer active/validity TTL cache (5 min) to avoid cross-region DB hits per turn.
_CUSTOMER_ACTIVE_TTL_SEC = 300.0
_CUSTOMER_ACTIVE_CACHE: Dict[str, tuple[bool, float]] = {}

# Process-level IST-day quota cache initialized once from DB on first hit after boot / midnight rollover.
_QUOTA_SYNC_INTERVAL_SEC = 120.0
_QUOTA_IST_DATE: Optional[date] = None
_QUOTA_INITIALIZED: bool = False
_QUOTA_LAST_SYNC_MONO: float = 0.0
_QUOTA_GLOBAL_TURNS: int = 0
_QUOTA_USER_TURNS: Dict[str, int] = {}
_QUOTA_USER_SECS: Dict[str, int] = {}
_QUOTA_INIT_LOCKS: "weakref.WeakKeyDictionary[asyncio.AbstractEventLoop, asyncio.Lock]" = (
    weakref.WeakKeyDictionary()
)


def _get_quota_init_lock() -> asyncio.Lock:
    loop = asyncio.get_running_loop()
    lock = _QUOTA_INIT_LOCKS.get(loop)
    if lock is None:
        lock = asyncio.Lock()
        _QUOTA_INIT_LOCKS[loop] = lock
    return lock


def track_background_task(coro: Any, label: str = "bolo_bg") -> asyncio.Task:
    """Runs a coroutine in the background with a strong task reference and exception logging."""
    task = asyncio.create_task(coro, name=label)
    _BACKGROUND_TASKS.add(task)

    def _on_done(t: asyncio.Task) -> None:
        _BACKGROUND_TASKS.discard(t)
        if t.cancelled():
            return
        exc = t.exception()
        if exc is not None:
            logger.warning("[Bolo BG] task=%s failed: %s: %s", label, type(exc).__name__, str(exc)[:200])

    task.add_done_callback(_on_done)
    return task


async def drain_bolo_background_tasks(timeout_sec: float = 2.0) -> None:
    """Test/shutdown helper to wait for pending background quota/seconds flushes."""
    pending = [t for t in list(_BACKGROUND_TASKS) if not t.done()]
    if not pending:
        return
    try:
        await asyncio.wait_for(asyncio.gather(*pending, return_exceptions=True), timeout=timeout_sec)
    except Exception:
        pass


def get_cached_user_active(user_id: str) -> Optional[bool]:
    entry = _CUSTOMER_ACTIVE_CACHE.get(user_id)
    if entry is None:
        return None
    is_active, exp = entry
    if _mono_time.monotonic() >= exp:
        _CUSTOMER_ACTIVE_CACHE.pop(user_id, None)
        return None
    return is_active


def set_cached_user_active(user_id: str, is_active: bool) -> None:
    if len(_CUSTOMER_ACTIVE_CACHE) >= 2000:
        _CUSTOMER_ACTIVE_CACHE.pop(next(iter(_CUSTOMER_ACTIVE_CACHE)))
    _CUSTOMER_ACTIVE_CACHE[user_id] = (bool(is_active), _mono_time.monotonic() + _CUSTOMER_ACTIVE_TTL_SEC)


def reset_quota_cache() -> None:
    """Resets in-memory quota & customer active caches (used in tests and IST rollover)."""
    global _QUOTA_IST_DATE, _QUOTA_INITIALIZED, _QUOTA_LAST_SYNC_MONO, _QUOTA_GLOBAL_TURNS
    _QUOTA_IST_DATE = None
    _QUOTA_INITIALIZED = False
    _QUOTA_LAST_SYNC_MONO = 0.0
    _QUOTA_GLOBAL_TURNS = 0
    _QUOTA_USER_TURNS.clear()
    _QUOTA_USER_SECS.clear()
    _CUSTOMER_ACTIVE_CACHE.clear()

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


# Lightweight IST-day process telemetry (zero DB migration) for owner tracking & admin summary.
_TELEMETRY_IST_DATE: Optional[date] = None
_TELEMETRY_COUNTERS: Dict[str, Any] = {}


def _ensure_telemetry_day() -> Dict[str, Any]:
    global _TELEMETRY_IST_DATE, _TELEMETRY_COUNTERS
    today = current_ist_date()
    if _TELEMETRY_IST_DATE != today or not _TELEMETRY_COUNTERS:
        _TELEMETRY_IST_DATE = today
        _TELEMETRY_COUNTERS = {
            "ist_date": today.isoformat(),
            "total_turns": 0,
            "error_count": 0,
            "fallback_count": 0,
            "stt_ms_sum": 0,
            "stt_count": 0,
            "llm_ms_sum": 0,
            "llm_count": 0,
            "tts_ms_sum": 0,
            "tts_count": 0,
            "total_tts_chars": 0,
            "total_mp3_bytes": 0,
            "total_wav_bytes": 0,
            "last_fallback_reason": "",
        }
    return _TELEMETRY_COUNTERS


def record_bolo_turn_telemetry(
    *,
    is_turn: bool = False,
    is_error: bool = False,
    fallback_reason: str = "",
    stt_ms: int = 0,
    llm_ms: int = 0,
    tts_ms: int = 0,
    tts_chars: int = 0,
    mp3_bytes: int = 0,
    wav_bytes: int = 0,
) -> Dict[str, Any]:
    c = _ensure_telemetry_day()
    if is_turn:
        c["total_turns"] += 1
    if is_error:
        c["error_count"] += 1
    if fallback_reason:
        c["fallback_count"] += 1
        c["last_fallback_reason"] = str(fallback_reason)[:160]
    if stt_ms > 0:
        c["stt_ms_sum"] += int(stt_ms)
        c["stt_count"] += 1
    if llm_ms > 0:
        c["llm_ms_sum"] += int(llm_ms)
        c["llm_count"] += 1
    if tts_ms > 0:
        c["tts_ms_sum"] += int(tts_ms)
        c["tts_count"] += 1
    if tts_chars > 0:
        c["total_tts_chars"] += int(tts_chars)
    if mp3_bytes > 0:
        c["total_mp3_bytes"] += int(mp3_bytes)
    if wav_bytes > 0:
        c["total_wav_bytes"] += int(wav_bytes)
    return get_bolo_daily_telemetry_summary()


def get_bolo_daily_telemetry_summary() -> Dict[str, Any]:
    c = _ensure_telemetry_day()
    sarvam_used = get_sarvam_chars_used_today()
    sarvam_cap = settings.RESOLVED_BOLO_SARVAM_DAILY_CHAR_CAP
    return {
        "ist_date": c["ist_date"],
        "total_turns": c["total_turns"],
        "error_count": c["error_count"],
        "fallback_count": c["fallback_count"],
        "avg_stt_ms": int(c["stt_ms_sum"] / c["stt_count"]) if c["stt_count"] else 0,
        "avg_llm_ms": int(c["llm_ms_sum"] / c["llm_count"]) if c["llm_count"] else 0,
        "avg_tts_ms": int(c["tts_ms_sum"] / c["tts_count"]) if c["tts_count"] else 0,
        "total_tts_chars": c["total_tts_chars"],
        "total_mp3_bytes": c["total_mp3_bytes"],
        "total_wav_bytes": c["total_wav_bytes"],
        "ist_day_sarvam_chars": sarvam_used,
        "sarvam_daily_char_cap": sarvam_cap,
        "est_cost_inr": estimate_sarvam_cost_inr(sarvam_used),
        "last_fallback_reason": c["last_fallback_reason"],
    }


def reset_bolo_daily_telemetry() -> None:
    global _TELEMETRY_IST_DATE, _TELEMETRY_COUNTERS
    _TELEMETRY_IST_DATE = None
    _TELEMETRY_COUNTERS = {}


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


def _roll_quota_day_if_needed() -> date:
    global _QUOTA_IST_DATE, _QUOTA_INITIALIZED, _QUOTA_LAST_SYNC_MONO, _QUOTA_GLOBAL_TURNS
    today = current_ist_date()
    if _QUOTA_IST_DATE != today:
        _QUOTA_IST_DATE = today
        _QUOTA_INITIALIZED = False
        _QUOTA_LAST_SYNC_MONO = 0.0
        _QUOTA_GLOBAL_TURNS = 0
        _QUOTA_USER_TURNS.clear()
        _QUOTA_USER_SECS.clear()
    return today


async def ensure_quota_cache_loaded(
    db: AsyncSession,
    *,
    force: bool = False,
) -> None:
    """Initializes/reconciles IST-day global & per-user counters from DB once per boot/day/interval."""
    global _QUOTA_INITIALIZED, _QUOTA_LAST_SYNC_MONO, _QUOTA_GLOBAL_TURNS
    today = _roll_quota_day_if_needed()
    now_mono = _mono_time.monotonic()
    if _QUOTA_INITIALIZED and not force and (now_mono - _QUOTA_LAST_SYNC_MONO) < _QUOTA_SYNC_INTERVAL_SEC:
        return
    async with _get_quota_init_lock():
        today = _roll_quota_day_if_needed()
        now_mono = _mono_time.monotonic()
        if _QUOTA_INITIALIZED and not force and (now_mono - _QUOTA_LAST_SYNC_MONO) < _QUOTA_SYNC_INTERVAL_SEC:
            return
        res = await db.execute(
            select(
                AIConversationUsage.user_id,
                AIConversationUsage.request_count,
                AIConversationUsage.active_voice_seconds,
            ).where(AIConversationUsage.usage_date == today)
        )
        rows = res.all()
        db_total = 0
        for uid, req_cnt, sec_cnt in rows:
            u = str(uid)
            rc = int(req_cnt or 0)
            sc = int(sec_cnt or 0)
            db_total += rc
            _QUOTA_USER_TURNS[u] = max(_QUOTA_USER_TURNS.get(u, 0), rc)
            _QUOTA_USER_SECS[u] = max(_QUOTA_USER_SECS.get(u, 0), sc)
        _QUOTA_GLOBAL_TURNS = max(_QUOTA_GLOBAL_TURNS, db_total)
        _QUOTA_INITIALIZED = True
        _QUOTA_LAST_SYNC_MONO = _mono_time.monotonic()


def _format_cached_usage_status(user_id: str) -> Dict[str, Any]:
    limit_sec = settings.RESOLVED_BOLO_DAILY_VOICE_SECONDS
    warn_sec = max(60, min(limit_sec // 2, int(settings.BOLO_LOW_ALLOWANCE_WARNING_SECONDS or 120)))
    today_ist = _roll_quota_day_if_needed()
    used_sec = int(_QUOTA_USER_SECS.get(user_id, 0))
    used_turns = int(_QUOTA_USER_TURNS.get(user_id, 0))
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
        "global_daily_turns_used": _QUOTA_GLOBAL_TURNS,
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
    }


async def _reconcile_quota_bg(db_factory: Callable[[], AsyncSession]) -> None:
    async with db_factory() as bg_db:
        try:
            await ensure_quota_cache_loaded(bg_db, force=True)
        except Exception as exc:
            logger.warning("[Bolo Quota BG] reconcile failed: %s: %s", type(exc).__name__, str(exc)[:160])
        finally:
            if bg_db.in_transaction():
                await bg_db.rollback()
            await bg_db.close()


async def _flush_quota_increment_bg(
    user_id: str,
    usage_date: date,
    daily_limit: int,
    db_factory: Callable[[], AsyncSession],
) -> None:
    global _QUOTA_INITIALIZED
    async with db_factory() as bg_db:
        try:
            dialect = bg_db.get_bind().dialect.name
            usage_insert = sqlite_insert(AIConversationUsage) if dialect == "sqlite" else postgresql_insert(AIConversationUsage)
            usage_table = AIConversationUsage.__table__
            stmt = usage_insert.values(
                user_id=user_id,
                usage_date=usage_date,
                request_count=1,
                active_voice_seconds=0,
            ).on_conflict_do_update(
                index_elements=[usage_table.c.user_id],
                set_={
                    "usage_date": usage_date,
                    "request_count": case(
                        (usage_table.c.usage_date == usage_date, usage_table.c.request_count + 1),
                        else_=1,
                    ),
                    "active_voice_seconds": case(
                        (usage_table.c.usage_date == usage_date, usage_table.c.active_voice_seconds),
                        else_=0,
                    ),
                },
                where=or_(
                    usage_table.c.usage_date != usage_date,
                    usage_table.c.request_count < daily_limit,
                ),
            )
            await bg_db.execute(stmt)
            await bg_db.commit()
        except Exception as exc:
            # Force re-sync on next hit if DB write failed so restarts & limits stay accurate.
            _QUOTA_INITIALIZED = False
            logger.warning("[Bolo Quota BG] flush increment failed user=%s: %s: %s", user_id[:16], type(exc).__name__, str(exc)[:180])
            if bg_db.in_transaction():
                await bg_db.rollback()
        finally:
            await bg_db.close()


async def _commit_voice_turn_seconds_bg(
    user_id: str,
    delta_seconds: int,
    db_factory: Callable[[], AsyncSession],
) -> None:
    global _QUOTA_INITIALIZED
    async with db_factory() as bg_db:
        try:
            row = await _ensure_usage_row(user_id, bg_db)
            limit_sec = settings.RESOLVED_BOLO_DAILY_VOICE_SECONDS
            row.active_voice_seconds = min(limit_sec, int(row.active_voice_seconds or 0) + delta_seconds)
            await bg_db.commit()
            _QUOTA_USER_SECS[user_id] = max(_QUOTA_USER_SECS.get(user_id, 0), int(row.active_voice_seconds or 0))
        except Exception as exc:
            _QUOTA_INITIALIZED = False
            logger.warning("[Bolo Quota BG] commit_voice_turn_seconds failed user=%s: %s: %s", user_id[:16], type(exc).__name__, str(exc)[:180])
            if bg_db.in_transaction():
                await bg_db.rollback()
        finally:
            await bg_db.close()


async def get_voice_usage_status_fast(
    user_id: str,
    *,
    db_factory: Callable[[], AsyncSession],
) -> Dict[str, Any]:
    """Returns daily usage status from IST-day in-memory cache (1 DB load per boot/day)."""
    _roll_quota_day_if_needed()
    if not _QUOTA_INITIALIZED:
        async with db_factory() as init_db:
            try:
                await ensure_quota_cache_loaded(init_db)
            finally:
                if init_db.in_transaction():
                    await init_db.rollback()
                await init_db.close()
    elif (_mono_time.monotonic() - _QUOTA_LAST_SYNC_MONO) >= _QUOTA_SYNC_INTERVAL_SEC:
        track_background_task(_reconcile_quota_bg(db_factory), "bolo_quota_reconcile")
    return _format_cached_usage_status(user_id)


def schedule_commit_voice_turn_seconds_bg(
    user_id: str,
    elapsed_seconds: int,
    *,
    db_factory: Callable[[], AsyncSession],
) -> Dict[str, Any]:
    """Updates voice seconds atomically in memory & persists asynchronously on a fresh DB session."""
    _roll_quota_day_if_needed()
    delta = max(0, min(int(elapsed_seconds), _MAX_COMMIT_STEP_SECONDS))
    limit_sec = settings.RESOLVED_BOLO_DAILY_VOICE_SECONDS
    _QUOTA_USER_SECS[user_id] = min(limit_sec, int(_QUOTA_USER_SECS.get(user_id, 0)) + delta)
    if delta > 0:
        track_background_task(
            _commit_voice_turn_seconds_bg(user_id, delta, db_factory),
            "bolo_commit_voice_secs",
        )
    return _format_cached_usage_status(user_id)


async def reserve_ai_quota_fast(
    user_id: str,
    *,
    input_mode: str = "voice",
    db_factory: Callable[[], AsyncSession],
) -> tuple[bool, str, Dict[str, Any]]:
    """
    Fast synchronous-in-memory quota check & atomic increment backed by async DB flush.
    Returns `(allowed, reason, meta)` where `reason` is '' or 'inactive_customer' |
    'global_daily_turns' | 'text_daily_limit' | 'daily_voice_limit'.
    """
    global _QUOTA_GLOBAL_TURNS
    today = _roll_quota_day_if_needed()
    cached_active = get_cached_user_active(user_id)
    if cached_active is None or not _QUOTA_INITIALIZED:
        async with db_factory() as init_db:
            try:
                if not _QUOTA_INITIALIZED:
                    await ensure_quota_cache_loaded(init_db)
                if cached_active is None:
                    u_row = (await init_db.execute(select(User.is_active).where(User.id == user_id))).first()
                    is_act = True if u_row is None else bool(u_row[0])
                    set_cached_user_active(user_id, is_act)
                    cached_active = is_act
            finally:
                if init_db.in_transaction():
                    await init_db.rollback()
                await init_db.close()
    elif (_mono_time.monotonic() - _QUOTA_LAST_SYNC_MONO) >= _QUOTA_SYNC_INTERVAL_SEC:
        track_background_task(_reconcile_quota_bg(db_factory), "bolo_quota_reconcile")

    if cached_active is False:
        return False, "inactive_customer", {"global_turns": _QUOTA_GLOBAL_TURNS}

    global_limit = settings.RESOLVED_BOLO_GLOBAL_DAILY_TURNS
    if _QUOTA_GLOBAL_TURNS >= global_limit:
        return False, "global_daily_turns", {"global_turns": _QUOTA_GLOBAL_TURNS, "global_limit": global_limit}

    daily_limit = (
        min(settings.RESOLVED_BOLO_TEXT_DAILY_LIMIT, settings.AI_CONVERSATION_DAILY_LIMIT)
        if input_mode == "text"
        else settings.AI_CONVERSATION_DAILY_LIMIT
    )
    user_turns = int(_QUOTA_USER_TURNS.get(user_id, 0))
    if user_turns >= daily_limit:
        reason = "text_daily_limit" if input_mode == "text" else "daily_voice_limit"
        return False, reason, {"user_turns": user_turns, "daily_limit": daily_limit, "usage_date": today}

    # Atomic in-memory increment (single event loop thread) + background DB flush.
    _QUOTA_GLOBAL_TURNS += 1
    _QUOTA_USER_TURNS[user_id] = user_turns + 1
    track_background_task(
        _flush_quota_increment_bg(user_id, today, daily_limit, db_factory),
        "bolo_flush_quota",
    )
    return True, "", {"global_turns": _QUOTA_GLOBAL_TURNS, "user_turns": user_turns + 1}
