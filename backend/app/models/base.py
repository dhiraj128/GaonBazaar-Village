from datetime import datetime, timezone
import uuid
from sqlalchemy import (
    Column, String, Boolean, Float, Integer, ForeignKey, DateTime, Date, Text, Enum, Numeric, TypeDecorator, JSON, UniqueConstraint, Index, text
)
from sqlalchemy.orm import declarative_base, relationship

Base = declarative_base()

def generate_uuid() -> str:
    return str(uuid.uuid4())

class UTCDateTime(TypeDecorator):
    """
    Ensures datetime objects are always stored and retrieved timezone-aware (UTC).
    Compatible with PostgreSQL TIMESTAMPTZ (retaining UTC tzinfo) and SQLite DATETIME (naive UTC).
    """
    impl = DateTime(timezone=True)
    cache_ok = True

    def process_bind_param(self, value, dialect):
        if value is not None:
            if not isinstance(value, datetime):
                return value
            if value.tzinfo is None:
                utc_dt = value.replace(tzinfo=timezone.utc)
            else:
                utc_dt = value.astimezone(timezone.utc)
            if dialect and dialect.name == "sqlite":
                return utc_dt.replace(tzinfo=None)
            return utc_dt
        return value

    def process_result_value(self, value, dialect):
        if value is not None:
            if not isinstance(value, datetime):
                return value
            if value.tzinfo is None:
                return value.replace(tzinfo=timezone.utc)
            return value.astimezone(timezone.utc)
        return value

class OtpChallenge(Base):
    __tablename__ = "otp_challenges"
    __table_args__ = (
        Index("idx_otp_challenges_phone_created", "phone", "created_at"),
        Index("idx_otp_challenges_phone_used_created", "phone", "is_used", "created_at"),
    )
    
    id = Column(String(36), primary_key=True, default=generate_uuid)
    phone = Column(String(20), index=True, nullable=False)
    session_id = Column(String(100), unique=True, index=True, nullable=False)
    otp_hash = Column(String(128), nullable=False)
    code = Column(String(20), nullable=True)
    role = Column(String(20), nullable=False, default="customer")
    attempts = Column(Integer, default=0)
    is_used = Column(Boolean, default=False)
    used = Column(Boolean, default=False)
    verified = Column(Boolean, default=False)
    delivery_status = Column(String(50), default="delivered")
    expires_at = Column(UTCDateTime, nullable=False)
    created_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc))

class User(Base):
    __tablename__ = "users"
    
    id = Column(String(36), primary_key=True, default=generate_uuid)
    phone = Column(String(15), unique=True, index=True, nullable=False)
    name = Column(String(100), nullable=True)
    email = Column(String(120), nullable=True)
    role = Column(String(20), nullable=False, default="customer") # customer, vendor, runner, admin
    preferred_language = Column(String(5), default="hi") # hi or en
    preferred_voice = Column(String(10), default="female", server_default=text("'female'")) # female or male
    avatar_url = Column(String(500), nullable=True)
    primary_village = Column(String(100), nullable=True)
    primary_panchayat = Column(String(100), nullable=True)
    preferred_payment_method = Column(String(30), nullable=True)
    preferred_netbanking_bank = Column(String(32), nullable=True)
    saved_upi_id = Column(String(120), nullable=True)
    saved_upi_ids = Column(Text, nullable=True)
    saved_bank_accounts = Column(Text, nullable=True)
    razorpay_customer_id = Column(String(80), nullable=True)
    kyc_status = Column(String(50), default="unverified")
    pan_number = Column(String(20), nullable=True)
    pan_name = Column(String(150), nullable=True)
    aadhaar_number = Column(String(20), nullable=True)
    aadhaar_data = Column(JSON, nullable=True)
    kyc_photo_url = Column(String(500), nullable=True)
    payout_account_verified = Column(Boolean, default=False)
    consent_preferences = Column(Text, nullable=True)
    deactivated_at = Column(UTCDateTime, nullable=True)
    data_export_requested_at = Column(UTCDateTime, nullable=True)
    consecutive_abusive_cancels = Column(Integer, default=0, server_default=text("0"), nullable=False)
    cod_disabled = Column(Boolean, default=False, server_default=text("false"), nullable=False)
    cod_disabled_reason = Column(String(255), nullable=True)
    cod_disabled_at = Column(UTCDateTime, nullable=True)
    ordering_restricted = Column(Boolean, default=False, server_default=text("false"), nullable=False)
    ordering_restriction_type = Column(String(30), default="NONE", server_default=text("'NONE'"), nullable=False)
    ordering_restriction_reason = Column(Text, nullable=True)
    ordering_restricted_until = Column(UTCDateTime, nullable=True)
    last_cancel_warning_at = Column(UTCDateTime, nullable=True)
    warnings_count = Column(Integer, default=0, server_default=text("0"), nullable=False)
    is_pilot = Column(Boolean, default=False, server_default=text("false"), nullable=False, index=True)
    pilot_tag = Column(String(40), nullable=True)
    is_active = Column(Boolean, default=True)
    created_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc))
    updated_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc), onupdate=lambda: datetime.now(timezone.utc))
    
    addresses = relationship("Address", back_populates="user", cascade="all, delete-orphan")
    orders = relationship("Order", foreign_keys="[Order.customer_id]", back_populates="customer")
    store = relationship("Store", back_populates="owner", uselist=False)
    runner = relationship("Runner", back_populates="user", uselist=False)
    notifications = relationship("Notification", back_populates="user", cascade="all, delete-orphan")

class AIConversationUsage(Base):
    __tablename__ = "ai_conversation_usages"

    user_id = Column(String(36), ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    usage_date = Column(Date, nullable=False)
    request_count = Column(Integer, nullable=False, default=0, server_default=text("0"))
    active_voice_seconds = Column(Integer, nullable=False, default=0, server_default=text("0"))
    last_warning_at = Column(UTCDateTime, nullable=True)
    active_session_id = Column(String(64), nullable=True)
    active_session_heartbeat_at = Column(UTCDateTime, nullable=True)

class Address(Base):
    __tablename__ = "addresses"
    
    id = Column(String(36), primary_key=True, default=generate_uuid)
    user_id = Column(String(36), ForeignKey("users.id"), nullable=False)
    title = Column(String(50), default="Home") # Home, Shop, Other
    recipient_name = Column(String(100), nullable=False)
    phone = Column(String(15), nullable=False)
    latitude = Column(Float, nullable=False)
    longitude = Column(Float, nullable=False)
    house_number = Column(String(80), nullable=True)
    tola = Column(String(120), nullable=True)
    street = Column(String(150), nullable=True)
    village = Column(String(100), nullable=False)
    panchayat = Column(String(100), nullable=True)
    post_office = Column(String(100), nullable=True)
    landmark = Column(String(150), nullable=True)
    block = Column(String(100), default="")
    district = Column(String(100), default="")
    state = Column(String(50), default="")
    pin_code = Column(String(12), nullable=True)
    is_default = Column(Boolean, default=False)
    is_deleted = Column(Boolean, default=False, server_default=text("false"), nullable=False, index=True)
    deleted_at = Column(UTCDateTime, nullable=True)
    created_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc))
    
    user = relationship("User", back_populates="addresses")

class Store(Base):
    __tablename__ = "stores"
    
    id = Column(String(36), primary_key=True, default=generate_uuid)
    owner_id = Column(String(36), ForeignKey("users.id"), unique=True, nullable=False)
    shop_name = Column(String(150), nullable=False)
    owner_name = Column(String(100), nullable=False)
    category = Column(String(50), nullable=False) # Grocery, Vegetables, Dairy, Pooja, Hardware, General
    latitude = Column(Float, nullable=False)
    longitude = Column(Float, nullable=False)
    village = Column(String(100), nullable=False)
    landmark = Column(String(150), nullable=True)
    block = Column(String(100), default="")
    district = Column(String(100), default="")
    delivery_radius_km = Column(Float, default=8.0, server_default=text("8.0"), nullable=True)
    is_online = Column(Boolean, default=True)
    is_approved = Column(Boolean, default=False)
    status = Column(String(40), default="pending_admin_approval", server_default=text("'pending_admin_approval'"), nullable=True)
    onboarding_submitted = Column(Boolean, default=False)
    is_featured = Column(Boolean, default=False)
    is_pilot = Column(Boolean, default=False, server_default=text("false"), nullable=False, index=True)
    pilot_tag = Column(String(40), nullable=True)
    rating = Column(Float, default=4.8)
    banner_url = Column(String(500), nullable=True)
    commission_rate = Column(Float, default=0.0) # Strict 0% introductory rate
    panchayat = Column(String(100), nullable=True)
    state = Column(String(50), nullable=True)
    pin_code = Column(String(12), nullable=True)
    fssai_license = Column(String(40), nullable=True)
    fssai_verified = Column(Boolean, default=False)
    supports_prepared_food = Column(Boolean, default=False)
    default_prep_minutes = Column(Integer, nullable=True)
    gst_number = Column(String(30), nullable=True)
    gst_verification_status = Column(String(40), nullable=True) # None/NOT_PROVIDED, PENDING_VERIFICATION, VERIFIED, REJECTED
    operating_hours_json = Column(Text, nullable=True) # JSON: open_time, close_time, weekly_holidays, temporary_closed, temporary_closed_reason
    upi_id = Column(String(100), nullable=True)
    bank_account_info = Column(Text, nullable=True)
    rejection_reason = Column(Text, nullable=True)
    require_full_product_review = Column(Boolean, default=False, server_default=text("false"), nullable=False)
    created_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc))
    
    owner = relationship("User", back_populates="store")
    products = relationship("StoreProduct", back_populates="store", cascade="all, delete-orphan")
    orders = relationship("Order", back_populates="store")

class Runner(Base):
    __tablename__ = "runners"
    
    id = Column(String(36), primary_key=True, default=generate_uuid)
    user_id = Column(String(36), ForeignKey("users.id"), unique=True, nullable=False)
    full_name = Column(String(100), nullable=False)
    vehicle_type = Column(String(30), default="Motorcycle") # Motorcycle, Bicycle
    vehicle_number = Column(String(30), nullable=True)
    driving_licence_no = Column(String(50), nullable=True)
    is_online = Column(Boolean, default=False)
    is_approved = Column(Boolean, default=False)
    status = Column(String(40), default="pending_admin_approval", server_default=text("'pending_admin_approval'"), nullable=True)
    onboarding_submitted = Column(Boolean, default=False)
    current_latitude = Column(Float, nullable=True)
    current_longitude = Column(Float, nullable=True)
    last_location_updated_at = Column(UTCDateTime, nullable=True)
    service_area_latitude = Column(Float, nullable=True)
    service_area_longitude = Column(Float, nullable=True)
    service_area_village = Column(String(120), nullable=True)
    service_area_panchayat = Column(String(120), nullable=True)
    service_area_block = Column(String(100), nullable=True)
    service_area_district = Column(String(100), nullable=True)
    service_area_state = Column(String(60), nullable=True)
    service_area_pin_code = Column(String(12), nullable=True)
    service_radius_km = Column(Float, default=8.0)
    upi_id = Column(String(100), nullable=True)
    bank_account_info = Column(Text, nullable=True)
    rejection_reason = Column(Text, nullable=True)
    is_pilot = Column(Boolean, default=False, server_default=text("false"), nullable=False, index=True)
    pilot_tag = Column(String(40), nullable=True)
    created_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc))
    
    user = relationship("User", back_populates="runner")
    orders = relationship("Order", back_populates="runner")

class Category(Base):
    __tablename__ = "categories"

    id = Column(String(50), primary_key=True)  # e.g. Grocery, Vegetables, Fruits, Dairy, Pooja, Electrical
    name_en = Column(String(100), nullable=False)
    name_hi = Column(String(100), nullable=False)
    icon_key = Column(String(50), nullable=False, default="category")
    image_url = Column(String(500), nullable=True)
    subcategories = Column(Text, nullable=True)  # JSON array of bilingual or English strings
    sort_order = Column(Integer, default=100, nullable=False)
    is_active = Column(Boolean, default=True, nullable=False)
    markup_pct = Column(Float, default=0.0, nullable=False)
    max_markup_amount = Column(Float, nullable=True)
    return_window_hours = Column(Integer, default=24, nullable=False)
    return_resolution = Column(String(60), default="REFUND_OR_REPLACEMENT", nullable=False)
    uses_existing_grocery_rules = Column(Boolean, default=True, nullable=False)
    attributes_schema = Column(Text, nullable=True)
    created_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc))


class CategoryMarkupRule(Base):
    __tablename__ = "category_markup_rules"

    id = Column(String(60), primary_key=True)
    category_key = Column(String(60), unique=True, nullable=False, index=True)
    category_id = Column(String(60), unique=True, nullable=True, index=True)
    display_name = Column(String(100), nullable=False)
    mrp_mode = Column(String(16), nullable=False, default="optional")  # required | optional | hidden
    allow_below_mrp_markup = Column(Boolean, nullable=False, default=False)
    min_mrp_gap = Column(Numeric(10, 2), nullable=False, default=20.00)
    slabs_json = Column(Text, nullable=False, default="[]")
    review_mode = Column(String(16), nullable=False, default="flagged")  # auto | flagged | always
    review_price_threshold = Column(Numeric(10, 2), nullable=True)
    is_active = Column(Boolean, nullable=False, default=True)
    updated_at = Column(
        UTCDateTime,
        default=lambda: datetime.now(timezone.utc),
        onupdate=lambda: datetime.now(timezone.utc),
    )


class GlobalCatalogItem(Base):
    __tablename__ = "global_catalog"
    
    id = Column(String(50), primary_key=True, default=lambda: f"cat_{generate_uuid()[:10]}") # e.g. prd_atta_chakki
    name_en = Column(String(150), nullable=False)
    name_hi = Column(String(150), nullable=False)
    category = Column(String(50), nullable=False)
    subcategory = Column(String(80), nullable=True)
    brand = Column(String(80), nullable=True)
    variant = Column(String(100), nullable=True)
    permitted_variants = Column(Text, nullable=True)  # JSON array string e.g. ["50 g","100 g","200 g"]
    sku_barcode = Column(String(64), nullable=True, index=True)
    sku_barcode_normalized = Column(String(32), nullable=True, unique=True, index=True)
    pack_size = Column(String(64), nullable=True)
    default_unit = Column(String(30), nullable=False)
    suggested_mrp = Column(Float, nullable=False)
    image_url = Column(String(500), nullable=False)
    tags = Column(String(200), nullable=True) # comma separated
    aliases = Column(Text, nullable=True)  # Hinglish/English/Hindi search synonyms
    image_verified = Column(Boolean, default=True, nullable=False)
    is_catalog_verified = Column(Boolean, default=False, server_default=text("false"), nullable=False)
    image_source = Column(String(50), default="master_catalog", nullable=True)
    barcode_source = Column(String(40), nullable=True)
    image_cached_at = Column(UTCDateTime, nullable=True)
    gallery_urls_json = Column(Text, nullable=True)
    specifications_json = Column(Text, nullable=True)
    requires_serial_tracking = Column(Boolean, default=False, nullable=False)
    return_window_hours = Column(Integer, nullable=True)
    is_active = Column(Boolean, default=True, nullable=False)


class PendingCatalogSubmission(Base):
    __tablename__ = "pending_catalog_submissions"

    id = Column(String(36), primary_key=True, default=generate_uuid)
    barcode_normalized = Column(String(32), nullable=False, index=True)
    raw_barcode = Column(String(64), nullable=True)
    submitted_by_store_id = Column(String(36), ForeignKey("stores.id", ondelete="SET NULL"), nullable=True)
    submitted_by_user_id = Column(String(36), nullable=True)
    name_en = Column(String(150), nullable=False)
    name_hi = Column(String(150), nullable=True)
    brand = Column(String(80), nullable=True)
    category_key = Column(String(60), nullable=True)
    pack_size = Column(String(64), nullable=True)
    reference_mrp = Column(Float, nullable=True)
    image_url = Column(String(500), nullable=True)
    status = Column(String(24), nullable=False, default="pending")  # pending | published | dismissed
    published_catalog_id = Column(String(50), nullable=True)
    reviewed_by = Column(String(36), nullable=True)
    reviewed_at = Column(UTCDateTime, nullable=True)
    created_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc))

class StoreProduct(Base):
    __tablename__ = "store_products"
    
    id = Column(String(36), primary_key=True, default=generate_uuid)
    store_id = Column(String(36), ForeignKey("stores.id"), nullable=False)
    global_product_id = Column(String(50), ForeignKey("global_catalog.id"), nullable=True)
    custom_name_en = Column(String(150), nullable=True)
    custom_name_hi = Column(String(150), nullable=True)
    category = Column(String(50), nullable=False)
    subcategory = Column(String(80), nullable=True)
    brand = Column(String(80), nullable=True)
    variant = Column(String(100), nullable=True)
    sku_barcode = Column(String(64), nullable=True)
    unit = Column(String(30), nullable=False) # 1 kg, 500 g, 1 packet, etc.
    price = Column(Float, nullable=False) # Customer-facing selling price
    mrp = Column(Float, nullable=True) # Optional printed MRP
    vendor_price = Column(Float, nullable=True) # Exact amount vendor receives per unit
    platform_markup = Column(Float, nullable=True) # Server-calculated markup ONLY
    admin_markup_override = Column(Float, nullable=True) # Optional Admin override (still capped <= mrp)
    effective_markup = Column(Float, nullable=True) # Final server-calculated markup applied
    display_price = Column(Float, nullable=True) # Server-calculated vendor_price + effective_markup
    customer_price = Column(Float, nullable=True) # Backward-compat alias for display_price
    item_margin = Column(Float, nullable=True) # Backward-compat alias for effective_markup
    image_url = Column(String(500), nullable=False)
    in_stock = Column(Boolean, default=True)
    stock_quantity = Column(Integer, default=50)
    approval_status = Column(String(30), default="approved", nullable=False)  # approved, pending_review, rejected
    review_reason = Column(String(64), nullable=True)
    rejection_reason = Column(Text, nullable=True)
    reviewed_by = Column(String(36), nullable=True)
    reviewed_at = Column(UTCDateTime, nullable=True)
    submitted_by_vendor_id = Column(String(36), nullable=True)
    admin_review_notes = Column(Text, nullable=True)
    image_status = Column(String(30), default="VERIFIED", nullable=False)  # VERIFIED, PENDING_REVIEW, MISSING_IMAGE, BROKEN_IMAGE
    image_source = Column(String(50), default="master_catalog", nullable=True)
    is_master_linked = Column(Boolean, default=False, nullable=False)
    gallery_urls_json = Column(Text, nullable=True)
    specifications_json = Column(Text, nullable=True)
    variants_json = Column(Text, nullable=True)
    warranty_info = Column(String(255), nullable=True)
    return_policy_summary = Column(String(255), nullable=True)
    requires_serial_tracking = Column(Boolean, default=False, nullable=False)
    is_pilot = Column(Boolean, default=False, server_default=text("false"), nullable=False, index=True)
    pilot_tag = Column(String(40), nullable=True)
    
    store = relationship("Store", back_populates="products")
    global_item = relationship("GlobalCatalogItem")

class Order(Base):
    __tablename__ = "orders"
    
    id = Column(String(36), primary_key=True, default=generate_uuid)
    order_id = Column(String(36), default=generate_uuid, index=True)
    customer_id = Column(String(36), ForeignKey("users.id"), nullable=False, index=True)
    store_id = Column(String(36), ForeignKey("stores.id"), nullable=False)
    vendor_id = Column(String(36), ForeignKey("users.id"), nullable=True, index=True)
    runner_id = Column(String(36), ForeignKey("runners.id"), nullable=True, index=True)
    delivery_village = Column(String(100), nullable=True, index=True)
    delivery_address_id = Column(String(36), ForeignKey("addresses.id", ondelete="SET NULL"), nullable=True)
    # Immutable delivery address snapshot captured at order placement
    delivery_recipient_name = Column(String(100), nullable=True)
    delivery_phone = Column(String(15), nullable=True)
    delivery_landmark = Column(String(150), nullable=True)
    delivery_gram_panchayat = Column(String(100), nullable=True)
    delivery_block = Column(String(100), nullable=True)
    delivery_district = Column(String(100), nullable=True)
    delivery_state = Column(String(50), nullable=True)
    delivery_pincode = Column(String(12), nullable=True)
    delivery_formatted_address = Column(Text, nullable=True)
    delivery_latitude = Column(Float, nullable=True)
    delivery_longitude = Column(Float, nullable=True)
    
    # Status: PLACED -> ACCEPTED -> PACKED -> RUNNER_ASSIGNED -> PICKED_UP -> OUT_FOR_DELIVERY -> DELIVERED (or CANCELLED)
    status = Column(String(30), default="PLACED")
    subtotal = Column(Float, nullable=False)
    delivery_fee = Column(Float, nullable=False)
    original_delivery_fee = Column(Float, nullable=True)
    offer_tag = Column(String(40), nullable=True)
    platform_fee = Column(Float, default=5.0) # Dynamic app_config platform fee (default ₹5.00)
    cod_fee = Column(Float, default=0.0) # Strict ₹10 handling fee when Cash on Delivery (COD) is selected
    total_amount = Column(Float, nullable=False)
    distance_km = Column(Float, default=None, nullable=True)
    runner_payout = Column(Float, default=10.0)
    runner_cancel_compensation = Column(Float, default=0.0, server_default=text("0.0"), nullable=False)
    responsibility = Column(String(30), nullable=True)
    cancel_reason_code = Column(String(60), nullable=True)
    is_abusive_cancel = Column(Boolean, default=False, server_default=text("false"), nullable=False)
    
    payment_method = Column(String(20), default="COD") # COD, ONLINE
    payment_submethod = Column(String(40), nullable=True) # UPI_GPAY, CARD, NETBANKING, EMI, CARDLESS_EMI, COD
    payment_status = Column(String(20), default="PENDING") # PENDING, FAILED, PAID, REFUNDED
    collection_mode = Column(String(30), default="CASH") # CASH, ADMIN_QR, RAZORPAY
    food_prep_status = Column(String(30), nullable=True) # PREPARING, READY_FOR_PICKUP
    estimated_prep_minutes = Column(Integer, nullable=True)
    razorpay_method_detail = Column(Text, nullable=True)
    online_gateway_fee = Column(Float, default=0.0) # Deprecated legacy 3% column - kept 0.0
    vendor_processing_deduction = Column(Float, nullable=True, default=None) # 2% of vendor product price on new paid Razorpay online orders
    vendor_processing_gst = Column(Float, nullable=True, default=None) # 18% GST on the 2% vendor processing deduction
    razorpay_gateway_fee_actual = Column(Float, nullable=True, default=None) # Actual fee charged by Razorpay on full customer payment (incl. Razorpay GST)
    razorpay_gateway_tax_actual = Column(Float, nullable=True, default=None) # Actual GST component inside Razorpay fee
    deduction_policy_version = Column(String(40), nullable=True, default=None) # None/'legacy_exempt' vs 'razorpay_vendor_2pct_gst18_v1'
    payment_order_id = Column(String(100), nullable=True) # Razorpay Order ID
    transaction_id = Column(String(100), nullable=True) # Razorpay Payment ID
    refund_status = Column(String(30), nullable=True) # PENDING, PROCESSED, FAILED
    refund_amount = Column(Float, nullable=True)
    razorpay_refund_id = Column(String(100), nullable=True)
    delivery_otp = Column(String(6), nullable=False) # 4 or 6 digit verification code

    @property
    def razorpay_order_id(self):
        return self.payment_order_id

    @razorpay_order_id.setter
    def razorpay_order_id(self, val):
        self.payment_order_id = val

    @property
    def razorpay_payment_id(self):
        return self.transaction_id

    @razorpay_payment_id.setter
    def razorpay_payment_id(self, val):
        self.transaction_id = val
    
    placed_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc))
    cancel_until = Column(UTCDateTime, nullable=False) # placed_at + 120s strict window
    delivered_at = Column(UTCDateTime, nullable=True)
    customer_notes = Column(Text, nullable=True)
    is_pilot = Column(Boolean, default=False, server_default=text("false"), nullable=False, index=True)
    pilot_tag = Column(String(40), nullable=True)
    
    customer = relationship("User", foreign_keys=[customer_id], back_populates="orders")
    store = relationship("Store", back_populates="orders")
    runner = relationship("Runner", back_populates="orders")
    delivery_address = relationship("Address")
    
    @property
    def address(self):
        return self.delivery_address

    items = relationship("OrderItem", back_populates="order", cascade="all, delete-orphan")
    timeline = relationship("OrderTimeline", back_populates="order", cascade="all, delete-orphan")
    messages = relationship("OrderMessage", back_populates="order", cascade="all, delete-orphan")
    refunds = relationship("Refund", back_populates="order", cascade="all, delete-orphan")
    replacements = relationship("Replacement", back_populates="order", cascade="all, delete-orphan")

class OrderItem(Base):
    __tablename__ = "order_items"
    
    id = Column(String(36), primary_key=True, default=generate_uuid)
    order_id = Column(String(36), ForeignKey("orders.id"), nullable=False)
    product_id = Column(String(36), ForeignKey("store_products.id"), nullable=False)
    product_name_en = Column(String(150), nullable=False)
    product_name_hi = Column(String(150), nullable=False)
    unit = Column(String(30), nullable=False)
    unit_price = Column(Float, nullable=False) # Customer unit price
    quantity = Column(Integer, nullable=False)
    total_price = Column(Float, nullable=False)
    mrp = Column(Float, nullable=True) # Printed MRP if packaged, null if loose
    vendor_price = Column(Float, nullable=True) # Vendor net earning per unit
    platform_markup = Column(Float, nullable=True) # Server-calculated markup snapshot
    admin_markup_override = Column(Float, nullable=True) # Admin override snapshot at order time
    effective_markup = Column(Float, nullable=True) # Final server-calculated markup snapshot
    display_price = Column(Float, nullable=True) # Server-calculated display_price snapshot
    customer_price = Column(Float, nullable=True) # Backward-compat alias for display_price
    item_margin = Column(Float, nullable=True) # Backward-compat alias for effective_markup
    image_url = Column(String(500), nullable=True)
    category = Column(String(50), nullable=True)
    selected_variant_id = Column(String(80), nullable=True)
    selected_variant_label = Column(String(120), nullable=True)
    selected_size = Column(String(40), nullable=True)
    selected_colour = Column(String(40), nullable=True)
    selected_addons_json = Column(Text, nullable=True)
    return_window_hours_snapshot = Column(Integer, nullable=True)
    pricing_rule_snapshot = Column(Text, nullable=True)
    device_serial_or_imei = Column(String(120), nullable=True)
    
    order = relationship("Order", back_populates="items")
    product = relationship("StoreProduct")

class OrderTimeline(Base):
    __tablename__ = "order_timeline"
    
    id = Column(String(36), primary_key=True, default=generate_uuid)
    order_id = Column(String(36), ForeignKey("orders.id"), nullable=False)
    status = Column(String(30), nullable=False)
    title = Column(String(100), nullable=False)
    description = Column(String(255), nullable=True)
    timestamp = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc))
    
    order = relationship("Order", back_populates="timeline")

class SupportTicket(Base):
    __tablename__ = "support_tickets"
    
    id = Column(String(36), primary_key=True, default=generate_uuid)
    user_id = Column(String(36), ForeignKey("users.id"), nullable=False)
    order_id = Column(String(36), ForeignKey("orders.id"), nullable=True)
    category = Column(String(50), default="GENERAL_HELP") # WHERE_IS_MY_ORDER, REPORT_ISSUE, REFUND_REQUEST, DAMAGED_ITEM, MISSING_ITEM, GENERAL_HELP
    subject = Column(String(150), nullable=False)
    message = Column(Text, nullable=False)
    affected_product_id = Column(String(50), nullable=True)
    attachment_url = Column(Text, nullable=True)
    status = Column(String(30), default="OPEN") # OPEN, IN_REVIEW, RESOLVED, CLOSED
    resolution_notes = Column(Text, nullable=True)
    resolved_at = Column(UTCDateTime, nullable=True)
    created_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc))
    updated_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc), onupdate=lambda: datetime.now(timezone.utc))

    user = relationship("User")
    order = relationship("Order")
    messages = relationship("TicketMessage", back_populates="ticket", cascade="all, delete-orphan", order_by="TicketMessage.created_at")

class TicketMessage(Base):
    __tablename__ = "ticket_messages"
    
    id = Column(String(36), primary_key=True, default=generate_uuid)
    ticket_id = Column(String(36), ForeignKey("support_tickets.id"), nullable=False)
    sender_id = Column(String(36), ForeignKey("users.id"), nullable=False)
    sender_role = Column(String(20), default="customer") # customer, admin, support
    message = Column(Text, nullable=False)
    attachment_url = Column(Text, nullable=True)
    created_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc))

    ticket = relationship("SupportTicket", back_populates="messages")
    sender = relationship("User")


class PrivacyGrievance(Base):
    __tablename__ = "privacy_grievances"

    id = Column(String(36), primary_key=True, default=generate_uuid)
    reference_number = Column(String(40), unique=True, index=True, nullable=False)
    user_id = Column(String(36), ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    category = Column(String(60), nullable=False, default="PRIVACY_CONCERN")
    subject = Column(String(160), nullable=False)
    description = Column(Text, nullable=False)
    contact_email = Column(String(120), nullable=True)
    status = Column(String(30), nullable=False, default="SUBMITTED")
    resolution_notes = Column(Text, nullable=True)
    created_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc))
    updated_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc), onupdate=lambda: datetime.now(timezone.utc))

    user = relationship("User")

class AuditLog(Base):
    __tablename__ = "audit_logs"
    
    id = Column(String(36), primary_key=True, default=generate_uuid)
    actor_id = Column(String(36), nullable=True)
    actor_role = Column(String(20), default="admin")
    actor_name = Column(String(120), nullable=True)
    action = Column(String(100), nullable=False)
    target_type = Column(String(50), nullable=False)
    target_id = Column(String(50), nullable=True)
    details = Column(Text, nullable=True)
    metadata_json = Column(Text, nullable=True)
    created_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc))


class OrderMessage(Base):
    __tablename__ = "order_messages"
    
    id = Column(String(36), primary_key=True, default=generate_uuid)
    order_id = Column(String(36), ForeignKey("orders.id"), nullable=False, index=True)
    sender_id = Column(String(36), ForeignKey("users.id"), nullable=False)
    sender_role = Column(String(20), nullable=False) # customer, runner, vendor, admin
    sender_name = Column(String(100), nullable=False)
    message_type = Column(String(30), nullable=False, default="TEXT") # TEXT, LOCATION_PIN, LIVE_LOCATION_START, LIVE_LOCATION_STOP
    content = Column(Text, nullable=True)
    latitude = Column(Float, nullable=True)
    longitude = Column(Float, nullable=True)
    location_title = Column(String(150), nullable=True)
    created_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc))

    order = relationship("Order", back_populates="messages")
    sender = relationship("User")


class Notification(Base):
    __tablename__ = "notifications"
    
    id = Column(String(36), primary_key=True, default=generate_uuid)
    user_id = Column(String(36), ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    title = Column(String(200), nullable=False)
    title_hi = Column(String(200), nullable=True)
    body = Column(Text, nullable=False)
    body_hi = Column(Text, nullable=True)
    type = Column(String(50), default="system") # 'order', 'delivery', 'payment', 'system', 'approval', 'refund', 'warning', 'restriction'
    reference_type = Column(String(40), nullable=True)
    reference_id = Column(String(64), nullable=True)
    is_read = Column(Boolean, default=False, server_default=text("false"), nullable=False)
    metadata_json = Column(Text, nullable=True)
    created_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc))

    user = relationship("User", back_populates="notifications")


class Refund(Base):
    __tablename__ = "refunds"
    
    id = Column(String(36), primary_key=True, default=generate_uuid)
    order_id = Column(String(36), ForeignKey("orders.id"), nullable=False, index=True)
    return_request_id = Column(String(36), nullable=True, index=True)
    payment_id = Column(String(100), nullable=True) # Razorpay payment ID or COD reference
    source_payment_id = Column(String(100), nullable=True)
    gateway_refund_id = Column(String(100), nullable=True) # Genuine gateway refund ID
    amount = Column(Float, nullable=False) # Rupees
    currency = Column(String(10), default="INR")
    reason = Column(String(255), nullable=True)
    status = Column(String(30), default="COMPLETED") # PENDING, PROCESSING, COMPLETED, FAILED
    refund_type = Column(String(30), default="FULL") # FULL, PARTIAL, ITEM_LEVEL
    refund_scope = Column(String(30), default="FULL") # FULL, PARTIAL, CANCEL
    refund_method = Column(String(40), nullable=True) # RAZORPAY_UPI, RAZORPAY_CARD, RAZORPAY_NETBANKING, COD_MANUAL
    created_by = Column(String(36), ForeignKey("users.id"), nullable=True)
    initiated_by = Column(String(36), nullable=True)
    approved_by = Column(String(36), nullable=True)
    admin_notes = Column(Text, nullable=True)
    timeline_note = Column(String(160), nullable=True)
    failure_reason = Column(Text, nullable=True)
    processed_at = Column(UTCDateTime, nullable=True)
    created_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc))
    updated_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc), onupdate=lambda: datetime.now(timezone.utc))

    order = relationship("Order", back_populates="refunds")


class Replacement(Base):
    __tablename__ = "replacements"
    
    id = Column(String(36), primary_key=True, default=generate_uuid)
    original_order_id = Column(String(36), ForeignKey("orders.id"), nullable=False, index=True)
    ticket_id = Column(String(36), ForeignKey("support_tickets.id"), nullable=True)
    customer_id = Column(String(36), ForeignKey("users.id"), nullable=False)
    store_id = Column(String(36), ForeignKey("stores.id"), nullable=False)
    runner_id = Column(String(36), ForeignKey("runners.id"), nullable=True)
    status = Column(String(30), default="REQUESTED") # REQUESTED, APPROVED, REJECTED, VENDOR_CONFIRMED, ASSIGNED, PICKED_UP, DELIVERED, CANCELLED
    reason = Column(String(255), nullable=False)
    items_json = Column(Text, nullable=False) # JSON array of replacement items
    customer_due = Column(Float, default=0.0) # Strictly ₹0 for approved free replacement
    delivery_otp = Column(String(10), nullable=True)
    admin_notes = Column(Text, nullable=True)
    rejection_reason = Column(Text, nullable=True)
    created_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc))
    updated_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc), onupdate=lambda: datetime.now(timezone.utc))

    order = relationship("Order", back_populates="replacements")


class MonthlyRationList(Base):
    __tablename__ = "monthly_ration_lists"
    
    id = Column(String(36), primary_key=True, default=generate_uuid)
    user_id = Column(String(36), ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    name = Column(String(100), nullable=False, default="My Monthly Ration")
    is_active = Column(Boolean, default=True, nullable=False)
    created_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc))
    updated_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc), onupdate=lambda: datetime.now(timezone.utc))

    user = relationship("User")
    items = relationship("MonthlyRationItem", back_populates="ration_list", cascade="all, delete-orphan", order_by="MonthlyRationItem.created_at")


class MonthlyRationItem(Base):
    __tablename__ = "monthly_ration_items"
    
    id = Column(String(36), primary_key=True, default=generate_uuid)
    list_id = Column(String(36), ForeignKey("monthly_ration_lists.id", ondelete="CASCADE"), nullable=False, index=True)
    product_id = Column(String(50), nullable=True)
    product_name_en = Column(String(150), nullable=False)
    product_name_hi = Column(String(150), nullable=True)
    unit = Column(String(50), nullable=False, default="1 kg")
    quantity = Column(Integer, nullable=False, default=1)
    notes = Column(String(255), nullable=True)
    created_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc))

    ration_list = relationship("MonthlyRationList", back_populates="items")


class PayoutAccount(Base):
    __tablename__ = "payout_accounts"
    
    id = Column(String(36), primary_key=True, default=generate_uuid)
    user_id = Column(String(36), ForeignKey("users.id"), nullable=False, index=True)
    role = Column(String(20), nullable=False) # vendor, runner
    shop_name = Column(String(150), nullable=True)
    account_holder_name = Column(String(150), nullable=False)
    payout_method = Column(String(20), nullable=False) # bank, upi
    account_number = Column(String(50), nullable=True)
    ifsc_code = Column(String(20), nullable=True)
    bank_name = Column(String(150), nullable=True)
    branch_name = Column(String(150), nullable=True)
    upi_id = Column(String(100), nullable=True)
    verified_beneficiary_name = Column(String(150), nullable=True)
    verification_status = Column(String(50), default="PENDING_VERIFICATION")
    is_active = Column(Boolean, default=True)
    created_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc))
    updated_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc), onupdate=lambda: datetime.now(timezone.utc))


class PartnerPayout(Base):
    __tablename__ = "partner_payouts"
    
    id = Column(String(36), primary_key=True, default=generate_uuid)
    partner_type = Column(String(20), nullable=False, index=True) # "vendor" or "runner"
    partner_id = Column(String(36), nullable=False, index=True) # store_id for vendor, runner_id for runner
    recipient_user_id = Column(String(36), nullable=True)
    recipient_name = Column(String(150), nullable=False)
    amount = Column(Float, nullable=False)
    payment_method = Column(String(30), nullable=False) # "UPI", "BANK_TRANSFER", "CASH"
    transaction_reference = Column(String(100), unique=True, index=True, nullable=False) # UTR, Bank Ref, or Receipt No
    payment_date = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc), nullable=False)
    admin_id = Column(String(36), nullable=True)
    admin_name = Column(String(100), nullable=True)
    notes = Column(Text, nullable=True)
    created_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc))


class CodCashDeposit(Base):
    __tablename__ = "cod_cash_deposits"
    
    id = Column(String(36), primary_key=True, default=generate_uuid)
    runner_id = Column(String(36), ForeignKey("runners.id"), nullable=False, index=True)
    runner_name = Column(String(100), nullable=True)
    amount = Column(Float, nullable=False)
    receipt_reference = Column(String(100), unique=True, index=True, nullable=False)
    admin_id = Column(String(36), nullable=True)
    admin_name = Column(String(100), nullable=True)
    notes = Column(Text, nullable=True)
    deposited_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc))


class OrderIdempotencyKey(Base):
    """Stores per-customer checkout idempotency keys to prevent duplicate orders on retries/double-taps."""
    __tablename__ = "order_idempotency_keys"
    __table_args__ = (
        UniqueConstraint("customer_id", "idempotency_key", name="uq_customer_order_idempotency"),
    )

    id = Column(String(36), primary_key=True, default=generate_uuid)
    customer_id = Column(String(36), ForeignKey("users.id"), nullable=False, index=True)
    idempotency_key = Column(String(128), nullable=False)
    order_id = Column(String(36), ForeignKey("orders.id"), nullable=False, index=True)
    created_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc))


class RevokedToken(Base):
    """Persists logged-out / revoked JWT hashes across restarts and workers."""
    __tablename__ = "revoked_tokens"

    token_hash = Column(String(64), primary_key=True)
    user_id = Column(String(36), nullable=True, index=True)
    expires_at = Column(UTCDateTime, nullable=True)
    revoked_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc), nullable=False)


class ReturnRequest(Base):
    """Unified return, refund & exchange request across Grocery, Food, Fashion, Footwear & Electronics."""
    __tablename__ = "return_requests"

    id = Column(String(36), primary_key=True, default=generate_uuid)
    order_id = Column(String(36), ForeignKey("orders.id"), nullable=False, index=True)
    order_item_id = Column(String(36), ForeignKey("order_items.id"), nullable=True)
    product_id = Column(String(36), nullable=True)
    customer_id = Column(String(36), ForeignKey("users.id"), nullable=False, index=True)
    store_id = Column(String(36), ForeignKey("stores.id"), nullable=False, index=True)
    runner_id = Column(String(36), ForeignKey("runners.id"), nullable=True, index=True)
    category = Column(String(50), nullable=True)
    quantity = Column(Integer, default=1, nullable=False)
    request_type = Column(String(20), default="REFUND", nullable=False) # REFUND, REPLACEMENT, EXCHANGE
    complaint_subtype = Column(String(40), nullable=True) # MISSING_ITEM, QUANTITY_MISMATCH, WRONG_ITEM, DAMAGED_ITEM, EXPIRED_ITEM, DELIVERY_ISSUE, SIZE_MISMATCH, QUALITY_ISSUE
    reason = Column(String(255), nullable=False)
    notes = Column(Text, nullable=True)
    evidence_urls_json = Column(Text, nullable=True)
    requested_variant_id = Column(String(80), nullable=True)
    requested_variant_label = Column(String(120), nullable=True)
    requested_size = Column(String(40), nullable=True)
    requested_colour = Column(String(40), nullable=True)
    no_pickup_required = Column(Boolean, default=False, nullable=False) # Food / perishable refund or redelivery
    statutory_exception = Column(Boolean, default=False, nullable=False)
    return_window_hours = Column(Integer, default=24, nullable=False)
    status = Column(String(40), default="REQUESTED", nullable=False)
    # Statuses: REQUESTED, VENDOR_APPROVED, VENDOR_FLAGGED, APPROVED, APPROVED_FOR_REFUND, PICKUP_ASSIGNED, PICKED_UP, EXCHANGE_OUT_FOR_DELIVERY, COMPLETED, REJECTED
    vendor_status = Column(String(30), default="PENDING", nullable=False)
    vendor_notes = Column(Text, nullable=True)
    admin_status = Column(String(30), default="PENDING", nullable=False)
    admin_notes = Column(Text, nullable=True)
    rejection_reason = Column(Text, nullable=True)
    responsibility = Column(String(30), nullable=True) # VENDOR, RUNNER, PLATFORM, CUSTOMER, NEUTRAL
    responsibility_notes = Column(Text, nullable=True)
    responsibility_decided_by = Column(String(36), nullable=True)
    responsibility_decided_at = Column(UTCDateTime, nullable=True)
    runner_compensation_amount = Column(Float, default=0.0, server_default=text("0.0"), nullable=False)
    pickup_otp = Column(String(10), nullable=True)
    exchange_delivery_otp = Column(String(10), nullable=True)
    pickup_completed_at = Column(UTCDateTime, nullable=True)
    refund_id = Column(String(36), nullable=True)
    refund_status = Column(String(30), nullable=True)
    gateway_refund_id = Column(String(100), nullable=True)
    refund_method = Column(String(40), nullable=True)
    refund_timeline = Column(String(120), nullable=True)
    refunded_at = Column(UTCDateTime, nullable=True)
    replacement_id = Column(String(36), nullable=True)
    refund_amount = Column(Float, default=0.0, nullable=False)
    held_vendor_amount = Column(Float, default=0.0, nullable=False)
    restock_applied = Column(Boolean, default=False, nullable=False)
    created_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc), nullable=False)
    updated_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc), onupdate=lambda: datetime.now(timezone.utc), nullable=False)


class CancellationAbuseLog(Base):
    """Audit trail of customer cancellations, genuine exemptions, consecutive strikes (1st/2nd/3rd), 30d expiry, completed resets & admin overrides."""
    __tablename__ = "cancellation_abuse_logs"

    id = Column(String(36), primary_key=True, default=generate_uuid)
    user_id = Column(String(36), ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    order_id = Column(String(36), ForeignKey("orders.id"), nullable=True, index=True)
    event_type = Column(String(40), nullable=False)  # GENUINE_EXEMPT, WARNING_1, COD_DISABLED_2, ACCOUNT_RESTRICTED_3, ORDER_COMPLETED_RESET, ADMIN_RESTORED_COD, ADMIN_RESTORED_ORDERING, ADMIN_CONFIRMED_PERMANENT, ADMIN_RECORDED_OFFENCE, ADMIN_CLEARED_STRIKES, WARNING_EXPIRED
    reason_code = Column(String(60), nullable=True)
    is_abusive = Column(Boolean, default=False, nullable=False)
    genuine_exemption_reason = Column(String(80), nullable=True)
    consecutive_count_after = Column(Integer, default=0, nullable=False)
    offence_tier = Column(Integer, default=0, nullable=False)  # 0=none, 1=warning, 2=cod_disabled, 3=ordering_restricted, 4=permanent_admin
    evidence_json = Column(Text, nullable=True)
    actor_id = Column(String(36), nullable=True)
    actor_role = Column(String(20), nullable=True)
    notes = Column(Text, nullable=True)
    expires_at = Column(UTCDateTime, nullable=True)
    created_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc), nullable=False)


class PartnerLedgerAdjustment(Base):
    """Authoritative vendor recovery clawbacks / hold releases & runner reverse-pickup/exchange/post-dispatch cancel compensations."""
    __tablename__ = "partner_ledger_adjustments"

    id = Column(String(36), primary_key=True, default=generate_uuid)
    partner_type = Column(String(20), nullable=False, index=True)  # 'vendor' | 'runner'
    partner_id = Column(String(36), nullable=False, index=True)    # store.id or runner.id
    user_id = Column(String(36), ForeignKey("users.id"), nullable=True, index=True)
    order_id = Column(String(36), ForeignKey("orders.id"), nullable=True, index=True)
    return_request_id = Column(String(36), nullable=True, index=True)
    refund_id = Column(String(36), nullable=True)
    adjustment_type = Column(String(50), nullable=False)
    # Vendor types: REFUND_HOLD, HOLD_RELEASE, PARTIAL_REFUND_REVERSAL, FULL_REFUND_REVERSAL, REFUND_CLAWBACK_RECOVERY
    # Runner types: POST_DISPATCH_CANCEL_COMP, REVERSE_PICKUP_FEE, EXCHANGE_DELIVERY_FEE, VERIFIED_DAMAGE_RESPONSIBILITY
    amount = Column(Float, nullable=False)  # Positive = partner credit; negative = partner recovery/deduction
    responsibility = Column(String(30), nullable=True)
    status = Column(String(30), default="ACTIVE", nullable=False)  # ACTIVE, RECOVERED, RELEASED, SETTLED, WAIVED
    settled_payout_id = Column(String(36), nullable=True)
    reason = Column(String(255), nullable=True)
    notes = Column(Text, nullable=True)
    actor_id = Column(String(36), nullable=True)
    actor_role = Column(String(20), nullable=True)
    created_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc), nullable=False)
    updated_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc), onupdate=lambda: datetime.now(timezone.utc), nullable=False)


class SavedCardToken(Base):
    """Stores strictly Razorpay-managed network token metadata (never PAN/CVV/PIN) when COFT is enabled."""
    __tablename__ = "saved_card_tokens"

    id = Column(String(36), primary_key=True, default=generate_uuid)
    user_id = Column(String(36), ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    razorpay_customer_id = Column(String(80), nullable=True)
    token_id = Column(String(120), unique=True, nullable=False)
    network = Column(String(30), nullable=True)
    card_type = Column(String(20), nullable=True)
    issuer = Column(String(80), nullable=True)
    last4 = Column(String(4), nullable=False)
    expiry_month = Column(String(4), nullable=True)
    expiry_year = Column(String(8), nullable=True)
    consent_given_at = Column(UTCDateTime, nullable=True)
    is_active = Column(Boolean, default=True, nullable=False)
    created_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc), nullable=False)


class PlatformSetting(Base):
    """Persistent backend-configurable operational & delivery coverage settings."""
    __tablename__ = "platform_settings"

    key = Column(String(64), primary_key=True)
    value_json = Column(Text, nullable=False)
    updated_by = Column(String(36), nullable=True)
    updated_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc), onupdate=lambda: datetime.now(timezone.utc), nullable=False)


class AppConfig(Base):
    """Dynamic launch-offer, platform fee, and customer home banner configuration."""
    __tablename__ = "app_config"

    id = Column(Integer, primary_key=True, default=1)
    launch_offer_active = Column(Boolean, default=True, nullable=False)
    launch_offer_end_date = Column(String(64), nullable=True)
    platform_fee = Column(Float, default=5.0, nullable=False)
    max_free_delivery_km = Column(Float, default=3.0, nullable=False)
    first_order_free_min = Column(Float, default=99.0, nullable=False)
    free_delivery_2km_min = Column(Float, default=199.0, nullable=False)
    free_delivery_3km_min = Column(Float, default=299.0, nullable=False)
    banner_badge = Column(String(120), default="GRAND LAUNCH OFFER • LIMITED TIME", nullable=False)
    banner_headline = Column(String(180), default="FREE Delivery on Your 1st Order (₹99+)", nullable=False)
    banner_subtext = Column(
        Text,
        default="Plus FREE delivery on ₹199+ (within 2 km) & ₹299+ (up to 3 km) from your nearby local shops.",
        nullable=False,
    )
    updated_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc), onupdate=lambda: datetime.now(timezone.utc), nullable=False)


class VillageDirectory(Base):
    """Scalable all-India directory for real verified rural villages and tolas.

    Only verified real coordinates should be populated here (never synthetic/fake lat/lng).
    Queried alongside live geocoders for fuzzy/alias and alternate-spelling lookup nationwide.
    """
    __tablename__ = "village_directory"

    id = Column(String(36), primary_key=True, default=lambda: str(uuid.uuid4()))
    name = Column(String(120), nullable=False, index=True)
    aliases = Column(Text, nullable=True)  # Comma-separated spelling variants / Hindi names
    block = Column(String(100), nullable=True, index=True)
    district = Column(String(100), nullable=True, index=True)
    state = Column(String(100), nullable=True, index=True)
    pincode = Column(String(10), nullable=True, index=True)
    lat = Column(Float, nullable=True)
    lng = Column(Float, nullable=True)
    source = Column(String(40), nullable=False, default="verified_manual")
    created_at = Column(UTCDateTime, default=lambda: datetime.now(timezone.utc), nullable=False)

