# -*- coding: utf-8 -*-
import secrets
import pytest
from httpx import ASGITransport, AsyncClient

from app.core.config import settings
from app.main import app
from tests.conftest import TEST_ADMIN_API_KEY, issue_and_verify_test_token


@pytest.mark.asyncio
async def test_store_products_endpoint_returns_200_without_500():
    """Verify GET /stores/{id}/products succeeds with item markup fields after schema migration."""
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        r1 = await client.get("/api/v1/stores/str_01/products")
        assert r1.status_code == 200, r1.text
        prods = r1.json()
        assert len(prods) >= 5
        assert all("price" in p and "vendor_price" in p and "customer_price" in p for p in prods)

        r2 = await client.get("/api/v1/stores/str_02/products")
        assert r2.status_code == 200, r2.text
        assert len(r2.json()) >= 2


@pytest.mark.asyncio
async def test_location_serviceability_uses_stores_not_hub_and_allows_saving_any_address():
    """Customers can save Chaturshi or distant addresses; serviceability checks actual approved online stores <= 8 km."""
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        headers = await issue_and_verify_test_token(client, f"91{secrets.randbelow(90000000) + 10000000}", "customer")

        # 1. Saving a distant real address MUST succeed (201) — never rejected by hardcoded hub
        far_res = await client.post(
            "/api/v1/addresses",
            headers=headers,
            json={
                "title": "Outstation Home",
                "recipient_name": "Asha Kumari",
                "phone": "9812345678",
                "latitude": 25.6000,
                "longitude": 85.1000,
                "village": "Patna City",
                "landmark": "Near Gandhi Maidan",
                "block": "Patna Sadar",
                "district": "Patna",
                "state": "Bihar",
                "is_default": True,
            },
        )
        assert far_res.status_code == 201, far_res.text

        # 2. Checking serviceability at far location returns honest 0 stores message
        far_serv = await client.post(
            "/api/v1/addresses/serviceability/check",
            json={"latitude": 25.6000, "longitude": 85.1000},
        )
        assert far_serv.status_code == 200
        d_far = far_serv.json()
        assert d_far["is_serviceable"] is False
        assert d_far["nearby_store_count"] == 0
        assert "No stores currently delivering" in d_far["message"]

        # 3. Checking serviceability near seeded Chaturshi stores returns serviceable stores <= 8.0 km
        near_serv = await client.post(
            "/api/v1/addresses/serviceability/check",
            json={"latitude": 26.2230, "longitude": 85.3520},
        )
        assert near_serv.status_code == 200
        d_near = near_serv.json()
        assert d_near["is_serviceable"] is True
        assert d_near["nearby_store_count"] >= 1
        assert d_near["distance_km"] <= 8.0


@pytest.mark.asyncio
async def test_ration_list_deduplicates_items_and_marks_unstocked_unavailable():
    """Monthly Ration List must deduplicate identical items and mark unstocked items UNAVAILABLE."""
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        headers = await issue_and_verify_test_token(client, f"92{secrets.randbelow(90000000) + 10000000}", "customer")
        create_res = await client.post(
            "/api/v1/ration-lists",
            headers=headers,
            json={
                "name": "Home Staples",
                "items": [
                    {"product_id": "cat_atta", "product_name_en": "Chakki Fresh Atta", "unit": "1 kg", "quantity": 1},
                    {"product_id": "cat_atta", "product_name_en": "Chakki Fresh Atta", "unit": "1 kg", "quantity": 2},
                    {"product_name_en": "Exotic Imported Olive Oil", "unit": "1 L", "quantity": 1},
                ],
            },
        )
        assert create_res.status_code == 201, create_res.text
        lst = create_res.json()
        assert len(lst["items"]) == 2
        atta = next(i for i in lst["items"] if i["product_id"] == "cat_atta")
        assert atta["quantity"] == 3

        # Validate against Chaturshi stores
        val_res = await client.post(
            f"/api/v1/ration-lists/{lst['id']}/validate-cart?latitude=26.2230&longitude=85.3520",
            headers=headers,
        )
        assert val_res.status_code == 200, val_res.text
        val = val_res.json()
        assert val["all_available"] is False
        atta_v = next(i for i in val["items"] if "Atta" in i["product_name_en"])
        olive_v = next(i for i in val["items"] if "Olive Oil" in i["product_name_en"])
        assert atta_v["available"] is True
        assert atta_v["current_price"] > 0
        assert olive_v["available"] is False
        assert olive_v["stock_status"] == "UNAVAILABLE"
        assert olive_v["current_price"] == 0.0


@pytest.mark.asyncio
async def test_customer_payment_preferences_and_masked_upi_isolation():
    """Customer preferred payment method and masked UPI VPA persist per user."""
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        h1 = await issue_and_verify_test_token(client, f"93{secrets.randbelow(90000000) + 10000000}", "customer")
        h2 = await issue_and_verify_test_token(client, f"94{secrets.randbelow(90000000) + 10000000}", "customer")

        # Save preference & UPI ID for customer 1
        upd = await client.put(
            "/api/v1/payments/customer-preferences",
            headers=h1,
            json={"preferred_payment_method": "CARD", "saved_upi_id": "dhirajkumar@okaxis"},
        )
        assert upd.status_code == 200, upd.text
        data = upd.json()
        assert data["preferred_payment_method"] == "CARD"
        assert data["saved_upi_id"].endswith("@okaxis")
        assert "dhirajkumar" not in data["saved_upi_id"]  # Must be masked

        # Customer 2 must NOT see customer 1's saved preference or UPI
        get2 = await client.get("/api/v1/payments/customer-preferences", headers=h2)
        assert get2.status_code == 200
        assert get2.json()["preferred_payment_method"] is None
        assert get2.json()["saved_upi_id"] is None

        # Invalid UPI VPA rejected
        bad = await client.put(
            "/api/v1/payments/customer-preferences",
            headers=h1,
            json={"saved_upi_id": "not_a_upi_id"},
        )
        assert bad.status_code == 400


@pytest.mark.asyncio
async def test_smart_assistant_grounding_and_mocked_gemini(monkeypatch):
    """Smart assistant handles real DB queries, payment inquiries, and rejects Gemini hallucinations."""
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        headers = await issue_and_verify_test_token(client, f"95{secrets.randbelow(90000000) + 10000000}", "customer")

        # 1. Deterministic query for 2 kg potatoes at Chaturshi store
        res_potato = await client.post(
            "/api/v1/ai/query",
            headers=headers,
            json={
                "query": "Add 2 kg potatoes to my cart",
                "preferred_language": "en",
                "latitude": 26.2230,
                "longitude": 85.3520,
            },
        )
        assert res_potato.status_code == 200, res_potato.text
        dp = res_potato.json()
        assert dp["intent"] == "ADD_TO_CART"
        assert dp["quantity"] == 2
        assert dp["matched_product"] is not None
        assert "Potato" in dp["matched_product"]["name_en"]

        # 2. Show my cart with client snapshot
        res_cart = await client.post(
            "/api/v1/ai/query",
            headers=headers,
            json={
                "query": "Show my cart",
                "preferred_language": "en",
                "cart_items": [{"product_id": dp["matched_product"]["id"], "quantity": 2, "price": 24.0}],
            },
        )
        assert res_cart.status_code == 200
        assert res_cart.json()["intent"] == "SHOW_CART"
        assert "48.00" in res_cart.json()["reply_en"]

        # 3. Payment failed query
        res_pay = await client.post(
            "/api/v1/ai/query",
            headers=headers,
            json={"query": "My payment failed", "preferred_language": "en"},
        )
        assert res_pay.status_code == 200
        assert res_pay.json()["intent"] == "CHECK_PAYMENT_STATUS"

        # 4. Admin-protected Gemini diagnostic
        diag_unauth = await client.get("/api/v1/ai/diagnostic")
        assert diag_unauth.status_code == 403
        diag_ok = await client.get("/api/v1/ai/diagnostic", headers={"X-Admin-Key": TEST_ADMIN_API_KEY})
        assert diag_ok.status_code == 200
        assert diag_ok.json()["model"] == "gemini-4-hydrogen"

        # 5. Mock Gemini returning hallucinated product_id -> backend must reject cleanly as UNAVAILABLE_ITEM
        monkeypatch.setattr(settings, "GEMINI_API_KEY", "test_mock_key")

        async def _fake_gem(**kwargs):
            return {
                "intent": "ADD_TO_CART",
                "reply_en": "Added fake item",
                "reply_hi": "नकली सामान",
                "items": [{"product_id": "non_existent_hallucinated_id", "quantity": 1}],
                "follow_up_suggestions": ["Show my cart"],
            }

        import app.api.v1.ai as ai_router
        monkeypatch.setattr(ai_router, "generate_structured_shopping_response", _fake_gem)

        halluc_res = await client.post(
            "/api/v1/ai/query",
            headers=headers,
            json={"query": "Add dragonfruit", "preferred_language": "en", "latitude": 26.2230, "longitude": 85.3520},
        )
        assert halluc_res.status_code == 200
        hdata = halluc_res.json()
        assert hdata["intent"] == "UNAVAILABLE_ITEM"
        assert hdata["matched_product"] is None
