import asyncio
import hashlib
import secrets
import time
from datetime import datetime, timedelta, timezone
from typing import Optional, Any
from jose import jwt, JWTError
from passlib.context import CryptContext
from fastapi import HTTPException, status, Depends, Request
from fastapi.security import HTTPBearer, HTTPAuthorizationCredentials, APIKeyHeader
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy import select, or_
from sqlalchemy.orm import load_only
from app.core.config import settings
from app.db.session import get_db
from app.models.base import User, RevokedToken

pwd_context = CryptContext(schemes=["bcrypt"], deprecated="auto")
security_bearer = HTTPBearer(auto_error=False)
admin_key_header = APIKeyHeader(name="X-Admin-Key", auto_error=False)

def verify_password(plain_password: str, hashed_password: str) -> bool:
    # bcrypt truncates passwords after 72 bytes; reject oversized input up front.
    if len(plain_password.encode("utf-8")) > 72:
        return False
    return pwd_context.verify(plain_password, hashed_password)

def get_password_hash(password: str) -> str:
    if len(password.encode("utf-8")) > 72:
        raise ValueError("Password exceeds the 72-byte bcrypt limit")
    return pwd_context.hash(password)

REVOKED_TOKENS: set = set()
REVOKED_USER_IDS: set = set()

# In-memory TTL caches to eliminate per-request Postgres egress on revoked_tokens & users
_REVOKED_TOKEN_HASHES: set = set()
_REVOKED_CACHE_LOADED: bool = False
_REVOKED_CACHE_REFRESHED_AT: float = 0.0
REVOKED_CACHE_TTL_SEC: float = 60.0
_REVOKED_CACHE_ERROR_BACKOFF_SEC: float = 5.0
_REVOKED_CACHE_LOCK_BY_LOOP: dict = {}

_USER_ACTIVE_CACHE: dict = {}  # user_id -> (expires_at_mono, Optional[bool])
USER_ACTIVE_CACHE_TTL_SEC: float = 30.0
_USER_ACTIVE_CACHE_MAX_SIZE: int = 1024

_ADMIN_USER_CACHE: dict = {}  # f"{user_id}|{phone}" -> (expires_at_mono, Optional[dict])
ADMIN_USER_CACHE_TTL_SEC: float = 30.0
_ADMIN_USER_CACHE_MAX_SIZE: int = 128

def _get_revoked_cache_lock() -> asyncio.Lock:
    loop = asyncio.get_running_loop()
    lock = _REVOKED_CACHE_LOCK_BY_LOOP.get(id(loop))
    if lock is None:
        if len(_REVOKED_CACHE_LOCK_BY_LOOP) > 16:
            _REVOKED_CACHE_LOCK_BY_LOOP.clear()
        lock = asyncio.Lock()
        _REVOKED_CACHE_LOCK_BY_LOOP[id(loop)] = lock
    return lock

def invalidate_revoked_tokens_cache() -> None:
    """Force the next auth check to reload active revoked token hashes from Postgres."""
    global _REVOKED_CACHE_LOADED, _REVOKED_CACHE_REFRESHED_AT
    _REVOKED_CACHE_LOADED = False
    _REVOKED_CACHE_REFRESHED_AT = 0.0
    _REVOKED_TOKEN_HASHES.clear()

def invalidate_user_active_cache(user_id: Optional[str] = None) -> None:
    """Clear cached active/admin status immediately on suspension, reinstatement, logout, or deletion."""
    if user_id is None:
        _USER_ACTIVE_CACHE.clear()
        _ADMIN_USER_CACHE.clear()
        return
    uid = str(user_id)
    _USER_ACTIVE_CACHE.pop(uid, None)
    stale_admin_keys = [k for k in _ADMIN_USER_CACHE if k.startswith(f"{uid}|")]
    for k in stale_admin_keys:
        _ADMIN_USER_CACHE.pop(k, None)

def reset_auth_caches() -> None:
    """Clear all in-memory auth/revocation caches (used by test teardown)."""
    REVOKED_TOKENS.clear()
    REVOKED_USER_IDS.clear()
    invalidate_revoked_tokens_cache()
    invalidate_user_active_cache()

def hash_token_for_revocation(token: str) -> str:
    return hashlib.sha256(token.encode("utf-8")).hexdigest()

def revoke_token(token: str) -> None:
    REVOKED_TOKENS.add(token)
    if token:
        _REVOKED_TOKEN_HASHES.add(hash_token_for_revocation(token))

async def refresh_revoked_tokens_cache(db: AsyncSession, *, force: bool = False) -> set:
    """Refresh active (non-expired) revoked token hashes at most once per TTL window."""
    global _REVOKED_CACHE_LOADED, _REVOKED_CACHE_REFRESHED_AT
    now_mono = time.monotonic()
    if not force and _REVOKED_CACHE_LOADED and (now_mono - _REVOKED_CACHE_REFRESHED_AT) < REVOKED_CACHE_TTL_SEC:
        return _REVOKED_TOKEN_HASHES
    lock = _get_revoked_cache_lock()
    async with lock:
        now_mono = time.monotonic()
        if not force and _REVOKED_CACHE_LOADED and (now_mono - _REVOKED_CACHE_REFRESHED_AT) < REVOKED_CACHE_TTL_SEC:
            return _REVOKED_TOKEN_HASHES
        try:
            now_utc = datetime.now(timezone.utc)
            rows = (
                await db.execute(
                    select(RevokedToken.token_hash).where(
                        or_(RevokedToken.expires_at.is_(None), RevokedToken.expires_at > now_utc)
                    )
                )
            ).scalars().all()
            refreshed = {str(h) for h in rows if h}
            # Preserve any hashes revoked locally while this refresh query was in flight.
            for raw_tok in list(REVOKED_TOKENS):
                if raw_tok:
                    refreshed.add(hash_token_for_revocation(raw_tok))
            _REVOKED_TOKEN_HASHES.clear()
            _REVOKED_TOKEN_HASHES.update(refreshed)
            _REVOKED_CACHE_LOADED = True
            _REVOKED_CACHE_REFRESHED_AT = time.monotonic()
        except Exception:
            # Back off briefly on transient DB errors instead of hammering Postgres on every request.
            _REVOKED_CACHE_REFRESHED_AT = time.monotonic() - max(0.0, REVOKED_CACHE_TTL_SEC - _REVOKED_CACHE_ERROR_BACKOFF_SEC)
    return _REVOKED_TOKEN_HASHES

async def persist_revoked_token(db: AsyncSession, token: str, payload: Optional[dict] = None) -> None:
    revoke_token(token)
    if not token:
        return
    token_hash = hash_token_for_revocation(token)
    existing = (
        await db.execute(select(RevokedToken.token_hash).where(RevokedToken.token_hash == token_hash))
    ).scalars().first()
    if existing:
        return
    exp_ts = payload.get("exp") if isinstance(payload, dict) else None
    expires_at = None
    if isinstance(exp_ts, (int, float)):
        try:
            expires_at = datetime.fromtimestamp(exp_ts, tz=timezone.utc)
        except Exception:
            expires_at = None
    db.add(
        RevokedToken(
            token_hash=token_hash,
            user_id=payload.get("sub") if isinstance(payload, dict) else None,
            expires_at=expires_at,
            revoked_at=datetime.now(timezone.utc),
        )
    )
    await db.commit()

def is_token_revoked(token: str) -> bool:
    if token in REVOKED_TOKENS:
        return True
    if not token:
        return False
    return hash_token_for_revocation(token) in _REVOKED_TOKEN_HASHES

async def is_token_revoked_persistent(db: AsyncSession, token: str) -> bool:
    if not token:
        return False
    if token in REVOKED_TOKENS:
        return True
    token_hash = hash_token_for_revocation(token)
    if token_hash in _REVOKED_TOKEN_HASHES:
        REVOKED_TOKENS.add(token)
        return True
    await refresh_revoked_tokens_cache(db)
    if token_hash in _REVOKED_TOKEN_HASHES:
        REVOKED_TOKENS.add(token)
        return True
    return False

def revoke_user_sessions(user_id: str) -> None:
    REVOKED_USER_IDS.add(user_id)
    invalidate_user_active_cache(user_id)

def reinstate_user_sessions(user_id: str) -> None:
    REVOKED_USER_IDS.discard(user_id)
    invalidate_user_active_cache(user_id)

def is_user_suspended(user_id: str) -> bool:
    return user_id in REVOKED_USER_IDS

def create_access_token(data: dict, expires_delta: Optional[timedelta] = None) -> str:
    to_encode = data.copy()
    if expires_delta:
        expire = datetime.now(timezone.utc) + expires_delta
    else:
        expire = datetime.now(timezone.utc) + timedelta(minutes=settings.ACCESS_TOKEN_EXPIRE_MINUTES)
    to_encode.update({"exp": expire, "jti": secrets.token_hex(12), "token_use": "access"})
    return jwt.encode(to_encode, settings.SECRET_KEY, algorithm=settings.ALGORITHM)

def create_refresh_token(data: dict, expires_delta: Optional[timedelta] = None) -> str:
    to_encode = data.copy()
    expire = datetime.now(timezone.utc) + (expires_delta or timedelta(days=30))
    to_encode.update({"exp": expire, "jti": secrets.token_hex(16), "token_use": "refresh"})
    return jwt.encode(to_encode, settings.SECRET_KEY, algorithm=settings.ALGORITHM)

def decode_access_token(token: str) -> Optional[dict]:
    try:
        payload = jwt.decode(token, settings.SECRET_KEY, algorithms=[settings.ALGORITHM])
        if payload.get("token_use") == "refresh":
            return None
        return payload
    except JWTError:
        return None

def decode_refresh_token(token: str) -> Optional[dict]:
    try:
        payload = jwt.decode(token, settings.SECRET_KEY, algorithms=[settings.ALGORITHM])
        if payload.get("token_use") != "refresh":
            return None
        return payload
    except JWTError:
        return None

async def get_current_user_payload(
    credentials: Optional[HTTPAuthorizationCredentials] = Depends(security_bearer),
    db: AsyncSession = Depends(get_db),
) -> dict:
    if not credentials:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Authentication token required"
        )
    token = credentials.credentials
    if token in REVOKED_TOKENS:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="सत्र समाप्त हो गया है। कृपया पुनः लॉगिन करें (Token has been revoked. Please log in again)"
        )
    payload = decode_access_token(token)
    if not payload:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid or expired authentication token"
        )
    from app.services.play_reviewer import is_reviewer_token_active
    if not is_reviewer_token_active(payload):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Play review credentials have been revoked or rotated."
        )
    user_id = payload.get("sub")
    if user_id and is_user_suspended(user_id):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="खाता निलंबित है (Account has been suspended by administration)"
        )
    # Check in-memory TTL-cached revoked token hashes (zero DB queries when warm).
    if await is_token_revoked_persistent(db, token):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="सत्र समाप्त हो गया है। कृपया पुनः लॉगिन करें (Token has been revoked. Please log in again)"
        )
    user_active: Optional[bool] = None
    if user_id:
        now_mono = time.monotonic()
        cached_active = _USER_ACTIVE_CACHE.get(str(user_id))
        if cached_active is not None and cached_active[0] > now_mono:
            user_active = cached_active[1]
        else:
            user_active = (
                await db.execute(select(User.is_active).where(User.id == user_id))
            ).scalar_one_or_none()
            if len(_USER_ACTIVE_CACHE) >= _USER_ACTIVE_CACHE_MAX_SIZE:
                _USER_ACTIVE_CACHE.clear()
            _USER_ACTIVE_CACHE[str(user_id)] = (now_mono + USER_ACTIVE_CACHE_TTL_SEC, user_active)
    if user_active is False:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="खाता निलंबित है (Account has been suspended by administration)"
        )
    return payload


async def get_optional_user_payload(
    credentials: Optional[HTTPAuthorizationCredentials] = Depends(security_bearer),
    db: AsyncSession = Depends(get_db),
) -> Optional[dict]:
    """Best-effort token parser for public catalog/store browsing without failing unauthenticated callers."""
    if not credentials:
        return None
    token = credentials.credentials
    if token in REVOKED_TOKENS:
        return None
    payload = decode_access_token(token)
    if not payload:
        return None
    if await is_token_revoked_persistent(db, token):
        return None
    from app.services.play_reviewer import is_reviewer_token_active
    if not is_reviewer_token_active(payload):
        return None
    return payload

async def get_current_admin(
    request: Request,
    credentials: Optional[HTTPAuthorizationCredentials] = Depends(security_bearer),
    api_key: Optional[str] = Depends(admin_key_header),
    db: AsyncSession = Depends(get_db)
) -> dict:
    # 1. API Key check
    if (api_key and settings.ADMIN_API_KEY
            and not settings.ADMIN_API_KEY.startswith("dev-insecure-")
            and secrets.compare_digest(api_key, settings.ADMIN_API_KEY)):
        return {"sub": "admin_key_user", "role": "super_admin", "phone": "9800000099", "is_active": True}
    
    # 2. JWT Bearer Token check with authoritative database validation
    if credentials:
        if await is_token_revoked_persistent(db, credentials.credentials):
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail="Admin session has been revoked. Please sign in again.",
                headers={"WWW-Authenticate": "Bearer"},
            )
        payload = decode_access_token(credentials.credentials)
        if not payload:
            # Expired, malformed, or invalidly signed admin JWT must return 401 (not 403)
            # so the Admin Panel immediately clears the dead token and prompts re-login.
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail="Admin session has expired or is invalid. Please sign in again.",
                headers={"WWW-Authenticate": "Bearer"},
            )
        if payload.get("role") in ["admin", "super_admin", "hub_manager"]:
            user_id = payload.get("sub")
            phone = payload.get("phone")
            cache_key = f"{user_id}|{phone}"
            now_mono = time.monotonic()
            cached_adm = _ADMIN_USER_CACHE.get(cache_key)
            if cached_adm is not None and cached_adm[0] > now_mono:
                adm_rec = cached_adm[1]
            else:
                res = await db.execute(
                    select(User)
                    .options(load_only(User.id, User.phone, User.role, User.name, User.is_active))
                    .where((User.id == user_id) | (User.phone == phone))
                )
                user = res.scalars().first()
                if user:
                    adm_rec = {
                        "sub": user.id,
                        "phone": user.phone,
                        "role": user.role,
                        "name": user.name or payload.get("name", "Admin"),
                        "is_active": user.is_active,
                    }
                else:
                    adm_rec = None
                if len(_ADMIN_USER_CACHE) >= _ADMIN_USER_CACHE_MAX_SIZE:
                    _ADMIN_USER_CACHE.clear()
                _ADMIN_USER_CACHE[cache_key] = (now_mono + ADMIN_USER_CACHE_TTL_SEC, adm_rec)
            if adm_rec:
                if not adm_rec["is_active"]:
                    raise HTTPException(
                        status_code=status.HTTP_403_FORBIDDEN,
                        detail="प्रशासनिक खाता निलंबित है (Admin account has been suspended)"
                    )
                if adm_rec["role"] not in ["admin", "super_admin", "hub_manager"]:
                    raise HTTPException(
                        status_code=status.HTTP_403_FORBIDDEN,
                        detail="अपर्याप्त अनुमति (Insufficient privileges: User role revoked)"
                    )
                return dict(adm_rec)
            # A signed token is not sufficient if the authoritative admin record is missing.
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Administrative account not found"
            )

    raise HTTPException(
        status_code=status.HTTP_403_FORBIDDEN,
        detail="प्रशासनिक अनुमति आवश्यक है (Administrative privileges required)"
    )

async def require_super_admin(admin_payload: dict = Depends(get_current_admin)) -> dict:
    role = admin_payload.get("role")
    if role in ["admin", "super_admin"]:
        return admin_payload
    raise HTTPException(
        status_code=status.HTTP_403_FORBIDDEN,
        detail="Role-Based Access Control: 'Hub Manager' is restricted from accessing Financials/Batch Payouts, Master Catalog Pricing Settings, and System Audit Logs. Super Admin privilege required."
    )

require_hub_manager_or_super_admin = get_current_admin
