import asyncio
import base64
import io
import secrets
import pytest
from PIL import Image
from httpx import ASGITransport, AsyncClient
from sqlalchemy import select

from app.db.session import AsyncSessionLocal
from app.main import app
from app.models.base import User
from app.services.aadhaar_secure_qr import evaluate_user_onboarding_kyc
from tests.conftest import issue_and_verify_test_token


def _unique_phone() -> str:
    return f"9{secrets.randbelow(900000000) + 100000000}"


def _make_jpeg_b64(color=(40, 140, 90), size=(320, 200)) -> str:
    img = Image.new("RGB", size, color)
    buf = io.BytesIO()
    img.save(buf, format="JPEG", quality=78)
    return base64.b64encode(buf.getvalue()).decode("ascii")


@pytest.mark.asyncio
async def test_manual_upload_without_dob_returns_200_and_passes_onboarding_eligibility():
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as client:
        headers = await issue_and_verify_test_token(client, _unique_phone(), role="vendor")
        me = (await client.get("/api/v1/auth/me", headers=headers)).json()

        res = await client.post(
            "/api/v1/kyc/aadhaar/manual-submit",
            headers=headers,
            json={
                "full_name": "Sunita Devi",
                "aadhaar_front_base64": _make_jpeg_b64((200, 100, 80)),
                "aadhaar_front_file_name": "front.jpg",
                "aadhaar_back_base64": _make_jpeg_b64((80, 120, 200)),
                "aadhaar_back_file_name": "back.jpg",
                "role": "vendor",
                "consent_accepted": True,
            },
        )
        assert res.status_code == 200, res.text
        data = res.json()
        assert data["submitted"] is True
        assert data["status"] == "MANUAL_REVIEW_PENDING"
        assert data["status_code"] == "DOCUMENTS_UPLOADED_PENDING_REVIEW"
        assert data["kyc_status"] == "manual_review_pending"
        assert data["digital_signature_verified"] is False
        assert data["dob"] == ""

        async with AsyncSessionLocal() as db:
            user = (await db.execute(select(User).where(User.id == me["id"]))).scalars().first()
            assert user is not None
            ev = evaluate_user_onboarding_kyc(user)
            assert ev["eligible_for_onboarding"] is True


@pytest.mark.asyncio
async def test_manual_upload_sanitization_timeout_returns_safe_200_not_500(monkeypatch):
    def _slow_sanitize(raw_bytes, file_name=None):
        import time
        time.sleep(10)
        return "data:image/jpeg;base64,AA=="

    async def _raise_timeout(coro, timeout=None):
        if asyncio.iscoroutine(coro):
            coro.close()
        raise asyncio.TimeoutError("simulated timeout")

    monkeypatch.setattr("app.api.v1.kyc.sanitize_kyc_document_to_jpeg_data_url", _slow_sanitize)
    monkeypatch.setattr("app.api.v1.kyc.asyncio.wait_for", _raise_timeout)

    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as client:
        headers = await issue_and_verify_test_token(client, _unique_phone(), role="runner")
        res = await client.post(
            "/api/v1/kyc/aadhaar/manual-submit",
            headers=headers,
            json={
                "full_name": "Ramesh Kumar",
                "aadhaar_front_base64": _make_jpeg_b64(),
                "aadhaar_front_file_name": "front.jpg",
                "aadhaar_back_base64": _make_jpeg_b64(),
                "aadhaar_back_file_name": "back.jpg",
                "role": "runner",
                "consent_accepted": True,
            },
        )
        assert res.status_code == 200, res.text
        data = res.json()
        assert data["submitted"] is True
        assert data["kyc_status"] == "manual_review_pending"
        assert data["status_code"] == "AUTO_VERIFY_TIMEOUT_PENDING_MANUAL"
        assert data["digital_signature_verified"] is False


@pytest.mark.asyncio
async def test_manual_upload_sanitization_exception_returns_safe_200_not_500(monkeypatch):
    def _boom_sanitize(raw_bytes, file_name=None):
        raise RuntimeError("simulated OCR/sanitizer failure")

    monkeypatch.setattr("app.api.v1.kyc.sanitize_kyc_document_to_jpeg_data_url", _boom_sanitize)

    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as client:
        headers = await issue_and_verify_test_token(client, _unique_phone(), role="vendor")
        res = await client.post(
            "/api/v1/kyc/aadhaar/manual-submit",
            headers=headers,
            json={
                "full_name": "Geeta Devi",
                "aadhaar_front_base64": _make_jpeg_b64(),
                "aadhaar_front_file_name": "front.jpg",
                "aadhaar_back_base64": _make_jpeg_b64(),
                "aadhaar_back_file_name": "back.jpg",
                "role": "vendor",
                "consent_accepted": True,
            },
        )
        assert res.status_code == 200, res.text
        data = res.json()
        assert data["submitted"] is True
        assert data["kyc_status"] == "manual_review_pending"
        assert data["status_code"] == "AUTO_VERIFY_ERROR_PENDING_MANUAL"
        assert data["digital_signature_verified"] is False


@pytest.mark.asyncio
async def test_manual_upload_rejects_unsupported_file_type_with_structured_code():
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as client:
        headers = await issue_and_verify_test_token(client, _unique_phone(), role="vendor")
        bad_b64 = base64.b64encode(b"not-an-image-at-all").decode("ascii")
        res = await client.post(
            "/api/v1/kyc/aadhaar/manual-submit",
            headers=headers,
            json={
                "full_name": "Test User",
                "aadhaar_front_base64": bad_b64,
                "aadhaar_front_file_name": "malware.exe",
                "aadhaar_back_base64": _make_jpeg_b64(),
                "aadhaar_back_file_name": "back.jpg",
                "role": "vendor",
                "consent_accepted": True,
            },
        )
        assert res.status_code == 400
        assert "UNSUPPORTED_FILE_TYPE" in res.text


@pytest.mark.asyncio
async def test_manual_upload_still_blocks_minor_dob_if_supplied():
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as client:
        headers = await issue_and_verify_test_token(client, _unique_phone(), role="runner")
        res = await client.post(
            "/api/v1/kyc/aadhaar/manual-submit",
            headers=headers,
            json={
                "full_name": "Minor Applicant",
                "dob": "15-05-2015",
                "aadhaar_front_base64": _make_jpeg_b64(),
                "aadhaar_front_file_name": "front.jpg",
                "aadhaar_back_base64": _make_jpeg_b64(),
                "aadhaar_back_file_name": "back.jpg",
                "role": "runner",
                "consent_accepted": True,
            },
        )
        assert res.status_code == 400
        assert "AGE_UNDER_18" in res.text
