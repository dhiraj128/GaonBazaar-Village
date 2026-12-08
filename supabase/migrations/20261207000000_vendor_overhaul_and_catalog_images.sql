-- Migration: Vendor Overhaul & Catalog Images Cleanup (Local staging file only; apply explicitly during maintenance)
ALTER TABLE IF EXISTS public.stores ADD COLUMN IF NOT EXISTS gst_verification_status VARCHAR(40);
ALTER TABLE IF EXISTS public.stores ADD COLUMN IF NOT EXISTS operating_hours_json TEXT;
ALTER TABLE IF EXISTS public.store_products ADD COLUMN IF NOT EXISTS subcategory VARCHAR(80);
ALTER TABLE IF EXISTS public.store_products ADD COLUMN IF NOT EXISTS brand VARCHAR(80);
ALTER TABLE IF EXISTS public.store_products ADD COLUMN IF NOT EXISTS variant VARCHAR(100);
ALTER TABLE IF EXISTS public.store_products ADD COLUMN IF NOT EXISTS sku_barcode VARCHAR(64);
ALTER TABLE IF EXISTS public.store_products ADD COLUMN IF NOT EXISTS approval_status VARCHAR(30) DEFAULT 'APPROVED';
ALTER TABLE IF EXISTS public.store_products ADD COLUMN IF NOT EXISTS submitted_by_vendor_id VARCHAR(36);
ALTER TABLE IF EXISTS public.store_products ADD COLUMN IF NOT EXISTS admin_review_notes TEXT;
ALTER TABLE IF EXISTS public.store_products ADD COLUMN IF NOT EXISTS image_status VARCHAR(30) DEFAULT 'VERIFIED';
ALTER TABLE IF EXISTS public.store_products ADD COLUMN IF NOT EXISTS image_source VARCHAR(50) DEFAULT 'master_catalog';
ALTER TABLE IF EXISTS public.store_products ADD COLUMN IF NOT EXISTS is_master_linked BOOLEAN DEFAULT FALSE;
ALTER TABLE IF EXISTS public.global_catalog ADD COLUMN IF NOT EXISTS subcategory VARCHAR(80);
ALTER TABLE IF EXISTS public.global_catalog ADD COLUMN IF NOT EXISTS brand VARCHAR(80);
ALTER TABLE IF EXISTS public.global_catalog ADD COLUMN IF NOT EXISTS variant VARCHAR(100);
ALTER TABLE IF EXISTS public.global_catalog ADD COLUMN IF NOT EXISTS permitted_variants TEXT;
ALTER TABLE IF EXISTS public.global_catalog ADD COLUMN IF NOT EXISTS sku_barcode VARCHAR(64);
ALTER TABLE IF EXISTS public.global_catalog ADD COLUMN IF NOT EXISTS aliases TEXT;
ALTER TABLE IF EXISTS public.global_catalog ADD COLUMN IF NOT EXISTS image_verified BOOLEAN DEFAULT TRUE;
ALTER TABLE IF EXISTS public.global_catalog ADD COLUMN IF NOT EXISTS image_source VARCHAR(50) DEFAULT 'master_catalog';
ALTER TABLE IF EXISTS public.global_catalog ADD COLUMN IF NOT EXISTS is_active BOOLEAN DEFAULT TRUE;

CREATE INDEX IF NOT EXISTS idx_global_catalog_sku_barcode ON public.global_catalog (sku_barcode);
CREATE INDEX IF NOT EXISTS idx_store_products_sku_barcode ON public.store_products (store_id, sku_barcode);

-- Replace stale Unsplash / mismatched image URLs in global_catalog & store_products with verified catalog paths
UPDATE public.global_catalog
SET image_url = 'https://vxewgvrjhjpntfvsmuez.supabase.co/storage/v1/object/public/product-images/' || id || '.jpg',
    image_verified = TRUE,
    image_source = 'master_catalog'
WHERE image_url LIKE '%images.unsplash.com%'
  AND id IN ('cat_atta', 'cat_mustard_oil', 'cat_milk', 'cat_sugar', 'cat_salt', 'cat_tea', 'cat_rice', 'cat_toor_dal', 'cat_potato', 'cat_onion', 'cat_tomato', 'cat_green_chili', 'cat_led_bulb', 'cat_pooja_agarbatti');

UPDATE public.global_catalog
SET image_url = '/product-images/' || id || '.jpg',
    image_verified = TRUE,
    image_source = 'master_catalog'
WHERE id IN ('cat_biscuits', 'cat_notebook');

UPDATE public.store_products sp
SET image_url = gc.image_url,
    image_status = 'VERIFIED',
    image_source = 'master_catalog',
    is_master_linked = TRUE
FROM public.global_catalog gc
WHERE sp.global_product_id = gc.id
  AND (sp.image_url LIKE '%images.unsplash.com%' OR sp.global_product_id IN ('cat_biscuits', 'cat_notebook'));
