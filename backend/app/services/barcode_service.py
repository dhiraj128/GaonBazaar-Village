"""
Free ₹0 3-tier barcode resolution service for Apna GaonBazaar.

Tier 1: Supabase `global_catalog` (normalized barcode index, cached Supabase Storage URL).
Tier 2: Free open databases only (Open Food Facts, Open Beauty Facts, Open Products Facts)
        with clean User-Agent, short per-source timeouts (~3.5s), and partial-field merging.
Tier 3: Download & validate image (HTTP 200, real image bytes, reject tiny icons), resize & pad
        onto a square 512x512 white canvas (WebP), upload to Supabase Storage `global-catalog`
        bucket (or local static fallback in tests/offline dev), and persist into `global_catalog`.

Zero paid APIs. Zero marketplace scraping.
Strictly omits vendor-private pricing/markup fields from lookup outputs.
"""
from __future__ import annotations

import io
import json
import logging
import os
import re
import uuid
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional, Tuple

import httpx
from sqlalchemy import or_
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.future import select

from app.core.config import settings
from app.models.base import GlobalCatalogItem

logger = logging.getLogger("gaonbazaar.barcode")

USER_AGENT = "ApnaGaonBazaar/1.0 (https://www.apnagaonbazaar.in; contact@apnagaonbazaar.in)"
CATALOG_STORAGE_BUCKET = (getattr(settings, "SUPABASE_CATALOG_BUCKET", None) or "global-catalog").strip()
LOCAL_CATALOG_CACHE_DIR = os.path.join(
    os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))),
    "static",
    "uploads",
    "global_catalog",
)

OPEN_BARCODE_SOURCES = (
    ("openfoodfacts", "https://world.openfoodfacts.org/api/v2/product/{code}.json", "Grocery"),
    ("openbeautyfacts", "https://world.openbeautyfacts.org/api/v2/product/{code}.json", "PersonalCare"),
    ("openproductsfacts", "https://world.openproductsfacts.org/api/v2/product/{code}.json", "Household"),
)

_PRESERVE_ACRONYMS = {
    "usb", "led", "tv", "spf", "otc", "gm", "mdh", "itc", "hul", "lg", "hp", "mi", "hd", "4k", "5g", "2g", "4g", "ac", "dc",
}
_LOWER_UNITS = {"g", "kg", "mg", "ml", "ltr", "l", "pc", "pcs", "pack"}


def normalize_barcode(raw: Optional[str]) -> str:
    """Strip spaces, dashes, and non-digit characters for canonical numeric barcode keys."""
    if not raw:
        return ""
    return re.sub(r"\D+", "", str(raw).strip())


def barcode_lookup_variants(raw: Optional[str]) -> List[str]:
    """
    Generate ordered unique lookup variants across EAN-13, UPC-A (12 <-> leading-0 13),
    EAN-8, and alphanumeric legacy internal SKUs (e.g., GB-DRY-001).
    """
    text_clean = "".join(ch for ch in (raw or "").strip() if ch.isalnum() or ch in ("-", "_"))
    digits = normalize_barcode(raw)
    out: List[str] = []

    def _add(val: str) -> None:
        v = val.strip()
        if v and v not in out:
            out.append(v)

    if digits:
        _add(digits)
        if len(digits) == 12:
            _add("0" + digits)  # UPC-A -> EAN-13
        elif len(digits) == 13 and digits.startswith("0"):
            _add(digits[1:])  # EAN-13 -> UPC-A
        elif len(digits) == 14 and digits.startswith("0"):
            _add(digits[1:])
            if digits.startswith("00"):
                _add(digits[2:])
        if len(digits) == 8:
            _add(digits)
        stripped = digits.lstrip("0")
        if len(stripped) >= 8:
            _add(stripped)
    if text_clean and text_clean != digits:
        _add(text_clean)
    return out


def format_pack_size(raw_unit: Optional[str]) -> str:
    """
    Normalize pack size into clean rural-friendly display format:
    e.g., '22g' -> '1 pack (22 g)', '500 g' -> '1 pack (500 g)', '' -> '1 pack'.
    Preserves compound labels like '1 pack (22 g)' or '1 kg' cleanly.
    """
    s = re.sub(r"\s+", " ", (raw_unit or "").strip())
    if not s or s.lower() in ("1 unit", "unit", "unknown", "n/a", "-"):
        return "1 pack"
    if re.match(r"^1\s*pack\s*\(.+\)$", s, re.I):
        inner = re.search(r"\((.+)\)", s)
        return f"1 pack ({inner.group(1).strip()})" if inner else "1 pack"
    if s.lower() in ("1 pack", "1 pkt", "1 packet", "pack", "packet"):
        return "1 pack"
    # Normalize compact metric weights/volumes like "22g", "500ml", "1.5L", "1kg"
    m = re.match(r"^(\d+(?:\.\d+)?)\s*(kg|g|gm|gms|grams?|mg|ml|l|ltr|litre|liters?|pcs?|pieces?|pack|packets?)$", s, re.I)
    if m:
        num = m.group(1)
        u = m.group(2).lower()
        if u in ("g", "gm", "gms", "gram", "grams"):
            unit_norm = "g"
        elif u in ("kg",):
            unit_norm = "kg"
        elif u in ("mg",):
            unit_norm = "mg"
        elif u in ("ml",):
            unit_norm = "ml"
        elif u in ("l", "ltr", "litre", "liter", "litres", "liters"):
            unit_norm = "L"
        elif u in ("pc", "pcs", "piece", "pieces"):
            return f"{num} pc" if num == "1" else f"{num} pcs"
        else:
            return f"{num} pack" if num == "1" else f"{num} packs"
        if num == "1" and unit_norm in ("kg", "L"):
            return f"1 {unit_norm}"
        return f"1 pack ({num} {unit_norm})"
    return s[:48]


def clean_product_title(raw: Optional[str], brand: Optional[str] = None) -> str:
    """Clean messy casing/extra whitespace into a canonical retail title."""
    txt = re.sub(r"\s+", " ", (raw or "").strip())
    if not txt:
        return ""
    tokens = txt.split(" ")
    cleaned: List[str] = []
    for tok in tokens:
        low = tok.lower().strip(",.;:-")
        if low in _PRESERVE_ACRONYMS:
            cleaned.append(low.upper())
        elif low in _LOWER_UNITS and cleaned and any(ch.isdigit() for ch in cleaned[-1]):
            cleaned.append("L" if low == "l" else low)
        elif re.match(r"^\d+(?:\.\d+)?(g|kg|ml|l|mg|w|v)$", low):
            m = re.match(r"^(\d+(?:\.\d+)?)(g|kg|ml|l|mg|w|v)$", low)
            if m:
                u = m.group(2)
                cleaned.append(f"{m.group(1)}{'L' if u == 'l' else u.upper() if u in ('w', 'v') else u}")
        elif tok.isupper() and len(tok) > 2:
            cleaned.append(tok.title())
        elif tok.islower():
            cleaned.append(tok.capitalize())
        else:
            cleaned.append(tok)
    title = " ".join(cleaned).strip()
    if brand:
        clean_b = re.sub(r"\s+", " ", brand.strip()).split(",")[0].strip()
        if clean_b and clean_b.lower() not in title.lower():
            title = f"{clean_product_title(clean_b)} {title}".strip()
    return title[:120]


def _extract_category_from_off_tags(tags: Any, fallback_cat: str) -> str:
    joined = " ".join(str(t).lower() for t in (tags if isinstance(tags, list) else []) if t)
    if any(k in joined for k in ("biscuit", "cookie", "snack", "chip", "namkeen", "crisps", "chocolate", "noodle", "candy")):
        return "Snacks"
    if any(k in joined for k in ("milk", "dairy", "butter", "cheese", "paneer", "curd", "yogurt", "ghee", "beverage", "juice", "soda", "soft-drink")):
        return "Dairy"
    if any(k in joined for k in ("shampoo", "soap", "toothpaste", "face-wash", "skincare", "personal-care", "deodorant", "hair-oil")):
        return "PersonalCare"
    if any(k in joined for k in ("cosmetic", "makeup", "cream", "lipstick", "serum", "kajal", "sunscreen")):
        return "Beauty"
    if any(k in joined for k in ("detergent", "cleaner", "dishwash", "bleach", "toilet")):
        return "Cleaning"
    return fallback_cat


_REJECT_IMAGE_MARKERS = (
    "nutrition",
    "ingredients",
    "packaging",
    "back_en",
    "back_hi",
    "back_fr",
    "nutr_",
    "ingr_",
    "/back.",
    "_back.",
    "-back.",
)


def select_open_db_front_image_url(prod: Dict[str, Any]) -> str:
    """
    Strictly selects a high-resolution front-of-pack product image from Open Food /
    Beauty / Products Facts payloads. NEVER falls back to nutrition, ingredients,
    packaging, or back-panel photos.
    """
    if not isinstance(prod, dict):
        return ""

    def _is_usable_front_url(raw: Any) -> bool:
        if not isinstance(raw, str):
            return False
        u = raw.strip()
        if not u.startswith("https://"):
            return False
        low = u.lower()
        return not any(tok in low for tok in _REJECT_IMAGE_MARKERS)

    # 1. Highest-resolution front display image (prefer EN, HI, then any language)
    selected = prod.get("selected_images")
    if isinstance(selected, dict):
        front = selected.get("front")
        if isinstance(front, dict):
            display = front.get("display")
            if isinstance(display, dict):
                for lang in ("en", "hi"):
                    cand = display.get(lang)
                    if _is_usable_front_url(cand):
                        return cand.strip()
                for cand in display.values():
                    if _is_usable_front_url(cand):
                        return cand.strip()

    # 2. Explicit front-of-pack fields only
    for key in ("image_front_url", "image_front_small_url"):
        cand = prod.get(key)
        if _is_usable_front_url(cand):
            return cand.strip()

    # 3. Last resort: only accept generic image_url if its filename explicitly indicates front pack
    generic = prod.get("image_url")
    if _is_usable_front_url(generic) and "front" in str(generic).lower():
        return str(generic).strip()
    return ""


def _parse_open_db_product(src_name: str, data: Any, fallback_cat: str) -> Optional[Dict[str, Any]]:
    if not isinstance(data, dict) or data.get("status") != 1:
        return None
    prod = data.get("product")
    if not isinstance(prod, dict):
        return None
    raw_name = (
        prod.get("product_name_en")
        or prod.get("product_name")
        or prod.get("generic_name_en")
        or prod.get("generic_name")
        or ""
    ).strip()
    raw_brand = (prod.get("brands") or "").split(",")[0].strip() or None
    brand = clean_product_title(raw_brand) if raw_brand else None
    name_en = clean_product_title(raw_name, brand=brand) if raw_name else ""
    raw_qty = (prod.get("quantity") or prod.get("serving_size") or "").strip()
    pack_size = format_pack_size(raw_qty) if raw_qty else ""
    img_url = select_open_db_front_image_url(prod)
    cat = _extract_category_from_off_tags(prod.get("categories_tags"), fallback_cat)
    if not (name_en or img_url or pack_size):
        return None
    return {
        "source": src_name,
        "name_en": name_en,
        "brand": brand,
        "category": cat,
        "pack_size": pack_size,
        "image_url": img_url,
    }


async def lookup_open_barcode_databases(
    barcode: str,
    http_client: Optional[httpx.AsyncClient] = None,
    allow_in_testing: bool = False,
) -> Optional[Dict[str, Any]]:
    """
    Tier 2 free open-database fallback: Open Food Facts, Open Beauty Facts, Open Products Facts.
    Checks normalized barcode variants and merges partial fields cleanly across sources.
    """
    if settings.TESTING and not allow_in_testing and http_client is None:
        return None
    variants = [v for v in barcode_lookup_variants(barcode) if v.isdigit() and 8 <= len(v) <= 14]
    if not variants:
        return None

    merged: Dict[str, Any] = {
        "sources_hit": [],
        "name_en": "",
        "brand": None,
        "category": "Grocery",
        "pack_size": "",
        "image_url": "",
    }
    headers = {"User-Agent": USER_AGENT}
    owns_client = http_client is None
    client = http_client or httpx.AsyncClient(timeout=3.5, headers=headers)
    try:
        for src_name, url_tpl, fallback_cat in OPEN_BARCODE_SOURCES:
            for code in variants:
                url = url_tpl.format(code=code)
                try:
                    resp = await client.get(url, headers=headers, timeout=3.5)
                    if resp.status_code != 200:
                        continue
                    parsed = _parse_open_db_product(src_name, resp.json(), fallback_cat)
                    if not parsed:
                        continue
                    if src_name not in merged["sources_hit"]:
                        merged["sources_hit"].append(src_name)
                    if not merged["name_en"] and parsed["name_en"]:
                        merged["name_en"] = parsed["name_en"]
                        merged["category"] = parsed["category"]
                    if not merged["brand"] and parsed["brand"]:
                        merged["brand"] = parsed["brand"]
                    if not merged["pack_size"] and parsed["pack_size"]:
                        merged["pack_size"] = parsed["pack_size"]
                    if not merged["image_url"] and parsed["image_url"]:
                        merged["image_url"] = parsed["image_url"]
                    break  # Found hit on this source; move to next only if fields still missing
                except Exception:
                    continue
            if merged["name_en"] and merged["pack_size"] and merged["image_url"]:
                break
    finally:
        if owns_client:
            await client.aclose()

    if not merged["name_en"]:
        return None
    if not merged["pack_size"]:
        merged["pack_size"] = "1 pack"
    merged["source"] = ",".join(merged["sources_hit"]) or "open_db"
    return merged


def make_square_white_webp(
    raw_bytes: bytes,
    size: int = 512,
    *,
    enforce_min_dim: int = 0,
    max_aspect_ratio: float = 3.0,
    check_sharpness: bool = False,
    padding_pct: float = 0.10,
    quality: int = 88,
) -> bytes:
    """
    Delegates to catalog_service.format_studio_product_webp so backend auto-caching
    and Admin Photo Studio share one uniform 512x512 pure #FFFFFF WebP framing pipeline.
    """
    from app.services.catalog_service import format_studio_product_webp

    return format_studio_product_webp(
        raw_bytes,
        size=size,
        padding_pct=padding_pct,
        quality=quality,
        enforce_min_dim=enforce_min_dim,
        max_aspect_ratio=max_aspect_ratio,
        check_sharpness=check_sharpness,
    )


def _supabase_storage_write_key() -> str:
    return (
        getattr(settings, "SUPABASE_SERVICE_ROLE_KEY", None)
        or os.getenv("SUPABASE_SERVICE_ROLE_KEY")
        or getattr(settings, "SUPABASE_ANON_KEY", None)
        or ""
    ).strip()


async def upload_bytes_to_catalog_storage(
    webp_bytes: bytes,
    barcode_norm: str,
    http_client: Optional[httpx.AsyncClient] = None,
    allow_in_testing: bool = False,
) -> Tuple[str, str]:
    """
    Uploads normalized 512x512 WebP bytes to Supabase Storage `global-catalog` bucket
    (public read, service-role write). Falls back to `product-images/global-catalog/`
    if the bucket does not yet exist, or local static dir in tests/offline dev.
    """
    safe_key = re.sub(r"[^a-zA-Z0-9_-]", "", barcode_norm) or uuid.uuid4().hex
    obj_name = f"{safe_key}.webp"
    write_key = _supabase_storage_write_key()
    supa_url = (getattr(settings, "SUPABASE_URL", None) or "").rstrip("/")

    if (not settings.TESTING or allow_in_testing) and supa_url and write_key:
        headers = {
            "apikey": write_key,
            "Authorization": f"Bearer {write_key}",
            "Content-Type": "image/webp",
            "x-upsert": "true",
        }
        owns_client = http_client is None
        client = http_client or httpx.AsyncClient(timeout=15.0)
        try:
            for bucket, path_key in (
                (CATALOG_STORAGE_BUCKET, obj_name),
                ("product-images", f"global-catalog/{obj_name}"),
            ):
                up_url = f"{supa_url}/storage/v1/object/{bucket}/{path_key}"
                try:
                    resp = await client.post(up_url, content=webp_bytes, headers=headers, timeout=15.0)
                    if resp.status_code in (200, 201):
                        pub_url = f"{supa_url}/storage/v1/object/public/{bucket}/{path_key}"
                        return pub_url, f"supabase_{bucket}"
                    logger.warning("Storage upload to %s/%s returned %s", bucket, path_key, resp.status_code)
                except Exception as exc:
                    logger.warning("Storage upload to %s failed: %s", bucket, exc)
        finally:
            if owns_client:
                await client.aclose()

    os.makedirs(LOCAL_CATALOG_CACHE_DIR, exist_ok=True)
    local_path = os.path.join(LOCAL_CATALOG_CACHE_DIR, obj_name)
    with open(local_path, "wb") as f:
        f.write(webp_bytes)
    return f"/static/uploads/global_catalog/{obj_name}", "local_catalog_cache"


async def download_and_cache_catalog_image(
    image_url: str,
    barcode_norm: str,
    http_client: Optional[httpx.AsyncClient] = None,
    allow_in_testing: bool = False,
) -> Optional[str]:
    """
    Tier 3 image caching: downloads external image URL, validates HTTP 200 & real image bytes,
    squares/pads to 512x512 white WebP, and uploads to Supabase Storage `global-catalog`.
    Returns cached public URL or None on failure.
    """
    clean_url = (image_url or "").strip()
    if not clean_url.startswith(("https://", "http://")):
        return None
    if settings.TESTING and not allow_in_testing and http_client is None:
        return None
    owns_client = http_client is None
    client = http_client or httpx.AsyncClient(timeout=8.0, headers={"User-Agent": USER_AGENT}, follow_redirects=True)
    try:
        resp = await client.get(clean_url, headers={"User-Agent": USER_AGENT}, timeout=8.0)
        if resp.status_code != 200:
            return None
        ctype = (resp.headers.get("content-type") or "").lower().split(";", 1)[0].strip()
        if ctype not in ("image/jpeg", "image/jpg", "image/png", "image/webp"):
            return None
        webp_bytes = make_square_white_webp(
            resp.content,
            size=512,
            enforce_min_dim=350,
            max_aspect_ratio=3.0,
            check_sharpness=True,
            padding_pct=0.10,
            quality=88,
        )
        cached_url, _src = await upload_bytes_to_catalog_storage(
            webp_bytes,
            barcode_norm,
            http_client=client,
            allow_in_testing=allow_in_testing,
        )
        return cached_url
    except Exception as exc:
        logger.warning("Failed caching catalog image for %s (%s): %s", barcode_norm, clean_url[:80], exc)
        return None
    finally:
        if owns_client:
            await client.aclose()


def _is_cached_storage_url(url: Optional[str]) -> bool:
    u = (url or "").strip().lower()
    if not u:
        return False
    return ("supabase.co/storage/v1/object/public/" in u) or u.startswith("/static/uploads/global_catalog/") or u.startswith("/product-images/")


def _strip_private_keys_from_catalog_payload(d: Dict[str, Any]) -> Dict[str, Any]:
    for k in ("platform_markup", "admin_markup_override", "effective_markup", "display_price", "customer_price", "item_margin", "review_reason"):
        d.pop(k, None)
    return d


def serialize_catalog_barcode_match(gitem: GlobalCatalogItem) -> Dict[str, Any]:
    """Vendor-safe canonical global_catalog barcode match payload (zero markup/display_price fields)."""
    from app.services.catalog_service import serialize_global_catalog_item

    base = _strip_private_keys_from_catalog_payload(serialize_global_catalog_item(gitem))
    pack = format_pack_size(getattr(gitem, "pack_size", None) or gitem.default_unit or gitem.variant)
    ref_mrp = float(gitem.suggested_mrp) if (gitem.suggested_mrp and float(gitem.suggested_mrp) > 0) else None
    base.update({
        "sku_barcode": getattr(gitem, "sku_barcode_normalized", None) or gitem.sku_barcode,
        "sku_barcode_normalized": getattr(gitem, "sku_barcode_normalized", None) or normalize_barcode(gitem.sku_barcode),
        "category_key": gitem.category,
        "pack_size": pack,
        "unit_label": pack,
        "default_unit": pack,
        "reference_mrp": ref_mrp,
        "suggested_mrp": ref_mrp or 0.0,
        "is_catalog_verified": bool(getattr(gitem, "is_catalog_verified", False) or gitem.image_verified),
        "barcode_source": getattr(gitem, "barcode_source", None) or getattr(gitem, "image_source", None),
    })
    return base


async def resolve_barcode_3tier(
    db: AsyncSession,
    raw_barcode: str,
    *,
    http_client: Optional[httpx.AsyncClient] = None,
    allow_external_in_testing: bool = False,
) -> Tuple[Optional[Dict[str, Any]], int]:
    """
    Executes the ₹0 3-tier barcode lookup chain:
    - Tier 1: Supabase `global_catalog` lookup across normalized barcode variants.
    - Tier 2: Free open DB fallback (OFF, OBF, OPF) only when Tier 1 misses or lacks name/image/weight.
    - Tier 3: Downloads & square-pads usable image to Supabase Storage `global-catalog` bucket
              and upserts the verified row into `global_catalog`.
    Returns (catalog_match_dict_or_None, tier_hit_int).
    """
    norm_bc = normalize_barcode(raw_barcode)
    variants = barcode_lookup_variants(raw_barcode)
    if not variants:
        return None, 0

    filters = [GlobalCatalogItem.sku_barcode.in_(variants)]
    if norm_bc:
        filters.append(GlobalCatalogItem.sku_barcode_normalized.in_(variants))
        filters.append(GlobalCatalogItem.sku_barcode_normalized == norm_bc)

    gc_res = await db.execute(
        select(GlobalCatalogItem).where(
            or_(*filters),
            or_(GlobalCatalogItem.is_active == True, GlobalCatalogItem.is_active.is_(None)),
        )
    )
    gitem = gc_res.scalars().first()

    # Tier 1 check: complete verified row with cached image
    if gitem is not None:
        has_name = bool((gitem.name_en or "").strip())
        has_cached_img = _is_cached_storage_url(gitem.image_url)
        has_pack = bool((getattr(gitem, "pack_size", None) or gitem.default_unit or "").strip())
        if has_name and has_cached_img and has_pack:
            return serialize_catalog_barcode_match(gitem), 1

    # Tier 2: open DB fallback if missing item or missing fields
    ext_data = None
    if norm_bc and 8 <= len(norm_bc) <= 14:
        ext_data = await lookup_open_barcode_databases(
            norm_bc,
            http_client=http_client,
            allow_in_testing=allow_external_in_testing,
        )

    if ext_data is None:
        if gitem is not None:
            # If existing row still points at raw external URL, attempt Tier 3 cache once
            if (gitem.image_url or "").startswith("https://") and not _is_cached_storage_url(gitem.image_url):
                cached = await download_and_cache_catalog_image(
                    gitem.image_url,
                    norm_bc or gitem.id,
                    http_client=http_client,
                    allow_in_testing=allow_external_in_testing,
                )
                if cached:
                    gitem.image_url = cached
                    # Auto-fetched external images require Admin studio review before marking verified
                    gitem.image_verified = False
                    gitem.is_catalog_verified = False
                    gitem.image_source = "external_needs_review"
                    gitem.image_cached_at = datetime.now(timezone.utc)
                    await db.commit()
                    await db.refresh(gitem)
                    return serialize_catalog_barcode_match(gitem), 3
            return serialize_catalog_barcode_match(gitem), 1
        return None, 0

    # Tier 3: cache image into Supabase Storage global-catalog & upsert GlobalCatalogItem
    cached_img_url = ""
    if ext_data.get("image_url"):
        cached_img_url = await download_and_cache_catalog_image(
            ext_data["image_url"],
            norm_bc,
            http_client=http_client,
            allow_in_testing=allow_external_in_testing,
        ) or ""

    from app.services.catalog_service import translate_product_name

    canon_name_en = ext_data["name_en"]
    canon_name_hi = translate_product_name(canon_name_en, source_lang="en").get("name_hi") or canon_name_en
    canon_pack = format_pack_size(ext_data.get("pack_size"))
    canon_cat = ext_data.get("category") or "Grocery"
    canon_brand = ext_data.get("brand")
    now_utc = datetime.now(timezone.utc)

    if gitem is not None:
        if not (gitem.name_en or "").strip() or (gitem.name_en or "").islower():
            gitem.name_en = canon_name_en
            gitem.name_hi = canon_name_hi
        if not gitem.brand and canon_brand:
            gitem.brand = canon_brand
        if not (getattr(gitem, "pack_size", None) or "").strip() or (gitem.default_unit or "").strip().lower() in ("", "1 unit"):
            gitem.pack_size = canon_pack
            gitem.default_unit = canon_pack
            gitem.variant = canon_pack
        if norm_bc and not getattr(gitem, "sku_barcode_normalized", None):
            gitem.sku_barcode_normalized = norm_bc
        if cached_img_url and not _is_cached_storage_url(gitem.image_url):
            gitem.image_url = cached_img_url
            gitem.image_verified = False
            gitem.image_source = "external_needs_review"
            gitem.image_cached_at = now_utc
        gitem.is_catalog_verified = bool(gitem.image_verified)
        gitem.barcode_source = ext_data["source"]
        await db.commit()
        await db.refresh(gitem)
        return serialize_catalog_barcode_match(gitem), (3 if cached_img_url else 2)

    new_id = f"cat_bc_{norm_bc}"
    tags = ",".join(dict.fromkeys(t.lower() for t in (canon_cat, canon_brand or "", *canon_name_en.split()) if t))[:200]
    new_item = GlobalCatalogItem(
        id=new_id,
        name_en=canon_name_en,
        name_hi=canon_name_hi,
        category=canon_cat,
        brand=canon_brand,
        variant=canon_pack,
        permitted_variants=json.dumps([canon_pack], ensure_ascii=False),
        sku_barcode=norm_bc,
        sku_barcode_normalized=norm_bc,
        pack_size=canon_pack,
        default_unit=canon_pack,
        suggested_mrp=0.0,
        image_url=cached_img_url,
        tags=tags,
        aliases=",".join(x for x in (canon_name_en.lower(), canon_name_hi, norm_bc) if x),
        image_verified=False,
        is_catalog_verified=False,
        image_source="external_needs_review" if cached_img_url else ext_data["source"],
        barcode_source=ext_data["source"],
        image_cached_at=now_utc if cached_img_url else None,
        is_active=True,
    )
    db.add(new_item)
    await db.commit()
    await db.refresh(new_item)
    return serialize_catalog_barcode_match(new_item), (3 if cached_img_url else 2)
