import hmac
import hashlib
import json
import secrets
from datetime import datetime, timedelta, timezone
from pathlib import Path
import pytest
from httpx import AsyncClient, ASGITransport

from app.main import app
from app.core.config import settings
from app.db.session import AsyncSessionLocal
from app.models.base import User, Store, StoreProduct, Address, Order, OrderItem, Runner
from app.services.pricing_service import (
    compute_vendor_online_deduction_breakdown,
    calculate_vendor_order_earnings,
    VENDOR_ONLINE_DEDUCTION_POLICY,
    LEGACY_EXEMPT_POLICY,
)
from tests.conftest import issue_and_verify_test_token


def test_config_and_source_contain_no_hardcoded_secrets_or_direct_vpa():
    """Verify no hardcoded Razorpay secrets or hardcoded gaonbazaar@icici VPA bypass remain."""
    root = Path(__file__).resolve().parents[2]
    config_src = (root / "backend/app/core/config.py").read_text(encoding="utf-8")
    payments_src = (root / "backend/app/api/v1/payments.py").read_text(encoding="utf-8")
    checkout_src = (root / "apps/customer/lib/screens/checkout_screen.dart").read_text(encoding="utf-8")
    helper_src = (root / "apps/customer/lib/services/razorpay_checkout_helper.dart").read_text(encoding="utf-8")

    assert "cnpwX3" not in config_src
    assert "ckJ6aD" not in config_src
    assert "test_secret_GaonBazaar" not in config_src
    assert "webhook_secret_GaonBazaar" not in config_src
    assert "gaonbazaar@icici" not in config_src
    assert "apnagaonbazaar@icici" not in config_src
    assert "gaonbazaar@icici" not in payments_src
    assert "gaonbazaar@icici" not in checkout_src
    assert "apnagaonbazaar@icici" not in checkout_src
    assert "razorpay_flutter" in helper_src


@pytest.mark.asyncio
async def test_missing_razorpay_credentials_fail_closed():
    """When RAZORPAY env/settings are absent, online payments cleanly disable without fake credentials."""
    orig_id = settings.RAZORPAY_KEY_ID
    orig_sec = settings.RAZORPAY_KEY_SECRET
    orig_wh = settings.RAZORPAY_WEBHOOK_SECRET
    try:
        settings.RAZORPAY_KEY_ID = ""
        settings.RAZORPAY_KEY_SECRET = ""
        settings.RAZORPAY_WEBHOOK_SECRET = ""

        assert settings.RAZORPAY_MODE == "unconfigured"
        async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
            s_res = await client.get("/api/v1/payments/status")
            assert s_res.status_code == 200
            s_data = s_res.json()
            assert s_data["online_enabled"] is False
            assert s_data["key_id"] is None
            assert s_data["webhook_configured"] is False
            assert s_data["cod_enabled"] is True

            c_headers = await issue_and_verify_test_token(client, "9811122233", "customer", "Unconf Cust")
            create_res = await client.post(
                "/api/v1/payments/razorpay/order",
                headers=c_headers,
                json={"order_id": "any_id"}
            )
            assert create_res.status_code == 503
    finally:
        settings.RAZORPAY_KEY_ID = orig_id
        settings.RAZORPAY_KEY_SECRET = orig_sec
        settings.RAZORPAY_WEBHOOK_SECRET = orig_wh


def test_vendor_2pct_plus_18pct_gst_math_and_legacy_preservation():
    """
    Verify exact example:
    - Vendor price ₹100 (+₹2 markup -> Customer pays ₹102):
      2% deduction = ₹2.00
      18% GST on ₹2.00 = ₹0.36
      Total deduction = ₹2.36
      Net Vendor Earning = ₹97.64
    - COD order: ₹0 deduction -> ₹100.00 net
    - Legacy/already settled historical order: ₹0 deduction -> ₹100.00 net
    """
    b = compute_vendor_online_deduction_breakdown(100.0)
    assert b["gross_vendor_price"] == 100.00
    assert b["processing_deduction"] == 2.00
    assert b["processing_gst"] == 0.36
    assert b["total_deduction"] == 2.36
    assert b["net_vendor_earning"] == 97.64

    item = OrderItem(unit_price=102.0, vendor_price=100.0, customer_price=102.0, item_margin=2.0, quantity=1, total_price=102.0)

    online_order = Order(
        id="ord_new_online",
        subtotal=102.0,
        delivery_fee=15.0,
        platform_fee=3.0,
        total_amount=120.0,
        payment_method="ONLINE",
        payment_status="PAID",
        deduction_policy_version=VENDOR_ONLINE_DEDUCTION_POLICY,
        items=[item],
    )
    res_online = calculate_vendor_order_earnings(online_order)
    assert res_online["gross_vendor_price"] == 100.00
    assert res_online["processing_deduction"] == 2.00
    assert res_online["processing_gst"] == 0.36
    assert res_online["net_vendor_earning"] == 97.64

    cod_order = Order(
        id="ord_cod",
        subtotal=102.0,
        delivery_fee=15.0,
        platform_fee=3.0,
        total_amount=120.0,
        payment_method="COD",
        payment_status="PAID",
        collection_mode="ADMIN_QR",
        items=[item],
    )
    res_cod = calculate_vendor_order_earnings(cod_order)
    assert res_cod["processing_deduction"] == 0.00
    assert res_cod["processing_gst"] == 0.00
    assert res_cod["net_vendor_earning"] == 100.00

    legacy_order = Order(
        id="ord_legacy_settled",
        subtotal=102.0,
        delivery_fee=15.0,
        platform_fee=3.0,
        total_amount=120.0,
        payment_method="ONLINE",
        payment_status="PAID",
        deduction_policy_version=LEGACY_EXEMPT_POLICY,
        items=[item],
    )
    res_legacy = calculate_vendor_order_earnings(legacy_order)
    assert res_legacy["processing_deduction"] == 0.00
    assert res_legacy["processing_gst"] == 0.00
    assert res_legacy["net_vendor_earning"] == 100.00


@pytest.mark.asyncio
async def test_end_to_end_razorpay_server_verification_deduction_and_separate_gateway_fee(fake_razorpay_state):
    """
    Full flow:
    - Product vendor_price ₹100, MRP ₹120 -> customer_price ₹102 (markup ₹2)
    - Order within <=2km -> delivery_fee ₹15 (Runner 80% = ₹12, Platform 20% = ₹3), platform_fee ₹3
    - Customer total = ₹102 + ₹15 + ₹3 = ₹120 (12000 paise)
    - Authorized payment -> server-side fetch auto-captures -> actual Razorpay fee 283p (₹2.83 incl ₹0.43 GST) stored
    - Vendor deduction (₹2.00 + ₹0.36 GST = ₹2.36), Net Vendor = ₹97.64
    - Historical already-settled order in same store remains unmodified at ₹0 deduction
    """
    suffix = str(secrets.randbelow(899999) + 100000)
    c_phone = f"9811{suffix}"
    v_phone = f"9711{suffix}"
    r_phone = f"9611{suffix}"
    admin_headers = {"X-Admin-Key": settings.ADMIN_API_KEY}

    async with AsyncSessionLocal() as session:
        cust = User(phone=c_phone, name="Rzp Cust", role="customer")
        vendor = User(phone=v_phone, name="Rzp Vendor", role="vendor")
        r_user = User(phone=r_phone, name="Rzp Runner", role="runner")
        session.add_all([cust, vendor, r_user])
        await session.flush()

        store = Store(
            owner_id=vendor.id,
            shop_name=f"Rzp Store {suffix}",
            owner_name="Rzp Vendor",
            category="Grocery",
            village="Chaturshi",
            latitude=26.2300,
            longitude=85.3600,
            is_approved=True,
            is_online=True,
        )
        runner = Runner(
            user_id=r_user.id,
            full_name="Rzp Runner",
            vehicle_type="Motorcycle",
            is_approved=True,
            is_online=True,
            current_latitude=26.2300,
            current_longitude=85.3600,
        )
        session.add_all([store, runner])
        await session.flush()

        prod = StoreProduct(
            store_id=store.id,
            custom_name_en="Mustard Oil 1L",
            custom_name_hi="सरसों तेल 1L",
            category="Grocery",
            unit="1 L",
            price=102.0,
            vendor_price=100.0,
            mrp=120.0,
            customer_price=102.0,
            item_margin=2.0,
            image_url="https://example.com/mustard_oil.jpg",
            stock_quantity=20,
            in_stock=True,
        )
        addr = Address(
            user_id=cust.id,
            title="Home",
            recipient_name="Rzp Cust",
            phone=c_phone,
            village="Chaturshi",
            latitude=26.2305,
            longitude=85.3605,
        )
        session.add_all([prod, addr])
        await session.flush()

        # Pre-existing legacy already-settled order (must keep 0 deduction!)
        now = datetime.now(timezone.utc)
        legacy_order = Order(
            customer_id=cust.id,
            vendor_id=vendor.id,
            store_id=store.id,
            delivery_address_id=addr.id,
            runner_id=runner.id,
            status="DELIVERED",
            subtotal=102.0,
            delivery_fee=15.0,
            platform_fee=3.0,
            total_amount=120.0,
            runner_payout=12.0,
            payment_method="ONLINE",
            payment_status="PAID",
            collection_mode="RAZORPAY",
            deduction_policy_version=LEGACY_EXEMPT_POLICY,
            delivery_otp="1111",
            placed_at=now - timedelta(days=5),
            cancel_until=now - timedelta(days=5),
            delivered_at=now - timedelta(days=5),
            items=[
                OrderItem(
                    product_id=prod.id,
                    product_name_en="Legacy Item",
                    product_name_hi="पुराना सामान",
                    unit="1 L",
                    unit_price=102.0,
                    vendor_price=100.0,
                    customer_price=102.0,
                    item_margin=2.0,
                    quantity=1,
                    total_price=102.0,
                )
            ],
        )
        session.add(legacy_order)
        await session.commit()
        store_id, prod_id, addr_id = store.id, prod.id, addr.id

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        c_headers = await issue_and_verify_test_token(client, c_phone, "customer", "Rzp Cust")
        v_headers = await issue_and_verify_test_token(client, v_phone, "vendor", "Rzp Vendor")
        r_headers = await issue_and_verify_test_token(client, r_phone, "runner", "Rzp Runner")

        ord_res = await client.post(
            "/api/v1/orders",
            headers=c_headers,
            json={"store_id": store_id, "delivery_address_id": addr_id, "payment_method": "ONLINE", "items": [{"product_id": prod_id, "quantity": 1}]}
        )
        assert ord_res.status_code == 201
        ord_data = ord_res.json()
        assert ord_data["total_amount"] == 110.0
        assert ord_data["delivery_fee"] == 5.0
        order_id = ord_data["id"]
        otp = ord_data["delivery_otp"]

        # Create Razorpay order
        rzp_res = await client.post("/api/v1/payments/razorpay/order", headers=c_headers, json={"order_id": order_id})
        assert rzp_res.status_code == 200
        rzp_order_id = rzp_res.json()["razorpay_order_id"]
        assert rzp_res.json()["amount"] == 11000

        # Simulate server-side 'authorized' status that gets auto-captured with actual fee=283p (₹2.83 incl tax=43p ₹0.43)
        fake_razorpay_state["status_override"] = "authorized"
        fake_razorpay_state["fee_paise"] = 283
        fake_razorpay_state["tax_paise"] = 43

        pay_id = f"pay_rzp_{suffix}"
        sig = hmac.new(
            settings.RESOLVED_RAZORPAY_KEY_SECRET.encode("utf-8"),
            f"{rzp_order_id}|{pay_id}".encode("utf-8"),
            hashlib.sha256,
        ).hexdigest()

        ver_res = await client.post(
            "/api/v1/payments/razorpay/verify",
            headers=c_headers,
            json={"order_id": order_id, "razorpay_order_id": rzp_order_id, "razorpay_payment_id": pay_id, "razorpay_signature": sig}
        )
        assert ver_res.status_code == 200
        assert ver_res.json()["status"] == "SUCCESS"

        # Switching paid order to COD must be blocked
        sw_res = await client.post(f"/api/v1/orders/{order_id}/switch-to-cod", headers=c_headers)
        assert sw_res.status_code == 400

        # Fulfill delivery
        assert (await client.post(f"/api/v1/vendor/orders/{order_id}/action", headers=v_headers, json={"action": "ACCEPT"})).status_code == 200
        assert (await client.post(f"/api/v1/vendor/orders/{order_id}/action", headers=v_headers, json={"action": "PACK"})).status_code == 200
        assert (await client.post(f"/api/v1/runner/jobs/{order_id}/action", headers=r_headers, json={"action": "ACCEPT"})).status_code == 200
        assert (await client.post(f"/api/v1/runner/jobs/{order_id}/action", headers=r_headers, json={"action": "PICKUP"})).status_code == 200
        assert (await client.post(f"/api/v1/runner/jobs/{order_id}/action", headers=r_headers, json={"action": "OUT_FOR_DELIVERY"})).status_code == 200
        assert (await client.post(f"/api/v1/runner/jobs/{order_id}/action", headers=r_headers, json={"action": "DELIVER", "delivery_otp": otp, "collection_mode": "RAZORPAY", "cash_collected": False})).status_code == 200

        # Verify Vendor finances:
        # Order 1 (legacy): ₹100.00 gross, ₹0.00 deduction
        # Order 2 (new Razorpay online): ₹100.00 gross, ₹2.00 processing + ₹0.36 GST = ₹97.64 net
        # Combined store total: gross ₹200.00, deduction ₹2.00, gst ₹0.36, net ₹197.64
        v_fin = (await client.get("/api/v1/vendor/finances", headers=v_headers)).json()
        assert v_fin["gross_sales"] == 200.0
        assert v_fin["online_processing_deduction"] == 2.0
        assert v_fin["online_processing_gst"] == 0.36
        assert v_fin["total_online_deductions"] == 2.36
        assert v_fin["total_eligible_earnings"] == 197.64

        # Verify Runner finances: legacy ₹12.00 + new 0-500m ₹4.00 (80% of ₹5) = ₹16.00 with zero Razorpay deductions
        r_fin = (await client.get("/api/v1/runner/finances", headers=r_headers)).json()
        assert r_fin["total_delivery_earnings"] == 16.0

        # Verify Super Admin settlement ledger reconciles separately
        sett = (await client.get("/api/v1/admin/settlements", headers=admin_headers)).json()
        v_row = next(v for v in sett["vendor_settlements"] if v["store_id"] == store_id)
        assert v_row["gross_sales"] == 200.0
        assert v_row["online_processing_deduction"] == 2.0
        assert v_row["online_processing_gst"] == 0.36
        assert v_row["total_eligible_earnings"] == 197.64

        # Separate accounting: actual Razorpay gateway fee ₹2.83 tracked independently of ₹2.36 vendor deduction
        assert sett["razorpay_actual_gateway_fee_total"] >= 2.83
        assert sett["razorpay_actual_gateway_tax_total"] >= 0.43


@pytest.mark.asyncio
async def test_webhook_amount_mismatch_and_cod_switch_race_protection(fake_razorpay_state):
    """
    Verify:
    - Webhook rejecting tampered payment amount (400)
    - switch-to-cod returns 409 and reconciles PAID if Razorpay already captured payment
    - Stale payment.failed webhook cannot downgrade a PAID order
    """
    c_headers_setup = None
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        c_headers_setup = await issue_and_verify_test_token(client, "9800000000", "customer", "Existing Cust")
        addr_id = (await client.get("/api/v1/addresses", headers=c_headers_setup)).json()[0]["id"]
        prod_id = (await client.get("/api/v1/stores/str_01/products")).json()[0]["id"]

        ord_res = await client.post(
            "/api/v1/orders",
            headers=c_headers_setup,
            json={"store_id": "str_01", "delivery_address_id": addr_id, "payment_method": "ONLINE", "items": [{"product_id": prod_id, "quantity": 1}]}
        )
        assert ord_res.status_code == 201
        order_id = ord_res.json()["id"]

        rzp_res = await client.post("/api/v1/payments/razorpay/order", headers=c_headers_setup, json={"order_id": order_id})
        rzp_oid = rzp_res.json()["razorpay_order_id"]
        expected_paise = rzp_res.json()["amount"]

        # 1. Tampered webhook amount rejected with 400 and does NOT mark PAID
        bad_hook = {
            "event": "payment.captured",
            "payload": {"payment": {"entity": {"id": "pay_bad_amt", "order_id": rzp_oid, "amount": 100, "currency": "INR"}}}
        }
        bad_bytes = json.dumps(bad_hook).encode("utf-8")
        bad_sig = hmac.new(settings.RESOLVED_RAZORPAY_WEBHOOK_SECRET.encode("utf-8"), bad_bytes, hashlib.sha256).hexdigest()
        bad_wh = await client.post("/api/v1/payments/razorpay/webhook", content=bad_bytes, headers={"x-razorpay-signature": bad_sig})
        assert bad_wh.status_code == 400
        chk1 = await client.get(f"/api/v1/payments/upi-status/{order_id}", headers=c_headers_setup)
        assert chk1.json()["payment_status"] == "PENDING"

        # 2. If Razorpay order already captured on gateway when customer clicks Switch-to-COD, detect and reconcile to PAID (409)
        fake_razorpay_state["payments"]["pay_race_captured"] = {
            "id": "pay_race_captured",
            "order_id": rzp_oid,
            "status": "captured",
            "amount": expected_paise,
            "currency": "INR",
            "fee": 250,
            "tax": 38,
        }
        race_sw = await client.post(f"/api/v1/orders/{order_id}/switch-to-cod", headers=c_headers_setup)
        assert race_sw.status_code == 409
        chk2 = await client.get(f"/api/v1/payments/upi-status/{order_id}", headers=c_headers_setup)
        assert chk2.json()["payment_status"] == "PAID"
        assert chk2.json()["payment_method"] == "ONLINE"

        # 3. Stale payment.failed webhook must not downgrade PAID order
        fail_hook = {
            "event": "payment.failed",
            "payload": {"payment": {"entity": {"id": "pay_old_fail", "order_id": rzp_oid, "error_description": "Delayed fail"}}}
        }
        fail_bytes = json.dumps(fail_hook).encode("utf-8")
        fail_sig = hmac.new(settings.RESOLVED_RAZORPAY_WEBHOOK_SECRET.encode("utf-8"), fail_bytes, hashlib.sha256).hexdigest()
        fail_wh = await client.post("/api/v1/payments/razorpay/webhook", content=fail_bytes, headers={"x-razorpay-signature": fail_sig})
        assert fail_wh.status_code == 200
        chk3 = await client.get(f"/api/v1/payments/upi-status/{order_id}", headers=c_headers_setup)
        assert chk3.json()["payment_status"] == "PAID"
