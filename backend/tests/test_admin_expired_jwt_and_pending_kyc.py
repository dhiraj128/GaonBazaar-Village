from datetime import timedelta
import pytest
from httpx import ASGITransport, AsyncClient

from app.core.security import (
    REVOKED_TOKENS,
    create_access_token,
    persist_revoked_token,
)
from app.db.session import AsyncSessionLocal
from app.main import app
from app.models.base import Runner, Store, User
from tests.conftest import issue_and_verify_test_token


@pytest.mark.asyncio
async def test_expired_invalid_and_revoked_admin_jwt_return_401_not_403():
    expired_token = create_access_token(
        {"sub": "usr_admin_01", "phone": "9800000099", "role": "admin"},
        expires_delta=timedelta(minutes=-10),
    )
    valid_token = create_access_token(
        {"sub": "usr_admin_01", "phone": "9800000099", "role": "admin"},
        expires_delta=timedelta(minutes=30),
    )
    async with AsyncSessionLocal() as db:
        await persist_revoked_token(db, valid_token, {"sub": "usr_admin_01", "role": "admin"})
    REVOKED_TOKENS.clear()  # Force check against persistent DB table!

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        for path in ("/api/v1/admin/overview", "/api/v1/admin/kyc/pending", "/api/v1/admin/vendors", "/api/v1/admin/runners"):
            r_exp = await client.get(f"{path}?scope=production", headers={"Authorization": f"Bearer {expired_token}"})
            assert r_exp.status_code == 401, f"{path} expired JWT returned {r_exp.status_code}"

            r_bad = await client.get(f"{path}?scope=production", headers={"Authorization": "Bearer not.a.valid.jwt"})
            assert r_bad.status_code == 401, f"{path} malformed JWT returned {r_bad.status_code}"

            r_rev = await client.get(f"{path}?scope=production", headers={"Authorization": f"Bearer {valid_token}"})
            assert r_rev.status_code == 401, f"{path} persistently revoked JWT returned {r_rev.status_code}"

        # Anonymous request without Bearer token still returns 403 (preserves existing security test contract).
        assert (await client.get("/api/v1/admin/overview")).status_code == 403

        # Legitimate non-admin user still receives 403 Forbidden.
        cust_hdrs = await issue_and_verify_test_token(client, "9900112233", "customer")
        assert (await client.get("/api/v1/admin/overview", headers=cust_hdrs)).status_code == 403


@pytest.mark.asyncio
async def test_pending_production_vendor_and_runner_visible_with_manual_kyc_and_approve_reject():
    async with AsyncSessionLocal() as db:
        vu = User(
            id="u_pend_v_test",
            phone="9000000101",
            name="Test Vendor Owner",
            role="vendor",
            is_active=True,
            is_pilot=False,
            kyc_status="manual_review_pending",
            aadhaar_data={
                "digital_signature_verified": False,
                "manual_review_submitted": True,
                "manual_documents": {
                    "aadhaar_front_data_url": "data:image/jpeg;base64,AA==",
                    "aadhaar_back_data_url": "data:image/jpeg;base64,BB==",
                },
            },
        )
        ru = User(
            id="u_pend_r_test",
            phone="9000000102",
            name="Test Runner Partner",
            role="runner",
            is_active=True,
            is_pilot=False,
            kyc_status="manual_review_pending",
            aadhaar_data={
                "digital_signature_verified": False,
                "manual_review_submitted": True,
                "manual_documents": {
                    "aadhaar_front_data_url": "data:image/jpeg;base64,CC==",
                    "aadhaar_back_data_url": "data:image/jpeg;base64,DD==",
                },
            },
        )
        db.add_all([vu, ru])
        db.add(
            Store(
                id="st_pend_v_test",
                owner_id=vu.id,
                owner_name="Vendor Owner Name",
                shop_name="Pending Test Kirana",
                category="Grocery",
                village="Chaturshi",
                district="Muzaffarpur",
                pin_code="843128",
                latitude=26.32,
                longitude=85.26,
                is_approved=False,
                is_online=False,
                is_pilot=False,
                onboarding_submitted=True,
            )
        )
        db.add(
            Runner(
                id="rn_pend_r_test",
                user_id=ru.id,
                full_name="Runner Full Name",
                vehicle_type="Motorcycle",
                vehicle_number="BR06TEST01",
                service_area_village="Chaturshi",
                service_area_district="Muzaffarpur",
                service_area_pin_code="843128",
                is_approved=False,
                is_online=False,
                is_pilot=False,
                onboarding_submitted=True,
            )
        )
        await db.commit()

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        adm = await issue_and_verify_test_token(client, "9800000099", "admin")

        ov = (await client.get("/api/v1/admin/overview?scope=production", headers=adm)).json()
        assert ov["pending_vendor_approvals"] >= 1
        assert ov["pending_runner_approvals"] >= 1

        pending = (await client.get("/api/v1/admin/kyc/pending?scope=production", headers=adm)).json()
        by_id = {p["id"]: p for p in pending}
        assert "st_pend_v_test" in by_id
        assert by_id["st_pend_v_test"]["type"] == "VENDOR"
        assert by_id["st_pend_v_test"]["phone"] == "9000000101"
        assert by_id["st_pend_v_test"]["kyc_status"] == "manual_review_pending"
        assert by_id["st_pend_v_test"]["kyc_mode"] == "MANUAL_DOCUMENT_REVIEW"

        assert "rn_pend_r_test" in by_id
        assert by_id["rn_pend_r_test"]["type"] == "RUNNER"
        assert by_id["rn_pend_r_test"]["phone"] == "9000000102"
        assert by_id["rn_pend_r_test"]["kyc_status"] == "manual_review_pending"
        assert by_id["rn_pend_r_test"]["kyc_mode"] == "MANUAL_DOCUMENT_REVIEW"

        v_det = await client.get("/api/v1/admin/kyc/vendor/st_pend_v_test", headers=adm)
        assert v_det.status_code == 200
        assert v_det.json()["user_submitted"]["phone"] == "9000000101"
        assert v_det.json()["user_submitted"]["kyc_status"] == "manual_review_pending"

        r_det = await client.get("/api/v1/admin/kyc/runner/rn_pend_r_test", headers=adm)
        assert r_det.status_code == 200
        assert r_det.json()["user_submitted"]["phone"] == "9000000102"
        assert r_det.json()["user_submitted"]["kyc_status"] == "manual_review_pending"

        # Approve & Reject roundtrip updates DB properly
        r_appr = await client.post("/api/v1/admin/kyc/vendor/st_pend_v_test/approve", headers=adm)
        assert r_appr.status_code == 200 and r_appr.json()["is_approved"] is True

        r_rej = await client.post(
            "/api/v1/admin/kyc/runner/rn_pend_r_test/reject?reason=Blurry+doc",
            headers=adm,
        )
        assert r_rej.status_code == 200 and r_rej.json()["is_approved"] is False
