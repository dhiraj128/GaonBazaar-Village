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

import io
import os
import re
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
    from PIL import Image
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
    pass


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
        raw_qr_input = raw_qr_input.strip()
        if not raw_qr_input:
            raise MalformedQrPayloadError("Empty QR code data provided.")

        # 1. Convert scanned payload into bytes
        decompressed_bytes = self._decompress_payload(raw_qr_input)
        total_len = len(decompressed_bytes)

        if total_len <= RSA_SIGNATURE_LEN:
            raise MalformedQrPayloadError(f"Payload too short ({total_len} bytes). Expected > 256 bytes.")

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
            raise InvalidAadhaarSignatureError(
                "UIDAI digital signature verification failed. "
                "The QR payload has been tampered with, corrupted, or was not signed by a trusted UIDAI certificate."
            )

        # 4. Parse demographic fields
        demographics, photo_bytes = self._extract_demographics_and_photo(signed_data)

        # 5. Format address and reference info
        ref_id = demographics.get("reference_id") or ""
        last_4_digits = demographics.get("mobile_last_four") or (ref_id[:4] if len(ref_id) >= 4 else "XXXX")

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
        """
        Converts Base-10 integer string (or raw bytes) to decompressed payload bytes.
        """
        clean_input = re.sub(r"[\s\r\n]", "", raw_input)

        # Check for legacy XML or non-Aadhaar QR formats
        if "<PrintLetterBarcodeData" in raw_input or "<?xml" in raw_input:
            raise UnsupportedLegacyAadhaarFormatError("This QR format isn't supported.")

        if raw_input.startswith(("upi://", "http://", "https://", "WIFI:", "BEGIN:VCARD")):
            raise UnsupportedAadhaarFormatError("This QR format isn't supported.")

        # Case A: Scanned as standard Base-10 integer string
        if clean_input.isdigit():
            val = int(clean_input)
            byte_len = (val.bit_length() + 7) // 8
            raw_bytes = val.to_bytes(byte_len, byteorder="big")
        # Case B: Base-64 encoded gzip stream
        elif re.match(r"^[A-Za-z0-9+/=]+$", clean_input) and len(clean_input) > 50:
            try:
                raw_bytes = base64.b64decode(clean_input)
            except Exception:
                raw_bytes = clean_input.encode("latin-1")
        # Case C: Direct binary stream
        else:
            raw_bytes = raw_input.encode("latin-1")

        # Decompress GZIP or ZLIB with offset resilience
        gzip_idx = raw_bytes.find(b"\x1f\x8b")
        if gzip_idx != -1 and gzip_idx < 16:
            try:
                return gzip.decompress(raw_bytes[gzip_idx:])
            except Exception:
                pass

        if raw_bytes.startswith(b"\x1f\x8b"):
            try:
                return gzip.decompress(raw_bytes)
            except Exception as exc:
                raise MalformedQrPayloadError(f"QR detected but couldn't be read. Please retry.")
        else:
            try:
                return zlib.decompress(raw_bytes, 16 + zlib.MAX_WBITS)
            except Exception:
                try:
                    return zlib.decompress(raw_bytes)
                except Exception:
                    try:
                        return zlib.decompress(raw_bytes, -zlib.MAX_WBITS)
                    except Exception as exc:
                        raise MalformedQrPayloadError(f"QR detected but couldn't be read. Please retry.")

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

    def _extract_demographics_and_photo(
        self,
        signed_data: bytes
    ) -> Tuple[Dict[str, str], Optional[bytes]]:
        """
        Extracts delimited text fields and resident photograph bytes.
        """
        # Check Versioned layout (V2, V3, etc.)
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
            end = signed_data.find(DELIMITER, offset)
            if end == -1:
                break
            raw_field = signed_data[offset:end]
            try:
                demographics[name] = raw_field.decode("iso-8859-1").strip()
            except Exception:
                demographics[name] = raw_field.decode("utf-8", errors="ignore").strip()
            offset = end + 1

        # Extract photo bytes
        # In versioned layout, photo starts immediately after the last demographic field
        indicator = demographics.get("email_mobile", "0")
        has_email = (not has_version) and indicator in ("1", "3")
        has_mobile = (not has_version) and indicator in ("2", "3")
        hash_bytes_len = (int(has_email) + int(has_mobile)) * 32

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
            try:
                # Direct fallback if valid image buffer
                b64 = base64.b64encode(photo_bytes).decode("ascii")
                return f"data:image/jpeg;base64,{b64}"
            except Exception:
                return None


# ---------------------------------------------------------------------------
# Document & Image QR Extractors (Server-Side Fallback)
# ---------------------------------------------------------------------------
def _decode_qr_variants(img) -> Optional[str]:
    detector = cv2.QRCodeDetector()

    def _try(mat) -> Optional[str]:
        if mat is None or mat.size == 0:
            return None
        val, _, _ = detector.detectAndDecode(mat)
        if val and val.strip():
            return val.strip()
        return None

    # Try full image + padded quiet-zone + upscaling for high-density Aadhaar Secure QRs
    bordered = cv2.copyMakeBorder(img, 32, 32, 32, 32, cv2.BORDER_CONSTANT, value=[255, 255, 255])
    candidates = [img, bordered]
    h, w = img.shape[:2]
    if max(h, w) < 1600:
        candidates.append(cv2.resize(bordered, None, fx=2.0, fy=2.0, interpolation=cv2.INTER_NEAREST))
        candidates.append(cv2.resize(bordered, None, fx=2.0, fy=2.0, interpolation=cv2.INTER_CUBIC))
        candidates.append(cv2.resize(bordered, None, fx=3.0, fy=3.0, interpolation=cv2.INTER_LINEAR))
        candidates.append(cv2.resize(bordered, None, fx=3.0, fy=3.0, interpolation=cv2.INTER_NEAREST))

    for cand in candidates:
        res = _try(cand)
        if res:
            return res
        gray = cv2.cvtColor(cand, cv2.COLOR_BGR2GRAY) if len(cand.shape) == 3 else cand
        res = _try(gray)
        if res:
            return res
        _, binary_mid = cv2.threshold(gray, 127, 255, cv2.THRESH_BINARY)
        res = _try(binary_mid)
        if res:
            return res
        _, otsu = cv2.threshold(gray, 0, 255, cv2.THRESH_BINARY | cv2.THRESH_OTSU)
        res = _try(otsu)
        if res:
            return res
        adaptive = cv2.adaptiveThreshold(
            gray, 255, cv2.ADAPTIVE_THRESH_GAUSSIAN_C, cv2.THRESH_BINARY, 21, 5
        )
        res = _try(adaptive)
        if res:
            return res
        # Inverted grayscale safeguard
        res = _try(cv2.bitwise_not(otsu))
        if res:
            return res

    # Also scan dense quadrants (e-Aadhaar layouts often embed the QR on left/bottom half)
    if h >= 300 and w >= 300:
        rois = [
            img[h // 2:, :],
            img[:, :w // 2],
            img[h // 2:, :w // 2],
            img[:h // 2, :],
        ]
        for roi in rois:
            upscaled = cv2.resize(roi, None, fx=2.0, fy=2.0, interpolation=cv2.INTER_CUBIC)
            upscaled_pad = cv2.copyMakeBorder(upscaled, 24, 24, 24, 24, cv2.BORDER_CONSTANT, value=[255, 255, 255])
            res = _try(upscaled_pad)
            if res:
                return res
            gray_roi = cv2.cvtColor(upscaled_pad, cv2.COLOR_BGR2GRAY)
            _, otsu_roi = cv2.threshold(gray_roi, 0, 255, cv2.THRESH_BINARY | cv2.THRESH_OTSU)
            res = _try(otsu_roi)
            if res:
                return res
    return None


def extract_qr_from_image_bytes(image_bytes: bytes) -> Optional[str]:
    """
    Detects and decodes QR code string from raw image bytes using OpenCV.
    """
    if not HAS_OPENCV:
        logger.warning("OpenCV is not available for server-side QR decoding.")
        return None

    try:
        nparr = np.frombuffer(image_bytes, np.uint8)
        img = cv2.imdecode(nparr, cv2.IMREAD_UNCHANGED)
        if img is not None and len(img.shape) == 3 and img.shape[2] == 4:
            # Composite transparent RGBA PNGs onto white background so quiet zone never turns black
            alpha = img[:, :, 3:4].astype(np.float32) / 255.0
            rgb = img[:, :, :3].astype(np.float32)
            white = np.full_like(rgb, 255.0)
            img = (rgb * alpha + white * (1.0 - alpha)).astype(np.uint8)
        elif img is not None and len(img.shape) == 2:
            img = cv2.cvtColor(img, cv2.COLOR_GRAY2BGR)
        if img is None and HAS_PIL:
            try:
                pil_img = Image.open(io.BytesIO(image_bytes)).convert("RGBA")
                bg = Image.new("RGBA", pil_img.size, (255, 255, 255, 255))
                bg.paste(pil_img, (0, 0), pil_img)
                img = np.array(bg.convert("RGB"))[:, :, ::-1].copy()
            except Exception:
                img = None
        if img is None:
            return None

        return _decode_qr_variants(img)
    except Exception as exc:
        logger.warning("OpenCV QR extraction error: %s", exc)

    return None


def extract_qr_from_pdf_bytes(pdf_bytes: bytes, pdf_password: Optional[str] = None) -> Optional[str]:
    """
    Extracts QR code from embedded images in e-Aadhaar PDF (supports optional password decryption).
    """
    if not HAS_PYPDF:
        logger.warning("pypdf is not available for server-side PDF extraction.")
        return None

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

        for page in reader.pages:
            for img_file in page.images:
                qr_val = extract_qr_from_image_bytes(img_file.data)
                if qr_val:
                    return qr_val
    except EncryptedPdfError:
        raise
    except Exception as exc:
        logger.warning("PDF QR extraction error: %s", exc)

    return None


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
