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
from typing import Any, Dict, List, Optional, Tuple

import httpx
from PIL import Image, UnidentifiedImageError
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
)


def _cdn_img(filename: str) -> str:
    return f"{PRODUCT_IMAGE_CDN_BASE}/{filename}"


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
        "id": "Snacks",
        "name_en": "Food & Snacks",
        "name_hi": "नाश्ता व स्नैक्स",
        "icon_key": "cookie",
        "image_url": _cdn_img("cat_biscuits.jpg"),
        "subcategories": ["Biscuits", "Instant Noodles", "Namkeen & Chips"],
        "sort_order": 50,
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
        "name_en": "Electronics & Electrical",
        "name_hi": "इलेक्ट्रॉनिक्स व बिजली",
        "icon_key": "lightbulb",
        "image_url": _cdn_img("cat_led_bulb.jpg"),
        "subcategories": ["LED Bulbs & Lighting", "Extension Boards"],
        "sort_order": 70,
    },
    {
        "id": "MobileAccessories",
        "name_en": "Mobile Accessories",
        "name_hi": "मोबाइल एक्सेसरीज़",
        "icon_key": "cable",
        "image_url": _cdn_img("cat_usb_cable.jpg"),
        "subcategories": ["Charging Cables", "Wall Chargers", "Earphones"],
        "sort_order": 80,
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
        "image_url": _cdn_img("cat_notebook.jpg"),
        "subcategories": ["Notebooks & Registers"],
        "sort_order": 130,
    },
]


MASTER_CATALOG_SEED: List[Dict[str, Any]] = [
    # --- Fresh Vegetables ---
    {
        "id": "cat_onion",
        "name_en": "Red Onion (Pyaz)",
        "name_hi": "लाल प्याज़",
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
        "name_en": "Fresh Local Potato (Aloo)",
        "name_hi": "ताज़ा देशी आलू",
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
        "name_en": "Desi Red Tomato (Tamatar)",
        "name_hi": "देशी लाल टमाटर",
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
        "name_en": "Fresh Green Chili & Coriander",
        "name_hi": "ताज़ा हरी मिर्च और धनिया",
        "category": "Vegetables",
        "subcategory": "Herbs & Chilies",
        "brand": "Farm Fresh",
        "variant": "250 g",
        "permitted_variants": ["100 g", "250 g", "500 g"],
        "sku_barcode": "GB-VEG-004",
        "default_unit": "250 g",
        "suggested_mrp": 20.0,
        "image_url": _cdn_img("cat_green_chili.jpg"),
        "tags": "chili,coriander,mirch,dhaniya",
        "aliases": "hari mirch,mirchi,dhaniya,green chilli,coriander,हरी मिर्च,धनिया",
    },
    {
        "id": "cat_ginger",
        "name_en": "Fresh Ginger (Adrak)",
        "name_hi": "ताज़ा अदरक",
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
    # --- Fresh Fruits ---
    {
        "id": "cat_banana",
        "name_en": "Fresh Ripe Banana (Kela)",
        "name_hi": "ताज़ा पका केला",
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
        "name_en": "Fresh Red Apple (Seb)",
        "name_hi": "ताज़ा लाल सेब",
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
        "name_en": "Fresh Cow Milk (Gaay Ka Doodh)",
        "name_hi": "ताज़ा गाय का दूध",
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
        "name_en": "Amul Taaza Full Cream Milk Pouch",
        "name_hi": "अमूल ताज़ा फुल क्रीम दूध पैक",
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
        "name_en": "Fresh Malai Paneer",
        "name_hi": "ताज़ा मलाई पनीर",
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
        "name_en": "Fresh Creamy Dahi (Curd)",
        "name_hi": "ताज़ा मलाईदार दही",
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
        "name_en": "Chakki Fresh Wheat Atta",
        "name_hi": "ताज़ा चक्की आटा",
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
        "aliases": "atta,aata,gehu aata,wheat flour,aashirvaad,आटा",
    },
    {
        "id": "cat_rice",
        "name_en": "Sonam & Basmati Rice (Chawal)",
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
        "name_en": "Kachhi Ghani Mustard Oil (Sarson Tel)",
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
        "name_en": "Desi Toor / Arhar Dal",
        "name_hi": "देशी अरहर (तुअर) दाल",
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
        "name_en": "Yellow Split Moong Dal",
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
        "name_en": "Tata Iodized Salt (Namak)",
        "name_hi": "टाटा आयोडीन नमक",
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
        "name_en": "Pure Refined White Sugar (Cheeni)",
        "name_hi": "सफ़ेद चीनी (शक्कर)",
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
        "name_en": "Tata Tea Gold Assam Chai Patti",
        "name_hi": "असम चायपत्ती 250 ग्राम",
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
        "name_en": "Pure Turmeric Powder (Haldi)",
        "name_hi": "शुद्ध हल्दी पाउडर",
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
        "name_en": "Whole Cumin Seeds (Sabut Jeera)",
        "name_hi": "साबुत जीरा",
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
    # --- Food & Snacks ---
    {
        "id": "cat_biscuits",
        "name_en": "Parle-G Glucose Biscuits",
        "name_hi": "पारले-जी ग्लूकोज़ बिस्कुट",
        "category": "Snacks",
        "subcategory": "Biscuits",
        "brand": "Parle",
        "variant": "250 g",
        "permitted_variants": ["70 g", "130 g", "250 g"],
        "sku_barcode": "8901719110014",
        "default_unit": "1 pack (250g)",
        "suggested_mrp": 25.0,
        "image_url": _cdn_img("cat_biscuits.jpg"),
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
        "name_en": "Chandan Agarbatti Incense Sticks",
        "name_hi": "चंदन अगरबत्ती पूजा पैक",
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
        "name_en": "Terracotta Clay Earthen Diya Set",
        "name_hi": "मिट्टी के पूजा दीपक (सेट)",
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
        "aliases": "diya,deepak,mitti diya,clay lamp,puja,pooja,दीपक,दिया",
    },
    # --- Electronics & Electrical ---
    {
        "id": "cat_led_bulb",
        "name_en": "Philips 9W LED Energy Saver Bulb",
        "name_hi": "फिलिप्स 9 वॉट एलईडी बल्ब",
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
        "name_en": "4-Socket Surge Extension Power Board",
        "name_hi": "4-सॉकेट बिजली एक्सटेंशन बोर्ड",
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
        "name_en": "Braided USB Type-C Fast Charging Cable",
        "name_hi": "फास्ट टाइप-सी मोबाइल चार्जिंग केबल",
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
        "name_en": "20W Fast USB Mobile Wall Charger",
        "name_hi": "20W फास्ट मोबाइल चार्जर एडॉप्टर",
        "category": "MobileAccessories",
        "subcategory": "Wall Chargers",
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
        "name_en": "Wired 3.5mm Earphones with Mic",
        "name_hi": "माइक के साथ वायर्ड ईयरफोन",
        "category": "MobileAccessories",
        "subcategory": "Earphones",
        "brand": "boAt",
        "variant": "3.5mm Jack",
        "permitted_variants": ["3.5mm Jack", "Type-C Audio"],
        "sku_barcode": "8904130890112",
        "default_unit": "1 piece",
        "suggested_mrp": 299.0,
        "image_url": _cdn_img("cat_earphones.jpg"),
        "tags": "earphone,headphones,mobile,audio",
        "aliases": "earphone,earphones,headphone,lead,handsfree,ईयरफोन",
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
        "name_en": "Natural Bathing Soap Bar",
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
        "name_en": "Gala Natural Phool Jhadu Broom",
        "name_hi": "फूल झाड़ू (सफ़ाई झाड़ू)",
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
        "image_url": _cdn_img("cat_notebook.jpg"),
        "tags": "notebook,copy,stationery,school",
        "aliases": "copy,kopi,notebook,register,classmate,book,कॉपी,किताब",
    },
]


HINGLISH_SYNONYM_GROUPS: List[Tuple[str, ...]] = [
    ("onion", "pyaz", "pyaaz", "piyaz", "kanda", "प्याज", "प्याज़"),
    ("potato", "potatoes", "aloo", "alu", "aalu", "आलू"),
    ("tomato", "tomatoes", "tamatar", "टमाटर"),
    ("chili", "chilli", "mirch", "mirchi", "dhaniya", "coriander", "मिर्च", "धनिया"),
    ("ginger", "adrak", "अदरक"),
    ("banana", "kela", "keela", "केला"),
    ("apple", "apples", "seb", "sev", "सेब"),
    ("milk", "doodh", "dudh", "amul", "sudha", "दूध"),
    ("paneer", "panir", "पनीर"),
    ("curd", "dahi", "yogurt", "दही"),
    ("atta", "aata", "wheat", "flour", "gehu", "aashirvaad", "आटा"),
    ("rice", "chawal", "sonam", "basmati", "चावल"),
    ("mustard", "oil", "tel", "sarson", "सरसों", "तेल"),
    ("dal", "daal", "arhar", "toor", "moong", "mung", "दाल", "अरहर"),
    ("salt", "namak", "tata", "नमक"),
    ("sugar", "cheeni", "chini", "shakkar", "चीनी"),
    ("tea", "chai", "chaipatti", "चाय"),
    ("turmeric", "haldi", "हल्दी"),
    ("cumin", "jeera", "jira", "जीरा"),
    ("biscuit", "biscuits", "parle", "बिस्कुट"),
    ("noodles", "maggi", "maggie", "मैगी"),
    ("namkeen", "bhujia", "haldiram", "नमकीन"),
    ("agarbatti", "dhoop", "incense", "pooja", "puja", "अगरबत्ती", "पूजा"),
    ("diya", "deepak", "clay", "lamp", "pooja", "puja", "दीपक", "दिया"),
    ("bulb", "led", "philips", "9w", "12w", "light", "बल्ब"),
    ("extension", "board", "socket", "plug", "anchor", "बोर्ड"),
    ("cable", "charger", "usb", "type-c", "type", "adapter", "earphone", "केबल", "चार्जर", "ईयरफोन"),
    ("colgate", "toothpaste", "paste", "manjan", "कोलगेट", "टूथपेस्ट"),
    ("soap", "sabun", "dettol", "साबुन"),
    ("hair", "coconut", "parachute", "नारियल"),
    ("detergent", "surf", "excel", "ghadi", "सर्फ", "डिटर्जेंट"),
    ("dishwash", "vim", "bartan", "बर्तन"),
    ("broom", "jhadu", "jhaadu", "gala", "झाड़ू"),
    ("notebook", "copy", "kopi", "classmate", "कॉपी"),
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


def serialize_category(cat: Category) -> Dict[str, Any]:
    return {
        "id": cat.id,
        "name_en": cat.name_en,
        "name_hi": cat.name_hi,
        "icon_key": cat.icon_key or "category",
        "image_url": cat.image_url,
        "subcategories": parse_variants(cat.subcategories),
        "sort_order": cat.sort_order or 100,
        "is_active": bool(cat.is_active),
    }


def serialize_global_catalog_item(item: GlobalCatalogItem) -> Dict[str, Any]:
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
        "image_url": item.image_url or "",
        "tags": item.tags,
        "aliases": getattr(item, "aliases", None),
        "image_verified": bool(getattr(item, "image_verified", True)) and bool((item.image_url or "").strip()),
        "image_source": getattr(item, "image_source", None) or "master_catalog",
        "is_active": bool(getattr(item, "is_active", True)),
    }


def serialize_store_product(p: StoreProduct) -> Dict[str, Any]:
    gitem = p.global_item if "global_item" in p.__dict__ else None
    name_en = p.custom_name_en or (gitem.name_en if gitem else "Product")
    name_hi = p.custom_name_hi or (gitem.name_hi if gitem else "उत्पाद")
    image_url = (p.image_url or "").strip()
    if is_legacy_bad_image_url(image_url) and gitem and (gitem.image_url or "").strip():
        if not is_legacy_bad_image_url(gitem.image_url):
            image_url = gitem.image_url.strip()

    image_status = getattr(p, "image_status", None) or (
        "VERIFIED" if image_url and not is_legacy_bad_image_url(image_url) else "MISSING_IMAGE"
    )
    if not image_url:
        image_status = "MISSING_IMAGE"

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
        "unit": p.unit,
        "price": p.customer_price or p.price,
        "mrp": p.mrp,
        "vendor_price": p.vendor_price or p.price,
        "customer_price": p.customer_price or p.price,
        "item_margin": p.item_margin or 0.0,
        "image_url": image_url,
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
    if name_en_l.startswith(q) or name_hi_l.startswith(q) or brand_l.startswith(q):
        return 90
    if q in name_en_l or q in name_hi_l or q in brand_l:
        return 80
    if q in hay:
        return 70

    expanded_tokens = _expand_query_tokens(q)
    raw_tokens = [t for t in re.split(r"\s+", q) if t]
    # Direct raw tokens have higher priority than synonym matches
    direct_hits = sum(1 for t in raw_tokens if t in hay)
    syn_hits = sum(1 for t in expanded_tokens if t in hay)
    if direct_hits > 0:
        return 50 + min(direct_hits * 10, 20)
    if syn_hits > 0:
        return 30 + min(syn_hits * 5, 15)
    return 0


async def ensure_categories_and_catalog_seeded(session) -> None:
    """
    Idempotently seeds Categories and Master Catalog items without disturbing existing
    approved vendor prices, quantities, or admin-customized non-broken image URLs.
    """
    # 1. Seed default categories (insert only missing IDs)
    cat_res = await session.execute(select(Category))
    existing_cats = {c.id: c for c in cat_res.scalars().all()}
    for cdata in DEFAULT_CATEGORIES:
        if cdata["id"] not in existing_cats:
            session.add(
                Category(
                    id=cdata["id"],
                    name_en=cdata["name_en"],
                    name_hi=cdata["name_hi"],
                    icon_key=cdata["icon_key"],
                    image_url=cdata["image_url"],
                    subcategories=json.dumps(cdata["subcategories"], ensure_ascii=False),
                    sort_order=cdata["sort_order"],
                    is_active=True,
                )
            )
        else:
            existing = existing_cats[cdata["id"]]
            if not existing.image_url or is_legacy_bad_image_url(existing.image_url):
                existing.image_url = cdata["image_url"]
            if not existing.subcategories:
                existing.subcategories = json.dumps(cdata["subcategories"], ensure_ascii=False)

    # 2. Seed/upgrade global catalog rows cleanly
    g_res = await session.execute(select(GlobalCatalogItem))
    existing_global = {g.id: g for g in g_res.scalars().all()}
    repaired_urls: Dict[str, str] = {}

    for m in MASTER_CATALOG_SEED:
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
            # Upgrade legacy Unsplash/broken images ONLY; preserve custom Admin/Supabase/local uploads
            is_old_unsplash = "images.unsplash.com/" in (row.image_url or "")
            if is_legacy_bad_image_url(row.image_url) or is_old_unsplash:
                row.image_url = m["image_url"]
                row.image_verified = True
                row.image_source = "master_catalog"
            repaired_urls[mid] = row.image_url

    # Any extra legacy GlobalCatalogItem rows not in curated seed (e.g. cat_toothpaste / cat_chana_dal):
    # fix exact Colgate match or clear broken/404 URLs honestly so Admin image-issues flags them
    for gid, row in existing_global.items():
        if gid in repaired_urls:
            continue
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

    # 3. Repair legacy broken/wrong URLs on store_products without touching price/stock
    sp_res = await session.execute(select(StoreProduct))
    for sp in sp_res.scalars().all():
        if sp.global_product_id and sp.global_product_id in repaired_urls:
            if is_legacy_bad_image_url(sp.image_url) or "images.unsplash.com/" in (sp.image_url or ""):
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


async def validate_and_store_product_image(
    raw_bytes: bytes,
    folder: str = "vendors",
    filename_hint: str = "product.jpg",
) -> Tuple[str, str]:
    """
    Validates uploaded image bytes using Pillow (max 5 MB, genuine raster image),
    re-encodes safely as compressed RGB JPEG, uploads to Supabase Storage public bucket
    'product-images' when configured, or falls back cleanly to local /static/uploads/.
    Returns (public_or_static_url, image_source).
    """
    if not raw_bytes:
        raise ValueError("Image file is empty")
    if len(raw_bytes) > 5 * 1024 * 1024:
        raise ValueError("Image size must not exceed 5 MB")

    try:
        with Image.open(io.BytesIO(raw_bytes)) as img:
            img.verify()
        with Image.open(io.BytesIO(raw_bytes)) as img:
            if img.format not in ("JPEG", "PNG", "WEBP", "MPO"):
                raise ValueError(f"Unsupported image format '{img.format}'. Use JPG, PNG, or WEBP.")
            rgb = img.convert("RGB")
            rgb.thumbnail((1024, 1024), Image.Resampling.LANCZOS)
            out_buf = io.BytesIO()
            rgb.save(out_buf, format="JPEG", quality=88, optimize=True)
            normalized_bytes = out_buf.getvalue()
    except (UnidentifiedImageError, OSError) as exc:
        raise ValueError(f"Invalid or corrupted image file: {exc}") from exc

    safe_folder = re.sub(r"[^a-zA-Z0-9_-]", "", folder) or "uploads"
    obj_name = f"{safe_folder}/{uuid.uuid4().hex}.jpg"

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
    local_path = os.path.join(local_dir, file_only)
    with open(local_path, "wb") as f:
        f.write(normalized_bytes)
    return f"/static/uploads/{safe_folder}/{file_only}", "local_upload"
