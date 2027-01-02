import base64
import io
import time
from datetime import datetime, timedelta, timezone
import pytest
from PIL import Image
from httpx import ASGITransport, AsyncClient
from sqlalchemy import select, update

from app.core.config import settings
from app.db.session import AsyncSessionLocal
from app.main import app
from app.models.base import Order, StoreProduct
from tests.conftest import issue_and_verify_test_token, verify_test_partner_aadhaar


def _make_rect_jpeg_bytes(w: int = 200, h: int = 100) -> bytes:
    buf = io.BytesIO()
    im = Image.new("RGB", (w, h), (180, 60, 20))
    im.save(buf, format="JPEG", quality=85)
    return buf.getvalue()


@pytest.mark.asyncio
async def test_vendor_overhaul_catalog_barcode_translation_crud_gst_tickets_and_finance():
    ts = int(time.time() * 100) % 100000000
    v_phone = f"93{ts:08d}"
    c_phone = f"92{ts:08d}"
    r_phone = f"91{ts:08d}"
    adm_headers = {"X-Admin-Key": settings.ADMIN_API_KEY}

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        # 1. Verify new/replaced catalog images & thumbnails serve HTTP 200 cleanly
        for gid in (
            "cat_chilli_powder",
            "cat_ghee",
            "cat_cauliflower",
            "cat_coriander_powder",
            "cat_garam_masala",
            "cat_besan",
            "cat_poha",
            "cat_biscuits",
            "cat_notebook",
        ):
            img_res = await client.get(f"/product-images/{gid}.jpg")
            assert img_res.status_code == 200, f"Missing catalog asset /product-images/{gid}.jpg"
            assert "image/jpeg" in img_res.headers.get("content-type", "")
            thumb_res = await client.get(f"/product-images/thumbs/{gid}.jpg")
            assert thumb_res.status_code == 200, f"Missing thumb /product-images/thumbs/{gid}.jpg"

        # 2. Multilingual, typo-tolerant & Hinglish catalog search + auto-translation + barcode lookup
        for q, expected_id in [
            ("lal mirch", "cat_chilli_powder"),
            ("gobi", "cat_cauliflower"),
            ("desi ghee", "cat_ghee"),
            ("besan", "cat_besan"),
            ("tumeric", "cat_turmeric"),
        ]:
            s_res = await client.get("/api/v1/catalog/global", params={"query": q})
            assert s_res.status_code == 200
            assert expected_id in [i["id"] for i in s_res.json()], f"'{q}' missed {expected_id}"

        tr_en_hi = await client.post("/api/v1/catalog/translate", json={"text": "Tata Pure Red Chilli Powder", "source_lang": "en"})
        assert tr_en_hi.status_code == 200
        assert "टाटा" in tr_en_hi.json()["name_hi"]
        assert "मिर्च" in tr_en_hi.json()["name_hi"]

        tr_hi_en = await client.post("/api/v1/catalog/translate", json={"text": "ताज़ा आलू"})
        assert tr_hi_en.status_code == 200
        assert "Potato" in tr_hi_en.json()["name_en"]

        # 3. Vendor onboarding -> Store approval -> Optional GST & Bank/UPI Admin sync
        v_headers = await issue_and_verify_test_token(client, v_phone, "vendor", "Ganesh Prasad")
        await verify_test_partner_aadhaar(client, v_headers, name="Ganesh Prasad")
        onboard = await client.post(
            "/api/v1/stores/onboard",
            headers=v_headers,
            json={
                "shop_name": "Ganesh Kirana Store",
                "owner_name": "Ganesh Prasad",
                "category": "Grocery",
                "latitude": 26.221,
                "longitude": 85.351,
                "village": "Minapur",
                "block": "Minapur",
                "district": "Muzaffarpur",
                "payout_method": "upi",
                "upi_id": f"ganesh{ts % 10000}@okicici",
            },
        )
        assert onboard.status_code == 200
        store_data = onboard.json()
        store_id = store_data["id"]
        # Optional GST omitted -> must NOT show false PENDING status
        assert store_data["gst_number"] is None
        assert store_data["gst_verification_status"] is None

        # Admin approves store + explicitly verifies payout
        assert (await client.post(f"/api/v1/admin/kyc/vendor/{store_id}/approve", headers=adm_headers)).status_code == 200
        ver_res = await client.post(
            f"/api/v1/admin/kyc/vendor/{store_id}/verify-details",
            headers=adm_headers,
            json={"verify_payout": True, "beneficiary_name": "Ganesh Prasad"},
        )
        assert ver_res.status_code == 200
        assert ver_res.json()["is_payout_verified"] is True

        # Vendor adds optional GST & operating hours via PATCH /stores/me/profile -> triggers GST PENDING_VERIFICATION
        prof_res = await client.patch(
            "/api/v1/stores/me/profile",
            headers=v_headers,
            json={
                "gst_number": "10ABCDE1234F1Z5",
                "open_time": "06:30",
                "close_time": "21:30",
                "weekly_holidays": ["Sunday"],
                "temporary_closed": False,
            },
        )
        assert prof_res.status_code == 200
        prof_json = prof_res.json()
        assert prof_json["gst_number"] == "10ABCDE1234F1Z5"
        assert prof_json["gst_verification_status"] == "PENDING_VERIFICATION"
        assert prof_json["open_time"] == "06:30"
        assert prof_json["weekly_holidays"] == ["Sunday"]
        assert prof_json["is_payout_verified"] is True

        # Admin verifies GST -> syncs green VERIFIED back to Vendor
        gst_ver = await client.post(
            f"/api/v1/admin/kyc/vendor/{store_id}/verify-details",
            headers=adm_headers,
            json={"verify_gst": True},
        )
        assert gst_ver.status_code == 200
        assert gst_ver.json()["gst_verification_status"] == "VERIFIED"

        # If vendor later changes GST number, re-verification triggers
        prof_reedit = await client.patch(
            "/api/v1/stores/me/profile",
            headers=v_headers,
            json={"gst_number": "10ZZZZZ9999Z1Z5"},
        )
        assert prof_reedit.status_code == 200
        assert prof_reedit.json()["gst_verification_status"] == "PENDING_VERIFICATION"

        # 4. Barcode lookup + Crop & Rotate image upload + Pricing Rules + Duplicate Check + Edit + Delete
        bc_res = await client.get("/api/v1/catalog/barcode/8901277002014", headers=v_headers)
        assert bc_res.status_code == 200
        assert bc_res.json()["found"] is True
        assert bc_res.json()["catalog_item"]["id"] == "cat_chilli_powder"

        # Upload rotated + cropped image
        b64_img = base64.b64encode(_make_rect_jpeg_bytes(200, 100)).decode("ascii")
        up_res = await client.post(
            "/api/v1/vendor/products/upload-image",
            headers=v_headers,
            json={
                "filename": "rotated_chilli.jpg",
                "content_base64": b64_img,
                "rotate_degrees": 90,
                "crop_x": 0.1,
                "crop_y": 0.1,
                "crop_w": 0.8,
                "crop_h": 0.8,
            },
        )
        assert up_res.status_code == 200
        assert up_res.json()["thumbnail_url"].endswith("_thumb.jpg")

        # Add fixed ₹5 MRP biscuit pack -> ₹0 markup (price stays ₹5)
        p_five = await client.post(
            "/api/v1/vendor/products",
            headers=v_headers,
            json={
                "global_product_id": "cat_biscuits",
                "category": "Snacks",
                "unit": "1 pack",
                "vendor_price": 5.0,
                "mrp": 5.0,
                "stock_quantity": 20,
                "in_stock": True,
            },
        )
        assert p_five.status_code == 200
        assert p_five.json()["vendor_price"] == 5.0
        assert "customer_price" not in p_five.json() and "item_margin" not in p_five.json()
        assert "display_price" not in p_five.json() and "platform_markup" not in p_five.json()
        p5_cust = next(x for x in (await client.get(f"/api/v1/stores/{store_id}/products")).json() if x["id"] == p_five.json()["id"])
        assert p5_cust["display_price"] == 5.0
        assert p5_cust["platform_markup"] is None
        async with AsyncSessionLocal() as db:
            p5_row = (await db.execute(select(StoreProduct).where(StoreProduct.id == p_five.json()["id"]))).scalar_one()
            assert p5_row.platform_markup == 0.0

        # Duplicate exact same product + same unit must fail cleanly (409)
        dup_res = await client.post(
            "/api/v1/vendor/products",
            headers=v_headers,
            json={
                "global_product_id": "cat_biscuits",
                "category": "Snacks",
                "unit": "1 pack",
                "vendor_price": 5.0,
                "mrp": 5.0,
                "stock_quantity": 10,
            },
        )
        assert dup_res.status_code == 409

        # Different pack size (₹10) succeeds with ₹0 markup!
        p_ten = await client.post(
            "/api/v1/vendor/products",
            headers=v_headers,
            json={
                "global_product_id": "cat_biscuits",
                "category": "Snacks",
                "unit": "₹10 Pack",
                "vendor_price": 10.0,
                "mrp": 10.0,
                "stock_quantity": 15,
            },
        )
        assert p_ten.status_code == 200
        assert p_ten.json()["vendor_price"] == 10.0
        assert "customer_price" not in p_ten.json() and "display_price" not in p_ten.json()
        p10_cust = next(x for x in (await client.get(f"/api/v1/stores/{store_id}/products")).json() if x["id"] == p_ten.json()["id"])
        assert p10_cust["display_price"] == 10.0
        assert p10_cust["platform_markup"] is None
        async with AsyncSessionLocal() as db:
            p10_row = (await db.execute(select(StoreProduct).where(StoreProduct.id == p_ten.json()["id"]))).scalar_one()
            assert p10_row.platform_markup == 0.0

        # Loose item (no MRP) -> +₹5 fixed markup + auto-translated Hindi name
        p_loose = await client.post(
            "/api/v1/vendor/products",
            headers=v_headers,
            json={
                "custom_name_en": "Fresh Desi Ghee Loose",
                "category": "Food",
                "unit": "250 g",
                "vendor_price": 150.0,
                "stock_quantity": 10,
                "image_url": up_res.json()["image_url"],
            },
        )
        assert p_loose.status_code == 200
        loose_json = p_loose.json()
        assert "customer_price" not in loose_json and "item_margin" not in loose_json
        assert "घी" in loose_json["name_hi"]
        pl_cust = next(x for x in (await client.get(f"/api/v1/stores/{store_id}/products")).json() if x["id"] == loose_json["id"])
        assert pl_cust["display_price"] == 155.0
        assert pl_cust["platform_markup"] is None
        async with AsyncSessionLocal() as db:
            pl_row = (await db.execute(select(StoreProduct).where(StoreProduct.id == loose_json["id"]))).scalar_one()
            assert pl_row.platform_markup == 5.0

        # Edit loose item via PATCH -> clear_mrp keeps ₹5 markup on new price 160 -> 165
        edit_res = await client.patch(
            f"/api/v1/vendor/products/{loose_json['id']}",
            headers=v_headers,
            json={"vendor_price": 160.0, "stock_quantity": 14, "clear_mrp": True},
        )
        assert edit_res.status_code == 200
        assert "customer_price" not in edit_res.json() and "display_price" not in edit_res.json()
        assert edit_res.json()["stock_quantity"] == 14
        pl2_cust = next(x for x in (await client.get(f"/api/v1/stores/{store_id}/products")).json() if x["id"] == loose_json["id"])
        assert pl2_cust["display_price"] == 165.0

        # Delete unreferenced product works cleanly
        del_res = await client.delete(f"/api/v1/vendor/products/{loose_json['id']}", headers=v_headers)
        assert del_res.status_code == 200
        assert del_res.json()["deleted"] is True

        # 5. Vendor order + Ticket referencing store order + Admin role label + Refund finance sync
        c_headers = await issue_and_verify_test_token(client, c_phone, "customer", "Sita Devi")
        r_headers = await issue_and_verify_test_token(client, r_phone, "runner", "Mahesh Rider")
        await verify_test_partner_aadhaar(client, r_headers, name="Mahesh Rider")
        r_onb = await client.post(
            "/api/v1/runners/onboard",
            headers=r_headers,
            json={
                "full_name": "Mahesh Rider",
                "vehicle_type": "Motorcycle",
                "latitude": 26.222,
                "longitude": 85.352,
                "upi_id": f"mahesh{ts % 10000}@okaxis",
            },
        )
        assert r_onb.status_code == 200
        assert (await client.post(f"/api/v1/admin/kyc/runner/{r_onb.json()['id']}/approve", headers=adm_headers)).status_code == 200

        addr_res = await client.post(
            "/api/v1/addresses",
            headers=c_headers,
            json={
                "recipient_name": "Sita Devi",
                "phone": c_phone,
                "village": "Minapur",
                "latitude": 26.222,
                "longitude": 85.352,
                "is_default": True,
            },
        )
        assert addr_res.status_code == 201
        ord_res = await client.post(
            "/api/v1/orders",
            headers=c_headers,
            json={
                "store_id": store_id,
                "delivery_address_id": addr_res.json()["id"],
                "payment_method": "COD",
                "items": [{"product_id": p_ten.json()["id"], "quantity": 10}],  # 10 * ₹10 = ₹100
            },
        )
        assert ord_res.status_code == 201
        oid = ord_res.json()["id"]
        otp = ord_res.json()["delivery_otp"]

        # Vendor raises support ticket linking store order_id -> works & Admin sees user_role="vendor"
        v_tk = await client.post(
            "/api/v1/support/tickets",
            headers=v_headers,
            json={
                "order_id": oid,
                "category": "PAYMENT_SETTLEMENT",
                "subject": "Settlement question",
                "message": "Please confirm payout cycle for this order",
            },
        )
        assert v_tk.status_code == 201
        adm_tks = (await client.get("/api/v1/admin/tickets", headers=adm_headers)).json()
        matched_tk = next(t for t in adm_tks if t["id"] == v_tk.json()["id"])
        assert matched_tk["user_role"] == "vendor"

        # Complete delivery -> test partial refund reconciliation across Vendor Finance, Admin Ledger & Manual Payout
        assert (await client.post(f"/api/v1/vendor/orders/{oid}/action", headers=v_headers, json={"action": "ACCEPT"})).status_code == 200
        assert (await client.post(f"/api/v1/vendor/orders/{oid}/action", headers=v_headers, json={"action": "PACK"})).status_code == 200
        assert (await client.post(f"/api/v1/runner/jobs/{oid}/action", headers=r_headers, json={"action": "ACCEPT"})).status_code == 200
        assert (await client.post(f"/api/v1/runner/jobs/{oid}/action", headers=r_headers, json={"action": "PICKUP"})).status_code == 200
        assert (await client.post(f"/api/v1/runner/jobs/{oid}/action", headers=r_headers, json={"action": "OUT_FOR_DELIVERY"})).status_code == 200
        assert (await client.post(f"/api/v1/runner/jobs/{oid}/action", headers=r_headers, json={"action": "DELIVER", "delivery_otp": otp, "cash_collected": True})).status_code == 200

        # Apply ₹20 partial refund by Super Admin (direct customer self-refund returns 403) -> ₹100.00 - ₹20.00 = ₹80.00
        cust_ref_block = await client.post(
            "/api/v1/payments/refund",
            headers=c_headers,
            json={"order_id": oid, "refund_amount": 20.0, "reason": "Damaged 2 packs"},
        )
        assert cust_ref_block.status_code == 403
        ref_res = await client.post(
            "/api/v1/payments/refund",
            headers=adm_headers,
            json={"order_id": oid, "refund_amount": 20.0, "reason": "Damaged 2 packs"},
        )
        assert ref_res.status_code == 200

        v_fin = (await client.get("/api/v1/vendor/finances", headers=v_headers)).json()
        adm_sett = (await client.get("/api/v1/admin/settlements", headers=adm_headers)).json()
        adm_v = next(v for v in adm_sett["vendor_settlements"] if v["store_id"] == store_id)
        assert v_fin["refund_adjustments"] == 20.0
        assert v_fin["net_vendor_earning"] == 80.0
        assert adm_v["total_eligible_earnings"] == 80.0
        assert v_fin["unpaid_balance"] == adm_v["unpaid_balance"] == 80.0
        assert v_fin["maturing_amount"] == 80.0
        assert v_fin["available_for_payout"] == 0.0

        # Premature payout (<48h post-delivery) must fail
        early = await client.post(
            "/api/v1/admin/settlements/record-payout",
            headers=adm_headers,
            json={
                "partner_type": "vendor",
                "partner_id": store_id,
                "amount": 80.0,
                "payment_method": "UPI",
                "transaction_reference": f"EARLY_{ts}",
            },
        )
        assert early.status_code == 400
        assert "48h" in early.json()["detail"]

        # Age delivered order past 48h window -> ₹80.00 unlocks
        async with AsyncSessionLocal() as db:
            await db.execute(
                update(Order)
                .where(Order.id == oid)
                .values(delivered_at=datetime.now(timezone.utc) - timedelta(hours=49))
            )
            await db.commit()

        v_fin_ready = (await client.get("/api/v1/vendor/finances", headers=v_headers)).json()
        assert v_fin_ready["available_for_payout"] == 80.0

        # Attempting ₹80.01 overpayment must fail cleanly!
        over = await client.post(
            "/api/v1/admin/settlements/record-payout",
            headers=adm_headers,
            json={
                "partner_type": "vendor",
                "partner_id": store_id,
                "amount": 80.01,
                "payment_method": "UPI",
                "transaction_reference": f"OVER_{ts}",
            },
        )
        assert over.status_code == 400
