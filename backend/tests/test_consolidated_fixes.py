import pytest
from httpx import ASGITransport, AsyncClient
from sqlalchemy.future import select

from app.core.config import settings
from app.db.session import AsyncSessionLocal
from app.main import app
from app.models.base import GlobalCatalogItem, Notification, PartnerPayout, Store, StoreProduct
from app.services.catalog_service import (
    CUSTOMER_CATEGORY_GROUPS,
    ensure_categories_and_catalog_seeded,
)
from app.services.play_reviewer import REVIEWER_STORE_ID
from tests.conftest import issue_and_verify_test_token


@pytest.mark.asyncio
async def test_12_customer_category_groups_and_minapur_special_cleanup():
    async with AsyncSessionLocal() as db:
        rice_row = (
            await db.execute(select(GlobalCatalogItem).where(GlobalCatalogItem.id == "cat_rice"))
        ).scalars().first()
        assert rice_row is not None
        rice_row.name_en = "Basmati Rice (Minapur Special)"
        sp = (
            await db.execute(select(StoreProduct).where(StoreProduct.store_id == "str_01"))
        ).scalars().first()
        if sp:
            sp.custom_name_en = "Basmati Rice (Minapur Special)"
        await db.commit()
        await ensure_categories_and_catalog_seeded(db)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        cats_res = await client.get("/api/v1/categories")
        assert cats_res.status_code == 200
        cats = cats_res.json()
        assert len(cats) == 21
        groups_seen = {c.get("main_category_en") for c in cats if c.get("main_category_en")}
        expected_12 = {g["name_en"] for g in CUSTOMER_CATEGORY_GROUPS}
        assert len(expected_12) == 12
        assert groups_seen == expected_12

        by_id = {c["id"]: c for c in cats}
        for raw in ("Mobiles", "Laptops", "Electronics", "MobileAccessories", "Electrical"):
            assert by_id[raw]["main_category_en"] == "Electronics & Electricals"
        assert by_id["Snacks"]["main_category_en"] == "Grocery & Essentials"
        assert by_id["Food"]["main_category_en"] == "Food & Restaurants"
        assert by_id["Beauty"]["main_category_en"] == "Beauty & Personal Care"
        assert by_id["PersonalCare"]["main_category_en"] == "Beauty & Personal Care"

        glob = (await client.get("/api/v1/catalog/global")).json()
        assert all("minapur special" not in (item.get("name_en") or "").lower() for item in glob)


@pytest.mark.asyncio
async def test_repeat_orders_consistency_with_winding_road_detours(monkeypatch):
    """
    Reproduces and verifies fix for repeat-order serviceability bug:
    Store str_02 is ~6.56 km straight-line from (26.2650, 85.3200), within 8.0 km radius,
    even if an external road-route call would return 13.68 km. At least 3 consecutive COD
    orders + serviceability checks must succeed consistently without breaking 8km geofence.
    """
    import app.services.geo_service as geo_mod

    async def _winding_road_mock(*args, **kwargs):
        return 13.68, "estimated_road_route"

    monkeypatch.setattr(geo_mod, "calculate_road_route_distance", _winding_road_mock)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        c_headers = await issue_and_verify_test_token(client, "9800000000", "customer")
        monkeypatch.setattr(settings, "ENVIRONMENT", "production")
        monkeypatch.setattr(settings, "TESTING", False)
        stores = (
            await client.get("/api/v1/stores/nearby?latitude=26.2650&longitude=85.3200&radius_km=8.0")
        ).json()
        str02 = next((s for s in stores if s["id"] == "str_02"), None)
        assert str02 is not None
        assert str02["distance_km"] <= 8.0

        addr_res = await client.post(
            "/api/v1/addresses",
            headers=c_headers,
            json={
                "recipient_name": "Repeat Buyer",
                "phone": "9800000000",
                "village": "Chaturshi",
                "landmark": "Near School",
                "latitude": 26.2650,
                "longitude": 85.3200,
                "is_default": True,
            },
        )
        assert addr_res.status_code == 201
        addr_id = addr_res.json()["id"]

        prods = (await client.get("/api/v1/stores/str_02/products")).json()
        assert len(prods) >= 1
        prod_id = prods[0]["id"]

        # Ensure str_02 stock suffices for 3 orders
        async with AsyncSessionLocal() as db:
            sp_row = (await db.execute(select(StoreProduct).where(StoreProduct.id == prod_id))).scalars().first()
            if sp_row:
                sp_row.stock_quantity = 200
                sp_row.in_stock = True
            await db.commit()

        placed_ids = []
        for idx in range(3):
            serv = await client.post(
                "/api/v1/addresses/serviceability/check",
                json={"latitude": 26.2650, "longitude": 85.3200, "store_id": "str_02"},
            )
            assert serv.status_code == 200
            assert serv.json()["is_serviceable"] is True

            sync_res = await client.post(
                "/api/v1/cart/sync",
                json={
                    "store_id": "str_02",
                    "delivery_latitude": 26.2650,
                    "delivery_longitude": 85.3200,
                    "payment_method": "COD",
                    "items": [{"product_id": prod_id, "quantity": 1}],
                },
            )
            assert sync_res.status_code == 200
            assert sync_res.json()["is_serviceable"] is True

            ord_res = await client.post(
                "/api/v1/orders",
                headers=c_headers,
                json={
                    "store_id": "str_02",
                    "delivery_address_id": addr_id,
                    "payment_method": "COD",
                    "idempotency_key": f"repeat-test-{idx}-{addr_id}",
                    "items": [{"product_id": prod_id, "quantity": 1}],
                },
            )
            assert ord_res.status_code == 201, ord_res.text
            placed_ids.append(ord_res.json()["id"])

        assert len(set(placed_ids)) == 3

        # Duplicate tap with same idempotency_key replays cleanly without creating 4th order
        dup_res = await client.post(
            "/api/v1/orders",
            headers=c_headers,
            json={
                "store_id": "str_02",
                "delivery_address_id": addr_id,
                "payment_method": "COD",
                "idempotency_key": f"repeat-test-2-{addr_id}",
                "items": [{"product_id": prod_id, "quantity": 1}],
            },
        )
        assert dup_res.status_code in (200, 201)
        assert dup_res.json()["id"] == placed_ids[2]

        # Real 8.0 km geofence still enforced (> 8.0 km straight-line rejected)
        far_serv = await client.post(
            "/api/v1/addresses/serviceability/check",
            json={"latitude": 25.6000, "longitude": 85.1000, "store_id": "str_02"},
        )
        assert far_serv.status_code == 200
        assert far_serv.json()["is_serviceable"] is False


@pytest.mark.asyncio
async def test_reviewer_demo_online_payment_scenarios_and_strict_isolation(monkeypatch):
    monkeypatch.setenv("PLAY_STORE_REVIEW_ENABLED", "true")
    monkeypatch.setenv("PLAY_REVIEW_SHARED_PHONE", "6000077001")
    monkeypatch.setenv("PLAY_REVIEW_SHARED_CODE", "192837")

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        # 1. Real production user gets HTTP 403 on reviewer demo endpoint
        prod_headers = await issue_and_verify_test_token(client, "9800000000", "customer")
        monkeypatch.setattr(settings, "ENVIRONMENT", "production")
        monkeypatch.setattr(settings, "TESTING", False)
        forbid_res = await client.post(
            "/api/v1/payments/reviewer-demo/simulate",
            headers=prod_headers,
            json={"order_id": "non_rev_order", "outcome": "SUCCESS"},
        )
        assert forbid_res.status_code == 403

        # 2. Authenticate reviewer customer
        s_res = await client.post("/api/v1/auth/otp/send", json={"phone": "6000077001", "role": "customer"})
        v_res = await client.post(
            "/api/v1/auth/otp/verify",
            json={"phone": "6000077001", "otp": "192837", "session_id": s_res.json()["session_id"], "role": "customer"},
        )
        assert v_res.status_code == 200, v_res.text
        v_data = v_res.json()
        assert v_data["user"]["is_reviewer"] is True
        rev_headers = {"Authorization": f"Bearer {v_data['access_token']}"}

        addrs = (await client.get("/api/v1/addresses", headers=rev_headers)).json()
        prods = (await client.get(f"/api/v1/stores/{REVIEWER_STORE_ID}/products", headers=rev_headers)).json()
        addr_id = addrs[0]["id"]
        simple_prod = next((p for p in prods if not (p.get("variants") or [])), prods[0])
        sample_item = {"product_id": simple_prod["id"], "quantity": 1}
        if simple_prod.get("variants"):
            sample_item["variant_id"] = simple_prod["variants"][0]["id"]

        # Place order 1 -> PENDING -> FAILED -> retry SUCCESS -> genuine notification created
        o1 = (
            await client.post(
                "/api/v1/orders",
                headers=rev_headers,
                json={
                    "store_id": REVIEWER_STORE_ID,
                    "delivery_address_id": addr_id,
                    "payment_method": "ONLINE",
                    "payment_submethod": "UPI_PHONEPE",
                    "items": [sample_item],
                },
            )
        ).json()
        pend = await client.post(
            "/api/v1/payments/reviewer-demo/simulate",
            headers=rev_headers,
            json={"order_id": o1["id"], "outcome": "PENDING", "payment_submethod": "UPI", "upi_app": "PhonePe"},
        )
        assert pend.status_code == 200 and pend.json()["payment_status"] == "PENDING_VERIFICATION"

        fail = await client.post(
            "/api/v1/payments/reviewer-demo/simulate",
            headers=rev_headers,
            json={"order_id": o1["id"], "outcome": "FAILED", "payment_submethod": "CARD"},
        )
        assert fail.status_code == 200 and fail.json()["payment_status"] == "FAILED"

        succ = await client.post(
            "/api/v1/payments/reviewer-demo/simulate",
            headers=rev_headers,
            json={"order_id": o1["id"], "outcome": "SUCCESS", "payment_submethod": "UPI", "upi_app": "Google Pay"},
        )
        assert succ.status_code == 200
        assert succ.json()["payment_status"] == "PAID"
        assert succ.json()["order_status"] == "CONFIRMED"

        # Place order 2 -> CANCELLED
        o2 = (
            await client.post(
                "/api/v1/orders",
                headers=rev_headers,
                json={
                    "store_id": REVIEWER_STORE_ID,
                    "delivery_address_id": addr_id,
                    "payment_method": "ONLINE",
                    "items": [sample_item],
                },
            )
        ).json()
        canc = await client.post(
            "/api/v1/payments/reviewer-demo/simulate",
            headers=rev_headers,
            json={"order_id": o2["id"], "outcome": "CANCELLED", "payment_submethod": "NETBANKING"},
        )
        assert canc.status_code == 200
        assert canc.json()["order_status"] == "CANCELLED"
        assert canc.json()["payment_status"] == "FAILED"

        # Verify zero real PartnerPayout created and genuine notifications exist
        notifs = (await client.get("/api/v1/notifications", headers=rev_headers)).json()
        assert len(notifs) >= 3
        async with AsyncSessionLocal() as db:
            payouts = (await db.execute(select(PartnerPayout))).scalars().all()
            assert all(not str(p.notes or "").startswith("rev_demo") for p in payouts)
