import json
import secrets
from decimal import Decimal

import pytest
from httpx import ASGITransport, AsyncClient
from sqlalchemy import select

from app.db.session import AsyncSessionLocal
from app.main import app
from app.models.base import CategoryMarkupRule, Order, OrderItem, Store, StoreProduct
from app.services.pricing_service import (
    DEFAULT_CATEGORY_MARKUP_RULES,
    PricingValidationError,
    calculate_item_pricing,
    compute_item_pricing,
    get_category_markup_rule,
    reset_category_markup_rules_cache,
)
from tests.conftest import issue_and_verify_test_token, verify_test_partner_aadhaar


def _unique_phone() -> str:
    return f"9{secrets.randbelow(900000000) + 100000000}"


def test_exact_slab_and_mrp_gap_rules():
    reset_category_markup_rules_cache()

    # Packaged FMCG (mrp_mode=required, allow_below_mrp_markup=True, min_mrp_gap=20, +2)
    fmcg = DEFAULT_CATEGORY_MARKUP_RULES["snacks"]
    assert calculate_item_pricing(Decimal("5"), Decimal("5"), fmcg) == (Decimal("0.00"), Decimal("5.00"))
    assert calculate_item_pricing(Decimal("300"), Decimal("300"), fmcg) == (Decimal("0.00"), Decimal("300.00"))
    assert calculate_item_pricing(Decimal("298"), Decimal("300"), fmcg) == (Decimal("0.00"), Decimal("298.00"))
    assert calculate_item_pricing(Decimal("280"), Decimal("300"), fmcg) == (Decimal("0.00"), Decimal("280.00"))  # exact gap 20
    assert calculate_item_pricing(Decimal("279"), Decimal("300"), fmcg) == (Decimal("2.00"), Decimal("281.00"))  # gap 21
    assert calculate_item_pricing(Decimal("250"), Decimal("300"), fmcg) == (Decimal("2.00"), Decimal("252.00"))  # gap 50
    with pytest.raises(PricingValidationError, match="exceed printed MRP"):
        calculate_item_pricing(Decimal("310"), Decimal("300"), fmcg)
    with pytest.raises(PricingValidationError, match="MRP is required"):
        calculate_item_pricing(Decimal("50"), None, fmcg)

    # Medicines (mrp_mode=required, allow_below_mrp_markup=False)
    meds = DEFAULT_CATEGORY_MARKUP_RULES["medicines"]
    assert calculate_item_pricing(Decimal("160"), Decimal("200"), meds) == (Decimal("0.00"), Decimal("160.00"))

    # Vegetables (mrp_mode=hidden, fixed +3)
    veg = DEFAULT_CATEGORY_MARKUP_RULES["vegetables"]
    assert calculate_item_pricing(Decimal("10"), None, veg) == (Decimal("3.00"), Decimal("13.00"))
    assert calculate_item_pricing(Decimal("30"), None, veg) == (Decimal("3.00"), Decimal("33.00"))
    assert calculate_item_pricing(Decimal("80"), None, veg) == (Decimal("3.00"), Decimal("83.00"))

    # Fruits (<50 -> 2, 50+ -> 3)
    fruits = DEFAULT_CATEGORY_MARKUP_RULES["fruits"]
    assert calculate_item_pricing(Decimal("49.99"), None, fruits) == (Decimal("2.00"), Decimal("51.99"))
    assert calculate_item_pricing(Decimal("50"), None, fruits) == (Decimal("3.00"), Decimal("53.00"))

    # Loose Kirana (<15 -> 0, 15..49.99 -> 2, 50+ -> 3)
    loose = DEFAULT_CATEGORY_MARKUP_RULES["loosekirana"]
    assert calculate_item_pricing(Decimal("14.99"), None, loose) == (Decimal("0.00"), Decimal("14.99"))
    assert calculate_item_pricing(Decimal("15"), None, loose) == (Decimal("2.00"), Decimal("17.00"))
    assert calculate_item_pricing(Decimal("49.99"), None, loose) == (Decimal("2.00"), Decimal("51.99"))
    assert calculate_item_pricing(Decimal("50"), None, loose) == (Decimal("3.00"), Decimal("53.00"))

    # Food / Sweets / Eggs / Pooja Flowers (<150 -> 3, 150+ -> 5)
    food = DEFAULT_CATEGORY_MARKUP_RULES["food"]
    assert calculate_item_pricing(Decimal("149.99"), None, food) == (Decimal("3.00"), Decimal("152.99"))
    assert calculate_item_pricing(Decimal("150"), None, food) == (Decimal("5.00"), Decimal("155.00"))

    # Clothes (optional)
    clothes = DEFAULT_CATEGORY_MARKUP_RULES["fashion"]
    assert calculate_item_pricing(Decimal("120"), None, clothes) == (Decimal("10.00"), Decimal("130.00"))
    assert calculate_item_pricing(Decimal("350"), None, clothes) == (Decimal("20.00"), Decimal("370.00"))
    assert calculate_item_pricing(Decimal("650"), None, clothes) == (Decimal("30.00"), Decimal("680.00"))
    assert calculate_item_pricing(Decimal("699"), Decimal("999"), clothes) == (Decimal("30.00"), Decimal("729.00"))
    assert calculate_item_pricing(Decimal("990"), Decimal("999"), clothes) == (Decimal("0.00"), Decimal("990.00"))

    # Mobiles & Electronics (optional)
    mobiles = DEFAULT_CATEGORY_MARKUP_RULES["mobiles"]
    assert calculate_item_pricing(Decimal("14999"), Decimal("17999"), mobiles) == (Decimal("30.00"), Decimal("15029.00"))
    assert calculate_item_pricing(Decimal("480"), Decimal("499"), mobiles) == (Decimal("0.00"), Decimal("480.00"))
    assert calculate_item_pricing(Decimal("700"), Decimal("800"), mobiles) == (Decimal("20.00"), Decimal("720.00"))
    assert calculate_item_pricing(Decimal("250"), None, mobiles) == (Decimal("20.00"), Decimal("270.00"))

    # Unbranded Mobile Accessories (hidden)
    acc = DEFAULT_CATEGORY_MARKUP_RULES["mobileaccessories"]
    assert calculate_item_pricing(Decimal("80"), None, acc) == (Decimal("10.00"), Decimal("90.00"))
    assert calculate_item_pricing(Decimal("250"), None, acc) == (Decimal("20.00"), Decimal("270.00"))

    # Footwear (optional)
    fw = DEFAULT_CATEGORY_MARKUP_RULES["footwear"]
    assert calculate_item_pricing(Decimal("250"), None, fw) == (Decimal("15.00"), Decimal("265.00"))
    assert calculate_item_pricing(Decimal("300"), None, fw) == (Decimal("20.00"), Decimal("320.00"))

    # Hardware & Home Utility (optional)
    hw = DEFAULT_CATEGORY_MARKUP_RULES["electrical"]
    assert calculate_item_pricing(Decimal("80"), None, hw) == (Decimal("3.00"), Decimal("83.00"))
    assert calculate_item_pricing(Decimal("200"), None, hw) == (Decimal("10.00"), Decimal("210.00"))
    assert calculate_item_pricing(Decimal("500"), None, hw) == (Decimal("20.00"), Decimal("520.00"))


@pytest.mark.asyncio
async def test_mrp_downward_edit_recalculates_and_order_snapshot_survives_rule_change():
    reset_category_markup_rules_cache()
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as client:
        v_headers = await issue_and_verify_test_token(client, _unique_phone(), role="vendor")
        c_headers = await issue_and_verify_test_token(client, _unique_phone(), role="customer")
        adm_headers = await issue_and_verify_test_token(client, "9800000099", role="admin")

        await verify_test_partner_aadhaar(client, v_headers, name="Tester")
        # Register & approve vendor store
        st_res = await client.post(
            "/api/v1/stores/onboard",
            headers=v_headers,
            json={
                "shop_name": "Pricing Test Mart",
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
                "upi_id": "pricingtest@okicici",
            },
        )
        assert st_res.status_code == 200, st_res.text
        store_id = st_res.json()["id"]
        async with AsyncSessionLocal() as db:
            st_obj = (await db.execute(select(Store).where(Store.id == store_id))).scalars().first()
            st_obj.is_approved = True
            st_obj.is_online = True
            await db.commit()

        # Vendor cannot price above MRP
        bad = await client.post(
            "/api/v1/vendor/products",
            headers=v_headers,
            json={
                "product_name": "Overpriced Chips",
                "category": "Snacks",
                "unit": "100 g",
                "vendor_price": 310,
                "mrp": 300,
                "stock_quantity": 10,
                "image_url": "/static/cat_biscuits.jpg",
            },
        )
        assert bad.status_code == 400

        # Create packaged FMCG below MRP by > 20 -> +2 markup
        created = await client.post(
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
        assert created.status_code == 200, created.text
        p = created.json()
        pid = p["id"]
        assert p["vendor_price"] == 250.0
        assert p["platform_markup"] == 2.0
        assert p["display_price"] == 252.0
        assert p["customer_price"] == 252.0

        # Edit MRP downward to 270 (gap 20 exact -> markup drops to 0 immediately!)
        upd_down = await client.patch(
            f"/api/v1/vendor/products/{pid}",
            headers=v_headers,
            json={"mrp": 270},
        )
        assert upd_down.status_code == 200, upd_down.text
        p2 = upd_down.json()
        assert p2["platform_markup"] == 0.0
        assert p2["display_price"] == 250.0

        # Edit MRP below vendor_price -> rejected
        upd_bad = await client.patch(
            f"/api/v1/vendor/products/{pid}",
            headers=v_headers,
            json={"mrp": 200},
        )
        assert upd_bad.status_code == 400

        # Restore MRP 300 so markup is +2 again (display 252) and place an order
        await client.patch(f"/api/v1/vendor/products/{pid}", headers=v_headers, json={"mrp": 300})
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

        ord_res = await client.post(
            "/api/v1/orders",
            headers=c_headers,
            json={
                "store_id": store_id,
                "delivery_address_id": addr_id,
                "payment_method": "COD",
                "items": [{"product_id": pid, "quantity": 2}],
            },
        )
        assert ord_res.status_code in (200, 201), ord_res.text
        ord_id = ord_res.json()["id"]

        # Admin edits Snacks markup rule to +10 flat (restore default in finally)
        try:
            rule_upd = await client.put(
                "/api/v1/admin/pricing/markup-rules/snacks",
                headers=adm_headers,
                json={
                    "mrp_mode": "required",
                    "allow_below_mrp_markup": True,
                    "min_mrp_gap": 10.0,
                    "slabs_json": json.dumps([{"min_price": 0, "max_price": None, "markup_rupees": 10}]),
                    "is_active": True,
                },
            )
            assert rule_upd.status_code == 200, rule_upd.text

            # Historical order line snapshot stays completely immutable (250 / +2 / 252)!
            async with AsyncSessionLocal() as db:
                oi = (await db.execute(select(OrderItem).where(OrderItem.order_id == ord_id))).scalars().first()
                assert oi is not None
                assert oi.vendor_price == 250.0
                assert oi.platform_markup == 2.0
                assert oi.display_price == 252.0
                assert oi.mrp == 300.0
                snap = json.loads(oi.pricing_rule_snapshot)
                assert snap["min_mrp_gap"] == 20.0

            # New product picks up the new Admin rule (+10) immediately
            p_new = await client.post(
                "/api/v1/vendor/products",
                headers=v_headers,
                json={
                    "product_name": "New Rule Snack",
                    "category": "Snacks",
                    "unit": "500 g",
                    "vendor_price": 250,
                    "mrp": 300,
                    "stock_quantity": 5,
                    "image_url": "/static/cat_biscuits.jpg",
                },
            )
            assert p_new.status_code == 200, p_new.text
            assert p_new.json()["platform_markup"] == 10.0
            assert p_new.json()["display_price"] == 260.0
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
                    "is_active": True,
                },
            )
            reset_category_markup_rules_cache()
