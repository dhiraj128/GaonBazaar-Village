-- Additive idempotent migration: single-source-of-truth pricing, category_markup_rules & hybrid approval queue
-- Safe to run multiple times on PostgreSQL / Supabase.

CREATE TABLE IF NOT EXISTS public.category_markup_rules (
    id VARCHAR(60) PRIMARY KEY,
    category_key VARCHAR(60) UNIQUE NOT NULL,
    category_id VARCHAR(60) UNIQUE,
    display_name VARCHAR(100) NOT NULL,
    mrp_mode VARCHAR(16) NOT NULL DEFAULT 'optional'
        CHECK (mrp_mode IN ('required', 'optional', 'hidden')),
    allow_below_mrp_markup BOOLEAN NOT NULL DEFAULT FALSE,
    min_mrp_gap NUMERIC(10, 2) NOT NULL DEFAULT 20.00,
    slabs_json TEXT NOT NULL DEFAULT '[]',
    review_mode VARCHAR(16) NOT NULL DEFAULT 'flagged'
        CHECK (review_mode IN ('auto', 'flagged', 'always')),
    review_price_threshold NUMERIC(10, 2),
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    updated_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT NOW()
);

ALTER TABLE public.category_markup_rules
    ADD COLUMN IF NOT EXISTS review_mode VARCHAR(16) NOT NULL DEFAULT 'flagged',
    ADD COLUMN IF NOT EXISTS review_price_threshold NUMERIC(10, 2);

CREATE INDEX IF NOT EXISTS idx_category_markup_rules_key
    ON public.category_markup_rules (category_key);

ALTER TABLE public.stores
    ADD COLUMN IF NOT EXISTS require_full_product_review BOOLEAN NOT NULL DEFAULT FALSE;

ALTER TABLE public.store_products
    ADD COLUMN IF NOT EXISTS platform_markup DOUBLE PRECISION,
    ADD COLUMN IF NOT EXISTS admin_markup_override DOUBLE PRECISION,
    ADD COLUMN IF NOT EXISTS effective_markup DOUBLE PRECISION,
    ADD COLUMN IF NOT EXISTS display_price DOUBLE PRECISION,
    ADD COLUMN IF NOT EXISTS review_reason VARCHAR(64),
    ADD COLUMN IF NOT EXISTS rejection_reason TEXT,
    ADD COLUMN IF NOT EXISTS reviewed_by VARCHAR(36),
    ADD COLUMN IF NOT EXISTS reviewed_at TIMESTAMP WITH TIME ZONE;

ALTER TABLE public.order_items
    ADD COLUMN IF NOT EXISTS platform_markup DOUBLE PRECISION,
    ADD COLUMN IF NOT EXISTS admin_markup_override DOUBLE PRECISION,
    ADD COLUMN IF NOT EXISTS effective_markup DOUBLE PRECISION,
    ADD COLUMN IF NOT EXISTS display_price DOUBLE PRECISION;

-- Seed all 13 initial pricing & review rules mapped to the 21 live DB categories + 5 future rule keys.
INSERT INTO public.category_markup_rules
    (id, category_key, category_id, display_name, mrp_mode, allow_below_mrp_markup, min_mrp_gap, slabs_json, review_mode, review_price_threshold, is_active, updated_at)
VALUES
    -- Rule 1: Packaged FMCG, Snacks, Sealed Branded Grocery, Packaged Dairy & Beverages
    ('snacks', 'snacks', 'Snacks', 'Packaged Snacks & FMCG', 'required', TRUE, 20.00, '[{"min_price":0,"max_price":null,"markup_rupees":2}]', 'flagged', NULL, TRUE, NOW()),
    ('grocery', 'grocery', 'Grocery', 'Grocery & Branded Packaged Staples', 'required', TRUE, 20.00, '[{"min_price":0,"max_price":null,"markup_rupees":2}]', 'flagged', NULL, TRUE, NOW()),
    ('dairy', 'dairy', 'Dairy', 'Dairy & Packaged Beverages', 'required', TRUE, 20.00, '[{"min_price":0,"max_price":null,"markup_rupees":2}]', 'flagged', NULL, TRUE, NOW()),
    ('cleaning', 'cleaning', 'Cleaning', 'Cleaning Products (Packaged)', 'required', TRUE, 20.00, '[{"min_price":0,"max_price":null,"markup_rupees":2}]', 'flagged', NULL, TRUE, NOW()),
    ('stationery', 'stationery', 'Stationery', 'Stationery (Packaged)', 'required', TRUE, 20.00, '[{"min_price":0,"max_price":null,"markup_rupees":2}]', 'flagged', NULL, TRUE, NOW()),
    -- Rule 2: Medicines & OTC (and Baby Formula)
    ('medicines', 'medicines', NULL, 'Medicines & OTC', 'required', FALSE, 20.00, '[{"min_price":0,"max_price":null,"markup_rupees":0}]', 'flagged', NULL, TRUE, NOW()),
    ('babyformula', 'babyformula', NULL, 'Baby Formula', 'required', FALSE, 20.00, '[{"min_price":0,"max_price":null,"markup_rupees":0}]', 'flagged', NULL, TRUE, NOW()),
    -- Rule 3: Fresh Vegetables (+3 fixed, auto-approved)
    ('vegetables', 'vegetables', 'Vegetables', 'Fresh Vegetables', 'hidden', FALSE, 20.00, '[{"min_price":0,"max_price":null,"markup_rupees":3}]', 'auto', NULL, TRUE, NOW()),
    -- Rule 4: Fresh Fruits (<50 -> 2, 50+ -> 3, auto-approved)
    ('fruits', 'fruits', 'Fruits', 'Fresh Fruits', 'hidden', FALSE, 20.00, '[{"min_price":0,"max_price":49.99,"markup_rupees":2},{"min_price":50,"max_price":null,"markup_rupees":3}]', 'auto', NULL, TRUE, NOW()),
    -- Rule 5: Loose Kirana / Open Grains & Spices (<15 -> 0, 15..49.99 -> 2, 50+ -> 3, auto-approved)
    ('loosekirana', 'loosekirana', NULL, 'Loose Kirana / Open Grains & Spices', 'hidden', FALSE, 20.00, '[{"min_price":0,"max_price":14.99,"markup_rupees":0},{"min_price":15,"max_price":49.99,"markup_rupees":2},{"min_price":50,"max_price":null,"markup_rupees":3}]', 'auto', NULL, TRUE, NOW()),
    -- Rule 6: Food / Loose Bakery / Sweets / Eggs / Pooja Flowers (<150 -> 3, 150+ -> 5, flagged >= 500)
    ('food', 'food', 'Food', 'Food, Loose Bakery, Sweets & Eggs', 'hidden', FALSE, 20.00, '[{"min_price":0,"max_price":149.99,"markup_rupees":3},{"min_price":150,"max_price":null,"markup_rupees":5}]', 'flagged', 500.00, TRUE, NOW()),
    ('poojaflowers', 'poojaflowers', NULL, 'Pooja Flowers & Loose Ritual Items', 'hidden', FALSE, 20.00, '[{"min_price":0,"max_price":149.99,"markup_rupees":3},{"min_price":150,"max_price":null,"markup_rupees":5}]', 'flagged', 500.00, TRUE, NOW()),
    -- Rule 7: Pooja Items (optional MRP, <50 -> 2, 50..149.99 -> 3, 150+ -> 5, flagged >= 200)
    ('pooja', 'pooja', 'Pooja', 'Pooja Items', 'optional', TRUE, 20.00, '[{"min_price":0,"max_price":49.99,"markup_rupees":2},{"min_price":50,"max_price":149.99,"markup_rupees":3},{"min_price":150,"max_price":null,"markup_rupees":5}]', 'flagged', 200.00, TRUE, NOW()),
    -- Rule 8: Beauty & Personal Care (required MRP, below-MRP +2, flagged >= 200)
    ('beauty', 'beauty', 'Beauty', 'Beauty Products (Packaged)', 'required', TRUE, 20.00, '[{"min_price":0,"max_price":null,"markup_rupees":2}]', 'flagged', 200.00, TRUE, NOW()),
    ('personalcare', 'personalcare', 'PersonalCare', 'Personal Care (Packaged)', 'required', TRUE, 20.00, '[{"min_price":0,"max_price":null,"markup_rupees":2}]', 'flagged', 200.00, TRUE, NOW()),
    -- Rule 9: Clothes (optional MRP, <200 -> 10, 200..499.99 -> 20, 500+ -> 30, always review)
    ('fashion', 'fashion', 'Fashion', 'Clothes & Fashion', 'optional', TRUE, 20.00, '[{"min_price":0,"max_price":199.99,"markup_rupees":10},{"min_price":200,"max_price":499.99,"markup_rupees":20},{"min_price":500,"max_price":null,"markup_rupees":30}]', 'always', NULL, TRUE, NOW()),
    -- Rule 10: Mobiles & Electronics (optional MRP, <200 -> 10, 200..4999.99 -> 20, 5000+ -> 30, always review)
    ('mobiles', 'mobiles', 'Mobiles', 'Mobiles & Tablets', 'optional', TRUE, 20.00, '[{"min_price":0,"max_price":199.99,"markup_rupees":10},{"min_price":200,"max_price":4999.99,"markup_rupees":20},{"min_price":5000,"max_price":null,"markup_rupees":30}]', 'always', NULL, TRUE, NOW()),
    ('laptops', 'laptops', 'Laptops', 'Laptops & Computers', 'optional', TRUE, 20.00, '[{"min_price":0,"max_price":199.99,"markup_rupees":10},{"min_price":200,"max_price":4999.99,"markup_rupees":20},{"min_price":5000,"max_price":null,"markup_rupees":30}]', 'always', NULL, TRUE, NOW()),
    ('electronics', 'electronics', 'Electronics', 'Electronics & TVs', 'optional', TRUE, 20.00, '[{"min_price":0,"max_price":199.99,"markup_rupees":10},{"min_price":200,"max_price":4999.99,"markup_rupees":20},{"min_price":5000,"max_price":null,"markup_rupees":30}]', 'always', NULL, TRUE, NOW()),
    ('homeappliances', 'homeappliances', 'HomeAppliances', 'Home Appliances', 'optional', TRUE, 20.00, '[{"min_price":0,"max_price":199.99,"markup_rupees":10},{"min_price":200,"max_price":4999.99,"markup_rupees":20},{"min_price":5000,"max_price":null,"markup_rupees":30}]', 'always', NULL, TRUE, NOW()),
    -- Rule 11: Unbranded Mobile Accessories (hidden MRP, <200 -> 10, 200+ -> 20, flagged >= 200)
    ('mobileaccessories', 'mobileaccessories', 'MobileAccessories', 'Unbranded Mobile Accessories', 'hidden', FALSE, 20.00, '[{"min_price":0,"max_price":199.99,"markup_rupees":10},{"min_price":200,"max_price":null,"markup_rupees":20}]', 'flagged', 200.00, TRUE, NOW()),
    -- Rule 12: Footwear (optional MRP, <300 -> 15, 300+ -> 20, flagged >= 200)
    ('footwear', 'footwear', 'Footwear', 'Footwear', 'optional', TRUE, 20.00, '[{"min_price":0,"max_price":299.99,"markup_rupees":15},{"min_price":300,"max_price":null,"markup_rupees":20}]', 'flagged', 200.00, TRUE, NOW()),
    -- Rule 13: Hardware & Home Utility (optional MRP, <100 -> 3, 100..299.99 -> 10, 300+ -> 20, flagged >= 200)
    ('electrical', 'electrical', 'Electrical', 'Electrical & Hardware', 'optional', TRUE, 20.00, '[{"min_price":0,"max_price":99.99,"markup_rupees":3},{"min_price":100,"max_price":299.99,"markup_rupees":10},{"min_price":300,"max_price":null,"markup_rupees":20}]', 'flagged', 200.00, TRUE, NOW()),
    ('household', 'household', 'Household', 'Household & Home Utility', 'optional', TRUE, 20.00, '[{"min_price":0,"max_price":99.99,"markup_rupees":3},{"min_price":100,"max_price":299.99,"markup_rupees":10},{"min_price":300,"max_price":null,"markup_rupees":20}]', 'flagged', 200.00, TRUE, NOW()),
    ('kitchen', 'kitchen', 'Kitchen', 'Kitchen & Home Utility', 'optional', TRUE, 20.00, '[{"min_price":0,"max_price":99.99,"markup_rupees":3},{"min_price":100,"max_price":299.99,"markup_rupees":10},{"min_price":300,"max_price":null,"markup_rupees":20}]', 'flagged', 200.00, TRUE, NOW()),
    ('hardware', 'hardware', NULL, 'Hardware & Home Utility', 'optional', TRUE, 20.00, '[{"min_price":0,"max_price":99.99,"markup_rupees":3},{"min_price":100,"max_price":299.99,"markup_rupees":10},{"min_price":300,"max_price":null,"markup_rupees":20}]', 'flagged', 200.00, TRUE, NOW())
ON CONFLICT (category_key) DO NOTHING;

-- Row-Level Security hardening (backend uses service_role / postgres owner)
ALTER TABLE public.category_markup_rules ENABLE ROW LEVEL SECURITY;
DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_policies
        WHERE schemaname = 'public'
          AND tablename = 'category_markup_rules'
          AND policyname = 'service_role_all_category_markup_rules'
    ) THEN
        CREATE POLICY service_role_all_category_markup_rules
            ON public.category_markup_rules
            FOR ALL TO service_role
            USING (true)
            WITH CHECK (true);
    END IF;
END $$;
