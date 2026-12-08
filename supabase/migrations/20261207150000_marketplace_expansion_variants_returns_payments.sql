-- Marketplace Expansion, Variants, Category Pricing Rules, Return Requests & Razorpay Tokenization (2026-12-07)
-- Safe idempotent migration matching SQLAlchemy models and startup DDL checks.

ALTER TABLE users ADD COLUMN IF NOT EXISTS preferred_netbanking_bank VARCHAR(32);

ALTER TABLE stores ADD COLUMN IF NOT EXISTS fssai_verified BOOLEAN DEFAULT FALSE;
ALTER TABLE stores ADD COLUMN IF NOT EXISTS supports_prepared_food BOOLEAN DEFAULT FALSE;
ALTER TABLE stores ADD COLUMN IF NOT EXISTS default_prep_minutes INTEGER;

CREATE TABLE IF NOT EXISTS public.categories (
    id VARCHAR(50) PRIMARY KEY,
    name_en VARCHAR(100) NOT NULL,
    name_hi VARCHAR(100) NOT NULL,
    icon_key VARCHAR(50) NOT NULL DEFAULT 'category',
    image_url VARCHAR(500),
    subcategories TEXT,
    sort_order INTEGER NOT NULL DEFAULT 100,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    markup_pct DOUBLE PRECISION NOT NULL DEFAULT 0.0,
    max_markup_amount DOUBLE PRECISION,
    return_window_hours INTEGER NOT NULL DEFAULT 24,
    return_resolution VARCHAR(60) NOT NULL DEFAULT 'REFUND_OR_REPLACEMENT',
    uses_existing_grocery_rules BOOLEAN NOT NULL DEFAULT TRUE,
    attributes_schema TEXT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP
);

ALTER TABLE IF EXISTS public.categories ADD COLUMN IF NOT EXISTS markup_pct DOUBLE PRECISION NOT NULL DEFAULT 0.0;
ALTER TABLE IF EXISTS public.categories ADD COLUMN IF NOT EXISTS max_markup_amount DOUBLE PRECISION;
ALTER TABLE IF EXISTS public.categories ADD COLUMN IF NOT EXISTS return_window_hours INTEGER NOT NULL DEFAULT 24;
ALTER TABLE IF EXISTS public.categories ADD COLUMN IF NOT EXISTS return_resolution VARCHAR(60) NOT NULL DEFAULT 'REFUND_OR_REPLACEMENT';
ALTER TABLE IF EXISTS public.categories ADD COLUMN IF NOT EXISTS uses_existing_grocery_rules BOOLEAN NOT NULL DEFAULT TRUE;
ALTER TABLE IF EXISTS public.categories ADD COLUMN IF NOT EXISTS attributes_schema TEXT;

ALTER TABLE global_catalog ADD COLUMN IF NOT EXISTS gallery_urls_json TEXT;
ALTER TABLE global_catalog ADD COLUMN IF NOT EXISTS specifications_json TEXT;
ALTER TABLE global_catalog ADD COLUMN IF NOT EXISTS requires_serial_tracking BOOLEAN NOT NULL DEFAULT FALSE;
ALTER TABLE global_catalog ADD COLUMN IF NOT EXISTS return_window_hours INTEGER;

ALTER TABLE store_products ADD COLUMN IF NOT EXISTS gallery_urls_json TEXT;
ALTER TABLE store_products ADD COLUMN IF NOT EXISTS specifications_json TEXT;
ALTER TABLE store_products ADD COLUMN IF NOT EXISTS variants_json TEXT;
ALTER TABLE store_products ADD COLUMN IF NOT EXISTS warranty_info VARCHAR(255);
ALTER TABLE store_products ADD COLUMN IF NOT EXISTS return_policy_summary VARCHAR(255);
ALTER TABLE store_products ADD COLUMN IF NOT EXISTS requires_serial_tracking BOOLEAN NOT NULL DEFAULT FALSE;

ALTER TABLE orders ADD COLUMN IF NOT EXISTS payment_submethod VARCHAR(40);
ALTER TABLE orders ADD COLUMN IF NOT EXISTS food_prep_status VARCHAR(30);
ALTER TABLE orders ADD COLUMN IF NOT EXISTS estimated_prep_minutes INTEGER;
ALTER TABLE orders ADD COLUMN IF NOT EXISTS razorpay_method_detail TEXT;

ALTER TABLE order_items ADD COLUMN IF NOT EXISTS category VARCHAR(50);
ALTER TABLE order_items ADD COLUMN IF NOT EXISTS selected_variant_id VARCHAR(80);
ALTER TABLE order_items ADD COLUMN IF NOT EXISTS selected_variant_label VARCHAR(120);
ALTER TABLE order_items ADD COLUMN IF NOT EXISTS selected_size VARCHAR(40);
ALTER TABLE order_items ADD COLUMN IF NOT EXISTS selected_colour VARCHAR(40);
ALTER TABLE order_items ADD COLUMN IF NOT EXISTS selected_addons_json TEXT;
ALTER TABLE order_items ADD COLUMN IF NOT EXISTS return_window_hours_snapshot INTEGER;
ALTER TABLE order_items ADD COLUMN IF NOT EXISTS pricing_rule_snapshot TEXT;
ALTER TABLE order_items ADD COLUMN IF NOT EXISTS device_serial_or_imei VARCHAR(120);

CREATE TABLE IF NOT EXISTS return_requests (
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
    refund_amount DOUBLE PRECISION NOT NULL DEFAULT 0.0,
    held_vendor_amount DOUBLE PRECISION NOT NULL DEFAULT 0.0,
    restock_applied BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMP WITH TIME ZONE NOT NULL,
    updated_at TIMESTAMP WITH TIME ZONE NOT NULL
);

CREATE TABLE IF NOT EXISTS saved_card_tokens (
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
);

ALTER TABLE return_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE saved_card_tokens ENABLE ROW LEVEL SECURITY;
