-- Refunds, Settlements, Responsibility, Consecutive Abusive Cancellation & RLS Hardening (2026-12-07)
-- Idempotent PostgreSQL / Supabase migration synchronized with backend SQLAlchemy models and startup checks.

ALTER TABLE public.users ADD COLUMN IF NOT EXISTS consecutive_abusive_cancels INTEGER NOT NULL DEFAULT 0;
ALTER TABLE public.users ADD COLUMN IF NOT EXISTS cod_disabled BOOLEAN NOT NULL DEFAULT FALSE;
ALTER TABLE public.users ADD COLUMN IF NOT EXISTS cod_disabled_reason VARCHAR(255);
ALTER TABLE public.users ADD COLUMN IF NOT EXISTS cod_disabled_at TIMESTAMPTZ;
ALTER TABLE public.users ADD COLUMN IF NOT EXISTS ordering_restricted BOOLEAN NOT NULL DEFAULT FALSE;
ALTER TABLE public.users ADD COLUMN IF NOT EXISTS ordering_restriction_type VARCHAR(30) NOT NULL DEFAULT 'NONE';
ALTER TABLE public.users ADD COLUMN IF NOT EXISTS ordering_restriction_reason TEXT;
ALTER TABLE public.users ADD COLUMN IF NOT EXISTS ordering_restricted_until TIMESTAMPTZ;
ALTER TABLE public.users ADD COLUMN IF NOT EXISTS last_cancel_warning_at TIMESTAMPTZ;
ALTER TABLE public.users ADD COLUMN IF NOT EXISTS warnings_count INTEGER NOT NULL DEFAULT 0;

ALTER TABLE public.orders ADD COLUMN IF NOT EXISTS runner_cancel_compensation DOUBLE PRECISION NOT NULL DEFAULT 0.0;
ALTER TABLE public.orders ADD COLUMN IF NOT EXISTS responsibility VARCHAR(30);
ALTER TABLE public.orders ADD COLUMN IF NOT EXISTS cancel_reason_code VARCHAR(60);
ALTER TABLE public.orders ADD COLUMN IF NOT EXISTS is_abusive_cancel BOOLEAN NOT NULL DEFAULT FALSE;

ALTER TABLE public.return_requests ADD COLUMN IF NOT EXISTS complaint_subtype VARCHAR(40);
ALTER TABLE public.return_requests ADD COLUMN IF NOT EXISTS responsibility VARCHAR(30);
ALTER TABLE public.return_requests ADD COLUMN IF NOT EXISTS responsibility_notes TEXT;
ALTER TABLE public.return_requests ADD COLUMN IF NOT EXISTS responsibility_decided_by VARCHAR(36);
ALTER TABLE public.return_requests ADD COLUMN IF NOT EXISTS responsibility_decided_at TIMESTAMPTZ;
ALTER TABLE public.return_requests ADD COLUMN IF NOT EXISTS runner_compensation_amount DOUBLE PRECISION NOT NULL DEFAULT 0.0;
ALTER TABLE public.return_requests ADD COLUMN IF NOT EXISTS refund_status VARCHAR(30);
ALTER TABLE public.return_requests ADD COLUMN IF NOT EXISTS gateway_refund_id VARCHAR(100);
ALTER TABLE public.return_requests ADD COLUMN IF NOT EXISTS refund_method VARCHAR(40);
ALTER TABLE public.return_requests ADD COLUMN IF NOT EXISTS refund_timeline VARCHAR(120);
ALTER TABLE public.return_requests ADD COLUMN IF NOT EXISTS refunded_at TIMESTAMPTZ;

ALTER TABLE public.refunds ADD COLUMN IF NOT EXISTS return_request_id VARCHAR(36);
ALTER TABLE public.refunds ADD COLUMN IF NOT EXISTS refund_scope VARCHAR(30) DEFAULT 'FULL';
ALTER TABLE public.refunds ADD COLUMN IF NOT EXISTS refund_method VARCHAR(40);
ALTER TABLE public.refunds ADD COLUMN IF NOT EXISTS source_payment_id VARCHAR(100);
ALTER TABLE public.refunds ADD COLUMN IF NOT EXISTS initiated_by VARCHAR(36);
ALTER TABLE public.refunds ADD COLUMN IF NOT EXISTS approved_by VARCHAR(36);
ALTER TABLE public.refunds ADD COLUMN IF NOT EXISTS timeline_note VARCHAR(160);
ALTER TABLE public.refunds ADD COLUMN IF NOT EXISTS failure_reason TEXT;
ALTER TABLE public.refunds ADD COLUMN IF NOT EXISTS processed_at TIMESTAMPTZ;

ALTER TABLE public.notifications ADD COLUMN IF NOT EXISTS title_hi VARCHAR(200);
ALTER TABLE public.notifications ADD COLUMN IF NOT EXISTS body_hi TEXT;
ALTER TABLE public.notifications ADD COLUMN IF NOT EXISTS reference_type VARCHAR(40);
ALTER TABLE public.notifications ADD COLUMN IF NOT EXISTS reference_id VARCHAR(64);

ALTER TABLE public.audit_logs ADD COLUMN IF NOT EXISTS actor_name VARCHAR(120);
ALTER TABLE public.audit_logs ADD COLUMN IF NOT EXISTS metadata_json TEXT;

CREATE TABLE IF NOT EXISTS public.cancellation_abuse_logs (
    id VARCHAR(36) PRIMARY KEY,
    user_id VARCHAR(36) NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
    order_id VARCHAR(36) REFERENCES public.orders(id),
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
    expires_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.partner_ledger_adjustments (
    id VARCHAR(36) PRIMARY KEY,
    partner_type VARCHAR(20) NOT NULL,
    partner_id VARCHAR(36) NOT NULL,
    user_id VARCHAR(36) REFERENCES public.users(id),
    order_id VARCHAR(36) REFERENCES public.orders(id),
    return_request_id VARCHAR(36),
    refund_id VARCHAR(36),
    adjustment_type VARCHAR(50) NOT NULL,
    amount DOUBLE PRECISION NOT NULL,
    responsibility VARCHAR(30),
    status VARCHAR(30) NOT NULL DEFAULT 'ACTIVE',
    settled_payout_id VARCHAR(36),
    reason VARCHAR(255),
    notes TEXT,
    actor_id VARCHAR(36),
    actor_role VARCHAR(20),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_cancel_abuse_user_created ON public.cancellation_abuse_logs (user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_partner_adj_partner ON public.partner_ledger_adjustments (partner_type, partner_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_refunds_return_request_id ON public.refunds (return_request_id);

-- Fix is_super_admin() to include 'admin' role alongside 'super_admin'
CREATE OR REPLACE FUNCTION public.is_super_admin() RETURNS BOOLEAN AS $$
BEGIN
  RETURN (
    (auth.jwt() ->> 'role') IN ('admin', 'super_admin', 'SUPER_ADMIN', 'service_role')
    OR EXISTS (
      SELECT 1 FROM public.users u
      WHERE u.id = auth.uid()::text AND u.role IN ('admin', 'super_admin', 'SUPER_ADMIN')
    )
  );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

CREATE TABLE IF NOT EXISTS public.privacy_grievances (
    id VARCHAR(36) PRIMARY KEY,
    reference_number VARCHAR(40) UNIQUE NOT NULL,
    user_id VARCHAR(36) NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
    category VARCHAR(60) NOT NULL DEFAULT 'PRIVACY_CONCERN',
    subject VARCHAR(160) NOT NULL,
    description TEXT NOT NULL,
    contact_email VARCHAR(120),
    status VARCHAR(30) NOT NULL DEFAULT 'SUBMITTED',
    resolution_notes TEXT,
    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.partner_payouts (
    id VARCHAR(36) PRIMARY KEY,
    partner_type VARCHAR(20) NOT NULL,
    partner_id VARCHAR(36) NOT NULL,
    recipient_user_id VARCHAR(36),
    recipient_name VARCHAR(150) NOT NULL,
    amount DOUBLE PRECISION NOT NULL,
    payment_method VARCHAR(30) NOT NULL,
    transaction_reference VARCHAR(100) UNIQUE NOT NULL,
    payment_date TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    admin_id VARCHAR(36),
    admin_name VARCHAR(100),
    notes TEXT,
    created_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.cod_cash_deposits (
    id VARCHAR(36) PRIMARY KEY,
    runner_id VARCHAR(36) NOT NULL REFERENCES public.runners(id),
    runner_name VARCHAR(100),
    amount DOUBLE PRECISION NOT NULL,
    receipt_reference VARCHAR(100) UNIQUE NOT NULL,
    admin_id VARCHAR(36),
    admin_name VARCHAR(100),
    notes TEXT,
    deposited_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.order_idempotency_keys (
    id VARCHAR(36) PRIMARY KEY,
    customer_id VARCHAR(36) NOT NULL REFERENCES public.users(id),
    idempotency_key VARCHAR(128) NOT NULL,
    order_id VARCHAR(36) NOT NULL REFERENCES public.orders(id),
    created_at TIMESTAMPTZ DEFAULT NOW(),
    CONSTRAINT uq_customer_order_idempotency UNIQUE (customer_id, idempotency_key)
);

CREATE TABLE IF NOT EXISTS public.revoked_tokens (
    token_hash VARCHAR(64) PRIMARY KEY,
    user_id VARCHAR(36),
    expires_at TIMESTAMPTZ,
    revoked_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Enforce RLS & service_role policies on all newer / previously policy-less tables
ALTER TABLE IF EXISTS public.return_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE IF EXISTS public.saved_card_tokens ENABLE ROW LEVEL SECURITY;
ALTER TABLE IF EXISTS public.cancellation_abuse_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE IF EXISTS public.partner_ledger_adjustments ENABLE ROW LEVEL SECURITY;
ALTER TABLE IF EXISTS public.partner_payouts ENABLE ROW LEVEL SECURITY;
ALTER TABLE IF EXISTS public.cod_cash_deposits ENABLE ROW LEVEL SECURITY;
ALTER TABLE IF EXISTS public.order_idempotency_keys ENABLE ROW LEVEL SECURITY;
ALTER TABLE IF EXISTS public.privacy_grievances ENABLE ROW LEVEL SECURITY;
ALTER TABLE IF EXISTS public.categories ENABLE ROW LEVEL SECURITY;

DO $$
DECLARE
    tbl TEXT;
BEGIN
    FOREACH tbl IN ARRAY ARRAY[
        'return_requests',
        'saved_card_tokens',
        'cancellation_abuse_logs',
        'partner_ledger_adjustments',
        'partner_payouts',
        'cod_cash_deposits',
        'order_idempotency_keys',
        'privacy_grievances'
    ]
    LOOP
        IF to_regclass('public.' || tbl) IS NOT NULL THEN
            EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I;', tbl || '_service_role_all', tbl);
            EXECUTE format('CREATE POLICY %I ON public.%I FOR ALL TO service_role USING (true) WITH CHECK (true);', tbl || '_service_role_all', tbl);
        END IF;
    END LOOP;
END $$;

DROP POLICY IF EXISTS "categories_public_read" ON public.categories;
CREATE POLICY "categories_public_read" ON public.categories FOR SELECT TO anon, authenticated USING (true);
DROP POLICY IF EXISTS "categories_service_role_all" ON public.categories;
CREATE POLICY "categories_service_role_all" ON public.categories FOR ALL TO service_role USING (true) WITH CHECK (true);
