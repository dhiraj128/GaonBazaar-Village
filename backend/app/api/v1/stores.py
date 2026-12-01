from typing import List, Optional
from fastapi import APIRouter, Depends, HTTPException, Query
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy import or_
from sqlalchemy.future import select
from sqlalchemy.orm import selectinload
from app.db.session import get_db
from datetime import datetime, timezone
import json
from app.models.base import Store, StoreProduct, GlobalCatalogItem, User, PayoutAccount
from app.schemas.store import (
    StoreResponse, StoreProductResponse, GlobalCatalogResponse, AddProductToStoreRequest, StoreRegistrationRequest,
    StoreStatusUpdate, ProductStockUpdate
)
from app.services.geo_service import calculate_haversine_distance, is_within_service_radius
from app.services.pricing_service import compute_item_pricing
from app.core.security import get_current_user_payload

router = APIRouter(tags=["Stores & Products"])

@router.post("/stores/onboard", response_model=StoreResponse)
async def onboard_store(
    req: StoreRegistrationRequest,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    owner_id = payload.get("sub")
    
    clean_upi = None
    if req.upi_id and req.upi_id.strip() not in ['', 'vendor@upi', 'NOT_CONFIGURED'] and not req.upi_id.startswith('A/C:'):
        clean_upi = req.upi_id.strip()

    bank_info_str = None
    if req.account_number and req.account_number.strip():
        bank_info_str = json.dumps({
            "account_holder_name": req.account_holder_name or req.owner_name,
            "account_number": req.account_number.strip(),
            "ifsc_code": (req.ifsc_code or "").strip().upper()
        })

    # Check if store already exists for user
    res = await db.execute(select(Store).where(Store.owner_id == owner_id))
    existing = res.scalars().first()
    store_obj = existing

    if existing:
        existing.shop_name = req.shop_name
        existing.owner_name = req.owner_name
        existing.category = req.category
        existing.latitude = req.latitude
        existing.longitude = req.longitude
        existing.village = req.village
        existing.landmark = req.landmark
        existing.block = req.block
        existing.district = req.district
        if req.banner_url:
            existing.banner_url = req.banner_url
        if clean_upi is not None or req.upi_id is not None:
            existing.upi_id = clean_upi
        if bank_info_str:
            existing.bank_account_info = bank_info_str
        await db.commit()
        await db.refresh(existing)
    else:
        new_store = Store(
            owner_id=owner_id,
            shop_name=req.shop_name,
            owner_name=req.owner_name,
            category=req.category,
            latitude=req.latitude,
            longitude=req.longitude,
            village=req.village,
            landmark=req.landmark,
            block=req.block,
            district=req.district,
            is_online=True,
            is_approved=False, # Requires Admin approval
            is_featured=False,
            rating=5.0,
            banner_url=req.banner_url or "https://images.unsplash.com/photo-1542838132-92c53300491e?w=500",
            commission_rate=0.0,
            upi_id=clean_upi,
            bank_account_info=bank_info_str
        )
        db.add(new_store)
        await db.commit()
        await db.refresh(new_store)
        store_obj = new_store

    # Persist clean PayoutAccount record
    now_utc = datetime.now(timezone.utc)
    pa_res = await db.execute(select(PayoutAccount).where(PayoutAccount.user_id == owner_id))
    pa = pa_res.scalars().first()
    if req.account_number and req.account_number.strip():
        if not pa:
            pa = PayoutAccount(
                user_id=owner_id,
                role="vendor",
                is_active=True,
                created_at=now_utc
            )
            db.add(pa)
        pa.role = "vendor"
        pa.shop_name = req.shop_name
        pa.account_holder_name = req.account_holder_name or req.owner_name
        pa.payout_method = "bank"
        pa.account_number = req.account_number.strip()
        pa.ifsc_code = (req.ifsc_code or "").strip().upper()
        pa.upi_id = clean_upi
        pa.verification_status = "PENDING_VERIFICATION"
        pa.updated_at = now_utc
        await db.commit()
    elif clean_upi:
        if not pa:
            pa = PayoutAccount(
                user_id=owner_id,
                role="vendor",
                is_active=True,
                created_at=now_utc
            )
            db.add(pa)
        pa.role = "vendor"
        pa.shop_name = req.shop_name
        pa.account_holder_name = req.owner_name
        pa.payout_method = "upi"
        pa.upi_id = clean_upi
        pa.verification_status = "PENDING_VERIFICATION"
        pa.updated_at = now_utc
        await db.commit()

    return StoreResponse(
        id=store_obj.id,
        owner_id=store_obj.owner_id,
        shop_name=store_obj.shop_name,
        owner_name=store_obj.owner_name,
        category=store_obj.category,
        latitude=store_obj.latitude,
        longitude=store_obj.longitude,
        village=store_obj.village,
        landmark=store_obj.landmark,
        block=store_obj.block,
        district=store_obj.district,
        is_online=store_obj.is_online,
        is_approved=store_obj.is_approved,
        is_featured=store_obj.is_featured,
        rating=store_obj.rating,
        banner_url=store_obj.banner_url
    )


@router.get("/stores/nearby", response_model=List[StoreResponse])
async def get_nearby_stores(
    latitude: float = Query(...),
    longitude: float = Query(...),
    radius_km: float = Query(9.0),
    db: AsyncSession = Depends(get_db)
):
    result = await db.execute(select(Store).where(Store.is_approved == True))
    all_stores = result.scalars().all()
    
    nearby = []
    for store in all_stores:
        is_serv, dist = is_within_service_radius(store.latitude, store.longitude, latitude, longitude)
        if dist <= radius_km:
            nearby.append((store, dist, is_serv and dist <= 9.0))
            
    # Sort by distance
    nearby.sort(key=lambda x: x[1])
    
    # Return formatted list (ensuring top stores have featured flags appropriately set)
    stores_out = []
    for idx, (st, dist, is_serv) in enumerate(nearby):
        stores_out.append(StoreResponse(
            id=st.id,
            owner_id=st.owner_id,
            shop_name=st.shop_name,
            owner_name=st.owner_name,
            category=st.category,
            latitude=st.latitude,
            longitude=st.longitude,
            village=st.village,
            landmark=st.landmark,
            block=st.block,
            district=st.district,
            is_online=st.is_online,
            is_approved=st.is_approved,
            is_featured=(idx < 2), # Exactly two featured nearby stores
            rating=st.rating,
            banner_url=st.banner_url,
            distance_km=dist,
            is_serviceable=is_serv
        ))
    return stores_out

@router.get("/stores/me", response_model=StoreResponse)
async def get_my_store(
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    owner_id = payload.get("sub")
    res = await db.execute(select(Store).where(Store.owner_id == owner_id))
    st = res.scalars().first()
    if not st:
        raise HTTPException(status_code=404, detail="Store not found for this vendor")
    return StoreResponse(
        id=st.id,
        owner_id=st.owner_id,
        shop_name=st.shop_name,
        owner_name=st.owner_name,
        category=st.category,
        latitude=st.latitude,
        longitude=st.longitude,
        village=st.village,
        landmark=st.landmark,
        block=st.block,
        district=st.district,
        is_online=st.is_online,
        is_approved=st.is_approved,
        is_featured=st.is_featured,
        rating=st.rating,
        banner_url=st.banner_url
    )

@router.patch("/stores/status")
async def update_store_status(
    data: StoreStatusUpdate,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    owner_id = payload.get("sub")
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
async def get_store_details(store_id: str, db: AsyncSession = Depends(get_db)):
    result = await db.execute(select(Store).where(Store.id == store_id))
    st = result.scalars().first()
    if not st:
        raise HTTPException(status_code=404, detail="Store not found")
        
    return StoreResponse(
        id=st.id,
        owner_id=st.owner_id,
        shop_name=st.shop_name,
        owner_name=st.owner_name,
        category=st.category,
        latitude=st.latitude,
        longitude=st.longitude,
        village=st.village,
        landmark=st.landmark,
        block=st.block,
        district=st.district,
        is_online=st.is_online,
        is_approved=st.is_approved,
        is_featured=st.is_featured,
        rating=st.rating,
        banner_url=st.banner_url
    )

@router.get("/stores/{store_id}/products", response_model=List[StoreProductResponse])
async def get_store_products(
    store_id: str,
    category: Optional[str] = None,
    db: AsyncSession = Depends(get_db)
):
    query = select(StoreProduct).options(selectinload(StoreProduct.global_item)).where(StoreProduct.store_id == store_id, StoreProduct.in_stock == True)
    if category:
        query = query.where(StoreProduct.category == category)
        
    result = await db.execute(query)
    products = result.scalars().all()
    
    output = []
    for p in products:
        name_en = p.custom_name_en or (p.global_item.name_en if p.global_item else "Product")
        name_hi = p.custom_name_hi or (p.global_item.name_hi if p.global_item else "उत्पाद")
        output.append(StoreProductResponse(
            id=p.id,
            store_id=p.store_id,
            global_product_id=p.global_product_id,
            name_en=name_en,
            name_hi=name_hi,
            category=p.category,
            unit=p.unit,
            price=p.customer_price or p.price,
            mrp=p.mrp,
            vendor_price=p.vendor_price or p.price,
            customer_price=p.customer_price or p.price,
            item_margin=p.item_margin or 0.0,
            image_url=p.image_url,
            in_stock=p.in_stock,
            stock_quantity=p.stock_quantity
        ))
    return output

@router.get("/catalog/global", response_model=List[GlobalCatalogResponse])
async def get_global_catalog(
    query: Optional[str] = Query(None, description="Optional search query for dynamic FMCG catalog filtering"),
    db: AsyncSession = Depends(get_db)
):
    stmt = select(GlobalCatalogItem)
    if query and query.strip():
        q_term = f"%{query.strip()}%"
        stmt = stmt.where(
            or_(
                GlobalCatalogItem.name_en.ilike(q_term),
                GlobalCatalogItem.name_hi.ilike(q_term),
                GlobalCatalogItem.category.ilike(q_term),
                GlobalCatalogItem.tags.ilike(q_term),
                GlobalCatalogItem.id.ilike(q_term)
            )
        )
    result = await db.execute(stmt)
    items = result.scalars().all()
    return [
        GlobalCatalogResponse(
            id=i.id,
            name_en=i.name_en,
            name_hi=i.name_hi,
            category=i.category,
            default_unit=i.default_unit,
            suggested_mrp=i.suggested_mrp,
            image_url=i.image_url,
            tags=i.tags
        )
        for i in items
    ]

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
        
    image_url = data.image_url
    name_en = data.custom_name_en
    name_hi = data.custom_name_hi
    
    if data.global_product_id:
        gres = await db.execute(select(GlobalCatalogItem).where(GlobalCatalogItem.id == data.global_product_id))
        gitem = gres.scalars().first()
        if gitem:
            if not image_url:
                image_url = gitem.image_url
            if not name_en:
                name_en = gitem.name_en
            if not name_hi:
                name_hi = gitem.name_hi
                
    vendor_price = data.vendor_price if data.vendor_price is not None else data.price
    if vendor_price is None or vendor_price <= 0:
        raise HTTPException(status_code=400, detail="Vendor selling price must be greater than 0")

    try:
        pricing = compute_item_pricing(vendor_price=vendor_price, mrp=data.mrp)
    except ValueError as e:
        raise HTTPException(status_code=400, detail=str(e))

    product = StoreProduct(
        store_id=store.id,
        global_product_id=data.global_product_id,
        custom_name_en=name_en,
        custom_name_hi=name_hi,
        category=data.category,
        unit=data.unit,
        price=pricing["customer_price"],
        mrp=pricing["mrp"],
        vendor_price=pricing["vendor_price"],
        customer_price=pricing["customer_price"],
        item_margin=pricing["item_margin"],
        image_url=image_url or "https://images.unsplash.com/photo-1542838132-92c53300491e?w=400",
        stock_quantity=data.stock_quantity,
        in_stock=data.in_stock
    )
    db.add(product)
    await db.commit()
    await db.refresh(product)
    
    return StoreProductResponse(
        id=product.id,
        store_id=product.store_id,
        global_product_id=product.global_product_id,
        name_en=name_en or "Product",
        name_hi=name_hi or "उत्पाद",
        category=product.category,
        unit=product.unit,
        price=product.price,
        mrp=product.mrp,
        vendor_price=product.vendor_price,
        customer_price=product.customer_price,
        item_margin=product.item_margin,
        image_url=product.image_url,
        in_stock=product.in_stock,
        stock_quantity=product.stock_quantity
    )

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
    res = await db.execute(select(Store).where(Store.owner_id == owner_id))
    store = res.scalars().first()
    if not store:
        raise HTTPException(status_code=404, detail="Store not found")

    from app.core.config import settings
    from app.models.base import OtpChallenge
    from app.api.v1.auth import verify_otp_hash
    from datetime import datetime, timezone, timedelta

    otp_clean = req.otp.strip()
    is_test_non_prod = bool(settings.TESTING and getattr(settings, "ENVIRONMENT", "").lower() != "production")
    user_res = await db.execute(select(User).where(User.id == owner_id))
    owner_user = user_res.scalars().first()
    if not owner_user:
        raise HTTPException(status_code=404, detail="Owner user not found")

    now_utc = datetime.now(timezone.utc)
    ch_res = await db.execute(
        select(OtpChallenge)
        .where(OtpChallenge.phone == owner_user.phone, OtpChallenge.is_used == False)
        .order_by(OtpChallenge.created_at.desc())
        .limit(1)
    )
    challenge = ch_res.scalars().first()
    otp_valid = False
    if challenge:
        exp = challenge.expires_at
        if exp and exp.tzinfo is None:
            exp = exp.replace(tzinfo=timezone.utc)
        if exp and exp >= now_utc and verify_otp_hash(otp_clean, challenge.otp_hash):
            challenge.is_used = True
            challenge.used = True
            challenge.verified = True
            otp_valid = True
    elif is_test_non_prod and otp_clean == "123456":
        otp_valid = True

    if not otp_valid:
        raise HTTPException(status_code=400, detail="Invalid or expired security OTP. Request a fresh OTP first.")

    acct = req.account_number.strip()
    ifsc = req.ifsc_code.strip().upper()
    if len(acct) < 9 or len(acct) > 18 or not acct.isdigit():
        raise HTTPException(status_code=400, detail="Invalid bank account number")
    if len(ifsc) != 11 or not ifsc[:4].isalpha():
        raise HTTPException(status_code=400, detail="Invalid IFSC code")

    cooldown_until = now_utc + timedelta(hours=48)
    store.bank_account_info = json.dumps({
        "account_holder_name": req.account_holder_name.strip(),
        "account_number": acct,
        "ifsc_code": ifsc,
        "cooldown_until": cooldown_until.isoformat(),
        "updated_at": datetime.now(timezone.utc).isoformat()
    })
    await db.commit()
    return {
        "success": True,
        "message": "Bank details updated. 48-hour security cooldown active before payouts resume.",
        "cooldown_hours": 48,
        "cooldown_until": cooldown_until.isoformat()
    }
