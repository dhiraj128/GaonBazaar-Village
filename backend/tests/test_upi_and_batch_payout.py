import pytest
from httpx import AsyncClient, ASGITransport
from datetime import datetime, timezone, timedelta
from app.main import app
from app.core.config import settings
from app.db.session import AsyncSessionLocal
from app.models.base import User, Store, Address, Order, OrderTimeline, Runner, PartnerPayout
from app.core.security import create_access_token

@pytest.mark.asyncio
async def test_merchant_config_endpoint():
    """Verify merchant-config endpoint returns approved merchant UPI credentials."""
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        res = await client.get("/api/v1/payments/merchant-config")
        assert res.status_code == 200
        data = res.json()
        assert data["merchant_upi_id"] == "gaonbazaar@icici"
        assert data["merchant_name"] == "Apna GaonBazaar"
        assert "online_enabled" in data
        assert data["cod_enabled"] is True

        status_res = await client.get("/api/v1/payments/status")
        assert status_res.status_code == 200
        assert status_res.json()["merchant_upi_id"] == "gaonbazaar@icici"
        assert status_res.json()["merchant_name"] == "Apna GaonBazaar"


@pytest.mark.asyncio
async def test_direct_upi_intent_flow_and_secure_verification():
    """
    Verify Direct UPI intent marks PENDING_VERIFICATION.
    Customer submitting UTR retains PENDING_VERIFICATION (never marks PAID).
    Super admin confirms payment to transition to PAID.
    """
    import secrets
    settings.TESTING = True

    c_phone = f"98{secrets.randbelow(89999999) + 10000000}"
    v_phone = f"97{secrets.randbelow(89999999) + 10000000}"
    attacker_phone = f"96{secrets.randbelow(89999999) + 10000000}"

    async with AsyncSessionLocal() as session:
        # Create test customer, vendor, store, address, order
        now = datetime.now(timezone.utc)
        cust = User(phone=c_phone, name="Test Customer", role="customer")
        vendor = User(phone=v_phone, name="Test Vendor", role="vendor")
        attacker = User(phone=attacker_phone, name="Attacker Customer", role="customer")
        session.add_all([cust, vendor, attacker])
        await session.flush()

        cust_token = create_access_token(data={"sub": cust.id, "phone": c_phone, "role": "customer"})
        attacker_token = create_access_token(data={"sub": attacker.id, "phone": attacker_phone, "role": "customer"})
        admin_token = create_access_token(data={"sub": "usr_superadmin", "phone": "9800000099", "role": "super_admin"})

        store = Store(
            owner_id=vendor.id,
            shop_name="UPI Kirana Store",
            owner_name="Test Vendor",
            category="Grocery",
            village="Chaturshi",
            latitude=26.23,
            longitude=85.36,
            is_approved=True
        )
        session.add(store)
        await session.flush()

        addr = Address(
            user_id=cust.id,
            title="Home",
            recipient_name="Test Customer",
            phone=c_phone,
            village="Chaturshi",
            latitude=26.23,
            longitude=85.36
        )
        session.add(addr)
        await session.flush()

        order = Order(
            customer_id=cust.id,
            store_id=store.id,
            vendor_id=vendor.id,
            delivery_address_id=addr.id,
            subtotal=250.0,
            delivery_fee=20.0,
            platform_fee=3.0,
            total_amount=273.0,
            payment_method="UPI",
            payment_status="PENDING",
            delivery_otp="4321",
            cancel_until=now + timedelta(seconds=180)
        )
        session.add(order)
        await session.commit()
        order_id = order.id

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        # 1. Security Check: Unauthenticated call is rejected (401)
        unauth_res = await client.post("/api/v1/payments/verify-upi", json={
            "order_id": order_id,
            "upi_app": "gpay",
            "amount": 273.0
        })
        assert unauth_res.status_code == 401

        # 2. Security Check: Unauthorized customer calling verify-upi is rejected (403)
        unauth_user_res = await client.post(
            "/api/v1/payments/verify-upi",
            headers={"Authorization": f"Bearer {attacker_token}"},
            json={
                "order_id": order_id,
                "utr_number": "431829103842",
                "upi_app": "gpay",
                "amount": 273.0
            }
        )
        assert unauth_user_res.status_code == 403

        # 3. Legitimate Customer opens UPI Intent (No UTR yet) -> status is PENDING_VERIFICATION
        init_res = await client.post(
            "/api/v1/payments/verify-upi",
            headers={"Authorization": f"Bearer {cust_token}"},
            json={
                "order_id": order_id,
                "upi_app": "gpay",
                "amount": 273.0
            }
        )
        assert init_res.status_code == 200
        init_data = init_res.json()
        assert init_data["status"] == "PENDING_VERIFICATION"
        assert init_data["payment_status"] == "PENDING_VERIFICATION"

        # 4. Check pollable status endpoint
        poll_res = await client.get(f"/api/v1/payments/upi-status/{order_id}")
        assert poll_res.status_code == 200
        assert poll_res.json()["payment_status"] == "PENDING_VERIFICATION"
        assert poll_res.json()["amount"] == 273.0

        # 5. Customer submits 12-digit UTR -> MUST REMAIN PENDING_VERIFICATION (Never marked PAID based only on UTR!)
        utr_res = await client.post(
            "/api/v1/payments/verify-upi",
            headers={"Authorization": f"Bearer {cust_token}"},
            json={
                "order_id": order_id,
                "utr_number": "431829103842",
                "upi_app": "gpay",
                "amount": 273.0
            }
        )
        assert utr_res.status_code == 200
        utr_data = utr_res.json()
        assert utr_data["status"] == "PENDING_VERIFICATION"
        assert utr_data["payment_status"] == "PENDING_VERIFICATION"
        assert utr_data["utr_number"] == "431829103842"

        # Check status again -> still PENDING_VERIFICATION with UTR recorded
        poll_res2 = await client.get(f"/api/v1/payments/upi-status/{order_id}")
        assert poll_res2.status_code == 200
        assert poll_res2.json()["payment_status"] == "PENDING_VERIFICATION"
        assert poll_res2.json()["transaction_id"] == "431829103842"

        # 6. Admin Confirms Payment against merchant bank statement -> Marks PAID
        admin_confirm_res = await client.post(
            "/api/v1/payments/confirm-upi",
            headers={"Authorization": f"Bearer {admin_token}"},
            json={
                "order_id": order_id,
                "bank_reference": "431829103842",
                "notes": "Verified in ICICI statement credit"
            }
        )
        assert admin_confirm_res.status_code == 200
        assert admin_confirm_res.json()["status"] == "SUCCESS"
        assert admin_confirm_res.json()["payment_status"] == "PAID"

        # Final check -> PAID
        final_poll = await client.get(f"/api/v1/payments/upi-status/{order_id}")
        assert final_poll.status_code == 200
        assert final_poll.json()["payment_status"] == "PAID"
        assert final_poll.json()["transaction_id"] == "431829103842"


@pytest.mark.asyncio
async def test_duplicate_collection_prevention_on_cod_switch():
    """Verify switching to COD invalidates pending online transactions and blocks online verification."""
    import secrets
    settings.TESTING = True

    c_phone = f"98{secrets.randbelow(89999999) + 10000000}"
    v_phone = f"97{secrets.randbelow(89999999) + 10000000}"

    async with AsyncSessionLocal() as session:
        now = datetime.now(timezone.utc)
        cust = User(phone=c_phone, name="COD Switch Customer", role="customer")
        vendor = User(phone=v_phone, name="COD Switch Vendor", role="vendor")
        session.add_all([cust, vendor])
        await session.flush()

        cust_token = create_access_token(data={"sub": cust.id, "phone": c_phone, "role": "customer"})

        store = Store(
            owner_id=vendor.id,
            shop_name="COD Switch Store",
            owner_name="COD Switch Vendor",
            category="Grocery",
            village="Chaturshi",
            latitude=26.23,
            longitude=85.36,
            is_approved=True
        )
        session.add(store)
        await session.flush()

        addr = Address(
            user_id=cust.id,
            title="Home",
            recipient_name="COD Switch Cust",
            phone=c_phone,
            village="Chaturshi",
            latitude=26.23,
            longitude=85.36
        )
        session.add(addr)
        await session.flush()

        order = Order(
            customer_id=cust.id,
            store_id=store.id,
            vendor_id=vendor.id,
            delivery_address_id=addr.id,
            subtotal=180.0,
            delivery_fee=15.0,
            platform_fee=3.0,
            total_amount=198.0,
            payment_method="UPI",
            payment_status="PENDING_VERIFICATION",
            transaction_id="PENDING_UTR_123",
            delivery_otp="5566",
            cancel_until=now + timedelta(seconds=180)
        )
        session.add(order)
        await session.commit()
        order_id = order.id

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        # Switch order to COD
        switch_res = await client.post(
            f"/api/v1/orders/{order_id}/switch-to-cod",
            headers={"Authorization": f"Bearer {cust_token}"}
        )
        assert switch_res.status_code == 200
        switch_data = switch_res.json()
        assert switch_data["payment_method"] == "COD"
        assert switch_data["payment_status"] == "PENDING"

        # Verify transaction ID was cleared in DB
        status_check = await client.get(f"/api/v1/payments/upi-status/{order_id}")
        assert status_check.status_code == 200
        assert status_check.json()["payment_method"] == "COD"
        assert status_check.json()["transaction_id"] is None

        # Verify trying to verify online payment now fails with HTTP 400
        verify_attempt = await client.post(
            "/api/v1/payments/verify-upi",
            headers={"Authorization": f"Bearer {cust_token}"},
            json={
                "order_id": order_id,
                "utr_number": "431829103842",
                "upi_app": "gpay",
                "amount": 198.0
            }
        )
        assert verify_attempt.status_code == 400
        assert "switched to Cash on Delivery" in verify_attempt.json()["detail"]


@pytest.mark.asyncio
async def test_weekly_batch_payout_execution():
    """Verify Super Admin weekly batch payout endpoint calculates actual outstanding amounts and does not claim transfer."""
    settings.TESTING = True

    admin_token = create_access_token(
        data={"sub": "usr_superadmin", "phone": "9800000099", "role": "super_admin"},
        expires_delta=timedelta(hours=2)
    )

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        res = await client.post(
            "/api/v1/admin/settlements/process-weekly-batch",
            headers={"Authorization": f"Bearer {admin_token}"}
        )
        assert res.status_code == 200
        data = res.json()
        assert data["success"] is True
        assert "batch_id" in data
        assert "settled_vendors" in data
        assert "settled_runners" in data
        assert "total_settled_amount" in data
        assert "No automated bank transfers were executed" in data["message"]
