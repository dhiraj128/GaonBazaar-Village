import asyncio
import hashlib
import logging
import os
import re
import secrets
import weakref
from datetime import datetime, timedelta, timezone
from functools import lru_cache
import json
from typing import Any, Dict, List, Optional

from fastapi import HTTPException, status
from sqlalchemy import func, update
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.future import select

from app.core.config import settings
from app.models.base import (
    Address,
    GlobalCatalogItem,
    Order,
    OrderItem,
    OrderTimeline,
    PayoutAccount,
    Runner,
    Store,
    StoreProduct,
    User,
)
from app.services.catalog_service import (
    ensure_categories_and_catalog_seeded,
    normalize_product_variants,
)
from app.services.pricing_service import compute_item_pricing

logger = logging.getLogger("gaonbazaar.play_reviewer")

_REVIEWER_PROVISION_LOCKS: "weakref.WeakKeyDictionary[asyncio.AbstractEventLoop, asyncio.Lock]" = (
    weakref.WeakKeyDictionary()
)


def _get_reviewer_provision_lock() -> asyncio.Lock:
    """Returns an event-loop-scoped lock so startup and concurrent logins serialize safely."""
    loop = asyncio.get_running_loop()
    lock = _REVIEWER_PROVISION_LOCKS.get(loop)
    if lock is None:
        lock = asyncio.Lock()
        _REVIEWER_PROVISION_LOCKS[loop] = lock
    return lock

REVIEWER_ROLES = ("customer", "vendor", "runner")
REVIEWER_CUSTOMER_USER_ID = "rev_play_customer_user"
REVIEWER_VENDOR_USER_ID = "rev_play_vendor_user"
REVIEWER_RUNNER_USER_ID = "rev_play_runner_user"
REVIEWER_SANDBOX_CUSTOMER_HELPER_ID = "rev_play_sandbox_cust_01"

REVIEWER_USER_IDS = {
    REVIEWER_CUSTOMER_USER_ID,
    REVIEWER_VENDOR_USER_ID,
    REVIEWER_RUNNER_USER_ID,
    REVIEWER_SANDBOX_CUSTOMER_HELPER_ID,
    "rev_play_vendor_02",
    "rev_play_vendor_03",
    "rev_play_vendor_04",
    "rev_play_vendor_05",
}
REVIEWER_USER_PREFIX = "rev_play_"
REVIEWER_STORE_ID = "rev_play_demo_store_01"
REVIEWER_STORE_IDS = {
    REVIEWER_STORE_ID,
    "rev_play_demo_store_02",
    "rev_play_demo_store_03",
    "rev_play_demo_store_04",
    "rev_play_demo_store_05",
}
REVIEWER_RUNNER_ID = "rev_play_demo_runner_01"
REVIEWER_RUNNER_IDS = {REVIEWER_RUNNER_ID}
REVIEWER_ORDER_PREFIX = "rev_ord_"
REVIEWER_PAYOUT_IDS = {"rev_play_payout_vnd", "rev_play_payout_run"}
REVIEWER_MIN_CATALOG_PRODUCTS = 181

REVIEWER_SANDBOX_STORES: List[Dict[str, Any]] = [
    {
        "role_key": "kirana_hub",
        "store_id": REVIEWER_STORE_ID,
        "owner_id": REVIEWER_VENDOR_USER_ID,
        "payout_id": "rev_play_payout_vnd",
        "shop_name": "Sharda Demo Gramin Kirana",
        "owner_name": "Rakesh Demo Partner",
        "category": "Grocery",
        "latitude": 26.2665,
        "longitude": 85.3218,
        "landmark": "",
        "upi_id": "demo.store@okaxis",
    },
    {
        "role_key": "fresh_basket",
        "store_id": "rev_play_demo_store_02",
        "owner_id": "rev_play_vendor_02",
        "payout_id": "rev_play_payout_vnd_02",
        "shop_name": "Gramin Fresh Fruits, Veg & Dairy",
        "owner_name": "Sunita Devi Fresh Mart",
        "category": "Vegetables",
        "latitude": 26.2692,
        "longitude": 85.3242,
        "landmark": "Sabzi Mandi Demo Lane",
        "upi_id": "fresh.demo@okaxis",
    },
    {
        "role_key": "rasoi_kitchen",
        "store_id": "rev_play_demo_store_03",
        "owner_id": "rev_play_vendor_03",
        "payout_id": "rev_play_payout_vnd_03",
        "shop_name": "Apna Gaon Rasoi & Snacks",
        "owner_name": "Manoj Rasoi Kitchen",
        "category": "Food",
        "latitude": 26.2718,
        "longitude": 85.3170,
        "landmark": "Station Chowk Food Court",
        "upi_id": "rasoi.demo@okaxis",
    },
    {
        "role_key": "vastralay_fashion",
        "store_id": "rev_play_demo_store_04",
        "owner_id": "rev_play_vendor_04",
        "payout_id": "rev_play_payout_vnd_04",
        "shop_name": "Vastralay Fashion & Footwear",
        "owner_name": "Kavita Garments & Shoes",
        "category": "Fashion",
        "latitude": 26.2602,
        "longitude": 85.3275,
        "landmark": "Kapda Patti Market",
        "upi_id": "vastra.demo@okaxis",
    },
    {
        "role_key": "digi_bazaar",
        "store_id": "rev_play_demo_store_05",
        "owner_id": "rev_play_vendor_05",
        "payout_id": "rev_play_payout_vnd_05",
        "shop_name": "DigiBazaar Electronics & Beauty",
        "owner_name": "Vikram Tech & Care Hub",
        "category": "Electronics",
        "latitude": 26.2588,
        "longitude": 85.3125,
        "landmark": "Electronics & Apna Beauty Arcade",
        "upi_id": "digi.demo@okaxis",
    },
]


@lru_cache(maxsize=1)
def _load_reviewer_catalog_seed() -> List[Dict[str, Any]]:
    seed_path = os.path.abspath(
        os.path.join(os.path.dirname(__file__), "..", "..", "data", "pilot_catalog_seed.json")
    )
    if not os.path.exists(seed_path):
        logger.warning("Reviewer catalog seed file not found at %s", seed_path)
        return []
    with open(seed_path, "r", encoding="utf-8") as fh:
        payload = json.load(fh)
    return list(payload.get("products") or [])


def _clean_flag(val: Any) -> bool:
    if isinstance(val, bool):
        return val
    return str(val or "").strip().lower() in ("1", "true", "yes", "on")


def is_play_review_enabled() -> bool:
    raw = os.getenv("PLAY_STORE_REVIEW_ENABLED")
    if raw is not None:
        return _clean_flag(raw)
    return bool(getattr(settings, "PLAY_STORE_REVIEW_ENABLED", False))


def _normalize_reviewer_phone(raw: Optional[str]) -> str:
    digits = re.sub(r"\D", "", (raw or "").strip())
    if len(digits) == 12 and digits.startswith("91"):
        digits = digits[2:]
    elif len(digits) == 11 and digits.startswith("0"):
        digits = digits[1:]
    if re.fullmatch(r"[6-9]\d{9}", digits):
        return digits
    return ""


def _read_setting_or_env(key: str) -> str:
    env_val = os.getenv(key)
    if env_val is not None:
        return env_val.strip()
    return str(getattr(settings, key, "") or "").strip()


def get_shared_play_reviewer_config() -> Optional[Dict[str, str]]:
    """
    Returns configured shared reviewer phone and verification secret (plain 6-digit
    code or sha256 digest) used across Customer, Vendor, and Runner apps when
    PLAY_STORE_REVIEW_ENABLED is active. Never uses hardcoded credentials.
    """
    if not is_play_review_enabled():
        return None
    phone = _normalize_reviewer_phone(_read_setting_or_env("PLAY_REVIEW_SHARED_PHONE"))
    code = _read_setting_or_env("PLAY_REVIEW_SHARED_CODE")
    code_hash = _read_setting_or_env("PLAY_REVIEW_SHARED_CODE_HASH")
    if not phone:
        return None
    if code and re.fullmatch(r"\d{6}", code):
        return {"phone": phone, "code": code, "code_hash": "", "mode": "shared"}
    if code_hash:
        clean_hash = code_hash.lower().removeprefix("sha256:").strip()
        if re.fullmatch(r"[0-9a-f]{64}", clean_hash):
            return {"phone": phone, "code": "", "code_hash": clean_hash, "mode": "shared"}
    return None


def get_play_reviewer_role_config(role: str) -> Optional[Dict[str, str]]:
    """
    Returns configured reviewer phone and verification secret (plain 6-digit code
    or sha256 digest) for a role when PLAY_STORE_REVIEW_ENABLED is active.
    Prefers explicit per-role variables if set, falling back to shared reviewer
    credentials (`PLAY_REVIEW_SHARED_PHONE` + `PLAY_REVIEW_SHARED_CODE`).
    Returns None if disabled, invalid role, or incomplete.
    """
    if not is_play_review_enabled():
        return None
    norm_role = (role or "").strip().lower()
    if norm_role not in REVIEWER_ROLES:
        return None

    upper = norm_role.upper()
    phone = _normalize_reviewer_phone(_read_setting_or_env(f"PLAY_REVIEW_{upper}_PHONE"))
    code = _read_setting_or_env(f"PLAY_REVIEW_{upper}_CODE")
    code_hash = _read_setting_or_env(f"PLAY_REVIEW_{upper}_CODE_HASH")

    if phone:
        if code and re.fullmatch(r"\d{6}", code):
            return {"role": norm_role, "phone": phone, "code": code, "code_hash": "", "mode": "per_role"}
        if code_hash:
            clean_hash = code_hash.lower().removeprefix("sha256:").strip()
            if re.fullmatch(r"[0-9a-f]{64}", clean_hash):
                return {"role": norm_role, "phone": phone, "code": "", "code_hash": clean_hash, "mode": "per_role"}

    shared = get_shared_play_reviewer_config()
    if shared is not None:
        return {
            "role": norm_role,
            "phone": shared["phone"],
            "code": shared["code"],
            "code_hash": shared["code_hash"],
            "mode": "shared",
        }
    return None


def is_any_play_reviewer_phone(clean_phone: str) -> bool:
    if not is_play_review_enabled() or not clean_phone:
        return False
    shared = get_shared_play_reviewer_config()
    if shared and secrets.compare_digest(clean_phone, shared["phone"]):
        return True
    for role in REVIEWER_ROLES:
        cfg = get_play_reviewer_role_config(role)
        if cfg and secrets.compare_digest(clean_phone, cfg["phone"]):
            return True
    return False


def find_play_reviewer_role_by_phone(clean_phone: str) -> Optional[str]:
    """Returns a unique role ONLY when the phone is restricted to a single per-role reviewer."""
    if not is_play_review_enabled() or not clean_phone:
        return None
    matches = []
    for role in REVIEWER_ROLES:
        cfg = get_play_reviewer_role_config(role)
        if cfg and secrets.compare_digest(clean_phone, cfg["phone"]):
            matches.append(role)
    if len(matches) == 1:
        return matches[0]
    return None


def is_active_play_reviewer_login(clean_phone: str, role: str) -> bool:
    cfg = get_play_reviewer_role_config(role)
    if not cfg:
        return False
    return secrets.compare_digest(clean_phone, cfg["phone"])


def verify_play_reviewer_code(role: str, submitted_otp: str) -> bool:
    cfg = get_play_reviewer_role_config(role)
    if not cfg:
        return False
    clean_otp = (submitted_otp or "").strip()
    if not re.fullmatch(r"\d{6}", clean_otp):
        return False
    if cfg.get("code"):
        return secrets.compare_digest(clean_otp, cfg["code"])
    if cfg.get("code_hash"):
        submitted_sha = hashlib.sha256(clean_otp.encode("utf-8")).hexdigest()
        return secrets.compare_digest(submitted_sha, cfg["code_hash"])
    return False


def reviewer_user_id_for_role(role: str) -> str:
    norm = (role or "").strip().lower()
    if norm == "vendor":
        return REVIEWER_VENDOR_USER_ID
    if norm == "runner":
        return REVIEWER_RUNNER_USER_ID
    return REVIEWER_CUSTOMER_USER_ID


def is_reviewer_user_id(user_id: Optional[str]) -> bool:
    if not user_id:
        return False
    uid = str(user_id).strip()
    return uid in REVIEWER_USER_IDS or uid.startswith(REVIEWER_USER_PREFIX)


def is_reviewer_store_id(store_id: Optional[str]) -> bool:
    if not store_id:
        return False
    sid = str(store_id).strip()
    return sid in REVIEWER_STORE_IDS or sid.startswith(REVIEWER_USER_PREFIX)


def is_reviewer_runner_id(runner_id: Optional[str]) -> bool:
    if not runner_id:
        return False
    rid = str(runner_id).strip()
    return rid in REVIEWER_RUNNER_IDS or rid.startswith(REVIEWER_USER_PREFIX)


def is_reviewer_order_id(order_id: Optional[str]) -> bool:
    if not order_id:
        return False
    return str(order_id).strip().startswith(REVIEWER_ORDER_PREFIX)


def is_reviewer_payload(payload: Optional[dict]) -> bool:
    if not isinstance(payload, dict):
        return False
    return bool(payload.get("is_reviewer")) or is_reviewer_user_id(payload.get("sub"))


def is_reviewer_token_active(payload: Optional[dict]) -> bool:
    """
    Validates that a JWT carrying reviewer status (or belonging to a reviewer user ID)
    remains active, matches its bound role + user ID, and matches active Play Review env config.
    Disabling PLAY_STORE_REVIEW_ENABLED or rotating/clearing env credentials immediately
    revokes existing reviewer tokens.
    """
    if not isinstance(payload, dict):
        return False
    sub = payload.get("sub")
    if not payload.get("is_reviewer") and not is_reviewer_user_id(sub):
        return True
    role = (payload.get("reviewer_role") or payload.get("role") or "").strip().lower()
    if role not in REVIEWER_ROLES:
        return False
    if (payload.get("role") or "").strip().lower() != role:
        return False
    if str(sub or "").strip() != reviewer_user_id_for_role(role):
        return False
    phone = _normalize_reviewer_phone(payload.get("phone"))
    cfg = get_play_reviewer_role_config(role)
    if not cfg or not phone:
        return False
    return secrets.compare_digest(phone, cfg["phone"])


def _safe_non_dialable_phone(tag: str) -> str:
    return tag[:15]


def _role_phone_prefix(role: str) -> str:
    norm = (role or "").strip().lower()
    if norm == "vendor":
        return "rv"
    if norm == "runner":
        return "rr"
    return "rc"


def sandbox_storage_phone(role: str, real_phone: Optional[str]) -> str:
    """
    Encodes a role-scoped unique DB phone key (`rc_<10d>`, `rv_<10d>`, `rr_<10d>`)
    so PostgreSQL `users.phone` stays unique across all 3 reviewer roles sharing
    one Play Review mobile number and never matches a normal 10-digit user lookup.
    """
    clean = _normalize_reviewer_phone(real_phone)
    prefix = _role_phone_prefix(role)
    if clean:
        return f"{prefix}_{clean}"[:15]
    return _safe_non_dialable_phone(f"rev_{prefix}_00")


def public_reviewer_phone_for_user(user: Any) -> str:
    """Returns the external 10-digit reviewer phone for JWT/API display."""
    if user is None:
        return ""
    role = (getattr(user, "role", None) or "").strip().lower()
    cfg = get_play_reviewer_role_config(role)
    if cfg and cfg.get("phone"):
        return cfg["phone"]
    raw_phone = str(getattr(user, "phone", "") or "").strip()
    if len(raw_phone) == 13 and raw_phone[:3] in ("rc_", "rv_", "rr_"):
        normalized = _normalize_reviewer_phone(raw_phone[3:])
        if normalized:
            return normalized
    normalized = _normalize_reviewer_phone(raw_phone)
    return normalized or raw_phone


async def _find_real_user_phone_conflict(db: AsyncSession, clean_phone: Optional[str]) -> Optional[User]:
    """Returns an existing non-reviewer User holding `clean_phone`, or None."""
    normalized = _normalize_reviewer_phone(clean_phone)
    if not normalized:
        return None
    return (
        await db.execute(
            select(User).where(
                User.phone == normalized,
                ~User.id.like(f"{REVIEWER_USER_PREFIX}%"),
            )
        )
    ).scalars().first()


async def check_reviewer_real_user_phone_collision(db: AsyncSession, clean_phone: Optional[str]) -> None:
    conflict = await _find_real_user_phone_conflict(db, clean_phone)
    if conflict is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Configured reviewer phone collides with an existing non-reviewer user account.",
        )


async def _upsert_sandbox_user(
    db: AsyncSession,
    *,
    user_id: str,
    storage_phone: str,
    real_phone: Optional[str] = None,
    name: str,
    role: str,
    lang: str,
    kyc_verified: bool = False,
    payout_verified: bool = False,
) -> User:
    if real_phone:
        await check_reviewer_real_user_phone_collision(db, real_phone)

    user = (await db.execute(select(User).where(User.id == user_id))).scalars().first()
    target_phone = storage_phone[:15]
    if user is None:
        conflict = (await db.execute(select(User).where(User.phone == target_phone))).scalars().first()
        if conflict is not None and conflict.id != user_id:
            if is_reviewer_user_id(conflict.id):
                conflict.phone = _safe_non_dialable_phone(f"rev_old_{secrets.token_hex(3)}")
                await db.flush()
            else:
                raise HTTPException(
                    status_code=status.HTTP_409_CONFLICT,
                    detail="Configured reviewer phone collides with an existing non-reviewer user account.",
                )
        user = User(
            id=user_id,
            phone=target_phone,
            name=name,
            role=role,
            preferred_language=lang,
            primary_village="Chaturshi" if role == "customer" else "Minapur",
            primary_panchayat="Minapur",
            kyc_status="sandbox_demo_approved" if kyc_verified else "unverified",
            aadhaar_number="XXXX-XXXX-0001" if kyc_verified else None,
            aadhaar_data=(
                {
                    "name": name,
                    "dob": "1991-01-15",
                    "age_years": 35,
                    "age_verified_18_plus": True,
                    "digital_signature_verified": False,
                    "is_sandbox_demo": True,
                    "verification_method": "PLAY_REVIEW_SANDBOX_DEMO",
                }
                if kyc_verified
                else None
            ),
            payout_account_verified=payout_verified,
            is_active=True,
        )
        db.add(user)
    else:
        if user.phone != target_phone:
            conflict = (await db.execute(select(User).where(User.phone == target_phone))).scalars().first()
            if conflict is not None and conflict.id != user_id:
                if is_reviewer_user_id(conflict.id):
                    conflict.phone = _safe_non_dialable_phone(f"rev_old_{secrets.token_hex(3)}")
                    await db.flush()
                else:
                    raise HTTPException(
                        status_code=status.HTTP_409_CONFLICT,
                        detail="Configured reviewer phone collides with an existing non-reviewer user account.",
                    )
            user.phone = target_phone
        user.role = role
        user.is_active = True
        user.deactivated_at = None
        if lang in ("hi", "en"):
            user.preferred_language = lang
        if kyc_verified:
            user.kyc_status = "sandbox_demo_approved"
            user.aadhaar_data = {
                "name": name,
                "dob": "1991-01-15",
                "age_years": 35,
                "age_verified_18_plus": True,
                "digital_signature_verified": False,
                "is_sandbox_demo": True,
                "verification_method": "PLAY_REVIEW_SANDBOX_DEMO",
            }
            user.payout_account_verified = payout_verified
    await db.flush()
    return user


async def _ensure_sandbox_store_and_products(
    db: AsyncSession,
    *,
    vendor_phone: Optional[str],
    lang: str,
) -> tuple[User, Store, list[StoreProduct]]:
    v_user: Optional[User] = None
    primary_store: Optional[Store] = None
    stores_by_role_key: Dict[str, Store] = {}

    for spec in REVIEWER_SANDBOX_STORES:
        is_primary = spec["store_id"] == REVIEWER_STORE_ID
        owner_u = await _upsert_sandbox_user(
            db,
            user_id=spec["owner_id"],
            storage_phone=(
                sandbox_storage_phone("vendor", vendor_phone)
                if is_primary
                else _safe_non_dialable_phone(spec["owner_id"][-10:])
            ),
            real_phone=vendor_phone if is_primary else None,
            name=spec["owner_name"],
            role="vendor",
            lang=lang if is_primary else "en",
            kyc_verified=True,
            payout_verified=True,
        )
        if is_primary:
            v_user = owner_u

        st = (await db.execute(select(Store).where(Store.id == spec["store_id"]))).scalars().first()
        if st is None:
            st = (await db.execute(select(Store).where(Store.owner_id == spec["owner_id"]))).scalars().first()
        if st is None:
            st = Store(
                id=spec["store_id"],
                owner_id=spec["owner_id"],
                shop_name=spec["shop_name"],
                owner_name=spec["owner_name"],
                category=spec["category"],
                latitude=spec["latitude"],
                longitude=spec["longitude"],
                village="Minapur",
                panchayat="Minapur",
                landmark=spec["landmark"],
                block="Minapur",
                district="Muzaffarpur",
                state="Bihar",
                pin_code="843128",
                is_online=True,
                is_approved=True,
                onboarding_submitted=True,
                is_featured=True,
                rating=4.8,
                commission_rate=0.0,
                upi_id=spec["upi_id"],
            )
            db.add(st)
        else:
            st.is_approved = True
            st.onboarding_submitted = True
            st.is_online = True
            st.commission_rate = 0.0
            st.shop_name = spec["shop_name"]
            st.category = spec["category"]
            st.latitude = spec["latitude"]
            st.longitude = spec["longitude"]
        await db.flush()
        stores_by_role_key[spec["role_key"]] = st
        if is_primary:
            primary_store = st

        pa = (await db.execute(select(PayoutAccount).where(PayoutAccount.user_id == spec["owner_id"]))).scalars().first()
        if pa is None:
            db.add(
                PayoutAccount(
                    id=spec["payout_id"],
                    user_id=spec["owner_id"],
                    role="vendor",
                    shop_name=spec["shop_name"],
                    account_holder_name=spec["owner_name"],
                    payout_method="upi",
                    upi_id=spec["upi_id"],
                    verification_status="VERIFIED",
                    is_active=True,
                )
            )
        else:
            pa.is_active = True
            pa.verification_status = "VERIFIED"

    assert v_user is not None and primary_store is not None

    all_rev_store_ids = [s["store_id"] for s in REVIEWER_SANDBOX_STORES]
    existing_rev_products = (
        await db.execute(select(StoreProduct).where(StoreProduct.store_id.in_(all_rev_store_ids)))
    ).scalars().all()
    existing_by_id: Dict[str, StoreProduct] = {sp.id: sp for sp in existing_rev_products}

    # Repair any stale legacy labels and restock existing sandbox products
    for sp in existing_rev_products:
        if sp.custom_name_en and "minapur special" in sp.custom_name_en.lower():
            sp.custom_name_en = re.sub(
                r"\s*\(?minapur\s+special\)?", "", sp.custom_name_en, flags=re.IGNORECASE
            ).strip() or sp.custom_name_en
        if (sp.stock_quantity or 0) < 25:
            sp.stock_quantity = 250
            sp.in_stock = True

    seed_items = _load_reviewer_catalog_seed()
    primary_store_products: list[StoreProduct] = []

    if seed_items:
        for item in seed_items:
            raw_role = str(item.get("store_role") or "kirana_hub")
            if raw_role == "boundary_mart":
                mapped_role = "vastralay_fashion" if item.get("category") == "Fashion" else "kirana_hub"
            else:
                mapped_role = raw_role if raw_role in stores_by_role_key else "kirana_hub"
            target_store = stores_by_role_key[mapped_role]

            pilot_key = str(item.get("pilot_key") or "").strip()
            sp_id = f"rev_play_{pilot_key.lower()}"
            vp = float(item.get("vendor_price") or item.get("price") or 50.0)
            mrp_val = float(item["mrp"]) if item.get("mrp") is not None else None
            category = str(item.get("category") or "Grocery")
            pricing = compute_item_pricing(vendor_price=vp, mrp=mrp_val, category=category)
            img_url = str(item.get("image_url") or "").strip()
            variants = normalize_product_variants(
                item.get("variants") or [],
                category=category,
                fallback_mrp=pricing["mrp"],
                fallback_image_url=img_url,
            )
            specs_json = json.dumps(item.get("specifications") or {}, ensure_ascii=False)
            variants_json = json.dumps(variants, ensure_ascii=False)
            clean_name_en = re.sub(
                r"\s*\(?minapur\s+special\)?", "", str(item.get("name_en") or "Product"), flags=re.IGNORECASE
            ).strip()
            clean_name_hi = str(item.get("name_hi") or clean_name_en)
            qty = max(25, int(item.get("stock_quantity") or 50))

            existing_sp = existing_by_id.get(sp_id)
            if existing_sp is None:
                sp = StoreProduct(
                    id=sp_id,
                    store_id=target_store.id,
                    global_product_id=None,
                    custom_name_en=clean_name_en,
                    custom_name_hi=clean_name_hi,
                    category=category,
                    subcategory=item.get("subcategory"),
                    brand=item.get("brand"),
                    variant=item.get("variant"),
                    sku_barcode=pilot_key or None,
                    unit=str(item.get("unit") or item.get("variant") or "1 unit"),
                    price=pricing["display_price"],
                    vendor_price=pricing["vendor_price"],
                    platform_markup=pricing["platform_markup"],
                    effective_markup=pricing["effective_markup"],
                    display_price=pricing["display_price"],
                    customer_price=pricing["display_price"],
                    item_margin=pricing["effective_markup"],
                    mrp=pricing["mrp"],
                    stock_quantity=qty,
                    in_stock=True,
                    image_url=img_url,
                    approval_status="approved",
                    image_status="VERIFIED",
                    image_source="reviewer_catalog_seed",
                    is_master_linked=False,
                    specifications_json=specs_json,
                    variants_json=variants_json,
                    warranty_info=item.get("warranty_info"),
                    return_policy_summary=item.get("return_policy_summary"),
                    requires_serial_tracking=bool(item.get("requires_serial_tracking", False)),
                )
                db.add(sp)
                existing_by_id[sp_id] = sp
            else:
                sp = existing_sp
                sp.store_id = target_store.id
                sp.custom_name_en = clean_name_en
                sp.custom_name_hi = clean_name_hi
                sp.category = category
                sp.subcategory = item.get("subcategory")
                sp.brand = item.get("brand")
                sp.variant = item.get("variant")
                sp.unit = str(item.get("unit") or item.get("variant") or "1 unit")
                sp.price = pricing["display_price"]
                sp.vendor_price = pricing["vendor_price"]
                sp.platform_markup = pricing["platform_markup"]
                sp.effective_markup = pricing["effective_markup"]
                sp.display_price = pricing["display_price"]
                sp.customer_price = pricing["display_price"]
                sp.item_margin = pricing["effective_markup"]
                sp.mrp = pricing["mrp"]
                sp.in_stock = True
                if (sp.stock_quantity or 0) < 25:
                    sp.stock_quantity = qty
                sp.image_url = img_url
                sp.approval_status = "approved"
                sp.image_status = "VERIFIED"
                sp.specifications_json = specs_json
                sp.variants_json = variants_json
                sp.warranty_info = item.get("warranty_info")
                sp.return_policy_summary = item.get("return_policy_summary")
                sp.requires_serial_tracking = bool(item.get("requires_serial_tracking", False))

            if target_store.id == REVIEWER_STORE_ID:
                primary_store_products.append(sp)
        await db.flush()
    else:
        primary_store_products = [sp for sp in existing_rev_products if sp.store_id == REVIEWER_STORE_ID]

    if not primary_store_products:
        primary_store_products = [sp for sp in existing_by_id.values() if sp.store_id == REVIEWER_STORE_ID]

    return v_user, primary_store, primary_store_products


async def _ensure_sandbox_runner(
    db: AsyncSession,
    *,
    runner_phone: Optional[str],
    lang: str,
) -> tuple[User, Runner]:
    r_user = await _upsert_sandbox_user(
        db,
        user_id=REVIEWER_RUNNER_USER_ID,
        storage_phone=sandbox_storage_phone("runner", runner_phone),
        real_phone=runner_phone,
        name="Manoj Demo Delivery Partner",
        role="runner",
        lang=lang,
        kyc_verified=True,
        payout_verified=True,
    )

    runner = (await db.execute(select(Runner).where(Runner.id == REVIEWER_RUNNER_ID))).scalars().first()
    if runner is None:
        runner = (await db.execute(select(Runner).where(Runner.user_id == REVIEWER_RUNNER_USER_ID))).scalars().first()
    if runner is None:
        runner = Runner(
            id=REVIEWER_RUNNER_ID,
            user_id=REVIEWER_RUNNER_USER_ID,
            full_name="Manoj Demo Delivery Partner",
            vehicle_type="Motorcycle",
            vehicle_number="BR06DEMO01",
            is_online=True,
            is_approved=True,
            onboarding_submitted=True,
            current_latitude=26.2655,
            current_longitude=85.3208,
            service_area_latitude=26.2650,
            service_area_longitude=85.3200,
            service_area_village="Minapur",
            service_area_panchayat="Minapur",
            service_area_block="Minapur",
            service_area_district="Muzaffarpur",
            service_area_state="Bihar",
            service_area_pin_code="843128",
            service_radius_km=8.0,
            upi_id="demo.runner@okaxis",
        )
        db.add(runner)
    else:
        runner.is_approved = True
        runner.onboarding_submitted = True
        runner.is_online = True
        runner.service_radius_km = 8.0
    await db.flush()

    run_pa = (await db.execute(select(PayoutAccount).where(PayoutAccount.user_id == REVIEWER_RUNNER_USER_ID))).scalars().first()
    if run_pa is None:
        db.add(
            PayoutAccount(
                id="rev_play_payout_run",
                user_id=REVIEWER_RUNNER_USER_ID,
                role="runner",
                account_holder_name="Manoj Demo Delivery Partner",
                payout_method="upi",
                upi_id="demo.runner@okaxis",
                verification_status="VERIFIED",
                is_active=True,
            )
        )
    else:
        run_pa.is_active = True
        run_pa.verification_status = "VERIFIED"

    return r_user, runner


async def _ensure_sandbox_order(
    db: AsyncSession,
    *,
    order_pk: str,
    display_order_id: str,
    customer_id: str,
    store: Store,
    vendor_id: str,
    runner_id: Optional[str],
    address_id: str,
    status_val: str,
    product: Optional[StoreProduct],
    placed_offset_minutes: int,
    delivered: bool = False,
) -> None:
    existing = (await db.execute(select(Order).where(Order.id == order_pk))).scalars().first()
    if existing is not None:
        return
    now = datetime.now(timezone.utc)
    placed = now - timedelta(minutes=placed_offset_minutes)
    unit_price = float(product.price if product else 45.0)
    subtotal = round(unit_price * 2, 2)
    delivery_fee = 15.0
    platform_fee = 3.0
    cod_fee = 10.0
    total_amount = round(subtotal + delivery_fee + platform_fee + cod_fee, 2)
    ord_obj = Order(
        id=order_pk,
        order_id=display_order_id,
        customer_id=customer_id,
        store_id=store.id,
        vendor_id=vendor_id,
        runner_id=runner_id,
        delivery_village="Chaturshi",
        delivery_address_id=address_id,
        status=status_val,
        subtotal=subtotal,
        delivery_fee=delivery_fee,
        platform_fee=platform_fee,
        cod_fee=cod_fee,
        total_amount=total_amount,
        distance_km=0.3,
        runner_payout=12.0,
        payment_method="COD",
        payment_status="PAID" if delivered else "PENDING",
        collection_mode="CASH",
        delivery_otp="4829",
        placed_at=placed,
        cancel_until=placed + timedelta(seconds=settings.CUSTOMER_CANCEL_WINDOW_SECONDS),
        delivered_at=(placed + timedelta(minutes=18)) if delivered else None,
        customer_notes="Sandbox demonstration order for app review",
    )
    db.add(ord_obj)
    await db.flush()

    if product is not None:
        db.add(
            OrderItem(
                id=f"{order_pk}_i1",
                order_id=order_pk,
                product_id=product.id,
                product_name_en=product.custom_name_en or "Chakki Fresh Wheat Atta",
                product_name_hi=product.custom_name_hi or "चक्की आटा",
                unit=product.unit,
                unit_price=unit_price,
                quantity=2,
                total_price=subtotal,
                mrp=product.mrp,
                vendor_price=unit_price,
                customer_price=unit_price,
                item_margin=0.0,
                image_url=product.image_url,
            )
        )
    db.add(
        OrderTimeline(
            id=f"{order_pk}_tl1",
            order_id=order_pk,
            status=status_val,
            title=f"Order {status_val.replace('_', ' ').title()}",
            description="Safe demonstration order status inside review sandbox",
            timestamp=placed,
        )
    )


async def _ensure_catalog_ready_for_reviewer(db: AsyncSession) -> None:
    """Only runs full catalog seeding when fewer than 8 master catalog SKUs exist."""
    sample_items = (
        await db.execute(select(GlobalCatalogItem.id).limit(8))
    ).scalars().all()
    if len(sample_items) >= 8:
        return
    await ensure_categories_and_catalog_seeded(db)


async def _resolve_non_colliding_role_phone(
    db: AsyncSession,
    *,
    target_role: str,
    candidate_phone: Optional[str],
    strict: bool,
) -> tuple[Optional[str], Dict[str, Any]]:
    """
    Resolves a role's sandbox phone safely.
    - When strict=True (explicit logging-in role), raises HTTP 409 on non-reviewer collision.
    - When strict=False (startup pre-provisioning or unrelated sibling role), logs privacy-safe
      conflict metadata and falls back to None so sibling sandbox records still provision cleanly.
    """
    normalized = _normalize_reviewer_phone(candidate_phone)
    if not normalized:
        return None, {"status": "unconfigured"}
    conflict = await _find_real_user_phone_conflict(db, normalized)
    if conflict is not None:
        if strict:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="Configured reviewer phone collides with an existing non-reviewer user account.",
            )
        logger.warning(
            "[Play Reviewer Startup] Role %s phone collides with non-reviewer account id=%s role=%s is_active=%s deactivated=%s; using fallback sandbox key.",
            target_role,
            conflict.id,
            conflict.role,
            conflict.is_active,
            conflict.deactivated_at is not None,
        )
        return None, {
            "status": "collision",
            "conflict_id": conflict.id,
            "conflict_role": conflict.role,
            "is_active": bool(conflict.is_active),
        }
    return normalized, {"status": "ready"}


async def _ensure_sandbox_all_records(
    db: AsyncSession,
    *,
    active_role: Optional[str],
    active_clean_phone: Optional[str],
    preferred_language: Optional[str] = None,
) -> tuple[User, User, User, int, Dict[str, Any]]:
    """
    Idempotently upserts all 3 reviewer users, demo store + 8 products, demo runner,
    helper customer + addresses, and 6 isolated COD demo orders using flush() only.
    Caller controls commit/rollback transaction boundaries.
    """
    if active_role and active_clean_phone:
        await check_reviewer_real_user_phone_collision(db, active_clean_phone)

    await _ensure_catalog_ready_for_reviewer(db)

    lang = preferred_language if preferred_language in ("hi", "en") else "en"
    cust_cfg = get_play_reviewer_role_config("customer")
    vnd_cfg = get_play_reviewer_role_config("vendor")
    run_cfg = get_play_reviewer_role_config("runner")

    role_diag: Dict[str, Any] = {}
    v_candidate = active_clean_phone if active_role == "vendor" else (vnd_cfg["phone"] if vnd_cfg else None)
    v_phone, role_diag["vendor"] = await _resolve_non_colliding_role_phone(
        db,
        target_role="vendor",
        candidate_phone=v_candidate,
        strict=(active_role == "vendor"),
    )

    r_candidate = active_clean_phone if active_role == "runner" else (run_cfg["phone"] if run_cfg else None)
    r_phone, role_diag["runner"] = await _resolve_non_colliding_role_phone(
        db,
        target_role="runner",
        candidate_phone=r_candidate,
        strict=(active_role == "runner"),
    )

    c_candidate = active_clean_phone if active_role == "customer" else (cust_cfg["phone"] if cust_cfg else None)
    c_phone, role_diag["customer"] = await _resolve_non_colliding_role_phone(
        db,
        target_role="customer",
        candidate_phone=c_candidate,
        strict=(active_role == "customer"),
    )

    v_user, store, products = await _ensure_sandbox_store_and_products(
        db,
        vendor_phone=v_phone,
        lang=lang if active_role in (None, "vendor") else "en",
    )
    r_user, runner = await _ensure_sandbox_runner(
        db,
        runner_phone=r_phone,
        lang=lang if active_role in (None, "runner") else "en",
    )

    c_user = await _upsert_sandbox_user(
        db,
        user_id=REVIEWER_CUSTOMER_USER_ID,
        storage_phone=sandbox_storage_phone("customer", c_phone),
        real_phone=c_phone,
        name="Asha Demo Customer",
        role="customer",
        lang=lang if active_role in (None, "customer") else "en",
    )

    c_addr_id = "rev_play_cust_addr_01"
    c_addr = (await db.execute(select(Address).where(Address.id == c_addr_id))).scalars().first()
    if c_addr is None:
        db.add(
            Address(
                id=c_addr_id,
                user_id=REVIEWER_CUSTOMER_USER_ID,
                title="Home",
                recipient_name="Asha Demo Customer",
                phone=c_phone or _safe_non_dialable_phone("rev_rc_addr"),
                latitude=26.2650,
                longitude=85.3200,
                village="Chaturshi",
                panchayat="Minapur",
                landmark="Panchayat Bhavan Chowk",
                block="Minapur",
                district="Muzaffarpur",
                state="Bihar",
                pin_code="843128",
                is_default=True,
            )
        )

    helper_cust = await _upsert_sandbox_user(
        db,
        user_id=REVIEWER_SANDBOX_CUSTOMER_HELPER_ID,
        storage_phone=_safe_non_dialable_phone("rev_scust_00"),
        real_phone=None,
        name="Demo Village Buyer",
        role="customer",
        lang="en",
    )
    helper_addr_id = "rev_play_scust_addr_01"
    h_addr = (await db.execute(select(Address).where(Address.id == helper_addr_id))).scalars().first()
    if h_addr is None:
        db.add(
            Address(
                id=helper_addr_id,
                user_id=helper_cust.id,
                title="Home",
                recipient_name="Demo Village Buyer",
                phone=helper_cust.phone,
                latitude=26.2642,
                longitude=85.3195,
                village="Chaturshi",
                panchayat="Minapur",
                landmark="High School Road",
                block="Minapur",
                district="Muzaffarpur",
                state="Bihar",
                pin_code="843128",
                is_default=True,
            )
        )
    await db.flush()

    p0 = products[0] if products else None
    p1 = products[1] if len(products) > 1 else p0

    await _ensure_sandbox_order(
        db,
        order_pk="rev_ord_cust_active_01",
        display_order_id="REV-CUST-101",
        customer_id=REVIEWER_CUSTOMER_USER_ID,
        store=store,
        vendor_id=v_user.id,
        runner_id=runner.id,
        address_id=c_addr_id,
        status_val="OUT_FOR_DELIVERY",
        product=p0,
        placed_offset_minutes=12,
        delivered=False,
    )
    await _ensure_sandbox_order(
        db,
        order_pk="rev_ord_cust_done_01",
        display_order_id="REV-CUST-100",
        customer_id=REVIEWER_CUSTOMER_USER_ID,
        store=store,
        vendor_id=v_user.id,
        runner_id=runner.id,
        address_id=c_addr_id,
        status_val="DELIVERED",
        product=p1,
        placed_offset_minutes=180,
        delivered=True,
    )
    await _ensure_sandbox_order(
        db,
        order_pk="rev_ord_vnd_new_01",
        display_order_id="REV-VND-201",
        customer_id=helper_cust.id,
        store=store,
        vendor_id=v_user.id,
        runner_id=None,
        address_id=helper_addr_id,
        status_val="PLACED",
        product=p0,
        placed_offset_minutes=4,
        delivered=False,
    )
    await _ensure_sandbox_order(
        db,
        order_pk="rev_ord_run_avail_01",
        display_order_id="REV-RUN-301",
        customer_id=helper_cust.id,
        store=store,
        vendor_id=v_user.id,
        runner_id=None,
        address_id=helper_addr_id,
        status_val="PACKED",
        product=p1,
        placed_offset_minutes=6,
        delivered=False,
    )
    await _ensure_sandbox_order(
        db,
        order_pk="rev_ord_run_active_01",
        display_order_id="REV-RUN-302",
        customer_id=helper_cust.id,
        store=store,
        vendor_id=v_user.id,
        runner_id=runner.id,
        address_id=helper_addr_id,
        status_val="OUT_FOR_DELIVERY",
        product=p0,
        placed_offset_minutes=14,
        delivered=False,
    )
    await _ensure_sandbox_order(
        db,
        order_pk="rev_ord_run_done_01",
        display_order_id="REV-RUN-300",
        customer_id=helper_cust.id,
        store=store,
        vendor_id=v_user.id,
        runner_id=runner.id,
        address_id=helper_addr_id,
        status_val="DELIVERED",
        product=p0,
        placed_offset_minutes=240,
        delivered=True,
    )

    await db.flush()
    total_rev_products = int(
        (
            await db.execute(
                select(func.count(StoreProduct.id)).where(
                    StoreProduct.store_id.in_(list(REVIEWER_STORE_IDS)),
                    func.lower(StoreProduct.approval_status) == "approved",
                )
            )
        ).scalar()
        or len(products)
    )
    return c_user, v_user, r_user, total_rev_products, role_diag


async def ensure_play_reviewer_sandbox_seeded(
    db: AsyncSession,
    *,
    role: str,
    clean_phone: str,
    preferred_language: Optional[str] = None,
    commit: bool = True,
) -> User:
    """
    Idempotently provisions isolated Play Reviewer user, saved village address,
    verified demo store/products, demo runner, and safe COD sample orders.
    Never modifies real user, store, runner, order, or Razorpay records.
    """
    norm_role = (role or "customer").strip().lower()
    async with _get_reviewer_provision_lock():
        c_user, v_user, r_user, _, _ = await _ensure_sandbox_all_records(
            db,
            active_role=norm_role,
            active_clean_phone=clean_phone,
            preferred_language=preferred_language,
        )
        if commit:
            await db.commit()
        else:
            await db.flush()

    target = v_user if norm_role == "vendor" else (r_user if norm_role == "runner" else c_user)
    if commit:
        await db.refresh(target)
    return target


async def preprovision_play_reviewer_sandbox(
    db: AsyncSession,
    *,
    commit: bool = True,
) -> Dict[str, Any]:
    """
    Pre-provisions all three Play Reviewer role accounts and sandbox marketplace data
    once during application startup so interactive OTP verification stays fast and lightweight.
    """
    if not is_play_review_enabled():
        return {"enabled": False, "seeded": False, "roles": {}}

    async with _get_reviewer_provision_lock():
        _, _, _, products_count, role_diag = await _ensure_sandbox_all_records(
            db,
            active_role=None,
            active_clean_phone=None,
            preferred_language="en",
        )
        if commit:
            await db.commit()
        else:
            await db.flush()

    logger.info(
        "[Play Reviewer Startup] Pre-provisioned sandbox accounts (customer=%s vendor=%s runner=%s products=%d)",
        role_diag.get("customer", {}).get("status"),
        role_diag.get("vendor", {}).get("status"),
        role_diag.get("runner", {}).get("status"),
        products_count,
    )
    return {
        "enabled": True,
        "seeded": True,
        "products_count": products_count,
        "roles": role_diag,
    }


async def _reviewer_role_sandbox_ready(
    db: AsyncSession,
    *,
    role: str,
    user_id: str,
) -> bool:
    """Lightweight PK-indexed readiness check for a pre-provisioned reviewer role."""
    if role == "vendor":
        store_ok = (
            await db.execute(
                select(Store.id).where(
                    Store.id == REVIEWER_STORE_ID,
                    Store.owner_id == user_id,
                    Store.is_approved == True,
                    Store.onboarding_submitted == True,
                )
            )
        ).scalars().first()
        if not store_ok:
            return False
        total_rev_prods = int(
            (
                await db.execute(
                    select(func.count(StoreProduct.id)).where(
                        StoreProduct.store_id.in_(list(REVIEWER_STORE_IDS)),
                        func.lower(StoreProduct.approval_status) == "approved",
                    )
                )
            ).scalar()
            or 0
        )
        if total_rev_prods < REVIEWER_MIN_CATALOG_PRODUCTS:
            return False
        pa_ok = (
            await db.execute(
                select(PayoutAccount.id).where(
                    PayoutAccount.user_id == user_id,
                    PayoutAccount.is_active == True,
                )
            )
        ).scalars().first()
        return pa_ok is not None

    if role == "runner":
        runner_ok = (
            await db.execute(
                select(Runner.id).where(
                    Runner.id == REVIEWER_RUNNER_ID,
                    Runner.user_id == user_id,
                    Runner.is_approved == True,
                    Runner.onboarding_submitted == True,
                )
            )
        ).scalars().first()
        if not runner_ok:
            return False
        pa_ok = (
            await db.execute(
                select(PayoutAccount.id).where(
                    PayoutAccount.user_id == user_id,
                    PayoutAccount.is_active == True,
                )
            )
        ).scalars().first()
        return pa_ok is not None

    approved_store_cnt = int(
        (
            await db.execute(
                select(func.count(Store.id)).where(
                    Store.id.in_(list(REVIEWER_STORE_IDS)),
                    Store.is_approved == True,
                    Store.is_online == True,
                )
            )
        ).scalar()
        or 0
    )
    if approved_store_cnt < len(REVIEWER_STORE_IDS):
        return False
    total_rev_prods = int(
        (
            await db.execute(
                select(func.count(StoreProduct.id)).where(
                    StoreProduct.store_id.in_(list(REVIEWER_STORE_IDS)),
                    func.lower(StoreProduct.approval_status) == "approved",
                )
            )
        ).scalar()
        or 0
    )
    if total_rev_prods < REVIEWER_MIN_CATALOG_PRODUCTS:
        return False
    addr_ok = (
        await db.execute(
            select(Address.id).where(
                Address.id == "rev_play_cust_addr_01",
                Address.user_id == user_id,
            )
        )
    ).scalars().first()
    return addr_ok is not None


async def get_preprovisioned_reviewer_user_for_login(
    db: AsyncSession,
    *,
    role: str,
    clean_phone: str,
    preferred_language: Optional[str] = None,
) -> User:
    """
    Fast login resolver for Play Reviewer OTP verification.
    Uses pre-provisioned records directly without re-seeding the global catalog,
    falling back inside an in-process async lock only if sandbox records do not exist yet.
    Never commits the transaction so caller can commit OTP consumption atomically.
    """
    norm_role = (role or "customer").strip().lower()
    if norm_role not in REVIEWER_ROLES:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Invalid reviewer role")

    await check_reviewer_real_user_phone_collision(db, clean_phone)

    target_user_id = reviewer_user_id_for_role(norm_role)
    expected_phone = sandbox_storage_phone(norm_role, clean_phone)[:15]
    user = (await db.execute(select(User).where(User.id == target_user_id))).scalars().first()

    if user is not None and await _reviewer_role_sandbox_ready(db, role=norm_role, user_id=target_user_id):
        dirty = False
        if user.phone != expected_phone:
            conflict = (await db.execute(select(User).where(User.phone == expected_phone))).scalars().first()
            if conflict is not None and conflict.id != user.id:
                if is_reviewer_user_id(conflict.id):
                    conflict.phone = _safe_non_dialable_phone(f"rev_old_{secrets.token_hex(3)}")
                else:
                    raise HTTPException(
                        status_code=status.HTTP_409_CONFLICT,
                        detail="Configured reviewer phone collides with an existing non-reviewer user account.",
                    )
            user.phone = expected_phone
            dirty = True
        if user.role != norm_role:
            user.role = norm_role
            dirty = True
        if not user.is_active:
            user.is_active = True
            dirty = True
        if user.deactivated_at is not None:
            user.deactivated_at = None
            dirty = True
        if preferred_language in ("hi", "en") and user.preferred_language != preferred_language:
            user.preferred_language = preferred_language
            dirty = True
        if norm_role in ("vendor", "runner"):
            if user.kyc_status != "sandbox_demo_approved":
                user.kyc_status = "sandbox_demo_approved"
                dirty = True
            if not user.payout_account_verified:
                user.payout_account_verified = True
                dirty = True
        if dirty:
            await db.flush()
        return user

    return await ensure_play_reviewer_sandbox_seeded(
        db,
        role=norm_role,
        clean_phone=clean_phone,
        preferred_language=preferred_language,
        commit=False,
    )
