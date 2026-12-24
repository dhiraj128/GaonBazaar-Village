import hashlib
import hmac
import json
import httpx
import pytest
from httpx import ASGITransport, AsyncClient
from sqlalchemy import select

from app.main import app
from app.core.config import settings
from app.db.session import AsyncSessionLocal
from app.models.base import Order
from tests.conftest import issue_and_verify_test_token


async def _create_online_test_order(client: AsyncClient, headers: dict, payment_method: str = "UPI_GPAY") -> tuple[str, int]:
    addr_res = await client.get("/api/v1/addresses", headers=headers)
    if not addr_res.json():
        created_addr = await client.post(
            "/api/v1/addresses",
            headers=headers,
            json={
                "recipient_name": "S2S Cust",
                "phone": "9812345690",
                "village": "Chatursi",
                "landmark": "Near School",
                "latitude": 26.2320,
                "longitude": 85.3620,
                "is_default": True,
            },
        )
        assert created_addr.status_code == 201, created_addr.text
        addr_id = created_addr.json()["id"]
    else:
        addr_id = addr_res.json()[0]["id"]

    prod_res = await client.get("/api/v1/stores/str_01/products")
    assert prod_res.status_code == 200
    prod_id = prod_res.json()[0]["id"]
    res = await client.post(
        "/api/v1/orders",
        headers=headers,
        json={
            "store_id": "str_01",
            "delivery_address_id": addr_id,
            "payment_method": payment_method,
            "items": [{"product_id": prod_id, "quantity": 1}],
        },
    )
    assert res.status_code == 201, res.text
    data = res.json()
    return data["id"], int(round(float(data["total_amount"]) * 100))


@pytest.mark.asyncio
async def test_s2s_json_v2_disabled_by_default_returns_409():
    """Never fakes S2S activation: default flag False reports capability False and returns 409."""
    orig = settings.RAZORPAY_S2S_JSON_V2_ENABLED
    settings.RAZORPAY_S2S_JSON_V2_ENABLED = False
    try:
        async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
            caps = await client.get("/api/v1/payments/capabilities")
            assert caps.status_code == 200
            assert caps.json()["s2s_json_v2_enabled"] is False

            headers = await issue_and_verify_test_token(client, "9812345690", "customer", "S2S Off Cust")
            oid, _ = await _create_online_test_order(client, headers, "UPI_GPAY")

            r_upi = await client.post("/api/v1/payments/s2s/upi-intent", headers=headers, json={"order_id": oid})
            assert r_upi.status_code == 409
            assert "S2S_JSON_V2_NOT_ENABLED" in r_upi.text

            r_nb = await client.post("/api/v1/payments/s2s/netbanking", headers=headers, json={"order_id": oid, "bank_code": "SBIN"})
            assert r_nb.status_code == 409
            assert "S2S_JSON_V2_NOT_ENABLED" in r_nb.text
    finally:
        settings.RAZORPAY_S2S_JSON_V2_ENABLED = orig


@pytest.mark.asyncio
async def test_diagnostic_probe_s2s_v2_checks_all_three_endpoints(monkeypatch):
    """?probe_s2s_v2=1 checks legacy /create/upi, V2 /create/json UPI, and V2 /create/json Netbanking SBIN."""
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        denied = await client.get("/api/v1/payments/diagnostic?probe_s2s_v2=1")
        assert denied.status_code == 403

        class FakeClient:
            def __init__(self, *args, **kwargs):
                pass

            async def __aenter__(self):
                return self

            async def __aexit__(self, *args):
                return False

            async def get(self, url, **kwargs):
                return httpx.Response(200, json={"items": []})

            async def post(self, url, json=None, **kwargs):
                if url.endswith("/v1/orders"):
                    return httpx.Response(200, json={"id": "order_v2_probe_1"})
                if url.endswith("/v1/payments/create/upi"):
                    return httpx.Response(
                        400,
                        headers={"x-razorpay-request-id": "req_v1_upi"},
                        json={"error": {"code": "BAD_REQUEST_ERROR", "description": "UPI S2S disabled"}},
                    )
                if url.endswith("/v1/payments/create/json") and (json or {}).get("method") == "upi":
                    return httpx.Response(
                        200,
                        headers={"x-razorpay-request-id": "req_v2_upi"},
                        json={
                            "razorpay_payment_id": "pay_v2_u1",
                            "next": [
                                {"action": "intent", "url": "upi://pay?pa=rzp@icici&am=1"},
                                {"action": "poll", "url": "https://api.razorpay.com/v1/payments/pay_v2_u1"},
                            ],
                        },
                    )
                if url.endswith("/v1/payments/create/json") and (json or {}).get("method") == "netbanking":
                    return httpx.Response(
                        200,
                        headers={"x-razorpay-request-id": "req_v2_nb"},
                        json={
                            "razorpay_payment_id": "pay_v2_nb1",
                            "next": [
                                {"action": "redirect", "url": "https://api.razorpay.com/v1/payments/pay_v2_nb1/authorize"},
                            ],
                        },
                    )
                return httpx.Response(404, json={})

        monkeypatch.setattr(httpx, "AsyncClient", FakeClient)
        res = await client.get(
            "/api/v1/payments/diagnostic?probe_s2s_v2=1",
            headers={"X-Admin-Key": settings.ADMIN_API_KEY},
        )
        assert res.status_code == 200, res.text
        probe = res.json()["s2s_upi_probe"]
        assert probe["v2_json_upi_intent"]["supported"] is True
        assert probe["v2_json_upi_intent"]["next_actions"] == ["intent", "poll"]
        assert probe["v2_json_upi_intent"]["has_poll_url"] is True
        assert probe["v2_json_netbanking_sbin"]["supported"] is True
        assert probe["v2_json_netbanking_sbin"]["next_actions"] == ["redirect"]
        assert probe["v2_fully_supported"] is True
        assert settings.RESOLVED_RAZORPAY_KEY_SECRET not in json.dumps(res.json())


@pytest.mark.asyncio
async def test_s2s_upi_intent_ssrf_guard_poll_and_netbanking_hmac_callback(monkeypatch):
    """Full S2S JSON V2 security flow: dynamic intent/poll URLs, SSRF guard, SBIN bank check, HMAC callback, server reconciliation."""
    import app.api.v1.payments as pay_mod

    orig_flag = settings.RAZORPAY_S2S_JSON_V2_ENABLED
    settings.RAZORPAY_S2S_JSON_V2_ENABLED = True
    state = {"poll_status": "created", "amount_paise": 0, "rzp_oid": "", "nb_status": "created"}

    async def fake_rzp_http(method, path, *, json_body=None, params=None, timeout=None):
        if method == "POST" and path == "/orders":
            state["rzp_oid"] = "order_s2s_live_mock"
            return httpx.Response(200, json={"id": state["rzp_oid"], "amount": json_body["amount"], "currency": "INR"})
        if method == "POST" and path == "/payments/create/json":
            if json_body.get("method") == "upi":
                if json_body.get("upi", {}).get("flow") == "intent":
                    return httpx.Response(
                        200,
                        json={
                            "razorpay_payment_id": "pay_s2s_upi_1",
                            "next": [
                                {"action": "intent", "url": "upi://pay?pa=rzp@ok&pn=ApnaGaonBazaar&am=1"},
                                {"action": "poll", "url": "https://api.razorpay.com/v1/payments/pay_s2s_upi_1"},
                            ],
                        },
                    )
            if json_body.get("method") == "netbanking":
                assert json_body["bank"] == "SBIN"
                return httpx.Response(
                    200,
                    json={
                        "razorpay_payment_id": "pay_S2sNb1",
                        "next": [
                            {"action": "redirect", "url": "https://api.razorpay.com/v1/payments/pay_S2sNb1/authorize"},
                        ],
                    },
                )
        if method == "GET" and path == "/payments/pay_s2s_upi_1":
            return httpx.Response(
                200,
                json={
                    "id": "pay_s2s_upi_1",
                    "order_id": state["rzp_oid"],
                    "amount": state["amount_paise"],
                    "currency": "INR",
                    "status": state["poll_status"],
                    "method": "upi",
                },
            )
        if method == "GET" and path == "/payments/pay_S2sNb1":
            return httpx.Response(
                200,
                json={
                    "id": "pay_S2sNb1",
                    "order_id": state.get("nb_rzp_oid", "order_s2s_live_mock"),
                    "amount": state["amount_paise"],
                    "currency": "INR",
                    "status": state["nb_status"],
                    "method": "netbanking",
                },
            )
        return httpx.Response(200, json={"items": []})

    monkeypatch.setattr(pay_mod, "_razorpay_http_request", fake_rzp_http)
    monkeypatch.setattr(pay_mod, "is_razorpay_configured", lambda: True)
    try:
        assert pay_mod._is_safe_razorpay_poll_url("https://api.razorpay.com/v1/payments/pay_123") is True
        assert pay_mod._is_safe_razorpay_poll_url("https://evil.example.com/v1/payments/pay_123") is False
        assert pay_mod._is_safe_razorpay_poll_url("http://api.razorpay.com/v1/payments/pay_123") is False

        async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
            headers = await issue_and_verify_test_token(client, "9812345691", "customer", "S2S Live Sim")
            oid, amt = await _create_online_test_order(client, headers, "UPI_GPAY")
            state["amount_paise"] = amt

            # 1. Initiate S2S UPI Intent -> stays PENDING_VERIFICATION (NOT PAID!)
            r_upi = await client.post("/api/v1/payments/s2s/upi-intent", headers=headers, json={"order_id": oid})
            assert r_upi.status_code == 200, r_upi.text
            state["rzp_oid"] = r_upi.json()["razorpay_order_id"]
            assert r_upi.json()["intent_url"].startswith("upi://pay?")
            assert r_upi.json()["poll_available"] is True

            # 2. Poll before capture -> still NOT PAID
            st1 = await client.get(f"/api/v1/payments/upi-status/{oid}", headers=headers)
            assert st1.status_code == 200
            assert st1.json()["payment_status"] != "PAID"

            # 3. Poll after authoritative Razorpay capture -> transitions atomically to PAID
            state["poll_status"] = "captured"
            st2 = await client.get(f"/api/v1/payments/upi-status/{oid}", headers=headers)
            assert st2.status_code == 200
            assert st2.json()["payment_status"] == "PAID"

            # 4. Netbanking rejects unsupported bank code cleanly
            oid_nb, amt_nb = await _create_online_test_order(client, headers, "NETBANKING")
            state["amount_paise"] = amt_nb
            bad_nb = await client.post("/api/v1/payments/s2s/netbanking", headers=headers, json={"order_id": oid_nb, "bank_code": "FAKEBANK"})
            assert bad_nb.status_code == 400

            # 5. Netbanking SBIN returns dynamic redirect URL
            good_nb = await client.post("/api/v1/payments/s2s/netbanking", headers=headers, json={"order_id": oid_nb, "bank_code": "SBIN"})
            assert good_nb.status_code == 200, good_nb.text
            nb_rzp_oid = good_nb.json()["razorpay_order_id"]
            assert good_nb.json()["redirect_url"].startswith("https://api.razorpay.com/v1/payments/")

            # 6. Callback with tampered HMAC signature MUST NOT mark PAID
            bad_cb = await client.post(
                f"/api/v1/payments/s2s/callback?order_id={oid_nb}",
                data={
                    "razorpay_payment_id": "pay_S2sNb1",
                    "razorpay_order_id": nb_rzp_oid,
                    "razorpay_signature": "bad_sig",
                },
            )
            assert bad_cb.status_code == 200
            assert "Payment FAILED" in bad_cb.text
            async with AsyncSessionLocal() as db:
                row = (await db.execute(select(Order).where(Order.id == oid_nb))).scalars().first()
                assert row.payment_status != "PAID"

            # 7. Callback with mismatched razorpay_order_id MUST return FAILED
            mismatch_cb = await client.post(
                f"/api/v1/payments/s2s/callback?order_id={oid_nb}",
                data={
                    "razorpay_payment_id": "pay_S2sNb1",
                    "razorpay_order_id": "order_wrong_999",
                    "razorpay_signature": "bad_sig",
                },
            )
            assert mismatch_cb.status_code == 200
            assert "Payment FAILED" in mismatch_cb.text

            # 8. Callback with valid HMAC signature + captured server reconciliation confirms PAID and deep-links back
            state["nb_status"] = "captured"
            state["nb_rzp_oid"] = nb_rzp_oid
            valid_sig = hmac.new(
                settings.RESOLVED_RAZORPAY_KEY_SECRET.encode("utf-8"),
                f"{nb_rzp_oid}|pay_S2sNb1".encode("utf-8"),
                hashlib.sha256,
            ).hexdigest()
            ok_cb = await client.post(
                f"/api/v1/payments/s2s/callback?order_id={oid_nb}",
                data={
                    "razorpay_payment_id": "pay_S2sNb1",
                    "razorpay_order_id": nb_rzp_oid,
                    "razorpay_signature": valid_sig,
                },
            )
            assert ok_cb.status_code == 200
            assert "Payment PAID" in ok_cb.text
            assert "apnagaonbazaar://payment-result" in ok_cb.text
    finally:
        settings.RAZORPAY_S2S_JSON_V2_ENABLED = orig_flag
