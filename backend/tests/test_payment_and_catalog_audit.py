import hmac
import hashlib
import time
from pathlib import Path
from PIL import Image
import pytest
from httpx import ASGITransport, AsyncClient
from sqlalchemy.future import select

from app.core.config import settings
from app.db.session import AsyncSessionLocal
from app.main import app
from app.models.base import GlobalCatalogItem, SavedCardToken, StoreProduct
from app.services.catalog_service import (
    CATALOG_IMAGES_DIR,
    DEFAULT_CATEGORIES,
    EXTRA_VERIFIED_CATALOG_ITEMS,
    MASTER_CATALOG_SEED,
    ensure_categories_and_catalog_seeded,
)
from tests.conftest import issue_and_verify_test_token, verify_test_partner_aadhaar


@pytest.mark.asyncio
async def test_capabilities_official_razorpay_bank_codes_and_emi_metadata():
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        res = await client.get("/api/v1/payments/capabilities")
        assert res.status_code == 200
        caps = res.json()
        bank_codes = {b["code"] for b in caps.get("netbanking_banks", [])}
        # Confirm official Razorpay retail bank codes when online gateway configured
        if caps.get("netbanking_enabled"):
            assert "BARB_R" in bank_codes
            assert "PUNB_R" in bank_codes
            assert "BARB" not in bank_codes
            assert "PUNB" not in bank_codes
        assert "credit_card_emi_enabled" in caps
        assert "debit_card_emi_enabled" in caps
        assert "emi_min_amount_inr" in caps
        assert "saved_cards_enabled" in caps


@pytest.mark.asyncio
async def test_saved_cards_strict_customer_isolation_and_coft_gate(monkeypatch):
    ts = int(time.time() * 100) % 100000000
    phone_a = f"91{ts:08d}"
    phone_b = f"92{ts:08d}"

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        h_a = await issue_and_verify_test_token(client, phone_a, "customer")
        h_b = await issue_and_verify_test_token(client, phone_b, "customer")
        me_a = (await client.get("/api/v1/auth/me", headers=h_a)).json()["id"]

        # Disabled while COFT pending -> HTTP 410 on endpoints
        monkeypatch.setattr(settings, "RAZORPAY_SAVED_CARDS_ENABLED", False)
        r_disabled = await client.get("/api/v1/payments/saved-cards", headers=h_a)
        assert r_disabled.status_code == 410

        # Active COFT -> create card for Customer A and ensure Customer B cannot read or delete it
        monkeypatch.setattr(settings, "RAZORPAY_SAVED_CARDS_ENABLED", True)
        async with AsyncSessionLocal() as db:
            db.add(
                SavedCardToken(
                    user_id=me_a,
                    razorpay_customer_id="cust_iso_a",
                    token_id="tok_iso_secret_1",
                    network="Visa",
                    card_type="credit",
                    issuer="HDFC Bank",
                    last4="4242",
                    expiry_month="10",
                    expiry_year="2029",
                    is_active=True,
                )
            )
            await db.commit()

        cards_a = await client.get("/api/v1/payments/saved-cards", headers=h_a)
        assert cards_a.status_code == 200
        assert len(cards_a.json()["cards"]) == 1

        cards_b = await client.get("/api/v1/payments/saved-cards", headers=h_b)
        assert cards_b.status_code == 200
        assert len(cards_b.json()["cards"]) == 0

        del_b = await client.delete("/api/v1/payments/saved-cards/tok_iso_secret_1", headers=h_b)
        assert del_b.status_code == 404

        # Verify card-enrollment/verify handles same-user idempotency and rejects cross-user token_id hijacking (409)
        import hashlib, hmac
        pay_id = "pay_iso_dup_0001"
        ord_id = "order_iso_dup_1"
        sig = hmac.new(
            settings.RESOLVED_RAZORPAY_KEY_SECRET.encode("utf-8"),
            f"{ord_id}|{pay_id}".encode("utf-8"),
            hashlib.sha256,
        ).hexdigest()

        enroll_a1 = await client.post(
            "/api/v1/payments/card-enrollment/verify",
            headers=h_a,
            json={
                "razorpay_order_id": ord_id,
                "razorpay_payment_id": pay_id,
                "razorpay_signature": sig,
                "consent_given": True,
            },
        )
        assert enroll_a1.status_code == 200, enroll_a1.text

        # Repeat enrollment by same customer succeeds idempotently
        enroll_a2 = await client.post(
            "/api/v1/payments/card-enrollment/verify",
            headers=h_a,
            json={
                "razorpay_order_id": ord_id,
                "razorpay_payment_id": pay_id,
                "razorpay_signature": sig,
                "consent_given": True,
            },
        )
        assert enroll_a2.status_code == 200, enroll_a2.text

        # Different customer attempting to enroll the exact same token_id must get 409 Conflict
        enroll_b = await client.post(
            "/api/v1/payments/card-enrollment/verify",
            headers=h_b,
            json={
                "razorpay_order_id": ord_id,
                "razorpay_payment_id": pay_id,
                "razorpay_signature": sig,
                "consent_given": True,
            },
        )
        assert enroll_b.status_code == 409, enroll_b.text


@pytest.mark.asyncio
async def test_all_catalog_images_and_thumbnails_exist_and_repair_bad_urls():
    img_dir = Path(CATALOG_IMAGES_DIR)
    thumbs_dir = img_dir / "thumbs"
    assert img_dir.is_dir()
    assert thumbs_dir.is_dir()

    all_referenced = set()
    for c in DEFAULT_CATEGORIES:
        all_referenced.add(Path(c["image_url"]).name)
    for item in (*MASTER_CATALOG_SEED, *EXTRA_VERIFIED_CATALOG_ITEMS):
        all_referenced.add(Path(item["image_url"]).name)

    for fname in sorted(all_referenced):
        fp = img_dir / fname
        tp = thumbs_dir / fname
        assert fp.is_file(), f"Missing catalog image {fp}"
        assert tp.is_file(), f"Missing thumbnail {tp}"
        with Image.open(fp) as im:
            assert im.width >= 300 and im.height >= 300
        with Image.open(tp) as tim:
            assert tim.width <= 280 and tim.height <= 280

    # Inject bad StoreProduct URLs cleanly in test DB and verify startup repair fixes them safely
    async with AsyncSessionLocal() as db:
        bad_sp = StoreProduct(
            store_id="str_01",
            custom_name_en="Test Chakki Atta Repair",
            custom_name_hi="टेस्ट आटा",
            category="Grocery",
            unit="5 kg",
            price=180.0,
            image_url="https://vxewgvrjhjpntfvsmuez.supabase.co/storage/v1/object/public/product-images/cat_onion.jpg",
            image_status="VERIFIED",
        )
        ex_sp = StoreProduct(
            store_id="str_01",
            custom_name_en="Placeholder Broken Product",
            custom_name_hi="टूटा उत्पाद",
            category="Grocery",
            unit="1 kg",
            price=90.0,
            image_url="https://example.com/oil.jpg",
            image_status="VERIFIED",
        )
        db.add_all([bad_sp, ex_sp])
        await db.commit()
        bad_id, ex_id = bad_sp.id, ex_sp.id

    async with AsyncSessionLocal() as db:
        await ensure_categories_and_catalog_seeded(db)

    async with AsyncSessionLocal() as db:
        fixed_bad = (await db.execute(select(StoreProduct).where(StoreProduct.id == bad_id))).scalars().first()
        fixed_ex = (await db.execute(select(StoreProduct).where(StoreProduct.id == ex_id))).scalars().first()
        assert fixed_bad is not None and "cat_atta.jpg" in fixed_bad.image_url
        assert fixed_ex is not None and fixed_ex.image_url == "" and fixed_ex.image_status == "MISSING_IMAGE"

        cat_elec = (await db.execute(select(GlobalCatalogItem).where(GlobalCatalogItem.id == "cat_electronics"))).scalars().first()
        assert cat_elec is not None and "LED TV" in (cat_elec.name_en or "")


@pytest.mark.asyncio
async def test_vendor_barcode_lookup_and_variant_gallery_sync_to_customer():
    ts = int(time.time() * 100) % 100000000
    vendor_phone = f"93{ts:08d}"
    adm_headers = {"X-Admin-Key": settings.ADMIN_API_KEY}

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        v_headers = await issue_and_verify_test_token(client, vendor_phone, "vendor")
        await verify_test_partner_aadhaar(client, v_headers, name="Sohan Apparel")
        st_res = await client.post(
            "/api/v1/stores/onboard",
            headers=v_headers,
            json={
                "shop_name": "Gramin Vastra Kendra",
                "owner_name": "Sohan Apparel",
                "category": "Fashion",
                "latitude": 26.2230,
                "longitude": 85.3520,
                "village": "Minapur",
                "block": "Minapur",
                "district": "Muzaffarpur",
            },
        )
        assert st_res.status_code == 200
        store_id = st_res.json()["id"]
        assert (await client.post(f"/api/v1/admin/vendors/{store_id}/approve", headers=adm_headers)).status_code == 200
        assert (await client.patch("/api/v1/stores/status", headers=v_headers, json={"is_online": True})).status_code == 200

        # 1. Barcode lookup returns both catalog_item and global_item keys
        b_res = await client.get("/api/v1/catalog/barcode/8901314010012", headers=v_headers)
        assert b_res.status_code == 200
        b_data = b_res.json()
        assert b_data["found"] is True
        assert b_data["catalog_item"]["id"] == "cat_colgate"
        assert b_data["global_item"]["id"] == "cat_colgate"

        # 2. Vendor publishes Fashion Kurta with color-specific images -> Customer store feed receives exact variant & gallery URLs
        add_res = await client.post(
            "/api/v1/vendor/products",
            headers=v_headers,
            json={
                "global_product_id": "cat_kurta_white",
                "category": "Fashion",
                "unit": "1 piece",
                "price": 599.0,
                "mrp": 799.0,
                "stock_quantity": 10,
                "in_stock": True,
                "image_url": "/product-images/cat_kurta_white.jpg",
                "gallery_urls": ["/product-images/cat_kurta_white.jpg", "/product-images/cat_kurta_blue.jpg"],
                "variants": [
                    {
                        "id": "v_white_m",
                        "label": "M / White",
                        "size": "M",
                        "colour": "White",
                        "vendor_price": 599.0,
                        "mrp": 799.0,
                        "stock_quantity": 5,
                        "image_url": "/product-images/cat_kurta_white.jpg",
                    },
                    {
                        "id": "v_blue_l",
                        "label": "L / Navy Blue",
                        "size": "L",
                        "colour": "Navy Blue",
                        "vendor_price": 649.0,
                        "mrp": 849.0,
                        "stock_quantity": 5,
                        "image_url": "/product-images/cat_kurta_blue.jpg",
                    },
                ],
            },
        )
        assert add_res.status_code == 200
        created_kurta = add_res.json()
        # Fashion always requires Admin review before appearing in Customer store feed
        assert created_kurta["approval_status"] == "pending_review"
        hidden_feed = await client.get(f"/api/v1/stores/{store_id}/products")
        assert hidden_feed.status_code == 200 and len(hidden_feed.json()) == 0
        rev_ok = await client.post(
            f"/api/v1/admin/vendor-products/{created_kurta['id']}/review",
            headers=adm_headers,
            json={"status": "approved"},
        )
        assert rev_ok.status_code == 200, rev_ok.text

        cust_feed = await client.get(f"/api/v1/stores/{store_id}/products")
        assert cust_feed.status_code == 200
        prods = cust_feed.json()
        assert len(prods) == 1
        p = prods[0]
        assert p["thumbnail_url"] == "/product-images/thumbs/cat_kurta_white.jpg"
        assert "/product-images/cat_kurta_blue.jpg" in p["gallery_urls"]
        assert p["variants"][0]["image_url"] == "/product-images/cat_kurta_white.jpg"
        assert p["variants"][1]["image_url"] == "/product-images/cat_kurta_blue.jpg"
