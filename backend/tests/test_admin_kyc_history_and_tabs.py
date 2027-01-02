import pytest
from httpx import ASGITransport, AsyncClient

from sqlalchemy.future import select

from app.db.session import AsyncSessionLocal
from app.main import app
from app.models.base import PayoutAccount, Runner, Store, User
from tests.conftest import issue_and_verify_test_token


@pytest.mark.asyncio
async def test_kyc_status_tabs_transitions_and_immutable_history():
    async with AsyncSessionLocal() as db:
        v_user = User(
            id="u_kyc_hist_v",
            phone="9200001001",
            name="User 1001",
            role="vendor",
            is_active=True,
            is_pilot=False,
            kyc_status="manual_review_pending",
            aadhaar_data={
                "digital_signature_verified": False,
                "manual_review_submitted": True,
                "age_verified_18_plus": True,
                "verification_method": "MANUAL_DOCUMENT_UPLOAD",
                "manual_documents": {
                    "aadhaar_front_data_url": "data:image/jpeg;base64,AA==",
                    "aadhaar_back_data_url": "data:image/jpeg;base64,BB==",
                },
            },
        )
        r_user = User(
            id="u_kyc_hist_r",
            phone="9200001002",
            name="User 1002",
            role="runner",
            is_active=True,
            is_pilot=False,
            kyc_status="manual_review_pending",
            aadhaar_data={
                "digital_signature_verified": False,
                "manual_review_submitted": True,
                "age_verified_18_plus": True,
                "verification_method": "MANUAL_DOCUMENT_UPLOAD",
                "manual_documents": {
                    "aadhaar_front_data_url": "data:image/jpeg;base64,CC==",
                    "aadhaar_back_data_url": "data:image/jpeg;base64,DD==",
                },
            },
        )
        p_user = User(
            id="PILOT_USR_HIST_V",
            phone="9200001099",
            name="Pilot Vendor",
            role="vendor",
            is_active=True,
            is_pilot=True,
            kyc_status="manual_review_pending",
        )
        db.add_all([v_user, r_user, p_user])
        db.add_all([
            Store(
                id="st_kyc_hist_v",
                owner_id=v_user.id,
                owner_name="Kaushal Hist",
                shop_name="Hist Kirana",
                category="Grocery",
                village="Chaturshi",
                district="Muzaffarpur",
                pin_code="843128",
                latitude=26.32,
                longitude=85.26,
                is_approved=False,
                is_online=False,
                status="pending_admin_approval",
                onboarding_submitted=True,
                is_pilot=False,
            ),
            Runner(
                id="rn_kyc_hist_r",
                user_id=r_user.id,
                full_name="Rahul Hist",
                vehicle_type="Motorcycle",
                vehicle_number="BR06HIST1",
                service_area_village="Chaturshi",
                service_area_district="Muzaffarpur",
                service_area_pin_code="843128",
                is_approved=False,
                is_online=False,
                status="pending_admin_approval",
                onboarding_submitted=True,
                is_pilot=False,
            ),
            Store(
                id="PILOT_STR_HIST_V",
                owner_id=p_user.id,
                owner_name="Pilot Owner",
                shop_name="Pilot Hist Store",
                category="Grocery",
                village="Minapur",
                district="Muzaffarpur",
                pin_code="843128",
                latitude=26.32,
                longitude=85.26,
                is_approved=True,
                is_online=True,
                status="approved",
                onboarding_submitted=True,
                is_pilot=True,
            ),
        ])
        await db.commit()

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        adm = await issue_and_verify_test_token(client, "9800000099", "admin")
        hub = await issue_and_verify_test_token(client, "9800000098", "hub_manager")
        cust = await issue_and_verify_test_token(client, "9900112299", "customer")

        # RBAC check
        assert (await client.get("/api/v1/admin/kyc/applications", headers=cust)).status_code == 403
        assert (await client.get("/api/v1/admin/kyc/applications", headers=hub)).status_code == 200

        # Initially both appear in Pending, neither in Approved or Rejected, Pilot is isolated
        apps_prod = (await client.get("/api/v1/admin/kyc/applications?scope=production", headers=adm)).json()
        prod_ids = {i["id"] for i in apps_prod["items"]}
        assert {"st_kyc_hist_v", "rn_kyc_hist_r"}.issubset(prod_ids)
        assert "PILOT_STR_HIST_V" not in prod_ids

        apps_pilot = (await client.get("/api/v1/admin/kyc/applications?scope=pilot", headers=adm)).json()
        assert {i["id"] for i in apps_pilot["items"]} == {"PILOT_STR_HIST_V"}

        # Step 1: Request document correction on vendor (stays in Pending, writes history)
        corr = await client.post(
            "/api/v1/admin/kyc/vendor/st_kyc_hist_v/request-correction",
            headers=adm,
            json={"reason": "Back side blurry", "remarks": "Please retake photo"},
        )
        assert corr.status_code == 200
        assert corr.json()["approval_status"] == "CORRECTION_REQUESTED"

        # Step 2: Reject vendor -> leaves Pending, enters Rejected
        rej = await client.post(
            "/api/v1/admin/kyc/vendor/st_kyc_hist_v/reject?reason=Unreadable+ID",
            headers=adm,
        )
        assert rej.status_code == 200
        assert rej.json()["approval_status"] == "REJECTED"
        assert rej.json()["kyc_status"] == "rejected"

        pending_after_rej = {i["id"] for i in (await client.get("/api/v1/admin/kyc/pending?scope=production", headers=adm)).json()}
        assert "st_kyc_hist_v" not in pending_after_rej
        assert "rn_kyc_hist_r" in pending_after_rej

        rejected_list = {
            i["id"]: i
            for i in (await client.get("/api/v1/admin/kyc/applications?scope=production&status=rejected", headers=adm)).json()["items"]
        }
        assert "st_kyc_hist_v" in rejected_list
        assert rejected_list["st_kyc_hist_v"]["rejection_reason"] == "Unreadable ID"

        # Step 3: Approve both vendor (changing decision REJECTED -> APPROVED) and runner
        appr_v = await client.post("/api/v1/admin/kyc/vendor/st_kyc_hist_v/approve?remarks=Clear+resubmission", headers=adm)
        assert appr_v.status_code == 200
        assert appr_v.json()["approval_status"] == "APPROVED"
        assert appr_v.json()["kyc_status"] == "manual_kyc_verified"

        appr_r = await client.post("/api/v1/admin/kyc/runner/rn_kyc_hist_r/approve", headers=hub)
        assert appr_r.status_code == 200
        assert appr_r.json()["approval_status"] == "APPROVED"
        assert appr_r.json()["kyc_status"] == "manual_kyc_verified"

        # Both now appear in Verified / Approved, NOT in Pending or Rejected
        approved_res = (await client.get("/api/v1/admin/kyc/applications?scope=production&status=approved", headers=adm)).json()
        approved_ids = {i["id"]: i for i in approved_res["items"]}
        assert "st_kyc_hist_v" in approved_ids
        assert "rn_kyc_hist_r" in approved_ids
        assert approved_ids["st_kyc_hist_v"]["kyc_mode"] == "MANUAL_KYC_VERIFIED"
        assert approved_ids["st_kyc_hist_v"]["verified_by_name"] is not None
        assert approved_ids["st_kyc_hist_v"]["verified_at"] is not None

        # Step 4: Account Details endpoint exposes full append-only history without overwriting previous events
        det = (await client.get("/api/v1/admin/users/u_kyc_hist_v/details", headers=adm)).json()
        assert det["full_name"] == "Kaushal Hist"
        assert det["store_name"] == "Hist Kirana"
        assert det["account_status"] == "ACTIVE"
        assert det["approval_status"] == "APPROVED"
        assert det["kyc_status"] == "manual_kyc_verified"
        assert det["digital_signature_verified"] is False
        assert det["payout_verification_status"] == "NOT_CONFIGURED"
        actions = [h["action"] for h in det["history"]]
        assert "VENDOR_KYC_APPROVED" in actions
        assert "VENDOR_KYC_REJECTED" in actions
        assert "VENDOR_KYC_CORRECTION_REQUESTED" in actions
        assert "otp" not in str(det).lower() or "otp" not in det

        # Directory separates Account Status from KYC Status & Approval
        dir_users = {u["id"]: u for u in (await client.get("/api/v1/admin/users/directory?scope=production", headers=adm)).json()}
        assert dir_users["u_kyc_hist_v"]["account_status"] == "ACTIVE"
        assert dir_users["u_kyc_hist_v"]["approval_status"] == "APPROVED"
        assert dir_users["u_kyc_hist_v"]["kyc_mode"] == "MANUAL_KYC_VERIFIED"
        assert dir_users["u_kyc_hist_v"]["name"] == "Kaushal Hist"

        # Side-by-side KYC detail retains uploaded manual document previews even after approval
        sbs = (await client.get("/api/v1/admin/kyc/vendor/st_kyc_hist_v", headers=adm)).json()
        assert sbs["approval_status"] == "APPROVED"
        assert sbs["user_submitted"]["aadhaar_front_url"] == "data:image/jpeg;base64,AA=="
        assert sbs["api_verified"]["aadhaar_liveness"]["digital_signature_verified"] is False
        assert sbs["api_verified"]["aadhaar_liveness"]["aadhaar_uidai_status"] == "MANUAL_KYC_ADMIN_VERIFIED"
        assert len(sbs["verification_history"]) == 3


@pytest.mark.asyncio
async def test_admin_approval_verifies_vendor_and_runner_payout_upi():
    """Approving a vendor or runner with submitted UPI/bank payout also marks payout VERIFIED."""
    async with AsyncSessionLocal() as db:
        v_user = User(
            id="u_pay_appr_v",
            phone="9200001091",
            name="Vendor PayAppr",
            role="vendor",
            is_active=True,
            is_pilot=False,
            kyc_status="aadhaar_qr_verified",
            payout_account_verified=False,
        )
        r_user = User(
            id="u_pay_appr_r",
            phone="9200001092",
            name="Runner PayAppr",
            role="runner",
            is_active=True,
            is_pilot=False,
            kyc_status="aadhaar_qr_verified",
            payout_account_verified=False,
        )
        db.add_all([v_user, r_user])
        await db.flush()
        db.add(
            Store(
                id="st_pay_appr_v",
                owner_id=v_user.id,
                shop_name="PayAppr Kirana",
                owner_name="Vendor PayAppr",
                category="Grocery",
                latitude=26.27,
                longitude=85.39,
                village="Minapur",
                is_approved=False,
                onboarding_submitted=True,
                upi_id="vendorpay@upi",
            )
        )
        db.add(
            Runner(
                id="rn_pay_appr_r",
                user_id=r_user.id,
                full_name="Runner PayAppr",
                vehicle_type="Motorcycle",
                is_approved=False,
                onboarding_submitted=True,
                upi_id="runnerpay@upi",
            )
        )
        db.add(
            PayoutAccount(
                id="pa_pay_appr_v",
                user_id=v_user.id,
                role="vendor",
                payout_method="upi",
                account_holder_name="Vendor PayAppr",
                upi_id="vendorpay@upi",
                verification_status="PENDING_VERIFICATION",
                is_active=True,
            )
        )
        db.add(
            PayoutAccount(
                id="pa_pay_appr_r",
                user_id=r_user.id,
                role="runner",
                payout_method="upi",
                account_holder_name="Runner PayAppr",
                upi_id="runnerpay@upi",
                verification_status="PENDING_VERIFICATION",
                is_active=True,
            )
        )
        await db.commit()

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        adm = await issue_and_verify_test_token(client, "9800000099", "admin")

        # Vendor approval auto-verifies active UPI payout
        av = await client.post("/api/v1/admin/kyc/vendor/st_pay_appr_v/approve", headers=adm)
        assert av.status_code == 200
        assert av.json()["is_payout_verified"] is True
        assert av.json()["payout_verification_status"] == "VERIFIED"

        # Legacy runner approval endpoint also auto-verifies active UPI payout
        ar = await client.post("/api/v1/admin/runners/rn_pay_appr_r/approve", headers=adm)
        assert ar.status_code == 200
        assert ar.json()["is_payout_verified"] is True
        assert ar.json()["payout_verification_status"] == "VERIFIED"

    async with AsyncSessionLocal() as db:
        vu = (await db.execute(select(User).where(User.id == "u_pay_appr_v"))).scalars().first()
        ru = (await db.execute(select(User).where(User.id == "u_pay_appr_r"))).scalars().first()
        vpa = (await db.execute(select(PayoutAccount).where(PayoutAccount.id == "pa_pay_appr_v"))).scalars().first()
        rpa = (await db.execute(select(PayoutAccount).where(PayoutAccount.id == "pa_pay_appr_r"))).scalars().first()
        assert vu.payout_account_verified is True
        assert ru.payout_account_verified is True
        assert vpa.verification_status == "VERIFIED"
        assert vpa.verified_beneficiary_name == "Vendor PayAppr"
        assert rpa.verification_status == "VERIFIED"
        assert rpa.verified_beneficiary_name == "Runner PayAppr"
