from decimal import Decimal, ROUND_HALF_UP
from app.core.config import settings
from typing import Dict, Any, List, Optional

VENDOR_ONLINE_DEDUCTION_POLICY = "razorpay_vendor_2pct_gst18_v1"
LEGACY_EXEMPT_POLICY = "legacy_exempt"
VENDOR_PROCESSING_FEE_PCT = Decimal("0.02")
VENDOR_PROCESSING_GST_PCT = Decimal("0.18")

def _round_inr(amount: Decimal) -> float:
    return float(amount.quantize(Decimal("0.01"), rounding=ROUND_HALF_UP))

# 4-tier delivery pricing matrix (up to 8.0 km) with exact 80% Runner / 20% Platform split
# Rates in INR Rupees and deterministic Integer-Paise
DEFAULT_PRICING_TIERS = [
    {
        "min_km": 0.0,
        "max_km": 2.0,
        "customer_fee": 15.0,
        "customer_fee_paise": 1500,
        "runner_payout": 12.0,
        "runner_payout_paise": 1200,
        "platform_share": 3.0,
        "platform_share_paise": 300,
    },
    {
        "min_km": 2.0,
        "max_km": 4.0,
        "customer_fee": 20.0,
        "customer_fee_paise": 2000,
        "runner_payout": 16.0,
        "runner_payout_paise": 1600,
        "platform_share": 4.0,
        "platform_share_paise": 400,
    },
    {
        "min_km": 4.0,
        "max_km": 6.0,
        "customer_fee": 25.0,
        "customer_fee_paise": 2500,
        "runner_payout": 20.0,
        "runner_payout_paise": 2000,
        "platform_share": 5.0,
        "platform_share_paise": 500,
    },
    {
        "min_km": 6.0,
        "max_km": 8.0,
        "customer_fee": 35.0,
        "customer_fee_paise": 3500,
        "runner_payout": 28.0,
        "runner_payout_paise": 2800,
        "platform_share": 7.0,
        "platform_share_paise": 700,
    },
]

COD_HANDLING_FEE = 10.0
COD_HANDLING_FEE_PAISE = 1000

# Configurable in-memory active pricing policy (can be updated via Admin API)
ACTIVE_PRICING_POLICY = {
    "version": "v4_rural_8km_4tier",
    "platform_fee": 3.0,
    "platform_fee_paise": 300,
    "cod_fee": COD_HANDLING_FEE,
    "cod_fee_paise": COD_HANDLING_FEE_PAISE,
    "max_geofence_km": 8.0,
    "tiers": DEFAULT_PRICING_TIERS
}

def is_distance_deliverable(distance_km: float) -> bool:
    """Checks whether the distance is strictly within the 8.0 km geofence limit."""
    effective_max = min(
        float(ACTIVE_PRICING_POLICY.get("max_geofence_km", settings.MAX_DELIVERY_RADIUS_KM)),
        float(settings.MAX_DELIVERY_RADIUS_KM),
    )
    return distance_km <= effective_max

def get_tier_for_distance(distance_km: float) -> Dict[str, Any]:
    """Find the applicable pricing tier for a given distance in km."""
    for tier in ACTIVE_PRICING_POLICY["tiers"]:
        if tier["min_km"] == 0.0 and distance_km <= tier["max_km"]:
            return tier
        elif tier["min_km"] < distance_km <= tier["max_km"]:
            return tier
    # If beyond max tier or edge case, use highest tier within geofence
    return ACTIVE_PRICING_POLICY["tiers"][-1]

def calculate_delivery_fee(distance_km: float) -> float:
    """
    Returns the customer delivery fee in Rupees.
    Supports legacy 4-tier checks and proposed 5-tier pricing.
    """
    tier = get_tier_for_distance(distance_km)
    return float(tier["customer_fee"])

def calculate_delivery_fee_paise(distance_km: float) -> int:
    """Returns deterministic integer-paise customer delivery fee."""
    tier = get_tier_for_distance(distance_km)
    return int(tier["customer_fee_paise"])

def calculate_runner_payout(distance_km: float) -> float:
    """Returns the single-delivery runner payout in Rupees."""
    tier = get_tier_for_distance(distance_km)
    return float(tier["runner_payout"])

def calculate_runner_payout_paise(distance_km: float) -> int:
    """Returns deterministic integer-paise single-delivery runner payout."""
    tier = get_tier_for_distance(distance_km)
    return int(tier["runner_payout_paise"])

def calculate_platform_delivery_share(distance_km: float) -> float:
    """Returns the platform gross delivery share in Rupees."""
    tier = get_tier_for_distance(distance_km)
    return float(tier["platform_share"])

def calculate_batch_payout(num_orders: int, route_distance_km: float) -> Dict[str, Any]:
    """
    Multiple-Order Batch Payout Algorithm (Part 4.6):
    - Base store pickup compensation: ₹10 (1000 paise)
    - Per drop-off customer stop compensation: ₹8 (800 paise) per order
    - Route transit distance rate: ₹6 (600 paise) per km
    Returns total batch payout, breakdown, and integer paise.
    """
    base_pickup_paise = 1000
    drop_fee_paise = num_orders * 800
    distance_fee_paise = int(round(route_distance_km * 600))
    total_payout_paise = base_pickup_paise + drop_fee_paise + distance_fee_paise
    total_payout_rupees = round(total_payout_paise / 100.0, 2)
    
    return {
        "num_orders": num_orders,
        "route_distance_km": round(route_distance_km, 2),
        "base_pickup_rupees": 10.0,
        "drop_fees_rupees": round(drop_fee_paise / 100.0, 2),
        "distance_fee_rupees": round(distance_fee_paise / 100.0, 2),
        "total_payout_rupees": total_payout_rupees,
        "total_payout_paise": total_payout_paise,
    }

def calculate_order_totals(subtotal: float, distance_km: float, payment_method: str = "ONLINE") -> Dict[str, float]:
    """
    Calculates subtotal, delivery fee, platform fee (strict ₹3.00), COD handling fee (₹10.00 only for COD), and final amount.
    All computed with deterministic integer-paise arithmetic to eliminate floating-point drift.
    """
    subtotal_paise = int(round(subtotal * 100))
    delivery_fee_paise = calculate_delivery_fee_paise(distance_km)
    platform_fee_paise = int(round(ACTIVE_PRICING_POLICY["platform_fee"] * 100))
    normalized_method = (payment_method or "ONLINE").strip().upper()
    cod_fee_paise = int(round(ACTIVE_PRICING_POLICY.get("cod_fee_paise", COD_HANDLING_FEE_PAISE))) if normalized_method == "COD" else 0
    total_amount_paise = subtotal_paise + delivery_fee_paise + platform_fee_paise + cod_fee_paise

    return {
        "subtotal": round(subtotal_paise / 100.0, 2),
        "delivery_fee": round(delivery_fee_paise / 100.0, 2),
        "platform_fee": round(platform_fee_paise / 100.0, 2),
        "cod_fee": round(cod_fee_paise / 100.0, 2),
        "total_amount": round(total_amount_paise / 100.0, 2)
    }


def compute_item_pricing(vendor_price: float, mrp: Any = None) -> Dict[str, Any]:
    """
    Computes platform customer price and platform margin based on vendor price and optional MRP:
    - Validation: If MRP > 0 and vendor_price > MRP -> raise ValueError("Selling price cannot exceed printed MRP.")
    - Rule A (Packaged item priced below MRP): If MRP > 0 and vendor_price < MRP -> customer_price = min(vendor_price + 2.0, mrp)
    - Rule B (Packaged item priced equal to MRP): If MRP > 0 and vendor_price == MRP -> customer_price = vendor_price
    - Rule C (Loose / Non-MRP item): If MRP is None or <= 0 -> customer_price = vendor_price + 4.0
    - item_margin = round(customer_price - vendor_price, 2)
    """
    v_price = round(float(vendor_price), 2)
    mrp_val = round(float(mrp), 2) if mrp is not None and float(mrp) > 0 else None

    if mrp_val is not None:
        if v_price > mrp_val:
            raise ValueError("Selling price cannot exceed printed MRP.")
        elif v_price < mrp_val:
            customer_price = round(min(v_price + 2.0, mrp_val), 2)
        else:
            customer_price = round(v_price, 2)
    else:
        customer_price = round(v_price + 4.0, 2)

    item_margin = round(customer_price - v_price, 2)
    return {
        "mrp": mrp_val,
        "vendor_price": v_price,
        "customer_price": customer_price,
        "item_margin": item_margin
    }


def compute_vendor_online_deduction_breakdown(gross_vendor_price: float) -> Dict[str, float]:
    """
    Computes Razorpay online processing deduction strictly on Vendor's original product price:
    - 2% processing deduction on gross_vendor_price
    - 18% GST on that 2% processing deduction
    Example: 100.00 -> deduction 2.00, gst 0.36, total_deduction 2.36, net_vendor_earning 97.64.
    """
    gross = Decimal(str(max(0.0, float(gross_vendor_price))))
    deduction = Decimal(str(_round_inr(gross * VENDOR_PROCESSING_FEE_PCT)))
    gst = Decimal(str(_round_inr(deduction * VENDOR_PROCESSING_GST_PCT)))
    total_deduction = Decimal(str(_round_inr(deduction + gst)))
    net = max(Decimal("0.00"), Decimal(str(_round_inr(gross - total_deduction))))
    return {
        "gross_vendor_price": _round_inr(gross),
        "processing_deduction": _round_inr(deduction),
        "processing_gst": _round_inr(gst),
        "total_deduction": _round_inr(total_deduction),
        "net_vendor_earning": _round_inr(net),
    }


def get_order_vendor_gross(order: Any) -> float:
    """Returns gross vendor item price sum (excluding product markup, delivery fee, and platform fee)."""
    items = getattr(order, "items", None)
    if items:
        v_sum = sum(
            (getattr(i, "vendor_price", None) or getattr(i, "unit_price", 0.0) or 0.0)
            * (getattr(i, "quantity", 0) or 0)
            for i in items
        )
        return round(float(v_sum), 2)
    return round(float(getattr(order, "subtotal", 0.0) or 0.0), 2)


def apply_vendor_online_deduction(
    order: Any,
    razorpay_fee_paise: Optional[int] = None,
    razorpay_tax_paise: Optional[int] = None,
) -> Dict[str, float]:
    """
    Stamps the 2% + 18% GST vendor deduction onto a newly paid Razorpay ONLINE order.
    Never modifies legacy_exempt historical orders or COD orders.
    Also records Razorpay's actual gateway fee & tax separately if supplied by Razorpay API/webhook.
    """
    gross = get_order_vendor_gross(order)
    p_method = (getattr(order, "payment_method", None) or "COD").upper()
    p_status = (getattr(order, "payment_status", None) or "PENDING").upper()

    if p_method != "ONLINE" or p_status != "PAID":
        return {
            "gross_vendor_price": gross,
            "processing_deduction": 0.0,
            "processing_gst": 0.0,
            "total_deduction": 0.0,
            "net_vendor_earning": gross,
        }

    if getattr(order, "deduction_policy_version", None) == LEGACY_EXEMPT_POLICY:
        existing_ded = round(float(getattr(order, "vendor_processing_deduction", 0.0) or 0.0), 2)
        existing_gst = round(float(getattr(order, "vendor_processing_gst", 0.0) or 0.0), 2)
        total_ded = round(existing_ded + existing_gst, 2)
        return {
            "gross_vendor_price": gross,
            "processing_deduction": existing_ded,
            "processing_gst": existing_gst,
            "total_deduction": total_ded,
            "net_vendor_earning": max(0.0, round(gross - total_ded, 2)),
        }

    breakdown = compute_vendor_online_deduction_breakdown(gross)
    order.vendor_processing_deduction = breakdown["processing_deduction"]
    order.vendor_processing_gst = breakdown["processing_gst"]
    order.deduction_policy_version = VENDOR_ONLINE_DEDUCTION_POLICY
    order.online_gateway_fee = 0.0

    if razorpay_fee_paise is not None:
        order.razorpay_gateway_fee_actual = round(float(razorpay_fee_paise) / 100.0, 2)
    if razorpay_tax_paise is not None:
        order.razorpay_gateway_tax_actual = round(float(razorpay_tax_paise) / 100.0, 2)
    return breakdown


def calculate_vendor_order_earnings(order: Any) -> Dict[str, float]:
    """
    Single authoritative helper for Vendor earnings & deductions across Vendor & Admin endpoints.
    - COD orders: 0 deduction, net == gross.
    - Historical / legacy_exempt orders: 0 deduction (already settled/historical orders remain untouched).
    - Successful Razorpay ONLINE orders under active policy: 2% of vendor original product price + 18% GST on that 2%.
    """
    gross = get_order_vendor_gross(order)
    p_method = (getattr(order, "payment_method", None) or "COD").upper()
    p_status = (getattr(order, "payment_status", None) or "PENDING").upper()
    policy = getattr(order, "deduction_policy_version", None)

    if p_method == "ONLINE" and p_status == "PAID" and policy == VENDOR_ONLINE_DEDUCTION_POLICY:
        stored_ded = getattr(order, "vendor_processing_deduction", None)
        stored_gst = getattr(order, "vendor_processing_gst", None)
        if stored_ded is not None and stored_gst is not None:
            ded = round(float(stored_ded), 2)
            gst = round(float(stored_gst), 2)
            total_ded = round(ded + gst, 2)
            return {
                "gross_vendor_price": gross,
                "processing_deduction": ded,
                "processing_gst": gst,
                "total_deduction": total_ded,
                "net_vendor_earning": max(0.0, round(gross - total_ded, 2)),
            }
        return compute_vendor_online_deduction_breakdown(gross)

    return {
        "gross_vendor_price": gross,
        "processing_deduction": 0.0,
        "processing_gst": 0.0,
        "total_deduction": 0.0,
        "net_vendor_earning": gross,
    }

