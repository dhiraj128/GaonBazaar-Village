from pydantic import BaseModel, Field
from typing import Optional, List, Dict, Any
from datetime import datetime

class OrderItemInput(BaseModel):
    product_id: str
    quantity: int = Field(..., ge=1)
    variant_id: Optional[str] = None
    selected_variant_id: Optional[str] = None
    selected_variant_label: Optional[str] = None
    selected_size: Optional[str] = None
    selected_colour: Optional[str] = None
    selected_addons: List[Dict[str, Any]] = Field(default_factory=list)

class CartSyncRequest(BaseModel):
    store_id: str
    delivery_latitude: Optional[float] = None
    delivery_longitude: Optional[float] = None
    payment_method: Optional[str] = None
    items: List[OrderItemInput] = Field(default_factory=list, description="Cart items (can be empty when clearing cart)")

class CartPriceBreakdown(BaseModel):
    subtotal: float
    delivery_fee: Optional[float] = None
    original_delivery_fee: Optional[float] = None
    platform_fee: float # Dynamic app_config platform fee (default ₹5.00)
    cod_fee: float = 0.0
    total_amount: float
    is_serviceable: bool
    distance_km: Optional[float] = None
    estimated_arrival_minutes: Optional[int] = None
    distance_type: Optional[str] = None
    offer_tag: Optional[str] = None
    free_delivery_threshold: Optional[float] = None
    is_first_order: bool = False
    launch_offer_active: bool = False
    warning: Optional[str] = None

class CreateOrderRequest(BaseModel):
    store_id: str
    delivery_address_id: str
    payment_method: str = "COD" # COD or ONLINE (or submethod alias)
    payment_submethod: Optional[str] = None
    preferred_netbanking_bank: Optional[str] = None
    items: List[OrderItemInput] = Field(..., min_length=1, description="Order items cannot be empty")
    customer_notes: Optional[str] = None
    idempotency_key: Optional[str] = Field(default=None, max_length=512)

class OrderItemDetail(BaseModel):
    id: str
    product_id: str
    name_en: str
    name_hi: str
    unit: str
    unit_price: float
    quantity: int
    total_price: float
    mrp: Optional[float] = None
    vendor_price: Optional[float] = None
    platform_markup: Optional[float] = None
    display_price: Optional[float] = None
    customer_price: Optional[float] = None
    item_margin: Optional[float] = None
    image_url: Optional[str] = None
    category: Optional[str] = None
    selected_variant_id: Optional[str] = None
    selected_variant_label: Optional[str] = None
    selected_size: Optional[str] = None
    selected_colour: Optional[str] = None
    selected_addons: List[Dict[str, Any]] = Field(default_factory=list)
    return_window_hours: int = 24
    device_serial_masked: Optional[str] = None
    device_serial_or_imei: Optional[str] = None

class OrderTimelineDetail(BaseModel):
    status: str
    title: str
    description: Optional[str]
    timestamp: datetime

class OrderResponse(BaseModel):
    id: str
    order_id: Optional[str] = None
    customer_id: str
    vendor_id: Optional[str] = None
    delivery_village: Optional[str] = None
    customer_name: Optional[str] = None
    customer_phone: Optional[str] = None
    store_id: str
    store_name: str
    store_phone: Optional[str] = None
    runner_id: Optional[str]
    runner_name: Optional[str]
    runner_phone: Optional[str]
    delivery_address: str
    store_latitude: Optional[float] = None
    store_longitude: Optional[float] = None
    store_address: Optional[str] = None
    delivery_latitude: Optional[float] = None
    delivery_longitude: Optional[float] = None
    distance_km: Optional[float] = None
    cancellation_reason: Optional[str] = None
    status: str
    subtotal: float
    delivery_fee: float
    original_delivery_fee: Optional[float] = None
    platform_fee: float
    cod_fee: float = 0.0
    total_amount: float
    offer_tag: Optional[str] = None
    free_delivery_threshold: Optional[float] = None
    payment_method: str
    payment_submethod: Optional[str] = None
    payment_status: str
    collection_mode: Optional[str] = None
    food_prep_status: Optional[str] = None
    estimated_prep_minutes: Optional[int] = None
    active_return_status: Optional[str] = None
    held_vendor_amount: Optional[float] = 0.0
    payment_order_id: Optional[str] = None
    razorpay_order_id: Optional[str] = None
    razorpay_key_id: Optional[str] = None
    razorpay_amount_paise: Optional[int] = None
    razorpay_currency: Optional[str] = None
    razorpay_customer_id: Optional[str] = None
    transaction_id: Optional[str] = None
    vendor_processing_deduction: Optional[float] = 0.0
    vendor_processing_gst: Optional[float] = 0.0
    razorpay_gateway_fee_actual: Optional[float] = None
    razorpay_gateway_tax_actual: Optional[float] = None
    deduction_policy_version: Optional[str] = None
    refund_status: Optional[str] = None
    refund_amount: Optional[float] = None
    razorpay_refund_id: Optional[str] = None
    refund_method: Optional[str] = None
    refund_timeline: Optional[str] = None
    responsibility: Optional[str] = None
    cancel_reason_code: Optional[str] = None
    is_abusive_cancel: bool = False
    runner_cancel_compensation: float = 0.0
    handover_code: Optional[str] = None
    delivery_otp: Optional[str] = None
    runner_payout: Optional[float] = None
    placed_at: datetime
    delivered_at: Optional[datetime] = None
    cancel_until: datetime
    can_cancel: bool
    cancel_seconds_remaining: int
    items: List[OrderItemDetail]
    timeline: List[OrderTimelineDetail]

class OrderActionRequest(BaseModel):
    action: str # ACCEPT, REJECT, PACKED, PICKUP, DELIVER, HANDOFF, FOOD_READY
    delivery_otp: Optional[str] = None
    handover_code: Optional[str] = None
    runner_payout: Optional[float] = None
    cash_collected: Optional[bool] = None
    collection_mode: Optional[str] = "CASH" # CASH, ADMIN_QR
    reason: Optional[str] = None
    food_prep_status: Optional[str] = None
    estimated_prep_minutes: Optional[int] = None
    item_serials: Optional[Dict[str, str]] = None


class CreateReturnRequestSchema(BaseModel):
    order_item_id: Optional[str] = None
    product_id: Optional[str] = None
    quantity: int = Field(1, ge=1)
    request_type: str = "REFUND"  # REFUND, REPLACEMENT, EXCHANGE
    complaint_subtype: Optional[str] = None
    reason: str = Field(..., min_length=3, max_length=255)
    notes: Optional[str] = Field(default=None, max_length=1000)
    evidence_urls: List[str] = Field(default_factory=list)
    requested_variant_id: Optional[str] = None
    requested_variant_label: Optional[str] = None
    requested_size: Optional[str] = None
    requested_colour: Optional[str] = None
    statutory_exception: bool = False


class VendorReturnReviewSchema(BaseModel):
    status: str  # APPROVED or FLAGGED
    vendor_notes: Optional[str] = None


class AdminReturnDecisionSchema(BaseModel):
    decision: str  # APPROVED or REJECTED
    admin_notes: Optional[str] = None
    rejection_reason: Optional[str] = None
    runner_id: Optional[str] = None
    auto_execute_refund: bool = False
    responsibility: Optional[str] = None
    responsibility_notes: Optional[str] = None
    runner_compensation_amount: Optional[float] = None


class ExecuteReturnRefundSchema(BaseModel):
    amount: Optional[float] = None
    reason: Optional[str] = None
    manual_refund_reference: Optional[str] = None
    manual_refund_method: Optional[str] = None  # UPI, BANK_TRANSFER, CASH
    admin_notes: Optional[str] = None
    responsibility: Optional[str] = None
    responsibility_notes: Optional[str] = None


class RunnerReturnActionSchema(BaseModel):
    action: str  # ACCEPT_PICKUP, PICKUP_COMPLETE, EXCHANGE_OUT_FOR_DELIVERY, EXCHANGE_DELIVERED
    otp: Optional[str] = None
    restock_item: bool = True
    notes: Optional[str] = None

class SendOrderMessageRequest(BaseModel):
    message_type: str = "TEXT" # TEXT, LOCATION_PIN, LIVE_LOCATION, LIVE_LOCATION_START, LIVE_LOCATION_STOP
    content: Optional[str] = None
    message: Optional[str] = None
    latitude: Optional[float] = None
    longitude: Optional[float] = None
    location_title: Optional[str] = None

class OrderMessageResponse(BaseModel):
    id: str
    order_id: str
    sender_id: str
    sender_role: str
    sender_name: str
    message_type: str
    content: Optional[str] = None
    message: Optional[str] = None
    latitude: Optional[float] = None
    longitude: Optional[float] = None
    location_title: Optional[str] = None
    created_at: datetime
