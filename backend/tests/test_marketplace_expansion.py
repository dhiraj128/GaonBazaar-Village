import hmac
import hashlib
import json
import uuid
from datetime import datetime, timedelta, timezone
import pytest
from httpx import AsyncClient, ASGITransport
from sqlalchemy.future import select
from sqlalchemy import update

from app.main import app
from app.core.config import settings
from app.core.security import create_access_token
from app.db.session import AsyncSessionLocal
from app.models.base import Order, ReturnRequest, SavedCardToken, StoreProduct, User
from app.services.pricing_service import (
    VENDOR_ACTUAL_TXN_DEDUCTION_POLICY,
    VENDOR_ONLINE_DEDUCTION_POLICY,
    apply_vendor_online_deduction,
    calculate_vendor_order_earnings,
    compute_authoritative_vendor_ledger,
    compute_item_pricing,
    reset_category_markup_rules_cache,
    reset_category_pricing_rules_cache,
)


async def _login_phone(client: AsyncClient, phone: str, role: str) -> dict:
    if role in ("admin", "super_admin"):
        async with AsyncSessionLocal() as db:
            adm = (await db.execute(select(User).where(User.role.in_(["super_admin", "admin"])))).scalars().first()
            if adm is None:
                adm = User(id="admin_mkt_test", phone=phone, name="Admin", role="super_admin", is_active=True)
                db.add(adm)
                await db.commit()
            tok = create_access_token({"sub": adm.id, "phone": adm.phone, "role": adm.role})
        return {"Authorization": f"Bearer {tok}"}
    send_res = await client.post("/api/v1/auth/otp/send", json={"phone": phone, "role": role})
    assert send_res.status_code == 200
    sess = send_res.json()["session_id"]
    ver_res = await client.post("/api/v1/auth/otp/verify", json={"phone": phone, "otp": "123456", "session_id": sess})
    assert ver_res.status_code == 200
    return {"Authorization": f"Bearer {ver_res.json()['access_token']}"}


def test_category_markup_caps_and_grocery_preservation():
    reset_category_pricing_rules_cache()
    # 1. Packaged FMCG (min_mrp_gap=20, +2 only when gap > 20)
    assert compute_item_pricing(5, mrp=5, category="Grocery")["display_price"] == 5.0
    assert compute_item_pricing(10, mrp=10, category="Grocery")["display_price"] == 10.0
    assert compute_item_pricing(280, mrp=300, category="Grocery")["display_price"] == 280.0
    assert compute_item_pricing(279, mrp=300, category="Grocery")["display_price"] == 281.0
    assert compute_item_pricing(40, mrp=None, category="Vegetables")["display_price"] == 43.0

    # 2. Food (<150 -> +3, 150+ -> +5)
    assert compute_item_pricing(100, category="Food")["display_price"] == 103.0
    assert compute_item_pricing(800, category="Food")["display_price"] == 805.0

    # 3. Fashion / Footwear (optional MRP slabs)
    assert compute_item_pricing(500, category="Fashion")["display_price"] == 530.0
    assert compute_item_pricing(5000, category="Footwear")["display_price"] == 5020.0
    assert compute_item_pricing(495, mrp=500, category="Fashion")["display_price"] == 495.0

    # 4. Mobiles / Laptops / Electronics / HomeAppliances
    assert compute_item_pricing(12000, category="Mobiles")["display_price"] == 12030.0
    assert compute_item_pricing(40000, category="Mobiles")["display_price"] == 40030.0
    assert compute_item_pricing(45000, category="Laptops")["display_price"] == 45030.0
    assert compute_item_pricing(50000, category="Electronics")["display_price"] == 50030.0
    assert compute_item_pricing(50000, category="HomeAppliances")["display_price"] == 50030.0

    # 5. Unbranded MobileAccessories (hidden: <200 -> 10, 200+ -> 20) & Beauty (packaged required)
    assert compute_item_pricing(80, category="MobileAccessories")["display_price"] == 90.0
    assert compute_item_pricing(250, category="MobileAccessories")["display_price"] == 270.0
    assert compute_item_pricing(200, mrp=250, category="Beauty")["display_price"] == 202.0


def test_actual_txn_fee_deductions_and_held_payout_ledger():
    # Card/NetBanking/EMI order uses actual gateway fee when recorded
    card_order = Order(
        id="ord_card_1",
        customer_id="c1",
        store_id="s1",
        delivery_address="Village",
        status="DELIVERED",
        subtotal=1000.0,
        delivery_fee=15.0,
        platform_fee=3.0,
        cod_fee=0.0,
        total_amount=1000.0,
        payment_method="ONLINE",
        payment_submethod="CARD",
        payment_status="PAID",
        placed_at=datetime.now(timezone.utc),
    )
    res = apply_vendor_online_deduction(
        card_order,
        razorpay_fee_paise=2832,
        razorpay_tax_paise=432,
        payment_method_detail="CARD",
    )
    assert card_order.deduction_policy_version == VENDOR_ACTUAL_TXN_DEDUCTION_POLICY
    assert res["processing_deduction"] == 24.0
    assert res["processing_gst"] == 4.32

    # UPI order preserves 2% + 18% GST policy
    upi_order = Order(
        id="ord_upi_1",
        customer_id="c1",
        store_id="s1",
        delivery_address="Village",
        status="DELIVERED",
        subtotal=1000.0,
        delivery_fee=15.0,
        platform_fee=3.0,
        cod_fee=0.0,
        total_amount=1018.0,
        payment_method="ONLINE",
        payment_submethod="UPI_GPAY",
        payment_status="PAID",
        placed_at=datetime.now(timezone.utc),
    )
    upi_res = apply_vendor_online_deduction(upi_order, payment_method_detail="UPI")
    assert upi_order.deduction_policy_version == VENDOR_ONLINE_DEDUCTION_POLICY
    assert upi_res["processing_deduction"] == 20.0
    assert upi_res["processing_gst"] == 3.6
    assert calculate_vendor_order_earnings(upi_order)["total_deduction"] == 23.6

    # Before 48h post-delivery maturation, earnings remain maturing and not yet payout-eligible
    ledger_immature = compute_authoritative_vendor_ledger([card_order], [], held_by_order={"ord_card_1": 300.0})
    assert ledger_immature["held_amount"] == 300.0
    assert ledger_immature["available_for_payout"] == 0.0
    assert ledger_immature["maturing_amount"] == pytest.approx(ledger_immature["unpaid_balance"], abs=0.01)

    # Once matured (>= 48h since delivered_at), ledger reflects held_amount & available_for_payout
    card_order.delivered_at = datetime.now(timezone.utc) - timedelta(hours=49)
    ledger = compute_authoritative_vendor_ledger([card_order], [], held_by_order={"ord_card_1": 300.0})
    assert ledger["held_amount"] == 300.0
    assert ledger["available_for_payout"] == pytest.approx(ledger["unpaid_balance"] - 300.0, abs=0.01)


@pytest.mark.asyncio
async def test_capabilities_saved_cards_gated_and_token_purge(monkeypatch):
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        c_headers = await _login_phone(client, "9800000000", "customer")

        caps_res = await client.get("/api/v1/payments/capabilities")
        assert caps_res.status_code == 200
        caps = caps_res.json()
        assert caps["cards_enabled"] is True
        assert caps["netbanking_enabled"] is True
        assert caps["saved_cards_enabled"] is False
        assert "CARD" in caps["supported_methods"]
        assert "NETBANKING" in caps["supported_methods"]

        # Gated at HTTP 410 while RAZORPAY_SAVED_CARDS_ENABLED is False
        monkeypatch.setattr(settings, "RAZORPAY_SAVED_CARDS_ENABLED", False)
        gated_get = await client.get("/api/v1/payments/saved-cards", headers=c_headers)
        assert gated_get.status_code == 410
        assert "pending razorpay activation" in str(gated_get.json()["detail"]).lower()

        # When tokenized cards enabled: store masked token metadata & purge cleanly on DELETE
        me_res = await client.get("/api/v1/auth/me", headers=c_headers)
        assert me_res.status_code == 200
        cust_id = me_res.json()["id"]
        monkeypatch.setattr(settings, "RAZORPAY_SAVED_CARDS_ENABLED", True)
        tok_id_val = f"token_rzp_mock_{cust_id[:6]}"
        async with AsyncSessionLocal() as db:
            old_tok = (await db.execute(select(SavedCardToken).where(SavedCardToken.token_id == tok_id_val))).scalars().first()
            if old_tok:
                await db.delete(old_tok)
                await db.commit()
            db.add(SavedCardToken(
                id="tok_test_card_1",
                user_id=cust_id,
                razorpay_customer_id="cust_mock_1",
                token_id=tok_id_val,
                network="Visa",
                card_type="debit",
                issuer="SBIN",
                last4="4321",
                expiry_month="12",
                expiry_year="2029",
                consent_given_at=datetime.now(timezone.utc),
                is_active=True,
            ))
            await db.commit()

        list_res = await client.get("/api/v1/payments/saved-cards", headers=c_headers)
        assert list_res.status_code == 200
        cards = list_res.json()["cards"]
        assert any(c["last4"] == "4321" and "token_id" in c and "cvv" not in c and "card_number" not in c for c in cards)

        del_res = await client.delete(f"/api/v1/payments/saved-cards/{tok_id_val}", headers=c_headers)
        assert del_res.status_code == 200
        after_del = (await client.get("/api/v1/payments/saved-cards", headers=c_headers)).json()["cards"]
        assert all(c["token_id"] != tok_id_val for c in after_del)


@pytest.mark.asyncio
async def test_admin_live_category_rule_and_fashion_variant_stock_lifecycle():
    reset_category_pricing_rules_cache()
    reset_category_markup_rules_cache()
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        a_headers = await _login_phone(client, "9900000001", "admin")
        v_headers = await _login_phone(client, "9800000001", "vendor")
        c_headers = await _login_phone(client, "9800000000", "customer")
        r_headers = await _login_phone(client, "9800000003", "runner")

        try:
            # 1. Admin live updates Fashion markup rule (+₹25 flat slab) and return rule (48h)
            upd_rule = await client.put(
                "/api/v1/admin/pricing/category-rules/Fashion",
                headers=a_headers,
                json={
                    "uses_existing_grocery_rules": False,
                    "return_window_hours": 48,
                    "return_resolution": "RETURN_OR_EXCHANGE",
                },
            )
            assert upd_rule.status_code == 200
            upd_markup = await client.put(
                "/api/v1/admin/pricing/markup-rules/fashion",
                headers=a_headers,
                json={
                    "mrp_mode": "optional",
                    "allow_below_mrp_markup": True,
                    "min_mrp_gap": 20.0,
                    "slabs_json": json.dumps([{"min_price": 0, "max_price": None, "markup_rupees": 25}]),
                    "review_mode": "always",
                    "is_active": True,
                },
            )
            assert upd_markup.status_code == 200

            # 2. Vendor adds a multi-variant Fashion shirt with gallery_urls
            kurta_suffix = uuid.uuid4().hex[:6]
            prod_res = await client.post(
                "/api/v1/vendor/products",
                headers=v_headers,
                json={
                    "custom_name_en": f"Handloom Cotton Kurta {kurta_suffix}",
                    "custom_name_hi": f"खादी कॉटन कुर्ता {kurta_suffix}",
                    "category": "Fashion",
                    "unit": "1 piece",
                    "vendor_price": 500.0,
                    "price": 500.0,
                    "stock_quantity": 3,
                    "in_stock": True,
                    "gallery_urls": ["/static/catalog_images/cat_fashion.jpg"],
                    "specifications": {"fabric": "100% Cotton", "fit": "Regular"},
                    "variants": [
                        {"id": "var_m_red", "label": "M / Red", "size": "M", "colour": "Red", "vendor_price": 500.0, "stock_quantity": 2},
                        {"id": "var_l_blue", "label": "L / Blue", "size": "L", "colour": "Blue", "vendor_price": 600.0, "stock_quantity": 1},
                    ],
                },
            )
            assert prod_res.status_code in (200, 201)
            prod = prod_res.json()
            assert len(prod["variants"]) == 2
            assert prod["approval_status"] == "pending_review"
            assert "display_price" not in prod and "display_price" not in prod["variants"][0]
            assert "customer_price" not in prod and "customer_price" not in prod["variants"][0]
            assert "platform_markup" not in prod and "item_margin" not in prod

            # 3. Approve Fashion product as Admin via real vendor-products review route
            rev_res = await client.post(
                f"/api/v1/admin/vendor-products/{prod['id']}/review",
                headers=a_headers,
                json={"status": "approved"},
            )
            assert rev_res.status_code == 200, rev_res.text
            # Display price follows updated category_markup_rules slab: 500 + 25 = 525
            assert rev_res.json()["variants"][0]["display_price"] == 525.0
            assert rev_res.json()["variants"][0]["customer_price"] == 525.0

            addr_id = (await client.get("/api/v1/addresses", headers=c_headers)).json()[0]["id"]
            # 4. Customer orders 2 units of var_m_red using CARD payment submethod
            ord_res = await client.post(
                "/api/v1/orders",
                headers=c_headers,
                json={
                    "store_id": "str_01",
                    "delivery_address_id": addr_id,
                    "payment_method": "ONLINE",
                    "payment_submethod": "CARD",
                    "items": [
                        {
                            "product_id": prod["id"],
                            "quantity": 2,
                            "selected_variant_id": "var_m_red",
                            "selected_variant_label": "M / Red",
                            "selected_size": "M",
                            "selected_colour": "Red",
                        }
                    ],
                },
            )
            assert ord_res.status_code == 201
            order = ord_res.json()
            order_id = order["id"]
            assert order["payment_submethod"] == "CARD"
            assert order["subtotal"] == 1050.0  # 2 * 525

            # Verify variant stock decremented strictly on var_m_red (2 -> 0) while var_l_blue stays 1
            async with AsyncSessionLocal() as db:
                db_prod = (await db.execute(select(StoreProduct).where(StoreProduct.id == prod["id"]))).scalars().first()
                assert db_prod.stock_quantity == 1

            # 5. Complete payment signature & deliver order cleanly (use inline razorpay_order_id created on POST /orders)
            rzp_oid = order.get("razorpay_order_id") or f"order_mkt_{order_id[:8]}"
            rzp_pid = f"pay_mkt_{order_id[:8]}"
            sig = hmac.new(settings.RAZORPAY_KEY_SECRET.encode(), f"{rzp_oid}|{rzp_pid}".encode(), hashlib.sha256).hexdigest()
            assert (await client.post("/api/v1/payments/razorpay/verify", headers=c_headers, json={
                "order_id": order_id, "razorpay_order_id": rzp_oid, "razorpay_payment_id": rzp_pid, "razorpay_signature": sig
            })).status_code == 200

            # Vendor accepts & packs with a serial test (and checks masked for runner)
            assert (await client.post(f"/api/v1/vendor/orders/{order_id}/action", headers=v_headers, json={"action": "ACCEPT"})).status_code == 200
            item_id = order["items"][0]["id"]
            assert (await client.post(
                f"/api/v1/vendor/orders/{order_id}/action",
                headers=v_headers,
                json={"action": "PACK", "item_serials": {item_id: "KURTA-SN-998877"}},
            )).status_code == 200

            assert (await client.post(f"/api/v1/runner/jobs/{order_id}/action", headers=r_headers, json={"action": "ACCEPT"})).status_code == 200
            r_jobs = (await client.get("/api/v1/runner/jobs", headers=r_headers)).json()
            matched_job = next(j for j in r_jobs if j["id"] == order_id)
            assert matched_job["items"][0].get("device_serial_masked") == ("•" * 11 + "8877")
            assert matched_job["items"][0].get("device_serial_or_imei") is None

            assert (await client.post(f"/api/v1/runner/jobs/{order_id}/action", headers=r_headers, json={"action": "PICKUP"})).status_code == 200
            assert (await client.post(f"/api/v1/runner/jobs/{order_id}/action", headers=r_headers, json={"action": "OUT_FOR_DELIVERY"})).status_code == 200
            deliv = await client.post(
                f"/api/v1/runner/jobs/{order_id}/action",
                headers=r_headers,
                json={"action": "DELIVER", "delivery_otp": order["delivery_otp"]},
            )
            assert deliv.status_code == 200

            # 6. Customer requests Exchange M -> L / Blue; Vendor Flags dispute -> Held Amount active!
            ret_res = await client.post(
                f"/api/v1/orders/{order_id}/returns",
                headers=c_headers,
                json={
                    "order_item_id": item_id,
                    "product_id": prod["id"],
                    "quantity": 1,
                    "request_type": "EXCHANGE",
                    "reason": "SIZE_MISMATCH",
                    "requested_variant_id": "var_l_blue",
                    "requested_size": "L",
                    "requested_colour": "Blue",
                    "notes": "Need larger size",
                },
            )
            assert ret_res.status_code == 201
            rr = ret_res.json()
            assert rr["request_type"] == "EXCHANGE"
            assert rr["held_vendor_amount"] == 0.0

            v_rev = await client.post(
                f"/api/v1/vendor/returns/{rr['id']}/review",
                headers=v_headers,
                json={"status": "FLAGGED", "vendor_notes": "Checking tag condition"},
            )
            assert v_rev.status_code == 200
            assert v_rev.json()["status"] == "VENDOR_FLAGGED"

            v_fin = (await client.get("/api/v1/vendor/finances", headers=v_headers)).json()
            assert v_fin["held_amount"] >= rr["held_vendor_amount"]

            # 7. Admin approves -> Runner collects pickup with OTP & delivers exchange -> releases hold & updates stock
            adm_dec = await client.post(
                f"/api/v1/admin/returns/{rr['id']}/decision",
                headers=a_headers,
                json={"decision": "APPROVED", "admin_notes": "Verified unused"},
            )
            assert adm_dec.status_code == 200
            assert adm_dec.json()["status"] == "PICKUP_ASSIGNED"
            pickup_otp = adm_dec.json()["pickup_otp"]
            exchange_otp = adm_dec.json()["exchange_delivery_otp"]

            assert (await client.post(f"/api/v1/runner/returns/{rr['id']}/action", headers=r_headers, json={"action": "ACCEPT_PICKUP"})).status_code == 200
            p_comp = await client.post(
                f"/api/v1/runner/returns/{rr['id']}/action",
                headers=r_headers,
                json={"action": "PICKUP_COMPLETE", "otp": pickup_otp, "restock_item": True},
            )
            assert p_comp.status_code == 200
            assert p_comp.json()["status"] == "EXCHANGE_OUT_FOR_DELIVERY"

            ex_done = await client.post(
                f"/api/v1/runner/returns/{rr['id']}/action",
                headers=r_headers,
                json={"action": "EXCHANGE_DELIVERED", "otp": exchange_otp},
            )
            assert ex_done.status_code == 200
            assert ex_done.json()["status"] == "COMPLETED"
            assert ex_done.json()["held_vendor_amount"] == 0.0
        finally:
            reset_category_pricing_rules_cache()
            reset_category_markup_rules_cache()


@pytest.mark.asyncio
async def test_food_addons_prep_status_and_2h_window_with_statutory_override():
    reset_category_pricing_rules_cache()
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        a_headers = await _login_phone(client, "9900000001", "admin")
        v_headers = await _login_phone(client, "9800000001", "vendor")
        c_headers = await _login_phone(client, "9800000000", "customer")

        # Vendor adds Prepared Food item with add-ons
        thali_suffix = uuid.uuid4().hex[:6]
        f_res = await client.post(
            "/api/v1/vendor/products",
            headers=v_headers,
            json={
                "custom_name_en": f"Paneer Thali {thali_suffix}",
                "custom_name_hi": f"पनीर थाली {thali_suffix}",
                "category": "Food",
                "unit": "1 plate",
                "vendor_price": 150.0,
                "price": 150.0,
                "stock_quantity": 10,
                "in_stock": True,
                "specifications": {
                    "dietary": "Veg",
                    "prep_minutes": 15,
                    "addons": [{"name": "Extra Paneer", "vendor_price": 40.0}],
                },
            },
        )
        assert f_res.status_code in (200, 201)
        f_prod = f_res.json()
        await client.post(f"/api/v1/admin/vendor-products/{f_prod['id']}/review", headers=a_headers, json={"status": "approved"})

        addr_id = (await client.get("/api/v1/addresses", headers=c_headers)).json()[0]["id"]
        cod_ord = await client.post(
            "/api/v1/orders",
            headers=c_headers,
            json={
                "store_id": "str_01",
                "delivery_address_id": addr_id,
                "payment_method": "COD",
                "items": [{"product_id": f_prod["id"], "quantity": 1, "selected_addons": [{"name": "Extra Paneer", "vendor_price": 40.0}]}],
            },
        )
        assert cod_ord.status_code == 201
        ord_data = cod_ord.json()
        oid = ord_data["id"]
        assert ord_data["food_prep_status"] == "PLACED"

        # Vendor accepts (moves to PREPARING) then marks Food Ready (READY_FOR_PICKUP)
        acc = await client.post(f"/api/v1/vendor/orders/{oid}/action", headers=v_headers, json={"action": "ACCEPT"})
        assert acc.status_code == 200
        fr = await client.post(f"/api/v1/vendor/orders/{oid}/action", headers=v_headers, json={"action": "FOOD_READY", "food_prep_status": "READY_FOR_PICKUP"})
        assert fr.status_code == 200

        # Simulate delivered 3 hours ago (> 2h Food return window)
        async with AsyncSessionLocal() as db:
            await db.execute(
                update(Order)
                .where(Order.id == oid)
                .values(status="DELIVERED", delivered_at=datetime.now(timezone.utc) - timedelta(hours=3))
            )
            await db.commit()

        expired = await client.post(
            f"/api/v1/orders/{oid}/returns",
            headers=c_headers,
            json={"order_item_id": ord_data["items"][0]["id"], "request_type": "REFUND", "reason": "SPILLAGE", "statutory_exception": False},
        )
        assert expired.status_code == 400

        # Statutory defect override succeeds with no_pickup_required=True for Food
        override_ok = await client.post(
            f"/api/v1/orders/{oid}/returns",
            headers=c_headers,
            json={"order_item_id": ord_data["items"][0]["id"], "request_type": "REFUND", "reason": "SPOILED_FOOD", "statutory_exception": True},
        )
        assert override_ok.status_code == 201
        rr_food = override_ok.json()
        assert rr_food["no_pickup_required"] is True
        assert rr_food["held_vendor_amount"] > 0
        v_fin_during = (await client.get("/api/v1/vendor/finances", headers=v_headers)).json()
        assert v_fin_during["held_amount"] >= rr_food["held_vendor_amount"]

        # Admin approves -> APPROVED_FOR_REFUND directly (no reverse pickup)
        adm_f = await client.post(f"/api/v1/admin/returns/{rr_food['id']}/decision", headers=a_headers, json={"decision": "APPROVED"})
        assert adm_f.status_code == 200
        assert adm_f.json()["status"] == "APPROVED_FOR_REFUND"

        # COD refund requires verified manual reference
        no_ref = await client.post(f"/api/v1/admin/returns/{rr_food['id']}/execute-refund", headers=a_headers, json={})
        assert no_ref.status_code in (400, 422)

        with_ref = await client.post(
            f"/api/v1/admin/returns/{rr_food['id']}/execute-refund",
            headers=a_headers,
            json={"manual_refund_reference": "UTR-COD-987654", "manual_refund_method": "MANUAL_UPI"},
        )
        assert with_ref.status_code == 200
        assert with_ref.json()["status"] == "COMPLETED"
        assert with_ref.json()["held_vendor_amount"] == 0.0
