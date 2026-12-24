import hashlib
import secrets
from datetime import datetime, timedelta, timezone
from typing import Optional, Any
from jose import jwt, JWTError
from passlib.context import CryptContext
from fastapi import HTTPException, status, Depends, Request
from fastapi.security import HTTPBearer, HTTPAuthorizationCredentials, APIKeyHeader
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy import select, literal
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

def hash_token_for_revocation(token: str) -> str:
    return hashlib.sha256(token.encode("utf-8")).hexdigest()

def revoke_token(token: str) -> None:
    REVOKED_TOKENS.add(token)

async def persist_revoked_token(db: AsyncSession, token: str, payload: Optional[dict] = None) -> None:
    revoke_token(token)
    if not token:
        return
    token_hash = hash_token_for_revocation(token)
    existing = (
        await db.execute(select(RevokedToken).where(RevokedToken.token_hash == token_hash))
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
    return token in REVOKED_TOKENS

async def is_token_revoked_persistent(db: AsyncSession, token: str) -> bool:
    if token in REVOKED_TOKENS:
        return True
    token_hash = hash_token_for_revocation(token)
    row = (
        await db.execute(select(RevokedToken.token_hash).where(RevokedToken.token_hash == token_hash))
    ).scalars().first()
    if row:
        REVOKED_TOKENS.add(token)
        return True
    return False

def revoke_user_sessions(user_id: str) -> None:
    REVOKED_USER_IDS.add(user_id)

def reinstate_user_sessions(user_id: str) -> None:
    REVOKED_USER_IDS.discard(user_id)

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
    # Single combined round-trip verifying persistent revocation AND active user flag together.
    token_hash = hash_token_for_revocation(token)
    revoked_exists = (
        select(literal(1))
        .where(RevokedToken.token_hash == token_hash)
        .exists()
    )
    if user_id:
        user_active_subq = (
            select(User.is_active)
            .where(User.id == user_id)
            .scalar_subquery()
        )
        auth_row = (await db.execute(select(revoked_exists, user_active_subq))).first()
        is_revoked_db = bool(auth_row and auth_row[0])
        user_active = auth_row[1] if auth_row is not None else None
    else:
        is_revoked_db = bool((await db.execute(select(revoked_exists))).scalar())
        user_active = None
    if is_revoked_db:
        REVOKED_TOKENS.add(token)
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="सत्र समाप्त हो गया है। कृपया पुनः लॉगिन करें (Token has been revoked. Please log in again)"
        )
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
            res = await db.execute(select(User).where((User.id == user_id) | (User.phone == phone)))
            user = res.scalars().first()
            if user:
                if not user.is_active:
                    raise HTTPException(
                        status_code=status.HTTP_403_FORBIDDEN,
                        detail="प्रशासनिक खाता निलंबित है (Admin account has been suspended)"
                    )
                if user.role not in ["admin", "super_admin", "hub_manager"]:
                    raise HTTPException(
                        status_code=status.HTTP_403_FORBIDDEN,
                        detail="अपर्याप्त अनुमति (Insufficient privileges: User role revoked)"
                    )
                return {
                    "sub": user.id,
                    "phone": user.phone,
                    "role": user.role,
                    "name": user.name or payload.get("name", "Admin"),
                    "is_active": user.is_active
                }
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
