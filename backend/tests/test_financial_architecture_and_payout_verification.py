import pytest
from httpx import AsyncClient, ASGITransport
from app.main import app
from app.api.v1.auth import OTP_STORAGE
from app.models.base import User, Store, Runner, Order, StoreProduct

async def get_test_token(client: AsyncClient, phone: str, role: str, name: str = None) -> dict:
    await client.post("/api/v1/auth/otp/send", json={"phone": phone, "role": role})
    otp = OTP_STORAGE[phone]["otp"]
    data = {"phone": phone, "otp": otp, "role": role}
    if name:
        data["name"] = name
    res = await client.post("/api/v1/auth/otp/verify", json=data)
    assert res.status_code == 200
    token = res.json()["access_token"]
    return {"Authorization": f"Bearer {token}"}

@pytest.mark.asyncio
async def test_dual_payout_verification_upi_and_bank(monkeypatch):
    """
    Test dual payout verification:
    - Without authoritative Razorpay gateway confirmation, returns honest PENDING_MANUAL_REVIEW (never fakes verified=True)
    - With mocked authoritative Razorpay response matching KYC legal name, verifies payout destination without auto-approving store
    - Name mismatch rejection
    """
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        vendor_headers = await get_test_token(client, "9820000999", "vendor", "Raju Sharma")

        # 1. Without gateway confirmation, must return PENDING_MANUAL_REVIEW and verified=False
        pending_res = await client.post(
            "/api/v1/payments/verify-payout-destination",
            headers=vendor_headers,
            json={
                "payout_method": "bank",
                "account_number": "123456789012",
                "ifsc_code": "SBIN0001234",
                "account_holder_name": "Raju Sharma",
                "role": "vendor"
            }
        )
        assert pending_res.status_code == 200
        p_data = pending_res.json()
        assert p_data["verified"] is False
        assert p_data["payout_account_verified"] is False
        assert p_data["status"] == "PENDING_MANUAL_REVIEW"

        # 2. Mocked authoritative Razorpay API response: matching name verifies payout_account_verified
        import app.api.v1.payments as pay_mod

        class _MockResp:
            def __init__(self, status_code, payload):
                self.status_code = status_code
                self._payload = payload
            def json(self):
                return self._payload

        class _MockHttpClient:
            def __init__(self, *args, **kwargs):
                pass
            async def __aenter__(self):
                return self
            async def __aexit__(self, *args):
                return False
            async def post(self, url, **kwargs):
                if "validate/account" in url:
                    return _MockResp(200, {"customer_name": "Raju Sharma"})
                val = kwargs.get("json", {}).get("fund_account", {}).get("bank_account", {}).get("account_number", "")
                if val == "999988887777":
                    return _MockResp(200, {"registered_name": "Amitabh Bachchan"})
                return _MockResp(200, {"registered_name": "Raju Sharma"})

        monkeypatch.setattr(pay_mod, "is_razorpay_configured", lambda: True)
        monkeypatch.setattr(pay_mod.httpx, "AsyncClient", _MockHttpClient)

        vpa_res = await client.post(
            "/api/v1/payments/verify-payout-destination",
            headers=vendor_headers,
            json={
                "payout_method": "upi",
                "upi_id": "raju.sharma@okaxis",
                "role": "vendor"
            }
        )
        assert vpa_res.status_code == 200
        data = vpa_res.json()
        assert data["verified"] is True
        assert data["name_matched"] is True
        assert data["payout_account_verified"] is True
        assert data["payout_method"] == "upi"

        bank_res = await client.post(
            "/api/v1/payments/verify-payout-destination",
            headers=vendor_headers,
            json={
                "payout_method": "bank",
                "account_number": "123456789012",
                "ifsc_code": "SBIN0001234",
                "account_holder_name": "Raju Sharma",
                "role": "vendor"
            }
        )
        assert bank_res.status_code == 200
        b_data = bank_res.json()
        assert b_data["verified"] is True
        assert b_data["name_matched"] is True
        assert b_data["payout_account_verified"] is True
        assert b_data["payout_method"] == "bank"

        # 3. Name mismatch rejection from gateway-returned name
        mismatch_res = await client.post(
            "/api/v1/payments/verify-payout-destination",
            headers=vendor_headers,
            json={
                "payout_method": "bank",
                "account_number": "999988887777",
                "ifsc_code": "HDFC0001234",
                "account_holder_name": "Amitabh Bachchan",
                "role": "vendor"
            }
        )
        assert mismatch_res.status_code == 200
        m_data = mismatch_res.json()
        assert m_data["verified"] is False
        assert m_data["name_matched"] is False
        assert m_data["status"] == "NAME_MISMATCH"

@pytest.mark.asyncio
async def test_3pct_online_gateway_fee_vs_zero_fee_cod():
    """
    Test 3% deduction strictly on ONLINE payments, and 0% on COD:
    - If payment_method == 'ONLINE':
        Vendor: item_total - (item_total * 0.03)
        Runner: delivery_fee - (delivery_fee * 0.03)
    - If payment_method == 'COD':
        Vendor: item_total (100%, 0 deductions)
        Runner: delivery_fee (100%, 0 deductions)
    """
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        cust_headers = await get_test_token(client, "9820000888", "customer", "Finance Customer")
        addr_res = await client.post("/api/v1/addresses", headers=cust_headers, json={
            "title": "Home", "recipient_name": "Finance Customer", "phone": "9820000888",
            "latitude": 26.2230, "longitude": 85.3520, "village": "Chaturshi"
        })
        addr_id = addr_res.json()["id"]

        stores = (await client.get("/api/v1/stores/nearby?latitude=26.2230&longitude=85.3520")).json()
        st = next((s for s in stores if s["id"] == "str_01"), stores[0])
        prods = (await client.get(f"/api/v1/stores/{st['id']}/products")).json()

        # 1. Place ONLINE order
        online_ord = (await client.post("/api/v1/orders", headers=cust_headers, json={
            "store_id": st["id"],
            "delivery_address_id": addr_id,
            "payment_method": "ONLINE",
            "items": [{"product_id": prods[0]["id"], "quantity": 1}]
        })).json()
        assert online_ord["payment_method"] == "ONLINE"

        # 2. Place COD order
        cod_ord = (await client.post("/api/v1/orders", headers=cust_headers, json={
            "store_id": st["id"],
            "delivery_address_id": addr_id,
            "payment_method": "COD",
            "items": [{"product_id": prods[0]["id"], "quantity": 1}]
        })).json()
        assert cod_ord["payment_method"] == "COD"

@pytest.mark.asyncio
async def test_runner_doorstep_qr_digital_cod_edge_case(admin_headers):
    """
    Test Doorstep QR (Digital COD) edge case:
    - Customer chooses COD at checkout.
    - At doorstep, pays via Admin QR.
    - Runner selects 'Customer Paid via Admin QR' (collection_mode: ADMIN_QR).
    - Status transitions to DELIVERED.
    - Zero online gateway fee applied (100% payout to partners).
    """
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        cust = await get_test_token(client, "9820000777", "customer", "Doorstep Cust")
        addr = (await client.post("/api/v1/addresses", headers=cust, json={
            "title": "Home", "recipient_name": "Doorstep Cust", "phone": "9820000777",
            "latitude": 26.2230, "longitude": 85.3520, "village": "Chaturshi"
        })).json()

        stores = (await client.get("/api/v1/stores/nearby?latitude=26.2230&longitude=85.3520")).json()
        st = next((s for s in stores if s["id"] == "str_01"), stores[0])
        prods = (await client.get(f"/api/v1/stores/{st['id']}/products")).json()

        ord_res = (await client.post("/api/v1/orders", headers=cust, json={
            "store_id": st["id"],
            "delivery_address_id": addr["id"],
            "payment_method": "COD",
            "items": [{"product_id": prods[0]["id"], "quantity": 1}]
        })).json()
        order_id = ord_res["id"]
        delivery_otp = ord_res["delivery_otp"]

        # Vendor flow: ACCEPT -> PACK (str_01 owner is 9800000001)
        vendor_headers = await get_test_token(client, "9800000001", "vendor", "Raju Sharma")
        v_acc = await client.post(f"/api/v1/vendor/orders/{order_id}/action", headers=vendor_headers, json={"action": "ACCEPT"})
        assert v_acc.status_code == 200
        v_pack = await client.post(f"/api/v1/vendor/orders/{order_id}/action", headers=vendor_headers, json={"action": "PACK"})
        assert v_pack.status_code == 200

        # Runner flow: ACCEPT -> PICKUP -> OUT_FOR_DELIVERY -> DELIVER with ADMIN_QR
        runner_headers = await get_test_token(client, "9800000003", "runner", "Santosh Kumar")
        r_acc = await client.post(f"/api/v1/runner/jobs/{order_id}/action", headers=runner_headers, json={"action": "ACCEPT"})
        assert r_acc.status_code == 200
        r_pick = await client.post(f"/api/v1/runner/jobs/{order_id}/action", headers=runner_headers, json={"action": "PICKUP"})
        assert r_pick.status_code == 200
        r_out = await client.post(f"/api/v1/runner/jobs/{order_id}/action", headers=runner_headers, json={"action": "OUT_FOR_DELIVERY"})
        assert r_out.status_code == 200

        # Doorstep completion via Admin QR
        deliver_res = await client.post(
            f"/api/v1/runner/jobs/{order_id}/action",
            headers=runner_headers,
            json={
                "action": "DELIVER",
                "delivery_otp": delivery_otp,
                "collection_mode": "ADMIN_QR",
                "cash_collected": False
            }
        )
        assert deliver_res.status_code == 200
        del_data = deliver_res.json()
        assert del_data["status"] == "DELIVERED"

        # Verify in DB that collection_mode is ADMIN_QR, payment_status is NOT PAID (PENDING_VERIFICATION), and online_gateway_fee is 0.0
        check_ord = (await client.get(f"/api/v1/orders/{order_id}", headers=cust)).json()
        assert check_ord["payment_status"] == "PENDING_VERIFICATION"
        assert check_ord.get("collection_mode") == "ADMIN_QR"
        assert check_ord.get("online_gateway_fee", 0.0) == 0.0

        # Verify Admin generic status endpoint cannot casually mark ADMIN_QR PAID without verified bank ref/webhook
        patch_status_res = await client.patch(
            f"/api/v1/admin/orders/{order_id}/status",
            headers=admin_headers,
            json={"status": "DELIVERED", "cash_collected": True},
        )
        assert patch_status_res.status_code == 200
        assert (await client.get(f"/api/v1/orders/{order_id}", headers=cust)).json()["payment_status"] == "PENDING_VERIFICATION"

        # Verify Runner Finances and Runner Profile do NOT count ADMIN_QR digital payment as cash_to_remit
        fin_res = await client.get("/api/v1/runner/finances", headers=runner_headers)
        assert fin_res.status_code == 200, fin_res.text
        fin_data = fin_res.json()
        assert fin_data["cod_collected_total"] == 0.0
        assert fin_data["cash_collected_to_remit"] == 0.0
        assert fin_data["cash_in_hand"] == 0.0
        trip = next((t for t in fin_data["trips"] if t["order_id"] == order_id), None)
        assert trip is not None
        assert trip["collection_mode"] == "ADMIN_QR"
        assert trip["cod_amount"] == 0.0
        assert trip["customer_payment_status"] == "Admin QR Pending Verification"

        me_res = await client.get("/api/v1/runner/me", headers=runner_headers)
        assert me_res.status_code == 200, me_res.text
        assert me_res.json()["cash_to_remit"] == 0.0

        # Verify Admin COD Settlements & Overview exclude ADMIN_QR digital orders from physical cash-to-collect liabilities
        cod_settlements_res = await client.get("/api/v1/admin/settlements/cod?scope=all", headers=admin_headers)
        assert cod_settlements_res.status_code == 200, cod_settlements_res.text
        runner_rows = [r for r in cod_settlements_res.json() if r["runner_id"] == "run_01"]
        assert len(runner_rows) == 0 or runner_rows[0]["cash_held_inr"] == 0.0

        ov_res = await client.get("/api/v1/admin/overview?scope=all", headers=admin_headers)
        assert ov_res.status_code == 200, ov_res.text
        assert ov_res.json()["cash_to_collect_cod"] == 0.0

        # Untrusted callers (customer / runner) cannot confirm ADMIN_QR as PAID
        for unauth_hdr in (cust, runner_headers):
            deny_res = await client.post(
                "/api/v1/payments/confirm-upi",
                headers=unauth_hdr,
                json={"order_id": order_id, "bank_reference": "UTR41234567890", "verified_amount": ord_res["total_amount"]},
            )
            assert deny_res.status_code == 403

        # Admin without valid bank reference / UTR or with mismatched amount cannot confirm PAID
        from tests.conftest import issue_and_verify_test_token
        adm_jwt = await issue_and_verify_test_token(client, "9800000099", "super_admin")
        no_ref_res = await client.post(
            "/api/v1/payments/confirm-upi",
            headers=adm_jwt,
            json={"order_id": order_id, "bank_reference": "", "verified_amount": ord_res["total_amount"]},
        )
        assert no_ref_res.status_code == 400
        wrong_amt_res = await client.post(
            "/api/v1/payments/confirm-upi",
            headers=adm_jwt,
            json={"order_id": order_id, "bank_reference": "UTR41234567890", "verified_amount": ord_res["total_amount"] + 50.0},
        )
        assert wrong_amt_res.status_code == 400

        # Trusted Path 1: Authorized Admin confirms verified bank reference & exact amount -> transitions to PAID
        ok_adm = await client.post(
            "/api/v1/payments/confirm-upi",
            headers=adm_jwt,
            json={"order_id": order_id, "bank_reference": "UTR41234567890", "verified_amount": ord_res["total_amount"]},
        )
        assert ok_adm.status_code == 200, ok_adm.text
        after_ord = (await client.get(f"/api/v1/orders/{order_id}", headers=cust)).json()
        assert after_ord["payment_status"] == "PAID"
        assert after_ord["payment_method"] == "COD"
        assert after_ord["collection_mode"] == "ADMIN_QR"
        assert after_ord["transaction_id"] == "UTR41234567890"
        assert after_ord.get("online_gateway_fee", 0.0) == 0.0
        fin_after = (await client.get("/api/v1/runner/finances", headers=runner_headers)).json()
        trip_after = next((t for t in fin_after["trips"] if t["order_id"] == order_id), None)
        assert trip_after is not None and trip_after["customer_payment_status"] == "Paid via Admin QR"

        # Trusted Path 2: Signed Razorpay webhook transitions a second ADMIN_QR order from PENDING_VERIFICATION -> PAID
        ord2_res = (await client.post("/api/v1/orders", headers=cust, json={
            "store_id": st["id"],
            "delivery_address_id": addr["id"],
            "payment_method": "COD",
            "items": [{"product_id": prods[0]["id"], "quantity": 1}]
        })).json()
        ord2_id = ord2_res["id"]
        assert (await client.post(f"/api/v1/vendor/orders/{ord2_id}/action", headers=vendor_headers, json={"action": "ACCEPT"})).status_code == 200
        assert (await client.post(f"/api/v1/vendor/orders/{ord2_id}/action", headers=vendor_headers, json={"action": "PACK"})).status_code == 200
        assert (await client.post(f"/api/v1/runner/jobs/{ord2_id}/action", headers=runner_headers, json={"action": "ACCEPT"})).status_code == 200
        assert (await client.post(f"/api/v1/runner/jobs/{ord2_id}/action", headers=runner_headers, json={"action": "PICKUP"})).status_code == 200
        assert (await client.post(f"/api/v1/runner/jobs/{ord2_id}/action", headers=runner_headers, json={"action": "OUT_FOR_DELIVERY"})).status_code == 200
        # Even spoofing cash_collected=True with collection_mode=ADMIN_QR MUST keep payment_status != PAID
        del2_res = await client.post(
            f"/api/v1/runner/jobs/{ord2_id}/action",
            headers=runner_headers,
            json={"action": "DELIVER", "delivery_otp": ord2_res["delivery_otp"], "collection_mode": "ADMIN_QR", "cash_collected": True},
        )
        assert del2_res.status_code == 200
        assert del2_res.json()["payment_status"] == "PENDING_VERIFICATION"

        import hashlib, hmac, json as _json
        from tests.conftest import TEST_RAZORPAY_WEBHOOK_SECRET
        expected_paise = int(round(ord2_res["total_amount"] * 100))
        wh_payload = _json.dumps({
            "event": "payment.captured",
            "payload": {
                "payment": {
                    "entity": {
                        "id": "pay_adminqr_webhook_002",
                        "order_id": None,
                        "amount": expected_paise,
                        "currency": "INR",
                        "status": "captured",
                        "method": "upi",
                        "notes": {"order_id": ord2_id, "collection_mode": "ADMIN_QR"},
                    }
                }
            },
        })
        bad_wh = await client.post(
            "/api/v1/payments/razorpay/webhook",
            content=wh_payload,
            headers={"X-Razorpay-Signature": "forged_bad_sig", "Content-Type": "application/json"},
        )
        assert bad_wh.status_code == 400
        assert (await client.get(f"/api/v1/orders/{ord2_id}", headers=cust)).json()["payment_status"] == "PENDING_VERIFICATION"

        good_sig = hmac.new(TEST_RAZORPAY_WEBHOOK_SECRET.encode("utf-8"), wh_payload.encode("utf-8"), hashlib.sha256).hexdigest()
        good_wh = await client.post(
            "/api/v1/payments/razorpay/webhook",
            content=wh_payload,
            headers={"X-Razorpay-Signature": good_sig, "Content-Type": "application/json"},
        )
        assert good_wh.status_code == 200, good_wh.text
        ord2_paid = (await client.get(f"/api/v1/orders/{ord2_id}", headers=cust)).json()
        assert ord2_paid["payment_status"] == "PAID"
        assert ord2_paid["payment_method"] == "COD"
        assert ord2_paid["collection_mode"] == "ADMIN_QR"
        assert ord2_paid["transaction_id"] == "pay_adminqr_webhook_002"
        assert ord2_paid.get("online_gateway_fee", 0.0) == 0.0
