import os
import secrets
from httpx import ASGITransport, AsyncClient
import pytest
from sqlalchemy import delete
from sqlalchemy.future import select

from app.api.v1.auth import OTP_STORAGE
from app.db.session import AsyncSessionLocal
from app.main import _preprovision_play_reviewer_on_startup, app
from app.models.base import (
    Address,
    Order,
    OrderItem,
    OrderTimeline,
    OtpChallenge,
    PayoutAccount,
    Runner,
    Store,
    StoreProduct,
    User,
)
from app.services import play_reviewer as pr


async def _cleanup_reviewer_and_test_records(*extra_phones: str) -> None:
    OTP_STORAGE.clear()
    async with AsyncSessionLocal() as db:
        for ph in extra_phones:
            if not ph:
                continue
            await db.execute(delete(OtpChallenge).where(OtpChallenge.phone == ph))
            users = (await db.execute(select(User).where(User.phone == ph))).scalars().all()
            for u in users:
                if not str(u.id).startswith(pr.REVIEWER_USER_PREFIX):
                    await db.execute(delete(Address).where(Address.user_id == u.id))
                    await db.execute(delete(User).where(User.id == u.id))

        rev_orders = (
            await db.execute(select(Order.id).where(Order.id.like(f"{pr.REVIEWER_ORDER_PREFIX}%")))
        ).scalars().all()
        if rev_orders:
            await db.execute(delete(OrderTimeline).where(OrderTimeline.order_id.in_(rev_orders)))
            await db.execute(delete(OrderItem).where(OrderItem.order_id.in_(rev_orders)))
            await db.execute(delete(Order).where(Order.id.in_(rev_orders)))
        await db.execute(delete(StoreProduct).where(StoreProduct.store_id == pr.REVIEWER_STORE_ID))
        await db.execute(delete(PayoutAccount).where(PayoutAccount.user_id.like(f"{pr.REVIEWER_USER_PREFIX}%")))
        await db.execute(delete(Address).where(Address.user_id.like(f"{pr.REVIEWER_USER_PREFIX}%")))
        await db.execute(delete(Runner).where(Runner.id == pr.REVIEWER_RUNNER_ID))
        await db.execute(delete(Store).where(Store.id == pr.REVIEWER_STORE_ID))
        await db.execute(delete(User).where(User.id.like(f"{pr.REVIEWER_USER_PREFIX}%")))
        await db.commit()


def _rand_phone() -> str:
    return f"9{secrets.randbelow(9) + 1}{secrets.randbelow(90000000) + 10000000}"


@pytest.mark.asyncio
async def test_startup_preprovisioning_and_fast_reviewer_login_across_all_roles(monkeypatch):
    p_cust = _rand_phone()
    p_vnd = _rand_phone()
    p_run = _rand_phone()
    await _cleanup_reviewer_and_test_records(p_cust, p_vnd, p_run)

    monkeypatch.setenv("PLAY_STORE_REVIEW_ENABLED", "true")
    monkeypatch.setenv("PLAY_REVIEW_CUSTOMER_PHONE", p_cust)
    monkeypatch.setenv("PLAY_REVIEW_CUSTOMER_CODE", "135791")
    monkeypatch.setenv("PLAY_REVIEW_VENDOR_PHONE", p_vnd)
    monkeypatch.setenv("PLAY_REVIEW_VENDOR_CODE", "246802")
    monkeypatch.setenv("PLAY_REVIEW_RUNNER_PHONE", p_run)
    monkeypatch.setenv("PLAY_REVIEW_RUNNER_CODE", "369258")

    await _preprovision_play_reviewer_on_startup()

    async with AsyncSessionLocal() as db:
        for role, expected_uid in (
            ("customer", pr.REVIEWER_CUSTOMER_USER_ID),
            ("vendor", pr.REVIEWER_VENDOR_USER_ID),
            ("runner", pr.REVIEWER_RUNNER_USER_ID),
        ):
            u = (await db.execute(select(User).where(User.id == expected_uid))).scalars().first()
            assert u is not None and u.role == role
        store = (await db.execute(select(Store).where(Store.id == pr.REVIEWER_STORE_ID))).scalars().first()
        assert store is not None and store.is_approved is True
        runner = (await db.execute(select(Runner).where(Runner.id == pr.REVIEWER_RUNNER_ID))).scalars().first()
        assert runner is not None and runner.is_approved is True

    # Verify login fast-path skips catalog scanning and heavy sandbox re-seeding
    async def _fail_if_called(*args, **kwargs):
        raise AssertionError("Pre-provisioned login must not invoke catalog/full sandbox reseeding")

    monkeypatch.setattr(pr, "ensure_categories_and_catalog_seeded", _fail_if_called)
    monkeypatch.setattr(pr, "ensure_play_reviewer_sandbox_seeded", _fail_if_called)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        for role, phone, code in (
            ("customer", p_cust, "135791"),
            ("vendor", p_vnd, "246802"),
            ("runner", p_run, "369258"),
        ):
            send_res = await client.post("/api/v1/auth/otp/send", json={"phone": phone, "role": role})
            assert send_res.status_code == 200, send_res.text
            session_id = send_res.json()["session_id"]

            verify_res = await client.post(
                "/api/v1/auth/otp/verify",
                json={"phone": phone, "otp": code, "session_id": session_id, "role": role},
            )
            assert verify_res.status_code == 200, verify_res.text
            body = verify_res.json()
            assert body["access_token"]
            assert body["refresh_token"]
            assert body["user"]["role"] == role
            assert body["user"]["phone"] == phone

            me_res = await client.get(
                "/api/v1/auth/me",
                headers={"Authorization": f"Bearer {body['access_token']}"},
            )
            assert me_res.status_code == 200
            assert me_res.json()["role"] == role

            refresh_res = await client.post(
                "/api/v1/auth/refresh",
                json={"refresh_token": body["refresh_token"]},
            )
            assert refresh_res.status_code == 200
            assert refresh_res.json()["access_token"]

            # Replay with the already-consumed challenge must still be blocked
            replay_res = await client.post(
                "/api/v1/auth/otp/verify",
                json={"phone": phone, "otp": code, "session_id": session_id, "role": role},
            )
            assert replay_res.status_code == 400

    await _cleanup_reviewer_and_test_records(p_cust, p_vnd, p_run)


@pytest.mark.asyncio
async def test_post_otp_failure_rolls_back_and_retry_with_same_challenge_succeeds(monkeypatch):
    phone = _rand_phone()
    await _cleanup_reviewer_and_test_records(phone)

    monkeypatch.setenv("PLAY_STORE_REVIEW_ENABLED", "true")
    monkeypatch.setenv("PLAY_REVIEW_SHARED_PHONE", phone)
    monkeypatch.setenv("PLAY_REVIEW_SHARED_CODE", "842691")

    await _preprovision_play_reviewer_on_startup()

    async with AsyncClient(
        transport=ASGITransport(app=app, raise_app_exceptions=False),
        base_url="http://test",
    ) as client:
        send_res = await client.post("/api/v1/auth/otp/send", json={"phone": phone, "role": "vendor"})
        assert send_res.status_code == 200
        session_id = send_res.json()["session_id"]

        # Simulate transient post-OTP error (e.g. DB timeout/500 before token issuance)
        from app.api.v1 import auth as auth_mod

        original_resolver = auth_mod.get_preprovisioned_reviewer_user_for_login

        async def _boom(*args, **kwargs):
            raise RuntimeError("Simulated transient post-OTP failure")

        monkeypatch.setattr(auth_mod, "get_preprovisioned_reviewer_user_for_login", _boom)

        fail_res = await client.post(
            "/api/v1/auth/otp/verify",
            json={"phone": phone, "otp": "842691", "session_id": session_id, "role": "vendor"},
        )
        assert fail_res.status_code == 500

        async with AsyncSessionLocal() as db:
            chal = (
                await db.execute(select(OtpChallenge).where(OtpChallenge.session_id == session_id))
            ).scalars().first()
            assert chal is not None
            assert chal.is_used is False
            assert chal.used is False
            assert chal.verified is False
            assert (chal.attempts or 0) == 0

        # Recover and retry the exact same OTP challenge: must succeed now
        monkeypatch.setattr(auth_mod, "get_preprovisioned_reviewer_user_for_login", original_resolver)
        ok_res = await client.post(
            "/api/v1/auth/otp/verify",
            json={"phone": phone, "otp": "842691", "session_id": session_id, "role": "vendor"},
        )
        assert ok_res.status_code == 200, ok_res.text
        assert ok_res.json()["access_token"]
        assert ok_res.json()["refresh_token"]
        assert ok_res.json()["user"]["role"] == "vendor"

        async with AsyncSessionLocal() as db:
            chal_after = (
                await db.execute(select(OtpChallenge).where(OtpChallenge.session_id == session_id))
            ).scalars().first()
            assert chal_after is not None
            assert chal_after.is_used is True
            assert chal_after.used is True
            assert chal_after.verified is True
            assert chal_after.attempts == 1

        # Subsequent replay is blocked once committed
        replay_res = await client.post(
            "/api/v1/auth/otp/verify",
            json={"phone": phone, "otp": "842691", "session_id": session_id, "role": "vendor"},
        )
        assert replay_res.status_code == 400

    await _cleanup_reviewer_and_test_records(phone)


@pytest.mark.asyncio
async def test_unrelated_role_collision_does_not_block_other_reviewer_roles(monkeypatch):
    p_cust = _rand_phone()
    p_vnd_colliding = _rand_phone()
    p_run = _rand_phone()
    await _cleanup_reviewer_and_test_records(p_cust, p_vnd_colliding, p_run)

    real_vendor_uid = f"usr_real_coll_{secrets.token_hex(4)}"
    async with AsyncSessionLocal() as db:
        db.add(
            User(
                id=real_vendor_uid,
                phone=p_vnd_colliding,
                name="Real Shop Owner",
                role="vendor",
                preferred_language="hi",
                is_active=True,
            )
        )
        await db.commit()

    monkeypatch.setenv("PLAY_STORE_REVIEW_ENABLED", "true")
    monkeypatch.setenv("PLAY_REVIEW_CUSTOMER_PHONE", p_cust)
    monkeypatch.setenv("PLAY_REVIEW_CUSTOMER_CODE", "112233")
    monkeypatch.setenv("PLAY_REVIEW_VENDOR_PHONE", p_vnd_colliding)
    monkeypatch.setenv("PLAY_REVIEW_VENDOR_CODE", "445566")
    monkeypatch.setenv("PLAY_REVIEW_RUNNER_PHONE", p_run)
    monkeypatch.setenv("PLAY_REVIEW_RUNNER_CODE", "778899")

    async with AsyncSessionLocal() as db:
        diag = await pr.preprovision_play_reviewer_sandbox(db)
        assert diag["seeded"] is True
        assert diag["roles"]["vendor"]["status"] == "collision"
        assert diag["roles"]["customer"]["status"] == "ready"
        assert diag["roles"]["runner"]["status"] == "ready"

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        for role, phone, code in (
            ("customer", p_cust, "112233"),
            ("runner", p_run, "778899"),
        ):
            s = await client.post("/api/v1/auth/otp/send", json={"phone": phone, "role": role})
            assert s.status_code == 200
            v = await client.post(
                "/api/v1/auth/otp/verify",
                json={"phone": phone, "otp": code, "session_id": s.json()["session_id"], "role": role},
            )
            assert v.status_code == 200, v.text
            assert v.json()["access_token"]

        # The colliding role stays protected with 409 and does NOT burn its OTP challenge
        sv = await client.post("/api/v1/auth/otp/send", json={"phone": p_vnd_colliding, "role": "vendor"})
        assert sv.status_code == 200
        v_sid = sv.json()["session_id"]
        vv = await client.post(
            "/api/v1/auth/otp/verify",
            json={"phone": p_vnd_colliding, "otp": "445566", "session_id": v_sid, "role": "vendor"},
        )
        assert vv.status_code == 409

        async with AsyncSessionLocal() as db:
            chal_v = (
                await db.execute(select(OtpChallenge).where(OtpChallenge.session_id == v_sid))
            ).scalars().first()
            assert chal_v is not None and chal_v.is_used is False and chal_v.verified is False

    await _cleanup_reviewer_and_test_records(p_cust, p_vnd_colliding, p_run)


@pytest.mark.asyncio
async def test_normal_sms_otp_single_transaction_and_replay_protection(monkeypatch):
    normal_phone = _rand_phone()
    await _cleanup_reviewer_and_test_records(normal_phone)
    monkeypatch.setenv("PLAY_STORE_REVIEW_ENABLED", "false")

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        s = await client.post("/api/v1/auth/otp/send", json={"phone": normal_phone, "role": "customer"})
        assert s.status_code == 200
        body = s.json()
        sid = body["session_id"]
        otp = OTP_STORAGE[normal_phone]["otp"]

        v = await client.post(
            "/api/v1/auth/otp/verify",
            json={"phone": normal_phone, "otp": otp, "session_id": sid, "role": "customer"},
        )
        assert v.status_code == 200, v.text
        toks = v.json()
        assert toks["access_token"] and toks["refresh_token"]
        assert toks["user"]["phone"] == normal_phone

        replay = await client.post(
            "/api/v1/auth/otp/verify",
            json={"phone": normal_phone, "otp": otp, "session_id": sid, "role": "customer"},
        )
        assert replay.status_code == 400

    await _cleanup_reviewer_and_test_records(normal_phone)
