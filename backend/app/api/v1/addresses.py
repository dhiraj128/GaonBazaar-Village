from typing import List
from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.future import select
from app.db.session import get_db
from app.models.base import Address, Store
from app.schemas.address import (
    AddressCreate, AddressUpdate, AddressResponse, ServiceabilityCheckRequest, ServiceabilityCheckResponse
)
from app.core.security import get_current_user_payload
from app.services.geo_service import is_within_service_radius, get_nearest_pilot_locality
from app.core.config import settings

router = APIRouter(prefix="/addresses", tags=["Addresses & Geolocation"])

@router.get("/pilot-localities")
async def list_pilot_localities():
    """Returns the list of officially configured pilot localities in Minapur block."""
    from app.services.geo_service import PILOT_LOCALITIES
    return {
        "localities": PILOT_LOCALITIES,
        "block": "Minapur",
        "district": "Muzaffarpur",
        "max_radius_km": settings.MAX_DELIVERY_RADIUS_KM,
    }

@router.get("", response_model=List[AddressResponse])
async def list_addresses(
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    user_id = payload.get("sub")
    result = await db.execute(select(Address).where(Address.user_id == user_id))
    addresses = result.scalars().all()
    return [
        AddressResponse(
            id=a.id,
            user_id=a.user_id,
            title=a.title,
            recipient_name=a.recipient_name,
            phone=a.phone,
            latitude=a.latitude,
            longitude=a.longitude,
            village=a.village,
            landmark=a.landmark,
            block=a.block,
            district=a.district,
            state=a.state,
            is_default=a.is_default
        )
        for a in addresses
    ]

@router.post("", response_model=AddressResponse, status_code=status.HTTP_201_CREATED)
async def create_address(
    data: AddressCreate,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    user_id = payload.get("sub")
    
    # If default, unset previous defaults
    if data.is_default:
        result = await db.execute(select(Address).where(Address.user_id == user_id))
        for existing in result.scalars().all():
            existing.is_default = False
            
    # Duplicate check: if user already has an address with identical title, village and landmark, update it
    dup_res = await db.execute(
        select(Address).where(
            Address.user_id == user_id,
            Address.village == data.village,
            Address.landmark == data.landmark,
            Address.title == data.title
        )
    )
    existing_dup = dup_res.scalars().first()
    if existing_dup:
        existing_dup.recipient_name = data.recipient_name
        existing_dup.phone = data.phone
        if data.latitude is not None:
            existing_dup.latitude = data.latitude
        if data.longitude is not None:
            existing_dup.longitude = data.longitude
        if data.block:
            existing_dup.block = data.block
        if data.district:
            existing_dup.district = data.district
        if data.state:
            existing_dup.state = data.state
        if data.is_default:
            existing_dup.is_default = True
        await db.commit()
        await db.refresh(existing_dup)
        address = existing_dup
    else:
        address = Address(
            user_id=user_id,
            title=data.title,
            recipient_name=data.recipient_name,
            phone=data.phone,
            latitude=data.latitude,
            longitude=data.longitude,
            village=data.village,
            landmark=data.landmark,
            block=data.block,
            district=data.district,
            state=data.state,
            is_default=data.is_default
        )
        db.add(address)
        await db.commit()
        await db.refresh(address)
    
    return AddressResponse(
        id=address.id,
        user_id=address.user_id,
        title=address.title,
        recipient_name=address.recipient_name,
        phone=address.phone,
        latitude=address.latitude,
        longitude=address.longitude,
        village=address.village,
        landmark=address.landmark,
        block=address.block,
        district=address.district,
        state=address.state,
        is_default=address.is_default
    )

@router.put("/{address_id}", response_model=AddressResponse)
async def update_address(
    address_id: str,
    data: AddressUpdate,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    user_id = payload.get("sub")
    result = await db.execute(
        select(Address).where(Address.id == address_id, Address.user_id == user_id)
    )
    address = result.scalars().first()
    if not address:
        raise HTTPException(status_code=404, detail="Address not found")

    if data.is_default:
        all_res = await db.execute(select(Address).where(Address.user_id == user_id))
        for existing in all_res.scalars().all():
            existing.is_default = False

    for field, val in data.model_dump(exclude_unset=True).items():
        setattr(address, field, val)

    await db.commit()
    await db.refresh(address)

    return AddressResponse(
        id=address.id,
        user_id=address.user_id,
        title=address.title,
        recipient_name=address.recipient_name,
        phone=address.phone,
        latitude=address.latitude,
        longitude=address.longitude,
        village=address.village,
        landmark=address.landmark,
        block=address.block,
        district=address.district,
        state=address.state,
        is_default=address.is_default
    )

@router.patch("/{address_id}/default", response_model=AddressResponse)
async def set_default_address(
    address_id: str,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    user_id = payload.get("sub")
    all_res = await db.execute(select(Address).where(Address.user_id == user_id))
    all_addrs = all_res.scalars().all()
    target = None
    for a in all_addrs:
        if a.id == address_id:
            a.is_default = True
            target = a
        else:
            a.is_default = False

    if not target:
        raise HTTPException(status_code=404, detail="Address not found")

    await db.commit()
    await db.refresh(target)

    return AddressResponse(
        id=target.id,
        user_id=target.user_id,
        title=target.title,
        recipient_name=target.recipient_name,
        phone=target.phone,
        latitude=target.latitude,
        longitude=target.longitude,
        village=target.village,
        landmark=target.landmark,
        block=target.block,
        district=target.district,
        state=target.state,
        is_default=target.is_default
    )

@router.delete("/{address_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_address(
    address_id: str,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    user_id = payload.get("sub")
    result = await db.execute(
        select(Address).where(Address.id == address_id, Address.user_id == user_id)
    )
    address = result.scalars().first()
    if not address:
        raise HTTPException(status_code=404, detail="Address not found")
        
    await db.delete(address)
    await db.commit()
    return None

@router.post("/serviceability/check", response_model=ServiceabilityCheckResponse)
async def check_serviceability(
    data: ServiceabilityCheckRequest,
    db: AsyncSession = Depends(get_db)
):
    """
    Strictly checks serviceability from approved online vendor/store coordinates
    within MAX_DELIVERY_RADIUS_KM (8.0 km). Never rejects based on any fixed hub center.
    """
    max_km = float(settings.MAX_DELIVERY_RADIUS_KM)

    if data.store_id:
        res = await db.execute(select(Store).where(Store.id == data.store_id))
        st = res.scalars().first()
        if not st or not st.is_approved:
            return ServiceabilityCheckResponse(
                is_serviceable=False,
                distance_km=0.0,
                max_allowed_km=max_km,
                estimated_delivery_minutes=0,
                nearby_store_count=0,
                nearest_store_name=None,
                village_hint=None,
                message="No stores currently delivering to this location",
            )
        is_serv, dist_km = is_within_service_radius(st.latitude, st.longitude, data.latitude, data.longitude)
        est_mins = int(20 + (dist_km * 4))
        available_now = bool(is_serv and st.is_online)
        if available_now:
            msg = f"Delivery available from {st.shop_name} ({dist_km} km away, ~{est_mins} mins)"
        elif is_serv and not st.is_online:
            msg = f"{st.shop_name} is {dist_km} km away but currently closed."
        else:
            msg = f"No stores currently delivering to this location (nearest store is {dist_km} km away)."
        return ServiceabilityCheckResponse(
            is_serviceable=available_now,
            distance_km=dist_km,
            max_allowed_km=max_km,
            estimated_delivery_minutes=est_mins,
            nearby_store_count=1 if available_now else 0,
            nearest_store_name=st.shop_name,
            village_hint=st.village,
            message=msg,
        )

    res = await db.execute(select(Store).where(Store.is_approved == True))
    approved_stores = res.scalars().all()

    online_distances = []
    approved_distances = []
    for st in approved_stores:
        if st.latitude is None or st.longitude is None:
            continue
        is_serv, dist_km = is_within_service_radius(st.latitude, st.longitude, data.latitude, data.longitude)
        approved_distances.append((st, dist_km, is_serv))
        if st.is_online:
            online_distances.append((st, dist_km, is_serv))

    online_in_radius = sorted(
        [(st, d) for st, d, ok in online_distances if ok],
        key=lambda item: item[1],
    )
    approved_in_radius = sorted(
        [(st, d) for st, d, ok in approved_distances if ok],
        key=lambda item: item[1],
    )

    if online_in_radius:
        nearest_st, nearest_dist = online_in_radius[0]
        est_mins = int(20 + (nearest_dist * 4))
        count = len(online_in_radius)
        msg = (
            f"{count} store{'s' if count != 1 else ''} delivering within {max_km:g} km "
            f"(nearest: {nearest_st.shop_name}, {nearest_dist} km)"
        )
        return ServiceabilityCheckResponse(
            is_serviceable=True,
            distance_km=nearest_dist,
            max_allowed_km=max_km,
            estimated_delivery_minutes=est_mins,
            nearby_store_count=count,
            nearest_store_name=nearest_st.shop_name,
            village_hint=nearest_st.village,
            message=msg,
        )

    if approved_in_radius:
        nearest_st, nearest_dist = approved_in_radius[0]
        est_mins = int(20 + (nearest_dist * 4))
        return ServiceabilityCheckResponse(
            is_serviceable=False,
            distance_km=nearest_dist,
            max_allowed_km=max_km,
            estimated_delivery_minutes=est_mins,
            nearby_store_count=0,
            nearest_store_name=nearest_st.shop_name,
            village_hint=nearest_st.village,
            message=f"No stores currently delivering to this location ({nearest_st.shop_name} is {nearest_dist} km away but currently closed).",
        )

    if approved_distances:
        nearest_st, nearest_dist, _ = min(approved_distances, key=lambda item: item[1])
        est_mins = int(20 + (nearest_dist * 4))
        return ServiceabilityCheckResponse(
            is_serviceable=False,
            distance_km=nearest_dist,
            max_allowed_km=max_km,
            estimated_delivery_minutes=est_mins,
            nearby_store_count=0,
            nearest_store_name=nearest_st.shop_name,
            village_hint=nearest_st.village,
            message="No stores currently delivering to this location",
        )

    return ServiceabilityCheckResponse(
        is_serviceable=False,
        distance_km=999.0,
        max_allowed_km=max_km,
        estimated_delivery_minutes=0,
        nearby_store_count=0,
        nearest_store_name=None,
        village_hint=None,
        message="No stores currently delivering to this location",
    )
