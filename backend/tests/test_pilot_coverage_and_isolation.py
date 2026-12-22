"""
Comprehensive verification suite for Apna GaonBazaar Closed-Testing Pilot:
1. Pan-India registration & KYC-gated onboarding (no hardcoded village/district/pincode locks).
2. Dynamic store-based delivery radius (8.0 km default, per-store Admin override 0.5-50.0 km,
   global PlatformSetting persistence across reloads, Haversine/road-route fallback, cart/checkout/serviceability).
3. Strict pilot cohort isolation (public vs pilot vs reviewer across OTP JWTs, store discovery,
   products, serviceability, cart sync, orders, Super Admin `scope` overview/orders/settlements/CSV).
4. Vendor HANDOFF PIN enforcement, Vendor REJECT inventory restore without customer penalty,
   God-mode stock override (`in_stock`), and Runner return pickup geofencing & cohort matching.
5. Idempotent 181-item 21-category/62-subcategory pilot seeder + dry-run-first safe cleanup.
"""
from __future__ import annotations

import json
import secrets
import time
from datetime import datetime, timedelta, timezone

import pytest
from httpx import ASGITransport, AsyncClient
from sqlalchemy.future import select

from app.core.config import settings
from app.services.pricing_service import apply_persisted_platform_settings
from app.db.session import AsyncSessionLocal
from app.main import app
from app.models.base import (
    Category,
    GlobalCatalogItem,
    Order,
    PayoutAccount,
    PlatformSetting,
    Runner,
    Store,
    StoreProduct,
    User,
)
from scripts.cleanup_pilot_data import CONFIRMATION_PHRASE, cleanup_pilot_data
from scripts.seed_pilot_marketplace import seed_pilot_marketplace
from tests.conftest import issue_and_verify_test_token, verify_test_partner_aadhaar


def _unique_phone(prefix: str, seed_offset: int) -> str:
    tail = secrets.randbelow(89999999) + 10000000
    return f"{prefix}{tail:08d}"


@pytest.mark.asyncio
async def test_pan_india_registration_and_onboarding_without_geo_locks():
    """Users, Vendors, and Runners can register & onboard anywhere in India without location lockouts."""
    admin_headers = {"X-Admin-Key": settings.ADMIN_API_KEY}
    cust_pune = _unique_phone("91", 11)
    cust_blr = _unique_phone("92", 12)
    vend_pune = _unique_phone("93", 13)
    run_jaipur = _unique_phone("94", 14)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        c_pune_h = await issue_and_verify_test_token(client, cust_pune, "customer", "Aarav Deshmukh")
        c_blr_h = await issue_and_verify_test_token(client, cust_blr, "customer", "Kavya Nair")
        v_pune_h = await issue_and_verify_test_token(client, vend_pune, "vendor", "Suresh Kulkarni")
        r_jpr_h = await issue_and_verify_test_token(client, run_jaipur, "runner", "Raju Rathore")

        # Customers from Maharashtra & Karnataka save addresses outside Bihar freely
        addr_pune = await client.post(
            "/api/v1/addresses",
            headers=c_pune_h,
            json={
                "title": "Home",
                "recipient_name": "Aarav Deshmukh",
                "phone": cust_pune,
                "latitude": 18.5204,
                "longitude": 73.8567,
                "village": "Shivajinagar",
                "block": "Haveli",
                "district": "Pune",
                "state": "Maharashtra",
                "pin_code": "411005",
                "is_default": True,
            },
        )
        assert addr_pune.status_code in (200, 201), addr_pune.text

        addr_blr = await client.post(
            "/api/v1/addresses",
            headers=c_blr_h,
            json={
                "title": "Home",
                "recipient_name": "Kavya Nair",
                "phone": cust_blr,
                "latitude": 12.9716,
                "longitude": 77.5946,
                "village": "Indiranagar",
                "block": "Bengaluru East",
                "district": "Bengaluru Urban",
                "state": "Karnataka",
                "pin_code": "560038",
                "is_default": True,
            },
        )
        assert addr_blr.status_code in (200, 201), addr_blr.text

        # Partner KYC & onboarding in Pune and Jaipur
        await verify_test_partner_aadhaar(client, v_pune_h, name="Suresh Kulkarni")
        await verify_test_partner_aadhaar(client, r_jpr_h, name="Raju Rathore")

        s_res = await client.post(
            "/api/v1/stores/onboard",
            headers=v_pune_h,
            json={
                "shop_name": "Sahyadri Mart Pune",
                "category": "Grocery",
                "latitude": 18.5280,
                "longitude": 73.8580,
                "village": "Deccan Gymkhana",
                "block": "Pune City",
                "district": "Pune",
                "state": "Maharashtra",
                "pin_code": "411004",
                "payout_method": "upi",
                "upi_id": "sahyadri@okicici",
            },
        )
        assert s_res.status_code == 200, s_res.text
        store_data = s_res.json()
        # Store must NOT be auto-approved & defaults to 8.0 km
        assert store_data["is_approved"] is False
        assert store_data["delivery_radius_km"] == pytest.approx(8.0)

        r_res = await client.post(
            "/api/v1/runner/onboard",
            headers=r_jpr_h,
            json={
                "full_name": "Raju Rathore",
                "vehicle_type": "Motorcycle",
                "service_area_latitude": 26.9124,
                "service_area_longitude": 75.7873,
                "service_area_village": "Malviya Nagar",
                "service_area_block": "Sanganer",
                "service_area_district": "Jaipur",
                "service_area_state": "Rajasthan",
                "service_area_pin_code": "302017",
                "payout_method": "upi",
                "upi_id": "raju.jaipur@oksbi",
            },
        )
        assert r_res.status_code == 200, r_res.text
        runner_data = r_res.json()
        assert runner_data["is_approved"] is False
        assert runner_data["service_radius_km"] == pytest.approx(8.0)

        # Admin explicitly approves both
        assert (await client.post(f"/api/v1/admin/kyc/vendor/{store_data['id']}/approve", headers=admin_headers)).status_code == 200
        assert (await client.post(f"/api/v1/admin/kyc/runner/{runner_data['id']}/approve", headers=admin_headers)).status_code == 200


@pytest.mark.asyncio
async def test_dynamic_store_radius_persistence_serviceability_and_checkout():
    """
    Validates per-store dynamic delivery radius (`delivery_radius_km`), Super Admin persistence,
    boundary enforcement (`<= radius` allowed, `> radius` blocked) on `/stores/nearby`,
    `/addresses/serviceability/check`, `/cart/sync`, and `/orders`, and global `PlatformSetting` persistence.
    """
    admin_headers = {"X-Admin-Key": settings.ADMIN_API_KEY}
    v_phone = _unique_phone("95", 21)
    c_phone = _unique_phone("96", 22)

    orig_max_radius = settings.MAX_DELIVERY_RADIUS_KM
    orig_default_radius = settings.DEFAULT_DELIVERY_RADIUS_KM
    try:
        async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
            v_h = await issue_and_verify_test_token(client, v_phone, "vendor", "Delhi Vendor")
            c_h = await issue_and_verify_test_token(client, c_phone, "customer", "Delhi Buyer")
            await verify_test_partner_aadhaar(client, v_h, name="Delhi Vendor")

            # Store anchored at Connaught Place, New Delhi (28.6139, 77.2090)
            s_res = await client.post(
                "/api/v1/stores/onboard",
                headers=v_h,
                json={
                    "shop_name": "Rajdhani Pilot Kirana",
                    "category": "Grocery",
                    "latitude": 28.6139,
                    "longitude": 77.2090,
                    "village": "Connaught Place",
                    "block": "New Delhi",
                    "district": "New Delhi",
                    "state": "Delhi",
                    "pin_code": "110001",
                    "payout_method": "upi",
                    "upi_id": "rajdhani@oksbi",
                },
            )
            assert s_res.status_code == 200
            store_id = s_res.json()["id"]
            assert (await client.post(f"/api/v1/admin/kyc/vendor/{store_id}/approve", headers=admin_headers)).status_code == 200
            assert (await client.patch("/api/v1/stores/status", headers=v_h, json={"is_online": True})).status_code == 200

            p_res = await client.post(
                "/api/v1/vendor/products",
                headers=v_h,
                json={
                    "custom_name_en": "Desi Ghee 500ml",
                    "custom_name_hi": "देसी घी 500ml",
                    "category": "Grocery",
                    "unit": "500 ml",
                    "price": 320.0,
                    "mrp": 360.0,
                    "stock_quantity": 25,
                },
            )
            assert p_res.status_code == 200
            prod_id = p_res.json()["id"]
            # Gap Rs 40 > Rs 20 triggers hybrid review gate until Admin approves
            assert p_res.json()["approval_status"] == "pending_review"
            assert (
                await client.post(
                    f"/api/v1/admin/vendor-products/{prod_id}/review",
                    headers=admin_headers,
                    json={"status": "approved"},
                )
            ).status_code == 200

            # Public delivery config reflects default 8.0 km
            cfg_res = await client.get("/api/v1/addresses/delivery-config")
            assert cfg_res.status_code == 200
            assert cfg_res.json()["default_delivery_radius_km"] == pytest.approx(8.0)

            # Near address (~4.5 km north: +0.0405 deg lat), Mid (~9.8 km: +0.0882), Far (~14.2 km: +0.1278)
            async def _create_addr(title: str, lat: float, lng: float) -> str:
                r = await client.post(
                    "/api/v1/addresses",
                    headers=c_h,
                    json={
                        "title": title,
                        "recipient_name": "Delhi Buyer",
                        "phone": c_phone,
                        "latitude": lat,
                        "longitude": lng,
                        "village": title,
                        "block": "Delhi",
                        "district": "New Delhi",
                        "state": "Delhi",
                        "pin_code": "110002",
                    },
                )
                assert r.status_code in (200, 201), r.text
                return r.json()["id"]

            near_lat, near_lng = 28.6544, 77.2090  # ~4.50 km
            mid_lat, mid_lng = 28.7021, 77.2090    # ~9.81 km
            far_lat, far_lng = 28.7417, 77.2090    # ~14.21 km

            near_addr_id = await _create_addr("Near Home", near_lat, near_lng)
            mid_addr_id = await _create_addr("Mid Home", mid_lat, mid_lng)
            far_addr_id = await _create_addr("Far Home", far_lat, far_lng)

            # At default 8.0 km: Near is serviceable, Mid & Far are NOT
            srv_near = await client.post(
                "/api/v1/addresses/serviceability/check",
                headers=c_h,
                json={"latitude": near_lat, "longitude": near_lng, "store_id": store_id},
            )
            assert srv_near.status_code == 200 and srv_near.json()["is_serviceable"] is True
            assert srv_near.json()["max_allowed_km"] == pytest.approx(8.0)

            srv_mid_before = await client.post(
                "/api/v1/addresses/serviceability/check",
                headers=c_h,
                json={"latitude": mid_lat, "longitude": mid_lng, "store_id": store_id},
            )
            assert srv_mid_before.status_code == 200 and srv_mid_before.json()["is_serviceable"] is False

            cart_mid_before = await client.post(
                "/api/v1/cart/sync",
                headers=c_h,
                json={
                    "store_id": store_id,
                    "delivery_latitude": mid_lat,
                    "delivery_longitude": mid_lng,
                    "items": [{"product_id": prod_id, "quantity": 1}],
                },
            )
            assert cart_mid_before.status_code == 200
            assert cart_mid_before.json()["is_serviceable"] is False

            ord_mid_blocked = await client.post(
                "/api/v1/orders",
                headers=c_h,
                json={
                    "store_id": store_id,
                    "delivery_address_id": mid_addr_id,
                    "payment_method": "COD",
                    "items": [{"product_id": prod_id, "quantity": 1}],
                },
            )
            assert ord_mid_blocked.status_code == 400

            # Validation bounds: out-of-range radius rejected
            assert (
                await client.patch(
                    f"/api/v1/admin/vendors/{store_id}/radius",
                    headers=admin_headers,
                    json={"delivery_radius_km": 0.2},
                )
            ).status_code in (400, 422)
            assert (
                await client.patch(
                    f"/api/v1/admin/vendors/{store_id}/radius",
                    headers=admin_headers,
                    json={"delivery_radius_km": 60.0},
                )
            ).status_code in (400, 422)

            # Super Admin expands Store radius to 12.0 km
            rad_upd = await client.patch(
                f"/api/v1/admin/vendors/{store_id}/radius",
                headers=admin_headers,
                json={"delivery_radius_km": 12.0},
            )
            assert rad_upd.status_code == 200
            assert rad_upd.json()["delivery_radius_km"] == pytest.approx(12.0)

            # Nearby list & serviceability & cart sync & checkout now work at 9.81 km!
            nearby_mid = await client.get(
                f"/api/v1/stores/nearby?latitude={mid_lat}&longitude={mid_lng}",
                headers=c_h,
            )
            assert nearby_mid.status_code == 200
            matched_stores = [s for s in nearby_mid.json() if s["id"] == store_id]
            assert len(matched_stores) == 1
            assert matched_stores[0]["delivery_radius_km"] == pytest.approx(12.0)

            srv_mid_after = await client.post(
                "/api/v1/addresses/serviceability/check",
                headers=c_h,
                json={"latitude": mid_lat, "longitude": mid_lng, "store_id": store_id},
            )
            assert srv_mid_after.status_code == 200
            assert srv_mid_after.json()["is_serviceable"] is True
            assert srv_mid_after.json()["max_allowed_km"] == pytest.approx(12.0)

            ord_mid_ok = await client.post(
                "/api/v1/orders",
                headers=c_h,
                json={
                    "store_id": store_id,
                    "delivery_address_id": mid_addr_id,
                    "payment_method": "COD",
                    "items": [{"product_id": prod_id, "quantity": 1}],
                },
            )
            assert ord_mid_ok.status_code in (200, 201), ord_mid_ok.text

            # Far (14.21 km > 12.0 km) still blocked
            ord_far_blocked = await client.post(
                "/api/v1/orders",
                headers=c_h,
                json={
                    "store_id": store_id,
                    "delivery_address_id": far_addr_id,
                    "payment_method": "COD",
                    "items": [{"product_id": prod_id, "quantity": 1}],
                },
            )
            assert ord_far_blocked.status_code == 400

            # Tightening store radius to 3.0 km makes Near (4.50 km) unserviceable
            assert (
                await client.patch(
                    f"/api/v1/admin/vendors/{store_id}/radius",
                    headers=admin_headers,
                    json={"delivery_radius_km": 3.0},
                )
            ).status_code == 200
            ord_near_tight = await client.post(
                "/api/v1/orders",
                headers=c_h,
                json={
                    "store_id": store_id,
                    "delivery_address_id": near_addr_id,
                    "payment_method": "COD",
                    "items": [{"product_id": prod_id, "quantity": 1}],
                },
            )
            assert ord_near_tight.status_code == 400

            # Global PlatformSetting persistence
            set_upd = await client.patch(
                "/api/v1/admin/settings",
                headers=admin_headers,
                json={"max_delivery_radius_km": 10.5},
            )
            assert set_upd.status_code == 200
            assert set_upd.json()["max_delivery_radius_km"] == pytest.approx(10.5)

            # Simulate worker restart reset in memory, then GET /admin/settings reloads DB row
            settings.MAX_DELIVERY_RADIUS_KM = 8.0
            get_set = await client.get("/api/v1/admin/settings", headers=admin_headers)
            assert get_set.status_code == 200
            assert get_set.json()["max_delivery_radius_km"] == pytest.approx(10.5)

            async with AsyncSessionLocal() as db:
                row = (
                    await db.execute(select(PlatformSetting).where(PlatformSetting.key == "platform_config"))
                ).scalars().first()
                assert row is not None
                assert json.loads(row.value_json)["max_delivery_radius_km"] == pytest.approx(10.5)
    finally:
        settings.MAX_DELIVERY_RADIUS_KM = orig_max_radius
        settings.DEFAULT_DELIVERY_RADIUS_KM = orig_default_radius
        apply_persisted_platform_settings({"max_delivery_radius_km": orig_max_radius})
        async with AsyncSessionLocal() as db:
            cfg_row = (
                await db.execute(select(PlatformSetting).where(PlatformSetting.key == "platform_config"))
            ).scalars().first()
            if cfg_row:
                await db.delete(cfg_row)
                await db.commit()


@pytest.mark.asyncio
async def test_pilot_cohort_strict_isolation_and_admin_scopes(monkeypatch):
    """
    Pilot-allowlisted accounts operate in strict isolation from public users across OTP auth,
    nearby discovery, products, cart sync, orders, and Super Admin `scope=production|pilot|all` + CSV exports.
    """
    admin_headers = {"X-Admin-Key": settings.ADMIN_API_KEY}
    pub_c_phone = _unique_phone("91", 31)
    pub_v_phone = _unique_phone("92", 32)
    pil_c_phone = _unique_phone("93", 33)
    pil_v_phone = _unique_phone("94", 34)
    pil_r_phone = _unique_phone("95", 35)

    monkeypatch.setattr(settings, "PILOT_CUSTOMER_PHONES", pil_c_phone)
    monkeypatch.setattr(settings, "PILOT_VENDOR_PHONES", pil_v_phone)
    monkeypatch.setattr(settings, "PILOT_RUNNER_PHONES", pil_r_phone)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        pub_c_h = await issue_and_verify_test_token(client, pub_c_phone, "customer", "Public Buyer")
        pub_v_h = await issue_and_verify_test_token(client, pub_v_phone, "vendor", "Public Merchant")
        pil_c_h = await issue_and_verify_test_token(client, pil_c_phone, "customer", "Pilot Tester")
        pil_v_h = await issue_and_verify_test_token(client, pil_v_phone, "vendor", "Pilot Merchant")
        pil_r_h = await issue_and_verify_test_token(client, pil_r_phone, "runner", "Pilot Rider")

        me_pub = await client.get("/api/v1/auth/me", headers=pub_c_h)
        me_pil = await client.get("/api/v1/auth/me", headers=pil_c_h)
        assert me_pub.status_code == 200 and bool(me_pub.json().get("is_pilot")) is False
        assert me_pil.status_code == 200 and bool(me_pil.json().get("is_pilot")) is True

        await verify_test_partner_aadhaar(client, pub_v_h, name="Public Merchant")
        await verify_test_partner_aadhaar(client, pil_v_h, name="Pilot Merchant")
        await verify_test_partner_aadhaar(client, pil_r_h, name="Pilot Rider")

        # Both stores placed side-by-side at Indore coordinates (22.7196, 75.8577)
        s_pub = await client.post(
            "/api/v1/stores/onboard",
            headers=pub_v_h,
            json={
                "shop_name": "Public Live Kirana",
                "category": "Grocery",
                "latitude": 22.7196,
                "longitude": 75.8577,
                "village": "Vijay Nagar",
                "block": "Indore",
                "district": "Indore",
                "state": "Madhya Pradesh",
                "pin_code": "452010",
                "payout_method": "upi",
                "upi_id": "pub@oksbi",
            },
        )
        s_pil = await client.post(
            "/api/v1/stores/onboard",
            headers=pil_v_h,
            json={
                "shop_name": "Pilot Closed-Test Kirana",
                "category": "Grocery",
                "latitude": 22.7200,
                "longitude": 75.8580,
                "village": "Vijay Nagar",
                "block": "Indore",
                "district": "Indore",
                "state": "Madhya Pradesh",
                "pin_code": "452010",
                "payout_method": "upi",
                "upi_id": "pil@oksbi",
            },
        )
        assert s_pub.status_code == 200 and s_pil.status_code == 200
        pub_store_id = s_pub.json()["id"]
        pil_store_id = s_pil.json()["id"]
        assert s_pub.json()["is_pilot"] is False
        assert s_pil.json()["is_pilot"] is True

        r_pil = await client.post(
            "/api/v1/runner/onboard",
            headers=pil_r_h,
            json={
                "full_name": "Pilot Rider",
                "vehicle_type": "Bicycle",
                "service_area_latitude": 22.7198,
                "service_area_longitude": 75.8579,
                "service_area_village": "Vijay Nagar",
                "service_area_block": "Indore",
                "service_area_district": "Indore",
                "service_area_state": "Madhya Pradesh",
                "service_area_pin_code": "452010",
                "payout_method": "upi",
                "upi_id": "pilrider@oksbi",
            },
        )
        assert r_pil.status_code == 200
        pil_runner_id = r_pil.json()["id"]
        assert r_pil.json()["is_pilot"] is True

        for sid in (pub_store_id, pil_store_id):
            assert (await client.post(f"/api/v1/admin/kyc/vendor/{sid}/approve", headers=admin_headers)).status_code == 200
        assert (await client.patch("/api/v1/stores/status", headers=pub_v_h, json={"is_online": True})).status_code == 200
        assert (await client.patch("/api/v1/stores/status", headers=pil_v_h, json={"is_online": True})).status_code == 200
        assert (await client.post(f"/api/v1/admin/kyc/runner/{pil_runner_id}/approve", headers=admin_headers)).status_code == 200
        assert (await client.patch("/api/v1/runner/status", headers=pil_r_h, json={"is_online": True})).status_code == 200

        pp = await client.post(
            "/api/v1/vendor/products",
            headers=pub_v_h,
            json={"custom_name_en": "Public Rice", "custom_name_hi": "पब्लिक चावल", "category": "Grocery", "unit": "1 kg", "price": 70.0, "mrp": 80.0, "stock_quantity": 10},
        )
        ip = await client.post(
            "/api/v1/vendor/products",
            headers=pil_v_h,
            json={"custom_name_en": "Pilot Rice", "custom_name_hi": "पायलट चावल", "category": "Grocery", "unit": "1 kg", "price": 72.0, "mrp": 80.0, "stock_quantity": 10},
        )
        assert pp.status_code == 200 and ip.status_code == 200
        pub_prod_id = pp.json()["id"]
        pil_prod_id = ip.json()["id"]

        # Cohort visibility strictly partitioned
        pub_nearby = await client.get("/api/v1/stores/nearby?latitude=22.7196&longitude=75.8577", headers=pub_c_h)
        pil_nearby = await client.get("/api/v1/stores/nearby?latitude=22.7196&longitude=75.8577", headers=pil_c_h)
        pub_ids = {s["id"] for s in pub_nearby.json()}
        pil_ids = {s["id"] for s in pil_nearby.json()}
        assert pub_store_id in pub_ids and pil_store_id not in pub_ids
        assert pil_store_id in pil_ids and pub_store_id not in pil_ids

        # Direct product/store/serviceability cross-cohort access denied
        assert (await client.get(f"/api/v1/stores/{pil_store_id}", headers=pub_c_h)).status_code == 404
        assert (await client.get(f"/api/v1/stores/{pub_store_id}", headers=pil_c_h)).status_code == 404
        assert (await client.get(f"/api/v1/stores/{pil_store_id}/products", headers=pub_c_h)).status_code == 404
        assert (
            await client.post(
                "/api/v1/addresses/serviceability/check",
                headers=pub_c_h,
                json={"latitude": 22.7196, "longitude": 75.8577, "store_id": pil_store_id},
            )
        ).json()["is_serviceable"] is False

        # Place & deliver 1 Pilot order and 1 Public order
        a_pub = (await client.post("/api/v1/addresses", headers=pub_c_h, json={"title": "H1", "recipient_name": "Pub", "phone": pub_c_phone, "latitude": 22.7210, "longitude": 75.8580, "village": "VN", "block": "Indore", "district": "Indore", "state": "MP", "is_default": True})).json()["id"]
        a_pil = (await client.post("/api/v1/addresses", headers=pil_c_h, json={"title": "H2", "recipient_name": "Pil", "phone": pil_c_phone, "latitude": 22.7210, "longitude": 75.8580, "village": "VN", "block": "Indore", "district": "Indore", "state": "MP", "is_default": True})).json()["id"]

        # Cross-cohort order blocked
        assert (
            await client.post(
                "/api/v1/orders",
                headers=pub_c_h,
                json={"store_id": pil_store_id, "delivery_address_id": a_pub, "payment_method": "COD", "items": [{"product_id": pil_prod_id, "quantity": 1}]},
            )
        ).status_code in (400, 403, 404)

        o_pub = await client.post(
            "/api/v1/orders",
            headers=pub_c_h,
            json={"store_id": pub_store_id, "delivery_address_id": a_pub, "payment_method": "COD", "items": [{"product_id": pub_prod_id, "quantity": 1}]},
        )
        o_pil = await client.post(
            "/api/v1/orders",
            headers=pil_c_h,
            json={"store_id": pil_store_id, "delivery_address_id": a_pil, "payment_method": "COD", "items": [{"product_id": pil_prod_id, "quantity": 1}]},
        )
        assert o_pub.status_code in (200, 201) and o_pil.status_code in (200, 201)
        o_pub_id = o_pub.json()["id"]
        o_pil_id = o_pil.json()["id"]
        pil_otp = o_pil.json()["delivery_otp"]

        # Advance pilot order to DELIVERED so settlement ledger includes it
        assert (await client.post(f"/api/v1/vendor/orders/{o_pil_id}/action", headers=pil_v_h, json={"action": "ACCEPT"})).status_code == 200
        assert (await client.post(f"/api/v1/vendor/orders/{o_pil_id}/action", headers=pil_v_h, json={"action": "PACK"})).status_code == 200
        assert (await client.post(f"/api/v1/runner/jobs/{o_pil_id}/action", headers=pil_r_h, json={"action": "ACCEPT"})).status_code == 200
        assert (await client.post(f"/api/v1/runner/jobs/{o_pil_id}/action", headers=pil_r_h, json={"action": "PICKUP"})).status_code == 200
        assert (await client.post(f"/api/v1/runner/jobs/{o_pil_id}/action", headers=pil_r_h, json={"action": "OUT_FOR_DELIVERY"})).status_code == 200
        assert (
            await client.post(
                f"/api/v1/runner/jobs/{o_pil_id}/action",
                headers=pil_r_h,
                json={"action": "DELIVER", "delivery_otp": pil_otp, "cash_collected": True, "collection_mode": "CASH"},
            )
        ).status_code == 200

        # Admin scope filtering: production (default) vs pilot vs all
        ord_prod = await client.get("/api/v1/admin/orders?scope=production", headers=admin_headers)
        ord_pil = await client.get("/api/v1/admin/orders?scope=pilot", headers=admin_headers)
        ord_all = await client.get("/api/v1/admin/orders?scope=all", headers=admin_headers)
        assert {o["id"] for o in ord_prod.json()} >= {o_pub_id}
        assert o_pil_id not in {o["id"] for o in ord_prod.json()}
        ord_pil_ids = {o["id"] for o in ord_pil.json()}
        assert o_pil_id in ord_pil_ids
        assert o_pub_id not in ord_pil_ids
        assert all(bool(o.get("is_pilot")) is True for o in ord_pil.json())
        assert {o_pub_id, o_pil_id}.issubset({o["id"] for o in ord_all.json()})

        vend_prod = await client.get("/api/v1/admin/vendors?scope=production", headers=admin_headers)
        vend_pil = await client.get("/api/v1/admin/vendors?scope=pilot", headers=admin_headers)
        assert pub_store_id in {v["id"] for v in vend_prod.json()}
        assert pil_store_id not in {v["id"] for v in vend_prod.json()}
        assert pil_store_id in {v["id"] for v in vend_pil.json()}
        assert pub_store_id not in {v["id"] for v in vend_pil.json()}

        # Admin overview & settlements & vendor CSV keep pilot financials out of production accounting
        set_prod = await client.get("/api/v1/admin/settlements?scope=production", headers=admin_headers)
        set_pil = await client.get("/api/v1/admin/settlements?scope=pilot", headers=admin_headers)
        assert pil_store_id not in {s["store_id"] for s in set_prod.json()["vendor_settlements"]}
        assert pil_store_id in {s["store_id"] for s in set_pil.json()["vendor_settlements"]}

        # Mature delivered order & mark pilot vendor payout verified so vendor-csv populates cleanly
        async with AsyncSessionLocal() as db:
            o_row = (await db.execute(select(Order).where(Order.id == o_pil_id))).scalars().first()
            st_row = (await db.execute(select(Store).where(Store.id == pil_store_id))).scalars().first()
            o_row.delivered_at = datetime.now(timezone.utc) - timedelta(hours=72)
            pa_row = (await db.execute(select(PayoutAccount).where(PayoutAccount.user_id == st_row.owner_id, PayoutAccount.is_active == True))).scalars().first()
            if pa_row:
                pa_row.verification_status = "VERIFIED"
                pa_row.verified_at = datetime.now(timezone.utc) - timedelta(hours=72)
            await db.commit()

        csv_prod = await client.get("/api/v1/admin/settlements/payouts/vendor-csv?scope=production", headers=admin_headers)
        csv_pil = await client.get("/api/v1/admin/settlements/payouts/vendor-csv?scope=pilot", headers=admin_headers)
        assert "Pilot Merchant" not in csv_prod.text
        assert "Pilot Merchant" in csv_pil.text


@pytest.mark.asyncio
async def test_vendor_handoff_pin_reject_godmode_stock_and_runner_return_geofence():
    """
    Tests:
    - Vendor HANDOFF strictly verifies 4-digit runner handover code (`0000` rejected, derived PIN accepted).
    - Vendor REJECT cancels order cleanly with `responsibility=VENDOR` and restores `stock_quantity`
      without adding customer abuse strikes.
    - Admin `/god-mode/override-stock` updates `StoreProduct.in_stock` cleanly.
    - Runner `/runner/returns` & `ACCEPT_PICKUP` enforce runner 8 km service-area geofence.
    """
    admin_headers = {"X-Admin-Key": settings.ADMIN_API_KEY}
    v_phone = _unique_phone("96", 41)
    c_phone = _unique_phone("97", 42)
    r_near_phone = _unique_phone("98", 43)
    r_far_phone = _unique_phone("99", 44)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        v_h = await issue_and_verify_test_token(client, v_phone, "vendor", "Lucknow Vendor")
        c_h = await issue_and_verify_test_token(client, c_phone, "customer", "Lucknow Buyer")
        rn_h = await issue_and_verify_test_token(client, r_near_phone, "runner", "Near Rider")
        rf_h = await issue_and_verify_test_token(client, r_far_phone, "runner", "Far Rider")

        await verify_test_partner_aadhaar(client, v_h, name="Lucknow Vendor")
        await verify_test_partner_aadhaar(client, rn_h, name="Near Rider")
        await verify_test_partner_aadhaar(client, rf_h, name="Far Rider")

        store_id = (
            await client.post(
                "/api/v1/stores/onboard",
                headers=v_h,
                json={
                    "shop_name": "Awadh General Store",
                    "category": "Grocery",
                    "latitude": 26.8467,
                    "longitude": 80.9462,
                    "village": "Hazratganj",
                    "block": "Lucknow",
                    "district": "Lucknow",
                    "state": "Uttar Pradesh",
                    "pin_code": "226001",
                    "payout_method": "upi",
                    "upi_id": "awadh@oksbi",
                },
            )
        ).json()["id"]
        assert (await client.post(f"/api/v1/admin/kyc/vendor/{store_id}/approve", headers=admin_headers)).status_code == 200
        assert (await client.patch("/api/v1/stores/status", headers=v_h, json={"is_online": True})).status_code == 200

        prod_res = await client.post(
            "/api/v1/vendor/products",
            headers=v_h,
            json={"custom_name_en": "Atta 5kg", "custom_name_hi": "आटा 5kg", "category": "Grocery", "unit": "5 kg", "price": 210.0, "mrp": 240.0, "stock_quantity": 10},
        )
        prod_id = prod_res.json()["id"]
        assert prod_res.json()["approval_status"] == "pending_review"
        assert (
            await client.post(
                f"/api/v1/admin/vendor-products/{prod_id}/review",
                headers=admin_headers,
                json={"status": "approved"},
            )
        ).status_code == 200

        rn_id = (
            await client.post(
                "/api/v1/runner/onboard",
                headers=rn_h,
                json={
                    "full_name": "Near Rider",
                    "vehicle_type": "Scooter",
                    "service_area_latitude": 26.8500,
                    "service_area_longitude": 80.9500,
                    "service_area_village": "Gomti Nagar",
                    "service_area_block": "Lucknow",
                    "service_area_district": "Lucknow",
                    "service_area_state": "Uttar Pradesh",
                    "service_area_pin_code": "226010",
                    "payout_method": "upi",
                    "upi_id": "near@oksbi",
                },
            )
        ).json()["id"]
        rf_id = (
            await client.post(
                "/api/v1/runner/onboard",
                headers=rf_h,
                json={
                    "full_name": "Far Rider",
                    "vehicle_type": "Motorcycle",
                    "service_area_latitude": 27.0500,  # ~22.6 km north (> 8 km)
                    "service_area_longitude": 80.9500,
                    "service_area_village": "Bakshi Ka Talab",
                    "service_area_block": "BKT",
                    "service_area_district": "Lucknow",
                    "service_area_state": "Uttar Pradesh",
                    "service_area_pin_code": "226201",
                    "payout_method": "upi",
                    "upi_id": "far@oksbi",
                },
            )
        ).json()["id"]
        for rid, hdr in ((rn_id, rn_h), (rf_id, rf_h)):
            assert (await client.post(f"/api/v1/admin/kyc/runner/{rid}/approve", headers=admin_headers)).status_code == 200
            assert (await client.patch("/api/v1/runner/status", headers=hdr, json={"is_online": True})).status_code == 200

        addr_id = (
            await client.post(
                "/api/v1/addresses",
                headers=c_h,
                json={
                    "title": "Home",
                    "recipient_name": "Lucknow Buyer",
                    "phone": c_phone,
                    "latitude": 26.8510,
                    "longitude": 80.9480,
                    "village": "Hazratganj",
                    "block": "Lucknow",
                    "district": "Lucknow",
                    "state": "Uttar Pradesh",
                    "pin_code": "226001",
                    "is_default": True,
                },
            )
        ).json()["id"]

        # Order 1: Vendor REJECT restores inventory from 8 back to 10 & exempts customer from strikes
        o1 = (
            await client.post(
                "/api/v1/orders",
                headers=c_h,
                json={"store_id": store_id, "delivery_address_id": addr_id, "payment_method": "COD", "items": [{"product_id": prod_id, "quantity": 2}]},
            )
        ).json()
        assert (
            await client.post(
                f"/api/v1/vendor/orders/{o1['id']}/action",
                headers=v_h,
                json={"action": "REJECT", "reason": "Damaged sack"},
            )
        ).status_code == 200
        async with AsyncSessionLocal() as db:
            o1_row = (await db.execute(select(Order).where(Order.id == o1["id"]))).scalars().first()
            p_row = (await db.execute(select(StoreProduct).where(StoreProduct.id == prod_id))).scalars().first()
            c_row = (await db.execute(select(User).where(User.id == o1_row.customer_id))).scalars().first()
            assert o1_row.status == "CANCELLED"
            assert o1_row.responsibility == "VENDOR"
            assert p_row.stock_quantity == 10
            assert int(getattr(c_row, "abusive_cancel_count", 0) or 0) == 0

        # Order 2: HANDOFF PIN verification & God-mode stock override & Return pickup geofencing
        o2 = (
            await client.post(
                "/api/v1/orders",
                headers=c_h,
                json={"store_id": store_id, "delivery_address_id": addr_id, "payment_method": "COD", "items": [{"product_id": prod_id, "quantity": 1}]},
            )
        ).json()
        o2_id = o2["id"]
        o2_otp = o2["delivery_otp"]
        assert (await client.post(f"/api/v1/vendor/orders/{o2_id}/action", headers=v_h, json={"action": "ACCEPT"})).status_code == 200
        assert (await client.post(f"/api/v1/vendor/orders/{o2_id}/action", headers=v_h, json={"action": "PACK"})).status_code == 200
        assert (await client.post(f"/api/v1/runner/jobs/{o2_id}/action", headers=rn_h, json={"action": "ACCEPT"})).status_code == 200

        # Wrong / missing handover PIN rejected (400)
        assert (
            await client.post(
                f"/api/v1/vendor/orders/{o2_id}/action",
                headers=v_h,
                json={"action": "HANDOFF", "handover_code": "0000"},
            )
        ).status_code == 400
        expected_pin = str(sum(ord(ch) * (idx + 1) for idx, ch in enumerate(rn_id)) % 9000 + 1000)
        assert (
            await client.post(
                f"/api/v1/vendor/orders/{o2_id}/action",
                headers=v_h,
                json={"action": "HANDOFF", "handover_code": expected_pin},
            )
        ).status_code == 200

        # Complete delivery
        assert (await client.post(f"/api/v1/runner/jobs/{o2_id}/action", headers=rn_h, json={"action": "OUT_FOR_DELIVERY"})).status_code == 200
        assert (
            await client.post(
                f"/api/v1/runner/jobs/{o2_id}/action",
                headers=rn_h,
                json={"action": "DELIVER", "delivery_otp": o2_otp, "cash_collected": True, "collection_mode": "CASH"},
            )
        ).status_code == 200

        # Admin God Mode stock override mutates StoreProduct.in_stock cleanly
        gm_res = await client.post(
            f"/api/v1/admin/orders/{o2_id}/god-mode/override-stock",
            headers=admin_headers,
            json={"product_id": prod_id, "is_available": False},
        )
        assert gm_res.status_code == 200
        async with AsyncSessionLocal() as db:
            p_after = (await db.execute(select(StoreProduct).where(StoreProduct.id == prod_id))).scalars().first()
            assert p_after.in_stock is False

        # Customer raises EXCHANGE / return request -> Admin approves unassigned pickup task -> only Near Rider sees & claims
        ret_res = await client.post(
            f"/api/v1/orders/{o2_id}/returns",
            headers=c_h,
            json={
                "product_id": prod_id,
                "quantity": 1,
                "request_type": "EXCHANGE",
                "complaint_subtype": "DAMAGED_PRODUCT",
                "reason": "Packet seal torn",
                "evidence_urls": ["https://example.com/torn.jpg"],
            },
        )
        assert ret_res.status_code == 201, ret_res.text
        ret_id = ret_res.json()["id"]

        dec_res = await client.post(
            f"/api/v1/admin/returns/{ret_id}/decision",
            headers=admin_headers,
            json={"decision": "APPROVED", "admin_notes": "Pickup verified torn pack", "responsibility": "VENDOR"},
        )
        assert dec_res.status_code == 200

        far_returns = await client.get("/api/v1/runner/returns", headers=rf_h)
        near_returns = await client.get("/api/v1/runner/returns", headers=rn_h)
        assert ret_id not in {r["id"] for r in far_returns.json()}
        assert ret_id in {r["id"] for r in near_returns.json()}

        assert (
            await client.post(
                f"/api/v1/runner/returns/{ret_id}/action",
                headers=rf_h,
                json={"action": "ACCEPT_PICKUP"},
            )
        ).status_code == 400
        assert (
            await client.post(
                f"/api/v1/runner/returns/{ret_id}/action",
                headers=rn_h,
                json={"action": "ACCEPT_PICKUP"},
            )
        ).status_code == 200


@pytest.mark.asyncio
async def test_pilot_seeder_181_items_and_safe_cleanup_preserves_production():
    """
    Verifies idempotent seeding of 181 pilot products across all 21 categories & 62 subcategories
    at arbitrary Indian coordinates, dry-run preview & confirmation guard, and 100% preservation of live rows.
    """
    async with AsyncSessionLocal() as db:
        await cleanup_pilot_data(
            db,
            pilot_tag="PILOT_V1",
            execute=True,
            confirm_cleanup=CONFIRMATION_PHRASE,
        )
        non_pilot_users_before = len((await db.execute(select(User.id).where(User.is_pilot == False))).scalars().all())
        non_pilot_stores_before = len((await db.execute(select(Store.id).where(Store.is_pilot == False))).scalars().all())

        summary_1 = await seed_pilot_marketplace(
            db,
            cluster_lat=19.0760,
            cluster_lng=72.8777,
            village="Powai",
            block="Andheri",
            district="Mumbai",
            state="Maharashtra",
            pin_code="400076",
            pilot_tag="PILOT_V1",
        )
        assert summary_1["products_seeded"] == 181
        assert summary_1["categories_covered"] == 21
        assert summary_1["subcategories_covered"] == 62
        assert summary_1["non_pilot_stores_preserved"] is True

        # Idempotent re-run produces identical 181 count without duplicate rows
        summary_2 = await seed_pilot_marketplace(
            db,
            cluster_lat=19.0760,
            cluster_lng=72.8777,
            village="Powai",
            block="Andheri",
            district="Mumbai",
            state="Maharashtra",
            pin_code="400076",
            pilot_tag="PILOT_V1",
        )
        assert summary_2["products_seeded"] == 181
        pilot_prod_count = len((await db.execute(select(StoreProduct.id).where(StoreProduct.is_pilot == True, StoreProduct.id.like("PILOT_%")))).scalars().all())
        assert pilot_prod_count == 181

        # Dry-run deletes nothing & matches full pilot tree
        dry = await cleanup_pilot_data(db, pilot_tag="PILOT_V1", execute=False)
        assert dry["mode"] == "DRY_RUN"
        assert dry["total_pilot_records_matched"] > 190
        assert dry["production_integrity_verified"] is True

        # Destructive execute without exact confirmation phrase is refused
        with pytest.raises(ValueError):
            await cleanup_pilot_data(db, pilot_tag="PILOT_V1", execute=True, confirm_cleanup="WRONG_PHRASE")

        # Execute cleanup & verify zero remaining pilot records and zero impact on live entities
        clean = await cleanup_pilot_data(
            db,
            pilot_tag="PILOT_V1",
            execute=True,
            confirm_cleanup=CONFIRMATION_PHRASE,
        )
        assert clean["mode"] == "EXECUTE"
        before_non_audit = {k: v for k, v in clean["preserved_before"].items() if k != "audit_logs"}
        after_non_audit = {k: v for k, v in clean["preserved_after"].items() if k != "audit_logs"}
        assert before_non_audit == after_non_audit
        assert clean["production_integrity_verified"] is True

        dry_after = await cleanup_pilot_data(db, pilot_tag="PILOT_V1", execute=False)
        assert dry_after["total_pilot_records_matched"] == 0

        non_pilot_users_after = len((await db.execute(select(User.id).where(User.is_pilot == False))).scalars().all())
        non_pilot_stores_after = len((await db.execute(select(Store.id).where(Store.is_pilot == False))).scalars().all())
        cats_after = len((await db.execute(select(Category.id))).scalars().all())
        glob_after = len((await db.execute(select(GlobalCatalogItem.id))).scalars().all())
        assert non_pilot_users_after == non_pilot_users_before
        assert non_pilot_stores_after == non_pilot_stores_before
        assert cats_after >= 21
        assert glob_after > 0
