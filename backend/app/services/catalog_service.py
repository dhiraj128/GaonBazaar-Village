"""
Shared catalog, category, bilingual/Hinglish search, and verified product image service.
Single source of truth consumed by startup seeding, store/vendor routes, and admin APIs.
"""
from __future__ import annotations

import io
import json
import logging
import os
import re
import uuid
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

import httpx
from sqlalchemy.future import select

from app.core.config import settings
from app.models.base import Category, GlobalCatalogItem, StoreProduct

logger = logging.getLogger("gaonbazaar.catalog")

PRODUCT_IMAGE_CDN_BASE = f"{settings.SUPABASE_URL}/storage/v1/object/public/product-images"
STATIC_DIR = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "static"))
CATALOG_IMAGES_DIR = os.path.join(STATIC_DIR, "catalog_images")
UPLOAD_IMAGES_DIR = os.path.join(STATIC_DIR, "uploads")

# Known broken (HTTP 404) or visually wrong Unsplash URLs from prior revisions.
# Only rows still pointing to one of these legacy bad URLs get repaired automatically.
LEGACY_BROKEN_OR_WRONG_IMAGE_MARKERS: Tuple[str, ...] = (
    "photo-1550985543-f47f8aeee65",   # 404 (LED bulb)
    "photo-1585994192701-f1a505c817ea",  # 404 (Dals)
    "photo-1518110903415-32e5b77c1d76",  # 404 (Salt)
    "photo-1626082896492-766af4eb6501",  # Fried chicken mistakenly mapped to Salt
    "photo-1588872657578-7efd1f1555ed",  # Laptop mistakenly mapped to Green Chili
    "photo-1622484212850-eb596d769edc",  # Brownies mistakenly mapped to Sugar
    "photo-1608571423902-eed4a5ad8108",  # Oil dropper mistakenly mapped to Agarbatti
    "photo-1546470427-227c7369a941",     # 404 (Tomato)
    "photo-1585421514738-01798e348b17",  # Rubber gloves (Detergent)
    "photo-1584308666744-24d5c474f2ae",  # Pills blister (Detergent)
    "photo-1588776814546-1ffcf47267a5",  # X-ray photo (Toothpaste)
    "photo-1517420704952-d9f39e95b43e",  # Breadboard (Matchbox)
    "photo-1509440159596-0249088772ff",  # Baked bread loaves (Atta)
    "photo-1542838132-92c53300491e",     # Generic basket fallback
    "example.com/",                      # Test/placeholder URLs
    "via.placeholder.com",               # Placeholder images
)


def _cdn_img(filename: str) -> str:
    return f"{PRODUCT_IMAGE_CDN_BASE}/{filename}"


def _local_img(filename: str) -> str:
    return f"/product-images/{filename}"


def _thumb_url_for(image_url: Optional[str]) -> Optional[str]:
    cleaned = (image_url or "").strip()
    if not cleaned:
        return None
    base_name = os.path.basename(cleaned.split("?", 1)[0])
    if base_name.startswith("cat_") and base_name.endswith(".jpg"):
        thumb_path = os.path.join(CATALOG_IMAGES_DIR, "thumbs", base_name)
        if os.path.exists(thumb_path):
            return f"/product-images/thumbs/{base_name}"
    if "/static/uploads/" in cleaned and cleaned.endswith(".jpg") and not cleaned.endswith("_thumb.jpg"):
        rel = cleaned.split("/static/uploads/", 1)[1]
        cand = os.path.join(UPLOAD_IMAGES_DIR, rel.replace(".jpg", "_thumb.jpg"))
        if os.path.exists(cand):
            return cleaned[:-4] + "_thumb.jpg"
    return cleaned


REPLACED_LOCAL_ASSET_URLS: Dict[str, str] = {
    "cat_biscuits": _local_img("cat_biscuits.jpg"),
    "cat_notebook": _local_img("cat_notebook.jpg"),
}


DEFAULT_CATEGORIES: List[Dict[str, Any]] = [
    {
        "id": "Vegetables",
        "name_en": "Fresh Vegetables",
        "name_hi": "ताज़ी सब्ज़ी",
        "icon_key": "eco",
        "image_url": _cdn_img("cat_tomato.jpg"),
        "subcategories": ["Root Vegetables", "Daily Cooking", "Herbs & Chilies"],
        "sort_order": 10,
    },
    {
        "id": "Fruits",
        "name_en": "Fresh Fruits",
        "name_hi": "ताज़े फल",
        "icon_key": "apple",
        "image_url": _cdn_img("cat_apple.jpg"),
        "subcategories": ["Seasonal Fruits", "Everyday Fruits"],
        "sort_order": 20,
    },
    {
        "id": "Grocery",
        "name_en": "Grocery & Ration",
        "name_hi": "किराना व राशन",
        "icon_key": "shopping_basket",
        "image_url": _cdn_img("cat_atta.jpg"),
        "subcategories": ["Atta & Flours", "Rice & Pulses", "Edible Oils", "Salt, Sugar & Tea", "Spices & Masala"],
        "sort_order": 30,
    },
    {
        "id": "Dairy",
        "name_en": "Dairy & Milk",
        "name_hi": "दूध व डेयरी",
        "icon_key": "water_drop",
        "image_url": _cdn_img("cat_milk.jpg"),
        "subcategories": ["Fresh Milk", "Curd & Paneer"],
        "sort_order": 40,
    },
    {
        "id": "Food",
        "name_en": "Food & Restaurants",
        "name_hi": "खाना और रेस्टोरेंट",
        "icon_key": "restaurant",
        "image_url": _local_img("cat_food.jpg"),
        "subcategories": ["Thali & Meals", "Biryani & Rice", "Fast Food & Rolls", "Breakfast & Chai", "Sweets & Bakery"],
        "sort_order": 45,
        "markup_pct": 2.0,
        "max_markup_amount": 10.0,
        "return_window_hours": 2,
        "return_resolution": "REFUND_OR_REDELIVERY",
        "uses_existing_grocery_rules": False,
    },
    {
        "id": "Snacks",
        "name_en": "Food & Snacks",
        "name_hi": "नाश्ता व स्नैक्स",
        "icon_key": "cookie",
        "image_url": _local_img("cat_biscuits.jpg"),
        "subcategories": ["Biscuits", "Instant Noodles", "Namkeen & Chips"],
        "sort_order": 50,
    },
    {
        "id": "Fashion",
        "name_en": "Fashion",
        "name_hi": "कपड़े व फ़ैशन",
        "icon_key": "checkroom",
        "image_url": _local_img("cat_fashion.jpg"),
        "subcategories": ["Men's Shirts & T-Shirts", "Men's Jeans & Kurtas", "Women's Sarees & Kurtis", "Kids Wear", "Fashion Accessories"],
        "sort_order": 55,
        "markup_pct": 3.0,
        "max_markup_amount": 100.0,
        "return_window_hours": 48,
        "return_resolution": "RETURN_OR_EXCHANGE",
        "uses_existing_grocery_rules": False,
    },
    {
        "id": "Footwear",
        "name_en": "Footwear",
        "name_hi": "जूते व चप्पल",
        "icon_key": "hiking",
        "image_url": _local_img("cat_footwear.jpg"),
        "subcategories": ["Men's Shoes & Sandals", "Women's Footwear", "Kids' Footwear", "Sports & Slippers"],
        "sort_order": 58,
        "markup_pct": 3.0,
        "max_markup_amount": 100.0,
        "return_window_hours": 48,
        "return_resolution": "RETURN_OR_EXCHANGE",
        "uses_existing_grocery_rules": False,
    },
    {
        "id": "Pooja",
        "name_en": "Puja & Religious Items",
        "name_hi": "पूजा सामग्री",
        "icon_key": "wb_sunny",
        "image_url": _cdn_img("cat_pooja_diya.jpg"),
        "subcategories": ["Incense & Dhoop", "Diya & Lamps"],
        "sort_order": 60,
    },
    {
        "id": "Electrical",
        "name_en": "Electrical & Bulbs",
        "name_hi": "बिजली सामान",
        "icon_key": "lightbulb",
        "image_url": _cdn_img("cat_led_bulb.jpg"),
        "subcategories": ["LED Bulbs & Lighting", "Extension Boards"],
        "sort_order": 70,
        "return_window_hours": 48,
        "return_resolution": "REPLACEMENT_OR_REFUND",
    },
    {
        "id": "Mobiles",
        "name_en": "Mobiles & Tablets",
        "name_hi": "मोबाइल व टैबलेट",
        "icon_key": "smartphone",
        "image_url": _local_img("cat_mobiles.jpg"),
        "subcategories": ["5G Smartphones", "Feature Phones", "Tablets"],
        "sort_order": 72,
        "markup_pct": 2.0,
        "max_markup_amount": 500.0,
        "return_window_hours": 48,
        "return_resolution": "DEFECT_REPLACEMENT_OR_REFUND",
        "uses_existing_grocery_rules": False,
    },
    {
        "id": "Laptops",
        "name_en": "Laptops",
        "name_hi": "लैपटॉप व कंप्यूटर",
        "icon_key": "laptop",
        "image_url": _local_img("cat_laptop.jpg"),
        "subcategories": ["Student Laptops", "Office & Business Laptops", "Computing"],
        "sort_order": 74,
        "markup_pct": 2.0,
        "max_markup_amount": 1500.0,
        "return_window_hours": 48,
        "return_resolution": "DEFECT_REPLACEMENT_OR_REFUND",
        "uses_existing_grocery_rules": False,
    },
    {
        "id": "Electronics",
        "name_en": "Electronics",
        "name_hi": "इलेक्ट्रॉनिक्स व टीवी",
        "icon_key": "tv",
        "image_url": _local_img("cat_electronics.jpg"),
        "subcategories": ["Smart TVs & Audio", "Speakers & Gadgets", "Power Backup & Cameras"],
        "sort_order": 76,
        "markup_pct": 3.0,
        "max_markup_amount": 1000.0,
        "return_window_hours": 48,
        "return_resolution": "DEFECT_REPLACEMENT_OR_REFUND",
        "uses_existing_grocery_rules": False,
    },
    {
        "id": "MobileAccessories",
        "name_en": "Mobile Accessories",
        "name_hi": "मोबाइल एक्सेसरीज़",
        "icon_key": "cable",
        "image_url": _cdn_img("cat_usb_cable.jpg"),
        "subcategories": ["Charging Cables", "Adapters & Chargers", "Cases & Tempered Glass", "Earphones & Power Banks"],
        "sort_order": 80,
        "markup_pct": 3.0,
        "max_markup_amount": 50.0,
        "return_window_hours": 48,
        "return_resolution": "DEFECT_REPLACEMENT",
        "uses_existing_grocery_rules": False,
    },
    {
        "id": "HomeAppliances",
        "name_en": "Home Appliances",
        "name_hi": "घरेलू उपकरण",
        "icon_key": "blender",
        "image_url": _local_img("cat_home_appliances.jpg"),
        "subcategories": ["Mixers & Kitchen Appliances", "Fans & Coolers", "Irons & Kettles", "Washing & Cooling"],
        "sort_order": 82,
        "markup_pct": 3.0,
        "max_markup_amount": 1000.0,
        "return_window_hours": 48,
        "return_resolution": "DEFECT_REPLACEMENT_OR_REFUND",
        "uses_existing_grocery_rules": False,
    },
    {
        "id": "Beauty",
        "name_en": "Beauty Products",
        "name_hi": "सौंदर्य व केयर",
        "icon_key": "spa",
        "image_url": _local_img("cat_hair_oil.jpg"),
        "subcategories": ["Skin Care", "Hair & Serum", "Cosmetics & Grooming"],
        "sort_order": 86,
        "markup_pct": 2.0,
        "max_markup_amount": 30.0,
        "return_window_hours": 24,
        "return_resolution": "REFUND_OR_REPLACEMENT",
        "uses_existing_grocery_rules": False,
    },
    {
        "id": "PersonalCare",
        "name_en": "Personal Care",
        "name_hi": "पर्सनल केयर",
        "icon_key": "face",
        "image_url": _cdn_img("cat_colgate.jpg"),
        "subcategories": ["Oral Care", "Bath & Soap", "Hair Care"],
        "sort_order": 90,
    },
    {
        "id": "Cleaning",
        "name_en": "Cleaning Products",
        "name_hi": "सफ़ाई सामग्री",
        "icon_key": "cleaning_services",
        "image_url": _cdn_img("cat_detergent.jpg"),
        "subcategories": ["Laundry Detergents", "Floor Brooms"],
        "sort_order": 100,
    },
    {
        "id": "Household",
        "name_en": "Household Essentials",
        "name_hi": "घरेलू सामान",
        "icon_key": "home",
        "image_url": _cdn_img("cat_broom.jpg"),
        "subcategories": ["Home Utility", "Brooms & Care"],
        "sort_order": 110,
    },
    {
        "id": "Kitchen",
        "name_en": "Home & Kitchen",
        "name_hi": "घर व रसोई",
        "icon_key": "kitchen",
        "image_url": _cdn_img("cat_dishwash.jpg"),
        "subcategories": ["Dishwash & Kitchen Care"],
        "sort_order": 120,
    },
    {
        "id": "Stationery",
        "name_en": "Stationery & School Supplies",
        "name_hi": "स्टेशनरी व पढ़ाई",
        "icon_key": "menu_book",
        "image_url": _local_img("cat_notebook.jpg"),
        "subcategories": ["Notebooks & Registers"],
        "sort_order": 130,
    },
]


CUSTOMER_CATEGORY_GROUPS: List[Dict[str, Any]] = [
    {
        "id": "grocery_essentials",
        "name_en": "Grocery & Essentials",
        "name_hi": "किराना व दैनिक सामान",
        "icon_key": "shopping_basket",
        "image_url": _cdn_img("cat_atta.jpg"),
        "sort_order": 10,
        "member_category_ids": ["Grocery", "Snacks"],
    },
    {
        "id": "fruits_vegetables",
        "name_en": "Fruits & Vegetables",
        "name_hi": "फल व सब्ज़ियाँ",
        "icon_key": "eco",
        "image_url": _cdn_img("cat_tomato.jpg"),
        "sort_order": 20,
        "member_category_ids": ["Vegetables", "Fruits"],
    },
    {
        "id": "dairy_milk",
        "name_en": "Dairy & Milk",
        "name_hi": "दूध व डेयरी",
        "icon_key": "water_drop",
        "image_url": _cdn_img("cat_milk.jpg"),
        "sort_order": 30,
        "member_category_ids": ["Dairy"],
    },
    {
        "id": "food_restaurants",
        "name_en": "Food & Restaurants",
        "name_hi": "खाना व रेस्टोरेंट",
        "icon_key": "restaurant",
        "image_url": _local_img("cat_food.jpg"),
        "sort_order": 40,
        "member_category_ids": ["Food"],
    },
    {
        "id": "fashion_footwear",
        "name_en": "Fashion & Footwear",
        "name_hi": "कपड़े व फ़ुटवेयर",
        "icon_key": "checkroom",
        "image_url": _local_img("cat_fashion.jpg"),
        "sort_order": 50,
        "member_category_ids": ["Fashion", "Footwear"],
    },
    {
        "id": "electronics_electricals",
        "name_en": "Electronics & Electricals",
        "name_hi": "इलेक्ट्रॉनिक्स व बिजली",
        "icon_key": "devices",
        "image_url": _local_img("cat_electronics.jpg"),
        "sort_order": 60,
        "member_category_ids": ["Mobiles", "Laptops", "Electronics", "MobileAccessories", "Electrical"],
    },
    {
        "id": "home_appliances",
        "name_en": "Home Appliances",
        "name_hi": "घरेलू उपकरण",
        "icon_key": "blender",
        "image_url": _local_img("cat_home_appliances.jpg"),
        "sort_order": 70,
        "member_category_ids": ["HomeAppliances"],
    },
    {
        "id": "beauty_personal_care",
        "name_en": "Beauty & Personal Care",
        "name_hi": "सौंदर्य व पर्सनल केयर",
        "icon_key": "spa",
        "image_url": _local_img("cat_face_cream.jpg"),
        "sort_order": 80,
        "member_category_ids": ["Beauty", "PersonalCare"],
    },
    {
        "id": "home_kitchen",
        "name_en": "Home & Kitchen",
        "name_hi": "घर व रसोई",
        "icon_key": "kitchen",
        "image_url": _cdn_img("cat_dishwash.jpg"),
        "sort_order": 90,
        "member_category_ids": ["Kitchen", "Household"],
    },
    {
        "id": "cleaning_laundry",
        "name_en": "Cleaning & Laundry",
        "name_hi": "सफ़ाई व लॉन्ड्री",
        "icon_key": "cleaning_services",
        "image_url": _cdn_img("cat_detergent.jpg"),
        "sort_order": 100,
        "member_category_ids": ["Cleaning"],
    },
    {
        "id": "stationery_school",
        "name_en": "Stationery & School Supplies",
        "name_hi": "स्टेशनरी व पढ़ाई",
        "icon_key": "menu_book",
        "image_url": _local_img("cat_notebook.jpg"),
        "sort_order": 110,
        "member_category_ids": ["Stationery"],
    },
    {
        "id": "puja_religious",
        "name_en": "Puja & Religious Items",
        "name_hi": "पूजा व धार्मिक सामग्री",
        "icon_key": "wb_sunny",
        "image_url": _cdn_img("cat_pooja_diya.jpg"),
        "sort_order": 120,
        "member_category_ids": ["Pooja"],
    },
]


_CATEGORY_TO_GROUP: Dict[str, Dict[str, Any]] = {
    raw_id.lower(): grp
    for grp in CUSTOMER_CATEGORY_GROUPS
    for raw_id in grp["member_category_ids"]
}


def get_customer_category_group(category_id: Optional[str]) -> Dict[str, Any]:
    raw_key = (category_id or "").strip().lower()
    if raw_key in _CATEGORY_TO_GROUP:
        return _CATEGORY_TO_GROUP[raw_key]
    return CUSTOMER_CATEGORY_GROUPS[0]


def serialize_customer_category_groups(categories: List[Category]) -> List[Dict[str, Any]]:
    active_by_id = {c.id: c for c in categories if getattr(c, "is_active", True)}
    groups_out: List[Dict[str, Any]] = []
    for grp in CUSTOMER_CATEGORY_GROUPS:
        member_ids: List[str] = []
        subcategories: List[str] = []
        for mid in grp["member_category_ids"]:
            cat = active_by_id.get(mid)
            if not cat:
                continue
            member_ids.append(mid)
            # For merged groups (especially Electronics & Electricals), expose child labels + granular subcategories cleanly
            for sub in parse_variants(cat.subcategories):
                if sub and sub not in subcategories:
                    subcategories.append(sub)
        if not member_ids:
            continue
        groups_out.append({
            "id": grp["id"],
            "name_en": grp["name_en"],
            "name_hi": grp["name_hi"],
            "icon_key": grp["icon_key"],
            "image_url": grp["image_url"],
            "sort_order": grp["sort_order"],
            "member_category_ids": member_ids,
            "subcategories": subcategories,
        })
    return groups_out


MASTER_CATALOG_SEED: List[Dict[str, Any]] = [
    # --- Fresh Vegetables ---
    {
        "id": "cat_onion",
        "name_en": "Pyaaz",
        "name_hi": "प्याज़",
        "category": "Vegetables",
        "subcategory": "Root Vegetables",
        "brand": "Farm Fresh",
        "variant": "1 kg",
        "permitted_variants": ["500 g", "1 kg", "2 kg", "5 kg"],
        "sku_barcode": "GB-VEG-001",
        "default_unit": "1 kg",
        "suggested_mrp": 40.0,
        "image_url": _cdn_img("cat_onion.jpg"),
        "tags": "onion,pyaz,sabzi,vegetables",
        "aliases": "pyaz,pyaaz,piyaz,kanda,onions,प्याज,प्याज़",
    },
    {
        "id": "cat_potato",
        "name_en": "Aloo",
        "name_hi": "आलू",
        "category": "Vegetables",
        "subcategory": "Root Vegetables",
        "brand": "Farm Fresh",
        "variant": "1 kg",
        "permitted_variants": ["1 kg", "2 kg", "5 kg"],
        "sku_barcode": "GB-VEG-002",
        "default_unit": "1 kg",
        "suggested_mrp": 30.0,
        "image_url": _cdn_img("cat_potato.jpg"),
        "tags": "potato,aloo,sabzi,vegetables",
        "aliases": "aloo,alu,aalu,potatoes,batata,आलू",
    },
    {
        "id": "cat_tomato",
        "name_en": "Tamatar",
        "name_hi": "टमाटर",
        "category": "Vegetables",
        "subcategory": "Daily Cooking",
        "brand": "Farm Fresh",
        "variant": "1 kg",
        "permitted_variants": ["500 g", "1 kg", "2 kg"],
        "sku_barcode": "GB-VEG-003",
        "default_unit": "1 kg",
        "suggested_mrp": 35.0,
        "image_url": _cdn_img("cat_tomato.jpg"),
        "tags": "tomato,tamatar,vegetables",
        "aliases": "tamatar,tamater,tomatoes,टमाटर",
    },
    {
        "id": "cat_green_chili",
        "name_en": "Hari Mirch & Dhania",
        "name_hi": "हरी मिर्च और धनिया",
        "category": "Vegetables",
        "subcategory": "Herbs & Chilies",
        "brand": "Farm Fresh",
        "variant": "250 g",
        "permitted_variants": ["100 g", "250 g", "500 g"],
        "sku_barcode": "GB-VEG-004",
        "default_unit": "250 g",
        "suggested_mrp": 20.0,
        "image_url": _cdn_img("cat_green_chili.jpg"),
        "tags": "chili,coriander,mirch,dhania,dhaniya",
        "aliases": "hari mirch,mirchi,dhania,dhaniya,hara dhania,hara dhaniya,green chilli,coriander,हरी मिर्च,धनिया",
    },
    {
        "id": "cat_ginger",
        "name_en": "Adrak",
        "name_hi": "अदरक",
        "category": "Vegetables",
        "subcategory": "Root Vegetables",
        "brand": "Farm Fresh",
        "variant": "250 g",
        "permitted_variants": ["100 g", "250 g", "500 g"],
        "sku_barcode": "GB-VEG-005",
        "default_unit": "250 g",
        "suggested_mrp": 45.0,
        "image_url": _cdn_img("cat_ginger.jpg"),
        "tags": "ginger,adrak,vegetables",
        "aliases": "adrak,aadhi,ginger root,अदरक",
    },
    {
        "id": "cat_cauliflower",
        "name_en": "Phool Gobhi",
        "name_hi": "फूल गोभी",
        "category": "Vegetables",
        "subcategory": "Daily Cooking",
        "brand": "Farm Fresh",
        "variant": "1 piece",
        "permitted_variants": ["1 piece", "500 g", "1 kg"],
        "sku_barcode": "GB-VEG-006",
        "default_unit": "1 piece",
        "suggested_mrp": 35.0,
        "image_url": _local_img("cat_cauliflower.jpg"),
        "tags": "cauliflower,gobi,gobhi,phool gobi,sabzi,vegetables",
        "aliases": "gobi,gobhi,phool gobi,phool gobhi,cauliflower,गोभी,फूल गोभी",
    },
    # --- Fresh Fruits ---
    {
        "id": "cat_banana",
        "name_en": "Kela",
        "name_hi": "केला",
        "category": "Fruits",
        "subcategory": "Everyday Fruits",
        "brand": "Farm Fresh",
        "variant": "1 dozen",
        "permitted_variants": ["6 pieces", "1 dozen"],
        "sku_barcode": "GB-FRT-001",
        "default_unit": "1 dozen",
        "suggested_mrp": 50.0,
        "image_url": _cdn_img("cat_banana.jpg"),
        "tags": "banana,kela,fruit,fruits",
        "aliases": "kela,keela,bananas,केला",
    },
    {
        "id": "cat_apple",
        "name_en": "Seb",
        "name_hi": "सेब",
        "category": "Fruits",
        "subcategory": "Seasonal Fruits",
        "brand": "Himachal Fresh",
        "variant": "1 kg",
        "permitted_variants": ["500 g", "1 kg", "2 kg"],
        "sku_barcode": "GB-FRT-002",
        "default_unit": "1 kg",
        "suggested_mrp": 140.0,
        "image_url": _cdn_img("cat_apple.jpg"),
        "tags": "apple,seb,fruit,fruits",
        "aliases": "seb,sev,apples,red apple,सेब",
    },
    # --- Dairy & Milk ---
    {
        "id": "cat_milk",
        "name_en": "Gaay Ka Doodh",
        "name_hi": "गाय का दूध",
        "category": "Dairy",
        "subcategory": "Fresh Milk",
        "brand": "Local Dairy",
        "variant": "1 L",
        "permitted_variants": ["500 ml", "1 L", "2 L"],
        "sku_barcode": "GB-DRY-001",
        "default_unit": "1 L",
        "suggested_mrp": 60.0,
        "image_url": _cdn_img("cat_milk.jpg"),
        "tags": "milk,doodh,dairy",
        "aliases": "doodh,dudh,gaay ka doodh,cow milk,दूध",
    },
    {
        "id": "cat_amul_milk",
        "name_en": "Amul Taaza Doodh",
        "name_hi": "अमूल ताज़ा दूध",
        "category": "Dairy",
        "subcategory": "Fresh Milk",
        "brand": "Amul",
        "variant": "500 ml",
        "permitted_variants": ["500 ml", "1 L"],
        "sku_barcode": "8901262150112",
        "default_unit": "500 ml",
        "suggested_mrp": 33.0,
        "image_url": _cdn_img("cat_amul_milk.jpg"),
        "tags": "amul,milk,pouch,doodh,dairy",
        "aliases": "amul milk,amul taaza,milk packet,doodh packet,sudha,अमूल दूध",
    },
    {
        "id": "cat_paneer",
        "name_en": "Malai Paneer",
        "name_hi": "मलाई पनीर",
        "category": "Dairy",
        "subcategory": "Curd & Paneer",
        "brand": "Fresh Dairy",
        "variant": "200 g",
        "permitted_variants": ["200 g", "500 g", "1 kg"],
        "sku_barcode": "GB-DRY-003",
        "default_unit": "200 g",
        "suggested_mrp": 85.0,
        "image_url": _cdn_img("cat_paneer.jpg"),
        "tags": "paneer,cottage cheese,dairy",
        "aliases": "paneer,panir,cottage cheese,पनीर",
    },
    {
        "id": "cat_curd",
        "name_en": "Dahi",
        "name_hi": "दही",
        "category": "Dairy",
        "subcategory": "Curd & Paneer",
        "brand": "Sudha / Amul",
        "variant": "400 g",
        "permitted_variants": ["200 g", "400 g", "1 kg"],
        "sku_barcode": "GB-DRY-004",
        "default_unit": "400 g",
        "suggested_mrp": 40.0,
        "image_url": _cdn_img("cat_curd.jpg"),
        "tags": "curd,dahi,yogurt,dairy",
        "aliases": "dahi,curd,yogurt,दही",
    },
    # --- Grocery & Ration ---
    {
        "id": "cat_atta",
        "name_en": "Chakki Atta",
        "name_hi": "चक्की आटा",
        "category": "Grocery",
        "subcategory": "Atta & Flours",
        "brand": "Chakki / Aashirvaad",
        "variant": "5 kg",
        "permitted_variants": ["1 kg", "5 kg", "10 kg"],
        "sku_barcode": "8901725121104",
        "default_unit": "1 kg",
        "suggested_mrp": 45.0,
        "image_url": _cdn_img("cat_atta.jpg"),
        "tags": "atta,wheat,flour,ration,grocery",
        "aliases": "atta,aata,gehu aata,wheat flour,whole wheat flour,chakki fresh wheat atta,aashirvaad,आटा",
    },
    {
        "id": "cat_rice",
        "name_en": "Sonam & Basmati Rice",
        "name_hi": "सोनम व बासमती चावल",
        "category": "Grocery",
        "subcategory": "Rice & Pulses",
        "brand": "India Gate / Local",
        "variant": "1 kg",
        "permitted_variants": ["1 kg", "5 kg", "10 kg", "25 kg"],
        "sku_barcode": "8906009560110",
        "default_unit": "1 kg",
        "suggested_mrp": 65.0,
        "image_url": _cdn_img("cat_rice.jpg"),
        "tags": "rice,basmati,sonam,chawal,ration",
        "aliases": "chawal,chaawal,sonam chawal,basmati rice,चावल",
    },
    {
        "id": "cat_mustard_oil",
        "name_en": "Kachhi Ghani Mustard Oil",
        "name_hi": "कच्ची घानी सरसों तेल",
        "category": "Grocery",
        "subcategory": "Edible Oils",
        "brand": "Fortune / Dhara",
        "variant": "1 L Bottle",
        "permitted_variants": ["500 ml", "1 L Bottle", "2 L Jar", "5 L Tin"],
        "sku_barcode": "8901361001120",
        "default_unit": "1 L",
        "suggested_mrp": 155.0,
        "image_url": _cdn_img("cat_mustard_oil.jpg"),
        "tags": "mustard oil,sarson tel,oil,cooking",
        "aliases": "sarson tel,mustard oil,tel,kadwa tel,fortune oil,सरसों तेल,तेल",
    },
    {
        "id": "cat_toor_dal",
        "name_en": "Toor / Arhar Dal",
        "name_hi": "अरहर (तुअर) दाल",
        "category": "Grocery",
        "subcategory": "Rice & Pulses",
        "brand": "Desi Farm",
        "variant": "1 kg",
        "permitted_variants": ["500 g", "1 kg", "2 kg"],
        "sku_barcode": "8901719101012",
        "default_unit": "1 kg",
        "suggested_mrp": 145.0,
        "image_url": _cdn_img("cat_toor_dal.jpg"),
        "tags": "toor dal,arhar dal,pulses,dal",
        "aliases": "arhar dal,toor dal,dal,daal,rahar dal,अरहर दाल,तुअर दाल",
    },
    {
        "id": "cat_moong_dal",
        "name_en": "Yellow Moong Dal",
        "name_hi": "पीली मूंग दाल",
        "category": "Grocery",
        "subcategory": "Rice & Pulses",
        "brand": "Desi Farm",
        "variant": "1 kg",
        "permitted_variants": ["500 g", "1 kg"],
        "sku_barcode": "GB-GRO-005",
        "default_unit": "1 kg",
        "suggested_mrp": 130.0,
        "image_url": _cdn_img("cat_moong_dal.jpg"),
        "tags": "moong dal,dal,pulses",
        "aliases": "moong dal,mung dal,pili dal,मूंग दाल",
    },
    {
        "id": "cat_salt",
        "name_en": "Tata Namak",
        "name_hi": "टाटा नमक",
        "category": "Grocery",
        "subcategory": "Salt, Sugar & Tea",
        "brand": "Tata Salt",
        "variant": "1 kg",
        "permitted_variants": ["1 kg", "2 kg"],
        "sku_barcode": "8904043901015",
        "default_unit": "1 kg",
        "suggested_mrp": 28.0,
        "image_url": _cdn_img("cat_salt.jpg"),
        "tags": "salt,namak,tata salt,grocery",
        "aliases": "namak,tata salt,iodized salt,नमक,टाटा नमक",
    },
    {
        "id": "cat_sugar",
        "name_en": "Cheeni",
        "name_hi": "चीनी",
        "category": "Grocery",
        "subcategory": "Salt, Sugar & Tea",
        "brand": "Refined Mill",
        "variant": "1 kg",
        "permitted_variants": ["500 g", "1 kg", "2 kg", "5 kg"],
        "sku_barcode": "GB-GRO-007",
        "default_unit": "1 kg",
        "suggested_mrp": 46.0,
        "image_url": _cdn_img("cat_sugar.jpg"),
        "tags": "sugar,cheeni,chini,shakkar",
        "aliases": "cheeni,chini,shakkar,sugar,चीनी,शक्कर",
    },
    {
        "id": "cat_tea",
        "name_en": "Tata Tea Gold",
        "name_hi": "टाटा टी गोल्ड चायपत्ती",
        "category": "Grocery",
        "subcategory": "Salt, Sugar & Tea",
        "brand": "Tata Tea",
        "variant": "250 g",
        "permitted_variants": ["100 g", "250 g", "500 g"],
        "sku_barcode": "8901052002104",
        "default_unit": "250 g",
        "suggested_mrp": 145.0,
        "image_url": _cdn_img("cat_tea.jpg"),
        "tags": "tea,chai,chaipatti,tata tea",
        "aliases": "chai,chaipatti,chai patti,tea leaves,चायपत्ती,चाय",
    },
    {
        "id": "cat_turmeric",
        "name_en": "Haldi Powder",
        "name_hi": "हल्दी पाउडर",
        "category": "Grocery",
        "subcategory": "Spices & Masala",
        "brand": "MDH / Catch",
        "variant": "200 g",
        "permitted_variants": ["100 g", "200 g", "500 g"],
        "sku_barcode": "8901277001055",
        "default_unit": "200 g",
        "suggested_mrp": 55.0,
        "image_url": _cdn_img("cat_turmeric.jpg"),
        "tags": "haldi,turmeric,masala,spices",
        "aliases": "haldi,turmeric powder,masala,हल्दी",
    },
    {
        "id": "cat_cumin",
        "name_en": "Jeera",
        "name_hi": "जीरा",
        "category": "Grocery",
        "subcategory": "Spices & Masala",
        "brand": "Catch / Desi",
        "variant": "100 g",
        "permitted_variants": ["100 g", "200 g", "500 g"],
        "sku_barcode": "GB-GRO-010",
        "default_unit": "100 g",
        "suggested_mrp": 65.0,
        "image_url": _cdn_img("cat_cumin.jpg"),
        "tags": "jeera,cumin,spices,masala",
        "aliases": "jeera,jira,zeera,cumin seeds,जीरा",
    },
    {
        "id": "cat_chilli_powder",
        "name_en": "Lal Mirch Powder",
        "name_hi": "लाल मिर्च पाउडर",
        "category": "Grocery",
        "subcategory": "Spices & Masala",
        "brand": "MDH / Catch",
        "variant": "200 g",
        "permitted_variants": ["50 g", "100 g", "200 g", "500 g"],
        "sku_barcode": "8901277002014",
        "default_unit": "200 g",
        "suggested_mrp": 75.0,
        "image_url": _local_img("cat_chilli_powder.jpg"),
        "tags": "chilli,mirch,lal mirch,spices,masala",
        "aliases": "lal mirch,lal mirchi,mirchi powder,red chili,red chilli powder,लाल मिर्च,मिर्च पाउडर",
    },
    {
        "id": "cat_coriander_powder",
        "name_en": "Dhania Powder",
        "name_hi": "धनिया पाउडर",
        "category": "Grocery",
        "subcategory": "Spices & Masala",
        "brand": "MDH / Catch",
        "variant": "200 g",
        "permitted_variants": ["100 g", "200 g", "500 g"],
        "sku_barcode": "8901277003011",
        "default_unit": "200 g",
        "suggested_mrp": 60.0,
        "image_url": _local_img("cat_coriander_powder.jpg"),
        "tags": "coriander,dhania,dhaniya,masala,spices",
        "aliases": "dhania powder,dhaniya powder,dhania,dhaniya,pisa dhaniya,coriander powder,धनिया पाउडर",
    },
    {
        "id": "cat_garam_masala",
        "name_en": "Garam Masala Powder",
        "name_hi": "गरम मसाला पाउडर",
        "category": "Grocery",
        "subcategory": "Spices & Masala",
        "brand": "MDH / Everest",
        "variant": "100 g",
        "permitted_variants": ["50 g", "100 g", "200 g"],
        "sku_barcode": "8901786101018",
        "default_unit": "100 g",
        "suggested_mrp": 88.0,
        "image_url": _local_img("cat_garam_masala.jpg"),
        "tags": "garam masala,masala,spices",
        "aliases": "garam masala,sabzi masala,masala powder,गरम मसाला",
    },
    {
        "id": "cat_besan",
        "name_en": "Chana Besan",
        "name_hi": "चना बेसन",
        "category": "Grocery",
        "subcategory": "Atta & Flours",
        "brand": "Fortune / Rajdhani",
        "variant": "500 g",
        "permitted_variants": ["500 g", "1 kg"],
        "sku_barcode": "8901317004015",
        "default_unit": "500 g",
        "suggested_mrp": 65.0,
        "image_url": _local_img("cat_besan.jpg"),
        "tags": "besan,gram flour,chana,atta",
        "aliases": "besan,chana besan,gram flour,pakora flour,बेसन",
    },
    {
        "id": "cat_poha",
        "name_en": "Poha",
        "name_hi": "पोहा",
        "category": "Grocery",
        "subcategory": "Rice & Pulses",
        "brand": "Desi Grain",
        "variant": "500 g",
        "permitted_variants": ["500 g", "1 kg", "2 kg"],
        "sku_barcode": "GB-GRO-015",
        "default_unit": "500 g",
        "suggested_mrp": 42.0,
        "image_url": _local_img("cat_poha.jpg"),
        "tags": "poha,chura,choora,rice,breakfast",
        "aliases": "poha,chura,choora,chiwda,flattened rice,पोहा,चूड़ा",
    },
    {
        "id": "cat_ghee",
        "name_en": "Desi Cow Ghee",
        "name_hi": "देसी गाय का घी",
        "category": "Dairy",
        "subcategory": "Curd & Paneer",
        "brand": "Amul / Sudha",
        "variant": "500 ml",
        "permitted_variants": ["200 ml", "500 ml", "1 L"],
        "sku_barcode": "8901262010010",
        "default_unit": "500 ml",
        "suggested_mrp": 330.0,
        "image_url": _local_img("cat_ghee.jpg"),
        "tags": "ghee,desi ghee,cow ghee,dairy",
        "aliases": "ghee,desi ghee,cow ghee,gaay ka ghee,shuddh ghee,घी,देसी घी",
    },
    # --- Food & Snacks ---
    {
        "id": "cat_biscuits",
        "name_en": "Parle-G Glucose Biscuits",
        "name_hi": "पारले-जी ग्लूकोज़ बिस्कुट",
        "category": "Snacks",
        "subcategory": "Biscuits",
        "brand": "Parle",
        "variant": "250 g",
        "permitted_variants": ["₹5 Pack", "₹10 Pack", "70 g", "130 g", "250 g"],
        "sku_barcode": "8901719110014",
        "default_unit": "1 pack (250g)",
        "suggested_mrp": 25.0,
        "image_url": _local_img("cat_biscuits.jpg"),
        "tags": "biscuit,parle,snacks",
        "aliases": "parle g,biscuit,biskut,glucose biscuit,बिस्कुट",
    },
    {
        "id": "cat_noodles",
        "name_en": "Maggi 2-Minute Masala Noodles",
        "name_hi": "मैगी मसाला नूडल्स",
        "category": "Snacks",
        "subcategory": "Instant Noodles",
        "brand": "Maggi",
        "variant": "70 g",
        "permitted_variants": ["70 g (1 pack)", "280 g (4 pack)"],
        "sku_barcode": "8901058000290",
        "default_unit": "1 pack (70g)",
        "suggested_mrp": 15.0,
        "image_url": _cdn_img("cat_noodles.jpg"),
        "tags": "maggi,noodles,snacks",
        "aliases": "maggi,maggie,noodles,pasta,मैगी",
    },
    {
        "id": "cat_namkeen",
        "name_en": "Haldiram Aloo Bhujia Namkeen",
        "name_hi": "हल्दीराम आलू भुजिया नमकीन",
        "category": "Snacks",
        "subcategory": "Namkeen & Chips",
        "brand": "Haldiram's",
        "variant": "200 g",
        "permitted_variants": ["55 g", "200 g", "400 g"],
        "sku_barcode": "8904063211040",
        "default_unit": "200 g",
        "suggested_mrp": 55.0,
        "image_url": _cdn_img("cat_namkeen.jpg"),
        "tags": "bhujia,namkeen,haldiram,snacks",
        "aliases": "bhujia,namkeen,aloo bhujia,haldiram,sev,भुजिया,नमकीन",
    },
    # --- Puja & Religious Items ---
    {
        "id": "cat_pooja_agarbatti",
        "name_en": "Chandan Agarbatti",
        "name_hi": "चंदन अगरबत्ती",
        "category": "Pooja",
        "subcategory": "Incense & Dhoop",
        "brand": "Mangaldeep / Cycle",
        "variant": "1 pack (100 sticks)",
        "permitted_variants": ["1 pack (50 sticks)", "1 pack (100 sticks)"],
        "sku_barcode": "8901725110019",
        "default_unit": "1 pack",
        "suggested_mrp": 25.0,
        "image_url": _cdn_img("cat_pooja_agarbatti.jpg"),
        "tags": "agarbatti,incense,pooja,puja",
        "aliases": "agarbatti,dhoop,incense,puja,pooja,chandan,अगरबत्ती,पूजा",
    },
    {
        "id": "cat_pooja_diya",
        "name_en": "Clay Diya Set",
        "name_hi": "मिट्टी के दीपक सेट",
        "category": "Pooja",
        "subcategory": "Diya & Lamps",
        "brand": "Mitti Craft",
        "variant": "Pack of 12",
        "permitted_variants": ["Pack of 6", "Pack of 12", "Pack of 24"],
        "sku_barcode": "GB-PJA-002",
        "default_unit": "Pack of 12",
        "suggested_mrp": 40.0,
        "image_url": _cdn_img("cat_pooja_diya.jpg"),
        "tags": "diya,deepak,lamp,pooja,puja",
        "aliases": "diya,deepak,mitti diya,clay lamp,terracotta diya,puja,pooja,दीपक,दिया",
    },
    # --- Electronics & Electrical ---
    {
        "id": "cat_led_bulb",
        "name_en": "Philips 9W LED Bulb",
        "name_hi": "फिलिप्स 9W एलईडी बल्ब",
        "category": "Electrical",
        "subcategory": "LED Bulbs & Lighting",
        "brand": "Philips",
        "variant": "9W (B22 Cool Daylight)",
        "permitted_variants": ["7W (1 pc)", "9W (1 pc)", "12W (1 pc)", "9W Pack of 2"],
        "sku_barcode": "8718696488324",
        "default_unit": "1 piece",
        "suggested_mrp": 99.0,
        "image_url": _cdn_img("cat_led_bulb.jpg"),
        "tags": "led,bulb,philips,light,electrical",
        "aliases": "led bulb,bulb,light,9w bulb,12w bulb,philips,बल्ब,एलईडी",
    },
    {
        "id": "cat_extension_board",
        "name_en": "4-Socket Extension Board",
        "name_hi": "4-सॉकेट एक्सटेंशन बोर्ड",
        "category": "Electrical",
        "subcategory": "Extension Boards",
        "brand": "Anchor",
        "variant": "4 Socket 2m",
        "permitted_variants": ["4 Socket 2m", "4 Socket 5m"],
        "sku_barcode": "8901701204115",
        "default_unit": "1 piece",
        "suggested_mrp": 299.0,
        "image_url": _cdn_img("cat_extension_board.jpg"),
        "tags": "extension,board,plug,socket,electrical",
        "aliases": "extension board,power strip,plug board,switch board,एक्सटेंशन बोर्ड",
    },
    # --- Mobile Accessories ---
    {
        "id": "cat_usb_cable",
        "name_en": "USB Type-C Cable",
        "name_hi": "टाइप-सी चार्जिंग केबल",
        "category": "MobileAccessories",
        "subcategory": "Charging Cables",
        "brand": "boAt / Portronics",
        "variant": "Type-C 1m",
        "permitted_variants": ["Type-C 1m", "Micro-USB 1m"],
        "sku_barcode": "8904130851120",
        "default_unit": "1 piece",
        "suggested_mrp": 199.0,
        "image_url": _cdn_img("cat_usb_cable.jpg"),
        "tags": "usb,cable,type c,mobile,charger",
        "aliases": "usb cable,type c cable,data cable,charging wire,केबल",
    },
    {
        "id": "cat_wall_adapter",
        "name_en": "20W Fast USB Charger",
        "name_hi": "20W फास्ट मोबाइल चार्जर",
        "category": "MobileAccessories",
        "subcategory": "Adapters & Chargers",
        "brand": "Portronics",
        "variant": "20W Fast Adapter",
        "permitted_variants": ["12W Adapter", "20W Fast Adapter"],
        "sku_barcode": "8904336811220",
        "default_unit": "1 piece",
        "suggested_mrp": 399.0,
        "image_url": _cdn_img("cat_wall_adapter.jpg"),
        "tags": "charger,adapter,mobile,fast",
        "aliases": "mobile charger,wall charger,adapter,fast charger,चार्जर",
    },
    {
        "id": "cat_earphones",
        "name_en": "Wired Earphones with Mic",
        "name_hi": "माइक वाला वायर्ड ईयरफोन",
        "category": "MobileAccessories",
        "subcategory": "Earphones & Power Banks",
        "brand": "boAt",
        "variant": "3.5mm Jack",
        "permitted_variants": ["3.5mm Jack", "Type-C Audio"],
        "sku_barcode": "8904130890112",
        "default_unit": "1 piece",
        "suggested_mrp": 299.0,
        "image_url": _cdn_img("cat_earphones.jpg"),
        "tags": "earphone,headphones,mobile,audio",
        "aliases": "earphone,earphones,earbuds,wireless earbuds,wireless audio peripheral,headphone,lead,handsfree,ईयरफोन",
    },
    # --- Personal Care ---
    {
        "id": "cat_colgate",
        "name_en": "Colgate Strong Teeth Toothpaste",
        "name_hi": "कोलगेट स्ट्रॉन्ग टीथ टूथपेस्ट",
        "category": "PersonalCare",
        "subcategory": "Oral Care",
        "brand": "Colgate",
        "variant": "100 g",
        "permitted_variants": ["50 g", "100 g", "200 g"],
        "sku_barcode": "8901314010012",
        "default_unit": "100 g",
        "suggested_mrp": 58.0,
        "image_url": _cdn_img("cat_colgate.jpg"),
        "tags": "colgate,toothpaste,oral care,personal care",
        "aliases": "colgate,toothpaste,paste,manjan,dental cream,कोलगेट,टूथपेस्ट",
    },
    {
        "id": "cat_bath_soap",
        "name_en": "Bath Soap Bar",
        "name_hi": "नहाने का साबुन",
        "category": "PersonalCare",
        "subcategory": "Bath & Soap",
        "brand": "Dettol / Herbal",
        "variant": "75 g",
        "permitted_variants": ["75 g", "125 g", "Pack of 4"],
        "sku_barcode": "8901396321019",
        "default_unit": "75 g",
        "suggested_mrp": 36.0,
        "image_url": _cdn_img("cat_bath_soap.jpg"),
        "tags": "soap,sabun,dettol,bath",
        "aliases": "sabun,soap,dettol,lifebuoy,bath soap,साबुन",
    },
    {
        "id": "cat_hair_oil",
        "name_en": "Parachute Pure Coconut Hair Oil",
        "name_hi": "पैराशूट शुद्ध नारियल तेल",
        "category": "PersonalCare",
        "subcategory": "Hair Care",
        "brand": "Parachute",
        "variant": "100 ml",
        "permitted_variants": ["100 ml", "200 ml", "500 ml"],
        "sku_barcode": "8901088000512",
        "default_unit": "100 ml",
        "suggested_mrp": 48.0,
        "image_url": _cdn_img("cat_hair_oil.jpg"),
        "tags": "hair oil,parachute,coconut oil",
        "aliases": "parachute,nariyal tel,coconut oil,hair oil,नारियल तेल",
    },
    # --- Cleaning Products ---
    {
        "id": "cat_detergent",
        "name_en": "Surf Excel Easy Wash Detergent Powder",
        "name_hi": "सर्फ एक्सेल डिटर्जेंट पाउडर",
        "category": "Cleaning",
        "subcategory": "Laundry Detergents",
        "brand": "Surf Excel",
        "variant": "500 g",
        "permitted_variants": ["250 g", "500 g", "1 kg"],
        "sku_barcode": "8901030690012",
        "default_unit": "500 g",
        "suggested_mrp": 68.0,
        "image_url": _cdn_img("cat_detergent.jpg"),
        "tags": "surf,detergent,washing powder,cleaning",
        "aliases": "surf,surf excel,detergent,ghadi,washing powder,kapda dhone,सर्फ,डिटर्जेंट",
    },
    # --- Household Essentials ---
    {
        "id": "cat_broom",
        "name_en": "Phool Jhadu",
        "name_hi": "फूल झाड़ू",
        "category": "Household",
        "subcategory": "Home Utility",
        "brand": "Gala",
        "variant": "1 piece",
        "permitted_variants": ["1 piece"],
        "sku_barcode": "8901864112012",
        "default_unit": "1 piece",
        "suggested_mrp": 120.0,
        "image_url": _cdn_img("cat_broom.jpg"),
        "tags": "broom,jhadu,cleaning,household",
        "aliases": "jhadu,jhaadu,broom,phool jhadu,cleaning,झाड़ू",
    },
    # --- Home & Kitchen ---
    {
        "id": "cat_dishwash",
        "name_en": "Vim Lemon Dishwash Liquid Gel",
        "name_hi": "विम नींबू बर्तन धोने का लिक्विड जेल",
        "category": "Kitchen",
        "subcategory": "Dishwash & Kitchen Care",
        "brand": "Vim",
        "variant": "250 ml",
        "permitted_variants": ["250 ml", "500 ml"],
        "sku_barcode": "8901030712012",
        "default_unit": "250 ml",
        "suggested_mrp": 60.0,
        "image_url": _cdn_img("cat_dishwash.jpg"),
        "tags": "vim,dishwash,kitchen,bartan,cleaning",
        "aliases": "vim,dishwash,bartan gel,bartan sabun,विम,बर्तन जेल",
    },
    # --- Stationery & School Supplies ---
    {
        "id": "cat_notebook",
        "name_en": "Classmate Ruled School Notebook",
        "name_hi": "क्लासमेट स्कूली कॉपी (120 पेज)",
        "category": "Stationery",
        "subcategory": "Notebooks & Registers",
        "brand": "Classmate",
        "variant": "120 Pages",
        "permitted_variants": ["120 Pages", "180 Pages", "240 Pages"],
        "sku_barcode": "8902519001122",
        "default_unit": "1 piece",
        "suggested_mrp": 45.0,
        "image_url": _local_img("cat_notebook.jpg"),
        "tags": "notebook,copy,stationery,school",
        "aliases": "copy,kopi,notebook,register,classmate,book,कॉपी,किताब",
    },
    # --- Food & Restaurants ---
    {
        "id": "cat_food",
        "name_en": "Desi Veg Deluxe Thali",
        "name_hi": "देशी शाकाहारी थाली",
        "category": "Food",
        "subcategory": "Thali & Meals",
        "brand": "Local Kitchen",
        "variant": "Full Thali",
        "permitted_variants": ["Half Plate", "Full Thali"],
        "sku_barcode": "GB-FOOD-001",
        "default_unit": "1 plate",
        "suggested_mrp": 140.0,
        "image_url": _local_img("cat_food.jpg"),
        "tags": "thali,food,khana,meal,roti,dal,sabzi,veg",
        "aliases": "thali,khana,bhojan,lunch,dinner,meal,थाली,खाना",
    },
    {
        "id": "cat_biryani",
        "name_en": "Hyderabadi Veg Dum Biryani",
        "name_hi": "हैदराबादी वेज दम बिरयानी",
        "category": "Food",
        "subcategory": "Biryani & Rice",
        "brand": "Local Kitchen",
        "variant": "Full (650g)",
        "permitted_variants": ["Half (350g)", "Full (650g)"],
        "sku_barcode": "GB-FOOD-002",
        "default_unit": "1 plate",
        "suggested_mrp": 150.0,
        "image_url": _local_img("cat_biryani.jpg"),
        "tags": "biryani,rice,pulao,food,veg",
        "aliases": "biryani,biriyani,pulao,dum biryani,बिरयानी",
    },
    {
        "id": "cat_samosa_snacks",
        "name_en": "Hot Crispy Samosa (2 Pcs)",
        "name_hi": "गरमा-गरम समोसा (2 पीस)",
        "category": "Food",
        "subcategory": "Breakfast & Chai",
        "brand": "Local Kitchen",
        "variant": "2 Pieces",
        "permitted_variants": ["2 Pieces", "4 Pieces", "6 Pieces"],
        "sku_barcode": "GB-FOOD-003",
        "default_unit": "1 plate",
        "suggested_mrp": 30.0,
        "image_url": _local_img("cat_samosa_snacks.jpg"),
        "tags": "samosa,nashta,chaat,snacks,food",
        "aliases": "samosa,samoosa,nashta,chai samosa,समोसा,नाश्ता",
    },
    # --- Fashion ---
    {
        "id": "cat_kurta_white",
        "name_en": "Men's Cotton Kurta",
        "name_hi": "पुरुष कॉटन कुर्ता",
        "category": "Fashion",
        "subcategory": "Men's Jeans & Kurtas",
        "brand": "Gramin Vastra",
        "variant": "M / White",
        "permitted_variants": ["S / White", "M / White", "L / Royal Blue", "XL / Royal Blue"],
        "sku_barcode": "GB-FASH-001",
        "default_unit": "1 piece",
        "suggested_mrp": 699.0,
        "image_url": _local_img("cat_kurta_white.jpg"),
        "tags": "kurta,cotton,fashion,shirt,clothes,kapda",
        "aliases": "kurta,pajama,kapda,kapde,vastra,upperwear,कुर्ता,कपड़ा",
    },
    {
        "id": "cat_saree_red",
        "name_en": "Festive Red Saree",
        "name_hi": "लाल त्योहारी साड़ी",
        "category": "Fashion",
        "subcategory": "Women's Sarees & Kurtis",
        "brand": "Gramin Vastra",
        "variant": "5.5m + Blouse",
        "permitted_variants": ["Standard (5.5m + Blouse)"],
        "sku_barcode": "GB-FASH-002",
        "default_unit": "1 piece",
        "suggested_mrp": 1199.0,
        "image_url": _local_img("cat_saree_red.jpg"),
        "tags": "saree,sari,women,fashion,festive",
        "aliases": "saree,sari,sadi,साड़ी",
    },
    # --- Footwear ---
    {
        "id": "cat_running_shoes_black",
        "name_en": "Sports Running Shoes",
        "name_hi": "स्पोर्ट्स रनिंग जूता",
        "category": "Footwear",
        "subcategory": "Sports & Slippers",
        "brand": "Campus Fit",
        "variant": "UK 8 / Black",
        "permitted_variants": ["UK 7 / Black", "UK 8 / Black", "UK 9 / Black", "UK 10 / Black"],
        "sku_barcode": "GB-FOOT-001",
        "default_unit": "1 pair",
        "suggested_mrp": 899.0,
        "image_url": _local_img("cat_running_shoes_black.jpg"),
        "tags": "shoes,running,sports,footwear,joota",
        "aliases": "shoes,shoe,sneaker,joota,juta,जूता",
    },
    {
        "id": "cat_leather_sandal_brown",
        "name_en": "Men's Brown Sandals",
        "name_hi": "भूरे चमड़े के सैंडल",
        "category": "Footwear",
        "subcategory": "Men's Shoes & Sandals",
        "brand": "Bata Comfort",
        "variant": "UK 8 / Brown",
        "permitted_variants": ["UK 7 / Brown", "UK 8 / Brown", "UK 9 / Brown"],
        "sku_barcode": "GB-FOOT-002",
        "default_unit": "1 pair",
        "suggested_mrp": 649.0,
        "image_url": _local_img("cat_leather_sandal_brown.jpg"),
        "tags": "sandal,chappal,slipper,footwear,leather",
        "aliases": "sandal,chappal,slipper,सैंडल,चप्पल",
    },
    # --- Mobiles ---
    {
        "id": "cat_smartphone_black",
        "name_en": "Android 5G Phone (128GB)",
        "name_hi": "5G एंड्रॉइड फ़ोन (128GB)",
        "category": "Mobiles",
        "subcategory": "5G Smartphones",
        "brand": "SmartPhone 5G",
        "variant": "6GB / 128GB",
        "permitted_variants": ["4GB / 128GB", "6GB / 128GB", "8GB / 256GB"],
        "sku_barcode": "GB-MOB-001",
        "default_unit": "1 unit",
        "suggested_mrp": 11999.0,
        "image_url": _local_img("cat_smartphone_black.jpg"),
        "tags": "mobile,smartphone,phone,5g,android",
        "aliases": "mobile,phone,smartphone,5g,मोबाइल,फ़ोन",
    },
    # --- Laptops ---
    {
        "id": "cat_laptop",
        "name_en": "Student Laptop (15.6\" FHD)",
        "name_hi": "स्टूडेंट लैपटॉप (15.6 इंच)",
        "category": "Laptops",
        "subcategory": "Student Laptops",
        "brand": "ProBook",
        "variant": "8GB / 512GB SSD",
        "permitted_variants": ["8GB / 512GB SSD", "16GB / 512GB SSD"],
        "sku_barcode": "GB-LAP-001",
        "default_unit": "1 unit",
        "suggested_mrp": 34999.0,
        "image_url": _local_img("cat_laptop.jpg"),
        "tags": "laptop,computer,notebook,ssd,ram",
        "aliases": "laptop,computer,pc,लैपटॉप,कंप्यूटर",
    },
    # --- Electronics ---
    {
        "id": "cat_electronics",
        "name_en": "Bluetooth Sound Speaker & LED TV Kit",
        "name_hi": "ब्लूटूथ साउंड स्पीकर और टीवी सेट",
        "category": "Electronics",
        "subcategory": "Smart TVs & Audio",
        "brand": "Boat / SoundMax",
        "variant": "1 unit",
        "permitted_variants": ["1 unit"],
        "sku_barcode": "GB-ELEC-001",
        "default_unit": "1 unit",
        "suggested_mrp": 2499.0,
        "image_url": _local_img("cat_electronics.jpg"),
        "tags": "speaker,bluetooth,tv,electronics,audio",
        "aliases": "speaker,tv,soundbox,electronics,स्पीकर,टीवी",
    },
    # --- Home Appliances ---
    {
        "id": "cat_ceiling_fan",
        "name_en": "High-Speed Ceiling Fan",
        "name_hi": "तेज़ हवा सीलिंग पंखा",
        "category": "HomeAppliances",
        "subcategory": "Fans & Coolers",
        "brand": "Havells / Usha",
        "variant": "1200mm White",
        "permitted_variants": ["1200mm White", "1200mm Brown"],
        "sku_barcode": "GB-APPL-001",
        "default_unit": "1 unit",
        "suggested_mrp": 1999.0,
        "image_url": _local_img("cat_ceiling_fan.jpg"),
        "tags": "fan,pankha,ceiling fan,appliance,cooling",
        "aliases": "fan,pankha,ceiling fan,पंखा",
    },
    {
        "id": "cat_home_appliances",
        "name_en": "500W Mixer Grinder (3 Jars)",
        "name_hi": "500W मिक्सर ग्राइंडर (3 जार)",
        "category": "HomeAppliances",
        "subcategory": "Mixers & Kitchen Appliances",
        "brand": "Bajaj Classic",
        "variant": "500W (3 Jars)",
        "permitted_variants": ["500W (3 Jars)", "750W (3 Jars)"],
        "sku_barcode": "GB-APPL-002",
        "default_unit": "1 unit",
        "suggested_mrp": 2799.0,
        "image_url": _local_img("cat_home_appliances.jpg"),
        "tags": "mixer,grinder,juicer,appliance,kitchen",
        "aliases": "mixer,mixi,grinder,mixer grinder,मिक्सर,मिक्सी",
    },
]


HINGLISH_SYNONYM_GROUPS: List[Tuple[str, ...]] = [
    ("onion", "pyaz", "pyaaz", "piyaz", "kanda", "प्याज", "प्याज़"),
    ("potato", "potatoes", "aloo", "alu", "aalu", "आलू"),
    ("tomato", "tomatoes", "tamatar", "टमाटर"),
    ("cauliflower", "gobi", "gobhi", "phoolgobi", "phool gobhi", "gobhee", "फूल गोभी", "गोभी"),
    ("chilli", "chili", "mirch", "mirchi", "lal mirch", "हरी मिर्च", "लाल मिर्च", "मिर्च"),
    ("coriander", "dhania", "dhaniya", "hara dhania", "hara dhaniya", "धनिया", "हरा धनिया"),
    ("ginger", "adrak", "अदरक"),
    ("garlic", "lahsun", "lasun", "लहसुन"),
    ("okra", "lady finger", "ladyfinger", "bhindi", "भिंडी"),
    ("pomegranate", "anaar", "anar", "अनार"),
    ("carrot", "gajar", "गाजर"),
    ("cabbage", "patta gobhi", "pattagobhi", "पत्ता गोभी"),
    ("mint", "pudina", "पुदीना"),
    ("papaya", "papita", "पपीता"),
    ("orange", "santra", "संतरा"),
    ("guava", "amrood", "amrud", "अमरूद"),
    ("grapes", "angoor", "angur", "अंगूर"),
    ("banana", "kela", "keela", "केला"),
    ("apple", "apples", "seb", "sev", "सेब"),
    ("milk", "doodh", "dudh", "amul", "sudha", "दूध"),
    ("butter", "makkhan", "मक्खन"),
    ("paneer", "panir", "पनीर"),
    ("curd", "dahi", "yogurt", "दही"),
    ("ghee", "desighee", "घी", "देसी घी"),
    ("atta", "aata", "chakki atta", "whole wheat flour", "wheat", "flour", "gehu", "aashirvaad", "आटा", "गेहूं"),
    ("sooji", "suji", "rava", "semolina", "सूजी"),
    ("maida", "refined flour", "मैदा"),
    ("besan", "gram flour", "chana flour", "बेसन"),
    ("poha", "chura", "choora", "chiwda", "पोहा", "चूड़ा"),
    ("rice", "chawal", "sonam", "basmati", "चावल"),
    ("mustard", "oil", "tel", "sarson", "सरसों", "तेल"),
    ("dal", "daal", "arhar", "toor", "moong", "mung", "दाल", "अरहर"),
    ("salt", "namak", "tata", "नमक"),
    ("sugar", "cheeni", "chini", "shakkar", "चीनी"),
    ("jaggery", "gud", "jaggery block", "गुड़"),
    ("tea", "chai", "chaipatti", "चाय"),
    ("turmeric", "haldi", "हल्दी"),
    ("cumin", "jeera", "jira", "zeera", "cumin seeds", "जीरा"),
    ("masala", "garam masala", "spices", "मसाला"),
    ("biscuit", "biscuits", "parle", "बिस्कुट"),
    ("noodles", "maggi", "maggie", "मैगी"),
    ("namkeen", "bhujia", "haldiram", "नमकीन"),
    ("agarbatti", "dhoop", "incense", "pooja", "puja", "अगरबत्ती", "पूजा"),
    ("diya", "deepak", "clay", "lamp", "pooja", "puja", "दीपक", "दिया"),
    ("bulb", "led", "philips", "9w", "12w", "light", "tubelight", "बल्ब", "ट्यूबलाइट"),
    ("extension", "board", "socket", "plug", "anchor", "बोर्ड"),
    ("cable", "charger", "usb", "type-c", "type", "adapter", "earphone", "earbuds", "wireless earbuds", "wireless audio", "audio peripheral", "powerbank", "power bank", "neckband", "tempered glass", "mobile cover", "back cover", "केबल", "चार्जर", "ईयरफोन", "पावर बैंक", "कवर"),
    ("colgate", "toothpaste", "paste", "manjan", "कोलगेट", "टूथपेस्ट"),
    ("soap", "sabun", "dettol", "साबुन"),
    ("hair", "coconut", "parachute", "नारियल"),
    ("detergent", "surf", "excel", "ghadi", "सर्फ", "डिटर्जेंट"),
    ("dishwash", "vim", "bartan", "बर्तन"),
    ("broom", "jhadu", "jhaadu", "gala", "झाड़ू"),
    ("notebook", "copy", "kopi", "classmate", "कॉपी"),
    ("shirt", "tshirt", "t-shirt", "upperwear", "casual shirt", "kurta", "kurti", "saree", "sari", "jeans", "trouser", "pant", "dress", "suit", "lehenga", "dupatta", "kapda", "kapde", "fashion", "कपड़े", "शर्ट", "साड़ी", "कुर्ता", "कुर्ती", "जींस"),
    ("shoe", "shoes", "sandal", "slipper", "chappal", "joota", "jooti", "footwear", "sneaker", "loafer", "heel", "जूता", "चप्पल", "सैंडल"),
    ("mobile", "smartphone", "phone", "tablet", "tab", "5g", "मोबाइल", "फ़ोन", "टैबलेट"),
    ("laptop", "computer", "notebook", "ssd", "ram", "keyboard", "mouse", "लैपटॉप", "कंप्यूटर"),
    ("tv", "television", "smart tv", "speaker", "bluetooth", "electronics", "mixer", "grinder", "fan", "cooler", "iron", "istree", "kettle", "induction", "trimmer", "appliance", "मिक्सर", "टीवी", "पंखा", "कूलर", "इस्त्री", "केतली"),
    ("thali", "biryani", "samosa", "momos", "chowmein", "roti", "paratha", "paneer butter", "dosa", "idli", "pizza", "burger", "food", "khana", "nashta", "थाली", "बिरयानी", "समोसा", "पराठा", "खाना", "नाश्ता"),
    ("cream", "lotion", "lipstick", "facewash", "serum", "kajal", "shampoo", "perfume", "makeup", "beauty", "cosmetic", "क्रीम", "लोशन", "शैम्पू", "सौंदर्य"),
]


def is_legacy_bad_image_url(url: Optional[str]) -> bool:
    if not url or not str(url).strip():
        return True
    cleaned = str(url).strip()
    if cleaned.upper() in ("MISSING", "NONE", "NULL"):
        return True
    return any(marker in cleaned for marker in LEGACY_BROKEN_OR_WRONG_IMAGE_MARKERS)


def parse_variants(raw: Any, fallback_unit: str = "") -> List[str]:
    if isinstance(raw, list):
        return [str(v).strip() for v in raw if str(v).strip()]
    if isinstance(raw, str) and raw.strip():
        try:
            decoded = json.loads(raw)
            if isinstance(decoded, list):
                return [str(v).strip() for v in decoded if str(v).strip()]
        except Exception:
            return [s.strip() for s in raw.split(",") if s.strip()]
    return [fallback_unit] if fallback_unit else []


def _parse_json_list(raw: Any) -> List[Any]:
    if isinstance(raw, list):
        return raw
    if isinstance(raw, str) and raw.strip():
        try:
            dec = json.loads(raw)
            if isinstance(dec, list):
                return dec
        except Exception:
            pass
    return []


def _parse_json_dict(raw: Any) -> Dict[str, Any]:
    if isinstance(raw, dict):
        return raw
    if isinstance(raw, str) and raw.strip():
        try:
            dec = json.loads(raw)
            if isinstance(dec, dict):
                return dec
        except Exception:
            pass
    return {}


def normalize_product_variants(
    raw_variants: Any,
    *,
    category: str,
    fallback_mrp: Optional[float] = None,
    fallback_image_url: str = "",
) -> List[Dict[str, Any]]:
    from app.services.pricing_service import compute_item_pricing

    items = _parse_json_list(raw_variants)
    normalized: List[Dict[str, Any]] = []
    for idx, raw in enumerate(items):
        if not isinstance(raw, dict):
            continue
        vid = str(raw.get("id") or f"var_{idx + 1}").strip()
        v_raw_price = raw.get("vendor_price") if raw.get("vendor_price") is not None else raw.get("price")
        if v_raw_price is None:
            continue
        try:
            vp = float(v_raw_price)
        except (TypeError, ValueError):
            continue
        if vp <= 0:
            continue
        v_mrp = raw.get("mrp") if raw.get("mrp") is not None else fallback_mrp
        try:
            v_mrp_val = float(v_mrp) if v_mrp is not None and str(v_mrp).strip() != "" else None
        except (TypeError, ValueError):
            v_mrp_val = None
        pricing = compute_item_pricing(vendor_price=vp, mrp=v_mrp_val, category=category)
        try:
            qty = max(0, int(raw.get("stock_quantity") if raw.get("stock_quantity") is not None else 0))
        except (TypeError, ValueError):
            qty = 0
        in_stk = bool(raw.get("in_stock", qty > 0)) and qty > 0 if raw.get("stock_quantity") is not None else bool(raw.get("in_stock", True))
        size_val = (str(raw.get("size") or "").strip() or None)
        colour_val = (str(raw.get("colour") or raw.get("color") or "").strip() or None)
        design_val = (str(raw.get("design") or "").strip() or None)
        ram_val = (str(raw.get("ram") or "").strip() or None)
        storage_val = (str(raw.get("storage") or "").strip() or None)
        portion_val = (str(raw.get("portion") or "").strip() or None)
        label = (str(raw.get("label") or "").strip())
        if not label:
            parts = [p for p in (size_val, colour_val, design_val, ram_val, storage_val, portion_val) if p]
            label = " / ".join(parts) if parts else f"Option {idx + 1}"
        raw_var_img = (str(raw.get("image_url") or "").strip())
        if raw_var_img and not is_legacy_bad_image_url(raw_var_img):
            img = raw_var_img
        else:
            clean_fb = (fallback_image_url or "").strip()
            img = clean_fb if clean_fb and not is_legacy_bad_image_url(clean_fb) else ""
        normalized.append({
            "id": vid,
            "label": label,
            "size": size_val,
            "colour": colour_val,
            "design": design_val,
            "ram": ram_val,
            "storage": storage_val,
            "portion": portion_val,
            "sku": (str(raw.get("sku") or "").strip() or None),
            "vendor_price": pricing["vendor_price"],
            "price": pricing["customer_price"],
            "customer_price": pricing["customer_price"],
            "item_margin": pricing["item_margin"],
            "mrp": pricing["mrp"],
            "stock_quantity": qty,
            "in_stock": in_stk,
            "image_url": img,
        })
    return normalized


def serialize_category(cat: Category) -> Dict[str, Any]:
    from app.services.pricing_service import get_category_pricing_rule

    rule = get_category_pricing_rule(cat.id)
    uses_groc = getattr(cat, "uses_existing_grocery_rules", None)
    main_group = get_customer_category_group(cat.id)
    return {
        "id": cat.id,
        "name_en": cat.name_en,
        "name_hi": cat.name_hi,
        "icon_key": cat.icon_key or "category",
        "image_url": cat.image_url,
        "subcategories": parse_variants(cat.subcategories),
        "sort_order": cat.sort_order or 100,
        "is_active": bool(cat.is_active),
        "markup_pct": float(getattr(cat, "markup_pct", None) if getattr(cat, "markup_pct", None) is not None else rule.get("markup_pct", 0.0)),
        "max_markup_amount": getattr(cat, "max_markup_amount", None) if getattr(cat, "max_markup_amount", None) is not None else rule.get("max_markup_amount"),
        "return_window_hours": int(getattr(cat, "return_window_hours", None) or rule.get("return_window_hours", 24)),
        "return_resolution": getattr(cat, "return_resolution", None) or rule.get("return_resolution", "REFUND_OR_REPLACEMENT"),
        "uses_existing_grocery_rules": bool(rule.get("uses_existing_grocery_rules", True) if uses_groc is None else uses_groc),
        "main_category_id": main_group["id"],
        "main_category_en": main_group["name_en"],
        "main_category_hi": main_group["name_hi"],
        "main_category_sort_order": main_group["sort_order"],
    }


def serialize_global_catalog_item(item: GlobalCatalogItem) -> Dict[str, Any]:
    raw_img = (item.image_url or "").strip()
    if item.id in REPLACED_LOCAL_ASSET_URLS and raw_img.startswith(PRODUCT_IMAGE_CDN_BASE):
        raw_img = REPLACED_LOCAL_ASSET_URLS[item.id]
    return {
        "id": item.id,
        "name_en": item.name_en,
        "name_hi": item.name_hi,
        "category": item.category,
        "subcategory": getattr(item, "subcategory", None),
        "brand": getattr(item, "brand", None),
        "variant": getattr(item, "variant", None) or item.default_unit,
        "permitted_variants": parse_variants(
            getattr(item, "permitted_variants", None), item.default_unit
        ),
        "sku_barcode": getattr(item, "sku_barcode", None),
        "default_unit": item.default_unit,
        "suggested_mrp": item.suggested_mrp,
        "image_url": raw_img,
        "thumbnail_url": _thumb_url_for(raw_img),
        "tags": item.tags,
        "aliases": getattr(item, "aliases", None),
        "image_verified": bool(getattr(item, "image_verified", True)) and bool(raw_img),
        "image_source": getattr(item, "image_source", None) or "master_catalog",
        "is_active": bool(getattr(item, "is_active", True)),
    }


def serialize_store_product(p: StoreProduct) -> Dict[str, Any]:
    gitem = p.global_item if "global_item" in p.__dict__ else None
    name_en = p.custom_name_en or (gitem.name_en if gitem else "Product")
    name_hi = p.custom_name_hi or (gitem.name_hi if gitem else "उत्पाद")
    image_url = (p.image_url or "").strip()
    if p.global_product_id in REPLACED_LOCAL_ASSET_URLS and image_url.startswith(PRODUCT_IMAGE_CDN_BASE):
        image_url = REPLACED_LOCAL_ASSET_URLS[p.global_product_id]
    if is_legacy_bad_image_url(image_url) and gitem and (gitem.image_url or "").strip():
        if not is_legacy_bad_image_url(gitem.image_url):
            image_url = gitem.image_url.strip()

    image_status = getattr(p, "image_status", None) or (
        "VERIFIED" if image_url and not is_legacy_bad_image_url(image_url) else "MISSING_IMAGE"
    )
    if not image_url:
        image_status = "MISSING_IMAGE"

    from app.services.pricing_service import get_category_pricing_rule
    rule = get_category_pricing_rule(p.category)
    variants = [v for v in _parse_json_list(getattr(p, "variants_json", None)) if isinstance(v, dict)]
    gallery_urls = [
        str(u).strip()
        for u in _parse_json_list(getattr(p, "gallery_urls_json", None))
        if str(u).strip() and not is_legacy_bad_image_url(str(u))
    ]
    if image_url and image_url not in gallery_urls:
        gallery_urls.insert(0, image_url)
    for v in variants:
        v_img = str(v.get("image_url") or "").strip()
        if v_img and not is_legacy_bad_image_url(v_img):
            if v_img not in gallery_urls:
                gallery_urls.append(v_img)
        else:
            v["image_url"] = image_url or ""
    specs = _parse_json_dict(getattr(p, "specifications_json", None))
    r_win = int(rule.get("return_window_hours") or 24)
    return_summary = getattr(p, "return_policy_summary", None) or (
        "Eligible refund/redelivery within 2h of delivery" if r_win == 2 else f"Eligible return/exchange within {r_win}h of delivery"
    )

    return {
        "id": p.id,
        "store_id": p.store_id,
        "global_product_id": p.global_product_id,
        "name_en": name_en,
        "name_hi": name_hi,
        "category": p.category,
        "subcategory": getattr(p, "subcategory", None) or (gitem.subcategory if gitem else None),
        "brand": getattr(p, "brand", None) or (gitem.brand if gitem else None),
        "variant": getattr(p, "variant", None) or p.unit,
        "sku_barcode": getattr(p, "sku_barcode", None) or (gitem.sku_barcode if gitem else None),
        "tags": gitem.tags if gitem else None,
        "aliases": gitem.aliases if gitem else None,
        "unit": p.unit,
        "price": p.customer_price or p.price,
        "mrp": p.mrp,
        "vendor_price": p.vendor_price or p.price,
        "customer_price": p.customer_price or p.price,
        "item_margin": p.item_margin or 0.0,
        "image_url": image_url,
        "thumbnail_url": _thumb_url_for(image_url),
        "gallery_urls": gallery_urls,
        "specifications": specs,
        "variants": variants,
        "warranty_info": getattr(p, "warranty_info", None),
        "return_policy_summary": return_summary,
        "return_window_hours": r_win,
        "requires_serial_tracking": bool(getattr(p, "requires_serial_tracking", False)),
        "in_stock": p.in_stock,
        "stock_quantity": p.stock_quantity,
        "approval_status": getattr(p, "approval_status", "APPROVED") or "APPROVED",
        "image_status": image_status,
        "image_source": getattr(p, "image_source", None) or (
            "master_catalog" if p.global_product_id else "vendor_upload"
        ),
        "is_master_linked": bool(getattr(p, "is_master_linked", False) or p.global_product_id),
        "admin_review_notes": getattr(p, "admin_review_notes", None),
    }


def _expand_query_tokens(raw_query: str) -> List[str]:
    clean = re.sub(r"[^\w\u0900-\u097F]+", " ", raw_query.lower()).strip()
    if not clean:
        return []
    tokens = [t for t in clean.split() if t]
    expanded = set(tokens)
    for tok in tokens:
        for grp in HINGLISH_SYNONYM_GROUPS:
            if any(tok == g or tok in g or g in tok for g in grp):
                expanded.update(grp)
    return list(expanded)


def score_catalog_match(item: GlobalCatalogItem, raw_query: str) -> int:
    from difflib import SequenceMatcher

    q = (raw_query or "").strip().lower()
    if not q:
        return 10
    hay_parts = [
        item.id or "",
        item.name_en or "",
        item.name_hi or "",
        getattr(item, "brand", None) or "",
        getattr(item, "variant", None) or "",
        getattr(item, "sku_barcode", None) or "",
        item.category or "",
        getattr(item, "subcategory", None) or "",
        item.tags or "",
        getattr(item, "aliases", None) or "",
    ]
    hay = " ".join(hay_parts).lower()
    name_en_l = (item.name_en or "").lower()
    name_hi_l = (item.name_hi or "").lower()
    sku_l = (getattr(item, "sku_barcode", None) or "").lower()
    brand_l = (getattr(item, "brand", None) or "").lower()

    if q == sku_l or q == (item.id or "").lower():
        return 100
    if name_en_l == q or name_hi_l == q:
        return 98
    if name_en_l.startswith(q) or name_hi_l.startswith(q) or brand_l.startswith(q):
        return 90
    if q in name_en_l or q in name_hi_l or q in brand_l:
        return 80
    if q in hay:
        return 70

    expanded_tokens = _expand_query_tokens(q)
    raw_tokens = [t for t in re.split(r"\s+", q) if t]
    direct_hits = sum(1 for t in raw_tokens if t in hay)
    syn_hits = sum(1 for t in expanded_tokens if t in hay)
    if direct_hits > 0:
        return 50 + min(direct_hits * 10, 20)
    if syn_hits > 0:
        return 30 + min(syn_hits * 5, 15)

    # Typo-tolerant fallback for short spelling mistakes (e.g. tumeric -> turmeric, potto -> potato)
    hay_words = [w for w in re.split(r"[^\w\u0900-\u097F]+", hay) if len(w) >= 3]
    for tok in raw_tokens:
        if len(tok) < 4:
            continue
        for hw in hay_words:
            if SequenceMatcher(None, tok, hw).ratio() >= 0.78:
                return 22
    return 0


def matches_store_product_query(p_dict: Dict[str, Any], raw_query: str) -> bool:
    """Hinglish/Hindi/English synonym & variant-aware store product matcher."""
    q = (raw_query or "").strip().lower()
    if not q:
        return True
    var_parts: List[str] = []
    for v in (p_dict.get("variants") or []):
        if isinstance(v, dict):
            var_parts.extend([
                str(v.get("label") or ""),
                str(v.get("colour") or ""),
                str(v.get("size") or ""),
                str(v.get("ram") or ""),
                str(v.get("storage") or ""),
                str(v.get("portion") or ""),
            ])
    hay = " ".join([
        str(p_dict.get("name_en") or ""),
        str(p_dict.get("name_hi") or ""),
        str(p_dict.get("brand") or ""),
        str(p_dict.get("variant") or ""),
        str(p_dict.get("category") or ""),
        str(p_dict.get("subcategory") or ""),
        str(p_dict.get("tags") or ""),
        str(p_dict.get("aliases") or ""),
        str(p_dict.get("sku_barcode") or ""),
        *var_parts,
    ]).lower()
    if q in hay:
        return True
    noise = {"add", "search", "buy", "show", "kg", "kilo", "g", "gm", "gram", "l", "litre", "liter", "pack", "packet", "pcs", "piece", "karo", "chahiye", "do", "ek"}
    clean = re.sub(r"[^\w\u0900-\u097F]+", " ", q).strip()
    tokens = [t for t in clean.split() if t and t not in noise]
    if not tokens:
        return False
    for tok in tokens:
        if tok in hay:
            return True
        for grp in HINGLISH_SYNONYM_GROUPS:
            if any(tok == g or tok in g or g in tok for g in grp):
                if any(g in hay for g in grp):
                    return True
    return False


EXTRA_VERIFIED_CATALOG_ITEMS: List[Dict[str, Any]] = [
    {
        "id": "cat_kurta_blue",
        "name_en": "Men's Navy Cotton Kurta",
        "name_hi": "पुरुष नीला कॉटन कुर्ता",
        "category": "Fashion",
        "subcategory": "Men's Jeans & Kurtas",
        "brand": "Gramin Vastra",
        "variant": "L (40)",
        "permitted_variants": ["M (38)", "L (40)", "XL (42)"],
        "default_unit": "1 piece",
        "suggested_mrp": 699.0,
        "image_url": _local_img("cat_kurta_blue.jpg"),
        "tags": "kurta,kapda,blue,menswear,fashion,कुर्ता",
        "aliases": "neela kurta,navy kurta,menswear,upperwear",
    },
    {
        "id": "cat_fashion",
        "name_en": "Men's Light Blue Shirt",
        "name_hi": "पुरुष हल्का नीला कॉटन शर्ट",
        "category": "Fashion",
        "subcategory": "Men's Jeans & Kurtas",
        "brand": "Gramin Vastra",
        "variant": "M (38)",
        "permitted_variants": ["S (36)", "M (38)", "L (40)", "XL (42)"],
        "default_unit": "1 piece",
        "suggested_mrp": 799.0,
        "image_url": _local_img("cat_fashion.jpg"),
        "tags": "shirt,kapda,cotton,fashion,शर्ट",
        "aliases": "formal shirt,casual shirt,upperwear,blue shirt,kapde",
    },
    {
        "id": "cat_footwear",
        "name_en": "Navy Sports Shoes",
        "name_hi": "नेवी स्पोर्ट्स जूते",
        "category": "Footwear",
        "subcategory": "Sports & Slippers",
        "brand": "Campus Fit",
        "variant": "IND 8",
        "permitted_variants": ["IND 6", "IND 7", "IND 8", "IND 9", "IND 10"],
        "default_unit": "1 pair",
        "suggested_mrp": 1299.0,
        "image_url": _local_img("cat_footwear.jpg"),
        "tags": "shoes,sneakers,footwear,running,जूते",
        "aliases": "navy shoes,sports shoes,joota",
    },
    {
        "id": "cat_mobiles",
        "name_en": "Android 5G Phone (128GB, Blue)",
        "name_hi": "5G एंड्रॉइड फ़ोन (128GB, नीला)",
        "category": "Mobiles",
        "subcategory": "5G Smartphones",
        "brand": "SmartPhone 5G",
        "variant": "6GB / 128GB",
        "permitted_variants": ["6GB / 128GB", "8GB / 256GB"],
        "default_unit": "1 unit",
        "suggested_mrp": 13999.0,
        "image_url": _local_img("cat_mobiles.jpg"),
        "tags": "smartphone,mobile,5g,phone,मोबाइल",
        "aliases": "blue phone,android 5g,mobile",
    },
    {
        "id": "cat_face_cream",
        "name_en": "Glow & Care Face Cream",
        "name_hi": "ग्लो एंड केयर फेस क्रीम",
        "category": "Beauty",
        "subcategory": "Skin Care",
        "brand": "Pond's / Glow",
        "variant": "50 g",
        "permitted_variants": ["25 g", "50 g", "100 g"],
        "default_unit": "50 g",
        "suggested_mrp": 149.0,
        "image_url": _local_img("cat_face_cream.jpg"),
        "tags": "cream,face cream,skincare,beauty,क्रीम",
        "aliases": "face cream,moisturizer,fairness cream,सौंदर्य क्रीम",
    },
    {
        "id": "cat_face_wash",
        "name_en": "Neem & Tulsi Face Wash",
        "name_hi": "नीम व तुलसी फेस वॉश",
        "category": "Beauty",
        "subcategory": "Skin Care",
        "brand": "Himalaya Herbals",
        "variant": "100 ml",
        "permitted_variants": ["50 ml", "100 ml", "150 ml"],
        "default_unit": "100 ml",
        "suggested_mrp": 155.0,
        "image_url": _local_img("cat_face_wash.jpg"),
        "tags": "face wash,neem,cleanser,beauty,फेस वॉश",
        "aliases": "facewash,neem face wash,skincare",
    },
    {
        "id": "cat_hair_serum",
        "name_en": "Livon Silky Hair Serum",
        "name_hi": "लिवॉन हेयर सीरम",
        "category": "Beauty",
        "subcategory": "Hair & Serum",
        "brand": "Livon",
        "variant": "50 ml",
        "permitted_variants": ["50 ml", "100 ml"],
        "default_unit": "50 ml",
        "suggested_mrp": 199.0,
        "image_url": _local_img("cat_hair_serum.jpg"),
        "tags": "serum,hair serum,livon,beauty,हेयर सीरम",
        "aliases": "hair serum,shine serum,livon serum",
    },
    {
        "id": "cat_kajal",
        "name_en": "Waterproof Black Kajal",
        "name_hi": "वाटरप्रूफ काला काजल",
        "category": "Beauty",
        "subcategory": "Cosmetics & Grooming",
        "brand": "Lakme",
        "variant": "0.35 g",
        "permitted_variants": ["0.35 g"],
        "default_unit": "1 piece",
        "suggested_mrp": 185.0,
        "image_url": _local_img("cat_kajal.jpg"),
        "tags": "kajal,eyeliner,makeup,beauty,काजल",
        "aliases": "kajal,eye kajal,makeup,cosmetics",
    },
]


async def ensure_categories_and_catalog_seeded(session) -> None:
    """
    Idempotently seeds Categories and Master Catalog items without disturbing existing
    approved vendor prices, quantities, or admin-customized non-broken image URLs.
    """
    # 1. Seed default categories (insert only missing IDs) & sync pricing cache from DB
    from app.services.pricing_service import get_category_pricing_rule, set_category_pricing_rule

    cat_res = await session.execute(select(Category))
    existing_cats = {c.id: c for c in cat_res.scalars().all()}
    for cdata in DEFAULT_CATEGORIES:
        def_rule = get_category_pricing_rule(cdata["id"])
        m_pct = float(cdata.get("markup_pct", def_rule.get("markup_pct", 0.0)))
        m_cap = cdata.get("max_markup_amount", def_rule.get("max_markup_amount"))
        r_hrs = int(cdata.get("return_window_hours", def_rule.get("return_window_hours", 24)))
        r_res = str(cdata.get("return_resolution", def_rule.get("return_resolution", "REFUND_OR_REPLACEMENT")))
        u_groc = bool(cdata.get("uses_existing_grocery_rules", def_rule.get("uses_existing_grocery_rules", True)))
        if cdata["id"] not in existing_cats:
            new_cat = Category(
                id=cdata["id"],
                name_en=cdata["name_en"],
                name_hi=cdata["name_hi"],
                icon_key=cdata["icon_key"],
                image_url=cdata["image_url"],
                subcategories=json.dumps(cdata["subcategories"], ensure_ascii=False),
                sort_order=cdata["sort_order"],
                is_active=True,
                markup_pct=m_pct,
                max_markup_amount=m_cap,
                return_window_hours=r_hrs,
                return_resolution=r_res,
                uses_existing_grocery_rules=u_groc,
            )
            session.add(new_cat)
            existing_cats[cdata["id"]] = new_cat
        else:
            existing = existing_cats[cdata["id"]]
            is_replaced_cat = existing.id in ("Snacks", "Stationery") and str(existing.image_url or "").startswith(PRODUCT_IMAGE_CDN_BASE)
            if (not existing.image_url or is_legacy_bad_image_url(existing.image_url) or is_replaced_cat) and cdata.get("image_url"):
                existing.image_url = cdata["image_url"]
            if not existing.subcategories:
                existing.subcategories = json.dumps(cdata["subcategories"], ensure_ascii=False)
            # Upgrade legacy default MobileAccessories pricing row if it has not been customized yet
            if existing.id == "MobileAccessories" and float(getattr(existing, "markup_pct", 0.0) or 0.0) == 0.0 and getattr(existing, "uses_existing_grocery_rules", True):
                existing.markup_pct = 3.0
                existing.max_markup_amount = 50.0
                existing.return_window_hours = 48
                existing.return_resolution = "DEFECT_REPLACEMENT"
                existing.uses_existing_grocery_rules = False

    for cat_row in existing_cats.values():
        def_rule = get_category_pricing_rule(cat_row.id)
        raw_ug = getattr(cat_row, "uses_existing_grocery_rules", None)
        set_category_pricing_rule(
            cat_row.id,
            markup_pct=float(getattr(cat_row, "markup_pct", None) if getattr(cat_row, "markup_pct", None) is not None else def_rule.get("markup_pct", 0.0)),
            max_markup_amount=getattr(cat_row, "max_markup_amount", None) if getattr(cat_row, "max_markup_amount", None) is not None else def_rule.get("max_markup_amount"),
            uses_existing_grocery_rules=bool(def_rule.get("uses_existing_grocery_rules", True) if raw_ug is None else raw_ug),
            return_window_hours=int(getattr(cat_row, "return_window_hours", None) or def_rule.get("return_window_hours", 24)),
            return_resolution=getattr(cat_row, "return_resolution", None) or def_rule.get("return_resolution", "REFUND_OR_REPLACEMENT"),
        )

    # 2. Seed/upgrade global catalog rows cleanly
    g_res = await session.execute(select(GlobalCatalogItem))
    existing_global = {g.id: g for g in g_res.scalars().all()}
    repaired_urls: Dict[str, str] = {}

    for m in (*MASTER_CATALOG_SEED, *EXTRA_VERIFIED_CATALOG_ITEMS):
        mid = m["id"]
        if mid not in existing_global:
            session.add(
                GlobalCatalogItem(
                    id=mid,
                    name_en=m["name_en"],
                    name_hi=m["name_hi"],
                    category=m["category"],
                    subcategory=m.get("subcategory"),
                    brand=m.get("brand"),
                    variant=m.get("variant"),
                    permitted_variants=json.dumps(m.get("permitted_variants") or [m["default_unit"]], ensure_ascii=False),
                    sku_barcode=m.get("sku_barcode"),
                    default_unit=m["default_unit"],
                    suggested_mrp=m["suggested_mrp"],
                    image_url=m["image_url"],
                    tags=m.get("tags"),
                    aliases=m.get("aliases"),
                    image_verified=True,
                    image_source="master_catalog",
                    is_active=True,
                )
            )
            repaired_urls[mid] = m["image_url"]
        else:
            row = existing_global[mid]
            if not row.subcategory:
                row.subcategory = m.get("subcategory")
            if not row.brand:
                row.brand = m.get("brand")
            if not row.variant:
                row.variant = m.get("variant")
            if not row.permitted_variants:
                row.permitted_variants = json.dumps(m.get("permitted_variants") or [m["default_unit"]], ensure_ascii=False)
            if not row.sku_barcode:
                row.sku_barcode = m.get("sku_barcode")
            if not row.aliases:
                row.aliases = m.get("aliases")
            if not row.tags:
                row.tags = m.get("tags")
            # Correct known historical label/brand mismatches so titles match actual verified photos
            if mid == "cat_electronics" and "Speaker" in (row.name_en or ""):
                row.name_en = "32-inch Full HD Smart LED TV"
                row.name_hi = "32-इंच स्मार्ट LED टीवी"
            if mid == "cat_bath_soap" and "Dettol" in (row.brand or ""):
                row.brand = "Herbal / Natural"
            if mid == "cat_rice" and "minapur" in (row.name_en or "").lower():
                row.name_en = m["name_en"]
                row.name_hi = m["name_hi"]
            if mid != "cat_electronics" or "Speaker" not in (row.name_en or ""):
                row.name_en = m["name_en"]
                row.name_hi = m["name_hi"]
            if m.get("aliases"):
                row.aliases = m["aliases"]
            if m.get("tags"):
                row.tags = m["tags"]
            if row.name_en and "minapur special" in row.name_en.lower():
                row.name_en = re.sub(r"\s*\(?minapur\s+special\)?", "", row.name_en, flags=re.IGNORECASE).strip() or m["name_en"]
            # Upgrade legacy Unsplash/broken images OR replaced local assets ONLY; preserve custom uploads
            is_old_unsplash = "images.unsplash.com/" in (row.image_url or "")
            is_replaced_local = mid in REPLACED_LOCAL_ASSET_URLS and str(row.image_url or "").startswith(PRODUCT_IMAGE_CDN_BASE)
            if is_legacy_bad_image_url(row.image_url) or is_old_unsplash or is_replaced_local:
                row.image_url = m["image_url"]
                row.image_verified = True
                row.image_source = "master_catalog"
            repaired_urls[mid] = row.image_url

    # Any extra legacy GlobalCatalogItem rows not in curated seed (e.g. cat_toothpaste / cat_chana_dal):
    # fix exact Colgate match or clear broken/404 URLs honestly so Admin image-issues flags them
    for gid, row in existing_global.items():
        if gid in repaired_urls:
            continue
        if row.name_en and "minapur special" in row.name_en.lower():
            row.name_en = re.sub(r"\s*\(?minapur\s+special\)?", "", row.name_en, flags=re.IGNORECASE).strip() or row.name_en
        if row.name_hi and "मीनापुर स्पेशल" in row.name_hi:
            row.name_hi = re.sub(r"\s*\(?मीनापुर\s+स्पेशल\)?", "", row.name_hi).strip() or row.name_hi
        if is_legacy_bad_image_url(row.image_url):
            gname = (row.name_en or "").lower()
            if "colgate" in gname or "toothpaste" in gname:
                row.image_url = _cdn_img("cat_colgate.jpg")
                row.brand = row.brand or "Colgate"
                row.image_verified = True
                row.image_source = "master_catalog"
            else:
                row.image_url = ""
                row.image_verified = False
                row.image_source = "none"
            repaired_urls[gid] = row.image_url

    # Build quick name/keyword map for repairing legacy store_products with missing global_product_id
    name_to_repaired_url = {m["name_en"].lower(): m["image_url"] for m in MASTER_CATALOG_SEED}
    pilot_seed_names: Dict[str, Tuple[str, str]] = {}
    try:
        seed_json_path = Path(__file__).resolve().parents[2] / "data" / "pilot_catalog_seed.json"
        if seed_json_path.exists():
            with open(seed_json_path, "r", encoding="utf-8") as f:
                seed_payload = json.load(f)
            seed_rows = seed_payload.get("products") if isinstance(seed_payload, dict) else seed_payload
            if isinstance(seed_rows, list):
                for item in seed_rows:
                    pk = str(item.get("pilot_key") or "").strip()
                    n_en = str(item.get("name_en") or "").strip()
                    n_hi = str(item.get("name_hi") or n_en).strip()
                    if pk and n_en:
                        pilot_seed_names[pk] = (n_en, n_hi)
                        pilot_seed_names[f"rev_play_{pk.lower()}"] = (n_en, n_hi)
    except Exception:
        pilot_seed_names = {}

    # 3. Repair legacy broken/wrong URLs and verbose pilot/reviewer names without touching price/stock
    sp_res = await session.execute(select(StoreProduct))
    for sp in sp_res.scalars().all():
        if sp.id in pilot_seed_names:
            sp.custom_name_en, sp.custom_name_hi = pilot_seed_names[sp.id]
        elif sp.id in ("rev_play_sp_01", "rev_play_sp_04", "rev_play_sp_05", "rev_play_sp_06", "rev_play_sp_07") and sp.global_product_id in existing_global:
            sp.custom_name_en = existing_global[sp.global_product_id].name_en
            sp.custom_name_hi = existing_global[sp.global_product_id].name_hi
        if sp.custom_name_en and "minapur special" in sp.custom_name_en.lower():
            cleaned_sp_en = re.sub(
                r"\s*\(?minapur\s+special\)?", "", sp.custom_name_en, flags=re.IGNORECASE
            ).strip()
            sp.custom_name_en = cleaned_sp_en or None
        if sp.custom_name_hi and "मीनापुर स्पेशल" in sp.custom_name_hi:
            sp.custom_name_hi = re.sub(r"\s*\(?मीनापुर\s+स्पेशल\)?", "", sp.custom_name_hi).strip() or None
        cname_low = (sp.custom_name_en or "").strip().lower()
        wrong_onion_for_atta = "atta" in cname_low and "cat_onion.jpg" in (sp.image_url or "")
        if wrong_onion_for_atta:
            sp.image_url = repaired_urls.get("cat_atta", _local_img("cat_atta.jpg"))
            sp.image_status = "VERIFIED"
            sp.image_source = "master_catalog"
        elif sp.global_product_id and sp.global_product_id in repaired_urls:
            is_replaced_sp = (
                sp.global_product_id in REPLACED_LOCAL_ASSET_URLS
                and str(sp.image_url or "").startswith(PRODUCT_IMAGE_CDN_BASE)
            )
            if is_legacy_bad_image_url(sp.image_url) or "images.unsplash.com/" in (sp.image_url or "") or is_replaced_sp:
                sp.image_url = repaired_urls[sp.global_product_id]
                sp.image_status = "VERIFIED"
                sp.image_source = "master_catalog"
            if not getattr(sp, "approval_status", None):
                sp.approval_status = "APPROVED"
            sp.is_master_linked = True
        elif is_legacy_bad_image_url(sp.image_url):
            cname = (sp.custom_name_en or "").strip().lower()
            matched_url = None
            for m_name, m_url in name_to_repaired_url.items():
                if cname and (cname in m_name or m_name in cname or ("colgate" in cname and "colgate" in m_name)):
                    matched_url = m_url
                    break
            if matched_url:
                sp.image_url = matched_url
                sp.image_status = "VERIFIED"
                sp.image_source = "master_catalog"
            else:
                sp.image_url = ""
                sp.image_status = "MISSING_IMAGE"
                sp.image_source = "none"

    await session.commit()


_EN_HI_GLOSSARY: Dict[str, str] = {
    "tata": "टाटा",
    "amul": "अमूल",
    "sudha": "सुधा",
    "parle": "पारले",
    "parle-g": "पारले-जी",
    "maggi": "मैगी",
    "haldiram": "हल्दीराम",
    "fortune": "फॉर्च्यून",
    "aashirvaad": "आशीर्वाद",
    "colgate": "कोलगेट",
    "dettol": "डेटॉल",
    "surf": "सर्फ",
    "excel": "एक्सेल",
    "vim": "विम",
    "philips": "फिलिप्स",
    "parachute": "पैराशूट",
    "classmate": "क्लासमेट",
    "mdh": "एमडीएच",
    "catch": "कैच",
    "everest": "एवरेस्ट",
    "dabur": "डाबर",
    "patanjali": "पतंजलि",
    "fresh": "ताज़ा",
    "pure": "शुद्ध",
    "desi": "देशी",
    "organic": "ऑर्गेनिक",
    "natural": "नेचुरल",
    "farm": "ताज़ा",
    "village": "गाँव",
    "local": "लोकल",
    "atta": "आटा",
    "flour": "आटा",
    "wheat": "गेहूँ",
    "besan": "बेसन",
    "gram": "चना",
    "rice": "चावल",
    "basmati": "बासमती",
    "poha": "पोहा",
    "chura": "चूड़ा",
    "dal": "दाल",
    "toor": "तूर",
    "arhar": "अरहर",
    "moong": "मूंग",
    "chana": "चना",
    "masoor": "मसूर",
    "oil": "तेल",
    "mustard": "सरसों",
    "sarson": "सरसों",
    "refined": "रिफाइंड",
    "ghee": "घी",
    "milk": "दूध",
    "doodh": "दूध",
    "curd": "दही",
    "dahi": "दही",
    "paneer": "पनीर",
    "butter": "मक्खन",
    "sugar": "चीनी",
    "cheeni": "चीनी",
    "salt": "नमक",
    "namak": "नमक",
    "tea": "चायपत्ती",
    "chai": "चाय",
    "turmeric": "हल्दी",
    "haldi": "हल्दी",
    "chilli": "मिर्च",
    "chili": "मिर्च",
    "mirch": "मिर्च",
    "red": "लाल",
    "lal": "लाल",
    "green": "हरी",
    "hari": "हरी",
    "coriander": "धनिया",
    "dhaniya": "धनिया",
    "cumin": "जीरा",
    "jeera": "जीरा",
    "garam": "गरम",
    "masala": "मसाला",
    "powder": "पाउडर",
    "seeds": "दाना",
    "onion": "प्याज़",
    "pyaz": "प्याज़",
    "potato": "आलू",
    "aloo": "आलू",
    "tomato": "टमाटर",
    "tamatar": "टमाटर",
    "cauliflower": "फूल गोभी",
    "gobi": "गोभी",
    "gobhi": "गोभी",
    "ginger": "अदरक",
    "adrak": "अदरक",
    "garlic": "लहसुन",
    "lehsun": "लहसुन",
    "banana": "केला",
    "kela": "केला",
    "apple": "सेब",
    "seb": "सेब",
    "biscuit": "बिस्कुट",
    "biscuits": "बिस्कुट",
    "noodles": "नूडल्स",
    "namkeen": "नमकीन",
    "bhujia": "भुजिया",
    "soap": "साबुन",
    "sabun": "साबुन",
    "toothpaste": "टूथपेस्ट",
    "detergent": "डिटर्जेंट",
    "broom": "झाड़ू",
    "jhadu": "झाड़ू",
    "notebook": "कॉपी",
    "copy": "कॉपी",
    "bulb": "बल्ब",
    "led": "एलईडी",
    "agarbatti": "अगरबत्ती",
    "diya": "दीपक",
    "pack": "पैक",
    "packet": "पैकेट",
    "pouch": "पाउच",
    "bottle": "बोतल",
    "cow": "गाय का",
    "taaza": "ताज़ा",
    "shirt": "शर्ट",
    "t-shirt": "टी-शर्ट",
    "kurta": "कुर्ता",
    "kurti": "कुर्ती",
    "saree": "साड़ी",
    "jeans": "जींस",
    "dress": "ड्रेस",
    "cotton": "सूती",
    "shoes": "जूते",
    "shoe": "जूता",
    "sandal": "सैंडल",
    "slipper": "चप्पल",
    "mobile": "मोबाइल",
    "smartphone": "स्मार्टफोन",
    "tablet": "टैबलेट",
    "laptop": "लैपटॉप",
    "charger": "चार्जर",
    "earphone": "ईयरफोन",
    "power bank": "पावर बैंक",
    "mixer": "मिक्सर",
    "fan": "पंखा",
    "cooler": "कूलर",
    "thali": "थाली",
    "biryani": "बिरयानी",
    "samosa": "समोसा",
    "cream": "क्रीम",
    "lotion": "लोशन",
}

_HI_EN_GLOSSARY: Dict[str, str] = {}
for _en_k, _hi_v in _EN_HI_GLOSSARY.items():
    if _hi_v not in _HI_EN_GLOSSARY:
        _HI_EN_GLOSSARY[_hi_v] = _en_k.title() if _en_k in ("tata", "amul", "sudha", "parle", "maggi", "haldiram", "fortune", "aashirvaad", "colgate", "dettol", "surf", "excel", "vim", "philips", "parachute", "classmate", "mdh", "catch", "everest", "dabur", "patanjali") else _en_k.capitalize()


def _transliterate_latin_to_hi(word: str) -> str:
    """Best-effort offline phonetic Hinglish-to-Devanagari fallback preserving readability."""
    w = word.lower().strip()
    if not w:
        return ""
    if w in _EN_HI_GLOSSARY:
        return _EN_HI_GLOSSARY[w]
    pairs = [
        ("ksh", "क्ष"), ("chh", "छ"), ("sh", "श"), ("ch", "च"), ("th", "थ"), ("dh", "ध"),
        ("ph", "फ"), ("bh", "भ"), ("kh", "ख"), ("gh", "घ"), ("jh", "झ"), ("ng", "ंग"),
        ("aa", "आ"), ("ee", "ई"), ("oo", "ऊ"), ("ai", "ऐ"), ("au", "औ"),
        ("k", "क"), ("g", "ग"), ("c", "क"), ("j", "ज"), ("t", "त"), ("d", "द"),
        ("n", "न"), ("p", "प"), ("b", "ब"), ("m", "म"), ("y", "य"), ("r", "र"),
        ("l", "ल"), ("v", "व"), ("w", "व"), ("s", "स"), ("h", "ह"), ("f", "फ"),
        ("z", "ज़"), ("q", "क"), ("x", "क्स"),
        ("a", "ा"), ("e", "े"), ("i", "ि"), ("o", "ो"), ("u", "ु"),
    ]
    out: List[str] = []
    idx = 0
    while idx < len(w):
        matched = False
        for src, dst in pairs:
            if w.startswith(src, idx):
                if idx == 0 and src in ("a", "e", "i", "o", "u"):
                    init_v = {"a": "अ", "e": "ए", "i": "इ", "o": "ओ", "u": "उ"}[src]
                    out.append(init_v)
                else:
                    out.append(dst)
                idx += len(src)
                matched = True
                break
        if not matched:
            out.append(w[idx])
            idx += 1
    return "".join(out)


def _transliterate_hi_to_latin(word: str) -> str:
    w = word.strip()
    if w in _HI_EN_GLOSSARY:
        return _HI_EN_GLOSSARY[w]
    cmap = {
        "अ": "a", "आ": "aa", "इ": "i", "ई": "ee", "उ": "u", "ऊ": "oo", "ए": "e", "ऐ": "ai", "ओ": "o", "औ": "au",
        "क": "k", "ख": "kh", "ग": "g", "घ": "gh", "च": "ch", "छ": "chh", "ज": "j", "झ": "jh",
        "ट": "t", "ठ": "th", "ड": "d", "ढ": "dh", "ण": "n",
        "त": "t", "थ": "th", "द": "d", "ध": "dh", "न": "n",
        "प": "p", "फ": "ph", "ब": "b", "भ": "bh", "म": "m",
        "य": "y", "र": "r", "ल": "l", "व": "v", "श": "sh", "ष": "sh", "स": "s", "ह": "h",
        "ा": "a", "ि": "i", "ी": "ee", "ु": "u", "ू": "oo", "े": "e", "ै": "ai", "ो": "o", "ौ": "au",
        "ं": "n", "ँ": "n", "्": "", "़": "",
    }
    return "".join(cmap.get(ch, ch) for ch in w).capitalize()


def translate_product_name(text: str, source_lang: Optional[str] = None) -> Dict[str, str]:
    """
    Free, non-blocking bidirectional EN <-> HI product name auto-translator.
    Handles Devanagari, Hinglish, and English grocery names while preserving brands & numbers.
    """
    raw = (text or "").strip()
    if not raw:
        return {"name_en": "", "name_hi": "", "source": "empty"}

    # Check exact seed catalog match first for crisp canonical naming
    raw_low = raw.lower()
    for m in MASTER_CATALOG_SEED:
        if (
            raw_low == (m.get("name_en") or "").lower()
            or raw_low == (m.get("name_hi") or "").lower()
            or raw_low in [a.strip().lower() for a in str(m.get("aliases") or "").split(",") if a.strip()]
        ):
            return {"name_en": m["name_en"], "name_hi": m["name_hi"], "source": "master_catalog"}

    has_devanagari = bool(re.search(r"[\u0900-\u097F]", raw))
    detected_src = (source_lang or "").strip().lower() or ("hi" if has_devanagari else "en")

    tokens = re.findall(r"[\w\u0900-\u097F\-\+%]+|[^\w\s\u0900-\u097F]+", raw)
    if detected_src == "hi":
        en_tokens: List[str] = []
        for tok in tokens:
            if tok in _HI_EN_GLOSSARY:
                en_tokens.append(_HI_EN_GLOSSARY[tok])
            elif re.search(r"[\u0900-\u097F]", tok):
                en_tokens.append(_transliterate_hi_to_latin(tok))
            else:
                en_tokens.append(tok)
        return {
            "name_en": re.sub(r"\s+", " ", " ".join(en_tokens)).strip(),
            "name_hi": raw,
            "source": "offline_glossary",
        }
    else:
        hi_tokens: List[str] = []
        en_clean_tokens: List[str] = []
        for tok in tokens:
            tlow = tok.lower()
            if tok.isdigit() or re.match(r"^[0-9]+(\.[0-9]+)?(g|kg|ml|l|pc)?$", tlow):
                hi_tokens.append(tok)
                en_clean_tokens.append(tok)
            elif tlow in _EN_HI_GLOSSARY:
                hi_tokens.append(_EN_HI_GLOSSARY[tlow])
                en_clean_tokens.append(_HI_EN_GLOSSARY.get(_EN_HI_GLOSSARY[tlow], tok.capitalize()))
            else:
                hi_tokens.append(_transliterate_latin_to_hi(tok) if re.search(r"[a-zA-Z]", tok) else tok)
                en_clean_tokens.append(tok)
        return {
            "name_en": raw,
            "name_hi": re.sub(r"\s+", " ", " ".join(hi_tokens)).strip(),
            "source": "offline_glossary",
        }


async def validate_and_store_product_image(
    raw_bytes: bytes,
    folder: str = "vendors",
    filename_hint: str = "product.jpg",
    rotate_degrees: int = 0,
    crop_box: Optional[Tuple[float, float, float, float]] = None,
) -> Tuple[str, str]:
    """
    Validates uploaded image bytes using Pillow (max 5 MB, genuine raster image),
    optionally rotates & crops, re-encodes safely as compressed RGB JPEG + thumbnail,
    uploads to Supabase Storage public bucket 'product-images' when configured,
    or falls back cleanly to local /static/uploads/.
    Returns (public_or_static_url, image_source).
    """
    if not raw_bytes:
        raise ValueError("Image file is empty")
    if len(raw_bytes) > 5 * 1024 * 1024:
        raise ValueError("Image size must not exceed 5 MB")

    try:
        from PIL import Image, ImageOps, UnidentifiedImageError
    except ImportError as exc:
        raise ValueError("Image processing library is not available.") from exc

    try:
        with Image.open(io.BytesIO(raw_bytes)) as img:
            img.verify()
        with Image.open(io.BytesIO(raw_bytes)) as img:
            if img.format not in ("JPEG", "PNG", "WEBP", "MPO"):
                raise ValueError(f"Unsupported image format '{img.format}'. Use JPG, PNG, or WEBP.")
            img = ImageOps.exif_transpose(img)
            rot = int(rotate_degrees or 0) % 360
            if rot == 90:
                img = img.rotate(-90, expand=True)
            elif rot == 180:
                img = img.rotate(180, expand=True)
            elif rot == 270:
                img = img.rotate(90, expand=True)

            if crop_box is not None and len(crop_box) == 4:
                cx, cy, cw, ch = crop_box
                w_px, h_px = img.size
                left = max(0, min(w_px - 2, int(round(max(0.0, cx) * w_px))))
                top = max(0, min(h_px - 2, int(round(max(0.0, cy) * h_px))))
                right = max(left + 2, min(w_px, int(round(min(1.0, cx + cw) * w_px))))
                bottom = max(top + 2, min(h_px, int(round(min(1.0, cy + ch) * h_px))))
                if right - left >= 16 and bottom - top >= 16:
                    img = img.crop((left, top, right, bottom))

            rgb = img.convert("RGB")
            thumb_rgb = rgb.copy()
            thumb_rgb.thumbnail((280, 280), Image.Resampling.LANCZOS)
            thumb_buf = io.BytesIO()
            thumb_rgb.save(thumb_buf, format="JPEG", quality=76, optimize=True)
            thumb_bytes = thumb_buf.getvalue()

            rgb.thumbnail((1024, 1024), Image.Resampling.LANCZOS)
            out_buf = io.BytesIO()
            rgb.save(out_buf, format="JPEG", quality=85, optimize=True)
            normalized_bytes = out_buf.getvalue()
    except (UnidentifiedImageError, OSError) as exc:
        raise ValueError(f"Invalid or corrupted image file: {exc}") from exc

    safe_folder = re.sub(r"[^a-zA-Z0-9_-]", "", folder) or "uploads"
    base_hex = uuid.uuid4().hex
    obj_name = f"{safe_folder}/{base_hex}.jpg"
    thumb_obj_name = f"{safe_folder}/{base_hex}_thumb.jpg"

    # Attempt Supabase Storage CDN upload in non-test environments
    if not settings.TESTING and settings.SUPABASE_URL and settings.SUPABASE_ANON_KEY:
        upload_url = f"{settings.SUPABASE_URL}/storage/v1/object/product-images/{obj_name}"
        headers = {
            "apikey": settings.SUPABASE_ANON_KEY,
            "Authorization": f"Bearer {settings.SUPABASE_ANON_KEY}",
            "Content-Type": "image/jpeg",
            "x-upsert": "true",
        }
        try:
            async with httpx.AsyncClient(timeout=15.0) as client:
                resp = await client.post(upload_url, content=normalized_bytes, headers=headers)
                if resp.status_code in (200, 201):
                    public_url = f"{PRODUCT_IMAGE_CDN_BASE}/{obj_name}"
                    return public_url, "supabase_upload"
                logger.warning("Supabase product image upload returned %s: %s", resp.status_code, resp.text)
        except Exception as exc:
            logger.warning("Supabase product image upload failed; falling back to local static storage: %s", exc)

    # Local fallback (offline dev / pytest / resilient storage)
    local_dir = os.path.join(UPLOAD_IMAGES_DIR, safe_folder)
    os.makedirs(local_dir, exist_ok=True)
    file_only = os.path.basename(obj_name)
    thumb_only = os.path.basename(thumb_obj_name)
    local_path = os.path.join(local_dir, file_only)
    thumb_path = os.path.join(local_dir, thumb_only)
    with open(local_path, "wb") as f:
        f.write(normalized_bytes)
    with open(thumb_path, "wb") as f:
        f.write(thumb_bytes)
    return f"/static/uploads/{safe_folder}/{file_only}", "local_upload"
