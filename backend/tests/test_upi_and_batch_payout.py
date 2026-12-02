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
    """Verify merchant-config and status endpoints never expose hardcoded direct-UPI VPA bypasses."""
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        res = await client.get("/api/v1/payments/merchant-config")
        assert res.status_code == 200
        data = res.json()
        assert data["merchant_upi_id"] is None
        assert data["merchant_name"] == "Apna GaonBazaar"
        assert "online_enabled" in data
        assert "mode" in data
        assert "webhook_configured" in data
        assert data["cod_enabled"] is True

        status_res = await client.get("/api/v1/payments/status")
        assert status_res.status_code == 200
        assert status_res.json()["merchant_upi_id"] is None
        assert status_res.json()["merchant_name"] == "Apna GaonBazaar"
        assert status_res.json()["mode"] in ("test", "live", "unconfigured")


@pytest.mark.asyncio
async def test_direct_upi_intent_flow_and_secure_verification():
    """
    Verify deprecated /payments/verify-upi direct VPA/UTR bypass rejects customers cleanly (410 Gone)
    while preserving 401/403 authorization guards, and verified payments go through Razorpay order+verify.
    """
    import hmac
    import hashlib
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

        # 3. Legitimate Customer calling deprecated direct-UPI bypass gets 410 Gone (never PAID)
        init_res = await client.post(
            "/api/v1/payments/verify-upi",
            headers={"Authorization": f"Bearer {cust_token}"},
            json={
                "order_id": order_id,
                "upi_app": "gpay",
                "amount": 273.0
            }
        )
        assert init_res.status_code == 410

        # 4. Submitting UTR to /verify-upi also fails with 410 Gone (cannot mark PAID via UTR)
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
        assert utr_res.status_code == 410

        # 5. Legitimate Razorpay Order + HMAC Signature Verification flow marks PAID
        rzp_order_res = await client.post(
            "/api/v1/payments/razorpay/order",
            headers={"Authorization": f"Bearer {cust_token}"},
            json={"order_id": order_id}
        )
        assert rzp_order_res.status_code == 200
        rzp_order_id = rzp_order_res.json()["razorpay_order_id"]
        pay_id = "pay_rzp_valid_upi_001"
        sig = hmac.new(
            settings.RESOLVED_RAZORPAY_KEY_SECRET.encode("utf-8"),
            f"{rzp_order_id}|{pay_id}".encode("utf-8"),
            hashlib.sha256,
        ).hexdigest()

        verify_res = await client.post(
            "/api/v1/payments/razorpay/verify",
            headers={"Authorization": f"Bearer {cust_token}"},
            json={
                "order_id": order_id,
                "razorpay_order_id": rzp_order_id,
                "razorpay_payment_id": pay_id,
                "razorpay_signature": sig,
            }
        )
        assert verify_res.status_code == 200
        assert verify_res.json()["status"] == "SUCCESS"

        final_poll = await client.get(
            f"/api/v1/payments/upi-status/{order_id}",
            headers={"Authorization": f"Bearer {cust_token}"},
        )
        assert final_poll.status_code == 200
        assert final_poll.json()["payment_status"] == "PAID"
        assert final_poll.json()["transaction_id"] == pay_id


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
        status_check = await client.get(
            f"/api/v1/payments/upi-status/{order_id}",
            headers={"Authorization": f"Bearer {cust_token}"},
        )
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
