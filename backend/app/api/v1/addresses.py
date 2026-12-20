import logging
from datetime import datetime, timezone
from typing import List, Optional
from fastapi import APIRouter, Depends, HTTPException, Query, status
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.future import select
from app.db.session import get_db
from sqlalchemy import or_
from app.models.base import Address, Store, VillageDirectory
from app.schemas.address import (
    AddressCreate, AddressUpdate, AddressResponse, ServiceabilityCheckRequest, ServiceabilityCheckResponse
)
from app.core.security import get_current_user_payload, get_optional_user_payload
from app.services.play_reviewer import is_reviewer_payload, is_reviewer_store_id
from app.services.pilot_isolation import can_viewer_access_cohort, is_pilot_payload, is_pilot_record
from app.services.geo_service import (
    build_location_labels,
    calculate_road_route_distance,
    has_valid_coordinates,
    is_within_service_radius,
    resolve_store_delivery_radius_km,
    search_places,
    reverse_geocode_location,
    fetch_nearby_references,
    lookup_indian_pincode,
    get_geo_diagnostics,
    probe_geo_providers,
)
from app.services.pricing_service import ACTIVE_PRICING_POLICY
from app.core.config import settings

router = APIRouter(prefix="/addresses", tags=["Addresses & Geolocation"])
logger = logging.getLogger(__name__)


def _serialize_address(a: Address) -> AddressResponse:
    labels = build_location_labels({
        "village": a.village,
        "tola": a.tola,
        "block": a.block,
        "district": a.district,
        "landmark": a.landmark,
        "pin_code": a.pin_code,
    })
    return AddressResponse(
        id=a.id,
        user_id=a.user_id,
        title=a.title or "Home",
        recipient_name=a.recipient_name,
        phone=a.phone,
        latitude=a.latitude,
        longitude=a.longitude,
        village=a.village,
        tola=a.tola,
        house_number=a.house_number,
        street=a.street,
        panchayat=a.panchayat,
        post_office=a.post_office,
        landmark=a.landmark,
        block=a.block or "",
        district=a.district or "",
        state=a.state or "",
        pin_code=a.pin_code,
        is_default=bool(a.is_default),
        short_label=labels["short_label"],
        headline=labels["headline"],
        subline=labels["subline"],
    )


@router.get("/pilot-localities")
async def list_pilot_localities(db: AsyncSession = Depends(get_db)):
    """Location suggestions now come from live place search & reverse geocoding (/addresses/search, /addresses/reverse-geocode); never return hardcoded or inaccurate pilot villages."""
    return {
        "localities": [],
        "default_delivery_radius_km": float(getattr(settings, "DEFAULT_DELIVERY_RADIUS_KM", settings.MAX_DELIVERY_RADIUS_KM)),
        "max_radius_km": settings.MAX_DELIVERY_RADIUS_KM,
    }


@router.get("/delivery-config")
async def get_public_delivery_config():
    """Live server-driven delivery coverage & fee policy across all Android and Web apps."""
    return {
        "default_delivery_radius_km": float(getattr(settings, "DEFAULT_DELIVERY_RADIUS_KM", settings.MAX_DELIVERY_RADIUS_KM)),
        "max_delivery_radius_km": float(settings.MAX_DELIVERY_RADIUS_KM),
        "max_configurable_radius_km": float(getattr(settings, "MAX_CONFIGURABLE_DELIVERY_RADIUS_KM", 50.0)),
        "platform_fee": float(ACTIVE_PRICING_POLICY.get("platform_fee", settings.PLATFORM_FEE)),
        "cod_fee": float(ACTIVE_PRICING_POLICY.get("cod_fee", 10.0)),
        "cancel_window_seconds": int(settings.CUSTOMER_CANCEL_WINDOW_SECONDS),
        "tiers": ACTIVE_PRICING_POLICY.get("tiers", []),
    }


@router.get("/search")
async def search_address_places(
    q: str = Query(..., min_length=2, max_length=150),
    lat: Optional[float] = Query(None),
    lng: Optional[float] = Query(None),
    db: AsyncSession = Depends(get_db),
):
    """Search real Indian towns, villages, wards, landmarks, and PIN codes."""
    dir_matches = []
    cleaned = q.strip()
    if len(cleaned) >= 2:
        try:
            like_q = f"%{cleaned}%"
            stmt = (
                select(VillageDirectory)
                .where(
                    or_(
                        VillageDirectory.name.ilike(like_q),
                        VillageDirectory.aliases.ilike(like_q),
                        VillageDirectory.pincode == cleaned,
                    ),
                    VillageDirectory.lat.isnot(None),
                    VillageDirectory.lng.isnot(None),
                )
                .limit(10)
            )
            rows = (await db.execute(stmt)).scalars().all()
            for r in rows:
                if has_valid_coordinates(r.lat, r.lng):
                    parts = [p for p in [r.name, r.block, r.district, r.state, r.pincode] if p]
                    dir_matches.append({
                        "display_name": ", ".join(parts),
                        "formatted_address": ", ".join(parts),
                        "latitude": float(r.lat),
                        "longitude": float(r.lng),
                        "village": r.name or "",
                        "tola": "",
                        "panchayat": "",
                        "post_office": "",
                        "block": r.block or "",
                        "district": r.district or "",
                        "state": r.state or "",
                        "pin_code": r.pincode or "",
                        "street": "",
                        "landmark": "",
                        "source": "village_directory",
                    })
        except Exception:
            # Table may not exist yet before migration is run; degrade gracefully to live geocoders.
            dir_matches = []
    return await search_places(cleaned, lat=lat, lng=lng, directory_matches=dir_matches)


@router.get("/reverse-geocode")
async def reverse_geocode_coordinates(
    lat: float = Query(...),
    lng: float = Query(...),
):
    """Reverse geocode map coordinates into village, tola, block, district, state, nearby places, and verified PIN code."""
    return await reverse_geocode_location(lat, lng)


@router.get("/nearby")
async def get_nearby_landmarks_and_villages(
    lat: float = Query(...),
    lng: float = Query(...),
    village: str = Query(""),
    block: str = Query(""),
    district: str = Query(""),
):
    """Returns genuinely nearby verified landmarks and up to 2 neighboring villages sorted by proximity."""
    return await fetch_nearby_references(
        lat,
        lng,
        current_village=village,
        current_block=block,
        current_district=district,
    )


@router.get("/postal-pincode/{pin_code}")
async def get_postal_pincode_details(pin_code: str):
    """Returns India Post offices, block, district, and state for a 6-digit Indian PIN code."""
    return await lookup_indian_pincode(pin_code)


@router.get("/geo-status")
async def get_geo_provider_status(probe: bool = Query(False)):
    """Returns sanitized, non-secret status for Places API (New) and Geocoding providers."""
    if probe:
        return await probe_geo_providers()
    return get_geo_diagnostics()


@router.get("", response_model=List[AddressResponse])
async def list_addresses(
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    user_id = payload.get("sub")
    result = await db.execute(
        select(Address).where(Address.user_id == user_id, Address.is_deleted == False)
        .order_by(Address.is_default.desc(), Address.created_at.desc())
    )
    return [_serialize_address(a) for a in result.scalars().all()]


@router.post("", response_model=AddressResponse, status_code=status.HTTP_201_CREATED)
async def create_address(
    data: AddressCreate,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    user_id = payload.get("sub")

    if data.is_default:
        result = await db.execute(
            select(Address).where(Address.user_id == user_id, Address.is_deleted == False)
        )
        for existing in result.scalars().all():
            existing.is_default = False

    dup_res = await db.execute(
        select(Address).where(
            Address.user_id == user_id,
            Address.is_deleted == False,
            Address.village == data.village,
            Address.tola == data.tola,
            Address.house_number == data.house_number,
            Address.landmark == data.landmark,
            Address.title == data.title,
        )
    )
    existing_dup = dup_res.scalars().first()
    if existing_dup:
        existing_dup.recipient_name = data.recipient_name
        existing_dup.phone = data.phone
        existing_dup.latitude = data.latitude
        existing_dup.longitude = data.longitude
        for attr in ("tola", "house_number", "street", "panchayat", "post_office", "pin_code", "block", "district", "state"):
            val = getattr(data, attr)
            if val is not None:
                setattr(existing_dup, attr, val)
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
            tola=data.tola,
            house_number=data.house_number,
            street=data.street,
            panchayat=data.panchayat,
            post_office=data.post_office,
            landmark=data.landmark,
            block=data.block,
            district=data.district,
            state=data.state,
            pin_code=data.pin_code,
            is_default=data.is_default,
        )
        db.add(address)
        await db.commit()
        await db.refresh(address)

    return _serialize_address(address)


@router.put("/{address_id}", response_model=AddressResponse)
async def update_address(
    address_id: str,
    data: AddressUpdate,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    user_id = payload.get("sub")
    result = await db.execute(
        select(Address).where(
            Address.id == address_id,
            Address.user_id == user_id,
            Address.is_deleted == False,
        )
    )
    address = result.scalars().first()
    if not address:
        raise HTTPException(status_code=404, detail="Address not found")

    if data.is_default:
        all_res = await db.execute(
            select(Address).where(Address.user_id == user_id, Address.is_deleted == False)
        )
        for existing in all_res.scalars().all():
            existing.is_default = False

    for field, val in data.model_dump(exclude_unset=True).items():
        setattr(address, field, val)

    await db.commit()
    await db.refresh(address)

    return _serialize_address(address)


@router.patch("/{address_id}/default", response_model=AddressResponse)
async def set_default_address(
    address_id: str,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    user_id = payload.get("sub")
    all_res = await db.execute(
        select(Address).where(Address.user_id == user_id, Address.is_deleted == False)
    )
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

    return _serialize_address(target)

@router.delete("/{address_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_address(
    address_id: str,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """Soft-delete a saved address so historical/active order snapshots stay immutable."""
    user_id = payload.get("sub")
    try:
        result = await db.execute(
            select(Address).where(
                Address.id == address_id,
                Address.user_id == user_id,
                Address.is_deleted == False,
            )
        )
        address = result.scalars().first()
        if not address:
            raise HTTPException(status_code=404, detail="Address not found")

        was_default = bool(address.is_default)
        address.is_deleted = True
        address.is_default = False
        address.deleted_at = datetime.now(timezone.utc)
        await db.flush()

        # If the user deleted their default address while others remain, promote the newest active address.
        if was_default:
            rem_res = await db.execute(
                select(Address)
                .where(
                    Address.user_id == user_id,
                    Address.is_deleted == False,
                    Address.id != address_id,
                )
                .order_by(Address.created_at.desc())
            )
            replacement = rem_res.scalars().first()
            if replacement is not None:
                replacement.is_default = True

        await db.commit()
        return None
    except HTTPException:
        raise
    except Exception as exc:
        await db.rollback()
        logger.exception("Failed to soft-delete address %s for user %s", address_id, user_id)
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to delete address: {exc.__class__.__name__}",
        )

@router.post("/serviceability/check", response_model=ServiceabilityCheckResponse)
async def check_serviceability(
    data: ServiceabilityCheckRequest,
    payload: Optional[dict] = Depends(get_optional_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Strictly checks serviceability from approved online vendor/store coordinates
    using each store's configured delivery radius (default 8.0 km) and actual available
    road-route distance when available (with deterministic Haversine fallback).
    Never rejects based on any fixed hub center and enforces pilot/sandbox cohort isolation.
    """
    max_km = float(settings.MAX_DELIVERY_RADIUS_KM)
    viewer_is_rev = is_reviewer_payload(payload)
    viewer_is_pilot = is_pilot_payload(payload)

    if data.store_id:
        res = await db.execute(select(Store).where(Store.id == data.store_id))
        st = res.scalars().first()
        if (
            not st
            or not st.is_approved
            or not can_viewer_access_cohort(
                viewer_is_rev=viewer_is_rev,
                viewer_is_pilot=viewer_is_pilot,
                target_is_rev=is_reviewer_store_id(st.id),
                target_is_pilot=is_pilot_record(st),
            )
        ):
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
        store_max_km = resolve_store_delivery_radius_km(st, fallback_km=max_km)
        if has_valid_coordinates(st.latitude, st.longitude) and has_valid_coordinates(data.latitude, data.longitude):
            is_serv, dist_km = is_within_service_radius(
                st.latitude, st.longitude, data.latitude, data.longitude, max_radius_km=store_max_km
            )
        else:
            dist_km = 0.0
            is_serv = False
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
            max_allowed_km=store_max_km,
            estimated_delivery_minutes=est_mins,
            nearby_store_count=1 if available_now else 0,
            nearest_store_name=st.shop_name,
            village_hint=st.village,
            message=msg,
        )

    res = await db.execute(select(Store).where(Store.is_approved == True))
    approved_stores = [
        s for s in res.scalars().all()
        if can_viewer_access_cohort(
            viewer_is_rev=viewer_is_rev,
            viewer_is_pilot=viewer_is_pilot,
            target_is_rev=is_reviewer_store_id(s.id),
            target_is_pilot=is_pilot_record(s),
        )
    ]

    online_distances = []
    approved_distances = []
    for st in approved_stores:
        if not has_valid_coordinates(st.latitude, st.longitude):
            continue
        store_max_km = resolve_store_delivery_radius_km(st, fallback_km=max_km)
        is_serv, dist_km = is_within_service_radius(
            st.latitude, st.longitude, data.latitude, data.longitude, max_radius_km=store_max_km
        )
        approved_distances.append((st, dist_km, is_serv, store_max_km))
        if st.is_online:
            online_distances.append((st, dist_km, is_serv, store_max_km))

    online_in_radius = sorted(
        [(st, d, r_lim) for st, d, ok, r_lim in online_distances if ok],
        key=lambda item: item[1],
    )
    approved_in_radius = sorted(
        [(st, d, r_lim) for st, d, ok, r_lim in approved_distances if ok],
        key=lambda item: item[1],
    )

    # Consistently rank and validate stores inside the Haversine service radius without flaky route-timeout rejections
    validated_online = sorted(online_in_radius, key=lambda item: item[1])

    if validated_online:
        nearest_st, nearest_dist, nearest_lim = validated_online[0]
        est_mins = int(20 + (nearest_dist * 4))
        count = len(validated_online) + max(0, len(online_in_radius) - 5)
        msg = (
            f"{count} store{'s' if count != 1 else ''} delivering within {nearest_lim:g} km "
            f"(nearest: {nearest_st.shop_name}, {nearest_dist} km)"
        )
        return ServiceabilityCheckResponse(
            is_serviceable=True,
            distance_km=nearest_dist,
            max_allowed_km=nearest_lim,
            estimated_delivery_minutes=est_mins,
            nearby_store_count=count,
            nearest_store_name=nearest_st.shop_name,
            village_hint=nearest_st.village,
            message=msg,
        )

    if approved_in_radius:
        nearest_st, nearest_dist, nearest_lim = approved_in_radius[0]
        est_mins = int(20 + (nearest_dist * 4))
        return ServiceabilityCheckResponse(
            is_serviceable=False,
            distance_km=nearest_dist,
            max_allowed_km=nearest_lim,
            estimated_delivery_minutes=est_mins,
            nearby_store_count=0,
            nearest_store_name=nearest_st.shop_name,
            village_hint=nearest_st.village,
            message=f"No stores currently delivering to this location ({nearest_st.shop_name} is {nearest_dist} km away but currently closed).",
        )

    if approved_distances:
        nearest_st, nearest_dist, _, nearest_lim = min(approved_distances, key=lambda item: item[1])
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
