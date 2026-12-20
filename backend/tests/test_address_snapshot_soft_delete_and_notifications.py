import os
import uuid
from datetime import datetime, timedelta, timezone

import pytest
from httpx import ASGITransport, AsyncClient
from sqlalchemy.future import select

from app.core.security import create_access_token
from app.db.session import AsyncSessionLocal
from app.main import app
from app.models.base import Address, Notification, Order, Runner, Store, StoreProduct, User


@pytest.mark.asyncio
async def test_address_snapshot_edit_isolation_and_soft_delete_to_zero():
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        await _run_address_snapshot_lifecycle(client)


async def _run_address_snapshot_lifecycle(client: AsyncClient):
    """
    Industry-standard address lifecycle:
    1. Create two addresses (addr_old default + addr_new).
    2. Place 2 historical orders (1 DELIVERED, 1 CANCELLED) + 1 active order (OUT_FOR_DELIVERY) using addr_old.
    3. Edit addr_old -> verify ALL 3 order snapshots (API + tracking) remain strictly frozen at original values.
    4. Delete default addr_old -> succeeds 204, soft-deleted, addr_new auto-promoted to default,
       list excludes addr_old, active/past order snapshots & runner tracking pin stay untouched.
    5. Delete last remaining addr_new -> succeeds 204 cleanly down to Saved (0).
    6. Verify creating a new order with a soft-deleted address is rejected (404).
    """
    tag = uuid.uuid4().hex[:8]
    cust_phone = f"91{uuid.uuid4().int % 100000000:08d}"
    vend_phone = f"92{uuid.uuid4().int % 100000000:08d}"
    runn_phone = f"93{uuid.uuid4().int % 100000000:08d}"

    async with AsyncSessionLocal() as db:
        customer = User(
            id=str(uuid.uuid4()),
            phone=cust_phone,
            name="Snapshot Customer",
            role="customer",
            is_active=True,
        )
        vendor = User(
            id=str(uuid.uuid4()),
            phone=vend_phone,
            name="Snapshot Vendor",
            role="vendor",
            is_active=True,
        )
        runner_user = User(
            id=str(uuid.uuid4()),
            phone=runn_phone,
            name="Snapshot Runner",
            role="runner",
            is_active=True,
        )
        db.add_all([customer, vendor, runner_user])
        await db.flush()

        store = Store(
            id=str(uuid.uuid4()),
            owner_id=vendor.id,
            shop_name=f"Snap Kirana {tag}",
            owner_name="Snapshot Vendor",
            category="Grocery",
            latitude=26.3250,
            longitude=85.2640,
            village="Chatursi",
            landmark="Main Chowk",
            block="Minapur",
            district="Muzaffarpur",
            state="Bihar",
            pin_code="843128",
            is_approved=True,
            is_online=True,
            delivery_radius_km=8.0,
        )
        runner = Runner(
            id=str(uuid.uuid4()),
            user_id=runner_user.id,
            full_name="Snapshot Runner",
            vehicle_type="BIKE",
            vehicle_number="BR06AA1234",
            is_approved=True,
            is_online=True,
            current_latitude=26.3248,
            current_longitude=85.2638,
            last_location_updated_at=datetime.now(timezone.utc),
            service_area_latitude=26.3250,
            service_area_longitude=85.2640,
            service_radius_km=8.0,
        )
        db.add_all([store, runner])
        await db.flush()

        product = StoreProduct(
            id=str(uuid.uuid4()),
            store_id=store.id,
            custom_name_en="Rice 1 kg",
            custom_name_hi="चावल 1 किलो",
            category="Grocery",
            unit="1 kg",
            price=60.0,
            vendor_price=55.0,
            customer_price=60.0,
            mrp=70.0,
            image_url="https://example.com/rice.png",
            in_stock=True,
            stock_quantity=50,
            approval_status="APPROVED",
        )
        db.add(product)
        await db.commit()

        cust_id, vend_id, runn_uid = customer.id, vendor.id, runner_user.id
        store_id, runner_id, product_id = store.id, runner.id, product.id

    cust_headers = {"Authorization": f"Bearer {create_access_token({'sub': cust_id, 'role': 'customer'})}"}
    vend_headers = {"Authorization": f"Bearer {create_access_token({'sub': vend_id, 'role': 'vendor'})}"}
    runn_headers = {"Authorization": f"Bearer {create_access_token({'sub': runn_uid, 'role': 'runner'})}"}

    # 1. Create two addresses
    r1 = await client.post(
        "/api/v1/addresses",
        headers=cust_headers,
        json={
            "title": "Home",
            "recipient_name": "Original Name",
            "phone": cust_phone,
            "latitude": 26.32455,
            "longitude": 85.26390,
            "village": "Chatursi",
            "landmark": "Old Peepal Tree",
            "panchayat": "Chatursi GP",
            "block": "Minapur",
            "district": "Muzaffarpur",
            "state": "Bihar",
            "pin_code": "843128",
            "is_default": True,
        },
    )
    assert r1.status_code == 201, r1.text
    addr_old_id = r1.json()["id"]

    r2 = await client.post(
        "/api/v1/addresses",
        headers=cust_headers,
        json={
            "title": "Shop",
            "recipient_name": "Backup Shop",
            "phone": cust_phone,
            "latitude": 26.32600,
            "longitude": 85.26500,
            "village": "Tengrari",
            "landmark": "Bus Stand",
            "panchayat": "Tengrari GP",
            "block": "Minapur",
            "district": "Muzaffarpur",
            "state": "Bihar",
            "pin_code": "843128",
            "is_default": False,
        },
    )
    assert r2.status_code == 201, r2.text
    addr_new_id = r2.json()["id"]

    # 2. Place 3 orders using addr_old_id (2 past + 1 active)
    order_ids = []
    for idx in range(3):
        ro = await client.post(
            "/api/v1/orders",
            headers={**cust_headers, "Idempotency-Key": f"snap-idem-{tag}-{idx}"},
            json={
                "store_id": store_id,
                "delivery_address_id": addr_old_id,
                "payment_method": "COD",
                "items": [{"product_id": product_id, "quantity": 1}],
            },
        )
        assert ro.status_code == 201, ro.text
        order_ids.append(ro.json()["id"])

    past_delivered_id, past_cancelled_id, active_order_id = order_ids

    # Verify customer AND vendor received real Order Placed notifications
    async with AsyncSessionLocal() as db:
        cust_notifs = (
            await db.execute(select(Notification).where(Notification.user_id == cust_id))
        ).scalars().all()
        vend_notifs = (
            await db.execute(select(Notification).where(Notification.user_id == vend_id))
        ).scalars().all()
        assert len(cust_notifs) >= 3
        assert len(vend_notifs) >= 3

        # Mark 2 past orders + assign runner to active order
        o_del = (await db.execute(select(Order).where(Order.id == past_delivered_id))).scalars().first()
        o_del.status = "DELIVERED"
        o_del.delivered_at = datetime.now(timezone.utc) - timedelta(days=2)
        o_can = (await db.execute(select(Order).where(Order.id == past_cancelled_id))).scalars().first()
        o_can.status = "CANCELLED"
        o_act = (await db.execute(select(Order).where(Order.id == active_order_id))).scalars().first()
        o_act.status = "PACKED"
        await db.commit()

    # Runner accepts active order -> triggers Customer & Vendor notifications
    ra = await client.post(
        f"/api/v1/runner/jobs/{active_order_id}/action",
        headers=runn_headers,
        json={"action": "ACCEPT"},
    )
    assert ra.status_code == 200, ra.text
    async with AsyncSessionLocal() as db:
        v_notifs_after = (
            await db.execute(
                select(Notification).where(
                    Notification.user_id == vend_id,
                    Notification.reference_id == active_order_id,
                    Notification.type == "delivery",
                )
            )
        ).scalars().all()
        assert len(v_notifs_after) >= 1, "Vendor must be notified when Delivery Partner is assigned"

    # Move active order to PICKED_UP (stage 2 delivery)
    rp = await client.post(
        f"/api/v1/runner/jobs/{active_order_id}/action",
        headers=runn_headers,
        json={"action": "PICKUP"},
    )
    assert rp.status_code == 200, rp.text

    # 3. Edit addr_old -> must NOT mutate order snapshots
    re = await client.put(
        f"/api/v1/addresses/{addr_old_id}",
        headers=cust_headers,
        json={
            "village": "New Village Name",
            "landmark": "Brand New Gate",
            "recipient_name": "Edited Recipient",
            "latitude": 26.39000,
            "longitude": 85.39000,
        },
    )
    assert re.status_code == 200, re.text

    for oid in order_ids:
        got = await client.get(f"/api/v1/orders/{oid}", headers=cust_headers)
        assert got.status_code == 200
        body = got.json()
        assert "Chatursi" in body["delivery_address"]
        assert "Old Peepal Tree" in body["delivery_address"]
        assert "New Village Name" not in body["delivery_address"]
        assert abs(body["delivery_latitude"] - 26.32455) < 1e-5
        assert abs(body["delivery_longitude"] - 85.26390) < 1e-5
        assert body["delivery_village"] == "Chatursi"
        # Call privacy: Customer must never see store_phone
        assert body.get("store_phone") is None

    # 4. Soft-delete default addr_old (linked to 3 orders!) -> 204, addr_new promoted to default
    rd1 = await client.delete(f"/api/v1/addresses/{addr_old_id}", headers=cust_headers)
    assert rd1.status_code == 204, rd1.text

    lst1 = (await client.get("/api/v1/addresses", headers=cust_headers)).json()
    assert len(lst1) == 1
    assert lst1[0]["id"] == addr_new_id
    assert lst1[0]["is_default"] is True

    # Tracking for active order still serves frozen Chatursi coords & landmark to BOTH customer and runner
    for hdrs in (cust_headers, runn_headers):
        trk = await client.get(f"/api/v1/orders/{active_order_id}/tracking", headers=hdrs)
        assert trk.status_code == 200, trk.text
        tj = trk.json()
        assert tj["destination_village"] == "Chatursi"
        assert tj["destination_landmark"] == "Old Peepal Tree"
        assert abs(tj["destination_latitude"] - 26.32455) < 1e-5
        assert abs(tj["destination_longitude"] - 85.26390) < 1e-5

    # Verify DB row is soft-deleted (still exists for FK integrity)
    async with AsyncSessionLocal() as db:
        row = (await db.execute(select(Address).where(Address.id == addr_old_id))).scalars().first()
        assert row is not None
        assert row.is_deleted is True
        assert row.is_default is False
        assert row.deleted_at is not None

    # 5. Soft-delete LAST remaining address -> Saved (0) cleanly with 204
    rd2 = await client.delete(f"/api/v1/addresses/{addr_new_id}", headers=cust_headers)
    assert rd2.status_code == 204, rd2.text

    lst2 = (await client.get("/api/v1/addresses", headers=cust_headers)).json()
    assert lst2 == []

    # Past & active orders still readable with original snapshot even at Saved (0)
    for oid in order_ids:
        got = await client.get(f"/api/v1/orders/{oid}", headers=cust_headers)
        assert got.status_code == 200
        assert "Chatursi" in got.json()["delivery_address"]
        assert "Old Peepal Tree" in got.json()["delivery_address"]

    # 6. Cannot place a new order referencing a soft-deleted address
    r_bad = await client.post(
        "/api/v1/orders",
        headers={**cust_headers, "Idempotency-Key": f"snap-del-{tag}"},
        json={
            "store_id": store_id,
            "delivery_address_id": addr_old_id,
            "payment_method": "COD",
            "items": [{"product_id": product_id, "quantity": 1}],
        },
    )
    assert r_bad.status_code == 404
