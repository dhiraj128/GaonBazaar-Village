import base64
import io
import time
from pathlib import Path
from PIL import Image
import pytest
from httpx import ASGITransport, AsyncClient
from sqlalchemy import select

from app.core.config import settings
from app.db.session import AsyncSessionLocal
from app.main import app
from app.models.base import StoreProduct
from app.services import catalog_service
from scripts.studio_image_utils import process_product_cutout_rgba
from tests.conftest import issue_and_verify_test_token, verify_test_partner_aadhaar


def _make_sample_product_png_b64() -> str:
    img = Image.new("RGB", (180, 180), (245, 245, 245))
    for y in range(40, 140):
        for x in range(55, 125):
            img.putpixel((x, y), (20, 120, 60))
    buf = io.BytesIO()
    img.save(buf, format="PNG")
    return base64.b64encode(buf.getvalue()).decode("ascii")


async def _setup_vendor_and_product(client: AsyncClient) -> tuple[dict, str, str]:
    ts = int(time.time() * 100) % 10000000
    phone = f"985{ts:07d}"
    headers = await issue_and_verify_test_token(client, phone, "vendor")
    await verify_test_partner_aadhaar(client, headers, name="BG Test Vendor")
    st_res = await client.post(
        "/api/v1/stores/onboard",
        headers=headers,
        json={
            "shop_name": "BG Removal Test Store",
            "owner_name": "BG Test Vendor",
            "category": "Grocery",
            "latitude": 26.2230,
            "longitude": 85.3520,
            "village": "Chatursi",
            "landmark": "Main Road",
            "block": "Minapur",
            "district": "Muzaffarpur",
            "upi_id": f"{phone}@okaxis",
        },
    )
    assert st_res.status_code == 200, st_res.text
    store_id = st_res.json()["id"]
    adm_headers = {"X-Admin-Key": settings.ADMIN_API_KEY}
    app_res = await client.post(f"/api/v1/admin/vendors/{store_id}/approve", headers=adm_headers)
    assert app_res.status_code == 200, app_res.text
    return headers, store_id, phone


@pytest.mark.asyncio
async def test_upload_saves_orig_backup_and_honest_queued_status(monkeypatch, tmp_path):
    monkeypatch.setattr(settings, "SUPABASE_URL", "")
    monkeypatch.setattr(settings, "SUPABASE_SERVICE_ROLE_KEY", "")
    monkeypatch.setattr(catalog_service, "UPLOAD_IMAGES_DIR", str(tmp_path))

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        v_headers, store_id, _ = await _setup_vendor_and_product(client)

        res = await client.post(
            "/api/v1/vendor/products/upload-image",
            headers=v_headers,
            json={"filename": "biscuit.png", "content_base64": _make_sample_product_png_b64()},
        )
        assert res.status_code == 200, res.text
        data = res.json()
        assert data["bg_removal_status"] == "QUEUED"
        assert data["processed_image_url"] is None
        assert data["bg_removal_model"] is None
        assert data["original_image_url"].endswith("_orig.jpg")
        assert data["image_url"].endswith(".jpg")
        assert "not yet background-removed" in data["bg_removal_message"].lower()

        # Verify both untouched _orig.jpg backup and active .jpg exist on disk.
        rel_active = data["image_url"].split("/static/uploads/", 1)[-1]
        rel_orig = data["original_image_url"].split("/static/uploads/", 1)[-1]
        assert (tmp_path / rel_active).is_file()
        assert (tmp_path / rel_orig).is_file()

        # Store banner / non-product upload must skip AI background removal cleanly.
        skip_res = await client.post(
            "/api/v1/vendor/products/upload-image?skip_bg_removal=true",
            headers=v_headers,
            json={"filename": "store_banner.png", "content_base64": _make_sample_product_png_b64()},
        )
        assert skip_res.status_code == 200, skip_res.text
        skip_data = skip_res.json()
        assert skip_data["bg_removal_status"] == "SKIPPED"
        assert skip_data["processed_image_url"] is None
        assert skip_data["original_image_url"].endswith("_orig.jpg")

        # Add a product referencing the uploaded URL and verify fail-closed callback security.
        prod_res = await client.post(
            "/api/v1/vendor/products",
            headers=v_headers,
            json={
                "name_en": "BG Test Biscuit",
                "name_hi": "बिस्किट टेस्ट",
                "category": "Snacks",
                "unit": "1 Pack",
                "vendor_price": 20,
                "mrp": 25,
                "stock_quantity": 10,
                "image_url": data["image_url"],
            },
        )
        assert prod_res.status_code == 200, prod_res.text
        product_id = prod_res.json()["id"]

        # Unconfigured secret fails closed 403.
        monkeypatch.setattr(settings, "IMAGE_BG_WORKER_SECRET", "")
        r_no_cfg = await client.post(
            "/api/v1/internal/image-bg-result",
            json={
                "original_image_url": data["original_image_url"],
                "processed_image_url": "https://cdn.example/out_cutout.png",
                "bg_removal_status": "PROCESSED",
            },
        )
        assert r_no_cfg.status_code == 403

        # Wrong secret fails closed 403.
        monkeypatch.setattr(settings, "IMAGE_BG_WORKER_SECRET", "unit-test-worker-secret-99")
        r_bad = await client.post(
            "/api/v1/internal/image-bg-result",
            headers={"X-Image-Worker-Secret": "wrong-secret"},
            json={
                "original_image_url": data["original_image_url"],
                "processed_image_url": "https://cdn.example/out_cutout.png",
                "bg_removal_status": "PROCESSED",
            },
        )
        assert r_bad.status_code == 403

        # NEEDS_RETAKE marks PENDING_REVIEW without overwriting original image URL or backup.
        r_retake = await client.post(
            "/api/v1/internal/image-bg-result",
            headers={"X-Image-Worker-Secret": "unit-test-worker-secret-99"},
            json={
                "original_image_url": data["original_image_url"],
                "bg_removal_status": "NEEDS_RETAKE",
                "retake_reason": "bg_too_cluttered",
            },
        )
        assert r_retake.status_code == 200, r_retake.text
        assert r_retake.json()["updated_store_products"] == 1
        async with AsyncSessionLocal() as db:
            row = (await db.execute(select(StoreProduct).where(StoreProduct.id == product_id))).scalars().first()
            assert row is not None
            assert row.image_url == data["image_url"]
            assert row.image_status == "PENDING_REVIEW"
            assert row.review_reason == "bg_too_cluttered"

        # PROCESSED swaps active image_url to cutout PNG while _orig.jpg remains untouched on disk.
        cutout_url = "https://cdn.example/vendor_cutout_test_cutout.png"
        r_ok = await client.post(
            "/api/v1/internal/image-bg-result",
            headers={"X-Image-Worker-Secret": "unit-test-worker-secret-99"},
            json={
                "original_image_url": data["original_image_url"],
                "processed_image_url": cutout_url,
                "bg_removal_status": "PROCESSED",
            },
        )
        assert r_ok.status_code == 200, r_ok.text
        assert r_ok.json()["updated_store_products"] == 1
        async with AsyncSessionLocal() as db:
            row = (await db.execute(select(StoreProduct).where(StoreProduct.id == product_id))).scalars().first()
            assert row is not None
            assert row.image_url == cutout_url
            assert row.image_source == "ai_bg_removed_cutout"
            assert row.image_status == "VERIFIED"
        assert (tmp_path / rel_orig).is_file()

        # FAILED marks PENDING_REVIEW cleanly and preserves active image.
        r_fail = await client.post(
            "/api/v1/internal/image-bg-result",
            headers={"X-Image-Worker-Secret": "unit-test-worker-secret-99"},
            json={
                "original_image_url": cutout_url,
                "bg_removal_status": "FAILED",
                "retake_reason": "onnx_timeout",
            },
        )
        assert r_fail.status_code == 200, r_fail.text
        assert r_fail.json()["updated_store_products"] == 1
        async with AsyncSessionLocal() as db:
            row = (await db.execute(select(StoreProduct).where(StoreProduct.id == product_id))).scalars().first()
            assert row is not None
            assert row.image_status == "PENDING_REVIEW"
            assert row.review_reason == "onnx_timeout"


def test_cutout_quality_gate_rejects_blank_image_honestly():
    # A solid flat white image has zero product foreground -> must flag NEEDS_RETAKE, never PROCESSED.
    blank = Image.new("RGB", (240, 240), (255, 255, 255))
    buf = io.BytesIO()
    blank.save(buf, format="JPEG")
    cut_bytes, meta = process_product_cutout_rgba(buf.getvalue())
    assert cut_bytes is None
    assert meta["bg_removal_status"] == "NEEDS_RETAKE"
    assert meta["retake_reason"] is not None
