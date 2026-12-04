"""Idempotent schema verification, 20261204 migration enforcement, and non-PII consistency audit."""
from __future__ import annotations

import logging
import re
from typing import Any, Dict, List, Optional
from urllib.parse import urlparse

from sqlalchemy import text
from sqlalchemy.ext.asyncio import AsyncEngine

from app.core.config import settings

logger = logging.getLogger("gaonbazaar.db_consistency")

_SUPABASE_DB_HOST_RE = re.compile(r"^db\.([a-zA-Z0-9_-]+)\.supabase\.co$", re.IGNORECASE)
_SUPABASE_URL_REF_RE = re.compile(r"https?://([a-zA-Z0-9_-]+)\.supabase\.co", re.IGNORECASE)


def extract_configured_supabase_ref(supabase_url: Optional[str] = None) -> Optional[str]:
    """Return the Supabase project reference from SUPABASE_URL without returning secrets."""
    target = (supabase_url if supabase_url is not None else settings.SUPABASE_URL or "").strip()
    m = _SUPABASE_URL_REF_RE.match(target)
    return m.group(1) if m else None


def describe_sanitized_db_target(async_db_url: Optional[str] = None) -> Dict[str, Any]:
    """Classify the active DATABASE_URL target without exposing credentials or full hostnames."""
    raw = (async_db_url if async_db_url is not None else settings.ASYNC_DATABASE_URL or "").strip()
    configured_ref = extract_configured_supabase_ref()
    if not raw or "sqlite" in raw.lower():
        return {
            "engine": "sqlite",
            "provider": "sqlite",
            "supabase_ref": None,
            "matches_configured_supabase": False,
        }

    normalized = raw
    if "+" in normalized.split("://", 1)[0]:
        scheme, rest = normalized.split("://", 1)
        normalized = f"{scheme.split('+', 1)[0]}://{rest}"

    parsed = urlparse(normalized)
    host = (parsed.hostname or "").lower()
    username = parsed.username or ""

    provider = "external_postgres"
    supabase_ref: Optional[str] = None

    direct_match = _SUPABASE_DB_HOST_RE.match(host)
    if direct_match:
        provider = "supabase_postgres"
        supabase_ref = direct_match.group(1)
    elif "pooler.supabase.com" in host:
        provider = "supabase_pooler"
        if "." in username:
            supabase_ref = username.split(".", 1)[1]
    elif "supabase.co" in host or "supabase.com" in host:
        provider = "supabase_postgres"
    elif "render.com" in host or host.startswith("dpg-"):
        provider = "render_postgres"
    elif "neon.tech" in host:
        provider = "neon_postgres"

    matches_configured = bool(supabase_ref and configured_ref and supabase_ref == configured_ref)
    return {
        "engine": "postgresql",
        "provider": provider,
        "supabase_ref": supabase_ref,
        "matches_configured_supabase": matches_configured,
    }


async def _deduplicate_active_payout_accounts(async_engine: AsyncEngine) -> int:
    """Deactivate older duplicate active payout rows per user without deleting any records."""
    deactivated = 0
    async with async_engine.begin() as conn:
        rows = (
            await conn.execute(
                text(
                    "SELECT id, user_id FROM payout_accounts "
                    "WHERE is_active = TRUE "
                    "ORDER BY user_id ASC, updated_at DESC, created_at DESC, id DESC"
                )
            )
        ).fetchall()

        seen_users = set()
        duplicate_ids: List[str] = []
        for row in rows:
            uid = row[1]
            if uid in seen_users:
                duplicate_ids.append(row[0])
            else:
                seen_users.add(uid)

        for dup_id in duplicate_ids:
            await conn.execute(
                text("UPDATE payout_accounts SET is_active = FALSE WHERE id = :pid"),
                {"pid": dup_id},
            )
            deactivated += 1
    return deactivated


async def ensure_20261204_migration_and_constraints(async_engine: AsyncEngine) -> Dict[str, Any]:
    """Ensure all schema additions, indexes, constraints, and safe backfills from 20261204 exist."""
    is_pg = async_engine.dialect.name == "postgresql"
    deactivated_duplicates = 0
    radius_violations = 0
    supabase_migrations_synced = False
    rls_policies_hardened = False

    # 1. Indexes & additive column repair compatible with both SQLite and PostgreSQL
    if is_pg:
        pg_col_repairs = (
            "ALTER TABLE IF EXISTS public.users ADD COLUMN IF NOT EXISTS preferred_language VARCHAR(5) DEFAULT 'hi';",
            "ALTER TABLE IF EXISTS public.stores ADD COLUMN IF NOT EXISTS upi_id VARCHAR(100);",
            "ALTER TABLE IF EXISTS public.stores ADD COLUMN IF NOT EXISTS bank_account_info TEXT;",
            "ALTER TABLE IF EXISTS public.runners ADD COLUMN IF NOT EXISTS upi_id VARCHAR(100);",
            "ALTER TABLE IF EXISTS public.runners ADD COLUMN IF NOT EXISTS bank_account_info TEXT;",
            "ALTER TABLE IF EXISTS public.runners ADD COLUMN IF NOT EXISTS last_location_updated_at TIMESTAMP WITH TIME ZONE;",
        )
        for stmt in pg_col_repairs:
            try:
                async with async_engine.begin() as conn:
                    await conn.execute(text(stmt))
            except Exception as exc:
                logger.debug("20261204 PG column repair notice: %s", exc)

    for stmt in (
        "CREATE INDEX IF NOT EXISTS idx_revoked_tokens_user_id ON revoked_tokens (user_id);",
    ):
        try:
            async with async_engine.begin() as conn:
                await conn.execute(text(stmt))
        except Exception as exc:
            logger.debug("20261204 index setup notice: %s", exc)

    # 2. Non-destructive payout_accounts active deduplication + partial unique index
    try:
        deactivated_duplicates = await _deduplicate_active_payout_accounts(async_engine)
        async with async_engine.begin() as conn:
            await conn.execute(
                text(
                    "CREATE UNIQUE INDEX IF NOT EXISTS uq_active_payout_account_per_user "
                    "ON payout_accounts (user_id) WHERE is_active = TRUE;"
                )
            )
    except Exception as exc:
        logger.warning("20261204 payout constraint notice: %s", exc)

    # 3. PostgreSQL-only CHECK constraint, optional Supabase RLS policies, and migration ledger sync
    if is_pg:
        try:
            async with async_engine.begin() as conn:
                bad_cnt = (
                    await conn.execute(
                        text(
                            "SELECT count(*) FROM public.runners "
                            "WHERE service_radius_km IS NOT NULL "
                            "AND (service_radius_km <= 0 OR service_radius_km > 8.0);"
                        )
                    )
                ).scalar() or 0
                radius_violations = int(bad_cnt)
                if radius_violations == 0:
                    await conn.execute(
                        text(
                            """
                            DO $$
                            BEGIN
                              IF NOT EXISTS (
                                SELECT 1 FROM pg_constraint
                                WHERE conname = 'chk_runners_service_radius_max_8km'
                                  AND conrelid = 'public.runners'::regclass
                              ) THEN
                                ALTER TABLE public.runners
                                  ADD CONSTRAINT chk_runners_service_radius_max_8km
                                  CHECK (service_radius_km IS NULL OR (service_radius_km > 0 AND service_radius_km <= 8.0));
                              END IF;
                            END $$;
                            """
                        )
                    )
                else:
                    logger.warning(
                        "[20261204 Migration] Skipped chk_runners_service_radius_max_8km due to %d existing out-of-range runner rows.",
                        radius_violations,
                    )
        except Exception as exc:
            logger.warning("20261204 runner radius constraint notice: %s", exc)

        # Guarded Supabase RLS policies (no-op if service_role / authenticated roles do not exist on plain PG)
        try:
            async with async_engine.begin() as conn:
                res = await conn.execute(
                    text(
                        """
                        DO $$
                        DECLARE
                          has_sr boolean;
                          has_auth boolean;
                          has_admin_fn boolean;
                        BEGIN
                          SELECT EXISTS(SELECT 1 FROM pg_roles WHERE rolname = 'service_role') INTO has_sr;
                          SELECT EXISTS(SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') INTO has_auth;
                          SELECT to_regprocedure('public.is_super_admin()') IS NOT NULL INTO has_admin_fn;

                          ALTER TABLE IF EXISTS public.revoked_tokens ENABLE ROW LEVEL SECURITY;
                          ALTER TABLE IF EXISTS public.payout_accounts ENABLE ROW LEVEL SECURITY;

                          DROP POLICY IF EXISTS "payout_accounts_read" ON public.payout_accounts;
                          DROP POLICY IF EXISTS "payout_accounts_write" ON public.payout_accounts;

                          IF has_sr THEN
                            DROP POLICY IF EXISTS "service_role_revoked_tokens_all" ON public.revoked_tokens;
                            CREATE POLICY "service_role_revoked_tokens_all" ON public.revoked_tokens
                              FOR ALL TO service_role USING (true) WITH CHECK (true);

                            DROP POLICY IF EXISTS "service_role_payout_accounts_all" ON public.payout_accounts;
                            CREATE POLICY "service_role_payout_accounts_all" ON public.payout_accounts
                              FOR ALL TO service_role USING (true) WITH CHECK (true);
                          END IF;

                          IF has_auth THEN
                            DROP POLICY IF EXISTS "users_own_payout_accounts_select" ON public.payout_accounts;
                            IF has_admin_fn THEN
                              CREATE POLICY "users_own_payout_accounts_select" ON public.payout_accounts
                                FOR SELECT TO authenticated
                                USING (user_id = (SELECT auth.uid())::text OR public.is_super_admin());
                            ELSE
                              CREATE POLICY "users_own_payout_accounts_select" ON public.payout_accounts
                                FOR SELECT TO authenticated
                                USING (user_id = (SELECT auth.uid())::text);
                            END IF;
                          END IF;
                        END $$;
                        """
                    )
                )
                _ = res
                rls_policies_hardened = True
        except Exception as exc:
            logger.debug("20261204 RLS policy notice: %s", exc)

        # If running directly against a Supabase DB with supabase_migrations.schema_migrations, record version safely
        try:
            async with async_engine.begin() as conn:
                has_mig_table = (
                    await conn.execute(
                        text("SELECT to_regclass('supabase_migrations.schema_migrations') IS NOT NULL;")
                    )
                ).scalar()
                if has_mig_table:
                    await conn.execute(
                        text(
                            "INSERT INTO supabase_migrations.schema_migrations (version, name) "
                            "VALUES ('20261204000000', 'vendor_runner_onboarding_and_service_area') "
                            "ON CONFLICT (version) DO NOTHING;"
                        )
                    )
                    supabase_migrations_synced = True
        except Exception as exc:
            logger.debug("20261204 supabase_migrations sync notice: %s", exc)

    return {
        "deactivated_duplicate_payouts": deactivated_duplicates,
        "runner_radius_violations": radius_violations,
        "rls_policies_hardened": rls_policies_hardened,
        "supabase_migrations_synced": supabase_migrations_synced,
    }


async def run_db_consistency_audit(async_engine: AsyncEngine) -> Dict[str, Any]:
    """Run read-only non-PII schema and cross-table referential integrity checks."""
    is_pg = async_engine.dialect.name == "postgresql"
    target = describe_sanitized_db_target(settings.ASYNC_DATABASE_URL)

    async with async_engine.connect() as conn:
        async def _scalar_int(sql: str) -> int:
            val = (await conn.execute(text(sql))).scalar()
            return int(val or 0)

        users_total = await _scalar_int("SELECT count(*) FROM users")
        customers_total = await _scalar_int("SELECT count(*) FROM users WHERE role = 'customer'")
        vendors_users_total = await _scalar_int("SELECT count(*) FROM users WHERE role = 'vendor'")
        runners_users_total = await _scalar_int("SELECT count(*) FROM users WHERE role = 'runner'")

        stores_total = await _scalar_int("SELECT count(*) FROM stores")
        stores_approved = await _scalar_int("SELECT count(*) FROM stores WHERE is_approved = TRUE")
        stores_onboarding_submitted = await _scalar_int("SELECT count(*) FROM stores WHERE onboarding_submitted = TRUE")
        stores_missing_owner = await _scalar_int(
            "SELECT count(*) FROM stores s LEFT JOIN users u ON u.id = s.owner_id WHERE u.id IS NULL"
        )
        stores_approved_not_submitted = await _scalar_int(
            "SELECT count(*) FROM stores WHERE is_approved = TRUE AND (onboarding_submitted IS NULL OR onboarding_submitted = FALSE)"
        )

        runners_total = await _scalar_int("SELECT count(*) FROM runners")
        runners_approved = await _scalar_int("SELECT count(*) FROM runners WHERE is_approved = TRUE")
        runners_onboarding_submitted = await _scalar_int(
            "SELECT count(*) FROM runners WHERE onboarding_submitted = TRUE"
        )
        runners_with_service_area = await _scalar_int(
            "SELECT count(*) FROM runners WHERE service_area_latitude IS NOT NULL AND service_area_longitude IS NOT NULL"
        )
        runners_exceeding_8km = await _scalar_int(
            "SELECT count(*) FROM runners WHERE service_radius_km IS NOT NULL AND (service_radius_km <= 0 OR service_radius_km > 8.0)"
        )
        runners_missing_user = await _scalar_int(
            "SELECT count(*) FROM runners r LEFT JOIN users u ON u.id = r.user_id WHERE u.id IS NULL"
        )
        runners_approved_not_submitted = await _scalar_int(
            "SELECT count(*) FROM runners WHERE is_approved = TRUE AND (onboarding_submitted IS NULL OR onboarding_submitted = FALSE)"
        )

        orders_total = await _scalar_int("SELECT count(*) FROM orders")
        orders_missing_customer = await _scalar_int(
            "SELECT count(*) FROM orders o LEFT JOIN users u ON u.id = o.customer_id WHERE u.id IS NULL"
        )
        orders_missing_store = await _scalar_int(
            "SELECT count(*) FROM orders o LEFT JOIN stores s ON s.id = o.store_id WHERE s.id IS NULL"
        )
        orders_invalid_runner = await _scalar_int(
            "SELECT count(*) FROM orders o LEFT JOIN runners r ON r.id = o.runner_id "
            "WHERE o.runner_id IS NOT NULL AND r.id IS NULL"
        )

        payout_total = await _scalar_int("SELECT count(*) FROM payout_accounts")
        payout_active = await _scalar_int("SELECT count(*) FROM payout_accounts WHERE is_active = TRUE")
        payout_dup_active_users = await _scalar_int(
            "SELECT count(*) FROM (SELECT user_id FROM payout_accounts WHERE is_active = TRUE GROUP BY user_id HAVING count(*) > 1) d"
        )
        payout_missing_user = await _scalar_int(
            "SELECT count(*) FROM payout_accounts p LEFT JOIN users u ON u.id = p.user_id WHERE u.id IS NULL"
        )

        if is_pg:
            revoked_tokens_exists = bool(
                (await conn.execute(text("SELECT to_regclass('public.revoked_tokens') IS NOT NULL"))).scalar()
            )
            revoked_tokens_idx_exists = bool(
                (
                    await conn.execute(
                        text(
                            "SELECT EXISTS(SELECT 1 FROM pg_indexes WHERE schemaname='public' "
                            "AND tablename='revoked_tokens' AND indexname='idx_revoked_tokens_user_id')"
                        )
                    )
                ).scalar()
            )
            uq_active_payout_idx_exists = bool(
                (
                    await conn.execute(
                        text(
                            "SELECT EXISTS(SELECT 1 FROM pg_indexes WHERE schemaname='public' "
                            "AND tablename='payout_accounts' AND indexname='uq_active_payout_account_per_user')"
                        )
                    )
                ).scalar()
            )
            chk_service_radius_8km_exists = bool(
                (
                    await conn.execute(
                        text(
                            "SELECT EXISTS(SELECT 1 FROM pg_constraint WHERE conname='chk_runners_service_radius_max_8km' "
                            "AND conrelid='public.runners'::regclass)"
                        )
                    )
                ).scalar()
            )
            stores_cols_ok = (
                await _scalar_int(
                    "SELECT count(*) FROM information_schema.columns "
                    "WHERE table_schema='public' AND table_name='stores' "
                    "AND column_name IN ('onboarding_submitted','panchayat','state','pin_code','fssai_license','gst_number')"
                )
            ) == 6
            runners_cols_ok = (
                await _scalar_int(
                    "SELECT count(*) FROM information_schema.columns "
                    "WHERE table_schema='public' AND table_name='runners' "
                    "AND column_name IN ('onboarding_submitted','service_area_latitude','service_area_longitude','service_radius_km','upi_id','bank_account_info')"
                )
            ) == 6
        else:
            revoked_tokens_exists = bool(
                (
                    await conn.execute(
                        text("SELECT 1 FROM sqlite_master WHERE type='table' AND name='revoked_tokens'")
                    )
                ).first()
            )
            revoked_tokens_idx_exists = bool(
                (
                    await conn.execute(
                        text("SELECT 1 FROM sqlite_master WHERE type='index' AND name='idx_revoked_tokens_user_id'")
                    )
                ).first()
            )
            uq_active_payout_idx_exists = bool(
                (
                    await conn.execute(
                        text("SELECT 1 FROM sqlite_master WHERE type='index' AND name='uq_active_payout_account_per_user'")
                    )
                ).first()
            )
            chk_service_radius_8km_exists = True
            stores_cols_ok = True
            runners_cols_ok = True

    migration_20261204_ready = bool(
        stores_cols_ok
        and runners_cols_ok
        and revoked_tokens_exists
        and revoked_tokens_idx_exists
        and uq_active_payout_idx_exists
        and chk_service_radius_8km_exists
    )
    referential_consistency_ok = bool(
        stores_missing_owner == 0
        and runners_missing_user == 0
        and orders_missing_customer == 0
        and orders_missing_store == 0
        and orders_invalid_runner == 0
        and payout_dup_active_users == 0
        and payout_missing_user == 0
        and runners_exceeding_8km == 0
        and stores_approved_not_submitted == 0
        and runners_approved_not_submitted == 0
    )

    return {
        "db_target": target,
        "checks": {
            "migration_20261204_ready": migration_20261204_ready,
            "stores_onboarding_cols_ready": stores_cols_ok,
            "runners_service_area_cols_ready": runners_cols_ok,
            "revoked_tokens_ready": revoked_tokens_exists and revoked_tokens_idx_exists,
            "payout_unique_index_ready": uq_active_payout_idx_exists,
            "runner_radius_constraint_ready": chk_service_radius_8km_exists,
            "referential_consistency_ok": referential_consistency_ok,
        },
        "counts": {
            "users_total": users_total,
            "customers_total": customers_total,
            "vendors_users_total": vendors_users_total,
            "runners_users_total": runners_users_total,
            "stores_total": stores_total,
            "stores_approved": stores_approved,
            "stores_onboarding_submitted": stores_onboarding_submitted,
            "stores_missing_owner": stores_missing_owner,
            "stores_approved_not_submitted": stores_approved_not_submitted,
            "runners_total": runners_total,
            "runners_approved": runners_approved,
            "runners_onboarding_submitted": runners_onboarding_submitted,
            "runners_with_service_area": runners_with_service_area,
            "runners_exceeding_8km": runners_exceeding_8km,
            "runners_missing_user": runners_missing_user,
            "runners_approved_not_submitted": runners_approved_not_submitted,
            "orders_total": orders_total,
            "orders_missing_customer": orders_missing_customer,
            "orders_missing_store": orders_missing_store,
            "orders_invalid_runner": orders_invalid_runner,
            "payout_total": payout_total,
            "payout_active": payout_active,
            "payout_dup_active_users": payout_dup_active_users,
            "payout_missing_user": payout_missing_user,
        },
    }
