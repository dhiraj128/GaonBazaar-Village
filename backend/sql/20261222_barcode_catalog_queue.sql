-- Additive idempotent migration: Rs 0 Barcode Catalog Overhaul + Pending Catalog Queue
-- Safe to run multiple times on PostgreSQL / Supabase.

ALTER TABLE public.global_catalog
    ADD COLUMN IF NOT EXISTS sku_barcode_normalized VARCHAR(32),
    ADD COLUMN IF NOT EXISTS pack_size VARCHAR(64),
    ADD COLUMN IF NOT EXISTS is_catalog_verified BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS barcode_source VARCHAR(40),
    ADD COLUMN IF NOT EXISTS image_cached_at TIMESTAMP WITH TIME ZONE;

-- Backfill normalized numeric barcode keys for existing barcode rows (keeps internal GB-* SKUs null)
UPDATE public.global_catalog
SET sku_barcode_normalized = regexp_replace(sku_barcode, '\D+', '', 'g')
WHERE sku_barcode IS NOT NULL
  AND sku_barcode_normalized IS NULL
  AND regexp_replace(sku_barcode, '\D+', '', 'g') ~ '^\d{8,14}$';

-- Unique partial index on normalized barcode (ignores NULL so non-barcode items remain unrestricted)
CREATE UNIQUE INDEX IF NOT EXISTS uq_global_catalog_sku_barcode_norm
    ON public.global_catalog (sku_barcode_normalized)
    WHERE sku_barcode_normalized IS NOT NULL;

-- Separate queue for vendor-submitted missing barcodes (distinct from Pricing Approval Queue)
CREATE TABLE IF NOT EXISTS public.pending_catalog_submissions (
    id VARCHAR(36) PRIMARY KEY,
    barcode_normalized VARCHAR(32) NOT NULL,
    raw_barcode VARCHAR(64),
    submitted_by_store_id VARCHAR(36) REFERENCES public.stores(id) ON DELETE SET NULL,
    submitted_by_user_id VARCHAR(36),
    name_en VARCHAR(150) NOT NULL,
    name_hi VARCHAR(150),
    brand VARCHAR(80),
    category_key VARCHAR(60),
    pack_size VARCHAR(64),
    reference_mrp DOUBLE PRECISION,
    image_url VARCHAR(500),
    status VARCHAR(24) NOT NULL DEFAULT 'pending'
        CHECK (status IN ('pending', 'published', 'dismissed')),
    published_catalog_id VARCHAR(50),
    reviewed_by VARCHAR(36),
    reviewed_at TIMESTAMP WITH TIME ZONE,
    created_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_pending_catalog_submissions_bc_status
    ON public.pending_catalog_submissions (barcode_normalized, status);

ALTER TABLE public.pending_catalog_submissions ENABLE ROW LEVEL SECURITY;
DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_policies
        WHERE schemaname = 'public'
          AND tablename = 'pending_catalog_submissions'
          AND policyname = 'service_role_all_pending_catalog_submissions'
    ) THEN
        CREATE POLICY service_role_all_pending_catalog_submissions
            ON public.pending_catalog_submissions
            FOR ALL TO service_role
            USING (true)
            WITH CHECK (true);
    END IF;
END $$;

-- Ensure public-read / service-role-write `global-catalog` bucket exists in Supabase Storage
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES ('global-catalog', 'global-catalog', TRUE, 5242880, ARRAY['image/jpeg', 'image/png', 'image/webp'])
ON CONFLICT (id) DO NOTHING;
