"""Tests extended UIDAI Secure QR format support, privacy-safe diagnostics, and rotating refresh tokens."""
from __future__ import annotations

import base64
import gzip
import io
import logging
import secrets
import zlib

import cv2
import numpy as np
import pytest
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import padding
from httpx import ASGITransport, AsyncClient
from PIL import Image

from app.core.security import create_access_token
from app.db.session import AsyncSessionLocal
from app.main import app
from app.models.base import Runner, User
from app.services.aadhaar_secure_qr import (
    AadhaarSecureQrParser,
    MalformedQrPayloadError,
    UidaiCertificateStore,
    UnsupportedAadhaarFormatError,
    UnsupportedLegacyAadhaarFormatError,
    create_synthetic_signed_qr,
    extract_qr_from_image_bytes,
)


def _signed_synthetic_decompressed_bytes(name: str = "Sita Devi", version: str = "V3") -> bytes:
    store = UidaiCertificateStore.get_default()
    priv_key, _, _ = store.get_or_create_test_identity()
    fields = [
        version,
        "3",
        "548920261204101010001",
        name,
        "12-08-1991",
        "F",
        "W/O: Rajesh Kumar",
        "Muzaffarpur",
        "Near Pond",
        "House 8",
        "Ward 2",
        "843128",
        "Chaturshi SO",
        "Bihar",
        "Station Road",
        "Minapur",
        "Chaturshi",
        "6789",
    ]
    signed_data = b"".join(f.encode("iso-8859-1") + b"\xff" for f in fields)
    sig = priv_key.sign(signed_data, padding.PKCS1v15(), hashes.SHA256())
    return signed_data + sig


def test_secure_qr_supports_b64_camera_raw_bytes_zlib_hex_urlsafe_and_rejects_legacy_xml_clearly(caplog):
    decompressed = _signed_synthetic_decompressed_bytes(name="Anita Kumari", version="V4")
    gz_bytes = gzip.compress(decompressed)
    zlib_bytes = zlib.compress(decompressed)

    parser = AadhaarSecureQrParser()

    # 1. Camera rawBytes transport ('B64:...')
    b64_cam = "B64:" + base64.b64encode(gz_bytes).decode("ascii")
    r_cam = parser.parse_and_verify(b64_cam, allow_test_identity=True)
    assert r_cam["name"] == "Anita Kumari"
    assert r_cam["last_4_digits"] == "6789"
    assert r_cam["signature_verified"] is True

    # 2. URL-safe Base64 zlib payload with leading BOM/whitespace
    urlsafe = "\ufeff " + base64.urlsafe_b64encode(zlib_bytes).decode("ascii").rstrip("=")
    r_urlsafe = parser.parse_and_verify(urlsafe, allow_test_identity=True)
    assert r_urlsafe["name"] == "Anita Kumari"

    # 3. Hex-encoded gzip stream
    r_hex = parser.parse_and_verify(gz_bytes.hex(), allow_test_identity=True)
    assert r_hex["signature_verified"] is True

    # 4. Unsigned legacy XML QR rejected with clear non-opaque reason and zero PII logged
    legacy_xml = (
        '<PrintLetterBarcodeData uid="999988887777" name="Secret Resident" '
        'gender="M" yob="1990" house="42" pc="843128"/>'
    )
    caplog.clear()
    with caplog.at_level(logging.WARNING, logger="gaonbazaar.aadhaar_qr"):
        with pytest.raises(UnsupportedLegacyAadhaarFormatError) as exc_info:
            parser.parse_and_verify(legacy_xml, allow_test_identity=True)
    msg = str(exc_info.value).lower()
    assert "legacy xml" in msg
    assert "digital signature" in msg
    assert "Secret Resident" not in caplog.text
    assert "999988887777" not in caplog.text
    assert "format=legacy_xml_unsigned" in caplog.text

    # 5. Payment UPI / URL QRs rejected with clear diagnostic explanation
    with pytest.raises(UnsupportedAadhaarFormatError) as url_exc:
        parser.parse_and_verify("https://uidai.gov.in/en/my-aadhaar", allow_test_identity=True)
    assert "website" in str(url_exc.value).lower() or "web link" in str(url_exc.value).lower()

    # 6. Corrupted UTF-8 decoded binary from camera suggests Retry Scan / PDF upload
    with pytest.raises(MalformedQrPayloadError) as bin_exc:
        parser.parse_and_verify("\x1f\ufffd\x08binary", allow_test_identity=True)
    assert "retry scan" in str(bin_exc.value).lower()


def test_multi_qr_image_prioritizes_uidai_secure_qr_over_url_qr():
    """When an uploaded card/sheet has both a small URL QR and the large Secure QR, extraction picks Secure QR."""
    qr_payload, _ = create_synthetic_signed_qr(name="Multi QR Partner", last_four_mobile="5544")
    encoder = cv2.QRCodeEncoder_create()

    url_mat = encoder.encode("https://uidai.gov.in/help")
    url_big = cv2.resize(url_mat, (160, 160), interpolation=cv2.INTER_NEAREST)

    sec_mat = encoder.encode(qr_payload)
    sh, sw = sec_mat.shape[:2]
    sec_big = cv2.resize(sec_mat, (sw * 6, sh * 6), interpolation=cv2.INTER_NEAREST)

    canvas_h = max(url_big.shape[0], sec_big.shape[0]) + 120
    canvas_w = url_big.shape[1] + sec_big.shape[1] + 180
    canvas = np.full((canvas_h, canvas_w), 255, dtype=np.uint8)
    canvas[40 : 40 + url_big.shape[0], 40 : 40 + url_big.shape[1]] = url_big
    x_sec = 40 + url_big.shape[1] + 80
    canvas[40 : 40 + sec_big.shape[0], x_sec : x_sec + sec_big.shape[1]] = sec_big

    buf = io.BytesIO()
    Image.fromarray(canvas).convert("RGB").save(buf, format="PNG")
    extracted = extract_qr_from_image_bytes(buf.getvalue())
    assert extracted == qr_payload


@pytest.mark.asyncio
async def test_verify_qr_api_explains_legacy_xml_without_leaking_pii(caplog):
    uid = f"usr_xml_{secrets.token_hex(4)}"
    phone = f"9866{secrets.randbelow(899999) + 100000}"
    async with AsyncSessionLocal() as db:
        db.add(User(id=uid, phone=phone, name="Legacy Holder", role="vendor", is_active=True))
        await db.commit()

    token = create_access_token({"sub": uid, "phone": phone, "role": "vendor"})
    legacy_xml = '<PrintLetterBarcodeData uid="123412341234" name="Private Citizen" pc="843128"/>'

    caplog.clear()
    with caplog.at_level(logging.WARNING, logger="gaonbazaar"):
        async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
            res = await client.post(
                "/api/v1/kyc/aadhaar/verify-qr",
                headers={"Authorization": f"Bearer {token}"},
                json={"qr_data": legacy_xml, "consent_accepted": True},
            )
    assert res.status_code == 400
    detail = res.json()["detail"].lower()
    assert "legacy xml" in detail
    assert "digital signature" in detail
    assert not res.json()["detail"].endswith(")")
    assert "Private Citizen" not in caplog.text
    assert "123412341234" not in caplog.text


@pytest.mark.asyncio
async def test_refresh_token_rotation_revocation_and_runner_schema_columns():
    phone = f"9855{secrets.randbelow(899999) + 100000}"
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        send_res = await client.post("/api/v1/auth/otp/send", json={"phone": phone, "role": "runner"})
        assert send_res.status_code == 200
        sess = send_res.json()["session_id"]

        from app.api.v1.auth import OTP_STORAGE
        otp_code = OTP_STORAGE[phone]["otp"]

        verify_res = await client.post(
            "/api/v1/auth/otp/verify",
            json={"phone": phone, "otp": otp_code, "session_id": sess, "role": "runner", "preferred_language": "en"},
        )
        assert verify_res.status_code == 200
        tokens = verify_res.json()
        access_1 = tokens["access_token"]
        refresh_1 = tokens["refresh_token"]
        assert refresh_1

        # Refresh token itself cannot be used as Bearer API access token
        bad_bearer = await client.get("/api/v1/auth/me", headers={"Authorization": f"Bearer {refresh_1}"})
        assert bad_bearer.status_code == 401

        # Runner /me succeeds cleanly with 200 (never 500 Missing Column) and shows onboarding_submitted=False
        pre_me = await client.get("/api/v1/runner/me", headers={"Authorization": f"Bearer {access_1}"})
        assert pre_me.status_code == 200
        assert pre_me.json()["onboarding_submitted"] is False

        # Authorized refresh rotates tokens cleanly
        ref_res = await client.post("/api/v1/auth/refresh", json={"refresh_token": refresh_1})
        assert ref_res.status_code == 200
        rotated = ref_res.json()
        access_2 = rotated["access_token"]
        refresh_2 = rotated["refresh_token"]
        assert refresh_2 != refresh_1

        # Replaying rotated old refresh token fails 401
        replay_res = await client.post("/api/v1/auth/refresh", json={"refresh_token": refresh_1})
        assert replay_res.status_code == 401

        # Explicit logout revokes both access_2 and refresh_2
        out_res = await client.post(
            "/api/v1/auth/logout",
            headers={"Authorization": f"Bearer {access_2}"},
            json={"refresh_token": refresh_2},
        )
        assert out_res.status_code == 200

        after_out_me = await client.get("/api/v1/auth/me", headers={"Authorization": f"Bearer {access_2}"})
        assert after_out_me.status_code == 401

        after_out_ref = await client.post("/api/v1/auth/refresh", json={"refresh_token": refresh_2})
        assert after_out_ref.status_code == 401


@pytest.mark.asyncio
async def test_runner_motorcycle_registration_and_vehicle_update_require_no_driving_licence():
    suffix = secrets.randbelow(899999) + 100000
    phone = f"9811{suffix}"
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        send_res = await client.post("/api/v1/auth/otp/send", json={"phone": phone, "role": "runner"})
        assert send_res.status_code == 200
        sess = send_res.json()["session_id"]

        from app.api.v1.auth import OTP_STORAGE
        otp_code = OTP_STORAGE[phone]["otp"]

        verify_res = await client.post(
            "/api/v1/auth/otp/verify",
            json={"phone": phone, "otp": otp_code, "session_id": sess, "role": "runner"},
        )
        assert verify_res.status_code == 200
        headers = {"Authorization": f"Bearer {verify_res.json()['access_token']}"}

        # Unverified runner cannot onboard (mandatory Aadhaar Secure QR)
        blocked_onboard = await client.post(
            "/api/v1/runner/onboard",
            headers=headers,
            json={
                "full_name": "Karan Delivery",
                "vehicle_type": "Motorcycle",
                "vehicle_number": "BR-06-XY-4321",
                "service_area_latitude": 26.2230,
                "service_area_longitude": 85.3520,
                "service_area_village": "Chaturshi",
                "service_area_district": "Muzaffarpur",
                "payout_method": "upi",
                "upi_id": f"karan{suffix}@oksbi",
            },
        )
        assert blocked_onboard.status_code == 400

        from tests.conftest import verify_test_partner_aadhaar
        await verify_test_partner_aadhaar(client, headers, name="Karan Delivery")

        onboard_res = await client.post(
            "/api/v1/runner/onboard",
            headers=headers,
            json={
                "full_name": "Karan Delivery",
                "vehicle_type": "Motorcycle",
                "vehicle_number": "BR-06-XY-4321",
                "service_area_latitude": 26.2230,
                "service_area_longitude": 85.3520,
                "service_area_village": "Chaturshi",
                "service_area_district": "Muzaffarpur",
                "payout_method": "upi",
                "upi_id": f"karan{suffix}@oksbi",
            },
        )
        assert onboard_res.status_code == 200
        body = onboard_res.json()
        assert body["vehicle_type"] == "Motorcycle"
        assert body["vehicle_number"] == "BR-06-XY-4321"
        assert "dl_number" not in body

        upd_res = await client.post(
            "/api/v1/runner/update-vehicle",
            headers=headers,
            json={"vehicle_type": "Scooter", "vehicle_number": "BR-06-AB-9999"},
        )
        assert upd_res.status_code == 200
        assert upd_res.json()["vehicle_type"] == "Scooter"


def test_v2_without_mobile_last_four_delimiter_and_over_4300_digit_base10_payload():
    """Real V2 Secure QRs start JPEG/JP2 directly after vtc without mobile_last_four, and large photo QRs exceed 4300 decimal digits."""
    store = UidaiCertificateStore.get_default()
    priv_key, _, _ = store.get_or_create_test_identity()
    parser = AadhaarSecureQrParser()

    # 1. V2 payload with 17 fields ending at vtc + raw JPEG starting immediately (no mobile_last_four 0xFF field)
    v2_fields = [
        "V2", "3", "774120250101120000001", "Meera Devi", "04-04-1989", "F",
        "W/O: Mohan Sah", "Muzaffarpur", "Near Mandir", "14", "Ward 3", "843128",
        "Chaturshi SO", "Bihar", "Main Road", "Minapur", "Chaturshi",
    ]
    jpeg_header_with_ff = b"\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x01\x00`\x00`\x00\x00\xff\xdb\x00C\x00\xff\xd9"
    email_hash = b"\xaa" * 32
    mobile_hash = b"\xbb" * 32
    v2_signed = b"".join(f.encode("iso-8859-1") + b"\xff" for f in v2_fields) + jpeg_header_with_ff + email_hash + mobile_hash
    v2_sig = priv_key.sign(v2_signed, padding.PKCS1v15(), hashes.SHA256())
    v2_qr = str(int.from_bytes(gzip.compress(v2_signed + v2_sig), "big"))

    res_v2 = parser.parse_and_verify(v2_qr, allow_test_identity=True)
    assert res_v2["valid"] is True
    assert res_v2["name"] == "Meera Devi"
    assert res_v2["last_4_digits"] == "7741"
    assert res_v2["photo_base64"] is not None
    assert res_v2["photo_base64"].startswith("data:image/jpeg;base64,")

    # 2. Large high-entropy photo payload whose Base-10 decimal integer string exceeds Python's 4300-digit default limit
    import sys
    noisy_photo = b"\xff\xd8\xff" + secrets.token_bytes(2200) + b"\xff\xd9"
    large_signed = b"".join(f.encode("iso-8859-1") + b"\xff" for f in v2_fields) + noisy_photo
    large_sig = priv_key.sign(large_signed, padding.PKCS1v15(), hashes.SHA256())
    prev_limit = sys.get_int_max_str_digits()
    sys.set_int_max_str_digits(0)
    try:
        large_qr = str(int.from_bytes(gzip.compress(large_signed + large_sig), "big"))
    finally:
        sys.set_int_max_str_digits(prev_limit)
    assert len(large_qr) > 4300

    res_large = parser.parse_and_verify(large_qr, allow_test_identity=True)
    assert res_large["valid"] is True
    assert res_large["name"] == "Meera Devi"

    # 3. Legacy unsigned XML error clearly tells user to scan Secure QR or upload newly downloaded e-Aadhaar PDF (no manual option copy)
    with pytest.raises(UnsupportedLegacyAadhaarFormatError) as xml_exc:
        parser.parse_and_verify('<PrintLetterBarcodeData uid="123412341234" name="Old QR"/>', allow_test_identity=True)
    msg = str(xml_exc.value).lower()
    assert "other identity verification options" not in msg
    assert "newly downloaded e-aadhaar pdf" in msg
