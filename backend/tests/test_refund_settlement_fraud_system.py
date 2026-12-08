import hashlib
import hmac
import json
import uuid
from datetime import datetime, timedelta, timezone

import pytest
import pytest_asyncio
from httpx import AsyncClient, ASGITransport
from sqlalchemy import select

from app.core.security import create_access_token
from app.db.session import AsyncSessionLocal
from app.main import app


@pytest_asyncio.fixture
async def client():
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        yield ac


@pytest_asyncio.fixture
async def db_session():
    async with AsyncSessionLocal() as session:
        yield session
from app.models.base import (
    Address,
    AuditLog,
    Notification,
    Order,
    OrderItem,
    PartnerLedgerAdjustment,
    PartnerPayout,
    Refund,
    ReturnRequest,
    Runner,
    Store,
    StoreProduct,
    User,
)
from tests.conftest import FakeRazorpayClient, TEST_RAZORPAY_WEBHOOK_SECRET


def _phone() -> str:
    return f"9{uuid.uuid4().int % 1000000000:09d}"


def _webhook_sig(body_str: str) -> str:
    return hmac.new(
        TEST_RAZORPAY_WEBHOOK_SECRET.encode("utf-8"),
        body_str.encode("utf-8"),
        hashlib.sha256,
    ).hexdigest()


async def _seed_commerce_fixture(
    db_session,
    *,
    tag: str,
    payment_method: str = "ONLINE",
    payment_status: str = "PAID",
    order_status: str = "DELIVERED",
    category: str = "Grocery",
    item_vendor_price: float = 100.0,
    item_customer_price: float = 100.0,
    quantity: int = 2,
    delivery_fee: float = 15.0,
    platform_fee: float = 3.0,
    transaction_id: str | None = None,
    delivered_hours_ago: float = 2.0,
    cancel_seconds_delta: float = 120.0,
):
    now = datetime.now(timezone.utc)
    cust = User(id=f"usr_c_{tag}", phone=_phone(), name=f"Customer {tag}", role="customer")
    vnd_user = User(id=f"usr_v_{tag}", phone=_phone(), name=f"Vendor {tag}", role="vendor")
    run_user = User(id=f"usr_r_{tag}", phone=_phone(), name=f"Runner {tag}", role="runner")
    admin_user = User(id=f"usr_a_{tag}", phone=_phone(), name=f"Admin {tag}", role="admin")

    store = Store(
        id=f"str_{tag}",
        owner_id=vnd_user.id,
        shop_name=f"Store {tag}",
        owner_name=f"Owner {tag}",
        category=category,
        latitude=26.12,
        longitude=85.38,
        village="Chaturshi",
        is_approved=True,
        is_online=True,
    )
    runner = Runner(
        id=f"run_{tag}",
        user_id=run_user.id,
        full_name=f"Runner {tag}",
        service_area_village="Chaturshi",
        service_area_latitude=26.12,
        service_area_longitude=85.38,
        vehicle_type="Bike",
        vehicle_number="BR06AB1234",
        is_approved=True,
        is_online=True,
    )
    prod = StoreProduct(
        id=f"prd_{tag}",
        store_id=store.id,
        custom_name_en=f"Product {tag}",
        custom_name_hi=f"उत्पाद {tag}",
        category=category,
        unit="1 kg",
        price=item_vendor_price,
        vendor_price=item_vendor_price,
        customer_price=item_customer_price,
        mrp=item_customer_price + 20.0,
        stock_quantity=25,
        in_stock=True,
        approval_status="APPROVED",
        image_url="https://cdn.example.com/prod.jpg",
    )
    addr = Address(
        id=f"adr_{tag}",
        user_id=cust.id,
        recipient_name=cust.name,
        phone=cust.phone,
        latitude=26.125,
        longitude=85.385,
        village="Chaturshi",
        block="Minapur",
        district="Muzaffarpur",
        is_default=True,
    )

    subtotal = round(item_customer_price * quantity, 2)
    total_amount = round(subtotal + delivery_fee + platform_fee, 2)
    order = Order(
        id=f"ord_{tag}",
        customer_id=cust.id,
        store_id=store.id,
        vendor_id=vnd_user.id,
        runner_id=runner.id if order_status in ("RUNNER_ASSIGNED", "PICKED_UP", "OUT_FOR_DELIVERY", "DELIVERED") else None,
        delivery_address_id=addr.id,
        status=order_status,
        subtotal=subtotal,
        delivery_fee=delivery_fee,
        platform_fee=platform_fee,
        total_amount=total_amount,
        payment_method=payment_method,
        payment_status=payment_status,
        payment_submethod="upi" if payment_method == "ONLINE" else None,
        transaction_id=transaction_id if transaction_id is not None else (f"pay_live_{tag}" if payment_method == "ONLINE" else None),
        delivery_otp="4321",
        distance_km=1.4,
        runner_payout=18.0,
        placed_at=now - timedelta(hours=delivered_hours_ago + 1),
        delivered_at=(now - timedelta(hours=delivered_hours_ago)) if order_status == "DELIVERED" else None,
        cancel_until=now + timedelta(seconds=cancel_seconds_delta),
    )
    oi = OrderItem(
        id=f"oi_{tag}",
        order_id=order.id,
        product_id=prod.id,
        product_name_en=prod.custom_name_en,
        product_name_hi=prod.custom_name_hi,
        unit=prod.unit,
        category=category,
        unit_price=item_customer_price,
        vendor_price=item_vendor_price,
        customer_price=item_customer_price,
        item_margin=round((item_customer_price - item_vendor_price) * quantity, 2),
        quantity=quantity,
        total_price=subtotal,
    )
    db_session.add_all([cust, vnd_user, run_user, admin_user, store, runner, prod, addr, order, oi])
    await db_session.commit()

    tokens = {
        "customer": {"Authorization": f"Bearer {create_access_token({'sub': cust.id, 'phone': cust.phone, 'role': 'customer'})}"},
        "vendor": {"Authorization": f"Bearer {create_access_token({'sub': vnd_user.id, 'phone': vnd_user.phone, 'role': 'vendor'})}"},
        "runner": {"Authorization": f"Bearer {create_access_token({'sub': run_user.id, 'phone': run_user.phone, 'role': 'runner'})}"},
        "admin": {"Authorization": f"Bearer {create_access_token({'sub': admin_user.id, 'phone': admin_user.phone, 'role': 'super_admin'})}"},
    }
    return {
        "customer": cust,
        "vendor_user": vnd_user,
        "runner_user": run_user,
        "admin_user": admin_user,
        "store": store,
        "runner": runner,
        "product": prod,
        "address": addr,
        "order": order,
        "order_item": oi,
        "tokens": tokens,
    }


@pytest.mark.asyncio
async def test_online_full_refund_zero_deductions_duplicate_and_overrefund_guards(client: AsyncClient, db_session):
    tag = uuid.uuid4().hex[:6]
    fx = await _seed_commerce_fixture(
        db_session,
        tag=tag,
        payment_method="ONLINE",
        payment_status="PAID",
        category="Grocery",
        item_vendor_price=100.0,
        item_customer_price=100.0,
        quantity=2,
        delivery_fee=15.0,
        platform_fee=3.0,
    )
    order = fx["order"]
    assert order.total_amount == 218.0

    # Customer must be forbidden from admin refund execution endpoint
    cust_direct = await client.post(
        "/api/v1/payments/refund",
        json={"order_id": order.id, "amount": 50.0, "reason": "Direct attempt"},
        headers=fx["tokens"]["customer"],
    )
    assert cust_direct.status_code == 403

    # Over-refund attempt by admin blocked
    over_res = await client.post(
        "/api/v1/payments/refund",
        json={"order_id": order.id, "amount": 250.0, "reason": "Over refund"},
        headers=fx["tokens"]["admin"],
    )
    assert over_res.status_code == 400
    assert "exceeds" in over_res.json()["detail"].lower()

    # Customer files full MISSING_ITEM refund claim (no pickup required -> auto-initiates Razorpay refund on approval)
    create_rr = await client.post(
        f"/api/v1/orders/{order.id}/returns",
        json={
            "order_item_id": fx["order_item"].id,
            "quantity": 2,
            "request_type": "REFUND",
            "complaint_subtype": "MISSING_ITEM",
            "reason": "Both packets missing inside sealed bag",
            "evidence_urls": ["https://cdn.example.com/ev1.jpg"],
        },
        headers=fx["tokens"]["customer"],
    )
    assert create_rr.status_code == 201, create_rr.text
    rr_data = create_rr.json()
    assert rr_data["complaint_subtype"] == "MISSING_ITEM"
    assert rr_data["no_pickup_required"] is True
    # Full-order MISSING_ITEM claim returns 100% paid (items + delivery + platform fee = 218.0)
    assert rr_data["refund_amount"] == 218.0
    assert "UPI" in (rr_data["refund_method"] or "")

    # Super Admin approves attributing fault to VENDOR -> auto-initiates mocked Razorpay refund immediately
    dec_res = await client.post(
        f"/api/v1/admin/returns/{rr_data['id']}/decision",
        json={
            "decision": "APPROVED",
            "responsibility": "VENDOR",
            "responsibility_notes": "Vendor missed packing items",
            "admin_notes": "Verified missing items from CCTV & customer photo",
        },
        headers=fx["tokens"]["admin"],
    )
    assert dec_res.status_code == 200, dec_res.text
    dec_data = dec_res.json()
    assert dec_data["status"] == "COMPLETED"
    assert dec_data["refund_status"] == "COMPLETED"
    assert dec_data["gateway_refund_id"].startswith("rfnd_test_")
    assert dec_data["held_vendor_amount"] == 0.0

    # Verify customer /payments/refunds/{order_id} shows full amount & original method without bank prompts
    ref_list = await client.get(f"/api/v1/payments/refunds/{order.id}", headers=fx["tokens"]["customer"])
    assert ref_list.status_code == 200
    ref_items = ref_list.json()
    assert len(ref_items) == 1
    assert ref_items[0]["amount"] == 218.0
    assert ref_items[0]["gateway_refund_id"].startswith("rfnd_test_")

    # Duplicate refund attempt via admin /payments/refund is rejected
    dup_res = await client.post(
        "/api/v1/payments/refund",
        json={"order_id": order.id, "amount": 218.0, "reason": "Duplicate"},
        headers=fx["tokens"]["admin"],
    )
    assert dup_res.status_code == 400
    assert "already been fully refunded" in dup_res.json()["detail"].lower()


@pytest.mark.asyncio
async def test_partial_proportional_refund_and_cod_unpaid_vs_paid_rules(client: AsyncClient, db_session):
    tag = uuid.uuid4().hex[:6]
    # Test 1: Unpaid COD order cannot receive monetary refund
    cod_unpaid = await _seed_commerce_fixture(
        db_session,
        tag=f"u{tag}",
        payment_method="COD",
        payment_status="PENDING",
        order_status="PICKED_UP",
    )
    unpaid_res = await client.post(
        "/api/v1/payments/refund",
        json={"order_id": cod_unpaid["order"].id, "amount": 100.0, "reason": "Attempt unpaid COD"},
        headers=cod_unpaid["tokens"]["admin"],
    )
    assert unpaid_res.status_code == 400
    assert "unpaid" in unpaid_res.json()["detail"].lower()

    # Test 2: Paid COD order succeeds only for verified delivered/paid COD order
    cod_paid = await _seed_commerce_fixture(
        db_session,
        tag=f"p{tag}",
        payment_method="COD",
        payment_status="PAID",
        order_status="DELIVERED",
    )
    paid_cod_res = await client.post(
        "/api/v1/payments/refund",
        json={"order_id": cod_paid["order"].id, "amount": 100.0, "reason": "Manual COD UPI reimbursement"},
        headers=cod_paid["tokens"]["admin"],
    )
    assert paid_cod_res.status_code == 200, paid_cod_res.text
    assert paid_cod_res.json()["status"] == "COMPLETED"

    # Test 3: Proportional partial refund (1 of 2 items in marked-up category with ₹3 platform fee -> exact item + prop fee)
    onl = await _seed_commerce_fixture(
        db_session,
        tag=f"o{tag}",
        payment_method="ONLINE",
        payment_status="PAID",
        category="Electronics",
        item_vendor_price=200.0,
        item_customer_price=250.0,
        quantity=2,
        delivery_fee=20.0,
        platform_fee=3.0,
    )
    # Subtotal = 500, Total = 523. Returning qty 1 of 2 => item=250 + prop_fee=(3 * 250/500 = 1.50) = 251.50
    rr_part = await client.post(
        f"/api/v1/orders/{onl['order'].id}/returns",
        json={
            "order_item_id": onl["order_item"].id,
            "quantity": 1,
            "request_type": "REFUND",
            "complaint_subtype": "DAMAGED_ITEM",
            "reason": "One unit arrived cracked",
        },
        headers=onl["tokens"]["customer"],
    )
    assert rr_part.status_code == 201, rr_part.text
    rr_d = rr_part.json()
    assert rr_d["refund_amount"] == 251.50
    assert rr_d["held_vendor_amount"] == 200.0

    # Electronics requires pickup unless no_pickup_required -> admin decision assigns pickup -> runner completes pickup -> auto-refund executes
    dec = await client.post(
        f"/api/v1/admin/returns/{rr_d['id']}/decision",
        json={"decision": "APPROVED", "responsibility": "VENDOR", "runner_id": onl["runner"].id},
        headers=onl["tokens"]["admin"],
    )
    assert dec.status_code == 200, dec.text
    assert dec.json()["status"] == "PICKUP_ASSIGNED"
    pickup_otp = dec.json()["pickup_otp"]

    pick = await client.post(
        f"/api/v1/runner/returns/{rr_d['id']}/action",
        json={"action": "PICKUP_COMPLETE", "otp": pickup_otp, "restock_item": False},
        headers=onl["tokens"]["runner"],
    )
    assert pick.status_code == 200, pick.text
    p_data = pick.json()
    assert p_data["status"] == "COMPLETED"
    assert p_data["refund_status"] == "COMPLETED"

    # Runner should now have earned REVERSE_PICKUP_FEE in /runner/finances
    run_fin = await client.get("/api/v1/runner/finances", headers=onl["tokens"]["runner"])
    assert run_fin.status_code == 200
    assert run_fin.json()["compensation_earnings"] > 0


@pytest.mark.asyncio
async def test_razorpay_webhooks_refund_processed_and_failed(client: AsyncClient, db_session, monkeypatch):
    tag = uuid.uuid4().hex[:6]
    fx = await _seed_commerce_fixture(
        db_session,
        tag=tag,
        category="Dairy",
        payment_method="ONLINE",
        payment_status="PAID",
        transaction_id=f"pay_rzp_{tag}",
        delivered_hours_ago=1.0,
    )
    order = fx["order"]

    # Force payments.get_razorpay_client().payment.refund to return 'created' (PROCESSING) initially
    import app.api.v1.payments as payments_mod

    class _ProcessingPaymentResource:
        def refund(self, payment_id, data):
            return {
                "id": f"rfnd_hook_{tag}",
                "entity": "refund",
                "payment_id": payment_id,
                "amount": int(data.get("amount", 0)),
                "currency": "INR",
                "status": "created",
            }

    class _ProcessingRazorpayClient(FakeRazorpayClient):
        def __init__(self, *args, **kwargs):
            super().__init__(*args, **kwargs)
            self.payment = _ProcessingPaymentResource()

    monkeypatch.setattr(payments_mod, "get_razorpay_client", lambda: _ProcessingRazorpayClient())

    rr_res = await client.post(
        f"/api/v1/orders/{order.id}/returns",
        json={
            "order_item_id": fx["order_item"].id,
            "quantity": 2,
            "request_type": "REFUND",
            "complaint_subtype": "EXPIRED_ITEM",
            "reason": "Expired dairy product",
        },
        headers=fx["tokens"]["customer"],
    )
    assert rr_res.status_code == 201
    rr_id = rr_res.json()["id"]

    dec = await client.post(
        f"/api/v1/admin/returns/{rr_id}/decision",
        json={"decision": "APPROVED", "responsibility": "VENDOR"},
        headers=fx["tokens"]["admin"],
    )
    assert dec.status_code == 200
    assert dec.json()["refund_status"] == "PROCESSING"

    # 1. Invalid signature must fail
    bad_wh = await client.post(
        "/api/v1/payments/razorpay/webhook",
        content="{}",
        headers={"X-Razorpay-Signature": "invalid_sig", "Content-Type": "application/json"},
    )
    assert bad_wh.status_code == 400

    # 2. Signed refund.failed updates Refund + Order + Notification cleanly
    failed_payload = json.dumps({
        "event": "refund.failed",
        "payload": {
            "refund": {
                "entity": {
                    "id": f"rfnd_hook_{tag}",
                    "payment_id": order.transaction_id,
                    "amount": int(round(order.total_amount * 100)),
                    "error_description": "Beneficiary bank temporary failure",
                    "notes": {"order_id": order.id, "return_request_id": rr_id},
                }
            }
        },
    })
    wh_fail = await client.post(
        "/api/v1/payments/razorpay/webhook",
        content=failed_payload,
        headers={"X-Razorpay-Signature": _webhook_sig(failed_payload), "Content-Type": "application/json"},
    )
    assert wh_fail.status_code == 200
    await db_session.refresh(order)
    assert order.refund_status == "FAILED"

    # 3. Signed refund.processed recovers and completes Refund + Order + ReturnRequest idempotently
    proc_payload = json.dumps({
        "event": "refund.processed",
        "payload": {
            "refund": {
                "entity": {
                    "id": f"rfnd_hook_{tag}",
                    "payment_id": order.transaction_id,
                    "amount": int(round(order.total_amount * 100)),
                    "notes": {"order_id": order.id, "return_request_id": rr_id},
                }
            }
        },
    })
    sig_proc = _webhook_sig(proc_payload)
    wh_ok = await client.post(
        "/api/v1/payments/razorpay/webhook",
        content=proc_payload,
        headers={"X-Razorpay-Signature": sig_proc, "Content-Type": "application/json"},
    )
    assert wh_ok.status_code == 200
    # Replay same webhook -> idempotent, still 1 Refund row
    wh_replay = await client.post(
        "/api/v1/payments/razorpay/webhook",
        content=proc_payload,
        headers={"X-Razorpay-Signature": sig_proc, "Content-Type": "application/json"},
    )
    assert wh_replay.status_code == 200

    await db_session.refresh(order)
    assert order.payment_status == "REFUNDED"
    assert order.refund_status == "PROCESSED"
    refunds_rows = (await db_session.execute(select(Refund).where(Refund.order_id == order.id))).scalars().all()
    assert len(refunds_rows) == 1
    assert refunds_rows[0].status == "COMPLETED"


@pytest.mark.asyncio
async def test_vendor_hold_release_clawback_and_runner_protection(client: AsyncClient, db_session):
    tag = uuid.uuid4().hex[:6]
    # Case A: Runner fault -> Vendor hold released & vendor earnings protected, Runner payout preserved, incident logged
    fx_run = await _seed_commerce_fixture(db_session, tag=f"r{tag}", category="Electronics", item_vendor_price=300.0, item_customer_price=300.0, quantity=1)
    rr_run = await client.post(
        f"/api/v1/orders/{fx_run['order'].id}/returns",
        json={
            "order_item_id": fx_run["order_item"].id,
            "quantity": 1,
            "request_type": "REFUND",
            "complaint_subtype": "DAMAGED_ITEM",
            "reason": "Dropped during delivery transit",
        },
        headers=fx_run["tokens"]["customer"],
    )
    assert rr_run.status_code == 201
    rr_id = rr_run.json()["id"]

    # While open, vendor has hold in /vendor/finances
    vf_before = (await client.get("/api/v1/vendor/finances", headers=fx_run["tokens"]["vendor"])).json()
    assert vf_before["held_amount"] == 300.0

    # Admin approves attributing fault to RUNNER -> vendor hold released!
    dec = await client.post(
        f"/api/v1/admin/returns/{rr_id}/decision",
        json={
            "decision": "APPROVED",
            "responsibility": "RUNNER",
            "responsibility_notes": "Package dropped by runner",
            "runner_id": fx_run["runner"].id,
        },
        headers=fx_run["tokens"]["admin"],
    )
    assert dec.status_code == 200
    assert dec.json()["held_vendor_amount"] == 0.0

    vf_after = (await client.get("/api/v1/vendor/finances", headers=fx_run["tokens"]["vendor"])).json()
    assert vf_after["held_amount"] == 0.0

    # Runner's base delivery payout is preserved even if refund is executed, and verified incident count increases
    rf_ok = await client.get("/api/v1/runner/finances", headers=fx_run["tokens"]["runner"])
    assert rf_ok.status_code == 200
    assert rf_ok.json()["base_delivery_earnings"] == 18.0
    assert rf_ok.json()["verified_responsibility_incidents"] == 1
    assert rf_ok.json()["verified_damage_deductions"] == 0.0

    # Case B: Post-settlement Vendor Clawback Recovery when vendor already got paid before refund (Dairy = no pickup required)
    fx_claw = await _seed_commerce_fixture(db_session, tag=f"w{tag}", category="Dairy", item_vendor_price=150.0, item_customer_price=150.0, quantity=1, delivered_hours_ago=1.0)
    # Record prior PartnerPayout to vendor covering ₹150 earnings
    payout = PartnerPayout(
        id=f"pay_v_{tag}",
        partner_type="vendor",
        partner_id=fx_claw["store"].id,
        recipient_user_id=fx_claw["vendor_user"].id,
        recipient_name=fx_claw["vendor_user"].name,
        amount=150.0,
        payment_method="BANK_TRANSFER",
        transaction_reference=f"UTR{tag}",
        payment_date=datetime.now(timezone.utc) - timedelta(hours=1),
        admin_name="Super Admin",
    )
    db_session.add(payout)
    await db_session.commit()

    rr_claw = await client.post(
        f"/api/v1/orders/{fx_claw['order'].id}/returns",
        json={
            "order_item_id": fx_claw["order_item"].id,
            "quantity": 1,
            "request_type": "REFUND",
            "complaint_subtype": "EXPIRED_ITEM",
            "reason": "Expired item discovered after payout",
        },
        headers=fx_claw["tokens"]["customer"],
    )
    assert rr_claw.status_code == 201
    dec_claw = await client.post(
        f"/api/v1/admin/returns/{rr_claw.json()['id']}/decision",
        json={"decision": "APPROVED", "responsibility": "VENDOR"},
        headers=fx_claw["tokens"]["admin"],
    )
    assert dec_claw.status_code == 200
    assert dec_claw.json()["status"] == "COMPLETED"

    claw_rows = (
        await db_session.execute(
            select(PartnerLedgerAdjustment).where(
                PartnerLedgerAdjustment.partner_id == fx_claw["store"].id,
                PartnerLedgerAdjustment.adjustment_type == "REFUND_CLAWBACK_RECOVERY",
            )
        )
    ).scalars().all()
    assert len(claw_rows) == 1
    assert claw_rows[0].amount < 0

    # Case C: All remaining complaint subtypes & EXCHANGE zero-hold check
    for st in ("QUANTITY_MISMATCH", "WRONG_ITEM", "DELIVERY_ISSUE", "SIZE_MISMATCH", "QUALITY_ISSUE"):
        fx_sub = await _seed_commerce_fixture(db_session, tag=f"{st[:3].lower()}{uuid.uuid4().hex[:4]}", category="Fashion", item_vendor_price=100.0, item_customer_price=100.0, quantity=1)
        r_ex = await client.post(
            f"/api/v1/orders/{fx_sub['order'].id}/returns",
            json={
                "order_item_id": fx_sub["order_item"].id,
                "quantity": 1,
                "request_type": "EXCHANGE" if st == "SIZE_MISMATCH" else "REFUND",
                "complaint_subtype": st,
                "reason": f"Test subtype {st}",
            },
            headers=fx_sub["tokens"]["customer"],
        )
        assert r_ex.status_code == 201, r_ex.text
        if st == "SIZE_MISMATCH":
            assert r_ex.json()["held_vendor_amount"] == 0.0


@pytest.mark.asyncio
async def test_120s_cancel_genuine_exemption_post_dispatch_comp_and_3_strike_fraud_flow(client: AsyncClient, db_session):
    tag = uuid.uuid4().hex[:6]
    # 1. Cancel within 120s window => GENUINE_EXEMPT, 0 strikes, full refund
    fx = await _seed_commerce_fixture(
        db_session,
        tag=f"c1{tag}",
        payment_method="ONLINE",
        payment_status="PAID",
        order_status="PLACED",
        cancel_seconds_delta=100.0,
    )
    cancel_ok = await client.post(f"/api/v1/orders/{fx['order'].id}/cancel", headers=fx["tokens"]["customer"])
    assert cancel_ok.status_code == 200, cancel_ok.text
    assert cancel_ok.json()["status"] == "CANCELLED"

    # Check fraud profile: zero strikes after genuine 120s cancel
    fp0 = await client.get(f"/api/v1/admin/customers/{fx['customer'].id}/fraud-profile", headers=fx["tokens"]["admin"])
    assert fp0.status_code == 200
    assert fp0.json()["user"]["warnings_count"] == 0
    assert fp0.json()["user"]["consecutive_abusive_cancels"] == 0
    assert any(lg["event_type"] == "GENUINE_EXEMPT" and not lg["is_abusive"] for lg in fp0.json()["logs"])

    # Cancel after 120s expired -> blocked 400
    fx_exp = await _seed_commerce_fixture(
        db_session,
        tag=f"ce{tag}",
        payment_method="COD",
        payment_status="PENDING",
        order_status="PLACED",
        cancel_seconds_delta=-30.0,
    )
    cancel_late = await client.post(f"/api/v1/orders/{fx_exp['order'].id}/cancel", headers=fx_exp["tokens"]["customer"])
    assert cancel_late.status_code == 400

    # 2. Admin God-Mode post-dispatch cancel credits POST_DISPATCH_CANCEL_COMP to runner & records abusive strike when flagged
    fx_pd = await _seed_commerce_fixture(
        db_session,
        tag=f"pd{tag}",
        payment_method="ONLINE",
        payment_status="PAID",
        order_status="OUT_FOR_DELIVERY",
    )
    # Attach fx_pd order to same customer so we track Strike 1 on fx['customer']
    fx_pd["order"].customer_id = fx["customer"].id
    await db_session.commit()

    gm_res = await client.post(
        f"/api/v1/admin/orders/{fx_pd['order'].id}/god-mode/cancel",
        params={"reason": "Customer refused at doorstep", "auto_refund": True, "responsibility": "CUSTOMER", "mark_abusive": True},
        headers=fx["tokens"]["admin"],
    )
    assert gm_res.status_code == 200, gm_res.text
    assert gm_res.json()["runner_cancel_compensation"] >= 12.0

    # Strike 1: Warning (COD enabled, ordering allowed)
    fp1 = (await client.get(f"/api/v1/admin/customers/{fx['customer'].id}/fraud-profile", headers=fx["tokens"]["admin"])).json()["user"]
    assert fp1["consecutive_abusive_cancels"] == 1
    assert fp1["cod_disabled"] is False
    assert fp1["ordering_restricted"] is False

    # Strike 2: COD auto-disabled, ONLINE order creation still succeeds!
    s2 = await client.post(
        f"/api/v1/admin/customers/{fx['customer'].id}/record-offence",
        json={"reason_code": "DOORSTEP_REFUSAL_COD", "notes": "2nd verified abusive cancellation"},
        headers=fx["tokens"]["admin"],
    )
    assert s2.status_code == 200
    s2_u = s2.json()["user"]
    assert s2_u["consecutive_abusive_cancels"] == 2
    assert s2_u["cod_disabled"] is True
    assert s2_u["ordering_restricted"] is False

    # COD order blocked with 403 while ONLINE order succeeds (201)
    cod_try = await client.post(
        "/api/v1/orders",
        json={
            "store_id": fx["store"].id,
            "delivery_address_id": fx["address"].id,
            "payment_method": "COD",
            "items": [{"product_id": fx["product"].id, "quantity": 1}],
        },
        headers=fx["tokens"]["customer"],
    )
    assert cod_try.status_code == 403

    onl_try = await client.post(
        "/api/v1/orders",
        json={
            "store_id": fx["store"].id,
            "delivery_address_id": fx["address"].id,
            "payment_method": "ONLINE",
            "items": [{"product_id": fx["product"].id, "quantity": 1}],
        },
        headers=fx["tokens"]["customer"],
    )
    assert onl_try.status_code == 201, onl_try.text

    # Strike 3: TEMPORARY_REVIEW blocks new ONLINE orders too, while existing orders/refunds remain accessible
    s3 = await client.post(
        f"/api/v1/admin/customers/{fx['customer'].id}/record-offence",
        json={"reason_code": "REPEATED_FAKE_CANCELLATION", "notes": "3rd verified abusive cancellation"},
        headers=fx["tokens"]["admin"],
    )
    assert s3.status_code == 200
    s3_u = s3.json()["user"]
    assert s3_u["consecutive_abusive_cancels"] == 3
    assert s3_u["ordering_restricted"] is True

    restricted_try = await client.post(
        "/api/v1/orders",
        json={
            "store_id": fx["store"].id,
            "delivery_address_id": fx["address"].id,
            "payment_method": "ONLINE",
            "items": [{"product_id": fx["product"].id, "quantity": 1}],
        },
        headers=fx["tokens"]["customer"],
    )
    assert restricted_try.status_code == 403

    # Existing orders & refund status remain accessible (200)
    orders_get = await client.get("/api/v1/orders", headers=fx["tokens"]["customer"])
    refunds_get = await client.get("/api/v1/support/refund-status", headers=fx["tokens"]["customer"])
    assert orders_get.status_code == 200
    assert refunds_get.status_code == 200

    # Admin override RESTORE_ALL clears restriction & COD disable, and records AuditLog with actor_id + actor_role
    ov_res = await client.post(
        f"/api/v1/admin/customers/{fx['customer'].id}/override",
        json={"action": "RESTORE_ALL", "notes": "Customer verified dispute resolved"},
        headers=fx["tokens"]["admin"],
    )
    assert ov_res.status_code == 200
    ov_u = ov_res.json()["user"]
    assert ov_u["cod_disabled"] is False
    assert ov_u["ordering_restricted"] is False

    # Completing DELIVERED order resets consecutive_abusive_cancels to 0
    fx_deliv = await _seed_commerce_fixture(
        db_session,
        tag=f"dl{tag}",
        payment_method="COD",
        payment_status="PENDING",
        order_status="OUT_FOR_DELIVERY",
    )
    fx_deliv["order"].customer_id = fx["customer"].id
    fx["customer"].consecutive_abusive_cancels = 1
    await db_session.commit()

    deliv_res = await client.post(
        f"/api/v1/runner/jobs/{fx_deliv['order'].id}/action",
        json={"action": "DELIVER", "delivery_otp": "4321", "cash_collected": True, "collection_mode": "CASH"},
        headers=fx_deliv["tokens"]["runner"],
    )
    assert deliv_res.status_code == 200, deliv_res.text

    fp_reset = (await client.get(f"/api/v1/admin/customers/{fx['customer'].id}/fraud-profile", headers=fx["tokens"]["admin"])).json()["user"]
    assert fp_reset["consecutive_abusive_cancels"] == 0

    # Verify AuditLogs created by admin actions have non-null actor_id & actor_role
    audits = (await db_session.execute(select(AuditLog).where(AuditLog.target_id == fx["customer"].id))).scalars().all()
    assert len(audits) >= 1
    for a in audits:
        assert a.actor_id
        assert a.actor_role
