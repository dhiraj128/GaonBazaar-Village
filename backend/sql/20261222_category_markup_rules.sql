-- Additive idempotent migration: single-source-of-truth pricing & category_markup_rules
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
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    updated_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_category_markup_rules_key
    ON public.category_markup_rules (category_key);

ALTER TABLE public.store_products
    ADD COLUMN IF NOT EXISTS platform_markup DOUBLE PRECISION,
    ADD COLUMN IF NOT EXISTS display_price DOUBLE PRECISION;

ALTER TABLE public.order_items
    ADD COLUMN IF NOT EXISTS platform_markup DOUBLE PRECISION,
    ADD COLUMN IF NOT EXISTS display_price DOUBLE PRECISION;

-- Seed initial 11 pricing rules mapped cleanly to all 21 DB categories + future rule keys.
INSERT INTO public.category_markup_rules
    (id, category_key, category_id, display_name, mrp_mode, allow_below_mrp_markup, min_mrp_gap, slabs_json, is_active, updated_at)
VALUES
    -- Rule 1: Packaged FMCG, Snacks, Sealed Branded Grocery, Packaged Dairy & Beverages
    ('snacks', 'snacks', 'Snacks', 'Packaged Snacks & FMCG', 'required', TRUE, 20.00, '[{"min_price":0,"max_price":null,"markup_rupees":2}]', TRUE, NOW()),
    ('grocery', 'grocery', 'Grocery', 'Grocery & Branded Packaged Staples', 'required', TRUE, 20.00, '[{"min_price":0,"max_price":null,"markup_rupees":2}]', TRUE, NOW()),
    ('dairy', 'dairy', 'Dairy', 'Dairy & Packaged Beverages', 'required', TRUE, 20.00, '[{"min_price":0,"max_price":null,"markup_rupees":2}]', TRUE, NOW()),
    ('beauty', 'beauty', 'Beauty', 'Beauty Products (Packaged)', 'required', TRUE, 20.00, '[{"min_price":0,"max_price":null,"markup_rupees":2}]', TRUE, NOW()),
    ('personalcare', 'personalcare', 'PersonalCare', 'Personal Care (Packaged)', 'required', TRUE, 20.00, '[{"min_price":0,"max_price":null,"markup_rupees":2}]', TRUE, NOW()),
    ('cleaning', 'cleaning', 'Cleaning', 'Cleaning Products (Packaged)', 'required', TRUE, 20.00, '[{"min_price":0,"max_price":null,"markup_rupees":2}]', TRUE, NOW()),
    ('stationery', 'stationery', 'Stationery', 'Stationery (Packaged)', 'required', TRUE, 20.00, '[{"min_price":0,"max_price":null,"markup_rupees":2}]', TRUE, NOW()),
    ('pooja', 'pooja', 'Pooja', 'Pooja Packaged Items', 'required', TRUE, 20.00, '[{"min_price":0,"max_price":null,"markup_rupees":2}]', TRUE, NOW()),
    -- Rule 2: Medicines & OTC (and Baby Formula)
    ('medicines', 'medicines', NULL, 'Medicines & OTC', 'required', FALSE, 20.00, '[{"min_price":0,"max_price":null,"markup_rupees":0}]', TRUE, NOW()),
    ('babyformula', 'babyformula', NULL, 'Baby Formula', 'required', FALSE, 20.00, '[{"min_price":0,"max_price":null,"markup_rupees":0}]', TRUE, NOW()),
    -- Rule 3: Fresh Vegetables (+3 fixed on every item)
    ('vegetables', 'vegetables', 'Vegetables', 'Fresh Vegetables', 'hidden', FALSE, 20.00, '[{"min_price":0,"max_price":null,"markup_rupees":3}]', TRUE, NOW()),
    -- Rule 4: Fresh Fruits (<50 -> 2, 50+ -> 3)
    ('fruits', 'fruits', 'Fruits', 'Fresh Fruits', 'hidden', FALSE, 20.00, '[{"min_price":0,"max_price":49.99,"markup_rupees":2},{"min_price":50,"max_price":null,"markup_rupees":3}]', TRUE, NOW()),
    -- Rule 5: Loose Kirana / Open Grains & Spices (<15 -> 0, 15..49.99 -> 2, 50+ -> 3)
    ('loosekirana', 'loosekirana', NULL, 'Loose Kirana / Open Grains & Spices', 'hidden', FALSE, 20.00, '[{"min_price":0,"max_price":14.99,"markup_rupees":0},{"min_price":15,"max_price":49.99,"markup_rupees":2},{"min_price":50,"max_price":null,"markup_rupees":3}]', TRUE, NOW()),
    -- Rule 6: Food / Loose Bakery / Sweets / Eggs / Pooja Flowers (<150 -> 3, 150+ -> 5)
    ('food', 'food', 'Food', 'Food, Loose Bakery, Sweets & Eggs', 'hidden', FALSE, 20.00, '[{"min_price":0,"max_price":149.99,"markup_rupees":3},{"min_price":150,"max_price":null,"markup_rupees":5}]', TRUE, NOW()),
    ('poojaflowers', 'poojaflowers', NULL, 'Pooja Flowers & Loose Ritual Items', 'hidden', FALSE, 20.00, '[{"min_price":0,"max_price":149.99,"markup_rupees":3},{"min_price":150,"max_price":null,"markup_rupees":5}]', TRUE, NOW()),
    -- Rule 7: Clothes (<200 -> 10, 200..499.99 -> 20, 500+ -> 30)
    ('fashion', 'fashion', 'Fashion', 'Clothes & Fashion', 'optional', TRUE, 20.00, '[{"min_price":0,"max_price":199.99,"markup_rupees":10},{"min_price":200,"max_price":499.99,"markup_rupees":20},{"min_price":500,"max_price":null,"markup_rupees":30}]', TRUE, NOW()),
    -- Rule 8: Mobiles & Electronics (<200 -> 10, 200..4999.99 -> 20, 5000+ -> 30)
    ('mobiles', 'mobiles', 'Mobiles', 'Mobiles & Tablets', 'optional', TRUE, 20.00, '[{"min_price":0,"max_price":199.99,"markup_rupees":10},{"min_price":200,"max_price":4999.99,"markup_rupees":20},{"min_price":5000,"max_price":null,"markup_rupees":30}]', TRUE, NOW()),
    ('laptops', 'laptops', 'Laptops', 'Laptops & Computers', 'optional', TRUE, 20.00, '[{"min_price":0,"max_price":199.99,"markup_rupees":10},{"min_price":200,"max_price":4999.99,"markup_rupees":20},{"min_price":5000,"max_price":null,"markup_rupees":30}]', TRUE, NOW()),
    ('electronics', 'electronics', 'Electronics', 'Electronics & TVs', 'optional', TRUE, 20.00, '[{"min_price":0,"max_price":199.99,"markup_rupees":10},{"min_price":200,"max_price":4999.99,"markup_rupees":20},{"min_price":5000,"max_price":null,"markup_rupees":30}]', TRUE, NOW()),
    ('homeappliances', 'homeappliances', 'HomeAppliances', 'Home Appliances', 'optional', TRUE, 20.00, '[{"min_price":0,"max_price":199.99,"markup_rupees":10},{"min_price":200,"max_price":4999.99,"markup_rupees":20},{"min_price":5000,"max_price":null,"markup_rupees":30}]', TRUE, NOW()),
    -- Rule 9: Unbranded Mobile Accessories (<200 -> 10, 200+ -> 20)
    ('mobileaccessories', 'mobileaccessories', 'MobileAccessories', 'Unbranded Mobile Accessories', 'hidden', FALSE, 20.00, '[{"min_price":0,"max_price":199.99,"markup_rupees":10},{"min_price":200,"max_price":null,"markup_rupees":20}]', TRUE, NOW()),
    -- Rule 10: Footwear (<300 -> 15, 300+ -> 20)
    ('footwear', 'footwear', 'Footwear', 'Footwear', 'optional', TRUE, 20.00, '[{"min_price":0,"max_price":299.99,"markup_rupees":15},{"min_price":300,"max_price":null,"markup_rupees":20}]', TRUE, NOW()),
    -- Rule 11: Hardware & Home Utility (<100 -> 3, 100..299.99 -> 10, 300+ -> 20)
    ('electrical', 'electrical', 'Electrical', 'Electrical & Hardware', 'optional', TRUE, 20.00, '[{"min_price":0,"max_price":99.99,"markup_rupees":3},{"min_price":100,"max_price":299.99,"markup_rupees":10},{"min_price":300,"max_price":null,"markup_rupees":20}]', TRUE, NOW()),
    ('household', 'household', 'Household', 'Household & Home Utility', 'optional', TRUE, 20.00, '[{"min_price":0,"max_price":99.99,"markup_rupees":3},{"min_price":100,"max_price":299.99,"markup_rupees":10},{"min_price":300,"max_price":null,"markup_rupees":20}]', TRUE, NOW()),
    ('kitchen', 'kitchen', 'Kitchen', 'Kitchen & Home Utility', 'optional', TRUE, 20.00, '[{"min_price":0,"max_price":99.99,"markup_rupees":3},{"min_price":100,"max_price":299.99,"markup_rupees":10},{"min_price":300,"max_price":null,"markup_rupees":20}]', TRUE, NOW()),
    ('hardware', 'hardware', NULL, 'Hardware & Home Utility', 'optional', TRUE, 20.00, '[{"min_price":0,"max_price":99.99,"markup_rupees":3},{"min_price":100,"max_price":299.99,"markup_rupees":10},{"min_price":300,"max_price":null,"markup_rupees":20}]', TRUE, NOW())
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
