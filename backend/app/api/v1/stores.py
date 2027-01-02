import asyncio
import base64
import json
import logging
import re
import time
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional

import httpx
from fastapi import APIRouter, Depends, File, Header, HTTPException, Query, Request, UploadFile, status
from fastapi.responses import JSONResponse
from sqlalchemy import func, or_, update
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.future import select
from sqlalchemy.orm import load_only, selectinload

from app.core.config import settings
from app.core.security import get_current_user_payload, get_optional_user_payload
from app.services.play_reviewer import is_reviewer_payload, is_reviewer_store_id, is_reviewer_user_id
from app.services.pilot_isolation import can_viewer_access_cohort, is_pilot_payload, is_pilot_phone, is_pilot_record
from app.services.geo_service import (
    calculate_haversine_distance,
    has_valid_coordinates,
    is_within_service_radius,
    resolve_store_delivery_radius_km,
)
from app.db.session import get_db
from app.models.base import Category, GlobalCatalogItem, OrderItem, PayoutAccount, PendingCatalogSubmission, Store, StoreProduct, User
from app.schemas.store import (
    AddProductToStoreRequest,
    CatalogTranslateRequest,
    CategoryResponse,
    GlobalCatalogResponse,
    ProductStockUpdate,
    StoreProductResponse,
    StoreProfileUpdateRequest,
    StoreRegistrationRequest,
    StoreResponse,
    StoreStatusUpdate,
    VendorImageUploadJsonRequest,
    VendorProductResponse,
    VendorProductUpdateRequest,
)
from app.services.aadhaar_secure_qr import evaluate_user_onboarding_kyc
from app.services.catalog_service import (
    is_legacy_bad_image_url,
    score_catalog_match,
    serialize_category,
    serialize_global_catalog_item,
    serialize_store_product,
    serialize_vendor_store_product,
    translate_product_name,
    validate_and_store_product_image,
)
from app.services.geo_service import (
    calculate_haversine_distance,
    has_valid_coordinates,
    is_within_service_radius,
)
from app.services.payout_service import (
    ensure_no_duplicate_payout,
    lookup_ifsc_directory,
    summarize_partner_payout,
    upsert_partner_payout_account,
    validate_and_normalize_bank,
    validate_and_normalize_upi,
)
from app.services.pricing_service import compute_item_pricing
from pydantic import BaseModel

logger = logging.getLogger(__name__)
router = APIRouter(tags=["Stores & Products"])
_BG_WORKER_TASKS: set[asyncio.Task] = set()


async def _dispatch_bg_worker_job(
    worker_base_url: str,
    worker_secret: str,
    *,
    source_url: str,
    original_image_url: str,
    folder: str,
    callback_url: str,
) -> None:
    """Fire-and-forget trigger for the isolated Zero-Chop worker (e.g. HF Space).
    Runs in a detached background task with safe error swallowing so Render never blocks or fails if asleep."""
    try:
        target = f"{worker_base_url.rstrip('/')}/process"
        headers = {"Content-Type": "application/json"}
        if worker_secret:
            headers["X-Image-Worker-Secret"] = worker_secret
        payload = {
            "source_url": source_url,
            "original_image_url": original_image_url,
            "folder": folder,
            "callback_url": callback_url,
        }
        timeout = httpx.Timeout(connect=5.0, read=60.0, write=10.0, pool=5.0)
        async with httpx.AsyncClient(timeout=timeout) as client:
            await client.post(target, json=payload, headers=headers)
    except Exception as exc:
        logger.warning("Zero-Chop worker dispatch skipped/unreachable (%s): %s", worker_base_url, exc.__class__.__name__)


def _parse_operating_hours(raw_json: Optional[str]) -> dict:
    default_hours = {
        "open_time": "07:00",
        "close_time": "21:00",
        "weekly_holidays": [],
        "temporary_closed": False,
        "temporary_closed_reason": None,
    }
    if not raw_json or not str(raw_json).strip():
        return default_hours
    try:
        parsed = json.loads(raw_json)
        if isinstance(parsed, dict):
            return {
                "open_time": str(parsed.get("open_time") or "07:00"),
                "close_time": str(parsed.get("close_time") or "21:00"),
                "weekly_holidays": list(parsed.get("weekly_holidays") or []),
                "temporary_closed": bool(parsed.get("temporary_closed", False)),
                "temporary_closed_reason": parsed.get("temporary_closed_reason"),
            }
    except Exception:
        pass
    return default_hours


def _serialize_store_response(
    st: Store,
    *,
    payout_rec: Optional[PayoutAccount] = None,
    owner_user: Optional[User] = None,
    distance_km: Optional[float] = None,
    is_serviceable: Optional[bool] = True,
    is_featured_override: Optional[bool] = None,
    include_full_kyc_meta: bool = True,
) -> StoreResponse:
    payout_verified = bool(getattr(owner_user, "payout_account_verified", False)) if owner_user else False
    if payout_rec is not None and getattr(payout_rec, "verification_status", None) == "VERIFIED":
        payout_verified = True
    p_sum = summarize_partner_payout(
        payout_rec,
        st.upi_id,
        getattr(st, "bank_account_info", None),
        payout_account_verified=payout_verified,
    )
    owner_active = bool(owner_user.is_active) if owner_user is not None else True
    if include_full_kyc_meta and owner_user is not None and "aadhaar_data" in owner_user.__dict__:
        kyc_info = evaluate_user_onboarding_kyc(owner_user)
    else:
        raw_kyc = (getattr(owner_user, "kyc_status", None) or "unverified").strip() if owner_user is not None else "unverified"
        kyc_info = {
            "kyc_status": raw_kyc,
            "aadhaar_verified": raw_kyc in ("aadhaar_qr_verified", "verified"),
            "manual_kyc_submitted": raw_kyc == "manual_review_pending",
        }
    clean_gst = (getattr(st, "gst_number", None) or "").strip() or None
    gst_status = getattr(st, "gst_verification_status", None) if clean_gst else None
    if clean_gst and not gst_status:
        gst_status = "PENDING_VERIFICATION"
    op_hours = _parse_operating_hours(getattr(st, "operating_hours_json", None))
    return StoreResponse(
        id=st.id,
        owner_id=st.owner_id,
        shop_name=st.shop_name,
        owner_name=st.owner_name,
        category=st.category,
        latitude=st.latitude,
        longitude=st.longitude,
        village=st.village,
        panchayat=getattr(st, "panchayat", None),
        landmark=st.landmark,
        block=st.block or "",
        district=st.district or "",
        state=getattr(st, "state", None) or "",
        pin_code=getattr(st, "pin_code", None),
        delivery_radius_km=resolve_store_delivery_radius_km(st),
        is_pilot=is_pilot_record(st),
        pilot_tag=getattr(st, "pilot_tag", None),
        is_online=bool(st.is_online and owner_active),
        is_approved=bool(st.is_approved),
        onboarding_submitted=bool(getattr(st, "onboarding_submitted", True)),
        rejection_reason=getattr(st, "rejection_reason", None),
        kyc_status=kyc_info["kyc_status"],
        aadhaar_verified=kyc_info["aadhaar_verified"],
        manual_kyc_submitted=kyc_info["manual_kyc_submitted"],
        is_suspended=not owner_active,
        is_featured=st.is_featured if is_featured_override is None else is_featured_override,
        rating=st.rating,
        banner_url=st.banner_url,
        upi_id=p_sum["upi_id"],
        payout_method=p_sum["payout_method"],
        payout_verification_status=p_sum["payout_verification_status"],
        payout_account_summary=p_sum["payout_account_summary"],
        is_payout_verified=bool(payout_verified or p_sum["payout_verification_status"] == "VERIFIED"),
        fssai_license=getattr(st, "fssai_license", None),
        fssai_verified=bool(getattr(st, "fssai_verified", False) and bool(getattr(st, "fssai_license", None))),
        supports_prepared_food=bool(getattr(st, "supports_prepared_food", False) or (st.category or "").lower() in ("food", "restaurant", "prepared food")),
        default_prep_minutes=getattr(st, "default_prep_minutes", None),
        gst_number=clean_gst,
        gst_verification_status=gst_status,
        operating_hours=op_hours,
        open_time=op_hours["open_time"],
        close_time=op_hours["close_time"],
        weekly_holidays=op_hours["weekly_holidays"],
        temporary_closed=op_hours["temporary_closed"],
        temporary_closed_reason=op_hours["temporary_closed_reason"],
        distance_km=distance_km,
        is_serviceable=is_serviceable,
    )


async def _ensure_active_owner(db: AsyncSession, owner_id: str) -> Optional[User]:
    u_res = await db.execute(select(User).where(User.id == owner_id))
    owner = u_res.scalars().first()
    if owner is not None and not owner.is_active:
        raise HTTPException(
            status_code=403,
            detail="Account has been suspended by administration.",
        )
    return owner


@router.post("/stores/onboard", response_model=StoreResponse)
async def onboard_store(
    req: StoreRegistrationRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    owner_id = payload.get("sub")
    if is_reviewer_payload(payload) or is_reviewer_user_id(owner_id):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Play review sandbox store onboarding is already configured with demo data.",
        )
    owner_user = await _ensure_active_owner(db, owner_id)

    kyc_info = evaluate_user_onboarding_kyc(owner_user)
    if not kyc_info["eligible_for_onboarding"]:
        if kyc_info["age_reason"] in ("age_under_18", "age_unconfirmed_minor"):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="AGE_UNDER_18: You must be at least 18 years old to register as a Vendor partner.",
            )
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Aadhaar Secure QR verification or manual Aadhaar document submission is mandatory before submitting vendor registration.",
        )

    verified_name = kyc_info["verified_identity_name"] or ""
    submitted_name = kyc_info["submitted_identity_name"] or ""
    resolved_owner_name = (
        verified_name
        or (req.owner_name or "").strip()
        or submitted_name
        or (owner_user.name if owner_user else "")
        or "Store Owner"
    )

    method_pref = (req.payout_method or "").strip().lower()
    clean_upi = None
    if req.upi_id and req.upi_id.strip() not in ["", "vendor@upi", "NOT_CONFIGURED"] and not req.upi_id.startswith("A/C:"):
        clean_upi = validate_and_normalize_upi(req.upi_id, req.confirm_upi_id)

    has_bank_input = bool(req.account_number and req.account_number.strip())
    if method_pref == "upi":
        if not clean_upi:
            raise HTTPException(status_code=400, detail="Business UPI ID is required.")
        has_bank_input = False
    elif method_pref == "bank":
        if not has_bank_input:
            raise HTTPException(status_code=400, detail="Bank Account Number and IFSC Code are required.")
        clean_upi = None

    bank_info_str = None
    bank_holder = None
    acct_digits = None
    ifsc_upper = None
    resolved_bank_name = None
    resolved_branch_name = None
    if has_bank_input:
        bank_holder, acct_digits, ifsc_upper = validate_and_normalize_bank(
            req.account_holder_name or resolved_owner_name,
            req.account_number or "",
            req.ifsc_code or "",
            req.confirm_account_number,
        )
        ifsc_meta = await lookup_ifsc_directory(ifsc_upper)
        resolved_bank_name = ifsc_meta.get("bank")
        resolved_branch_name = ifsc_meta.get("branch")
        await ensure_no_duplicate_payout(db, owner_id, account_number=acct_digits, ifsc_code=ifsc_upper)
        bank_info_str = json.dumps({
            "account_holder_name": bank_holder,
            "account_number": acct_digits,
            "ifsc_code": ifsc_upper,
            "bank_name": resolved_bank_name,
            "branch_name": resolved_branch_name,
        })
    elif clean_upi:
        await ensure_no_duplicate_payout(db, owner_id, upi_id=clean_upi)

    # Check if store already exists for user and persist store + payout atomically in one transaction
    res = await db.execute(select(Store).where(Store.owner_id == owner_id))
    existing = res.scalars().first()
    store_obj = existing

    try:
        if existing:
            existing.shop_name = req.shop_name.strip()
            existing.owner_name = resolved_owner_name
            existing.category = req.category.strip()
            existing.latitude = req.latitude
            existing.longitude = req.longitude
            existing.village = req.village.strip()
            existing.panchayat = (req.panchayat or "").strip() or existing.panchayat
            existing.landmark = (req.landmark or "").strip() or None
            existing.block = (req.block or "").strip()
            existing.district = (req.district or "").strip()
            existing.state = (req.state or "").strip() or existing.state or ""
            existing.pin_code = (req.pin_code or "").strip() or existing.pin_code
            if owner_user and (is_pilot_record(owner_user) or is_pilot_phone(owner_user.phone, role="vendor")):
                existing.is_pilot = True
                existing.pilot_tag = existing.pilot_tag or getattr(owner_user, "pilot_tag", None) or settings.PILOT_COHORT_TAG
            existing.onboarding_submitted = True
            if req.fssai_license is not None:
                existing.fssai_license = req.fssai_license.strip() or None
            if req.gst_number is not None:
                clean_gst_req = req.gst_number.strip().upper() or None
                if clean_gst_req != existing.gst_number:
                    existing.gst_number = clean_gst_req
                    existing.gst_verification_status = "PENDING_VERIFICATION" if clean_gst_req else None
            if req.banner_url:
                existing.banner_url = req.banner_url
            if existing.rejection_reason:
                # Resubmission after rejection goes back to Pending Admin Review cleanly
                existing.rejection_reason = None
                existing.is_approved = False
                existing.is_online = False
            if has_bank_input:
                existing.bank_account_info = bank_info_str
                existing.upi_id = None
            elif clean_upi:
                existing.upi_id = clean_upi
                existing.bank_account_info = None
            owner_is_pilot = bool(
                owner_user and (is_pilot_record(owner_user) or is_pilot_phone(owner_user.phone, role="vendor"))
            )
            if owner_is_pilot:
                existing.is_pilot = True
                existing.pilot_tag = getattr(existing, "pilot_tag", None) or getattr(owner_user, "pilot_tag", None) or settings.PILOT_COHORT_TAG
            store_obj = existing
        else:
            owner_is_pilot = bool(
                owner_user and (is_pilot_record(owner_user) or is_pilot_phone(owner_user.phone, role="vendor"))
            )
            new_store = Store(
                owner_id=owner_id,
                shop_name=req.shop_name.strip(),
                owner_name=resolved_owner_name,
                category=req.category.strip(),
                latitude=req.latitude,
                longitude=req.longitude,
                village=req.village.strip(),
                panchayat=(req.panchayat or "").strip() or None,
                landmark=(req.landmark or "").strip() or None,
                block=(req.block or "").strip(),
                district=(req.district or "").strip(),
                state=(req.state or "").strip(),
                pin_code=(req.pin_code or "").strip() or None,
                delivery_radius_km=float(getattr(settings, "DEFAULT_DELIVERY_RADIUS_KM", settings.MAX_DELIVERY_RADIUS_KM)),
                is_pilot=owner_is_pilot,
                pilot_tag=(getattr(owner_user, "pilot_tag", None) or settings.PILOT_COHORT_TAG) if owner_is_pilot else None,
                is_online=False,
                is_approved=False, # Requires Admin approval
                onboarding_submitted=True,
                is_featured=False,
                rating=5.0,
                banner_url=req.banner_url or "/product-images/cat_atta.jpg",
                commission_rate=0.0,
                fssai_license=(req.fssai_license or "").strip() or None,
                gst_number=(req.gst_number or "").strip().upper() or None,
                gst_verification_status="PENDING_VERIFICATION" if (req.gst_number or "").strip() else None,
                upi_id=clean_upi,
                bank_account_info=bank_info_str,
            )
            db.add(new_store)
            store_obj = new_store

        await db.flush()

        pa = None
        if has_bank_input and acct_digits and ifsc_upper:
            pa = await upsert_partner_payout_account(
                db,
                user_id=owner_id,
                role="vendor",
                method="bank",
                account_holder_name=bank_holder or resolved_owner_name,
                shop_name=store_obj.shop_name,
                account_number=acct_digits,
                ifsc_code=ifsc_upper,
                bank_name=resolved_bank_name,
                branch_name=resolved_branch_name,
            )
            if owner_user:
                owner_user.payout_account_verified = False
        elif clean_upi:
            pa = await upsert_partner_payout_account(
                db,
                user_id=owner_id,
                role="vendor",
                method="upi",
                account_holder_name=resolved_owner_name,
                shop_name=store_obj.shop_name,
                upi_id=clean_upi,
            )
            if owner_user:
                owner_user.payout_account_verified = False

        await db.commit()
        await db.refresh(store_obj)
        if pa is not None:
            await db.refresh(pa)
        else:
            pa = (
                await db.execute(
                    select(PayoutAccount).where(PayoutAccount.user_id == owner_id, PayoutAccount.is_active == True)
                )
            ).scalars().first()
    except HTTPException:
        await db.rollback()
        raise
    except Exception:
        await db.rollback()
        raise

    return _serialize_store_response(store_obj, payout_rec=pa, owner_user=owner_user)


class StoreLocationUpdateRequest(BaseModel):
    latitude: float
    longitude: float
    village: str
    panchayat: Optional[str] = None
    landmark: Optional[str] = None
    block: Optional[str] = ""
    district: Optional[str] = ""
    state: Optional[str] = ""
    pin_code: Optional[str] = None


@router.put("/stores/location", response_model=StoreResponse)
async def update_store_location(
    req: StoreLocationUpdateRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    owner_id = payload.get("sub")
    owner_user = await _ensure_active_owner(db, owner_id)
    res = await db.execute(select(Store).where(Store.owner_id == owner_id))
    st = res.scalars().first()
    if not st:
        raise HTTPException(status_code=404, detail="Store not found")
    if not has_valid_coordinates(req.latitude, req.longitude):
        raise HTTPException(status_code=400, detail="Valid store coordinates are required")
    st.latitude = req.latitude
    st.longitude = req.longitude
    st.village = req.village.strip()
    if req.panchayat is not None:
        st.panchayat = req.panchayat.strip() or None
    if req.landmark is not None:
        st.landmark = req.landmark.strip() or None
    if req.block is not None:
        st.block = req.block.strip()
    if req.district is not None:
        st.district = req.district.strip()
    if req.state is not None:
        st.state = req.state.strip()
    if req.pin_code is not None:
        st.pin_code = req.pin_code.strip() or None
    await db.commit()
    await db.refresh(st)
    pa_res = await db.execute(select(PayoutAccount).where(PayoutAccount.user_id == owner_id, PayoutAccount.is_active == True))
    pa = pa_res.scalars().first()
    return _serialize_store_response(st, payout_rec=pa, owner_user=owner_user)


@router.get("/stores/nearby", response_model=List[StoreResponse])
async def get_nearby_stores(
    latitude: float = Query(...),
    longitude: float = Query(...),
    radius_km: Optional[float] = Query(None),
    payload: Optional[dict] = Depends(get_optional_user_payload),
    db: AsyncSession = Depends(get_db)
):
    is_rev = is_reviewer_payload(payload)
    viewer_is_pilot = is_pilot_payload(payload)
    explicit_tighter_radius = float(radius_km) if (radius_km is not None and float(radius_km) < float(settings.MAX_DELIVERY_RADIUS_KM)) else None
    result = await db.execute(
        select(Store)
        .options(
            selectinload(Store.owner).load_only(
                User.id, User.is_active, User.kyc_status, User.payout_account_verified
            )
        )
        .where(Store.is_approved == True)
    )
    all_stores = result.scalars().all()
    
    nearby = []
    if has_valid_coordinates(latitude, longitude):
        for store in all_stores:
            if not can_viewer_access_cohort(
                viewer_is_rev=is_rev,
                viewer_is_pilot=viewer_is_pilot,
                target_is_rev=is_reviewer_store_id(store.id),
                target_is_pilot=is_pilot_record(store),
            ):
                continue
            if store.owner is not None and not store.owner.is_active:
                continue
            if not store.is_online or not has_valid_coordinates(store.latitude, store.longitude):
                continue
            store_radius_km = resolve_store_delivery_radius_km(store)
            effective_limit = min(explicit_tighter_radius, store_radius_km) if explicit_tighter_radius is not None else store_radius_km
            is_serv, dist = is_within_service_radius(
                store.latitude, store.longitude, latitude, longitude, max_radius_km=effective_limit
            )
            if is_serv:
                nearby.append((store, dist, dist <= store_radius_km))
            
    # Sort by distance
    nearby.sort(key=lambda x: x[1])
    
    return [
        _serialize_store_response(
            st,
            owner_user=st.owner,
            distance_km=dist,
            is_serviceable=is_serv,
            is_featured_override=(idx < 2),
            include_full_kyc_meta=False,
        )
        for idx, (st, dist, is_serv) in enumerate(nearby)
    ]

@router.get("/stores/me", response_model=StoreResponse)
async def get_my_store(
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    if is_reviewer_payload(payload) and payload.get("role") != "vendor":
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Reviewer token is restricted to another application.")
    owner_id = payload.get("sub")
    owner_user = (await db.execute(select(User).where(User.id == owner_id))).scalars().first()
    res = await db.execute(select(Store).where(Store.owner_id == owner_id))
    st = res.scalars().first()
    if not st:
        raise HTTPException(status_code=404, detail="Store not found for this vendor")
    pa = (await db.execute(
        select(PayoutAccount).where(PayoutAccount.user_id == owner_id, PayoutAccount.is_active == True)
    )).scalars().first()
    return _serialize_store_response(st, payout_rec=pa, owner_user=owner_user)

@router.patch("/stores/status")
async def update_store_status(
    data: StoreStatusUpdate,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    owner_id = payload.get("sub")
    await _ensure_active_owner(db, owner_id)
    res = await db.execute(select(Store).where(Store.owner_id == owner_id))
    st = res.scalars().first()
    if not st:
        raise HTTPException(status_code=404, detail="Store not found")
    if not st.is_approved and data.is_online:
        raise HTTPException(status_code=400, detail="Store must be approved by admin before going online")
    st.is_online = data.is_online
    if data.is_online and getattr(st, "operating_hours_json", None):
        try:
            hours_cfg = json.loads(st.operating_hours_json) if isinstance(st.operating_hours_json, str) else {}
            if isinstance(hours_cfg, dict) and hours_cfg.get("temporary_closed"):
                hours_cfg["temporary_closed"] = False
                hours_cfg["temporary_closed_reason"] = ""
                st.operating_hours_json = json.dumps(hours_cfg)
        except Exception:
            pass
    await db.commit()
    invalidate_store_products_cache(st.id)
    return {"message": f"Store is now {'online' if st.is_online else 'offline'}", "is_online": st.is_online}

@router.get("/stores/{store_id}", response_model=StoreResponse)
async def get_store_details(
    store_id: str,
    payload: Optional[dict] = Depends(get_optional_user_payload),
    db: AsyncSession = Depends(get_db)
):
    result = await db.execute(
        select(Store)
        .options(
            selectinload(Store.owner).load_only(
                User.id, User.is_active, User.kyc_status, User.payout_account_verified
            )
        )
        .where(Store.id == store_id)
    )
    st = result.scalars().first()
    if (
        not st
        or not can_viewer_access_cohort(
            viewer_is_rev=is_reviewer_payload(payload),
            viewer_is_pilot=is_pilot_payload(payload),
            target_is_rev=is_reviewer_store_id(st.id),
            target_is_pilot=is_pilot_record(st),
        )
    ):
        raise HTTPException(status_code=404, detail="Store not found")
    role_caller = str((payload or {}).get("role") or "").lower()
    is_privileged = role_caller in ("admin", "super_admin", "hub_manager") or (
        payload and payload.get("sub") == st.owner_id
    )
    if not is_privileged:
        if not st.is_approved or (st.owner is not None and not st.owner.is_active):
            raise HTTPException(status_code=404, detail="Store not found")
    return _serialize_store_response(st, owner_user=st.owner, include_full_kyc_meta=False)

_CATEGORIES_CACHE: dict = {}
_CATEGORIES_CACHE_TTL_SEC = 120.0

def invalidate_categories_cache() -> None:
    _CATEGORIES_CACHE.clear()

@router.get("/categories", response_model=List[CategoryResponse])
async def get_public_categories(
    include_inactive: bool = False,
    db: AsyncSession = Depends(get_db)
):
    import time as _t
    ck = bool(include_inactive)
    hit = _CATEGORIES_CACHE.get(ck)
    if hit and (_t.time() - hit[0]) < _CATEGORIES_CACHE_TTL_SEC:
        return hit[1]
    stmt = select(Category)
    if not include_inactive:
        stmt = stmt.where(Category.is_active == True)
    stmt = stmt.order_by(Category.sort_order.asc(), Category.name_en.asc())
    res = await db.execute(stmt)
    out = [CategoryResponse(**serialize_category(c)) for c in res.scalars().all()]
    _CATEGORIES_CACHE[ck] = (_t.time(), out)
    return out


_STORE_PRODUCTS_CACHE: dict = {}
_STORE_PRODUCTS_CACHE_TTL_SEC = 45.0
_STORE_PRODUCTS_CACHE_MAX_SIZE = 128

_GLOBAL_CATALOG_CACHE: dict = {}
_GLOBAL_CATALOG_CACHE_TTL_SEC = 45.0
_GLOBAL_CATALOG_CACHE_MAX_SIZE = 64

def invalidate_store_products_cache(store_id: Optional[str] = None) -> None:
    if not store_id:
        _STORE_PRODUCTS_CACHE.clear()
        return
    sid = str(store_id)
    stale = [k for k in _STORE_PRODUCTS_CACHE if k and k[0] == sid]
    for k in stale:
        _STORE_PRODUCTS_CACHE.pop(k, None)

def invalidate_global_catalog_cache() -> None:
    _GLOBAL_CATALOG_CACHE.clear()

def _parse_json_list_fast(raw: Optional[str]) -> list:
    if not raw or not str(raw).strip():
        return []
    try:
        parsed = json.loads(raw)
        return parsed if isinstance(parsed, list) else []
    except Exception:
        return []

def _parse_json_dict_fast(raw: Optional[str]) -> dict:
    if not raw or not str(raw).strip():
        return {}
    try:
        parsed = json.loads(raw)
        return parsed if isinstance(parsed, dict) else {}
    except Exception:
        return {}

def _serialize_store_product_row(row: Any, *, vendor_private: bool = False) -> Dict[str, Any]:
    """Build StoreProductResponse/VendorProductResponse dict from explicit column projection without ORM lazy loads."""
    from app.services.catalog_service import PRODUCT_IMAGE_CDN_BASE, REPLACED_LOCAL_ASSET_URLS, _thumb_url_for
    from app.services.pricing_service import get_category_pricing_rule

    name_en = row.custom_name_en or row.gc_name_en or "Product"
    name_hi = row.custom_name_hi or row.gc_name_hi or "उत्पाद"
    image_url = (row.image_url or "").strip()
    if row.global_product_id in REPLACED_LOCAL_ASSET_URLS and image_url.startswith(PRODUCT_IMAGE_CDN_BASE):
        image_url = REPLACED_LOCAL_ASSET_URLS[row.global_product_id]
    if is_legacy_bad_image_url(image_url) and (row.gc_image_url or "").strip():
        if not is_legacy_bad_image_url(row.gc_image_url):
            image_url = row.gc_image_url.strip()

    image_status = row.image_status or (
        "VERIFIED" if image_url and not is_legacy_bad_image_url(image_url) else "MISSING_IMAGE"
    )
    if not image_url:
        image_status = "MISSING_IMAGE"

    rule = get_category_pricing_rule(row.category)
    variants = [v for v in _parse_json_list_fast(row.variants_json) if isinstance(v, dict)]
    gallery_urls = [
        str(u).strip()
        for u in _parse_json_list_fast(row.gallery_urls_json)
        if str(u).strip() and not is_legacy_bad_image_url(str(u))
    ]
    if image_url and image_url not in gallery_urls:
        gallery_urls.insert(0, image_url)
    for v in variants:
        v_img = str(v.get("image_url") or "").strip()
        if v_img and not is_legacy_bad_image_url(v_img):
            if v_img not in gallery_urls:
                gallery_urls.append(v_img)
        else:
            v["image_url"] = image_url or ""
    specs = _parse_json_dict_fast(row.specifications_json)
    r_win = int(rule.get("return_window_hours") or 24)
    return_summary = row.return_policy_summary or (
        "Eligible refund/redelivery within 2h of delivery" if r_win == 2 else f"Eligible return/exchange within {r_win}h of delivery"
    )
    raw_appr = str(row.approval_status or "approved").strip().lower()
    norm_appr = "pending_review" if raw_appr in ("pending_review", "pending_approval") else ("rejected" if raw_appr == "rejected" else ("archived" if raw_appr == "archived" else "approved"))

    base_price = float(row.price or 0.0)
    disp_p = float(row.display_price) if (not vendor_private and getattr(row, "display_price", None) is not None) else (float(row.customer_price) if (not vendor_private and getattr(row, "customer_price", None) is not None) else base_price)
    vendor_p = float(row.vendor_price) if (vendor_private and getattr(row, "vendor_price", None) is not None) else (base_price if vendor_private else None)
    thumb_url = _thumb_url_for(image_url)

    if vendor_private:
        vp = vendor_p if vendor_p is not None else base_price
        stripped_variants: List[Dict[str, Any]] = []
        for v in variants:
            v_vp = float(v.get("vendor_price") if v.get("vendor_price") is not None else v.get("price") or vp)
            clean_v = {
                k: val for k, val in v.items()
                if k not in ("platform_markup", "admin_markup_override", "effective_markup", "display_price", "customer_price", "item_margin")
            }
            clean_v["vendor_price"] = v_vp
            clean_v["price"] = v_vp
            stripped_variants.append(clean_v)
        rej_reason = getattr(row, "rejection_reason", None) if norm_appr == "rejected" else None
        return {
            "id": row.id,
            "store_id": row.store_id,
            "global_product_id": row.global_product_id,
            "name_en": name_en,
            "name_hi": name_hi,
            "category": row.category,
            "subcategory": row.subcategory or row.gc_subcategory,
            "brand": row.brand or row.gc_brand,
            "variant": row.variant or row.unit,
            "sku_barcode": row.sku_barcode or row.gc_sku_barcode,
            "unit": row.unit,
            "price": vp,
            "vendor_price": vp,
            "mrp": row.mrp,
            "image_url": image_url,
            "thumbnail_url": thumb_url,
            "gallery_urls": gallery_urls,
            "specifications": specs,
            "variants": stripped_variants,
            "warranty_info": row.warranty_info,
            "return_policy_summary": return_summary,
            "return_window_hours": r_win,
            "requires_serial_tracking": bool(row.requires_serial_tracking),
            "in_stock": bool(row.in_stock),
            "stock_quantity": int(row.stock_quantity or 0),
            "approval_status": norm_appr,
            "rejection_reason": rej_reason,
            "image_status": image_status,
            "image_source": row.image_source or ("master_catalog" if row.global_product_id else "vendor_upload"),
            "is_master_linked": bool(row.is_master_linked or row.global_product_id),
        }

    catalog_mrp_val = float(row.gc_suggested_mrp) if (row.gc_suggested_mrp is not None and float(row.gc_suggested_mrp) > 0) else None
    return {
        "id": row.id,
        "store_id": row.store_id,
        "global_product_id": row.global_product_id,
        "name_en": name_en,
        "name_hi": name_hi,
        "category": row.category,
        "subcategory": row.subcategory or row.gc_subcategory,
        "brand": row.brand or row.gc_brand,
        "variant": row.variant or row.unit,
        "sku_barcode": row.sku_barcode or row.gc_sku_barcode,
        "unit": row.unit,
        "price": disp_p,
        "display_price": disp_p,
        "mrp": row.mrp,
        "vendor_price": None,
        "platform_markup": None,
        "admin_markup_override": None,
        "effective_markup": None,
        "customer_price": disp_p,
        "item_margin": None,
        "image_url": image_url,
        "thumbnail_url": thumb_url,
        "gallery_urls": gallery_urls,
        "specifications": specs,
        "variants": variants,
        "warranty_info": row.warranty_info,
        "return_policy_summary": return_summary,
        "return_window_hours": r_win,
        "requires_serial_tracking": bool(row.requires_serial_tracking),
        "in_stock": bool(row.in_stock),
        "stock_quantity": int(row.stock_quantity or 0),
        "approval_status": norm_appr,
        "review_reason": None,
        "rejection_reason": None,
        "reviewed_by": None,
        "reviewed_at": None,
        "catalog_mrp": catalog_mrp_val,
        "image_status": image_status,
        "image_source": row.image_source or ("master_catalog" if row.global_product_id else "vendor_upload"),
        "is_master_linked": bool(row.is_master_linked or row.global_product_id),
        "admin_review_notes": None,
    }

@router.get("/stores/{store_id}/products", response_model=List[StoreProductResponse])
async def get_store_products(
    store_id: str,
    category: Optional[str] = None,
    subcategory: Optional[str] = None,
    search: Optional[str] = None,
    brand: Optional[str] = None,
    min_price: Optional[float] = None,
    max_price: Optional[float] = None,
    veg_only: Optional[bool] = None,
    sort_by: Optional[str] = None,
    limit: int = Query(30, ge=1, le=30, description="Strict max 30 products per page"),
    offset: int = Query(0, ge=0),
    payload: Optional[dict] = Depends(get_optional_user_payload),
    db: AsyncSession = Depends(get_db)
):
    st_row = (
        await db.execute(
            select(Store)
            .options(
                load_only(Store.id, Store.owner_id, Store.is_approved, Store.is_online, Store.is_pilot),
                selectinload(Store.owner).load_only(User.id, User.is_active),
            )
            .where(Store.id == store_id)
        )
    ).scalars().first()
    if (
        not st_row
        or not can_viewer_access_cohort(
            viewer_is_rev=is_reviewer_payload(payload),
            viewer_is_pilot=is_pilot_payload(payload),
            target_is_rev=is_reviewer_store_id(store_id),
            target_is_pilot=is_pilot_record(st_row),
        )
    ):
        raise HTTPException(status_code=404, detail="Store not found")
    role_caller = str((payload or {}).get("role") or "").lower()
    is_privileged = role_caller in ("admin", "super_admin", "hub_manager") or (
        payload and payload.get("sub") == st_row.owner_id
    )
    if not is_privileged and (not st_row.is_approved or not st_row.is_online or (st_row.owner is not None and not st_row.owner.is_active)):
        raise HTTPException(status_code=404, detail="Store not available")

    is_vendor_caller = bool(role_caller == "vendor" and payload and payload.get("sub") == st_row.owner_id)
    cache_key = (
        str(store_id),
        is_vendor_caller,
        (category or "").strip().lower(),
        (subcategory or "").strip().lower(),
        (search or "").strip().lower(),
        (brand or "").strip().lower(),
        float(min_price) if min_price is not None else None,
        float(max_price) if max_price is not None else None,
        bool(veg_only),
        (sort_by or "").strip().lower(),
        int(limit),
        int(offset),
    )
    now_mono = time.monotonic()
    hit = _STORE_PRODUCTS_CACHE.get(cache_key)
    if hit and (now_mono - hit[0]) < _STORE_PRODUCTS_CACHE_TTL_SEC:
        cached_items, cached_total, cached_has_more = hit[1], hit[2], hit[3]
        return JSONResponse(
            content=cached_items,
            headers={
                "X-Total-Count": str(cached_total),
                "X-Limit": str(limit),
                "X-Offset": str(offset),
                "X-Has-More": "true" if cached_has_more else "false",
                "X-Cache": "HIT",
            },
        )

    filters = [
        StoreProduct.store_id == store_id,
        StoreProduct.in_stock == True,
        StoreProduct.stock_quantity > 0,
        or_(func.lower(StoreProduct.approval_status) == "approved", StoreProduct.approval_status.is_(None)),
    ]
    if category and category.lower() != "all":
        filters.append(StoreProduct.category.ilike(category.strip()))
    if subcategory and subcategory.strip():
        filters.append(StoreProduct.subcategory.ilike(f"%{subcategory.strip()}%"))
    if brand and brand.strip():
        filters.append(StoreProduct.brand.ilike(f"%{brand.strip()}%"))
    effective_price_expr = func.coalesce(StoreProduct.display_price, StoreProduct.customer_price, StoreProduct.price)
    if min_price is not None:
        filters.append(effective_price_expr >= float(min_price))
    if max_price is not None:
        filters.append(effective_price_expr <= float(max_price))

    search_clean = (search or "").strip()
    if search_clean:
        like_term = f"%{search_clean}%"
        filters.append(
            or_(
                StoreProduct.custom_name_en.ilike(like_term),
                StoreProduct.custom_name_hi.ilike(like_term),
                StoreProduct.brand.ilike(like_term),
                StoreProduct.category.ilike(like_term),
                StoreProduct.subcategory.ilike(like_term),
                GlobalCatalogItem.name_en.ilike(like_term),
                GlobalCatalogItem.name_hi.ilike(like_term),
                GlobalCatalogItem.aliases.ilike(like_term),
                GlobalCatalogItem.tags.ilike(like_term),
            )
        )

    cols = [
        StoreProduct.id,
        StoreProduct.store_id,
        StoreProduct.global_product_id,
        StoreProduct.custom_name_en,
        StoreProduct.custom_name_hi,
        StoreProduct.category,
        StoreProduct.subcategory,
        StoreProduct.brand,
        StoreProduct.variant,
        StoreProduct.sku_barcode,
        StoreProduct.unit,
        StoreProduct.price,
        StoreProduct.mrp,
        StoreProduct.display_price,
        StoreProduct.customer_price,
        StoreProduct.image_url,
        StoreProduct.in_stock,
        StoreProduct.stock_quantity,
        StoreProduct.approval_status,
        StoreProduct.image_status,
        StoreProduct.image_source,
        StoreProduct.is_master_linked,
        StoreProduct.gallery_urls_json,
        StoreProduct.specifications_json,
        StoreProduct.variants_json,
        StoreProduct.warranty_info,
        StoreProduct.return_policy_summary,
        StoreProduct.requires_serial_tracking,
        GlobalCatalogItem.name_en.label("gc_name_en"),
        GlobalCatalogItem.name_hi.label("gc_name_hi"),
        GlobalCatalogItem.subcategory.label("gc_subcategory"),
        GlobalCatalogItem.brand.label("gc_brand"),
        GlobalCatalogItem.sku_barcode.label("gc_sku_barcode"),
        GlobalCatalogItem.suggested_mrp.label("gc_suggested_mrp"),
        GlobalCatalogItem.image_url.label("gc_image_url"),
    ]
    if is_vendor_caller:
        cols.append(StoreProduct.vendor_price)

    base_query = (
        select(*cols)
        .outerjoin(GlobalCatalogItem, StoreProduct.global_product_id == GlobalCatalogItem.id)
        .where(*filters)
    )
    if sort_by == "price_asc":
        base_query = base_query.order_by(effective_price_expr.asc(), StoreProduct.id.asc())
    elif sort_by == "price_desc":
        base_query = base_query.order_by(effective_price_expr.desc(), StoreProduct.id.asc())
    elif sort_by == "name":
        base_query = base_query.order_by(
            func.lower(func.coalesce(StoreProduct.custom_name_en, GlobalCatalogItem.name_en, "")).asc(),
            StoreProduct.id.asc(),
        )
    else:
        base_query = base_query.order_by(StoreProduct.id.asc())

    if veg_only:
        # Bounded safety fetch for JSON dietary inspection (never unbounded table dump)
        raw_rows = (await db.execute(base_query.limit(120))).all()
        products = [_serialize_store_product_row(r, vendor_private=is_vendor_caller) for r in raw_rows]
        products = [
            p for p in products
            if str(
                (p.get("specifications") or {}).get("dietary")
                or (p.get("specifications") or {}).get("diet_type")
                or (p.get("specifications") or {}).get("veg_type")
                or "veg"
            ).strip().lower() in ("veg", "pure_veg", "vegetarian", "true")
        ]
        total_count = len(products)
        products = products[offset:offset + limit]
        has_more = (offset + len(products)) < total_count
    else:
        count_stmt = (
            select(func.count(StoreProduct.id))
            .outerjoin(GlobalCatalogItem, StoreProduct.global_product_id == GlobalCatalogItem.id)
            .where(*filters)
        )
        total_count = int((await db.execute(count_stmt)).scalar() or 0)
        raw_rows = (await db.execute(base_query.limit(limit).offset(offset))).all()
        products = [_serialize_store_product_row(r, vendor_private=is_vendor_caller) for r in raw_rows]
        has_more = (offset + len(products)) < total_count

    if is_vendor_caller:
        payload_out = [VendorProductResponse(**p).model_dump() for p in products]
    else:
        payload_out = [StoreProductResponse(**p).model_dump() for p in products]

    if len(_STORE_PRODUCTS_CACHE) >= _STORE_PRODUCTS_CACHE_MAX_SIZE:
        _STORE_PRODUCTS_CACHE.pop(next(iter(_STORE_PRODUCTS_CACHE)))
    _STORE_PRODUCTS_CACHE[cache_key] = (time.monotonic(), payload_out, total_count, has_more)

    return JSONResponse(
        content=payload_out,
        headers={
            "X-Total-Count": str(total_count),
            "X-Limit": str(limit),
            "X-Offset": str(offset),
            "X-Has-More": "true" if has_more else "false",
            "X-Cache": "MISS",
        },
    )


@router.get("/vendor/products", response_model=List[VendorProductResponse])
async def get_vendor_own_products(
    limit: int = Query(100, ge=1, le=200),
    offset: int = Query(0, ge=0),
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    if is_reviewer_payload(payload) and payload.get("role") != "vendor":
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Reviewer token is restricted to another application.")
    user_id = payload.get("sub")
    await _ensure_active_owner(db, user_id)
    res = await db.execute(select(Store.id).where(Store.owner_id == user_id))
    store_id = res.scalars().first()
    if not store_id:
        return []
    base_filter = (
        StoreProduct.store_id == store_id,
        or_(func.lower(StoreProduct.approval_status) != "archived", StoreProduct.approval_status.is_(None)),
    )
    total_count = int(
        (await db.execute(select(func.count(StoreProduct.id)).where(*base_filter))).scalar() or 0
    )
    pres = await db.execute(
        select(
            StoreProduct.id,
            StoreProduct.store_id,
            StoreProduct.global_product_id,
            StoreProduct.custom_name_en,
            StoreProduct.custom_name_hi,
            StoreProduct.category,
            StoreProduct.subcategory,
            StoreProduct.brand,
            StoreProduct.variant,
            StoreProduct.sku_barcode,
            StoreProduct.unit,
            StoreProduct.price,
            StoreProduct.vendor_price,
            StoreProduct.mrp,
            StoreProduct.image_url,
            StoreProduct.in_stock,
            StoreProduct.stock_quantity,
            StoreProduct.approval_status,
            StoreProduct.rejection_reason,
            StoreProduct.image_status,
            StoreProduct.image_source,
            StoreProduct.is_master_linked,
            StoreProduct.gallery_urls_json,
            StoreProduct.specifications_json,
            StoreProduct.variants_json,
            StoreProduct.warranty_info,
            StoreProduct.return_policy_summary,
            StoreProduct.requires_serial_tracking,
            GlobalCatalogItem.name_en.label("gc_name_en"),
            GlobalCatalogItem.name_hi.label("gc_name_hi"),
            GlobalCatalogItem.subcategory.label("gc_subcategory"),
            GlobalCatalogItem.brand.label("gc_brand"),
            GlobalCatalogItem.sku_barcode.label("gc_sku_barcode"),
            GlobalCatalogItem.image_url.label("gc_image_url"),
        )
        .outerjoin(GlobalCatalogItem, StoreProduct.global_product_id == GlobalCatalogItem.id)
        .where(*base_filter)
        .order_by(StoreProduct.id.asc())
        .limit(limit)
        .offset(offset)
    )
    rows = pres.all()
    out = [VendorProductResponse(**_serialize_store_product_row(r, vendor_private=True)).model_dump() for r in rows]
    return JSONResponse(
        content=out,
        headers={
            "X-Total-Count": str(total_count),
            "X-Limit": str(limit),
            "X-Offset": str(offset),
            "X-Has-More": "true" if (offset + len(out)) < total_count else "false",
        },
    )


@router.get("/catalog/barcode/{barcode}")
async def lookup_catalog_by_barcode(
    barcode: str,
    payload: Optional[dict] = Depends(get_optional_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """
    ₹0 3-tier barcode lookup across vendor's own inventory, Supabase `global_catalog`,
    and free open DBs (OFF / OBF / OPF) with automatic square white-pad WebP caching.
    Strictly omits platform_markup, admin_markup_override, effective_markup, display_price.
    """
    from app.services.barcode_service import (
        barcode_lookup_variants,
        normalize_barcode,
        resolve_barcode_3tier,
    )

    clean = "".join(ch for ch in (barcode or "").strip() if ch.isalnum() or ch in ("-", "_"))
    if not clean:
        raise HTTPException(status_code=400, detail="Barcode is required")
    norm_bc = normalize_barcode(clean)
    candidates = barcode_lookup_variants(clean)

    store_product_payload = None
    in_store = False
    user_id = (payload or {}).get("sub")
    if user_id:
        st_res = await db.execute(select(Store).where(Store.owner_id == user_id))
        st = st_res.scalars().first()
        if st:
            sp_res = await db.execute(
                select(StoreProduct)
                .options(selectinload(StoreProduct.global_item))
                .where(
                    StoreProduct.store_id == st.id,
                    StoreProduct.sku_barcode.in_(candidates),
                    or_(func.lower(StoreProduct.approval_status) != "archived", StoreProduct.approval_status.is_(None)),
                )
            )
            sp = sp_res.scalars().first()
            if sp:
                in_store = True
                # Strict Vendor privacy: NEVER leak platform_markup / display_price / customer_price / item_margin
                store_product_payload = serialize_vendor_store_product(sp)

    catalog_match, tier_hit = await resolve_barcode_3tier(db, clean)
    is_verified_match = bool(catalog_match and catalog_match.get("is_catalog_verified"))
    return {
        "found": bool(catalog_match or store_product_payload),
        "barcode": norm_bc or clean,
        "barcode_normalized": norm_bc or None,
        "tier_hit": tier_hit,
        "is_catalog_verified": is_verified_match,
        "in_store": in_store,
        "store_product": store_product_payload,
        "catalog_item": catalog_match,
        "global_item": catalog_match,
        "external_item": catalog_match if tier_hit in (2, 3) else None,
    }


@router.post("/catalog/translate")
@router.get("/catalog/translate")
async def translate_catalog_product_name(
    req: Optional[CatalogTranslateRequest] = None,
    text: Optional[str] = Query(None),
    source_lang: Optional[str] = Query(None),
):
    raw_text = (req.text if req else None) or text or ""
    src = (req.source_lang if req else None) or source_lang
    return translate_product_name(raw_text, source_lang=src)


@router.patch("/stores/me/profile", response_model=StoreResponse)
async def update_my_store_profile(
    req: StoreProfileUpdateRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    owner_id = payload.get("sub")
    owner_user = await _ensure_active_owner(db, owner_id)
    res = await db.execute(select(Store).where(Store.owner_id == owner_id))
    st = res.scalars().first()
    if not st:
        raise HTTPException(status_code=404, detail="Store not found")

    if req.shop_name is not None and req.shop_name.strip():
        st.shop_name = req.shop_name.strip()
    if req.owner_name is not None and req.owner_name.strip():
        st.owner_name = req.owner_name.strip()
    if req.category is not None and req.category.strip():
        st.category = req.category.strip()
    if req.banner_url is not None:
        st.banner_url = req.banner_url.strip() or st.banner_url
    if req.fssai_license is not None:
        cleaned_fssai = req.fssai_license.strip() or None
        if cleaned_fssai != getattr(st, "fssai_license", None):
            st.fssai_license = cleaned_fssai
            st.fssai_verified = False
    if req.supports_prepared_food is not None:
        st.supports_prepared_food = bool(req.supports_prepared_food)
    if req.default_prep_minutes is not None:
        st.default_prep_minutes = max(5, min(180, int(req.default_prep_minutes)))
    if req.gst_number is not None:
        clean_gst = req.gst_number.strip().upper() or None
        if clean_gst != st.gst_number:
            st.gst_number = clean_gst
            st.gst_verification_status = "PENDING_VERIFICATION" if clean_gst else None

    if any(
        val is not None
        for val in (
            req.open_time,
            req.close_time,
            req.weekly_holidays,
            req.temporary_closed,
            req.temporary_closed_reason,
        )
    ):
        hours = _parse_operating_hours(getattr(st, "operating_hours_json", None))
        if req.open_time is not None:
            hours["open_time"] = req.open_time.strip() or "07:00"
        if req.close_time is not None:
            hours["close_time"] = req.close_time.strip() or "21:00"
        if req.weekly_holidays is not None:
            hours["weekly_holidays"] = [str(d).strip() for d in req.weekly_holidays if str(d).strip()]
        if req.temporary_closed is not None:
            hours["temporary_closed"] = bool(req.temporary_closed)
            if req.temporary_closed:
                st.is_online = False
        if req.temporary_closed_reason is not None:
            hours["temporary_closed_reason"] = req.temporary_closed_reason.strip() or None
        st.operating_hours_json = json.dumps(hours, ensure_ascii=False)

    await db.commit()
    await db.refresh(st)
    pa = (
        await db.execute(select(PayoutAccount).where(PayoutAccount.user_id == owner_id, PayoutAccount.is_active == True))
    ).scalars().first()
    return _serialize_store_response(st, payout_rec=pa, owner_user=owner_user)


@router.get("/catalog/global", response_model=List[GlobalCatalogResponse])
async def get_global_catalog(
    query: Optional[str] = Query(None, description="Search English, Hindi, Hinglish, brand, category or SKU/barcode"),
    category: Optional[str] = Query(None, description="Optional category filter"),
    include_inactive: bool = False,
    limit: int = Query(30, ge=1, le=100),
    offset: int = Query(0, ge=0),
    db: AsyncSession = Depends(get_db)
):
    ck = ((query or "").strip().lower(), (category or "").strip().lower(), bool(include_inactive), int(limit), int(offset))
    now_mono = time.monotonic()
    hit = _GLOBAL_CATALOG_CACHE.get(ck)
    if hit and (now_mono - hit[0]) < _GLOBAL_CATALOG_CACHE_TTL_SEC:
        cached_items, cached_total = hit[1], hit[2]
        return JSONResponse(
            content=cached_items,
            headers={
                "X-Total-Count": str(cached_total),
                "X-Limit": str(limit),
                "X-Offset": str(offset),
                "X-Has-More": "true" if (offset + len(cached_items)) < cached_total else "false",
                "X-Cache": "HIT",
            },
        )

    filters = []
    if not include_inactive:
        filters.append(or_(GlobalCatalogItem.is_active == True, GlobalCatalogItem.is_active.is_(None)))
    if category and category.strip() and category.strip().lower() != "all":
        filters.append(GlobalCatalogItem.category.ilike(category.strip()))

    if query and query.strip():
        q_like = f"%{query.strip()}%"
        q_stmt = (
            select(GlobalCatalogItem)
            .where(
                *filters,
                or_(
                    GlobalCatalogItem.name_en.ilike(q_like),
                    GlobalCatalogItem.name_hi.ilike(q_like),
                    GlobalCatalogItem.brand.ilike(q_like),
                    GlobalCatalogItem.category.ilike(q_like),
                    GlobalCatalogItem.subcategory.ilike(q_like),
                    GlobalCatalogItem.sku_barcode.ilike(q_like),
                    GlobalCatalogItem.tags.ilike(q_like),
                    GlobalCatalogItem.aliases.ilike(q_like),
                ),
            )
            .limit(120)
        )
        items = (await db.execute(q_stmt)).scalars().all()
        scored = []
        for item in items:
            sc = score_catalog_match(item, query)
            if sc > 0:
                scored.append((sc, item.name_en.lower(), item))
        if len(scored) < 5:
            # Typo-tolerant fallback (e.g. "tumeric" -> "cat_turmeric") when strict SQL ilike misses.
            seen_ids = {pair[2].id for pair in scored}
            fallback_items = (await db.execute(select(GlobalCatalogItem).where(*filters))).scalars().all()
            for item in fallback_items:
                if item.id in seen_ids:
                    continue
                sc = score_catalog_match(item, query)
                if sc > 0:
                    scored.append((sc, item.name_en.lower(), item))
        scored.sort(key=lambda pair: (-pair[0], pair[1]))
        all_matched = [pair[2] for pair in scored]
        total_count = len(all_matched)
        page_items = all_matched[offset:offset + limit]
    else:
        total_count = int(
            (await db.execute(select(func.count(GlobalCatalogItem.id)).where(*filters))).scalar() or 0
        )
        stmt = select(GlobalCatalogItem).where(*filters).order_by(GlobalCatalogItem.name_en.asc()).limit(limit).offset(offset)
        page_items = (await db.execute(stmt)).scalars().all()

    out = [GlobalCatalogResponse(**serialize_global_catalog_item(i)).model_dump() for i in page_items]
    if len(_GLOBAL_CATALOG_CACHE) >= _GLOBAL_CATALOG_CACHE_MAX_SIZE:
        _GLOBAL_CATALOG_CACHE.pop(next(iter(_GLOBAL_CATALOG_CACHE)))
    _GLOBAL_CATALOG_CACHE[ck] = (time.monotonic(), out, total_count)
    return JSONResponse(
        content=out,
        headers={
            "X-Total-Count": str(total_count),
            "X-Limit": str(limit),
            "X-Offset": str(offset),
            "X-Has-More": "true" if (offset + len(out)) < total_count else "false",
            "X-Cache": "MISS",
        },
    )


@router.post("/vendor/products/upload-image")
async def upload_vendor_product_image(
    request: Request,
    file: Optional[UploadFile] = File(None),
    rotate_degrees: int = Query(0),
    crop_x: Optional[float] = Query(None),
    crop_y: Optional[float] = Query(None),
    crop_w: Optional[float] = Query(None),
    crop_h: Optional[float] = Query(None),
    skip_bg_removal: bool = Query(False),
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    user_id = payload.get("sub")
    await _ensure_active_owner(db, user_id)
    res = await db.execute(select(Store).where(Store.owner_id == user_id))
    store = res.scalars().first()
    if not store:
        raise HTTPException(status_code=403, detail="Only registered vendors can upload product images")

    raw_bytes: bytes = b""
    filename_hint = "product.jpg"
    eff_rotate = rotate_degrees
    eff_crop = (
        (crop_x, crop_y, crop_w, crop_h)
        if None not in (crop_x, crop_y, crop_w, crop_h)
        else None
    )

    if file is not None:
        raw_bytes = await file.read()
        filename_hint = file.filename or "product.jpg"
    else:
        content_type = (request.headers.get("content-type") or "").lower()
        if "application/json" in content_type:
            body_data = await request.json()
            parsed = VendorImageUploadJsonRequest(**body_data)
            b64 = parsed.content_base64.strip()
            if "," in b64 and b64.startswith("data:"):
                b64 = b64.split(",", 1)[1]
            try:
                raw_bytes = base64.b64decode(b64, validate=True)
            except Exception as exc:
                raise HTTPException(status_code=400, detail="Invalid base64 image payload") from exc
            filename_hint = parsed.filename
            eff_rotate = parsed.rotate_degrees or rotate_degrees
            if None not in (parsed.crop_x, parsed.crop_y, parsed.crop_w, parsed.crop_h):
                eff_crop = (parsed.crop_x, parsed.crop_y, parsed.crop_w, parsed.crop_h)
        else:
            raise HTTPException(status_code=400, detail="Provide multipart 'file' or JSON 'content_base64'")

    try:
        image_url, image_source = await validate_and_store_product_image(
            raw_bytes=raw_bytes,
            folder=f"vendor_{store.id}",
            filename_hint=filename_hint,
            rotate_degrees=eff_rotate,
            crop_box=eff_crop,
        )
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc

    from app.services.catalog_service import _thumb_url_for
    orig_backup_url = image_url[:-4] + "_orig.jpg" if image_url.endswith(".jpg") else image_url
    bg_status = "SKIPPED" if skip_bg_removal else "QUEUED"
    bg_msg = (
        "Photo saved safely."
        if skip_bg_removal
        else "Photo saved safely as backup. Auto-enhancing in the background."
    )

    worker_url = (settings.BG_WORKER_URL or settings.IMAGE_BG_WORKER_URL or "").strip()
    if not skip_bg_removal and worker_url and image_url.startswith(("http://", "https://")):
        base_host = str(request.base_url).rstrip("/")
        x_proto = (request.headers.get("x-forwarded-proto") or "").split(",")[0].strip().lower()
        if x_proto == "https" and base_host.startswith("http://"):
            base_host = "https://" + base_host[len("http://"):]
        callback_url = f"{base_host}{settings.API_V1_STR}/internal/image-bg-result"
        task = asyncio.create_task(
            _dispatch_bg_worker_job(
                worker_url,
                (settings.IMAGE_BG_WORKER_SECRET or "").strip(),
                source_url=image_url,
                original_image_url=orig_backup_url,
                folder=f"vendor_{store.id}",
                callback_url=callback_url,
            )
        )
        _BG_WORKER_TASKS.add(task)
        task.add_done_callback(_BG_WORKER_TASKS.discard)

    return {
        "image_url": image_url,
        "original_image_url": orig_backup_url,
        "processed_image_url": None,
        "thumbnail_url": _thumb_url_for(image_url),
        "image_source": image_source,
        "image_status": "PENDING_REVIEW",
        "bg_removal_status": bg_status,
        "pipeline_tier": None,
        "bg_removal_model": None,
        "bg_removal_message": bg_msg,
    }


@router.post("/internal/image-bg-result")
async def apply_bg_removal_worker_result(
    request: Request,
    x_image_worker_secret: Optional[str] = Header(None, alias="X-Image-Worker-Secret"),
    db: AsyncSession = Depends(get_db),
):
    """Receives isolated Two-Tier Zero-Chop worker results (TIER1_CUTOUT / TIER2_ENHANCED). Fails closed unless secret matches."""
    import hmac
    expected = (settings.IMAGE_BG_WORKER_SECRET or "").strip()
    if not expected or not x_image_worker_secret or not hmac.compare_digest(expected, x_image_worker_secret.strip()):
        raise HTTPException(status_code=403, detail="Forbidden: invalid image worker credentials")

    body = await request.json()
    orig_url = str(body.get("original_image_url") or "").strip()
    proc_url = str(body.get("processed_image_url") or "").strip() or None
    bg_status = str(body.get("bg_removal_status") or "").strip().upper()
    pipeline_tier = str(body.get("pipeline_tier") or "").strip().upper() or None
    retake_reason = str(body.get("retake_reason") or body.get("fallback_reason") or "").strip() or None
    if not orig_url or bg_status not in ("PROCESSED", "NEEDS_RETAKE", "FAILED"):
        raise HTTPException(status_code=400, detail="Invalid background removal callback payload")

    # Never overwrite original backup URL; match exact active image_url (or trailing _orig.jpg stem).
    active_stem = orig_url[:-9] + ".jpg" if orig_url.endswith("_orig.jpg") else orig_url
    updated_store = 0
    updated_global = 0
    if bg_status == "PROCESSED" and proc_url:
        img_source = (
            "ai_zero_chop_tier1"
            if pipeline_tier == "TIER1_CUTOUT"
            else (
                "ai_zero_chop_tier2_api"
                if pipeline_tier == "TIER2_API_CUTOUT"
                else (
                    "ai_zero_chop_tier2_gemini"
                    if pipeline_tier == "TIER2_GEMINI_REPAIR"
                    else ("ai_zero_chop_tier2" if pipeline_tier == "TIER2_ENHANCED" else "ai_bg_removed_cutout")
                )
            )
        )
        r_sp = await db.execute(
            update(StoreProduct)
            .where((StoreProduct.image_url == orig_url) | (StoreProduct.image_url == active_stem))
            .values(image_url=proc_url, image_source=img_source, image_status="VERIFIED")
        )
        updated_store = int(r_sp.rowcount or 0)
        r_gc = await db.execute(
            update(GlobalCatalogItem)
            .where((GlobalCatalogItem.image_url == orig_url) | (GlobalCatalogItem.image_url == active_stem))
            .values(image_url=proc_url, image_source=img_source, image_verified=True)
        )
        updated_global = int(r_gc.rowcount or 0)
        await db.commit()
        invalidate_store_products_cache()
        invalidate_global_catalog_cache()
    elif bg_status in ("NEEDS_RETAKE", "FAILED"):
        default_reason = "bg_removal_needs_retake" if bg_status == "NEEDS_RETAKE" else "bg_removal_failed"
        r_sp = await db.execute(
            update(StoreProduct)
            .where((StoreProduct.image_url == orig_url) | (StoreProduct.image_url == active_stem))
            .values(image_status="PENDING_REVIEW", review_reason=(retake_reason or default_reason)[:64])
        )
        updated_store = int(r_sp.rowcount or 0)
        await db.commit()
        invalidate_store_products_cache()

    return {
        "accepted": True,
        "bg_removal_status": bg_status,
        "pipeline_tier": pipeline_tier,
        "updated_store_products": updated_store,
        "updated_global_catalog": updated_global,
        "original_image_url": orig_url,
        "processed_image_url": proc_url,
    }


@router.post("/vendor/products", response_model=VendorProductResponse)
async def add_vendor_product(
    data: AddProductToStoreRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    user_id = payload.get("sub")
    await _ensure_active_owner(db, user_id)
    res = await db.execute(select(Store).where(Store.owner_id == user_id))
    store = res.scalars().first()
    if not store:
        raise HTTPException(status_code=403, detail="Only verified vendors can add products")

    image_url = (data.image_url or "").strip()
    if image_url.upper() in ("MISSING", "NONE", "NULL"):
        image_url = ""
    raw_single = (data.product_name or "").strip()
    name_en = (data.custom_name_en or data.name_en or "").strip() or None
    name_hi = (data.custom_name_hi or data.name_hi or "").strip() or None
    if raw_single and not name_en and not name_hi:
        has_dev = bool(re.search(r"[\u0900-\u097F]", raw_single))
        if has_dev:
            name_hi = raw_single
        else:
            name_en = raw_single
    category = (data.category or "Grocery").strip()
    subcategory = (data.subcategory or "").strip() or None
    brand = (data.brand or "").strip() or None
    variant = (data.variant or "").strip() or None
    sku_barcode = (data.sku_barcode or "").strip() or None
    from app.services.catalog_service import DUMMY_BRAND_NAMES
    if brand and brand.lower() in DUMMY_BRAND_NAMES:
        brand = None

    default_cat_unit = "Piece" if category.lower() in (
        "fashion", "footwear", "mobiles", "laptops", "electronics",
        "mobileaccessories", "homeappliances", "electrical",
    ) else ""
    eff_unit = (data.unit or "").strip() or default_cat_unit

    matched_global = None
    if data.global_product_id:
        gres = await db.execute(select(GlobalCatalogItem).where(GlobalCatalogItem.id == data.global_product_id))
        matched_global = gres.scalars().first()
    elif sku_barcode:
        sres = await db.execute(select(GlobalCatalogItem).where(GlobalCatalogItem.sku_barcode == sku_barcode))
        matched_global = sres.scalars().first()

    if matched_global:
        # Preserve vendor's chosen unit/variant/price while auto-populating canonical verified fields
        if not name_en and not name_hi:
            name_en = matched_global.name_en
            name_hi = matched_global.name_hi
        elif name_en and not name_hi:
            name_hi = matched_global.name_hi
        elif name_hi and not name_en:
            name_en = matched_global.name_en
        if not subcategory:
            subcategory = matched_global.subcategory
        if not brand and matched_global.brand and matched_global.brand.strip().lower() not in DUMMY_BRAND_NAMES:
            brand = matched_global.brand
        if not variant:
            variant = eff_unit or matched_global.variant
        if not sku_barcode:
            sku_barcode = matched_global.sku_barcode
        if not image_url or is_legacy_bad_image_url(image_url):
            image_url = (matched_global.image_url or "").strip()

        approval_status = "APPROVED"
        is_master_linked = True
        if image_url and not is_legacy_bad_image_url(image_url):
            image_status = "VERIFIED" if getattr(matched_global, "image_verified", True) else "PENDING_REVIEW"
            image_source = getattr(matched_global, "image_source", None) or "master_catalog"
        else:
            image_url = ""
            image_status = "MISSING_IMAGE"
            image_source = "none"
    else:
        if not name_en and not name_hi:
            raise HTTPException(status_code=400, detail="Product name is required")
        if name_en and not name_hi:
            src = "hi" if re.search(r"[\u0900-\u097F]", name_en) else "en"
            tr = translate_product_name(name_en, source_lang=src)
            if src == "hi":
                name_hi = name_en
                name_en = tr["name_en"] or name_hi
            else:
                name_hi = tr["name_hi"] or name_en
        elif name_hi and not name_en:
            src = "hi" if re.search(r"[\u0900-\u097F]", name_hi) else "en"
            tr = translate_product_name(name_hi, source_lang=src)
            if src == "en":
                name_en = name_hi
                name_hi = tr["name_hi"] or name_en
            else:
                name_en = tr["name_en"] or name_hi
        else:
            name_en = name_en or name_hi
            name_hi = name_hi or name_en

        # Custom uncataloged vendor item: never inject fake placeholder URL
        if is_legacy_bad_image_url(image_url):
            image_url = ""
        has_valid_image = bool(image_url)
        image_status = "PENDING_REVIEW" if has_valid_image else "MISSING_IMAGE"
        is_proposal = bool(data.is_new_product or data.submit_for_review)
        image_source = "proposal" if is_proposal else ("vendor_upload" if has_valid_image else "none")
        approval_status = "PENDING_APPROVAL"
        is_master_linked = False

    # Duplicate SKU/product check within the same store + unit
    norm_unit = " ".join((eff_unit or "").strip().lower().split())
    existing_store_prods = (
        await db.execute(
            select(StoreProduct).where(
                StoreProduct.store_id == store.id,
                or_(StoreProduct.approval_status != "ARCHIVED", StoreProduct.approval_status.is_(None)),
            )
        )
    ).scalars().all()
    for ep in existing_store_prods:
        ep_unit = " ".join((ep.unit or "").strip().lower().split())
        if ep_unit != norm_unit:
            continue
        same_gid = bool(matched_global and ep.global_product_id == matched_global.id)
        same_sku = bool(sku_barcode and ep.sku_barcode and ep.sku_barcode.strip().lower() == sku_barcode.lower())
        same_name = bool(name_en and ep.custom_name_en and ep.custom_name_en.strip().lower() == name_en.lower())
        if same_gid or same_sku or same_name:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail=f"Product '{name_en}' ({eff_unit}) already exists in your inventory. Update its price or stock instead.",
            )

    from app.services.catalog_service import normalize_product_variants
    from app.services.pricing_service import (
        _canon_category_key,
        evaluate_approval_status,
        get_category_markup_rule,
    )

    norm_variants = []
    if data.variants:
        try:
            norm_variants = normalize_product_variants(
                data.variants,
                category=category,
                fallback_mrp=data.mrp,
                fallback_image_url=image_url,
            )
        except ValueError as e:
            raise HTTPException(status_code=400, detail=str(e))

    vendor_price = data.vendor_price if data.vendor_price is not None else data.price
    if (vendor_price is None or vendor_price <= 0) and norm_variants:
        vendor_price = float(norm_variants[0]["vendor_price"])
    if vendor_price is None or vendor_price <= 0:
        raise HTTPException(status_code=400, detail="Vendor selling price must be greater than 0")

    try:
        pricing = compute_item_pricing(vendor_price=vendor_price, mrp=data.mrp, category=category)
    except ValueError as e:
        raise HTTPException(status_code=400, detail=str(e))

    # Hybrid approval gate: single source of truth via evaluate_approval_status
    markup_rule = get_category_markup_rule(category)
    catalog_mrp_val = (
        float(matched_global.suggested_mrp)
        if (matched_global is not None and getattr(matched_global, "suggested_mrp", None) and float(matched_global.suggested_mrp) > 0)
        else None
    )
    # Explicit new-product proposals always enter review; otherwise use evaluate_approval_status.
    if data.is_new_product or data.submit_for_review:
        approval_status, review_reason = "pending_review", "NEW_PRODUCT_PROPOSAL"
    else:
        approval_status, review_reason = evaluate_approval_status(
            store,
            markup_rule,
            pricing["vendor_price"],
            pricing["mrp"],
            catalog_mrp_val,
            is_stock_only_edit=False,
        )

    cleaned_gallery = [str(u).strip() for u in (data.gallery_urls or []) if str(u).strip() and not is_legacy_bad_image_url(str(u))]
    if image_url and image_url not in cleaned_gallery:
        cleaned_gallery.insert(0, image_url)
    specs_dict: Dict[str, Any] = {}
    if matched_global and getattr(matched_global, "specifications_json", None):
        try:
            parsed_g_specs = json.loads(matched_global.specifications_json)
            if isinstance(parsed_g_specs, dict):
                specs_dict.update({k: v for k, v in parsed_g_specs.items() if v not in (None, "", [])})
        except Exception:
            pass
    for k, v in (data.specifications or {}).items():
        if v not in (None, "", []):
            specs_dict[k] = v
    requires_serial = bool(data.requires_serial_tracking)
    warranty_info = (data.warranty_info or "").strip() or (str(specs_dict.get("warranty") or "").strip() or None)
    if warranty_info and not specs_dict.get("warranty"):
        specs_dict["warranty"] = warranty_info
    stock_qty = sum(int(v.get("stock_quantity") or 0) for v in norm_variants) if norm_variants else max(0, int(data.stock_quantity or 0))
    is_in_stock = any(bool(v.get("in_stock")) for v in norm_variants) if norm_variants else (bool(data.in_stock) and stock_qty > 0)

    # Queue missing/unverified vendor-submitted EAN/UPC barcodes into Pending Catalog Queue
    # (kept strictly separate from Pricing Approval Queue and never polluting global_catalog directly).
    from app.services.barcode_service import format_pack_size, normalize_barcode

    norm_bc = normalize_barcode(sku_barcode)
    is_ean_barcode = bool(norm_bc and 8 <= len(norm_bc) <= 14)
    if is_ean_barcode:
        sku_barcode = norm_bc
    eff_unit = format_pack_size(eff_unit) if eff_unit else "1 pack"
    matched_verified = bool(
        matched_global is not None
        and (getattr(matched_global, "is_catalog_verified", False) or getattr(matched_global, "image_verified", False))
    )
    enriched_global_id = None
    if is_ean_barcode and not matched_verified:
        existing_sub = (
            await db.execute(
                select(PendingCatalogSubmission).where(
                    PendingCatalogSubmission.barcode_normalized == norm_bc,
                    PendingCatalogSubmission.status == "pending",
                )
            )
        ).scalars().first()
        if existing_sub is None:
            db.add(PendingCatalogSubmission(
                barcode_normalized=norm_bc,
                raw_barcode=data.sku_barcode or norm_bc,
                submitted_by_store_id=store.id,
                submitted_by_user_id=user_id,
                name_en=name_en,
                name_hi=name_hi,
                brand=brand,
                category_key=category,
                pack_size=eff_unit,
                reference_mrp=float(pricing["mrp"]) if pricing.get("mrp") else None,
                image_url=image_url or None,
                status="pending",
            ))
        elif not existing_sub.image_url and image_url:
            existing_sub.image_url = image_url

    product = StoreProduct(
        store_id=store.id,
        global_product_id=matched_global.id if matched_global else (enriched_global_id or data.global_product_id),
        custom_name_en=name_en,
        custom_name_hi=name_hi,
        category=category,
        subcategory=subcategory,
        brand=brand,
        variant=variant or eff_unit,
        sku_barcode=sku_barcode,
        unit=eff_unit,
        price=pricing["display_price"],
        mrp=pricing["mrp"],
        vendor_price=pricing["vendor_price"],
        platform_markup=pricing["platform_markup"],
        admin_markup_override=None,
        effective_markup=pricing["effective_markup"],
        display_price=pricing["display_price"],
        customer_price=pricing["display_price"],
        item_margin=pricing["effective_markup"],
        image_url=image_url,
        gallery_urls_json=json.dumps(cleaned_gallery, ensure_ascii=False) if cleaned_gallery else None,
        specifications_json=json.dumps(specs_dict, ensure_ascii=False) if specs_dict else None,
        variants_json=json.dumps(norm_variants, ensure_ascii=False) if norm_variants else None,
        warranty_info=warranty_info,
        return_policy_summary=(data.return_policy_summary or "").strip() or None,
        requires_serial_tracking=requires_serial,
        stock_quantity=stock_qty,
        in_stock=is_in_stock,
        approval_status=approval_status,
        review_reason=review_reason,
        rejection_reason=None,
        submitted_by_vendor_id=None if is_master_linked else store.id,
        image_status=image_status,
        image_source=image_source,
        is_master_linked=is_master_linked,
        is_pilot=is_pilot_record(store),
        pilot_tag=getattr(store, "pilot_tag", None),
    )
    db.add(product)
    await db.commit()
    await db.refresh(product)
    invalidate_store_products_cache(store.id)

    return VendorProductResponse(**serialize_vendor_store_product(product))

@router.patch("/stores/products/{product_id}/stock")
async def update_product_stock(
    product_id: str,
    data: ProductStockUpdate,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    owner_id = payload.get("sub")
    await _ensure_active_owner(db, owner_id)
    res = await db.execute(select(Store).where(Store.owner_id == owner_id))
    st = res.scalars().first()
    if not st:
        raise HTTPException(status_code=404, detail="Store not found")
    pres = await db.execute(
        select(StoreProduct)
        .options(selectinload(StoreProduct.global_item))
        .where(StoreProduct.id == product_id, StoreProduct.store_id == st.id)
    )
    p = pres.scalars().first()
    if not p:
        raise HTTPException(status_code=404, detail="Product not found in this store")
    from app.services.pricing_service import evaluate_approval_status, get_category_markup_rule

    if data.in_stock is not None:
        p.in_stock = data.in_stock
    if data.stock_quantity is not None:
        p.stock_quantity = data.stock_quantity
    is_price_or_mrp_edit = data.vendor_price is not None or data.price is not None or data.mrp is not None or data.clear_mrp
    if is_price_or_mrp_edit:
        new_v_price = data.vendor_price if data.vendor_price is not None else (data.price if data.price is not None else (p.vendor_price or p.price))
        new_mrp = None if data.clear_mrp else (data.mrp if data.mrp is not None else p.mrp)
        cur_ov = getattr(p, "admin_markup_override", None)
        if cur_ov is not None and new_mrp is not None and new_mrp > 0:
            max_gap = max(0.0, round(float(new_mrp) - float(new_v_price), 2))
            if float(cur_ov) > max_gap:
                cur_ov = None
        try:
            pricing = compute_item_pricing(
                vendor_price=new_v_price,
                mrp=new_mrp,
                category=p.category,
                admin_markup_override=cur_ov,
            )
        except ValueError as e:
            raise HTTPException(status_code=400, detail=str(e))
        p.vendor_price = pricing["vendor_price"]
        p.platform_markup = pricing["platform_markup"]
        p.admin_markup_override = cur_ov
        p.effective_markup = pricing["effective_markup"]
        p.display_price = pricing["display_price"]
        p.customer_price = pricing["display_price"]
        p.item_margin = pricing["effective_markup"]
        p.price = pricing["display_price"]
        p.mrp = pricing["mrp"]

        gitem = p.global_item if "global_item" in p.__dict__ else None
        catalog_mrp_val = float(gitem.suggested_mrp) if (gitem is not None and getattr(gitem, "suggested_mrp", None) and float(gitem.suggested_mrp) > 0) else None
        next_status, next_reason = evaluate_approval_status(
            st,
            get_category_markup_rule(p.category),
            pricing["vendor_price"],
            pricing["mrp"],
            catalog_mrp_val,
            is_stock_only_edit=False,
        )
        p.approval_status = next_status
        p.review_reason = next_reason
        if next_status == "pending_review":
            p.rejection_reason = None
    else:
        cur_appr = str(getattr(p, "approval_status", "approved") or "approved").strip().lower()
        if cur_appr == "approved":
            next_status, next_reason = evaluate_approval_status(
                st,
                get_category_markup_rule(p.category),
                p.vendor_price or p.price,
                p.mrp,
                None,
                is_stock_only_edit=True,
            )
            p.approval_status = next_status
            p.review_reason = next_reason

    await db.commit()
    invalidate_store_products_cache(p.store_id)
    vp_out = float(p.vendor_price if p.vendor_price is not None else p.price)
    raw_st = str(getattr(p, "approval_status", "approved") or "approved").strip().lower()
    norm_st = "pending_review" if raw_st in ("pending_review", "pending_approval") else ("rejected" if raw_st == "rejected" else "approved")
    return {
        "message": "Product updated successfully",
        "product_id": p.id,
        "in_stock": p.in_stock,
        "stock_quantity": p.stock_quantity,
        "price": vp_out,
        "vendor_price": vp_out,
        "mrp": p.mrp,
        "approval_status": norm_st,
        "rejection_reason": getattr(p, "rejection_reason", None) if norm_st == "rejected" else None,
    }


@router.patch("/vendor/products/{product_id}", response_model=VendorProductResponse)
async def update_vendor_product(
    product_id: str,
    data: VendorProductUpdateRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    owner_id = payload.get("sub")
    await _ensure_active_owner(db, owner_id)
    st = (await db.execute(select(Store).where(Store.owner_id == owner_id))).scalars().first()
    if not st:
        raise HTTPException(status_code=404, detail="Store not found")
    p = (
        await db.execute(
            select(StoreProduct)
            .options(selectinload(StoreProduct.global_item))
            .where(StoreProduct.id == product_id, StoreProduct.store_id == st.id)
        )
    ).scalars().first()
    if not p:
        raise HTTPException(status_code=404, detail="Product not found in this store")

    next_en = (data.custom_name_en or data.name_en)
    next_hi = (data.custom_name_hi or data.name_hi)
    if next_en is not None and next_en.strip():
        p.custom_name_en = next_en.strip()
        if next_hi is None and not (p.custom_name_hi or "").strip():
            p.custom_name_hi = translate_product_name(p.custom_name_en, source_lang="en")["name_hi"]
    if next_hi is not None and next_hi.strip():
        p.custom_name_hi = next_hi.strip()
        if next_en is None and not (p.custom_name_en or "").strip():
            p.custom_name_en = translate_product_name(p.custom_name_hi, source_lang="hi")["name_en"]
    if data.category is not None and data.category.strip():
        p.category = data.category.strip()
        if data.requires_serial_tracking is None:
            p.requires_serial_tracking = _canon_category_key(p.category) in ("mobiles", "laptops", "electronics", "homeappliances")
    if data.subcategory is not None:
        p.subcategory = data.subcategory.strip() or None
    if data.brand is not None:
        p.brand = data.brand.strip() or None
    if data.unit is not None and data.unit.strip():
        p.unit = data.unit.strip()
        if data.variant is None:
            p.variant = p.unit
    if data.variant is not None:
        p.variant = data.variant.strip() or p.unit
    if data.sku_barcode is not None:
        p.sku_barcode = data.sku_barcode.strip() or None
    if data.stock_quantity is not None:
        p.stock_quantity = max(0, int(data.stock_quantity))
        if p.stock_quantity == 0 and data.in_stock is None:
            p.in_stock = False
    if data.in_stock is not None:
        p.in_stock = bool(data.in_stock)
    if data.image_url is not None:
        cleaned_img = data.image_url.strip()
        if is_legacy_bad_image_url(cleaned_img):
            p.image_url = ""
            p.image_status = "MISSING_IMAGE"
        else:
            p.image_url = cleaned_img
            if not p.is_master_linked:
                p.image_status = "PENDING_REVIEW"

    if data.gallery_urls is not None:
        cleaned_gal = [str(u).strip() for u in data.gallery_urls if str(u).strip() and not is_legacy_bad_image_url(str(u))]
        p.gallery_urls_json = json.dumps(cleaned_gal, ensure_ascii=False)
    if data.specifications is not None:
        p.specifications_json = json.dumps(dict(data.specifications), ensure_ascii=False)
    if data.warranty_info is not None:
        p.warranty_info = data.warranty_info.strip() or None
    if data.return_policy_summary is not None:
        p.return_policy_summary = data.return_policy_summary.strip() or None
    if data.requires_serial_tracking is not None:
        p.requires_serial_tracking = bool(data.requires_serial_tracking)
    if data.variants is not None:
        from app.services.catalog_service import normalize_product_variants
        try:
            norm_vars = normalize_product_variants(
                data.variants,
                category=p.category,
                fallback_mrp=data.mrp if data.mrp is not None else p.mrp,
                fallback_image_url=p.image_url or "",
            )
        except ValueError as e:
            raise HTTPException(status_code=400, detail=str(e))
        p.variants_json = json.dumps(norm_vars, ensure_ascii=False)
        if norm_vars:
            p.stock_quantity = sum(int(v.get("stock_quantity") or 0) for v in norm_vars)
            p.in_stock = any(bool(v.get("in_stock")) for v in norm_vars)

    from app.services.pricing_service import evaluate_approval_status, get_category_markup_rule
    is_price_mrp_cat_edit = (
        data.vendor_price is not None
        or data.price is not None
        or data.mrp is not None
        or data.clear_mrp
        or data.variants is not None
        or (data.category is not None and data.category.strip())
    )
    if is_price_mrp_cat_edit:
        new_v_price = (
            data.vendor_price
            if data.vendor_price is not None
            else (data.price if data.price is not None else (p.vendor_price or p.price))
        )
        if new_v_price <= 0:
            raise HTTPException(status_code=400, detail="Vendor selling price must be greater than 0")
        new_mrp = None if data.clear_mrp else (data.mrp if data.mrp is not None else p.mrp)
        cur_ov = getattr(p, "admin_markup_override", None)
        if cur_ov is not None and new_mrp is not None and new_mrp > 0:
            max_gap = max(0.0, round(float(new_mrp) - float(new_v_price), 2))
            if float(cur_ov) > max_gap:
                cur_ov = None
        try:
            pricing = compute_item_pricing(
                vendor_price=new_v_price,
                mrp=new_mrp,
                category=p.category,
                admin_markup_override=cur_ov,
            )
        except ValueError as e:
            raise HTTPException(status_code=400, detail=str(e))
        p.vendor_price = pricing["vendor_price"]
        p.platform_markup = pricing["platform_markup"]
        p.admin_markup_override = cur_ov
        p.effective_markup = pricing["effective_markup"]
        p.display_price = pricing["display_price"]
        p.customer_price = pricing["display_price"]
        p.item_margin = pricing["effective_markup"]
        p.price = pricing["display_price"]
        p.mrp = pricing["mrp"]

        gitem = p.global_item if "global_item" in p.__dict__ else None
        catalog_mrp_val = float(gitem.suggested_mrp) if (gitem is not None and getattr(gitem, "suggested_mrp", None) and float(gitem.suggested_mrp) > 0) else None
        next_status, next_reason = evaluate_approval_status(
            st,
            get_category_markup_rule(p.category),
            pricing["vendor_price"],
            pricing["mrp"],
            catalog_mrp_val,
            is_stock_only_edit=False,
        )
        p.approval_status = next_status
        p.review_reason = next_reason
        if next_status == "pending_review":
            p.rejection_reason = None
    elif data.stock_quantity is not None or data.in_stock is not None:
        cur_appr = str(getattr(p, "approval_status", "approved") or "approved").strip().lower()
        if cur_appr == "approved":
            next_status, next_reason = evaluate_approval_status(
                st,
                get_category_markup_rule(p.category),
                p.vendor_price or p.price,
                p.mrp,
                None,
                is_stock_only_edit=True,
            )
            p.approval_status = next_status
            p.review_reason = next_reason

    await db.commit()
    await db.refresh(p)
    invalidate_store_products_cache(p.store_id)
    return VendorProductResponse(**serialize_vendor_store_product(p))


@router.delete("/vendor/products/{product_id}")
async def delete_vendor_product(
    product_id: str,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    owner_id = payload.get("sub")
    await _ensure_active_owner(db, owner_id)
    st = (await db.execute(select(Store).where(Store.owner_id == owner_id))).scalars().first()
    if not st:
        raise HTTPException(status_code=404, detail="Store not found")
    p = (
        await db.execute(select(StoreProduct).where(StoreProduct.id == product_id, StoreProduct.store_id == st.id))
    ).scalars().first()
    if not p:
        raise HTTPException(status_code=404, detail="Product not found in this store")

    has_order_ref = (
        await db.execute(select(OrderItem.id).where(OrderItem.product_id == p.id).limit(1))
    ).scalars().first()
    if has_order_ref:
        p.in_stock = False
        p.stock_quantity = 0
        p.approval_status = "ARCHIVED"
        await db.commit()
        invalidate_store_products_cache(st.id)
        return {"message": "Product archived safely because past orders reference it.", "archived": True, "deleted": False}

    await db.delete(p)
    await db.commit()
    invalidate_store_products_cache(st.id)
    return {"message": "Product removed from store inventory.", "archived": False, "deleted": True}

from pydantic import BaseModel

class StoreUpdateBankRequest(BaseModel):
    account_holder_name: str
    account_number: str = ""
    ifsc_code: str = ""
    otp: str
    payout_method: str = "bank"
    upi_id: Optional[str] = None

@router.post("/stores/update-bank")
async def update_store_bank(
    req: StoreUpdateBankRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    owner_id = payload.get("sub")
    if is_reviewer_payload(payload) or is_reviewer_user_id(owner_id):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Play review sandbox store payout details are fixed for safe demonstration.",
        )
    owner_user = await _ensure_active_owner(db, owner_id)
    res = await db.execute(select(Store).where(Store.owner_id == owner_id))
    store = res.scalars().first()
    if not store:
        raise HTTPException(status_code=404, detail="Store not found")

    from app.api.v1.auth import verify_active_phone_otp_challenge
    from app.services.sms import normalize_indian_phone
    from datetime import timedelta
    import re

    if not owner_user:
        raise HTTPException(status_code=404, detail="Owner user not found")

    now_utc = datetime.now(timezone.utc)
    clean_phone = normalize_indian_phone(owner_user.phone)
    await verify_active_phone_otp_challenge(db=db, clean_phone=clean_phone, otp=req.otp.strip())

    cooldown_until = now_utc + timedelta(hours=48)
    method = (req.payout_method or "bank").strip().lower()
    if method == "upi":
        holder = (req.account_holder_name or "").strip()
        if len(holder) < 2:
            raise HTTPException(status_code=400, detail="Account holder name is required")
        vpa = (req.upi_id or "").strip().lower()
        if not re.match(r"^[a-zA-Z0-9.\-_]{2,256}@[a-zA-Z]{2,64}$", vpa):
            raise HTTPException(status_code=400, detail="Invalid UPI ID format (e.g. name@okaxis)")
        await ensure_no_duplicate_payout(db, owner_id, upi_id=vpa)
        store.upi_id = vpa
        store.bank_account_info = json.dumps({
            "account_holder_name": holder,
            "upi_id": vpa,
            "cooldown_until": cooldown_until.isoformat(),
            "updated_at": now_utc.isoformat(),
        })
        owner_user.payout_account_verified = False
        await upsert_partner_payout_account(
            db,
            user_id=owner_id,
            role="vendor",
            method="upi",
            account_holder_name=holder,
            shop_name=store.shop_name,
            upi_id=vpa,
        )
    else:
        holder, acct, ifsc = validate_and_normalize_bank(
            req.account_holder_name,
            req.account_number,
            req.ifsc_code,
        )
        await ensure_no_duplicate_payout(db, owner_id, account_number=acct, ifsc_code=ifsc)
        ifsc_meta = await lookup_ifsc_directory(ifsc)

        store.bank_account_info = json.dumps({
            "account_holder_name": holder,
            "account_number": acct,
            "ifsc_code": ifsc,
            "bank_name": ifsc_meta.get("bank"),
            "branch_name": ifsc_meta.get("branch"),
            "cooldown_until": cooldown_until.isoformat(),
            "updated_at": now_utc.isoformat()
        })
        store.upi_id = None
        owner_user.payout_account_verified = False
        await upsert_partner_payout_account(
            db,
            user_id=owner_id,
            role="vendor",
            method="bank",
            account_holder_name=holder,
            shop_name=store.shop_name,
            account_number=acct,
            ifsc_code=ifsc,
            bank_name=ifsc_meta.get("bank"),
            branch_name=ifsc_meta.get("branch"),
        )
    await db.commit()
    return {
        "success": True,
        "payout_method": method,
        "verification_status": "PENDING_VERIFICATION",
        "message": "Details Saved. Pending Verification. 48-hour security cooldown active before payouts resume.",
        "cooldown_hours": 48,
        "cooldown_until": cooldown_until.isoformat()
    }
