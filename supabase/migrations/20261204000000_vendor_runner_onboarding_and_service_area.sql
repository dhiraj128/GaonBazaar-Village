-- ==============================================================================
-- GaonBazaar Vendor & Runner Onboarding, Service Area, Token Revocation & Payout Deduplication
-- ==============================================================================

-- 1. Vendor store onboarding metadata
ALTER TABLE IF EXISTS public.stores
  ADD COLUMN IF NOT EXISTS onboarding_submitted BOOLEAN DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS panchayat VARCHAR(100),
  ADD COLUMN IF NOT EXISTS state VARCHAR(50),
  ADD COLUMN IF NOT EXISTS pin_code VARCHAR(12),
  ADD COLUMN IF NOT EXISTS fssai_license VARCHAR(40),
  ADD COLUMN IF NOT EXISTS gst_number VARCHAR(30);

-- 2. Runner independent service-area columns (strictly separate from live GPS)
ALTER TABLE IF EXISTS public.runners
  ADD COLUMN IF NOT EXISTS onboarding_submitted BOOLEAN DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS service_area_latitude DOUBLE PRECISION,
  ADD COLUMN IF NOT EXISTS service_area_longitude DOUBLE PRECISION,
  ADD COLUMN IF NOT EXISTS service_area_village VARCHAR(120),
  ADD COLUMN IF NOT EXISTS service_area_panchayat VARCHAR(120),
  ADD COLUMN IF NOT EXISTS service_area_block VARCHAR(100),
  ADD COLUMN IF NOT EXISTS service_area_district VARCHAR(100),
  ADD COLUMN IF NOT EXISTS service_area_state VARCHAR(60),
  ADD COLUMN IF NOT EXISTS service_area_pin_code VARCHAR(12),
  ADD COLUMN IF NOT EXISTS service_radius_km DOUBLE PRECISION DEFAULT 8.0;

-- Preserve existing approved/configured partner accounts safely across upgrades
UPDATE public.stores
SET onboarding_submitted = TRUE
WHERE onboarding_submitted IS NULL
   OR (onboarding_submitted = FALSE AND (is_approved = TRUE OR upi_id IS NOT NULL OR bank_account_info IS NOT NULL));

UPDATE public.runners
SET onboarding_submitted = TRUE
WHERE onboarding_submitted = FALSE
  AND (is_approved = TRUE OR upi_id IS NOT NULL OR bank_account_info IS NOT NULL);

UPDATE public.runners
SET service_area_latitude = current_latitude,
    service_area_longitude = current_longitude
WHERE service_area_latitude IS NULL
  AND current_latitude IS NOT NULL
  AND current_longitude IS NOT NULL;

-- 3. Persistent revoked JWT table
CREATE TABLE IF NOT EXISTS public.revoked_tokens (
  token_hash VARCHAR(64) PRIMARY KEY,
  user_id VARCHAR(36),
  expires_at TIMESTAMPTZ,
  revoked_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_revoked_tokens_user_id ON public.revoked_tokens (user_id);

ALTER TABLE IF EXISTS public.revoked_tokens ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "service_role_revoked_tokens_all" ON public.revoked_tokens;
CREATE POLICY "service_role_revoked_tokens_all" ON public.revoked_tokens
  FOR ALL TO service_role USING (true) WITH CHECK (true);

-- 4. Payout accounts deduplication & RLS hardening
ALTER TABLE IF EXISTS public.payout_accounts ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "service_role_payout_accounts_all" ON public.payout_accounts;
CREATE POLICY "service_role_payout_accounts_all" ON public.payout_accounts
  FOR ALL TO service_role USING (true) WITH CHECK (true);

DROP POLICY IF EXISTS "users_own_payout_accounts_select" ON public.payout_accounts;
CREATE POLICY "users_own_payout_accounts_select" ON public.payout_accounts
  FOR SELECT TO authenticated
  USING (user_id = auth.uid()::text OR public.is_super_admin());

WITH ranked_payouts AS (
  SELECT id,
         ROW_NUMBER() OVER (PARTITION BY user_id ORDER BY updated_at DESC NULLS LAST, created_at DESC NULLS LAST, id DESC) AS rn
  FROM public.payout_accounts
  WHERE is_active = TRUE
)
UPDATE public.payout_accounts p
SET is_active = FALSE
FROM ranked_payouts r
WHERE p.id = r.id
  AND r.rn > 1;

CREATE UNIQUE INDEX IF NOT EXISTS uq_active_payout_account_per_user
  ON public.payout_accounts (user_id)
  WHERE is_active = TRUE;
