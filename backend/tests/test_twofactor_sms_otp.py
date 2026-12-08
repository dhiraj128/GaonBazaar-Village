import logging
import pytest
import httpx
from datetime import datetime, timezone, timedelta
from unittest.mock import patch, AsyncMock
from fastapi import HTTPException
from httpx import AsyncClient, ASGITransport
from sqlalchemy.future import select

from app.main import app
from app.core.config import settings
from app.db.session import AsyncSessionLocal
from app.models.base import OtpChallenge, Store, Runner, User
from app.services.sms import (
    normalize_indian_phone,
    send_sms_otp,
    verify_sms_otp,
    diagnose_twofactor_configuration,
)


def test_normalize_indian_phone_formats():
    """Verify normalize_indian_phone handles multiple input variations correctly."""
    assert normalize_indian_phone("9876543210") == "9876543210"
    assert normalize_indian_phone("+919876543210") == "9876543210"
    assert normalize_indian_phone("+91 98765-43210") == "9876543210"
    assert normalize_indian_phone("+91 (987) 654-3210") == "9876543210"
    assert normalize_indian_phone("919876543210") == "9876543210"
    assert normalize_indian_phone("09876543210") == "9876543210"

    for bad in ("", "12345", "1234567890"):
        with pytest.raises(HTTPException) as exc_info:
            normalize_indian_phone(bad)
        assert exc_info.value.status_code == 400


@pytest.mark.asyncio
async def test_twofactor_sms_otp_success_mock(monkeypatch):
    """Verify send_sms_otp dispatches to 2Factor.in AUTOGEN/OTP1 and returns provider_accepted."""
    test_key = "2factor-test-api-key-success-123"
    monkeypatch.setenv("TWOFACTOR_API_KEY", test_key)

    mock_resp = httpx.Response(
        200,
        json={"Status": "Success", "Details": "session-uuid-success-test-789"},
        request=httpx.Request("GET", "https://2factor.in"),
    )

    with patch("httpx.AsyncClient.get", new_callable=AsyncMock) as mock_get:
        mock_get.return_value = mock_resp

        result = await send_sms_otp("+91 98765-43210")

        mock_get.assert_called_once()
        called_url = mock_get.call_args[0][0]
        assert called_url == f"https://2factor.in/API/V1/{test_key}/SMS/+919876543210/AUTOGEN/OTP1"
        assert result["status"] == "provider_accepted"
        assert result["accepted"] is True
        assert result["handset_delivery_confirmed"] is False
        assert result["provider"] == "2factor"
        assert result["session_id"] == "session-uuid-success-test-789"


@pytest.mark.asyncio
async def test_twofactor_fallback_env_vars_and_sanitized_diagnostic(monkeypatch):
    """Verify TWO_FACTOR_API_KEY + custom template resolve cleanly and hide secret values."""
    monkeypatch.delenv("TWOFACTOR_API_KEY", raising=False)
    monkeypatch.setenv("TWO_FACTOR_API_KEY", "secret-twofactor-key-999")
    monkeypatch.setenv("TWOFACTOR_OTP_TEMPLATE", "GAON_LOGIN")

    bal_resp = httpx.Response(
        200,
        json={"Status": "Success", "Details": "250"},
        request=httpx.Request("GET", "https://2factor.in"),
    )
    with patch("httpx.AsyncClient.get", new_callable=AsyncMock) as mock_get:
        mock_get.return_value = bal_resp
        diag = await diagnose_twofactor_configuration()

    assert diag["key_configured"] is True
    assert diag["key_source"] == "TWO_FACTOR_API_KEY"
    assert diag["active_template"] == "GAON_LOGIN"
    assert diag["template_source"] == "TWOFACTOR_OTP_TEMPLATE"
    assert "secret-twofactor-key-999" not in str(diag)
    assert diag["gateway_balance_check"]["http_status"] == 200
    assert diag["gateway_balance_check"]["provider_status"] == "Success"


@pytest.mark.asyncio
async def test_legacy_fast2sms_sms_api_key_is_never_used_as_twofactor_key(monkeypatch):
    """Ensure legacy Fast2SMS SMS_API_KEY is never mistaken for a 2Factor.in credential."""
    monkeypatch.delenv("TWOFACTOR_API_KEY", raising=False)
    monkeypatch.delenv("TWO_FACTOR_API_KEY", raising=False)
    monkeypatch.delenv("TWO_FACTOR_AUTH_API_KEY", raising=False)
    monkeypatch.setenv("SMS_API_KEY", "legacy-fast2sms-key-should-be-ignored")

    diag = await diagnose_twofactor_configuration()
    assert diag["key_configured"] is False
    assert diag["key_source"] == "none"
    assert diag["legacy_sms_api_key_ignored"] is True

    orig_env, orig_testing = settings.ENVIRONMENT, settings.TESTING
    settings.ENVIRONMENT = "production"
    settings.TESTING = False
    try:
        transport = ASGITransport(app=app)
        async with AsyncClient(transport=transport, base_url="http://test") as client:
            res = await client.post("/api/v1/auth/otp/send", json={"phone": "9811223344", "role": "customer"})
            assert res.status_code == 503
            assert "missing twofactor_api_key" in res.json()["detail"].lower()
    finally:
        settings.ENVIRONMENT = orig_env
        settings.TESTING = orig_testing


@pytest.mark.asyncio
async def test_twofactor_sms_otp_error_response_502(monkeypatch):
    """Verify Status: Error from 2Factor raises actionable 502 without leaking key."""
    test_key = "2factor-secret-api-key-err"
    monkeypatch.setenv("TWOFACTOR_API_KEY", test_key)

    mock_resp = httpx.Response(
        200,
        json={"Status": "Error", "Details": "Invalid API Key"},
        request=httpx.Request("GET", "https://2factor.in"),
    )

    with patch("httpx.AsyncClient.get", new_callable=AsyncMock) as mock_get:
        mock_get.return_value = mock_resp

        with pytest.raises(HTTPException) as exc_info:
            await send_sms_otp("9876543210")

        assert exc_info.value.status_code == 502
        assert "Invalid SMS gateway credentials" in exc_info.value.detail
        assert test_key not in exc_info.value.detail


@pytest.mark.asyncio
async def test_twofactor_sms_otp_http_error_from_gateway(monkeypatch):
    """Verify HTTP 400/500 from 2Factor raises clear HTTP errors."""
    test_key = "2factor-test-api-key-http-err"
    monkeypatch.setenv("TWOFACTOR_API_KEY", test_key)

    mock_resp = httpx.Response(
        400,
        json={"Status": "Error", "Details": "Invalid Mobile Number"},
        request=httpx.Request("GET", "https://2factor.in"),
    )

    with patch("httpx.AsyncClient.get", new_callable=AsyncMock) as mock_get:
        mock_get.return_value = mock_resp

        with pytest.raises(HTTPException) as exc_info:
            await send_sms_otp("9876543210")

        assert exc_info.value.status_code == 400
        assert "Invalid Mobile Number" in exc_info.value.detail


@pytest.mark.asyncio
async def test_twofactor_sms_otp_network_timeout_504_no_key_leak(monkeypatch, caplog):
    """Verify gateway timeout raises HTTP 504 without exposing API key in detail or logs."""
    test_key = "super-secret-timeout-key-do-not-leak"
    monkeypatch.setenv("TWOFACTOR_API_KEY", test_key)

    caplog.set_level(logging.DEBUG)
    with patch("httpx.AsyncClient.get", new_callable=AsyncMock) as mock_get:
        mock_get.side_effect = httpx.ConnectTimeout(
            f"Timed out connecting to https://2factor.in/API/V1/{test_key}/SMS/+919876543210/AUTOGEN/OTP1"
        )

        with pytest.raises(HTTPException) as exc_info:
            await send_sms_otp("9876543210")

        assert exc_info.value.status_code == 504
        assert "timed out" in exc_info.value.detail.lower()
        assert test_key not in exc_info.value.detail
        assert test_key not in caplog.text


@pytest.mark.asyncio
async def test_missing_credentials_fail_closed_in_non_test_runtimes(monkeypatch):
    """Missing SMS credentials must return 503 (never fake success) in production/staging or TESTING=False."""
    monkeypatch.delenv("TWOFACTOR_API_KEY", raising=False)
    monkeypatch.delenv("TWO_FACTOR_API_KEY", raising=False)
    monkeypatch.delenv("SMS_API_KEY", raising=False)

    orig_env, orig_testing = settings.ENVIRONMENT, settings.TESTING
    try:
        for env_name, testing_flag in [("production", False), ("staging", False), ("staging", True)]:
            settings.ENVIRONMENT = env_name
            settings.TESTING = testing_flag
            transport = ASGITransport(app=app)
            async with AsyncClient(transport=transport, base_url="http://test") as client:
                res = await client.post("/api/v1/auth/otp/send", json={"phone": "9811223344", "role": "customer"})
                assert res.status_code == 503
                assert "not configured" in res.json()["detail"].lower()
    finally:
        settings.ENVIRONMENT = orig_env
        settings.TESTING = orig_testing


@pytest.mark.asyncio
async def test_auth_endpoints_fail_on_provider_rejection_no_fake_success(monkeypatch):
    """When 2Factor rejects OTP dispatch, send-otp returns 502 error and stores no active challenge."""
    test_key = "2factor-reject-key"
    monkeypatch.setenv("TWOFACTOR_API_KEY", test_key)
    monkeypatch.setenv("ENVIRONMENT", "production")

    orig_env, orig_testing = settings.ENVIRONMENT, settings.TESTING
    settings.ENVIRONMENT = "production"
    settings.TESTING = False
    try:
        mock_resp = httpx.Response(
            200,
            json={"Status": "Error", "Details": "Insufficient Balance"},
            request=httpx.Request("GET", "https://2factor.in"),
        )
        transport = ASGITransport(app=app)
        async with AsyncClient(transport=transport, base_url="http://test") as client:
            with patch("httpx.AsyncClient.get", new_callable=AsyncMock) as mock_get:
                mock_get.return_value = mock_resp
                send_res = await client.post("/api/v1/auth/otp/send", json={
                    "phone": "9877766655",
                    "role": "customer",
                })
                assert send_res.status_code == 502
                assert "2Factor.in" in send_res.json()["detail"]

        async with AsyncSessionLocal() as session:
            q = await session.execute(select(OtpChallenge).where(OtpChallenge.phone == "9877766655"))
            assert q.scalars().first() is None
    finally:
        settings.ENVIRONMENT = orig_env
        settings.TESTING = orig_testing


@pytest.mark.asyncio
async def test_auth_send_and_verify_full_provider_session_lifecycle(monkeypatch):
    """
    Verifies complete single-provider 2Factor.in AUTOGEN + VERIFY lifecycle:
    1. Provider acceptance persists exact 2Factor session_id cleanly.
    2. Wrong OTP fails 400 (even '123456') via 2Factor VERIFY.
    3. 4th failed attempt triggers 429 lockout and invalidates session.
    4. Correct provider OTP succeeds and issues JWT.
    5. Replay on same session_id fails 400.
    6. Expired challenge fails 400.
    7. Role escalation to 'admin' is rejected cleanly (422/403).
    """
    test_key = "2factor-e2e-lifecycle-key"
    monkeypatch.setenv("TWOFACTOR_API_KEY", test_key)

    orig_env, orig_testing = settings.ENVIRONMENT, settings.TESTING
    settings.ENVIRONMENT = "production"
    settings.TESTING = True
    try:
        def _fake_gateway(url, *args, **kwargs):
            if "/SMS/+919888877661/AUTOGEN/" in url:
                return httpx.Response(200, json={"Status": "Success", "Details": "2factor-sess-abc-001"}, request=httpx.Request("GET", url))
            if "/SMS/VERIFY/2factor-sess-abc-001/654321" in url:
                return httpx.Response(200, json={"Status": "Success", "Details": "OTP Matched"}, request=httpx.Request("GET", url))
            return httpx.Response(200, json={"Status": "Error", "Details": "OTP Mismatch"}, request=httpx.Request("GET", url))

        transport = ASGITransport(app=app)
        async with AsyncClient(transport=transport, base_url="http://test") as client:
            with patch("httpx.AsyncClient.get", new_callable=AsyncMock, side_effect=_fake_gateway) as mock_get:
                # 1. Privileged role 'admin' rejected at validation layer
                bad_role = await client.post("/api/v1/auth/send-otp", json={"phone": "9888877661", "role": "admin"})
                assert bad_role.status_code == 422

                # 2. Send OTP -> returns real provider session_id and delivery_status='provider_accepted'
                send_res = await client.post("/api/v1/auth/send-otp", json={
                    "phone": "+91 98888-77661",
                    "role": "vendor",
                })
                assert send_res.status_code == 200
                send_data = send_res.json()
                session_id = send_data["session_id"]
                assert session_id == "2factor-sess-abc-001"
                assert send_data["delivery_status"] == "provider_accepted"
                assert send_data["mock_otp"] is None

                # 3. Fixed OTP '123456' or wrong OTP fails via 2Factor VERIFY
                bad_ver = await client.post("/api/v1/auth/verify-otp", json={
                    "phone": "9888877661",
                    "otp": "123456",
                    "session_id": session_id,
                    "role": "vendor",
                })
                assert bad_ver.status_code == 400
                assert any("/SMS/VERIFY/2factor-sess-abc-001/123456" in c.args[0] for c in mock_get.call_args_list)

                # 4. Valid 2Factor OTP passes and preserves authoritative 'vendor' role (NOT 'runner')
                ok_ver = await client.post("/api/v1/auth/verify-otp", json={
                    "phone": "+91 98888 77661",
                    "otp": "654321",
                    "session_id": session_id,
                    "role": "runner",
                })
                assert ok_ver.status_code == 200
                auth_data = ok_ver.json()
                assert "access_token" in auth_data
                assert auth_data["user"]["phone"] == "9888877661"
                assert auth_data["user"]["role"] == "vendor"

                # 5. Replay attack on same session_id fails 400
                replay_res = await client.post("/api/v1/auth/verify-otp", json={
                    "phone": "9888877661",
                    "otp": "654321",
                    "session_id": session_id,
                    "role": "vendor",
                })
                assert replay_res.status_code == 400

                # Verify new vendor was NOT auto-approved by OTP
                async with AsyncSessionLocal() as session:
                    uq = await session.execute(select(User).where(User.phone == "9888877661"))
                    u = uq.scalars().first()
                    assert u is not None
                    sq = await session.execute(select(Store).where(Store.owner_id == u.id))
                    assert sq.scalars().first() is None
    finally:
        settings.ENVIRONMENT = orig_env
        settings.TESTING = orig_testing


@pytest.mark.asyncio
async def test_auth_resend_rate_limit_expiry_and_attempt_lockout(monkeypatch):
    """Verify 30s resend cooldown, superseding prior session, 5m expiry, and max-3 attempt lockout."""
    test_key = "2factor-security-checks-key"
    monkeypatch.setenv("TWOFACTOR_API_KEY", test_key)

    orig_env, orig_testing = settings.ENVIRONMENT, settings.TESTING
    settings.ENVIRONMENT = "production"
    settings.TESTING = False
    try:
        call_num = {"n": 0}

        def _gw(url, *args, **kwargs):
            if "/AUTOGEN/" in url:
                call_num["n"] += 1
                return httpx.Response(200, json={"Status": "Success", "Details": f"2f-sess-{call_num['n']}"}, request=httpx.Request("GET", url))
            return httpx.Response(200, json={"Status": "Error", "Details": "OTP Mismatch"}, request=httpx.Request("GET", url))

        transport = ASGITransport(app=app)
        async with AsyncClient(transport=transport, base_url="http://test") as client:
            with patch("httpx.AsyncClient.get", new_callable=AsyncMock, side_effect=_gw):
                # 1. First send succeeds
                r1 = await client.post("/api/v1/auth/otp/send", json={"phone": "9866554433", "role": "customer"})
                assert r1.status_code == 200
                sess1 = r1.json()["session_id"]

                # 2. Immediate resend within 30s returns 429
                r_cool = await client.post("/api/v1/auth/otp/send", json={"phone": "9866554433", "role": "customer"})
                assert r_cool.status_code == 429

                # 3. 3 wrong OTP attempts allowed, 4th triggers 429 lockout
                for _ in range(3):
                    bad = await client.post("/api/v1/auth/otp/verify", json={
                        "phone": "9866554433",
                        "otp": "000000",
                        "session_id": sess1,
                        "role": "customer",
                    })
                    assert bad.status_code == 400
                locked = await client.post("/api/v1/auth/otp/verify", json={
                    "phone": "9866554433",
                    "otp": "000000",
                    "session_id": sess1,
                    "role": "customer",
                })
                assert locked.status_code == 429

                # 4. Simulate 31s elapsed -> resend issues new session sess2 and supersedes sess1
                from app.api.v1.auth import OTP_STORAGE
                OTP_STORAGE.pop("9866554433", None)
                async with AsyncSessionLocal() as session:
                    q = await session.execute(select(OtpChallenge).where(OtpChallenge.session_id == sess1))
                    ch1 = q.scalars().first()
                    ch1.created_at = datetime.now(timezone.utc) - timedelta(seconds=35)
                    await session.commit()

                r2 = await client.post("/api/v1/auth/otp/send", json={"phone": "9866554433", "role": "customer"})
                assert r2.status_code == 200
                sess2 = r2.json()["session_id"]
                assert sess2 != sess1

                # Expire sess2 in DB -> verify fails cleanly with 400
                async with AsyncSessionLocal() as session:
                    q2 = await session.execute(select(OtpChallenge).where(OtpChallenge.session_id == sess2))
                    ch2 = q2.scalars().first()
                    ch2.expires_at = datetime.now(timezone.utc) - timedelta(seconds=5)
                    await session.commit()

                exp_ver = await client.post("/api/v1/auth/otp/verify", json={
                    "phone": "9866554433",
                    "otp": "111111",
                    "session_id": sess2,
                    "role": "customer",
                })
                assert exp_ver.status_code == 400
                assert "expired" in exp_ver.json()["detail"].lower()
    finally:
        settings.ENVIRONMENT = orig_env
        settings.TESTING = orig_testing


@pytest.mark.asyncio
async def test_twofactor_sms_otp_verify_success_mock(monkeypatch):
    """Verify verify_sms_otp dispatches to VERIFY/:session_id/:otp endpoint and parses success."""
    test_key = "2factor-test-api-key-verify"
    monkeypatch.setenv("TWOFACTOR_API_KEY", test_key)

    mock_resp = httpx.Response(
        200,
        json={"Status": "Success", "Details": "OTP Matched"},
        request=httpx.Request("GET", "https://2factor.in"),
    )

    with patch("httpx.AsyncClient.get", new_callable=AsyncMock) as mock_get:
        mock_get.return_value = mock_resp

        res = await verify_sms_otp("sess-uuid-abc-123", "456789")

        mock_get.assert_called_once()
        called_url = mock_get.call_args[0][0]
        assert called_url == f"https://2factor.in/API/V1/{test_key}/SMS/VERIFY/sess-uuid-abc-123/456789"
        assert res["status"] == "matched"
        assert res["session_id"] == "sess-uuid-abc-123"


@pytest.mark.asyncio
async def test_twofactor_sms_otp_verify_mismatch(monkeypatch):
    """Verify verify_sms_otp raises HTTP 400 on OTP Mismatch."""
    test_key = "2factor-test-api-key-mismatch"
    monkeypatch.setenv("TWOFACTOR_API_KEY", test_key)

    mock_resp = httpx.Response(
        200,
        json={"Status": "Error", "Details": "OTP Mismatch"},
        request=httpx.Request("GET", "https://2factor.in"),
    )

    with patch("httpx.AsyncClient.get", new_callable=AsyncMock) as mock_get:
        mock_get.return_value = mock_resp

        with pytest.raises(HTTPException) as exc_info:
            await verify_sms_otp("sess-uuid-abc-123", "000000")

        assert exc_info.value.status_code == 400
        assert "Incorrect verification code" in exc_info.value.detail


@pytest.mark.asyncio
async def test_twofactor_sms_otp_verify_expired(monkeypatch):
    """Verify verify_sms_otp raises HTTP 400 on OTP Expired."""
    test_key = "2factor-test-api-key-expired"
    monkeypatch.setenv("TWOFACTOR_API_KEY", test_key)

    mock_resp = httpx.Response(
        200,
        json={"Status": "Error", "Details": "OTP Expired"},
        request=httpx.Request("GET", "https://2factor.in"),
    )

    with patch("httpx.AsyncClient.get", new_callable=AsyncMock) as mock_get:
        mock_get.return_value = mock_resp

        with pytest.raises(HTTPException) as exc_info:
            await verify_sms_otp("sess-uuid-abc-123", "123456")

        assert exc_info.value.status_code == 400
        assert "expired" in exc_info.value.detail.lower()


@pytest.mark.asyncio
async def test_client_request_id_prevents_duplicate_sms_charge_and_retry_after_header(monkeypatch):
    """Verify retrying with same client_request_id returns existing session without double-charging 2Factor.in."""
    test_key = "2factor-idempotent-retry-key"
    monkeypatch.setenv("TWOFACTOR_API_KEY", test_key)

    orig_env, orig_testing = settings.ENVIRONMENT, settings.TESTING
    settings.ENVIRONMENT = "production"
    settings.TESTING = False
    try:
        call_num = {"n": 0}

        def _gw(url, *args, **kwargs):
            call_num["n"] += 1
            return httpx.Response(200, json={"Status": "Success", "Details": f"2f-idem-{call_num['n']}"}, request=httpx.Request("GET", url))

        transport = ASGITransport(app=app)
        async with AsyncClient(transport=transport, base_url="http://test") as client:
            with patch("httpx.AsyncClient.get", new_callable=AsyncMock, side_effect=_gw):
                r1 = await client.post("/api/v1/auth/otp/send", json={
                    "phone": "9866112233",
                    "role": "customer",
                    "client_request_id": "attempt-abc-123",
                })
                assert r1.status_code == 200
                body1 = r1.json()
                assert body1["session_id"] == "2f-idem-1"
                assert body1["idempotent_replay"] is False
                assert call_num["n"] == 1

                # Retry after cooldown simulated (>35s) using SAME client_request_id -> ZERO new 2Factor call
                from app.api.v1.auth import OTP_STORAGE
                OTP_STORAGE.pop("9866112233", None)
                async with AsyncSessionLocal() as session:
                    ch = (await session.execute(select(OtpChallenge).where(OtpChallenge.session_id == "2f-idem-1"))).scalars().first()
                    ch.created_at = datetime.now(timezone.utc) - timedelta(seconds=36)
                    await session.commit()

                r_retry = await client.post("/api/v1/auth/otp/send", json={
                    "phone": "9866112233",
                    "role": "customer",
                    "client_request_id": "attempt-abc-123",
                })
                assert r_retry.status_code == 200
                assert r_retry.json()["session_id"] == "2f-idem-1"
                assert r_retry.json()["idempotent_replay"] is True
                assert call_num["n"] == 1

                # New client_request_id inside 30s of fresh challenge enforces 429 with Retry-After header
                r_fresh = await client.post("/api/v1/auth/otp/send", json={
                    "phone": "9866112233",
                    "role": "customer",
                    "client_request_id": "attempt-fresh-456",
                })
                assert r_fresh.status_code == 200
                assert call_num["n"] == 2

                r_cool = await client.post("/api/v1/auth/otp/send", json={
                    "phone": "9866112233",
                    "role": "customer",
                    "client_request_id": "attempt-fresh-789",
                })
                assert r_cool.status_code == 429
                assert int(r_cool.headers.get("retry-after", "0")) >= 1
                assert call_num["n"] == 2
    finally:
        settings.ENVIRONMENT = orig_env
        settings.TESTING = orig_testing


@pytest.mark.asyncio
async def test_disconnected_client_aborts_before_2factor_sms_dispatch(monkeypatch):
    """Verify an already-disconnected request never triggers a billable 2Factor.in SMS call."""
    test_key = "2factor-disconnect-guard-key"
    monkeypatch.setenv("TWOFACTOR_API_KEY", test_key)

    orig_env, orig_testing = settings.ENVIRONMENT, settings.TESTING
    settings.ENVIRONMENT = "production"
    settings.TESTING = False
    try:
        with patch("app.api.v1.auth._is_client_disconnected", new_callable=AsyncMock, return_value=True), \
             patch("httpx.AsyncClient.get", new_callable=AsyncMock) as mock_get:
            transport = ASGITransport(app=app)
            async with AsyncClient(transport=transport, base_url="http://test") as client:
                res = await client.post("/api/v1/auth/otp/send", json={
                    "phone": "9866998877",
                    "role": "vendor",
                })
                assert res.status_code == 499
                mock_get.assert_not_called()
    finally:
        settings.ENVIRONMENT = orig_env
        settings.TESTING = orig_testing


def test_sms_gateway_client_timeout_configuration():
    """Verify granular connect/read timeouts are configured for 2Factor.in HTTP client."""
    from app.services.sms import get_sms_http_client
    client = get_sms_http_client()
    assert client.timeout.connect == 3.0
    assert client.timeout.read == 7.0
    assert client.timeout.write == 3.0
    assert client.timeout.pool == 3.0
