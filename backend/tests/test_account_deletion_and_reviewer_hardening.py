import pytest
import secrets
from httpx import AsyncClient, ASGITransport
from sqlalchemy.future import select
from app.main import app
from app.core.security import create_access_token
from app.db.session import AsyncSessionLocal
from app.models.base import Address, AuditLog, Order, PayoutAccount, PrivacyGrievance, Runner, Store, User


@pytest.mark.asyncio
async def test_public_deletion_request_validation_and_persistence():
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as ac:
        # Invalid phone
        resp = await ac.post("/api/v1/auth/public-deletion-request", json={
            "phone": "123",
            "role": "customer",
            "confirm": True
        })
        assert resp.status_code == 400

        # Unconfirmed request rejected
        resp_unconf = await ac.post("/api/v1/auth/public-deletion-request", json={
            "phone": "9800000010",
            "role": "customer",
            "confirm": False
        })
        assert resp_unconf.status_code == 400

        # Valid request for unknown phone persists AuditLog ticket cleanly
        unknown_phone = f"90{secrets.randbelow(90000000) + 10000000}"
        resp2 = await ac.post("/api/v1/auth/public-deletion-request", json={
            "phone": unknown_phone,
            "role": "customer",
            "reason": "Moving out of pilot village",
            "confirm": True
        })
        assert resp2.status_code == 200
        data = resp2.json()
        assert data["status"] == "SUCCESS"
        assert "DEL-" in data["ticket_id"]
        assert f"+91 {unknown_phone[:2]}******{unknown_phone[-2:]}" in data["phone_masked"]

        async with AsyncSessionLocal() as db:
            log_row = (
                await db.execute(
                    select(AuditLog).where(
                        AuditLog.action == "PUBLIC_DELETION_REQUEST",
                        AuditLog.target_id == data["ticket_id"],
                    )
                )
            ).scalars().first()
            assert log_row is not None
            assert data["ticket_id"] in (log_row.details or "")

        # Matched existing user also creates durable PrivacyGrievance row
        existing_phone = f"91{secrets.randbelow(90000000) + 10000000}"
        existing_uid = f"usr_pubdel_{secrets.token_hex(4)}"
        async with AsyncSessionLocal() as db:
            db.add(User(id=existing_uid, phone=existing_phone, name="Del User", role="customer", is_active=True))
            await db.commit()

        resp3 = await ac.post("/api/v1/auth/public-deletion-request", json={
            "phone": existing_phone,
            "role": "customer",
            "reason": "No longer using service",
            "confirm": True
        })
        assert resp3.status_code == 200
        d3 = resp3.json()
        assert d3["account_matched"] is True

        async with AsyncSessionLocal() as db:
            grv = (
                await db.execute(
                    select(PrivacyGrievance).where(PrivacyGrievance.reference_number == d3["ticket_id"])
                )
            ).scalars().first()
            assert grv is not None
            assert grv.user_id == existing_uid
            assert grv.category == "ACCOUNT_DEACTIVATION"


@pytest.mark.asyncio
async def test_admin_deletion_blocked():
    transport = ASGITransport(app=app)
    token = create_access_token(data={"sub": "admin_uuid_test", "role": "admin"})
    async with AsyncClient(transport=transport, base_url="http://test") as ac:
        resp_pub = await ac.post("/api/v1/auth/public-deletion-request", json={
            "phone": "9800000099",
            "role": "admin",
            "confirm": True
        })
        assert resp_pub.status_code == 403


@pytest.mark.asyncio
async def test_vendor_account_deletion_purges_pii_kyc_store_and_payout():
    vendor_uid = f"usr_vnddel_{secrets.token_hex(4)}"
    vendor_phone = f"92{secrets.randbelow(90000000) + 10000000}"
    store_id = f"str_del_{secrets.token_hex(4)}"
    payout_id = f"pay_del_{secrets.token_hex(4)}"

    async with AsyncSessionLocal() as db:
        db.add(User(
            id=vendor_uid,
            phone=vendor_phone,
            name="Ramesh Kirana Owner",
            email="ramesh@example.com",
            role="vendor",
            kyc_status="manual_review_pending",
            aadhaar_number="XXXX-XXXX-4321",
            aadhaar_data={"manual_documents": {"aadhaar_front_data_url": "data:image/jpeg;base64,/9j/"}},
            pan_number="ABCDE1234F",
            pan_name="RAMESH KUMAR",
            payout_account_verified=True,
            is_active=True,
        ))
        db.add(Store(
            id=store_id,
            owner_id=vendor_uid,
            shop_name="Ramesh General Store",
            owner_name="Ramesh Kumar",
            category="Grocery",
            latitude=26.22,
            longitude=85.35,
            village="Minapur",
            upi_id="ramesh@upi",
            bank_account_info="SBIN0001234 / XXXX5678",
            gst_number="10ABCDE1234F1Z5",
            is_online=True,
            is_approved=True,
        ))
        db.add(PayoutAccount(
            id=payout_id,
            user_id=vendor_uid,
            role="vendor",
            shop_name="Ramesh General Store",
            account_holder_name="Ramesh Kumar",
            payout_method="bank",
            account_number="123456789012",
            ifsc_code="SBIN0001234",
            bank_name="State Bank of India",
            upi_id="ramesh@upi",
            verification_status="VERIFIED",
            is_active=True,
        ))
        await db.commit()

    token = create_access_token(data={"sub": vendor_uid, "role": "vendor"})
    headers = {"Authorization": f"Bearer {token}"}
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.post("/api/v1/auth/delete-account", headers=headers)
        assert res.status_code == 200, res.text
        assert res.json()["status"] == "SUCCESS"

        # Revoked token can no longer call authenticated endpoints
        res_me = await ac.get("/api/v1/auth/me", headers=headers)
        assert res_me.status_code == 401

    async with AsyncSessionLocal() as db:
        u = (await db.execute(select(User).where(User.id == vendor_uid))).scalars().first()
        s = (await db.execute(select(Store).where(Store.id == store_id))).scalars().first()
        p = (await db.execute(select(PayoutAccount).where(PayoutAccount.id == payout_id))).scalars().first()
        assert u is not None and not u.is_active
        assert u.name == "Deleted User"
        assert u.phone.startswith("del_")
        assert u.email is None
        assert u.aadhaar_number is None and u.aadhaar_data is None and u.pan_number is None
        assert s is not None and not s.is_online and not s.is_approved
        assert s.owner_name == "Deleted Vendor" and s.upi_id is None and s.gst_number is None
        assert p is not None and not p.is_active
        assert p.account_number is None and p.ifsc_code is None and p.upi_id is None and p.verification_status == "DELETED"


@pytest.mark.asyncio
async def test_runner_account_deletion_purges_vehicle_location_and_payout():
    runner_uid = f"usr_rndel_{secrets.token_hex(4)}"
    runner_phone = f"96{secrets.randbelow(90000000) + 10000000}"
    runner_id = f"run_del_{secrets.token_hex(4)}"

    async with AsyncSessionLocal() as db:
        db.add(User(
            id=runner_uid,
            phone=runner_phone,
            name="Suresh Rider",
            role="runner",
            kyc_status="aadhaar_qr_verified",
            aadhaar_number="XXXX-XXXX-8888",
            is_active=True,
        ))
        db.add(Runner(
            id=runner_id,
            user_id=runner_uid,
            full_name="Suresh Rider",
            vehicle_type="Motorcycle",
            vehicle_number="BR06AB1234",
            driving_licence_no="BR0620200012345",
            current_latitude=26.225,
            current_longitude=85.351,
            upi_id="suresh@oksbi",
            is_online=True,
            is_approved=True,
        ))
        await db.commit()

    token = create_access_token(data={"sub": runner_uid, "role": "runner"})
    headers = {"Authorization": f"Bearer {token}"}
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        res = await ac.post("/api/v1/auth/delete-account", headers=headers)
        assert res.status_code == 200, res.text

    async with AsyncSessionLocal() as db:
        r = (await db.execute(select(Runner).where(Runner.id == runner_id))).scalars().first()
        assert r is not None and not r.is_online and not r.is_approved
        assert r.full_name == "Deleted Partner"
        assert r.vehicle_number is None and r.driving_licence_no is None and r.upi_id is None
        assert r.current_latitude is None and r.current_longitude is None

