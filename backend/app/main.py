import os
import json
import logging
import asyncio
import secrets
from typing import Optional
from contextlib import asynccontextmanager
from fastapi import FastAPI, Header, HTTPException, status, WebSocket, WebSocketDisconnect, Query
from fastapi.middleware.cors import CORSMiddleware
from fastapi.staticfiles import StaticFiles
from sqlalchemy.future import select
from sqlalchemy import func, text

from app.core.config import settings
from app.core.ws import ws_manager
from app.db.session import async_engine, AsyncSessionLocal
from app.models.base import Base, User, Store, StoreProduct, GlobalCatalogItem, Category, Runner, Address, OrderMessage, Notification, MonthlyRationList, MonthlyRationItem, PayoutAccount, PartnerPayout, CodCashDeposit, PrivacyGrievance, ReturnRequest, SavedCardToken, PlatformSetting, AppConfig
from app.api.v1 import auth, addresses, stores, orders, ai, admin, support, payments, notifications, ration_lists, kyc, privacy, returns, app_config
from app.services.catalog_service import (
    STATIC_DIR,
    CATALOG_IMAGES_DIR,
    UPLOAD_IMAGES_DIR,
    ensure_categories_and_catalog_seeded,
)
from app.services.db_consistency_service import (
    describe_sanitized_db_target,
    ensure_20261204_migration_and_constraints,
    run_db_consistency_audit,
)
from app.services.play_reviewer import (
    is_play_review_enabled,
    preprovision_play_reviewer_sandbox,
)

import logging

if not logging.getLogger().handlers:
    logging.basicConfig(
        level=logging.INFO,
        format="%(levelname)s:%(name)s: %(message)s",
    )

# Suppress full URL query-string request logs from httpx/httpcore so API key query parameters are never emitted.
logging.getLogger("httpx").setLevel(logging.WARNING)
logging.getLogger("httpcore").setLevel(logging.WARNING)

logger = logging.getLogger("gaonbazaar")

async def _pg_schema_fast_ready() -> bool:
    """
    Single read-only PostgreSQL readiness probe to skip 100+ redundant startup DDL/lock
    transactions on already-initialized production containers.
    """
    probe_sql = text(
        """
        SELECT (
            to_regclass('public.users') IS NOT NULL
            AND to_regclass('public.stores') IS NOT NULL
            AND to_regclass('public.runners') IS NOT NULL
            AND to_regclass('public.orders') IS NOT NULL
            AND to_regclass('public.otp_challenges') IS NOT NULL
            AND to_regclass('public.categories') IS NOT NULL
            AND to_regclass('public.global_catalog') IS NOT NULL
            AND to_regclass('public.store_products') IS NOT NULL
            AND to_regclass('public.payout_accounts') IS NOT NULL
            AND to_regclass('public.privacy_grievances') IS NOT NULL
            AND to_regclass('public.order_idempotency_keys') IS NOT NULL
            AND to_regclass('public.revoked_tokens') IS NOT NULL
            AND to_regclass('public.return_requests') IS NOT NULL
            AND to_regclass('public.saved_card_tokens') IS NOT NULL
            AND to_regclass('public.refunds') IS NOT NULL
            AND to_regclass('public.replacements') IS NOT NULL
            AND to_regclass('public.cancellation_abuse_logs') IS NOT NULL
            AND to_regclass('public.partner_ledger_adjustments') IS NOT NULL
            AND to_regclass('public.ai_conversation_usages') IS NOT NULL
            AND to_regclass('public.app_config') IS NOT NULL
            AND EXISTS(
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'public' AND table_name = 'otp_challenges'
                  AND column_name = 'created_at' AND data_type = 'timestamp with time zone'
            )
            AND EXISTS(
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'public' AND table_name = 'otp_challenges'
                  AND column_name = 'delivery_status'
            )
            AND EXISTS(
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'public' AND table_name = 'orders'
                  AND column_name = 'deduction_policy_version'
            )
            AND EXISTS(
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'public' AND table_name = 'orders'
                  AND column_name = 'payment_submethod'
            )
            AND EXISTS(
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'public' AND table_name = 'orders'
                  AND column_name = 'runner_cancel_compensation'
            )
            AND EXISTS(
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'public' AND table_name = 'return_requests'
                  AND column_name = 'responsibility'
            )
            AND EXISTS(
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'public' AND table_name = 'refunds'
                  AND column_name = 'return_request_id'
            )
            AND EXISTS(
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'public' AND table_name = 'categories'
                  AND column_name = 'markup_pct'
            )
            AND EXISTS(
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'public' AND table_name = 'users'
                  AND column_name = 'ordering_restricted'
            )
            AND EXISTS(
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'public' AND table_name = 'runners'
                  AND column_name = 'service_radius_km'
            )
            AND EXISTS(
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'public' AND table_name = 'stores'
                  AND column_name = 'onboarding_submitted'
            )
            AND EXISTS(
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'public' AND table_name = 'stores'
                  AND column_name = 'gst_verification_status'
            )
            AND EXISTS(
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'public' AND table_name = 'stores'
                  AND column_name = 'operating_hours_json'
            )
            AND EXISTS(
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'public' AND table_name = 'store_products'
                  AND column_name = 'sku_barcode'
            )
            AND EXISTS(
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'public' AND table_name = 'users'
                  AND column_name = 'deactivated_at'
            )
            AND EXISTS(
                SELECT 1 FROM pg_indexes
                WHERE schemaname = 'public' AND tablename = 'otp_challenges'
                  AND indexname = 'idx_otp_challenges_phone_created'
            )
            AND EXISTS(
                SELECT 1 FROM pg_indexes
                WHERE schemaname = 'public' AND tablename = 'otp_challenges'
                  AND indexname = 'idx_otp_challenges_phone_used_created'
            )
            AND EXISTS(
                SELECT 1 FROM pg_indexes
                WHERE schemaname = 'public' AND tablename = 'revoked_tokens'
                  AND indexname = 'idx_revoked_tokens_user_id'
            )
            AND EXISTS(
                SELECT 1 FROM pg_indexes
                WHERE schemaname = 'public' AND tablename = 'payout_accounts'
                  AND indexname = 'uq_active_payout_account_per_user'
            )
            AND EXISTS(
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'public' AND table_name = 'stores'
                  AND column_name = 'delivery_radius_km'
            )
            AND EXISTS(
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'public' AND table_name = 'stores'
                  AND column_name = 'is_pilot'
            )
            AND EXISTS(
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'public' AND table_name = 'users'
                  AND column_name = 'is_pilot'
            )
            AND EXISTS(
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'public' AND table_name = 'users'
                  AND column_name = 'preferred_voice'
            )
            AND EXISTS(
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'public' AND table_name = 'ai_conversation_usages'
                  AND column_name = 'active_voice_seconds'
            )
            AND EXISTS(
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'public' AND table_name = 'orders'
                  AND column_name = 'is_pilot'
            )
            AND EXISTS(
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'public' AND table_name = 'addresses'
                  AND column_name = 'is_deleted'
            )
            AND EXISTS(
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'public' AND table_name = 'orders'
                  AND column_name = 'delivery_formatted_address'
            )
            AND EXISTS(
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'public' AND table_name = 'orders'
                  AND column_name = 'original_delivery_fee'
            )
            AND EXISTS(
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'public' AND table_name = 'orders'
                  AND column_name = 'offer_tag'
            )
            AND EXISTS(
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'public' AND table_name = 'orders'
                  AND column_name = 'delivery_latitude'
            )
            AND EXISTS(
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'public' AND table_name = 'orders'
                  AND column_name = 'delivery_longitude'
            )
            AND to_regclass('public.platform_settings') IS NOT NULL
            AND EXISTS(
                SELECT 1 FROM pg_constraint
                WHERE conname IN ('chk_runners_service_radius_max_8km', 'chk_runners_service_radius_valid')
                  AND conrelid = 'public.runners'::regclass
            )
            AND EXISTS(
                SELECT 1 FROM categories
                WHERE id = 'Food' AND image_url IS NOT NULL
            )
            AND EXISTS(
                SELECT 1 FROM global_catalog
                WHERE id = 'cat_smartphone_black'
            )
            AND EXISTS(
                SELECT 1 FROM global_catalog
                WHERE id = 'cat_face_cream'
            )
            AND NOT EXISTS(
                SELECT 1 FROM global_catalog
                WHERE name_en ILIKE '%minapur special%'
            )
            AND NOT EXISTS(
                SELECT 1 FROM store_products
                WHERE custom_name_en ILIKE '%minapur special%'
            )
            AND EXISTS(SELECT 1 FROM users WHERE phone = '9800000099')
            AND EXISTS(SELECT 1 FROM users WHERE phone = '9800000098')
            AND NOT EXISTS(
                SELECT 1
                FROM pg_class c
                JOIN pg_namespace n ON n.oid = c.relnamespace
                WHERE n.nspname = 'public' AND c.relkind = 'r' AND NOT c.relrowsecurity
            )
        ) AS schema_ready;
        """
    )
    try:
        async with async_engine.connect() as conn:
            return bool((await conn.execute(probe_sql)).scalar())
    except Exception as exc:
        logger.debug("Fast schema readiness probe skipped: %s", exc)
        return False


async def _preprovision_play_reviewer_on_startup() -> None:
    if not is_play_review_enabled():
        return
    try:
        async with AsyncSessionLocal() as rev_session:
            try:
                await preprovision_play_reviewer_sandbox(rev_session, commit=True)
            except Exception:
                await rev_session.rollback()
                raise
    except Exception as exc:
        logger.warning("[Play Reviewer Startup] Non-fatal pre-provisioning warning: %s", exc)


async def _preprovision_pilot_marketplace_on_startup() -> None:
    # Disabled by default so production never auto-seeds fake/demo/pilot entities.
    if os.getenv("ENABLE_PILOT_SEED_ON_STARTUP", "false").strip().lower() != "true":
        return
    if not getattr(settings, "PILOT_ISOLATION_ENABLED", False):
        return
    try:
        async with AsyncSessionLocal() as pilot_session:
            existing_pilot_prods = int(
                (
                    await pilot_session.execute(
                        select(func.count(StoreProduct.id)).where(StoreProduct.is_pilot == True)
                    )
                ).scalar()
                or 0
            )
            if existing_pilot_prods >= 181:
                return
            from scripts.seed_pilot_marketplace import seed_pilot_marketplace

            summary = await seed_pilot_marketplace(
                pilot_session,
                cluster_lat=settings.DEFAULT_CENTER_LAT,
                cluster_lng=settings.DEFAULT_CENTER_LNG,
                pilot_tag=settings.PILOT_COHORT_TAG or "PILOT_V1",
            )
            logger.info(
                "[Pilot Startup] Seeded isolated pilot marketplace: stores=%s products=%s",
                summary.get("stores_seeded"),
                summary.get("products_seeded"),
            )
    except Exception as exc:
        logger.warning("[Pilot Startup] Non-fatal pilot pre-provisioning warning: %s", exc)


async def init_db_and_seed(force_full: bool = False):
    is_pg = "postgresql" in settings.ASYNC_DATABASE_URL
    if is_pg and not force_full and await _pg_schema_fast_ready():
        audit_info = await run_db_consistency_audit(async_engine)
        await _preprovision_play_reviewer_on_startup()
        await _preprovision_pilot_marketplace_on_startup()
        logger.info(
            "[DB Fast Startup] Schema/indexes/RLS already current; skipped redundant DDL locks (users=%d, orders=%d)",
            audit_info["counts"]["users_total"],
            audit_info["counts"]["orders_total"],
        )
        return audit_info

    # 1. Initialize DB base tables in dedicated, committed transaction
    async with async_engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)

    # 2. Upgrade existing PostgreSQL columns to TIMESTAMPTZ only when not already TIMESTAMPTZ
    if is_pg:
        timestamptz_targets = [
            ("users", "created_at"),
            ("users", "updated_at"),
            ("addresses", "created_at"),
            ("stores", "created_at"),
            ("orders", "placed_at"),
            ("orders", "cancel_until"),
            ("orders", "delivered_at"),
            ("order_timeline", "timestamp"),
            ("support_tickets", "created_at"),
            ("audit_logs", "created_at"),
            ("otp_challenges", "created_at"),
            ("otp_challenges", "expires_at"),
        ]
        existing_types = {}
        try:
            async with async_engine.connect() as conn:
                rows = await conn.execute(
                    text(
                        "SELECT table_name, column_name, data_type "
                        "FROM information_schema.columns "
                        "WHERE table_schema = 'public' AND column_name IN ('created_at','updated_at','placed_at','cancel_until','delivered_at','timestamp','expires_at')"
                    )
                )
                for tbl, col, dtype in rows.fetchall():
                    existing_types[(tbl, col)] = str(dtype or "").lower()
        except Exception as exc:
            logger.debug("TIMESTAMPTZ type lookup notice: %s", exc)

        for tbl, col in timestamptz_targets:
            if existing_types.get((tbl, col)) == "timestamp with time zone":
                continue
            stmt = f"ALTER TABLE {tbl} ALTER COLUMN {col} TYPE TIMESTAMPTZ USING {col} AT TIME ZONE 'UTC';"
            try:
                async with async_engine.begin() as conn:
                    await conn.execute(text(stmt))
            except Exception as exc:
                logger.debug("TIMESTAMPTZ upgrade notice for '%s.%s': %s", tbl, col, exc)

    # 3. Ensure supplemental columns and tables exist using safe IF NOT EXISTS
    add_col_prefix = "ALTER TABLE users ADD COLUMN IF NOT EXISTS " if is_pg else "ALTER TABLE users ADD COLUMN "
    add_order_prefix = "ALTER TABLE orders ADD COLUMN IF NOT EXISTS " if is_pg else "ALTER TABLE orders ADD COLUMN "
    add_ticket_prefix = "ALTER TABLE support_tickets ADD COLUMN IF NOT EXISTS " if is_pg else "ALTER TABLE support_tickets ADD COLUMN "
    add_store_prefix = "ALTER TABLE stores ADD COLUMN IF NOT EXISTS " if is_pg else "ALTER TABLE stores ADD COLUMN "
    add_runner_prefix = "ALTER TABLE runners ADD COLUMN IF NOT EXISTS " if is_pg else "ALTER TABLE runners ADD COLUMN "
    add_sp_prefix = "ALTER TABLE store_products ADD COLUMN IF NOT EXISTS " if is_pg else "ALTER TABLE store_products ADD COLUMN "
    add_gc_prefix = "ALTER TABLE global_catalog ADD COLUMN IF NOT EXISTS " if is_pg else "ALTER TABLE global_catalog ADD COLUMN "
    add_oi_prefix = "ALTER TABLE order_items ADD COLUMN IF NOT EXISTS " if is_pg else "ALTER TABLE order_items ADD COLUMN "
    add_addr_prefix = "ALTER TABLE addresses ADD COLUMN IF NOT EXISTS " if is_pg else "ALTER TABLE addresses ADD COLUMN "
    add_cat_prefix = "ALTER TABLE categories ADD COLUMN IF NOT EXISTS " if is_pg else "ALTER TABLE categories ADD COLUMN "
    add_ret_prefix = "ALTER TABLE return_requests ADD COLUMN IF NOT EXISTS " if is_pg else "ALTER TABLE return_requests ADD COLUMN "
    add_ref_prefix = "ALTER TABLE refunds ADD COLUMN IF NOT EXISTS " if is_pg else "ALTER TABLE refunds ADD COLUMN "
    add_notif_prefix = "ALTER TABLE notifications ADD COLUMN IF NOT EXISTS " if is_pg else "ALTER TABLE notifications ADD COLUMN "
    add_audit_prefix = "ALTER TABLE audit_logs ADD COLUMN IF NOT EXISTS " if is_pg else "ALTER TABLE audit_logs ADD COLUMN "
    add_ai_usage_prefix = "ALTER TABLE ai_conversation_usages ADD COLUMN IF NOT EXISTS " if is_pg else "ALTER TABLE ai_conversation_usages ADD COLUMN "

    # Run schema additions safely in sequence
    migration_stmts = [
        f"{add_col_prefix}preferred_language VARCHAR(5) DEFAULT 'hi';",
        f"{add_col_prefix}preferred_voice VARCHAR(10) DEFAULT 'female';",
        f"{add_ai_usage_prefix}active_voice_seconds INTEGER DEFAULT 0;",
        f"{add_ai_usage_prefix}last_warning_at TIMESTAMP WITH TIME ZONE;",
        f"{add_ai_usage_prefix}active_session_id VARCHAR(64);",
        f"{add_ai_usage_prefix}active_session_heartbeat_at TIMESTAMP WITH TIME ZONE;",
        f"{add_col_prefix}preferred_payment_method VARCHAR(30);",
        f"{add_col_prefix}saved_upi_id VARCHAR(120);",
        f"{add_col_prefix}saved_upi_ids TEXT;",
        f"{add_col_prefix}saved_bank_accounts TEXT;",
        f"{add_col_prefix}consent_preferences TEXT;",
        f"{add_col_prefix}deactivated_at TIMESTAMP WITH TIME ZONE;",
        f"{add_col_prefix}data_export_requested_at TIMESTAMP WITH TIME ZONE;",
        f"{add_col_prefix}razorpay_customer_id VARCHAR(80);",
        f"{add_sp_prefix}vendor_price FLOAT;",
        f"{add_sp_prefix}customer_price FLOAT;",
        f"{add_sp_prefix}item_margin FLOAT;",
        f"{add_oi_prefix}vendor_price FLOAT;",
        f"{add_oi_prefix}customer_price FLOAT;",
        f"{add_oi_prefix}item_margin FLOAT;",
        f"{add_col_prefix}avatar_url VARCHAR(500);",
        f"{add_col_prefix}primary_village VARCHAR(100);",
        f"{add_col_prefix}primary_panchayat VARCHAR(100);",
        f"{add_col_prefix}kyc_status VARCHAR(50) DEFAULT 'unverified';",
        f"{add_col_prefix}pan_number VARCHAR(20);",
        f"{add_col_prefix}pan_name VARCHAR(150);",
        f"{add_col_prefix}aadhaar_number VARCHAR(20);",
        f"{add_col_prefix}aadhaar_data JSONB;" if is_pg else f"{add_col_prefix}aadhaar_data TEXT;",
        f"{add_col_prefix}kyc_photo_url VARCHAR(500);",
        f"{add_col_prefix}payout_account_verified BOOLEAN DEFAULT FALSE;",
        f"{add_col_prefix}email VARCHAR(120);",
        f"{add_order_prefix}order_id VARCHAR(36);",
        f"{add_order_prefix}vendor_id VARCHAR(36);",
        f"{add_order_prefix}delivery_village VARCHAR(100);",
        f"{add_order_prefix}online_gateway_fee FLOAT DEFAULT 0.0;",
        f"{add_order_prefix}cod_fee FLOAT DEFAULT 0.0;",
        f"{add_order_prefix}collection_mode VARCHAR(30) DEFAULT 'CASH';",
        f"{add_order_prefix}payment_order_id VARCHAR(100);",
        f"{add_order_prefix}transaction_id VARCHAR(100);",
        f"{add_order_prefix}refund_status VARCHAR(30);",
        f"{add_order_prefix}refund_amount FLOAT;",
        f"{add_order_prefix}razorpay_refund_id VARCHAR(100);",
        f"{add_order_prefix}customer_notes TEXT;",
        f"{add_ticket_prefix}category VARCHAR(50) DEFAULT 'GENERAL_HELP';",
        f"{add_ticket_prefix}affected_product_id VARCHAR(50);",
        f"{add_ticket_prefix}attachment_url TEXT;",
        f"{add_ticket_prefix}resolution_notes TEXT;",
        f"{add_ticket_prefix}resolved_at TIMESTAMP WITH TIME ZONE;",
        f"{add_ticket_prefix}updated_at TIMESTAMP WITH TIME ZONE;",
        f"{add_order_prefix}distance_km FLOAT;",
        f"{add_order_prefix}runner_payout FLOAT DEFAULT 10.0;",
        f"{add_order_prefix}vendor_processing_deduction FLOAT;",
        f"{add_order_prefix}vendor_processing_gst FLOAT;",
        f"{add_order_prefix}razorpay_gateway_fee_actual FLOAT;",
        f"{add_order_prefix}razorpay_gateway_tax_actual FLOAT;",
        f"{add_store_prefix}rejection_reason TEXT;",
        f"{add_store_prefix}onboarding_submitted BOOLEAN DEFAULT FALSE;",
        f"{add_store_prefix}panchayat VARCHAR(100);",
        f"{add_store_prefix}state VARCHAR(50);",
        f"{add_store_prefix}pin_code VARCHAR(12);",
        f"{add_store_prefix}fssai_license VARCHAR(40);",
        f"{add_store_prefix}gst_number VARCHAR(30);",
        f"{add_store_prefix}gst_verification_status VARCHAR(40);",
        f"{add_store_prefix}operating_hours_json TEXT;",
        f"{add_store_prefix}upi_id VARCHAR(100);",
        f"{add_store_prefix}bank_account_info TEXT;",
        f"{add_runner_prefix}rejection_reason TEXT;",
        f"{add_runner_prefix}onboarding_submitted BOOLEAN DEFAULT FALSE;",
        f"{add_runner_prefix}upi_id VARCHAR(100);",
        f"{add_runner_prefix}bank_account_info TEXT;",
        f"{add_runner_prefix}last_location_updated_at TIMESTAMP WITH TIME ZONE;",
        f"{add_runner_prefix}service_area_latitude FLOAT;",
        f"{add_runner_prefix}service_area_longitude FLOAT;",
        f"{add_runner_prefix}service_area_village VARCHAR(120);",
        f"{add_runner_prefix}service_area_panchayat VARCHAR(120);",
        f"{add_runner_prefix}service_area_block VARCHAR(100);",
        f"{add_runner_prefix}service_area_district VARCHAR(100);",
        f"{add_runner_prefix}service_area_state VARCHAR(60);",
        f"{add_runner_prefix}service_area_pin_code VARCHAR(12);",
        f"{add_runner_prefix}service_radius_km FLOAT DEFAULT 8.0;",
        f"{add_gc_prefix}subcategory VARCHAR(80);",
        f"{add_gc_prefix}brand VARCHAR(80);",
        f"{add_gc_prefix}variant VARCHAR(100);",
        f"{add_gc_prefix}permitted_variants TEXT;",
        f"{add_gc_prefix}sku_barcode VARCHAR(64);",
        f"{add_gc_prefix}aliases TEXT;",
        f"{add_gc_prefix}image_verified BOOLEAN DEFAULT TRUE;",
        f"{add_gc_prefix}image_source VARCHAR(50) DEFAULT 'master_catalog';",
        f"{add_gc_prefix}is_active BOOLEAN DEFAULT TRUE;",
        f"{add_sp_prefix}subcategory VARCHAR(80);",
        f"{add_sp_prefix}brand VARCHAR(80);",
        f"{add_sp_prefix}variant VARCHAR(100);",
        f"{add_sp_prefix}sku_barcode VARCHAR(64);",
        f"{add_sp_prefix}approval_status VARCHAR(30) DEFAULT 'APPROVED';",
        f"{add_sp_prefix}submitted_by_vendor_id VARCHAR(36);",
        f"{add_sp_prefix}admin_review_notes TEXT;",
        f"{add_sp_prefix}image_status VARCHAR(30) DEFAULT 'VERIFIED';",
        f"{add_sp_prefix}global_product_id VARCHAR(50);",
        f"{add_sp_prefix}mrp FLOAT;",
        f"{add_sp_prefix}in_stock BOOLEAN DEFAULT TRUE;",
        f"{add_sp_prefix}stock_quantity INTEGER DEFAULT 50;",
        f"{add_sp_prefix}image_source VARCHAR(50) DEFAULT 'master_catalog';",
        f"{add_sp_prefix}is_master_linked BOOLEAN DEFAULT FALSE;",
        f"{add_oi_prefix}mrp FLOAT;",
        f"{add_addr_prefix}house_number VARCHAR(80);",
        f"{add_addr_prefix}tola VARCHAR(120);",
        f"{add_addr_prefix}street VARCHAR(150);",
        f"{add_addr_prefix}panchayat VARCHAR(100);",
        f"{add_addr_prefix}post_office VARCHAR(100);",
        f"{add_addr_prefix}pin_code VARCHAR(12);",
        f"{add_col_prefix}preferred_netbanking_bank VARCHAR(32);",
        f"{add_store_prefix}fssai_verified BOOLEAN DEFAULT FALSE;",
        f"{add_store_prefix}supports_prepared_food BOOLEAN DEFAULT FALSE;",
        f"{add_store_prefix}default_prep_minutes INTEGER;",
        f"{add_order_prefix}payment_submethod VARCHAR(40);",
        f"{add_order_prefix}food_prep_status VARCHAR(30);",
        f"{add_order_prefix}estimated_prep_minutes INTEGER;",
        f"{add_order_prefix}razorpay_method_detail TEXT;",
        f"{add_gc_prefix}gallery_urls_json TEXT;",
        f"{add_gc_prefix}specifications_json TEXT;",
        f"{add_gc_prefix}requires_serial_tracking BOOLEAN DEFAULT FALSE;",
        f"{add_gc_prefix}return_window_hours INTEGER;",
        f"{add_gc_prefix}sku_barcode_normalized VARCHAR(32);",
        f"{add_gc_prefix}pack_size VARCHAR(64);",
        f"{add_gc_prefix}is_catalog_verified BOOLEAN DEFAULT FALSE;",
        f"{add_gc_prefix}barcode_source VARCHAR(40);",
        f"{add_gc_prefix}image_cached_at TIMESTAMP;",
        """CREATE TABLE IF NOT EXISTS pending_catalog_submissions (
            id VARCHAR(36) PRIMARY KEY,
            barcode_normalized VARCHAR(32) NOT NULL,
            raw_barcode VARCHAR(64),
            submitted_by_store_id VARCHAR(36),
            submitted_by_user_id VARCHAR(36),
            name_en VARCHAR(150) NOT NULL,
            name_hi VARCHAR(150),
            brand VARCHAR(80),
            category_key VARCHAR(60),
            pack_size VARCHAR(64),
            reference_mrp FLOAT,
            image_url VARCHAR(500),
            status VARCHAR(24) NOT NULL DEFAULT 'pending',
            published_catalog_id VARCHAR(50),
            reviewed_by VARCHAR(36),
            reviewed_at TIMESTAMP,
            created_at TIMESTAMP
        );""",
        f"{add_sp_prefix}gallery_urls_json TEXT;",
        f"{add_sp_prefix}specifications_json TEXT;",
        f"{add_sp_prefix}variants_json TEXT;",
        f"{add_sp_prefix}warranty_info VARCHAR(255);",
        f"{add_sp_prefix}return_policy_summary VARCHAR(255);",
        f"{add_sp_prefix}requires_serial_tracking BOOLEAN DEFAULT FALSE;",
        f"{add_sp_prefix}platform_markup FLOAT;",
        f"{add_sp_prefix}admin_markup_override FLOAT;",
        f"{add_sp_prefix}effective_markup FLOAT;",
        f"{add_sp_prefix}display_price FLOAT;",
        f"{add_sp_prefix}review_reason VARCHAR(64);",
        f"{add_sp_prefix}rejection_reason TEXT;",
        f"{add_sp_prefix}reviewed_by VARCHAR(36);",
        f"{add_sp_prefix}reviewed_at {ts_type};" if "ts_type" in locals() else f"{add_sp_prefix}reviewed_at TIMESTAMP;",
        f"{add_oi_prefix}category VARCHAR(50);",
        f"{add_oi_prefix}platform_markup FLOAT;",
        f"{add_oi_prefix}admin_markup_override FLOAT;",
        f"{add_oi_prefix}effective_markup FLOAT;",
        f"{add_oi_prefix}display_price FLOAT;",
        "ALTER TABLE stores ADD COLUMN IF NOT EXISTS require_full_product_review BOOLEAN DEFAULT FALSE;" if is_pg else "ALTER TABLE stores ADD COLUMN require_full_product_review BOOLEAN DEFAULT 0;",
        """CREATE TABLE IF NOT EXISTS category_markup_rules (
            id VARCHAR(60) PRIMARY KEY,
            category_key VARCHAR(60) UNIQUE NOT NULL,
            category_id VARCHAR(60) UNIQUE,
            display_name VARCHAR(100) NOT NULL,
            mrp_mode VARCHAR(16) NOT NULL DEFAULT 'optional',
            allow_below_mrp_markup BOOLEAN NOT NULL DEFAULT FALSE,
            min_mrp_gap NUMERIC(10, 2) NOT NULL DEFAULT 20.00,
            slabs_json TEXT NOT NULL DEFAULT '[]',
            review_mode VARCHAR(16) NOT NULL DEFAULT 'flagged',
            review_price_threshold NUMERIC(10, 2),
            is_active BOOLEAN NOT NULL DEFAULT TRUE,
            updated_at TIMESTAMP
        );""",
        "ALTER TABLE category_markup_rules ADD COLUMN IF NOT EXISTS review_mode VARCHAR(16) NOT NULL DEFAULT 'flagged';" if is_pg else "ALTER TABLE category_markup_rules ADD COLUMN review_mode VARCHAR(16) DEFAULT 'flagged';",
        "ALTER TABLE category_markup_rules ADD COLUMN IF NOT EXISTS review_price_threshold NUMERIC(10, 2);" if is_pg else "ALTER TABLE category_markup_rules ADD COLUMN review_price_threshold NUMERIC(10, 2);",
        f"{add_oi_prefix}selected_variant_id VARCHAR(80);",
        f"{add_oi_prefix}selected_variant_label VARCHAR(120);",
        f"{add_oi_prefix}selected_size VARCHAR(40);",
        f"{add_oi_prefix}selected_colour VARCHAR(40);",
        f"{add_oi_prefix}selected_addons_json TEXT;",
        f"{add_oi_prefix}return_window_hours_snapshot INTEGER;",
        f"{add_oi_prefix}pricing_rule_snapshot TEXT;",
        f"{add_oi_prefix}device_serial_or_imei VARCHAR(120);",
        """CREATE TABLE IF NOT EXISTS categories (
            id VARCHAR(50) PRIMARY KEY,
            name_en VARCHAR(100) NOT NULL,
            name_hi VARCHAR(100) NOT NULL,
            icon_key VARCHAR(50) NOT NULL DEFAULT 'category',
            image_url VARCHAR(500),
            subcategories TEXT,
            sort_order INTEGER NOT NULL DEFAULT 100,
            is_active BOOLEAN NOT NULL DEFAULT TRUE,
            markup_pct FLOAT NOT NULL DEFAULT 0.0,
            max_markup_amount FLOAT,
            return_window_hours INTEGER NOT NULL DEFAULT 24,
            return_resolution VARCHAR(60) NOT NULL DEFAULT 'REFUND_OR_REPLACEMENT',
            uses_existing_grocery_rules BOOLEAN NOT NULL DEFAULT TRUE,
            attributes_schema TEXT,
            created_at TIMESTAMP WITH TIME ZONE
        );""",
        f"{add_cat_prefix}markup_pct FLOAT DEFAULT 0.0;",
        f"{add_cat_prefix}max_markup_amount FLOAT;",
        f"{add_cat_prefix}return_window_hours INTEGER DEFAULT 24;",
        f"{add_cat_prefix}return_resolution VARCHAR(60) DEFAULT 'REFUND_OR_REPLACEMENT';",
        f"{add_cat_prefix}uses_existing_grocery_rules BOOLEAN DEFAULT TRUE;",
        f"{add_cat_prefix}attributes_schema TEXT;",
        """CREATE TABLE IF NOT EXISTS return_requests (
            id VARCHAR(36) PRIMARY KEY,
            order_id VARCHAR(36) NOT NULL REFERENCES orders(id),
            order_item_id VARCHAR(36) REFERENCES order_items(id),
            product_id VARCHAR(36),
            customer_id VARCHAR(36) NOT NULL REFERENCES users(id),
            store_id VARCHAR(36) NOT NULL REFERENCES stores(id),
            runner_id VARCHAR(36) REFERENCES runners(id),
            category VARCHAR(50),
            quantity INTEGER NOT NULL DEFAULT 1,
            request_type VARCHAR(20) NOT NULL DEFAULT 'REFUND',
            reason VARCHAR(255) NOT NULL,
            notes TEXT,
            evidence_urls_json TEXT,
            requested_variant_id VARCHAR(80),
            requested_variant_label VARCHAR(120),
            requested_size VARCHAR(40),
            requested_colour VARCHAR(40),
            no_pickup_required BOOLEAN NOT NULL DEFAULT FALSE,
            statutory_exception BOOLEAN NOT NULL DEFAULT FALSE,
            return_window_hours INTEGER NOT NULL DEFAULT 24,
            status VARCHAR(40) NOT NULL DEFAULT 'REQUESTED',
            vendor_status VARCHAR(30) NOT NULL DEFAULT 'PENDING',
            vendor_notes TEXT,
            admin_status VARCHAR(30) NOT NULL DEFAULT 'PENDING',
            admin_notes TEXT,
            rejection_reason TEXT,
            pickup_otp VARCHAR(10),
            exchange_delivery_otp VARCHAR(10),
            pickup_completed_at TIMESTAMP WITH TIME ZONE,
            refund_id VARCHAR(36),
            replacement_id VARCHAR(36),
            refund_amount FLOAT NOT NULL DEFAULT 0.0,
            held_vendor_amount FLOAT NOT NULL DEFAULT 0.0,
            restock_applied BOOLEAN NOT NULL DEFAULT FALSE,
            created_at TIMESTAMP WITH TIME ZONE NOT NULL,
            updated_at TIMESTAMP WITH TIME ZONE NOT NULL
        );""",
        """CREATE TABLE IF NOT EXISTS saved_card_tokens (
            id VARCHAR(36) PRIMARY KEY,
            user_id VARCHAR(36) NOT NULL REFERENCES users(id) ON DELETE CASCADE,
            razorpay_customer_id VARCHAR(80),
            token_id VARCHAR(120) UNIQUE NOT NULL,
            network VARCHAR(30),
            card_type VARCHAR(20),
            issuer VARCHAR(80),
            last4 VARCHAR(4) NOT NULL,
            expiry_month VARCHAR(4),
            expiry_year VARCHAR(8),
            consent_given_at TIMESTAMP WITH TIME ZONE,
            is_active BOOLEAN NOT NULL DEFAULT TRUE,
            created_at TIMESTAMP WITH TIME ZONE NOT NULL
        );""",
                """CREATE TABLE IF NOT EXISTS monthly_ration_lists (
            id VARCHAR(36) PRIMARY KEY,
            user_id VARCHAR(36) NOT NULL REFERENCES users(id) ON DELETE CASCADE,
            name VARCHAR(100) NOT NULL DEFAULT 'My Monthly Ration',
            is_active BOOLEAN DEFAULT TRUE NOT NULL,
            created_at TIMESTAMP WITH TIME ZONE,
            updated_at TIMESTAMP WITH TIME ZONE
        );""",
        """CREATE TABLE IF NOT EXISTS monthly_ration_items (
            id VARCHAR(36) PRIMARY KEY,
            list_id VARCHAR(36) NOT NULL REFERENCES monthly_ration_lists(id) ON DELETE CASCADE,
            product_id VARCHAR(50),
            product_name_en VARCHAR(150) NOT NULL,
            product_name_hi VARCHAR(150),
            unit VARCHAR(50) NOT NULL DEFAULT '1 kg',
            quantity INTEGER NOT NULL DEFAULT 1,
            notes VARCHAR(255),
            created_at TIMESTAMP WITH TIME ZONE
        );""",
        """CREATE TABLE IF NOT EXISTS notifications (
            id VARCHAR(36) PRIMARY KEY,
            user_id VARCHAR(36) NOT NULL REFERENCES users(id) ON DELETE CASCADE,
            title VARCHAR(200) NOT NULL,
            body TEXT NOT NULL,
            type VARCHAR(50) DEFAULT 'system',
            is_read BOOLEAN DEFAULT FALSE NOT NULL,
            metadata_json TEXT,
            created_at TIMESTAMP WITH TIME ZONE
        );""",
        """CREATE TABLE IF NOT EXISTS refunds (
            id VARCHAR(36) PRIMARY KEY,
            order_id VARCHAR(36) NOT NULL REFERENCES orders(id),
            payment_id VARCHAR(100),
            gateway_refund_id VARCHAR(100),
            amount FLOAT NOT NULL,
            currency VARCHAR(10) DEFAULT 'INR',
            reason VARCHAR(255),
            status VARCHAR(30) DEFAULT 'COMPLETED',
            refund_type VARCHAR(30) DEFAULT 'FULL',
            created_by VARCHAR(36) REFERENCES users(id),
            admin_notes TEXT,
            created_at TIMESTAMP WITH TIME ZONE,
            updated_at TIMESTAMP WITH TIME ZONE
        );""",
        """CREATE TABLE IF NOT EXISTS replacements (
            id VARCHAR(36) PRIMARY KEY,
            original_order_id VARCHAR(36) NOT NULL REFERENCES orders(id),
            ticket_id VARCHAR(36) REFERENCES support_tickets(id),
            customer_id VARCHAR(36) NOT NULL REFERENCES users(id),
            store_id VARCHAR(36) NOT NULL REFERENCES stores(id),
            runner_id VARCHAR(36) REFERENCES runners(id),
            status VARCHAR(30) DEFAULT 'REQUESTED',
            reason VARCHAR(255) NOT NULL,
            items_json TEXT NOT NULL,
            customer_due FLOAT DEFAULT 0.0,
            delivery_otp VARCHAR(10),
            admin_notes TEXT,
            rejection_reason TEXT,
            created_at TIMESTAMP WITH TIME ZONE,
            updated_at TIMESTAMP WITH TIME ZONE
        );""",
        """CREATE TABLE IF NOT EXISTS privacy_grievances (
            id VARCHAR(36) PRIMARY KEY,
            reference_number VARCHAR(40) UNIQUE NOT NULL,
            user_id VARCHAR(36) NOT NULL REFERENCES users(id) ON DELETE CASCADE,
            category VARCHAR(60) NOT NULL DEFAULT 'PRIVACY_CONCERN',
            subject VARCHAR(160) NOT NULL,
            description TEXT NOT NULL,
            contact_email VARCHAR(120),
            status VARCHAR(30) NOT NULL DEFAULT 'SUBMITTED',
            resolution_notes TEXT,
            created_at TIMESTAMP WITH TIME ZONE,
            updated_at TIMESTAMP WITH TIME ZONE
        );""",
        """CREATE TABLE IF NOT EXISTS revoked_tokens (
            token_hash VARCHAR(64) PRIMARY KEY,
            user_id VARCHAR(36),
            expires_at TIMESTAMP WITH TIME ZONE,
            revoked_at TIMESTAMP WITH TIME ZONE NOT NULL
        );""",
        f"{add_col_prefix}consecutive_abusive_cancels INTEGER DEFAULT 0;",
        f"{add_col_prefix}cod_disabled BOOLEAN DEFAULT FALSE;",
        f"{add_col_prefix}cod_disabled_reason VARCHAR(255);",
        f"{add_col_prefix}cod_disabled_at TIMESTAMP WITH TIME ZONE;",
        f"{add_col_prefix}ordering_restricted BOOLEAN DEFAULT FALSE;",
        f"{add_col_prefix}ordering_restriction_type VARCHAR(30) DEFAULT 'NONE';",
        f"{add_col_prefix}ordering_restriction_reason TEXT;",
        f"{add_col_prefix}ordering_restricted_until TIMESTAMP WITH TIME ZONE;",
        f"{add_col_prefix}last_cancel_warning_at TIMESTAMP WITH TIME ZONE;",
        f"{add_col_prefix}warnings_count INTEGER DEFAULT 0;",
        f"{add_order_prefix}runner_cancel_compensation FLOAT DEFAULT 0.0;",
        f"{add_order_prefix}responsibility VARCHAR(30);",
        f"{add_order_prefix}cancel_reason_code VARCHAR(60);",
        f"{add_order_prefix}is_abusive_cancel BOOLEAN DEFAULT FALSE;",
        f"{add_ret_prefix}complaint_subtype VARCHAR(40);",
        f"{add_ret_prefix}responsibility VARCHAR(30);",
        f"{add_ret_prefix}responsibility_notes TEXT;",
        f"{add_ret_prefix}responsibility_decided_by VARCHAR(36);",
        f"{add_ret_prefix}responsibility_decided_at TIMESTAMP WITH TIME ZONE;",
        f"{add_ret_prefix}runner_compensation_amount FLOAT DEFAULT 0.0;",
        f"{add_ret_prefix}refund_status VARCHAR(30);",
        f"{add_ret_prefix}gateway_refund_id VARCHAR(100);",
        f"{add_ret_prefix}refund_method VARCHAR(40);",
        f"{add_ret_prefix}refund_timeline VARCHAR(120);",
        f"{add_ret_prefix}refunded_at TIMESTAMP WITH TIME ZONE;",
        f"{add_ref_prefix}return_request_id VARCHAR(36);",
        f"{add_ref_prefix}refund_scope VARCHAR(30) DEFAULT 'FULL';",
        f"{add_ref_prefix}refund_method VARCHAR(40);",
        f"{add_ref_prefix}source_payment_id VARCHAR(100);",
        f"{add_ref_prefix}initiated_by VARCHAR(36);",
        f"{add_ref_prefix}approved_by VARCHAR(36);",
        f"{add_ref_prefix}timeline_note VARCHAR(160);",
        f"{add_ref_prefix}failure_reason TEXT;",
        f"{add_ref_prefix}processed_at TIMESTAMP WITH TIME ZONE;",
        f"{add_notif_prefix}title_hi VARCHAR(200);",
        f"{add_notif_prefix}body_hi TEXT;",
        f"{add_notif_prefix}reference_type VARCHAR(40);",
        f"{add_notif_prefix}reference_id VARCHAR(64);",
        f"{add_audit_prefix}actor_name VARCHAR(120);",
        f"{add_audit_prefix}metadata_json TEXT;",
        """CREATE TABLE IF NOT EXISTS cancellation_abuse_logs (
            id VARCHAR(36) PRIMARY KEY,
            user_id VARCHAR(36) NOT NULL REFERENCES users(id) ON DELETE CASCADE,
            order_id VARCHAR(36) REFERENCES orders(id),
            event_type VARCHAR(40) NOT NULL,
            reason_code VARCHAR(60),
            is_abusive BOOLEAN NOT NULL DEFAULT FALSE,
            genuine_exemption_reason VARCHAR(80),
            consecutive_count_after INTEGER NOT NULL DEFAULT 0,
            offence_tier INTEGER NOT NULL DEFAULT 0,
            evidence_json TEXT,
            actor_id VARCHAR(36),
            actor_role VARCHAR(20),
            notes TEXT,
            expires_at TIMESTAMP WITH TIME ZONE,
            created_at TIMESTAMP WITH TIME ZONE NOT NULL
        );""",
        """CREATE TABLE IF NOT EXISTS partner_ledger_adjustments (
            id VARCHAR(36) PRIMARY KEY,
            partner_type VARCHAR(20) NOT NULL,
            partner_id VARCHAR(36) NOT NULL,
            user_id VARCHAR(36) REFERENCES users(id),
            order_id VARCHAR(36) REFERENCES orders(id),
            return_request_id VARCHAR(36),
            refund_id VARCHAR(36),
            adjustment_type VARCHAR(50) NOT NULL,
            amount FLOAT NOT NULL,
            responsibility VARCHAR(30),
            status VARCHAR(30) NOT NULL DEFAULT 'ACTIVE',
            settled_payout_id VARCHAR(36),
            reason VARCHAR(255),
            notes TEXT,
            actor_id VARCHAR(36),
            actor_role VARCHAR(20),
            created_at TIMESTAMP WITH TIME ZONE NOT NULL,
            updated_at TIMESTAMP WITH TIME ZONE NOT NULL
        );""",
        "CREATE INDEX IF NOT EXISTS idx_cancel_abuse_user_created ON cancellation_abuse_logs (user_id, created_at DESC);",
        "CREATE INDEX IF NOT EXISTS idx_partner_adj_partner ON partner_ledger_adjustments (partner_type, partner_id, created_at DESC);",
        "CREATE INDEX IF NOT EXISTS idx_refunds_return_request_id ON refunds (return_request_id);",
        f"{add_col_prefix}is_pilot BOOLEAN DEFAULT FALSE;",
        f"{add_col_prefix}pilot_tag VARCHAR(40);",
        f"{add_store_prefix}delivery_radius_km FLOAT DEFAULT 8.0;",
        f"{add_store_prefix}is_pilot BOOLEAN DEFAULT FALSE;",
        f"{add_store_prefix}pilot_tag VARCHAR(40);",
        f"{add_runner_prefix}is_pilot BOOLEAN DEFAULT FALSE;",
        f"{add_runner_prefix}pilot_tag VARCHAR(40);",
        f"{add_sp_prefix}is_pilot BOOLEAN DEFAULT FALSE;",
        f"{add_sp_prefix}pilot_tag VARCHAR(40);",
        f"{add_order_prefix}is_pilot BOOLEAN DEFAULT FALSE;",
        f"{add_order_prefix}pilot_tag VARCHAR(40);",
        f"{add_addr_prefix}is_deleted BOOLEAN DEFAULT FALSE;",
        f"{add_addr_prefix}deleted_at TIMESTAMP WITH TIME ZONE;",
        f"{add_order_prefix}delivery_recipient_name VARCHAR(100);",
        f"{add_order_prefix}delivery_phone VARCHAR(15);",
        f"{add_order_prefix}delivery_landmark VARCHAR(150);",
        f"{add_order_prefix}delivery_gram_panchayat VARCHAR(100);",
        f"{add_order_prefix}delivery_block VARCHAR(100);",
        f"{add_order_prefix}delivery_district VARCHAR(100);",
        f"{add_order_prefix}delivery_state VARCHAR(50);",
        f"{add_order_prefix}delivery_pincode VARCHAR(12);",
        f"{add_order_prefix}delivery_formatted_address TEXT;",
        f"{add_order_prefix}delivery_latitude FLOAT;",
        f"{add_order_prefix}delivery_longitude FLOAT;",
        f"{add_order_prefix}original_delivery_fee FLOAT;",
        f"{add_order_prefix}offer_tag VARCHAR(40);",
        """CREATE TABLE IF NOT EXISTS app_config (
            id INTEGER PRIMARY KEY,
            launch_offer_active BOOLEAN NOT NULL DEFAULT TRUE,
            launch_offer_end_date VARCHAR(64),
            platform_fee FLOAT NOT NULL DEFAULT 5.0,
            max_free_delivery_km FLOAT NOT NULL DEFAULT 3.0,
            first_order_free_min FLOAT NOT NULL DEFAULT 99.0,
            free_delivery_2km_min FLOAT NOT NULL DEFAULT 199.0,
            free_delivery_3km_min FLOAT NOT NULL DEFAULT 299.0,
            banner_badge VARCHAR(120) NOT NULL DEFAULT 'GRAND LAUNCH OFFER • LIMITED TIME',
            banner_headline VARCHAR(180) NOT NULL DEFAULT 'FREE Delivery on Your 1st Order (₹99+)',
            banner_subtext TEXT NOT NULL DEFAULT 'Plus FREE delivery on ₹199+ (within 2 km) & ₹299+ (up to 3 km) from your nearby local shops.',
            updated_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT CURRENT_TIMESTAMP
        );""",
        """CREATE TABLE IF NOT EXISTS platform_settings (
            key VARCHAR(64) PRIMARY KEY,
            value_json TEXT NOT NULL,
            updated_by VARCHAR(36),
            updated_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT CURRENT_TIMESTAMP
        );""",
    ]
    if is_pg:
        try:
            async with async_engine.begin() as conn:
                for stmt in migration_stmts:
                    await conn.execute(text(stmt))
        except Exception as exc:
            logger.debug("Batch schema migration notice; falling back per-statement: %s", exc)
            for stmt in migration_stmts:
                try:
                    async with async_engine.begin() as conn:
                        await conn.execute(text(stmt))
                except Exception as stmt_exc:
                    logger.debug("Schema migration notice: %s", stmt_exc)
    else:
        for stmt in migration_stmts:
            try:
                async with async_engine.begin() as conn:
                    await conn.execute(text(stmt))
            except Exception as exc:
                logger.debug("Schema migration notice: %s", exc)

    # 3d. Preserve previously approved/configured partner onboarding status across schema upgrades
    for backfill_stmt in (
        "UPDATE stores SET onboarding_submitted = TRUE WHERE onboarding_submitted IS NULL OR (onboarding_submitted = FALSE AND (is_approved = TRUE OR upi_id IS NOT NULL OR bank_account_info IS NOT NULL));",
        "UPDATE runners SET onboarding_submitted = TRUE WHERE onboarding_submitted = FALSE AND (is_approved = TRUE OR upi_id IS NOT NULL OR bank_account_info IS NOT NULL);",
        "UPDATE runners SET service_area_latitude = current_latitude, service_area_longitude = current_longitude WHERE service_area_latitude IS NULL AND current_latitude IS NOT NULL AND current_longitude IS NOT NULL;",
        "UPDATE addresses SET is_deleted = FALSE WHERE is_deleted IS NULL;",
    ):
        try:
            async with async_engine.begin() as conn:
                await conn.execute(text(backfill_stmt))
        except Exception as exc:
            logger.debug("Onboarding backfill notice: %s", exc)

    # 3e. Backfill immutable order delivery address snapshots & allow nullable delivery_address_id
    if is_pg:
        for pg_stmt in (
            "ALTER TABLE orders ALTER COLUMN delivery_address_id DROP NOT NULL;",
            "ALTER TABLE orders DROP CONSTRAINT IF EXISTS orders_delivery_address_id_fkey;",
            "ALTER TABLE orders ADD CONSTRAINT orders_delivery_address_id_fkey FOREIGN KEY (delivery_address_id) REFERENCES addresses(id) ON DELETE SET NULL;",
            """
            UPDATE orders o
            SET
                delivery_recipient_name = COALESCE(o.delivery_recipient_name, a.recipient_name),
                delivery_phone = COALESCE(o.delivery_phone, a.phone),
                delivery_village = COALESCE(o.delivery_village, a.village),
                delivery_landmark = COALESCE(o.delivery_landmark, a.landmark),
                delivery_gram_panchayat = COALESCE(o.delivery_gram_panchayat, a.panchayat),
                delivery_block = COALESCE(o.delivery_block, a.block),
                delivery_district = COALESCE(o.delivery_district, a.district),
                delivery_state = COALESCE(o.delivery_state, a.state),
                delivery_pincode = COALESCE(o.delivery_pincode, a.pin_code),
                delivery_latitude = COALESCE(o.delivery_latitude, a.latitude),
                delivery_longitude = COALESCE(o.delivery_longitude, a.longitude),
                delivery_formatted_address = COALESCE(
                    o.delivery_formatted_address,
                    NULLIF(
                        CONCAT_WS(', ',
                            NULLIF(BTRIM(COALESCE(a.village, '')), ''),
                            NULLIF(BTRIM(COALESCE(a.landmark, '')), ''),
                            NULLIF(BTRIM(COALESCE(a.block, '')), ''),
                            NULLIF(BTRIM(COALESCE(a.district, '')), ''),
                            NULLIF(BTRIM(COALESCE(a.pin_code, '')), '')
                        ),
                        ''
                    )
                )
            FROM addresses a
            WHERE o.delivery_address_id = a.id
              AND (o.delivery_formatted_address IS NULL OR o.delivery_latitude IS NULL OR o.delivery_longitude IS NULL);
            """,
        ):
            try:
                async with async_engine.begin() as conn:
                    await conn.execute(text(pg_stmt))
            except Exception as exc:
                logger.debug("Order address snapshot PG migration notice: %s", exc)
    else:
        try:
            async with async_engine.begin() as conn:
                await conn.execute(text("""
                    UPDATE orders
                    SET
                        delivery_recipient_name = COALESCE(delivery_recipient_name, (SELECT a.recipient_name FROM addresses a WHERE a.id = orders.delivery_address_id)),
                        delivery_phone = COALESCE(delivery_phone, (SELECT a.phone FROM addresses a WHERE a.id = orders.delivery_address_id)),
                        delivery_village = COALESCE(delivery_village, (SELECT a.village FROM addresses a WHERE a.id = orders.delivery_address_id)),
                        delivery_landmark = COALESCE(delivery_landmark, (SELECT a.landmark FROM addresses a WHERE a.id = orders.delivery_address_id)),
                        delivery_gram_panchayat = COALESCE(delivery_gram_panchayat, (SELECT a.panchayat FROM addresses a WHERE a.id = orders.delivery_address_id)),
                        delivery_block = COALESCE(delivery_block, (SELECT a.block FROM addresses a WHERE a.id = orders.delivery_address_id)),
                        delivery_district = COALESCE(delivery_district, (SELECT a.district FROM addresses a WHERE a.id = orders.delivery_address_id)),
                        delivery_state = COALESCE(delivery_state, (SELECT a.state FROM addresses a WHERE a.id = orders.delivery_address_id)),
                        delivery_pincode = COALESCE(delivery_pincode, (SELECT a.pin_code FROM addresses a WHERE a.id = orders.delivery_address_id)),
                        delivery_latitude = COALESCE(delivery_latitude, (SELECT a.latitude FROM addresses a WHERE a.id = orders.delivery_address_id)),
                        delivery_longitude = COALESCE(delivery_longitude, (SELECT a.longitude FROM addresses a WHERE a.id = orders.delivery_address_id)),
                        delivery_formatted_address = COALESCE(
                            delivery_formatted_address,
                            (SELECT trim(
                                COALESCE(a.village, '') ||
                                CASE WHEN a.landmark IS NOT NULL AND trim(a.landmark) != '' THEN ', ' || trim(a.landmark) ELSE '' END ||
                                CASE WHEN a.block IS NOT NULL AND trim(a.block) != '' THEN ', ' || trim(a.block) ELSE '' END ||
                                CASE WHEN a.district IS NOT NULL AND trim(a.district) != '' THEN ', ' || trim(a.district) ELSE '' END
                            ) FROM addresses a WHERE a.id = orders.delivery_address_id)
                        )
                    WHERE delivery_address_id IS NOT NULL
                      AND (delivery_formatted_address IS NULL OR delivery_latitude IS NULL OR delivery_longitude IS NULL);
                """))
        except Exception as exc:
            logger.debug("Order address snapshot SQLite backfill notice: %s", exc)

    # 3a. Preserve already settled / historical orders when introducing vendor deduction policy column
    try:
        added_policy_column = False
        async with async_engine.begin() as conn:
            if is_pg:
                col_chk = await conn.execute(
                    text(
                        "SELECT 1 FROM information_schema.columns "
                        "WHERE table_schema = 'public' AND table_name = 'orders' "
                        "AND column_name = 'deduction_policy_version';"
                    )
                )
                if not col_chk.first():
                    await conn.execute(text("ALTER TABLE orders ADD COLUMN IF NOT EXISTS deduction_policy_version VARCHAR(40);"))
                    added_policy_column = True
            else:
                await conn.execute(text("ALTER TABLE orders ADD COLUMN deduction_policy_version VARCHAR(40);"))
                added_policy_column = True
            if added_policy_column:
                await conn.execute(
                    text(
                        "UPDATE orders SET deduction_policy_version = 'legacy_exempt', "
                        "vendor_processing_deduction = 0.0, vendor_processing_gst = 0.0 "
                        "WHERE deduction_policy_version IS NULL AND (payment_status IN ('PAID', 'REFUNDED') OR status = 'DELIVERED');"
                    )
                )
    except Exception as exc:
        logger.debug("Schema migration notice (orders.deduction_policy_version): %s", exc)

    try:
        async with async_engine.begin() as conn:
            if async_engine.dialect.name == "sqlite":
                await conn.execute(text("ALTER TABLE runners ADD COLUMN last_location_updated_at TIMESTAMP;"))
            else:
                await conn.execute(text("ALTER TABLE runners ADD COLUMN IF NOT EXISTS last_location_updated_at TIMESTAMP WITH TIME ZONE;"))
    except Exception as exc:
        logger.debug("Schema migration notice (runners.last_location_updated_at): %s", exc)

    # 3b. Ensure otp_challenges table and all its columns exist
    otp_cols = [
        ("code", "VARCHAR(20)"),
        ("used", "BOOLEAN DEFAULT FALSE"),
        ("verified", "BOOLEAN DEFAULT FALSE"),
        ("delivery_status", "VARCHAR(50) DEFAULT 'delivered'"),
    ]
    for col_name, col_type in otp_cols:
        try:
            async with async_engine.begin() as conn:
                if async_engine.dialect.name == "sqlite":
                    await conn.execute(text(f"ALTER TABLE otp_challenges ADD COLUMN {col_name} {col_type};"))
                else:
                    await conn.execute(text(f"ALTER TABLE otp_challenges ADD COLUMN IF NOT EXISTS {col_name} {col_type};"))
        except Exception as exc:
            logger.debug("Schema migration notice (otp_challenges.%s): %s", col_name, exc)

    # 3c. Supabase PostgreSQL Row-Level Security (RLS) auto-enforcement across tables without RLS enabled yet
    if "postgresql" in settings.ASYNC_DATABASE_URL:
        rls_sweep_stmt = """
        DO $$
        DECLARE
            r RECORD;
        BEGIN
            FOR r IN (
                SELECT c.relname AS tablename
                FROM pg_class c
                JOIN pg_namespace n ON n.oid = c.relnamespace
                WHERE n.nspname = 'public' AND c.relkind = 'r' AND NOT c.relrowsecurity
            ) LOOP
                EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY;', r.tablename);
            END LOOP;

            IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN
                FOR r IN (
                    SELECT c.relname AS tablename
                    FROM pg_class c
                    JOIN pg_namespace n ON n.oid = c.relnamespace
                    WHERE n.nspname = 'public' AND c.relkind = 'r'
                      AND c.relname IN (
                          'return_requests', 'saved_card_tokens', 'cancellation_abuse_logs',
                          'partner_ledger_adjustments', 'partner_payouts', 'cod_cash_deposits',
                          'order_idempotency_keys', 'privacy_grievances', 'ai_conversation_usages'
                      )
                      AND NOT EXISTS (
                          SELECT 1 FROM pg_policies p
                          WHERE p.schemaname = 'public' AND p.tablename = c.relname
                      )
                ) LOOP
                    EXECUTE format(
                        'CREATE POLICY %I ON public.%I FOR ALL TO service_role USING (true) WITH CHECK (true);',
                        'service_role_all_' || r.tablename,
                        r.tablename
                    );
                END LOOP;
            END IF;

            IF to_regclass('public.app_config') IS NOT NULL THEN
                ALTER TABLE public.app_config ENABLE ROW LEVEL SECURITY;
                IF NOT EXISTS (
                    SELECT 1 FROM pg_policies
                    WHERE schemaname = 'public' AND tablename = 'app_config'
                      AND policyname = 'Public read app_config'
                ) THEN
                    CREATE POLICY "Public read app_config" ON public.app_config FOR SELECT USING (true);
                END IF;
                IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') AND NOT EXISTS (
                    SELECT 1 FROM pg_policies
                    WHERE schemaname = 'public' AND tablename = 'app_config'
                      AND policyname = 'service_role_all_app_config'
                ) THEN
                    CREATE POLICY "service_role_all_app_config" ON public.app_config FOR ALL TO service_role USING (true) WITH CHECK (true);
                END IF;
            END IF;
        END $$;
        """
        try:
            async with async_engine.begin() as conn:
                await conn.execute(text(rls_sweep_stmt))
            logger.info("Supabase PostgreSQL Row-Level Security (RLS) successfully verified on all public tables")
        except Exception as exc:
            logger.debug("RLS auto-enforcement notice: %s", exc)

    # 4. Seed Categories & A-to-Z verified Master Catalog + Restore persisted settings
    try:
        async with AsyncSessionLocal() as session:
            await ensure_categories_and_catalog_seeded(session)
            ps_row = (await session.execute(select(PlatformSetting).where(PlatformSetting.key == "platform_config"))).scalars().first()
            if ps_row and ps_row.value_json:
                from app.services.pricing_service import apply_persisted_platform_settings
                apply_persisted_platform_settings(json.loads(ps_row.value_json))
            cfg_row = (await session.execute(select(AppConfig).where(AppConfig.id == 1))).scalars().first()
            if cfg_row is None:
                from app.api.v1.app_config import DEFAULT_APP_CONFIG
                session.add(AppConfig(id=1, **DEFAULT_APP_CONFIG))
                await session.commit()
    except Exception as exc:
        logger.debug(str(exc))

    # Ensure Super Admin (9800000099) and Hub Manager (9800000098) always exist in DB
    async with AsyncSessionLocal() as session:
        adm_check = await session.execute(select(User).where(User.phone == "9800000099"))
        if not adm_check.scalars().first():
            session.add(User(
                id="usr_admin_01",
                phone="9800000099",
                name="GaonBazaar Super Admin",
                role="admin",
                preferred_language="en",
                is_active=True
            ))
        hub_check = await session.execute(select(User).where(User.phone == "9800000098"))
        if not hub_check.scalars().first():
            session.add(User(
                id="usr_hub_01",
                phone="9800000098",
                name="Minapur Hub Manager",
                role="hub_manager",
                preferred_language="hi",
                is_active=True
            ))
        await session.commit()

    migration_info = await ensure_20261204_migration_and_constraints(async_engine)
    audit_info = await run_db_consistency_audit(async_engine)
    logger.info(
        "[DB Migration 20261204] deactivated_dupes=%d radius_violations=%d rls_hardened=%s sb_mig_synced=%s",
        migration_info["deactivated_duplicate_payouts"],
        migration_info["runner_radius_violations"],
        migration_info["rls_policies_hardened"],
        migration_info["supabase_migrations_synced"],
    )
    logger.info(
        "[DB Consistency Audit] target=%s checks=%s counts=%s",
        audit_info["db_target"],
        audit_info["checks"],
        audit_info["counts"],
    )
    await _preprovision_play_reviewer_on_startup()
    await _preprovision_pilot_marketplace_on_startup()
    return audit_info

async def run_resilient_init_db(app: FastAPI):
    max_retries = 3
    retry_delay = 2
    for attempt in range(1, max_retries + 1):
        try:
            logger.info("Initializing database schema (attempt %d/%d)...", attempt, max_retries)
            audit_info = await init_db_and_seed()
            app.state.db_healthy = True
            app.state.db_error = None
            app.state.db_consistency = audit_info
            from app.services.bolo_provider_manager import get_provider_capabilities
            bolo_caps = get_provider_capabilities()
            logger.info(
                "[Bolo Startup] provider=%s tts_provider=%s uses_server_tts=%s sarvam_key=%s sarvam_model=%s sarvam_sr=%s sarvam_bitrate=%s sarvam_daily_char_cap=%s gemini_live=%s gemini_rest=%s gemini_model=%s groq=%s groq_model=%s groq_whisper=%s global_daily_turns=%s live_model=%s",
                bolo_caps.get("voice_provider"),
                bolo_caps.get("tts_provider"),
                bolo_caps.get("uses_server_tts"),
                bolo_caps.get("sarvam_key"),
                bolo_caps.get("sarvam_model"),
                bolo_caps.get("sarvam_sample_rate"),
                bolo_caps.get("sarvam_bitrate"),
                bolo_caps.get("sarvam_daily_char_cap"),
                bolo_caps.get("gemini_live_configured"),
                bolo_caps.get("gemini_rest_configured"),
                bolo_caps.get("gemini_model"),
                bolo_caps.get("groq_configured"),
                bolo_caps.get("groq_model"),
                bolo_caps.get("groq_whisper_configured"),
                settings.RESOLVED_BOLO_GLOBAL_DAILY_TURNS,
                settings.GEMINI_LIVE_MODEL,
            )
            logger.info("Database schema verified and admin accounts synchronized successfully.")
            return
        except Exception as exc:
            app.state.db_healthy = False
            app.state.db_error = str(exc)
            logger.warning("Database initialization attempt %d/%d encountered error: %s", attempt, max_retries, exc)
            if attempt < max_retries:
                await asyncio.sleep(retry_delay)
            else:
                logger.error(
                    "Database initialization could not complete during startup. "
                    "Web server will remain online to serve health checks and retry queries."
                )

@asynccontextmanager
async def lifespan(app: FastAPI):
    app.state.db_healthy = False
    app.state.db_error = None
    app.state.db_target = describe_sanitized_db_target()
    app.state.db_consistency = None
    logger.info(
        "[DB Target Startup] engine=%s provider=%s supabase_ref=%s matches_configured_supabase=%s",
        app.state.db_target["engine"],
        app.state.db_target["provider"],
        app.state.db_target["supabase_ref"],
        app.state.db_target["matches_configured_supabase"],
    )
    from app.services.sms import log_sanitized_sms_gateway_summary, close_sms_http_client
    from app.services.gemini_service import get_gemini_diagnostic
    from app.services.aadhaar_secure_qr import UidaiCertificateStore

    log_sanitized_sms_gateway_summary("Startup")
    cert_diag = UidaiCertificateStore.get_default().get_diagnostics()
    cert_labels = ", ".join(
        f"{c.get('source')}({str(c.get('not_valid_after') or '')[:10]})"
        for c in cert_diag["active_certificates"]
    ) or "none"
    logger.info(
        "[UIDAI Certs Startup] active=%d rejected=%d sources=[%s]",
        cert_diag["active_count"],
        cert_diag["rejected_count"],
        cert_labels,
    )
    gem_diag = get_gemini_diagnostic()
    logger.info(
        "[Gemini Startup] configured=%s model=%s transport=%s",
        gem_diag["configured"],
        gem_diag["model"],
        gem_diag["transport"],
    )
    
    if settings.TESTING:
        # In test environments, synchronously initialize schema and seed data
        await run_resilient_init_db(app)
        try:
            yield
        finally:
            await close_sms_http_client()
    else:
        # In production/staging, launch database initialization asynchronously in the background
        # so FastAPI immediately binds to $PORT and satisfies Render platform health checks
        init_task = asyncio.create_task(run_resilient_init_db(app))
        try:
            yield
        finally:
            if not init_task.done():
                init_task.cancel()
            await close_sms_http_client()

def validate_production_configuration(cfg) -> None:
    """Enforce fail-closed security and PostgreSQL requirements in production."""
    if str(getattr(cfg, "ENVIRONMENT", "")).lower() != "production":
        return
    secret_key = str(getattr(cfg, "SECRET_KEY", "") or "").strip()
    admin_api_key = str(getattr(cfg, "ADMIN_API_KEY", "") or "").strip()
    weak_placeholders = {"secret", "changeme", "default", "replace-me", "test-secret", "admin", "password"}
    if (
        not secret_key
        or secret_key.startswith("dev-insecure-")
        or secret_key.lower() in weak_placeholders
        or len(secret_key) < 16
    ):
        raise RuntimeError("Production JWT signing key is not configured securely")
    if (
        not admin_api_key
        or admin_api_key.startswith("dev-insecure-")
        or admin_api_key.lower() in weak_placeholders
        or len(admin_api_key) < 12
    ):
        raise RuntimeError("Production administrative API key is not configured securely")
    if secret_key == admin_api_key:
        raise RuntimeError("Production JWT signing key and administrative API key must be distinct")
    if getattr(cfg, "TESTING", False):
        raise RuntimeError("TESTING mode must not be enabled in production")

    raw_db_url = str(getattr(cfg, "DATABASE_URL", "") or "").strip()
    async_db_url = str(getattr(cfg, "ASYNC_DATABASE_URL", "") or "").strip()
    sync_db_url = str(getattr(cfg, "RESOLVED_SYNC_DATABASE_URL", "") or "").strip()
    if (
        not raw_db_url
        or "sqlite" in raw_db_url.lower()
        or "sqlite" in async_db_url.lower()
        or "sqlite" in sync_db_url.lower()
        or not async_db_url.startswith("postgresql")
        or not sync_db_url.startswith("postgresql")
    ):
        raise RuntimeError(
            "Production DATABASE_URL must point to PostgreSQL (Supabase); SQLite fallback is forbidden in production"
        )


is_prod = settings.ENVIRONMENT.lower() == "production"
validate_production_configuration(settings)

app = FastAPI(
    title=settings.PROJECT_NAME,
    version=settings.VERSION,
    lifespan=lifespan,
    docs_url=None if is_prod else "/docs",
    redoc_url=None if is_prod else "/redoc",
    openapi_url=None if is_prod else "/openapi.json"
)

prod_origins = [
    "https://apnagaonbazaar.in",
    "https://www.apnagaonbazaar.in",
    "https://dukaan.apnagaonbazaar.in",
    "https://mitra.apnagaonbazaar.in",
    "https://admin.apnagaonbazaar.in",
    "https://gaonbazaar-village.onrender.com",
]

dev_origins = prod_origins + [
    "http://localhost:3000",
    "http://localhost:3001",
    "http://localhost:3002",
    "http://localhost:3003",
    "http://localhost:5173",
    "http://localhost:8000",
    "http://127.0.0.1:3000",
    "http://127.0.0.1:5173",
    "http://127.0.0.1:8000",
]

app.add_middleware(
    CORSMiddleware,
    allow_origins=prod_origins if is_prod else dev_origins,
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


os.makedirs(CATALOG_IMAGES_DIR, exist_ok=True)
os.makedirs(UPLOAD_IMAGES_DIR, exist_ok=True)
app.mount("/static", StaticFiles(directory=STATIC_DIR), name="static")
app.mount("/product-images", StaticFiles(directory=CATALOG_IMAGES_DIR), name="product_images")

# Attach API routes
app.include_router(auth.router, prefix=settings.API_V1_STR)
app.include_router(addresses.router, prefix=settings.API_V1_STR)
app.include_router(stores.router, prefix=settings.API_V1_STR)
app.include_router(orders.router, prefix=settings.API_V1_STR)
app.include_router(ai.router, prefix=settings.API_V1_STR)
app.include_router(admin.router, prefix=settings.API_V1_STR)
app.include_router(support.router, prefix=settings.API_V1_STR)
app.include_router(payments.router, prefix=settings.API_V1_STR)
app.include_router(notifications.router, prefix=settings.API_V1_STR)
app.include_router(ration_lists.router, prefix=settings.API_V1_STR)
app.include_router(kyc.router, prefix=settings.API_V1_STR)
app.include_router(privacy.router, prefix=settings.API_V1_STR)
app.include_router(returns.router, prefix=settings.API_V1_STR)
app.include_router(app_config.router, prefix=settings.API_V1_STR)

@app.websocket("/ws/orders")
@app.websocket("/ws/{client_role}")
async def websocket_orders_endpoint(
    websocket: WebSocket,
    client_role: str = "all",
    token: Optional[str] = Query(None)
):
    await ws_manager.connect(websocket, role=client_role, token=token)
    try:
        while True:
            data = await websocket.receive_text()
            try:
                msg = json.loads(data)
                if msg.get("action") == "ping":
                    await websocket.send_text(json.dumps({"event": "pong"}))
            except Exception:
                pass
    except WebSocketDisconnect:
        ws_manager.disconnect(websocket)
    except Exception as exc:
        logger.debug("WS connection ended: %s", exc)
        ws_manager.disconnect(websocket)

@app.api_route("/", methods=["GET", "HEAD"])
async def root():
    return {
        "service": settings.PROJECT_NAME,
        "version": settings.VERSION,
        "pilot_location": f"{settings.PILOT_BLOCK}, {settings.PILOT_DISTRICT}, {settings.PILOT_STATE}",
        "max_delivery_radius_km": settings.MAX_DELIVERY_RADIUS_KM,
        "platform_fee": settings.PLATFORM_FEE,
        "cancel_window_seconds": settings.CUSTOMER_CANCEL_WINDOW_SECONDS,
        "docs_url": "/docs"
    }

@app.api_route("/health", methods=["GET", "HEAD"])
async def health():
    return {
        "status": "healthy",
        "service": settings.PROJECT_NAME,
        "version": settings.VERSION,
        "database": "connected" if getattr(app.state, "db_healthy", False) else "initializing",
        "commit": os.getenv("RENDER_GIT_COMMIT", "latest")
    }

@app.get("/health/db")
async def health_db():
    try:
        async with AsyncSessionLocal() as session:
            result = await session.execute(text("SELECT 1"))
            val = result.scalar()
            is_healthy = bool(getattr(app.state, "db_healthy", False))
            if not is_healthy and val == 1:
                try:
                    sp_check = await session.execute(text("SELECT vendor_price FROM store_products LIMIT 1"))
                    _ = sp_check.first()
                    app.state.db_healthy = True
                    is_healthy = True
                except Exception as probe_exc:
                    logger.warning("Schema readiness probe failed: %s", probe_exc)

        db_target = getattr(app.state, "db_target", None) or describe_sanitized_db_target()
        consistency = getattr(app.state, "db_consistency", None)
        if consistency is None and is_healthy:
            try:
                consistency = await run_db_consistency_audit(async_engine)
                app.state.db_consistency = consistency
            except Exception as audit_exc:
                logger.warning("Lazy consistency audit notice: %s", audit_exc)

        checks = (consistency or {}).get("checks") or {}
        return {
            "status": "connected",
            "database_engine": "postgresql" if "postgresql" in settings.ASYNC_DATABASE_URL else "sqlite",
            "ping": val == 1,
            "readiness": "ready" if is_healthy else "degraded",
            "schema_seeded": is_healthy,
            "db_target": db_target,
            "migration_20261204_verified": bool(checks.get("migration_20261204_ready", False)),
            "referential_consistency_ok": bool(checks.get("referential_consistency_ok", False)),
            "checks": checks,
        }
    except Exception as exc:
        logger.error("Health check database probe failed: %s", exc)
        return {
            "status": "disconnected",
            "readiness": "offline",
            "detail": "Database connection attempt failed"
        }

@app.post("/api/v1/system/seed-database")
async def seed_database(
    x_admin_key: Optional[str] = Header(None, alias="X-Admin-Key"),
    authorization: Optional[str] = Header(None)
):
    """
    Restricted maintenance endpoint to trigger schema sync and table verification.
    Requires authorized Admin credentials or X-Admin-Key.
    """
    is_authorized = False
    if x_admin_key and secrets.compare_digest(x_admin_key.strip(), settings.ADMIN_API_KEY.strip()):
        is_authorized = True
    elif authorization and authorization.startswith("Bearer "):
        token = authorization.split("Bearer ", 1)[1]
        try:
            from app.core.security import decode_access_token
            payload = decode_access_token(token)
            if payload and payload.get("role") in ("admin", "super_admin"):
                is_authorized = True
        except Exception:
            pass

    if not is_authorized:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Forbidden: Administrative maintenance access required to verify database schema"
        )

    try:
        audit_info = await init_db_and_seed(force_full=True)
        app.state.db_healthy = True
        app.state.db_error = None
        app.state.db_consistency = audit_info
        return {"status": "success", "message": "Database schema verified successfully"}
    except Exception as exc:
        app.state.db_healthy = False
        app.state.db_error = str(exc)
        logger.error("Manual seed-database error: %s", exc, exc_info=True)
        return {"status": "error", "message": "Database verification encountered an internal error"}
