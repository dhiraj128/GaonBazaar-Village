import json
import secrets
from decimal import Decimal

import pytest
from httpx import ASGITransport, AsyncClient
from sqlalchemy import select

from app.db.session import AsyncSessionLocal
from app.main import app
from app.models.base import GlobalCatalogItem, OrderItem, Store
from app.services.pricing_service import (
    DEFAULT_CATEGORY_MARKUP_RULES,
    PricingValidationError,
    calculate_item_pricing,
    evaluate_approval_status,
    reset_category_markup_rules_cache,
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
    "admin_review_notes",
}


def _unique_phone() -> str:
    return f"9{secrets.randbelow(900000000) + 100000000}"


def _assert_vendor_payload_private(data: dict) -> None:
    leaked = FORBIDDEN_VENDOR_KEYS.intersection(data.keys())
    assert not leaked, f"Vendor API leaked private fields: {leaked}"
    for v in data.get("variants") or []:
        if isinstance(v, dict):
            v_leaked = FORBIDDEN_VENDOR_KEYS.intersection(v.keys())
            assert not v_leaked, f"Vendor API variant leaked private fields: {v_leaked}"


def test_exact_slab_mrp_gap_and_override_rules():
    reset_category_markup_rules_cache()

    # Packaged FMCG (mrp_mode=required, allow_below_mrp_markup=True, min_mrp_gap=20, +2)
    fmcg = DEFAULT_CATEGORY_MARKUP_RULES["snacks"]
    assert calculate_item_pricing(Decimal("5"), Decimal("5"), fmcg) == (Decimal("0.00"), Decimal("0.00"), Decimal("5.00"))
    assert calculate_item_pricing(Decimal("300"), Decimal("300"), fmcg) == (Decimal("0.00"), Decimal("0.00"), Decimal("300.00"))
    assert calculate_item_pricing(Decimal("298"), Decimal("300"), fmcg) == (Decimal("0.00"), Decimal("0.00"), Decimal("298.00"))
    assert calculate_item_pricing(Decimal("280"), Decimal("300"), fmcg) == (Decimal("0.00"), Decimal("0.00"), Decimal("280.00"))
    assert calculate_item_pricing(Decimal("279"), Decimal("300"), fmcg) == (Decimal("2.00"), Decimal("2.00"), Decimal("281.00"))
    assert calculate_item_pricing(Decimal("250"), Decimal("300"), fmcg) == (Decimal("2.00"), Decimal("2.00"), Decimal("252.00"))
    # Admin override capped to MRP gap
    assert calculate_item_pricing(Decimal("290"), Decimal("300"), fmcg, admin_markup_override=Decimal("25")) == (
        Decimal("0.00"), Decimal("10.00"), Decimal("300.00")
    )
    assert calculate_item_pricing(Decimal("250"), Decimal("300"), fmcg, admin_markup_override=Decimal("15")) == (
        Decimal("2.00"), Decimal("15.00"), Decimal("265.00")
    )
    with pytest.raises(PricingValidationError, match="exceed printed MRP"):
        calculate_item_pricing(Decimal("310"), Decimal("300"), fmcg)
    with pytest.raises(PricingValidationError, match="MRP is required"):
        calculate_item_pricing(Decimal("50"), None, fmcg)

    # Medicines
    meds = DEFAULT_CATEGORY_MARKUP_RULES["medicines"]
    assert calculate_item_pricing(Decimal("160"), Decimal("200"), meds) == (Decimal("0.00"), Decimal("0.00"), Decimal("160.00"))

    # Vegetables (+3 fixed)
    veg = DEFAULT_CATEGORY_MARKUP_RULES["vegetables"]
    assert calculate_item_pricing(Decimal("10"), None, veg) == (Decimal("3.00"), Decimal("3.00"), Decimal("13.00"))
    assert calculate_item_pricing(Decimal("30"), None, veg) == (Decimal("3.00"), Decimal("3.00"), Decimal("33.00"))
    assert calculate_item_pricing(Decimal("80"), None, veg) == (Decimal("3.00"), Decimal("3.00"), Decimal("83.00"))

    # Fruits (<50 -> 2, 50+ -> 3)
    fruits = DEFAULT_CATEGORY_MARKUP_RULES["fruits"]
    assert calculate_item_pricing(Decimal("49.99"), None, fruits) == (Decimal("2.00"), Decimal("2.00"), Decimal("51.99"))
    assert calculate_item_pricing(Decimal("50"), None, fruits) == (Decimal("3.00"), Decimal("3.00"), Decimal("53.00"))

    # Loose Kirana (<15 -> 0, 15..49.99 -> 2, 50+ -> 3)
    loose = DEFAULT_CATEGORY_MARKUP_RULES["loosekirana"]
    assert calculate_item_pricing(Decimal("14.99"), None, loose) == (Decimal("0.00"), Decimal("0.00"), Decimal("14.99"))
    assert calculate_item_pricing(Decimal("15"), None, loose) == (Decimal("2.00"), Decimal("2.00"), Decimal("17.00"))
    assert calculate_item_pricing(Decimal("49.99"), None, loose) == (Decimal("2.00"), Decimal("2.00"), Decimal("51.99"))
    assert calculate_item_pricing(Decimal("50"), None, loose) == (Decimal("3.00"), Decimal("3.00"), Decimal("53.00"))

    # Food / Sweets / Eggs (<150 -> 3, 150+ -> 5)
    food = DEFAULT_CATEGORY_MARKUP_RULES["food"]
    assert calculate_item_pricing(Decimal("149.99"), None, food) == (Decimal("3.00"), Decimal("3.00"), Decimal("152.99"))
    assert calculate_item_pricing(Decimal("150"), None, food) == (Decimal("5.00"), Decimal("5.00"), Decimal("155.00"))

    # Pooja (optional MRP, <50 -> 2, 50..149.99 -> 3, 150+ -> 5, flagged >= 200)
    pooja = DEFAULT_CATEGORY_MARKUP_RULES["pooja"]
    assert calculate_item_pricing(Decimal("40"), None, pooja) == (Decimal("2.00"), Decimal("2.00"), Decimal("42.00"))
    assert calculate_item_pricing(Decimal("100"), None, pooja) == (Decimal("3.00"), Decimal("3.00"), Decimal("103.00"))
    assert calculate_item_pricing(Decimal("160"), None, pooja) == (Decimal("5.00"), Decimal("5.00"), Decimal("165.00"))

    # Beauty & Personal Care (required MRP, +2 below MRP > 20, flagged >= 200)
    beauty = DEFAULT_CATEGORY_MARKUP_RULES["beauty"]
    assert calculate_item_pricing(Decimal("150"), Decimal("160"), beauty) == (Decimal("0.00"), Decimal("0.00"), Decimal("150.00"))
    assert calculate_item_pricing(Decimal("150"), Decimal("190"), beauty) == (Decimal("2.00"), Decimal("2.00"), Decimal("152.00"))

    # Clothes (optional)
    clothes = DEFAULT_CATEGORY_MARKUP_RULES["fashion"]
    assert calculate_item_pricing(Decimal("120"), None, clothes) == (Decimal("10.00"), Decimal("10.00"), Decimal("130.00"))
    assert calculate_item_pricing(Decimal("350"), None, clothes) == (Decimal("20.00"), Decimal("20.00"), Decimal("370.00"))
    assert calculate_item_pricing(Decimal("650"), None, clothes) == (Decimal("30.00"), Decimal("30.00"), Decimal("680.00"))
    assert calculate_item_pricing(Decimal("699"), Decimal("999"), clothes) == (Decimal("30.00"), Decimal("30.00"), Decimal("729.00"))
    assert calculate_item_pricing(Decimal("990"), Decimal("999"), clothes) == (Decimal("0.00"), Decimal("0.00"), Decimal("990.00"))

    # Mobiles & Electronics (optional)
    mobiles = DEFAULT_CATEGORY_MARKUP_RULES["mobiles"]
    assert calculate_item_pricing(Decimal("14999"), Decimal("17999"), mobiles) == (Decimal("30.00"), Decimal("30.00"), Decimal("15029.00"))
    assert calculate_item_pricing(Decimal("480"), Decimal("499"), mobiles) == (Decimal("0.00"), Decimal("0.00"), Decimal("480.00"))
    assert calculate_item_pricing(Decimal("700"), Decimal("800"), mobiles) == (Decimal("20.00"), Decimal("20.00"), Decimal("720.00"))
    assert calculate_item_pricing(Decimal("250"), None, mobiles) == (Decimal("20.00"), Decimal("20.00"), Decimal("270.00"))

    # Unbranded Mobile Accessories (hidden)
    acc = DEFAULT_CATEGORY_MARKUP_RULES["mobileaccessories"]
    assert calculate_item_pricing(Decimal("80"), None, acc) == (Decimal("10.00"), Decimal("10.00"), Decimal("90.00"))
    assert calculate_item_pricing(Decimal("250"), None, acc) == (Decimal("20.00"), Decimal("20.00"), Decimal("270.00"))

    # Footwear & Hardware
    fw = DEFAULT_CATEGORY_MARKUP_RULES["footwear"]
    assert calculate_item_pricing(Decimal("250"), None, fw) == (Decimal("15.00"), Decimal("15.00"), Decimal("265.00"))
    assert calculate_item_pricing(Decimal("300"), None, fw) == (Decimal("20.00"), Decimal("20.00"), Decimal("320.00"))
    hw = DEFAULT_CATEGORY_MARKUP_RULES["electrical"]
    assert calculate_item_pricing(Decimal("80"), None, hw) == (Decimal("3.00"), Decimal("3.00"), Decimal("83.00"))
    assert calculate_item_pricing(Decimal("200"), None, hw) == (Decimal("10.00"), Decimal("10.00"), Decimal("210.00"))
    assert calculate_item_pricing(Decimal("500"), None, hw) == (Decimal("20.00"), Decimal("20.00"), Decimal("520.00"))


def test_evaluate_approval_status_unit():
    class _V:
        require_full_product_review = False

    v = _V()
    assert evaluate_approval_status(v, DEFAULT_CATEGORY_MARKUP_RULES["snacks"], 100, 100, 100) == ("approved", None)
    assert evaluate_approval_status(v, DEFAULT_CATEGORY_MARKUP_RULES["vegetables"], 30, None, None) == ("approved", None)
    assert evaluate_approval_status(v, DEFAULT_CATEGORY_MARKUP_RULES["snacks"], 250, 300, 300) == ("pending_review", "MRP_GAP_OVER_20")
    assert evaluate_approval_status(v, DEFAULT_CATEGORY_MARKUP_RULES["snacks"], 110, 120, 100) == ("pending_review", "MRP_ABOVE_CATALOG")
    assert evaluate_approval_status(v, DEFAULT_CATEGORY_MARKUP_RULES["fashion"], 120, None, None) == ("pending_review", "CATEGORY_ALWAYS_REVIEW")
    assert evaluate_approval_status(v, DEFAULT_CATEGORY_MARKUP_RULES["mobiles"], 9000, 10000, None) == ("pending_review", "CATEGORY_ALWAYS_REVIEW")
    assert evaluate_approval_status(v, DEFAULT_CATEGORY_MARKUP_RULES["beauty"], 200, 200, 200) == ("pending_review", "PRICE_OVER_THRESHOLD")
    assert evaluate_approval_status(v, DEFAULT_CATEGORY_MARKUP_RULES["pooja"], 200, None, None) == ("pending_review", "PRICE_OVER_THRESHOLD")
    assert evaluate_approval_status(v, DEFAULT_CATEGORY_MARKUP_RULES["pooja"], 50, None, None) == ("approved", None)
    assert evaluate_approval_status(v, DEFAULT_CATEGORY_MARKUP_RULES["fashion"], 120, None, None, is_stock_only_edit=True) == ("approved", None)

    v.require_full_product_review = True
    assert evaluate_approval_status(v, DEFAULT_CATEGORY_MARKUP_RULES["vegetables"], 30, None, None) == ("pending_review", "VENDOR_REVIEW_LOCK")


@pytest.mark.asyncio
async def test_hybrid_approval_vendor_privacy_admin_override_and_order_snapshot():
    reset_category_markup_rules_cache()
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as client:
        v_headers = await issue_and_verify_test_token(client, _unique_phone(), role="vendor")
        c_headers = await issue_and_verify_test_token(client, _unique_phone(), role="customer")
        adm_headers = await issue_and_verify_test_token(client, "9800000099", role="admin")

        await verify_test_partner_aadhaar(client, v_headers, name="Tester")
        st_res = await client.post(
            "/api/v1/stores/onboard",
            headers=v_headers,
            json={
                "shop_name": "Hybrid Queue Mart",
                "owner_name": "Tester",
                "category": "Snacks",
                "latitude": 26.2245,
                "longitude": 85.3512,
                "village": "Minapur",
                "block": "Minapur",
                "district": "Muzaffarpur",
                "state": "Bihar",
                "pin_code": "843128",
                "payout_method": "upi",
                "upi_id": "hybridtest@okicici",
            },
        )
        assert st_res.status_code == 200, st_res.text
        store_id = st_res.json()["id"]
        async with AsyncSessionLocal() as db:
            st_obj = (await db.execute(select(Store).where(Store.id == store_id))).scalars().first()
            st_obj.is_approved = True
            st_obj.is_online = True
            # Ensure a reference catalog item exists for MRP_ABOVE_CATALOG test
            ref_id = "cat_test_mrp_ref"
            if not (await db.execute(select(GlobalCatalogItem).where(GlobalCatalogItem.id == ref_id))).scalars().first():
                db.add(GlobalCatalogItem(
                    id=ref_id,
                    name_en="Test Ref Biscuit",
                    name_hi="टेस्ट बिस्किट",
                    category="Snacks",
                    default_unit="100 g",
                    suggested_mrp=50.0,
                    image_url="/static/cat_biscuits.jpg",
                    is_active=True,
                ))
            await db.commit()

        # 1. Fixed FMCG at MRP -> auto-approved & Vendor API stays strictly private
        fmcg_ok = await client.post(
            "/api/v1/vendor/products",
            headers=v_headers,
            json={
                "product_name": "Exact MRP Biscuit",
                "category": "Snacks",
                "unit": "100 g",
                "vendor_price": 40,
                "mrp": 40,
                "stock_quantity": 10,
                "image_url": "/static/cat_biscuits.jpg",
            },
        )
        assert fmcg_ok.status_code == 200, fmcg_ok.text
        _assert_vendor_payload_private(fmcg_ok.json())
        assert fmcg_ok.json()["approval_status"] == "approved"
        assert fmcg_ok.json()["price"] == 40.0

        # 2. Vegetable -> auto-approved immediately with +3 on Customer API, vendor sees vendor_price only
        veg_ok = await client.post(
            "/api/v1/vendor/products",
            headers=v_headers,
            json={
                "product_name": "Fresh Aloo Test",
                "category": "Vegetables",
                "unit": "1 kg",
                "vendor_price": 30,
                "stock_quantity": 20,
                "image_url": "/static/cat_potato.jpg",
            },
        )
        assert veg_ok.status_code == 200, veg_ok.text
        _assert_vendor_payload_private(veg_ok.json())
        assert veg_ok.json()["approval_status"] == "approved"
        cust_list = (await client.get(f"/api/v1/stores/{store_id}/products", headers=c_headers)).json()
        veg_cust = next(x for x in cust_list if x["id"] == veg_ok.json()["id"])
        assert veg_cust["display_price"] == 33.0

        # Vendor calling GET /stores/{store_id}/products also gets strictly stripped payload
        v_store_list = (await client.get(f"/api/v1/stores/{store_id}/products", headers=v_headers)).json()
        for row in v_store_list:
            _assert_vendor_payload_private(row)

        # 3. FMCG with gap > 20 -> pending_review (MRP_GAP_OVER_20), hidden from Customer API & checkout
        bad_gap = await client.post(
            "/api/v1/vendor/products",
            headers=v_headers,
            json={
                "product_name": "Family Biscuit Tin",
                "category": "Snacks",
                "unit": "500 g",
                "vendor_price": 250,
                "mrp": 300,
                "stock_quantity": 20,
                "image_url": "/static/cat_biscuits.jpg",
            },
        )
        assert bad_gap.status_code == 200, bad_gap.text
        _assert_vendor_payload_private(bad_gap.json())
        pid_gap = bad_gap.json()["id"]
        assert bad_gap.json()["approval_status"] == "pending_review"

        cust_ids = {x["id"] for x in (await client.get(f"/api/v1/stores/{store_id}/products", headers=c_headers)).json()}
        assert pid_gap not in cust_ids

        # 4. Entered MRP > global_catalog MRP -> pending_review (MRP_ABOVE_CATALOG)
        above_cat = await client.post(
            "/api/v1/vendor/products",
            headers=v_headers,
            json={
                "global_product_id": "cat_test_mrp_ref",
                "category": "Snacks",
                "unit": "100 g",
                "vendor_price": 55,
                "mrp": 60,
                "stock_quantity": 5,
            },
        )
        assert above_cat.status_code == 200, above_cat.text
        assert above_cat.json()["approval_status"] == "pending_review"

        # 5. Clothes -> always pending_review
        cloth = await client.post(
            "/api/v1/vendor/products",
            headers=v_headers,
            json={
                "product_name": "Cotton Gamcha Test",
                "category": "Fashion",
                "unit": "1 pc",
                "vendor_price": 120,
                "stock_quantity": 5,
            },
        )
        assert cloth.status_code == 200, cloth.text
        assert cloth.json()["approval_status"] == "pending_review"

        # 6. Admin queue shows internal review_reason tags accurately
        adm_q = (await client.get("/api/v1/admin/vendor-products/pending?status_filter=pending_review", headers=adm_headers)).json()
        by_id = {r["id"]: r for r in adm_q}
        assert by_id[pid_gap]["review_reason"] == "MRP_GAP_OVER_20"
        assert by_id[above_cat.json()["id"]]["review_reason"] == "MRP_ABOVE_CATALOG"
        assert by_id[cloth.json()["id"]]["review_reason"] == "CATEGORY_ALWAYS_REVIEW"

        # 7. Customer cannot place order for pending_review item
        addr_res = await client.post(
            "/api/v1/addresses",
            headers=c_headers,
            json={
                "label": "Home",
                "recipient_name": "Pricing Customer",
                "phone": "9800000088",
                "full_address": "Minapur Bazar",
                "village": "Minapur",
                "block": "Minapur",
                "district": "Muzaffarpur",
                "state": "Bihar",
                "pin_code": "843128",
                "latitude": 26.225,
                "longitude": 85.352,
            },
        )
        assert addr_res.status_code in (200, 201), addr_res.text
        addr_id = addr_res.json()["id"]

        blocked_ord = await client.post(
            "/api/v1/orders",
            headers=c_headers,
            json={
                "store_id": store_id,
                "delivery_address_id": addr_id,
                "payment_method": "COD",
                "items": [{"product_id": pid_gap, "quantity": 1}],
            },
        )
        assert blocked_ord.status_code == 400

        # 8. Admin reject requires short reason; vendor sees rejection_reason only when rejected
        bad_rej = await client.post(
            f"/api/v1/admin/vendor-products/{cloth.json()['id']}/review",
            headers=adm_headers,
            json={"status": "rejected"},
        )
        assert bad_rej.status_code == 400
        ok_rej = await client.post(
            f"/api/v1/admin/vendor-products/{cloth.json()['id']}/review",
            headers=adm_headers,
            json={"status": "rejected", "rejection_reason": "Please upload a clearer photo."},
        )
        assert ok_rej.status_code == 200
        v_list = (await client.get("/api/v1/vendor/products", headers=v_headers)).json()
        v_cloth = next(x for x in v_list if x["id"] == cloth.json()["id"])
        _assert_vendor_payload_private(v_cloth)
        assert v_cloth["approval_status"] == "rejected"
        assert v_cloth["rejection_reason"] == "Please upload a clearer photo."

        # 9. Admin override > MRP rejected with 400; valid override (+15 -> 265) approved & published
        bad_ov = await client.post(
            f"/api/v1/admin/vendor-products/{pid_gap}/review",
            headers=adm_headers,
            json={"status": "approved", "admin_markup_override": 60},
        )
        assert bad_ov.status_code == 400
        ok_ov = await client.post(
            f"/api/v1/admin/vendor-products/{pid_gap}/review",
            headers=adm_headers,
            json={"status": "approved", "admin_markup_override": 15},
        )
        assert ok_ov.status_code == 200, ok_ov.text
        assert ok_ov.json()["platform_markup"] == 2.0
        assert ok_ov.json()["admin_markup_override"] == 15.0
        assert ok_ov.json()["effective_markup"] == 15.0
        assert ok_ov.json()["display_price"] == 265.0

        # 10. Stock-only edit keeps item approved immediately & response stays strictly private
        stk_upd = await client.patch(
            f"/api/v1/stores/products/{pid_gap}/stock",
            headers=v_headers,
            json={"stock_quantity": 25},
        )
        assert stk_upd.status_code == 200, stk_upd.text
        _assert_vendor_payload_private(stk_upd.json())
        assert stk_upd.json()["approval_status"] == "approved"
        assert stk_upd.json()["price"] == 250.0

        # 11. Place order & verify immutable snapshot even after Admin edits Snacks rule
        ord_res = await client.post(
            "/api/v1/orders",
            headers=c_headers,
            json={
                "store_id": store_id,
                "delivery_address_id": addr_id,
                "payment_method": "COD",
                "items": [{"product_id": pid_gap, "quantity": 2}],
            },
        )
        assert ord_res.status_code in (200, 201), ord_res.text
        ord_id = ord_res.json()["id"]

        try:
            await client.put(
                "/api/v1/admin/pricing/markup-rules/snacks",
                headers=adm_headers,
                json={
                    "mrp_mode": "required",
                    "allow_below_mrp_markup": True,
                    "min_mrp_gap": 10.0,
                    "slabs_json": json.dumps([{"min_price": 0, "max_price": None, "markup_rupees": 10}]),
                    "review_mode": "flagged",
                    "review_price_threshold": None,
                    "is_active": True,
                },
            )
            async with AsyncSessionLocal() as db:
                oi = (await db.execute(select(OrderItem).where(OrderItem.order_id == ord_id))).scalars().first()
                assert oi.vendor_price == 250.0
                assert oi.platform_markup == 2.0
                assert oi.admin_markup_override == 15.0
                assert oi.effective_markup == 15.0
                assert oi.display_price == 265.0
        finally:
            orig = DEFAULT_CATEGORY_MARKUP_RULES["snacks"]
            await client.put(
                "/api/v1/admin/pricing/markup-rules/snacks",
                headers=adm_headers,
                json={
                    "mrp_mode": orig["mrp_mode"],
                    "allow_below_mrp_markup": orig["allow_below_mrp_markup"],
                    "min_mrp_gap": orig["min_mrp_gap"],
                    "slabs_json": orig["slabs_json"],
                    "review_mode": orig["review_mode"],
                    "review_price_threshold": orig["review_price_threshold"],
                    "is_active": True,
                },
            )
            reset_category_markup_rules_cache()

        # 12. Admin review lock sends even Vegetables into pending_review
        lock_res = await client.patch(
            f"/api/v1/admin/stores/{store_id}/review-lock",
            headers=adm_headers,
            json={"require_full_product_review": True},
        )
        assert lock_res.status_code == 200
        locked_veg = await client.post(
            "/api/v1/vendor/products",
            headers=v_headers,
            json={
                "product_name": "Locked Palak",
                "category": "Vegetables",
                "unit": "500 g",
                "vendor_price": 20,
                "stock_quantity": 5,
            },
        )
        assert locked_veg.status_code == 200
        assert locked_veg.json()["approval_status"] == "pending_review"
