from pydantic import BaseModel, Field
from typing import Optional, List
from datetime import datetime

class OrderItemInput(BaseModel):
    product_id: str
    quantity: int = Field(..., ge=1)

class CartSyncRequest(BaseModel):
    store_id: str
    delivery_latitude: Optional[float] = None
    delivery_longitude: Optional[float] = None
    payment_method: Optional[str] = None
    items: List[OrderItemInput] = Field(default_factory=list, description="Cart items (can be empty when clearing cart)")

class CartPriceBreakdown(BaseModel):
    subtotal: float
    delivery_fee: Optional[float] = None
    platform_fee: float # ₹3.00
    cod_fee: float = 0.0
    total_amount: float
    is_serviceable: bool
    distance_km: Optional[float] = None
    estimated_arrival_minutes: Optional[int] = None
    distance_type: Optional[str] = None
    warning: Optional[str] = None

class CreateOrderRequest(BaseModel):
    store_id: str
    delivery_address_id: str
    payment_method: str = "COD" # COD or ONLINE
    items: List[OrderItemInput] = Field(..., min_length=1, description="Order items cannot be empty")
    customer_notes: Optional[str] = None
    idempotency_key: Optional[str] = Field(default=None, max_length=128)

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
    customer_price: Optional[float] = None
    item_margin: Optional[float] = None
    image_url: Optional[str] = None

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
    platform_fee: float
    cod_fee: float = 0.0
    total_amount: float
    payment_method: str
    payment_status: str
    collection_mode: Optional[str] = None
    payment_order_id: Optional[str] = None
    transaction_id: Optional[str] = None
    vendor_processing_deduction: Optional[float] = 0.0
    vendor_processing_gst: Optional[float] = 0.0
    razorpay_gateway_fee_actual: Optional[float] = None
    razorpay_gateway_tax_actual: Optional[float] = None
    deduction_policy_version: Optional[str] = None
    refund_status: Optional[str] = None
    refund_amount: Optional[float] = None
    razorpay_refund_id: Optional[str] = None
    delivery_otp: Optional[str] = None
    runner_payout: Optional[float] = None
    placed_at: datetime
    cancel_until: datetime
    can_cancel: bool
    cancel_seconds_remaining: int
    items: List[OrderItemDetail]
    timeline: List[OrderTimelineDetail]

class OrderActionRequest(BaseModel):
    action: str # ACCEPT, REJECT, PACKED, PICKUP, DELIVER, HANDOFF
    delivery_otp: Optional[str] = None
    handover_code: Optional[str] = None
    runner_payout: Optional[float] = None
    cash_collected: Optional[bool] = None
    collection_mode: Optional[str] = "CASH" # CASH, ADMIN_QR
    reason: Optional[str] = None

class SendOrderMessageRequest(BaseModel):
    message_type: str = "TEXT" # TEXT, LOCATION_PIN, LIVE_LOCATION_START, LIVE_LOCATION_STOP
    content: Optional[str] = None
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
    latitude: Optional[float] = None
    longitude: Optional[float] = None
    location_title: Optional[str] = None
    created_at: datetime
