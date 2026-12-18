import re
from datetime import datetime, timedelta, timezone
from decimal import Decimal, ROUND_HALF_UP
from app.core.config import settings
from typing import Dict, Any, List, Optional, Tuple

VENDOR_ONLINE_DEDUCTION_POLICY = "razorpay_vendor_2pct_gst18_v1"
VENDOR_ACTUAL_TXN_DEDUCTION_POLICY = "razorpay_actual_txn_v1"
LEGACY_EXEMPT_POLICY = "legacy_exempt"
VENDOR_PROCESSING_FEE_PCT = Decimal("0.02")
VENDOR_PROCESSING_GST_PCT = Decimal("0.18")
NON_UPI_ACTUAL_FEE_SUBMETHODS = {"CARD", "DEBIT_CARD", "CREDIT_CARD", "NETBANKING", "EMI", "CARDLESS_EMI"}


def _canon_category_key(category: Optional[str]) -> str:
    raw = re.sub(r"[^a-z0-9]", "", (category or "").strip().lower())
    aliases = {
        "preparedfood": "food",
        "food": "food",
        "restaurant": "food",
        "restaurants": "food",
        "foodandrestaurants": "food",
        "fashion": "fashion",
        "clothing": "fashion",
        "fashionandclothing": "fashion",
        "footwear": "footwear",
        "shoes": "footwear",
        "smartphones": "mobiles",
        "smartphonesandtablets": "mobiles",
        "mobiles": "mobiles",
        "mobilesandtablets": "mobiles",
        "phone": "mobiles",
        "phones": "mobiles",
        "laptops": "laptops",
        "laptop": "laptops",
        "laptopsandcomputers": "laptops",
        "electronics": "electronics",
        "tv": "electronics",
        "televisions": "electronics",
        "electronicsandtvs": "electronics",
        "mobileaccessories": "mobileaccessories",
        "mobileacc": "mobileaccessories",
        "accessories": "mobileaccessories",
        "homeappliances": "homeappliances",
        "appliances": "homeappliances",
        "beauty": "beauty",
        "beautyproducts": "beauty",
        "beautyandpersonalcare": "beauty",
    }
    return aliases.get(raw, raw or "grocery")


DEFAULT_CATEGORY_PRICING_RULES: Dict[str, Dict[str, Any]] = {
    "vegetables": {"category_id": "Vegetables", "markup_pct": 0.0, "max_markup_amount": None, "return_window_hours": 2, "return_resolution": "REFUND_OR_REPLACEMENT", "uses_existing_grocery_rules": True},
    "fruits": {"category_id": "Fruits", "markup_pct": 0.0, "max_markup_amount": None, "return_window_hours": 2, "return_resolution": "REFUND_OR_REPLACEMENT", "uses_existing_grocery_rules": True},
    "grocery": {"category_id": "Grocery", "markup_pct": 0.0, "max_markup_amount": None, "return_window_hours": 24, "return_resolution": "REFUND_OR_REPLACEMENT", "uses_existing_grocery_rules": True},
    "dairy": {"category_id": "Dairy", "markup_pct": 0.0, "max_markup_amount": None, "return_window_hours": 2, "return_resolution": "REFUND_OR_REPLACEMENT", "uses_existing_grocery_rules": True},
    "snacks": {"category_id": "Snacks", "markup_pct": 0.0, "max_markup_amount": None, "return_window_hours": 24, "return_resolution": "REFUND_OR_REPLACEMENT", "uses_existing_grocery_rules": True},
    "pooja": {"category_id": "Pooja", "markup_pct": 0.0, "max_markup_amount": None, "return_window_hours": 24, "return_resolution": "REFUND_OR_REPLACEMENT", "uses_existing_grocery_rules": True},
    "electrical": {"category_id": "Electrical", "markup_pct": 0.0, "max_markup_amount": None, "return_window_hours": 48, "return_resolution": "REPLACEMENT_OR_REFUND", "uses_existing_grocery_rules": True},
    "personalcare": {"category_id": "PersonalCare", "markup_pct": 0.0, "max_markup_amount": None, "return_window_hours": 24, "return_resolution": "REFUND_OR_REPLACEMENT", "uses_existing_grocery_rules": True},
    "cleaning": {"category_id": "Cleaning", "markup_pct": 0.0, "max_markup_amount": None, "return_window_hours": 24, "return_resolution": "REFUND_OR_REPLACEMENT", "uses_existing_grocery_rules": True},
    "household": {"category_id": "Household", "markup_pct": 0.0, "max_markup_amount": None, "return_window_hours": 24, "return_resolution": "REFUND_OR_REPLACEMENT", "uses_existing_grocery_rules": True},
    "kitchen": {"category_id": "Kitchen", "markup_pct": 0.0, "max_markup_amount": None, "return_window_hours": 24, "return_resolution": "REFUND_OR_REPLACEMENT", "uses_existing_grocery_rules": True},
    "stationery": {"category_id": "Stationery", "markup_pct": 0.0, "max_markup_amount": None, "return_window_hours": 24, "return_resolution": "REFUND_OR_REPLACEMENT", "uses_existing_grocery_rules": True},
    "food": {"category_id": "Food", "markup_pct": 2.0, "max_markup_amount": 10.0, "return_window_hours": 2, "return_resolution": "REFUND_OR_REDELIVERY", "uses_existing_grocery_rules": False},
    "fashion": {"category_id": "Fashion", "markup_pct": 3.0, "max_markup_amount": 100.0, "return_window_hours": 48, "return_resolution": "RETURN_OR_EXCHANGE", "uses_existing_grocery_rules": False},
    "footwear": {"category_id": "Footwear", "markup_pct": 3.0, "max_markup_amount": 100.0, "return_window_hours": 48, "return_resolution": "RETURN_OR_EXCHANGE", "uses_existing_grocery_rules": False},
    "mobiles": {"category_id": "Mobiles", "markup_pct": 2.0, "max_markup_amount": 500.0, "return_window_hours": 48, "return_resolution": "DEFECT_REPLACEMENT_OR_REFUND", "uses_existing_grocery_rules": False},
    "laptops": {"category_id": "Laptops", "markup_pct": 2.0, "max_markup_amount": 1500.0, "return_window_hours": 48, "return_resolution": "DEFECT_REPLACEMENT_OR_REFUND", "uses_existing_grocery_rules": False},
    "electronics": {"category_id": "Electronics", "markup_pct": 3.0, "max_markup_amount": 1000.0, "return_window_hours": 48, "return_resolution": "DEFECT_REPLACEMENT_OR_REFUND", "uses_existing_grocery_rules": False},
    "mobileaccessories": {"category_id": "MobileAccessories", "markup_pct": 3.0, "max_markup_amount": 50.0, "return_window_hours": 48, "return_resolution": "DEFECT_REPLACEMENT", "uses_existing_grocery_rules": False},
    "homeappliances": {"category_id": "HomeAppliances", "markup_pct": 3.0, "max_markup_amount": 1000.0, "return_window_hours": 48, "return_resolution": "DEFECT_REPLACEMENT_OR_REFUND", "uses_existing_grocery_rules": False},
    "beauty": {"category_id": "Beauty", "markup_pct": 2.0, "max_markup_amount": 30.0, "return_window_hours": 24, "return_resolution": "REFUND_OR_REPLACEMENT", "uses_existing_grocery_rules": False},
}

ACTIVE_CATEGORY_PRICING_RULES: Dict[str, Dict[str, Any]] = {
    k: dict(v) for k, v in DEFAULT_CATEGORY_PRICING_RULES.items()
}


def get_category_pricing_rule(category: Optional[str]) -> Dict[str, Any]:
    key = _canon_category_key(category)
    rule = ACTIVE_CATEGORY_PRICING_RULES.get(key) or DEFAULT_CATEGORY_PRICING_RULES.get(key)
    if rule:
        return dict(rule)
    return {
        "category_id": (category or "Grocery").strip() or "Grocery",
        "markup_pct": 0.0,
        "max_markup_amount": None,
        "return_window_hours": 24,
        "return_resolution": "REFUND_OR_REPLACEMENT",
        "uses_existing_grocery_rules": True,
    }


def set_category_pricing_rule(
    category_id: str,
    *,
    markup_pct: float,
    max_markup_amount: Optional[float],
    uses_existing_grocery_rules: bool = False,
    return_window_hours: int = 24,
    return_resolution: str = "REFUND_OR_REPLACEMENT",
) -> Dict[str, Any]:
    key = _canon_category_key(category_id)
    updated = {
        "category_id": category_id,
        "markup_pct": max(0.0, float(markup_pct or 0.0)),
        "max_markup_amount": (max(0.0, float(max_markup_amount)) if max_markup_amount is not None else None),
        "return_window_hours": max(1, int(return_window_hours or 24)),
        "return_resolution": return_resolution or "REFUND_OR_REPLACEMENT",
        "uses_existing_grocery_rules": bool(uses_existing_grocery_rules),
    }
    ACTIVE_CATEGORY_PRICING_RULES[key] = updated
    return dict(updated)


def reset_category_pricing_rules_cache() -> None:
    ACTIVE_CATEGORY_PRICING_RULES.clear()
    ACTIVE_CATEGORY_PRICING_RULES.update({k: dict(v) for k, v in DEFAULT_CATEGORY_PRICING_RULES.items()})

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

def is_distance_deliverable(distance_km: float, max_radius_km: Optional[float] = None) -> bool:
    """Checks whether the distance is strictly within the active store/platform radius limit."""
    effective_max = (
        float(max_radius_km)
        if max_radius_km is not None and float(max_radius_km) > 0
        else float(settings.MAX_DELIVERY_RADIUS_KM or ACTIVE_PRICING_POLICY.get("max_geofence_km", 8.0))
    )
    return distance_km <= effective_max


def apply_persisted_platform_settings(data: Dict[str, Any]) -> None:
    """Synchronize persisted database platform settings into runtime settings and pricing policy."""
    if not isinstance(data, dict):
        return
    if data.get("max_delivery_radius_km") is not None:
        try:
            rad = float(data["max_delivery_radius_km"])
            if 0 < rad <= float(getattr(settings, "MAX_CONFIGURABLE_DELIVERY_RADIUS_KM", 50.0) or 50.0):
                settings.MAX_DELIVERY_RADIUS_KM = rad
                settings.DEFAULT_DELIVERY_RADIUS_KM = rad
        except (TypeError, ValueError):
            pass
    if data.get("platform_fee") is not None:
        try:
            pf = max(0.0, float(data["platform_fee"]))
            settings.PLATFORM_FEE = pf
            ACTIVE_PRICING_POLICY["platform_fee"] = pf
            ACTIVE_PRICING_POLICY["platform_fee_paise"] = int(round(pf * 100))
        except (TypeError, ValueError):
            pass
    if data.get("vendor_commission_pct") is not None:
        try:
            settings.DEFAULT_VENDOR_COMMISSION_PCT = max(0.0, float(data["vendor_commission_pct"]))
        except (TypeError, ValueError):
            pass
    if data.get("min_order_value") is not None:
        try:
            ACTIVE_PRICING_POLICY["min_order_value"] = max(0.0, float(data["min_order_value"]))
        except (TypeError, ValueError):
            pass
    if data.get("base_delivery_fee") is not None:
        try:
            bf = max(0.0, float(data["base_delivery_fee"]))
            settings.BASE_DELIVERY_FEE = bf
            ACTIVE_PRICING_POLICY["base_delivery_fee"] = bf
        except (TypeError, ValueError):
            pass
    if data.get("per_km_fee") is not None:
        try:
            pk = max(0.0, float(data["per_km_fee"]))
            settings.PER_KM_DELIVERY_FEE = pk
            ACTIVE_PRICING_POLICY["per_km_fee"] = pk
        except (TypeError, ValueError):
            pass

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


def _money_decimal(val: Any) -> "Decimal":
    from decimal import Decimal, ROUND_HALF_UP
    if val is None:
        return Decimal("0.00")
    return Decimal(str(val)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)


def compute_item_pricing(
    vendor_price: float,
    mrp: Any = None,
    category: Optional[str] = None,
    rule_override: Optional[Dict[str, Any]] = None,
) -> Dict[str, Any]:
    """
    Computes platform customer price and platform margin based on vendor price, optional MRP,
    and category pricing rules using Decimal arithmetic:
    - Validation: If MRP > 0 and vendor_price > MRP -> raise ValueError("Selling price cannot exceed printed MRP.")
    - Rule A0 (Fixed ₹5 / ₹10 small packaged MRP items): zero markup (customer_price = vendor_price)
    - Existing Grocery rules (when uses_existing_grocery_rules=True):
      * Packaged item below MRP: min(vendor_price + 2.00, mrp)
      * Packaged item equal MRP: customer_price = vendor_price
      * Loose / Non-MRP item: vendor_price + 5.00
    - Non-Grocery category rules (Fashion, Footwear, Food, Mobiles, Laptops, Electronics, MobileAccessories, HomeAppliances, Beauty):
      * Apply configured category percentage up to optional max_markup_amount cap
      * Never exceed printed MRP when MRP > 0
    """
    v_dec = Decimal(str(vendor_price)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
    mrp_dec: Any = None
    if mrp is not None:
        raw_mrp_dec = Decimal(str(mrp)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
        if raw_mrp_dec > Decimal("0"):
            mrp_dec = raw_mrp_dec

    if mrp_dec is not None and v_dec > mrp_dec:
        raise ValueError("Selling price cannot exceed printed MRP.")

    rule = dict(rule_override) if rule_override else get_category_pricing_rule(category)
    uses_grocery = bool(rule.get("uses_existing_grocery_rules", True))

    if mrp_dec is not None and mrp_dec in (Decimal("5.00"), Decimal("10.00")):
        c_dec = v_dec
        rule_name = "fixed_5_10_zero_markup"
    elif uses_grocery:
        if mrp_dec is not None:
            if v_dec < mrp_dec:
                c_dec = min(v_dec + Decimal("2.00"), mrp_dec)
                rule_name = "grocery_packaged_max_2"
            else:
                c_dec = v_dec
                rule_name = "grocery_at_mrp"
        else:
            c_dec = v_dec + Decimal("5.00")
            rule_name = "grocery_loose_5"
    else:
        pct = Decimal(str(rule.get("markup_pct") or 0.0))
        markup_dec = (v_dec * pct / Decimal("100")).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
        max_cap = rule.get("max_markup_amount")
        if max_cap is not None:
            cap_dec = Decimal(str(max(0.0, float(max_cap)))).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
            markup_dec = min(markup_dec, cap_dec)
        c_dec = (v_dec + markup_dec).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
        if mrp_dec is not None:
            c_dec = min(c_dec, mrp_dec)
        rule_name = f"category_{_canon_category_key(category)}_{float(pct)}pct"

    margin_dec = (c_dec - v_dec).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
    return {
        "mrp": float(mrp_dec) if mrp_dec is not None else None,
        "vendor_price": float(v_dec),
        "customer_price": float(c_dec),
        "item_margin": float(margin_dec),
        "rule_applied": rule_name,
        "markup_pct": float(rule.get("markup_pct") or 0.0),
        "max_markup_amount": rule.get("max_markup_amount"),
        "uses_existing_grocery_rules": uses_grocery,
        "return_window_hours": int(rule.get("return_window_hours") or 24),
    }


def is_order_matured_for_payout(
    order: Any,
    *,
    now: Optional[datetime] = None,
    eligibility_hours: Optional[int] = None,
) -> Tuple[bool, Optional[datetime]]:
    """Checks whether a delivered order has cleared the mandatory T+2 (48h) payout maturation window."""
    hours = int(
        eligibility_hours
        if eligibility_hours is not None
        else getattr(settings, "SETTLEMENT_ELIGIBILITY_HOURS", 48)
    )
    ref_dt = getattr(order, "delivered_at", None) or getattr(order, "placed_at", None)
    if ref_dt is None:
        return (hours <= 0), None
    if ref_dt.tzinfo is None:
        ref_dt = ref_dt.replace(tzinfo=timezone.utc)
    else:
        ref_dt = ref_dt.astimezone(timezone.utc)
    if hours <= 0:
        return True, ref_dt
    eligible_at = ref_dt + timedelta(hours=hours)
    now_utc = now or datetime.now(timezone.utc)
    if now_utc.tzinfo is None:
        now_utc = now_utc.replace(tzinfo=timezone.utc)
    return now_utc >= eligible_at, eligible_at


def compute_authoritative_vendor_ledger(
    orders: List[Any],
    payouts: List[Any],
    *,
    refunds_by_order: Optional[Dict[str, float]] = None,
    vendor_refunds_by_order: Optional[Dict[str, float]] = None,
    held_by_order: Optional[Dict[str, float]] = None,
    adjustments: Optional[List[Any]] = None,
    now: Optional[datetime] = None,
    eligibility_hours: Optional[int] = None,
) -> Dict[str, Any]:
    """
    Single paise-exact financial ledger calculator shared across Vendor Dashboard,
    Vendor Ledger, Admin Settlements Ledger, and Manual Payout verification.
    Guarantees 0.00 commission, ₹0 COD deduction, 2% + 18% GST (or actual gateway fee)
    on paid ONLINE orders, exact reconciliation of full/partial refunds (never subtracting
    customer markup or delivery/platform fees from Vendor), responsibility protection
    when fault lies with Runner or Platform, clawback recovery tracking against future
    settlements, and T+2 (48h) post-delivery settlement eligibility.
    """
    from decimal import Decimal, ROUND_HALF_UP

    def _d(val: Any) -> Decimal:
        if val is None:
            return Decimal("0.00")
        return Decimal(str(val)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)

    hours = int(
        eligibility_hours
        if eligibility_hours is not None
        else getattr(settings, "SETTLEMENT_ELIGIBILITY_HOURS", 48)
    )
    now_utc = now or datetime.now(timezone.utc)
    gross_total = Decimal("0.00")
    cod_gross = Decimal("0.00")
    online_gross = Decimal("0.00")
    cod_count = 0
    online_count = 0
    deduction_total = Decimal("0.00")
    gst_total = Decimal("0.00")
    refund_adj_total = Decimal("0.00")
    net_total = Decimal("0.00")
    matured_net_dec = Decimal("0.00")
    maturing_net_dec = Decimal("0.00")
    per_order: List[Dict[str, Any]] = []

    for o in orders:
        p_status = str(getattr(o, "payment_status", "") or "").upper()
        r_status = str(getattr(o, "refund_status", "") or "").upper()
        o_status = str(getattr(o, "status", "") or "").upper()
        responsibility = str(getattr(o, "responsibility", "") or "").upper()
        b = calculate_vendor_order_earnings(o)

        o_gross = _d(b["gross_vendor_price"])
        o_ded = _d(b["processing_deduction"])
        o_gst = _d(b["processing_gst"])
        o_net = _d(b["net_vendor_earning"])
        o_total = _d(getattr(o, "total_amount", 0.0) or 0.0)
        o_subtotal = _d(getattr(o, "subtotal", 0.0) or 0.0)
        o_refund_raw = _d(
            (refunds_by_order or {}).get(getattr(o, "id", ""), getattr(o, "refund_amount", 0.0) or 0.0)
        )
        is_partial_refund = p_status == "PARTIALLY_REFUNDED" or (
            o_refund_raw > Decimal("0.00") and o_total > Decimal("0.00") and o_refund_raw < o_total and p_status != "REFUNDED"
        )
        is_full_refund = (p_status == "REFUNDED") or (r_status == "PROCESSED" and not is_partial_refund)

        # If a delivered order was refunded strictly due to Runner or Platform fault, Vendor keeps net earning.
        non_vendor_fault = o_status == "DELIVERED" and responsibility in ("RUNNER", "PLATFORM")

        if is_full_refund and not non_vendor_fault:
            effective_refund = o_net
            refund_adj_total += effective_refund
            per_order.append({
                "order": o,
                "eligible": False,
                "matured": False,
                "payout_eligible_at": None,
                "gross_vendor_price": float(o_gross),
                "processing_deduction": 0.0,
                "processing_gst": 0.0,
                "total_deduction": 0.0,
                "refund_adjustment": float(effective_refund),
                "net_vendor_earning": 0.0,
            })
            continue

        if non_vendor_fault:
            partial_ref = Decimal("0.00")
        elif vendor_refunds_by_order and getattr(o, "id", None) in vendor_refunds_by_order:
            partial_ref = min(o_net, max(Decimal("0.00"), _d(vendor_refunds_by_order[getattr(o, "id")])))
        elif is_partial_refund and o_gross > Decimal("0.00") and o_subtotal > o_gross and Decimal("0.00") < o_refund_raw <= o_subtotal:
            scaled_vendor_share = (o_refund_raw * o_gross / o_subtotal).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
            partial_ref = min(o_net, max(Decimal("0.00"), scaled_vendor_share))
        else:
            partial_ref = min(o_net, max(Decimal("0.00"), o_refund_raw)) if is_partial_refund else Decimal("0.00")
        adj_net = (o_net - partial_ref).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)

        is_matured, eligible_at = is_order_matured_for_payout(o, now=now_utc, eligibility_hours=hours)
        gross_total += o_gross
        deduction_total += o_ded
        gst_total += o_gst
        refund_adj_total += partial_ref
        net_total += adj_net
        if is_matured:
            matured_net_dec += adj_net
        else:
            maturing_net_dec += adj_net

        pm = str(getattr(o, "payment_method", "COD") or "COD").upper()
        if pm == "COD":
            cod_count += 1
            cod_gross += o_gross
        else:
            online_count += 1
            online_gross += o_gross

        per_order.append({
            "order": o,
            "eligible": True,
            "matured": is_matured,
            "payout_eligible_at": eligible_at.isoformat() if eligible_at else None,
            "gross_vendor_price": float(o_gross),
            "processing_deduction": float(o_ded),
            "processing_gst": float(o_gst),
            "total_deduction": float((o_ded + o_gst).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)),
            "refund_adjustment": float(partial_ref),
            "net_vendor_earning": float(adj_net),
        })

    # Apply explicit manual/responsibility PartnerLedgerAdjustment credits or debits (avoid double counting order-level holds/refunds)
    adjustments_net_dec = Decimal("0.00")
    clawback_records_dec = Decimal("0.00")
    adj_rows: List[Dict[str, Any]] = []
    for adj in adjustments or []:
        a_type = str(getattr(adj, "adjustment_type", "") or "").upper()
        a_status = str(getattr(adj, "status", "ACTIVE") or "ACTIVE").upper()
        a_amt = _d(getattr(adj, "amount", 0.0) or 0.0)
        adj_rows.append({
            "id": getattr(adj, "id", None),
            "order_id": getattr(adj, "order_id", None),
            "adjustment_type": a_type,
            "amount": float(a_amt),
            "status": a_status,
            "responsibility": getattr(adj, "responsibility", None),
            "reason": getattr(adj, "reason", None),
            "created_at": getattr(adj, "created_at", None).isoformat() if getattr(adj, "created_at", None) else None,
        })
        if a_type == "REFUND_CLAWBACK_RECOVERY" and a_status == "ACTIVE":
            clawback_records_dec += abs(a_amt)
        elif a_type in ("MANUAL_CREDIT", "MANUAL_DEDUCTION", "RESPONSIBILITY_CREDIT") and a_status in ("ACTIVE", "SETTLED"):
            adjustments_net_dec += a_amt

    net_total = (net_total + adjustments_net_dec).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
    matured_net_dec = (matured_net_dec + adjustments_net_dec).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)

    paid_dec = sum((_d(getattr(p, "amount", 0.0)) for p in payouts), Decimal("0.00")).quantize(
        Decimal("0.01"), rounding=ROUND_HALF_UP
    )
    raw_balance_dec = (net_total - paid_dec).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
    recovery_pending_dec = abs(raw_balance_dec) if raw_balance_dec < Decimal("0.00") else Decimal("0.00")
    unpaid_dec = max(Decimal("0.00"), raw_balance_dec)

    held_dec = Decimal("0.00")
    held_on_matured_dec = Decimal("0.00")
    if held_by_order:
        for row in per_order:
            if not row.get("eligible"):
                continue
            oid = getattr(row["order"], "id", None)
            if oid and oid in held_by_order:
                h_amt = min(_d(row["net_vendor_earning"]), max(Decimal("0.00"), _d(held_by_order[oid])))
                row["held_amount"] = float(h_amt)
                held_dec += h_amt
                if row.get("matured"):
                    held_on_matured_dec += h_amt
            else:
                row["held_amount"] = 0.0
    held_dec = min(unpaid_dec, held_dec.quantize(Decimal("0.01"), rounding=ROUND_HALF_UP))
    available_overall = max(Decimal("0.00"), (unpaid_dec - held_dec).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP))
    available_matured = max(
        Decimal("0.00"),
        (matured_net_dec - paid_dec - held_on_matured_dec).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP),
    )
    available_dec = min(available_overall, available_matured)
    total_ded_dec = (deduction_total + gst_total).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)

    if recovery_pending_dec > Decimal("0.00"):
        p_state = "RECOVERY_PENDING"
    elif unpaid_dec == Decimal("0.00") and paid_dec > Decimal("0.00"):
        p_state = "FULLY_PAID"
    elif paid_dec > Decimal("0.00"):
        p_state = "PARTIALLY_PAID"
    else:
        p_state = "UNPAID"

    return {
        "gross_sales": float(gross_total),
        "cod_gross_sales": float(cod_gross),
        "online_gross_sales": float(online_gross),
        "cod_orders_count": cod_count,
        "online_orders_count": online_count,
        "completed_orders_count": cod_count + online_count,
        "online_processing_deduction": float(deduction_total),
        "online_processing_gst": float(gst_total),
        "total_online_deductions": float(total_ded_dec),
        "refund_adjustments": float(refund_adj_total),
        "adjustments_net": float(adjustments_net_dec),
        "recovery_pending_amount": float(recovery_pending_dec),
        "clawback_records_total": float(clawback_records_dec),
        "raw_balance": float(raw_balance_dec),
        "total_sales": float(max(Decimal("0.00"), net_total)),
        "net_vendor_earning": float(max(Decimal("0.00"), net_total)),
        "matured_earnings": float(max(Decimal("0.00"), matured_net_dec)),
        "maturing_amount": float(max(Decimal("0.00"), maturing_net_dec)),
        "settlement_eligibility_hours": hours,
        "total_paid": float(paid_dec),
        "settled_amount": float(paid_dec),
        "unpaid_balance": float(unpaid_dec),
        "pending_payout": float(unpaid_dec),
        "held_amount": float(held_dec),
        "available_for_payout": float(available_dec),
        "payout_status": p_state,
        "per_order": per_order,
        "adjustments": adj_rows,
    }


def compute_authoritative_runner_ledger(
    orders: List[Any],
    payouts: List[Any],
    *,
    refunds_by_order: Optional[Dict[str, float]] = None,
    held_by_order: Optional[Dict[str, float]] = None,
    adjustments: Optional[List[Any]] = None,
    now: Optional[datetime] = None,
    eligibility_hours: Optional[int] = None,
) -> Dict[str, Any]:
    """
    Single paise-exact financial ledger calculator for Runner 80% delivery fee share.
    Guarantees:
    - 0% Razorpay gateway deduction & preserved tier rates
    - Preserves earned delivery pay on completed (DELIVERED) deliveries even if order is later refunded
    - Includes post-dispatch cancellation compensation, reverse-pickup & exchange delivery fees
    - Tracks verified Runner damage responsibility separately without arbitrary balance tampering
    - T+2 (48h) post-delivery payout maturation for standard deliveries
    """
    def _d(val: Any) -> Decimal:
        if val is None:
            return Decimal("0.00")
        return Decimal(str(val)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)

    hours = int(
        eligibility_hours
        if eligibility_hours is not None
        else getattr(settings, "SETTLEMENT_ELIGIBILITY_HOURS", 48)
    )
    now_utc = now or datetime.now(timezone.utc)
    delivery_earnings_dec = Decimal("0.00")
    compensation_dec = Decimal("0.00")
    damage_deduction_dec = Decimal("0.00")
    damage_incidents_count = 0
    matured_dec = Decimal("0.00")
    maturing_dec = Decimal("0.00")
    cod_count = 0
    online_count = 0
    per_order: List[Dict[str, Any]] = []

    credited_comp_order_ids = set()
    adj_rows: List[Dict[str, Any]] = []
    for adj in adjustments or []:
        a_type = str(getattr(adj, "adjustment_type", "") or "").upper()
        a_status = str(getattr(adj, "status", "ACTIVE") or "ACTIVE").upper()
        a_amt = _d(getattr(adj, "amount", 0.0) or 0.0)
        oid = getattr(adj, "order_id", None)
        adj_rows.append({
            "id": getattr(adj, "id", None),
            "order_id": oid,
            "return_request_id": getattr(adj, "return_request_id", None),
            "adjustment_type": a_type,
            "amount": float(a_amt),
            "status": a_status,
            "responsibility": getattr(adj, "responsibility", None),
            "reason": getattr(adj, "reason", None),
            "created_at": getattr(adj, "created_at", None).isoformat() if getattr(adj, "created_at", None) else None,
        })
        if a_type in (
            "POST_DISPATCH_CANCEL_COMP",
            "REVERSE_PICKUP_FEE",
            "EXCHANGE_DELIVERY_FEE",
            "MANUAL_CREDIT",
            "RESPONSIBILITY_CREDIT",
        ) and a_status in ("ACTIVE", "SETTLED"):
            credit_val = max(Decimal("0.00"), a_amt)
            compensation_dec += credit_val
            matured_dec += credit_val
            if a_type == "POST_DISPATCH_CANCEL_COMP" and oid:
                credited_comp_order_ids.add(oid)
        elif a_type == "VERIFIED_DAMAGE_RESPONSIBILITY" and a_status in ("ACTIVE", "SETTLED", "RECOVERED"):
            damage_incidents_count += 1
            if a_amt < Decimal("0.00"):
                damage_deduction_dec += abs(a_amt)
            elif a_amt > Decimal("0.00"):
                damage_deduction_dec += a_amt
        elif a_type in ("MANUAL_DEDUCTION", "REFUND_CLAWBACK_RECOVERY") and a_status in ("ACTIVE", "SETTLED", "RECOVERED"):
            if a_amt != Decimal("0.00"):
                damage_deduction_dec += abs(a_amt)

    for o in orders:
        o_status = str(getattr(o, "status", "") or "").upper()
        oid = getattr(o, "id", None)
        if o_status == "CANCELLED":
            cancel_comp = _d(getattr(o, "runner_cancel_compensation", 0.0) or 0.0)
            if cancel_comp > Decimal("0.00") and oid not in credited_comp_order_ids:
                compensation_dec += cancel_comp
                matured_dec += cancel_comp
            per_order.append({
                "order": o,
                "eligible": cancel_comp > Decimal("0.00"),
                "matured": cancel_comp > Decimal("0.00"),
                "payout_eligible_at": None,
                "runner_payout": float(cancel_comp),
                "compensation": float(cancel_comp),
                "held_amount": 0.0,
            })
            continue

        # Completed delivery: preserve genuinely earned runner payout even if order is later refunded!
        raw_payout = getattr(o, "runner_payout", None)
        r_share = _d(raw_payout if raw_payout is not None else round((float(getattr(o, "delivery_fee", 0.0) or 0.0)) * 0.80, 2))
        is_matured, eligible_at = is_order_matured_for_payout(o, now=now_utc, eligibility_hours=hours)
        delivery_earnings_dec += r_share
        if is_matured:
            matured_dec += r_share
        else:
            maturing_dec += r_share

        pm = str(getattr(o, "payment_method", "COD") or "COD").upper()
        if pm == "COD":
            cod_count += 1
        else:
            online_count += 1

        per_order.append({
            "order": o,
            "eligible": True,
            "matured": is_matured,
            "payout_eligible_at": eligible_at.isoformat() if eligible_at else None,
            "runner_payout": float(r_share),
            "compensation": 0.0,
            "held_amount": 0.0,
        })

    net_total = max(Decimal("0.00"), (delivery_earnings_dec + compensation_dec - damage_deduction_dec).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP))
    matured_dec = max(Decimal("0.00"), (matured_dec - damage_deduction_dec).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP))

    paid_dec = sum((_d(getattr(p, "amount", 0.0)) for p in payouts), Decimal("0.00")).quantize(
        Decimal("0.01"), rounding=ROUND_HALF_UP
    )
    raw_balance_dec = ((delivery_earnings_dec + compensation_dec - damage_deduction_dec) - paid_dec).quantize(
        Decimal("0.01"), rounding=ROUND_HALF_UP
    )
    recovery_pending_dec = abs(raw_balance_dec) if raw_balance_dec < Decimal("0.00") else Decimal("0.00")
    unpaid_dec = max(Decimal("0.00"), raw_balance_dec)
    held_dec = Decimal("0.00")
    held_on_matured_dec = Decimal("0.00")
    if held_by_order:
        for row in per_order:
            if not row.get("eligible"):
                continue
            oid = getattr(row["order"], "id", None)
            if oid and oid in held_by_order:
                h_amt = min(_d(row["runner_payout"]), max(Decimal("0.00"), _d(held_by_order[oid])))
                row["held_amount"] = float(h_amt)
                held_dec += h_amt
                if row.get("matured"):
                    held_on_matured_dec += h_amt

    held_dec = min(unpaid_dec, held_dec.quantize(Decimal("0.01"), rounding=ROUND_HALF_UP))
    available_overall = max(Decimal("0.00"), (unpaid_dec - held_dec).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP))
    available_matured = max(
        Decimal("0.00"),
        (matured_dec - paid_dec - held_on_matured_dec).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP),
    )
    available_dec = min(available_overall, available_matured)

    if recovery_pending_dec > Decimal("0.00"):
        p_state = "RECOVERY_PENDING"
    elif unpaid_dec == Decimal("0.00") and paid_dec > Decimal("0.00"):
        p_state = "FULLY_PAID"
    elif paid_dec > Decimal("0.00"):
        p_state = "PARTIALLY_PAID"
    else:
        p_state = "UNPAID"

    return {
        "total_delivery_earnings": float(net_total),
        "base_delivery_earnings": float(delivery_earnings_dec),
        "compensation_earnings": float(compensation_dec),
        "verified_damage_deductions": float(damage_deduction_dec),
        "verified_responsibility_incidents": damage_incidents_count,
        "recovery_pending_amount": float(recovery_pending_dec),
        "matured_earnings": float(matured_dec),
        "maturing_amount": float(maturing_dec),
        "settlement_eligibility_hours": hours,
        "total_paid": float(paid_dec),
        "unpaid_balance": float(unpaid_dec),
        "held_amount": float(held_dec),
        "available_for_payout": float(available_dec),
        "payout_status": p_state,
        "completed_deliveries_count": cod_count + online_count,
        "cod_deliveries_count": cod_count,
        "online_deliveries_count": online_count,
        "per_order": per_order,
        "adjustments": adj_rows,
    }


def compute_vendor_online_deduction_breakdown(
    gross_vendor_price: float,
    *,
    fee_pct: Optional[Decimal] = None,
) -> Dict[str, float]:
    """
    Computes Razorpay online processing deduction strictly on Vendor's original product price:
    - Defaults to 2% processing deduction + 18% GST on that deduction
    - Supports transaction-specific processing percentage (e.g. EMI/Cardless EMI actual gateway fee)
    """
    gross = Decimal(str(max(0.0, float(gross_vendor_price))))
    effective_pct = fee_pct if fee_pct is not None else VENDOR_PROCESSING_FEE_PCT
    deduction = Decimal(str(_round_inr(gross * effective_pct)))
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
    payment_method_detail: Optional[str] = None,
) -> Dict[str, float]:
    """
    Stamps the agreed Razorpay vendor deduction onto a newly paid Razorpay ONLINE order.
    - Preserves legacy_exempt historical orders and COD orders at ₹0.
    - For standard UPI / default online transactions: keeps exact 2% + 18% GST policy.
    - For Card / NetBanking / EMI / Cardless EMI transactions when actual Razorpay fee & tax are supplied:
      reconciles proportional actual transaction-specific fee & GST (including EMI fees) instead of assuming 2%.
    """
    gross = get_order_vendor_gross(order)
    p_method = (getattr(order, "payment_method", None) or "COD").upper()
    p_status = (getattr(order, "payment_status", None) or "PENDING").upper()

    if p_method != "ONLINE" or p_status not in ("PAID", "PARTIALLY_REFUNDED"):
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

    submethod = (getattr(order, "payment_submethod", None) or payment_method_detail or "").strip().upper()
    rzp_detail_method = (payment_method_detail or "").strip().upper()
    is_non_upi_actual = (
        submethod in NON_UPI_ACTUAL_FEE_SUBMETHODS
        or rzp_detail_method in NON_UPI_ACTUAL_FEE_SUBMETHODS
    )

    if is_non_upi_actual and razorpay_fee_paise is not None and int(razorpay_fee_paise) > 0:
        gross_dec = Decimal(str(max(0.0, gross)))
        order_total = Decimal(str(max(gross, float(getattr(order, "total_amount", 0.0) or gross or 1.0))))
        ratio = min(Decimal("1.0"), (gross_dec / order_total)) if order_total > Decimal("0") else Decimal("1.0")
        total_fee_inr = Decimal(str(int(razorpay_fee_paise))) / Decimal("100")
        tax_inr = (
            Decimal(str(int(razorpay_tax_paise))) / Decimal("100")
            if razorpay_tax_paise is not None and int(razorpay_tax_paise) >= 0
            else (total_fee_inr * Decimal("0.18") / Decimal("1.18")).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
        )
        base_fee_inr = max(Decimal("0.00"), total_fee_inr - tax_inr)
        v_ded = (base_fee_inr * ratio).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
        v_gst = (tax_inr * ratio).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
        total_ded = (v_ded + v_gst).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
        net_val = max(Decimal("0.00"), (gross_dec - total_ded).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP))
        order.vendor_processing_deduction = float(v_ded)
        order.vendor_processing_gst = float(v_gst)
        order.deduction_policy_version = VENDOR_ACTUAL_TXN_DEDUCTION_POLICY
        breakdown = {
            "gross_vendor_price": float(gross_dec),
            "processing_deduction": float(v_ded),
            "processing_gst": float(v_gst),
            "total_deduction": float(total_ded),
            "net_vendor_earning": float(net_val),
        }
    else:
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
    - Successful Razorpay ONLINE orders under active policy: 2% + 18% GST or actual transaction-specific fee+GST.
    """
    gross = get_order_vendor_gross(order)
    p_method = (getattr(order, "payment_method", None) or "COD").upper()
    p_status = (getattr(order, "payment_status", None) or "PENDING").upper()
    policy = getattr(order, "deduction_policy_version", None)

    if p_method == "ONLINE" and p_status in ("PAID", "PARTIALLY_REFUNDED") and policy in (VENDOR_ONLINE_DEDUCTION_POLICY, VENDOR_ACTUAL_TXN_DEDUCTION_POLICY):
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

