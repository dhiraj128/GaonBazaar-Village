import base64
import json
from datetime import datetime, timezone
from typing import List, Optional

from fastapi import APIRouter, Depends, File, HTTPException, Query, Request, UploadFile, status
from sqlalchemy import or_
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.future import select
from sqlalchemy.orm import selectinload

from app.core.config import settings
from app.core.security import get_current_user_payload, get_optional_user_payload
from app.services.play_reviewer import is_reviewer_payload, is_reviewer_store_id, is_reviewer_user_id
from app.db.session import get_db
from app.models.base import Category, GlobalCatalogItem, PayoutAccount, Store, StoreProduct, User
from app.schemas.store import (
    AddProductToStoreRequest,
    CategoryResponse,
    GlobalCatalogResponse,
    ProductStockUpdate,
    StoreProductResponse,
    StoreRegistrationRequest,
    StoreResponse,
    StoreStatusUpdate,
    VendorImageUploadJsonRequest,
)
from app.services.aadhaar_secure_qr import evaluate_user_onboarding_kyc
from app.services.catalog_service import (
    is_legacy_bad_image_url,
    score_catalog_match,
    serialize_category,
    serialize_global_catalog_item,
    serialize_store_product,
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

router = APIRouter(tags=["Stores & Products"])


def _serialize_store_response(
    st: Store,
    *,
    payout_rec: Optional[PayoutAccount] = None,
    owner_user: Optional[User] = None,
    distance_km: Optional[float] = None,
    is_serviceable: Optional[bool] = True,
    is_featured_override: Optional[bool] = None,
) -> StoreResponse:
    payout_verified = bool(getattr(owner_user, "payout_account_verified", False)) if owner_user else False
    p_sum = summarize_partner_payout(
        payout_rec,
        st.upi_id,
        getattr(st, "bank_account_info", None),
        payout_account_verified=payout_verified,
    )
    owner_active = bool(owner_user.is_active) if owner_user is not None else True
    kyc_info = evaluate_user_onboarding_kyc(owner_user)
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
        block=st.block,
        district=st.district,
        state=getattr(st, "state", None) or "Bihar",
        pin_code=getattr(st, "pin_code", None),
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
        fssai_license=getattr(st, "fssai_license", None),
        gst_number=getattr(st, "gst_number", None),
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
            existing.state = (req.state or "").strip() or existing.state or "Bihar"
            existing.pin_code = (req.pin_code or "").strip() or existing.pin_code
            existing.onboarding_submitted = True
            if req.fssai_license is not None:
                existing.fssai_license = req.fssai_license.strip() or None
            if req.gst_number is not None:
                existing.gst_number = req.gst_number.strip() or None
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
            store_obj = existing
        else:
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
                state=(req.state or "").strip() or "Bihar",
                pin_code=(req.pin_code or "").strip() or None,
                is_online=False,
                is_approved=False, # Requires Admin approval
                onboarding_submitted=True,
                is_featured=False,
                rating=5.0,
                banner_url=req.banner_url or "https://images.unsplash.com/photo-1542838132-92c53300491e?w=500",
                commission_rate=0.0,
                fssai_license=(req.fssai_license or "").strip() or None,
                gst_number=(req.gst_number or "").strip() or None,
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
    state: Optional[str] = "Bihar"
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
        st.state = req.state.strip() or "Bihar"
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
    effective_radius_km = min(
        float(radius_km) if radius_km is not None else settings.MAX_DELIVERY_RADIUS_KM,
        settings.MAX_DELIVERY_RADIUS_KM,
    )
    result = await db.execute(
        select(Store).options(selectinload(Store.owner)).where(Store.is_approved == True)
    )
    all_stores = result.scalars().all()
    
    nearby = []
    if has_valid_coordinates(latitude, longitude):
        for store in all_stores:
            if is_rev != is_reviewer_store_id(store.id):
                continue
            if store.owner is not None and not store.owner.is_active:
                continue
            if not store.is_online or not has_valid_coordinates(store.latitude, store.longitude):
                continue
            is_serv, dist = is_within_service_radius(store.latitude, store.longitude, latitude, longitude)
            if dist <= effective_radius_km:
                nearby.append((store, dist, is_serv and dist <= settings.MAX_DELIVERY_RADIUS_KM))
            
    # Sort by distance
    nearby.sort(key=lambda x: x[1])
    
    return [
        _serialize_store_response(
            st,
            owner_user=st.owner,
            distance_km=dist,
            is_serviceable=is_serv,
            is_featured_override=(idx < 2),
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
    await db.commit()
    return {"message": f"Store is now {'online' if st.is_online else 'offline'}", "is_online": st.is_online}

@router.get("/stores/{store_id}", response_model=StoreResponse)
async def get_store_details(
    store_id: str,
    payload: Optional[dict] = Depends(get_optional_user_payload),
    db: AsyncSession = Depends(get_db)
):
    result = await db.execute(select(Store).options(selectinload(Store.owner)).where(Store.id == store_id))
    st = result.scalars().first()
    if not st or is_reviewer_payload(payload) != is_reviewer_store_id(st.id):
        raise HTTPException(status_code=404, detail="Store not found")
    return _serialize_store_response(st, owner_user=st.owner)

@router.get("/categories", response_model=List[CategoryResponse])
async def get_public_categories(
    include_inactive: bool = False,
    db: AsyncSession = Depends(get_db)
):
    stmt = select(Category)
    if not include_inactive:
        stmt = stmt.where(Category.is_active == True)
    stmt = stmt.order_by(Category.sort_order.asc(), Category.name_en.asc())
    res = await db.execute(stmt)
    return [CategoryResponse(**serialize_category(c)) for c in res.scalars().all()]


@router.get("/stores/{store_id}/products", response_model=List[StoreProductResponse])
async def get_store_products(
    store_id: str,
    category: Optional[str] = None,
    subcategory: Optional[str] = None,
    payload: Optional[dict] = Depends(get_optional_user_payload),
    db: AsyncSession = Depends(get_db)
):
    if is_reviewer_payload(payload) != is_reviewer_store_id(store_id):
        raise HTTPException(status_code=404, detail="Store not found")
    query = (
        select(StoreProduct)
        .options(selectinload(StoreProduct.global_item))
        .where(
            StoreProduct.store_id == store_id,
            StoreProduct.in_stock == True,
            or_(StoreProduct.approval_status == "APPROVED", StoreProduct.approval_status.is_(None)),
        )
    )
    if category and category.lower() != "all":
        query = query.where(StoreProduct.category.ilike(category.strip()))
    if subcategory and subcategory.strip():
        query = query.where(StoreProduct.subcategory.ilike(f"%{subcategory.strip()}%"))

    result = await db.execute(query)
    products = result.scalars().all()
    return [StoreProductResponse(**serialize_store_product(p)) for p in products]


@router.get("/vendor/products", response_model=List[StoreProductResponse])
async def get_vendor_own_products(
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    if is_reviewer_payload(payload) and payload.get("role") != "vendor":
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Reviewer token is restricted to another application.")
    user_id = payload.get("sub")
    res = await db.execute(select(Store).where(Store.owner_id == user_id))
    store = res.scalars().first()
    if not store:
        return []
    pres = await db.execute(
        select(StoreProduct)
        .options(selectinload(StoreProduct.global_item))
        .where(StoreProduct.store_id == store.id)
    )
    products = pres.scalars().all()
    return [StoreProductResponse(**serialize_store_product(p)) for p in products]


@router.get("/catalog/global", response_model=List[GlobalCatalogResponse])
async def get_global_catalog(
    query: Optional[str] = Query(None, description="Search English, Hindi, Hinglish, brand, category or SKU/barcode"),
    category: Optional[str] = Query(None, description="Optional category filter"),
    include_inactive: bool = False,
    db: AsyncSession = Depends(get_db)
):
    stmt = select(GlobalCatalogItem)
    if not include_inactive:
        stmt = stmt.where(or_(GlobalCatalogItem.is_active == True, GlobalCatalogItem.is_active.is_(None)))
    if category and category.strip() and category.strip().lower() != "all":
        stmt = stmt.where(GlobalCatalogItem.category.ilike(category.strip()))

    result = await db.execute(stmt)
    items = result.scalars().all()

    if query and query.strip():
        scored = []
        for item in items:
            sc = score_catalog_match(item, query)
            if sc > 0:
                scored.append((sc, item.name_en.lower(), item))
        scored.sort(key=lambda pair: (-pair[0], pair[1]))
        items = [pair[2] for pair in scored]

    return [GlobalCatalogResponse(**serialize_global_catalog_item(i)) for i in items]


@router.post("/vendor/products/upload-image")
async def upload_vendor_product_image(
    request: Request,
    file: Optional[UploadFile] = File(None),
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    user_id = payload.get("sub")
    res = await db.execute(select(Store).where(Store.owner_id == user_id))
    store = res.scalars().first()
    if not store:
        raise HTTPException(status_code=403, detail="Only registered vendors can upload product images")

    raw_bytes: bytes = b""
    filename_hint = "product.jpg"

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
        else:
            raise HTTPException(status_code=400, detail="Provide multipart 'file' or JSON 'content_base64'")

    try:
        image_url, image_source = await validate_and_store_product_image(
            raw_bytes=raw_bytes,
            folder=f"vendor_{store.id}",
            filename_hint=filename_hint,
        )
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc

    return {
        "image_url": image_url,
        "image_source": image_source,
        "image_status": "PENDING_REVIEW",
    }


@router.post("/vendor/products", response_model=StoreProductResponse)
async def add_vendor_product(
    data: AddProductToStoreRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    user_id = payload.get("sub")
    res = await db.execute(select(Store).where(Store.owner_id == user_id))
    store = res.scalars().first()
    if not store:
        raise HTTPException(status_code=403, detail="Only verified vendors can add products")

    image_url = (data.image_url or "").strip()
    if image_url.upper() in ("MISSING", "NONE", "NULL"):
        image_url = ""
    name_en = (data.custom_name_en or data.name_en or "").strip() or None
    name_hi = (data.custom_name_hi or data.name_hi or "").strip() or None
    category = (data.category or "Grocery").strip()
    subcategory = (data.subcategory or "").strip() or None
    brand = (data.brand or "").strip() or None
    variant = (data.variant or "").strip() or None
    sku_barcode = (data.sku_barcode or "").strip() or None

    matched_global = None
    if data.global_product_id:
        gres = await db.execute(select(GlobalCatalogItem).where(GlobalCatalogItem.id == data.global_product_id))
        matched_global = gres.scalars().first()
    elif sku_barcode:
        sres = await db.execute(select(GlobalCatalogItem).where(GlobalCatalogItem.sku_barcode == sku_barcode))
        matched_global = sres.scalars().first()

    if matched_global:
        # Preserve vendor's chosen unit/variant/price while auto-populating canonical verified fields
        if not name_en:
            name_en = matched_global.name_en
        if not name_hi:
            name_hi = matched_global.name_hi
        if not subcategory:
            subcategory = matched_global.subcategory
        if not brand:
            brand = matched_global.brand
        if not variant:
            variant = matched_global.variant or data.unit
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
            raise HTTPException(status_code=400, detail="Product name in English or Hindi is required")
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

    vendor_price = data.vendor_price if data.vendor_price is not None else data.price
    if vendor_price is None or vendor_price <= 0:
        raise HTTPException(status_code=400, detail="Vendor selling price must be greater than 0")

    try:
        pricing = compute_item_pricing(vendor_price=vendor_price, mrp=data.mrp)
    except ValueError as e:
        raise HTTPException(status_code=400, detail=str(e))

    product = StoreProduct(
        store_id=store.id,
        global_product_id=matched_global.id if matched_global else data.global_product_id,
        custom_name_en=name_en,
        custom_name_hi=name_hi,
        category=category,
        subcategory=subcategory,
        brand=brand,
        variant=variant or data.unit,
        sku_barcode=sku_barcode,
        unit=data.unit,
        price=pricing["customer_price"],
        mrp=pricing["mrp"],
        vendor_price=pricing["vendor_price"],
        customer_price=pricing["customer_price"],
        item_margin=pricing["item_margin"],
        image_url=image_url,
        stock_quantity=data.stock_quantity,
        in_stock=data.in_stock,
        approval_status=approval_status,
        submitted_by_vendor_id=None if is_master_linked else store.id,
        image_status=image_status,
        image_source=image_source,
        is_master_linked=is_master_linked,
    )
    db.add(product)
    await db.commit()
    await db.refresh(product)

    return StoreProductResponse(**serialize_store_product(product))

@router.patch("/stores/products/{product_id}/stock")
async def update_product_stock(
    product_id: str,
    data: ProductStockUpdate,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    owner_id = payload.get("sub")
    res = await db.execute(select(Store).where(Store.owner_id == owner_id))
    st = res.scalars().first()
    if not st:
        raise HTTPException(status_code=404, detail="Store not found")
    pres = await db.execute(select(StoreProduct).where(StoreProduct.id == product_id, StoreProduct.store_id == st.id))
    p = pres.scalars().first()
    if not p:
        raise HTTPException(status_code=404, detail="Product not found in this store")
    if data.in_stock is not None:
        p.in_stock = data.in_stock
    if data.stock_quantity is not None:
        p.stock_quantity = data.stock_quantity
    if data.vendor_price is not None or data.price is not None or data.mrp is not None:
        new_v_price = data.vendor_price if data.vendor_price is not None else (data.price if data.price is not None else (p.vendor_price or p.price))
        new_mrp = data.mrp if data.mrp is not None else p.mrp
        try:
            pricing = compute_item_pricing(vendor_price=new_v_price, mrp=new_mrp)
        except ValueError as e:
            raise HTTPException(status_code=400, detail=str(e))
        p.vendor_price = pricing["vendor_price"]
        p.customer_price = pricing["customer_price"]
        p.item_margin = pricing["item_margin"]
        p.price = pricing["customer_price"]
        p.mrp = pricing["mrp"]
    await db.commit()
    return {
        "message": "Product updated successfully",
        "product_id": p.id,
        "in_stock": p.in_stock,
        "stock_quantity": p.stock_quantity,
        "price": p.price,
        "customer_price": p.customer_price or p.price,
        "vendor_price": p.vendor_price,
        "item_margin": p.item_margin,
        "mrp": p.mrp
    }

from pydantic import BaseModel

class StoreUpdateBankRequest(BaseModel):
    account_holder_name: str
    account_number: str
    ifsc_code: str
    otp: str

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

    if not owner_user:
        raise HTTPException(status_code=404, detail="Owner user not found")

    now_utc = datetime.now(timezone.utc)
    clean_phone = normalize_indian_phone(owner_user.phone)
    await verify_active_phone_otp_challenge(db=db, clean_phone=clean_phone, otp=req.otp.strip())

    holder, acct, ifsc = validate_and_normalize_bank(
        req.account_holder_name,
        req.account_number,
        req.ifsc_code,
    )
    await ensure_no_duplicate_payout(db, owner_id, account_number=acct, ifsc_code=ifsc)
    ifsc_meta = await lookup_ifsc_directory(ifsc)

    cooldown_until = now_utc + timedelta(hours=48)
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
        "verification_status": "PENDING_VERIFICATION",
        "message": "Details Saved. Pending Verification. 48-hour security cooldown active before payouts resume.",
        "cooldown_hours": 48,
        "cooldown_until": cooldown_until.isoformat()
    }
