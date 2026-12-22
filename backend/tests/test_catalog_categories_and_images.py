import io
import time
import pytest
from PIL import Image
from httpx import ASGITransport, AsyncClient

from app.core.config import settings
from app.main import app
from tests.conftest import issue_and_verify_test_token, verify_test_partner_aadhaar


def _make_sample_jpeg_bytes() -> bytes:
    buf = io.BytesIO()
    im = Image.new("RGB", (120, 120), (34, 139, 34))
    im.save(buf, format="JPEG", quality=85)
    return buf.getvalue()


@pytest.mark.asyncio
async def test_public_categories_and_hinglish_catalog_search():
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        cat_res = await client.get("/api/v1/categories")
        assert cat_res.status_code == 200
        categories = cat_res.json()
        slugs = {c["id"] for c in categories}
        expected = {
            "Vegetables", "Fruits", "Grocery", "Dairy", "Snacks",
            "Pooja", "Electrical", "MobileAccessories", "PersonalCare",
            "Cleaning", "Household", "Kitchen", "Stationery",
        }
        assert expected.issubset(slugs), f"Missing categories: {expected - slugs}"

        # Hinglish / English / Brand / SKU searches
        for q, expected_id in [
            ("pyaz", "cat_onion"),
            ("aloo", "cat_potato"),
            ("doodh", "cat_milk"),
            ("colgate", "cat_colgate"),
            ("8901314010012", "cat_colgate"),
            ("9w", "cat_led_bulb"),
            ("sarson tel", "cat_mustard_oil"),
            ("agarbatti", "cat_pooja_agarbatti"),
            ("namak", "cat_salt"),
        ]:
            sres = await client.get("/api/v1/catalog/global", params={"query": q})
            assert sres.status_code == 200
            ids = [x["id"] for x in sres.json()]
            assert expected_id in ids, f"Query '{q}' did not match '{expected_id}' (got {ids})"


@pytest.mark.asyncio
async def test_vendor_catalog_autofill_upload_and_admin_approval_flow():
    ts = int(time.time() * 100) % 100000000
    vendor_phone = f"95{ts:08d}"
    customer_phone = f"94{ts:08d}"
    adm_headers = {"X-Admin-Key": settings.ADMIN_API_KEY}

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        v_headers = await issue_and_verify_test_token(client, vendor_phone, "vendor")
        await verify_test_partner_aadhaar(client, v_headers, name="Ramesh Kumar")
        onboard = await client.post(
            "/api/v1/stores/onboard",
            headers=v_headers,
            json={
                "shop_name": "Bazaar Test Kirana",
                "owner_name": "Ramesh Kumar",
                "category": "Grocery",
                "latitude": 26.2200,
                "longitude": 85.3500,
                "village": "Minapur",
                "block": "Minapur",
                "district": "Muzaffarpur",
            },
        )
        assert onboard.status_code == 200
        store_id = onboard.json()["id"]

        assert (await client.post(f"/api/v1/admin/vendors/{store_id}/approve", headers=adm_headers)).status_code == 200
        assert (await client.patch("/api/v1/stores/status", headers=v_headers, json={"is_online": True})).status_code == 200

        # 1. Select existing master catalog item (Colgate) without manually sending image_url -> autofills verified image + brand + SKU
        master_add = await client.post(
            "/api/v1/vendor/products",
            headers=v_headers,
            json={
                "global_product_id": "cat_colgate",
                "category": "PersonalCare",
                "unit": "100 g",
                "variant": "100 g",
                "price": 52.0,
                "mrp": 58.0,
                "stock_quantity": 30,
                "in_stock": True,
            },
        )
        assert master_add.status_code == 200
        colgate = master_add.json()
        assert colgate["approval_status"] == "approved"
        assert colgate["image_status"] == "VERIFIED"
        assert "cat_colgate.jpg" in colgate["image_url"]
        assert colgate["brand"] == "Colgate"
        assert colgate["variant"] == "100 g"
        assert colgate["vendor_price"] == 52.0

        # 2. Invalid image upload must fail cleanly (400); genuine JPEG upload succeeds and serves 200
        bad_up = await client.post(
            "/api/v1/vendor/products/upload-image",
            headers=v_headers,
            files={"file": ("not_image.txt", b"not-an-image", "text/plain")},
        )
        assert bad_up.status_code == 400

        good_up = await client.post(
            "/api/v1/vendor/products/upload-image",
            headers=v_headers,
            files={"file": ("jaggery.jpg", _make_sample_jpeg_bytes(), "image/jpeg")},
        )
        assert good_up.status_code == 200
        up_url = good_up.json()["image_url"]
        assert up_url.startswith("/static/uploads/")

        static_check = await client.get(up_url)
        assert static_check.status_code == 200
        assert "image/jpeg" in static_check.headers.get("content-type", "")

        # 3. Uncataloged new product without photo -> empty image_url + MISSING_IMAGE + PENDING_APPROVAL (NEVER fake grocery URL)
        pending_add = await client.post(
            "/api/v1/vendor/products",
            headers=v_headers,
            json={
                "custom_name_en": "Desi Cow Ghee Local",
                "custom_name_hi": "देशी गाय घी लोकल",
                "category": "Dairy",
                "unit": "500 ml",
                "price": 320.0,
                "mrp": 335.0,
                "stock_quantity": 12,
                "in_stock": True,
                "is_new_product": True,
            },
        )
        assert pending_add.status_code == 200
        pend = pending_add.json()
        assert pend["approval_status"] == "pending_review"
        assert pend["image_status"] == "MISSING_IMAGE"
        assert pend["image_url"] == ""

        # Customer store view shows Colgate (APPROVED) and hides PENDING_APPROVAL item
        cust_prods_res = await client.get(f"/api/v1/stores/{store_id}/products")
        assert cust_prods_res.status_code == 200
        cust_ids = {p["id"] for p in cust_prods_res.json()}
        assert colgate["id"] in cust_ids
        assert pend["id"] not in cust_ids

        # Vendor's own view sees BOTH approved and pending products
        v_prods_res = await client.get("/api/v1/vendor/products", headers=v_headers)
        assert v_prods_res.status_code == 200
        v_ids = {p["id"] for p in v_prods_res.json()}
        assert colgate["id"] in v_ids
        assert pend["id"] in v_ids

        # Proposal item cannot be ordered directly before admin approval
        c_headers = await issue_and_verify_test_token(client, customer_phone, "customer")
        addr_res = await client.post(
            "/api/v1/addresses",
            headers=c_headers,
            json={
                "recipient_name": "Sita Devi",
                "phone": customer_phone,
                "village": "Minapur",
                "latitude": 26.2210,
                "longitude": 85.3510,
                "is_default": True,
            },
        )
        assert addr_res.status_code == 201
        blocked_order = await client.post(
            "/api/v1/orders",
            headers=c_headers,
            json={
                "store_id": store_id,
                "delivery_address_id": addr_res.json()["id"],
                "payment_method": "COD",
                "items": [{"product_id": pend["id"], "quantity": 1}],
            },
        )
        assert blocked_order.status_code == 400

        # 4. Admin sees pending vendor product & image issue audit, approves with verified uploaded image & promotes to catalog
        issues_res = await client.get("/api/v1/admin/catalog/image-issues", headers=adm_headers)
        assert issues_res.status_code == 200
        assert any(s["id"] == pend["id"] for s in issues_res.json()["store_issues"])

        pending_queue = await client.get("/api/v1/admin/vendor-products/pending", headers=adm_headers)
        assert pending_queue.status_code == 200
        assert any(p["id"] == pend["id"] for p in pending_queue.json())

        review_res = await client.post(
            f"/api/v1/admin/vendor-products/{pend['id']}/review",
            headers=adm_headers,
            json={
                "status": "APPROVED",
                "image_url": up_url,
                "promote_to_catalog": True,
                "notes": "Verified authentic ghee pack",
            },
        )
        assert review_res.status_code == 200
        reviewed = review_res.json()
        assert reviewed["approval_status"] == "approved"
        assert reviewed["image_status"] == "VERIFIED"
        assert reviewed["image_url"] == up_url
        assert reviewed["vendor_price"] == 320.0
        assert reviewed["stock_quantity"] == 12
        assert reviewed["promoted_catalog_id"] is not None

        # Customer store view now includes the newly approved product with exact verified image
        cust_after = await client.get(f"/api/v1/stores/{store_id}/products")
        assert cust_after.status_code == 200
        after_map = {p["id"]: p for p in cust_after.json()}
        assert pend["id"] in after_map
        assert after_map[pend["id"]]["image_url"] == up_url

        # 5. Admin custom category CRUD works dynamically
        create_cat = await client.post(
            "/api/v1/admin/categories",
            headers=adm_headers,
            json={
                "id": "SeasonalSpecials",
                "name_en": "Festival Specials",
                "name_hi": "त्योहार विशेष",
                "icon_key": "wb_sunny",
                "subcategories": ["Chhath Puja"],
                "sort_order": 5,
            },
        )
        assert create_cat.status_code == 200
        cats_after = (await client.get("/api/v1/categories")).json()
        assert any(c["id"] == "SeasonalSpecials" for c in cats_after)
        assert (await client.delete("/api/v1/admin/categories/SeasonalSpecials", headers=adm_headers)).status_code == 200
