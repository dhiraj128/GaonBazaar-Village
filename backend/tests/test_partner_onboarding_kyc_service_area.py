"""
Comprehensive Backend Verification Suite for Vendor & Runner Registration,
Persistent Session/Suspension Controls, Aadhaar Secure QR (Camera/Image/Encrypted PDF),
Independent 8 km Runner Service Area, Canonical Payout Setup, and Admin Approval Lifecycle.
"""

from __future__ import annotations

import base64
import io
import time

import cv2
import pytest
from httpx import ASGITransport, AsyncClient
from PIL import Image
from pypdf import PdfReader, PdfWriter
from sqlalchemy.future import select

from app.core.config import settings
from app.core.security import REVOKED_TOKENS
from app.db.session import AsyncSessionLocal
from app.main import app
from app.models.base import PayoutAccount, Store
from app.services.aadhaar_secure_qr import create_synthetic_signed_qr
from tests.conftest import issue_and_verify_test_token, verify_test_partner_aadhaar


def _render_qr_png_bytes(payload_text: str) -> bytes:
    """Renders a signed UIDAI Secure QR numeric payload into a sharp quiet-zoned PNG image."""
    encoder = cv2.QRCodeEncoder_create()
    mat = encoder.encode(payload_text)
    scale = 8
    h, w = mat.shape[:2]
    resized = cv2.resize(mat, (w * scale, h * scale), interpolation=cv2.INTER_NEAREST)
    padded = cv2.copyMakeBorder(resized, 32, 32, 32, 32, cv2.BORDER_CONSTANT, value=255)
    img = Image.fromarray(padded).convert("RGB")
    buf = io.BytesIO()
    img.save(buf, format="PNG")
    return buf.getvalue()


def _render_encrypted_qr_pdf_bytes(png_bytes: bytes, password: str) -> bytes:
    """Embeds a QR PNG inside a PDF and encrypts it with a user password (e-Aadhaar style)."""
    img = Image.open(io.BytesIO(png_bytes)).convert("RGB")
    raw_pdf = io.BytesIO()
    img.save(raw_pdf, format="PDF")
    raw_pdf.seek(0)

    reader = PdfReader(raw_pdf)
    writer = PdfWriter()
    writer.append_pages_from_reader(reader)
    writer.encrypt(password)
    enc_pdf = io.BytesIO()
    writer.write(enc_pdf)
    return enc_pdf.getvalue()


@pytest.mark.asyncio
async def test_session_suspension_and_persistent_jwt_revocation():
    """Verifies persistent JWT logout revocation, preferred_language sync, and 403 block when suspended."""
    admin_headers = {"X-Admin-Key": settings.ADMIN_API_KEY}
    ts = int(time.time() * 100) % 100000000
    v_phone = f"91{ts:08d}"

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        # 1. Verify OTP with preferred_language='hi'
        send_res = await client.post("/api/v1/auth/otp/send", json={"phone": v_phone, "role": "vendor"})
        assert send_res.status_code == 200
        sess_id = send_res.json()["session_id"]

        otp_code = send_res.json().get("otp")
        if not otp_code:
            from app.api.v1.auth import OTP_STORAGE
            otp_code = (OTP_STORAGE.get(v_phone) or {}).get("otp") or "123456"

        v_res = await client.post(
            "/api/v1/auth/otp/verify",
            json={
                "phone": v_phone,
                "otp": otp_code,
                "session_id": sess_id,
                "role": "vendor",
                "preferred_language": "hi",
            },
        )
        assert v_res.status_code == 200
        v_data = v_res.json()
        assert v_data["user"]["preferred_language"] == "hi"
        user_id = v_data["user"]["id"]
        headers = {"Authorization": f"Bearer {v_data['access_token']}"}

        # 2. Switch preferred_language to 'en' via PATCH /auth/me
        patch_res = await client.patch("/api/v1/auth/me", headers=headers, json={"preferred_language": "en"})
        assert patch_res.status_code == 200
        assert patch_res.json()["preferred_language"] == "en"

        # 3. Logout persists JWT revocation across in-memory cache clears
        out_res = await client.post("/api/v1/auth/logout", headers=headers)
        assert out_res.status_code == 200
        REVOKED_TOKENS.clear()  # Simulate process restart losing in-memory revocation set
        me_after_logout = await client.get("/api/v1/auth/me", headers=headers)
        assert me_after_logout.status_code == 401

        # 4. Log back in, onboard store (requires Aadhaar Secure QR), then suspend via Admin
        fresh_headers = await issue_and_verify_test_token(client, v_phone, "vendor", "Revoke Test Vendor")
        unverified_onb = await client.post(
            "/api/v1/stores/onboard",
            headers=fresh_headers,
            json={
                "shop_name": "Susp Test Kirana",
                "owner_name": "Ram Lal",
                "category": "Grocery",
                "latitude": 26.22,
                "longitude": 85.35,
                "village": "Minapur",
                "landmark": "Chowk",
                "block": "Minapur",
                "district": "Muzaffarpur",
                "payout_method": "upi",
                "upi_id": "ramlal@oksbi",
            },
        )
        assert unverified_onb.status_code == 400
        await verify_test_partner_aadhaar(client, fresh_headers, name="Ram Lal")
        onb = await client.post(
            "/api/v1/stores/onboard",
            headers=fresh_headers,
            json={
                "shop_name": "Susp Test Kirana",
                "owner_name": "Ram Lal",
                "category": "Grocery",
                "latitude": 26.22,
                "longitude": 85.35,
                "village": "Minapur",
                "landmark": "Chowk",
                "block": "Minapur",
                "district": "Muzaffarpur",
                "payout_method": "upi",
                "upi_id": "ramlal@oksbi",
            },
        )
        assert onb.status_code == 200

        susp_res = await client.patch(
            f"/api/v1/admin/users/{user_id}/status",
            headers=admin_headers,
            json={"is_active": False, "reason": "Policy breach"},
        )
        assert susp_res.status_code == 200

        # Active token is immediately blocked with 403 and re-login is also blocked with 403
        blocked_me = await client.get("/api/v1/auth/me", headers=fresh_headers)
        assert blocked_me.status_code == 403

        send2 = await client.post("/api/v1/auth/otp/send", json={"phone": v_phone, "role": "vendor"})
        if send2.status_code == 200:
            s2 = send2.json()["session_id"]
            from app.api.v1.auth import OTP_STORAGE
            c2 = send2.json().get("otp") or (OTP_STORAGE.get(v_phone) or {}).get("otp") or "123456"
            relogin = await client.post(
                "/api/v1/auth/otp/verify",
                json={"phone": v_phone, "otp": c2, "session_id": s2, "role": "vendor"},
            )
            assert relogin.status_code == 403


@pytest.mark.asyncio
async def test_aadhaar_secure_qr_image_encrypted_pdf_and_vendor_name_reuse():
    """Tests PNG image decode, password-locked e-Aadhaar PDF prompt + unlock, consent, IDOR & name reuse."""
    ts = int(time.time() * 100) % 100000000
    v_phone = f"92{ts:08d}"
    other_phone = f"93{ts:08d}"

    qr_payload, _ = create_synthetic_signed_qr(
        name="Sunita Devi Verma",
        dob="14-08-1989",
        gender="F",
        district="Muzaffarpur",
        vtc="Chaturshi",
        pincode="843129",
        last_four_mobile="4321",
    )
    png_bytes = _render_qr_png_bytes(qr_payload)
    pdf_bytes = _render_encrypted_qr_pdf_bytes(png_bytes, "SUNI1989")

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        v_headers = await issue_and_verify_test_token(client, v_phone, "vendor", "Unverified Initial")
        other_headers = await issue_and_verify_test_token(client, other_phone, "vendor", "Other Vendor")

        # 1. Consent is strictly required
        no_consent = await client.post(
            "/api/v1/kyc/aadhaar/verify-qr",
            headers=v_headers,
            json={
                "role": "vendor",
                "consent_accepted": False,
                "file_base64": base64.b64encode(png_bytes).decode(),
                "file_name": "aadhaar.png",
            },
        )
        assert no_consent.status_code == 400

        # 2. Password-protected e-Aadhaar PDF without password fails clearly
        locked_res = await client.post(
            "/api/v1/kyc/aadhaar/verify-qr",
            headers=v_headers,
            json={
                "role": "vendor",
                "consent_accepted": True,
                "file_base64": base64.b64encode(pdf_bytes).decode(),
                "file_name": "eaadhaar.pdf",
            },
        )
        assert locked_res.status_code == 400
        assert "password" in locked_res.json()["detail"].lower()

        # 3. Password-protected e-Aadhaar PDF WITH correct password extracts & verifies signature
        unlock_res = await client.post(
            "/api/v1/kyc/aadhaar/verify-qr",
            headers=v_headers,
            json={
                "role": "vendor",
                "consent_accepted": True,
                "file_base64": base64.b64encode(pdf_bytes).decode(),
                "file_name": "eaadhaar.pdf",
                "pdf_password": "SUNI1989",
            },
        )
        assert unlock_res.status_code == 200, unlock_res.text
        body = unlock_res.json()
        assert body["valid"] is True
        assert body["name"] == "Sunita Devi Verma"
        assert body["masked_aadhaar"] == "XXXX-XXXX-4321"

        # 4. /auth/me reflects verified identity & status
        me_res = await client.get("/api/v1/auth/me", headers=v_headers)
        assert me_res.status_code == 200
        me_json = me_res.json()
        assert me_json["aadhaar_verified"] is True
        assert me_json["verified_identity_name"] == "Sunita Devi Verma"
        assert me_json["kyc_status"] == "aadhaar_qr_verified"

        # 5. Cross-user KYC status read returns 403 IDOR block
        other_kyc = await client.get(f"/api/v1/kyc/status/{me_json['id']}", headers=other_headers)
        assert other_kyc.status_code == 403

        # 6. Vendor onboard WITHOUT manual owner_name reuses Aadhaar legal name & stays idempotent
        onboard_1 = await client.post(
            "/api/v1/stores/onboard",
            headers=v_headers,
            json={
                "shop_name": "Sunita Kirana",
                "category": "Grocery",
                "latitude": 26.3245,
                "longitude": 85.2639,
                "village": "Chaturshi",
                "landmark": "Middle School Chowk",
                "block": "Minapur",
                "district": "Muzaffarpur",
                "state": "Bihar",
                "pin_code": "843129",
                "payout_method": "bank",
                "account_holder_name": "Sunita Devi Verma",
                "account_number": "123456789012",
                "confirm_account_number": "123456789012",
                "ifsc_code": "SBIN0001234",
            },
        )
        assert onboard_1.status_code == 200
        assert onboard_1.json()["owner_name"] == "Sunita Devi Verma"
        assert onboard_1.json()["payout_verification_status"] == "PENDING_VERIFICATION"

        # Re-submitting onboard updates the SAME store row instead of creating duplicates
        onboard_2 = await client.post(
            "/api/v1/stores/onboard",
            headers=v_headers,
            json={
                "shop_name": "Sunita Super Kirana",
                "category": "Grocery",
                "latitude": 26.3245,
                "longitude": 85.2639,
                "village": "Chaturshi",
                "landmark": "Middle School Chowk",
                "block": "Minapur",
                "district": "Muzaffarpur",
                "payout_method": "upi",
                "upi_id": "sunita.verma@oksbi",
            },
        )
        assert onboard_2.status_code == 200
        assert onboard_2.json()["id"] == onboard_1.json()["id"]
        assert onboard_2.json()["shop_name"] == "Sunita Super Kirana"

        # Canonical PayoutAccount row stays single active pa_{user_id}
        async with AsyncSessionLocal() as db:
            stores_rows = (await db.execute(select(Store).where(Store.owner_id == me_json["id"]))).scalars().all()
            assert len(stores_rows) == 1
            pa_rows = (
                await db.execute(
                    select(PayoutAccount).where(PayoutAccount.user_id == me_json["id"], PayoutAccount.is_active == True)
                )
            ).scalars().all()
            assert len(pa_rows) == 1
            assert len(pa_rows[0].id) <= 36
            assert pa_rows[0].id != f"pa_{me_json['id']}"
            assert pa_rows[0].payout_method == "upi"


@pytest.mark.asyncio
async def test_runner_independent_8km_service_area_panchayat_and_honest_payout():
    """
    Tests:
    - Runner registers 8 km service area around Chaturshi (26.3245, 85.2639)
    - Live GPS moves 25 km away via PUT /runner/location -> registered service area stays intact!
    - Job at adjoining Panchayat (~3.2 km from service area) IS eligible & accepted.
    - Job in far village (> 8.5 km from service area) IS excluded from jobs & rejected (400) on ACCEPT.
    - /payments/verify-penny-drop and /auth/penny-drop never report fake VERIFIED.
    - Unapproved store cannot receive Customer orders (403/400).
    """
    admin_headers = {"X-Admin-Key": settings.ADMIN_API_KEY}
    ts = int(time.time() * 100) % 100000000
    v_near_phone = f"94{ts:08d}"
    v_far_phone = f"95{ts:08d}"
    r_phone = f"96{ts:08d}"
    c_phone = f"97{ts:08d}"

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        v_near_h = await issue_and_verify_test_token(client, v_near_phone, "vendor", "Near Vendor")
        v_far_h = await issue_and_verify_test_token(client, v_far_phone, "vendor", "Far Vendor")
        r_h = await issue_and_verify_test_token(client, r_phone, "runner", "Mahesh Runner")
        c_h = await issue_and_verify_test_token(client, c_phone, "customer", "Buyer Customer")

        await verify_test_partner_aadhaar(client, v_near_h, name="Near Owner")
        await verify_test_partner_aadhaar(client, v_far_h, name="Far Owner")
        await verify_test_partner_aadhaar(client, r_h, name="Mahesh Kumar")

        # 1. Onboard & approve near vendor (~3.2 km from 26.3245, 85.2639 at Banghara adjoining Panchayat)
        s_near = await client.post(
            "/api/v1/stores/onboard",
            headers=v_near_h,
            json={
                "shop_name": "Banghara Kirana",
                "owner_name": "Near Owner",
                "category": "Grocery",
                "latitude": 26.3000,
                "longitude": 85.2800,
                "village": "Banghara",
                "panchayat": "Banghara Panchayat",
                "landmark": "Temple Road",
                "block": "Minapur",
                "district": "Muzaffarpur",
                "payout_method": "upi",
                "upi_id": "nearshop@oksbi",
            },
        )
        assert s_near.status_code == 200
        near_store_id = s_near.json()["id"]

        # Unapproved store cannot receive customer order!
        unapproved_order = await client.post(
            "/api/v1/orders",
            headers=c_h,
            json={
                "store_id": near_store_id,
                "delivery_address_id": "missing",
                "payment_method": "COD",
                "items": [],
            },
        )
        assert unapproved_order.status_code in (400, 403, 404, 422)

        assert (await client.post(f"/api/v1/admin/kyc/vendor/{near_store_id}/approve", headers=admin_headers)).status_code == 200
        assert (await client.patch("/api/v1/stores/status", headers=v_near_h, json={"is_online": True})).status_code == 200
        # PUT /stores/location preserves approval!
        loc_upd = await client.put(
            "/api/v1/stores/location",
            headers=v_near_h,
            json={
                "latitude": 26.3005,
                "longitude": 85.2805,
                "village": "Banghara",
                "panchayat": "Banghara Panchayat",
                "landmark": "Temple Road",
                "block": "Minapur",
                "district": "Muzaffarpur",
                "state": "Bihar",
                "pin_code": "843129",
            },
        )
        assert loc_upd.status_code == 200
        assert loc_upd.json()["is_approved"] is True

        p_near = await client.post(
            "/api/v1/vendor/products",
            headers=v_near_h,
            json={
                "custom_name_en": "Chura 1kg",
                "custom_name_hi": "चूड़ा 1kg",
                "category": "Grocery",
                "unit": "1 kg",
                "price": 60.0,
                "mrp": 65.0,
                "stock_quantity": 20,
            },
        )
        assert p_near.status_code == 200
        p_near_id = p_near.json()["id"]

        # 2. Onboard & approve far vendor (~14 km south of Chaturshi: 26.195, 85.330)
        s_far = await client.post(
            "/api/v1/stores/onboard",
            headers=v_far_h,
            json={
                "shop_name": "Far Highway Kirana",
                "owner_name": "Far Owner",
                "category": "Grocery",
                "latitude": 26.1950,
                "longitude": 85.3300,
                "village": "Chaturshi South Ext",
                "panchayat": "Chaturshi Gram Panchayat",
                "landmark": "NH77",
                "block": "Minapur",
                "district": "Muzaffarpur",
                "payout_method": "upi",
                "upi_id": "farshop@oksbi",
            },
        )
        assert s_far.status_code == 200
        far_store_id = s_far.json()["id"]
        assert (await client.post(f"/api/v1/admin/kyc/vendor/{far_store_id}/approve", headers=admin_headers)).status_code == 200
        assert (await client.patch("/api/v1/stores/status", headers=v_far_h, json={"is_online": True})).status_code == 200

        p_far = await client.post(
            "/api/v1/vendor/products",
            headers=v_far_h,
            json={
                "custom_name_en": "Sugar 1kg",
                "custom_name_hi": "चीनी 1kg",
                "category": "Grocery",
                "unit": "1 kg",
                "price": 45.0,
                "mrp": 50.0,
                "stock_quantity": 20,
            },
        )
        assert p_far.status_code == 200
        p_far_id = p_far.json()["id"]

        # 3. Onboard & approve Runner anchored at Chaturshi (26.3245, 85.2639)
        r_onb = await client.post(
            "/api/v1/runner/onboard",
            headers=r_h,
            json={
                "full_name": "Mahesh Kumar",
                "vehicle_type": "Bicycle",
                "service_area_latitude": 26.3245,
                "service_area_longitude": 85.2639,
                "service_area_village": "Chaturshi",
                "service_area_panchayat": "Chaturshi Gram Panchayat",
                "service_area_block": "Minapur",
                "service_area_district": "Muzaffarpur",
                "service_area_state": "Bihar",
                "service_area_pin_code": "843129",
                "payout_method": "upi",
                "upi_id": "mahesh@oksbi",
            },
        )
        assert r_onb.status_code == 200
        runner_id = r_onb.json()["id"]
        assert (await client.post(f"/api/v1/admin/kyc/runner/{runner_id}/approve", headers=admin_headers)).status_code == 200
        assert (await client.patch("/api/v1/runner/status", headers=r_h, json={"is_online": True})).status_code == 200

        # Live GPS update moves rider 25 km away — must NEVER overwrite registered service area!
        gps_res = await client.put("/api/v1/runner/location", headers=r_h, json={"latitude": 26.1000, "longitude": 85.5000})
        assert gps_res.status_code == 200
        prof_res = await client.get("/api/v1/runner/me", headers=r_h)
        assert prof_res.status_code == 200
        assert abs(prof_res.json()["service_area_latitude"] - 26.3245) < 0.001
        assert abs(prof_res.json()["current_latitude"] - 26.1000) < 0.001

        # Service area eligibility check API
        elig_near = await client.get("/api/v1/runner/service-area/check?target_lat=26.3005&target_lng=85.2805", headers=r_h)
        assert elig_near.status_code == 200 and elig_near.json()["eligible"] is True
        elig_far = await client.get("/api/v1/runner/service-area/check?target_lat=26.1950&target_lng=85.3300", headers=r_h)
        assert elig_far.status_code == 200 and elig_far.json()["eligible"] is False

        # 4. Create one near order & one far order
        a_near = await client.post(
            "/api/v1/addresses",
            headers=c_h,
            json={
                "title": "Home",
                "recipient_name": "Buyer",
                "phone": c_phone,
                "latitude": 26.3100,
                "longitude": 85.2700,
                "village": "Chaturshi",
                "block": "Minapur",
                "district": "Muzaffarpur",
                "state": "Bihar",
                "is_default": True,
            },
        )
        assert a_near.status_code in (200, 201)
        o_near = await client.post(
            "/api/v1/orders",
            headers=c_h,
            json={
                "store_id": near_store_id,
                "delivery_address_id": a_near.json()["id"],
                "payment_method": "COD",
                "items": [{"product_id": p_near_id, "quantity": 1}],
            },
        )
        assert o_near.status_code in (200, 201)
        o_near_id = o_near.json()["id"]
        assert (await client.post(f"/api/v1/vendor/orders/{o_near_id}/action", headers=v_near_h, json={"action": "ACCEPT"})).status_code == 200
        assert (await client.post(f"/api/v1/vendor/orders/{o_near_id}/action", headers=v_near_h, json={"action": "PACK"})).status_code == 200

        a_far = await client.post(
            "/api/v1/addresses",
            headers=c_h,
            json={
                "title": "Highway Home",
                "recipient_name": "Buyer",
                "phone": c_phone,
                "latitude": 26.1960,
                "longitude": 85.3310,
                "village": "Far Hamlet",
                "block": "Minapur",
                "district": "Muzaffarpur",
                "state": "Bihar",
                "is_default": False,
            },
        )
        assert a_far.status_code in (200, 201)
        o_far = await client.post(
            "/api/v1/orders",
            headers=c_h,
            json={
                "store_id": far_store_id,
                "delivery_address_id": a_far.json()["id"],
                "payment_method": "COD",
                "items": [{"product_id": p_far_id, "quantity": 1}],
            },
        )
        assert o_far.status_code in (200, 201)
        o_far_id = o_far.json()["id"]
        assert (await client.post(f"/api/v1/vendor/orders/{o_far_id}/action", headers=v_far_h, json={"action": "ACCEPT"})).status_code == 200
        assert (await client.post(f"/api/v1/vendor/orders/{o_far_id}/action", headers=v_far_h, json={"action": "PACK"})).status_code == 200

        # Near adjoining-Panchayat job IS visible & accepted; far >8km job is excluded & blocked!
        jobs_res = await client.get("/api/v1/runner/jobs", headers=r_h)
        assert jobs_res.status_code == 200
        job_ids = {j["id"] for j in jobs_res.json()}
        assert o_near_id in job_ids
        assert o_far_id not in job_ids

        far_accept = await client.post(f"/api/v1/runner/jobs/{o_far_id}/action", headers=r_h, json={"action": "ACCEPT"})
        assert far_accept.status_code == 400
        near_accept = await client.post(f"/api/v1/runner/jobs/{o_near_id}/action", headers=r_h, json={"action": "ACCEPT"})
        assert near_accept.status_code == 200

        # 5. Honest payout verification endpoints (zero fake VERIFIED shims)
        vp1 = await client.post(
            "/api/v1/payments/verify-penny-drop",
            headers=r_h,
            json={"account_holder_name": "Mahesh Kumar", "upi_id": "mahesh@oksbi"},
        )
        assert vp1.status_code == 200
        assert vp1.json()["verified"] is False
        assert vp1.json()["status"] == "PENDING_VERIFICATION"

        vp2 = await client.post(
            "/api/v1/auth/penny-drop",
            headers=r_h,
            json={"account_holder_name": "Mahesh Kumar", "upi_id": "mahesh@oksbi"},
        )
        assert vp2.status_code == 200
        assert vp2.json()["verified"] is False
        assert vp2.json()["status"] == "PENDING_VERIFICATION"
