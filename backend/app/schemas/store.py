from pydantic import BaseModel, Field
from typing import Optional, List


class CategoryCreate(BaseModel):
    id: str
    name_en: str
    name_hi: str
    icon_key: str = "category"
    image_url: Optional[str] = None
    subcategories: List[str] = Field(default_factory=list)
    sort_order: int = 100
    is_active: bool = True
    markup_pct: float = 0.0
    max_markup_amount: Optional[float] = None
    return_window_hours: int = 24
    return_resolution: str = "REFUND_OR_REPLACEMENT"
    uses_existing_grocery_rules: bool = True


class CategoryUpdate(BaseModel):
    name_en: Optional[str] = None
    name_hi: Optional[str] = None
    icon_key: Optional[str] = None
    image_url: Optional[str] = None
    subcategories: Optional[List[str]] = None
    sort_order: Optional[int] = None
    is_active: Optional[bool] = None
    markup_pct: Optional[float] = None
    max_markup_amount: Optional[float] = None
    return_window_hours: Optional[int] = None
    return_resolution: Optional[str] = None
    uses_existing_grocery_rules: Optional[bool] = None


class CategoryResponse(BaseModel):
    id: str
    name_en: str
    name_hi: str
    icon_key: str = "category"
    image_url: Optional[str] = None
    subcategories: List[str] = Field(default_factory=list)
    sort_order: int = 100
    is_active: bool = True
    markup_pct: float = 0.0
    max_markup_amount: Optional[float] = None
    return_window_hours: int = 24
    return_resolution: str = "REFUND_OR_REPLACEMENT"
    uses_existing_grocery_rules: bool = True
    mrp_mode: str = "optional"
    allow_below_mrp_markup: bool = False
    min_mrp_gap: float = 20.0
    slabs_json: str = "[]"
    review_mode: str = "flagged"
    review_price_threshold: Optional[float] = None
    main_category_id: Optional[str] = None
    main_category_en: Optional[str] = None
    main_category_hi: Optional[str] = None
    main_category_sort_order: Optional[int] = None


class CategoryGroupResponse(BaseModel):
    id: str
    name_en: str
    name_hi: str
    icon_key: str = "category"
    image_url: Optional[str] = None
    sort_order: int = 100
    member_category_ids: List[str] = Field(default_factory=list)
    subcategories: List[str] = Field(default_factory=list)


class StoreProductResponse(BaseModel):
    id: str
    store_id: str
    global_product_id: Optional[str]
    name_en: str
    name_hi: str
    category: str
    subcategory: Optional[str] = None
    brand: Optional[str] = None
    variant: Optional[str] = None
    sku_barcode: Optional[str] = None
    unit: str
    price: float
    mrp: Optional[float] = None
    vendor_price: Optional[float] = None
    platform_markup: Optional[float] = None
    admin_markup_override: Optional[float] = None
    effective_markup: Optional[float] = None
    display_price: Optional[float] = None
    customer_price: Optional[float] = None
    item_margin: Optional[float] = None
    image_url: str
    thumbnail_url: Optional[str] = None
    gallery_urls: List[str] = Field(default_factory=list)
    specifications: dict = Field(default_factory=dict)
    variants: List[dict] = Field(default_factory=list)
    warranty_info: Optional[str] = None
    return_policy_summary: Optional[str] = None
    return_window_hours: int = 24
    requires_serial_tracking: bool = False
    in_stock: bool
    stock_quantity: int
    approval_status: str = "approved"
    review_reason: Optional[str] = None
    rejection_reason: Optional[str] = None
    reviewed_by: Optional[str] = None
    reviewed_at: Optional[str] = None
    catalog_mrp: Optional[float] = None
    image_status: str = "VERIFIED"
    image_source: Optional[str] = None
    is_master_linked: bool = False
    admin_review_notes: Optional[str] = None


class VendorProductResponse(BaseModel):
    """Strict Vendor-facing product contract: omits platform_markup, admin_markup_override, effective_markup, display_price, and review_reason."""
    id: str
    store_id: str
    global_product_id: Optional[str] = None
    name_en: str
    name_hi: str
    category: str
    subcategory: Optional[str] = None
    brand: Optional[str] = None
    variant: Optional[str] = None
    sku_barcode: Optional[str] = None
    unit: str
    price: float  # Equal to vendor_price
    vendor_price: float
    mrp: Optional[float] = None
    image_url: str
    thumbnail_url: Optional[str] = None
    gallery_urls: List[str] = Field(default_factory=list)
    specifications: dict = Field(default_factory=dict)
    variants: List[dict] = Field(default_factory=list)
    warranty_info: Optional[str] = None
    return_policy_summary: Optional[str] = None
    return_window_hours: int = 24
    requires_serial_tracking: bool = False
    in_stock: bool
    stock_quantity: int
    approval_status: str = "approved"
    rejection_reason: Optional[str] = None
    image_status: str = "VERIFIED"
    image_source: Optional[str] = None
    is_master_linked: bool = False

class StoreResponse(BaseModel):
    id: str
    owner_id: str
    shop_name: str
    owner_name: str
    category: str
    latitude: float
    longitude: float
    village: str
    panchayat: Optional[str] = None
    landmark: Optional[str]
    block: str
    district: str
    state: Optional[str] = ""
    pin_code: Optional[str] = None
    delivery_radius_km: Optional[float] = 8.0
    is_pilot: bool = False
    pilot_tag: Optional[str] = None
    is_online: bool
    is_approved: bool
    onboarding_submitted: bool = True
    rejection_reason: Optional[str] = None
    kyc_status: str = "unverified"
    aadhaar_verified: bool = False
    manual_kyc_submitted: bool = False
    is_suspended: bool = False
    is_featured: bool
    rating: float
    banner_url: Optional[str]
    upi_id: Optional[str] = None
    payout_method: Optional[str] = None
    payout_verification_status: Optional[str] = None
    payout_account_summary: Optional[str] = None
    is_payout_verified: bool = False
    fssai_license: Optional[str] = None
    fssai_verified: bool = False
    supports_prepared_food: bool = False
    default_prep_minutes: Optional[int] = None
    gst_number: Optional[str] = None
    gst_verification_status: Optional[str] = None
    operating_hours: Optional[dict] = None
    open_time: Optional[str] = None
    close_time: Optional[str] = None
    weekly_holidays: List[str] = Field(default_factory=list)
    temporary_closed: bool = False
    temporary_closed_reason: Optional[str] = None
    distance_km: Optional[float] = None
    is_serviceable: Optional[bool] = True

class GlobalCatalogResponse(BaseModel):
    id: str
    name_en: str
    name_hi: str
    category: str
    subcategory: Optional[str] = None
    brand: Optional[str] = None
    variant: Optional[str] = None
    permitted_variants: List[str] = Field(default_factory=list)
    sku_barcode: Optional[str] = None
    default_unit: str
    suggested_mrp: float
    image_url: str
    thumbnail_url: Optional[str] = None
    tags: Optional[str]
    aliases: Optional[str] = None
    specifications: dict = Field(default_factory=dict)
    warranty_info: Optional[str] = None
    requires_serial_tracking: bool = False
    image_verified: bool = True
    image_source: Optional[str] = None
    is_active: bool = True

class AddProductToStoreRequest(BaseModel):
    global_product_id: Optional[str] = None
    product_name: Optional[str] = None
    custom_name_en: Optional[str] = None
    custom_name_hi: Optional[str] = None
    name_en: Optional[str] = None
    name_hi: Optional[str] = None
    category: str
    subcategory: Optional[str] = None
    brand: Optional[str] = None
    variant: Optional[str] = None
    sku_barcode: Optional[str] = None
    unit: Optional[str] = None
    price: Optional[float] = None
    vendor_price: Optional[float] = None
    mrp: Optional[float] = None
    clear_mrp: bool = False
    image_url: Optional[str] = None
    stock_quantity: int = 0
    in_stock: bool = True
    is_new_product: Optional[bool] = None
    submit_for_review: Optional[bool] = None
    gallery_urls: List[str] = Field(default_factory=list)
    specifications: dict = Field(default_factory=dict)
    variants: List[dict] = Field(default_factory=list)
    warranty_info: Optional[str] = None
    return_policy_summary: Optional[str] = None
    requires_serial_tracking: bool = False


class VendorProductReviewRequest(BaseModel):
    status: str  # approved | pending_review | rejected (accepts uppercase legacy too)
    notes: Optional[str] = None
    rejection_reason: Optional[str] = None
    admin_markup_override: Optional[float] = None
    clear_admin_markup_override: bool = False
    mrp: Optional[float] = None
    image_url: Optional[str] = None
    image_verified: Optional[bool] = None
    promote_to_catalog: bool = False
    name_en: Optional[str] = None
    name_hi: Optional[str] = None
    category: Optional[str] = None
    subcategory: Optional[str] = None
    brand: Optional[str] = None
    variant: Optional[str] = None
    sku_barcode: Optional[str] = None
    default_unit: Optional[str] = None
    suggested_mrp: Optional[float] = None


class VendorImageUploadJsonRequest(BaseModel):
    filename: str = "product.jpg"
    content_base64: str
    rotate_degrees: int = 0
    crop_x: Optional[float] = None
    crop_y: Optional[float] = None
    crop_w: Optional[float] = None
    crop_h: Optional[float] = None


class VendorProductUpdateRequest(BaseModel):
    name_en: Optional[str] = None
    name_hi: Optional[str] = None
    custom_name_en: Optional[str] = None
    custom_name_hi: Optional[str] = None
    category: Optional[str] = None
    subcategory: Optional[str] = None
    brand: Optional[str] = None
    variant: Optional[str] = None
    sku_barcode: Optional[str] = None
    unit: Optional[str] = None
    price: Optional[float] = None
    vendor_price: Optional[float] = None
    mrp: Optional[float] = None
    clear_mrp: bool = False
    stock_quantity: Optional[int] = None
    in_stock: Optional[bool] = None
    image_url: Optional[str] = None
    gallery_urls: Optional[List[str]] = None
    specifications: Optional[dict] = None
    variants: Optional[List[dict]] = None
    warranty_info: Optional[str] = None
    return_policy_summary: Optional[str] = None
    requires_serial_tracking: Optional[bool] = None


class StoreProfileUpdateRequest(BaseModel):
    shop_name: Optional[str] = None
    owner_name: Optional[str] = None
    category: Optional[str] = None
    banner_url: Optional[str] = None
    gst_number: Optional[str] = None
    fssai_license: Optional[str] = None
    supports_prepared_food: Optional[bool] = None
    default_prep_minutes: Optional[int] = None
    open_time: Optional[str] = None
    close_time: Optional[str] = None
    weekly_holidays: Optional[List[str]] = None
    temporary_closed: Optional[bool] = None
    temporary_closed_reason: Optional[str] = None


class CatalogTranslateRequest(BaseModel):
    text: str
    source_lang: Optional[str] = None  # "en", "hi", or None (auto-detect)

class StoreRegistrationRequest(BaseModel):
    shop_name: str
    owner_name: Optional[str] = None
    category: str
    latitude: float
    longitude: float
    village: str
    panchayat: Optional[str] = None
    landmark: Optional[str] = None
    block: Optional[str] = ""
    district: Optional[str] = ""
    state: Optional[str] = ""
    pin_code: Optional[str] = None
    banner_url: Optional[str] = None
    payout_method: Optional[str] = None
    upi_id: Optional[str] = None
    confirm_upi_id: Optional[str] = None
    account_holder_name: Optional[str] = None
    account_number: Optional[str] = None
    confirm_account_number: Optional[str] = None
    ifsc_code: Optional[str] = None
    aadhaar_front_url: Optional[str] = None
    aadhaar_back_url: Optional[str] = None
    selfie_url: Optional[str] = None
    fssai_license: Optional[str] = None
    gst_certificate: Optional[str] = None
    gst_number: Optional[str] = None

class StoreStatusUpdate(BaseModel):
    is_online: bool

class ProductStockUpdate(BaseModel):
    in_stock: Optional[bool] = None
    stock_quantity: Optional[int] = None
    price: Optional[float] = None
    vendor_price: Optional[float] = None
    mrp: Optional[float] = None
    clear_mrp: bool = False

