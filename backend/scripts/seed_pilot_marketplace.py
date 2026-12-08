"""
Idempotent, location-agnostic Pilot Marketplace Seeder (181 realistic items across 21 categories & 62 subcategories).
All created/updated pilot accounts, stores, runners, addresses, and products carry `is_pilot=True`,
`pilot_tag=<PILOT_V1>`, and `PILOT_` primary IDs so they remain 100% isolated from public production data.

Usage examples:
  python -m scripts.seed_pilot_marketplace --cluster-lat 25.5941 --cluster-lng 85.1376 --village "Kankarbagh" --block "Patna Sadar" --district "Patna" --state "Bihar" --pincode "800020"
  python -m scripts.seed_pilot_marketplace --cluster-lat 26.2050 --cluster-lng 85.3500 --village "Pilot Nagar" --district "Sample District" --state "Bihar" --pincode "843128"
"""
from __future__ import annotations

import argparse
import asyncio
import json
import math
import os
import sys
from pathlib import Path
from typing import Any, Dict, List, Optional, Set, Tuple

from sqlalchemy import func, text
from sqlalchemy.future import select
from sqlalchemy.ext.asyncio import AsyncSession, create_async_engine
from sqlalchemy.orm import sessionmaker

BACKEND_ROOT = Path(__file__).resolve().parents[1]
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))

from app.core.config import settings  # noqa: E402
from app.models.base import (  # noqa: E402
    Address,
    Base,
    PayoutAccount,
    Runner,
    Store,
    StoreProduct,
    User,
)
from app.services.catalog_service import DEFAULT_CATEGORIES, ensure_categories_and_catalog_seeded  # noqa: E402
from app.services.pricing_service import compute_item_pricing  # noqa: E402


async def ensure_pilot_schema_ready(engine: Any) -> None:
    """Idempotently ensure dynamic coverage and pilot isolation columns exist on standalone DB runs."""
    is_pg = "postgresql" in str(engine.url)
    col_if_not = "IF NOT EXISTS " if is_pg else ""
    stmts = [
        f"ALTER TABLE users ADD COLUMN {col_if_not}is_pilot BOOLEAN DEFAULT FALSE;",
        f"ALTER TABLE users ADD COLUMN {col_if_not}pilot_tag VARCHAR(40);",
        f"ALTER TABLE stores ADD COLUMN {col_if_not}delivery_radius_km FLOAT DEFAULT 8.0;",
        f"ALTER TABLE stores ADD COLUMN {col_if_not}is_pilot BOOLEAN DEFAULT FALSE;",
        f"ALTER TABLE stores ADD COLUMN {col_if_not}pilot_tag VARCHAR(40);",
        f"ALTER TABLE runners ADD COLUMN {col_if_not}is_pilot BOOLEAN DEFAULT FALSE;",
        f"ALTER TABLE runners ADD COLUMN {col_if_not}pilot_tag VARCHAR(40);",
        f"ALTER TABLE store_products ADD COLUMN {col_if_not}is_pilot BOOLEAN DEFAULT FALSE;",
        f"ALTER TABLE store_products ADD COLUMN {col_if_not}pilot_tag VARCHAR(40);",
        f"ALTER TABLE orders ADD COLUMN {col_if_not}is_pilot BOOLEAN DEFAULT FALSE;",
        f"ALTER TABLE orders ADD COLUMN {col_if_not}pilot_tag VARCHAR(40);",
    ]
    for s in stmts:
        try:
            async with engine.begin() as conn:
                await conn.execute(text(s))
        except Exception:
            pass

DEFAULT_SEED_JSON = BACKEND_ROOT / "data" / "pilot_catalog_seed.json"

STORE_PROFILES: Dict[str, Dict[str, Any]] = {
    "kirana_hub": {
        "store_id": "PILOT_STR_KIRANA",
        "owner_id": "PILOT_USR_V01",
        "owner_phone": "PILOT_V_01",
        "owner_name": "Ramesh Kumar Gupta (Pilot)",
        "shop_name": "Apna Pilot Kirana & Supermart",
        "category": "Grocery",
        "offset_km": (0.0, 0.8),
        "radius_km": 8.0,
        "supports_prepared_food": False,
        "default_prep_minutes": 15,
        "is_featured": True,
        "upi_id": "pilot.kirana@okicici",
    },
    "fresh_basket": {
        "store_id": "PILOT_STR_FRESH",
        "owner_id": "PILOT_USR_V02",
        "owner_phone": "PILOT_V_02",
        "owner_name": "Sunita Devi (Pilot)",
        "shop_name": "Kisan Pilot Sabzi & Dairy Kendra",
        "category": "Vegetables",
        "offset_km": (1.7, 1.7),  # ~2.40 km
        "radius_km": 8.0,
        "supports_prepared_food": False,
        "default_prep_minutes": 12,
        "is_featured": True,
        "upi_id": "pilot.fresh@okaxis",
    },
    "rasoi_kitchen": {
        "store_id": "PILOT_STR_RASOI",
        "owner_id": "PILOT_USR_V03",
        "owner_phone": "PILOT_V_03",
        "owner_name": "Manoj Kumar Tiwari (Pilot)",
        "shop_name": "Village Pilot Rasoi & Snacks",
        "category": "Food",
        "offset_km": (-2.8, 2.7),  # ~3.89 km
        "radius_km": 8.0,
        "supports_prepared_food": True,
        "default_prep_minutes": 20,
        "is_featured": True,
        "upi_id": "pilot.rasoi@okhdfc",
    },
    "vastralay_fashion": {
        "store_id": "PILOT_STR_VASTRA",
        "owner_id": "PILOT_USR_V04",
        "owner_phone": "PILOT_V_04",
        "owner_name": "Priya Sinha (Pilot)",
        "shop_name": "Naya Pilot Vastralay & Footwear",
        "category": "Fashion",
        "offset_km": (3.8, -3.8),  # ~5.37 km
        "radius_km": 10.0,
        "supports_prepared_food": False,
        "default_prep_minutes": 25,
        "is_featured": True,
        "upi_id": "pilot.vastra@oksbi",
    },
    "digi_bazaar": {
        "store_id": "PILOT_STR_DIGI",
        "owner_id": "PILOT_USR_V05",
        "owner_phone": "PILOT_V_05",
        "owner_name": "Vikram Anand (Pilot)",
        "shop_name": "Digital Pilot Mobiles & Appliances",
        "category": "Electronics",
        "offset_km": (-0.5, -7.08),  # ~7.10 km
        "radius_km": 8.0,
        "supports_prepared_food": False,
        "default_prep_minutes": 30,
        "is_featured": True,
        "upi_id": "pilot.digital@okicici",
    },
    "boundary_mart": {
        "store_id": "PILOT_STR_OUT8",
        "owner_id": "PILOT_USR_V06",
        "owner_phone": "PILOT_V_06",
        "owner_name": "Alok Verma (Pilot)",
        "shop_name": "Outer Ring Pilot Mart (10.8 km Exclusion Test)",
        "category": "Grocery",
        "offset_km": (7.64, 7.64),  # ~10.80 km -> outside 8.0 km default, testable when Admin expands radius > 11 km
        "radius_km": 8.0,
        "supports_prepared_food": False,
        "default_prep_minutes": 20,
        "is_featured": False,
        "upi_id": "pilot.outer@okaxis",
    },
}


def offset_lat_lng(lat: float, lng: float, north_km: float, east_km: float) -> Tuple[float, float]:
    """Convert planar North/East km offsets near (lat, lng) into clean WGS-84 coordinates."""
    d_lat = north_km / 111.0
    cos_lat = max(0.2, math.cos(math.radians(lat)))
    d_lng = east_km / (111.0 * cos_lat)
    return round(lat + d_lat, 6), round(lng + d_lng, 6)


def _load_seed_catalog(seed_json_path: Path = DEFAULT_SEED_JSON) -> List[Dict[str, Any]]:
    with open(seed_json_path, "r", encoding="utf-8") as f:
        payload = json.load(f)
    products = payload.get("products") if isinstance(payload, dict) else payload
    if not isinstance(products, list) or len(products) < 150:
        raise ValueError(f"Expected >= 150 products in {seed_json_path}, found {len(products) if isinstance(products, list) else 0}")
    return products


async def _upsert_pilot_user(
    session: AsyncSession,
    *,
    user_id: str,
    phone: str,
    name: str,
    role: str,
    village: str,
    pilot_tag: str,
) -> User:
    res = await session.execute(select(User).where((User.id == user_id) | (User.phone == phone)))
    user = res.scalars().first()
    if user:
        user.name = name
        user.role = role
        user.primary_village = village
        user.is_active = True
        user.is_pilot = True
        user.pilot_tag = pilot_tag
        user.kyc_status = "aadhaar_qr_verified" if role in ("vendor", "runner") else user.kyc_status
        user.payout_account_verified = role in ("vendor", "runner")
    else:
        user = User(
            id=user_id,
            phone=phone,
            name=name,
            role=role,
            preferred_language="hi",
            primary_village=village,
            kyc_status="aadhaar_qr_verified" if role in ("vendor", "runner") else "unverified",
            payout_account_verified=role in ("vendor", "runner"),
            is_pilot=True,
            pilot_tag=pilot_tag,
            is_active=True,
        )
        session.add(user)
    return user


async def seed_pilot_marketplace(
    session: AsyncSession,
    *,
    cluster_lat: float,
    cluster_lng: float,
    village: str,
    block: str,
    district: str,
    state: str,
    pin_code: str,
    pilot_tag: str = "PILOT_V1",
    seed_json_path: Path = DEFAULT_SEED_JSON,
    extra_customer_phones: Optional[List[str]] = None,
    report_path: Optional[str] = None,
) -> Dict[str, Any]:
    """
    Seed an isolated closed-testing pilot cluster around (cluster_lat, cluster_lng).
    Never deletes or alters existing non-pilot production data.
    """
    # Ensure master 21 categories & base catalog items exist non-destructively
    await ensure_categories_and_catalog_seeded(session)

    # Record non-pilot baseline count for verification
    non_pilot_stores_before = int(
        (await session.execute(select(func.count(Store.id)).where(Store.is_pilot == False))).scalar() or 0
    )

    seeded_stores: List[Dict[str, Any]] = []
    store_objs_by_role: Dict[str, Store] = {}

    for role_key, spec in STORE_PROFILES.items():
        st_lat, st_lng = offset_lat_lng(cluster_lat, cluster_lng, spec["offset_km"][0], spec["offset_km"][1])
        owner = await _upsert_pilot_user(
            session,
            user_id=spec["owner_id"],
            phone=spec["owner_phone"],
            name=spec["owner_name"],
            role="vendor",
            village=village,
            pilot_tag=pilot_tag,
        )
        await session.flush()

        st = (await session.execute(select(Store).where(Store.id == spec["store_id"]))).scalars().first()
        if not st:
            st = Store(
                id=spec["store_id"],
                owner_id=owner.id,
                shop_name=spec["shop_name"],
                owner_name=spec["owner_name"],
                category=spec["category"],
                latitude=st_lat,
                longitude=st_lng,
                village=village,
                block=block,
                district=district,
                state=state,
                pin_code=pin_code,
                delivery_radius_km=spec["radius_km"],
                is_online=True,
                is_approved=True,
                onboarding_submitted=True,
                is_featured=spec["is_featured"],
                rating=4.8,
                commission_rate=0.0,
                upi_id=spec["upi_id"],
                fssai_license="PILOT-FSSAI-0001" if spec["supports_prepared_food"] else None,
                fssai_verified=bool(spec["supports_prepared_food"]),
                supports_prepared_food=bool(spec["supports_prepared_food"]),
                default_prep_minutes=int(spec["default_prep_minutes"]),
                is_pilot=True,
                pilot_tag=pilot_tag,
            )
            session.add(st)
        else:
            st.latitude = st_lat
            st.longitude = st_lng
            st.village = village
            st.block = block
            st.district = district
            st.state = state
            st.pin_code = pin_code
            st.delivery_radius_km = spec["radius_km"]
            st.is_online = True
            st.is_approved = True
            st.is_pilot = True
            st.pilot_tag = pilot_tag

        # Seed active PayoutAccount for vendor settlement tests
        pa_id = f"PILOT_PA_{spec['owner_id'][-3:]}"
        pa = (await session.execute(select(PayoutAccount).where(PayoutAccount.id == pa_id))).scalars().first()
        if not pa:
            session.add(
                PayoutAccount(
                    id=pa_id,
                    user_id=owner.id,
                    role="vendor",
                    shop_name=spec["shop_name"],
                    payout_method="upi",
                    account_holder_name=spec["owner_name"],
                    upi_id=spec["upi_id"],
                    verification_status="VERIFIED",
                    is_active=True,
                )
            )

        store_objs_by_role[role_key] = st
        dist_km = round(math.hypot(spec["offset_km"][0], spec["offset_km"][1]), 2)
        seeded_stores.append({
            "role_key": role_key,
            "store_id": spec["store_id"],
            "shop_name": spec["shop_name"],
            "latitude": st_lat,
            "longitude": st_lng,
            "approx_distance_km": dist_km,
            "delivery_radius_km": spec["radius_km"],
            "in_default_8km": dist_km <= 8.0,
        })

    # Also seed 1 Pending Pilot Vendor for KYC approval queue verification
    pend_v_user = await _upsert_pilot_user(
        session,
        user_id="PILOT_USR_VPND",
        phone="PILOT_V_99",
        name="Pending Verification Vendor (Pilot)",
        role="vendor",
        village=village,
        pilot_tag=pilot_tag,
    )
    await session.flush()
    pend_lat, pend_lng = offset_lat_lng(cluster_lat, cluster_lng, -1.2, 0.4)
    if not (await session.execute(select(Store).where(Store.id == "PILOT_STR_PEND"))).scalars().first():
        session.add(
            Store(
                id="PILOT_STR_PEND",
                owner_id=pend_v_user.id,
                shop_name="Pending Pilot Kirana (KYC Review Test)",
                owner_name="Pending Verification Vendor (Pilot)",
                category="Grocery",
                latitude=pend_lat,
                longitude=pend_lng,
                village=village,
                block=block,
                district=district,
                state=state,
                pin_code=pin_code,
                delivery_radius_km=8.0,
                is_online=False,
                is_approved=False,
                onboarding_submitted=True,
                upi_id="pilot.pending@okicici",
                is_pilot=True,
                pilot_tag=pilot_tag,
            )
        )

    # Seed 2 Approved Pilot Runners + 1 Pending Pilot Runner
    runner_specs = [
        ("PILOT_RUN_01", "PILOT_USR_R01", "PILOT_R_01", "Santosh Kumar (Pilot Runner)", "Motorcycle", "BR06P0101", (0.2, 0.3), True, 8.0),
        ("PILOT_RUN_02", "PILOT_USR_R02", "PILOT_R_02", "Deepak Sahni (Pilot Runner)", "Electric Cycle", "ECYCLE", (2.1, -2.2), True, 8.0),
        ("PILOT_RUN_PND", "PILOT_USR_RPND", "PILOT_R_99", "Pending Pilot Runner (KYC Test)", "Motorcycle", "BR06P0999", (-0.8, 0.9), False, 8.0),
    ]
    for r_id, u_id, phone, full_name, veh_type, veh_no, off_km, approved, r_km in runner_specs:
        r_lat, r_lng = offset_lat_lng(cluster_lat, cluster_lng, off_km[0], off_km[1])
        r_user = await _upsert_pilot_user(
            session,
            user_id=u_id,
            phone=phone,
            name=full_name,
            role="runner",
            village=village,
            pilot_tag=pilot_tag,
        )
        await session.flush()
        rn = (await session.execute(select(Runner).where(Runner.id == r_id))).scalars().first()
        if not rn:
            session.add(
                Runner(
                    id=r_id,
                    user_id=r_user.id,
                    full_name=full_name,
                    vehicle_type=veh_type,
                    vehicle_number=veh_no,
                    is_online=approved,
                    is_approved=approved,
                    onboarding_submitted=True,
                    current_latitude=r_lat,
                    current_longitude=r_lng,
                    service_area_latitude=cluster_lat,
                    service_area_longitude=cluster_lng,
                    service_area_village=village,
                    service_area_block=block,
                    service_area_district=district,
                    service_area_state=state,
                    service_area_pin_code=pin_code,
                    service_radius_km=r_km,
                    upi_id=f"{r_id.lower()}@okicici",
                    is_pilot=True,
                    pilot_tag=pilot_tag,
                )
            )
        else:
            rn.current_latitude = r_lat
            rn.current_longitude = r_lng
            rn.service_area_latitude = cluster_lat
            rn.service_area_longitude = cluster_lng
            rn.service_area_village = village
            rn.service_area_block = block
            rn.service_area_district = district
            rn.service_area_state = state
            rn.service_area_pin_code = pin_code
            rn.service_radius_km = r_km
            rn.is_approved = approved
            rn.is_online = approved
            rn.is_pilot = True
            rn.pilot_tag = pilot_tag

    # Seed 2 Pilot Customer Profiles + Saved Addresses (within cluster + out-of-range test pin)
    cus_specs = [
        ("PILOT_USR_C01", "PILOT_C_01", "Anjali Kumari (Pilot Tester)", "PILOT_ADR_01", cluster_lat, cluster_lng, "Home"),
        ("PILOT_USR_C02", "PILOT_C_02", "Rahul Sharma (Pilot Tester)", "PILOT_ADR_02", *offset_lat_lng(cluster_lat, cluster_lng, 1.2, -0.8), "Home"),
    ]
    for c_id, c_phone, c_name, adr_id, a_lat, a_lng, adr_title in cus_specs:
        c_user = await _upsert_pilot_user(
            session,
            user_id=c_id,
            phone=c_phone,
            name=c_name,
            role="customer",
            village=village,
            pilot_tag=pilot_tag,
        )
        await session.flush()
        adr = (await session.execute(select(Address).where(Address.id == adr_id))).scalars().first()
        if not adr:
            session.add(
                Address(
                    id=adr_id,
                    user_id=c_user.id,
                    title=adr_title,
                    recipient_name=c_name,
                    phone="9800000001",
                    latitude=a_lat,
                    longitude=a_lng,
                    village=village,
                    block=block,
                    district=district,
                    state=state,
                    pin_code=pin_code,
                    is_default=True,
                )
            )
        else:
            adr.latitude = a_lat
            adr.longitude = a_lng
            adr.village = village
            adr.block = block
            adr.district = district
            adr.state = state
            adr.pin_code = pin_code

    # Optional existing allowlisted real phones -> ensure they also carry is_pilot=True
    for idx, raw_ph in enumerate(extra_customer_phones or [], start=1):
        clean_ph = "".join(ch for ch in str(raw_ph) if ch.isdigit())[-10:]
        if len(clean_ph) == 10:
            existing_u = (await session.execute(select(User).where(User.phone == clean_ph))).scalars().first()
            if existing_u:
                existing_u.is_pilot = True
                existing_u.pilot_tag = pilot_tag

    await session.flush()

    # Seed all curated Pilot Products cleanly via pricing engine
    catalog_products = _load_seed_catalog(seed_json_path)
    seeded_count = 0
    categories_covered: Set[str] = set()
    subcategories_covered: Set[Tuple[str, str]] = set()

    for item in catalog_products:
        pid = str(item["pilot_key"])
        st_obj = store_objs_by_role[item["store_role"]]
        cat = str(item["category"])
        subcat = str(item["subcategory"])
        vp = float(item["vendor_price"])
        mrp_val = float(item["mrp"]) if item.get("mrp") is not None else None
        pricing = compute_item_pricing(vp, mrp=mrp_val, category=cat)

        c_price = float(pricing["customer_price"])
        margin = float(pricing["item_margin"])

        variants_list: List[Dict[str, Any]] = []
        for v_idx, raw_v in enumerate(item.get("variants") or [], start=1):
            v_vp = float(raw_v.get("vendor_price", vp))
            v_mrp = float(raw_v["mrp"]) if raw_v.get("mrp") is not None else mrp_val
            v_pr = compute_item_pricing(v_vp, mrp=v_mrp, category=cat)
            variants_list.append({
                "id": f"{pid}_V{v_idx}",
                "label": raw_v.get("label") or f"Option {v_idx}",
                "size": raw_v.get("size"),
                "colour": raw_v.get("colour"),
                "ram": raw_v.get("ram"),
                "storage": raw_v.get("storage"),
                "portion": raw_v.get("portion"),
                "weight": raw_v.get("weight") or raw_v.get("variant"),
                "vendor_price": v_pr["vendor_price"],
                "price": v_pr["customer_price"],
                "customer_price": v_pr["customer_price"],
                "item_margin": v_pr["item_margin"],
                "mrp": v_mrp,
                "stock_quantity": int(raw_v.get("stock_quantity", item["stock_quantity"])),
                "in_stock": int(raw_v.get("stock_quantity", item["stock_quantity"])) > 0,
                "image_url": item["image_url"],
            })

        sp = (await session.execute(select(StoreProduct).where(StoreProduct.id == pid))).scalars().first()
        specs_json = json.dumps(item.get("specifications") or {}, ensure_ascii=False)
        vars_json = json.dumps(variants_list, ensure_ascii=False) if variants_list else None
        gallery_json = json.dumps([item["image_url"]], ensure_ascii=False)

        if not sp:
            sp = StoreProduct(
                id=pid,
                store_id=st_obj.id,
                global_product_id=None,
                custom_name_en=item["name_en"],
                custom_name_hi=item["name_hi"],
                category=cat,
                subcategory=subcat,
                brand=item.get("brand"),
                variant=item.get("variant"),
                unit=item["unit"],
                price=c_price,
                mrp=mrp_val,
                vendor_price=vp,
                customer_price=c_price,
                item_margin=margin,
                image_url=item["image_url"],
                in_stock=bool(item.get("in_stock", True)),
                stock_quantity=int(item["stock_quantity"]),
                approval_status="APPROVED",
                image_status="VERIFIED",
                image_source="pilot_catalog_seed",
                is_master_linked=False,
                gallery_urls_json=gallery_json,
                specifications_json=specs_json,
                variants_json=vars_json,
                warranty_info=item.get("warranty_info"),
                return_policy_summary=item.get("return_policy_summary"),
                requires_serial_tracking=bool(item.get("requires_serial_tracking", False)),
                is_pilot=True,
                pilot_tag=pilot_tag,
            )
            session.add(sp)
        else:
            sp.store_id = st_obj.id
            sp.custom_name_en = item["name_en"]
            sp.custom_name_hi = item["name_hi"]
            sp.category = cat
            sp.subcategory = subcat
            sp.brand = item.get("brand")
            sp.variant = item.get("variant")
            sp.unit = item["unit"]
            sp.price = c_price
            sp.mrp = mrp_val
            sp.vendor_price = vp
            sp.customer_price = c_price
            sp.item_margin = margin
            sp.image_url = item["image_url"]
            sp.in_stock = bool(item.get("in_stock", True))
            sp.stock_quantity = int(item["stock_quantity"])
            sp.approval_status = "APPROVED"
            sp.image_status = "VERIFIED"
            sp.specifications_json = specs_json
            sp.variants_json = vars_json
            sp.warranty_info = item.get("warranty_info")
            sp.return_policy_summary = item.get("return_policy_summary")
            sp.requires_serial_tracking = bool(item.get("requires_serial_tracking", False))
            sp.is_pilot = True
            sp.pilot_tag = pilot_tag

        seeded_count += 1
        categories_covered.add(cat)
        subcategories_covered.add((cat, subcat))

    await session.commit()

    non_pilot_stores_after = int(
        (await session.execute(select(func.count(Store.id)).where(Store.is_pilot == False))).scalar() or 0
    )

    summary = {
        "pilot_tag": pilot_tag,
        "cluster_center": {
            "latitude": cluster_lat,
            "longitude": cluster_lng,
            "village": village,
            "block": block,
            "district": district,
            "state": state,
            "pin_code": pin_code,
        },
        "stores_seeded": seeded_stores,
        "pending_kyc_fixtures": ["PILOT_STR_PEND", "PILOT_RUN_PND"],
        "runners_seeded": ["PILOT_RUN_01", "PILOT_RUN_02"],
        "customers_seeded": ["PILOT_USR_C01", "PILOT_USR_C02"],
        "products_seeded": seeded_count,
        "categories_covered": len(categories_covered),
        "expected_categories": len(DEFAULT_CATEGORIES),
        "subcategories_covered": len(subcategories_covered),
        "expected_subcategories": sum(len(c["subcategories"]) for c in DEFAULT_CATEGORIES),
        "non_pilot_stores_preserved": non_pilot_stores_before == non_pilot_stores_after,
        "non_pilot_stores_count": non_pilot_stores_after,
    }
    if report_path:
        Path(report_path).parent.mkdir(parents=True, exist_ok=True)
        with open(report_path, "w", encoding="utf-8") as rf:
            json.dump(summary, rf, ensure_ascii=False, indent=2)
    return summary


async def _run_cli(args: argparse.Namespace) -> None:
    db_url = args.database_url or settings.DATABASE_URL
    if db_url.startswith("postgresql://"):
        db_url = db_url.replace("postgresql://", "postgresql+asyncpg://", 1)
    elif db_url.startswith("postgres://"):
        db_url = db_url.replace("postgres://", "postgresql+asyncpg://", 1)
    elif db_url.startswith("sqlite:///") and "aiosqlite" not in db_url:
        db_url = db_url.replace("sqlite:///", "sqlite+aiosqlite:///", 1)

    engine = create_async_engine(db_url, echo=False)
    async_session = sessionmaker(engine, class_=AsyncSession, expire_on_commit=False)
    try:
        async with engine.begin() as conn:
            await conn.run_sync(Base.metadata.create_all)
        await ensure_pilot_schema_ready(engine)
        async with async_session() as session:
            summary = await seed_pilot_marketplace(
                session,
                cluster_lat=args.cluster_lat,
                cluster_lng=args.cluster_lng,
                village=args.village,
                block=args.block,
                district=args.district,
                state=args.state,
                pin_code=args.pincode,
                pilot_tag=args.pilot_tag,
                extra_customer_phones=args.allowlist_phone or [],
                report_path=args.report,
            )
            print(json.dumps(summary, ensure_ascii=False, indent=2))
    finally:
        await engine.dispose()


def main() -> None:
    parser = argparse.ArgumentParser(description="Seed isolated Apna GaonBazaar Pilot Marketplace cluster")
    parser.add_argument("--cluster-lat", type=float, required=True, help="Target pilot cluster center latitude")
    parser.add_argument("--cluster-lng", type=float, required=True, help="Target pilot cluster center longitude")
    parser.add_argument("--village", type=str, default="Pilot Locality", help="Cluster village/locality label")
    parser.add_argument("--block", type=str, default="", help="Cluster block/tehsil label")
    parser.add_argument("--district", type=str, default="", help="Cluster district/city label")
    parser.add_argument("--state", type=str, default="", help="Cluster state label")
    parser.add_argument("--pincode", type=str, default="", help="Cluster 6-digit pincode")
    parser.add_argument("--pilot-tag", type=str, default="PILOT_V1", help="Isolation cohort tag")
    parser.add_argument("--allowlist-phone", action="append", help="Optional 10-digit tester phone to tag is_pilot=True")
    parser.add_argument("--database-url", type=str, default=None, help="Override DATABASE_URL")
    parser.add_argument("--report", type=str, default=None, help="Optional path to save summary JSON")
    args = parser.parse_args()
    asyncio.run(_run_cli(args))


if __name__ == "__main__":
    main()
