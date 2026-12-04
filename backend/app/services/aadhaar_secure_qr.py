"""
GaonBazaar UIDAI Secure QR Code Verification Service
===================================================
Implements offline cryptographic verification of UIDAI Digitally Signed
Aadhaar Secure QR Codes (e-Aadhaar, PVC Card, physical Aadhaar letter).

Cryptographic Architecture:
- Format: Compressed Big-Endian GZIP byte stream encoded as Base-10 Integer
- Delimiter: 0xFF (Byte 255) for demographic fields
- Signature: Trailing 256 bytes (RSA-2048 PKCS#1 v1.5 with SHA-256)
- Signed Content: All bytes preceding the 256-byte signature
- Trust Anchor: Official UIDAI Public Key Certificate Store
"""

import gc
import io
import os
import re
import sys
import gzip
import zlib
import base64
import hashlib
import logging
from datetime import datetime, timezone
from typing import Optional, Dict, Any, List, Tuple
from pathlib import Path

from cryptography import x509
from cryptography.x509.oid import NameOID
from cryptography.hazmat.backends import default_backend
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import padding, rsa
from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat
from cryptography.exceptions import InvalidSignature
try:
    from PIL import Image, ImageOps
    HAS_PIL = True
except ImportError:
    HAS_PIL = False

try:
    import cv2
    import numpy as np
    HAS_OPENCV = True
except ImportError:
    HAS_OPENCV = False

try:
    import pypdf
    HAS_PYPDF = True
except ImportError:
    HAS_PYPDF = False

logger = logging.getLogger("gaonbazaar.aadhaar_qr")

DELIMITER = b"\xff"
RSA_SIGNATURE_LEN = 256

LEGACY_FIELDS = [
    "email_mobile", "reference_id", "name", "dob", "gender",
    "careof", "dist", "landmark", "house", "loc", "pc", "po",
    "state", "street", "subdist", "vtc"
]

VERSIONED_FIELDS = [
    "version", "email_mobile", "reference_id", "name", "dob", "gender",
    "careof", "dist", "landmark", "house", "loc", "pc", "po",
    "state", "street", "subdist", "vtc", "mobile_last_four"
]


class AadhaarQrError(Exception):
    """Base exception for Aadhaar QR operations"""
    def __init__(self, message: str = "", *, reason_code: str = "qr_error", stage: str = "validation"):
        super().__init__(message)
        self.reason_code = reason_code
        self.stage = stage


class MalformedQrPayloadError(AadhaarQrError):
    """Raised when QR payload format is invalid or unparseable"""
    pass


class UnsupportedAadhaarFormatError(MalformedQrPayloadError):
    """Raised when an unsupported QR format (e.g. UPI, URL) is scanned"""
    pass


class UnsupportedLegacyAadhaarFormatError(MalformedQrPayloadError):
    """Raised when an old XML Aadhaar QR format without signature is scanned"""
    pass


class InvalidAadhaarSignatureError(AadhaarQrError):
    """Raised when UIDAI cryptographic signature verification fails"""
    pass


class NoCertificateConfiguredError(AadhaarQrError):
    """Raised when no trusted UIDAI certificate is found"""
    pass


class EncryptedPdfError(AadhaarQrError):
    """Raised when an uploaded e-Aadhaar PDF requires a password or decryption failed"""
    pass


# ---------------------------------------------------------------------------
# Certificate Store
# ---------------------------------------------------------------------------
class UidaiCertificateStore:
    """
    Manages trusted UIDAI public certificates for offline signature validation.
    Loads .cer (PEM/DER) certificates from directory and configuration,
    validating X.509 validity windows, key usage, and RSA-2048+ strength.
    """
    _instance = None

    def __init__(self, cert_dir: Optional[str] = None, allow_expired: bool = False):
        self.cert_dir = Path(cert_dir) if cert_dir else Path(__file__).resolve().parent.parent / "certificates" / "uidai"
        self.allow_expired = allow_expired
        self._certificates: List[Tuple[str, Any]] = []  # list of (source_name, public_key)
        self._certificate_records: List[Dict[str, Any]] = []
        self._rejected_certificates: List[Dict[str, Any]] = []
        self._seen_keys: set[str] = set()
        self._test_keypair: Optional[Tuple[rsa.RSAPrivateKey, rsa.RSAPublicKey, str]] = None
        self.reload()

    def reload(self, allow_expired: Optional[bool] = None):
        """Loads and validates all certificates from directory and environment configuration."""
        if allow_expired is not None:
            self.allow_expired = allow_expired
        self._certificates.clear()
        self._certificate_records.clear()
        self._rejected_certificates.clear()
        self._seen_keys.clear()

        if not self.cert_dir.exists():
            self.cert_dir.mkdir(parents=True, exist_ok=True)

        for path in sorted(self.cert_dir.glob("*")):
            if path.suffix.lower() in [".cer", ".crt", ".der", ".pem"]:
                self._ingest_certificate_bytes(path.read_bytes(), source_name=path.name)

        env_pem = (os.getenv("UIDAI_PUBLIC_CERT_PEM") or "").replace("\\n", "\n").strip()
        if env_pem:
            self._load_pem_bundle(env_pem, "env_UIDAI_PUBLIC_CERT_PEM")

        env_b64 = (os.getenv("UIDAI_PUBLIC_CERT_B64") or "").strip()
        if env_b64:
            try:
                decoded = base64.b64decode(env_b64)
                if b"-----BEGIN CERTIFICATE-----" in decoded:
                    self._load_pem_bundle(decoded.decode("utf-8", errors="ignore"), "env_UIDAI_PUBLIC_CERT_B64")
                else:
                    self._ingest_certificate_bytes(decoded, source_name="env_UIDAI_PUBLIC_CERT_B64")
            except Exception as exc:
                self._rejected_certificates.append({
                    "source": "env_UIDAI_PUBLIC_CERT_B64",
                    "reason": "parse_error",
                    "detail": type(exc).__name__,
                })
                logger.warning("Failed to parse UIDAI_PUBLIC_CERT_B64: %s", exc)

    def _load_pem_bundle(self, pem_bundle: str, source_prefix: str):
        blocks = re.findall(
            r"-----BEGIN [^-]+-----.*?-----END [^-]+-----",
            pem_bundle,
            flags=re.DOTALL,
        )
        if not blocks:
            self._ingest_certificate_bytes(pem_bundle.encode("utf-8"), source_name=source_prefix)
            return
        for idx, block in enumerate(blocks):
            src = source_prefix if len(blocks) == 1 else f"{source_prefix}_{idx + 1}"
            self._ingest_certificate_bytes(block.encode("utf-8"), source_name=src)

    @staticmethod
    def _extract_cn(name: x509.Name) -> str:
        attrs = name.get_attributes_for_oid(NameOID.COMMON_NAME)
        return str(attrs[0].value) if attrs else name.rfc4514_string()

    def _ingest_certificate_bytes(self, data: bytes, source_name: str):
        """Parses, validates X.509 constraints, and registers a certificate or records why it was rejected."""
        try:
            parsed_cert: Optional[x509.Certificate] = None
            raw_pub_key: Optional[Any] = None

            if b"-----BEGIN CERTIFICATE-----" in data:
                parsed_cert = x509.load_pem_x509_certificate(data, default_backend())
                raw_pub_key = parsed_cert.public_key()
            elif b"-----BEGIN PUBLIC KEY-----" in data:
                from cryptography.hazmat.primitives.serialization import load_pem_public_key
                raw_pub_key = load_pem_public_key(data, default_backend())
            else:
                try:
                    parsed_cert = x509.load_der_x509_certificate(data, default_backend())
                    raw_pub_key = parsed_cert.public_key()
                except Exception:
                    from cryptography.hazmat.primitives.serialization import load_der_public_key
                    raw_pub_key = load_der_public_key(data, default_backend())

            if not isinstance(raw_pub_key, rsa.RSAPublicKey) or raw_pub_key.key_size < 2048:
                self._rejected_certificates.append({
                    "source": source_name,
                    "reason": "unsupported_or_weak_key",
                    "key_type": type(raw_pub_key).__name__,
                    "key_size": getattr(raw_pub_key, "key_size", None),
                })
                logger.warning("Rejected UIDAI key %s: requires RSA >= 2048 bits", source_name)
                return

            nums = raw_pub_key.public_numbers()
            mod_sha256 = hashlib.sha256(nums.n.to_bytes((nums.n.bit_length() + 7) // 8, "big")).hexdigest()
            spki_sha256 = hashlib.sha256(
                raw_pub_key.public_bytes(Encoding.DER, PublicFormat.SubjectPublicKeyInfo)
            ).hexdigest()

            now_utc = datetime.now(timezone.utc)
            if parsed_cert is not None:
                der_bytes = parsed_cert.public_bytes(Encoding.DER)
                cert_sha256 = hashlib.sha256(der_bytes).hexdigest()
                cert_sha1 = hashlib.sha1(der_bytes).hexdigest()
                nb = parsed_cert.not_valid_before_utc
                na = parsed_cert.not_valid_after_utc
                subject_cn = self._extract_cn(parsed_cert.subject)
                issuer_cn = self._extract_cn(parsed_cert.issuer)
                serial_hex = hex(parsed_cert.serial_number)

                # Reject certificates missing digitalSignature key usage when KeyUsage extension is present
                try:
                    ku = parsed_cert.extensions.get_extension_for_class(x509.KeyUsage).value
                    if not ku.digital_signature:
                        self._rejected_certificates.append({
                            "source": source_name,
                            "subject_cn": subject_cn,
                            "issuer_cn": issuer_cn,
                            "serial_hex": serial_hex,
                            "not_valid_before": nb.isoformat(),
                            "not_valid_after": na.isoformat(),
                            "sha256_fingerprint": cert_sha256,
                            "reason": "key_usage_incompatible",
                        })
                        logger.warning("Rejected UIDAI certificate %s (%s): KeyUsage lacks digitalSignature", source_name, subject_cn)
                        return
                except x509.ExtensionNotFound:
                    pass

                if na < now_utc and not self.allow_expired:
                    self._rejected_certificates.append({
                        "source": source_name,
                        "subject_cn": subject_cn,
                        "issuer_cn": issuer_cn,
                        "serial_hex": serial_hex,
                        "not_valid_before": nb.isoformat(),
                        "not_valid_after": na.isoformat(),
                        "sha256_fingerprint": cert_sha256,
                        "modulus_sha256": mod_sha256,
                        "reason": "expired",
                    })
                    logger.warning("Rejected expired UIDAI certificate %s (%s, expired %s)", source_name, subject_cn, na.isoformat())
                    return

                if nb > now_utc:
                    self._rejected_certificates.append({
                        "source": source_name,
                        "subject_cn": subject_cn,
                        "issuer_cn": issuer_cn,
                        "serial_hex": serial_hex,
                        "not_valid_before": nb.isoformat(),
                        "not_valid_after": na.isoformat(),
                        "sha256_fingerprint": cert_sha256,
                        "reason": "not_yet_valid",
                    })
                    logger.warning("Rejected not-yet-valid UIDAI certificate %s (%s, starts %s)", source_name, subject_cn, nb.isoformat())
                    return

                dedup_key = f"{cert_sha256}:{mod_sha256}"
                if dedup_key in self._seen_keys:
                    return
                self._seen_keys.add(dedup_key)

                rec = {
                    "source": source_name,
                    "subject_cn": subject_cn,
                    "issuer_cn": issuer_cn,
                    "serial_hex": serial_hex,
                    "not_valid_before": nb.isoformat(),
                    "not_valid_after": na.isoformat(),
                    "sha1_fingerprint": cert_sha1,
                    "sha256_fingerprint": cert_sha256,
                    "modulus_sha256": mod_sha256,
                    "spki_sha256": spki_sha256,
                    "key_size": raw_pub_key.key_size,
                    "status": "expired_override" if na < now_utc else "active",
                }
            else:
                dedup_key = f"spki:{spki_sha256}"
                if dedup_key in self._seen_keys:
                    return
                self._seen_keys.add(dedup_key)
                rec = {
                    "source": source_name,
                    "subject_cn": "Raw SPKI Public Key",
                    "issuer_cn": "",
                    "serial_hex": "",
                    "not_valid_before": None,
                    "not_valid_after": None,
                    "sha1_fingerprint": None,
                    "sha256_fingerprint": spki_sha256,
                    "modulus_sha256": mod_sha256,
                    "spki_sha256": spki_sha256,
                    "key_size": raw_pub_key.key_size,
                    "status": "active_spki",
                }

            self._certificates.append((source_name, raw_pub_key))
            self._certificate_records.append(rec)
            logger.info("Loaded UIDAI trusted certificate: %s (%s)", source_name, rec["subject_cn"])
        except Exception as exc:
            self._rejected_certificates.append({
                "source": source_name,
                "reason": "parse_error",
                "detail": type(exc).__name__,
            })
            logger.warning("Failed to parse UIDAI certificate %s: %s", source_name, exc)

    def _parse_certificate(self, data: bytes) -> Optional[Any]:
        """Parses DER or PEM certificate into a public key object."""
        if b"-----BEGIN CERTIFICATE-----" in data:
            cert = x509.load_pem_x509_certificate(data, default_backend())
            return cert.public_key()
        elif b"-----BEGIN PUBLIC KEY-----" in data:
            from cryptography.hazmat.primitives.serialization import load_pem_public_key
            return load_pem_public_key(data, default_backend())
        else:
            try:
                cert = x509.load_der_x509_certificate(data, default_backend())
                return cert.public_key()
            except Exception:
                from cryptography.hazmat.primitives.serialization import load_der_public_key
                return load_der_public_key(data, default_backend())

    def add_pem_certificate(self, pem_str: str, source_name: str = "custom_pem"):
        """Adds a PEM certificate in-memory."""
        self._ingest_certificate_bytes(pem_str.encode("utf-8"), source_name=source_name)

    def get_public_keys(self) -> List[Tuple[str, Any]]:
        """Returns all active validated public keys."""
        return list(self._certificates)

    def get_certificate_record(self, source_name: str) -> Optional[Dict[str, Any]]:
        for rec in self._certificate_records:
            if rec.get("source") == source_name:
                return dict(rec)
        return None

    def get_diagnostics(self) -> Dict[str, Any]:
        """Returns sanitized certificate readiness summary (zero private/resident data)."""
        return {
            "active_count": len(self._certificate_records),
            "rejected_count": len(self._rejected_certificates),
            "active_certificates": list(self._certificate_records),
            "rejected_certificates": list(self._rejected_certificates),
        }

    def get_or_create_test_identity(self) -> Tuple[rsa.RSAPrivateKey, rsa.RSAPublicKey, str]:
        """Provides a self-signed synthetic keypair for unit tests and local simulation."""
        if not self._test_keypair:
            priv = rsa.generate_private_key(public_exponent=65537, key_size=2048)
            pub = priv.public_key()
            pub_pem = pub.public_bytes(Encoding.PEM, PublicFormat.SubjectPublicKeyInfo).decode("utf-8")
            self._test_keypair = (priv, pub, pub_pem)
        return self._test_keypair

    @classmethod
    def get_default(cls) -> "UidaiCertificateStore":
        if cls._instance is None:
            cls._instance = UidaiCertificateStore()
        return cls._instance


# ---------------------------------------------------------------------------
# Core Secure QR Parser & Signature Verifier
# ---------------------------------------------------------------------------
class AadhaarSecureQrParser:
    """
    Decodes and cryptographically validates UIDAI Secure QR codes according
    to the official UIDAI specification.
    """

    def __init__(self, cert_store: Optional[UidaiCertificateStore] = None):
        self.cert_store = cert_store or UidaiCertificateStore.get_default()

    def parse_and_verify(
        self,
        raw_qr_input: str,
        allow_test_identity: bool = False
    ) -> Dict[str, Any]:
        """
        Parses the scanned QR string, validates the UIDAI RSA-2048 SHA-256
        digital signature, extracts permitted demographics, and decodes the photo.
        """
        raw_qr_input = (raw_qr_input or "").strip()
        if not raw_qr_input:
            raise MalformedQrPayloadError(
                "Empty QR code data provided.",
                reason_code="empty_payload",
                stage="format_detection",
            )

        # 1. Classify format & convert scanned payload into decompressed bytes
        decompressed_bytes, detected_format = self._classify_and_decompress_payload(raw_qr_input)
        total_len = len(decompressed_bytes)

        if total_len <= RSA_SIGNATURE_LEN:
            logger.warning(
                "Aadhaar QR stage=payload_check format=%s reason=payload_too_short decoded_len=%d",
                detected_format,
                total_len,
            )
            raise MalformedQrPayloadError(
                "Detected QR payload is incomplete. Please rescan the entire Aadhaar QR clearly.",
                reason_code="payload_too_short",
                stage="payload_check",
            )

        # 2. Separate signed content and signature
        signature = decompressed_bytes[-RSA_SIGNATURE_LEN:]
        signed_data = decompressed_bytes[:-RSA_SIGNATURE_LEN]

        # 3. Cryptographically verify signature
        sig_valid, matching_cert_name = self._verify_signature(
            signed_data,
            signature,
            allow_test_identity=allow_test_identity
        )

        if not sig_valid:
            logger.warning(
                "Aadhaar QR stage=signature_verify format=%s reason=signature_mismatch signed_len=%d",
                detected_format,
                len(signed_data),
            )
            raise InvalidAadhaarSignatureError(
                "Aadhaar digital signature verification failed. Please scan an authentic UIDAI Secure QR (from mAadhaar app, PVC card, or e-Aadhaar) or upload a newly downloaded e-Aadhaar PDF.",
                reason_code="signature_mismatch",
                stage="signature_verify",
            )

        # 4. Parse demographic fields
        demographics, photo_bytes = self._extract_demographics_and_photo(signed_data)
        logger.info(
            "Aadhaar QR verified stage=complete format=%s version=%s cert=%s",
            detected_format,
            demographics.get("version") or "V1",
            matching_cert_name,
        )

        # 5. Format address and reference info
        ref_id = demographics.get("reference_id") or ""
        mob_l4_raw = (demographics.get("mobile_last_four") or "").strip()
        mob_l4_match = re.search(r"(\d{4})$", mob_l4_raw) if mob_l4_raw else None
        last_4_digits = (
            mob_l4_match.group(1)
            if mob_l4_match
            else (ref_id[:4] if len(ref_id) >= 4 else "XXXX")
        )

        full_address = self._build_full_address(demographics)

        # 6. Process photo
        photo_base64 = self._process_photo_bytes(photo_bytes)

        cert_rec = self.cert_store.get_certificate_record(matching_cert_name)

        return {
            "valid": True,
            "signature_verified": True,
            "verification_method": "UIDAI_SECURE_QR",
            "algorithm": "SHA256withRSA-2048",
            "matching_certificate": matching_cert_name,
            "certificate_subject": (cert_rec or {}).get("subject_cn") or matching_cert_name,
            "certificate_fingerprint_sha256": (cert_rec or {}).get("sha256_fingerprint"),
            "certificate_valid_to": (cert_rec or {}).get("not_valid_after"),
            "reference_id": ref_id,
            "last_4_digits": last_4_digits,
            "name": demographics.get("name") or "Resident",
            "dob": demographics.get("dob") or "",
            "gender": (demographics.get("gender") or "").upper(),
            "address": full_address,
            "split_address": {
                "care_of": demographics.get("careof") or "",
                "house": demographics.get("house") or "",
                "street": demographics.get("street") or "",
                "landmark": demographics.get("landmark") or "",
                "locality": demographics.get("loc") or "",
                "village_town": demographics.get("vtc") or "",
                "sub_district": demographics.get("subdist") or "",
                "district": demographics.get("dist") or "",
                "state": demographics.get("state") or "",
                "pincode": demographics.get("pc") or ""
            },
            "photo_base64": photo_base64,
            "verified_at": datetime.now(timezone.utc).isoformat(),
            "message": "Aadhaar Secure QR digital signature verified successfully"
        }

    def _decompress_payload(self, raw_input: str) -> bytes:
        decompressed, _ = self._classify_and_decompress_payload(raw_input)
        return decompressed

    def _classify_and_decompress_payload(self, raw_input: str) -> Tuple[bytes, str]:
        """
        Classifies QR format cleanly without exposing PII and decompresses valid UIDAI Secure QR bytes.
        Supports: Base-10 integer (V1-V5), B64: camera rawBytes, Base64/URL-safe Base64, Hex gzip/zlib, and binary streams.
        """
        sanitized = (raw_input or "").strip().strip("\ufeff\u200b\u200c\u200d\u2060\x00")
        if len(sanitized) >= 2 and sanitized[0] == sanitized[-1] and sanitized[0] in ("'", '"'):
            sanitized = sanitized[1:-1].strip()

        raw_bytes: Optional[bytes] = None
        detected_format = "unknown"

        # Case 0: Lossless Base64 binary transport from mobile camera barcode.rawBytes ('B64:...')
        if sanitized.startswith("B64:"):
            b64_part = re.sub(r"[\s\r\n]", "", sanitized[4:])
            try:
                raw_bytes = base64.b64decode(b64_part)
                detected_format = "binary_camera_raw_bytes"
            except Exception:
                logger.warning("Aadhaar QR stage=format_detection reason=invalid_b64_prefix len=%d", len(b64_part))
                raise MalformedQrPayloadError(
                    "Camera binary QR payload was corrupted. Please tap Retry Scan or upload your e-Aadhaar PDF.",
                    reason_code="invalid_b64_prefix",
                    stage="format_detection",
                )
            ascii_head = raw_bytes[:128].decode("latin-1", errors="ignore").lower()
            if "<printletterbarcodedata" in ascii_head or ascii_head.lstrip().startswith("<?xml"):
                logger.warning("Aadhaar QR stage=format_detection format=legacy_xml_unsigned len=%d", len(raw_bytes))
                raise UnsupportedLegacyAadhaarFormatError(
                    "Legacy XML Aadhaar QR does not contain UIDAI's digital signature. Please scan the newer Secure QR from mAadhaar or an e-Aadhaar PDF, or upload a newly downloaded e-Aadhaar PDF.",
                    reason_code="legacy_xml_unsigned",
                    stage="format_detection",
                )
            if ascii_head.lstrip().startswith(("upi://", "http://", "https://", "wifi:", "begin:vcard")):
                fmt = "upi_qr" if ascii_head.lstrip().startswith("upi://") else "non_aadhaar_url_or_text"
                logger.warning("Aadhaar QR stage=format_detection format=%s len=%d", fmt, len(raw_bytes))
                raise UnsupportedAadhaarFormatError(
                    "Scanned QR is a web link or payment code, not an Aadhaar Secure QR. Please scan the large Secure QR on your Aadhaar card or e-Aadhaar PDF.",
                    reason_code=fmt,
                    stage="format_detection",
                )
        else:
            lowered = sanitized.lstrip().lower()
            if "<printletterbarcodedata" in lowered or lowered.startswith("<?xml"):
                logger.warning("Aadhaar QR stage=format_detection format=legacy_xml_unsigned len=%d", len(sanitized))
                raise UnsupportedLegacyAadhaarFormatError(
                    "Legacy XML Aadhaar QR does not contain UIDAI's digital signature. Please scan the newer Secure QR from mAadhaar or an e-Aadhaar PDF, or upload a newly downloaded e-Aadhaar PDF.",
                    reason_code="legacy_xml_unsigned",
                    stage="format_detection",
                )

            if lowered.startswith("upi://"):
                logger.warning("Aadhaar QR stage=format_detection format=upi_qr len=%d", len(sanitized))
                raise UnsupportedAadhaarFormatError(
                    "Scanned QR is a UPI payment code, not an Aadhaar Secure QR. Please scan the large Secure QR on your Aadhaar card or e-Aadhaar PDF.",
                    reason_code="upi_qr",
                    stage="format_detection",
                )

            if lowered.startswith(("http://", "https://", "wifi:", "begin:vcard", "mailto:", "tel:")):
                fmt = "url_qr" if lowered.startswith(("http://", "https://")) else "non_aadhaar_qr"
                logger.warning("Aadhaar QR stage=format_detection format=%s len=%d", fmt, len(sanitized))
                raise UnsupportedAadhaarFormatError(
                    "Scanned QR is a website or utility link, not an Aadhaar Secure QR. Please scan the large Secure QR on your Aadhaar card or e-Aadhaar PDF.",
                    reason_code=fmt,
                    stage="format_detection",
                )

            if "\ufffd" in sanitized:
                logger.warning("Aadhaar QR stage=format_detection format=corrupted_binary_utf8 len=%d", len(sanitized))
                raise MalformedQrPayloadError(
                    "Camera read binary QR bytes inaccurately. Tap Retry Scan in bright light or upload your e-Aadhaar PDF.",
                    reason_code="corrupted_binary_utf8",
                    stage="format_detection",
                )

            clean_input = re.sub(r"[\s\r\n\x00\ufeff\u200b\u200c\u200d\u2060]", "", sanitized)

            # Case A: Standard UIDAI Base-10 Big-Endian Integer
            if clean_input.isascii() and clean_input.isdigit():
                if len(clean_input) < 50:
                    logger.warning("Aadhaar QR stage=format_detection format=short_numeric_barcode len=%d", len(clean_input))
                    raise UnsupportedAadhaarFormatError(
                        "Scanned barcode is not a valid UIDAI Secure QR. Please scan the large square Secure QR on your Aadhaar card or e-Aadhaar PDF.",
                        reason_code="short_numeric_barcode",
                        stage="format_detection",
                    )
                if hasattr(sys, "set_int_max_str_digits"):
                    current_limit = sys.get_int_max_str_digits()
                    if current_limit != 0 and len(clean_input) >= current_limit:
                        sys.set_int_max_str_digits(max(20000, len(clean_input) + 128))
                try:
                    val = int(clean_input)
                    byte_len = max(1, (val.bit_length() + 7) // 8)
                    raw_bytes = val.to_bytes(byte_len, byteorder="big")
                except Exception as exc:
                    logger.warning(
                        "Aadhaar QR stage=format_detection format=base10_decode_error len=%d err=%s",
                        len(clean_input),
                        type(exc).__name__,
                    )
                    raise MalformedQrPayloadError(
                        "Aadhaar QR payload could not be decoded. Please rescan clearly or upload a newly downloaded e-Aadhaar PDF.",
                        reason_code="base10_decode_error",
                        stage="format_detection",
                    )
                detected_format = "base10_secure_qr"
            # Case B: Hex-encoded gzip/zlib stream
            elif (
                len(clean_input) >= 100
                and len(clean_input) % 2 == 0
                and re.fullmatch(r"[0-9a-fA-F]+", clean_input)
                and clean_input[:4].lower() in ("1f8b", "789c", "78da", "7801")
            ):
                raw_bytes = bytes.fromhex(clean_input)
                detected_format = "hex_compressed_qr"
            # Case C: Base-64 or URL-safe Base-64 compressed stream
            elif len(clean_input) > 50 and re.fullmatch(r"[A-Za-z0-9+/_=-]+", clean_input):
                padded = clean_input + ("=" * ((4 - len(clean_input) % 4) % 4))
                decoded_b64: Optional[bytes] = None
                try:
                    if "-" in clean_input or "_" in clean_input:
                        decoded_b64 = base64.urlsafe_b64decode(padded)
                    else:
                        decoded_b64 = base64.b64decode(padded, validate=False)
                except Exception:
                    decoded_b64 = None
                if decoded_b64 is not None:
                    raw_bytes = decoded_b64
                    detected_format = "base64_qr"
                else:
                    raw_bytes = sanitized.encode("latin-1", errors="ignore")
                    detected_format = "raw_latin1_stream"
            # Case D: Raw binary ISO-8859-1 stream containing gzip/zlib magic bytes
            elif any(seq in sanitized for seq in ("\x1f\x8b", "\x78\x9c", "\x78\xda", "\x78\x01")):
                try:
                    raw_bytes = sanitized.encode("latin-1")
                    detected_format = "raw_binary_stream"
                except UnicodeEncodeError:
                    logger.warning("Aadhaar QR stage=format_detection format=non_latin1_binary len=%d", len(sanitized))
                    raise MalformedQrPayloadError(
                        "Camera read binary QR bytes inaccurately. Tap Retry Scan or upload your e-Aadhaar PDF.",
                        reason_code="non_latin1_binary",
                        stage="format_detection",
                    )
            else:
                logger.warning(
                    "Aadhaar QR stage=format_detection format=unrecognized_text_qr len=%d is_ascii=%s",
                    len(sanitized),
                    sanitized.isascii(),
                )
                raise UnsupportedAadhaarFormatError(
                    "Scanned code is not a recognized Aadhaar Secure QR format. Scan the large official Aadhaar QR or upload your e-Aadhaar PDF.",
                    reason_code="unrecognized_text_qr",
                    stage="format_detection",
                )

        # Decompress GZIP or ZLIB with offset resilience
        if not raw_bytes:
            raise MalformedQrPayloadError(
                "Empty QR byte stream detected. Please retry.",
                reason_code="empty_bytes",
                stage="decompression",
            )

        gzip_idx = raw_bytes.find(b"\x1f\x8b")
        if gzip_idx != -1 and gzip_idx < 32:
            try:
                return gzip.decompress(raw_bytes[gzip_idx:]), detected_format
            except Exception:
                pass

        for zlib_magic in (b"\x78\x9c", b"\x78\xda", b"\x78\x01"):
            z_idx = raw_bytes.find(zlib_magic)
            if z_idx != -1 and z_idx < 16:
                try:
                    return zlib.decompress(raw_bytes[z_idx:]), detected_format
                except Exception:
                    pass

        for attempt in (
            lambda b: gzip.decompress(b),
            lambda b: zlib.decompress(b, 16 + zlib.MAX_WBITS),
            lambda b: zlib.decompress(b),
            lambda b: zlib.decompress(b, -zlib.MAX_WBITS),
        ):
            try:
                return attempt(raw_bytes), detected_format
            except Exception:
                continue

        logger.warning(
            "Aadhaar QR stage=decompression format=%s raw_len=%d head_hex=%s",
            detected_format,
            len(raw_bytes),
            raw_bytes[:2].hex(),
        )
        raise MalformedQrPayloadError(
            "QR code detected, but compressed Aadhaar payload could not be decoded. Retry in bright light or upload your e-Aadhaar PDF.",
            reason_code="decompression_failed",
            stage="decompression",
        )

    def _verify_signature(
        self,
        signed_data: bytes,
        signature: bytes,
        allow_test_identity: bool = False
    ) -> Tuple[bool, str]:
        """
        Checks RSA PKCS#1 v1.5 SHA-256 signature against all trusted certificates.
        """
        if len(signature) != RSA_SIGNATURE_LEN:
            logger.warning("Invalid signature byte length: %d (expected 256)", len(signature))
            return False, ""

        keys = self.cert_store.get_public_keys()

        # If test identity is allowed (staging / pytest), include the test keypair
        if allow_test_identity:
            _, test_pub, _ = self.cert_store.get_or_create_test_identity()
            keys.append(("uidai_synthetic_test_cert", test_pub))

        if not keys:
            diag = self.cert_store.get_diagnostics()
            logger.warning("No active UIDAI certificates loaded in store (rejected=%d).", diag["rejected_count"])
            if diag["rejected_count"] > 0:
                reasons = sorted({r.get("reason", "invalid") for r in diag["rejected_certificates"]})
                raise NoCertificateConfiguredError(
                    f"No active non-expired UIDAI public key certificate is configured (rejected: {', '.join(reasons)})."
                )
            raise NoCertificateConfiguredError(
                "No UIDAI public key certificate is configured to verify signatures."
            )

        for cert_name, pub_key in keys:
            try:
                pub_key.verify(
                    signature,
                    signed_data,
                    padding.PKCS1v15(),
                    hashes.SHA256()
                )
                logger.info("Cryptographic signature verified matching: %s", cert_name)
                return True, cert_name
            except InvalidSignature:
                continue
            except Exception as exc:
                logger.debug("Verification error with certificate %s: %s", cert_name, exc)
                continue

        return False, ""

    @staticmethod
    def _starts_with_image_magic(buf: bytes) -> bool:
        return (
            buf.startswith(b"\xff\xd8\xff")
            or buf.startswith(b"\x00\x00\x00\x0cjP")
            or buf.startswith(b"\xff\x4f\xff\x51")
            or buf.startswith(b"\x89PNG\r\n\x1a\n")
        )

    def _extract_demographics_and_photo(
        self,
        signed_data: bytes
    ) -> Tuple[Dict[str, str], Optional[bytes]]:
        """
        Extracts delimited text fields and resident photograph bytes across V1/V2/V3/V4/V5 layouts.
        """
        # Check Versioned layout (V2, V3, V4, V5, etc.)
        version_match = re.match(rb"^V(\d+)\xff", signed_data)
        if version_match:
            field_names = VERSIONED_FIELDS
            has_version = True
        else:
            field_names = LEGACY_FIELDS
            has_version = False

        demographics: Dict[str, str] = {}
        offset = 0

        for name in field_names:
            # In V2 Secure QRs, photo starts directly after 'vtc' without mobile_last_four delimiter.
            # Avoid scanning into binary JPEG/JPEG2000 photo headers for a non-existent 0xFF delimiter.
            if name == "mobile_last_four" and self._starts_with_image_magic(signed_data[offset : offset + 16]):
                break

            end = signed_data.find(DELIMITER, offset)
            if end == -1:
                break

            raw_field = signed_data[offset:end]
            if name == "mobile_last_four":
                if len(raw_field) > 16 or any(b < 0x20 or b >= 0x7F for b in raw_field):
                    break

            try:
                demographics[name] = raw_field.decode("utf-8").strip()
            except UnicodeDecodeError:
                demographics[name] = raw_field.decode("iso-8859-1", errors="ignore").strip()
            offset = end + 1

        # Extract photo bytes and strip trailing SHA-256 mobile/email hashes when present
        raw_ind = demographics.get("email_mobile", "0")
        if raw_ind in ("\x00", "\x01", "\x02", "\x03"):
            indicator = str(ord(raw_ind))
        else:
            indicator = raw_ind

        has_email = indicator in ("1", "3")
        has_mobile = indicator in ("2", "3")
        candidate_hash_len = (int(has_email) + int(has_mobile)) * 32

        hash_bytes_len = 0
        if candidate_hash_len > 0 and len(signed_data) - offset > candidate_hash_len:
            if not has_version:
                hash_bytes_len = candidate_hash_len
            else:
                eoi_pos = len(signed_data) - candidate_hash_len
                if eoi_pos >= offset + 2 and signed_data[eoi_pos - 2 : eoi_pos] == b"\xff\xd9":
                    hash_bytes_len = candidate_hash_len

        photo_len = len(signed_data) - offset - hash_bytes_len
        photo_bytes = None
        if photo_len > 0:
            photo_bytes = signed_data[offset: offset + photo_len]

        return demographics, photo_bytes

    def _build_full_address(self, d: Dict[str, str]) -> str:
        """Composes a human-readable address from available fields."""
        parts = []
        for key in ["careof", "house", "street", "landmark", "loc", "vtc", "subdist", "dist", "state"]:
            val = d.get(key)
            if val and val.strip():
                parts.append(val.strip())
        pc = d.get("pc")
        if pc and pc.strip():
            parts.append(f"PIN: {pc.strip()}")
        return ", ".join(parts) if parts else "Address Not Available"

    def _process_photo_bytes(self, photo_bytes: Optional[bytes]) -> Optional[str]:
        """Converts raw image bytes (JPEG / JPEG2000) into a base64 Data URL."""
        if not photo_bytes or len(photo_bytes) < 16:
            return None
        try:
            # Check for standard JPEG header
            if photo_bytes.startswith(b"\xff\xd8\xff"):
                b64 = base64.b64encode(photo_bytes).decode("ascii")
                return f"data:image/jpeg;base64,{b64}"

            # Open with Pillow if available (handles JPEG, JPEG2000, PNG)
            if HAS_PIL:
                img = Image.open(io.BytesIO(photo_bytes))
                buf = io.BytesIO()
                img.save(buf, format="JPEG", quality=85)
                b64 = base64.b64encode(buf.getvalue()).decode("ascii")
                return f"data:image/jpeg;base64,{b64}"
        except Exception as exc:
            logger.debug("Photo extraction notice: %s", exc)
            return None
        return None


# ---------------------------------------------------------------------------
# Document & Image QR Extractors (Server-Side Fallback)
# ---------------------------------------------------------------------------
def _score_qr_candidate(raw: Optional[str]) -> int:
    """Ranks decoded QR strings so a dense UIDAI Secure QR wins over adjacent URLs or XML headers."""
    if not raw or not raw.strip():
        return -1
    clean = re.sub(r"[\s\r\n\x00\ufeff]", "", raw.strip())
    if clean.isdigit() and len(clean) >= 120:
        return 100
    if raw.strip().startswith("B64:") or any(seq in raw for seq in ("\x1f\x8b", "\x78\x9c", "\x78\xda")):
        return 95
    if len(clean) >= 120 and re.fullmatch(r"[A-Za-z0-9+/_=-]+", clean):
        return 85
    if len(clean) >= 50 and clean.isdigit():
        return 70
    if "<printletterbarcodedata" in raw.lower() or "<?xml" in raw.lower():
        return 15
    if raw.strip().lower().startswith(("http://", "https://", "upi://", "wifi:", "begin:vcard")):
        return 5
    return 30


def _pick_best_qr_candidate(candidates: List[str]) -> Optional[str]:
    best: Optional[str] = None
    best_score = -1
    for item in candidates:
        s = _score_qr_candidate(item)
        if s > best_score:
            best_score = s
            best = item.strip()
    return best


MAX_QR_WORK_DIM = 2200
MAX_QR_ROI_UPSCALED_DIM = 1600


def _ensure_bounded_grayscale(img) -> Any:
    """Convert any BGR/BGRA/Gray numpy image into a memory-bounded uint8 2D grayscale array."""
    if img is None or getattr(img, "size", 0) == 0:
        return img
    h, w = img.shape[:2]
    max_dim = max(h, w)
    if max_dim > MAX_QR_WORK_DIM:
        scale = MAX_QR_WORK_DIM / float(max_dim)
        img = cv2.resize(img, None, fx=scale, fy=scale, interpolation=cv2.INTER_AREA)
    if len(img.shape) == 3:
        ch = img.shape[2]
        if ch == 4:
            # Composite bounded RGBA onto white background without float32 full-res copies
            alpha = img[:, :, 3:4]
            rgb = img[:, :, :3]
            white_bg = np.full_like(rgb, 255)
            blended = ((rgb.astype(np.uint16) * alpha.astype(np.uint16) + white_bg.astype(np.uint16) * (255 - alpha.astype(np.uint16))) // 255).astype(np.uint8)
            gray = cv2.cvtColor(blended, cv2.COLOR_BGR2GRAY)
            del alpha, rgb, white_bg, blended
            return gray
        if ch == 3:
            return cv2.cvtColor(img, cv2.COLOR_BGR2GRAY)
    return img


def _decode_qr_variants(img, *, skip_roi: bool = False) -> Optional[str]:
    detector = cv2.QRCodeDetector()
    found: List[str] = []

    def _collect(mat, *, try_multi: bool = False) -> Optional[str]:
        if mat is None or mat.size == 0:
            return None
        try:
            val, _, _ = detector.detectAndDecode(mat)
            if val and val.strip():
                s = val.strip()
                found.append(s)
                if _score_qr_candidate(s) >= 90:
                    return s
        except Exception:
            pass
        if try_multi:
            try:
                ok, multi_vals, _, _ = detector.detectAndDecodeMulti(mat)
                if ok and multi_vals:
                    for item in multi_vals:
                        s = (item or "").strip()
                        if s:
                            found.append(s)
                            if _score_qr_candidate(s) >= 90:
                                return s
            except Exception:
                pass
        return None

    gray_base = _ensure_bounded_grayscale(img)
    if gray_base is None or gray_base.size == 0:
        return None

    h, w = gray_base.shape[:2]
    max_dim = max(h, w)

    # Pass 1: fast unbuffered scan on bounded image and padded quiet-zone copy
    res = _collect(gray_base, try_multi=True)
    if res:
        return res

    bordered = cv2.copyMakeBorder(gray_base, 32, 32, 32, 32, cv2.BORDER_CONSTANT, value=255)
    try:
        res = _collect(bordered, try_multi=True)
        if res:
            return res

        # Pass 2: test scaled variants one-at-a-time (bounded ceiling to prevent 512Mi OOM on Render)
        scale_specs: List[Tuple[float, int]] = []
        if max_dim > 1600:
            scale_specs.append((1400.0 / float(max_dim), cv2.INTER_AREA))
        if 1200 <= max_dim <= 1850:
            scale_specs.append((1.5, cv2.INTER_CUBIC))
        if max_dim < 1200:
            for fx, interp in ((2.0, cv2.INTER_NEAREST), (2.0, cv2.INTER_CUBIC), (3.0, cv2.INTER_LINEAR), (3.0, cv2.INTER_NEAREST)):
                if max_dim * fx <= MAX_QR_WORK_DIM:
                    scale_specs.append((fx, interp))

        def _scan_threshold_variants(mat_gray) -> Optional[str]:
            r = _collect(mat_gray, try_multi=True)
            if r:
                return r
            _, binary_mid = cv2.threshold(mat_gray, 127, 255, cv2.THRESH_BINARY)
            try:
                r = _collect(binary_mid, try_multi=True)
                if r:
                    return r
            finally:
                del binary_mid
            _, otsu = cv2.threshold(mat_gray, 0, 255, cv2.THRESH_BINARY | cv2.THRESH_OTSU)
            try:
                r = _collect(otsu, try_multi=True)
                if r:
                    return r
                inv = cv2.bitwise_not(otsu)
                try:
                    r = _collect(inv, try_multi=True)
                    if r:
                        return r
                finally:
                    del inv
            finally:
                del otsu
            adaptive = cv2.adaptiveThreshold(
                mat_gray, 255, cv2.ADAPTIVE_THRESH_GAUSSIAN_C, cv2.THRESH_BINARY, 21, 5
            )
            try:
                r = _collect(adaptive, try_multi=True)
                if r:
                    return r
            finally:
                del adaptive
            return None

        res = _scan_threshold_variants(bordered)
        if res:
            return res

        for fx, interp in scale_specs:
            scaled = cv2.resize(bordered, None, fx=fx, fy=fx, interpolation=interp)
            try:
                res = _scan_threshold_variants(scaled)
                if res:
                    return res
            finally:
                del scaled

        # Optional ZBar fallback on bordered grayscale
        try:
            from pyzbar.pyzbar import decode as zbar_decode
            for decoded in zbar_decode(bordered):
                raw_data = getattr(decoded, "data", b"") or b""
                if raw_data:
                    if raw_data.startswith((b"\x1f\x8b", b"\x78\x9c", b"\x78\xda", b"\x78\x01")):
                        s = "B64:" + base64.b64encode(raw_data).decode("ascii")
                    else:
                        try:
                            s = raw_data.decode("utf-8").strip()
                        except UnicodeDecodeError:
                            s = "B64:" + base64.b64encode(raw_data).decode("ascii")
                    if s:
                        found.append(s)
                        if _score_qr_candidate(s) >= 90:
                            return s
        except Exception:
            pass
    finally:
        del bordered

    # Pass 3: scan dense quadrants with bounded upscale (never exceeding MAX_QR_ROI_UPSCALED_DIM)
    if not skip_roi and h >= 300 and w >= 300:
        rois = [
            gray_base[h // 2:, :],
            gray_base[:, :w // 2],
            gray_base[h // 2:, :w // 2],
            gray_base[:h // 2, :],
        ]
        for roi in rois:
            rh, rw = roi.shape[:2]
            roi_max = max(rh, rw)
            roi_scale = min(2.0, MAX_QR_ROI_UPSCALED_DIM / float(max(roi_max, 1)))
            if roi_scale > 1.05:
                upscaled = cv2.resize(roi, None, fx=roi_scale, fy=roi_scale, interpolation=cv2.INTER_CUBIC)
            else:
                upscaled = roi
            upscaled_pad = cv2.copyMakeBorder(upscaled, 24, 24, 24, 24, cv2.BORDER_CONSTANT, value=255)
            if upscaled is not roi:
                del upscaled
            try:
                res = _collect(upscaled_pad)
                if res:
                    return res
                _, otsu_roi = cv2.threshold(upscaled_pad, 0, 255, cv2.THRESH_BINARY | cv2.THRESH_OTSU)
                try:
                    res = _collect(otsu_roi)
                    if res:
                        return res
                finally:
                    del otsu_roi
            finally:
                del upscaled_pad

    return _pick_best_qr_candidate(found)


def _apply_exif_orientation_lightweight(gray_pil: "Image.Image", orientation: int) -> "Image.Image":
    """Apply EXIF orientation on an already grayscale-converted PIL image to avoid RGB transpose copies."""
    if orientation == 3:
        return gray_pil.transpose(Image.Transpose.ROTATE_180)
    if orientation == 6:
        return gray_pil.transpose(Image.Transpose.ROTATE_270)
    if orientation == 8:
        return gray_pil.transpose(Image.Transpose.ROTATE_90)
    if orientation == 2:
        return gray_pil.transpose(Image.Transpose.FLIP_LEFT_RIGHT)
    if orientation == 4:
        return gray_pil.transpose(Image.Transpose.FLIP_TOP_BOTTOM)
    if orientation == 5:
        return gray_pil.transpose(Image.Transpose.TRANSPOSE)
    if orientation == 7:
        return gray_pil.transpose(Image.Transpose.TRANSVERSE)
    return gray_pil


def _open_jpeg_reduced_gray_array(image_bytes: bytes, orig_w: int, orig_h: int) -> Optional[Any]:
    """
    Decode JPEG directly into reduced grayscale inside OpenCV/libjpeg-turbo C memory
    (avoiding 144+ MB full-res RGB allocations on 12MP-48MP camera photos while keeping EXIF upright).
    """
    max_side = max(orig_w, orig_h)
    if max_side > 8500:
        flag = cv2.IMREAD_REDUCED_GRAYSCALE_4
    elif max_side > 2200:
        flag = cv2.IMREAD_REDUCED_GRAYSCALE_2
    else:
        flag = cv2.IMREAD_GRAYSCALE
    nparr = np.frombuffer(image_bytes, np.uint8)
    arr = cv2.imdecode(nparr, flag)
    if arr is None or getattr(arr, "size", 0) == 0:
        return None
    h, w = arr.shape[:2]
    if max(h, w) > 4096:
        scale = 3600.0 / float(max(h, w))
        resized = cv2.resize(arr, None, fx=scale, fy=scale, interpolation=cv2.INTER_AREA)
        del arr
        return resized
    return arr


def _find_dense_qr_boxes(gray_arr: Any, max_boxes: int = 6) -> List[Tuple[int, int, int, int]]:
    """
    Locate tight square dense-texture candidate regions (e.g., QR code printed on a card or A4 sheet)
    using a <=1000px preview (<1 MB) so cropped ROIs decode reliably without high-res memory overhead.
    """
    mh, mw = gray_arr.shape[:2]
    max_dim = max(mh, mw)
    if max_dim < 200:
        return []
    prev_scale = min(1.0, 1000.0 / float(max_dim))
    prev = (
        cv2.resize(gray_arr, None, fx=prev_scale, fy=prev_scale, interpolation=cv2.INTER_AREA)
        if prev_scale < 0.99
        else gray_arr
    )
    kernel_bh = cv2.getStructuringElement(cv2.MORPH_RECT, (9, 9))
    bh = cv2.morphologyEx(prev, cv2.MORPH_BLACKHAT, kernel_bh)
    _, th = cv2.threshold(bh, 0, 255, cv2.THRESH_BINARY | cv2.THRESH_OTSU)
    kernel_close = cv2.getStructuringElement(cv2.MORPH_RECT, (11, 11))
    closed = cv2.morphologyEx(th, cv2.MORPH_CLOSE, kernel_close)
    contours, _ = cv2.findContours(closed, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
    ph, pw = prev.shape[:2]
    if prev is not gray_arr:
        del prev
    del bh, th, closed

    scored: List[Tuple[float, Tuple[int, int, int, int]]] = []
    inv_s = 1.0 / prev_scale
    for c in contours:
        x, y, w, h = cv2.boundingRect(c)
        if w < 24 or h < 24:
            continue
        aspect = w / float(h)
        if not (0.58 <= aspect <= 1.72):
            continue
        area = w * h
        if area > 0.72 * pw * ph:
            continue
        fill = cv2.contourArea(c) / float(area)
        if fill < 0.42:
            continue
        score = fill * area * (1.0 - abs(1.0 - aspect) * 0.5)
        pad_x = int(w * inv_s * 0.28) + 28
        pad_y = int(h * inv_s * 0.28) + 28
        x1 = max(0, int(x * inv_s) - pad_x)
        y1 = max(0, int(y * inv_s) - pad_y)
        x2 = min(mw, int((x + w) * inv_s) + pad_x)
        y2 = min(mh, int((y + h) * inv_s) + pad_y)
        scored.append((score, (y1, y2, x1, x2)))

    scored.sort(reverse=True, key=lambda t: t[0])
    return [b for _, b in scored[:max_boxes]]


def _decode_gray_master_with_tiles(gray_arr: Any) -> Optional[str]:
    """Scan bounded full-frame first, then dense-contour QR ROIs, then overlapping quadrant tiles."""
    candidates: List[str] = []
    mh, mw = gray_arr.shape[:2]
    max_dim = max(mh, mw)

    # Pass A: full frame bounded to <= 1800px
    if max_dim > 1800:
        scale = 1800.0 / float(max_dim)
        full_arr = cv2.resize(gray_arr, None, fx=scale, fy=scale, interpolation=cv2.INTER_AREA)
    else:
        full_arr = gray_arr
    try:
        res = _decode_qr_variants(full_arr, skip_roi=max_dim > 1500)
    finally:
        if full_arr is not gray_arr:
            del full_arr
    if res:
        if _score_qr_candidate(res) >= 90:
            return res
        candidates.append(res)

    # Pass B: tight dense-contour candidate ROIs (solves small/corner QRs on full-page photos in <2 MB)
    for y1, y2, x1, x2 in _find_dense_qr_boxes(gray_arr):
        roi = gray_arr[y1:y2, x1:x2]
        rh, rw = roi.shape[:2]
        rmax = max(rh, rw)
        if rmax > MAX_QR_WORK_DIM:
            rscale = MAX_QR_WORK_DIM / float(rmax)
            roi_work = cv2.resize(roi, None, fx=rscale, fy=rscale, interpolation=cv2.INTER_AREA)
        else:
            roi_work = roi
        try:
            r_res = _decode_qr_variants(roi_work, skip_roi=True)
            if not r_res and max(roi_work.shape[:2]) <= 1400:
                blur = cv2.GaussianBlur(roi_work, (0, 0), 1.4)
                sharp = cv2.addWeighted(roi_work, 1.65, blur, -0.65, 0)
                del blur
                try:
                    r_res = _decode_qr_variants(sharp, skip_roi=True)
                finally:
                    del sharp
        finally:
            if roi_work is not roi:
                del roi_work
        if r_res:
            if _score_qr_candidate(r_res) >= 90:
                return r_res
            candidates.append(r_res)

    # Pass C: overlapping quadrants + center crop (no fractional downscaling up to MAX_QR_WORK_DIM)
    if max_dim > 1500:
        boxes = [
            (0, int(mh * 0.55), 0, int(mw * 0.55)),
            (0, int(mh * 0.55), int(mw * 0.45), mw),
            (int(mh * 0.45), mh, 0, int(mw * 0.55)),
            (int(mh * 0.45), mh, int(mw * 0.45), mw),
            (int(mh * 0.22), int(mh * 0.78), int(mw * 0.22), int(mw * 0.78)),
        ]
        for y1, y2, x1, x2 in boxes:
            tile = gray_arr[y1:y2, x1:x2]
            th, tw = tile.shape[:2]
            tmax = max(th, tw)
            if tmax > MAX_QR_WORK_DIM:
                tscale = MAX_QR_WORK_DIM / float(tmax)
                tile_work = cv2.resize(tile, None, fx=tscale, fy=tscale, interpolation=cv2.INTER_AREA)
            else:
                tile_work = tile
            try:
                t_res = _decode_qr_variants(tile_work, skip_roi=True)
            finally:
                if tile_work is not tile:
                    del tile_work
            if t_res:
                if _score_qr_candidate(t_res) >= 90:
                    return t_res
                candidates.append(t_res)

    return _pick_best_qr_candidate(candidates)


def extract_qr_from_image_bytes(image_bytes: bytes) -> Optional[str]:
    """
    Detects and decodes the highest-priority QR code string from raw image bytes
    using a strict memory-bounded grayscale + overlapping-tile pipeline safe for 512 MiB containers.
    """
    if not HAS_OPENCV:
        logger.warning("OpenCV is not available for server-side QR decoding.")
        return None

    try:
        # Fast header inspection (zero pixel decoding) to pick optimal low-RSS decoder
        if HAS_PIL:
            pil_img = None
            bg = None
            try:
                pil_img = Image.open(io.BytesIO(image_bytes))
                orig_w, orig_h = pil_img.size
                fmt = getattr(pil_img, "format", "") or ""
                has_alpha = pil_img.mode in ("RGBA", "LA") or (
                    pil_img.mode == "P" and "transparency" in pil_img.info
                )
                exif_orient = 1
                try:
                    exif_orient = int(pil_img.getexif().get(274, 1) or 1)
                except Exception:
                    exif_orient = 1

                if fmt == "JPEG" and not has_alpha:
                    pil_img.close()
                    pil_img = None
                    gray_arr = _open_jpeg_reduced_gray_array(image_bytes, orig_w, orig_h)
                    if gray_arr is not None:
                        try:
                            return _decode_gray_master_with_tiles(gray_arr)
                        finally:
                            del gray_arr
                            gc.collect()

                # PNG / WebP / transparent images
                if has_alpha:
                    if max(pil_img.size) > MAX_QR_WORK_DIM:
                        pil_img.thumbnail((MAX_QR_WORK_DIM, MAX_QR_WORK_DIM), Image.Resampling.LANCZOS)
                    rgba = pil_img.convert("RGBA")
                    bg = Image.new("RGB", rgba.size, (255, 255, 255))
                    bg.paste(rgba, (0, 0), rgba)
                    rgba.close()
                    del rgba
                    gray_pil = bg.convert("L")
                    bg.close()
                    bg = None
                else:
                    if max(pil_img.size) > 4096:
                        pil_img.thumbnail((3600, 3600), Image.Resampling.BILINEAR)
                    gray_pil = pil_img if pil_img.mode == "L" else pil_img.convert("L")

                pil_img.close()
                pil_img = None

                rotated = _apply_exif_orientation_lightweight(gray_pil, exif_orient)
                if rotated is not gray_pil:
                    gray_pil.close()
                    gray_pil = rotated
                gray_arr = np.array(gray_pil, dtype=np.uint8)
                gray_pil.close()
                del gray_pil
                try:
                    return _decode_gray_master_with_tiles(gray_arr)
                finally:
                    del gray_arr
                    gc.collect()
            except Exception:
                pass
            finally:
                if bg is not None:
                    try:
                        bg.close()
                    except Exception:
                        pass
                if pil_img is not None:
                    try:
                        pil_img.close()
                    except Exception:
                        pass

        # Fallback to OpenCV bounded grayscale decode if PIL could not parse header
        nparr = np.frombuffer(image_bytes, np.uint8)
        fb_flag = cv2.IMREAD_REDUCED_GRAYSCALE_2 if len(image_bytes) > 1_500_000 else cv2.IMREAD_GRAYSCALE
        img = cv2.imdecode(nparr, fb_flag)
        if img is None:
            img = cv2.imdecode(nparr, cv2.IMREAD_GRAYSCALE)
        if img is not None:
            try:
                return _decode_gray_master_with_tiles(_ensure_bounded_grayscale(img))
            finally:
                del img
                gc.collect()
    except Exception as exc:
        logger.warning("OpenCV QR extraction stage=image_decode error=%s", type(exc).__name__)

    return None


def extract_qr_from_pdf_bytes(pdf_bytes: bytes, pdf_password: Optional[str] = None) -> Optional[str]:
    """
    Extracts the highest-priority QR code from embedded images in an e-Aadhaar PDF.
    """
    if not HAS_PYPDF:
        logger.warning("pypdf is not available for server-side PDF extraction.")
        return None

    candidates: List[str] = []
    try:
        reader = pypdf.PdfReader(io.BytesIO(pdf_bytes))
        if reader.is_encrypted:
            pwd_to_try = (pdf_password or "").strip()
            dec_ok = False
            try:
                if reader.decrypt("") != 0:
                    dec_ok = True
            except Exception:
                dec_ok = False
            if not dec_ok and pwd_to_try:
                try:
                    if reader.decrypt(pwd_to_try) != 0:
                        dec_ok = True
                except Exception:
                    dec_ok = False
            if not dec_ok:
                raise EncryptedPdfError("PDF is password-protected or the password is incorrect.")

        for page in reader.pages[:5]:
            for img_file in page.images:
                img_data = getattr(img_file, "data", None) or b""
                if not img_data or len(img_data) > 15 * 1024 * 1024:
                    continue
                qr_val = extract_qr_from_image_bytes(img_data)
                del img_data
                gc.collect()
                if qr_val:
                    if _score_qr_candidate(qr_val) >= 90:
                        return qr_val
                    candidates.append(qr_val)
    except EncryptedPdfError:
        raise
    except Exception as exc:
        logger.warning("PDF QR extraction stage=pdf_extract error=%s", type(exc).__name__)

    return _pick_best_qr_candidate(candidates)


# ---------------------------------------------------------------------------
# Test Synthetic Payload Generator
# ---------------------------------------------------------------------------
def create_synthetic_signed_qr(
    name: str = "Ramesh Kumar Sharma",
    dob: str = "15-05-1994",
    gender: str = "M",
    careof: str = "S/O: Ram Lal Sharma",
    district: str = "Muzaffarpur",
    vtc: str = "Chaturshi",
    pincode: str = "843128",
    state: str = "Bihar",
    last_four_mobile: str = "9012"
) -> Tuple[str, str]:
    """
    Generates a valid, cryptographically signed synthetic Secure QR payload
    and returns (encoded_qr_string, public_key_pem).
    Used exclusively for test suites and sandbox validation.
    """
    store = UidaiCertificateStore.get_default()
    priv_key, pub_key, pub_pem = store.get_or_create_test_identity()

    ref_id = f"5489{datetime.now(timezone.utc).strftime('%Y%m%d%H%M%S')}001"
    fields = [
        "V2", "3", ref_id, name, dob, gender, careof, district,
        "Near Shiv Mandir", "House No 12", "Ward 4", pincode,
        "Chaturshi SO", state, "Main Bazar Road", "Minapur", vtc, last_four_mobile
    ]

    signed_data = b"".join(f.encode("iso-8859-1") + DELIMITER for f in fields)
    # JPEG stub (1x1 pixel JPEG)
    photo_stub = b"\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x01\x00`\x00`\x00\x00\xff\xdb\x00C\x00\xff\xd9"
    signed_data += photo_stub

    signature = priv_key.sign(signed_data, padding.PKCS1v15(), hashes.SHA256())
    decompressed = signed_data + signature
    gz_data = gzip.compress(decompressed)
    num = int.from_bytes(gz_data, byteorder="big")

    return str(num), pub_pem
