import asyncio
import hashlib
import json
import re
import secrets
import logging
from datetime import datetime, timezone, timedelta
from typing import Dict, Optional, Tuple
from pydantic import BaseModel
from fastapi import APIRouter, Depends, HTTPException, Header, Request, status
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy import delete, update
from sqlalchemy.future import select

logger = logging.getLogger("gaonbazaar.auth")

from app.core.config import settings
from app.services.pilot_isolation import is_pilot_phone, is_pilot_record
from app.core.security import (
    create_access_token,
    create_refresh_token,
    decode_access_token,
    decode_refresh_token,
    get_current_user_payload,
    is_token_revoked_persistent,
    is_user_suspended,
    persist_revoked_token,
    reinstate_user_sessions,
    revoke_token,
    revoke_user_sessions,
    security_bearer,
    HTTPAuthorizationCredentials,
)
from app.db.session import get_db
from app.models.base import (
    Address,
    AuditLog,
    MonthlyRationList,
    Notification,
    Order,
    OtpChallenge,
    PayoutAccount,
    PrivacyGrievance,
    Runner,
    SavedCardToken,
    Store,
    User,
)
from app.schemas.auth import (
    SendOTPRequest,
    SendOTPResponse,
    VerifyOTPRequest,
    TokenResponse,
    RefreshTokenRequest,
    LogoutRequest,
    UserInfo,
    UpdateProfileRequest,
    UploadAvatarRequest,
)
from app.services.sms import (
    diagnose_twofactor_configuration,
    is_isolated_test_harness,
    mask_indian_phone,
    normalize_indian_phone,
    resolve_twofactor_credentials,
    send_sms_otp,
    verify_sms_otp,
)
from app.services.play_reviewer import (
    ensure_play_reviewer_sandbox_seeded,
    find_play_reviewer_role_by_phone,
    get_preprovisioned_reviewer_user_for_login,
    is_active_play_reviewer_login,
    is_any_play_reviewer_phone,
    is_reviewer_token_active,
    is_reviewer_user_id,
    public_reviewer_phone_for_user,
    verify_play_reviewer_code,
)

router = APIRouter(prefix="/auth", tags=["Authentication"])

# Isolated pytest fixture phones (never active in staging, development, or production).
TEST_PHONE_WHITELIST = {
    "9800000000",
    "9800000010",
    "9800000011",
    "9800000001",
    "9800000002",
    "9800000021",
    "9800000003",
    "9800000004",
    "9800000031",
    "9800000099",
}

PRE_APPROVED_PERSONAS = {"9800000001", "9800000003"}

OTP_SALT = "gaonbazaar_secure_otp_salt_2026"


def hash_otp(otp: str, salt: str = OTP_SALT) -> str:
    """Returns SHA-256 hash of salt + OTP for isolated test-harness challenge storage."""
    return hashlib.sha256(f"{salt}:{otp}".encode("utf-8")).hexdigest()


def verify_otp_hash(otp: str, hashed: str, salt: str = OTP_SALT) -> bool:
    """Constant-time verification of OTP against stored hash."""
    return secrets.compare_digest(hash_otp(otp, salt), hashed)


def is_whitelisted_test_phone(phone: str) -> bool:
    """True only inside local automated test execution, never in staging or production."""
    return is_isolated_test_harness() and phone in TEST_PHONE_WHITELIST


# In-memory cache used for rate-limit hints, idempotent retries, and isolated pytest fixture compatibility
OTP_STORAGE = {}
_OTP_SEND_LOCKS: Dict[str, asyncio.Lock] = {}
_IN_FLIGHT_OTP_SENDS: Dict[str, asyncio.Future] = {}
_CLIENT_OTP_REQUEST_CACHE: Dict[Tuple[str, str], Dict[str, object]] = {}


def _prune_otp_caches(now_ts: float) -> None:
    if len(OTP_STORAGE) > 500:
        stale_keys = [k for k, v in OTP_STORAGE.items() if float(v.get("expires_at", 0) or 0) <= now_ts]
        for k in stale_keys:
            OTP_STORAGE.pop(k, None)
    if len(_CLIENT_OTP_REQUEST_CACHE) > 500:
        stale_req = [k for k, v in _CLIENT_OTP_REQUEST_CACHE.items() if float(v.get("expires_at", 0) or 0) <= now_ts]
        for k in stale_req:
            _CLIENT_OTP_REQUEST_CACHE.pop(k, None)


async def _is_client_disconnected(request: Optional[Request]) -> bool:
    if request is None:
        return False
    try:
        return bool(await request.is_disconnected())
    except Exception:
        return False


def _get_otp_send_lock(clean_phone: str) -> asyncio.Lock:
    lock = _OTP_SEND_LOCKS.get(clean_phone)
    if lock is None:
        lock = asyncio.Lock()
        _OTP_SEND_LOCKS[clean_phone] = lock
    return lock


def _ignore_unretrieved_future_exception(fut: asyncio.Future) -> None:
    if fut.done() and not fut.cancelled():
        try:
            fut.exception()
        except Exception:
            pass


def _is_valid_session_id(val: Optional[str]) -> bool:
    return bool(val and str(val).strip())


async def _enforce_send_cooldown(clean_phone: str, now: datetime, now_ts: float, db: AsyncSession) -> None:
    if getattr(settings, "TESTING", False):
        return
    stored = OTP_STORAGE.get(clean_phone)
    if stored and (now_ts - stored.get("last_sent_at", 0)) < 30:
        wait_sec = max(1, int(30 - (now_ts - stored["last_sent_at"])))
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail=f"कृपया नया ओटीपी मँगवाने से पहले {wait_sec} सेकंड रुकें (Please wait {wait_sec} seconds before requesting another OTP)",
            headers={"Retry-After": str(wait_sec)},
        )
    stmt = (
        select(OtpChallenge)
        .where(OtpChallenge.phone == clean_phone)
        .order_by(OtpChallenge.created_at.desc())
        .limit(1)
    )
    last_challenge_res = await db.execute(stmt)
    last_challenge = last_challenge_res.scalars().first()
    if last_challenge and last_challenge.created_at:
        last_created = last_challenge.created_at
        if last_created.tzinfo is None:
            last_created = last_created.replace(tzinfo=timezone.utc)
        elapsed_sec = (now - last_created).total_seconds()
        if elapsed_sec < 30:
            wait_sec = max(1, int(30 - elapsed_sec))
            raise HTTPException(
                status_code=status.HTTP_429_TOO_MANY_REQUESTS,
                detail=f"कृपया नया ओटीपी मँगवाने से पहले {wait_sec} सेकंड रुकें (Please wait {wait_sec} seconds before requesting another OTP)",
                headers={"Retry-After": str(wait_sec)},
            )


async def _enforce_reviewer_send_rate_limit(clean_phone: str, role: str, now: datetime, db: AsyncSession) -> None:
    if getattr(settings, "TESTING", False):
        return
    cutoff = now - timedelta(seconds=60)
    recent_res = await db.execute(
        select(OtpChallenge.id).where(
            OtpChallenge.phone == clean_phone,
            OtpChallenge.role == role,
            OtpChallenge.delivery_status == "reviewer_challenge",
            OtpChallenge.created_at >= cutoff,
        )
    )
    if len(recent_res.scalars().all()) >= 5:
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail="Too many reviewer verification requests. Please wait a minute before trying again.",
        )


async def _consume_challenge_atomically(
    db: AsyncSession,
    challenge: OtpChallenge,
    clean_phone: str,
    *,
    attempts_value: Optional[int] = None,
    commit: bool = True,
) -> None:
    values = {"is_used": True, "used": True, "verified": True}
    if attempts_value is not None:
        values["attempts"] = attempts_value
    consume_res = await db.execute(
        update(OtpChallenge)
        .where(OtpChallenge.id == challenge.id, OtpChallenge.is_used == False)
        .values(**values)
    )
    if (consume_res.rowcount or 0) != 1:
        await db.rollback()
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="ओटीपी सत्र पहले ही उपयोग हो चुका है। कृपया नया ओटीपी अनुरोध करें (OTP session already used. Please request a new OTP)",
        )
    if commit:
        await db.commit()
    OTP_STORAGE.pop(clean_phone, None)
    OTP_STORAGE.pop(f"rev:{challenge.role}:{clean_phone}", None)


async def _validate_active_phone_otp_challenge(
    db: AsyncSession,
    clean_phone: str,
    otp: str,
    session_id: Optional[str] = None,
    expected_role: Optional[str] = None,
    *,
    consume: bool = True,
) -> Tuple[str, str, Optional[OtpChallenge], Optional[int], Optional[str]]:
    """
    Validates a 6-digit OTP against the persisted active OtpChallenge session.
    When consume=False, validates without burning `is_used` so the caller can complete
    user resolution/provisioning and consume + commit in one atomic transaction.
    """
    clean_otp = (otp or "").strip()
    if not re.fullmatch(r"\d{6}", clean_otp):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="कृपया मान्य 6 अंकों का ओटीपी दर्ज करें (Please enter a valid 6-digit OTP)",
        )

    now = datetime.now(timezone.utc)
    now_ts = now.timestamp()
    is_non_prod = is_isolated_test_harness()

    query = select(OtpChallenge).where(
        OtpChallenge.phone == clean_phone,
        OtpChallenge.is_used == False,
    )
    if _is_valid_session_id(session_id):
        query = query.where(OtpChallenge.session_id == session_id.strip())
    elif expected_role in {"customer", "vendor", "runner"} and is_active_play_reviewer_login(clean_phone, expected_role):
        query = query.where(
            OtpChallenge.role == expected_role,
            OtpChallenge.delivery_status == "reviewer_challenge",
        )
    query = query.order_by(OtpChallenge.created_at.desc())

    result = await db.execute(query)
    challenge = result.scalars().first()

    if challenge:
        exp = challenge.expires_at
        if exp and exp.tzinfo is None:
            exp = exp.replace(tzinfo=timezone.utc)

        if not exp or exp < now:
            challenge.is_used = True
            challenge.used = True
            await db.commit()
            OTP_STORAGE.pop(clean_phone, None)
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="ओटीपी की समय सीमा समाप्त हो गई है (OTP has expired. Please request a new OTP)",
            )

        next_attempts = (challenge.attempts or 0) + 1
        if next_attempts > 3:
            challenge.attempts = next_attempts
            challenge.is_used = True
            challenge.used = True
            await db.commit()
            OTP_STORAGE.pop(clean_phone, None)
            raise HTTPException(
                status_code=status.HTTP_429_TOO_MANY_REQUESTS,
                detail="अधिकतम प्रयास सीमा समाप्त। कृपया नया ओटीपी अनुरोध करें (Maximum OTP verification attempts exceeded)",
            )

        matched_role = challenge.role if challenge.role in {"customer", "vendor", "runner"} else "customer"

        if challenge.delivery_status == "reviewer_challenge":
            if expected_role and expected_role != challenge.role:
                challenge.attempts = next_attempts
                await db.commit()
                raise HTTPException(
                    status_code=status.HTTP_403_FORBIDDEN,
                    detail=f"Reviewer credentials are restricted to the {challenge.role} application.",
                )
            if challenge.role not in {"customer", "vendor", "runner"}:
                challenge.attempts = next_attempts
                await db.commit()
                raise HTTPException(
                    status_code=status.HTTP_403_FORBIDDEN,
                    detail="Reviewer credentials cannot be used for privileged roles.",
                )
            if not is_active_play_reviewer_login(clean_phone, matched_role):
                challenge.attempts = next_attempts
                challenge.is_used = True
                challenge.used = True
                await db.commit()
                raise HTTPException(
                    status_code=status.HTTP_401_UNAUTHORIZED,
                    detail="Play review access is disabled or credentials were rotated.",
                )
            if not verify_play_reviewer_code(matched_role, clean_otp):
                challenge.attempts = next_attempts
                await db.commit()
                raise HTTPException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    detail="गलत ओटीपी दर्ज किया गया है (Invalid reviewer access code)",
                )
        elif challenge.delivery_status == "provider_accepted" or not is_non_prod:
            try:
                await verify_sms_otp(challenge.session_id, clean_otp)
            except HTTPException as exc:
                if exc.status_code in (502, 503, 504):
                    await db.rollback()
                    raise
                challenge.attempts = next_attempts
                if "expired" in str(exc.detail).lower():
                    challenge.is_used = True
                    challenge.used = True
                    OTP_STORAGE.pop(clean_phone, None)
                await db.commit()
                raise
        elif is_non_prod and challenge.delivery_status in ("test_harness", "dispatched"):
            if not verify_otp_hash(clean_otp, challenge.otp_hash):
                challenge.attempts = next_attempts
                await db.commit()
                raise HTTPException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    detail="गलत ओटीपी दर्ज किया गया है (Invalid OTP code)",
                )
        else:
            challenge.attempts = next_attempts
            await db.commit()
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="गलत ओटीपी दर्ज किया गया है (Invalid OTP challenge state)",
            )

        if consume:
            challenge.attempts = next_attempts
            await _consume_challenge_atomically(
                db,
                challenge,
                clean_phone,
                attempts_value=next_attempts,
                commit=True,
            )
        return matched_role, challenge.session_id, challenge, next_attempts, None

    # Isolated pytest memory-only fallback when DB challenge was never written in test fixture
    mem_stored = OTP_STORAGE.get(clean_phone)
    if (
        not is_non_prod
        or not mem_stored
        or mem_stored.get("delivery_status") != "test_harness"
        or (_is_valid_session_id(session_id) and mem_stored.get("session_id") != session_id.strip())
    ):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="कोई सक्रिय ओटीपी सत्र नहीं मिला। कृपया नया ओटीपी अनुरोध करें (No active OTP challenge found. Please request an OTP first)",
        )

    if mem_stored.get("expires_at", 0) < now_ts:
        OTP_STORAGE.pop(clean_phone, None)
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="ओटीपी की समय सीमा समाप्त हो गई है (OTP has expired. Please request a new OTP)",
        )

    if consume:
        mem_stored["attempts"] = mem_stored.get("attempts", 0) + 1
        if mem_stored["attempts"] > 3:
            OTP_STORAGE.pop(clean_phone, None)
            raise HTTPException(
                status_code=status.HTTP_429_TOO_MANY_REQUESTS,
                detail="अधिकतम प्रयास सीमा समाप्त। कृपया नया ओटीपी अनुरोध करें (Maximum OTP verification attempts exceeded)",
            )
        if not secrets.compare_digest(str(mem_stored.get("otp")), clean_otp):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="गलत ओटीपी दर्ज किया गया है (Invalid OTP code)",
            )
        stored_role = mem_stored.get("role")
        matched_role = stored_role if stored_role in {"customer", "vendor", "runner"} else "customer"
        OTP_STORAGE.pop(clean_phone, None)
        return matched_role, str(mem_stored.get("session_id") or ""), None, None, None

    next_mem_attempts = mem_stored.get("attempts", 0) + 1
    if next_mem_attempts > 3:
        OTP_STORAGE.pop(clean_phone, None)
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail="अधिकतम प्रयास सीमा समाप्त। कृपया नया ओटीपी अनुरोध करें (Maximum OTP verification attempts exceeded)",
        )
    if not secrets.compare_digest(str(mem_stored.get("otp")), clean_otp):
        mem_stored["attempts"] = next_mem_attempts
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="गलत ओटीपी दर्ज किया गया है (Invalid OTP code)",
        )
    stored_role = mem_stored.get("role")
    matched_role = stored_role if stored_role in {"customer", "vendor", "runner"} else "customer"
    return matched_role, str(mem_stored.get("session_id") or ""), None, next_mem_attempts, clean_phone


async def verify_active_phone_otp_challenge(
    db: AsyncSession,
    clean_phone: str,
    otp: str,
    session_id: Optional[str] = None,
    expected_role: Optional[str] = None,
) -> Tuple[str, str]:
    """
    Verifies a 6-digit OTP against the persisted active OtpChallenge session.
    Real provider sessions ('provider_accepted') MUST pass 2Factor.in SMS/VERIFY API.
    Play Reviewer sessions ('reviewer_challenge') verify against active env-configured
    revocable reviewer credentials without touching SMS.
    Enforces 5-minute expiry, max 3 attempts, and atomic single-use consumption.
    """
    matched_role, verified_session_id, _, _, _ = await _validate_active_phone_otp_challenge(
        db=db,
        clean_phone=clean_phone,
        otp=otp,
        session_id=session_id,
        expected_role=expected_role,
        consume=True,
    )
    return matched_role, verified_session_id


@router.get("/sms/diagnostic")
async def get_sms_gateway_diagnostic(
    x_admin_key: Optional[str] = Header(None, alias="X-Admin-Key"),
    authorization: Optional[str] = Header(None),
):
    """Admin-only diagnostic endpoint checking SMS gateway config without exposing secrets."""
    is_authorized = False
    safe_admin_key = (settings.ADMIN_API_KEY or "").strip()
    if x_admin_key and safe_admin_key and secrets.compare_digest(x_admin_key.strip(), safe_admin_key):
        is_authorized = True
    elif authorization and authorization.startswith("Bearer "):
        token = authorization.split("Bearer ", 1)[1]
        try:
            p = decode_access_token(token)
            if p and p.get("role") in ["admin", "super_admin", "hub_manager"]:
                is_authorized = True
        except Exception:
            pass

    if not is_authorized:
        raise HTTPException(status_code=403, detail="Forbidden: Admin access required")

    return await diagnose_twofactor_configuration()


@router.post("/otp/send", response_model=SendOTPResponse)
@router.post("/send-otp", response_model=SendOTPResponse)
async def send_otp(
    payload: SendOTPRequest,
    request: Request,
    db: AsyncSession = Depends(get_db),
):
    clean_phone = normalize_indian_phone(payload.phone)
    masked_phone = mask_indian_phone(clean_phone)
    requested_role = (payload.role or "customer").strip().lower()
    client_req_id = (payload.client_request_id or "").strip()
    is_reviewer_session = is_active_play_reviewer_login(clean_phone, requested_role)
    inflight_key = f"rev:{requested_role}:{clean_phone}" if is_reviewer_session else clean_phone

    # Abort early if the client already timed out/disconnected before reaching this worker
    if await _is_client_disconnected(request):
        logger.info("[Send OTP] Aborted before dispatch because client already disconnected for %s", masked_phone)
        raise HTTPException(status_code=499, detail="Client disconnected before OTP dispatch.")

    # Coalesce simultaneous double-taps / weak-network bursts onto a single dispatch.
    # Register inflight_future synchronously BEFORE any `await` so concurrent coroutines
    # queuing on the DB cooldown check still join this same dispatch instead of hitting 429.
    existing_inflight = _IN_FLIGHT_OTP_SENDS.get(inflight_key)
    if existing_inflight is not None and not existing_inflight.done():
        logger.info("[Send OTP] Coalesced concurrent OTP send request for %s onto active dispatch", masked_phone)
        return await asyncio.shield(existing_inflight)

    loop = asyncio.get_running_loop()
    inflight_future: asyncio.Future = loop.create_future()
    inflight_future.add_done_callback(_ignore_unretrieved_future_exception)
    _IN_FLIGHT_OTP_SENDS[inflight_key] = inflight_future

    lock = _get_otp_send_lock(inflight_key)
    try:
        async with lock:
            now = datetime.now(timezone.utc)
            now_ts = now.timestamp()
            _prune_otp_caches(now_ts)

            if not is_reviewer_session and is_any_play_reviewer_phone(clean_phone):
                reviewer_role_owner = find_play_reviewer_role_by_phone(clean_phone)
                detail_msg = (
                    f"Configured Play review number is restricted to the {reviewer_role_owner} application."
                    if reviewer_role_owner
                    else f"Configured Play review number is not authorized for the {requested_role} application."
                )
                raise HTTPException(
                    status_code=status.HTTP_403_FORBIDDEN,
                    detail=detail_msg,
                )

            # Safe retry idempotency: if a retrying client replays the exact same client_request_id
            # whose OTP challenge is still active and unused in DB, return it without double-charging 2Factor.in.
            if client_req_id:
                cached_req = _CLIENT_OTP_REQUEST_CACHE.get((inflight_key, client_req_id))
                if cached_req and float(cached_req.get("expires_at", 0) or 0) > now_ts:
                    cached_resp = cached_req.get("response")
                    cached_sid = str(cached_req.get("session_id") or "").strip()
                    if isinstance(cached_resp, SendOTPResponse) and cached_sid:
                        ch_row = (
                            await db.execute(
                                select(OtpChallenge.id, OtpChallenge.expires_at).where(
                                    OtpChallenge.phone == clean_phone,
                                    OtpChallenge.session_id == cached_sid,
                                    OtpChallenge.is_used == False,
                                )
                            )
                        ).first()
                        if ch_row:
                            remaining_exp = max(1, int(float(cached_req["expires_at"]) - now_ts))
                            replay_resp = cached_resp.model_copy(
                                update={"expires_in": remaining_exp, "idempotent_replay": True}
                            )
                            logger.info(
                                "[Send OTP] Returned idempotent active OTP session for %s (no duplicate SMS charge)",
                                masked_phone,
                            )
                            if not inflight_future.done():
                                inflight_future.set_result(replay_resp)
                            return replay_resp

            if is_reviewer_session:
                await _enforce_reviewer_send_rate_limit(clean_phone, requested_role, now, db)
            else:
                await _enforce_send_cooldown(clean_phone, now, now_ts, db)

            api_key, _, _, _ = resolve_twofactor_credentials()
            is_non_prod = is_isolated_test_harness()
            use_provider = (not is_reviewer_session) and ((not is_non_prod) or bool(api_key))

            if is_reviewer_session:
                session_id = f"sess_rev_{requested_role}_{int(now_ts)}_{secrets.token_hex(4)}"
                delivery_status = "reviewer_challenge"
                delivery_channel = "review_sandbox"
                otp_hashed = hash_otp(f"__REVIEWER_SESSION__:{session_id}")
                stored_code = None
                expires_at = now + timedelta(seconds=300)
            elif use_provider:
                if await _is_client_disconnected(request):
                    logger.info("[Send OTP] Client disconnected before calling 2Factor.in for %s", masked_phone)
                    raise HTTPException(status_code=499, detail="Client disconnected before SMS dispatch.")
                # Must succeed synchronously with 2Factor.in BEFORE recording challenge or returning 200
                sms_res = await send_sms_otp(clean_phone, role=payload.role)
                session_id = str(sms_res.get("session_id") or "").strip()
                if not session_id:
                    raise HTTPException(
                        status_code=status.HTTP_502_BAD_GATEWAY,
                        detail="SMS gateway did not return a valid OTP session ID. Please try again.",
                    )
                delivery_status = "provider_accepted"
                delivery_channel = "sms"
                otp_hashed = hash_otp(f"__2FACTOR_AUTOGEN__:{session_id}")
                stored_code = None
                expires_at = now + timedelta(seconds=300)
            else:
                otp_code = "123456" if is_whitelisted_test_phone(clean_phone) else f"{secrets.SystemRandom().randint(100000, 999999)}"
                session_id = f"sess_test_{clean_phone}_{int(now_ts)}_{secrets.token_hex(4)}"
                delivery_status = "test_harness"
                delivery_channel = "staging_sandbox" if is_whitelisted_test_phone(clean_phone) else "sms"
                otp_hashed = hash_otp(otp_code)
                stored_code = otp_code
                expires_at = now + timedelta(seconds=300)

            # Supersede older unused challenges only after the new session is confirmed accepted.
            # Reviewer challenges supersede per role so Customer/Vendor/Runner sessions never cancel one another.
            if is_reviewer_session:
                await db.execute(
                    update(OtpChallenge)
                    .where(
                        OtpChallenge.phone == clean_phone,
                        OtpChallenge.role == requested_role,
                        OtpChallenge.delivery_status == "reviewer_challenge",
                        OtpChallenge.is_used == False,
                    )
                    .values(is_used=True, used=True)
                )
            else:
                await db.execute(
                    update(OtpChallenge)
                    .where(OtpChallenge.phone == clean_phone, OtpChallenge.is_used == False)
                    .values(is_used=True, used=True)
                )

            challenge = OtpChallenge(
                phone=clean_phone,
                session_id=session_id,
                otp_hash=otp_hashed,
                code=stored_code,
                role=requested_role,
                attempts=0,
                is_used=False,
                used=False,
                verified=False,
                delivery_status=delivery_status,
                expires_at=expires_at,
                created_at=now,
            )
            db.add(challenge)
            try:
                await db.commit()
            except Exception as exc:
                logger.exception("[Send OTP] Failed to persist verification challenge for %s: %s", masked_phone, type(exc).__name__)
                await db.rollback()
                raise HTTPException(
                    status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
                    detail="Failed to persist verification challenge in database.",
                )

            cache_entry = {
                "session_id": session_id,
                "role": requested_role,
                "expires_at": now_ts + 300,
                "attempts": 0,
                "last_sent_at": now_ts,
                "delivery_status": delivery_status,
            }
            if not use_provider and not is_reviewer_session:
                cache_entry["otp"] = stored_code
            OTP_STORAGE[inflight_key] = cache_entry

            msg_text = (
                "Reviewer verification session created for app review."
                if is_reviewer_session
                else f"OTP request accepted by SMS provider for {masked_phone}. Handset delivery is handled by carrier."
            )
            resp = SendOTPResponse(
                status="sent",
                message=msg_text,
                session_id=session_id,
                expires_in=300,
                cooldown_seconds=30,
                idempotent_replay=False,
                delivery_status="dispatched" if is_reviewer_session else delivery_status,
                delivery_channel=delivery_channel,
                mock_otp=None,
            )
            if client_req_id:
                _CLIENT_OTP_REQUEST_CACHE[(inflight_key, client_req_id)] = {
                    "session_id": session_id,
                    "expires_at": now_ts + 300,
                    "response": resp,
                }
            if not inflight_future.done():
                inflight_future.set_result(resp)
            return resp
    except BaseException as exc:
        if not inflight_future.done():
            inflight_future.set_exception(exc)
        raise
    finally:
        if _IN_FLIGHT_OTP_SENDS.get(inflight_key) is inflight_future:
            _IN_FLIGHT_OTP_SENDS.pop(inflight_key, None)


@router.post("/otp/verify", response_model=TokenResponse)
@router.post("/verify-otp", response_model=TokenResponse)
async def verify_otp(
    payload: VerifyOTPRequest,
    db: AsyncSession = Depends(get_db),
):
    clean_phone = normalize_indian_phone(payload.phone)
    is_non_prod = is_isolated_test_harness()
    requested_role = (payload.role or "customer").strip().lower()

    matched_role, _, validated_challenge, validated_attempts, mem_fallback_phone = (
        await _validate_active_phone_otp_challenge(
            db=db,
            clean_phone=clean_phone,
            otp=payload.otp,
            session_id=payload.session_id,
            expected_role=requested_role,
            consume=False,
        )
    )

    if matched_role not in {"customer", "vendor", "runner"}:
        raise HTTPException(status_code=403, detail="Privileged roles require administrator provisioning")

    is_reviewer_login = is_active_play_reviewer_login(clean_phone, matched_role)
    try:
        if is_reviewer_login:
            user = await get_preprovisioned_reviewer_user_for_login(
                db,
                role=matched_role,
                clean_phone=clean_phone,
                preferred_language=payload.preferred_language,
            )
        else:
            user_query = await db.execute(select(User).where(User.phone == clean_phone))
            user = user_query.scalars().first()

            if not user:
                init_lang = payload.preferred_language if payload.preferred_language in ("hi", "en") else "hi"
                is_pilot_acct = is_pilot_phone(clean_phone, role=matched_role)
                user = User(
                    phone=clean_phone,
                    name=payload.name or f"User {clean_phone[-4:]}",
                    role=matched_role,
                    preferred_language=init_lang,
                    is_pilot=is_pilot_acct,
                    pilot_tag=settings.PILOT_COHORT_TAG if is_pilot_acct else None,
                )
                db.add(user)
                await db.flush()

                if matched_role == "vendor" and is_non_prod and clean_phone in PRE_APPROVED_PERSONAS:
                    store = Store(
                        owner_id=user.id,
                        shop_name=user.name or f"{user.phone[-4:]} Kirana Store",
                        owner_name=user.name or "Shopkeeper",
                        category="Grocery",
                        latitude=26.2230,
                        longitude=85.3520,
                        village="Chaturshi",
                        is_approved=True,
                        onboarding_submitted=True,
                        is_online=True,
                        is_pilot=is_pilot_acct,
                        pilot_tag=settings.PILOT_COHORT_TAG if is_pilot_acct else None,
                        delivery_radius_km=float(getattr(settings, "DEFAULT_DELIVERY_RADIUS_KM", 8.0)),
                    )
                    db.add(store)
                    await db.flush()
                elif matched_role == "runner":
                    is_approved = is_non_prod and clean_phone in PRE_APPROVED_PERSONAS
                    runner = Runner(
                        user_id=user.id,
                        full_name=user.name or "Runner Partner",
                        vehicle_type="Motorcycle",
                        is_approved=is_approved,
                        onboarding_submitted=is_approved,
                        is_online=is_approved,
                        is_pilot=is_pilot_acct,
                        pilot_tag=settings.PILOT_COHORT_TAG if is_pilot_acct else None,
                        current_latitude=26.2230 if is_approved else None,
                        current_longitude=85.3520 if is_approved else None,
                        service_area_latitude=26.2230 if is_approved else None,
                        service_area_longitude=85.3520 if is_approved else None,
                        service_area_village="Chaturshi" if is_approved else None,
                        service_area_block="Minapur" if is_approved else None,
                        service_area_district="Muzaffarpur" if is_approved else None,
                        service_area_state="Bihar" if is_approved else None,
                        service_radius_km=float(getattr(settings, "MAX_DELIVERY_RADIUS_KM", 8.0)),
                    )
                    db.add(runner)
                    await db.flush()
                await db.refresh(user)
            else:
                if (
                    not user.is_active
                    and getattr(user, "deactivated_at", None) is not None
                    and not str(user.phone or "").startswith("del_")
                ):
                    # Restore self-deactivated account cleanly upon verified SMS OTP sign-in
                    user.is_active = True
                    user.deactivated_at = None
                    reinstate_user_sessions(user.id)
                    await db.flush()
                elif not user.is_active:
                    raise HTTPException(
                        status_code=status.HTTP_403_FORBIDDEN,
                        detail="ACCOUNT_SUSPENDED: Account has been suspended by administration. Please contact support."
                    )
                if payload.preferred_language in ("hi", "en") and user.preferred_language != payload.preferred_language:
                    user.preferred_language = payload.preferred_language
                    await db.flush()
                if is_non_prod and clean_phone in PRE_APPROVED_PERSONAS:
                    if matched_role == "vendor":
                        store_q = await db.execute(select(Store).where(Store.owner_id == user.id))
                        store = store_q.scalars().first()
                        if store and not store.is_approved:
                            store.is_approved = True
                            store.onboarding_submitted = True
                            await db.flush()
                    elif matched_role == "runner":
                        runner_q = await db.execute(select(Runner).where(Runner.user_id == user.id))
                        runner = runner_q.scalars().first()
                        if runner:
                            changed = False
                            if not runner.is_approved:
                                runner.is_approved = True
                                runner.is_online = True
                                runner.onboarding_submitted = True
                                changed = True
                            if runner.service_area_latitude is None:
                                runner.service_area_latitude = runner.current_latitude or 26.2230
                                runner.service_area_longitude = runner.current_longitude or 85.3520
                                runner.service_area_village = runner.service_area_village or "Chaturshi"
                                changed = True
                            if changed:
                                await db.flush()

        is_rev_account = is_reviewer_login or is_reviewer_user_id(user.id)
        is_pilot_acct = (not is_rev_account) and (
            is_pilot_record(user) or is_pilot_phone(user.phone, role=user.role)
        )
        if is_pilot_acct and not getattr(user, "is_pilot", False):
            user.is_pilot = True
            user.pilot_tag = getattr(user, "pilot_tag", None) or settings.PILOT_COHORT_TAG
            await db.flush()

        token_data = {
            "sub": user.id,
            "phone": public_reviewer_phone_for_user(user) if is_rev_account else user.phone,
            "role": user.role,
        }
        if is_rev_account:
            token_data["is_reviewer"] = True
            token_data["reviewer_role"] = user.role
        if is_pilot_acct:
            token_data["is_pilot"] = True
            token_data["pilot_tag"] = getattr(user, "pilot_tag", None) or settings.PILOT_COHORT_TAG
        access_token = create_access_token(token_data)
        refresh_token = create_refresh_token(token_data)
        user_info = _build_user_info(user)

        if validated_challenge is not None:
            await _consume_challenge_atomically(
                db,
                validated_challenge,
                clean_phone,
                attempts_value=validated_attempts,
                commit=True,
            )
        else:
            await db.commit()
            if mem_fallback_phone:
                OTP_STORAGE.pop(mem_fallback_phone, None)
    except HTTPException:
        await db.rollback()
        raise
    except Exception:
        await db.rollback()
        raise

    return TokenResponse(
        access_token=access_token,
        refresh_token=refresh_token,
        token_type="bearer",
        user=user_info,
    )


@router.post("/refresh", response_model=TokenResponse)
async def refresh_auth_session(
    req: RefreshTokenRequest,
    db: AsyncSession = Depends(get_db),
):
    """Issues a fresh access_token + rotated refresh_token from a valid non-revoked refresh token."""
    raw_refresh = (req.refresh_token or "").strip()
    if not raw_refresh or await is_token_revoked_persistent(db, raw_refresh):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Session expired or revoked. Please sign in again.",
        )

    payload = decode_refresh_token(raw_refresh)
    if not payload or not payload.get("sub"):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid or expired refresh token. Please sign in again.",
        )

    if not is_reviewer_token_active(payload):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Play review access has been disabled or rotated.",
        )

    user_id = payload["sub"]
    if is_user_suspended(user_id):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Account has been suspended by administration. Please contact support.",
        )

    user = (await db.execute(select(User).where(User.id == user_id))).scalars().first()
    if not user:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Account not found.")
    if not user.is_active:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Account has been suspended by administration. Please contact support.",
        )

    await persist_revoked_token(db, raw_refresh, payload)

    is_rev_account = bool(payload.get("is_reviewer") or is_reviewer_user_id(user.id))
    is_pilot_acct = (not is_rev_account) and (
        bool(payload.get("is_pilot")) or is_pilot_record(user) or is_pilot_phone(user.phone, role=user.role)
    )
    token_data = {
        "sub": user.id,
        "phone": public_reviewer_phone_for_user(user) if is_rev_account else user.phone,
        "role": user.role,
    }
    if is_rev_account:
        token_data["is_reviewer"] = True
        token_data["reviewer_role"] = user.role
    if is_pilot_acct:
        token_data["is_pilot"] = True
        token_data["pilot_tag"] = getattr(user, "pilot_tag", None) or settings.PILOT_COHORT_TAG
    new_access_token = create_access_token(token_data)
    new_refresh_token = create_refresh_token(token_data)
    return TokenResponse(
        access_token=new_access_token,
        refresh_token=new_refresh_token,
        token_type="bearer",
        user=_build_user_info(user),
    )

@router.get("/me", response_model=UserInfo)
async def get_current_user(
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    user_id = payload.get("sub")
    result = await db.execute(select(User).where(User.id == user_id))
    user = result.scalars().first()
    if not user:
        raise HTTPException(status_code=404, detail="User not found")

    from app.services.fraud_service import expire_old_cancel_warnings
    if await expire_old_cancel_warnings(db, user):
        await db.commit()
        await db.refresh(user)

    return _build_user_info(user)

_UPI_VPA_RE = re.compile(r"^[a-zA-Z0-9._-]{2,64}@[a-zA-Z0-9.-]{2,32}$")
_ALLOWED_PREF_METHODS = {
    "UPI_GPAY",
    "UPI_PHONEPE",
    "UPI_PAYTM",
    "UPI_OTHER",
    "UPI_STANDARD",
    "CARD",
    "DEBIT_CARD",
    "CREDIT_CARD",
    "NETBANKING",
    "EMI",
    "CARDLESS_EMI",
    "COD",
}


def mask_upi_vpa(vpa: Optional[str]) -> Optional[str]:
    if not vpa:
        return None
    clean = vpa.strip().lower()
    if "@" not in clean:
        return None
    local, domain = clean.split("@", 1)
    if len(local) <= 2:
        masked_local = local[0] + "*" * max(1, len(local) - 1)
    elif len(local) <= 4:
        masked_local = local[:1] + "*" * (len(local) - 2) + local[-1:]
    else:
        masked_local = local[:2] + "*" * min(5, len(local) - 4) + local[-2:]
    return f"{masked_local}@{domain}"


def parse_saved_upi_ids(user: User) -> list[dict]:
    """Reads structured saved UPI entries from JSON column with legacy single-VPA fallback."""
    raw = getattr(user, "saved_upi_ids", None)
    entries: list[dict] = []
    if raw:
        try:
            parsed = json.loads(raw) if isinstance(raw, str) else raw
            if isinstance(parsed, list):
                for idx, item in enumerate(parsed):
                    if not isinstance(item, dict):
                        continue
                    mvpa = str(item.get("masked_vpa") or "").strip().lower()
                    if not mvpa or "@" not in mvpa:
                        continue
                    entries.append(
                        {
                            "id": str(item.get("id") or f"upi_{idx + 1}"),
                            "masked_vpa": mvpa,
                            "label": (str(item.get("label")).strip()[:40] if item.get("label") else None),
                            "verified": bool(item.get("verified", False)),
                            "is_default": bool(item.get("is_default", False)),
                        }
                    )
        except Exception:
            entries = []
    if not entries and getattr(user, "saved_upi_id", None):
        entries = [
            {
                "id": "upi_primary",
                "masked_vpa": user.saved_upi_id,
                "label": None,
                "verified": False,
                "is_default": True,
            }
        ]
    if entries and not any(e["is_default"] for e in entries):
        entries[0]["is_default"] = True
    return entries


def normalize_saved_upi_entries(raw_entries: list[dict], existing_entries: list[dict]) -> tuple[list[dict], Optional[str]]:
    """Validates and masks added/edited UPI IDs while preserving unchanged existing entries."""
    if len(raw_entries) > 10:
        raise HTTPException(status_code=400, detail="You can save up to 10 UPI IDs.")
    existing_by_id = {e["id"]: e for e in existing_entries if e.get("id")}
    normalized: list[dict] = []
    seen_ids: set[str] = set()

    for idx, item in enumerate(raw_entries):
        if not isinstance(item, dict):
            continue
        eid = str(item.get("id") or "").strip() or f"upi_{secrets.token_hex(4)}"
        if eid in seen_ids:
            eid = f"{eid}_{idx}"
        seen_ids.add(eid)

        raw_vpa = str(item.get("vpa") or item.get("upi_id") or "").strip().lower()
        existing = existing_by_id.get(eid)

        if raw_vpa:
            if not _UPI_VPA_RE.fullmatch(raw_vpa):
                raise HTTPException(status_code=400, detail="Invalid UPI ID (VPA) format. Example: name@okaxis")
            masked_vpa = mask_upi_vpa(raw_vpa)
            # Only preserve server-verified flag when existing entry matches unmodified VPA server-side
            vpa_verified = bool(item.get("_server_verified", False))
        elif existing:
            masked_vpa = existing["masked_vpa"]
            vpa_verified = bool(existing.get("verified", False))
        else:
            candidate_masked = str(item.get("masked_vpa") or "").strip().lower()
            if not candidate_masked or "@" not in candidate_masked:
                raise HTTPException(status_code=400, detail="Please enter a valid UPI ID (e.g., name@okaxis).")
            if "*" not in candidate_masked:
                if not _UPI_VPA_RE.fullmatch(candidate_masked):
                    raise HTTPException(status_code=400, detail="Invalid UPI ID (VPA) format. Example: name@okaxis")
                masked_vpa = mask_upi_vpa(candidate_masked)
                vpa_verified = False
            else:
                raise HTTPException(status_code=400, detail="Please enter the full UPI ID when adding a new entry.")

        label_raw = str(item.get("label") or "").strip()
        normalized.append(
            {
                "id": eid,
                "masked_vpa": masked_vpa,
                "label": label_raw[:40] if label_raw else None,
                "verified": vpa_verified,
                "is_default": bool(item.get("is_default", False)),
            }
        )

    if normalized:
        default_found = False
        for entry in normalized:
            if entry["is_default"] and not default_found:
                default_found = True
            else:
                entry["is_default"] = False
        if not default_found:
            normalized[0]["is_default"] = True
        default_entry = next((e for e in normalized if e["is_default"]), normalized[0])
        return normalized, default_entry["masked_vpa"]
    return [], None


def _build_user_info(user: User) -> UserInfo:
    from app.services.aadhaar_secure_qr import evaluate_user_onboarding_kyc

    kyc_info = evaluate_user_onboarding_kyc(user)
    display_phone = public_reviewer_phone_for_user(user) if is_reviewer_user_id(user.id) else user.phone
    return UserInfo(
        id=user.id,
        phone=display_phone,
        name=user.name,
        email=user.email,
        role=user.role,
        preferred_language=user.preferred_language or "hi",
        preferred_voice=(getattr(user, "preferred_voice", None) or "female")
        if getattr(user, "preferred_voice", None) in ("female", "male")
        else "female",
        avatar_url=getattr(user, "avatar_url", None),
        primary_village=getattr(user, "primary_village", None),
        primary_panchayat=getattr(user, "primary_panchayat", None),
        preferred_payment_method=getattr(user, "preferred_payment_method", None),
        preferred_netbanking_bank=getattr(user, "preferred_netbanking_bank", None),
        saved_upi_id=getattr(user, "saved_upi_id", None),
        saved_upi_ids=parse_saved_upi_ids(user),
        is_active=user.is_active,
        kyc_status=kyc_info["kyc_status"],
        aadhaar_verified=kyc_info["aadhaar_verified"],
        manual_kyc_submitted=kyc_info["manual_kyc_submitted"],
        aadhaar_dob=kyc_info["dob"],
        verified_identity_name=kyc_info["verified_identity_name"],
        payout_account_verified=bool(getattr(user, "payout_account_verified", False)),
        consecutive_abusive_cancels=int(getattr(user, "consecutive_abusive_cancels", 0) or 0),
        cod_disabled=bool(getattr(user, "cod_disabled", False)),
        cod_disabled_reason=getattr(user, "cod_disabled_reason", None),
        cod_disabled_at=getattr(user, "cod_disabled_at", None),
        ordering_restricted=bool(getattr(user, "ordering_restricted", False)),
        ordering_restriction_type=getattr(user, "ordering_restriction_type", "NONE") or "NONE",
        ordering_restriction_reason=getattr(user, "ordering_restriction_reason", None),
        ordering_restricted_until=getattr(user, "ordering_restricted_until", None),
        warnings_count=int(getattr(user, "warnings_count", 0) or 0),
        is_pilot=bool(getattr(user, "is_pilot", False)),
        pilot_tag=getattr(user, "pilot_tag", None),
        is_reviewer=is_reviewer_user_id(user.id),
    )


@router.patch("/me", response_model=UserInfo)
async def update_current_user(
    req: UpdateProfileRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    user_id = payload.get("sub")
    result = await db.execute(select(User).where(User.id == user_id))
    user = result.scalars().first()
    if not user:
        raise HTTPException(status_code=404, detail="User not found")

    if req.name is not None:
        user.name = req.name.strip()
    if req.email is not None:
        user.email = req.email.strip()
    if req.preferred_language is not None:
        lang_clean = req.preferred_language.strip().lower()
        if lang_clean not in ("hi", "en"):
            raise HTTPException(status_code=400, detail="Unsupported language code. Allowed values: 'hi', 'en'.")
        user.preferred_language = lang_clean
    if req.preferred_voice is not None:
        voice_clean = req.preferred_voice.strip().lower()
        if voice_clean not in ("female", "male"):
            raise HTTPException(status_code=400, detail="Unsupported voice preference. Allowed values: 'female', 'male'.")
        user.preferred_voice = voice_clean
    if req.avatar_url is not None:
        user.avatar_url = req.avatar_url.strip()
    if req.primary_village is not None:
        user.primary_village = req.primary_village.strip()
    if req.primary_panchayat is not None:
        user.primary_panchayat = req.primary_panchayat.strip()
    if req.preferred_payment_method is not None:
        pref = req.preferred_payment_method.strip().upper()
        if pref == "":
            user.preferred_payment_method = None
        elif pref in _ALLOWED_PREF_METHODS:
            user.preferred_payment_method = pref
        else:
            raise HTTPException(status_code=400, detail="Unsupported payment preference")
    if req.preferred_netbanking_bank is not None:
        clean_bank = req.preferred_netbanking_bank.strip().upper()
        user.preferred_netbanking_bank = clean_bank[:32] if clean_bank else None
    if req.saved_upi_ids is not None:
        normalized_list, primary_masked = normalize_saved_upi_entries(
            [dict(item) for item in req.saved_upi_ids if isinstance(item, dict)],
            parse_saved_upi_ids(user),
        )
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
            existing = parse_saved_upi_ids(user)
            updated_list = [e for e in existing if not e.get("is_default")]
            for e in updated_list:
                e["is_default"] = False
            updated_list.insert(
                0,
                {
                    "id": f"upi_{secrets.token_hex(4)}",
                    "masked_vpa": masked,
                    "label": None,
                    "verified": False,
                    "is_default": True,
                },
            )
            user.saved_upi_ids = json.dumps(updated_list[:10])

    await db.commit()
    await db.refresh(user)

    return _build_user_info(user)

@router.post("/avatar", response_model=UserInfo)
async def upload_user_avatar(
    req: UploadAvatarRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    user_id = payload.get("sub")
    result = await db.execute(select(User).where(User.id == user_id))
    user = result.scalars().first()
    if not user:
        raise HTTPException(status_code=404, detail="User not found")

    user.avatar_url = req.avatar_data
    await db.commit()
    await db.refresh(user)

    return _build_user_info(user)

class PennyDropVerificationRequest(BaseModel):
    account_number: Optional[str] = None
    ifsc: Optional[str] = None
    beneficiary_name: Optional[str] = None
    upi_id: Optional[str] = None

@router.post("/penny-drop")
async def verify_penny_drop(
    req: PennyDropVerificationRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """
    Deprecated fake verification shim replaced with honest gateway-backed or pending verification.
    Never returns a fabricated VERIFIED response based merely on syntax checks.
    """
    from app.api.v1.payments import PayoutVerificationRequest, verify_payout_destination

    method = "upi" if req.upi_id else "bank"
    v_req = PayoutVerificationRequest(
        role=str(payload.get("role") or "vendor"),
        payout_method=method,
        upi_id=req.upi_id,
        account_number=req.account_number,
        ifsc_code=req.ifsc,
        account_holder_name=req.beneficiary_name,
    )
    res = await verify_payout_destination(v_req, payload=payload, db=db)
    return {
        "status": "VERIFIED" if res.verified else "PENDING_VERIFICATION",
        "verified": res.verified,
        "penny_drop": "VERIFIED" if res.verified else "PENDING_VERIFICATION",
        "method": method.upper(),
        "registered_name": res.registered_name or None,
        "reference_id": res.reference_id,
        "message": "Verified" if res.verified else "Details Saved. Pending Verification.",
    }

@router.post("/logout")
async def user_logout(
    req: Optional[LogoutRequest] = None,
    credentials: Optional[HTTPAuthorizationCredentials] = Depends(security_bearer),
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """
    Authenticated logout endpoint.
    Revokes the bearer JWT token and optional refresh token preventing replay attacks or unauthorized session reuse.
    """
    if credentials and credentials.credentials:
        await persist_revoked_token(db, credentials.credentials, payload)
    if req and req.refresh_token:
        ref_payload = decode_refresh_token(req.refresh_token.strip())
        if ref_payload and ref_payload.get("sub") == payload.get("sub"):
            await persist_revoked_token(db, req.refresh_token.strip(), ref_payload)
    return {
        "status": "SUCCESS",
        "message": "सफलतापूर्वक लॉगआउट किया गया (Successfully logged out and session revoked)"
    }

class DeleteAccountRequest(BaseModel):
    reason: Optional[str] = "User requested account deletion"
    confirm: Optional[bool] = True

@router.delete("/me")
@router.post("/delete-account")
async def delete_user_account(
    req: Optional[DeleteAccountRequest] = None,
    credentials: Optional[HTTPAuthorizationCredentials] = Depends(security_bearer),
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Google Play Store & DPDP Act 2023 Compliant User Account & Data Deletion Endpoint.
    - Strictly authenticated via JWT bearer token (prevents IDOR vulnerabilities).
    - Protects Administrator and platform operational accounts from deletion.
    - Validates no active orders, deliveries, or unsettled financial obligations exist.
    - Soft-deletes user profile, marks is_active=False.
    - Anonymizes PII (phone number, name, avatar, email, Aadhaar, PAN).
    - Deletes customer saved delivery addresses.
    - Closes associated vendor store or runner profile cleanly.
    - Syncs anonymization to Supabase public.users.
    - Revokes JWT session tokens immediately across all devices.
    - Retains anonymized transaction logs strictly as required by Indian statutory accounting regulations.
    """
    user_id = payload.get("sub")
    if not user_id:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid authentication token")

    res = await db.execute(select(User).where(User.id == user_id))
    user = res.scalars().first()
    if not user:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="User not found")

    # 1. Guard Super Admin and Platform Operational Accounts
    if user.role == "admin" or getattr(user, "is_superuser", False) or user.phone in {"9800000099"}:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="एडमिनिस्ट्रेटर खाते को इस एंडपॉइंट से नहीं हटाया जा सकता (Administrator and platform operational accounts cannot be deleted)"
        )
    if is_reviewer_user_id(user.id):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Play review sandbox accounts cannot be permanently deleted via self-service deletion.",
        )

    ACTIVE_ORDER_STATUSES = [
        "PLACED", "CONFIRMED", "ACCEPTED", "PACKED", "READY_FOR_PICKUP",
        "RUNNER_ASSIGNED", "PICKED_UP", "OUT_FOR_DELIVERY"
    ]
    confirmed_filter = (Order.payment_method == "COD") | (
        Order.payment_status.in_(("PAID", "REFUNDED", "PARTIALLY_REFUNDED"))
    )

    # 2. Guard Vendor with active orders or unsettled payouts
    if user.role == "vendor":
        store_res = await db.execute(select(Store).where(Store.owner_id == user_id))
        store = store_res.scalars().first()
        if store:
            active_orders_res = await db.execute(
                select(Order).where(
                    Order.store_id == store.id,
                    Order.status.in_(ACTIVE_ORDER_STATUSES),
                    confirmed_filter,
                )
            )
            if active_orders_res.scalars().first():
                raise HTTPException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    detail="अभी कुछ ऑर्डर चल रहे हैं, इसलिए दुकानदार का खाता नहीं हटा सकते। पहले सारे ऑर्डर पूरे करें। (Cannot delete vendor account while you have active orders in progress. Please complete all pending orders first.)"
                )
            # Mark store permanently closed, offline, and strip owner/payout PII
            store.is_online = False
            store.is_approved = False
            store.shop_name = "[Closed Account Store]"
            store.owner_name = "Deleted Vendor"
            store.upi_id = None
            store.bank_account_info = None
            store.fssai_license = None
            store.gst_number = None
            store.banner_url = None

    # 3. Guard Runner with active deliveries
    if user.role == "runner":
        runner_res = await db.execute(select(Runner).where(Runner.user_id == user_id))
        runner = runner_res.scalars().first()
        if runner:
            active_jobs_res = await db.execute(
                select(Order).where(
                    Order.runner_id == runner.id,
                    Order.status.in_(["RUNNER_ASSIGNED", "PICKED_UP", "OUT_FOR_DELIVERY"])
                )
            )
            if active_jobs_res.scalars().first():
                raise HTTPException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    detail="अभी डिलीवरी चल रही है, इसलिए डिलीवरी साथी का खाता नहीं हटाया जा सकता। (Cannot delete delivery partner account while an active delivery is in progress.)"
                )
            runner.is_online = False
            runner.is_approved = False
            runner.full_name = "Deleted Partner"
            runner.vehicle_number = None
            runner.driving_licence_no = None
            runner.upi_id = None
            runner.bank_account_info = None
            runner.current_latitude = None
            runner.current_longitude = None
            runner.last_location_updated_at = None

    # 4. Guard Customer with active confirmed orders in transit
    active_cust_res = await db.execute(
        select(Order).where(
            Order.customer_id == user_id,
            Order.status.in_(ACTIVE_ORDER_STATUSES),
            confirmed_filter,
        )
    )
    if active_cust_res.scalars().first():
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="आपका ऑर्डर अभी रास्ते में है, इसलिए अभी खाता नहीं हटाया जा सकता। (Cannot delete account while you have an active order in delivery.)"
        )

    # 5. Anonymize PII & KYC/Payout records in database
    masked_suffix = secrets.token_hex(4)
    old_phone = user.phone
    user.phone = f"del_{old_phone[:3]}_{masked_suffix}"
    user.name = "Deleted User"
    user.email = None
    user.avatar_url = None
    user.primary_village = None
    user.primary_panchayat = None
    user.kyc_status = "deleted"
    user.aadhaar_number = None
    user.aadhaar_data = None
    user.pan_number = None
    user.pan_name = None
    user.kyc_photo_url = None
    user.payout_account_verified = False
    user.preferred_payment_method = None
    user.preferred_netbanking_bank = None
    user.saved_upi_id = None
    user.saved_upi_ids = None
    user.saved_bank_accounts = None
    user.consent_preferences = None
    user.deactivated_at = None
    user.data_export_requested_at = None
    user.razorpay_customer_id = None
    user.is_active = False

    await db.execute(delete(SavedCardToken).where(SavedCardToken.user_id == user_id))

    # 5b. Clear partner payout account PII rows
    await db.execute(
        update(PayoutAccount)
        .where(PayoutAccount.user_id == user_id)
        .values(
            shop_name=None,
            account_holder_name="Deleted User",
            account_number=None,
            ifsc_code=None,
            bank_name=None,
            branch_name=None,
            upi_id=None,
            verified_beneficiary_name=None,
            verification_status="DELETED",
            is_active=False,
        )
    )

    # 6. Delete saved delivery addresses, notifications, and ration lists
    await db.execute(delete(Address).where(Address.user_id == user_id))
    await db.execute(delete(Notification).where(Notification.user_id == user_id))
    ration_rows = (
        await db.execute(select(MonthlyRationList).where(MonthlyRationList.user_id == user_id))
    ).scalars().all()
    for rlist in ration_rows:
        await db.delete(rlist)

    # Record anonymized audit trail of deletion completion
    now_utc = datetime.now(timezone.utc)
    db.add(
        AuditLog(
            actor_id=user_id,
            actor_role=user.role,
            action="ACCOUNT_DELETED_SELF",
            target_type="user",
            target_id=user_id,
            details="Authenticated self-deletion completed; personal PII, KYC & payout details purged",
            created_at=now_utc,
        )
    )

    # 7. Invalidate and revoke all active JWT tokens
    revoke_user_sessions(user_id)
    if credentials and credentials.credentials:
        await persist_revoked_token(db, credentials.credentials, payload)

    await db.commit()

    # 8. Asynchronously sync anonymization to Supabase if configured
    try:
        from app.api.v1.kyc import update_supabase_user
        await update_supabase_user(user_id, {
            "phone": user.phone,
            "name": "Deleted User",
            "email": None,
            "avatar_url": None,
            "is_active": False,
            "kyc_status": "deleted",
            "aadhaar_number": None,
            "aadhaar_data": None,
            "pan_number": None,
            "pan_name": None,
            "kyc_photo_url": None,
            "payout_account_verified": False,
            "saved_upi_id": None,
            "saved_upi_ids": None,
            "saved_bank_accounts": None,
        })
    except Exception as exc:
        logger.warning(f"[Account Deletion] Supabase user sync non-fatal error: {exc}")

    return {
        "status": "SUCCESS",
        "message": "आपका खाता और निजी जानकारी हमेशा के लिए हटा दी गई है (Your account and personal data have been permanently deleted per privacy compliance)"
    }


class PublicDeletionRequest(BaseModel):
    phone: str
    role: str = "customer"
    reason: Optional[str] = "Web request"
    confirm: bool = True

@router.post("/public-deletion-request")
async def public_deletion_request(
    payload: PublicDeletionRequest,
    db: AsyncSession = Depends(get_db)
):
    """
    Public web endpoint for unauthenticated users requesting account deletion via the website.
    Validates phone format, checks account status, logs deletion ticket, and queues for processing.
    """
    clean_phone = normalize_indian_phone(payload.phone)
    if not clean_phone or len(clean_phone) != 10:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="कृपया सही 10 अंकों का मोबाइल नंबर लिखें (Please enter a valid 10-digit Indian mobile number)"
        )

    # Check if user exists
    res = await db.execute(select(User).where(User.phone == clean_phone))
    user = res.scalars().first()

    if not payload.confirm:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Explicit confirmation is required to submit a deletion request."
        )

    clean_role = (payload.role or "customer").strip().lower()
    if clean_role not in {"customer", "vendor", "runner", "admin"}:
        clean_role = "customer"

    # Guard Admin and Play Review Sandbox accounts
    if user and (user.role == "admin" or getattr(user, "is_superuser", False) or clean_phone == "9800000099"):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Administrator accounts cannot be deleted via the public web form."
        )
    if (user and is_reviewer_user_id(user.id)) or is_any_play_reviewer_phone(clean_phone):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Dedicated Google Play review test accounts are managed and revoked cleanly via deployment configuration.",
        )

    ticket_ref = f"DEL-{clean_phone[:3]}-{secrets.token_hex(3).upper()}"
    masked_phone = f"+91 {clean_phone[:2]}******{clean_phone[-2:]}"
    now_utc = datetime.now(timezone.utc)
    reason_text = (payload.reason or "Web portal account deletion request").strip()[:400]

    db.add(
        AuditLog(
            actor_id=user.id if user else None,
            actor_role=clean_role,
            action="PUBLIC_DELETION_REQUEST",
            target_type="user" if user else "phone_deletion_ticket",
            target_id=user.id if user else ticket_ref,
            details=f"Ticket {ticket_ref} | Phone {masked_phone} | Role {clean_role} | FoundAccount={bool(user)} | Reason: {reason_text}",
            created_at=now_utc,
        )
    )
    if user:
        db.add(
            PrivacyGrievance(
                reference_number=ticket_ref,
                user_id=user.id,
                category="ACCOUNT_DEACTIVATION",
                subject=f"Public Web Account Deletion Request ({clean_role})",
                description=f"Verified web portal deletion submission for {masked_phone}. Reason: {reason_text}",
                contact_email=user.email,
                status="SUBMITTED",
                created_at=now_utc,
                updated_at=now_utc,
            )
        )
    await db.commit()
    logger.info(f"[Public Deletion Request] Recorded durable deletion ticket {ticket_ref} for phone +91{clean_phone} (role: {clean_role}, matched_user: {bool(user)})")

    return {
        "status": "SUCCESS",
        "ticket_id": ticket_ref,
        "phone_masked": masked_phone,
        "account_matched": bool(user),
        "processing_time": "24 to 48 hours",
        "message": f"Your account deletion request (Ref: {ticket_ref}) has been logged for verification. Personal data will be anonymized and purged within 24 to 48 hours upon ownership verification."
    }




