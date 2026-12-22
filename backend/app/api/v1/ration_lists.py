from typing import List, Optional
from datetime import datetime, timezone
from fastapi import APIRouter, Depends, HTTPException, status, Query
from sqlalchemy import func, or_
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.future import select
from sqlalchemy.orm import selectinload

from app.db.session import get_db
from app.models.base import MonthlyRationList, MonthlyRationItem, GlobalCatalogItem, Store, StoreProduct
from app.schemas.ration_list import (
    MonthlyRationListCreate,
    MonthlyRationListUpdate,
    MonthlyRationListResponse,
    MonthlyRationItemCreate,
    MonthlyRationItemResponse,
    RationValidateCartResponse,
    RationValidateCartItem
)
from app.core.security import get_current_user_payload
from app.services.play_reviewer import is_reviewer_payload, is_reviewer_store_id
from app.services.pilot_isolation import can_viewer_access_cohort, is_pilot_payload, is_pilot_record

router = APIRouter(prefix="/ration-lists", tags=["Monthly Ration Lists"])

DEFAULT_RATION_ITEMS = [
    {"product_id": "cat_atta", "name_en": "Chakki Atta", "name_hi": "चक्की आटा", "unit": "5 kg", "quantity": 1, "notes": "Monthly staple flour"},
    {"product_id": "cat_rice", "name_en": "Sonam Rice", "name_hi": "सोनम चावल", "unit": "5 kg", "quantity": 1, "notes": "Clean polished rice"},
    {"product_id": "cat_toor_dal", "name_en": "Toor / Arhar Dal", "name_hi": "अरहर दाल", "unit": "2 kg", "quantity": 1, "notes": "Yellow split pulse"},
    {"product_id": "cat_mustard_oil", "name_en": "Kachhi Ghani Mustard Oil", "name_hi": "कच्ची घानी सरसों तेल", "unit": "1 L", "quantity": 2, "notes": "Pure edible cooking oil"},
    {"product_id": "cat_sugar", "name_en": "Cheeni (Sugar)", "name_hi": "सफेद चीनी", "unit": "2 kg", "quantity": 1, "notes": "Clean white cane sugar"},
    {"product_id": "cat_salt", "name_en": "Tata Salt", "name_hi": "टाटा नमक", "unit": "1 kg", "quantity": 1, "notes": "Daily iodized salt"}
]

@router.get("", response_model=List[MonthlyRationListResponse])
async def list_user_ration_lists(
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Retrieves all monthly ration lists for the authenticated customer.
    If none exist yet, automatically provisions the default village ration starter list.
    """
    user_id = payload.get("sub")
    query = (
        select(MonthlyRationList)
        .options(selectinload(MonthlyRationList.items))
        .where(MonthlyRationList.user_id == user_id, MonthlyRationList.is_active == True)
        .order_by(MonthlyRationList.created_at.desc())
    )
    result = await db.execute(query)
    lists = result.scalars().all()

    if not lists:
        # Auto-seed default ration list for first-time user
        now = datetime.now(timezone.utc)
        default_list = MonthlyRationList(
            user_id=user_id,
            name="My Monthly Ration",
            is_active=True,
            created_at=now,
            updated_at=now
        )
        db.add(default_list)
        await db.flush()

        for itm in DEFAULT_RATION_ITEMS:
            r_item = MonthlyRationItem(
                list_id=default_list.id,
                product_id=itm["product_id"],
                product_name_en=itm["name_en"],
                product_name_hi=itm["name_hi"],
                unit=itm["unit"],
                quantity=itm["quantity"],
                notes=itm["notes"],
                created_at=now
            )
            db.add(r_item)

        await db.commit()
        # Re-query with loaded items
        result = await db.execute(query)
        lists = result.scalars().all()

    return [
        MonthlyRationListResponse(
            id=lst.id,
            user_id=lst.user_id,
            name=lst.name,
            is_active=lst.is_active,
            created_at=lst.created_at,
            updated_at=lst.updated_at,
            items=[
                MonthlyRationItemResponse(
                    id=it.id,
                    list_id=it.list_id,
                    product_id=it.product_id,
                    product_name_en=it.product_name_en,
                    product_name_hi=it.product_name_hi,
                    unit=it.unit,
                    quantity=it.quantity,
                    notes=it.notes,
                    created_at=it.created_at
                )
                for it in lst.items
            ]
        )
        for lst in lists
    ]

def _deduplicate_ration_items(items: List[MonthlyRationItemCreate]) -> List[MonthlyRationItemCreate]:
    merged: dict[tuple, MonthlyRationItemCreate] = {}
    for it in items:
        key_id = (it.product_id or "").strip().lower()
        key_name = (it.product_name_en or "").strip().lower()
        key_unit = (it.unit or "").strip().lower()
        key = (key_id or key_name, key_unit)
        if key in merged:
            merged[key].quantity += max(1, int(it.quantity or 1))
            if it.notes and not merged[key].notes:
                merged[key].notes = it.notes
        else:
            copy_item = it.model_copy()
            copy_item.quantity = max(1, int(copy_item.quantity or 1))
            if not copy_item.product_name_en:
                copy_item.product_name_en = "Grocery Item"
            merged[key] = copy_item
    return list(merged.values())


@router.post("", response_model=MonthlyRationListResponse, status_code=status.HTTP_201_CREATED)
async def create_ration_list(
    data: MonthlyRationListCreate,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    user_id = payload.get("sub")
    now = datetime.now(timezone.utc)
    clean_name = (data.name or "My Monthly Ration").strip()

    # Reuse/avoid exact duplicate list name for the same customer if created twice rapidly
    existing_res = await db.execute(
        select(MonthlyRationList)
        .options(selectinload(MonthlyRationList.items))
        .where(MonthlyRationList.user_id == user_id)
    )
    existing_same = next(
        (lst for lst in existing_res.scalars().all() if (lst.name or "").strip().lower() == clean_name.lower()),
        None,
    )

    items_to_add = _deduplicate_ration_items(
        data.items if (data.items is not None and len(data.items) > 0) else [
            MonthlyRationItemCreate(**itm) for itm in DEFAULT_RATION_ITEMS
        ]
    )

    if existing_same is not None:
        existing_same.updated_at = now
        if data.items is not None and len(data.items) > 0:
            existing_same.items.clear()
            await db.flush()
            for item in items_to_add:
                existing_same.items.append(
                    MonthlyRationItem(
                        list_id=existing_same.id,
                        product_id=item.product_id,
                        product_name_en=item.product_name_en,
                        product_name_hi=item.product_name_hi,
                        unit=item.unit,
                        quantity=item.quantity,
                        notes=item.notes,
                        created_at=now,
                    )
                )
        await db.commit()
        new_list = existing_same
    else:
        new_list = MonthlyRationList(
            user_id=user_id,
            name=clean_name,
            is_active=True,
            created_at=now,
            updated_at=now
        )
        db.add(new_list)
        await db.flush()

        for item in items_to_add:
            r_item = MonthlyRationItem(
                list_id=new_list.id,
                product_id=item.product_id,
                product_name_en=item.product_name_en,
                product_name_hi=item.product_name_hi,
                unit=item.unit,
                quantity=item.quantity,
                notes=item.notes,
                created_at=now
            )
            db.add(r_item)

        await db.commit()

    # Load with items
    query = (
        select(MonthlyRationList)
        .options(selectinload(MonthlyRationList.items))
        .where(MonthlyRationList.id == new_list.id)
    )
    res = await db.execute(query)
    loaded = res.scalars().first()

    return MonthlyRationListResponse(
        id=loaded.id,
        user_id=loaded.user_id,
        name=loaded.name,
        is_active=loaded.is_active,
        created_at=loaded.created_at,
        updated_at=loaded.updated_at,
        items=[
            MonthlyRationItemResponse(
                id=it.id,
                list_id=it.list_id,
                product_id=it.product_id,
                product_name_en=it.product_name_en,
                product_name_hi=it.product_name_hi,
                unit=it.unit,
                quantity=it.quantity,
                notes=it.notes,
                created_at=it.created_at
            )
            for it in loaded.items
        ]
    )

@router.get("/{list_id}", response_model=MonthlyRationListResponse)
async def get_ration_list(
    list_id: str,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    user_id = payload.get("sub")
    query = (
        select(MonthlyRationList)
        .options(selectinload(MonthlyRationList.items))
        .where(MonthlyRationList.id == list_id, MonthlyRationList.user_id == user_id)
    )
    res = await db.execute(query)
    lst = res.scalars().first()
    if not lst:
        raise HTTPException(status_code=404, detail="Monthly ration list not found")

    return MonthlyRationListResponse(
        id=lst.id,
        user_id=lst.user_id,
        name=lst.name,
        is_active=lst.is_active,
        created_at=lst.created_at,
        updated_at=lst.updated_at,
        items=[
            MonthlyRationItemResponse(
                id=it.id,
                list_id=it.list_id,
                product_id=it.product_id,
                product_name_en=it.product_name_en,
                product_name_hi=it.product_name_hi,
                unit=it.unit,
                quantity=it.quantity,
                notes=it.notes,
                created_at=it.created_at
            )
            for it in lst.items
        ]
    )

@router.put("/{list_id}", response_model=MonthlyRationListResponse)
async def update_ration_list(
    list_id: str,
    data: MonthlyRationListUpdate,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    user_id = payload.get("sub")
    query = (
        select(MonthlyRationList)
        .options(selectinload(MonthlyRationList.items))
        .where(MonthlyRationList.id == list_id, MonthlyRationList.user_id == user_id)
    )
    res = await db.execute(query)
    lst = res.scalars().first()
    if not lst:
        raise HTTPException(status_code=404, detail="Monthly ration list not found")

    now = datetime.now(timezone.utc)
    if data.name:
        lst.name = data.name
    lst.updated_at = now

    if data.items is not None:
        lst.items.clear()
        await db.flush()

        for item in _deduplicate_ration_items(data.items):
            r_item = MonthlyRationItem(
                list_id=lst.id,
                product_id=item.product_id,
                product_name_en=item.product_name_en,
                product_name_hi=item.product_name_hi,
                unit=item.unit,
                quantity=item.quantity,
                notes=item.notes,
                created_at=now
            )
            lst.items.append(r_item)

    await db.commit()

    # Reload
    res = await db.execute(query)
    loaded = res.scalars().first()

    return MonthlyRationListResponse(
        id=loaded.id,
        user_id=loaded.user_id,
        name=loaded.name,
        is_active=loaded.is_active,
        created_at=loaded.created_at,
        updated_at=loaded.updated_at,
        items=[
            MonthlyRationItemResponse(
                id=it.id,
                list_id=it.list_id,
                product_id=it.product_id,
                product_name_en=it.product_name_en,
                product_name_hi=it.product_name_hi,
                unit=it.unit,
                quantity=it.quantity,
                notes=it.notes,
                created_at=it.created_at
            )
            for it in loaded.items
        ]
    )

@router.delete("/{list_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_ration_list(
    list_id: str,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    user_id = payload.get("sub")
    query = select(MonthlyRationList).where(MonthlyRationList.id == list_id, MonthlyRationList.user_id == user_id)
    res = await db.execute(query)
    lst = res.scalars().first()
    if not lst:
        raise HTTPException(status_code=404, detail="Monthly ration list not found")

    await db.delete(lst)
    await db.commit()
    return None

@router.post("/{list_id}/validate-cart", response_model=RationValidateCartResponse)
async def validate_ration_list_for_cart(
    list_id: str,
    store_id: Optional[str] = Query(None),
    latitude: Optional[float] = Query(None),
    longitude: Optional[float] = Query(None),
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    """
    Validates items in a monthly ration list against online approved stores within 8.0 km.
    Checks actual store inventory, live customer prices, stock flags, and marks unstocked items UNAVAILABLE.
    """
    from app.models.base import Address
    from app.services.geo_service import is_within_service_radius, resolve_store_delivery_radius_km

    viewer_rev = is_reviewer_payload(payload)
    viewer_pilot = is_pilot_payload(payload)
    user_id = payload.get("sub")
    query = (
        select(MonthlyRationList)
        .options(selectinload(MonthlyRationList.items))
        .where(MonthlyRationList.id == list_id, MonthlyRationList.user_id == user_id)
    )
    res = await db.execute(query)
    lst = res.scalars().first()
    if not lst:
        raise HTTPException(status_code=404, detail="Monthly ration list not found")

    if latitude is None or longitude is None:
        addr_res = await db.execute(
            select(Address)
            .where(Address.user_id == user_id, Address.is_deleted == False)
            .order_by(Address.is_default.desc(), Address.created_at.desc())
        )
        def_addr = addr_res.scalars().first()
        if def_addr:
            latitude = def_addr.latitude
            longitude = def_addr.longitude

    target_store = None
    candidate_stores = []
    if store_id:
        st_res = await db.execute(select(Store).where(Store.id == store_id, Store.is_approved == True, Store.is_online == True))
        cand = st_res.scalars().first()
        if cand and can_viewer_access_cohort(
            viewer_is_rev=viewer_rev,
            viewer_is_pilot=viewer_pilot,
            target_is_rev=is_reviewer_store_id(cand.id),
            target_is_pilot=is_pilot_record(cand),
        ):
            r_lim = resolve_store_delivery_radius_km(cand)
            if latitude is None or longitude is None or is_within_service_radius(cand.latitude, cand.longitude, latitude, longitude, max_radius_km=r_lim)[0]:
                target_store = cand
                candidate_stores = [cand]
    else:
        st_res = await db.execute(select(Store).where(Store.is_approved == True, Store.is_online == True))
        all_approved = [
            s for s in st_res.scalars().all()
            if can_viewer_access_cohort(
                viewer_is_rev=viewer_rev,
                viewer_is_pilot=viewer_pilot,
                target_is_rev=is_reviewer_store_id(s.id),
                target_is_pilot=is_pilot_record(s),
            )
        ]
        if latitude is not None and longitude is not None:
            ranked = []
            for s in all_approved:
                if s.latitude is None or s.longitude is None:
                    continue
                ok, dist = is_within_service_radius(
                    s.latitude, s.longitude, latitude, longitude, max_radius_km=resolve_store_delivery_radius_km(s)
                )
                if ok:
                    ranked.append((dist, s))
            ranked.sort(key=lambda pair: pair[0])
            candidate_stores = [s for _, s in ranked]
        else:
            candidate_stores = list(all_approved)

    # Load global catalog for display name lookups only (NEVER fake availability)
    gc_res = await db.execute(select(GlobalCatalogItem))
    catalog_map = {item.id: item for item in gc_res.scalars().all()}

    store_products = {}
    if candidate_stores:
        cand_ids = [s.id for s in candidate_stores]
        all_sp_res = await db.execute(
            select(StoreProduct).where(
                StoreProduct.store_id.in_(cand_ids),
                or_(func.lower(StoreProduct.approval_status) == "approved", StoreProduct.approval_status.is_(None)),
            )
        )
        all_sps = all_sp_res.scalars().all()
        if not target_store:
            best_score = (-1, -999999)
            for idx, cand in enumerate(candidate_stores):
                cand_sps = [sp for sp in all_sps if sp.store_id == cand.id and sp.in_stock and (sp.stock_quantity is None or sp.stock_quantity > 0)]
                hits = 0
                for item in lst.items:
                    pname = (item.product_name_en or "").lower()
                    for sp in cand_sps:
                        g_name = sp.custom_name_en or (catalog_map[sp.global_product_id].name_en if sp.global_product_id in catalog_map else "")
                        if (item.product_id and (sp.id == item.product_id or sp.global_product_id == item.product_id)) or (pname and pname in g_name.lower()):
                            hits += 1
                            break
                score = (hits, -idx)
                if score > best_score:
                    best_score = score
                    target_store = cand
        if target_store:
            for sp in [s for s in all_sps if s.store_id == target_store.id]:
                store_products[sp.id] = sp
                if sp.global_product_id:
                    store_products[sp.global_product_id] = sp
                p_name = sp.custom_name_en or (catalog_map[sp.global_product_id].name_en if sp.global_product_id in catalog_map else "")
                if p_name:
                    store_products[p_name.lower()] = sp

    validated_items = []
    total_amount = 0.0
    all_available = bool(target_store)

    for item in lst.items:
        # Match by store product id, global product id, or exact/substring name within target store
        sp = None
        if item.product_id and item.product_id in store_products:
            sp = store_products[item.product_id]
        elif (item.product_name_en or "").strip().lower() in store_products:
            sp = store_products[(item.product_name_en or "").strip().lower()]
        else:
            pname_l = (item.product_name_en or "").strip().lower()
            for key, cand_sp in store_products.items():
                if pname_l and isinstance(key, str) and (pname_l in key or key in pname_l):
                    sp = cand_sp
                    break

        cat_item = catalog_map.get(item.product_id)

        if sp:
            price = float(sp.customer_price if getattr(sp, "customer_price", None) is not None else sp.price)
            is_in_stock = bool(sp.in_stock and (sp.stock_quantity is None or sp.stock_quantity >= item.quantity))
            status_str = "IN_STOCK" if is_in_stock else "OUT_OF_STOCK"
            if is_in_stock:
                total_amount += price * item.quantity
            else:
                all_available = False
        else:
            # Never fake availability for items not stocked at a serviceable store within 8 km
            price = 0.0
            is_in_stock = False
            status_str = "UNAVAILABLE"
            all_available = False

        resolved_img = ""
        if sp and (sp.image_url or "").strip():
            resolved_img = sp.image_url.strip()
        elif cat_item and (cat_item.image_url or "").strip():
            resolved_img = cat_item.image_url.strip()

        validated_items.append(
            RationValidateCartItem(
                product_id=item.product_id or (sp.id if sp else None),
                global_product_id=sp.global_product_id if sp else item.product_id,
                product_name_en=item.product_name_en,
                product_name_hi=item.product_name_hi,
                unit=item.unit,
                quantity=item.quantity,
                available=is_in_stock,
                current_price=price,
                stock_status=status_str,
                price_changed=False,
                image_url=resolved_img or None,
            )
        )

    return RationValidateCartResponse(
        list_id=lst.id,
        list_name=lst.name,
        store_id=target_store.id if target_store else None,
        store_name=target_store.shop_name if target_store else None,
        store_latitude=target_store.latitude if target_store else None,
        store_longitude=target_store.longitude if target_store else None,
        total_estimated_amount=round(total_amount, 2),
        items=validated_items,
        all_available=all_available
    )
