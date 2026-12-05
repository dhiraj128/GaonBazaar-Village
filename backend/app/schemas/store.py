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


class CategoryUpdate(BaseModel):
    name_en: Optional[str] = None
    name_hi: Optional[str] = None
    icon_key: Optional[str] = None
    image_url: Optional[str] = None
    subcategories: Optional[List[str]] = None
    sort_order: Optional[int] = None
    is_active: Optional[bool] = None


class CategoryResponse(BaseModel):
    id: str
    name_en: str
    name_hi: str
    icon_key: str = "category"
    image_url: Optional[str] = None
    subcategories: List[str] = Field(default_factory=list)
    sort_order: int = 100
    is_active: bool = True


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
    customer_price: Optional[float] = None
    item_margin: Optional[float] = None
    image_url: str
    in_stock: bool
    stock_quantity: int
    approval_status: str = "APPROVED"
    image_status: str = "VERIFIED"
    image_source: Optional[str] = None
    is_master_linked: bool = False
    admin_review_notes: Optional[str] = None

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
    state: Optional[str] = "Bihar"
    pin_code: Optional[str] = None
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
    fssai_license: Optional[str] = None
    gst_number: Optional[str] = None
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
    tags: Optional[str]
    aliases: Optional[str] = None
    image_verified: bool = True
    image_source: Optional[str] = None
    is_active: bool = True

class AddProductToStoreRequest(BaseModel):
    global_product_id: Optional[str] = None
    custom_name_en: Optional[str] = None
    custom_name_hi: Optional[str] = None
    name_en: Optional[str] = None
    name_hi: Optional[str] = None
    category: str
    subcategory: Optional[str] = None
    brand: Optional[str] = None
    variant: Optional[str] = None
    sku_barcode: Optional[str] = None
    unit: str
    price: Optional[float] = None
    vendor_price: Optional[float] = None
    mrp: Optional[float] = None
    image_url: Optional[str] = None
    stock_quantity: int = 50
    in_stock: bool = True
    is_new_product: Optional[bool] = None
    submit_for_review: Optional[bool] = None


class VendorProductReviewRequest(BaseModel):
    status: str  # APPROVED or REJECTED
    notes: Optional[str] = None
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

class StoreRegistrationRequest(BaseModel):
    shop_name: str
    owner_name: Optional[str] = None
    category: str
    latitude: float
    longitude: float
    village: str
    panchayat: Optional[str] = None
    landmark: Optional[str] = None
    block: Optional[str] = "Rural Hub"
    district: Optional[str] = "District"
    state: Optional[str] = "Bihar"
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

