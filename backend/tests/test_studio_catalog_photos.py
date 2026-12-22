"""
Tests for Part 1-3 Uniform Studio Quality Product Photos (Rs 0 stack):
- Open Food / Beauty / Products Facts front-of-pack ONLY selection
- Low-res (< 350px), distorted aspect ratio (> 3.0), pitch-dark & blurry rejections
- 512x512 pure #FFFFFF square WebP studio framing with ~10% padding & margin trim
- External auto-fetched image verification hygiene (image_verified=False)
- Admin studio-photo upload endpoint (auth, SSRF guard, image_verified=True)
- upload_clean_packshots filename-to-barcode matching
"""
from __future__ import annotations

import base64
import io
import sys
from pathlib import Path

import httpx
import pytest
from httpx import ASGITransport, AsyncClient
from PIL import Image, ImageDraw
from sqlalchemy import select

from app.db.session import AsyncSessionLocal
from app.main import app
from app.models.base import GlobalCatalogItem
from app.services.barcode_service import (
    download_and_cache_catalog_image,
    resolve_barcode_3tier,
    select_open_db_front_image_url,
)
from app.services.catalog_service import format_studio_product_webp
from tests.conftest import issue_and_verify_test_token

SCRIPTS_DIR = Path(__file__).resolve().parents[1] / "scripts"
if str(SCRIPTS_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPTS_DIR))

from upload_clean_packshots import match_packshot_files_to_barcodes  # noqa: E402


def _make_product_png(width: int = 500, height: int = 500, bg=(255, 255, 255), fg=(200, 40, 30), margin: int = 90) -> bytes:
    """Draws a crisp colorful bottle/pack rectangle centered on a background."""
    img = Image.new("RGB", (width, height), bg)
    draw = ImageDraw.Draw(img)
    draw.rectangle([margin, margin, width - margin, height - margin], fill=fg, outline=(20, 20, 20), width=4)
    # Add high-contrast horizontal label bands so sharpness check passes cleanly
    for y_frac in (0.35, 0.50, 0.65):
        y = int(margin + (height - 2 * margin) * y_frac)
        draw.rectangle([margin + 18, y, width - margin - 18, y + 14], fill=(255, 235, 120))
    buf = io.BytesIO()
    img.save(buf, format="PNG")
    return buf.getvalue()


def test_open_db_front_image_selection_ignores_nutrition_ingredients_and_back():
    # Prefers selected_images.front.display.en over legacy fields
    prod = {
        "selected_images": {
            "front": {"display": {"en": "https://images.openfoodfacts.org/front_en.12.full.jpg"}},
            "nutrition": {"display": {"en": "https://images.openfoodfacts.org/nutrition_en.3.full.jpg"}},
        },
        "image_front_url": "https://images.openfoodfacts.org/front_en.12.400.jpg",
        "image_url": "https://images.openfoodfacts.org/nutrition_en.3.400.jpg",
    }
    assert select_open_db_front_image_url(prod) == "https://images.openfoodfacts.org/front_en.12.full.jpg"

    # Never falls back to nutrition / ingredients / back photos
    only_bad = {
        "image_url": "https://images.openfoodfacts.org/images/products/nutrition_en.5.400.jpg",
        "image_front_url": "https://images.openfoodfacts.org/images/products/ingredients_en.2.400.jpg",
        "image_front_small_url": "https://images.openfoodfacts.org/images/products/back_en.1.200.jpg",
    }
    assert select_open_db_front_image_url(only_bad) == ""

    # Generic image_url without 'front' marker is rejected
    ambiguous = {"image_url": "https://images.openfoodfacts.org/images/products/123/main_2.jpg"}
    assert select_open_db_front_image_url(ambiguous) == ""

    # Explicit front URL accepted
    ok_front = {"image_front_url": "https://images.openfoodfacts.org/images/products/890/front_en.6.400.jpg"}
    assert select_open_db_front_image_url(ok_front) == ok_front["image_front_url"]


def test_studio_quality_gate_rejects_low_res_extreme_aspect_dark_and_blank():
    # Low-res (< 350px) rejected when enforce_min_dim=350
    tiny_bytes = _make_product_png(220, 220, margin=30)
    with pytest.raises(ValueError, match="resolution too low"):
        format_studio_product_webp(tiny_bytes, enforce_min_dim=350)

    # Extreme aspect ratio (> 3.0) rejected
    banner_bytes = _make_product_png(1200, 300, margin=20)
    with pytest.raises(ValueError, match="aspect ratio"):
        format_studio_product_webp(banner_bytes, enforce_min_dim=200, max_aspect_ratio=3.0)

    # Pitch-dark image rejected
    dark_img = Image.new("RGB", (400, 400), (5, 5, 5))
    buf_dark = io.BytesIO()
    dark_img.save(buf_dark, format="PNG")
    with pytest.raises(ValueError, match="too dark"):
        format_studio_product_webp(buf_dark.getvalue(), enforce_min_dim=350, check_sharpness=True)

    # Flat/blurry uniform bright image rejected
    flat_img = Image.new("RGB", (400, 400), (240, 240, 240))
    buf_flat = io.BytesIO()
    flat_img.save(buf_flat, format="PNG")
    with pytest.raises(ValueError, match="blurry or blank"):
        format_studio_product_webp(buf_flat.getvalue(), enforce_min_dim=350, check_sharpness=True)


def test_studio_framing_outputs_512_pure_white_webp_with_padding():
    raw = _make_product_png(640, 480, bg=(255, 255, 255), fg=(180, 35, 35), margin=120)
    out = format_studio_product_webp(
        raw, size=512, padding_pct=0.10, quality=88, enforce_min_dim=350, check_sharpness=True
    )
    with Image.open(io.BytesIO(out)) as im:
        assert im.format == "WEBP"
        assert im.size == (512, 512)
        rgb = im.convert("RGB")
        # Corners must be pure #FFFFFF
        assert rgb.getpixel((0, 0)) == (255, 255, 255)
        assert rgb.getpixel((511, 511)) == (255, 255, 255)
        assert rgb.getpixel((20, 256)) == (255, 255, 255)
        # Center must contain the trimmed, enlarged red product pack
        r_px, g_px, b_px = rgb.getpixel((256, 256))
        assert r_px > 120 or g_px > 120 or b_px > 120


@pytest.mark.asyncio
async def test_external_barcode_fetch_quality_gate_and_needs_review_hygiene(tmp_path):
    raw_ok = _make_product_png(500, 500, bg=(255, 255, 255), fg=(30, 120, 60), margin=60)
    raw_tiny = _make_product_png(180, 180, margin=20)
    bc_ok = "8901491888111"

    def _handler(request: httpx.Request) -> httpx.Response:
        u = str(request.url)
        if "tiny.jpg" in u:
            return httpx.Response(200, content=raw_tiny, headers={"content-type": "image/jpeg"})
        if "front_en.10.full.jpg" in u:
            return httpx.Response(200, content=raw_ok, headers={"content-type": "image/png"})
        if bc_ok in u:
            return httpx.Response(
                200,
                json={
                    "status": 1,
                    "product": {
                        "product_name_en": "studio test chips",
                        "brands": "TestBrand",
                        "quantity": "50g",
                        "selected_images": {
                            "front": {"display": {"en": "https://cdn.example/front_en.10.full.jpg"}},
                        },
                        "image_url": "https://cdn.example/nutrition_en.3.400.jpg",
                    },
                },
            )
        return httpx.Response(404)

    async with httpx.AsyncClient(transport=httpx.MockTransport(_handler)) as mock_client:
        # Low-res external image rejected cleanly
        bad = await download_and_cache_catalog_image("https://cdn.example/tiny.jpg", "8901491000000", http_client=mock_client, allow_in_testing=True)
        assert bad is None

        # Valid external front image cached as 512x512 WebP with image_verified=False
        async with AsyncSessionLocal() as db:
            match, tier = await resolve_barcode_3tier(db, bc_ok, http_client=mock_client, allow_external_in_testing=True)
            assert tier == 3
            assert match is not None
            assert match["image_verified"] is False
            assert match["image_source"] == "external_needs_review"
            row = (await db.execute(select(GlobalCatalogItem).where(GlobalCatalogItem.sku_barcode_normalized == bc_ok))).scalars().first()
            assert row is not None
            assert row.image_verified is False
            assert row.is_catalog_verified is False


@pytest.mark.asyncio
async def test_admin_studio_photo_endpoint_auth_ssrf_and_verified_save():
    item_id = "cat_studio_test_01"
    async with AsyncSessionLocal() as db:
        existing = (await db.execute(select(GlobalCatalogItem).where(GlobalCatalogItem.id == item_id))).scalars().first()
        if existing is None:
            db.add(GlobalCatalogItem(
                id=item_id,
                name_en="Studio Test Item",
                name_hi="स्टूडियो टेस्ट",
                category="Snacks",
                sku_barcode="8905555666677",
                sku_barcode_normalized="8905555666677",
                default_unit="1 pack",
                suggested_mrp=0.0,
                image_url="",
                image_verified=False,
                is_catalog_verified=False,
                is_active=True,
            ))
            await db.commit()

    raw_png = _make_product_png(480, 480, bg=(255, 255, 255), fg=(25, 90, 175), margin=70)
    b64 = base64.b64encode(raw_png).decode("ascii")

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        # Unauthenticated rejected
        no_auth = await client.post(f"/api/v1/admin/catalog/{item_id}/studio-photo", json={"content_base64": b64})
        assert no_auth.status_code in (401, 403)

        adm_headers = await issue_and_verify_test_token(client, "9800000099", "admin")

        # SSRF loopback URL rejected
        ssrf = await client.post(
            f"/api/v1/admin/catalog/{item_id}/studio-photo",
            headers=adm_headers,
            json={"image_url": "http://127.0.0.1:8000/secret.png"},
        )
        assert ssrf.status_code == 400

        # Valid studio photo upload marks image_verified=True & is_catalog_verified=True
        ok = await client.post(
            f"/api/v1/admin/catalog/{item_id}/studio-photo",
            headers=adm_headers,
            json={"content_base64": b64, "padding_pct": 0.10, "brightness": 1.02, "contrast": 1.05, "trim_white": True},
        )
        assert ok.status_code == 200, ok.text
        body = ok.json()
        assert body["image_verified"] is True
        assert body["image_source"] == "admin_studio"
        assert body["image_url"].endswith(".webp")
        assert body["catalog_item"]["image_verified"] is True


def test_upload_clean_packshots_matches_barcodes_cleanly(tmp_path):
    (tmp_path / "8901491367219.jpg").write_bytes(b"img")
    (tmp_path / "890-1719-112492.png").write_bytes(b"img")
    (tmp_path / "9999999999999.webp").write_bytes(b"img")
    (tmp_path / "not_a_barcode.jpg").write_bytes(b"img")
    (tmp_path / "notes.txt").write_text("ignore me", encoding="utf-8")

    res = match_packshot_files_to_barcodes(tmp_path, known_barcodes={"8901491367219", "8901719112492"})
    assert sorted(m["barcode"] for m in res["matched"]) == ["8901491367219", "8901719112492"]
    assert [u["barcode"] for u in res["unmatched"]] == ["9999999999999"]
    skipped_files = {s["file"] for s in res["skipped"]}
    assert skipped_files == {"not_a_barcode.jpg", "notes.txt"}
