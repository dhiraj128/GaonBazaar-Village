import io
import json
import secrets
from unittest.mock import AsyncMock, patch

import pytest
from httpx import ASGITransport, AsyncClient
from PIL import Image
from sqlalchemy import select

from app.db.session import AsyncSessionLocal
from app.main import app
from app.models.base import GlobalCatalogItem, PendingCatalogSubmission, Store
from app.services.barcode_service import (
    barcode_lookup_variants,
    clean_product_title,
    format_pack_size,
    make_square_white_webp,
    normalize_barcode,
    resolve_barcode_3tier,
)
from tests.conftest import issue_and_verify_test_token, verify_test_partner_aadhaar

FORBIDDEN_VENDOR_KEYS = {
    "platform_markup",
    "admin_markup_override",
    "effective_markup",
    "display_price",
    "customer_price",
    "item_margin",
    "review_reason",
}


def _unique_phone() -> str:
    return f"9{secrets.randbelow(900000000) + 100000000}"


def _make_sample_jpeg(w: int = 180, h: int = 120) -> bytes:
    buf = io.BytesIO()
    Image.new("RGB", (w, h), (220, 120, 40)).save(buf, format="JPEG", quality=85)
    return buf.getvalue()


def test_barcode_normalization_variants_and_formatting():
    assert normalize_barcode(" 890-1491 367219 ") == "8901491367219"
    assert "0012345678905" in barcode_lookup_variants("012345678905")  # UPC-A -> EAN-13
    assert "012345678905" in barcode_lookup_variants("0012345678905")  # EAN-13 -> UPC-A
    assert "89012345" in barcode_lookup_variants("8901-2345")  # EAN-8
    assert format_pack_size("22g") == "1 pack (22 g)"
    assert format_pack_size("500 g") == "1 pack (500 g)"
    assert format_pack_size("") == "1 pack"
    assert clean_product_title("kurkure masala munch") == "Kurkure Masala Munch"
    assert clean_product_title("masala munch", brand="Kurkure") == "Kurkure Masala Munch"


def test_square_white_webp_pads_and_rejects_tiny_icons():
    jpeg = _make_sample_jpeg(200, 100)
    webp = make_square_white_webp(jpeg, size=512)
    with Image.open(io.BytesIO(webp)) as out:
        assert out.format == "WEBP"
        assert out.size == (512, 512)
        # Corners should be pure/near white padding
        r, g, b = out.getpixel((2, 2))
        assert r >= 250 and g >= 250 and b >= 250

    tiny = _make_sample_jpeg(32, 32)
    with pytest.raises(ValueError, match="too low|too small"):
        make_square_white_webp(tiny, size=512)


@pytest.mark.asyncio
async def test_3tier_barcode_lookup_merge_cache_and_tier1_hit():
    bc = "8901491999112"
    # High-res 480x480 crisp synthetic packshot so quality gate (>=350px + sharpness) passes
    from PIL import Image, ImageDraw
    import io as _io
    _im = Image.new("RGB", (480, 480), (255, 255, 255))
    _dr = ImageDraw.Draw(_im)
    _dr.rectangle([90, 90, 390, 390], fill=(210, 50, 30), outline=(20, 20, 20), width=4)
    _dr.rectangle([110, 180, 370, 210], fill=(255, 230, 90))
    _dr.rectangle([110, 260, 370, 285], fill=(255, 255, 255))
    _buf = _io.BytesIO()
    _im.save(_buf, format="JPEG", quality=92)
    img_bytes = _buf.getvalue()

    class _FakeResp:
        def __init__(self, status_code: int, json_body=None, content: bytes = b"", headers=None):
            self.status_code = status_code
            self._json = json_body
            self.content = content
            self.headers = headers or {}

        def json(self):
            return self._json

    class _FakeHttp:
        def __init__(self):
            self.calls = []

        async def get(self, url: str, **_kwargs):
            self.calls.append(url)
            if "openfoodfacts.org" in url:
                # OFF returns name + weight, missing image
                return _FakeResp(200, {"status": 1, "product": {"product_name": "kurkure masala munch", "brands": "Kurkure", "quantity": "22g", "categories_tags": ["en:snacks"]}})
            if "openbeautyfacts.org" in url:
                return _FakeResp(404)
            if "openproductsfacts.org" in url:
                # OPF supplies usable image URL
                return _FakeResp(200, {"status": 1, "product": {"image_front_url": "https://cdn.example.org/kurkure.jpg"}})
            if url == "https://cdn.example.org/kurkure.jpg":
                return _FakeResp(200, content=img_bytes, headers={"content-type": "image/jpeg"})
            return _FakeResp(404)

    fake_http = _FakeHttp()
    async with AsyncSessionLocal() as db:
        old = (await db.execute(select(GlobalCatalogItem).where(GlobalCatalogItem.sku_barcode_normalized == bc))).scalars().first()
        if old:
            await db.delete(old)
            await db.commit()

        match, tier_hit = await resolve_barcode_3tier(db, f"890-1491-999112", http_client=fake_http, allow_external_in_testing=True)
        assert tier_hit == 3
        assert match is not None
        assert match["name_en"] == "Kurkure Masala Munch"
        assert match["pack_size"] == "1 pack (22 g)"
        assert match["image_verified"] is False
        assert match["is_catalog_verified"] is False
        assert match["image_source"] == "external_needs_review"
        assert match["image_url"].startswith("/static/uploads/global_catalog/") or "supabase.co/storage/v1/object/public/" in match["image_url"]
        for k in FORBIDDEN_VENDOR_KEYS:
            assert k not in match

        # Second scan hits Tier 1 with ZERO external HTTP calls
        fake_http.calls.clear()
        match2, tier2 = await resolve_barcode_3tier(db, bc, http_client=fake_http, allow_external_in_testing=True)
        assert tier2 == 1
        assert match2["name_en"] == "Kurkure Masala Munch"
        assert fake_http.calls == []


@pytest.mark.asyncio
async def test_pending_catalog_queue_csv_import_vendor_privacy_and_admin_live_overview():
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as client:
        v_headers = await issue_and_verify_test_token(client, _unique_phone(), role="vendor")
        adm_headers = await issue_and_verify_test_token(client, "9800000099", role="admin")
        await verify_test_partner_aadhaar(client, v_headers, name="Barcode Tester")

        st_res = await client.post(
            "/api/v1/stores/onboard",
            headers=v_headers,
            json={
                "shop_name": "Barcode Test Kirana",
                "owner_name": "Barcode Tester",
                "category": "Grocery",
                "latitude": 26.2245,
                "longitude": 85.3512,
                "village": "Minapur",
                "block": "Minapur",
                "district": "Muzaffarpur",
                "state": "Bihar",
                "pin_code": "843128",
                "payout_method": "upi",
                "upi_id": "bctest@okicici",
            },
        )
        assert st_res.status_code == 200, st_res.text
        store_id = st_res.json()["id"]
        async with AsyncSessionLocal() as db:
            st_obj = (await db.execute(select(Store).where(Store.id == store_id))).scalars().first()
            st_obj.is_approved = True
            st_obj.is_online = True
            await db.commit()

        # Vendor submits a missing EAN barcode -> queued in pending_catalog_submissions (NOT global_catalog directly)
        missing_bc = "8901234567890"
        add_res = await client.post(
            "/api/v1/vendor/products",
            headers=v_headers,
            json={
                "product_name": "local spice mix",
                "category": "Snacks",
                "sku_barcode": "890-1234-567890",
                "unit": "50g",
                "vendor_price": 20,
                "mrp": 20,
                "stock_quantity": 10,
            },
        )
        assert add_res.status_code == 200, add_res.text
        for k in FORBIDDEN_VENDOR_KEYS:
            assert k not in add_res.json()

        # Vendor barcode lookup strictly omits markup/display_price even for in-store product
        lk_res = await client.get(f"/api/v1/catalog/barcode/{missing_bc}", headers=v_headers)
        assert lk_res.status_code == 200
        lk_json = lk_res.json()
        assert lk_json["in_store"] is True
        for k in FORBIDDEN_VENDOR_KEYS:
            assert k not in (lk_json.get("store_product") or {})

        # Pending Catalog Queue lists the submission; Admin publishes it to global_catalog
        q_rows = (await client.get("/api/v1/admin/catalog/pending-submissions?status_filter=pending", headers=adm_headers)).json()
        sub = next(r for r in q_rows if r["barcode_normalized"] == missing_bc)
        pub = await client.post(
            f"/api/v1/admin/catalog/pending-submissions/{sub['id']}/publish",
            headers=adm_headers,
            json={"name_en": "Local Spice Mix", "brand": "Shree", "pack_size": "50 g", "reference_mrp": 20},
        )
        assert pub.status_code == 200, pub.text
        assert pub.json()["catalog_item"]["is_catalog_verified"] is True

        # Subsequent barcode scan hits Tier 1 immediately with canonical name
        lk2 = (await client.get(f"/api/v1/catalog/barcode/{missing_bc}", headers=v_headers)).json()
        assert lk2["tier_hit"] == 1
        assert lk2["catalog_item"]["name_en"] == "Shree Local Spice Mix"
        assert lk2["catalog_item"]["pack_size"] == "1 pack (50 g)"

        # Admin CSV Bulk Import (valid + duplicate update + invalid skipped)
        csv_payload = (
            "barcode,name_en,name_hi,brand,category_key,pack_size,reference_mrp,image_url\n"
            "8901719119999,parle g gold,पार्ले जी गोल्ड,Parle,Snacks,100g,10,\n"
            "8901719119999,Parle-G Gold Biscuits,पार्ले-जी गोल्ड,Parle,Snacks,100 g,15,\n"
            "123,Invalid Short Barcode,,,,,\n"
        )
        imp = await client.post("/api/v1/admin/catalog/import-csv", headers=adm_headers, json={"csv_text": csv_payload})
        assert imp.status_code == 200, imp.text
        imp_j = imp.json()
        assert imp_j["total_rows"] == 3
        assert imp_j["inserted"] == 1
        assert imp_j["updated"] == 1
        assert imp_j["skipped"] == 1

        # Admin Overview & Settings return real DB counts & live 6-tier 80/20 delivery tiers (0-0.5km ₹5, 0.5-1km ₹10, ...)
        ov = (await client.get("/api/v1/admin/overview?scope=production", headers=adm_headers)).json()
        assert "pending_product_reviews" in ov and "pending_catalog_queue" in ov
        stgs = (await client.get("/api/v1/admin/settings", headers=adm_headers)).json()
        assert len(stgs["delivery_tiers"]) == 6
        assert stgs["delivery_tiers"][0]["customer_fee"] == 5.0
        assert stgs["delivery_tiers"][0]["runner_payout"] == 4.0
        assert stgs["delivery_tiers"][0]["platform_share"] == 1.0
