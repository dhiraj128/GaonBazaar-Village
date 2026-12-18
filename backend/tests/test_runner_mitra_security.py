import asyncio
import json
import uuid
from datetime import datetime, timedelta, timezone

import pytest
from httpx import ASGITransport, AsyncClient
from sqlalchemy.future import select

from app.core.config import settings
from app.db.session import AsyncSessionLocal
from app.models.base import (
    Address,
    Order,
    OrderItem,
    PartnerLedgerAdjustment,
    PartnerPayout,
    ReturnRequest,
    Runner,
    Store,
    StoreProduct,
    User,
)
from tests.conftest import issue_and_verify_test_token, verify_test_partner_aadhaar


async def _create_approved_runner(
    client: AsyncClient,
    phone: str,
    full_name: str,
    *,
    lat: float = 25.9545,
    lng: float = 84.5440,
) -> tuple[dict, str]:
    headers = await issue_and_verify_test_token(client, phone, "runner")
    await verify_test_partner_aadhaar(client, headers, name=full_name)
    res = await client.post(
        "/api/v1/runner/onboard",
        headers=headers,
        json={
            "full_name": full_name,
            "vehicle_type": "Motorcycle",
            "vehicle_number": f"BR04M{phone[-4:]}",
            "upi_id": f"{phone}@oksbi",
            "service_area_latitude": lat,
            "service_area_longitude": lng,
            "service_area_village": "Ekma",
            "service_area_block": "Ekma",
            "service_area_district": "Saran",
            "service_area_state": "Bihar",
            "service_area_pin_code": "841208",
        },
    )
    assert res.status_code == 200, res.text
    adm_headers = {"X-Admin-Key": settings.ADMIN_API_KEY}
    me_res = await client.get("/api/v1/runner/me", headers=headers)
    assert me_res.status_code == 200
    r_id = me_res.json()["id"]
    app_res = await client.post(f"/api/v1/admin/runners/{r_id}/approve", headers=adm_headers)
    assert app_res.status_code == 200, app_res.text
    st_res = await client.patch("/api/v1/runner/status", json={"is_online": True}, headers=headers)
    assert st_res.status_code == 200, st_res.text
    return (await client.get("/api/v1/runner/me", headers=headers)).json(), headers


@pytest.mark.asyncio
async def test_concurrent_runner_return_pickup_claim_and_double_exchange_guard():
    """Two runners racing to claim a return pickup -> only 1 wins (200 vs 409). Double exchange deliver blocked."""
    from app.main import app

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        r1, h1 = await _create_approved_runner(client, "9711100001", "Runner Alpha")
        r2, h2 = await _create_approved_runner(client, "9711100002", "Runner Beta")

        async with AsyncSessionLocal() as db:
            uid_c = f"c_{uuid.uuid4().hex[:8]}"
            uid_v = f"v_{uuid.uuid4().hex[:8]}"
            st_id = f"st_{uuid.uuid4().hex[:8]}"
            addr_id = f"ad_{uuid.uuid4().hex[:8]}"
            prd_id = f"pr_{uuid.uuid4().hex[:8]}"
            ord_id = f"or_{uuid.uuid4().hex[:8]}"
            ret_id = f"rt_{uuid.uuid4().hex[:8]}"
            now = datetime.now(timezone.utc)

            db.add_all([
                User(id=uid_c, phone="9711100091", name="Cust One", role="customer", is_active=True),
                User(id=uid_v, phone="9711100092", name="Vend One", role="vendor", is_active=True),
                Address(
                    id=addr_id, user_id=uid_c, title="Home", recipient_name="Cust One", phone="9711100091",
                    latitude=25.9560, longitude=84.5460, village="Ekma", block="Ekma", district="Saran",
                ),
                Store(
                    id=st_id, owner_id=uid_v, shop_name="Saran Mega", owner_name="Vend One", category="Fashion",
                    latitude=25.9512, longitude=84.5398, village="Ekma", block="Ekma", district="Saran",
                    delivery_radius_km=8.0, is_approved=True, is_online=True,
                ),
                StoreProduct(
                    id=prd_id, store_id=st_id, custom_name_en="Cotton Kurta", custom_name_hi="कुर्ता",
                    category="Fashion", unit="1 pc", price=499.0, stock_quantity=5, in_stock=True,
                    variants_json=json.dumps([{"id": "var_L", "label": "L", "price": 499.0, "stock_quantity": 5, "in_stock": True}]),
                    image_url="https://example.com/kurta.png", approval_status="APPROVED",
                ),
                Order(
                    id=ord_id, customer_id=uid_c, store_id=st_id, vendor_id=uid_v, runner_id=r1["id"],
                    delivery_address_id=addr_id, status="DELIVERED", subtotal=499.0, delivery_fee=25.0,
                    platform_fee=3.0, total_amount=527.0, runner_payout=20.0, delivery_otp="1111",
                    placed_at=now - timedelta(hours=3), cancel_until=now - timedelta(hours=2, minutes=58),
                    delivered_at=now - timedelta(hours=2),
                ),
                ReturnRequest(
                    id=ret_id, order_id=ord_id, product_id=prd_id, customer_id=uid_c, store_id=st_id,
                    runner_id=None, request_type="EXCHANGE", reason="Size swap", status="APPROVED",
                    quantity=1, requested_variant_id="var_L", pickup_otp="2233", exchange_delivery_otp="4455",
                ),
            ])
            await db.commit()

        # Concurrent ACCEPT_PICKUP race
        res_a, res_b = await asyncio.gather(
            client.post(f"/api/v1/runner/returns/{ret_id}/action", json={"action": "ACCEPT_PICKUP"}, headers=h1),
            client.post(f"/api/v1/runner/returns/{ret_id}/action", json={"action": "ACCEPT_PICKUP"}, headers=h2),
        )
        codes = sorted([res_a.status_code, res_b.status_code])
        assert codes == [200, 409], f"Expected [200, 409], got {codes}: {res_a.text} | {res_b.text}"

        winner_h = h1 if res_a.status_code == 200 else h2
        loser_h = h2 if res_a.status_code == 200 else h1

        # Loser cannot complete pickup on claimed return task
        unauth_pickup = await client.post(
            f"/api/v1/runner/returns/{ret_id}/action",
            json={"action": "PICKUP_COMPLETE", "otp": "2233"},
            headers=loser_h,
        )
        assert unauth_pickup.status_code == 403

        ok_pickup = await client.post(
            f"/api/v1/runner/returns/{ret_id}/action",
            json={"action": "PICKUP_COMPLETE", "otp": "2233", "restock_item": False},
            headers=winner_h,
        )
        assert ok_pickup.status_code == 200

        # Duplicate PICKUP_COMPLETE must be rejected
        dup_pickup = await client.post(
            f"/api/v1/runner/returns/{ret_id}/action",
            json={"action": "PICKUP_COMPLETE", "otp": "2233"},
            headers=winner_h,
        )
        assert dup_pickup.status_code == 409

        # Concurrent EXCHANGE_DELIVERED must only decrement stock once!
        ex1, ex2 = await asyncio.gather(
            client.post(f"/api/v1/runner/returns/{ret_id}/action", json={"action": "EXCHANGE_DELIVERED", "otp": "4455"}, headers=winner_h),
            client.post(f"/api/v1/runner/returns/{ret_id}/action", json={"action": "EXCHANGE_DELIVERED", "otp": "4455"}, headers=winner_h),
        )
        assert sorted([ex1.status_code, ex2.status_code]) == [200, 409]

        async with AsyncSessionLocal() as db:
            prod = (await db.execute(select(StoreProduct).where(StoreProduct.id == prd_id))).scalars().first()
            assert prod.stock_quantity == 4
            variants = json.loads(prod.variants_json)
            assert variants[0]["stock_quantity"] == 4


@pytest.mark.asyncio
async def test_concurrent_delivery_completion_and_ist_financial_reconciliation():
    """Concurrent DELIVER cannot double-complete; historical earnings excluded from today_earnings; COD deposit reconciles CASH orders."""
    from app.main import app

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        r1, h1 = await _create_approved_runner(client, "9711100003", "Runner Gamma")
        r2, h2 = await _create_approved_runner(client, "9711100004", "Runner Delta")

        async with AsyncSessionLocal() as db:
            uid_c = f"c2_{uuid.uuid4().hex[:8]}"
            uid_v = f"v2_{uuid.uuid4().hex[:8]}"
            st_id = f"st2_{uuid.uuid4().hex[:8]}"
            addr_id = f"ad2_{uuid.uuid4().hex[:8]}"
            ord_cur = f"or_cur_{uuid.uuid4().hex[:6]}"
            ord_old = f"or_old_{uuid.uuid4().hex[:6]}"
            now = datetime.now(timezone.utc)

            db.add_all([
                User(id=uid_c, phone="9711100093", name="Cust Two", role="customer", is_active=True),
                User(id=uid_v, phone="9711100094", name="Vend Two", role="vendor", is_active=True),
                Address(
                    id=addr_id, user_id=uid_c, title="Home", recipient_name="Cust Two", phone="9711100093",
                    latitude=25.9560, longitude=84.5460, village="Ekma", block="Ekma", district="Saran",
                ),
                Store(
                    id=st_id, owner_id=uid_v, shop_name="Ekma Mart", owner_name="Vend Two", category="Grocery",
                    latitude=25.9512, longitude=84.5398, village="Ekma", block="Ekma", district="Saran",
                    delivery_radius_km=8.0, is_approved=True, is_online=True,
                ),
                Order(
                    id=ord_cur, customer_id=uid_c, store_id=st_id, vendor_id=uid_v, runner_id=r1["id"],
                    delivery_address_id=addr_id, status="OUT_FOR_DELIVERY", payment_method="COD", payment_status="PENDING",
                    collection_mode="CASH", subtotal=200.0, delivery_fee=25.0, platform_fee=3.0, total_amount=228.0,
                    runner_payout=20.0, delivery_otp="7788", placed_at=now - timedelta(minutes=25),
                    cancel_until=now - timedelta(minutes=23),
                ),
                Order(
                    id=ord_old, customer_id=uid_c, store_id=st_id, vendor_id=uid_v, runner_id=r1["id"],
                    delivery_address_id=addr_id, status="DELIVERED", payment_method="ONLINE", payment_status="PAID",
                    collection_mode="RAZORPAY", subtotal=300.0, delivery_fee=30.0, platform_fee=3.0, total_amount=333.0,
                    runner_payout=24.0, delivery_otp="8899", placed_at=now - timedelta(days=4),
                    cancel_until=now - timedelta(days=4) + timedelta(minutes=2),
                    delivered_at=now - timedelta(days=4) + timedelta(minutes=30),
                ),
                PartnerLedgerAdjustment(
                    id=f"adj_{uuid.uuid4().hex[:8]}", partner_type="runner", partner_id=r1["id"],
                    adjustment_type="MANUAL_DEDUCTION", amount=4.0, status="ACTIVE",
                    reason="Missing bag strap", created_at=now - timedelta(days=1),
                ),
                PartnerPayout(
                    id=f"pay_{uuid.uuid4().hex[:8]}", partner_type="runner", partner_id=r1["id"],
                    recipient_user_id=r1["user_id"], recipient_name=r1["full_name"], amount=10.0,
                    payment_method="UPI", transaction_reference=f"UTR_{uuid.uuid4().hex[:8]}",
                    payment_date=now - timedelta(days=1),
                ),
            ])
            await db.commit()

        # Runner 2 cannot inspect Runner 1's assigned order or chat messages or finances
        cross_chat = await client.get(f"/api/v1/orders/{ord_cur}/messages", headers=h2)
        assert cross_chat.status_code == 403
        cross_deliver = await client.post(
            f"/api/v1/runner/jobs/{ord_cur}/action",
            json={"action": "DELIVER", "delivery_otp": "7788", "cash_collected": True, "collection_mode": "CASH"},
            headers=h2,
        )
        assert cross_deliver.status_code == 403

        # Concurrent DELIVER by Runner 1: exactly 1 succeeds (200), duplicate gets 400 or 409
        d1, d2 = await asyncio.gather(
            client.post(f"/api/v1/runner/jobs/{ord_cur}/action", json={"action": "DELIVER", "delivery_otp": "7788", "cash_collected": True, "collection_mode": "CASH"}, headers=h1),
            client.post(f"/api/v1/runner/jobs/{ord_cur}/action", json={"action": "DELIVER", "delivery_otp": "7788", "cash_collected": True, "collection_mode": "CASH"}, headers=h1),
        )
        codes = sorted([d1.status_code, d2.status_code])
        assert codes[0] == 200 and codes[1] in (400, 409), f"Unexpected DELIVER race codes: {codes}"

        # Check financials: today_earnings = 20.0 (not 20+24=44!), net eligible = 20 + 24 - 4 = 40.0, unpaid = 30.0 (40 - 10 paid)
        fin = (await client.get("/api/v1/runner/finances", headers=h1)).json()
        me = (await client.get("/api/v1/runner/me", headers=h1)).json()
        assert fin["today_earnings"] == 20.0
        assert me["today_earnings"] == 20.0
        assert fin["total_delivery_earnings"] == 40.0
        assert fin["total_paid"] == 10.0
        assert fin["unpaid_balance"] == 30.0
        assert fin["cod_collected_total"] == 228.0
        assert fin["cash_collected_to_remit"] == 228.0

        # Runner Beta must NOT see Runner Gamma's earnings
        fin2 = (await client.get("/api/v1/runner/finances", headers=h2)).json()
        assert fin2["total_delivery_earnings"] == 0.0
        assert fin2["cod_collected_total"] == 0.0

        # COD Deposit reconciles the delivered CASH COD order cleanly without double counting
        adm_headers = {"X-Admin-Key": settings.ADMIN_API_KEY}
        dep = await client.post(
            "/api/v1/admin/settlements/cod-deposit",
            json={"runner_id": r1["id"], "amount": 228.0, "receipt_reference": f"HUB_{uuid.uuid4().hex[:6]}"},
            headers=adm_headers,
        )
        assert dep.status_code == 200, dep.text
        dep_data = dep.json()
        assert dep_data["orders_reconciled"] == 1
        assert dep_data["amount_cleared"] == 228.0
        assert dep_data["remaining_liability"] == 0.0

        fin_after = (await client.get("/api/v1/runner/finances", headers=h1)).json()
        assert fin_after["cod_remitted_total"] == 228.0
        assert fin_after["cash_collected_to_remit"] == 0.0


@pytest.mark.asyncio
async def test_runner_stage_aware_tracking_stale_gps_and_chat_compatibility():
    """Verify assigned-runner /tracking stage-1 & stage-2 routing, stale GPS suppression, and chat message/content/live-location parity."""
    from app.main import app

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        r1, h1 = await _create_approved_runner(client, "9711100005", "Runner Stage")
        _, h_other = await _create_approved_runner(client, "9711100006", "Runner Other")

        async with AsyncSessionLocal() as db:
            uid_c = f"c3_{uuid.uuid4().hex[:8]}"
            uid_v = f"v3_{uuid.uuid4().hex[:8]}"
            st_id = f"st3_{uuid.uuid4().hex[:8]}"
            addr_id = f"ad3_{uuid.uuid4().hex[:8]}"
            ord_id = f"or_trk_{uuid.uuid4().hex[:6]}"
            now = datetime.now(timezone.utc)

            db.add_all([
                User(id=uid_c, phone="9711100095", name="Cust Stage", role="customer", is_active=True),
                User(id=uid_v, phone="9711100096", name="Vend Stage", role="vendor", is_active=True),
                Address(
                    id=addr_id, user_id=uid_c, title="Home", recipient_name="Cust Stage", phone="9711100095",
                    latitude=25.9620, longitude=84.5520, village="Ekma", block="Ekma", district="Saran",
                ),
                Store(
                    id=st_id, owner_id=uid_v, shop_name="Ekma Kirana", owner_name="Vend Stage", category="Grocery",
                    latitude=25.9512, longitude=84.5398, village="Ekma", block="Ekma", district="Saran",
                    delivery_radius_km=8.0, is_approved=True, is_online=True,
                ),
                Order(
                    id=ord_id, customer_id=uid_c, store_id=st_id, vendor_id=uid_v, runner_id=r1["id"],
                    delivery_address_id=addr_id, status="RUNNER_ASSIGNED", payment_method="COD", payment_status="PENDING",
                    subtotal=180.0, delivery_fee=25.0, platform_fee=3.0, total_amount=208.0,
                    runner_payout=20.0, delivery_otp="5566", placed_at=now - timedelta(minutes=10),
                    cancel_until=now - timedelta(minutes=8),
                ),
            ])
            await db.commit()

        # Unassigned runner must remain blocked with 403
        assert (await client.get(f"/api/v1/orders/{ord_id}/tracking", headers=h_other)).status_code == 403

        # Pre-pickup Stage 1 tracking for assigned runner with fresh GPS -> runner -> store
        await client.put("/api/v1/runner/location", headers=h1, json={"latitude": 25.9535, "longitude": 84.5425})
        t_stage1 = (await client.get(f"/api/v1/orders/{ord_id}/tracking", headers=h1))
        assert t_stage1.status_code == 200, t_stage1.text
        d1 = t_stage1.json()
        assert d1["gps_status"] == "LIVE"
        assert d1["is_live_tracking_active"] is True
        assert d1["runner_latitude"] == pytest.approx(25.9535, abs=1e-4)
        assert d1["remaining_distance_km"] is not None

        # Jobs payload includes both store_phone (vendor) & customer_phone
        jobs = (await client.get("/api/v1/runner/jobs", headers=h1)).json()
        job = next(j for j in jobs if j["id"] == ord_id)
        assert job["store_phone"] == "9711100096"
        assert job["customer_phone"] == "9711100095"

        # Stale runner GPS (>120s old) must NOT be presented as live to runner
        async with AsyncSessionLocal() as db:
            robj = (await db.execute(select(Runner).where(Runner.id == r1["id"]))).scalars().first()
            robj.last_location_updated_at = datetime.now(timezone.utc) - timedelta(seconds=180)
            await db.commit()

        t_stale_runner = (await client.get(f"/api/v1/orders/{ord_id}/tracking", headers=h1)).json()
        assert t_stale_runner["gps_status"] == "STALE"
        assert t_stale_runner["is_live_tracking_active"] is False
        assert t_stale_runner["runner_latitude"] is None

        # Chat compatibility: accept both `message` and `content`, plus LIVE_LOCATION_START & LIVE_LOCATION replacement
        m_legacy = await client.post(f"/api/v1/orders/{ord_id}/messages", headers=h1, json={"message": "Arriving at store"})
        assert m_legacy.status_code == 201, m_legacy.text
        assert m_legacy.json()["content"] == "Arriving at store"
        assert m_legacy.json()["message"] == "Arriving at store"

        m_live1 = await client.post(
            f"/api/v1/orders/{ord_id}/messages",
            headers=h1,
            json={"message_type": "LIVE_LOCATION_START", "content": "Near Ekma Chowk", "latitude": 25.9530, "longitude": 84.5420, "location_title": "Near Ekma Chowk"},
        )
        assert m_live1.status_code == 201, m_live1.text

        m_live2 = await client.post(
            f"/api/v1/orders/{ord_id}/messages",
            headers=h1,
            json={"message": "LIVE_LOCATION_START:25.954000,84.543000|Ekma Station Road"},
        )
        assert m_live2.status_code == 201, m_live2.text
        assert m_live2.json()["latitude"] == pytest.approx(25.954, abs=1e-4)
        assert m_live2.json()["location_title"] == "Ekma Station Road"

        chat_list = (await client.get(f"/api/v1/orders/{ord_id}/messages", headers=h1)).json()
        active_live_pins = [m for m in chat_list if m["message_type"] in ("LIVE_LOCATION", "LIVE_LOCATION_START")]
        assert len(active_live_pins) == 1
        assert active_live_pins[0]["location_title"] == "Ekma Station Road"

