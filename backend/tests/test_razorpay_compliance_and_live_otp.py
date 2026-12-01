import pytest
import httpx
from unittest.mock import patch, AsyncMock
from httpx import AsyncClient, ASGITransport
from app.main import app
from app.core.config import settings


@pytest.mark.asyncio
async def test_no_compliance_backdoor_in_staging_or_production(monkeypatch):
    """
    Ensure 9999999999 has zero special bypass channel and fixed OTP '123456' is rejected
    in staging and production environments.
    """
    monkeypatch.setenv("TWOFACTOR_API_KEY", "test-2f-prod-check")
    orig_env, orig_testing = settings.ENVIRONMENT, settings.TESTING
    try:
        for idx, env_name in enumerate(("staging", "production"), start=1):
            settings.ENVIRONMENT = env_name
            settings.TESTING = False
            phone_num = f"999999999{idx}"

            def _mock_gw(url, *args, **kwargs):
                if "/AUTOGEN/" in url:
                    return httpx.Response(200, json={"Status": "Success", "Details": f"live-sess-{idx}"}, request=httpx.Request("GET", url))
                return httpx.Response(200, json={"Status": "Error", "Details": "OTP Mismatch"}, request=httpx.Request("GET", url))

            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                with patch("httpx.AsyncClient.get", new_callable=AsyncMock, side_effect=_mock_gw):
                    send_res = await client.post("/api/v1/auth/otp/send", json={
                        "phone": phone_num,
                        "role": "customer",
                    })
                    assert send_res.status_code == 200
                    send_data = send_res.json()
                    assert send_data["delivery_channel"] == "sms"
                    assert send_data["delivery_status"] == "provider_accepted"

                    bad_verify = await client.post("/api/v1/auth/otp/verify", json={
                        "phone": phone_num,
                        "otp": "123456",
                        "session_id": send_data["session_id"],
                        "role": "customer",
                    })
                    assert bad_verify.status_code == 400
    finally:
        settings.ENVIRONMENT = orig_env
        settings.TESTING = orig_testing


@pytest.mark.asyncio
async def test_universal_live_otp_for_unregistered_number():
    """
    Test that new unregistered 10-digit Indian mobile numbers (e.g. 9812345678)
    can request an OTP challenge in isolated test mode without whitelist blocking.
    """
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        send_res = await client.post("/api/v1/auth/otp/send", json={
            "phone": "9812345678",
            "role": "customer",
        })
        assert send_res.status_code == 200
        send_data = send_res.json()
        assert send_data["delivery_channel"] == "sms"
        assert "session_id" in send_data
