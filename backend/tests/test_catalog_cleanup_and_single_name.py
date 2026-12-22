import json
import time
import pytest
from httpx import AsyncClient, ASGITransport
from sqlalchemy.future import select

from app.main import app
from app.db.session import AsyncSessionLocal
from app.models.base import GlobalCatalogItem
from app.services.catalog_service import (
    DUMMY_BRAND_NAMES,
    ensure_categories_and_catalog_seeded,
)
from tests.conftest import issue_and_verify_test_token, verify_test_partner_aadhaar


@pytest.mark.asyncio
async def test_catalog_cleanup_multilingual_search_single_name_and_barcode_enrichment():
    async with AsyncSessionLocal() as db:
        await ensure_categories_and_catalog_seeded(db)
        rows = (await db.execute(select(GlobalCatalogItem))).scalars().all()
        assert len(rows) >= 100
        for r in rows:
            if r.brand:
                assert r.brand.strip().lower() not in DUMMY_BRAND_NAMES, f"Dummy brand found on {r.id}: {r.brand}"
            if r.id in ("cat_onion", "cat_potato", "cat_tomato", "cat_milk", "cat_bhindi"):
                assert r.default_unit == "", f"Loose item {r.id} should not force fixed weight: {r.default_unit}"
        # Confirm packaged barcode item preserves exact pack size
        amul = next((r for r in rows if r.id == "cat_amul_milk"), None)
        assert amul is not None
        assert amul.default_unit == "500 ml"
        assert amul.brand == "Amul"

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        # 1. Verify EN/HI/Hinglish search parity with zero stock/available fields
        print("\n=== SEARCH PROOF ===")
        for q in ("Bhindi", "Ladyfinger", "भिंडी"):
            res = await client.get(f"/api/v1/catalog/global?query={q}")
            assert res.status_code == 200
            data = res.json()
            assert any(i["id"] == "cat_bhindi" for i in data), f"Query '{q}' missed cat_bhindi"
            print(f"SEARCH '{q}' ->", json.dumps([{"id": i["id"], "name_en": i["name_en"], "name_hi": i["name_hi"], "brand": i["brand"], "default_unit": i["default_unit"]} for i in data[:3]], ensure_ascii=False))
            for item in data:
                assert "stock_quantity" not in item
                assert "in_stock" not in item
                assert "available" not in item

        for q in ("Pyaaz", "Onion", "प्याज"):
            res = await client.get(f"/api/v1/catalog/global?query={q}")
            assert res.status_code == 200
            data = res.json()
            assert any(i["id"] == "cat_onion" for i in data), f"Query '{q}' missed cat_onion"
            onion = next(i for i in data if i["id"] == "cat_onion")
            assert onion["brand"] is None
            assert onion["default_unit"] == ""
            print(f"SEARCH '{q}' ->", json.dumps([{"id": i["id"], "name_en": i["name_en"], "name_hi": i["name_hi"], "brand": i["brand"], "default_unit": i["default_unit"]} for i in data[:3]], ensure_ascii=False))

        # 2. Verify single product_name save (EN, Hinglish, HI) + blank brand + barcode auto-enrichment
        ts = int(time.time() * 100) % 100000000
        v_phone = f"94{ts:08d}"
        v_headers = await issue_and_verify_test_token(client, v_phone, "vendor", "Ramesh Kirana")
        await verify_test_partner_aadhaar(client, v_headers, name="Ramesh Kirana")
        st_res = await client.post(
            "/api/v1/stores/onboard",
            headers=v_headers,
            json={
                "shop_name": "Ramesh General Store",
                "owner_name": "Ramesh Kirana",
                "category": "Grocery",
                "latitude": 26.3245,
                "longitude": 85.2639,
                "village": "Chatursi",
                "block": "Minapur",
                "district": "Muzaffarpur",
                "payout_method": "upi",
                "upi_id": f"ramesh{ts % 10000}@okicici",
            },
        )
        assert st_res.status_code in (200, 201), st_res.text

        # (a) Hinglish single product_name + blank brand
        print("\n=== SAVE PROOF ===")
        r_hinglish = await client.post(
            "/api/v1/vendor/products",
            headers=v_headers,
            json={
                "product_name": "Bhindi",
                "category": "Vegetables",
                "brand": "",
                "unit": "500 g",
                "vendor_price": 25.0,
                "stock_quantity": 12,
            },
        )
        assert r_hinglish.status_code == 200, r_hinglish.text
        j1 = r_hinglish.json()
        print("SAVE HINGLISH 'Bhindi' (blank brand) ->", json.dumps({"name_en": j1["name_en"], "name_hi": j1["name_hi"], "brand": j1["brand"], "unit": j1["unit"], "stock_quantity": j1["stock_quantity"]}, ensure_ascii=False))
        assert "bhindi" in j1["name_en"].lower()
        assert "भिंडी" in j1["name_hi"]
        assert j1["brand"] is None

        # (b) English single product_name + blank brand
        r_en = await client.post(
            "/api/v1/vendor/products",
            headers=v_headers,
            json={
                "product_name": "Ladyfinger",
                "category": "Vegetables",
                "brand": "",
                "unit": "1 kg",
                "vendor_price": 45.0,
                "stock_quantity": 8,
            },
        )
        assert r_en.status_code == 200, r_en.text
        j2 = r_en.json()
        print("SAVE ENGLISH 'Ladyfinger' (blank brand) ->", json.dumps({"name_en": j2["name_en"], "name_hi": j2["name_hi"], "brand": j2["brand"], "unit": j2["unit"], "stock_quantity": j2["stock_quantity"]}, ensure_ascii=False))
        assert "bhindi" in j2["name_en"].lower() or "ladyfinger" in j2["name_en"].lower()
        assert "भिंडी" in j2["name_hi"]
        assert j2["brand"] is None

        # (c) Hindi single product_name + blank brand
        r_hi = await client.post(
            "/api/v1/vendor/products",
            headers=v_headers,
            json={
                "product_name": "प्याज",
                "category": "Vegetables",
                "brand": "",
                "unit": "2 kg",
                "vendor_price": 60.0,
                "stock_quantity": 15,
            },
        )
        assert r_hi.status_code == 200, r_hi.text
        j3 = r_hi.json()
        print("SAVE HINDI 'प्याज' (blank brand) ->", json.dumps({"name_en": j3["name_en"], "name_hi": j3["name_hi"], "brand": j3["brand"], "unit": j3["unit"], "stock_quantity": j3["stock_quantity"]}, ensure_ascii=False))
        assert "pyaaz" in j3["name_en"].lower() or "onion" in j3["name_en"].lower()
        assert "प्याज" in j3["name_hi"] or "प्याज़" in j3["name_hi"]
        assert j3["brand"] is None

        # (d) New packaged EAN barcode item auto-enriches global_catalog
        new_barcode = "8909998887776"
        r_bc = await client.post(
            "/api/v1/vendor/products",
            headers=v_headers,
            json={
                "product_name": "Bikaner Roasted Chana",
                "category": "Snacks",
                "brand": "Bikaner",
                "sku_barcode": new_barcode,
                "unit": "200 g",
                "vendor_price": 40.0,
                "mrp": 45.0,
                "stock_quantity": 10,
            },
        )
        assert r_bc.status_code == 200, r_bc.text
        # Missing/unverified vendor EAN barcodes go to Admin Pending Catalog Queue (never pollute global_catalog directly)
        g_lookup = await client.get(f"/api/v1/catalog/global?query={new_barcode}")
        assert g_lookup.status_code == 200
        g_hits = g_lookup.json()
        assert not any(i["sku_barcode"] == new_barcode for i in g_hits), f"Unverified barcode {new_barcode} polluted global_catalog"
        adm_headers = await issue_and_verify_test_token(client, "9800000099", "admin")
        q_res = await client.get("/api/v1/admin/catalog/pending-submissions?status_filter=pending", headers=adm_headers)
        assert q_res.status_code == 200, q_res.text
        q_hits = q_res.json()
        assert any(i["barcode_normalized"] == new_barcode for i in q_hits), f"Barcode {new_barcode} not queued in pending_catalog_submissions"
        print("BARCODE QUEUED LOOKUP ->", json.dumps([{"id": i["id"], "name_en": i["name_en"], "barcode_normalized": i["barcode_normalized"]} for i in q_hits if i["barcode_normalized"] == new_barcode], ensure_ascii=False))

        # (e) Seeded Indian mobile phone search returns structured specs; adding inherits specs & keeps IMEI OFF by default
        mob_res = await client.get("/api/v1/catalog/global?query=Samsung%20Galaxy%20A16%205G")
        assert mob_res.status_code == 200
        mob_hits = mob_res.json()
        a16 = next((i for i in mob_hits if i["id"] == "cat_mob_samsung_a16_5g"), None)
        assert a16 is not None
        assert a16["brand"] == "Samsung"
        assert a16["image_url"] == ""
        assert a16["requires_serial_tracking"] is False
        assert a16["specifications"]["display"] == '6.7" FHD+ Super AMOLED, 90Hz'
        assert a16["specifications"]["battery"] == "5000 mAh"
        print("SEEDED MOBILE ->", json.dumps({"id": a16["id"], "name_en": a16["name_en"], "brand": a16["brand"], "specifications": a16["specifications"]}, ensure_ascii=False))

        sp_mob = await client.post(
            "/api/v1/vendor/products",
            headers=v_headers,
            json={
                "global_product_id": "cat_mob_samsung_a16_5g",
                "category": "Mobiles",
                "unit": "Piece",
                "vendor_price": 17999.0,
                "mrp": 18999.0,
                "stock_quantity": 4,
            },
        )
        assert sp_mob.status_code == 200, sp_mob.text
        mob_json = sp_mob.json()
        assert mob_json["requires_serial_tracking"] is False
        assert mob_json["specifications"]["processor"] == "MediaTek Dimensity 6300"
        assert mob_json["warranty_info"] == "1 Year Brand Warranty"

        # (f) Brand-new custom phone without barcode does NOT pollute unverified global_catalog directly; stays in store pending review
        r_new_mob = await client.post(
            "/api/v1/vendor/products",
            headers=v_headers,
            json={
                "product_name": "Lava Blaze 3 5G",
                "category": "Mobiles",
                "brand": "Lava",
                "unit": "Piece",
                "vendor_price": 11499.0,
                "stock_quantity": 3,
                "specifications": {
                    "display": "6.56\" HD+ 90Hz",
                    "processor": "Dimensity 6300",
                    "battery": "5000 mAh",
                    "network": "5G",
                },
            },
        )
        assert r_new_mob.status_code == 200, r_new_mob.text
        new_mob_json = r_new_mob.json()
        assert new_mob_json["approval_status"] == "pending_review"
        assert new_mob_json["specifications"]["processor"] == "Dimensity 6300"
        lava_lookup = await client.get("/api/v1/catalog/global?query=Lava%20Blaze%203")
        assert lava_lookup.status_code == 200
        assert not any("lava blaze 3" in i["name_en"].lower() for i in lava_lookup.json())
        print("CUSTOM MOBILE KEPT OUT OF GLOBAL CATALOG ->", json.dumps({"id": new_mob_json["id"], "name_en": new_mob_json["name_en"], "approval_status": new_mob_json["approval_status"]}, ensure_ascii=False))
