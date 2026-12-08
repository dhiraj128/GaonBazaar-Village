-- Dynamic Store-Based Delivery Coverage & Pilot Cohort Isolation
-- Idempotent PostgreSQL / Supabase migration

ALTER TABLE public.users ADD COLUMN IF NOT EXISTS is_pilot BOOLEAN NOT NULL DEFAULT FALSE;
ALTER TABLE public.users ADD COLUMN IF NOT EXISTS pilot_tag VARCHAR(40);

ALTER TABLE public.stores ADD COLUMN IF NOT EXISTS delivery_radius_km DOUBLE PRECISION DEFAULT 8.0;
ALTER TABLE public.stores ADD COLUMN IF NOT EXISTS is_pilot BOOLEAN NOT NULL DEFAULT FALSE;
ALTER TABLE public.stores ADD COLUMN IF NOT EXISTS pilot_tag VARCHAR(40);
ALTER TABLE public.stores ALTER COLUMN block SET DEFAULT '';
ALTER TABLE public.stores ALTER COLUMN district SET DEFAULT '';

ALTER TABLE public.addresses ALTER COLUMN block SET DEFAULT '';
ALTER TABLE public.addresses ALTER COLUMN district SET DEFAULT '';
ALTER TABLE public.addresses ALTER COLUMN state SET DEFAULT '';

ALTER TABLE public.runners ADD COLUMN IF NOT EXISTS is_pilot BOOLEAN NOT NULL DEFAULT FALSE;
ALTER TABLE public.runners ADD COLUMN IF NOT EXISTS pilot_tag VARCHAR(40);
ALTER TABLE public.runners DROP CONSTRAINT IF EXISTS chk_runners_service_radius_max_8km;
ALTER TABLE public.runners ADD CONSTRAINT chk_runners_service_radius_valid
  CHECK (service_radius_km IS NULL OR (service_radius_km > 0 AND service_radius_km <= 50.0));

ALTER TABLE public.store_products ADD COLUMN IF NOT EXISTS is_pilot BOOLEAN NOT NULL DEFAULT FALSE;
ALTER TABLE public.store_products ADD COLUMN IF NOT EXISTS pilot_tag VARCHAR(40);

ALTER TABLE public.orders ADD COLUMN IF NOT EXISTS is_pilot BOOLEAN NOT NULL DEFAULT FALSE;
ALTER TABLE public.orders ADD COLUMN IF NOT EXISTS pilot_tag VARCHAR(40);

CREATE TABLE IF NOT EXISTS public.platform_settings (
    key VARCHAR(64) PRIMARY KEY,
    value_json TEXT NOT NULL,
    updated_by VARCHAR(36),
    updated_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX IF NOT EXISTS idx_users_is_pilot ON public.users (is_pilot);
CREATE INDEX IF NOT EXISTS idx_stores_is_pilot ON public.stores (is_pilot);
CREATE INDEX IF NOT EXISTS idx_runners_is_pilot ON public.runners (is_pilot);
CREATE INDEX IF NOT EXISTS idx_store_products_is_pilot ON public.store_products (is_pilot);
CREATE INDEX IF NOT EXISTS idx_orders_is_pilot ON public.orders (is_pilot);

ALTER TABLE IF EXISTS public.platform_settings ENABLE ROW LEVEL SECURITY;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN
    DROP POLICY IF EXISTS "service_role_all_platform_settings" ON public.platform_settings;
    CREATE POLICY "service_role_all_platform_settings" ON public.platform_settings
      FOR ALL TO service_role USING (true) WITH CHECK (true);
  END IF;
END $$;
