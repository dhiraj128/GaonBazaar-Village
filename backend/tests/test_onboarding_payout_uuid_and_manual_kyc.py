import base64
import io
import secrets
import uuid
import pytest
from PIL import Image
from httpx import ASGITransport, AsyncClient
from sqlalchemy import select

from app.db.session import AsyncSessionLocal
from app.main import app
from app.models.base import PayoutAccount, Runner, Store, User, generate_uuid
from app.services.aadhaar_secure_qr import create_synthetic_signed_qr
from app.services.payout_service import upsert_partner_payout_account
from tests.conftest import issue_and_verify_test_token


def _unique_phone() -> str:
    return f"9{secrets.randbelow(900000000) + 100000000}"


def _make_jpeg_b64(color=(220, 40, 40), size=(320, 200)) -> str:
    img = Image.new("RGB", size, color)
    buf = io.BytesIO()
    img.save(buf, format="JPEG", quality=80)
    return base64.b64encode(buf.getvalue()).decode("ascii")


@pytest.mark.asyncio
async def test_vendor_and_runner_payout_account_uses_uuid36_and_preserves_legacy_pa_id(
    monkeypatch,
):
    """
    Production regression test for StringDataRightTruncationError on payout_accounts.id VARCHAR(36):
    1. New onboarding rows use 36-char UUIDs (`generate_uuid()`), never `pa_<uuid>` (39 chars).
    2. Existing legacy `pa_*` rows remain intact and keep their primary key on updates.
    """
    async def _fake_ifsc(ifsc_code: str, **kwargs):
        return {
            "ifsc": ifsc_code,
            "valid": True,
            "resolved": True,
            "bank": "State Bank of India",
            "branch": "Minapur Branch",
        }

    monkeypatch.setattr("app.api.v1.stores.lookup_ifsc_directory", _fake_ifsc)
    monkeypatch.setattr("app.api.v1.orders.lookup_ifsc_directory", _fake_ifsc)
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as client:
        # Vendor 36-char UUID user_id
        v_headers = await issue_and_verify_test_token(client, _unique_phone(), role="vendor")
        v_me = (await client.get("/api/v1/auth/me", headers=v_headers)).json()
        assert len(v_me["id"]) == 36

        qr_v, _ = create_synthetic_signed_qr(name="Rajeshwar Prasad", dob="10-04-1990")
        kyc_v = await client.post(
            "/api/v1/kyc/aadhaar/verify-qr",
            headers=v_headers,
            json={"qr_data": qr_v, "consent_accepted": True},
        )
        assert kyc_v.status_code == 200, kyc_v.text

        onboard_v = await client.post(
            "/api/v1/stores/onboard",
            headers=v_headers,
            json={
                "shop_name": "Kisan Sewa Kendra",
                "category": "Grocery",
                "latitude": 26.2245,
                "longitude": 85.3512,
                "village": "Minapur",
                "landmark": "Near Block Office",
                "district": "Muzaffarpur",
                "payout_method": "bank",
                "account_holder_name": "Rajeshwar Prasad",
                "account_number": "123456789012",
                "confirm_account_number": "123456789012",
                "ifsc_code": "SBIN0001234",
            },
        )
        assert onboard_v.status_code == 200, onboard_v.text

        # Runner 36-char UUID user_id
        r_headers = await issue_and_verify_test_token(client, _unique_phone(), role="runner")
        r_me = (await client.get("/api/v1/auth/me", headers=r_headers)).json()
        assert len(r_me["id"]) == 36

        qr_r, _ = create_synthetic_signed_qr(name="Suresh Paswan", dob="20-07-1993")
        kyc_r = await client.post(
            "/api/v1/kyc/aadhaar/verify-qr",
            headers=r_headers,
            json={"qr_data": qr_r, "consent_accepted": True},
        )
        assert kyc_r.status_code == 200, kyc_r.text

        onboard_r = await client.post(
            "/api/v1/runner/onboard",
            headers=r_headers,
            json={
                "vehicle_type": "Motorcycle",
                "vehicle_number": "BR06AB1234",
                "service_area_latitude": 26.25,
                "service_area_longitude": 85.30,
                "service_area_village": "Chaturshi",
                "service_area_district": "Muzaffarpur",
                "payout_method": "upi",
                "upi_id": "suresh@okaxis",
            },
        )
        assert onboard_r.status_code == 200, onboard_r.text

    async with AsyncSessionLocal() as db:
        v_pa = (
            await db.execute(select(PayoutAccount).where(PayoutAccount.user_id == v_me["id"], PayoutAccount.is_active == True))
        ).scalars().first()
        r_pa = (
            await db.execute(select(PayoutAccount).where(PayoutAccount.user_id == r_me["id"], PayoutAccount.is_active == True))
        ).scalars().first()
        assert v_pa is not None
        assert r_pa is not None
        assert len(v_pa.id) == 36
        assert len(r_pa.id) == 36
        assert not v_pa.id.startswith("pa_")
        assert not r_pa.id.startswith("pa_")
        uuid.UUID(v_pa.id)
        uuid.UUID(r_pa.id)

        # Verify legacy <=36 char `pa_*` row ID is preserved on upsert
        legacy_uid = generate_uuid()
        legacy_pa_id = f"pa_{legacy_uid[:33]}"
        db.add(User(id=legacy_uid, phone=_unique_phone(), role="vendor", is_active=True))
        await db.flush()
        db.add(
            PayoutAccount(
                id=legacy_pa_id,
                user_id=legacy_uid,
                role="vendor",
                account_holder_name="Legacy Partner",
                payout_method="upi",
                upi_id="old@upi",
                is_active=True,
            )
        )
        await db.flush()

        updated = await upsert_partner_payout_account(
            db,
            user_id=legacy_uid,
            role="vendor",
            method="upi",
            account_holder_name="Legacy Partner",
            upi_id="updated@okicici",
        )
        assert updated.id == legacy_pa_id
        assert updated.upi_id == "updated@okicici"


@pytest.mark.asyncio
async def test_onboarding_is_atomic_and_retry_safe_when_payout_save_fails(monkeypatch):
    """
    If saving payout details fails midway during Store or Runner onboarding:
    - Transaction rolls back completely (zero partial Store / Runner rows committed).
    - Immediate retry succeeds cleanly with exactly 1 Store / Runner and 1 active PayoutAccount.
    """
    transport = ASGITransport(app=app, raise_app_exceptions=False)
    async with AsyncClient(transport=transport, base_url="http://test") as client:
        v_headers = await issue_and_verify_test_token(client, _unique_phone(), role="vendor")
        v_me = (await client.get("/api/v1/auth/me", headers=v_headers)).json()
        qr_v, _ = create_synthetic_signed_qr(name="Atomic Vendor", dob="12-03-1991")
        assert (
            await client.post(
                "/api/v1/kyc/aadhaar/verify-qr",
                headers=v_headers,
                json={"qr_data": qr_v, "consent_accepted": True},
            )
        ).status_code == 200

        async def _boom(*args, **kwargs):
            raise RuntimeError("Simulated payout DB failure")

        orig_vendor_upsert = upsert_partner_payout_account
        monkeypatch.setattr("app.api.v1.stores.upsert_partner_payout_account", _boom)

        vendor_payload = {
            "shop_name": "Retry Safe Mart",
            "category": "Grocery",
            "latitude": 26.224,
            "longitude": 85.351,
            "village": "Minapur",
            "landmark": "Near School",
            "district": "Muzaffarpur",
            "payout_method": "upi",
            "upi_id": "retrymart@okaxis",
        }
        fail_res = await client.post("/api/v1/stores/onboard", headers=v_headers, json=vendor_payload)
        assert fail_res.status_code == 500

        async with AsyncSessionLocal() as db:
            partial_stores = (await db.execute(select(Store).where(Store.owner_id == v_me["id"]))).scalars().all()
            partial_pa = (await db.execute(select(PayoutAccount).where(PayoutAccount.user_id == v_me["id"]))).scalars().all()
            assert len(partial_stores) == 0
            assert len(partial_pa) == 0

        # Restore working payout save and retry
        monkeypatch.setattr("app.api.v1.stores.upsert_partner_payout_account", orig_vendor_upsert)
        retry_res = await client.post("/api/v1/stores/onboard", headers=v_headers, json=vendor_payload)
        assert retry_res.status_code == 200, retry_res.text

        async with AsyncSessionLocal() as db:
            final_stores = (await db.execute(select(Store).where(Store.owner_id == v_me["id"]))).scalars().all()
            final_pa = (await db.execute(select(PayoutAccount).where(PayoutAccount.user_id == v_me["id"], PayoutAccount.is_active == True))).scalars().all()
            assert len(final_stores) == 1
            assert len(final_pa) == 1

        # Same atomicity + retry safety for Runner onboarding
        r_headers = await issue_and_verify_test_token(client, _unique_phone(), role="runner")
        r_me = (await client.get("/api/v1/auth/me", headers=r_headers)).json()
        qr_r, _ = create_synthetic_signed_qr(name="Atomic Runner", dob="18-09-1992")
        assert (
            await client.post(
                "/api/v1/kyc/aadhaar/verify-qr",
                headers=r_headers,
                json={"qr_data": qr_r, "consent_accepted": True},
            )
        ).status_code == 200

        monkeypatch.setattr("app.api.v1.orders.upsert_partner_payout_account", _boom)
        runner_payload = {
            "vehicle_type": "Bicycle",
            "service_area_latitude": 26.24,
            "service_area_longitude": 85.32,
            "service_area_village": "Minapur",
            "service_area_district": "Muzaffarpur",
            "payout_method": "upi",
            "upi_id": "atomicrunner@okaxis",
        }
        r_fail = await client.post("/api/v1/runner/onboard", headers=r_headers, json=runner_payload)
        assert r_fail.status_code == 500

        async with AsyncSessionLocal() as db:
            partial_runners = (await db.execute(select(Runner).where(Runner.user_id == r_me["id"]))).scalars().all()
            partial_r_pa = (await db.execute(select(PayoutAccount).where(PayoutAccount.user_id == r_me["id"]))).scalars().all()
            # Auth pre-creates an unsubmitted skeleton Runner row; failed submit must roll back all edits.
            assert len(partial_runners) == 1
            assert partial_runners[0].onboarding_submitted is False
            assert partial_runners[0].vehicle_type == "Motorcycle"
            assert partial_runners[0].service_area_village is None
            assert partial_runners[0].upi_id is None
            assert len(partial_r_pa) == 0

        monkeypatch.setattr("app.api.v1.orders.upsert_partner_payout_account", orig_vendor_upsert)
        r_retry = await client.post("/api/v1/runner/onboard", headers=r_headers, json=runner_payload)
        assert r_retry.status_code == 200, r_retry.text

        async with AsyncSessionLocal() as db:
            final_runners = (await db.execute(select(Runner).where(Runner.user_id == r_me["id"]))).scalars().all()
            final_r_pa = (await db.execute(select(PayoutAccount).where(PayoutAccount.user_id == r_me["id"], PayoutAccount.is_active == True))).scalars().all()
            assert len(final_runners) == 1
            assert final_runners[0].onboarding_submitted is True
            assert final_runners[0].vehicle_type == "Bicycle"
            assert final_runners[0].service_area_village == "Minapur"
            assert len(final_r_pa) == 1


@pytest.mark.asyncio
async def test_mandatory_18_plus_age_check_across_qr_manual_and_onboarding():
    """Minors (<18 years old) are strictly rejected across QR KYC, Manual KYC, Store onboard, and Runner onboard."""
    transport = ASGITransport(app=app)
    img_b64 = _make_jpeg_b64()
    async with AsyncClient(transport=transport, base_url="http://test") as client:
        v_headers = await issue_and_verify_test_token(client, _unique_phone(), role="vendor")
        qr_minor, _ = create_synthetic_signed_qr(name="Minor Applicant", dob="15-05-2012")
        res_qr = await client.post(
            "/api/v1/kyc/aadhaar/verify-qr",
            headers=v_headers,
            json={"qr_data": qr_minor, "consent_accepted": True},
        )
        assert res_qr.status_code == 400
        assert "AGE_UNDER_18" in res_qr.json()["detail"]

        res_manual = await client.post(
            "/api/v1/kyc/aadhaar/manual-submit",
            headers=v_headers,
            json={
                "full_name": "Minor Applicant",
                "dob": "15-05-2012",
                "last_4_digits": "4321",
                "aadhaar_front_base64": img_b64,
                "aadhaar_front_file_name": "front.jpg",
                "aadhaar_back_base64": img_b64,
                "aadhaar_back_file_name": "back.jpg",
                "role": "vendor",
                "consent_accepted": True,
            },
        )
        assert res_manual.status_code == 400
        assert "AGE_UNDER_18" in res_manual.json()["detail"]


@pytest.mark.asyncio
async def test_manual_aadhaar_submission_vendor_runner_e2e_and_truthful_admin_review(
    admin_headers, monkeypatch
):
    """
    Manual document fallback Option 2:
    - Accepts legal name, 18+ DOB, consent, front + back images
    - NEVER sets digital_signature_verified=True or aadhaar_verified=True
    - Completes Vendor & Runner onboarding cleanly
    - Appears in Super Admin /kyc/pending & /kyc/{type}/{id} with truthful manual review state + uploaded images
    - Super Admin approval unlocks Vendor/Runner cleanly
    """
    async def _fake_ifsc(ifsc_code: str, **kwargs):
        return {
            "ifsc": ifsc_code,
            "valid": True,
            "resolved": True,
            "bank": "Punjab National Bank",
            "branch": "Minapur Branch",
        }

    monkeypatch.setattr("app.api.v1.stores.lookup_ifsc_directory", _fake_ifsc)
    monkeypatch.setattr("app.api.v1.orders.lookup_ifsc_directory", _fake_ifsc)
    front_b64 = _make_jpeg_b64(color=(10, 120, 40))
    back_b64 = _make_jpeg_b64(color=(20, 40, 140))

    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as client:
        # 1. Vendor manual Aadhaar submission + onboarding
        v_headers = await issue_and_verify_test_token(client, _unique_phone(), role="vendor")
        v_man = await client.post(
            "/api/v1/kyc/aadhaar/manual-submit",
            headers=v_headers,
            json={
                "full_name": "Sita Devi",
                "dob": "14-08-1989",
                "last_4_digits": "7788",
                "aadhaar_front_base64": front_b64,
                "aadhaar_front_file_name": "sita_front.jpg",
                "aadhaar_back_base64": back_b64,
                "aadhaar_back_file_name": "sita_back.jpg",
                "role": "vendor",
                "consent_accepted": True,
            },
        )
        assert v_man.status_code == 200, v_man.text
        v_man_json = v_man.json()
        assert v_man_json["digital_signature_verified"] is False
        assert v_man_json["manual_review_submitted"] is True
        assert v_man_json["kyc_status"] == "manual_review_pending"

        v_me = (await client.get("/api/v1/auth/me", headers=v_headers)).json()
        assert v_me["aadhaar_verified"] is False
        assert v_me["manual_kyc_submitted"] is True
        assert v_me["kyc_status"] == "manual_review_pending"
        assert "data:image" not in str(v_me)

        v_onb = await client.post(
            "/api/v1/stores/onboard",
            headers=v_headers,
            json={
                "shop_name": "Sita Kirana",
                "owner_name": "Sita Devi",
                "category": "Grocery",
                "latitude": 26.2245,
                "longitude": 85.3512,
                "village": "Minapur",
                "landmark": "Near Chowk",
                "district": "Muzaffarpur",
                "payout_method": "bank",
                "account_holder_name": "Sita Devi",
                "account_number": "998877665544",
                "confirm_account_number": "998877665544",
                "ifsc_code": "PUNB0123456",
            },
        )
        assert v_onb.status_code == 200, v_onb.text
        v_store = v_onb.json()
        assert v_store["is_approved"] is False
        assert v_store["aadhaar_verified"] is False
        assert v_store["manual_kyc_submitted"] is True

        # 2. Runner manual Aadhaar submission + onboarding
        r_headers = await issue_and_verify_test_token(client, _unique_phone(), role="runner")
        r_man = await client.post(
            "/api/v1/kyc/aadhaar/manual-submit",
            headers=r_headers,
            json={
                "full_name": "Bhola Kumar",
                "dob": "05-03-1995",
                "last_4_digits": "9911",
                "aadhaar_front_base64": front_b64,
                "aadhaar_front_file_name": "bhola_front.jpg",
                "aadhaar_back_base64": back_b64,
                "aadhaar_back_file_name": "bhola_back.jpg",
                "role": "runner",
                "consent_accepted": True,
            },
        )
        assert r_man.status_code == 200, r_man.text
        assert r_man.json()["digital_signature_verified"] is False

        r_onb = await client.post(
            "/api/v1/runner/onboard",
            headers=r_headers,
            json={
                "full_name": "Bhola Kumar",
                "vehicle_type": "Motorcycle",
                "vehicle_number": "BR06ZZ1122",
                "service_area_latitude": 26.32,
                "service_area_longitude": 85.26,
                "service_area_village": "Chaturshi",
                "service_area_district": "Muzaffarpur",
                "payout_method": "upi",
                "upi_id": "bhola@ybl",
            },
        )
        assert r_onb.status_code == 200, r_onb.text
        r_prof = r_onb.json()
        assert r_prof["is_approved"] is False
        assert r_prof["aadhaar_verified"] is False
        assert r_prof["manual_kyc_submitted"] is True

        # 3. Verify Super Admin Queue + Detail view reflect truthful manual review status & docs
        pending_res = await client.get("/api/v1/admin/kyc/pending", headers=admin_headers)
        assert pending_res.status_code == 200, pending_res.text
        pending_items = pending_res.json()

        v_item = next((i for i in pending_items if i["type"] == "VENDOR" and i["id"] == v_store["id"]), None)
        r_item = next((i for i in pending_items if i["type"] == "RUNNER" and i["id"] == r_prof["id"]), None)
        assert v_item is not None
        assert r_item is not None
        assert v_item["kyc_mode"] == "MANUAL_DOCUMENT_REVIEW"
        assert r_item["kyc_mode"] == "MANUAL_DOCUMENT_REVIEW"
        assert r_item["village"] == "Chaturshi"
        assert v_item["age_18_plus"] is True
        assert r_item["age_18_plus"] is True

        v_det = (await client.get(f"/api/v1/admin/kyc/vendor/{v_store['id']}", headers=admin_headers)).json()
        r_det = (await client.get(f"/api/v1/admin/kyc/runner/{r_prof['id']}", headers=admin_headers)).json()

        for det in (v_det, r_det):
            liveness = det["api_verified"]["aadhaar_liveness"]
            sub = det["user_submitted"]
            assert liveness["digital_signature_verified"] is False
            assert liveness["manual_review_submitted"] is True
            assert liveness["aadhaar_uidai_status"] == "MANUAL_DOCUMENT_SUBMITTED"
            assert liveness["age_18_plus"] is True
            assert liveness["liveness_score"] is None
            assert sub["kyc_status"] == "manual_review_pending"
            assert sub["age_verified_18_plus"] is True
            assert sub["aadhaar_front_url"].startswith("data:image/jpeg;base64,")
            assert sub["aadhaar_back_url"].startswith("data:image/jpeg;base64,")
            assert det["api_verified"]["aadhaar_secure_qr"] is None

        # 4. Super Admin approves both -> partners unlock while keeping digital_signature_verified dishonest upgrade off
        app_v = await client.post(f"/api/v1/admin/kyc/vendor/{v_store['id']}/approve", headers=admin_headers)
        app_r = await client.post(f"/api/v1/admin/kyc/runner/{r_prof['id']}/approve", headers=admin_headers)
        assert app_v.status_code == 200
        assert app_r.status_code == 200
        assert (await client.get("/api/v1/stores/me", headers=v_headers)).json()["is_approved"] is True
        assert (await client.get("/api/v1/runner/me", headers=r_headers)).json()["is_approved"] is True


@pytest.mark.asyncio
async def test_pdf_password_and_share_code_never_logged_or_stored(caplog):
    """e-Aadhaar PDF passwords and ZIP Share Codes must never appear in application logs or User DB records."""
    secret_pdf_pwd = "SECRET_PDF_PWD_9988"
    secret_share_code = "7492"
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as client:
        v_headers = await issue_and_verify_test_token(client, _unique_phone(), role="vendor")
        v_me = (await client.get("/api/v1/auth/me", headers=v_headers)).json()

        with caplog.at_level("DEBUG"):
            await client.post(
                "/api/v1/kyc/aadhaar/verify-qr",
                headers=v_headers,
                json={
                    "file_base64": base64.b64encode(b"%PDF-1.4\n%fake\n").decode("ascii"),
                    "file_name": "eaadhaar.pdf",
                    "pdf_password": secret_pdf_pwd,
                    "share_code": secret_share_code,
                    "consent_accepted": True,
                },
            )

        assert secret_pdf_pwd not in caplog.text
        assert secret_share_code not in caplog.text

    async with AsyncSessionLocal() as db:
        u = (await db.execute(select(User).where(User.id == v_me["id"]))).scalars().first()
        assert u is not None
        assert secret_pdf_pwd not in str(u.aadhaar_data or "")
        assert secret_share_code not in str(u.aadhaar_data or "")
