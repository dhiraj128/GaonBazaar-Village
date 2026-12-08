import time
import hmac
import hashlib
from datetime import datetime, timedelta, timezone
import pytest
from httpx import AsyncClient, ASGITransport
from sqlalchemy import update
from app.main import app
from app.core.config import settings
from app.db.session import AsyncSessionLocal
from app.models.base import Order
from tests.conftest import issue_and_verify_test_token, verify_test_partner_aadhaar

@pytest.mark.asyncio
async def test_complete_manual_payment_and_settlement_scenarios():
    """
    Complete Autonomous Verification Suite for Manual Payment & Settlement System:
    Scenario A: Online Payment Order -> verified, not auto-marked paid
    Scenario B: COD Order -> cash held tracked separately from earnings
    Scenario C: Manual Vendor Payout -> partial disbursement & ledger update
    Scenario D: Manual Runner Payout -> delivery fee disbursed without touching COD cash
    Scenario E: Multiple Disbursements & Partials -> chronological persistent ledger
    Scenario F: Cross-Application Data Synchronization -> 100% matching values across views
    Scenario G: Security & Edge Cases -> overpayment rejection, duplicate UTR rejection
    """
    admin_headers = {"X-Admin-Key": settings.ADMIN_API_KEY}

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        # Create unique authenticated actors with valid 10-digit numeric phone numbers
        ts = int(time.time() * 100) % 100000000
        vendor_phone = f"98{ts:08d}"
        runner_phone = f"97{ts:08d}"
        customer_phone = f"96{ts:08d}"
        suffix = str(ts)[-4:]

        vendor_headers = await issue_and_verify_test_token(client, vendor_phone, "vendor", f"Kiran Store {suffix}")
        runner_headers = await issue_and_verify_test_token(client, runner_phone, "runner", f"Rider {suffix}")
        customer_headers = await issue_and_verify_test_token(client, customer_phone, "customer", f"Buyer {suffix}")
        await verify_test_partner_aadhaar(client, vendor_headers, name=f"Vendor {suffix}")
        await verify_test_partner_aadhaar(client, runner_headers, name=f"Rider {suffix}")

        # 1. Onboard Vendor with clean Bank Account details
        store_onboard_res = await client.post(
            "/api/v1/stores/onboard",
            headers=vendor_headers,
            json={
                "shop_name": f"Kiran Kirana {suffix}",
                "owner_name": f"Vendor {suffix}",
                "category": "Grocery",
                "latitude": 26.1200,
                "longitude": 85.3900,
                "village": "Minapur Rural Hub",
                "landmark": "Near Panchayat Bhawan",
                "block": "Minapur",
                "district": "Muzaffarpur",
                "account_holder_name": f"Vendor {suffix}",
                "account_number": "123456789012",
                "ifsc_code": "SBIN0001234"
            }
        )
        assert store_onboard_res.status_code == 200
        store_id = store_onboard_res.json()["id"]

        # Approve store via Super Admin KYC
        appr_store = await client.post(f"/api/v1/admin/kyc/vendor/{store_id}/approve", headers=admin_headers)
        assert appr_store.status_code == 200

        # Add products to store:
        # Product 1: Packaged item (Vendor Price: ₹48, MRP: ₹50 -> Customer Price: ₹50, Markup: ₹2)
        p1_res = await client.post(
            "/api/v1/vendor/products",
            headers=vendor_headers,
            json={
                "custom_name_en": "Fortune Mustard Oil 1L",
                "custom_name_hi": "फॉर्च्यून सरसों तेल 1L",
                "category": "Grocery",
                "unit": "1 L",
                "vendor_price": 48.0,
                "mrp": 50.0,
                "price": 48.0,
                "stock_quantity": 50,
                "image_url": "https://example.com/oil.jpg"
            }
        )
        assert p1_res.status_code == 200
        prod1_id = p1_res.json()["id"]

        # 2. Onboard Runner with clean Bank Account details
        runner_onboard_res = await client.post(
            "/api/v1/runners/onboard",
            headers=runner_headers,
            json={
                "full_name": f"Rider {suffix}",
                "vehicle_type": "Motorcycle",
                "vehicle_number": "BR-06-AB-1234",
                "driving_licence_no": "DL-BR06-2022001",
                "account_holder_name": f"Rider {suffix}",
                "account_number": "987654321098",
                "ifsc_code": "PUNB0004321",
                "latitude": 26.1210,
                "longitude": 85.3910
            }
        )
        assert runner_onboard_res.status_code == 200
        runner_id = runner_onboard_res.json()["id"]

        # Approve runner via Super Admin KYC
        appr_runner = await client.post(f"/api/v1/admin/kyc/runner/{runner_id}/approve", headers=admin_headers)
        assert appr_runner.status_code == 200

        # Create customer delivery address
        addr_res = await client.post(
            "/api/v1/addresses",
            headers=customer_headers,
            json={
                "title": "Home",
                "recipient_name": f"Buyer {suffix}",
                "phone": customer_phone,
                "latitude": 26.1220,
                "longitude": 85.3920,
                "village": "Minapur Rural Hub",
                "block": "Minapur",
                "district": "Muzaffarpur",
                "state": "Bihar",
                "is_default": True
            }
        )
        assert addr_res.status_code == 201
        address_id = addr_res.json()["id"]

        # Set store and runner online
        await client.patch("/api/v1/stores/status", headers=vendor_headers, json={"is_online": True})
        await client.patch("/api/v1/runner/status", headers=runner_headers, json={"is_online": True})
        await client.post("/api/v1/runner/location", headers=runner_headers, json={"latitude": 26.1210, "longitude": 85.3910})

        # =====================================================================
        # SCENARIO A: Online Payment Order (UPI Intent Checkout)
        # =====================================================================
        # Customer creates online order
        order_online_res = await client.post(
            "/api/v1/orders",
            headers=customer_headers,
            json={
                "store_id": store_id,
                "delivery_address_id": address_id,
                "payment_method": "ONLINE",
                "items": [{"product_id": prod1_id, "quantity": 2}]
            }
        )
        assert order_online_res.status_code == 201
        online_order_data = order_online_res.json()
        online_order_id = online_order_data["id"]
        online_otp = online_order_data["delivery_otp"]

        # Customer creates Razorpay order & verifies payment signature via FastAPI
        rzp_create_res = await client.post(
            "/api/v1/payments/razorpay/order",
            headers=customer_headers,
            json={"order_id": online_order_id}
        )
        assert rzp_create_res.status_code == 200
        rzp_oid = rzp_create_res.json()["razorpay_order_id"]
        rzp_pid = f"pay_rzp_{suffix}"
        rzp_sig = hmac.new(
            settings.RESOLVED_RAZORPAY_KEY_SECRET.encode("utf-8"),
            f"{rzp_oid}|{rzp_pid}".encode("utf-8"),
            hashlib.sha256
        ).hexdigest()

        pay_verify_res = await client.post(
            "/api/v1/payments/razorpay/verify",
            headers=customer_headers,
            json={
                "order_id": online_order_id,
                "razorpay_order_id": rzp_oid,
                "razorpay_payment_id": rzp_pid,
                "razorpay_signature": rzp_sig
            }
        )
        assert pay_verify_res.status_code == 200

        # Vendor accepts and packs online order
        v_acc_a = await client.post(f"/api/v1/vendor/orders/{online_order_id}/action", headers=vendor_headers, json={"action": "ACCEPT"})
        assert v_acc_a.status_code == 200
        v_pack_a = await client.post(f"/api/v1/vendor/orders/{online_order_id}/action", headers=vendor_headers, json={"action": "PACK"})
        assert v_pack_a.status_code == 200

        # Runner accepts, picks up, out for delivery, and delivers
        r_acc_a = await client.post(f"/api/v1/runner/jobs/{online_order_id}/action", headers=runner_headers, json={"action": "ACCEPT"})
        assert r_acc_a.status_code == 200
        r_pick_a = await client.post(f"/api/v1/runner/jobs/{online_order_id}/action", headers=runner_headers, json={"action": "PICKUP"})
        assert r_pick_a.status_code == 200
        r_out_a = await client.post(f"/api/v1/runner/jobs/{online_order_id}/action", headers=runner_headers, json={"action": "OUT_FOR_DELIVERY"})
        assert r_out_a.status_code == 200
        deliv_res_a = await client.post(
            f"/api/v1/runner/jobs/{online_order_id}/action",
            headers=runner_headers,
            json={
                "action": "DELIVER",
                "delivery_otp": online_otp,
                "collection_mode": "DIRECT_UPI",
                "cash_collected": False
            }
        )
        assert deliv_res_a.status_code == 200

        # Check vendor finances:
        # Gross vendor price = ₹48 * 2 = ₹96.00
        # Paid Razorpay online order deducts 2% (₹1.92) + 18% GST on 2% (₹0.35) = ₹2.27
        # Net eligible earnings = ₹96.00 - ₹2.27 = ₹93.73
        v_fin_a = await client.get("/api/v1/vendor/finances", headers=vendor_headers)
        assert v_fin_a.status_code == 200
        v_data_a = v_fin_a.json()
        assert v_data_a["gross_sales"] == 96.0
        assert v_data_a["online_processing_deduction"] == 1.92
        assert v_data_a["online_processing_gst"] == 0.35
        assert v_data_a["total_eligible_earnings"] == 93.73
        assert v_data_a["total_paid"] == 0.0
        assert v_data_a["unpaid_balance"] == 93.73
        assert v_data_a["payout_status"] == "UNPAID" # NOT automatically marked settled!

        # Check runner finances:
        # Runner receives 80% of delivery fee
        r_fin_a = await client.get("/api/v1/runner/finances", headers=runner_headers)
        assert r_fin_a.status_code == 200
        r_data_a = r_fin_a.json()
        assert r_data_a["total_paid"] == 0.0
        assert r_data_a["unpaid_balance"] > 0
        assert r_data_a["payout_status"] == "UNPAID"
        assert r_data_a["cash_collected_to_remit"] == 0.0 # No cash collected for online order

        # =====================================================================
        # SCENARIO B: Cash on Delivery (COD) Order
        # =====================================================================
        order_cod_res = await client.post(
            "/api/v1/orders",
            headers=customer_headers,
            json={
                "store_id": store_id,
                "delivery_address_id": address_id,
                "payment_method": "COD",
                "items": [{"product_id": prod1_id, "quantity": 1}]
            }
        )
        assert order_cod_res.status_code == 201
        cod_order_data = order_cod_res.json()
        cod_order_id = cod_order_data["id"]
        cod_otp = cod_order_data["delivery_otp"]

        # Vendor accepts and packs COD order
        v_acc_b = await client.post(f"/api/v1/vendor/orders/{cod_order_id}/action", headers=vendor_headers, json={"action": "ACCEPT"})
        assert v_acc_b.status_code == 200
        v_pack_b = await client.post(f"/api/v1/vendor/orders/{cod_order_id}/action", headers=vendor_headers, json={"action": "PACK"})
        assert v_pack_b.status_code == 200

        # Runner accepts, picks up, out for delivery, and delivers COD with cash collected = True
        r_acc_b = await client.post(f"/api/v1/runner/jobs/{cod_order_id}/action", headers=runner_headers, json={"action": "ACCEPT"})
        assert r_acc_b.status_code == 200
        r_pick_b = await client.post(f"/api/v1/runner/jobs/{cod_order_id}/action", headers=runner_headers, json={"action": "PICKUP"})
        assert r_pick_b.status_code == 200
        r_out_b = await client.post(f"/api/v1/runner/jobs/{cod_order_id}/action", headers=runner_headers, json={"action": "OUT_FOR_DELIVERY"})
        assert r_out_b.status_code == 200
        deliv_res_b = await client.post(
            f"/api/v1/runner/jobs/{cod_order_id}/action",
            headers=runner_headers,
            json={
                "action": "DELIVER",
                "delivery_otp": cod_otp,
                "collection_mode": "CASH",
                "cash_collected": True
            }
        )
        assert deliv_res_b.status_code == 200

        # Check runner finances:
        # COD Cash in Hand liability must have increased by total order amount
        r_fin_b = await client.get("/api/v1/runner/finances", headers=runner_headers)
        assert r_fin_b.status_code == 200
        r_data_b = r_fin_b.json()
        assert r_data_b["cash_collected_to_remit"] > 0
        cod_held = r_data_b["cash_collected_to_remit"]

        # Vendor earnings must increase by full 1 * ₹48 = ₹48 with ₹0 deduction on COD (Total = ₹93.73 + ₹48 = ₹141.73)
        # Newly delivered orders are in the 48h maturation window until 2 days post-delivery
        v_fin_b = await client.get("/api/v1/vendor/finances", headers=vendor_headers)
        assert v_fin_b.status_code == 200
        assert v_fin_b.json()["gross_sales"] == 144.0
        assert v_fin_b.json()["online_processing_deduction"] == 1.92
        assert v_fin_b.json()["online_processing_gst"] == 0.35
        assert v_fin_b.json()["total_eligible_earnings"] == 141.73
        assert v_fin_b.json()["unpaid_balance"] == 141.73
        assert v_fin_b.json()["maturing_amount"] == 141.73
        assert v_fin_b.json()["available_for_payout"] == 0.0

        # Super Admin COD Reconciliation view
        cod_admin_res = await client.get("/api/v1/admin/settlements/cod", headers=admin_headers)
        assert cod_admin_res.status_code == 200
        runner_cod_rec = next(r for r in cod_admin_res.json() if r["runner_id"] == runner_id)
        assert runner_cod_rec["cash_held_inr"] == cod_held

        # =====================================================================
        # SCENARIO C: 48h Maturation Gate & Manual Vendor Payout
        # =====================================================================
        # Attempting payout within 48h of delivery must be rejected cleanly
        premature_res = await client.post(
            "/api/v1/admin/settlements/record-payout",
            headers=admin_headers,
            json={
                "partner_type": "vendor",
                "partner_id": store_id,
                "amount": 100.0,
                "payment_method": "BANK_TRANSFER",
                "transaction_reference": f"EARLY_V_{suffix}",
            },
        )
        assert premature_res.status_code == 400
        assert "48h" in premature_res.json()["detail"]

        # Age delivered orders past 48h maturation window (T+49h)
        matured_dt = datetime.now(timezone.utc) - timedelta(hours=49)
        async with AsyncSessionLocal() as db:
            await db.execute(
                update(Order)
                .where(Order.id.in_([online_order_id, cod_order_id]))
                .values(delivered_at=matured_dt)
            )
            await db.commit()

        v_fin_matured = (await client.get("/api/v1/vendor/finances", headers=vendor_headers)).json()
        assert v_fin_matured["maturing_amount"] == 0.0
        assert v_fin_matured["available_for_payout"] == 141.73
        r_fin_matured = (await client.get("/api/v1/runner/finances", headers=runner_headers)).json()
        assert r_fin_matured["maturing_amount"] == 0.0
        assert r_fin_matured["available_for_payout"] == r_data_b["unpaid_balance"]

        # Vendor unpaid balance is ₹141.73. Admin pays partial ₹100.00 via Bank Transfer (NEFT)
        utr_v1 = f"NEFT_V_{suffix}_001"
        payout_v1_res = await client.post(
            "/api/v1/admin/settlements/record-payout",
            headers=admin_headers,
            json={
                "partner_type": "vendor",
                "partner_id": store_id,
                "amount": 100.0,
                "payment_method": "BANK_TRANSFER",
                "transaction_reference": utr_v1,
                "notes": "Partial disbursement for week 1"
            }
        )
        assert payout_v1_res.status_code == 200
        pv1_data = payout_v1_res.json()
        assert pv1_data["success"] is True
        assert pv1_data["amount_paid"] == 100.0
        assert pv1_data["total_paid_to_date"] == 100.0
        assert pv1_data["remaining_unpaid_balance"] == 41.73
        assert pv1_data["payout_status"] == "PARTIALLY_PAID"

        # Check vendor finances view:
        v_fin_c = await client.get("/api/v1/vendor/finances", headers=vendor_headers)
        assert v_fin_c.status_code == 200
        v_data_c = v_fin_c.json()
        assert v_data_c["total_eligible_earnings"] == 141.73
        assert v_data_c["total_paid"] == 100.0
        assert v_data_c["unpaid_balance"] == 41.73
        assert v_data_c["payout_status"] == "PARTIALLY_PAID"
        assert len(v_data_c["payout_history"]) == 1
        assert v_data_c["payout_history"][0]["transaction_reference"] == utr_v1

        # =====================================================================
        # SCENARIO D: Manual Runner Payout (Delivery Fees Disbursed Independently)
        # =====================================================================
        r_current_unpaid = r_data_b["unpaid_balance"]
        pay_runner_amt = round(r_current_unpaid * 0.6, 2)
        utr_r1 = f"UPI_R_{suffix}_001"

        payout_r1_res = await client.post(
            "/api/v1/admin/settlements/record-payout",
            headers=admin_headers,
            json={
                "partner_type": "runner",
                "partner_id": runner_id,
                "amount": pay_runner_amt,
                "payment_method": "UPI",
                "transaction_reference": utr_r1,
                "notes": "Runner delivery incentive payout"
            }
        )
        assert payout_r1_res.status_code == 200

        # Verify runner's COD cash in hand is STRICTLY UNAFFECTED
        r_fin_d = await client.get("/api/v1/runner/finances", headers=runner_headers)
        assert r_fin_d.status_code == 200
        r_data_d = r_fin_d.json()
        assert r_data_d["cash_collected_to_remit"] == cod_held # Unaffected!
        assert r_data_d["total_paid"] == pay_runner_amt
        assert r_data_d["unpaid_balance"] == round(r_current_unpaid - pay_runner_amt, 2)
        assert r_data_d["payout_status"] == "PARTIALLY_PAID"

        # Hub Manager records COD Cash Deposit of ₹cod_held at local hub
        deposit_res = await client.post(
            "/api/v1/admin/settlements/cod-deposit",
            headers=admin_headers,
            json={
                "runner_id": runner_id,
                "amount": cod_held,
                "receipt_reference": f"HUB-REC-{suffix}",
                "notes": "Cash submitted at evening hub close"
            }
        )
        assert deposit_res.status_code == 200

        # After cash deposit, runner's COD cash liability clears to 0.0
        r_fin_d2 = await client.get("/api/v1/runner/finances", headers=runner_headers)
        assert r_fin_d2.json()["cash_collected_to_remit"] == 0.0

        # =====================================================================
        # SCENARIO E: Multiple Disbursements & Partials (Chronological Ledger)
        # =====================================================================
        # Pay the remaining ₹41.73 to vendor
        utr_v2 = f"UPI_V_{suffix}_002"
        payout_v2_res = await client.post(
            "/api/v1/admin/settlements/record-payout",
            headers=admin_headers,
            json={
                "partner_type": "vendor",
                "partner_id": store_id,
                "amount": 41.73,
                "payment_method": "UPI",
                "transaction_reference": utr_v2,
                "notes": "Final settlement clearing remaining balance"
            }
        )
        assert payout_v2_res.status_code == 200
        pv2_data = payout_v2_res.json()
        assert pv2_data["total_paid_to_date"] == 141.73
        assert pv2_data["remaining_unpaid_balance"] == 0.0
        assert pv2_data["payout_status"] == "FULLY_PAID"

        # Verify persistent payout ledger history
        history_res = await client.get(
            f"/api/v1/admin/settlements/payout-history?partner_type=vendor&partner_id={store_id}",
            headers=admin_headers
        )
        assert history_res.status_code == 200
        v_history = history_res.json()
        assert len(v_history) == 2
        refs = [h["transaction_reference"] for h in v_history]
        assert utr_v1 in refs
        assert utr_v2 in refs

        # =====================================================================
        # SCENARIO F: Cross-Application Data Synchronization
        # =====================================================================
        # Super Admin Settlements view
        admin_sett_res = await client.get("/api/v1/admin/settlements", headers=admin_headers)
        assert admin_sett_res.status_code == 200
        admin_sett = admin_sett_res.json()

        admin_vendor = next(v for v in admin_sett["vendor_settlements"] if v["store_id"] == store_id)
        assert admin_vendor["gross_sales"] == 144.0
        assert admin_vendor["online_processing_deduction"] == 1.92
        assert admin_vendor["online_processing_gst"] == 0.35
        assert admin_vendor["total_eligible_earnings"] == 141.73
        assert admin_vendor["total_paid"] == 141.73
        assert admin_vendor["unpaid_balance"] == 0.0
        assert admin_vendor["payout_status"] == "FULLY_PAID"

        # Compare with Vendor app finance view
        v_fin_final = await client.get("/api/v1/vendor/finances", headers=vendor_headers)
        v_final_data = v_fin_final.json()
        assert v_final_data["total_eligible_earnings"] == admin_vendor["total_eligible_earnings"]
        assert v_final_data["total_paid"] == admin_vendor["total_paid"]
        assert v_final_data["unpaid_balance"] == admin_vendor["unpaid_balance"]
        assert v_final_data["payout_status"] == admin_vendor["payout_status"]

        # Super Admin CSV exports only export UNPAID partners
        v_csv_res = await client.get("/api/v1/admin/settlements/payouts/vendor-csv", headers=admin_headers)
        assert v_csv_res.status_code == 200
        # Since this vendor has unpaid_balance == 0, they should NOT be in the payout CSV
        assert store_id not in v_csv_res.text

        # =====================================================================
        # SCENARIO G: Security & Edge Cases
        # =====================================================================
        # 1. Overpayment rejected (vendor unpaid is 0.0, attempt to pay ₹50)
        overpay_res = await client.post(
            "/api/v1/admin/settlements/record-payout",
            headers=admin_headers,
            json={
                "partner_type": "vendor",
                "partner_id": store_id,
                "amount": 50.0,
                "payment_method": "UPI",
                "transaction_reference": f"OVERPAY_{suffix}"
            }
        )
        assert overpay_res.status_code == 400
        assert "exceeds outstanding unpaid balance" in overpay_res.json()["detail"]

        # 2. Duplicate transaction reference / UTR rejected
        dup_utr_res = await client.post(
            "/api/v1/admin/settlements/record-payout",
            headers=admin_headers,
            json={
                "partner_type": "vendor",
                "partner_id": store_id,
                "amount": 10.0,
                "payment_method": "UPI",
                "transaction_reference": utr_v1 # Already used!
            }
        )
        assert dup_utr_res.status_code == 400
        assert "Duplicate payment reference" in dup_utr_res.json()["detail"]

        # 3. Negative or zero amount rejected
        zero_res = await client.post(
            "/api/v1/admin/settlements/record-payout",
            headers=admin_headers,
            json={
                "partner_type": "vendor",
                "partner_id": store_id,
                "amount": 0.0,
                "payment_method": "UPI",
                "transaction_reference": f"ZERO_{suffix}"
            }
        )
        assert zero_res.status_code == 400

        # 4. Non-existent partner rejected with 404
        non_existent_res = await client.post(
            "/api/v1/admin/settlements/record-payout",
            headers=admin_headers,
            json={
                "partner_type": "vendor",
                "partner_id": "non_existent_store_999",
                "amount": 10.0,
                "payment_method": "UPI",
                "transaction_reference": f"VALID_REF_{suffix}"
            }
        )
        assert non_existent_res.status_code == 404

        # 5. Verify Zero automatic split & 2% + 18% GST online vendor deduction (COD remains ₹0 deduction)
        assert admin_sett["total_online_gateway_fee"] >= 2.27
        assert admin_sett["vendor_processing_deduction_total"] >= 1.92
        assert admin_sett["vendor_processing_gst_total"] >= 0.35
        assert admin_vendor["online_processing_deduction"] == 1.92
        assert admin_vendor["online_processing_gst"] == 0.35
        assert admin_vendor["total_deductions"] == 2.27
        # Vendor received net earnings after 2% + 18% GST on online order (₹93.73) + 100% on COD order (₹48.00) = ₹141.73
        assert admin_vendor["total_eligible_earnings"] == 141.73
        assert admin_vendor["platform_commission"] == 0.0

        # 6. Fallback: Switch unconfirmed Online order to COD
        ord_fallback_res = await client.post(
            "/api/v1/orders",
            headers=customer_headers,
            json={
                "store_id": store_id,
                "delivery_address_id": address_id,
                "payment_method": "ONLINE",
                "items": [{"product_id": prod1_id, "quantity": 1}]
            }
        )
        assert ord_fallback_res.status_code == 201
        fallback_oid = ord_fallback_res.json()["id"]

        # Customer switches to COD
        switch_res = await client.post(
            f"/api/v1/orders/{fallback_oid}/switch-to-cod",
            headers=customer_headers
        )
        assert switch_res.status_code == 200
        assert switch_res.json()["payment_method"] == "COD"
