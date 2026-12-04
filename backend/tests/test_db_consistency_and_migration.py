"""Tests for idempotent 20261204 DB migration, sanitized DB target reporting, and consistency audit."""
from __future__ import annotations

from datetime import datetime, timedelta, timezone
from unittest.mock import AsyncMock, patch

import pytest
from httpx import ASGITransport, AsyncClient
from sqlalchemy import text
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import create_async_engine

from app.api.v1.kyc import update_supabase_user
from app.core.config import settings
from app.core.security import create_access_token
from app.db.session import AsyncSessionLocal
from app.main import app
from app.models.base import Base, PayoutAccount, Store, User
from app.services.db_consistency_service import (
    describe_sanitized_db_target,
    ensure_20261204_migration_and_constraints,
    run_db_consistency_audit,
)


def test_describe_sanitized_db_target_redacts_secrets_and_identifies_mismatch():
    sqlite_info = describe_sanitized_db_target("sqlite+aiosqlite:///./gaonbazaar.db")
    assert sqlite_info["engine"] == "sqlite"
    assert sqlite_info["matches_configured_supabase"] is False

    matching_pg = describe_sanitized_db_target(
        "postgresql+asyncpg://postgres.vxewgvrjhjpntfvsmuez:SuperSecretPass!@aws-0-ap-south-1.pooler.supabase.com:5432/postgres"
    )
    assert matching_pg["engine"] == "postgresql"
    assert matching_pg["provider"] == "supabase_pooler"
    assert matching_pg["supabase_ref"] == "vxewgvrjhjpntfvsmuez"
    assert matching_pg["matches_configured_supabase"] is True
    assert "SuperSecretPass" not in str(matching_pg)

    mismatched_pg = describe_sanitized_db_target(
        "postgresql+asyncpg://postgres.differentref123:AnotherSecret@aws-0-ap-south-1.pooler.supabase.com:5432/postgres"
    )
    assert mismatched_pg["provider"] == "supabase_pooler"
    assert mismatched_pg["supabase_ref"] == "differentref123"
    assert mismatched_pg["matches_configured_supabase"] is False
    assert "AnotherSecret" not in str(mismatched_pg)

    render_pg = describe_sanitized_db_target(
        "postgresql+asyncpg://gbuser:SecretRenderPass@dpg-xyz12345.virginia-postgres.render.com:5432/gaonbazaar"
    )
    assert render_pg["provider"] == "render_postgres"
    assert render_pg["supabase_ref"] is None
    assert render_pg["matches_configured_supabase"] is False
    assert "SecretRenderPass" not in str(render_pg)


@pytest.mark.asyncio
async def test_ensure_20261204_deduplicates_without_deleting_and_enforces_unique_active_index(tmp_path):
    db_file = tmp_path / "consistency_test.db"
    engine = create_async_engine(f"sqlite+aiosqlite:///{db_file.as_posix()}")
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)

    now = datetime.now(timezone.utc)
    async with engine.begin() as conn:
        await conn.execute(
            text(
                "INSERT INTO users (id, phone, name, role, is_active, created_at, updated_at) "
                "VALUES ('u_p1', '9800001111', 'Vendor One', 'vendor', 1, :t, :t)"
            ),
            {"t": now},
        )
        await conn.execute(
            text(
                "INSERT INTO stores (id, owner_id, shop_name, owner_name, category, latitude, longitude, village, is_approved, onboarding_submitted, created_at) "
                "VALUES ('s_p1', 'u_p1', 'Test Shop', 'Vendor One', 'Kirana', 26.22, 85.35, 'Chaturshi', 1, 1, :t)"
            ),
            {"t": now},
        )
        # Insert 2 active duplicate payout rows to simulate pre-migration state
        await conn.execute(
            text(
                "INSERT INTO payout_accounts (id, user_id, role, account_holder_name, payout_method, upi_id, is_active, created_at, updated_at) "
                "VALUES ('pa_old', 'u_p1', 'vendor', 'Vendor One', 'upi', 'old@okicici', 1, :t_old, :t_old)"
            ),
            {"t_old": now - timedelta(hours=2)},
        )
        await conn.execute(
            text(
                "INSERT INTO payout_accounts (id, user_id, role, account_holder_name, payout_method, upi_id, is_active, created_at, updated_at) "
                "VALUES ('pa_new', 'u_p1', 'vendor', 'Vendor One', 'upi', 'new@okicici', 1, :t_new, :t_new)"
            ),
            {"t_new": now},
        )

    mig_res = await ensure_20261204_migration_and_constraints(engine)
    assert mig_res["deactivated_duplicate_payouts"] == 1

    audit = await run_db_consistency_audit(engine)
    assert audit["checks"]["migration_20261204_ready"] is True
    assert audit["checks"]["payout_unique_index_ready"] is True
    assert audit["checks"]["revoked_tokens_ready"] is True
    assert audit["checks"]["referential_consistency_ok"] is True
    # Zero rows deleted: both rows remain, only latest is active
    assert audit["counts"]["payout_total"] == 2
    assert audit["counts"]["payout_active"] == 1
    assert audit["counts"]["payout_dup_active_users"] == 0

    async with engine.begin() as conn:
        active_id = (
            await conn.execute(text("SELECT id FROM payout_accounts WHERE user_id = 'u_p1' AND is_active = 1"))
        ).scalar()
        assert active_id == "pa_new"

        with pytest.raises(IntegrityError):
            await conn.execute(
                text(
                    "INSERT INTO payout_accounts (id, user_id, role, account_holder_name, payout_method, upi_id, is_active, created_at, updated_at) "
                    "VALUES ('pa_illegal', 'u_p1', 'vendor', 'Vendor One', 'upi', 'illegal@okicici', 1, :t, :t)"
                ),
                {"t": now},
            )

    await engine.dispose()


@pytest.mark.asyncio
async def test_health_db_exposes_sanitized_migration_and_consistency_flags():
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        res = await client.get("/health/db")
        assert res.status_code == 200
        body = res.json()
        assert body["status"] == "connected"
        assert "db_target" in body
        assert "migration_20261204_verified" in body
        assert "referential_consistency_ok" in body
        assert "checks" in body
        # Ensure zero PII counts or raw database credentials leak publicly
        assert "counts" not in body
        assert "password" not in str(body).lower()


@pytest.mark.asyncio
async def test_isolated_test_harness_skips_live_supabase_rest_sync():
    with patch("app.api.v1.kyc.httpx.AsyncClient") as mock_client:
        res = await update_supabase_user("test_user_x", {"kyc_status": "aadhaar_verified"})
        assert res is False
        mock_client.assert_not_called()

    uid = "test_vendor_supabase_skip"
    async with AsyncSessionLocal() as db:
        u = (await db.execute(User.__table__.select().where(User.id == uid))).first()
        if not u:
            db.add(User(id=uid, phone="9876501234", name="Test Skip Vendor", role="vendor", is_active=True))
            db.add(
                Store(
                    id="str_skip_supabase",
                    owner_id=uid,
                    shop_name="Skip Test Store",
                    owner_name="Test Skip Vendor",
                    category="Kirana",
                    latitude=26.22,
                    longitude=85.35,
                    village="Chaturshi",
                    onboarding_submitted=True,
                )
            )
            await db.commit()

    token = create_access_token({"sub": uid, "role": "vendor"})
    with patch("app.api.v1.payments.httpx.AsyncClient") as mock_http:
        mock_inst = AsyncMock()
        mock_http.return_value.__aenter__.return_value = mock_inst
        mock_inst.get = AsyncMock(side_effect=Exception("skip ifsc"))
        mock_inst.post = AsyncMock()
        mock_inst.patch = AsyncMock()
        async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
            resp = await client.post(
                "/api/v1/payments/payout-setup",
                headers={"Authorization": f"Bearer {token}"},
                json={
                    "payout_method": "upi",
                    "account_holder_name": "Test Skip Vendor",
                    "upi_id": "testskip@okaxis",
                    "confirm_upi_id": "testskip@okaxis",
                },
            )
            assert resp.status_code == 200
            # Only non-Supabase lookups (if any) allowed; never POST/PATCH to production SUPABASE_URL
            for call in mock_inst.post.call_args_list + mock_inst.patch.call_args_list:
                assert settings.SUPABASE_URL not in str(call)
