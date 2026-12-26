import json
import re
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from decimal import Decimal, ROUND_HALF_UP
from app.core.config import settings
from typing import Dict, Any, List, Optional, Tuple, Union

VENDOR_ONLINE_DEDUCTION_POLICY = "razorpay_vendor_2pct_gst18_v1"
VENDOR_ACTUAL_TXN_DEDUCTION_POLICY = "razorpay_actual_txn_v1"
LEGACY_EXEMPT_POLICY = "legacy_exempt"
VENDOR_PROCESSING_FEE_PCT = Decimal("0.02")
VENDOR_PROCESSING_GST_PCT = Decimal("0.18")
NON_UPI_ACTUAL_FEE_SUBMETHODS = {"CARD", "DEBIT_CARD", "CREDIT_CARD", "NETBANKING", "EMI", "CARDLESS_EMI"}
VALID_MRP_MODES = ("required", "optional", "hidden")
VALID_REVIEW_MODES = ("auto", "flagged", "always")


class PricingValidationError(ValueError):
    """Raised when vendor_price, MRP, or category markup rules fail validation."""


@dataclass
class CategoryMarkupRuleSpec:
    category_key: str
    mrp_mode: str = "optional"  # required | optional | hidden
    allow_below_mrp_markup: bool = False
    min_mrp_gap: Decimal = Decimal("20.00")
    slabs_json: str = "[]"
    review_mode: str = "flagged"  # auto | flagged | always
    review_price_threshold: Optional[Decimal] = None
    category_id: Optional[str] = None
    display_name: str = ""
    is_active: bool = True


def _canon_category_key(category: Optional[str]) -> str:
    raw = re.sub(r"[^a-z0-9]", "", (category or "").strip().lower())
    aliases = {
        "preparedfood": "food",
        "food": "food",
        "restaurant": "food",
        "restaurants": "food",
        "foodandrestaurants": "food",
        "bakery": "food",
        "loosebakery": "food",
        "sweets": "food",
        "eggs": "food",
        "poojaflowers": "poojaflowers",
        "flowers": "poojaflowers",
        "clothes": "fashion",
        "clothing": "fashion",
        "fashion": "fashion",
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
        "unbrandedmobileaccessories": "mobileaccessories",
        "mobileacc": "mobileaccessories",
        "accessories": "mobileaccessories",
        "homeappliances": "homeappliances",
        "appliances": "homeappliances",
        "beauty": "beauty",
        "beautyproducts": "beauty",
        "beautyandpersonalcare": "beauty",
        "personalcare": "personalcare",
        "medicine": "medicines",
        "medicines": "medicines",
        "medicinesotc": "medicines",
        "otc": "medicines",
        "pharmacy": "medicines",
        "babyformula": "babyformula",
        "loosekirana": "loosekirana",
        "opengrains": "loosekirana",
        "opengrainsspices": "loosekirana",
        "looseloosekirana": "loosekirana",
        "spices": "loosekirana",
        "hardware": "hardware",
        "hardwarehomeutility": "hardware",
        "homeutility": "hardware",
        "packagedfmcg": "snacks",
        "fmcg": "snacks",
        "beverages": "dairy",
    }
    return aliases.get(raw, raw or "grocery")


# Authoritative slab seed definitions (all 21 live DB categories + 5 additional named rules)
_SLAB_FMCG_2 = [{"min_price": 0, "max_price": None, "markup_rupees": 2}]
_SLAB_ZERO = [{"min_price": 0, "max_price": None, "markup_rupees": 0}]
_SLAB_VEG_3 = [{"min_price": 0, "max_price": None, "markup_rupees": 3}]
_SLAB_FRUITS = [
    {"min_price": 0, "max_price": 49.99, "markup_rupees": 2},
    {"min_price": 50, "max_price": None, "markup_rupees": 3},
]
_SLAB_LOOSE_KIRANA = [
    {"min_price": 0, "max_price": 14.99, "markup_rupees": 0},
    {"min_price": 15, "max_price": 49.99, "markup_rupees": 2},
    {"min_price": 50, "max_price": None, "markup_rupees": 3},
]
_SLAB_FOOD = [
    {"min_price": 0, "max_price": 149.99, "markup_rupees": 3},
    {"min_price": 150, "max_price": None, "markup_rupees": 5},
]
_SLAB_POOJA = [
    {"min_price": 0, "max_price": 49.99, "markup_rupees": 2},
    {"min_price": 50, "max_price": 149.99, "markup_rupees": 3},
    {"min_price": 150, "max_price": None, "markup_rupees": 5},
]
_SLAB_CLOTHES = [
    {"min_price": 0, "max_price": 199.99, "markup_rupees": 10},
    {"min_price": 200, "max_price": 499.99, "markup_rupees": 20},
    {"min_price": 500, "max_price": None, "markup_rupees": 30},
]
_SLAB_MOBILES_ELEC = [
    {"min_price": 0, "max_price": 199.99, "markup_rupees": 10},
    {"min_price": 200, "max_price": 4999.99, "markup_rupees": 20},
    {"min_price": 5000, "max_price": None, "markup_rupees": 30},
]
_SLAB_MOBILE_ACC = [
    {"min_price": 0, "max_price": 199.99, "markup_rupees": 10},
    {"min_price": 200, "max_price": None, "markup_rupees": 20},
]
_SLAB_FOOTWEAR = [
    {"min_price": 0, "max_price": 299.99, "markup_rupees": 15},
    {"min_price": 300, "max_price": None, "markup_rupees": 20},
]
_SLAB_HARDWARE_UTIL = [
    {"min_price": 0, "max_price": 99.99, "markup_rupees": 3},
    {"min_price": 100, "max_price": 299.99, "markup_rupees": 10},
    {"min_price": 300, "max_price": None, "markup_rupees": 20},
]


def _make_rule(
    category_key: str,
    category_id: Optional[str],
    display_name: str,
    mrp_mode: str,
    allow_below_mrp_markup: bool,
    slabs: List[Dict[str, Any]],
    min_mrp_gap: float = 20.0,
    review_mode: str = "flagged",
    review_price_threshold: Optional[float] = None,
) -> Dict[str, Any]:
    return {
        "id": category_key,
        "category_key": category_key,
        "category_id": category_id,
        "display_name": display_name,
        "mrp_mode": mrp_mode,
        "allow_below_mrp_markup": allow_below_mrp_markup,
        "min_mrp_gap": float(min_mrp_gap),
        "slabs_json": json.dumps(slabs),
        "review_mode": review_mode,
        "review_price_threshold": float(review_price_threshold) if review_price_threshold is not None else None,
        "is_active": True,
    }


DEFAULT_CATEGORY_MARKUP_RULES: Dict[str, Dict[str, Any]] = {
    # Rule 1: Packaged FMCG, Snacks, Sealed Branded Grocery, Packaged Dairy & Beverages
    "snacks": _make_rule("snacks", "Snacks", "Packaged Snacks & FMCG", "required", True, _SLAB_FMCG_2, review_mode="flagged"),
    "grocery": _make_rule("grocery", "Grocery", "Grocery & Branded Packaged Staples", "required", True, _SLAB_FMCG_2, review_mode="flagged"),
    "dairy": _make_rule("dairy", "Dairy", "Dairy & Packaged Beverages", "required", True, _SLAB_FMCG_2, review_mode="flagged"),
    "cleaning": _make_rule("cleaning", "Cleaning", "Cleaning Products (Packaged)", "required", True, _SLAB_FMCG_2, review_mode="flagged"),
    "stationery": _make_rule("stationery", "Stationery", "Stationery (Packaged)", "required", True, _SLAB_FMCG_2, review_mode="flagged"),
    # Rule 2: Medicines & OTC (and Baby Formula)
    "medicines": _make_rule("medicines", None, "Medicines & OTC", "required", False, _SLAB_ZERO, review_mode="flagged"),
    "babyformula": _make_rule("babyformula", None, "Baby Formula", "required", False, _SLAB_ZERO, review_mode="flagged"),
    # Rule 3: Fresh Vegetables (+3 fixed, auto-approved)
    "vegetables": _make_rule("vegetables", "Vegetables", "Fresh Vegetables", "hidden", False, _SLAB_VEG_3, review_mode="auto"),
    # Rule 4: Fresh Fruits (<50 -> 2, 50+ -> 3, auto-approved)
    "fruits": _make_rule("fruits", "Fruits", "Fresh Fruits", "hidden", False, _SLAB_FRUITS, review_mode="auto"),
    # Rule 5: Loose Kirana / Open Grains & Spices (<15 -> 0, 15..49.99 -> 2, 50+ -> 3, auto-approved)
    "loosekirana": _make_rule("loosekirana", None, "Loose Kirana / Open Grains & Spices", "hidden", False, _SLAB_LOOSE_KIRANA, review_mode="auto"),
    # Rule 6: Food / Loose Bakery / Sweets / Eggs / Pooja Flowers (<150 -> 3, 150+ -> 5, flagged >= 500)
    "food": _make_rule("food", "Food", "Food, Loose Bakery, Sweets & Eggs", "hidden", False, _SLAB_FOOD, review_mode="flagged", review_price_threshold=500.0),
    "poojaflowers": _make_rule("poojaflowers", None, "Pooja Flowers & Loose Ritual Items", "hidden", False, _SLAB_FOOD, review_mode="flagged", review_price_threshold=500.0),
    # Rule 7: Pooja Items (optional MRP, <50 -> 2, 50..149.99 -> 3, 150+ -> 5, flagged >= 200)
    "pooja": _make_rule("pooja", "Pooja", "Pooja Items", "optional", True, _SLAB_POOJA, review_mode="flagged", review_price_threshold=200.0),
    # Rule 8: Beauty & Personal Care (required MRP, below-MRP +2, flagged >= 200)
    "beauty": _make_rule("beauty", "Beauty", "Beauty Products (Packaged)", "required", True, _SLAB_FMCG_2, review_mode="flagged", review_price_threshold=200.0),
    "personalcare": _make_rule("personalcare", "PersonalCare", "Personal Care (Packaged)", "required", True, _SLAB_FMCG_2, review_mode="flagged", review_price_threshold=200.0),
    # Rule 9: Clothes (optional MRP, always review)
    "fashion": _make_rule("fashion", "Fashion", "Clothes & Fashion", "optional", True, _SLAB_CLOTHES, review_mode="always"),
    # Rule 10: Mobiles & Electronics (optional MRP, always review)
    "mobiles": _make_rule("mobiles", "Mobiles", "Mobiles & Tablets", "optional", True, _SLAB_MOBILES_ELEC, review_mode="always"),
    "laptops": _make_rule("laptops", "Laptops", "Laptops & Computers", "optional", True, _SLAB_MOBILES_ELEC, review_mode="always"),
    "electronics": _make_rule("electronics", "Electronics", "Electronics & TVs", "optional", True, _SLAB_MOBILES_ELEC, review_mode="always"),
    "homeappliances": _make_rule("homeappliances", "HomeAppliances", "Home Appliances", "optional", True, _SLAB_MOBILES_ELEC, review_mode="always"),
    # Rule 11: Unbranded Mobile Accessories (hidden MRP, flagged >= 200)
    "mobileaccessories": _make_rule("mobileaccessories", "MobileAccessories", "Unbranded Mobile Accessories", "hidden", False, _SLAB_MOBILE_ACC, review_mode="flagged", review_price_threshold=200.0),
    # Rule 12: Footwear (optional MRP, flagged >= 200)
    "footwear": _make_rule("footwear", "Footwear", "Footwear", "optional", True, _SLAB_FOOTWEAR, review_mode="flagged", review_price_threshold=200.0),
    # Rule 13: Hardware & Home Utility (optional MRP, flagged >= 200)
    "electrical": _make_rule("electrical", "Electrical", "Electrical & Hardware", "optional", True, _SLAB_HARDWARE_UTIL, review_mode="flagged", review_price_threshold=200.0),
    "household": _make_rule("household", "Household", "Household & Home Utility", "optional", True, _SLAB_HARDWARE_UTIL, review_mode="flagged", review_price_threshold=200.0),
    "kitchen": _make_rule("kitchen", "Kitchen", "Kitchen & Home Utility", "optional", True, _SLAB_HARDWARE_UTIL, review_mode="flagged", review_price_threshold=200.0),
    "hardware": _make_rule("hardware", None, "Hardware & Home Utility", "optional", True, _SLAB_HARDWARE_UTIL, review_mode="flagged", review_price_threshold=200.0),
}

ACTIVE_CATEGORY_MARKUP_RULES: Dict[str, Dict[str, Any]] = {
    k: dict(v) for k, v in DEFAULT_CATEGORY_MARKUP_RULES.items()
}

DEFAULT_CATEGORY_PRICING_RULES: Dict[str, Dict[str, Any]] = {
    "vegetables": {"category_id": "Vegetables", "return_window_hours": 2, "return_resolution": "REFUND_OR_REPLACEMENT"},
    "fruits": {"category_id": "Fruits", "return_window_hours": 2, "return_resolution": "REFUND_OR_REPLACEMENT"},
    "grocery": {"category_id": "Grocery", "return_window_hours": 24, "return_resolution": "REFUND_OR_REPLACEMENT"},
    "dairy": {"category_id": "Dairy", "return_window_hours": 2, "return_resolution": "REFUND_OR_REPLACEMENT"},
    "snacks": {"category_id": "Snacks", "return_window_hours": 24, "return_resolution": "REFUND_OR_REPLACEMENT"},
    "pooja": {"category_id": "Pooja", "return_window_hours": 24, "return_resolution": "REFUND_OR_REPLACEMENT"},
    "electrical": {"category_id": "Electrical", "return_window_hours": 48, "return_resolution": "REPLACEMENT_OR_REFUND"},
    "personalcare": {"category_id": "PersonalCare", "return_window_hours": 24, "return_resolution": "REFUND_OR_REPLACEMENT"},
    "cleaning": {"category_id": "Cleaning", "return_window_hours": 24, "return_resolution": "REFUND_OR_REPLACEMENT"},
    "household": {"category_id": "Household", "return_window_hours": 24, "return_resolution": "REFUND_OR_REPLACEMENT"},
    "kitchen": {"category_id": "Kitchen", "return_window_hours": 24, "return_resolution": "REFUND_OR_REPLACEMENT"},
    "stationery": {"category_id": "Stationery", "return_window_hours": 24, "return_resolution": "REFUND_OR_REPLACEMENT"},
    "food": {"category_id": "Food", "return_window_hours": 2, "return_resolution": "REFUND_OR_REDELIVERY"},
    "fashion": {"category_id": "Fashion", "return_window_hours": 48, "return_resolution": "RETURN_OR_EXCHANGE"},
    "footwear": {"category_id": "Footwear", "return_window_hours": 48, "return_resolution": "RETURN_OR_EXCHANGE"},
    "mobiles": {"category_id": "Mobiles", "return_window_hours": 48, "return_resolution": "DEFECT_REPLACEMENT_OR_REFUND"},
    "laptops": {"category_id": "Laptops", "return_window_hours": 48, "return_resolution": "DEFECT_REPLACEMENT_OR_REFUND"},
    "electronics": {"category_id": "Electronics", "return_window_hours": 48, "return_resolution": "DEFECT_REPLACEMENT_OR_REFUND"},
    "mobileaccessories": {"category_id": "MobileAccessories", "return_window_hours": 48, "return_resolution": "DEFECT_REPLACEMENT"},
    "homeappliances": {"category_id": "HomeAppliances", "return_window_hours": 48, "return_resolution": "DEFECT_REPLACEMENT_OR_REFUND"},
    "beauty": {"category_id": "Beauty", "return_window_hours": 24, "return_resolution": "REFUND_OR_REPLACEMENT"},
}

ACTIVE_CATEGORY_PRICING_RULES: Dict[str, Dict[str, Any]] = {
    k: dict(v) for k, v in DEFAULT_CATEGORY_PRICING_RULES.items()
}


def validate_slabs_list(raw_slabs: Union[str, List[Dict[str, Any]]]) -> List[Dict[str, Any]]:
    if isinstance(raw_slabs, str):
        try:
            parsed = json.loads(raw_slabs)
        except Exception as exc:
            raise PricingValidationError(f"Invalid slabs_json: {exc}") from exc
    else:
        parsed = raw_slabs
    if not isinstance(parsed, list):
        raise PricingValidationError("slabs_json must be a JSON array")
    cleaned: List[Dict[str, Any]] = []
    for idx, slab in enumerate(parsed):
        if not isinstance(slab, dict):
            raise PricingValidationError(f"Slab #{idx + 1} must be an object")
        try:
            min_p = float(slab.get("min_price", 0))
            raw_max = slab.get("max_price")
            max_p = None if raw_max in (None, "") else float(raw_max)
            mk = float(slab.get("markup_rupees", 0))
        except (TypeError, ValueError) as exc:
            raise PricingValidationError(f"Invalid numeric value in slab #{idx + 1}") from exc
        if min_p < 0 or mk < 0:
            raise PricingValidationError(f"Slab #{idx + 1} values cannot be negative")
        if max_p is not None and max_p < min_p:
            raise PricingValidationError(f"Slab #{idx + 1} max_price cannot be less than min_price")
        cleaned.append({
            "min_price": min_p,
            "max_price": max_p,
            "markup_rupees": mk,
        })
    cleaned.sort(key=lambda s: (s["min_price"], float("inf") if s["max_price"] is None else s["max_price"]))
    return cleaned


def _coerce_rule_spec(rule: Any) -> CategoryMarkupRuleSpec:
    if isinstance(rule, CategoryMarkupRuleSpec):
        return rule
    if isinstance(rule, dict):
        raw_thresh = rule.get("review_price_threshold")
        return CategoryMarkupRuleSpec(
            category_key=str(rule.get("category_key") or rule.get("id") or "grocery"),
            category_id=rule.get("category_id"),
            display_name=str(rule.get("display_name") or rule.get("category_id") or ""),
            mrp_mode=str(rule.get("mrp_mode") or "optional").strip().lower(),
            allow_below_mrp_markup=bool(rule.get("allow_below_mrp_markup", False)),
            min_mrp_gap=Decimal(str(rule.get("min_mrp_gap") if rule.get("min_mrp_gap") is not None else "20.00")),
            slabs_json=rule.get("slabs_json") if isinstance(rule.get("slabs_json"), str) else json.dumps(rule.get("slabs_json") or rule.get("slabs") or []),
            review_mode=str(rule.get("review_mode") or "flagged").strip().lower(),
            review_price_threshold=Decimal(str(raw_thresh)) if raw_thresh not in (None, "") else None,
            is_active=bool(rule.get("is_active", True)),
        )
    raw_thresh = getattr(rule, "review_price_threshold", None)
    return CategoryMarkupRuleSpec(
        category_key=str(getattr(rule, "category_key", "grocery")),
        category_id=getattr(rule, "category_id", None),
        display_name=str(getattr(rule, "display_name", "")),
        mrp_mode=str(getattr(rule, "mrp_mode", "optional") or "optional").strip().lower(),
        allow_below_mrp_markup=bool(getattr(rule, "allow_below_mrp_markup", False)),
        min_mrp_gap=Decimal(str(getattr(rule, "min_mrp_gap", Decimal("20.00")) if getattr(rule, "min_mrp_gap", None) is not None else "20.00")),
        slabs_json=str(getattr(rule, "slabs_json", "[]") or "[]"),
        review_mode=str(getattr(rule, "review_mode", "flagged") or "flagged").strip().lower(),
        review_price_threshold=Decimal(str(raw_thresh)) if raw_thresh not in (None, "") else None,
        is_active=bool(getattr(rule, "is_active", True)),
    )


def get_category_markup_rule(category: Optional[str]) -> Dict[str, Any]:
    key = _canon_category_key(category)
    rule = ACTIVE_CATEGORY_MARKUP_RULES.get(key) or DEFAULT_CATEGORY_MARKUP_RULES.get(key)
    if rule:
        return dict(rule)
    return dict(DEFAULT_CATEGORY_MARKUP_RULES["grocery"])


def set_category_markup_rule(
    category_key: str,
    *,
    mrp_mode: str,
    allow_below_mrp_markup: bool,
    min_mrp_gap: Any,
    slabs_json: Union[str, List[Dict[str, Any]]],
    review_mode: str = "flagged",
    review_price_threshold: Any = None,
    category_id: Optional[str] = None,
    display_name: Optional[str] = None,
    is_active: bool = True,
) -> Dict[str, Any]:
    key = _canon_category_key(category_key)
    mode = str(mrp_mode or "optional").strip().lower()
    if mode not in VALID_MRP_MODES:
        raise PricingValidationError(f"Invalid mrp_mode '{mrp_mode}'. Must be one of {VALID_MRP_MODES}")
    rmode = str(review_mode or "flagged").strip().lower()
    if rmode not in VALID_REVIEW_MODES:
        raise PricingValidationError(f"Invalid review_mode '{review_mode}'. Must be one of {VALID_REVIEW_MODES}")
    gap_dec = Decimal(str(min_mrp_gap if min_mrp_gap is not None else "20.00")).quantize(
        Decimal("0.01"), rounding=ROUND_HALF_UP
    )
    if gap_dec < Decimal("0"):
        raise PricingValidationError("min_mrp_gap cannot be negative")
    thresh_val: Optional[float] = None
    if review_price_threshold not in (None, ""):
        thresh_dec = Decimal(str(review_price_threshold)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
        if thresh_dec < Decimal("0"):
            raise PricingValidationError("review_price_threshold cannot be negative")
        thresh_val = float(thresh_dec)
    slabs = validate_slabs_list(slabs_json)
    existing = ACTIVE_CATEGORY_MARKUP_RULES.get(key) or DEFAULT_CATEGORY_MARKUP_RULES.get(key) or {}
    updated = {
        "id": key,
        "category_key": key,
        "category_id": category_id if category_id is not None else existing.get("category_id"),
        "display_name": display_name or existing.get("display_name") or (category_id or key),
        "mrp_mode": mode,
        "allow_below_mrp_markup": bool(allow_below_mrp_markup),
        "min_mrp_gap": float(gap_dec),
        "slabs_json": json.dumps(slabs),
        "review_mode": rmode,
        "review_price_threshold": thresh_val,
        "is_active": bool(is_active),
    }
    ACTIVE_CATEGORY_MARKUP_RULES[key] = updated
    return dict(updated)


def reset_category_markup_rules_cache() -> None:
    ACTIVE_CATEGORY_MARKUP_RULES.clear()
    ACTIVE_CATEGORY_MARKUP_RULES.update({k: dict(v) for k, v in DEFAULT_CATEGORY_MARKUP_RULES.items()})


def get_category_pricing_rule(category: Optional[str]) -> Dict[str, Any]:
    key = _canon_category_key(category)
    base = dict(ACTIVE_CATEGORY_PRICING_RULES.get(key) or DEFAULT_CATEGORY_PRICING_RULES.get(key) or {
        "category_id": (category or "Grocery").strip() or "Grocery",
        "return_window_hours": 24,
        "return_resolution": "REFUND_OR_REPLACEMENT",
    })
    mrule = get_category_markup_rule(category)
    base.update({
        "mrp_mode": mrule["mrp_mode"],
        "allow_below_mrp_markup": bool(mrule["allow_below_mrp_markup"]),
        "min_mrp_gap": float(mrule["min_mrp_gap"]),
        "slabs_json": mrule["slabs_json"],
        "review_mode": mrule.get("review_mode", "flagged"),
        "review_price_threshold": mrule.get("review_price_threshold"),
        "category_key": mrule["category_key"],
    })
    return base


def set_category_pricing_rule(
    category_id: str,
    *,
    markup_pct: float = 0.0,
    max_markup_amount: Optional[float] = None,
    uses_existing_grocery_rules: bool = False,
    return_window_hours: int = 24,
    return_resolution: str = "REFUND_OR_REPLACEMENT",
) -> Dict[str, Any]:
    key = _canon_category_key(category_id)
    updated = {
        "category_id": category_id,
        "return_window_hours": max(1, int(return_window_hours or 24)),
        "return_resolution": return_resolution or "REFUND_OR_REPLACEMENT",
    }
    ACTIVE_CATEGORY_PRICING_RULES[key] = updated
    return get_category_pricing_rule(category_id)


def reset_category_pricing_rules_cache() -> None:
    ACTIVE_CATEGORY_PRICING_RULES.clear()
    ACTIVE_CATEGORY_PRICING_RULES.update({k: dict(v) for k, v in DEFAULT_CATEGORY_PRICING_RULES.items()})
    reset_category_markup_rules_cache()

def _round_inr(amount: Decimal) -> float:
    return float(amount.quantize(Decimal("0.01"), rounding=ROUND_HALF_UP))

# Distance delivery pricing matrix (up to 8.0 km) with exact 80% Runner / 20% Platform split
# Rates in INR Rupees and deterministic Integer-Paise
DEFAULT_PRICING_TIERS = [
    {
        "min_km": 0.0,
        "max_km": 0.5,
        "customer_fee": 5.0,
        "customer_fee_paise": 500,
        "runner_payout": 4.0,
        "runner_payout_paise": 400,
        "platform_share": 1.0,
        "platform_share_paise": 100,
    },
    {
        "min_km": 0.5,
        "max_km": 1.0,
        "customer_fee": 10.0,
        "customer_fee_paise": 1000,
        "runner_payout": 8.0,
        "runner_payout_paise": 800,
        "platform_share": 2.0,
        "platform_share_paise": 200,
    },
    {
        "min_km": 1.0,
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
    "platform_fee": 5.0,
    "platform_fee_paise": 500,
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

def evaluate_launch_offer_delivery(
    *,
    subtotal: float,
    distance_km: float,
    base_delivery_fee: float,
    is_first_order: bool,
    app_config: Dict[str, Any],
    offer_effective: bool,
) -> Dict[str, Any]:
    """
    Applies the dynamic Launch Offer free-delivery override strictly within max_free_delivery_km (3.0 km)
    without modifying any base distance-tier delivery fee slabs.
    """
    max_free_km = float(app_config.get("max_free_delivery_km", 3.0))
    first_min = float(app_config.get("first_order_free_min", 99.0))
    two_km_min = float(app_config.get("free_delivery_2km_min", 199.0))
    three_km_min = float(app_config.get("free_delivery_3km_min", 299.0))

    if not offer_effective or distance_km > max_free_km:
        return {
            "delivery_fee": float(base_delivery_fee),
            "original_delivery_fee": float(base_delivery_fee),
            "offer_tag": None,
            "free_delivery_threshold": None,
        }

    if is_first_order:
        threshold = first_min
        if subtotal >= first_min:
            return {
                "delivery_fee": 0.0,
                "original_delivery_fee": float(base_delivery_fee),
                "offer_tag": "FIRST_ORDER_FREE",
                "free_delivery_threshold": threshold,
            }
        # Also allow repeat-order tier if somehow lower/configured differently
        if distance_km <= 2.0 and subtotal >= two_km_min:
            return {
                "delivery_fee": 0.0,
                "original_delivery_fee": float(base_delivery_fee),
                "offer_tag": "LAUNCH_FREE_2KM",
                "free_delivery_threshold": two_km_min,
            }
        if 2.0 < distance_km <= max_free_km and subtotal >= three_km_min:
            return {
                "delivery_fee": 0.0,
                "original_delivery_fee": float(base_delivery_fee),
                "offer_tag": "LAUNCH_FREE_3KM",
                "free_delivery_threshold": three_km_min,
            }
        return {
            "delivery_fee": float(base_delivery_fee),
            "original_delivery_fee": float(base_delivery_fee),
            "offer_tag": None,
            "free_delivery_threshold": threshold,
        }

    if distance_km <= 2.0:
        threshold = two_km_min
        if subtotal >= two_km_min:
            return {
                "delivery_fee": 0.0,
                "original_delivery_fee": float(base_delivery_fee),
                "offer_tag": "LAUNCH_FREE_2KM",
                "free_delivery_threshold": threshold,
            }
        return {
            "delivery_fee": float(base_delivery_fee),
            "original_delivery_fee": float(base_delivery_fee),
            "offer_tag": None,
            "free_delivery_threshold": threshold,
        }

    threshold = three_km_min
    if subtotal >= three_km_min:
        return {
            "delivery_fee": 0.0,
            "original_delivery_fee": float(base_delivery_fee),
            "offer_tag": "LAUNCH_FREE_3KM",
            "free_delivery_threshold": threshold,
        }
    return {
        "delivery_fee": float(base_delivery_fee),
        "original_delivery_fee": float(base_delivery_fee),
        "offer_tag": None,
        "free_delivery_threshold": threshold,
    }


def calculate_order_totals(
    subtotal: float,
    distance_km: float,
    payment_method: str = "ONLINE",
    *,
    delivery_fee_override: Optional[float] = None,
    platform_fee_override: Optional[float] = None,
) -> Dict[str, float]:
    """
    Calculates subtotal, delivery fee, platform fee (from app_config, default ₹5.00), COD handling fee (₹10.00 only for COD), and final amount.
    All computed with deterministic integer-paise arithmetic to eliminate floating-point drift.
    """
    subtotal_paise = int(round(subtotal * 100))
    base_delivery_fee_paise = calculate_delivery_fee_paise(distance_km)
    delivery_fee_paise = (
        int(round(max(0.0, float(delivery_fee_override)) * 100))
        if delivery_fee_override is not None
        else base_delivery_fee_paise
    )
    eff_platform_fee = (
        max(0.0, float(platform_fee_override))
        if platform_fee_override is not None
        else float(ACTIVE_PRICING_POLICY["platform_fee"])
    )
    platform_fee_paise = int(round(eff_platform_fee * 100))
    normalized_method = (payment_method or "ONLINE").strip().upper()
    cod_fee_paise = int(round(ACTIVE_PRICING_POLICY.get("cod_fee_paise", COD_HANDLING_FEE_PAISE))) if normalized_method == "COD" else 0
    total_amount_paise = subtotal_paise + delivery_fee_paise + platform_fee_paise + cod_fee_paise

    return {
        "subtotal": round(subtotal_paise / 100.0, 2),
        "delivery_fee": round(delivery_fee_paise / 100.0, 2),
        "original_delivery_fee": round(base_delivery_fee_paise / 100.0, 2),
        "platform_fee": round(platform_fee_paise / 100.0, 2),
        "cod_fee": round(cod_fee_paise / 100.0, 2),
        "total_amount": round(total_amount_paise / 100.0, 2),
    }


def _money_decimal(val: Any) -> "Decimal":
    from decimal import Decimal, ROUND_HALF_UP
    if val is None:
        return Decimal("0.00")
    return Decimal(str(val)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)


def lookup_slab(slabs_json: Union[str, List[Dict[str, Any]]], vendor_price: Decimal) -> Decimal:
    """Finds the matching ordered slab markup in Rupees using Decimal arithmetic."""
    slabs = validate_slabs_list(slabs_json) if slabs_json else []
    if not slabs:
        return Decimal("0.00")
    price_dec = Decimal(str(vendor_price)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
    for slab in slabs:
        min_p = Decimal(str(slab["min_price"])).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
        max_raw = slab.get("max_price")
        max_p = None if max_raw is None else Decimal(str(max_raw)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
        if price_dec >= min_p and (max_p is None or price_dec <= max_p):
            return Decimal(str(slab["markup_rupees"])).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
    return Decimal("0.00")


def calculate_item_pricing(
    vendor_price: Any,
    mrp: Any,
    rule: Any,
    admin_markup_override: Any = None,
) -> Tuple[Decimal, Decimal, Decimal]:
    """
    Single pure backend pricing function.
    Returns (platform_markup, effective_markup, display_price) as quantized Decimals.
    """
    if vendor_price is None:
        raise PricingValidationError("Invalid selling price")
    try:
        v_dec = Decimal(str(vendor_price)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
    except Exception as exc:
        raise PricingValidationError("Invalid selling price") from exc
    if v_dec <= Decimal("0"):
        raise PricingValidationError("Invalid selling price")

    spec = _coerce_rule_spec(rule)
    mrp_dec: Optional[Decimal] = None
    if mrp is not None and str(mrp).strip() != "":
        try:
            raw_mrp_dec = Decimal(str(mrp)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
        except Exception as exc:
            raise PricingValidationError("Invalid MRP") from exc
        if raw_mrp_dec > Decimal("0"):
            mrp_dec = raw_mrp_dec

    if spec.mrp_mode == "required" and mrp_dec is None:
        raise PricingValidationError("MRP is required for this category")

    has_mrp = mrp_dec is not None and mrp_dec > Decimal("0")

    if has_mrp:
        assert mrp_dec is not None
        if v_dec > mrp_dec:
            raise PricingValidationError("Selling price cannot exceed printed MRP")
        gap = mrp_dec - v_dec
        if (not spec.allow_below_mrp_markup) or (gap <= spec.min_mrp_gap):
            platform_markup = Decimal("0.00")
        else:
            platform_markup = min(lookup_slab(spec.slabs_json, v_dec), gap)

        if admin_markup_override is not None and str(admin_markup_override).strip() != "":
            raw_ov = max(Decimal("0.00"), Decimal(str(admin_markup_override)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP))
            effective_markup = min(raw_ov, gap)
        else:
            effective_markup = platform_markup
    else:
        platform_markup = lookup_slab(spec.slabs_json, v_dec)
        if admin_markup_override is not None and str(admin_markup_override).strip() != "":
            effective_markup = max(Decimal("0.00"), Decimal(str(admin_markup_override)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP))
        else:
            effective_markup = platform_markup

    display_price = (v_dec + effective_markup).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
    if has_mrp:
        assert mrp_dec is not None
        if display_price > mrp_dec:
            effective_markup = max(Decimal("0.00"), (mrp_dec - v_dec).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP))
            display_price = (v_dec + effective_markup).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)

    return (
        platform_markup.quantize(Decimal("0.01"), rounding=ROUND_HALF_UP),
        effective_markup.quantize(Decimal("0.01"), rounding=ROUND_HALF_UP),
        display_price,
    )


def evaluate_approval_status(
    vendor: Any,
    rule: Any,
    vendor_price: Any,
    mrp: Any,
    catalog_mrp: Any,
    is_stock_only_edit: bool = False,
) -> Tuple[str, Optional[str]]:
    """
    Single pure backend approval gate function.
    Returns (approval_status, review_reason) where approval_status is
    'approved' | 'pending_review' | 'rejected'.
    """
    if is_stock_only_edit:
        return "approved", None

    if bool(getattr(vendor, "require_full_product_review", False)):
        return "pending_review", "VENDOR_REVIEW_LOCK"

    spec = _coerce_rule_spec(rule)
    rmode = (spec.review_mode or "flagged").strip().lower()
    if rmode == "always":
        return "pending_review", "CATEGORY_ALWAYS_REVIEW"
    if rmode == "auto":
        return "approved", None

    v_dec = Decimal(str(vendor_price)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
    mrp_dec: Optional[Decimal] = None
    if mrp is not None and str(mrp).strip() != "":
        raw_m = Decimal(str(mrp)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
        if raw_m > Decimal("0"):
            mrp_dec = raw_m
    cat_mrp_dec: Optional[Decimal] = None
    if catalog_mrp is not None and str(catalog_mrp).strip() != "":
        raw_cm = Decimal(str(catalog_mrp)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
        if raw_cm > Decimal("0"):
            cat_mrp_dec = raw_cm

    if mrp_dec is not None and mrp_dec > Decimal("0"):
        if (mrp_dec - v_dec) > spec.min_mrp_gap:
            return "pending_review", "MRP_GAP_OVER_20"
        if cat_mrp_dec is not None and cat_mrp_dec > Decimal("0") and mrp_dec > cat_mrp_dec:
            return "pending_review", "MRP_ABOVE_CATALOG"

    price_to_check = mrp_dec if (mrp_dec is not None and mrp_dec > Decimal("0")) else v_dec
    if spec.review_price_threshold is not None and price_to_check >= spec.review_price_threshold:
        return "pending_review", "PRICE_OVER_THRESHOLD"

    return "approved", None


def compute_item_pricing(
    vendor_price: float,
    mrp: Any = None,
    category: Optional[str] = None,
    rule_override: Optional[Any] = None,
    admin_markup_override: Any = None,
) -> Dict[str, Any]:
    """
    Delegates 100% to calculate_item_pricing(vendor_price, mrp, rule, admin_markup_override).
    Returns canonical fields (platform_markup, admin_markup_override, effective_markup, display_price)
    and backward-compatible aliases (item_margin, customer_price).
    """
    rule_dict = get_category_markup_rule(category) if rule_override is None else (
        rule_override if isinstance(rule_override, dict) else vars(_coerce_rule_spec(rule_override))
    )
    spec = _coerce_rule_spec(rule_dict)
    v_dec = Decimal(str(vendor_price)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
    mrp_dec: Optional[Decimal] = None
    if mrp is not None and str(mrp).strip() != "":
        raw_m = Decimal(str(mrp)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
        if raw_m > Decimal("0"):
            mrp_dec = raw_m

    ov_val: Optional[float] = None
    if admin_markup_override is not None and str(admin_markup_override).strip() != "":
        ov_val = float(max(Decimal("0.00"), Decimal(str(admin_markup_override)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)))

    platform_markup, effective_markup, display_price = calculate_item_pricing(
        v_dec, mrp_dec, spec, admin_markup_override=ov_val
    )
    cat_meta = ACTIVE_CATEGORY_PRICING_RULES.get(_canon_category_key(category)) or DEFAULT_CATEGORY_PRICING_RULES.get(_canon_category_key(category)) or {}
    return {
        "mrp": float(mrp_dec) if mrp_dec is not None else None,
        "vendor_price": float(v_dec),
        "platform_markup": float(platform_markup),
        "admin_markup_override": ov_val,
        "effective_markup": float(effective_markup),
        "display_price": float(display_price),
        "customer_price": float(display_price),
        "item_margin": float(effective_markup),
        "mrp_mode": spec.mrp_mode,
        "allow_below_mrp_markup": bool(spec.allow_below_mrp_markup),
        "min_mrp_gap": float(spec.min_mrp_gap),
        "slabs_json": spec.slabs_json,
        "review_mode": spec.review_mode,
        "review_price_threshold": float(spec.review_price_threshold) if spec.review_price_threshold is not None else None,
        "rule_applied": f"slab_{spec.category_key}_{spec.mrp_mode}",
        "return_window_hours": int(cat_meta.get("return_window_hours") or 24),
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

