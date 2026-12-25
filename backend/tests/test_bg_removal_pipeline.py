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
from scripts import bg_removal_worker, studio_image_utils
from scripts.studio_image_utils import (
    process_product_cutout_rgba,
    process_zero_chop_image,
    repair_messy_photo_with_gemini,
)
from tests.conftest import issue_and_verify_test_token, verify_test_partner_aadhaar


def _make_sample_product_png_b64() -> str:
    img = Image.new("RGB", (180, 180), (245, 245, 245))
    for y in range(40, 140):
        for x in range(55, 125):
            img.putpixel((x, y), (20, 120, 60))
    buf = io.BytesIO()
    img.save(buf, format="PNG")
    return base64.b64encode(buf.getvalue()).decode("ascii")


async def _setup_vendor(client: AsyncClient) -> tuple[dict, str, str]:
    ts = int(time.time() * 100) % 10000000
    phone = f"985{ts:07d}"
    headers = await issue_and_verify_test_token(client, phone, "vendor")
    await verify_test_partner_aadhaar(client, headers, name="ZeroChop Test Vendor")
    st_res = await client.post(
        "/api/v1/stores/onboard",
        headers=headers,
        json={
            "shop_name": "ZeroChop Test Store",
            "owner_name": "ZeroChop Test Vendor",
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
async def test_upload_backup_nonblocking_worker_and_two_tier_callback(monkeypatch, tmp_path):
    monkeypatch.setattr(settings, "SUPABASE_URL", "")
    monkeypatch.setattr(settings, "SUPABASE_SERVICE_ROLE_KEY", "")
    monkeypatch.setattr(catalog_service, "UPLOAD_IMAGES_DIR", str(tmp_path))
    # Even if BG_WORKER_URL points to an unreachable/sleeping host, vendor upload MUST succeed fast.
    monkeypatch.setattr(settings, "BG_WORKER_URL", "http://127.0.0.1:9")

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        v_headers, _store_id, _ = await _setup_vendor(client)

        res = await client.post(
            "/api/v1/vendor/products/upload-image",
            headers=v_headers,
            json={"filename": "biscuit.png", "content_base64": _make_sample_product_png_b64()},
        )
        assert res.status_code == 200, res.text
        data = res.json()
        assert data["bg_removal_status"] == "QUEUED"
        assert data["processed_image_url"] is None
        assert data["pipeline_tier"] is None
        assert data["original_image_url"].endswith("_orig.jpg")
        assert data["image_url"].endswith(".jpg")
        assert "auto-enhancing" in data["bg_removal_message"].lower()

        rel_active = data["image_url"].split("/static/uploads/", 1)[-1]
        rel_orig = data["original_image_url"].split("/static/uploads/", 1)[-1]
        assert (tmp_path / rel_active).is_file()
        assert (tmp_path / rel_orig).is_file()

        # Store banner / non-product upload must skip worker pipeline.
        skip_res = await client.post(
            "/api/v1/vendor/products/upload-image?skip_bg_removal=true",
            headers=v_headers,
            json={"filename": "store_banner.png", "content_base64": _make_sample_product_png_b64()},
        )
        assert skip_res.status_code == 200, skip_res.text
        assert skip_res.json()["bg_removal_status"] == "SKIPPED"

        prod_res = await client.post(
            "/api/v1/vendor/products",
            headers=v_headers,
            json={
                "name_en": "ZeroChop Biscuit",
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

        # Fail-closed 403 when secret is unset or wrong.
        monkeypatch.setattr(settings, "IMAGE_BG_WORKER_SECRET", "")
        r_no_cfg = await client.post(
            "/api/v1/internal/image-bg-result",
            json={
                "original_image_url": data["original_image_url"],
                "processed_image_url": "https://cdn.example/a_cutout.png",
                "bg_removal_status": "PROCESSED",
                "pipeline_tier": "TIER1_CUTOUT",
            },
        )
        assert r_no_cfg.status_code == 403

        monkeypatch.setattr(settings, "IMAGE_BG_WORKER_SECRET", "unit-test-worker-secret-99")
        r_bad = await client.post(
            "/api/v1/internal/image-bg-result",
            headers={"X-Image-Worker-Secret": "wrong-secret"},
            json={
                "original_image_url": data["original_image_url"],
                "processed_image_url": "https://cdn.example/a_cutout.png",
                "bg_removal_status": "PROCESSED",
                "pipeline_tier": "TIER1_CUTOUT",
            },
        )
        assert r_bad.status_code == 403

        # Tier 1 callback updates active URL to _cutout.png while keeping _orig.jpg intact.
        cutout_url = "https://cdn.example/vendor_zc_cutout.png"
        r_t1 = await client.post(
            "/api/v1/internal/image-bg-result",
            headers={"X-Image-Worker-Secret": "unit-test-worker-secret-99"},
            json={
                "original_image_url": data["original_image_url"],
                "processed_image_url": cutout_url,
                "bg_removal_status": "PROCESSED",
                "pipeline_tier": "TIER1_CUTOUT",
            },
        )
        assert r_t1.status_code == 200, r_t1.text
        assert r_t1.json()["pipeline_tier"] == "TIER1_CUTOUT"
        async with AsyncSessionLocal() as db:
            row = (await db.execute(select(StoreProduct).where(StoreProduct.id == product_id))).scalars().first()
            assert row is not None
            assert row.image_url == cutout_url
            assert row.image_source == "ai_zero_chop_tier1"
            assert row.image_status == "VERIFIED"
        assert (tmp_path / rel_orig).is_file()

        # Tier 2 callback updates active URL to _enhanced.webp cleanly with ai_zero_chop_tier2 source.
        enh_url = "https://cdn.example/vendor_zc_enhanced.webp"
        r_t2 = await client.post(
            "/api/v1/internal/image-bg-result",
            headers={"X-Image-Worker-Secret": "unit-test-worker-secret-99"},
            json={
                "original_image_url": cutout_url,
                "processed_image_url": enh_url,
                "bg_removal_status": "PROCESSED",
                "pipeline_tier": "TIER2_ENHANCED",
                "fallback_reason": "packet_or_hand_touching_frame_edge",
            },
        )
        assert r_t2.status_code == 200, r_t2.text
        async with AsyncSessionLocal() as db:
            row = (await db.execute(select(StoreProduct).where(StoreProduct.id == product_id))).scalars().first()
            assert row is not None
            assert row.image_url == enh_url
            assert row.image_source == "ai_zero_chop_tier2"
            assert row.image_status == "VERIFIED"


@pytest.mark.asyncio
async def test_worker_fastapi_wrapper_auth_fail_closed(monkeypatch):
    assert bg_removal_worker.app is not None
    monkeypatch.setenv("IMAGE_BG_WORKER_SECRET", "hf-space-secret-123")
    async with AsyncClient(transport=ASGITransport(app=bg_removal_worker.app), base_url="http://worker") as wclient:
        health = await wclient.get("/health")
        assert health.status_code == 200
        assert health.json()["pipeline"] == "zero_chop_waterfall_v4"
        assert set(health.json()["providers_configured"].keys()) == {"removebg", "clipdrop", "photoroom", "gemini"}

        denied = await wclient.post(
            "/process",
            headers={"X-Image-Worker-Secret": "wrong"},
            json={"source_url": "https://example.com/p.jpg"},
        )
        assert denied.status_code == 403


def test_zero_chop_never_blocks_blank_or_cluttered_image():
    blank = Image.new("RGB", (240, 240), (255, 255, 255))
    buf = io.BytesIO()
    blank.save(buf, format="JPEG")
    out_bytes, meta = process_zero_chop_image(buf.getvalue())
    assert out_bytes is not None
    assert meta["bg_removal_status"] == "PROCESSED"
    assert meta["pipeline_tier"] == "TIER2_ENHANCED"
    assert meta["output_suffix"] == "_enhanced.webp"

    # Legacy strict cutout helper rejects solid blank frames when rembg is installed,
    # or reports rembg_not_installed_in_worker on lean CI/Render runners.
    cut_bytes, cut_meta = process_product_cutout_rgba(buf.getvalue())
    assert cut_bytes is None
    if studio_image_utils.is_rembg_available():
        assert cut_meta["bg_removal_status"] == "NEEDS_RETAKE"
    else:
        assert cut_meta["bg_removal_status"] == "FAILED"
        assert cut_meta["retake_reason"] == "rembg_not_installed_in_worker"


def test_worker_refuses_to_overwrite_orig_backup():
    with pytest.raises(ValueError, match="_orig.jpg"):
        bg_removal_worker._upload_asset_to_supabase(b"abc", "vendor_1/item_orig.jpg", "image/jpeg")


def test_gemini_repair_never_reads_bolo_key_and_enforces_daily_cap(monkeypatch, tmp_path):
    # Strictly ignore Bolo's GEMINI_API_KEY when IMAGE_EDIT_GEMINI_API_KEY is unset.
    monkeypatch.delenv("IMAGE_EDIT_GEMINI_API_KEY", raising=False)
    monkeypatch.setenv("GEMINI_API_KEY", "bolo-key-must-never-be-used")
    monkeypatch.setenv("BOLO_GEMINI_API_KEY", "bolo-key-must-never-be-used")
    monkeypatch.setenv("GEMINI_IMAGE_EDIT_STATE_FILE", str(tmp_path / "cap.json"))
    monkeypatch.setenv("MAX_GEMINI_IMAGE_EDITS_PER_DAY", "1")

    sample = Image.new("RGB", (220, 220), (200, 180, 160))
    gem_im, gem_meta = repair_messy_photo_with_gemini(sample)
    assert gem_im is None
    assert gem_meta["gemini_used"] is False
    assert gem_meta["gemini_reason"] == "image_edit_gemini_api_key_not_set"

    # Build a synthetic clean-product-on-white PNG returned by mocked Gemini REST endpoint.
    white_clean = Image.new("RGB", (320, 320), (255, 255, 255))
    for y in range(70, 250):
        for x in range(90, 230):
            white_clean.putpixel((x, y), (20, 110, 210))
    wc_buf = io.BytesIO()
    white_clean.save(wc_buf, format="PNG")
    wc_b64 = base64.b64encode(wc_buf.getvalue()).decode("ascii")

    seen_headers = []

    class FakeResp:
        def __init__(self, code, payload):
            self.status_code = code
            self._payload = payload

        def json(self):
            return self._payload

    class FakeClient:
        def __init__(self, *args, **kwargs):
            pass

        def __enter__(self):
            return self

        def __exit__(self, *args):
            return False

        def post(self, url, headers=None, json=None):
            seen_headers.append(headers or {})
            return FakeResp(
                200,
                {
                    "steps": [
                        {
                            "type": "model_output",
                            "content": [{"type": "image", "mime_type": "image/png", "data": wc_b64}],
                        }
                    ]
                },
            )

    import httpx
    monkeypatch.setenv("IMAGE_EDIT_GEMINI_API_KEY", "dedicated-image-edit-key-xyz")
    monkeypatch.setattr(httpx, "Client", FakeClient)

    # First slot succeeds with dedicated key only.
    gem_ok, meta_ok = repair_messy_photo_with_gemini(sample)
    assert gem_ok is not None
    assert meta_ok["gemini_used"] is True
    assert meta_ok["gemini_edits_today"] == 1
    assert seen_headers[0]["x-goog-api-key"] == "dedicated-image-edit-key-xyz"

    # Second slot hits hard cap (MAX_GEMINI_IMAGE_EDITS_PER_DAY=1) without making any HTTP call.
    gem_capped, meta_capped = repair_messy_photo_with_gemini(sample)
    assert gem_capped is None
    assert meta_capped["gemini_used"] is False
    assert meta_capped["gemini_reason"] == "gemini_daily_cap_reached"
    assert len(seen_headers) == 1

    # Full hybrid pipeline falls back cleanly to TIER2_ENHANCED when cap is hit (even on CI without rembg).
    monkeypatch.setattr(studio_image_utils, "is_rembg_available", lambda: True)
    monkeypatch.setattr(
        studio_image_utils,
        "_get_rembg_session",
        lambda *_a, **_k: (lambda img, **_kw: Image.new("RGBA", img.size, (10, 10, 10, 255)), None),
    )
    raw_buf = io.BytesIO()
    sample.save(raw_buf, format="JPEG")
    out_bytes, hybrid_meta = process_zero_chop_image(raw_buf.getvalue())
    assert out_bytes is not None
    assert hybrid_meta["bg_removal_status"] == "PROCESSED"
    assert hybrid_meta["pipeline_tier"] == "TIER2_ENHANCED"
    assert hybrid_meta["gemini_reason"] == "gemini_daily_cap_reached"


def test_gemini_repair_error_falls_back_to_tier2_enhanced(monkeypatch, tmp_path):
    monkeypatch.setenv("IMAGE_EDIT_GEMINI_API_KEY", "dedicated-image-edit-key-xyz")
    monkeypatch.setenv("GEMINI_IMAGE_EDIT_STATE_FILE", str(tmp_path / "cap2.json"))
    monkeypatch.setenv("MAX_GEMINI_IMAGE_EDITS_PER_DAY", "5")

    class ErrResp:
        status_code = 429

        def json(self):
            return {}

    class ErrClient:
        def __init__(self, *args, **kwargs):
            pass

        def __enter__(self):
            return self

        def __exit__(self, *args):
            return False

        def post(self, *args, **kwargs):
            return ErrResp()

    import httpx
    monkeypatch.setattr(httpx, "Client", ErrClient)
    monkeypatch.setattr(studio_image_utils, "is_rembg_available", lambda: True)
    monkeypatch.setattr(
        studio_image_utils,
        "_get_rembg_session",
        lambda *_a, **_k: (lambda img, **_kw: Image.new("RGBA", img.size, (10, 10, 10, 255)), None),
    )

    messy = Image.new("RGB", (220, 220), (140, 110, 90))
    buf = io.BytesIO()
    messy.save(buf, format="JPEG")
    out_bytes, meta = process_zero_chop_image(buf.getvalue())
    assert out_bytes is not None
    assert meta["bg_removal_status"] == "PROCESSED"
    assert meta["pipeline_tier"] == "TIER2_ENHANCED"
    assert meta["gemini_reason"] == "gemini_http_429"


@pytest.mark.asyncio
async def test_gemini_tier2_callback_sets_source_without_touching_orig(monkeypatch, tmp_path):
    monkeypatch.setattr(settings, "SUPABASE_URL", "")
    monkeypatch.setattr(settings, "SUPABASE_SERVICE_ROLE_KEY", "")
    monkeypatch.setattr(catalog_service, "UPLOAD_IMAGES_DIR", str(tmp_path))
    monkeypatch.setattr(settings, "IMAGE_BG_WORKER_SECRET", "hybrid-secret-42")
    monkeypatch.setattr(settings, "BG_WORKER_URL", "")

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        v_headers, _, _ = await _setup_vendor(client)
        up = await client.post(
            "/api/v1/vendor/products/upload-image",
            headers=v_headers,
            json={"filename": "rings.png", "content_base64": _make_sample_product_png_b64()},
        )
        assert up.status_code == 200
        orig_url = up.json()["original_image_url"]
        active_url = up.json()["image_url"]
        prod = await client.post(
            "/api/v1/vendor/products",
            headers=v_headers,
            json={
                "name_en": "Rings Hybrid Test",
                "name_hi": "रिंग्स टेस्ट",
                "category": "Grocery",
                "unit": "1 Pack",
                "vendor_price": 5,
                "mrp": 5,
                "stock_quantity": 20,
                "image_url": active_url,
            },
        )
        assert prod.status_code == 200
        pid = prod.json()["id"]

        cb = await client.post(
            "/api/v1/internal/image-bg-result",
            headers={"X-Image-Worker-Secret": "hybrid-secret-42"},
            json={
                "original_image_url": orig_url,
                "processed_image_url": "https://cdn.example/rings_repaired_cutout.png",
                "bg_removal_status": "PROCESSED",
                "pipeline_tier": "TIER2_GEMINI_REPAIR",
            },
        )
        assert cb.status_code == 200
        async with AsyncSessionLocal() as db:
            row = (await db.execute(select(StoreProduct).where(StoreProduct.id == pid))).scalars().first()
            assert row is not None
            assert row.image_source == "ai_zero_chop_tier2_gemini"
            assert row.image_status == "VERIFIED"

        cb_api = await client.post(
            "/api/v1/internal/image-bg-result",
            headers={"X-Image-Worker-Secret": "hybrid-secret-42"},
            json={
                "original_image_url": "https://cdn.example/rings_repaired_cutout.png",
                "processed_image_url": "https://cdn.example/rings_clipdrop_cutout.png",
                "bg_removal_status": "PROCESSED",
                "pipeline_tier": "TIER2_API_CUTOUT",
            },
        )
        assert cb_api.status_code == 200
        async with AsyncSessionLocal() as db:
            row = (await db.execute(select(StoreProduct).where(StoreProduct.id == pid))).scalars().first()
            assert row is not None
            assert row.image_source == "ai_zero_chop_tier2_api"
            assert row.image_status == "VERIFIED"
        rel_orig = orig_url.split("/static/uploads/", 1)[-1]
        assert (tmp_path / rel_orig).is_file()


def _make_clean_cutout_png_bytes() -> bytes:
    """Clean centered opaque product rectangle on transparent RGBA canvas (passes Zero-Chop Gate)."""
    rgba = Image.new("RGBA", (300, 300), (0, 0, 0, 0))
    for y in range(70, 230):
        for x in range(85, 215):
            rgba.putpixel((x, y), (20, 120, 220, 255))
    b = io.BytesIO()
    rgba.save(b, format="PNG")
    return b.getvalue()


def _make_chopped_cutout_png_bytes() -> bytes:
    """Edge-clipped / tiny erased fragment on RGBA canvas (must be rejected by Zero-Chop Gate)."""
    rgba = Image.new("RGBA", (300, 300), (0, 0, 0, 0))
    for y in range(0, 180):
        for x in range(0, 18):
            rgba.putpixel((x, y), (200, 40, 40, 255))
    b = io.BytesIO()
    rgba.save(b, format="PNG")
    return b.getvalue()


def test_waterfall_skips_removebg_402_429_and_succeeds_on_clipdrop(monkeypatch):
    import httpx

    monkeypatch.setenv("REMOVE_BG_API_KEY", "rbg-test")
    monkeypatch.setenv("CLIPDROP_API_KEY", "cd-test")
    monkeypatch.delenv("PHOTOROOM_API_KEY", raising=False)
    monkeypatch.delenv("IMAGE_EDIT_GEMINI_API_KEY", raising=False)
    monkeypatch.setattr(studio_image_utils, "is_rembg_available", lambda: False)

    clean_png = _make_clean_cutout_png_bytes()
    calls = []

    class FakeResp:
        def __init__(self, code, content=b""):
            self.status_code = code
            self.content = content

    class FakeClient:
        def __init__(self, *args, **kwargs):
            pass

        def __enter__(self):
            return self

        def __exit__(self, *args):
            return False

        def post(self, url, **kwargs):
            calls.append(url)
            if "remove.bg" in url:
                return FakeResp(402)
            if "clipdrop-api.co" in url:
                return FakeResp(200, clean_png)
            raise AssertionError(f"Unexpected call: {url}")

    monkeypatch.setattr(httpx, "Client", FakeClient)
    messy = Image.new("RGB", (240, 240), (160, 130, 110))
    buf = io.BytesIO()
    messy.save(buf, format="JPEG")
    out_bytes, meta = process_zero_chop_image(buf.getvalue())
    assert out_bytes is not None
    assert meta["bg_removal_status"] == "PROCESSED"
    assert meta["pipeline_tier"] == "TIER2_API_CUTOUT"
    assert meta["bg_removal_model"] == "clipdrop"
    assert meta["output_suffix"] == "_cutout.png"
    assert any("remove.bg" in u for u in calls)
    assert any("clipdrop-api.co" in u for u in calls)


def test_waterfall_skips_clipdrop_429_and_succeeds_on_photoroom(monkeypatch):
    import httpx

    monkeypatch.delenv("REMOVE_BG_API_KEY", raising=False)
    monkeypatch.setenv("CLIPDROP_API_KEY", "cd-test")
    monkeypatch.setenv("PHOTOROOM_API_KEY", "pr-test")
    monkeypatch.delenv("IMAGE_EDIT_GEMINI_API_KEY", raising=False)
    monkeypatch.setattr(studio_image_utils, "is_rembg_available", lambda: False)

    clean_png = _make_clean_cutout_png_bytes()

    class FakeResp:
        def __init__(self, code, content=b""):
            self.status_code = code
            self.content = content

    class FakeClient:
        def __init__(self, *args, **kwargs):
            pass

        def __enter__(self):
            return self

        def __exit__(self, *args):
            return False

        def post(self, url, **kwargs):
            if "clipdrop-api.co" in url:
                return FakeResp(429)
            if "photoroom.com" in url:
                return FakeResp(200, clean_png)
            raise AssertionError(f"Unexpected call: {url}")

    monkeypatch.setattr(httpx, "Client", FakeClient)
    messy = Image.new("RGB", (240, 240), (160, 130, 110))
    buf = io.BytesIO()
    messy.save(buf, format="JPEG")
    out_bytes, meta = process_zero_chop_image(buf.getvalue())
    assert out_bytes is not None
    assert meta["pipeline_tier"] == "TIER2_API_CUTOUT"
    assert meta["bg_removal_model"] == "photoroom"
    assert meta["output_suffix"] == "_cutout.png"


def test_waterfall_discards_chopped_api_mask_and_falls_back_to_tier2_enhanced(monkeypatch):
    import httpx

    monkeypatch.setenv("REMOVE_BG_API_KEY", "rbg-test")
    monkeypatch.setenv("CLIPDROP_API_KEY", "cd-test")
    monkeypatch.setenv("PHOTOROOM_API_KEY", "pr-test")
    monkeypatch.delenv("IMAGE_EDIT_GEMINI_API_KEY", raising=False)
    monkeypatch.setattr(studio_image_utils, "is_rembg_available", lambda: False)

    chopped_png = _make_chopped_cutout_png_bytes()

    class FakeResp:
        def __init__(self, code, content=b""):
            self.status_code = code
            self.content = content

    class FakeClient:
        def __init__(self, *args, **kwargs):
            pass

        def __enter__(self):
            return self

        def __exit__(self, *args):
            return False

        def post(self, url, **kwargs):
            return FakeResp(200, chopped_png)

    monkeypatch.setattr(httpx, "Client", FakeClient)
    messy = Image.new("RGB", (240, 240), (160, 130, 110))
    buf = io.BytesIO()
    messy.save(buf, format="JPEG")
    out_bytes, meta = process_zero_chop_image(buf.getvalue())
    assert out_bytes is not None
    assert meta["bg_removal_status"] == "PROCESSED"
    assert meta["pipeline_tier"] == "TIER2_ENHANCED"
    assert meta["output_suffix"] == "_enhanced.webp"
    statuses = {a["provider"]: a["status"] for a in meta["provider_attempts"]}
    assert statuses["removebg"] == "gate_rejected"
    assert statuses["clipdrop"] == "gate_rejected"
    assert statuses["photoroom"] == "gate_rejected"


def test_photoroom_edge_touching_cutout_passes_but_erased_mask_falls_back(monkeypatch):
    import httpx

    monkeypatch.delenv("REMOVE_BG_API_KEY", raising=False)
    monkeypatch.delenv("CLIPDROP_API_KEY", raising=False)
    monkeypatch.setenv("PHOTOROOM_API_KEY", "pr-live-test")
    monkeypatch.delenv("IMAGE_EDIT_GEMINI_API_KEY", raising=False)
    monkeypatch.setattr(studio_image_utils, "is_rembg_available", lambda: False)

    # Real vendor photo cutout touching TOP + LEFT edges cleanly (solid packet, zero erasure).
    edge_rgba = Image.new("RGBA", (300, 300), (0, 0, 0, 0))
    for y in range(0, 220):
        for x in range(0, 190):
            edge_rgba.putpixel((x, y), (30, 100, 200, 255))
    edge_buf = io.BytesIO()
    edge_rgba.save(edge_buf, format="PNG")
    edge_png = edge_buf.getvalue()

    # Broken/chewed mask (tiny/low-solidity C-shape sliver) must still fail & fall back to TIER2_ENHANCED.
    broken_rgba = Image.new("RGBA", (300, 300), (0, 0, 0, 0))
    for y in range(20, 260):
        for x in range(20, 38):
            broken_rgba.putpixel((x, y), (200, 50, 50, 255))
    for y in range(20, 38):
        for x in range(20, 260):
            broken_rgba.putpixel((x, y), (200, 50, 50, 255))
    for y in range(242, 260):
        for x in range(20, 260):
            broken_rgba.putpixel((x, y), (200, 50, 50, 255))
    broken_buf = io.BytesIO()
    broken_rgba.save(broken_buf, format="PNG")
    broken_png = broken_buf.getvalue()

    payload = {"png": edge_png}

    class FakeResp:
        def __init__(self, code, content):
            self.status_code = code
            self.content = content

    class FakeClient:
        def __init__(self, *args, **kwargs):
            pass

        def __enter__(self):
            return self

        def __exit__(self, *args):
            return False

        def post(self, url, **kwargs):
            assert "photoroom.com" in url
            return FakeResp(200, payload["png"])

    monkeypatch.setattr(httpx, "Client", FakeClient)

    messy = Image.new("RGB", (240, 240), (150, 120, 95))
    raw_buf = io.BytesIO()
    messy.save(raw_buf, format="JPEG")

    # 1. Edge-touching intact Photoroom cutout PASSES!
    out_ok, meta_ok = process_zero_chop_image(raw_buf.getvalue())
    assert out_ok is not None
    assert meta_ok["bg_removal_status"] == "PROCESSED"
    assert meta_ok["pipeline_tier"] == "TIER2_API_CUTOUT"
    assert meta_ok["bg_removal_model"] == "photoroom"
    assert meta_ok["output_suffix"] == "_cutout.png"
    assert meta_ok["border_pct"] > 5.0  # proves border contact no longer rejects intact Photoroom cutouts

    # 2. Broken/low-solidity Photoroom mask STILL rejected -> TIER2_ENHANCED!
    payload["png"] = broken_png
    out_fb, meta_fb = process_zero_chop_image(raw_buf.getvalue())
    assert out_fb is not None
    assert meta_fb["bg_removal_status"] == "PROCESSED"
    assert meta_fb["pipeline_tier"] == "TIER2_ENHANCED"
    assert meta_fb["output_suffix"] == "_enhanced.webp"
