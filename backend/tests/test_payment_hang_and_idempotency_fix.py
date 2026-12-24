import asyncio
import hashlib
import hmac
import json
import secrets
import httpx
import pytest
from httpx import ASGITransport, AsyncClient

from app.main import app
from app.core.config import settings
from app.db.session import AsyncSessionLocal
from app.models.base import OrderIdempotencyKey, User, Store, StoreProduct, Address
from sqlalchemy import select
from tests.conftest import issue_and_verify_test_token


@pytest.mark.asyncio
async def test_long_idempotency_key_header_and_body_hashed_and_deduped():
    """Reproduces the exact 138-char Dec 24 live failure and verifies 201 + deterministic dedupe."""
    long_header_key = (
        "gb_b86ff6c1-5992-4962-b5e0-9686395c434b_"
        "00977b8d-b038-410c-9b8b-b11b3f569a58_"
        "766623c3-b3f4-43d1-92db-5ef8ebf0bb2d__base__:1_1798111656900146"
    )
    assert len(long_header_key) == 140

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        headers = await issue_and_verify_test_token(client, "9812345601", "customer", "Idem Cust")
        addr_res = await client.get("/api/v1/addresses", headers=headers)
        if not addr_res.json():
            created_addr = await client.post(
                "/api/v1/addresses",
                headers=headers,
                json={
                    "recipient_name": "Idem Cust",
                    "phone": "9812345601",
                    "village": "Chatursi",
                    "landmark": "Near School",
                    "latitude": 26.2320,
                    "longitude": 85.3620,
                    "is_default": True,
                },
            )
            assert created_addr.status_code == 201
            addr_id = created_addr.json()["id"]
        else:
            addr_id = addr_res.json()[0]["id"]

        prod_res = await client.get("/api/v1/stores/str_01/products")
        assert prod_res.status_code == 200
        prod_id = prod_res.json()[0]["id"]

        req_headers = dict(headers)
        req_headers["X-Idempotency-Key"] = long_header_key
        payload = {
            "store_id": "str_01",
            "delivery_address_id": addr_id,
            "payment_method": "ONLINE",
            "items": [{"product_id": prod_id, "quantity": 1}],
        }

        res1 = await client.post("/api/v1/orders", headers=req_headers, json=payload)
        assert res1.status_code == 201, res1.text
        oid1 = res1.json()["id"]

        # Exact replay returns the same order instead of creating a duplicate
        res2 = await client.post("/api/v1/orders", headers=req_headers, json=payload)
        assert res2.status_code in (200, 201), res2.text
        assert res2.json()["id"] == oid1

        expected_hash = f"h256_{hashlib.sha256(long_header_key.encode('utf-8')).hexdigest()}"
        assert len(expected_hash) == 69
        async with AsyncSessionLocal() as db:
            row = (
                await db.execute(
                    select(OrderIdempotencyKey).where(OrderIdempotencyKey.order_id == oid1)
                )
            ).scalars().first()
            assert row is not None
            assert row.idempotency_key == expected_hash

        # Body-sent overlong idempotency_key (> 128 chars, <= 512) also succeeds cleanly
        long_body_key = "gb_" + ("x" * 220)
        res3 = await client.post(
            "/api/v1/orders",
            headers=headers,
            json={**payload, "idempotency_key": long_body_key},
        )
        assert res3.status_code == 201, res3.text
        assert res3.json()["id"] != oid1


@pytest.mark.asyncio
async def test_async_razorpay_httpx_path_customer_retry_and_error_surface(monkeypatch):
    """Tests the production non-blocking httpx path: customer_id 400 retry, 4xx -> 502, timeout -> 503, capture."""
    import app.api.v1.payments as pay_mod

    orig_testing = settings.TESTING
    calls = []

    class FakeResp:
        def __init__(self, status_code, body, req_id="req_test_123"):
            self.status_code = status_code
            self._body = body
            self.headers = {"x-razorpay-request-id": req_id}
            self.text = json.dumps(body)

        def json(self):
            return self._body

    scenario = {"mode": "cust_retry"}

    async def fake_http(method, path, *, json_body=None, params=None, timeout=None):
        calls.append((method, path, dict(json_body) if json_body else None))
        if method == "POST" and path == "/customers":
            return FakeResp(201, {"id": "cust_bad_stale"})
        if method == "POST" and path == "/orders":
            if scenario["mode"] == "cust_retry":
                if json_body and "customer_id" in json_body:
                    return FakeResp(400, {"error": {"code": "BAD_REQUEST_ERROR", "description": "Invalid customer_id"}})
                return FakeResp(200, {"id": "order_httpx_ok_1", "amount": json_body["amount"], "currency": "INR"})
            if scenario["mode"] == "bad_amount":
                return FakeResp(400, {"error": {"code": "BAD_REQUEST_ERROR", "description": "Amount exceeds maximum"}})
            if scenario["mode"] == "timeout":
                raise httpx.ReadTimeout("read timed out")
        if method == "GET" and path == "/payments/pay_auth_1":
            return FakeResp(
                200,
                {
                    "id": "pay_auth_1",
                    "order_id": "order_httpx_ok_1",
                    "amount": expected_paise,
                    "currency": "INR",
                    "status": "authorized",
                    "method": "upi",
                    "fee": 0,
                    "tax": 0,
                },
            )
        if method == "POST" and path == "/payments/pay_auth_1/capture":
            return FakeResp(
                200,
                {
                    "id": "pay_auth_1",
                    "order_id": "order_httpx_ok_1",
                    "amount": json_body["amount"],
                    "currency": "INR",
                    "status": "captured",
                    "method": "upi",
                    "fee": 236,
                    "tax": 36,
                },
            )
        return FakeResp(200, {"items": []})

    monkeypatch.setattr(pay_mod, "_razorpay_http_request", fake_http)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        headers = await issue_and_verify_test_token(client, "9812345602", "customer", "Async Rzp Cust")
        created_addr = await client.post(
            "/api/v1/addresses",
            headers=headers,
            json={
                "recipient_name": "Async Rzp Cust",
                "phone": "9812345602",
                "village": "Chatursi",
                "landmark": "Near Temple",
                "latitude": 26.2320,
                "longitude": 85.3620,
                "is_default": True,
            },
        )
        addr_id = created_addr.json()["id"]
        prod_id = (await client.get("/api/v1/stores/str_01/products")).json()[0]["id"]
        order_res = await client.post(
            "/api/v1/orders",
            headers=headers,
            json={
                "store_id": "str_01",
                "delivery_address_id": addr_id,
                "payment_method": "ONLINE",
                "items": [{"product_id": prod_id, "quantity": 1}],
            },
        )
        assert order_res.status_code == 201
        order_id = order_res.json()["id"]
        expected_paise = int(round(order_res.json()["total_amount"] * 100))

        try:
            settings.TESTING = False
            # 1. Invalid customer_id triggers clean single retry without customer_id -> 200
            r1 = await client.post("/api/v1/payments/razorpay/order", headers=headers, json={"order_id": order_id})
            assert r1.status_code == 200, r1.text
            assert r1.json()["razorpay_order_id"] == "order_httpx_ok_1"
            assert r1.json()["customer_id"] is None

            # 2. Verify authorized payment -> async GET + POST /capture -> PAID
            sig = hmac.new(
                settings.RESOLVED_RAZORPAY_KEY_SECRET.encode("utf-8"),
                b"order_httpx_ok_1|pay_auth_1",
                hashlib.sha256,
            ).hexdigest()
            v_res = await client.post(
                "/api/v1/payments/razorpay/verify",
                headers=headers,
                json={
                    "order_id": order_id,
                    "razorpay_order_id": "order_httpx_ok_1",
                    "razorpay_payment_id": "pay_auth_1",
                    "razorpay_signature": sig,
                },
            )
            assert v_res.status_code == 200, v_res.text
            assert v_res.json()["status"] == "SUCCESS"
            assert any(m == "POST" and p == "/payments/pay_auth_1/capture" and b["amount"] == expected_paise for m, p, b in calls)

            # 3. Upstream 400 returns 502 with actual error description instead of generic 503
            order_res2 = await client.post(
                "/api/v1/orders",
                headers=headers,
                json={
                    "store_id": "str_01",
                    "delivery_address_id": addr_id,
                    "payment_method": "ONLINE",
                    "items": [{"product_id": prod_id, "quantity": 1}],
                },
            )
            oid2 = order_res2.json()["id"]
            scenario["mode"] = "bad_amount"
            r_bad = await client.post("/api/v1/payments/razorpay/order", headers=headers, json={"order_id": oid2})
            assert r_bad.status_code == 502
            assert "Amount exceeds maximum" in r_bad.json()["detail"]

            # 4. ReadTimeout returns 503 with explicit timeout message
            scenario["mode"] = "timeout"
            r_to = await client.post("/api/v1/payments/razorpay/order", headers=headers, json={"order_id": oid2})
            assert r_to.status_code == 503
            assert "timed out" in r_to.json()["detail"].lower()
        finally:
            settings.TESTING = orig_testing


@pytest.mark.asyncio
async def test_upi_order_creation_returns_inline_razorpay_order_and_skips_customers(monkeypatch):
    """Single-trip POST /api/v1/orders for UPI_GPAY returns razorpay_* inline and skips POST /customers."""
    import app.api.v1.payments as pay_mod

    orig_testing = settings.TESTING
    calls = []

    class FakeResp:
        def __init__(self, status_code, body, req_id="req_inline_1"):
            self.status_code = status_code
            self._body = body
            self.headers = {"x-razorpay-request-id": req_id}
            self.text = json.dumps(body)

        def json(self):
            return self._body

    async def fake_http(method, path, *, json_body=None, params=None, timeout=None):
        calls.append((method, path, dict(json_body) if json_body else None))
        if method == "POST" and path == "/customers":
            raise AssertionError("UPI_GPAY inline order creation must skip POST /customers")
        if method == "POST" and path == "/orders":
            return FakeResp(200, {"id": "order_inline_upi_1", "amount": json_body["amount"], "currency": "INR"})
        return FakeResp(200, {"items": []})

    monkeypatch.setattr(pay_mod, "_razorpay_http_request", fake_http)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        headers = await issue_and_verify_test_token(client, "9812345603", "customer", "Inline UPI Cust")
        created_addr = await client.post(
            "/api/v1/addresses",
            headers=headers,
            json={
                "recipient_name": "Inline UPI Cust",
                "phone": "9812345603",
                "village": "Chatursi",
                "landmark": "Near Pond",
                "latitude": 26.2320,
                "longitude": 85.3620,
                "is_default": True,
            },
        )
        addr_id = created_addr.json()["id"]
        prod_id = (await client.get("/api/v1/stores/str_01/products")).json()[0]["id"]

        try:
            settings.TESTING = False
            res = await client.post(
                "/api/v1/orders",
                headers=headers,
                json={
                    "store_id": "str_01",
                    "delivery_address_id": addr_id,
                    "payment_method": "UPI_GPAY",
                    "items": [{"product_id": prod_id, "quantity": 1}],
                },
            )
            assert res.status_code == 201, res.text
            data = res.json()
            expected_paise = int(round(data["total_amount"] * 100))
            assert data["razorpay_order_id"] == "order_inline_upi_1"
            assert data["payment_order_id"] == "order_inline_upi_1"
            assert data["razorpay_key_id"] == settings.RESOLVED_RAZORPAY_KEY_ID
            assert data["razorpay_amount_paise"] == expected_paise
            assert data["razorpay_currency"] == "INR"
            assert data["razorpay_customer_id"] is None
            assert calls == [
                (
                    "POST",
                    "/orders",
                    {
                        "amount": expected_paise,
                        "currency": "INR",
                        "receipt": f"rcpt_{data['id'][:8]}",
                        "payment_capture": 1,
                        "notes": {"order_id": data["id"]},
                    },
                )
            ]
        finally:
            settings.TESTING = orig_testing


@pytest.mark.asyncio
async def test_payment_diagnostic_probe_s2s_upi_admin_only_and_secret_free(monkeypatch):
    """?probe_s2s_upi=1 requires admin auth and surfaces S2S UPI status without leaking secrets or payment tokens."""
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        unauth = await client.get("/api/v1/payments/diagnostic?probe_s2s_upi=1")
        assert unauth.status_code == 403

        class FakeAsyncClient:
            def __init__(self, *args, **kwargs):
                pass

            async def __aenter__(self):
                return self

            async def __aexit__(self, *args):
                return False

            async def get(self, url, **kwargs):
                if url.endswith("/v1/orders"):
                    return httpx.Response(200, json={"items": []})
                return httpx.Response(200, json={"items": []})

            async def post(self, url, **kwargs):
                if url.endswith("/v1/orders"):
                    return httpx.Response(200, json={"id": "order_probe_1"})
                if url.endswith("/v1/payments/create/upi"):
                    return httpx.Response(
                        400,
                        headers={"x-razorpay-request-id": "req_s2s_400"},
                        json={
                            "error": {
                                "code": "BAD_REQUEST_ERROR",
                                "description": "S2S API is not enabled for this merchant",
                                "reason": "feature_not_enabled",
                            }
                        },
                    )
                return httpx.Response(404, json={})

        monkeypatch.setattr(httpx, "AsyncClient", FakeAsyncClient)
        res = await client.get(
            "/api/v1/payments/diagnostic?probe_s2s_upi=1",
            headers={"X-Admin-Key": settings.ADMIN_API_KEY},
        )
        assert res.status_code == 200, res.text
        body = res.json()
        assert body["gateway_handshake"] == "authenticated_200"
        probe = body["s2s_upi_probe"]
        assert probe["supported"] is False
        assert probe["order_create_status"] == 200
        assert probe["http_status"] == 400
        assert probe["error_code"] == "BAD_REQUEST_ERROR"
        assert "not enabled" in probe["error_description"]
        assert probe["req_id"] == "req_s2s_400"
        assert settings.RESOLVED_RAZORPAY_KEY_SECRET not in json.dumps(body)
