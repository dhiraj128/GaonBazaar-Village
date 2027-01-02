import hashlib
import pytest
from httpx import AsyncClient, ASGITransport
from sqlalchemy.future import select

from app.main import app
from app.core.config import settings
from app.db.session import AsyncSessionLocal
from app.models.base import Order, OrderTimeline, Store, User
from app.services.play_reviewer import (
    REVIEWER_CUSTOMER_USER_ID,
    REVIEWER_ORDER_PREFIX,
    REVIEWER_RUNNER_ID,
    REVIEWER_RUNNER_USER_ID,
    REVIEWER_STORE_ID,
    REVIEWER_STORE_IDS,
    REVIEWER_USER_PREFIX,
    REVIEWER_VENDOR_USER_ID,
)


def _enable_review_env(monkeypatch, *, use_hash: bool = False):
    c_code = "482719"
    v_code = "739154"
    r_code = "615823"
    monkeypatch.setenv("PLAY_STORE_REVIEW_ENABLED", "true")
    monkeypatch.setenv("PLAY_REVIEW_CUSTOMER_PHONE", "6000090001")
    monkeypatch.setenv("PLAY_REVIEW_VENDOR_PHONE", "6000090002")
    monkeypatch.setenv("PLAY_REVIEW_RUNNER_PHONE", "6000090003")
    if use_hash:
        monkeypatch.delenv("PLAY_REVIEW_CUSTOMER_CODE", raising=False)
        monkeypatch.delenv("PLAY_REVIEW_VENDOR_CODE", raising=False)
        monkeypatch.delenv("PLAY_REVIEW_RUNNER_CODE", raising=False)
        monkeypatch.setenv("PLAY_REVIEW_CUSTOMER_CODE_HASH", f"sha256:{hashlib.sha256(c_code.encode()).hexdigest()}")
        monkeypatch.setenv("PLAY_REVIEW_VENDOR_CODE_HASH", f"sha256:{hashlib.sha256(v_code.encode()).hexdigest()}")
        monkeypatch.setenv("PLAY_REVIEW_RUNNER_CODE_HASH", f"sha256:{hashlib.sha256(r_code.encode()).hexdigest()}")
    else:
        monkeypatch.delenv("PLAY_REVIEW_CUSTOMER_CODE_HASH", raising=False)
        monkeypatch.delenv("PLAY_REVIEW_VENDOR_CODE_HASH", raising=False)
        monkeypatch.delenv("PLAY_REVIEW_RUNNER_CODE_HASH", raising=False)
        monkeypatch.setenv("PLAY_REVIEW_CUSTOMER_CODE", c_code)
        monkeypatch.setenv("PLAY_REVIEW_VENDOR_CODE", v_code)
        monkeypatch.setenv("PLAY_REVIEW_RUNNER_CODE", r_code)
    return {
        "customer": ("6000090001", c_code),
        "vendor": ("6000090002", v_code),
        "runner": ("6000090003", r_code),
    }


@pytest.mark.asyncio
async def test_play_reviewer_disabled_by_default_and_normal_otp_unaffected(monkeypatch):
    monkeypatch.setenv("PLAY_STORE_REVIEW_ENABLED", "false")
    monkeypatch.setenv("PLAY_REVIEW_CUSTOMER_PHONE", "6000090001")
    monkeypatch.setenv("PLAY_REVIEW_CUSTOMER_CODE", "482719")
    monkeypatch.setattr(settings, "ENVIRONMENT", "production")
    monkeypatch.setattr(settings, "TESTING", False)

    sms_calls = []

    async def fake_send_sms(phone: str, role: str = "customer"):
        sms_calls.append((phone, role))
        return {"session_id": "2f_sess_real_01"}

    async def fake_verify_sms(session_id: str, otp: str):
        from fastapi import HTTPException
        raise HTTPException(status_code=400, detail="2Factor mismatch")

    import app.api.v1.auth as auth_mod
    monkeypatch.setattr(auth_mod, "send_sms_otp", fake_send_sms)
    monkeypatch.setattr(auth_mod, "verify_sms_otp", fake_verify_sms)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        r_send = await client.post("/api/v1/auth/otp/send", json={"phone": "6000090001", "role": "customer"})
        assert r_send.status_code == 200
        assert sms_calls == [("6000090001", "customer")]

        r_ver = await client.post(
            "/api/v1/auth/otp/verify",
            json={"phone": "6000090001", "otp": "482719", "session_id": "2f_sess_real_01", "role": "customer"},
        )
        assert r_ver.status_code == 400


@pytest.mark.asyncio
async def test_all_three_reviewer_logins_work_in_production_mode_and_revoke_cleanly(monkeypatch):
    creds = _enable_review_env(monkeypatch, use_hash=True)
    monkeypatch.setattr(settings, "ENVIRONMENT", "production")
    monkeypatch.setattr(settings, "TESTING", False)
    monkeypatch.setenv("TWOFACTOR_API_KEY", "fake-live-2factor-key-for-prod-sim")

    sms_dispatched = []

    async def fake_send_sms(phone: str, role: str = "customer"):
        sms_dispatched.append((phone, role))
        return {"session_id": f"2f_live_{phone}"}

    import app.api.v1.auth as auth_mod
    monkeypatch.setattr(auth_mod, "send_sms_otp", fake_send_sms)

    tokens = {}
    refresh_tokens = {}

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        # 1. Cross-role mismatch must reject before SMS
        r_cross = await client.post("/api/v1/auth/otp/send", json={"phone": creds["customer"][0], "role": "vendor"})
        assert r_cross.status_code == 403
        assert sms_dispatched == []

        # 2. Normal real user phone STILL uses 2Factor SMS
        r_real_send = await client.post("/api/v1/auth/otp/send", json={"phone": "9876511111", "role": "customer"})
        assert r_real_send.status_code == 200
        assert sms_dispatched == [("9876511111", "customer")]
        sms_dispatched.clear()

        # 3. Authenticate all 3 Play Reviewer personas independently without any SMS
        for role, (phone, code) in creds.items():
            s_res = await client.post("/api/v1/auth/otp/send", json={"phone": phone, "role": role})
            assert s_res.status_code == 200, s_res.text
            s_data = s_res.json()
            assert s_data.get("mock_otp") is None
            sess_id = s_data["session_id"]

            # Wrong code rejected
            w_res = await client.post(
                "/api/v1/auth/otp/verify",
                json={"phone": phone, "otp": "000000", "session_id": sess_id, "role": role},
            )
            assert w_res.status_code == 400

            # Correct code succeeds
            v_res = await client.post(
                "/api/v1/auth/otp/verify",
                json={"phone": phone, "otp": code, "session_id": sess_id, "role": role, "preferred_language": "en"},
            )
            assert v_res.status_code == 200, v_res.text
            v_data = v_res.json()
            assert v_data["user"]["role"] == role
            tokens[role] = v_data["access_token"]
            refresh_tokens[role] = v_data["refresh_token"]

            # Re-login / multiple Play review checks work with the same reusable code cleanly
            s2 = await client.post("/api/v1/auth/otp/send", json={"phone": phone, "role": role})
            assert s2.status_code == 200
            v2 = await client.post(
                "/api/v1/auth/otp/verify",
                json={"phone": phone, "otp": code, "session_id": s2.json()["session_id"], "role": role},
            )
            assert v2.status_code == 200

        assert sms_dispatched == []

        # 4. Refresh works while enabled
        ref_res = await client.post("/api/v1/auth/refresh", json={"refresh_token": refresh_tokens["customer"]})
        assert ref_res.status_code == 200
        new_cust_token = ref_res.json()["access_token"]
        new_cust_refresh = ref_res.json()["refresh_token"]

        # 5. Instant revocation check: disabling PLAY_STORE_REVIEW_ENABLED immediately blocks active tokens + refresh
        monkeypatch.setenv("PLAY_STORE_REVIEW_ENABLED", "false")
        me_revoked = await client.get("/api/v1/auth/me", headers={"Authorization": f"Bearer {new_cust_token}"})
        assert me_revoked.status_code == 401
        ref_revoked = await client.post("/api/v1/auth/refresh", json={"refresh_token": new_cust_refresh})
        assert ref_revoked.status_code == 401


@pytest.mark.asyncio
async def test_complete_sandbox_isolation_and_demo_flows_across_all_apps(monkeypatch, admin_headers):
    creds = _enable_review_env(monkeypatch, use_hash=False)
    monkeypatch.setattr(settings, "ENVIRONMENT", "production")
    monkeypatch.setattr(settings, "TESTING", False)
    monkeypatch.setenv("TWOFACTOR_API_KEY", "fake-live-2factor-key-for-prod-sim")

    # Fetch existing seeded non-reviewer store & inject a PACKED real order for isolation proof
    async with AsyncSessionLocal() as db:
        real_store = (
            await db.execute(select(Store).where(~Store.id.like(f"{REVIEWER_USER_PREFIX}%")))
        ).scalars().first()
        real_cust = (
            await db.execute(select(User).where(User.role == "customer", ~User.id.like(f"{REVIEWER_USER_PREFIX}%")))
        ).scalars().first()
        assert real_store is not None and real_cust is not None
        from app.models.base import Address
        real_addr = (await db.execute(select(Address).where(Address.user_id == real_cust.id))).scalars().first()
        if real_addr is None:
            real_addr = Address(
                id="real_iso_addr_1",
                user_id=real_cust.id,
                title="Home",
                recipient_name="Real Buyer",
                phone=real_cust.phone,
                latitude=real_store.latitude,
                longitude=real_store.longitude,
                village=real_store.village,
                block="Minapur",
                district="Muzaffarpur",
                state="Bihar",
                pin_code="843128",
                is_default=True,
            )
            db.add(real_addr)
            await db.flush()
        from sqlalchemy import or_
        existing_reals = (
            await db.execute(select(Order).where(or_(Order.id == "real_ord_isolation_chk", Order.order_id == "GB-REAL-999")))
        ).scalars().all()
        for row in existing_reals:
            await db.delete(row)
        if existing_reals:
            await db.flush()
        real_order = Order(
            id="real_ord_isolation_chk",
            order_id="GB-REAL-999",
            customer_id=real_cust.id,
            store_id=real_store.id,
            vendor_id=real_store.owner_id,
            delivery_village=real_store.village,
            delivery_address_id=real_addr.id,
            status="PACKED",
            subtotal=100.0,
            delivery_fee=15.0,
            platform_fee=3.0,
            cod_fee=10.0,
            total_amount=128.0,
            distance_km=0.5,
            runner_payout=12.0,
            payment_method="COD",
            payment_status="PENDING",
            collection_mode="CASH",
            delivery_otp="9812",
            cancel_until=real_store.created_at,
        )
        db.add(real_order)
        await db.commit()

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        hdrs = {}
        for role, (phone, code) in creds.items():
            s = await client.post("/api/v1/auth/otp/send", json={"phone": phone, "role": role})
            v = await client.post(
                "/api/v1/auth/otp/verify",
                json={"phone": phone, "otp": code, "session_id": s.json()["session_id"], "role": role},
            )
            assert v.status_code == 200, v.text
            hdrs[role] = {"Authorization": f"Bearer {v.json()['access_token']}"}

        # CUSTOMER SANDBOX & ISOLATION
        cust_addrs = (await client.get("/api/v1/addresses", headers=hdrs["customer"])).json()
        assert len(cust_addrs) >= 1 and cust_addrs[0]["village"] == "Chaturshi"
        rev_stores = (
            await client.get("/api/v1/stores/nearby?latitude=26.2650&longitude=85.3200&radius_km=8.0", headers=hdrs["customer"])
        ).json()
        assert set(s["id"] for s in rev_stores) == REVIEWER_STORE_IDS

        # Verify >= 181 reviewer products across all 21 categories & 62 subcategories (paginating limit=30)
        all_rev_products = []
        for s in rev_stores:
            offset = 0
            while True:
                p_res = await client.get(
                    f"/api/v1/stores/{s['id']}/products",
                    params={"limit": 30, "offset": offset},
                    headers=hdrs["customer"],
                )
                assert p_res.status_code == 200
                page_prods = p_res.json()
                all_rev_products.extend(page_prods)
                if p_res.headers.get("X-Has-More") != "true" or not page_prods:
                    break
                offset += len(page_prods)
        assert len(all_rev_products) >= 181
        assert len({p["category"] for p in all_rev_products}) == 21
        assert len({(p["category"], p.get("subcategory")) for p in all_rev_products if p.get("subcategory")}) >= 62
        assert all("minapur special" not in (p.get("name_en") or "").lower() for p in all_rev_products)

        # Real anonymous caller MUST NOT see sandbox demo stores
        anon_stores = (
            await client.get("/api/v1/stores/nearby?latitude=26.2650&longitude=85.3200&radius_km=8.0")
        ).json()
        assert all(s["id"] not in REVIEWER_STORE_IDS for s in anon_stores)
        assert (await client.get(f"/api/v1/stores/{REVIEWER_STORE_ID}")).status_code == 404

        # Reviewer customer sees demo store products and can place isolated COD + Sandbox Online orders
        prods = (await client.get(f"/api/v1/stores/{REVIEWER_STORE_ID}/products", headers=hdrs["customer"])).json()
        assert len(prods) >= 4
        # Pick a product with simple base options or pass its variant_id cleanly
        simple_prod = next((p for p in prods if not (p.get("variants") or [])), prods[0])
        sample_item = {"product_id": simple_prod["id"], "quantity": 1}
        if simple_prod.get("variants"):
            sample_item["variant_id"] = simple_prod["variants"][0]["id"]
        # Ordering from real store is blocked
        bad_order = await client.post(
            "/api/v1/orders",
            headers=hdrs["customer"],
            json={
                "store_id": real_store.id,
                "delivery_address_id": cust_addrs[0]["id"],
                "payment_method": "COD",
                "items": [sample_item],
            },
        )
        assert bad_order.status_code in (400, 404)
        # Isolated reviewer online order succeeds cleanly without touching real Razorpay
        rev_online = await client.post(
            "/api/v1/orders",
            headers=hdrs["customer"],
            json={
                "store_id": REVIEWER_STORE_ID,
                "delivery_address_id": cust_addrs[0]["id"],
                "payment_method": "ONLINE",
                "payment_submethod": "UPI_GPAY",
                "items": [sample_item],
            },
        )
        assert rev_online.status_code == 201, rev_online.text
        rev_online_id = rev_online.json()["id"]
        assert rev_online_id.startswith(REVIEWER_ORDER_PREFIX)
        sim_ok = await client.post(
            "/api/v1/payments/reviewer-demo/simulate",
            headers=hdrs["customer"],
            json={"order_id": rev_online_id, "outcome": "SUCCESS", "payment_submethod": "UPI", "upi_app": "Google Pay"},
        )
        assert sim_ok.status_code == 200 and sim_ok.json()["payment_status"] == "PAID"
        assert sim_ok.json()["demo_mode"] is True

        # Safe COD sandbox order succeeds
        good_order = await client.post(
            "/api/v1/orders",
            headers=hdrs["customer"],
            json={
                "store_id": REVIEWER_STORE_ID,
                "delivery_address_id": cust_addrs[0]["id"],
                "payment_method": "COD",
                "items": [sample_item],
            },
        )
        assert good_order.status_code == 201, good_order.text
        created_ord_id = good_order.json()["id"]
        assert created_ord_id.startswith(REVIEWER_ORDER_PREFIX)
        # Real Razorpay create-order explicitly refuses sandbox orders
        rzp_block = await client.post(
            "/api/v1/payments/razorpay/order",
            headers=hdrs["customer"],
            json={"order_id": created_ord_id},
        )
        assert rzp_block.status_code == 400

        # VENDOR SANDBOX & ISOLATION
        v_store = await client.get("/api/v1/stores/me", headers=hdrs["vendor"])
        assert v_store.status_code == 200 and v_store.json()["is_approved"] is True
        v_prods = await client.get("/api/v1/vendor/products", headers=hdrs["vendor"])
        assert v_prods.status_code == 200 and len(v_prods.json()) >= 4
        v_orders = (await client.get("/api/v1/vendor/orders", headers=hdrs["vendor"])).json()
        assert len(v_orders) >= 2 and all(o["id"].startswith(REVIEWER_ORDER_PREFIX) for o in v_orders)
        v_fin = await client.get("/api/v1/vendor/finances", headers=hdrs["vendor"])
        assert v_fin.status_code == 200 and v_fin.json()["commission_rate"] == 0.0

        # RUNNER SANDBOX & ISOLATION
        r_prof = await client.get("/api/v1/runner/me", headers=hdrs["runner"])
        assert r_prof.status_code == 200 and r_prof.json()["is_approved"] is True
        r_jobs = (await client.get("/api/v1/runner/jobs", headers=hdrs["runner"])).json()
        assert len(r_jobs) >= 2
        assert all(j["id"].startswith(REVIEWER_ORDER_PREFIX) for j in r_jobs)
        assert all(j["id"] != "real_ord_isolation_chk" for j in r_jobs)
        # Cannot accept real order
        r_steal = await client.post(
            "/api/v1/runner/jobs/real_ord_isolation_chk/action",
            headers=hdrs["runner"],
            json={"action": "ACCEPT"},
        )
        assert r_steal.status_code == 403
        r_fin = await client.get("/api/v1/runner/finances", headers=hdrs["runner"])
        assert r_fin.status_code == 200 and r_fin.json()["total_delivery_earnings"] >= 12.0

        # ADMIN SETTLEMENT & PAYOUT ISOLATION
        adm_orders = (await client.get("/api/v1/admin/orders", headers=admin_headers)).json()
        assert all(not o["id"].startswith(REVIEWER_ORDER_PREFIX) for o in adm_orders)
        adm_vendors = (await client.get("/api/v1/admin/vendors", headers=admin_headers)).json()
        assert all(s["id"] != REVIEWER_STORE_ID for s in adm_vendors)
        adm_runners = (await client.get("/api/v1/admin/runners", headers=admin_headers)).json()
        assert all(r["id"] != REVIEWER_RUNNER_ID for r in adm_runners)
        adm_settled = (await client.get("/api/v1/admin/settlements", headers=admin_headers)).json()
        assert all(v["store_id"] != REVIEWER_STORE_ID for v in adm_settled.get("vendors", []))
        assert all(r["runner_id"] != REVIEWER_RUNNER_ID for r in adm_settled.get("runners", []))
        adm_pay_block = await client.post(
            "/api/v1/admin/settlements/record-payout",
            headers=admin_headers,
            json={
                "partner_type": "vendor",
                "partner_id": REVIEWER_STORE_ID,
                "amount": 5.0,
                "payment_method": "UPI",
                "transaction_reference": "UTR-REV-BLOCK-1",
            },
        )
        assert adm_pay_block.status_code == 400
        # Deletion protection on shared sandbox demo account
        del_block = await client.delete("/api/v1/auth/me", headers=hdrs["customer"])
        assert del_block.status_code == 400


@pytest.mark.asyncio
async def test_reviewer_phone_collision_does_not_hijack_real_user(monkeypatch):
    monkeypatch.setattr(settings, "ENVIRONMENT", "production")
    monkeypatch.setattr(settings, "TESTING", False)
    # Use already seeded real user phone from test_data_seeder
    async with AsyncSessionLocal() as db:
        real_u = (await db.execute(select(User).where(User.role == "customer"))).scalars().first()
        assert real_u is not None and not real_u.id.startswith(REVIEWER_USER_PREFIX)
        colliding_phone = real_u.phone

    monkeypatch.setenv("PLAY_STORE_REVIEW_ENABLED", "true")
    monkeypatch.setenv("PLAY_REVIEW_CUSTOMER_PHONE", colliding_phone)
    monkeypatch.setenv("PLAY_REVIEW_CUSTOMER_CODE", "112233")

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        s = await client.post("/api/v1/auth/otp/send", json={"phone": colliding_phone, "role": "customer"})
        v = await client.post(
            "/api/v1/auth/otp/verify",
            json={"phone": colliding_phone, "otp": "112233", "session_id": s.json()["session_id"], "role": "customer"},
        )
        assert v.status_code == 409


@pytest.mark.asyncio
async def test_shared_reviewer_phone_and_code_across_all_three_apps(monkeypatch, admin_headers):
    shared_phone = "6000088001"
    shared_code = "594827"
    for prefix in ("CUSTOMER", "VENDOR", "RUNNER"):
        monkeypatch.delenv(f"PLAY_REVIEW_{prefix}_PHONE", raising=False)
        monkeypatch.delenv(f"PLAY_REVIEW_{prefix}_CODE", raising=False)
        monkeypatch.delenv(f"PLAY_REVIEW_{prefix}_CODE_HASH", raising=False)

    monkeypatch.setenv("PLAY_STORE_REVIEW_ENABLED", "true")
    monkeypatch.setenv("PLAY_REVIEW_SHARED_PHONE", shared_phone)
    monkeypatch.setenv("PLAY_REVIEW_SHARED_CODE", shared_code)
    monkeypatch.delenv("PLAY_REVIEW_SHARED_CODE_HASH", raising=False)
    monkeypatch.setattr(settings, "ENVIRONMENT", "production")
    monkeypatch.setattr(settings, "TESTING", False)
    monkeypatch.setenv("TWOFACTOR_API_KEY", "fake-live-2factor-key-for-prod-sim")

    sms_dispatched = []

    async def fake_send_sms(phone: str, role: str = "customer"):
        sms_dispatched.append((phone, role))
        return {"session_id": f"2f_live_real_{phone}_{role}"}

    async def fake_verify_sms(session_id: str, otp: str):
        return {"Status": "Success", "Details": "OTP Matched"}

    import app.api.v1.auth as auth_mod
    monkeypatch.setattr(auth_mod, "send_sms_otp", fake_send_sms)
    monkeypatch.setattr(auth_mod, "verify_sms_otp", fake_verify_sms)

    hdrs = {}
    tokens = {}
    refresh_tokens = {}
    sess_ids = {}

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        # 1. Authenticate Customer, Vendor, Runner immediately back-to-back with SAME phone + SAME code
        for idx, role in enumerate(("customer", "vendor", "runner")):
            req_phone = f"+91{shared_phone}" if idx == 1 else shared_phone
            s_res = await client.post("/api/v1/auth/otp/send", json={"phone": req_phone, "role": role})
            assert s_res.status_code == 200, s_res.text
            s_json = s_res.json()
            assert s_json.get("mock_otp") is None
            sess_ids[role] = s_json["session_id"]

            # Wrong OTP rejected
            bad_v = await client.post(
                "/api/v1/auth/otp/verify",
                json={"phone": req_phone, "otp": "000000", "session_id": sess_ids[role], "role": role},
            )
            assert bad_v.status_code == 400

            # Valid shared OTP succeeds and opens exact role dashboard persona
            v_res = await client.post(
                "/api/v1/auth/otp/verify",
                json={"phone": req_phone, "otp": shared_code, "session_id": sess_ids[role], "role": role, "preferred_language": "en"},
            )
            assert v_res.status_code == 200, v_res.text
            v_data = v_res.json()
            assert v_data["user"]["role"] == role
            assert v_data["user"]["phone"] == shared_phone
            tokens[role] = v_data["access_token"]
            refresh_tokens[role] = v_data["refresh_token"]
            hdrs[role] = {"Authorization": f"Bearer {tokens[role]}"}

        assert sms_dispatched == []
        assert len({tokens["customer"], tokens["vendor"], tokens["runner"]}) == 3

        # 2. Verify distinct isolated personas + honest non-UIDAI KYC demo state
        c_me = (await client.get("/api/v1/auth/me", headers=hdrs["customer"])).json()
        v_me = (await client.get("/api/v1/auth/me", headers=hdrs["vendor"])).json()
        r_me = (await client.get("/api/v1/auth/me", headers=hdrs["runner"])).json()
        assert c_me["id"] == REVIEWER_CUSTOMER_USER_ID and c_me["role"] == "customer"
        assert v_me["id"] == REVIEWER_VENDOR_USER_ID and v_me["role"] == "vendor"
        assert r_me["id"] == REVIEWER_RUNNER_USER_ID and r_me["role"] == "runner"
        assert v_me["kyc_status"] == "sandbox_demo_approved" and v_me["aadhaar_verified"] is False
        assert r_me["kyc_status"] == "sandbox_demo_approved" and r_me["aadhaar_verified"] is False

        # Customer lands cleanly with pre-seeded Minapur address and demo kirana store
        cust_addrs = (await client.get("/api/v1/addresses", headers=hdrs["customer"])).json()
        assert len(cust_addrs) >= 1 and cust_addrs[0]["village"] == "Chaturshi"
        rev_stores = (await client.get("/api/v1/stores/nearby?latitude=26.2650&longitude=85.3200&radius_km=8.0", headers=hdrs["customer"])).json()
        assert set(s["id"] for s in rev_stores) == REVIEWER_STORE_IDS

        # Vendor lands cleanly on approved store dashboard (never alters real payout/KYC)
        v_store = await client.get("/api/v1/stores/me", headers=hdrs["vendor"])
        assert v_store.status_code == 200 and v_store.json()["id"] == REVIEWER_STORE_ID and v_store.json()["is_approved"] is True
        assert (await client.post("/api/v1/stores/onboard", headers=hdrs["vendor"], json={
            "shop_name": "Evil", "owner_name": "Evil", "category": "Grocery", "latitude": 26.2, "longitude": 85.3, "village": "Minapur"
        })).status_code == 400
        assert (await client.post("/api/v1/stores/update-bank", headers=hdrs["vendor"], json={
            "account_holder_name": "Test", "account_number": "123456789012", "ifsc_code": "SBIN0000001", "otp": shared_code
        })).status_code == 400

        # Runner lands cleanly on approved delivery dashboard
        r_prof = await client.get("/api/v1/runner/me", headers=hdrs["runner"])
        assert r_prof.status_code == 200 and r_prof.json()["id"] == REVIEWER_RUNNER_ID and r_prof.json()["is_approved"] is True
        assert (await client.post("/api/v1/runner/update-bank", headers=hdrs["runner"], json={
            "account_holder_name": "Test", "account_number": "123456789012", "ifsc_code": "SBIN0000001", "otp": shared_code
        })).status_code == 400

        # 3. Cross-role isolation & privilege escalation blocks
        assert (await client.get("/api/v1/vendor/orders", headers=hdrs["customer"])).status_code == 403
        assert (await client.get("/api/v1/runner/jobs", headers=hdrs["vendor"])).status_code == 403
        assert (await client.get("/api/v1/admin/overview", headers=hdrs["vendor"])).status_code == 403
        assert (await client.get("/api/v1/admin/overview", headers=hdrs["runner"])).status_code == 403

        # Admin role request with shared reviewer phone blocked before SMS (Pydantic 422 or 403)
        adm_send = await client.post("/api/v1/auth/otp/send", json={"phone": shared_phone, "role": "admin"})
        assert adm_send.status_code in (403, 422)
        assert sms_dispatched == []

        # Forged reviewer JWT claiming admin or mismatched role is immediately rejected
        from app.core.security import create_access_token
        forged_adm = create_access_token({"sub": REVIEWER_VENDOR_USER_ID, "phone": shared_phone, "role": "admin", "reviewer_role": "admin", "is_reviewer": True})
        assert (await client.get("/api/v1/admin/overview", headers={"Authorization": f"Bearer {forged_adm}"})).status_code in (401, 403)
        assert (await client.get("/api/v1/auth/me", headers={"Authorization": f"Bearer {forged_adm}"})).status_code == 401
        forged_cross = create_access_token({"sub": REVIEWER_CUSTOMER_USER_ID, "phone": shared_phone, "role": "vendor", "reviewer_role": "vendor", "is_reviewer": True})
        assert (await client.get("/api/v1/stores/me", headers={"Authorization": f"Bearer {forged_cross}"})).status_code == 401

        # Cross-role session replay rejected
        c_sess = (await client.post("/api/v1/auth/otp/send", json={"phone": shared_phone, "role": "customer"})).json()["session_id"]
        replay = await client.post(
            "/api/v1/auth/otp/verify",
            json={"phone": shared_phone, "otp": shared_code, "session_id": c_sess, "role": "vendor"},
        )
        assert replay.status_code == 403
        # Sessionless wrong-OTP attempt cap (3 wrong guesses -> 429)
        s_brute = (await client.post("/api/v1/auth/otp/send", json={"phone": shared_phone, "role": "vendor"})).json()["session_id"]
        for _ in range(3):
            w = await client.post("/api/v1/auth/otp/verify", json={"phone": shared_phone, "otp": "111111", "session_id": s_brute, "role": "vendor"})
            assert w.status_code == 400
        w4 = await client.post("/api/v1/auth/otp/verify", json={"phone": shared_phone, "otp": shared_code, "session_id": s_brute, "role": "vendor"})
        assert w4.status_code == 429

        # Per-role send burst rate limit (exceeding 5 sends/min for one role returns 429)
        last_status = 200
        for _ in range(6):
            r_lim = await client.post("/api/v1/auth/otp/send", json={"phone": shared_phone, "role": "customer"})
            last_status = r_lim.status_code
            if last_status == 429:
                break
        assert last_status == 429

        # Normal real user still goes through 2Factor SMS flow cleanly without interference
        real_s = await client.post("/api/v1/auth/otp/send", json={"phone": "9876540011", "role": "customer"})
        assert real_s.status_code == 200
        assert sms_dispatched == [("9876540011", "customer")]
        real_v = await client.post(
            "/api/v1/auth/otp/verify",
            json={"phone": "9876540011", "otp": "123456", "session_id": real_s.json()["session_id"], "role": "customer"},
        )
        assert real_v.status_code == 200
        real_user_id = real_v.json()["user"]["id"]
        assert not real_user_id.startswith(REVIEWER_USER_PREFIX)

        # Disabling PLAY_STORE_REVIEW_ENABLED immediately revokes ALL 3 active sessions + refresh tokens
        monkeypatch.setenv("PLAY_STORE_REVIEW_ENABLED", "false")
        for role in ("customer", "vendor", "runner"):
            assert (await client.get("/api/v1/auth/me", headers=hdrs[role])).status_code == 401
            assert (await client.post("/api/v1/auth/refresh", json={"refresh_token": refresh_tokens[role]})).status_code == 401


@pytest.mark.asyncio
async def test_shared_reviewer_phone_collision_blocked(monkeypatch):
    monkeypatch.setattr(settings, "ENVIRONMENT", "production")
    monkeypatch.setattr(settings, "TESTING", False)
    async with AsyncSessionLocal() as db:
        real_u = (await db.execute(select(User).where(User.role == "customer", ~User.id.like(f"{REVIEWER_USER_PREFIX}%")))).scalars().first()
        assert real_u is not None
        colliding_phone = real_u.phone

    monkeypatch.setenv("PLAY_STORE_REVIEW_ENABLED", "true")
    monkeypatch.setenv("PLAY_REVIEW_SHARED_PHONE", colliding_phone)
    monkeypatch.setenv("PLAY_REVIEW_SHARED_CODE", "918273")

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        s = await client.post("/api/v1/auth/otp/send", json={"phone": colliding_phone, "role": "vendor"})
        assert s.status_code == 200
        v = await client.post(
            "/api/v1/auth/otp/verify",
            json={"phone": colliding_phone, "otp": "918273", "session_id": s.json()["session_id"], "role": "vendor"},
        )
        assert v.status_code == 409
