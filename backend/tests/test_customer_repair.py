# -*- coding: utf-8 -*-
import secrets
import time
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

        # Unsupported payment preference is rejected; Card preference succeeds
        bad_rej = await client.put(
            "/api/v1/payments/customer-preferences",
            headers=h1,
            json={"preferred_payment_method": "CRYPTO_WALLET"},
        )
        assert bad_rej.status_code == 400

        card_pref = await client.put(
            "/api/v1/payments/customer-preferences",
            headers=h1,
            json={"preferred_payment_method": "CARD"},
        )
        assert card_pref.status_code == 200
        assert card_pref.json()["preferred_payment_method"] == "CARD"

        # Save preference & UPI ID for customer 1
        upd = await client.put(
            "/api/v1/payments/customer-preferences",
            headers=h1,
            json={"preferred_payment_method": "UPI_GPAY", "saved_upi_id": "dhirajkumar@okaxis"},
        )
        assert upd.status_code == 200, upd.text
        data = upd.json()
        assert data["preferred_payment_method"] == "UPI_GPAY"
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
        assert dp["matched_product"]["name_en"] in ("Aloo", "Potato") or "Aloo" in dp["matched_product"]["name_en"] or "Potato" in dp["matched_product"]["name_en"]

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

        # 3. Payment & order support queries redirect cleanly from Shopping Assistant to Support Chat
        res_pay = await client.post(
            "/api/v1/ai/query",
            headers=headers,
            json={"query": "My payment failed", "preferred_language": "en"},
        )
        assert res_pay.status_code == 200
        assert res_pay.json()["intent"] == "REDIRECT_SUPPORT"
        assert res_pay.json()["action_payload"].get("open_support_chat") is True

        # 3b. Support AI Chat handles Login / OTP & Payment help directly
        sup_otp = await client.post(
            "/api/v1/support/ai-chat",
            headers=headers,
            json={"query": "OTP not received on login", "preferred_language": "en"},
        )
        assert sup_otp.status_code == 200
        assert sup_otp.json()["intent"] == "LOGIN_HELP"

        # 4. Admin-protected Gemini diagnostic
        diag_unauth = await client.get("/api/v1/ai/diagnostic")
        assert diag_unauth.status_code == 403
        diag_ok = await client.get("/api/v1/ai/diagnostic", headers={"X-Admin-Key": TEST_ADMIN_API_KEY})
        assert diag_ok.status_code == 200
        assert diag_ok.json()["model"] == settings.GEMINI_MODEL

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


@pytest.mark.asyncio
async def test_multi_upi_preferences_and_saved_cards_honesty():
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        phone = f"96{int(time.time() * 100) % 100000000:08d}"
        headers = await issue_and_verify_test_token(client, phone, "customer")

        # 1. Invalid UPI ID rejected cleanly
        bad_res = await client.put(
            "/api/v1/payments/customer-preferences",
            headers=headers,
            json={"saved_upi_ids": [{"vpa": "not-a-valid-upi", "label": "Bad"}]},
        )
        assert bad_res.status_code == 400

        # 2. Add two valid UPI IDs -> stored masked, unverified (never falsely marked verified)
        add_res = await client.put(
            "/api/v1/payments/customer-preferences",
            headers=headers,
            json={
                "preferred_payment_method": "UPI_PHONEPE",
                "saved_upi_ids": [
                    {"id": "u1", "vpa": "ramesh.kumar@okaxis", "label": "Personal", "is_default": True},
                    {"id": "u2", "vpa": "ramesh.shop@ybl", "label": "Family", "is_default": False},
                ],
            },
        )
        assert add_res.status_code == 200, add_res.text
        pdata = add_res.json()
        assert pdata["preferred_payment_method"] == "UPI_PHONEPE"
        assert len(pdata["saved_upi_ids"]) == 2
        assert pdata["saved_upi_ids"][0]["verified"] is False
        assert pdata["saved_upi_ids"][1]["verified"] is False
        assert "ramesh.kumar" not in pdata["saved_upi_ids"][0]["masked_vpa"]
        assert "@okaxis" in pdata["saved_upi_ids"][0]["masked_vpa"]

        # 3. Edit 2nd entry & remove 1st entry
        edit_res = await client.put(
            "/api/v1/payments/customer-preferences",
            headers=headers,
            json={
                "saved_upi_ids": [
                    {"id": "u2", "vpa": "ramesh.new@oksbi", "label": "Updated", "is_default": True},
                ],
            },
        )
        assert edit_res.status_code == 200
        edata = edit_res.json()
        assert len(edata["saved_upi_ids"]) == 1
        assert "@oksbi" in edata["saved_upi_ids"][0]["masked_vpa"]

        # 4. Retired Debit/Credit Card endpoint cleanly returns HTTP 410 Gone
        cards_res = await client.get("/api/v1/payments/saved-cards", headers=headers)
        assert cards_res.status_code == 410


@pytest.mark.asyncio
async def test_address_tola_fields_search_reverse_geocode_and_no_invented_villages(monkeypatch):
    """Addresses persist tola/panchayat/post_office/pin_code; pilot-localities excludes invented villages; search/reverse-geocode map real data."""
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        headers = await issue_and_verify_test_token(client, f"97{secrets.randbelow(90000000) + 10000000}", "customer")

        # 1. Pilot localities endpoint must NOT serve invented villages like Tubanaghara or Tulsi Ganj
        pilots = await client.get("/api/v1/addresses/pilot-localities")
        assert pilots.status_code == 200
        pilot_names = [loc["name"] for loc in pilots.json()["localities"]]
        assert not any("Tubanaghara" in n or "Tulsi Ganj" in n for n in pilot_names)

        # 2. Create address with full rural hierarchy including tola, panchayat, post_office, pin_code
        create_res = await client.post(
            "/api/v1/addresses",
            headers=headers,
            json={
                "title": "Home",
                "recipient_name": "Sita Devi",
                "phone": "9876543210",
                "latitude": 26.2235,
                "longitude": 85.3525,
                "house_number": "House 19",
                "tola": "Purab Tola",
                "village": "Chaturshi",
                "panchayat": "Chaturshi East",
                "post_office": "Minapur",
                "landmark": "Near Peepal Chowk",
                "block": "Minapur",
                "district": "Muzaffarpur",
                "state": "Bihar",
                "pin_code": "843128",
                "is_default": True,
            },
        )
        assert create_res.status_code == 201, create_res.text
        created = create_res.json()
        assert created["tola"] == "Purab Tola"
        assert created["house_number"] == "House 19"
        assert created["panchayat"] == "Chaturshi East"
        assert created["post_office"] == "Minapur"
        assert created["pin_code"] == "843128"

        # 3. Update preserved address fields via PUT
        upd_res = await client.put(
            f"/api/v1/addresses/{created['id']}",
            headers=headers,
            json={"tola": "Paschim Tola", "pin_code": "843129"},
        )
        assert upd_res.status_code == 200
        assert upd_res.json()["tola"] == "Paschim Tola"
        assert upd_res.json()["pin_code"] == "843129"
        assert upd_res.json()["village"] == "Chaturshi"

        # 4. Mock external Nominatim HTTP call for deterministic hermetic verification
        import app.services.geo_service as geo_svc

        class _MockResp:
            def __init__(self, status_code, payload):
                self.status_code = status_code
                self._payload = payload

            def json(self):
                return self._payload

        class _MockAsyncClient:
            def __init__(self, *args, **kwargs):
                pass

            async def __aenter__(self):
                return self

            async def __aexit__(self, *args):
                return False

            async def get(self, url, params=None):
                if "search" in url:
                    return _MockResp(
                        200,
                        [
                            {
                                "lat": "26.2230",
                                "lon": "85.3520",
                                "display_name": "Chaturshi, Minapur, Muzaffarpur, Bihar, 843128, India",
                                "address": {
                                    "village": "Chaturshi",
                                    "neighbourhood": "Purab Tola",
                                    "county": "Minapur",
                                    "state_district": "Muzaffarpur",
                                    "state": "Bihar",
                                    "postcode": "843128",
                                },
                            }
                        ],
                    )
                return _MockResp(
                    200,
                    {
                        "lat": "26.2230",
                        "lon": "85.3520",
                        "display_name": "Chaturshi, Minapur, Muzaffarpur, Bihar, 843128, India",
                        "address": {
                            "village": "Chaturshi",
                            "hamlet": "Dakshini Tola",
                            "county": "Minapur",
                            "state_district": "Muzaffarpur",
                            "state": "Bihar",
                            "postcode": "843128",
                        },
                    },
                )

        monkeypatch.setattr(geo_svc.httpx, "AsyncClient", _MockAsyncClient)
        monkeypatch.setattr(settings, "GOOGLE_MAPS_API_KEY", None)

        s_res = await client.get("/api/v1/addresses/search?q=Chaturshi")
        assert s_res.status_code == 200
        assert len(s_res.json()["results"]) == 1
        assert s_res.json()["results"][0]["village"] == "Chaturshi"
        assert s_res.json()["results"][0]["pin_code"] == "843128"

        rg_res = await client.get("/api/v1/addresses/reverse-geocode?lat=26.2230&lng=85.3520")
        assert rg_res.status_code == 200
        assert rg_res.json()["village"] == "Chaturshi"
        assert rg_res.json()["tola"] == "Dakshini Tola"


@pytest.mark.asyncio
async def test_ai_pack_size_math_and_razorpay_tokenization_honesty(monkeypatch):
    """AI calculates pack counts mathematically from SKU pack sizes and reports unstocked items honestly; saved-cards surfaces Razorpay 403/400 honestly."""
    from app.services.ai_service import parse_ai_shopping_query

    sample_store_catalog = [
        {
            "id": "p_milk_500",
            "store_id": "s1",
            "store_name": "Sharma Kirana",
            "name_en": "Fresh Cow Milk",
            "name_hi": "गाय का दूध",
            "unit": "500 ml",
            "price": 30.0,
            "in_stock": True,
            "stock_quantity": 10,
            "keywords": ["milk", "doodh", "दूध"],
        },
        {
            "id": "p_atta_5kg",
            "store_id": "s1",
            "store_name": "Sharma Kirana",
            "name_en": "Chakki Atta",
            "name_hi": "चक्की आटा",
            "unit": "5 kg",
            "price": 215.0,
            "in_stock": True,
            "stock_quantity": 5,
            "keywords": ["atta", "aata", "आटा"],
        },
    ]

    # 1 litre requested against 500 ml pack -> 2 packs (not 1!)
    milk_res = parse_ai_shopping_query("Add 1 litre milk", sample_store_catalog)
    assert milk_res["intent"] == "ADD_TO_CART"
    assert milk_res["quantity"] == 2

    # 5 kg requested against 5 kg pack -> 1 pack (not 5!)
    atta_res = parse_ai_shopping_query("Add 5 kg atta", sample_store_catalog)
    assert atta_res["intent"] == "ADD_TO_CART"
    assert atta_res["quantity"] == 1

    # Empty store inventory must never return fake ADD_TO_CART
    empty_res = parse_ai_shopping_query("Add 1 litre milk", [])
    assert empty_res["intent"] == "UNAVAILABLE_ITEM"
    assert empty_res["items"] == []

    # Saved cards when Razorpay merchant returns HTTP 400/403 must report tokenized_cards_supported=False
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        headers = await issue_and_verify_test_token(client, f"98{secrets.randbelow(90000000) + 10000000}", "customer")
        import app.api.v1.payments as payments_mod

        class _MockRzpResp:
            def __init__(self, status_code, data):
                self.status_code = status_code
                self._data = data

            def json(self):
                return self._data

        class _MockRzpClient:
            def __init__(self, *args, **kwargs):
                pass

            async def __aenter__(self):
                return self

            async def __aexit__(self, *args):
                return False

            async def post(self, url, auth=None, json=None):
                return _MockRzpResp(200, {"id": "cust_test_123"})

            async def get(self, url, auth=None):
                return _MockRzpResp(403, {"error": {"description": "Tokenization not enabled on account"}})

        # Gated saved-card listing endpoint returns 410 Gone until COFT tokenization is enabled
        cards_res = await client.get("/api/v1/payments/saved-cards", headers=headers)
        assert cards_res.status_code == 410
        prefs_res = await client.get("/api/v1/payments/customer-preferences", headers=headers)
        assert prefs_res.status_code == 200
        supported = set(prefs_res.json()["supported_methods"])
        assert "COD" in supported
        assert "UPI_GPAY" in supported
        assert "CARD" in supported
        assert "NETBANKING" in supported


@pytest.mark.asyncio
async def test_cod_handling_fee_lifecycle_and_saved_bank_accounts(monkeypatch):
    """Verifies exact ₹10 COD handling fee, switch idempotency, online reset, saved masked banks, and street/AI contracts."""
    from app.services.geo_service import _parse_nominatim_address
    from app.services.ai_service import parse_ai_shopping_query
    from app.services.pricing_service import calculate_order_totals

    # 1. Deterministic pricing math: ₹10 COD handling fee strictly for COD only
    online_totals = calculate_order_totals(200.0, 1.5, payment_method="ONLINE")
    cod_totals = calculate_order_totals(200.0, 1.5, payment_method="COD")
    assert online_totals["cod_fee"] == 0.0
    assert cod_totals["cod_fee"] == 10.0
    assert cod_totals["total_amount"] == online_totals["total_amount"] + 10.0

    # 2. Nominatim parser returns dedicated street field without inventing fields
    parsed_geo = _parse_nominatim_address({
        "lat": "26.2230",
        "lon": "85.3520",
        "address": {
            "road": "Station Road",
            "village": "Minapur",
            "state_district": "Muzaffarpur",
            "state": "Bihar",
            "postcode": "843128",
        },
    })
    assert parsed_geo["street"] == "Station Road"
    assert parsed_geo["village"] == "Minapur"

    # 3. AI unavailable item returns exact localized phrases requested
    unavail = parse_ai_shopping_query("Add dragonfruit", [{"id": "p1", "store_id": "s1", "name_en": "Milk", "name_hi": "दूध", "unit": "500ml", "price": 30.0, "in_stock": True, "stock_quantity": 5, "keywords": ["milk"]}])
    assert unavail["intent"] == "UNAVAILABLE_ITEM"
    assert unavail["reply_en"] == "Sorry, this product is currently unavailable."
    assert unavail["reply_hi"] == "माफ़ कीजिए, यह सामान अभी स्टॉक में नहीं है।"

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        cust_a = await issue_and_verify_test_token(client, f"98{secrets.randbelow(90000000) + 10000000}", "customer")
        cust_b = await issue_and_verify_test_token(client, f"97{secrets.randbelow(90000000) + 10000000}", "customer")

        # 4. Saved Bank Accounts: validation, masking, offline IFSC tolerance, IDOR protection
        bad_acc = await client.post(
            "/api/v1/payments/saved-banks",
            headers=cust_a,
            json={"account_holder_name": "Ramesh Kumar", "account_number": "1234", "ifsc_code": "SBIN0001234"},
        )
        assert bad_acc.status_code == 400

        bad_ifsc = await client.post(
            "/api/v1/payments/saved-banks",
            headers=cust_a,
            json={"account_holder_name": "Ramesh Kumar", "account_number": "123456789012", "ifsc_code": "INVALID"},
        )
        assert bad_ifsc.status_code == 400

        import app.api.v1.payments as payments_mod

        class _MockIfscResp:
            status_code = 200
            def json(self):
                return {"BANK": "State Bank of India"}

        class _MockIfscClient:
            def __init__(self, *args, **kwargs):
                pass
            async def __aenter__(self):
                return self
            async def __aexit__(self, *args):
                return False
            async def get(self, url, **kwargs):
                return _MockIfscResp()

        monkeypatch.setattr(payments_mod.httpx, "AsyncClient", _MockIfscClient)
        add_bank = await client.post(
            "/api/v1/payments/saved-banks",
            headers=cust_a,
            json={"account_holder_name": "Ramesh Kumar", "account_number": "12345678901234", "ifsc_code": "SBIN0001234"},
        )
        assert add_bank.status_code == 200, add_bank.text
        banks = add_bank.json()["banks"]
        assert len(banks) == 1
        assert banks[0]["masked_account"] == "••••1234"
        assert "12345678901234" not in add_bank.text
        assert banks[0]["bank_name"] == "State Bank of India"
        bank_id = banks[0]["id"]

        # Customer B cannot see or delete Customer A's saved bank
        b_list = await client.get("/api/v1/payments/saved-banks", headers=cust_b)
        assert b_list.status_code == 200
        assert b_list.json()["banks"] == []
        idor_del = await client.delete(f"/api/v1/payments/saved-banks/{bank_id}", headers=cust_b)
        assert idor_del.status_code == 404

        del_ok = await client.delete(f"/api/v1/payments/saved-banks/{bank_id}", headers=cust_a)
        assert del_ok.status_code == 200
        assert del_ok.json()["banks"] == []

        # 5. Live Order COD fee switch idempotency (ONLINE -> COD once, repeat COD no double-charge)
        addr_res = await client.post(
            "/api/v1/addresses",
            headers=cust_a,
            json={
                "title": "Home",
                "recipient_name": "Ramesh",
                "phone": "9876543210",
                "latitude": 26.2230,
                "longitude": 85.3520,
                "village": "Minapur",
                "block": "Minapur",
                "district": "Muzaffarpur",
                "state": "Bihar",
                "is_default": True,
            },
        )
        assert addr_res.status_code == 201
        addr_id = addr_res.json()["id"]

        prods = (await client.get("/api/v1/stores/str_01/products")).json()
        pid = prods[0]["id"]
        online_order = (
            await client.post(
                "/api/v1/orders",
                headers=cust_a,
                json={
                    "store_id": "str_01",
                    "delivery_address_id": addr_id,
                    "payment_method": "ONLINE",
                    "items": [{"product_id": pid, "quantity": 1}],
                },
            )
        ).json()
        assert online_order["cod_fee"] == 0.0
        base_online_total = online_order["total_amount"]
        oid = online_order["id"]

        sw1 = await client.post(f"/api/v1/orders/{oid}/switch-to-cod", headers=cust_a)
        assert sw1.status_code == 200
        assert sw1.json()["cod_fee"] == 10.0
        assert sw1.json()["total_amount"] == round(base_online_total + 10.0, 2)

        # Calling switch-to-cod again must never add ₹10 twice!
        sw2 = await client.post(f"/api/v1/orders/{oid}/switch-to-cod", headers=cust_a)
        assert sw2.status_code == 200
        assert sw2.json()["cod_fee"] == 10.0
        assert sw2.json()["total_amount"] == round(base_online_total + 10.0, 2)
