import asyncio
import base64
import datetime
import io
import struct
import time
import tracemalloc
import zipfile
import zlib
from pathlib import Path
from unittest.mock import AsyncMock, patch

import cv2
import httpx
import lxml.etree as LET
import numpy as np
import pytest
import zxingcpp
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.x509.oid import NameOID
from httpx import ASGITransport, AsyncClient
from PIL import Image, ImageDraw, ImageFilter
from signxml import XMLSigner, methods
from signxml.algorithms import CanonicalizationMethod, DigestAlgorithm, SignatureMethod

from app.core.config import settings
from app.core.security import create_access_token
from app.db.session import AsyncSessionLocal
from app.main import app
from app.models.base import OtpChallenge, User
from app.services.aadhaar_secure_qr import (
    AadhaarSecureQrParser,
    EncryptedOfflineXmlError,
    InvalidAadhaarSignatureError,
    UidaiCertificateStore,
    UnsupportedLegacyAadhaarFormatError,
    create_synthetic_signed_qr,
    extract_qr_from_image_bytes,
    extract_qr_from_pdf_bytes,
)


class _TestAllowSha1Signer(XMLSigner):
    """Test-only helper to generate legacy UIDAI RSA-SHA1 Offline XML vectors alongside RSA-SHA256."""

    def check_deprecated_methods(self):
        return None


def _build_zipcrypto_encrypted_zip(filename: str, data: bytes, password: str) -> bytes:
    """Builds a standard PKZIP ZipCrypto-encrypted ZIP archive decodable by Python stdlib zipfile."""
    crc = zlib.crc32(data) & 0xFFFFFFFF

    keys = [0x12345678, 0x23456789, 0x34567890]

    def _crc32_byte(c: int, b: int) -> int:
        return (zlib.crc32(bytes([(c ^ b) & 0xFF]), c ^ 0xFFFFFFFF) ^ 0xFFFFFFFF) & 0xFFFFFFFF

    # Standard PKZIP CRC table update matching Info-ZIP spec
    crc_table = []
    for n in range(256):
        c = n
        for _ in range(8):
            c = (0xEDB88320 ^ (c >> 1)) if (c & 1) else (c >> 1)
        crc_table.append(c)

    def _update_keys(byte_val: int):
        keys[0] = ((keys[0] >> 8) ^ crc_table[(keys[0] ^ byte_val) & 0xFF]) & 0xFFFFFFFF
        keys[1] = (keys[1] + (keys[0] & 0xFF)) & 0xFFFFFFFF
        keys[1] = (keys[1] * 134775813 + 1) & 0xFFFFFFFF
        keys[2] = ((keys[2] >> 8) ^ crc_table[(keys[2] ^ ((keys[1] >> 24) & 0xFF)) & 0xFF]) & 0xFFFFFFFF

    def _decrypt_byte() -> int:
        temp = (keys[2] | 2) & 0xFFFF
        return ((temp * (temp ^ 1)) >> 8) & 0xFF

    for ch in password.encode("utf-8"):
        _update_keys(ch)

    header = bytearray(b"\x11\x22\x33\x44\x55\x66\x77\x88\x99\xaa\xbb") + bytes([(crc >> 24) & 0xFF])
    encrypted = bytearray()
    for b in bytes(header) + data:
        t = _decrypt_byte()
        encrypted.append(b ^ t)
        _update_keys(b)

    fname_b = filename.encode("utf-8")
    comp_size = len(encrypted)
    uncomp_size = len(data)
    flags = 0x0001  # encrypted flag bit

    local_hdr = struct.pack(
        "<IHHHHHIIIHH",
        0x04034B50,
        20,
        flags,
        0,  # stored
        0,
        0,
        crc,
        comp_size,
        uncomp_size,
        len(fname_b),
        0,
    ) + fname_b

    cd_offset = len(local_hdr) + comp_size
    central_hdr = struct.pack(
        "<IHHHHHHIIIHHHHHII",
        0x02014B50,
        20,
        20,
        flags,
        0,
        0,
        0,
        crc,
        comp_size,
        uncomp_size,
        len(fname_b),
        0,
        0,
        0,
        0,
        0,
        0,
    ) + fname_b
    eocd = struct.pack(
        "<IHHHHIIH",
        0x06054B50,
        0,
        0,
        1,
        1,
        len(central_hdr),
        cd_offset,
        0,
    )
    return local_hdr + bytes(encrypted) + central_hdr + eocd


def _sign_offline_ekyc_xml_sha1(raw: bytes, key: rsa.RSAPrivateKey, cert: x509.Certificate) -> bytes:
    """Builds a standard enveloped XML-DSig RSA-SHA1 vector directly using cryptography
    so tests work on signxml 4.x+ (which blocks SHA-1 inside XMLSigner.sign())."""
    import base64
    import hashlib
    from cryptography.hazmat.primitives import hashes
    from cryptography.hazmat.primitives.asymmetric import padding

    root = LET.fromstring(raw)
    doc_c14n = LET.tostring(root, method="c14n", exclusive=False, with_comments=False)
    digest_b64 = base64.b64encode(hashlib.sha1(doc_c14n).digest()).decode("ascii")
    cert_b64 = base64.b64encode(cert.public_bytes(serialization.Encoding.DER)).decode("ascii")
    ds = "http://www.w3.org/2000/09/xmldsig#"
    signed_info_xml = (
        f'<SignedInfo xmlns="{ds}">'
        '<CanonicalizationMethod Algorithm="http://www.w3.org/TR/2001/REC-xml-c14n-20010315"/>'
        '<SignatureMethod Algorithm="http://www.w3.org/2000/09/xmldsig#rsa-sha1"/>'
        '<Reference URI="">'
        '<Transforms>'
        '<Transform Algorithm="http://www.w3.org/2000/09/xmldsig#enveloped-signature"/>'
        '</Transforms>'
        '<DigestMethod Algorithm="http://www.w3.org/2000/09/xmldsig#sha1"/>'
        f'<DigestValue>{digest_b64}</DigestValue>'
        '</Reference>'
        '</SignedInfo>'
    ).encode("utf-8")
    si_c14n = LET.tostring(LET.fromstring(signed_info_xml), method="c14n", exclusive=False, with_comments=False)
    sig_bytes = key.sign(si_c14n, padding.PKCS1v15(), hashes.SHA1())
    sig_b64 = base64.b64encode(sig_bytes).decode("ascii")
    sig_el = LET.fromstring(
        f'<Signature xmlns="{ds}">'
        + signed_info_xml.decode("utf-8")
        + f'<SignatureValue>{sig_b64}</SignatureValue>'
        + f'<KeyInfo><X509Data><X509Certificate>{cert_b64}</X509Certificate></X509Data></KeyInfo>'
        + '</Signature>'
    )
    root.append(sig_el)
    return LET.tostring(root, xml_declaration=True, encoding="UTF-8")


def _sign_offline_ekyc_xml(
    *,
    key: rsa.RSAPrivateKey,
    cert: x509.Certificate,
    name: str = "Sita Devi",
    reference_id: str = "4321202604011000001",
    sha1: bool = False,
) -> bytes:
    raw = (
        f'<OfflinePaperlessKyc referenceId="{reference_id}">'
        f'<UidData>'
        f'<Poi name="{name}" dob="01-01-1990" gender="F"/>'
        f'<Poa careof="W/O Mohan Sah" house="18" street="Bazaar Road" landmark="Temple" '
        f'loc="Ward 4" vtc="Rampur" subdist="Minapur" dist="Muzaffarpur" state="Bihar" pc="843128"/>'
        f'</UidData></OfflinePaperlessKyc>'
    ).encode("utf-8")
    if sha1:
        return _sign_offline_ekyc_xml_sha1(raw, key, cert)
    cert_pem = cert.public_bytes(serialization.Encoding.PEM).decode("utf-8")
    signer = XMLSigner(
        method=methods.enveloped,
        signature_algorithm=SignatureMethod.RSA_SHA256,
        digest_algorithm=DigestAlgorithm.SHA256,
    )
    signed_root = signer.sign(LET.fromstring(raw), key=key, cert=cert_pem)
    return LET.tostring(signed_root, xml_declaration=True, encoding="UTF-8")


def _build_vector_qr_pdf(payload: str) -> bytes:
    """Constructs a PDF where the QR is drawn exclusively with vector rectangles (no embedded bitmap)."""
    bc = zxingcpp.create_barcode(payload, zxingcpp.BarcodeFormat.QRCode, ec_level="L")
    qr_bits = np.asarray(zxingcpp.write_barcode_to_image(bc, scale=1, add_quiet_zones=False)) < 128
    mh, mw = qr_bits.shape
    mod_pt = 0.80
    ox, oy = 350.0, 220.0
    rects = []
    for r in range(mh):
        y_pt = oy + (mh - 1 - r) * mod_pt
        for c in range(mw):
            if qr_bits[r, c]:
                rects.append(f"{ox + c * mod_pt:.2f} {y_pt:.2f} {mod_pt:.2f} {mod_pt:.2f} re f")
    stream = ("q 0 g\n" + "\n".join(rects) + "\nQ\n").encode("ascii")
    objs = [
        b"1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n",
        b"2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj\n",
        b"3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Contents 4 0 R /Resources << >> >> endobj\n",
        f"4 0 obj << /Length {len(stream)} >>\nstream\n".encode("ascii") + stream + b"\nendstream\nendobj\n",
    ]
    out = io.BytesIO()
    out.write(b"%PDF-1.4\n")
    offsets = [0]
    for obj in objs:
        offsets.append(out.tell())
        out.write(obj)
    xref_pos = out.tell()
    out.write(f"xref\n0 {len(offsets)}\n0000000000 65535 f \n".encode("ascii"))
    for off in offsets[1:]:
        out.write(f"{off:010d} 00000 n \n".encode("ascii"))
    out.write(f"trailer << /Size {len(offsets)} /Root 1 0 R >>\nstartxref\n{xref_pos}\n%%EOF".encode("ascii"))
    return out.getvalue()


def test_degraded_2mb_and_797kb_real_density_aadhaar_photos_decode_with_exif_and_glare():
    """
    Production regression: realistic ~797KB and ~1.6-2MB phone photos containing dense (~4400-digit)
    UIDAI Secure QR with EXIF orientation=6, perspective skew, Gaussian blur, and specular flash glare
    must decode fast and well below 120 MiB heap on Render 512 MiB containers.
    """
    payload = "2" + "".join(str((i * 7 + 3) % 10) for i in range(4499))
    bc = zxingcpp.create_barcode(payload, zxingcpp.BarcodeFormat.QRCode, ec_level="L")
    qr_img = Image.fromarray(np.asarray(zxingcpp.write_barcode_to_image(bc, scale=3, add_quiet_zones=True))).convert("RGB")

    # 1. Realistic ~770-800KB 4000x3000 full card image with dense text + 380px QR + EXIF orient=6
    canvas = Image.new("RGB", (4000, 3000), (225, 222, 218))
    draw = ImageDraw.Draw(canvas)
    for i in range(0, 3000, 28):
        draw.text((150, 150 + (i % 2200)), "GOVERNMENT OF INDIA AADHAAR UNIQUE IDENTIFICATION AUTHORITY " * 2, fill=(35, 35, 35))
    canvas.paste(qr_img.resize((380, 380), Image.Resampling.BILINEAR), (3100, 1200))
    exif = Image.Exif()
    exif[274] = 6
    buf_797k = io.BytesIO()
    canvas.save(buf_797k, format="JPEG", quality=85, exif=exif.tobytes())

    tracemalloc.start()
    try:
        dec_1 = extract_qr_from_image_bytes(buf_797k.getvalue())
        _, peak_1 = tracemalloc.get_traced_memory()
    finally:
        tracemalloc.stop()
    assert dec_1 == payload
    assert peak_1 < 120 * 1024 * 1024

    # 2. ~1.6-2MB blurred, perspective-warped, glared wood-table camera photo with EXIF orient=6
    noisy = np.random.default_rng(42).normal(140, 18, (3000, 4000, 3)).clip(0, 255).astype(np.uint8)
    bg = Image.fromarray(noisy)
    card = Image.new("RGB", (2200, 1400), (242, 240, 236))
    cdraw = ImageDraw.Draw(card)
    for i in range(0, 1300, 32):
        cdraw.text((80, 60 + i), "AADHAAR ENROLMENT NO ADDRESS PIN 843128 BIHAR INDIA " * 2, fill=(45, 45, 45))
    card.paste(qr_img.resize((360, 360), Image.Resampling.BILINEAR), (1720, 480))
    bg.paste(card, (900, 800))
    arr = np.array(bg.filter(ImageFilter.GaussianBlur(radius=0.85)))
    h, w = arr.shape[:2]
    m_persp = cv2.getPerspectiveTransform(
        np.float32([[0, 0], [w, 0], [w, h], [0, h]]),
        np.float32([[90, 40], [w - 60, 110], [w - 120, h - 70], [40, h - 90]]),
    )
    arr = cv2.warpPerspective(arr, m_persp, (w, h), borderValue=(130, 130, 130))
    yy, xx = np.mgrid[0:h, 0:w]
    glare = np.clip(75 * np.exp(-((xx - 2650) ** 2 + (yy - 1400) ** 2) / (2 * 220 ** 2)), 0, 90).astype(np.uint8)
    arr = np.clip(arr.astype(np.int16) + glare[:, :, None], 0, 255).astype(np.uint8)
    buf_glare = io.BytesIO()
    Image.fromarray(arr).save(buf_glare, format="JPEG", quality=88, exif=exif.tobytes())

    tracemalloc.start()
    try:
        dec_2 = extract_qr_from_image_bytes(buf_glare.getvalue())
        _, peak_2 = tracemalloc.get_traced_memory()
    finally:
        tracemalloc.stop()
    assert dec_2 == payload
    assert peak_2 < 120 * 1024 * 1024


def test_vector_only_e_aadhaar_pdf_and_b64_base10_secure_qr():
    """Vector-only e-Aadhaar PDFs (0 embedded bitmaps) and B64:-wrapped Base-10 camera bytes must verify."""
    qr_payload, _ = create_synthetic_signed_qr(name="Vector Pdf User", last_four_mobile="4321")
    vec_pdf = _build_vector_qr_pdf(qr_payload)
    extracted = extract_qr_from_pdf_bytes(vec_pdf)
    assert extracted == qr_payload

    parser = AadhaarSecureQrParser()
    # B64: encoding of ASCII Base-10 digits (when mobile camera rawBytes returns ASCII digits cleanly)
    b64_digits = "B64:" + base64.b64encode(qr_payload.encode("ascii")).decode("ascii")
    res = parser.parse_and_verify(b64_digits, allow_test_identity=True)
    assert res["valid"] is True
    assert res["name"] == "Vector Pdf User"


@pytest.mark.asyncio
async def test_offline_ekyc_xml_zip_signature_tamper_share_code_and_pii_audit(caplog):
    """
    Tests genuine UIDAI Paperless Offline e-KYC XML ZIP verification end-to-end:
    - Share code missing / wrong -> 400 SHARE_CODE_REQUIRED / wrong share code
    - Valid RSA-SHA256 and RSA-SHA1 XMLDSig -> 200 PENDING_ADMIN_APPROVAL
    - Modified XML demographic field -> rejected InvalidAadhaarSignatureError
    - Unsigned XML (<Signature> removed) -> rejected InvalidAadhaarSignatureError
    - Untrusted self-signed cert in production mode -> rejected
    - Zero PII leaked in logs
    """
    store = UidaiCertificateStore.get_default()
    priv_key, xml_cert = store.get_or_create_test_xml_certificate()
    parser = AadhaarSecureQrParser(store)

    # 1. Both RSA-SHA256 and legacy RSA-SHA1 UIDAI XMLDSig verify against trusted certificate
    xml_sha256 = _sign_offline_ekyc_xml(key=priv_key, cert=xml_cert, name="Sita Devi", sha1=False)
    xml_sha1 = _sign_offline_ekyc_xml(key=priv_key, cert=xml_cert, name="Mohan Kumar", sha1=True)

    res_256 = parser.verify_offline_ekyc_xml_bytes(xml_sha256, allow_test_identity=True)
    res_1 = parser.verify_offline_ekyc_xml_bytes(xml_sha1, allow_test_identity=True)
    assert res_256["name"] == "Sita Devi"
    assert res_256["last_4_digits"] == "4321"
    assert res_1["name"] == "Mohan Kumar"
    assert res_1["algorithm"] == "XMLDSig-RSA-SHA1"

    # 2. Tampering any character in signed demographics invalidates XMLDSig
    tampered_xml = xml_sha256.replace(b"Sita Devi", b"Gita Devi")
    with pytest.raises(InvalidAadhaarSignatureError):
        parser.verify_offline_ekyc_xml_bytes(tampered_xml, allow_test_identity=True)

    # 3. Stripping <Signature> rejects unsigned XML
    no_sig_root = LET.fromstring(xml_sha256)
    for sig in no_sig_root.findall(".//{http://www.w3.org/2000/09/xmldsig#}Signature"):
        sig.getparent().remove(sig)
    with pytest.raises(InvalidAadhaarSignatureError):
        parser.verify_offline_ekyc_xml_bytes(LET.tostring(no_sig_root), allow_test_identity=True)

    # 4. Rogue/untrusted self-signed XML rejected in production (allow_test_identity=False)
    with pytest.raises(InvalidAadhaarSignatureError):
        parser.verify_offline_ekyc_xml_bytes(xml_sha256, allow_test_identity=False)

    # 5. Encrypted ZIP API flow with 4-digit Share Code
    zip_bytes = _build_zipcrypto_encrypted_zip("offlineaadhaar20260401.xml", xml_sha256, "4829")
    with pytest.raises(EncryptedOfflineXmlError) as miss_exc:
        parser.verify_offline_ekyc_zip_bytes(zip_bytes, share_code="", allow_test_identity=True)
    assert miss_exc.value.reason_code == "offline_xml_share_code_required"

    with pytest.raises(EncryptedOfflineXmlError) as bad_exc:
        parser.verify_offline_ekyc_zip_bytes(zip_bytes, share_code="9999", allow_test_identity=True)
    assert bad_exc.value.reason_code == "offline_xml_wrong_share_code"

    uid = "usr_offxml_01"
    async with AsyncSessionLocal() as db:
        u = await db.get(User, uid)
        if not u:
            db.add(User(id=uid, phone="9876598765", name="Temp Name", role="vendor", is_active=True))
            await db.commit()
    token = create_access_token({"sub": uid, "role": "vendor"})

    zip_b64 = base64.b64encode(zip_bytes).decode("ascii")
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        # Missing share code -> 400 SHARE_CODE_REQUIRED
        r_missing = await client.post(
            "/api/v1/kyc/aadhaar/verify-qr",
            headers={"Authorization": f"Bearer {token}"},
            json={"file_base64": zip_b64, "file_name": "offlineaadhaar.zip", "consent_accepted": True},
        )
        assert r_missing.status_code == 400
        assert "SHARE_CODE_REQUIRED" in r_missing.json()["detail"]

        # Valid share code -> 200 verified with mandatory Super Admin review preserved
        caplog.clear()
        r_ok = await client.post(
            "/api/v1/kyc/aadhaar/verify-qr",
            headers={"Authorization": f"Bearer {token}"},
            json={
                "file_base64": zip_b64,
                "file_name": "offlineaadhaar.zip",
                "share_code": "4829",
                "consent_accepted": True,
            },
        )
        assert r_ok.status_code == 200
        body = r_ok.json()
        assert body["verification_method"] == "UIDAI_OFFLINE_EKYC_XML"
        assert body["digital_signature_verified"] is True
        assert body["holder_review_required"] is True
        assert body["masked_aadhaar"] == "XXXX-XXXX-4321"
        assert body["name"] == "Sita Devi"
        assert "4829" not in caplog.text
        assert "Sita Devi" not in caplog.text
        assert "843128" not in caplog.text


@pytest.mark.asyncio
async def test_concurrent_otp_send_coalesces_to_single_sms_and_single_active_session():
    """
    Production concurrency regression:
    When 5 /api/v1/auth/otp/send requests arrive simultaneously while 2Factor.in is slow (~0.25s),
    ONLY ONE SMS provider call must be executed, ZERO superseding conflicts happen, and all 5 responses
    must carry the identical live session_id.
    """
    from sqlalchemy import delete as sql_delete
    from app.api.v1.auth import OTP_STORAGE

    test_phone = "9811122233"
    OTP_STORAGE.pop(test_phone, None)
    async with AsyncSessionLocal() as db:
        await db.execute(sql_delete(OtpChallenge).where(OtpChallenge.phone == test_phone))
        await db.commit()

    send_calls = 0

    async def slow_mock_send_sms(phone: str, *, role: str = "customer"):
        nonlocal send_calls
        send_calls += 1
        await asyncio.sleep(0.25)
        return {"provider": "2factor", "session_id": f"sess_coalesced_{send_calls}", "status": "sent"}

    old_testing = settings.TESTING
    old_api_key = settings.TWOFACTOR_API_KEY
    old_env = settings.ENVIRONMENT
    try:
        settings.TESTING = False
        settings.ENVIRONMENT = "production"
        settings.TWOFACTOR_API_KEY = "unit-test-dummy-2factor-key"

        with patch("app.api.v1.auth.send_sms_otp", side_effect=slow_mock_send_sms), \
             patch("app.api.v1.auth.verify_sms_otp", new=AsyncMock(return_value={"verified": True, "details": "OTP Matched"})):
            async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
                results = await asyncio.gather(*[
                    client.post("/api/v1/auth/otp/send", json={"phone": test_phone, "role": "vendor"})
                    for _ in range(5)
                ])
                assert all(r.status_code == 200 for r in results)
                session_ids = {r.json()["session_id"] for r in results}
                assert send_calls == 1, f"Expected 1 SMS dispatch, got {send_calls}"
                assert session_ids == {"sess_coalesced_1"}

                # Immediate sequential repeat inside 30s cooldown must return 429 without sending another SMS
                retry_res = await client.post("/api/v1/auth/otp/send", json={"phone": test_phone, "role": "vendor"})
                assert retry_res.status_code == 429
                assert send_calls == 1

                # User verifies with OTP against that single un-superseded session
                ver_res = await client.post(
                    "/api/v1/auth/otp/verify",
                    json={"phone": test_phone, "otp": "654321", "session_id": "sess_coalesced_1", "role": "vendor"},
                )
                assert ver_res.status_code == 200
                assert ver_res.json()["access_token"]
    finally:
        settings.TESTING = old_testing
        settings.ENVIRONMENT = old_env
        settings.TWOFACTOR_API_KEY = old_api_key
