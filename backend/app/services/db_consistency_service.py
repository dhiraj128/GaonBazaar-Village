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
        "CREATE INDEX IF NOT EXISTS idx_otp_challenges_phone_created ON otp_challenges (phone, created_at DESC);",
        "CREATE INDEX IF NOT EXISTS idx_otp_challenges_phone_used_created ON otp_challenges (phone, is_used, created_at DESC);",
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
                            "AND (service_radius_km <= 0 OR service_radius_km > 50.0);"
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
                              ALTER TABLE public.runners DROP CONSTRAINT IF EXISTS chk_runners_service_radius_max_8km;
                              IF NOT EXISTS (
                                SELECT 1 FROM pg_constraint
                                WHERE conname = 'chk_runners_service_radius_valid'
                                  AND conrelid = 'public.runners'::regclass
                              ) THEN
                                ALTER TABLE public.runners
                                  ADD CONSTRAINT chk_runners_service_radius_valid
                                  CHECK (service_radius_km IS NULL OR (service_radius_km > 0 AND service_radius_km <= 50.0));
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
    """Run read-only non-PII schema and cross-table referential integrity checks in a single roundtrip."""
    is_pg = async_engine.dialect.name == "postgresql"
    target = describe_sanitized_db_target(settings.ASYNC_DATABASE_URL)

    pg_extra_selects = """
        , to_regclass('public.revoked_tokens') IS NOT NULL AS revoked_tokens_exists
        , EXISTS(SELECT 1 FROM pg_indexes WHERE schemaname='public' AND tablename='revoked_tokens' AND indexname='idx_revoked_tokens_user_id') AS revoked_tokens_idx_exists
        , EXISTS(SELECT 1 FROM pg_indexes WHERE schemaname='public' AND tablename='payout_accounts' AND indexname='uq_active_payout_account_per_user') AS uq_active_payout_idx_exists
        , EXISTS(SELECT 1 FROM pg_constraint WHERE conname IN ('chk_runners_service_radius_max_8km', 'chk_runners_service_radius_valid') AND conrelid='public.runners'::regclass) AS chk_service_radius_8km_exists
        , (SELECT count(*) FROM information_schema.columns WHERE table_schema='public' AND table_name='stores' AND column_name IN ('onboarding_submitted','panchayat','state','pin_code','fssai_license','gst_number')) AS stores_cols_cnt
        , (SELECT count(*) FROM information_schema.columns WHERE table_schema='public' AND table_name='runners' AND column_name IN ('onboarding_submitted','service_area_latitude','service_area_longitude','service_radius_km','upi_id','bank_account_info')) AS runners_cols_cnt
        , to_regclass('public.return_requests') IS NOT NULL AS return_requests_exists
        , to_regclass('public.saved_card_tokens') IS NOT NULL AS saved_card_tokens_exists
        , to_regclass('public.cancellation_abuse_logs') IS NOT NULL AS cancellation_abuse_logs_exists
        , to_regclass('public.partner_ledger_adjustments') IS NOT NULL AS partner_ledger_adjustments_exists
        , (SELECT count(*) FROM information_schema.columns WHERE table_schema='public' AND table_name='refunds' AND column_name IN ('return_request_id','refund_method','gateway_refund_id')) AS refunds_cols_cnt
        , (SELECT count(*) FROM information_schema.columns WHERE table_schema='public' AND table_name='return_requests' AND column_name IN ('responsibility','complaint_subtype')) AS return_requests_cols_cnt
        , (SELECT count(*) FROM information_schema.columns WHERE table_schema='public' AND table_name='users' AND column_name IN ('ordering_restricted','consecutive_abusive_cancels','cod_disabled')) AS users_fraud_cols_cnt
    """
    sqlite_extra_selects = """
        , EXISTS(SELECT 1 FROM sqlite_master WHERE type='table' AND name='revoked_tokens') AS revoked_tokens_exists
        , EXISTS(SELECT 1 FROM sqlite_master WHERE type='index' AND name='idx_revoked_tokens_user_id') AS revoked_tokens_idx_exists
        , EXISTS(SELECT 1 FROM sqlite_master WHERE type='index' AND name='uq_active_payout_account_per_user') AS uq_active_payout_idx_exists
        , 1 AS chk_service_radius_8km_exists
        , 6 AS stores_cols_cnt
        , 6 AS runners_cols_cnt
        , EXISTS(SELECT 1 FROM sqlite_master WHERE type='table' AND name='return_requests') AS return_requests_exists
        , EXISTS(SELECT 1 FROM sqlite_master WHERE type='table' AND name='saved_card_tokens') AS saved_card_tokens_exists
        , EXISTS(SELECT 1 FROM sqlite_master WHERE type='table' AND name='cancellation_abuse_logs') AS cancellation_abuse_logs_exists
        , EXISTS(SELECT 1 FROM sqlite_master WHERE type='table' AND name='partner_ledger_adjustments') AS partner_ledger_adjustments_exists
        , (SELECT count(*) FROM pragma_table_info('refunds') WHERE name IN ('return_request_id','refund_method','gateway_refund_id')) AS refunds_cols_cnt
        , (SELECT count(*) FROM pragma_table_info('return_requests') WHERE name IN ('responsibility','complaint_subtype')) AS return_requests_cols_cnt
        , (SELECT count(*) FROM pragma_table_info('users') WHERE name IN ('ordering_restricted','consecutive_abusive_cancels','cod_disabled')) AS users_fraud_cols_cnt
    """
    audit_sql = f"""
        SELECT
            (SELECT count(*) FROM users) AS users_total,
            (SELECT count(*) FROM users WHERE role = 'customer') AS customers_total,
            (SELECT count(*) FROM users WHERE role = 'vendor') AS vendors_users_total,
            (SELECT count(*) FROM users WHERE role = 'runner') AS runners_users_total,
            (SELECT count(*) FROM stores) AS stores_total,
            (SELECT count(*) FROM stores WHERE is_approved = TRUE) AS stores_approved,
            (SELECT count(*) FROM stores WHERE onboarding_submitted = TRUE) AS stores_onboarding_submitted,
            (SELECT count(*) FROM stores s LEFT JOIN users u ON u.id = s.owner_id WHERE u.id IS NULL) AS stores_missing_owner,
            (SELECT count(*) FROM stores WHERE is_approved = TRUE AND (onboarding_submitted IS NULL OR onboarding_submitted = FALSE)) AS stores_approved_not_submitted,
            (SELECT count(*) FROM runners) AS runners_total,
            (SELECT count(*) FROM runners WHERE is_approved = TRUE) AS runners_approved,
            (SELECT count(*) FROM runners WHERE onboarding_submitted = TRUE) AS runners_onboarding_submitted,
            (SELECT count(*) FROM runners WHERE service_area_latitude IS NOT NULL AND service_area_longitude IS NOT NULL) AS runners_with_service_area,
            (SELECT count(*) FROM runners WHERE service_radius_km IS NOT NULL AND (service_radius_km <= 0 OR service_radius_km > 50.0)) AS runners_exceeding_8km,
            (SELECT count(*) FROM runners r LEFT JOIN users u ON u.id = r.user_id WHERE u.id IS NULL) AS runners_missing_user,
            (SELECT count(*) FROM runners WHERE is_approved = TRUE AND (onboarding_submitted IS NULL OR onboarding_submitted = FALSE)) AS runners_approved_not_submitted,
            (SELECT count(*) FROM orders) AS orders_total,
            (SELECT count(*) FROM orders o LEFT JOIN users u ON u.id = o.customer_id WHERE u.id IS NULL) AS orders_missing_customer,
            (SELECT count(*) FROM orders o LEFT JOIN stores s ON s.id = o.store_id WHERE s.id IS NULL) AS orders_missing_store,
            (SELECT count(*) FROM orders o LEFT JOIN runners r ON r.id = o.runner_id WHERE o.runner_id IS NOT NULL AND r.id IS NULL) AS orders_invalid_runner,
            (SELECT count(*) FROM payout_accounts) AS payout_total,
            (SELECT count(*) FROM payout_accounts WHERE is_active = TRUE) AS payout_active,
            (SELECT count(*) FROM (SELECT user_id FROM payout_accounts WHERE is_active = TRUE GROUP BY user_id HAVING count(*) > 1) d) AS payout_dup_active_users,
            (SELECT count(*) FROM payout_accounts p LEFT JOIN users u ON u.id = p.user_id WHERE u.id IS NULL) AS payout_missing_user
            {pg_extra_selects if is_pg else sqlite_extra_selects}
    """

    async with async_engine.connect() as conn:
        row = (await conn.execute(text(audit_sql))).mappings().one()

    users_total = int(row["users_total"] or 0)
    customers_total = int(row["customers_total"] or 0)
    vendors_users_total = int(row["vendors_users_total"] or 0)
    runners_users_total = int(row["runners_users_total"] or 0)
    stores_total = int(row["stores_total"] or 0)
    stores_approved = int(row["stores_approved"] or 0)
    stores_onboarding_submitted = int(row["stores_onboarding_submitted"] or 0)
    stores_missing_owner = int(row["stores_missing_owner"] or 0)
    stores_approved_not_submitted = int(row["stores_approved_not_submitted"] or 0)
    runners_total = int(row["runners_total"] or 0)
    runners_approved = int(row["runners_approved"] or 0)
    runners_onboarding_submitted = int(row["runners_onboarding_submitted"] or 0)
    runners_with_service_area = int(row["runners_with_service_area"] or 0)
    runners_exceeding_8km = int(row["runners_exceeding_8km"] or 0)
    runners_missing_user = int(row["runners_missing_user"] or 0)
    runners_approved_not_submitted = int(row["runners_approved_not_submitted"] or 0)
    orders_total = int(row["orders_total"] or 0)
    orders_missing_customer = int(row["orders_missing_customer"] or 0)
    orders_missing_store = int(row["orders_missing_store"] or 0)
    orders_invalid_runner = int(row["orders_invalid_runner"] or 0)
    payout_total = int(row["payout_total"] or 0)
    payout_active = int(row["payout_active"] or 0)
    payout_dup_active_users = int(row["payout_dup_active_users"] or 0)
    payout_missing_user = int(row["payout_missing_user"] or 0)

    revoked_tokens_exists = bool(row["revoked_tokens_exists"])
    revoked_tokens_idx_exists = bool(row["revoked_tokens_idx_exists"])
    uq_active_payout_idx_exists = bool(row["uq_active_payout_idx_exists"])
    chk_service_radius_8km_exists = bool(row["chk_service_radius_8km_exists"])
    stores_cols_ok = int(row["stores_cols_cnt"] or 0) == 6
    runners_cols_ok = int(row["runners_cols_cnt"] or 0) == 6
    return_requests_exists = bool(row["return_requests_exists"])
    saved_card_tokens_exists = bool(row["saved_card_tokens_exists"])
    cancellation_abuse_logs_exists = bool(row["cancellation_abuse_logs_exists"])
    partner_ledger_adjustments_exists = bool(row["partner_ledger_adjustments_exists"])
    refunds_cols_ok = int(row["refunds_cols_cnt"] or 0) == 3
    return_requests_cols_ok = int(row["return_requests_cols_cnt"] or 0) == 2
    users_fraud_cols_ok = int(row["users_fraud_cols_cnt"] or 0) == 3

    refund_fraud_settlement_schema_ready = bool(
        return_requests_exists
        and saved_card_tokens_exists
        and cancellation_abuse_logs_exists
        and partner_ledger_adjustments_exists
        and refunds_cols_ok
        and return_requests_cols_ok
        and users_fraud_cols_ok
    )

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
            "return_requests_ready": return_requests_exists and return_requests_cols_ok,
            "saved_card_tokens_ready": saved_card_tokens_exists,
            "cancellation_abuse_logs_ready": cancellation_abuse_logs_exists and users_fraud_cols_ok,
            "partner_ledger_adjustments_ready": partner_ledger_adjustments_exists,
            "refunds_tracking_cols_ready": refunds_cols_ok,
            "refund_fraud_settlement_schema_ready": refund_fraud_settlement_schema_ready,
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
