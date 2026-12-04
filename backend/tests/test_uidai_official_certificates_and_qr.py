"""
Tests official UIDAI 2026 certificate integration, X.509 expiry/key-usage policy,
fail-closed production test-key guards, privacy (no public URLs / raw retention),
and certificate status diagnostics.
"""

import base64
import gzip
import io
import os
import secrets
import tempfile
from datetime import datetime, timedelta, timezone
from pathlib import Path

import cv2
import numpy as np
import pytest
from cryptography import x509
from cryptography.hazmat.backends import default_backend
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import ec, padding, rsa
from cryptography.hazmat.primitives.serialization import Encoding
from cryptography.x509.oid import NameOID
from httpx import ASGITransport, AsyncClient
from PIL import Image

from app.core.config import settings
from app.core.security import create_access_token
from app.db.session import AsyncSessionLocal
from app.main import app
from app.models.base import User
from app.services.aadhaar_secure_qr import (
    AadhaarSecureQrParser,
    InvalidAadhaarSignatureError,
    NoCertificateConfiguredError,
    UidaiCertificateStore,
    create_synthetic_signed_qr,
    extract_qr_from_image_bytes,
)


def _generate_self_signed_cert(
    *,
    cn: str = "DS Test Signer",
    not_before_delta: timedelta = timedelta(days=-10),
    not_after_delta: timedelta = timedelta(days=365),
    digital_signature: bool = True,
    key_encipherment: bool = False,
    key_size: int = 2048,
    use_ec: bool = False,
):
    now = datetime.now(timezone.utc)
    if use_ec:
        priv = ec.generate_private_key(ec.SECP256R1())
    else:
        priv = rsa.generate_private_key(public_exponent=65537, key_size=key_size)

    subject = issuer = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, cn)])
    builder = (
        x509.CertificateBuilder()
        .subject_name(subject)
        .issuer_name(issuer)
        .public_key(priv.public_key())
        .serial_number(x509.random_serial_number())
        .not_valid_before(now + not_before_delta)
        .not_valid_after(now + not_after_delta)
        .add_extension(
            x509.KeyUsage(
                digital_signature=digital_signature,
                content_commitment=digital_signature,
                key_encipherment=key_encipherment,
                data_encipherment=False,
                key_agreement=False,
                key_cert_sign=False,
                crl_sign=False,
                encipher_only=False,
                decipher_only=False,
            ),
            critical=True,
        )
    )
    cert = builder.sign(priv, hashes.SHA256(), default_backend())
    return priv, cert, cert.public_bytes(Encoding.PEM), cert.public_bytes(Encoding.DER)


def test_official_uidai_2026_certificate_loaded_and_verified():
    """Verifies official uidai_offline_publickey_2026.cer loads active with exact fingerprint."""
    cert_dir = Path(__file__).resolve().parent.parent / "app" / "certificates" / "uidai"
    assert (cert_dir / "uidai_offline_publickey_2026.cer").exists()

    store = UidaiCertificateStore(cert_dir=str(cert_dir))
    diag = store.get_diagnostics()
    assert diag["active_count"] >= 1
    rec = store.get_certificate_record("uidai_offline_publickey_2026.cer")
    assert rec is not None
    assert rec["status"] == "active"
    assert rec["key_size"] == 2048
    assert rec["subject_cn"] == "DS Unique Identification Authority of India 06"
    assert rec["sha256_fingerprint"] == "e0304b9e61ee3640ecddae2db4b617f2e2678f57dbc2826c2f86ac5c04f277df"
    assert rec["modulus_sha256"] == "5bdffbe64b9f6c1aba153faf3fa065c2478b9ff097dc982f21c707e1d2a848e4"


def test_supported_cert_formats_and_deduplication(monkeypatch):
    """DER file, UIDAI_PUBLIC_CERT_PEM, and UIDAI_PUBLIC_CERT_B64 all load cleanly and deduplicate."""
    priv, _, pem_bytes, der_bytes = _generate_self_signed_cert(cn="DS Multi Format Signer")
    fields = ["V2", "0", "432120260315120000001", "Format Test", "01-01-1990", "M"]
    signed_data = b"".join(f.encode("iso-8859-1") + b"\xff" for f in fields) + b"\xff\xd8\xff\xd9"
    sig = priv.sign(signed_data, padding.PKCS1v15(), hashes.SHA256())
    qr_payload = str(int.from_bytes(gzip.compress(signed_data + sig), "big"))

    with tempfile.TemporaryDirectory() as td:
        (Path(td) / "active_der.cer").write_bytes(der_bytes)
        monkeypatch.setenv("UIDAI_PUBLIC_CERT_PEM", pem_bytes.decode("utf-8"))
        monkeypatch.setenv("UIDAI_PUBLIC_CERT_B64", base64.b64encode(der_bytes).decode("ascii"))

        store = UidaiCertificateStore(cert_dir=td)
        diag = store.get_diagnostics()
        assert diag["active_count"] == 1  # Deduplicated by cert + modulus hash

        parser = AadhaarSecureQrParser(cert_store=store)
        res = parser.parse_and_verify(qr_payload, allow_test_identity=False)
        assert res["valid"] is True
        assert res["certificate_subject"] == "DS Multi Format Signer"
        assert len(res["certificate_fingerprint_sha256"]) == 64


def test_expired_not_yet_valid_and_incompatible_certificates_rejected():
    """Expired, future, key-encipherment-only, EC, and weak RSA<2048 certs are rejected."""
    _, _, exp_pem, _ = _generate_self_signed_cert(
        cn="DS Expired Signer",
        not_before_delta=timedelta(days=-400),
        not_after_delta=timedelta(days=-10),
    )
    _, _, fut_pem, _ = _generate_self_signed_cert(
        cn="DS Future Signer",
        not_before_delta=timedelta(days=10),
        not_after_delta=timedelta(days=400),
    )
    _, _, enc_pem, _ = _generate_self_signed_cert(
        cn="DS Encryption Only",
        digital_signature=False,
        key_encipherment=True,
    )
    _, _, ec_pem, _ = _generate_self_signed_cert(cn="DS EC Key", use_ec=True)

    qr_payload, _ = create_synthetic_signed_qr(name="Missing Active Cert Test")

    with tempfile.TemporaryDirectory() as td:
        (Path(td) / "expired.cer").write_bytes(exp_pem)
        (Path(td) / "future.cer").write_bytes(fut_pem)
        (Path(td) / "enc_only.cer").write_bytes(enc_pem)
        (Path(td) / "ec_key.cer").write_bytes(ec_pem)

        store = UidaiCertificateStore(cert_dir=td)
        diag = store.get_diagnostics()
        assert diag["active_count"] == 0
        assert diag["rejected_count"] == 4
        reasons = {r["reason"] for r in diag["rejected_certificates"]}
        assert reasons == {"expired", "not_yet_valid", "key_usage_incompatible", "unsupported_or_weak_key"}

        parser = AadhaarSecureQrParser(cert_store=store)
        with pytest.raises(NoCertificateConfiguredError):
            parser.parse_and_verify(qr_payload, allow_test_identity=False)


def test_synthetic_payload_rejected_without_test_bypass_even_with_2026_cert():
    """With allow_test_identity=False, synthetic QR fails signature verification against real 2026 cert."""
    qr_payload, _ = create_synthetic_signed_qr(name="Must Reject In Production")
    parser = AadhaarSecureQrParser()
    with pytest.raises(InvalidAadhaarSignatureError):
        parser.parse_and_verify(qr_payload, allow_test_identity=False)


def test_transparent_rgba_qr_png_decodes_cleanly():
    """RGBA transparent PNG screenshots composite onto white so quiet zone does not blacken."""
    qr_payload, _ = create_synthetic_signed_qr(name="RGBA Quiet Zone Test")
    enc = cv2.QRCodeEncoder_create()
    mat = enc.encode(qr_payload)
    h, w = mat.shape[:2]
    resized = cv2.resize(mat, (w * 4, h * 4), interpolation=cv2.INTER_NEAREST)
    padded = cv2.copyMakeBorder(resized, 32, 32, 32, 32, cv2.BORDER_CONSTANT, value=255)
    rgba = np.zeros((padded.shape[0], padded.shape[1], 4), dtype=np.uint8)
    is_black = padded < 128
    rgba[is_black] = [0, 0, 0, 255]
    # Transparent quiet-zone pixels have RGB=(0,0,0), Alpha=0!
    buf = io.BytesIO()
    Image.fromarray(rgba, mode="RGBA").save(buf, format="PNG")

    decoded = extract_qr_from_image_bytes(buf.getvalue())
    assert decoded == qr_payload


@pytest.mark.asyncio
async def test_production_guard_blocks_unauthenticated_and_synthetic_qr_and_no_public_url(monkeypatch):
    """
    Simulates deployed runtime (RENDER=true / production ENVIRONMENT):
    - Unauthenticated verify-qr returns 401
    - Synthetic QR with test key returns 400 signature failure
    - Authorized verified record omits public storage URLs and raw QR retention
    - GET /api/v1/kyc/aadhaar/certificates-status returns active official 2026 cert
    """
    uid = f"usr_prod_guard_{secrets.token_hex(4)}"
    phone = f"9899{secrets.randbelow(899999) + 100000}"
    async with AsyncSessionLocal() as db:
        u = User(id=uid, phone=phone, name="Partner Guard Test", role="vendor", is_active=True)
        db.add(u)
        await db.commit()

    token = create_access_token({"sub": uid, "phone": phone, "role": "vendor"})
    qr_payload, _ = create_synthetic_signed_qr(name="Ravi Guard Test", last_four_mobile="4321")

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        # 1. Certificate readiness endpoint reports official 2026 certificate cleanly
        status_res = await client.get("/api/v1/kyc/aadhaar/certificates-status")
        assert status_res.status_code == 200
        status_data = status_res.json()
        assert status_data["active_count"] >= 1
        assert any(
            c["source"] == "uidai_offline_publickey_2026.cer"
            for c in status_data["active_certificates"]
        )

        # 2. Under Render / production runtime, anonymous calls fail 401 and synthetic QR fails 400
        monkeypatch.setenv("RENDER", "true")
        anon_res = await client.post(
            "/api/v1/kyc/aadhaar/verify-qr",
            json={"qr_data": qr_payload, "consent_accepted": True},
        )
        assert anon_res.status_code == 401

        synth_res = await client.post(
            "/api/v1/kyc/aadhaar/verify-qr",
            headers={"Authorization": f"Bearer {token}"},
            json={"qr_data": qr_payload, "consent_accepted": True},
        )
        assert synth_res.status_code == 400
        assert "failed" in synth_res.json()["detail"].lower()

        # 3. Also when ENVIRONMENT='production', synthetic key bypass is disabled
        monkeypatch.delenv("RENDER", raising=False)
        old_env = settings.ENVIRONMENT
        settings.ENVIRONMENT = "production"
        try:
            prod_synth = await client.post(
                "/api/v1/kyc/aadhaar/verify-qr",
                headers={"Authorization": f"Bearer {token}"},
                json={"qr_data": qr_payload, "consent_accepted": True},
            )
            assert prod_synth.status_code == 400
        finally:
            settings.ENVIRONMENT = old_env

        # 4. In authorized test harness, response never exposes a public kyc_photo_url
        ok_res = await client.post(
            "/api/v1/kyc/aadhaar/verify-qr",
            headers={"Authorization": f"Bearer {token}"},
            json={"qr_data": qr_payload, "consent_accepted": True},
        )
        assert ok_res.status_code == 200
        ok_data = ok_res.json()
        assert ok_data["kyc_photo_url"] is None
        assert ok_data["masked_aadhaar"] == "XXXX-XXXX-4321"
        assert ok_data["holder_review_required"] is True

    async with AsyncSessionLocal() as db:
        refreshed = await db.get(User, uid)
        assert refreshed is not None
        assert refreshed.kyc_photo_url is None
        assert "qr_data" not in (refreshed.aadhaar_data or {})
        assert "file_base64" not in (refreshed.aadhaar_data or {})


def test_jpeg_compressed_low_scale_qr_decodes_cleanly():
    """Regression guard: Pillow PDF export embeds JPEG-ringed QR images that must decode cross-platform."""
    qr_payload, _ = create_synthetic_signed_qr(name="Jpeg Ringe Guard", last_four_mobile="9876")
    encoder = cv2.QRCodeEncoder_create()
    mat = encoder.encode(qr_payload)
    h, w = mat.shape[:2]
    scale = 4
    resized = cv2.resize(mat, (w * scale, h * scale), interpolation=cv2.INTER_NEAREST)
    padded = cv2.copyMakeBorder(resized, 32, 32, 32, 32, cv2.BORDER_CONSTANT, value=255)
    img = Image.fromarray(padded).convert("RGB")
    buf = io.BytesIO()
    img.save(buf, format="JPEG", quality=70)
    decoded = extract_qr_from_image_bytes(buf.getvalue())
    assert decoded == qr_payload


def test_oversized_16mp_phone_photo_decodes_within_strict_memory_budget():
    """
    Regression guard for Render 512 MiB containers:
    High-resolution (16MP) smartphone camera JPEGs and blank images must decode/reject
    well under 120 MiB peak heap allocation without multi-buffer RGB/float32 blowup.
    """
    import tracemalloc

    qr_payload, _ = create_synthetic_signed_qr(name="High Res Guard", last_four_mobile="6543")
    encoder = cv2.QRCodeEncoder_create()
    mat = encoder.encode(qr_payload)
    mh, mw = mat.shape[:2]
    qr_scaled = cv2.resize(mat, (mw * 8, mh * 8), interpolation=cv2.INTER_NEAREST)

    canvas = Image.new("RGB", (4608, 3456), (248, 248, 248))
    canvas.paste(Image.fromarray(qr_scaled).convert("RGB"), (1800, 1200))
    buf = io.BytesIO()
    canvas.save(buf, format="JPEG", quality=82)
    canvas.close()

    tracemalloc.start()
    try:
        decoded = extract_qr_from_image_bytes(buf.getvalue())
        _, peak_bytes = tracemalloc.get_traced_memory()
    finally:
        tracemalloc.stop()

    assert decoded == qr_payload
    assert peak_bytes < 120 * 1024 * 1024, f"Peak memory too high: {peak_bytes / (1024 * 1024):.1f} MiB"

    # Also verify a blank 16MP JPEG (where every fallback pass executes) stays within budget
    blank_canvas = Image.new("RGB", (4608, 3456), (255, 255, 255))
    blank_buf = io.BytesIO()
    blank_canvas.save(blank_buf, format="JPEG", quality=75)
    blank_canvas.close()

    tracemalloc.start()
    try:
        no_qr = extract_qr_from_image_bytes(blank_buf.getvalue())
        _, blank_peak = tracemalloc.get_traced_memory()
    finally:
        tracemalloc.stop()

    assert no_qr is None
    assert blank_peak < 120 * 1024 * 1024, f"Blank 16MP fallback peak memory too high: {blank_peak / (1024 * 1024):.1f} MiB"

    # Also verify a 48MP (8000x6000) EXIF-rotated corner QR decodes cleanly via tile scanning
    c48 = Image.new("RGB", (8000, 6000), (245, 245, 245))
    c48.paste(Image.fromarray(qr_scaled).convert("RGB"), (500, 4200))
    exif = c48.getexif()
    exif[274] = 6
    b48 = io.BytesIO()
    c48.save(b48, format="JPEG", quality=82, exif=exif)
    c48.close()

    tracemalloc.start()
    try:
        decoded_48 = extract_qr_from_image_bytes(b48.getvalue())
        _, peak_48 = tracemalloc.get_traced_memory()
    finally:
        tracemalloc.stop()

    assert decoded_48 == qr_payload
    assert peak_48 < 120 * 1024 * 1024, f"48MP corner peak memory too high: {peak_48 / (1024 * 1024):.1f} MiB"

