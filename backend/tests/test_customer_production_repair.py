import json
import hmac
import hashlib
import pytest
from httpx import AsyncClient, ASGITransport
from sqlalchemy.future import select

from app.main import app
from app.core.config import settings
from app.services.geo_service import _parse_nominatim_address, _sanitize_landmark


async def _login_phone(client: AsyncClient, phone: str, role: str) -> dict:
    send_res = await client.post("/api/v1/auth/otp/send", json={"phone": phone, "role": role})
    assert send_res.status_code == 200
    sess = send_res.json()["session_id"]
    ver_res = await client.post("/api/v1/auth/otp/verify", json={"phone": phone, "otp": "123456", "session_id": sess})
    assert ver_res.status_code == 200
    return {"Authorization": f"Bearer {ver_res.json()['access_token']}"}


@pytest.mark.asyncio
async def test_unpaid_online_order_isolated_until_verified_paid():
    """
    Part 1 Strict Production Guarantees:
    1. Creating an ONLINE order intent must NOT show in My Orders, Vendor orders, Runner jobs,
       or allow vendor accept / live tracking / delivery PIN access while unpaid.
    2. Marking the attempt failed/cancelled keeps it excluded from all operational views.
    3. Completing valid Razorpay signature verification activates the order across Customer,
       Vendor, Delivery PIN, and Live Tracking.
    """
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        c_headers = await _login_phone(client, "9800000000", "customer")
        v_headers = await _login_phone(client, "9800000001", "vendor")
        r_headers = await _login_phone(client, "9800000003", "runner")

        addr_id = (await client.get("/api/v1/addresses", headers=c_headers)).json()[0]["id"]
        prod_id = (await client.get("/api/v1/stores/str_01/products")).json()[0]["id"]

        order_res = await client.post("/api/v1/orders", headers=c_headers, json={
            "store_id": "str_01",
            "delivery_address_id": addr_id,
            "payment_method": "ONLINE",
            "items": [{"product_id": prod_id, "quantity": 1}],
        })
        assert order_res.status_code == 201
        order = order_res.json()
        order_id = order["id"]
        assert order["payment_status"] == "PENDING"

        # 1. Must NOT appear in Customer My Orders, Vendor Orders, or Runner Jobs while unpaid
        c_orders = (await client.get("/api/v1/orders", headers=c_headers)).json()
        assert all(o["id"] != order_id for o in c_orders)

        v_orders = (await client.get("/api/v1/vendor/orders", headers=v_headers)).json()
        assert all(o["id"] != order_id for o in v_orders)

        r_jobs = (await client.get("/api/v1/runner/jobs", headers=r_headers)).json()
        assert all(j["id"] != order_id for j in r_jobs)

        # 2. Must NOT allow Vendor processing, Runner action, Live Tracking, or Delivery PIN endpoint while unpaid
        v_act = await client.post(f"/api/v1/vendor/orders/{order_id}/action", headers=v_headers, json={"action": "ACCEPT"})
        assert v_act.status_code == 400

        track_res = await client.get(f"/api/v1/orders/{order_id}/tracking", headers=c_headers)
        assert track_res.status_code == 400

        otp_res = await client.get(f"/api/v1/orders/{order_id}/delivery-otp", headers=c_headers)
        assert otp_res.status_code == 400

        # 3. Record interrupted / failed attempt safely without activating order
        fail_res = await client.post("/api/v1/payments/razorpay/mark-failed", headers=c_headers, json={
            "order_id": order_id,
            "reason": "UPI app cancelled by user",
            "pending_verification": False,
        })
        assert fail_res.status_code == 200
        assert fail_res.json()["payment_status"] == "FAILED"

        c_orders_after_fail = (await client.get("/api/v1/orders", headers=c_headers)).json()
        assert all(o["id"] != order_id for o in c_orders_after_fail)

        # 4. Complete genuine payment signature verification -> NOW activates across workflows
        rzp_oid = f"order_prod_rep_{order_id[:8]}"
        rzp_pid = f"pay_prod_rep_{order_id[:8]}"
        sig = hmac.new(
            settings.RAZORPAY_KEY_SECRET.encode("utf-8"),
            f"{rzp_oid}|{rzp_pid}".encode("utf-8"),
            hashlib.sha256,
        ).hexdigest()

        verify_res = await client.post("/api/v1/payments/razorpay/verify", headers=c_headers, json={
            "order_id": order_id,
            "razorpay_order_id": rzp_oid,
            "razorpay_payment_id": rzp_pid,
            "razorpay_signature": sig,
        })
        assert verify_res.status_code == 200
        assert verify_res.json()["status"] == "SUCCESS"

        c_orders_paid = (await client.get("/api/v1/orders", headers=c_headers)).json()
        assert any(o["id"] == order_id and o["payment_status"] == "PAID" for o in c_orders_paid)

        v_orders_paid = (await client.get("/api/v1/vendor/orders", headers=v_headers)).json()
        assert any(o["id"] == order_id for o in v_orders_paid)

        otp_paid = await client.get(f"/api/v1/orders/{order_id}/delivery-otp", headers=c_headers)
        assert otp_paid.status_code == 200
        assert len(otp_paid.json()["delivery_otp"]) >= 4

        track_paid = await client.get(f"/api/v1/orders/{order_id}/tracking", headers=c_headers)
        assert track_paid.status_code == 200


@pytest.mark.asyncio
async def test_abandoned_online_attempt_restores_stock_and_cod_confirms_immediately():
    """
    Part 1: Abandoning an unpaid online payment attempt releases reserved stock atomically,
    while selecting explicit COD confirms the order immediately into My Orders and Vendor workflows.
    """
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        c_headers = await _login_phone(client, "9800000000", "customer")
        v_headers = await _login_phone(client, "9800000001", "vendor")

        addr_id = (await client.get("/api/v1/addresses", headers=c_headers)).json()[0]["id"]
        prods = (await client.get("/api/v1/stores/str_01/products")).json()
        target_prod = next(p for p in prods if (p.get("stock_quantity") or 0) >= 3)
        prod_id = target_prod["id"]
        initial_stock = target_prod["stock_quantity"]

        # Start unpaid ONLINE checkout intent (reserves 2 units)
        online_res = await client.post("/api/v1/orders", headers=c_headers, json={
            "store_id": "str_01",
            "delivery_address_id": addr_id,
            "payment_method": "ONLINE",
            "items": [{"product_id": prod_id, "quantity": 2}],
        })
        assert online_res.status_code == 201
        abandoned_id = online_res.json()["id"]

        # Abandon on exit -> restores stock cleanly
        ab_res = await client.post("/api/v1/payments/razorpay/mark-failed", headers=c_headers, json={
            "order_id": abandoned_id,
            "reason": "Customer exited checkout",
            "abandon": True,
        })
        assert ab_res.status_code == 200
        assert ab_res.json()["status"] == "CANCELLED"

        prods_after = (await client.get("/api/v1/stores/str_01/products")).json()
        restored_prod = next(p for p in prods_after if p["id"] == prod_id)
        assert restored_prod["stock_quantity"] == initial_stock

        # Explicit COD places and confirms immediately
        cod_res = await client.post("/api/v1/orders", headers=c_headers, json={
            "store_id": "str_01",
            "delivery_address_id": addr_id,
            "payment_method": "COD",
            "items": [{"product_id": prod_id, "quantity": 1}],
        })
        assert cod_res.status_code == 201
        cod_id = cod_res.json()["id"]

        c_orders = (await client.get("/api/v1/orders", headers=c_headers)).json()
        assert any(o["id"] == cod_id for o in c_orders)

        v_orders = (await client.get("/api/v1/vendor/orders", headers=v_headers)).json()
        assert any(o["id"] == cod_id for o in v_orders)


@pytest.mark.asyncio
async def test_live_location_scoping_and_highway_landmark_filtering():
    """
    Parts 6 & 9:
    1. LIVE_LOCATION requires an assigned runner, hides from completed DELIVERED orders,
       and cannot be started after delivery.
    2. Reverse geocoding sanitizes highway route numbers (NH 52, SH 48) out of landmark.
    """
    assert _sanitize_landmark("NH 52") == ""
    assert _sanitize_landmark("State Highway 48") == ""
    assert _sanitize_landmark("Shiv Mandir Chowk") == "Shiv Mandir Chowk"

    parsed = _parse_nominatim_address({
        "lat": "26.2230",
        "lon": "85.3520",
        "address": {
            "road": "NH 52",
            "village": "Chaturshi",
            "county": "Minapur",
            "state_district": "Muzaffarpur",
            "state": "Bihar",
            "postcode": "843128",
        },
    })
    assert parsed["village"] == "Chaturshi"
    assert parsed["landmark"] == ""
    assert parsed["street"] == "NH 52"

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        c_headers = await _login_phone(client, "9800000000", "customer")
        v_headers = await _login_phone(client, "9800000001", "vendor")
        r_headers = await _login_phone(client, "9800000003", "runner")

        addr_id = (await client.get("/api/v1/addresses", headers=c_headers)).json()[0]["id"]
        prod_id = (await client.get("/api/v1/stores/str_01/products")).json()[0]["id"]

        cod_res = await client.post("/api/v1/orders", headers=c_headers, json={
            "store_id": "str_01",
            "delivery_address_id": addr_id,
            "payment_method": "COD",
            "items": [{"product_id": prod_id, "quantity": 1}],
        })
        assert cod_res.status_code == 201
        order_id = cod_res.json()["id"]
        otp = cod_res.json()["delivery_otp"]

        # Unassigned runner -> LIVE_LOCATION must be rejected
        pre_live = await client.post(f"/api/v1/orders/{order_id}/messages", headers=c_headers, json={
            "message_type": "LIVE_LOCATION",
            "latitude": 26.2231,
            "longitude": 85.3521,
        })
        assert pre_live.status_code == 400

        # Assign & progress runner
        assert (await client.post(f"/api/v1/vendor/orders/{order_id}/action", headers=v_headers, json={"action": "ACCEPT"})).status_code == 200
        assert (await client.post(f"/api/v1/vendor/orders/{order_id}/action", headers=v_headers, json={"action": "PACK"})).status_code == 200
        assert (await client.post(f"/api/v1/runner/jobs/{order_id}/action", headers=r_headers, json={"action": "ACCEPT"})).status_code == 200

        # Assigned runner -> LIVE_LOCATION succeeds and is visible to customer & assigned runner
        ok_live = await client.post(f"/api/v1/orders/{order_id}/messages", headers=c_headers, json={
            "message_type": "LIVE_LOCATION",
            "latitude": 26.2231,
            "longitude": 85.3521,
            "location_title": "Customer Live Pin",
        })
        assert ok_live.status_code == 201

        r_msgs = (await client.get(f"/api/v1/orders/{order_id}/messages", headers=r_headers)).json()
        assert any(m["message_type"] == "LIVE_LOCATION" for m in r_msgs)

        # Store owner (vendor) must NOT see LIVE_LOCATION stream
        v_msgs = (await client.get(f"/api/v1/orders/{order_id}/messages", headers=v_headers)).json()
        assert all(m["message_type"] != "LIVE_LOCATION" for m in v_msgs)

        # Complete delivery -> LIVE_LOCATION automatically ends & rejects new updates
        assert (await client.post(f"/api/v1/runner/jobs/{order_id}/action", headers=r_headers, json={"action": "PICKUP"})).status_code == 200
        assert (await client.post(f"/api/v1/runner/jobs/{order_id}/action", headers=r_headers, json={"action": "OUT_FOR_DELIVERY"})).status_code == 200
        assert (await client.post(f"/api/v1/runner/jobs/{order_id}/action", headers=r_headers, json={
            "action": "DELIVER",
            "delivery_otp": otp,
            "cash_collected": True,
        })).status_code == 200

        post_live = await client.post(f"/api/v1/orders/{order_id}/messages", headers=c_headers, json={
            "message_type": "LIVE_LOCATION",
            "latitude": 26.2232,
            "longitude": 85.3522,
        })
        assert post_live.status_code == 400
        final_msgs = (await client.get(f"/api/v1/orders/{order_id}/messages", headers=r_headers)).json()
        assert all(m["message_type"] != "LIVE_LOCATION" for m in final_msgs)


@pytest.mark.asyncio
async def test_rural_poi_extraction_ifsc_lookup_and_utc_order_timestamps(monkeypatch):
    """Verifies Chaturshi/Banghara POI extraction without Minapur promotion, IFSC lookup, and UTC timestamps."""
    import app.services.geo_service as geo_svc
    import app.api.v1.payments as payments_mod

    # 1. SubCentre, Chatursi / Banghara reverse-geocode extraction + z=14 block rejection
    class _RuralMockResp:
        def __init__(self, status_code, payload):
            self.status_code = status_code
            self._payload = payload

        def json(self):
            return self._payload

    class _RuralMockClient:
        def __init__(self, *args, **kwargs):
            pass

        async def __aenter__(self):
            return self

        async def __aexit__(self, *args):
            return False

        async def get(self, url, params=None):
            if "nominatim" in url and "reverse" in url:
                z = (params or {}).get("zoom")
                if z == 18:
                    return _RuralMockResp(200, {
                        "lat": "26.32455",
                        "lon": "85.26390",
                        "name": "SubCentre, Chatursi",
                        "display_name": "SubCentre, Chatursi, NH527C, Minapur, Muzaffarpur, Bihar, 843129, India",
                        "address": {
                            "healthcare": "SubCentre, Chatursi",
                            "road": "NH527C",
                            "county": "Minapur",
                            "state_district": "Muzaffarpur",
                            "state": "Bihar",
                            "postcode": "843129",
                        },
                    })
                return _RuralMockResp(200, {
                    "lat": "26.32455",
                    "lon": "85.26390",
                    "address": {
                        "village": "Minapur",
                        "county": "Minapur",
                        "state_district": "Muzaffarpur",
                        "state": "Bihar",
                    },
                })
            if "nominatim" in url and "search" in url:
                q = (params or {}).get("q", "")
                if "Chatursi" in q:
                    return _RuralMockResp(200, [{
                        "lat": "26.32455",
                        "lon": "85.26390",
                        "name": "SubCentre, Chatursi",
                        "display_name": "SubCentre, Chatursi, NH527C, Minapur, Muzaffarpur, Bihar, 843129, India",
                        "address": {
                            "healthcare": "SubCentre, Chatursi",
                            "county": "Minapur",
                            "state_district": "Muzaffarpur",
                            "state": "Bihar",
                            "postcode": "843129",
                        },
                    }])
                return _RuralMockResp(200, [])
            if "postalpincode" in url:
                return _RuralMockResp(200, [{"Status": "Success", "PostOffice": [{"Name": "Chatursi", "Block": "Minapur", "District": "Muzaffarpur", "State": "Bihar", "Pincode": "843128"}]}])
            return _RuralMockResp(200, {"features": []})

    monkeypatch.setattr(geo_svc.httpx, "AsyncClient", _RuralMockClient)
    monkeypatch.setattr(settings, "GOOGLE_MAPS_API_KEY", None)

    rev = await geo_svc.reverse_geocode_location(26.32455, 85.26390)
    assert rev["village"] == "Chaturshi"
    assert rev["block"] == "Minapur"
    assert rev["landmark"] == "SubCentre, Chatursi"

    # Searching "Chaturshi" automatically expands to "Chatursi" when needed
    searched = await geo_svc.search_places("Chaturshi")
    assert len(searched["results"]) == 1
    assert searched["results"][0]["village"] == "Chaturshi"

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        c_headers = await _login_phone(client, "9800000000", "customer")

        # 2. UTC-aware order timestamps in API responses
        orders_res = await client.get("/api/v1/orders", headers=c_headers)
        assert orders_res.status_code == 200
        if orders_res.json():
            placed = orders_res.json()[0]["placed_at"]
            assert placed.endswith("Z") or "+00:00" in placed

        # 3. IFSC lookup directory endpoint
        class _IfscResp:
            status_code = 200

            def json(self):
                return {"BANK": "State Bank of India", "BRANCH": "MUZAFFARPUR", "CITY": "Muzaffarpur", "STATE": "BIHAR"}

        class _IfscClient:
            def __init__(self, *args, **kwargs):
                pass

            async def __aenter__(self):
                return self

            async def __aexit__(self, *args):
                return False

            async def get(self, url, **kwargs):
                return _IfscResp()

        monkeypatch.setattr(payments_mod.httpx, "AsyncClient", _IfscClient)
        ifsc_res = await client.get("/api/v1/payments/ifsc/SBIN0001234", headers=c_headers)
        assert ifsc_res.status_code == 200
        assert ifsc_res.json()["bank"] == "State Bank of India"


@pytest.mark.asyncio
async def test_card_enrollment_honest_vault_and_auto_refund(monkeypatch):
    """Verifies standalone card enrollment fails honestly when merchant TokenHQ is disabled and refunds ₹1 when enabled."""
    import app.api.v1.payments as payments_mod

    vault_enabled = {"value": False}
    refund_calls = []

    class _CardResp:
        def __init__(self, status_code, payload):
            self.status_code = status_code
            self._payload = payload

        def json(self):
            return self._payload

    class _CardHttpClient:
        def __init__(self, *args, **kwargs):
            pass

        async def __aenter__(self):
            return self

        async def __aexit__(self, *args):
            return False

        async def get(self, url, **kwargs):
            if "/customers" in url and url.endswith("/tokens"):
                if not vault_enabled["value"]:
                    return _CardResp(400, {"error": {"description": "TokenHQ vault disabled"}})
                return _CardResp(200, {"entity": "collection", "items": []})
            if "/v1/payments/" in url:
                return _CardResp(200, {"id": "pay_coft_123", "token_id": "tok_coft_abc"})
            return _CardResp(404, {})

        async def post(self, url, **kwargs):
            payload = kwargs.get("json") or {}
            if url.endswith("/customers"):
                return _CardResp(200, {"id": "cust_coft_001"})
            if url.endswith("/orders"):
                return _CardResp(200, {"id": "order_coft_001", "amount": 100})
            if url.endswith("/refund"):
                refund_calls.append(payload)
                return _CardResp(200, {"id": "rfnd_coft_001", "status": "processed"})
            return _CardResp(400, {})

    monkeypatch.setattr(payments_mod.httpx, "AsyncClient", _CardHttpClient)
    monkeypatch.setattr(payments_mod, "_ensure_razorpay_customer_id", lambda user, db: _async_val(("cust_coft_001", None)))

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        c_headers = await _login_phone(client, "9800000000", "customer")

        # 1. Vault disabled -> honest 400 error, no fake card saved
        disabled_res = await client.post("/api/v1/payments/card-enrollment/create", headers=c_headers)
        assert disabled_res.status_code == 400
        assert "disabled" in disabled_res.json()["detail"].lower()

        # 2. Vault enabled -> ₹1 order + verified signature + ₹1 auto-refund
        vault_enabled["value"] = True
        create_res = await client.post("/api/v1/payments/card-enrollment/create", headers=c_headers)
        assert create_res.status_code == 200
        body = create_res.json()
        assert body["amount"] == 100
        assert body["currency"] == "INR"
        assert body["razorpay_order_id"] == "order_coft_001"

        sig = hmac.new(
            settings.RESOLVED_RAZORPAY_KEY_SECRET.encode("utf-8"),
            b"order_coft_001|pay_coft_123",
            hashlib.sha256,
        ).hexdigest()
        ver_res = await client.post("/api/v1/payments/card-enrollment/verify", headers=c_headers, json={
            "razorpay_order_id": "order_coft_001",
            "razorpay_payment_id": "pay_coft_123",
            "razorpay_signature": sig,
        })
        assert ver_res.status_code == 200
        ver_body = ver_res.json()
        assert ver_body["token_saved"] is True
        assert ver_body["token_id"] == "tok_coft_abc"
        assert ver_body["refunded"] is True
        assert refund_calls and refund_calls[0]["amount"] == 100


async def _async_val(val):
    return val
