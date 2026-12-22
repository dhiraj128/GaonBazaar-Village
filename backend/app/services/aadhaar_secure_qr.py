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
import zipfile
from datetime import date, datetime, timedelta, timezone
from typing import Optional, Dict, Any, List, Tuple
from pathlib import Path
import importlib.util

from cryptography import x509
from cryptography.x509.oid import NameOID
from cryptography.hazmat.backends import default_backend
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import padding, rsa
from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat
from cryptography.exceptions import InvalidSignature

Image = None
ImageOps = None
cv2 = None
np = None
zxingcpp = None
pypdf = None
pypdfium2 = None
LET = None
XMLVerifier = None
SignatureConfiguration = None
SignatureMethod = None
DigestAlgorithm = None

HAS_PIL = importlib.util.find_spec("PIL") is not None
HAS_OPENCV = importlib.util.find_spec("cv2") is not None and importlib.util.find_spec("numpy") is not None
HAS_ZXING = importlib.util.find_spec("zxingcpp") is not None
HAS_PYPDF = importlib.util.find_spec("pypdf") is not None
HAS_PYPDFIUM2 = importlib.util.find_spec("pypdfium2") is not None and importlib.util.find_spec("numpy") is not None
HAS_SIGNXML = importlib.util.find_spec("signxml") is not None and importlib.util.find_spec("lxml") is not None


def _ensure_pil() -> bool:
    global Image, ImageOps, HAS_PIL
    if Image is not None:
        return True
    if not HAS_PIL:
        return False
    try:
        from PIL import Image as _Image, ImageOps as _ImageOps
        Image = _Image
        ImageOps = _ImageOps
        return True
    except ImportError:
        HAS_PIL = False
        return False


def _ensure_cv2() -> bool:
    global cv2, np, HAS_OPENCV
    if cv2 is not None and np is not None:
        return True
    if not HAS_OPENCV:
        return False
    try:
        import cv2 as _cv2
        import numpy as _np
        cv2 = _cv2
        np = _np
        return True
    except ImportError:
        HAS_OPENCV = False
        return False


def _ensure_numpy() -> bool:
    global np
    if np is not None:
        return True
    try:
        import numpy as _np
        np = _np
        return True
    except ImportError:
        return False


def _ensure_zxing() -> bool:
    global zxingcpp, HAS_ZXING
    if zxingcpp is not None:
        return True
    if not HAS_ZXING:
        return False
    try:
        import zxingcpp as _zx
        zxingcpp = _zx
        return True
    except ImportError:
        HAS_ZXING = False
        return False


def _ensure_pypdf() -> bool:
    global pypdf, HAS_PYPDF
    if pypdf is not None:
        return True
    if not HAS_PYPDF:
        return False
    try:
        import pypdf as _pypdf
        pypdf = _pypdf
        return True
    except ImportError:
        HAS_PYPDF = False
        return False


def _ensure_pypdfium2() -> bool:
    global pypdfium2, HAS_PYPDFIUM2
    if pypdfium2 is not None and _ensure_numpy():
        return True
    if not HAS_PYPDFIUM2:
        return False
    try:
        import pypdfium2 as _pypdfium2
        if not _ensure_numpy():
            return False
        pypdfium2 = _pypdfium2
        return True
    except ImportError:
        HAS_PYPDFIUM2 = False
        return False


def _ensure_signxml() -> bool:
    global LET, XMLVerifier, SignatureConfiguration, SignatureMethod, DigestAlgorithm, HAS_SIGNXML
    if XMLVerifier is not None:
        return True
    if not HAS_SIGNXML:
        return False
    try:
        import lxml.etree as _LET
        from signxml import XMLVerifier as _XMLVerifier, SignatureConfiguration as _SignatureConfiguration
        from signxml.algorithms import SignatureMethod as _SignatureMethod, DigestAlgorithm as _DigestAlgorithm
        LET = _LET
        XMLVerifier = _XMLVerifier
        SignatureConfiguration = _SignatureConfiguration
        SignatureMethod = _SignatureMethod
        DigestAlgorithm = _DigestAlgorithm
        return True
    except ImportError:
        HAS_SIGNXML = False
        return False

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


class EncryptedOfflineXmlError(AadhaarQrError):
    """Raised when an uploaded Offline e-KYC ZIP requires or failed Share Code decryption"""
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
        self._x509_certificates: List[Tuple[str, x509.Certificate]] = []  # for XMLDSig verification
        self._certificate_records: List[Dict[str, Any]] = []
        self._rejected_certificates: List[Dict[str, Any]] = []
        self._seen_keys: set[str] = set()
        self._test_keypair: Optional[Tuple[rsa.RSAPrivateKey, rsa.RSAPublicKey, str]] = None
        self._test_xml_cert: Optional[x509.Certificate] = None
        self.reload()

    def reload(self, allow_expired: Optional[bool] = None):
        """Loads and validates all certificates from directory and environment configuration."""
        if allow_expired is not None:
            self.allow_expired = allow_expired
        self._certificates.clear()
        self._x509_certificates.clear()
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
            if parsed_cert is not None:
                self._x509_certificates.append((source_name, parsed_cert))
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

    def get_x509_certificates(self) -> List[Tuple[str, x509.Certificate]]:
        """Returns all active validated X.509 certificates for XMLDSig validation."""
        return list(self._x509_certificates)

    def get_or_create_test_xml_certificate(self) -> Tuple[rsa.RSAPrivateKey, x509.Certificate]:
        """Generates a self-signed X.509 certificate for synthetic Offline e-KYC XML test harness verification."""
        priv, pub, _ = self.get_or_create_test_identity()
        if self._test_xml_cert is None:
            from datetime import timedelta
            subj = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "GaonBazaar Test UIDAI Offline XML Signer")])
            now = datetime.now(timezone.utc)
            self._test_xml_cert = (
                x509.CertificateBuilder()
                .subject_name(subj)
                .issuer_name(subj)
                .public_key(pub)
                .serial_number(x509.random_serial_number())
                .not_valid_before(now - timedelta(days=1))
                .not_valid_after(now + timedelta(days=365))
                .add_extension(
                    x509.KeyUsage(
                        digital_signature=True,
                        content_commitment=False,
                        key_encipherment=False,
                        data_encipherment=False,
                        key_agreement=False,
                        key_cert_sign=False,
                        crl_sign=False,
                        encipher_only=False,
                        decipher_only=False,
                    ),
                    critical=True,
                )
                .sign(priv, hashes.SHA256())
            )
        return priv, self._test_xml_cert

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
                decoded_raw = base64.b64decode(b64_part)
            except Exception:
                logger.warning("Aadhaar QR stage=format_detection reason=invalid_b64_prefix len=%d", len(b64_part))
                raise MalformedQrPayloadError(
                    "Camera binary QR payload was corrupted. Please tap Retry Scan or upload your e-Aadhaar PDF.",
                    reason_code="invalid_b64_prefix",
                    stage="format_detection",
                )

            has_magic_prefix = (
                0 <= decoded_raw.find(b"\x1f\x8b") < 32
                or any(0 <= decoded_raw.find(m) < 16 for m in (b"\x78\x9c", b"\x78\xda", b"\x78\x01"))
            )
            if has_magic_prefix:
                raw_bytes = decoded_raw
                detected_format = "binary_camera_raw_bytes"
            else:
                ascii_probe = decoded_raw.decode("latin-1", errors="ignore").strip()
                compact_probe = re.sub(r"[\s\r\n\x00\ufeff\u200b\u200c\u200d\u2060]", "", ascii_probe)
                lowered_probe = ascii_probe.lstrip().lower()
                if compact_probe.isascii() and compact_probe.isdigit() and len(compact_probe) >= 50:
                    if hasattr(sys, "set_int_max_str_digits"):
                        cur_lim = sys.get_int_max_str_digits()
                        if cur_lim != 0 and len(compact_probe) >= cur_lim:
                            sys.set_int_max_str_digits(max(20000, len(compact_probe) + 128))
                    val = int(compact_probe)
                    byte_len = max(1, (val.bit_length() + 7) // 8)
                    raw_bytes = val.to_bytes(byte_len, byteorder="big")
                    detected_format = "base10_secure_qr_from_raw_bytes"
                elif "<printletterbarcodedata" in lowered_probe or (
                    lowered_probe.startswith("<?xml")
                    and "<offlinepaperlesskyc" not in lowered_probe
                    and "<signature" not in lowered_probe
                ):
                    logger.warning("Aadhaar QR stage=format_detection format=legacy_xml_unsigned len=%d", len(decoded_raw))
                    raise UnsupportedLegacyAadhaarFormatError(
                        "Legacy XML Aadhaar QR does not contain UIDAI's digital signature. Please upload a newly downloaded e-Aadhaar PDF or Offline e-KYC XML ZIP with Share Code from myaadhaar.uidai.gov.in, or scan the newer Secure QR.",
                        reason_code="legacy_xml_unsigned",
                        stage="format_detection",
                    )
                elif lowered_probe.startswith(("upi://", "http://", "https://", "wifi:", "begin:vcard")):
                    fmt = "upi_qr" if lowered_probe.startswith("upi://") else "non_aadhaar_url_or_text"
                    logger.warning("Aadhaar QR stage=format_detection format=%s len=%d", fmt, len(decoded_raw))
                    raise UnsupportedAadhaarFormatError(
                        "Scanned QR is a web link or payment code, not an Aadhaar Secure QR. Please scan the large Secure QR on your Aadhaar card or e-Aadhaar PDF.",
                        reason_code=fmt,
                        stage="format_detection",
                    )
                else:
                    raw_bytes = decoded_raw
                    detected_format = "binary_camera_raw_bytes"
        else:
            lowered = sanitized.lstrip().lower()
            is_signed_offline_xml = "<offlinepaperlesskyc" in lowered and "<signature" in lowered
            if not is_signed_offline_xml and (
                "<printletterbarcodedata" in lowered or lowered.startswith("<?xml")
            ):
                logger.warning("Aadhaar QR stage=format_detection format=legacy_xml_unsigned len=%d", len(sanitized))
                raise UnsupportedLegacyAadhaarFormatError(
                    "Legacy XML Aadhaar QR does not contain UIDAI's digital signature. Please upload a newly downloaded e-Aadhaar PDF or Offline e-KYC XML ZIP with Share Code from myaadhaar.uidai.gov.in, or scan the newer Secure QR.",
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
            if _ensure_pil():
                img = Image.open(io.BytesIO(photo_bytes))
                buf = io.BytesIO()
                img.save(buf, format="JPEG", quality=85)
                b64 = base64.b64encode(buf.getvalue()).decode("ascii")
                return f"data:image/jpeg;base64,{b64}"
        except Exception as exc:
            logger.debug("Photo extraction notice: %s", exc)
            return None
        return None

    def verify_offline_ekyc_xml_bytes(
        self,
        xml_bytes: bytes,
        *,
        allow_test_identity: bool = False,
    ) -> Dict[str, Any]:
        """
        Cryptographically verifies UIDAI Paperless Offline e-KYC XML (<OfflinePaperlessKyc>)
        against trusted non-expired UIDAI X.509 certificates using W3C XMLDSig.
        Extracts demographic fields strictly from the verified signed_xml subtree.
        """
        if not _ensure_signxml():
            raise NoCertificateConfiguredError(
                "Offline e-KYC XML verification libraries are not installed on this server."
            )

        if not xml_bytes or len(xml_bytes) > 10 * 1024 * 1024:
            raise MalformedQrPayloadError(
                "Uploaded Offline e-KYC XML is empty or exceeds maximum allowed size.",
                reason_code="offline_xml_invalid_size",
                stage="offline_xml_parse",
            )

        parser = LET.XMLParser(resolve_entities=False, no_network=True, huge_tree=False)
        try:
            root = LET.fromstring(xml_bytes, parser=parser)
        except Exception as exc:
            logger.warning("Offline XML parse failed: %s", type(exc).__name__)
            raise MalformedQrPayloadError(
                "Could not parse Offline e-KYC XML file. Please upload an unmodified file from myaadhaar.uidai.gov.in.",
                reason_code="offline_xml_parse_error",
                stage="offline_xml_parse",
            ) from exc

        root_local = LET.QName(root).localname.lower() if root is not None else ""
        if root_local != "offlinepaperlesskyc":
            if root_local == "printletterbarcodedata":
                raise UnsupportedLegacyAadhaarFormatError(
                    "Legacy XML Aadhaar data does not contain UIDAI's digital signature. Please upload an e-Aadhaar PDF or Offline e-KYC XML ZIP from myaadhaar.uidai.gov.in.",
                    reason_code="legacy_xml_unsigned",
                    stage="format_detection",
                )
            raise UnsupportedAadhaarFormatError(
                "Uploaded XML is not an official UIDAI Offline e-KYC XML document.",
                reason_code="offline_xml_unexpected_root",
                stage="format_detection",
            )

        has_signature = root.find(".//{http://www.w3.org/2000/09/xmldsig#}Signature") is not None
        if not has_signature:
            raise InvalidAadhaarSignatureError(
                "Offline e-KYC XML is missing UIDAI's cryptographic XML digital signature.",
                reason_code="offline_xml_missing_signature",
                stage="signature_verify",
            )

        trusted_certs = list(self.cert_store.get_x509_certificates())
        if allow_test_identity:
            _, test_cert = self.cert_store.get_or_create_test_xml_certificate()
            trusted_certs.append(("TEST_SYNTHETIC_XML_CERT", test_cert))

        if not trusted_certs:
            raise NoCertificateConfiguredError(
                "No valid trusted UIDAI X.509 certificate available for Offline e-KYC XML verification."
            )

        verify_cfg = SignatureConfiguration(
            require_x509=False,
            signature_methods=frozenset({
                SignatureMethod.RSA_SHA256,
                SignatureMethod.RSA_SHA384,
                SignatureMethod.RSA_SHA512,
                SignatureMethod.RSA_SHA1,
            }),
            digest_algorithms=frozenset({
                DigestAlgorithm.SHA256,
                DigestAlgorithm.SHA384,
                DigestAlgorithm.SHA512,
                DigestAlgorithm.SHA1,
            }),
        )

        verified_res = None
        matched_source = None
        for cert_source, cert_obj in trusted_certs:
            try:
                verified_res = XMLVerifier().verify(
                    xml_bytes,
                    x509_cert=cert_obj,
                    expect_config=verify_cfg,
                )
                matched_source = cert_source
                break
            except Exception:
                continue

        if verified_res is None or getattr(verified_res, "signed_xml", None) is None:
            logger.warning("Offline e-KYC XML signature verification rejected against %d trusted certs.", len(trusted_certs))
            raise InvalidAadhaarSignatureError(
                "UIDAI digital signature verification failed on Offline e-KYC XML. Please upload an unmodified file downloaded directly from myaadhaar.uidai.gov.in.",
                reason_code="signature_invalid",
                stage="signature_verify",
            )

        # Parse demographic fields STRICTLY from cryptographically signed subtree
        signed_root = verified_res.signed_xml

        def _find_child_ci(parent, target_local: str):
            if parent is None:
                return None
            for el in parent:
                if isinstance(el.tag, str) and LET.QName(el).localname.lower() == target_local:
                    return el
            return None

        uid_data_el = _find_child_ci(signed_root, "uiddata")
        uid_data = uid_data_el if uid_data_el is not None else signed_root
        poi = _find_child_ci(uid_data, "poi")
        poa = _find_child_ci(uid_data, "poa")
        pht = _find_child_ci(uid_data, "pht")

        poi_attrib = dict(poi.attrib) if poi is not None else {}
        poa_attrib = dict(poa.attrib) if poa is not None else {}

        demographics = {
            "reference_id": (signed_root.get("referenceId") or signed_root.get("referenceid") or "").strip(),
            "name": (poi_attrib.get("name") or "").strip(),
            "dob": (poi_attrib.get("dob") or "").strip(),
            "gender": (poi_attrib.get("gender") or "").strip(),
            "careof": (poa_attrib.get("careof") or poa_attrib.get("co") or "").strip(),
            "house": (poa_attrib.get("house") or "").strip(),
            "street": (poa_attrib.get("street") or "").strip(),
            "landmark": (poa_attrib.get("landmark") or "").strip(),
            "loc": (poa_attrib.get("loc") or "").strip(),
            "vtc": (poa_attrib.get("vtc") or "").strip(),
            "subdist": (poa_attrib.get("subdist") or "").strip(),
            "dist": (poa_attrib.get("dist") or "").strip(),
            "state": (poa_attrib.get("state") or "").strip(),
            "pc": (poa_attrib.get("pc") or "").strip(),
        }

        ref_id = demographics["reference_id"]
        last_4 = ref_id[:4] if len(ref_id) >= 4 and ref_id[:4].isdigit() else ""
        if not last_4:
            uid_mask = (uid_data.get("uid") or "").strip() if uid_data is not None else ""
            if len(uid_mask) >= 4 and uid_mask[-4:].isdigit():
                last_4 = uid_mask[-4:]

        photo_base64 = None
        if pht is not None and pht.text:
            try:
                pht_raw = base64.b64decode(re.sub(r"\s+", "", pht.text.strip()))
                photo_base64 = self._process_photo_bytes(pht_raw)
            except Exception:
                photo_base64 = None

        cert_meta = self.cert_store.get_certificate_record(matched_source) or {}
        if matched_source == "TEST_SYNTHETIC_XML_CERT":
            cert_meta = {
                "subject_cn": "GaonBazaar Test UIDAI Offline XML Signer",
                "sha256_fingerprint": "test-synthetic-xml-cert",
                "not_valid_to": None,
            }

        sig_alg = "XMLDSig-RSA-SHA256"
        sig_method_el = root.find(".//{http://www.w3.org/2000/09/xmldsig#}SignatureMethod")
        if sig_method_el is not None:
            alg_uri = (sig_method_el.get("Algorithm") or "").lower()
            if "rsa-sha1" in alg_uri:
                sig_alg = "XMLDSig-RSA-SHA1"
            elif "rsa-sha512" in alg_uri:
                sig_alg = "XMLDSig-RSA-SHA512"

        full_address = self._build_full_address(demographics)
        return {
            "valid": True,
            "verified_offline_signature": True,
            "format_type": "offline_ekyc_xml",
            "version": "OFFLINE_XML",
            "algorithm": sig_alg,
            "matching_certificate": matched_source,
            "certificate_subject": cert_meta.get("subject_cn"),
            "certificate_fingerprint_sha256": cert_meta.get("sha256_fingerprint"),
            "certificate_valid_to": cert_meta.get("not_valid_after"),
            "reference_id": ref_id,
            "last_4_digits": last_4 or "XXXX",
            "name": demographics["name"] or "Resident",
            "dob": demographics["dob"],
            "gender": demographics["gender"],
            "address": full_address,
            "split_address": {
                "care_of": demographics["careof"],
                "house": demographics["house"],
                "street": demographics["street"],
                "landmark": demographics["landmark"],
                "locality": demographics["loc"],
                "village_town": demographics["vtc"],
                "sub_district": demographics["subdist"],
                "district": demographics["dist"],
                "state": demographics["state"],
                "pincode": demographics["pc"],
            },
            "photo_base64": photo_base64,
            "verified_at": datetime.now(timezone.utc).isoformat(),
            "message": "UIDAI Offline e-KYC XML digital signature verified successfully",
        }

    def verify_offline_ekyc_zip_bytes(
        self,
        zip_bytes: bytes,
        share_code: Optional[str] = None,
        *,
        allow_test_identity: bool = False,
    ) -> Dict[str, Any]:
        """
        Decrypts a resident-supplied UIDAI Paperless Offline e-KYC ZIP using their 4-character Share Code
        and cryptographically verifies the enclosed XML's digital signature.
        """
        if not zip_bytes or len(zip_bytes) > 12 * 1024 * 1024:
            raise MalformedQrPayloadError(
                "Uploaded Offline e-KYC ZIP is empty or exceeds maximum allowed size.",
                reason_code="offline_zip_invalid_size",
                stage="offline_zip_extract",
            )

        try:
            with zipfile.ZipFile(io.BytesIO(zip_bytes), "r") as zf:
                infos = zf.infolist()
                if not infos or len(infos) > 8:
                    raise MalformedQrPayloadError(
                        "Invalid Offline e-KYC ZIP structure.",
                        reason_code="offline_zip_invalid_entries",
                        stage="offline_zip_extract",
                    )
                xml_info = next(
                    (i for i in infos if i.filename.lower().endswith(".xml") and not i.is_dir()),
                    None,
                )
                if xml_info is None:
                    raise UnsupportedAadhaarFormatError(
                        "No Offline e-KYC XML file found inside the uploaded ZIP archive.",
                        reason_code="offline_zip_missing_xml",
                        stage="offline_zip_extract",
                    )
                if xml_info.file_size > 10 * 1024 * 1024:
                    raise MalformedQrPayloadError(
                        "Uncompressed XML inside Offline e-KYC ZIP exceeds safe limits.",
                        reason_code="offline_zip_oversized",
                        stage="offline_zip_extract",
                    )

                is_encrypted = bool(xml_info.flag_bits & 0x1)
                clean_code = (share_code or "").strip()
                if is_encrypted and not clean_code:
                    raise EncryptedOfflineXmlError(
                        "SHARE_CODE_REQUIRED: Please enter the 4-character Share Code used when downloading this Offline e-KYC ZIP.",
                        reason_code="offline_xml_share_code_required",
                        stage="offline_zip_decrypt",
                    )

                pwd_bytes = clean_code.encode("utf-8") if clean_code else None
                try:
                    with zf.open(xml_info, mode="r", pwd=pwd_bytes) as entry:
                        xml_bytes = entry.read(10 * 1024 * 1024 + 1)
                        if len(xml_bytes) > 10 * 1024 * 1024:
                            raise MalformedQrPayloadError(
                                "Uncompressed XML inside Offline e-KYC ZIP exceeds safe limits.",
                                reason_code="offline_zip_oversized",
                                stage="offline_zip_extract",
                            )
                except NotImplementedError as exc:
                    raise MalformedQrPayloadError(
                        "This Offline e-KYC ZIP uses an unsupported compression method. Please re-download from myaadhaar.uidai.gov.in.",
                        reason_code="offline_zip_unsupported_compression",
                        stage="offline_zip_decrypt",
                    ) from exc
                except (RuntimeError, zlib.error, zipfile.BadZipFile) as exc:
                    raise EncryptedOfflineXmlError(
                        "Invalid Share Code for Offline e-KYC ZIP. Please verify the 4-character Share Code and try again.",
                        reason_code="offline_xml_wrong_share_code",
                        stage="offline_zip_decrypt",
                    ) from exc
        except (EncryptedOfflineXmlError, MalformedQrPayloadError, UnsupportedAadhaarFormatError):
            raise
        except zipfile.BadZipFile as exc:
            raise MalformedQrPayloadError(
                "Uploaded file is not a valid Offline e-KYC ZIP archive.",
                reason_code="offline_zip_corrupt",
                stage="offline_zip_extract",
            ) from exc

        result = self.verify_offline_ekyc_xml_bytes(xml_bytes, allow_test_identity=allow_test_identity)
        result["format_type"] = "offline_ekyc_xml_zip"
        return result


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


def _ensure_bounded_grayscale(img, max_dim_cap: int = MAX_QR_WORK_DIM) -> Any:
    """Convert any BGR/BGRA/Gray numpy image into a memory-bounded uint8 2D grayscale array."""
    if not _ensure_cv2() or img is None or getattr(img, "size", 0) == 0:
        return img
    h, w = img.shape[:2]
    max_dim = max(h, w)
    if max_dim > max_dim_cap:
        scale = max_dim_cap / float(max_dim)
        img = cv2.resize(img, None, fx=scale, fy=scale, interpolation=cv2.INTER_AREA)
    if len(img.shape) == 3:
        ch = img.shape[2]
        if ch == 4:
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


def _barcode_to_payload_str(barcode: Any) -> Optional[str]:
    """Losslessly converts a zxingcpp.Barcode result into Secure QR text or B64: byte stream."""
    raw_bytes = bytes(getattr(barcode, "bytes", b"") or b"")
    text = (getattr(barcode, "text", "") or "").strip()
    if raw_bytes:
        if (
            0 <= raw_bytes.find(b"\x1f\x8b") < 32
            or any(0 <= raw_bytes.find(m) < 16 for m in (b"\x78\x9c", b"\x78\xda", b"\x78\x01"))
        ):
            return "B64:" + base64.b64encode(raw_bytes).decode("ascii")
        try:
            decoded = raw_bytes.decode("utf-8").strip()
            if decoded and "\ufffd" not in decoded:
                return decoded
        except UnicodeDecodeError:
            pass
        if any(b >= 0x80 or (b < 0x20 and b not in (0x09, 0x0A, 0x0D)) for b in raw_bytes):
            return "B64:" + base64.b64encode(raw_bytes).decode("ascii")
    return text or None


def _scan_zxing(
    gray_mat: Any,
    *,
    try_denoise: bool = False,
    use_global: bool = False,
) -> Tuple[Optional[str], List[Any], List[str]]:
    """Run zxing-cpp QR scanner, returning (best_secure_match, error_positions, candidates)."""
    if not _ensure_zxing() or gray_mat is None or getattr(gray_mat, "size", 0) == 0:
        return None, [], []
    candidates: List[str] = []
    error_positions: List[Any] = []
    binarizers = [zxingcpp.Binarizer.LocalAverage]
    if use_global:
        binarizers.append(zxingcpp.Binarizer.GlobalHistogram)

    for bin_mode in binarizers:
        try:
            results = zxingcpp.read_barcodes(
                gray_mat,
                formats=zxingcpp.BarcodeFormat.QRCode,
                try_rotate=True,
                try_downscale=True,
                try_invert=True,
                try_denoise=try_denoise,
                binarizer=bin_mode,
                return_errors=True,
            )
        except Exception:
            continue
        for item in results:
            if getattr(item, "valid", True):
                s = _barcode_to_payload_str(item)
                if s:
                    candidates.append(s)
                    if _score_qr_candidate(s) >= 90:
                        return s, error_positions, candidates
            else:
                pos = getattr(item, "position", None)
                if pos is not None:
                    error_positions.append(pos)
    return None, error_positions, candidates


def _corners_from_zxing_position(pos: Any, scale_inv: float = 1.0) -> Optional[List[Tuple[float, float]]]:
    try:
        pts = [pos.top_left, pos.top_right, pos.bottom_right, pos.bottom_left]
        return [(float(p.x) * scale_inv, float(p.y) * scale_inv) for p in pts]
    except Exception:
        return None


def _decode_qr_opencv_simple(detector: Any, mat: Any) -> Tuple[Optional[str], List[str]]:
    """Fast OpenCV single+multi QR check without slow whole-frame curved exhaustive passes."""
    if mat is None or getattr(mat, "size", 0) == 0:
        return None, []
    found: List[str] = []
    try:
        val, _, _ = detector.detectAndDecode(mat)
        if val and val.strip():
            s = val.strip()
            found.append(s)
            if _score_qr_candidate(s) >= 90:
                return s, found
    except Exception:
        pass
    try:
        ok, multi_vals, _, _ = detector.detectAndDecodeMulti(mat)
        if ok and multi_vals:
            for item in multi_vals:
                s = (item or "").strip()
                if s:
                    found.append(s)
                    if _score_qr_candidate(s) >= 90:
                        return s, found
    except Exception:
        pass
    return None, found


def _crop_and_rectify_corners(
    gray_arr: Any,
    corners: List[Tuple[float, float]],
    target_rect_size: int = 720,
) -> List[Any]:
    """Extract both a generously padded bbox crop and a perspective-rectified square around QR corners."""
    mh, mw = gray_arr.shape[:2]
    xs = [c[0] for c in corners]
    ys = [c[1] for c in corners]
    min_x, max_x = min(xs), max(xs)
    min_y, max_y = min(ys), max(ys)
    bw = max(12.0, max_x - min_x)
    bh = max(12.0, max_y - min_y)
    pad_x = int(bw * 0.24) + 20
    pad_y = int(bh * 0.24) + 20
    x1 = max(0, int(min_x) - pad_x)
    y1 = max(0, int(min_y) - pad_y)
    x2 = min(mw, int(max_x) + pad_x)
    y2 = min(mh, int(max_y) + pad_y)

    outputs: List[Any] = []
    if x2 - x1 >= 32 and y2 - y1 >= 32:
        outputs.append(gray_arr[y1:y2, x1:x2])

    if not _ensure_cv2():
        return outputs
    try:
        margin = int(target_rect_size * 0.10)
        inner = target_rect_size - margin
        src = np.float32(corners)
        dst = np.float32([[margin, margin], [inner, margin], [inner, inner], [margin, inner]])
        M = cv2.getPerspectiveTransform(src, dst)
        warped = cv2.warpPerspective(
            gray_arr,
            M,
            (target_rect_size, target_rect_size),
            flags=cv2.INTER_CUBIC,
            borderMode=cv2.BORDER_CONSTANT,
            borderValue=255,
        )
        outputs.append(warped)
    except Exception:
        pass
    return outputs


def _decode_local_qr_crop(crop_gray: Any) -> Tuple[Optional[str], List[str]]:
    """
    High-recall preprocessing & decoding specifically for localized/tight QR crops (<2 MB RAM):
    - quiet-zone padding
    - bicubic 2x upscaling + unsharp mask (for dense V30-V40 mobile photos)
    - Gaussian illumination division (for lamination glare and flash hotspots)
    - CLAHE local contrast + Otsu/adaptive thresholds
    """
    if not _ensure_cv2() or crop_gray is None or getattr(crop_gray, "size", 0) == 0:
        return None, []
    work = _ensure_bounded_grayscale(crop_gray, max_dim_cap=1600)
    detector = cv2.QRCodeDetector()
    found: List[str] = []

    def _try_mat(mat: Any, *, denoise: bool = False, try_global: bool = True, try_cv: bool = True) -> Optional[str]:
        zx_best, _, zx_cands = _scan_zxing(mat, try_denoise=denoise, use_global=try_global)
        found.extend(zx_cands)
        if zx_best:
            return zx_best
        if try_cv:
            cv_best, cv_cands = _decode_qr_opencv_simple(detector, mat)
            found.extend(cv_cands)
            if cv_best:
                return cv_best
        return None

    bordered = cv2.copyMakeBorder(work, 32, 32, 32, 32, cv2.BORDER_CONSTANT, value=255)
    try:
        # 1. Direct & denoised ZXing + OpenCV
        hit = _try_mat(bordered, denoise=False, try_global=True, try_cv=True)
        if hit:
            return hit, found

        h, w = bordered.shape[:2]
        max_hw = max(h, w)

        # 2. Upscale + Unsharp Mask (fixes dense slightly blurred/compressed mobile QR photos)
        scale_up = 2.0 if max_hw <= 920 else (1.5 if max_hw <= 1200 else 1.0)
        if scale_up > 1.05:
            up = cv2.resize(bordered, None, fx=scale_up, fy=scale_up, interpolation=cv2.INTER_CUBIC)
        else:
            up = bordered
        try:
            blur_u = cv2.GaussianBlur(up, (0, 0), 1.5)
            sharp_u = cv2.addWeighted(up, 1.8, blur_u, -0.8, 0)
            del blur_u
            try:
                hit = _try_mat(sharp_u, denoise=True, try_global=True, try_cv=True)
                if hit:
                    return hit, found
            finally:
                del sharp_u

            # 3. Illumination / Glare normalization (eliminates PVC lamination glare & shadows)
            k = max(31, (min(up.shape[:2]) // 7) | 1)
            bg_illum = cv2.GaussianBlur(up, (k, k), 0)
            norm = cv2.divide(up, np.maximum(bg_illum, 1), scale=255)
            del bg_illum
            try:
                hit = _try_mat(norm, denoise=True, try_global=True, try_cv=True)
                if hit:
                    return hit, found
                blur_n = cv2.GaussianBlur(norm, (0, 0), 1.4)
                sharp_n = cv2.addWeighted(norm, 1.75, blur_n, -0.75, 0)
                del blur_n
                try:
                    hit = _try_mat(sharp_n, denoise=False, try_global=True, try_cv=True)
                    if hit:
                        return hit, found
                finally:
                    del sharp_n
            finally:
                del norm

            # 4. CLAHE contrast enhancement + Otsu + Curved OpenCV fallback on crop
            clahe = cv2.createCLAHE(clipLimit=2.5, tileGridSize=(8, 8)).apply(up)
            try:
                hit = _try_mat(clahe, denoise=False, try_global=True, try_cv=False)
                if hit:
                    return hit, found
                _, otsu = cv2.threshold(clahe, 0, 255, cv2.THRESH_BINARY | cv2.THRESH_OTSU)
                try:
                    hit = _try_mat(otsu, denoise=False, try_global=False, try_cv=True)
                    if hit:
                        return hit, found
                finally:
                    del otsu
            finally:
                del clahe
        finally:
            if up is not bordered:
                del up

        try:
            curved_val, _ = detector.detectAndDecodeCurved(bordered)
            if curved_val and curved_val.strip():
                s = curved_val.strip()
                found.append(s)
                if _score_qr_candidate(s) >= 90:
                    return s, found
        except Exception:
            pass
    finally:
        del bordered

    return _pick_best_qr_candidate(found), found


def _decode_qr_variants(img, *, skip_roi: bool = False) -> Optional[str]:
    gray_base = _ensure_bounded_grayscale(img)
    if gray_base is None or gray_base.size == 0:
        return None

    found: List[str] = []
    zx_best, err_positions, zx_cands = _scan_zxing(gray_base, try_denoise=False, use_global=True)
    found.extend(zx_cands)
    if zx_best:
        return zx_best

    for pos in err_positions[:3]:
        corners = _corners_from_zxing_position(pos)
        if corners:
            for crop_or_rect in _crop_and_rectify_corners(gray_base, corners):
                best_c, c_list = _decode_local_qr_crop(crop_or_rect)
                found.extend(c_list)
                if best_c and _score_qr_candidate(best_c) >= 90:
                    return best_c

    if max(gray_base.shape[:2]) <= 1400 or skip_roi:
        best_local, local_cands = _decode_local_qr_crop(gray_base)
        found.extend(local_cands)
        if best_local and _score_qr_candidate(best_local) >= 90:
            return best_local

    return _pick_best_qr_candidate(found)


def _apply_exif_orientation_lightweight(gray_pil: Any, orientation: int) -> Any:
    """Apply EXIF orientation on an already grayscale-converted PIL image to avoid RGB transpose copies."""
    if not _ensure_pil():
        return gray_pil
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


def _apply_exif_orientation_gray_array(arr: Any, orientation: int) -> Any:
    """Apply EXIF orientation directly on a 2D grayscale numpy array without PIL copies."""
    if arr is None or orientation == 1 or not _ensure_cv2():
        return arr
    if orientation == 3:
        return cv2.rotate(arr, cv2.ROTATE_180)
    if orientation == 6:
        return cv2.rotate(arr, cv2.ROTATE_90_CLOCKWISE)
    if orientation == 8:
        return cv2.rotate(arr, cv2.ROTATE_90_COUNTERCLOCKWISE)
    if orientation == 2:
        return cv2.flip(arr, 1)
    if orientation == 4:
        return cv2.flip(arr, 0)
    if orientation == 5:
        return cv2.transpose(arr)
    if orientation == 7:
        flipped = cv2.flip(arr, 1)
        rot = cv2.rotate(flipped, cv2.ROTATE_90_COUNTERCLOCKWISE)
        del flipped
        return rot
    return arr


def _open_jpeg_reduced_gray_array(
    image_bytes: bytes, orig_w: int, orig_h: int, exif_orient: int = 1
) -> Optional[Any]:
    """
    Decode JPEG directly into single-channel grayscale inside OpenCV/libjpeg-turbo C memory,
    preserving full native sharpness up to ~24 MP (only reducing >24 MP phone photos to fit 512 MiB RAM)
    and applying EXIF orientation upright before QR localization.
    """
    if not _ensure_cv2():
        return None
    total_px = orig_w * orig_h
    max_side = max(orig_w, orig_h)
    if total_px > 70_000_000 or max_side > 11000:
        flag = cv2.IMREAD_REDUCED_GRAYSCALE_4
    elif total_px > 24_000_000 or max_side > 5600:
        flag = cv2.IMREAD_REDUCED_GRAYSCALE_2
    else:
        flag = cv2.IMREAD_GRAYSCALE

    nparr = np.frombuffer(image_bytes, np.uint8)
    arr = cv2.imdecode(nparr, flag)
    if arr is None or getattr(arr, "size", 0) == 0:
        return None

    oriented = _apply_exif_orientation_gray_array(arr, exif_orient)
    if oriented is not arr:
        del arr
        arr = oriented

    h, w = arr.shape[:2]
    if max(h, w) > 4800:
        scale = 4200.0 / float(max(h, w))
        resized = cv2.resize(arr, None, fx=scale, fy=scale, interpolation=cv2.INTER_AREA)
        del arr
        return resized
    return arr


def _find_dense_qr_boxes(gray_arr: Any, max_boxes: int = 8) -> List[Tuple[int, int, int, int]]:
    """
    Locate tight square dense-texture candidate regions (e.g., QR code printed on a card or A4 sheet)
    using a <=1200px preview (<1.5 MB) with both BlackHat and Laplacian gradient energy so tilted,
    glared, or faint QRs localize cleanly before high-res crop decoding.
    """
    if not _ensure_cv2():
        return []
    mh, mw = gray_arr.shape[:2]
    max_dim = max(mh, mw)
    if max_dim < 180:
        return []
    prev_scale = min(1.0, 1200.0 / float(max_dim))
    prev = (
        cv2.resize(gray_arr, None, fx=prev_scale, fy=prev_scale, interpolation=cv2.INTER_AREA)
        if prev_scale < 0.99
        else gray_arr
    )
    ph, pw = prev.shape[:2]
    inv_s = 1.0 / prev_scale
    scored: List[Tuple[float, Tuple[int, int, int, int]]] = []

    kernel_bh = cv2.getStructuringElement(cv2.MORPH_RECT, (9, 9))
    bh = cv2.morphologyEx(prev, cv2.MORPH_BLACKHAT, kernel_bh)
    # Also blend Sobel gradient energy to find bright/inverted or low-contrast QRs
    gx = cv2.Sobel(prev, cv2.CV_16S, 1, 0, ksize=3)
    gy = cv2.Sobel(prev, cv2.CV_16S, 0, 1, ksize=3)
    grad = cv2.convertScaleAbs(cv2.addWeighted(cv2.convertScaleAbs(gx), 0.5, cv2.convertScaleAbs(gy), 0.5, 0))
    del gx, gy

    for feature_map in (bh, grad):
        _, th = cv2.threshold(feature_map, 0, 255, cv2.THRESH_BINARY | cv2.THRESH_OTSU)
        kernel_close = cv2.getStructuringElement(cv2.MORPH_RECT, (11, 11))
        closed = cv2.morphologyEx(th, cv2.MORPH_CLOSE, kernel_close)
        contours, _ = cv2.findContours(closed, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
        del th, closed
        for c in contours:
            x, y, w, h = cv2.boundingRect(c)
            if w < 22 or h < 22:
                continue
            aspect = w / float(h)
            if not (0.48 <= aspect <= 2.1):
                continue
            area = w * h
            if area > 0.78 * pw * ph:
                continue
            fill = cv2.contourArea(c) / float(area)
            if fill < 0.25:
                continue
            score = fill * area * (1.0 - abs(1.0 - aspect) * 0.45)
            pad_x = int(w * inv_s * 0.30) + 32
            pad_y = int(h * inv_s * 0.30) + 32
            x1 = max(0, int(x * inv_s) - pad_x)
            y1 = max(0, int(y * inv_s) - pad_y)
            x2 = min(mw, int((x + w) * inv_s) + pad_x)
            y2 = min(mh, int((y + h) * inv_s) + pad_y)
            scored.append((score, (y1, y2, x1, x2)))

    if prev is not gray_arr:
        del prev
    del bh, grad

    scored.sort(reverse=True, key=lambda t: t[0])
    # Deduplicate heavily overlapping boxes
    deduped: List[Tuple[int, int, int, int]] = []
    for _, box in scored:
        y1, y2, x1, x2 = box
        overlaps = False
        for py1, py2, px1, px2 in deduped:
            ix1, iy1 = max(x1, px1), max(y1, py1)
            ix2, iy2 = min(x2, px2), min(y2, py2)
            if ix2 > ix1 and iy2 > iy1:
                inter = (ix2 - ix1) * (iy2 - iy1)
                b_area = max(1, (x2 - x1) * (y2 - y1))
                if inter / float(b_area) > 0.65:
                    overlaps = True
                    break
        if not overlaps:
            deduped.append(box)
            if len(deduped) >= max_boxes:
                break
    return deduped


def _decode_gray_master_with_tiles(gray_arr: Any) -> Optional[str]:
    """
    Fast, memory-bounded high-recall QR decoder funnel:
    1. Direct full-res ZXing pass + immediate corner-guided crop/perspective rectification
    2. Illumination-normalized / unsharp / OpenCV detector quad localization -> crop decode
    3. Dense-texture ROI boxes (BlackHat + Sobel) -> crop decode
    4. Overlapping quadrant + center + 3x3 grid tiles -> ZXing & crop decode
    """
    candidates: List[str] = []
    mh, mw = gray_arr.shape[:2]
    max_dim = max(mh, mw)

    # Pass A: Direct ZXing scan at native grayscale resolution (0.04-0.14s on 12MP photos!)
    zx_best, err_positions, zx_cands = _scan_zxing(gray_arr, try_denoise=False, use_global=True)
    candidates.extend(zx_cands)
    if zx_best:
        return zx_best

    # If ZXing spotted QR finder patterns despite blur/glare/skew, crop & rectify directly from native gray_arr!
    for pos in err_positions[:4]:
        corners = _corners_from_zxing_position(pos)
        if corners:
            for crop_or_rect in _crop_and_rectify_corners(gray_arr, corners):
                c_best, c_list = _decode_local_qr_crop(crop_or_rect)
                candidates.extend(c_list)
                if c_best and _score_qr_candidate(c_best) >= 90:
                    return c_best

    # Pass B: Bounded full-frame enhanced pass (handles glare & global finder detection)
    if not _ensure_cv2():
        return _pick_best_qr_candidate(candidates)
    work_scale = min(1.0, 2200.0 / float(max(max_dim, 1)))
    if work_scale < 0.99:
        full_work = cv2.resize(gray_arr, None, fx=work_scale, fy=work_scale, interpolation=cv2.INTER_AREA)
    else:
        full_work = gray_arr
    inv_scale = 1.0 / work_scale
    try:
        # OpenCV quad detector on bounded frame -> map corners back to full-res gray_arr!
        detector = cv2.QRCodeDetector()
        try:
            ok_multi, pts_multi = detector.detectMulti(full_work)
            if ok_multi and pts_multi is not None:
                for quad in pts_multi[:4]:
                    if len(quad) == 4:
                        full_corners = [(float(p[0]) * inv_scale, float(p[1]) * inv_scale) for p in quad]
                        for crop_or_rect in _crop_and_rectify_corners(gray_arr, full_corners):
                            c_best, c_list = _decode_local_qr_crop(crop_or_rect)
                            candidates.extend(c_list)
                            if c_best and _score_qr_candidate(c_best) >= 90:
                                return c_best
        except Exception:
            pass

        # Illumination norm + unsharp on bounded full frame
        k_full = max(41, (min(full_work.shape[:2]) // 10) | 1)
        bg_f = cv2.GaussianBlur(full_work, (k_full, k_full), 0)
        norm_f = cv2.divide(full_work, np.maximum(bg_f, 1), scale=255)
        del bg_f
        try:
            zx_n, err_n, n_cands = _scan_zxing(norm_f, try_denoise=True, use_global=True)
            candidates.extend(n_cands)
            if zx_n:
                return zx_n
            for pos in err_n[:4]:
                corners = _corners_from_zxing_position(pos, scale_inv=inv_scale)
                if corners:
                    for crop_or_rect in _crop_and_rectify_corners(gray_arr, corners):
                        c_best, c_list = _decode_local_qr_crop(crop_or_rect)
                        candidates.extend(c_list)
                        if c_best and _score_qr_candidate(c_best) >= 90:
                            return c_best
        finally:
            del norm_f
    finally:
        if full_work is not gray_arr:
            del full_work

    # Pass C: Morphological dense-texture ROIs on full-res gray_arr
    for y1, y2, x1, x2 in _find_dense_qr_boxes(gray_arr, max_boxes=8):
        roi = gray_arr[y1:y2, x1:x2]
        r_best, r_list = _decode_local_qr_crop(roi)
        candidates.extend(r_list)
        if r_best and _score_qr_candidate(r_best) >= 90:
            return r_best

    # Pass D: Overlapping quadrant + center tiles (plus 3x3 fine tiles on large documents)
    if max_dim > 1300:
        boxes = [
            (0, int(mh * 0.55), 0, int(mw * 0.55)),
            (0, int(mh * 0.55), int(mw * 0.45), mw),
            (int(mh * 0.45), mh, 0, int(mw * 0.55)),
            (int(mh * 0.45), mh, int(mw * 0.45), mw),
            (int(mh * 0.22), int(mh * 0.78), int(mw * 0.22), int(mw * 0.78)),
        ]
        for y1, y2, x1, x2 in boxes:
            tile = gray_arr[y1:y2, x1:x2]
            t_zx, t_errs, t_cands = _scan_zxing(tile, try_denoise=True, use_global=True)
            candidates.extend(t_cands)
            if t_zx:
                return t_zx
            for pos in t_errs[:2]:
                corners = _corners_from_zxing_position(pos)
                if corners:
                    for crop_or_rect in _crop_and_rectify_corners(tile, corners):
                        c_best, c_list = _decode_local_qr_crop(crop_or_rect)
                        candidates.extend(c_list)
                        if c_best and _score_qr_candidate(c_best) >= 90:
                            return c_best
            t_best, t_list = _decode_local_qr_crop(tile)
            candidates.extend(t_list)
            if t_best and _score_qr_candidate(t_best) >= 90:
                return t_best

    return _pick_best_qr_candidate(candidates)


def extract_qr_from_image_bytes(image_bytes: bytes) -> Optional[str]:
    """
    Detects and decodes the highest-priority QR code string from raw image bytes
    using a strict memory-bounded grayscale + ZXing + local perspective/glare pipeline
    safe for 512 MiB containers.
    """
    if not _ensure_cv2() and not _ensure_zxing():
        logger.warning("Neither OpenCV nor zxing-cpp is available for server-side QR decoding.")
        return None

    try:
        exif_orient = 1
        if _ensure_pil() and _ensure_numpy():
            pil_img = None
            bg = None
            try:
                pil_img = Image.open(io.BytesIO(image_bytes))
                orig_w, orig_h = pil_img.size
                fmt = getattr(pil_img, "format", "") or ""
                has_alpha = pil_img.mode in ("RGBA", "LA") or (
                    pil_img.mode == "P" and "transparency" in pil_img.info
                )
                try:
                    exif_orient = int(pil_img.getexif().get(274, 1) or 1)
                except Exception:
                    exif_orient = 1

                if fmt == "JPEG" and not has_alpha and _ensure_cv2():
                    pil_img.close()
                    pil_img = None
                    gray_arr = _open_jpeg_reduced_gray_array(
                        image_bytes, orig_w, orig_h, exif_orient=exif_orient
                    )
                    if gray_arr is not None:
                        try:
                            return _decode_gray_master_with_tiles(gray_arr)
                        finally:
                            del gray_arr
                            gc.collect()

                # PNG / WebP / transparent images
                if has_alpha:
                    if max(pil_img.size) > 3600:
                        pil_img.thumbnail((3600, 3600), Image.Resampling.LANCZOS)
                    rgba = pil_img.convert("RGBA")
                    bg = Image.new("RGB", rgba.size, (255, 255, 255))
                    bg.paste(rgba, (0, 0), rgba)
                    rgba.close()
                    del rgba
                    gray_pil = bg.convert("L")
                    bg.close()
                    bg = None
                else:
                    if max(pil_img.size) > 4800:
                        pil_img.thumbnail((4200, 4200), Image.Resampling.BILINEAR)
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
        if _ensure_cv2():
            nparr = np.frombuffer(image_bytes, np.uint8)
            fb_flag = cv2.IMREAD_REDUCED_GRAYSCALE_2 if len(image_bytes) > 6_000_000 else cv2.IMREAD_GRAYSCALE
            img = cv2.imdecode(nparr, fb_flag)
            if img is None:
                img = cv2.imdecode(nparr, cv2.IMREAD_GRAYSCALE)
            if img is not None:
                try:
                    oriented = _apply_exif_orientation_gray_array(img, exif_orient)
                    if oriented is not img:
                        del img
                        img = oriented
                    return _decode_gray_master_with_tiles(_ensure_bounded_grayscale(img, max_dim_cap=4200))
                finally:
                    del img
                    gc.collect()
    except Exception as exc:
        logger.warning("QR extraction stage=image_decode error=%s", type(exc).__name__)

    return None


def extract_qr_from_pdf_bytes(pdf_bytes: bytes, pdf_password: Optional[str] = None) -> Optional[str]:
    """
    Extracts the highest-priority QR code from embedded images AND vector-rendered pages
    (via pypdfium2 at 300 DPI bounded grayscale) in an e-Aadhaar PDF.
    """
    has_pdf_reader = _ensure_pypdf()
    has_pdf_raster = _ensure_pypdfium2()
    if not has_pdf_reader and not has_pdf_raster:
        logger.warning("Neither pypdf nor pypdfium2 is available for server-side PDF extraction.")
        return None

    candidates: List[str] = []
    working_password: Optional[str] = None

    # Pass 1: pypdf decryption check + embedded raster image extraction (zero raster overhead when bitmap exists)
    if has_pdf_reader:
        try:
            reader = pypdf.PdfReader(io.BytesIO(pdf_bytes))
            if reader.is_encrypted:
                pwd_to_try = (pdf_password or "").strip()
                dec_ok = False
                try:
                    if reader.decrypt("") != 0:
                        dec_ok = True
                        working_password = ""
                except Exception:
                    dec_ok = False
                if not dec_ok and pwd_to_try:
                    try:
                        if reader.decrypt(pwd_to_try) != 0:
                            dec_ok = True
                            working_password = pwd_to_try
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
            logger.warning("PDF pypdf pass stage=pdf_extract error=%s", type(exc).__name__)

    # Pass 2: pypdfium2 bounded-grayscale rendering (handles vector QRs & nested Form XObjects in official e-Aadhaar PDFs)
    if has_pdf_raster:
        pdf_doc = None
        try:
            pwd_arg = working_password if working_password is not None else (
                (pdf_password or "").strip() or None
            )
            try:
                pdf_doc = pypdfium2.PdfDocument(pdf_bytes, password=pwd_arg)
            except Exception as exc:
                err_name = type(exc).__name__.lower()
                err_msg = str(exc).lower()
                if "password" in err_msg or "encrypt" in err_msg or "auth" in err_name:
                    raise EncryptedPdfError("PDF is password-protected or the password is incorrect.") from exc
                raise

            num_pages = min(5, len(pdf_doc))
            for idx in range(num_pages):
                page = None
                bitmap = None
                page_arr = None
                try:
                    page = pdf_doc[idx]
                    # Keep scale bounded so 1-channel A4 bitmap stays ~8-12 MB RAM
                    pw, ph = page.get_size()
                    max_pt = max(pw, ph, 1.0)
                    dpi_scale = 300.0 / 72.0
                    if max_pt * dpi_scale > 4200:
                        dpi_scale = 4000.0 / max_pt
                    bitmap = page.render(scale=dpi_scale, grayscale=True)
                    page_arr = np.ascontiguousarray(bitmap.to_numpy(), dtype=np.uint8)
                finally:
                    if bitmap is not None:
                        try:
                            bitmap.close()
                        except Exception:
                            pass
                    if page is not None:
                        try:
                            page.close()
                        except Exception:
                            pass
                if page_arr is not None:
                    try:
                        qr_val = _decode_gray_master_with_tiles(page_arr)
                        if qr_val:
                            if _score_qr_candidate(qr_val) >= 90:
                                return qr_val
                            candidates.append(qr_val)
                    finally:
                        del page_arr
                        gc.collect()
        except EncryptedPdfError:
            raise
        except Exception as exc:
            logger.warning("PDF pypdfium2 pass stage=pdf_raster error=%s", type(exc).__name__)
        finally:
            if pdf_doc is not None:
                try:
                    pdf_doc.close()
                except Exception:
                    pass

    return _pick_best_qr_candidate(candidates)


# ---------------------------------------------------------------------------
# Age 18+ Validation, Manual KYC Sanitization & Shared KYC State Evaluation
# ---------------------------------------------------------------------------
_IST_TZ = timezone(timedelta(hours=5, minutes=30))


def parse_aadhaar_dob(dob_str: Optional[str]) -> Tuple[Optional[date], Optional[int], Optional[str]]:
    """
    Parses Aadhaar / Offline XML / manual DOB strings into (full_date, year_only, canonical_str).
    Supports DD-MM-YYYY, DD/MM/YYYY, DD.MM.YYYY, YYYY-MM-DD, YYYY/MM/DD, and 4-digit year YYYY.
    """
    raw = (dob_str or "").strip()
    if not raw:
        return None, None, None

    for fmt in ("%d-%m-%Y", "%d/%m/%Y", "%d.%m.%Y", "%Y-%m-%d", "%Y/%m/%d"):
        try:
            dt = datetime.strptime(raw, fmt).date()
            if 1900 <= dt.year <= 2100:
                return dt, dt.year, dt.strftime("%d-%m-%Y")
        except ValueError:
            continue

    m_year = re.fullmatch(r"(\d{4})", raw)
    if m_year:
        y = int(m_year.group(1))
        if 1900 <= y <= 2100:
            return None, y, str(y)

    return None, None, None


def is_adult_from_dob(
    dob_str: Optional[str],
    *,
    require_dob: bool = False,
    reference_date: Optional[date] = None,
) -> Tuple[bool, Optional[int], str]:
    """
    Validates mandatory 18+ age eligibility for Vendors and Delivery Partners.
    Returns (is_adult, computed_age_years, reason_code).
    """
    today = reference_date or datetime.now(_IST_TZ).date()
    raw = (dob_str or "").strip()
    if not raw:
        if require_dob:
            return False, None, "dob_required"
        return True, None, "dob_missing"

    parsed_date, parsed_year, _ = parse_aadhaar_dob(raw)
    if parsed_date is not None:
        if parsed_date > today:
            return False, None, "dob_future"
        age = today.year - parsed_date.year - (
            (today.month, today.day) < (parsed_date.month, parsed_date.day)
        )
        if age < 18:
            return False, age, "age_under_18"
        return True, age, "ok"

    if parsed_year is not None:
        if parsed_year > today.year:
            return False, None, "dob_future"
        year_diff = today.year - parsed_year
        if require_dob:
            return False, year_diff, "full_dob_required"
        if year_diff < 18:
            return False, year_diff, "age_under_18"
        if year_diff == 18:
            return False, 18, "age_unconfirmed_minor"
        return True, year_diff, "ok"

    return False, None, "dob_invalid"


def sanitize_kyc_document_to_jpeg_data_url(
    raw_bytes: bytes,
    *,
    file_name: Optional[str] = None,
    max_input_bytes: int = 8 * 1024 * 1024,
) -> str:
    """
    Validates an uploaded Aadhaar image (JPG/PNG/WEBP) or single-page PDF document,
    strips EXIF metadata, bounds resolution to <= 1024px, and returns a compact JPEG data URL.
    """
    if not raw_bytes:
        raise ValueError("INVALID_KYC_DOCUMENT: Empty document uploaded.")
    if len(raw_bytes) > max_input_bytes:
        raise ValueError("INVALID_KYC_DOCUMENT: Uploaded document exceeds 8 MB limit.")

    fname = (file_name or "").strip().lower()
    is_pdf = fname.endswith(".pdf") or raw_bytes.startswith(b"%PDF")

    pil_img = None
    pdf_doc = None
    page = None
    bitmap = None
    try:
        if is_pdf:
            if not _ensure_pypdfium2() or not _ensure_pil():
                raise ValueError("INVALID_KYC_DOCUMENT: PDF preview renderer unavailable. Please upload a JPG or PNG photo.")
            try:
                pdf_doc = pypdfium2.PdfDocument(raw_bytes)
                if len(pdf_doc) == 0:
                    raise ValueError("INVALID_KYC_DOCUMENT: Uploaded PDF has no pages.")
                page = pdf_doc[0]
                pw, ph = page.get_size()
                scale = min(2.0, 1200.0 / max(pw, ph, 1.0))
                bitmap = page.render(scale=scale)
                pil_img = bitmap.to_pil().convert("RGB")
            except ValueError:
                raise
            except Exception as exc:
                err_txt = str(exc).lower()
                if "password" in err_txt or "encrypt" in err_txt:
                    raise ValueError(
                        "INVALID_KYC_DOCUMENT: Password-protected PDFs can be verified automatically via the e-Aadhaar upload option, or upload an unencrypted photo/JPG for manual review."
                    ) from exc
                raise ValueError("INVALID_KYC_DOCUMENT: Could not read uploaded PDF document.") from exc
        else:
            if not _ensure_pil():
                raise ValueError("INVALID_KYC_DOCUMENT: Image processing library unavailable.")
            try:
                opened = Image.open(io.BytesIO(raw_bytes))
                opened = ImageOps.exif_transpose(opened)
                if opened.mode in ("RGBA", "LA", "P"):
                    rgba = opened.convert("RGBA")
                    bg = Image.new("RGB", rgba.size, (255, 255, 255))
                    bg.paste(rgba, mask=rgba.split()[3])
                    rgba.close()
                    if opened is not None:
                        opened.close()
                    pil_img = bg
                else:
                    pil_img = opened.convert("RGB")
                    if opened is not pil_img:
                        opened.close()
            except Exception as exc:
                raise ValueError("INVALID_KYC_DOCUMENT: Unsupported or corrupted image. Upload JPG, PNG, WEBP, or PDF.") from exc

        pil_img.thumbnail((1024, 1024), Image.Resampling.LANCZOS)
        out = io.BytesIO()
        pil_img.save(out, format="JPEG", quality=72, optimize=True)
        b64 = base64.b64encode(out.getvalue()).decode("ascii")
        return f"data:image/jpeg;base64,{b64}"
    finally:
        if pil_img is not None:
            try:
                pil_img.close()
            except Exception:
                pass
        if bitmap is not None:
            try:
                bitmap.close()
            except Exception:
                pass
        if page is not None:
            try:
                page.close()
            except Exception:
                pass
        if pdf_doc is not None:
            try:
                pdf_doc.close()
            except Exception:
                pass


def evaluate_user_onboarding_kyc(user: Any) -> Dict[str, Any]:
    """
    Canonical KYC state evaluator shared across Auth, KYC, Vendor/Runner Onboarding, and Admin Review.
    Ensures manual submissions NEVER masquerade as cryptographically UIDAI-verified records
    and enforces 18+ age eligibility consistently.
    """
    if user is None:
        return {
            "kyc_status": "unverified",
            "aadhaar_verified": False,
            "manual_kyc_submitted": False,
            "verified_identity_name": None,
            "submitted_identity_name": None,
            "dob": None,
            "age_years": None,
            "age_verified_18_plus": False,
            "age_reason": "unverified",
            "eligible_for_onboarding": False,
            "verification_method": "NONE",
            "manual_documents": {},
        }

    kyc_status = (getattr(user, "kyc_status", None) or "unverified").strip()
    aadhaar_data = getattr(user, "aadhaar_data", None)
    data = aadhaar_data if isinstance(aadhaar_data, dict) else {}

    sig_verified = data.get("digital_signature_verified") is True
    aadhaar_verified = bool(sig_verified and kyc_status in ("aadhaar_qr_verified", "verified"))

    raw_docs = data.get("manual_documents")
    docs = raw_docs if isinstance(raw_docs, dict) else {}
    has_manual_docs = bool(docs.get("aadhaar_front_data_url") and docs.get("aadhaar_back_data_url"))
    manual_kyc_submitted = bool(
        not aadhaar_verified
        and kyc_status == "manual_review_pending"
        and data.get("manual_review_submitted") is True
        and has_manual_docs
    )

    dob_str = (data.get("dob") or "").strip() or None
    adult_ok, age_years, age_reason = is_adult_from_dob(
        dob_str,
        require_dob=bool(manual_kyc_submitted and dob_str),
    )

    raw_name = (data.get("name") or "").strip()
    if raw_name.lower() == "resident":
        raw_name = ""

    verified_identity_name = (
        (raw_name or (getattr(user, "name", None) or "").strip() or None)
        if aadhaar_verified
        else None
    )
    submitted_identity_name = (
        verified_identity_name
        if aadhaar_verified
        else ((raw_name or (getattr(user, "name", None) or "").strip() or None) if manual_kyc_submitted else None)
    )

    eligible_for_onboarding = bool((aadhaar_verified or manual_kyc_submitted) and adult_ok)
    age_18_plus = bool(adult_ok and (age_years is None or age_years >= 18))

    return {
        "kyc_status": kyc_status,
        "aadhaar_verified": aadhaar_verified,
        "manual_kyc_submitted": manual_kyc_submitted,
        "verified_identity_name": verified_identity_name,
        "submitted_identity_name": submitted_identity_name,
        "dob": dob_str,
        "age_years": age_years,
        "age_verified_18_plus": age_18_plus,
        "age_reason": age_reason,
        "eligible_for_onboarding": eligible_for_onboarding,
        "verification_method": (
            (data.get("verification_method") or ("UIDAI_SECURE_QR" if aadhaar_verified else "MANUAL_DOCUMENT_UPLOAD"))
            if (aadhaar_verified or manual_kyc_submitted)
            else "NONE"
        ),
        "manual_documents": docs,
    }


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
