from datetime import datetime, timedelta, timezone
import math
import secrets
import pytest
from httpx import AsyncClient, ASGITransport
from sqlalchemy.future import select

from app.main import app
from app.db.session import AsyncSessionLocal
from app.models.base import AppConfig, Order, Store, StoreProduct, User, Address
from app.services.pricing_service import (
    calculate_delivery_fee,
    calculate_runner_payout,
)
from tests.conftest import issue_and_verify_test_token


def _lat_for_km(base_lat: float, km: float) -> float:
    """Returns a latitude roughly `km` away north of `base_lat`."""
    return round(base_lat + (km / 111.195), 6)


async def _setup_offer_fixture(
    client: AsyncClient,
    *,
    item_price: float = 100.0,
    distance_km: float = 2.5,
    cust_phone: str | None = None,
):
    suffix = str(secrets.randbelow(899999) + 100000)
    phone = cust_phone or f"9844{suffix}"
    headers = await issue_and_verify_test_token(client, phone=phone, role="customer", name="Offer Tester")

    async with AsyncSessionLocal() as db:
        u = (await db.execute(select(User).where(User.phone == phone))).scalars().first()
        st = (await db.execute(select(Store).where(Store.is_online == True, Store.is_approved == True))).scalars().first()
        assert st is not None, "Expected an active approved store in seeded test DB"
        base_lat = float(st.latitude)
        base_lon = float(st.longitude)
        dest_lat = _lat_for_km(base_lat, distance_km)

        prod_id = f"prod_offer_{suffix}"
        prod = StoreProduct(
            id=prod_id,
            store_id=st.id,
            custom_name_en=f"Offer Test Pack {suffix}",
            custom_name_hi=f"ऑफर टेस्ट पैक {suffix}",
            category="Groceries",
            price=round(item_price, 2),
            vendor_price=round(item_price, 2),
            customer_price=round(item_price, 2),
            display_price=round(item_price, 2),
            mrp=round(item_price + 20.0, 2),
            unit="1 kg",
            image_url="https://example.com/test.png",
            stock_quantity=50,
            in_stock=True,
            approval_status="approved",
        )
        addr = Address(
            id=f"addr_offer_{suffix}",
            user_id=u.id,
            title="Home",
            recipient_name="Offer Tester",
            phone=phone,
            village="Test Village",
            block="Test Block",
            district="Test District",
            state="Bihar",
            pin_code="843128",
            latitude=dest_lat,
            longitude=base_lon,
            is_default=True,
            is_deleted=False,
        )
        db.add_all([prod, addr])
        await db.commit()
        return {
            "headers": headers,
            "user_id": u.id,
            "phone": phone,
            "store_id": st.id,
            "product_id": prod_id,
            "address_id": addr.id,
            "dest_lat": dest_lat,
            "dest_lon": base_lon,
        }


async def _set_app_config(**kwargs):
    async with AsyncSessionLocal() as db:
        row = (await db.execute(select(AppConfig).where(AppConfig.id == 1))).scalars().first()
        if row is None:
            row = AppConfig(id=1)
            db.add(row)
        for k, v in kwargs.items():
            setattr(row, k, v)
        await db.commit()


async def _create_prior_order(
    *,
    customer_id: str,
    store_id: str,
    address_id: str,
    phone: str,
    status: str,
    payment_method: str,
    payment_status: str,
):
    now = datetime.now(timezone.utc)
    async with AsyncSessionLocal() as db:
        o = Order(
            id=f"ord_hist_{secrets.token_hex(6)}",
            customer_id=customer_id,
            store_id=store_id,
            delivery_address_id=address_id,
            delivery_phone=phone,
            status=status,
            payment_method=payment_method,
            payment_status=payment_status,
            subtotal=150.0,
            delivery_fee=20.0,
            platform_fee=5.0,
            total_amount=175.0,
            delivery_otp="1234",
            placed_at=now - timedelta(days=1),
            cancel_until=now - timedelta(days=1) + timedelta(seconds=120),
        )
        db.add(o)
        await db.commit()


@pytest.mark.asyncio
async def test_get_app_config_defaults_and_end_date():
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        resp = await client.get("/api/v1/app-config")
        assert resp.status_code == 200
        cfg = resp.json()
        assert cfg["launch_offer_active"] is True
        assert cfg["launch_offer_end_date"] is None
        assert cfg["platform_fee"] == 5.0
        assert cfg["max_free_delivery_km"] == 3.0
        assert cfg["first_order_free_min"] == 99.0
        assert cfg["free_delivery_2km_min"] == 199.0
        assert cfg["free_delivery_3km_min"] == 299.0
        assert cfg["banner_badge"] == "GRAND LAUNCH OFFER • LIMITED TIME"
        assert cfg["banner_headline"] == "FREE Delivery on Your 1st Order (₹99+)"
        assert "₹199+" in cfg["banner_subtext"] and "₹299+" in cfg["banner_subtext"]

        # Past ISO end date automatically disables launch offer
        past = (datetime.now(timezone.utc) - timedelta(days=2)).date().isoformat()
        await _set_app_config(launch_offer_active=True, launch_offer_end_date=past)
        r_past = await client.get("/api/v1/app-config")
        assert r_past.status_code == 200
        assert r_past.json()["launch_offer_active"] is False

        # Future ISO end date keeps it enabled
        future = (datetime.now(timezone.utc) + timedelta(days=5)).date().isoformat()
        await _set_app_config(launch_offer_active=True, launch_offer_end_date=future)
        r_fut = await client.get("/api/v1/app-config")
        assert r_fut.status_code == 200
        assert r_fut.json()["launch_offer_active"] is True


@pytest.mark.asyncio
async def test_launch_offer_scenario_1_first_order_99_at_2_5km():
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        fx = await _setup_offer_fixture(client, item_price=100.0, distance_km=2.5)
        # Cart quote
        q = await client.post(
            "/api/v1/cart/sync",
            headers=fx["headers"],
            json={
                "store_id": fx["store_id"],
                "delivery_latitude": fx["dest_lat"],
                "delivery_longitude": fx["dest_lon"],
                "items": [{"product_id": fx["product_id"], "quantity": 1}],
                "payment_method": "ONLINE",
            },
        )
        assert q.status_code == 200, q.text
        data = q.json()
        assert data["delivery_fee"] == 0.0
        assert data["original_delivery_fee"] == 20.0
        assert data["platform_fee"] == 5.0
        assert data["offer_tag"] == "FIRST_ORDER_FREE"
        assert data["free_delivery_threshold"] == 99.0
        assert data["is_first_order"] is True
        assert data["total_amount"] == 105.0

        # Order creation preserves original_delivery_fee, offer_tag, and runner payout
        ord_res = await client.post(
            "/api/v1/orders",
            headers=fx["headers"],
            json={
                "store_id": fx["store_id"],
                "delivery_address_id": fx["address_id"],
                "items": [{"product_id": fx["product_id"], "quantity": 1}],
                "payment_method": "ONLINE",
            },
        )
        assert ord_res.status_code == 201, ord_res.text
        order = ord_res.json()
        assert order["delivery_fee"] == 0.0
        assert order["original_delivery_fee"] == 20.0
        assert order["platform_fee"] == 5.0
        assert order["offer_tag"] == "FIRST_ORDER_FREE"
        assert order["total_amount"] == 105.0
        assert order["runner_payout"] == calculate_runner_payout(order["distance_km"])

        # Razorpay payment endpoint must NOT overwrite Launch Offer ₹0 delivery_fee
        pay_res = await client.post(
            "/api/v1/payments/razorpay/order",
            headers=fx["headers"],
            json={"order_id": order["id"]},
        )
        assert pay_res.status_code == 200, pay_res.text
        assert pay_res.json()["amount"] == 10500


@pytest.mark.asyncio
async def test_launch_offer_scenario_2_repeat_199_at_1_5km():
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        fx = await _setup_offer_fixture(client, item_price=199.0, distance_km=1.5)
        await _create_prior_order(
            customer_id=fx["user_id"],
            store_id=fx["store_id"],
            address_id=fx["address_id"],
            phone=fx["phone"],
            status="DELIVERED",
            payment_method="ONLINE",
            payment_status="PAID",
        )
        q = await client.post(
            "/api/v1/cart/sync",
            headers=fx["headers"],
            json={
                "store_id": fx["store_id"],
                "delivery_latitude": fx["dest_lat"],
                "delivery_longitude": fx["dest_lon"],
                "items": [{"product_id": fx["product_id"], "quantity": 1}],
                "payment_method": "ONLINE",
            },
        )
        assert q.status_code == 200, q.text
        data = q.json()
        assert data["is_first_order"] is False
        assert data["delivery_fee"] == 0.0
        assert data["original_delivery_fee"] == 15.0
        assert data["platform_fee"] == 5.0
        assert data["offer_tag"] == "LAUNCH_FREE_2KM"
        assert data["free_delivery_threshold"] == 199.0
        assert data["total_amount"] == 204.0


@pytest.mark.asyncio
async def test_launch_offer_scenario_3_repeat_299_at_2_8km():
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        fx = await _setup_offer_fixture(client, item_price=299.0, distance_km=2.8)
        await _create_prior_order(
            customer_id=fx["user_id"],
            store_id=fx["store_id"],
            address_id=fx["address_id"],
            phone=fx["phone"],
            status="DELIVERED",
            payment_method="ONLINE",
            payment_status="PAID",
        )
        q = await client.post(
            "/api/v1/cart/sync",
            headers=fx["headers"],
            json={
                "store_id": fx["store_id"],
                "delivery_latitude": fx["dest_lat"],
                "delivery_longitude": fx["dest_lon"],
                "items": [{"product_id": fx["product_id"], "quantity": 1}],
                "payment_method": "ONLINE",
            },
        )
        assert q.status_code == 200, q.text
        data = q.json()
        assert data["delivery_fee"] == 0.0
        assert data["original_delivery_fee"] == 20.0
        assert data["platform_fee"] == 5.0
        assert data["offer_tag"] == "LAUNCH_FREE_3KM"
        assert data["free_delivery_threshold"] == 299.0
        assert data["total_amount"] == 304.0


@pytest.mark.asyncio
async def test_launch_offer_scenario_4_repeat_150_at_1_5km_pays_base_fee():
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        fx = await _setup_offer_fixture(client, item_price=150.0, distance_km=1.5)
        await _create_prior_order(
            customer_id=fx["user_id"],
            store_id=fx["store_id"],
            address_id=fx["address_id"],
            phone=fx["phone"],
            status="DELIVERED",
            payment_method="COD",
            payment_status="PAID",
        )
        q = await client.post(
            "/api/v1/cart/sync",
            headers=fx["headers"],
            json={
                "store_id": fx["store_id"],
                "delivery_latitude": fx["dest_lat"],
                "delivery_longitude": fx["dest_lon"],
                "items": [{"product_id": fx["product_id"], "quantity": 1}],
                "payment_method": "ONLINE",
            },
        )
        assert q.status_code == 200, q.text
        data = q.json()
        assert data["delivery_fee"] == 15.0
        assert data["original_delivery_fee"] == 15.0
        assert data["platform_fee"] == 5.0
        assert data["offer_tag"] is None
        assert data["free_delivery_threshold"] == 199.0
        assert data["total_amount"] == 170.0


@pytest.mark.asyncio
async def test_launch_offer_scenario_5_over_3km_pays_base_fee():
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        fx = await _setup_offer_fixture(client, item_price=500.0, distance_km=5.5)
        q = await client.post(
            "/api/v1/cart/sync",
            headers=fx["headers"],
            json={
                "store_id": fx["store_id"],
                "delivery_latitude": fx["dest_lat"],
                "delivery_longitude": fx["dest_lon"],
                "items": [{"product_id": fx["product_id"], "quantity": 1}],
                "payment_method": "ONLINE",
            },
        )
        assert q.status_code == 200, q.text
        data = q.json()
        expected_base = calculate_delivery_fee(data["distance_km"])
        assert expected_base == 25.0
        assert data["delivery_fee"] == 25.0
        assert data["original_delivery_fee"] == 25.0
        assert data["platform_fee"] == 5.0
        assert data["offer_tag"] is None
        assert data["free_delivery_threshold"] is None
        assert data["total_amount"] == 530.0


@pytest.mark.asyncio
async def test_launch_offer_scenario_6_disabled_charges_base_fee():
    await _set_app_config(launch_offer_active=False, launch_offer_end_date=None)
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        fx = await _setup_offer_fixture(client, item_price=350.0, distance_km=1.5)
        q = await client.post(
            "/api/v1/cart/sync",
            headers=fx["headers"],
            json={
                "store_id": fx["store_id"],
                "delivery_latitude": fx["dest_lat"],
                "delivery_longitude": fx["dest_lon"],
                "items": [{"product_id": fx["product_id"], "quantity": 1}],
                "payment_method": "ONLINE",
            },
        )
        assert q.status_code == 200, q.text
        data = q.json()
        assert data["launch_offer_active"] is False
        assert data["delivery_fee"] == 15.0
        assert data["original_delivery_fee"] == 15.0
        assert data["platform_fee"] == 5.0
        assert data["offer_tag"] is None
        assert data["free_delivery_threshold"] is None
        assert data["total_amount"] == 370.0


@pytest.mark.asyncio
async def test_cancelled_failed_unpaid_do_not_consume_first_order_and_phone_matches():
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        fx = await _setup_offer_fixture(client, item_price=120.0, distance_km=2.2)
        for st, pm, ps in (
            ("CANCELLED", "ONLINE", "FAILED"),
            ("CANCELLED", "COD", "PENDING"),
            ("PLACED", "ONLINE", "PENDING"),
            ("FAILED", "ONLINE", "FAILED"),
        ):
            await _create_prior_order(
                customer_id=fx["user_id"],
                store_id=fx["store_id"],
                address_id=fx["address_id"],
                phone=fx["phone"],
                status=st,
                payment_method=pm,
                payment_status=ps,
            )

        q1 = await client.post(
            "/api/v1/cart/sync",
            headers=fx["headers"],
            json={
                "store_id": fx["store_id"],
                "delivery_latitude": fx["dest_lat"],
                "delivery_longitude": fx["dest_lon"],
                "items": [{"product_id": fx["product_id"], "quantity": 1}],
                "payment_method": "ONLINE",
            },
        )
        assert q1.status_code == 200
        assert q1.json()["is_first_order"] is True
        assert q1.json()["offer_tag"] == "FIRST_ORDER_FREE"

        # Now add a paid order on a DIFFERENT user_id sharing the SAME 10-digit phone number
        other_user_id = f"usr_samephone_{secrets.token_hex(4)}"
        async with AsyncSessionLocal() as db:
            db.add(User(id=other_user_id, phone="9111222333", name="Alt Account", role="customer"))
            await db.commit()
        await _create_prior_order(
            customer_id=other_user_id,
            store_id=fx["store_id"],
            address_id=fx["address_id"],
            phone=f"+91{fx['phone']}",
            status="DELIVERED",
            payment_method="ONLINE",
            payment_status="PAID",
        )
        q2 = await client.post(
            "/api/v1/cart/sync",
            headers=fx["headers"],
            json={
                "store_id": fx["store_id"],
                "delivery_latitude": fx["dest_lat"],
                "delivery_longitude": fx["dest_lon"],
                "items": [{"product_id": fx["product_id"], "quantity": 1}],
                "payment_method": "ONLINE",
            },
        )
        assert q2.status_code == 200
        assert q2.json()["is_first_order"] is False
        assert q2.json()["offer_tag"] is None
        assert q2.json()["delivery_fee"] == 20.0
        assert q2.json()["platform_fee"] == 5.0
