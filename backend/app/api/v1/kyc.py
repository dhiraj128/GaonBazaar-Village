import os
import re
import json
import asyncio
import base64
import secrets
import logging
from datetime import datetime, timezone
from typing import Optional, Dict, Any
import httpx
from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, Field
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.future import select
from app.db.session import get_db
from fastapi.security import HTTPAuthorizationCredentials
from app.models.base import User
from app.core.config import settings
from app.core.security import (
    security_bearer,
    decode_access_token,
    is_token_revoked_persistent,
    is_user_suspended,
    get_current_user_payload,
)
from app.services.play_reviewer import is_reviewer_payload, is_reviewer_user_id
from app.services.aadhaar_secure_qr import (
    AadhaarSecureQrParser,
    UidaiCertificateStore,
    extract_qr_from_image_bytes,
    extract_qr_from_pdf_bytes,
    is_adult_from_dob,
    parse_aadhaar_dob,
    sanitize_kyc_document_to_jpeg_data_url,
    evaluate_user_onboarding_kyc,
    EncryptedPdfError,
    EncryptedOfflineXmlError,
    InvalidAadhaarSignatureError,
    MalformedQrPayloadError,
    UnsupportedAadhaarFormatError,
    UnsupportedLegacyAadhaarFormatError,
    NoCertificateConfiguredError
)
from app.services.sms import is_isolated_test_harness

logger = logging.getLogger("gaonbazaar.kyc")

router = APIRouter(prefix="/kyc", tags=["Paperless KYC (Cashfree SecureID)"])

# ---------------------------------------------------------------------------
# Request & Response Models
# ---------------------------------------------------------------------------
class PanVerifyRequest(BaseModel):
    pan: str = Field(..., description="10-character PAN number")
    name: Optional[str] = Field(None, description="Name as per PAN card")
    user_id: Optional[str] = Field(None, description="User ID or Firebase UID")

class PanVerifyResponse(BaseModel):
    valid: bool
    status: str
    pan: str
    registered_name: str
    kyc_status: str
    message: str

class AadhaarOtpRequest(BaseModel):
    aadhaar_number: str = Field(..., description="12-digit Aadhaar number")
    user_id: Optional[str] = Field(None, description="User ID or Firebase UID")

class AadhaarOtpResponse(BaseModel):
    status: str
    ref_id: str
    message: str

class AadhaarVerifyRequest(BaseModel):
    otp: str = Field(..., description="6-digit Aadhaar OTP")
    ref_id: str = Field(..., description="Reference ID received during OTP request")
    aadhaar_number: Optional[str] = Field(None, description="12-digit Aadhaar number")
    user_id: Optional[str] = Field(None, description="User ID or Firebase UID")

class AadhaarVerifyResponse(BaseModel):
    valid: bool
    status: str
    kyc_status: str
    name: str
    gender: str
    dob: str
    address: str
    aadhaar_number: str
    kyc_photo_url: Optional[str] = None
    message: str



class AadhaarQrVerifyRequest(BaseModel):
    qr_data: Optional[str] = Field(None, description="Scanned Aadhaar Secure QR code string (decimal or base64)")
    file_base64: Optional[str] = Field(None, description="Uploaded image, PDF, or Offline e-KYC XML ZIP in base64")
    file_name: Optional[str] = Field(None, description="Uploaded document file name (e.g. e-aadhaar.pdf or offlineaadhaar.zip)")
    pdf_password: Optional[str] = Field(None, description="Optional password for password-protected e-Aadhaar PDFs")
    share_code: Optional[str] = Field(None, description="Optional 4-character Share Code for Offline e-KYC XML ZIP")
    user_id: Optional[str] = Field(None, description="Authenticated User ID")
    role: Optional[str] = Field("vendor", description="User role: vendor or runner")
    consent_accepted: bool = Field(False, description="Resident voluntary Aadhaar verification consent")


class AadhaarQrVerifyResponse(BaseModel):
    valid: bool
    status: str
    kyc_status: str
    verification_method: str
    name: str
    gender: str
    dob: str
    address: str
    split_address: Dict[str, Any] = Field(default_factory=dict)
    last_4_digits: str
    masked_aadhaar: str
    reference_id: str
    kyc_photo_url: Optional[str] = None
    digital_signature_verified: bool
    holder_review_required: bool = True
    algorithm: str
    message: str


class AadhaarManualSubmitRequest(BaseModel):
    full_name: str = Field(..., min_length=2, max_length=150, description="Full legal name as on Aadhaar card")
    dob: Optional[str] = Field(None, description="Optional Date of birth in DD-MM-YYYY or YYYY-MM-DD format (minimum 18 years if supplied)")
    last_4_digits: Optional[str] = Field(None, description="Optional last 4 digits of Aadhaar (never full 12 digits)")
    aadhaar_front_base64: str = Field(..., description="Base64 encoded Aadhaar front photo or PDF")
    aadhaar_front_file_name: Optional[str] = Field("aadhaar_front.jpg")
    aadhaar_back_base64: str = Field(..., description="Base64 encoded Aadhaar back photo or PDF")
    aadhaar_back_file_name: Optional[str] = Field("aadhaar_back.jpg")
    selfie_base64: Optional[str] = Field(None, description="Optional applicant selfie photo in base64")
    selfie_file_name: Optional[str] = Field("selfie.jpg")
    role: Optional[str] = Field("vendor", description="User role: vendor or runner")
    consent_accepted: bool = Field(False, description="Resident voluntary consent for Super Admin manual KYC review")


class AadhaarManualSubmitResponse(BaseModel):
    submitted: bool
    status: str
    status_code: str = "DOCUMENTS_UPLOADED_PENDING_REVIEW"
    kyc_status: str
    verification_method: str
    digital_signature_verified: bool
    manual_review_submitted: bool
    name: str
    dob: str = ""
    age_years: Optional[int] = None
    masked_aadhaar: Optional[str] = None
    message: str

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
PAN_REGEX = re.compile(r"^[A-Z]{5}[0-9]{4}[A-Z]{1}$")
AADHAAR_REGEX = re.compile(r"^\d{12}$")

def _has_cashfree_creds() -> bool:
    return bool(
        (settings.CASHFREE_CLIENT_ID or "").strip()
        and (getattr(settings, "RESOLVED_CASHFREE_CLIENT_SECRET", "") or "").strip()
    )

async def upload_photo_to_supabase(user_id: str, photo_bytes: bytes) -> Optional[str]:
    """Uploads customer photo bytes to Supabase storage kyc-documents bucket"""
    filename = f"{user_id}_photo.png"
    url = f"{settings.SUPABASE_URL}/storage/v1/object/kyc-documents/{filename}"
    headers = {
        "apikey": settings.SUPABASE_ANON_KEY,
        "Authorization": f"Bearer {settings.SUPABASE_ANON_KEY}",
        "Content-Type": "image/png",
        "x-upsert": "true"
    }
    try:
        async with httpx.AsyncClient(timeout=10.0) as client:
            resp = await client.post(url, content=photo_bytes, headers=headers)
            if resp.status_code in (200, 201):
                public_url = f"{settings.SUPABASE_URL}/storage/v1/object/public/kyc-documents/{filename}"
                logger.info("Uploaded KYC photo to Supabase storage: %s", public_url)
                return public_url
            else:
                logger.warning("Supabase photo upload returned %d: %s", resp.status_code, resp.text)
    except Exception as exc:
        logger.error("Failed to upload photo to Supabase storage: %s", exc)
    return None

async def update_supabase_user(user_id: str, updates: Dict[str, Any]) -> bool:
    """Syncs KYC attributes with Supabase public.users table via REST API."""
    if settings.TESTING or is_isolated_test_harness():
        return False
    url = f"{settings.SUPABASE_URL}/rest/v1/users"
    headers = {
        "apikey": settings.SUPABASE_ANON_KEY,
        "Authorization": f"Bearer {settings.SUPABASE_ANON_KEY}",
        "Content-Type": "application/json",
        "Prefer": "return=representation"
    }
    params = {"or": f"(id.eq.{user_id},firebase_uid.eq.{user_id})"}
    try:
        async with httpx.AsyncClient(timeout=10.0) as client:
            resp = await client.patch(url, params=params, json=updates, headers=headers)
            if resp.status_code in (200, 204):
                logger.info("Successfully updated Supabase user %s with KYC data", user_id)
                return True
            else:
                logger.warning("Supabase user patch returned %d: %s", resp.status_code, resp.text)
                return False
    except Exception as exc:
        logger.error("Failed to update Supabase user: %s", exc)
        return False


# ---------------------------------------------------------------------------
# 1. Phase 3A: PAN Verification Endpoint
# ---------------------------------------------------------------------------
@router.post("/pan", response_model=PanVerifyResponse)
async def verify_pan(
    payload: PanVerifyRequest,
    auth_payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    pan_clean = payload.pan.strip().upper()
    if not PAN_REGEX.match(pan_clean):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Invalid PAN format. Must be 10 alphanumeric characters (e.g., ABCDE1234F)."
        )

    user_id = auth_payload.get("sub")
    if payload.user_id and payload.user_id != user_id and auth_payload.get("role") not in ("admin", "super_admin"):
        raise HTTPException(status_code=403, detail="Forbidden: cannot update another user's KYC record")
    if payload.user_id and auth_payload.get("role") in ("admin", "super_admin"):
        user_id = payload.user_id

    if is_reviewer_payload(auth_payload) or is_reviewer_user_id(user_id):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Play review sandbox onboarding uses demo records only; live Cashfree KYC verification is disabled.",
        )

    registered_name = ""
    is_valid = False

    if _has_cashfree_creds():
        cashfree_url = f"{settings.CASHFREE_BASE_URL}/pan"
        headers = {
            "x-client-id": settings.CASHFREE_CLIENT_ID,
            "x-client-secret": settings.RESOLVED_CASHFREE_CLIENT_SECRET,
            "Content-Type": "application/json"
        }
        cf_body = {"pan": pan_clean}
        if payload.name and payload.name.strip():
            cf_body["name"] = payload.name.strip().upper()

        try:
            async with httpx.AsyncClient(timeout=10.0) as client:
                resp = await client.post(cashfree_url, json=cf_body, headers=headers)
                if resp.status_code == 200:
                    cf_data = resp.json()
                    if cf_data.get("valid") is True:
                        is_valid = True
                        registered_name = (cf_data.get("registered_name") or payload.name or "").strip().upper()
                else:
                    logger.warning("Cashfree PAN returned %d: %s", resp.status_code, resp.text)
        except Exception as exc:
            logger.warning("Cashfree PAN call exception: %s", exc)

    if not is_valid:
        return PanVerifyResponse(
            valid=False,
            status="PENDING_MANUAL_REVIEW",
            pan=pan_clean,
            registered_name=(payload.name or "").strip().upper(),
            kyc_status="pending_review",
            message="Automated PAN verification unavailable. PAN submitted for manual Admin review."
        )

    supabase_updates = {
        "pan_number": pan_clean,
        "pan_name": registered_name,
        "kyc_status": "pan_verified"
    }
    await update_supabase_user(user_id, supabase_updates)

    try:
        user_res = await db.execute(select(User).where((User.id == user_id) | (User.phone == user_id)))
        local_user = user_res.scalars().first()
        if local_user:
            local_user.pan_number = pan_clean
            local_user.pan_name = registered_name
            local_user.kyc_status = "pan_verified"
            await db.commit()
    except Exception as exc:
        logger.debug("Local user update notice: %s", exc)

    return PanVerifyResponse(
        valid=True,
        status="VALID",
        pan=pan_clean,
        registered_name=registered_name,
        kyc_status="pan_verified",
        message="PAN verified successfully via Cashfree SecureID"
    )


# ---------------------------------------------------------------------------
# 2. Phase 3B: Aadhaar OTP Dispatch Endpoint
# ---------------------------------------------------------------------------
@router.post("/aadhaar/otp", response_model=AadhaarOtpResponse)
async def send_aadhaar_otp(
    payload: AadhaarOtpRequest,
    auth_payload: dict = Depends(get_current_user_payload),
):
    aadhaar_clean = re.sub(r"\D", "", payload.aadhaar_number)
    if not AADHAAR_REGEX.match(aadhaar_clean):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Invalid Aadhaar number. Must be exactly 12 numeric digits."
        )

    if not _has_cashfree_creds():
        return AadhaarOtpResponse(
            status="UNAVAILABLE",
            ref_id="",
            message="Automated Aadhaar OTP service is not configured. Use Aadhaar Secure QR verification."
        )

    cashfree_url = f"{settings.CASHFREE_BASE_URL}/offline-aadhaar/otp"
    headers = {
        "x-client-id": settings.CASHFREE_CLIENT_ID,
        "x-client-secret": settings.RESOLVED_CASHFREE_CLIENT_SECRET,
        "Content-Type": "application/json"
    }
    cf_body = {"aadhaar_number": aadhaar_clean}

    try:
        async with httpx.AsyncClient(timeout=10.0) as client:
            resp = await client.post(cashfree_url, json=cf_body, headers=headers)
            if resp.status_code == 200:
                cf_data = resp.json()
                ref_id = str(cf_data.get("ref_id") or cf_data.get("reference_id") or "")
                return AadhaarOtpResponse(
                    status=cf_data.get("status", "SUCCESS"),
                    ref_id=ref_id,
                    message=cf_data.get("message", "OTP dispatched via Aadhaar gateway")
                )
            logger.warning("Cashfree Aadhaar OTP returned %d: %s", resp.status_code, resp.text)
    except Exception as exc:
        logger.warning("Cashfree Aadhaar OTP call exception: %s", exc)

    raise HTTPException(
        status_code=status.HTTP_502_BAD_GATEWAY,
        detail="Automated Aadhaar OTP service unavailable. Please use Aadhaar Secure QR scan or upload a newly downloaded e-Aadhaar PDF."
    )


# ---------------------------------------------------------------------------
# 3. Phase 3B: Aadhaar OTP Verification & Photo Upload Endpoint
# ---------------------------------------------------------------------------
@router.post("/aadhaar/verify", response_model=AadhaarVerifyResponse)
async def verify_aadhaar_otp(
    payload: AadhaarVerifyRequest,
    auth_payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db)
):
    otp_clean = payload.otp.strip()
    if len(otp_clean) != 6 or not otp_clean.isdigit():
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Invalid Aadhaar OTP. Must be 6 digits."
        )

    user_id = auth_payload.get("sub")
    if payload.user_id and payload.user_id != user_id and auth_payload.get("role") not in ("admin", "super_admin"):
        raise HTTPException(status_code=403, detail="Forbidden: cannot update another user's KYC record")
    if payload.user_id and auth_payload.get("role") in ("admin", "super_admin"):
        user_id = payload.user_id

    if is_reviewer_payload(auth_payload) or is_reviewer_user_id(user_id):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Play review sandbox onboarding uses demo records only; live Cashfree KYC verification is disabled.",
        )

    aadhaar_raw = re.sub(r"\D", "", payload.aadhaar_number or "")
    masked_aadhaar = f"XXXX-XXXX-{aadhaar_raw[-4:]}" if len(aadhaar_raw) >= 4 else "XXXX-XXXX-XXXX"

    if not _has_cashfree_creds():
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Automated Aadhaar OTP verification is not configured. Please use Aadhaar Secure QR scan or upload a newly downloaded e-Aadhaar PDF."
        )

    cashfree_url = f"{settings.CASHFREE_BASE_URL}/offline-aadhaar/verify"
    headers = {
        "x-client-id": settings.CASHFREE_CLIENT_ID,
        "x-client-secret": settings.RESOLVED_CASHFREE_CLIENT_SECRET,
        "Content-Type": "application/json"
    }
    cf_body = {"otp": otp_clean, "ref_id": payload.ref_id}

    try:
        async with httpx.AsyncClient(timeout=10.0) as client:
            resp = await client.post(cashfree_url, json=cf_body, headers=headers)
            if resp.status_code != 200:
                raise HTTPException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    detail="Aadhaar OTP verification failed at identity gateway."
                )
            cf_data = resp.json()
    except HTTPException:
        raise
    except Exception as exc:
        logger.warning("Cashfree Aadhaar verify call exception: %s", exc)
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail="Identity verification gateway unreachable."
        )

    demographics = {
        "name": cf_data.get("name", ""),
        "gender": cf_data.get("gender", ""),
        "dob": cf_data.get("dob", ""),
        "address": cf_data.get("address", ""),
        "split_address": cf_data.get("split_address") or {},
    }
    kyc_photo_url = None
    raw_photo = cf_data.get("photo_link") or cf_data.get("profile_image")
    if raw_photo:
        try:
            photo_b64 = raw_photo.split(",", 1)[1] if "," in raw_photo else raw_photo
            photo_bytes = base64.b64decode(photo_b64)
            kyc_photo_url = await upload_photo_to_supabase(user_id, photo_bytes)
        except Exception:
            kyc_photo_url = None

    supabase_updates = {
        "kyc_status": "verified",
        "aadhaar_number": masked_aadhaar,
        "aadhaar_data": demographics,
        "kyc_photo_url": kyc_photo_url,
    }
    await update_supabase_user(user_id, supabase_updates)

    try:
        user_res = await db.execute(select(User).where((User.id == user_id) | (User.phone == user_id)))
        local_user = user_res.scalars().first()
        if local_user:
            local_user.kyc_status = "verified"
            local_user.aadhaar_number = masked_aadhaar
            local_user.aadhaar_data = demographics
            if kyc_photo_url:
                local_user.kyc_photo_url = kyc_photo_url
                local_user.avatar_url = kyc_photo_url
            await db.commit()
    except Exception as exc:
        logger.debug("Local user update notice: %s", exc)

    return AadhaarVerifyResponse(
        valid=True,
        status="VALID",
        kyc_status="verified",
        name=demographics["name"],
        gender=demographics["gender"],
        dob=demographics["dob"],
        address=demographics["address"],
        aadhaar_number=masked_aadhaar,
        kyc_photo_url=kyc_photo_url,
        message="Aadhaar KYC verified successfully via Cashfree SecureID"
    )


# ---------------------------------------------------------------------------
# 4. KYC Status Probe Endpoint
# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# 3C. UIDAI Secure QR Code Cryptographic Verification Endpoint
# ---------------------------------------------------------------------------
@router.post("/aadhaar/verify-qr", response_model=AadhaarQrVerifyResponse)
async def verify_aadhaar_qr(
    payload: AadhaarQrVerifyRequest,
    db: AsyncSession = Depends(get_db),
    auth_creds: Optional[HTTPAuthorizationCredentials] = Depends(security_bearer)
):
    if not payload.consent_accepted:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Voluntary resident consent is legally mandatory for Aadhaar Secure QR verification under UIDAI regulations."
        )

    # Authenticate caller session & enforce KYC identity ownership
    caller_id = None
    caller_role = None
    if auth_creds:
        token_payload = decode_access_token(auth_creds.credentials)
        if token_payload and not await is_token_revoked_persistent(db, auth_creds.credentials):
            sub_id = token_payload.get("sub")
            if sub_id and is_user_suspended(sub_id):
                raise HTTPException(
                    status_code=status.HTTP_403_FORBIDDEN,
                    detail="Account has been suspended by administration."
                )
            if sub_id:
                u_chk = (await db.execute(select(User.id, User.is_active).where(User.id == sub_id))).first()
                if u_chk is not None and not u_chk[1]:
                    raise HTTPException(
                        status_code=status.HTTP_403_FORBIDDEN,
                        detail="Account has been suspended by administration."
                    )
            caller_id = sub_id
            caller_role = token_payload.get("role")
            if is_reviewer_payload(token_payload) or is_reviewer_user_id(caller_id):
                raise HTTPException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    detail="Play review sandbox partner onboarding is pre-configured with demo status; real identity upload is disabled.",
                )

    is_deployed_runtime = bool(
        os.getenv("RENDER")
        or os.getenv("RENDER_SERVICE_ID")
        or (getattr(settings, "ENVIRONMENT", "") or "").strip().lower() in ("production", "staging")
    )
    allow_test = bool(is_isolated_test_harness() and not is_deployed_runtime)
    if not allow_test and not caller_id:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Authentication token required to complete KYC verification."
        )

    if caller_id:
        is_admin_caller = caller_role in ["admin", "super_admin"]
        if payload.user_id and payload.user_id != caller_id and not is_admin_caller:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Forbidden: You cannot update another user's KYC record."
            )
        user_id = payload.user_id if (is_admin_caller and payload.user_id) else caller_id
    else:
        user_id = payload.user_id or "usr_demo"

    qr_string = (payload.qr_data or "").strip()
    input_source = "camera" if qr_string else ("file_upload" if payload.file_base64 else "empty")
    parser = AadhaarSecureQrParser()
    result: Optional[Dict[str, Any]] = None

    # If file upload (image, e-Aadhaar PDF, or Offline e-KYC XML ZIP) is provided instead of direct QR string
    if not qr_string and payload.file_base64:
        try:
            raw_b64 = payload.file_base64
            if "," in raw_b64:
                raw_b64 = raw_b64.split(",", 1)[1]
            # Reject oversized (>15 MB decoded) uploads before image/PDF rasterization
            if len(raw_b64) > 21 * 1024 * 1024:
                raise HTTPException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    detail="Uploaded Aadhaar document is too large (max 15 MB). Please upload a clearer cropped QR photo, e-Aadhaar PDF, or Offline e-KYC ZIP.",
                )
            file_bytes = base64.b64decode(raw_b64)
            del raw_b64
            if len(file_bytes) > 15 * 1024 * 1024:
                raise HTTPException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    detail="Uploaded Aadhaar document is too large (max 15 MB). Please upload a clearer cropped QR photo, e-Aadhaar PDF, or Offline e-KYC ZIP.",
                )

            fname = (payload.file_name or "").lower()
            is_zip = fname.endswith(".zip") or file_bytes.startswith((b"PK\x03\x04", b"PK\x05\x06", b"PK\x07\x08"))
            is_xml = fname.endswith(".xml") or file_bytes.lstrip().startswith((b"<?xml", b"<OfflinePaperlessKyc"))
            is_pdf = fname.endswith(".pdf") or file_bytes.startswith(b"%PDF")

            if is_zip:
                input_source = "offline_ekyc_zip"
                share_code = (payload.share_code or payload.pdf_password or "").strip() or None
                result = await asyncio.wait_for(
                    asyncio.to_thread(
                        parser.verify_offline_ekyc_zip_bytes,
                        file_bytes,
                        share_code,
                        allow_test_identity=allow_test,
                    ),
                    timeout=15.0,
                )
            elif is_xml:
                input_source = "offline_ekyc_xml"
                result = await asyncio.wait_for(
                    asyncio.to_thread(
                        parser.verify_offline_ekyc_xml_bytes,
                        file_bytes,
                        allow_test_identity=allow_test,
                    ),
                    timeout=15.0,
                )
            elif is_pdf:
                qr_string = (
                    await asyncio.wait_for(
                        asyncio.to_thread(
                            extract_qr_from_pdf_bytes, file_bytes, payload.pdf_password
                        ),
                        timeout=15.0,
                    )
                    or ""
                )
            else:
                qr_string = (
                    await asyncio.wait_for(
                        asyncio.to_thread(extract_qr_from_image_bytes, file_bytes),
                        timeout=15.0,
                    )
                    or ""
                )

            if result is None and not qr_string:
                logger.warning(
                    "Aadhaar QR stage=extract source=file_upload file_type=%s size_bytes=%d reason=no_qr_detected",
                    "pdf" if is_pdf else "image",
                    len(file_bytes),
                )
            del file_bytes
        except HTTPException:
            raise
        except asyncio.TimeoutError:
            logger.warning("Aadhaar QR stage=extract source=file_upload reason=timeout")
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="QR_EXTRACT_TIMEOUT: Reading the uploaded file took too long. Please try a smaller clear QR image or upload Aadhaar manually.",
            )
        except EncryptedPdfError:
            if (payload.pdf_password or "").strip():
                logger.info("Aadhaar QR stage=extract source=file_upload file_type=pdf reason=invalid_pdf_password")
                raise HTTPException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    detail="INVALID_PDF_PASSWORD: The PDF password entered is incorrect. Enter the first 4 UPPERCASE letters of your name followed by your birth year."
                )
            logger.info("Aadhaar QR stage=extract source=file_upload file_type=pdf reason=pdf_password_required")
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="PDF_PASSWORD_REQUIRED: This e-Aadhaar PDF is password protected. Please enter your 8-character password."
            )
        except EncryptedOfflineXmlError as exc:
            logger.info("Aadhaar QR stage=extract source=file_upload file_type=offline_zip reason=%s", exc.reason_code)
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=str(exc) or "SHARE_CODE_REQUIRED: Please enter the 4-character Share Code for your Offline e-KYC ZIP."
            )
        except (
            UnsupportedAadhaarFormatError,
            UnsupportedLegacyAadhaarFormatError,
            InvalidAadhaarSignatureError,
            MalformedQrPayloadError,
            NoCertificateConfiguredError,
        ):
            raise
        except Exception as exc:
            logger.warning("Aadhaar QR stage=extract source=file_upload error=%s", type(exc).__name__)

    if result is None and not qr_string:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="No readable QR code detected in the uploaded image or PDF. Please take a crisp close-up photo of the full square QR without flash glare, or upload your e-Aadhaar PDF / Offline e-KYC XML ZIP."
        )

    try:
        if result is None:
            lowered_qr = qr_string.lstrip().lower()
            if "<offlinepaperlesskyc" in lowered_qr and "<signature" in lowered_qr:
                result = await asyncio.to_thread(
                    parser.verify_offline_ekyc_xml_bytes,
                    qr_string.encode("utf-8"),
                    allow_test_identity=allow_test,
                )
            else:
                result = parser.parse_and_verify(qr_string, allow_test_identity=allow_test)
    except (UnsupportedAadhaarFormatError, UnsupportedLegacyAadhaarFormatError) as exc:
        logger.warning(
            "Aadhaar QR verification rejected [source=%s stage=%s reason=%s qr_len=%d]",
            input_source,
            getattr(exc, "stage", "format_detection"),
            getattr(exc, "reason_code", "unsupported_format"),
            len(qr_string),
        )
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=str(exc) or "Unsupported Aadhaar QR format. Please scan the official Secure QR or upload your e-Aadhaar PDF."
        )
    except InvalidAadhaarSignatureError as exc:
        logger.warning(
            "Aadhaar QR verification rejected [source=%s stage=%s reason=%s qr_len=%d]",
            input_source,
            getattr(exc, "stage", "signature_verify"),
            getattr(exc, "reason_code", "signature_mismatch"),
            len(qr_string),
        )
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=str(exc) or "Aadhaar digital signature verification failed."
        )
    except MalformedQrPayloadError as exc:
        logger.warning(
            "Aadhaar QR verification rejected [source=%s stage=%s reason=%s qr_len=%d]",
            input_source,
            getattr(exc, "stage", "payload_decode"),
            getattr(exc, "reason_code", "malformed_payload"),
            len(qr_string),
        )
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=str(exc) or "QR detected but couldn't be read. Please retry."
        )
    except NoCertificateConfiguredError as exc:
        logger.error("No UIDAI certificate configured: %s", exc)
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="Aadhaar verification service configuration error: Trusted certificate unavailable."
        )

    last_4 = result.get("last_4_digits") or "XXXX"
    masked_aadhaar = f"XXXX-XXXX-{last_4}"
    dob_clean = (result.get("dob") or "").strip()
    adult_ok, age_years, age_reason = is_adult_from_dob(dob_clean, require_dob=False)
    if not adult_ok:
        logger.warning("Aadhaar QR verification rejected [source=%s stage=age_check reason=%s]", input_source, age_reason)
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="AGE_UNDER_18: You must be at least 18 years old to register as a Partner with Apna GaonBazaar.",
        )

    # Privacy safeguard: never expose Aadhaar portraits via public storage URLs or retain raw QR/PDF/ZIP bytes or PDF passwords.
    kyc_photo_url = None
    verification_method = (
        "UIDAI_OFFLINE_EKYC_XML"
        if str(result.get("format_type") or "").startswith("offline_ekyc_xml")
        else "UIDAI_SECURE_QR"
    )

    verification_metadata = {
        "name": result.get("name"),
        "dob": dob_clean,
        "age_years": age_years,
        "age_verified_18_plus": bool(age_years is None or age_years >= 18),
        "gender": result.get("gender"),
        "address": result.get("address"),
        "split_address": result.get("split_address"),
        "reference_id": result.get("reference_id"),
        "last_4_digits": last_4,
        "verification_method": verification_method,
        "digital_signature_verified": True,
        "manual_review_submitted": False,
        "algorithm": result.get("algorithm", "SHA256withRSA-2048"),
        "matching_certificate": result.get("matching_certificate", "UIDAI_CERT"),
        "certificate_subject": result.get("certificate_subject"),
        "certificate_fingerprint_sha256": result.get("certificate_fingerprint_sha256"),
        "certificate_valid_to": result.get("certificate_valid_to"),
        "verified_at": result.get("verified_at", datetime.now(timezone.utc).isoformat()),
        "consent_timestamp": datetime.now(timezone.utc).isoformat(),
        "approval_status": "PENDING_ADMIN_APPROVAL"
    }

    # Sync with Supabase public.users
    verified_name = (result.get("name") or "").strip()
    supabase_updates = {
        "kyc_status": "aadhaar_qr_verified",
        "aadhaar_number": masked_aadhaar,
        "aadhaar_data": verification_metadata,
        "kyc_photo_url": None,
    }
    if verified_name and verified_name != "Resident":
        supabase_updates["name"] = verified_name
    await update_supabase_user(user_id, supabase_updates)

    # Sync with local DB User model
    try:
        user_res = await db.execute(select(User).where((User.id == user_id) | (User.phone == user_id)))
        local_user = user_res.scalars().first()
        if local_user:
            local_user.kyc_status = "aadhaar_qr_verified"
            local_user.aadhaar_number = masked_aadhaar
            local_user.aadhaar_data = verification_metadata
            local_user.kyc_photo_url = None
            if verified_name and verified_name != "Resident":
                local_user.name = verified_name
            await db.commit()
    except Exception as exc:
        logger.debug("Local user update notice: %s", exc)

    return AadhaarQrVerifyResponse(
        valid=True,
        status="VALID",
        kyc_status="aadhaar_qr_verified",
        verification_method=verification_method,
        name=result.get("name") or "Resident",
        gender=result.get("gender") or "",
        dob=result.get("dob") or "",
        address=result.get("address") or "",
        split_address=result.get("split_address") or {},
        last_4_digits=last_4,
        masked_aadhaar=masked_aadhaar,
        reference_id=result.get("reference_id") or "",
        kyc_photo_url=kyc_photo_url,
        digital_signature_verified=True,
        holder_review_required=True,
        algorithm=result.get("algorithm", "SHA256withRSA-2048"),
        message=(
            "Aadhaar Offline e-KYC XML authenticity verified. Final holder identity review and account approval remain with Super Admin."
            if verification_method == "UIDAI_OFFLINE_EKYC_XML"
            else "Aadhaar Secure QR authenticity verified. Final holder identity review and account approval remain with Super Admin."
        )
    )


@router.post("/aadhaar/manual-submit", response_model=AadhaarManualSubmitResponse)
async def submit_manual_aadhaar_documents(
    payload: AadhaarManualSubmitRequest,
    auth_payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    """
    Manual fallback when Aadhaar QR/e-Aadhaar PDF cannot be digitally authenticated.
    Requires voluntary consent, legal name, 18+ Date of Birth, and Aadhaar front & back documents.
    CRITICAL: Always records digital_signature_verified=False and routes to mandatory Super Admin review.
    """
    if not payload.consent_accepted:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Voluntary resident consent is mandatory before submitting Aadhaar documents for review.",
        )

    user_id = auth_payload.get("sub")
    if not user_id or is_user_suspended(user_id):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Account has been suspended or unauthorized.",
        )
    if is_reviewer_payload(auth_payload) or is_reviewer_user_id(user_id):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Play review sandbox partner onboarding is pre-configured with demo status; real identity upload is disabled.",
        )

    user_res = await db.execute(select(User).where(User.id == user_id))
    local_user = user_res.scalars().first()
    if local_user is not None and not local_user.is_active:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Account has been suspended by administration.",
        )

    clean_name = re.sub(r"\s+", " ", (payload.full_name or "").strip())
    if len(clean_name) < 2:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="MISSING_REQUIRED_FIELDS: Please enter your full legal name as printed on your Aadhaar card.",
        )

    canonical_dob = ""
    age_years: Optional[int] = None
    age_verified_flag = False
    raw_dob = (payload.dob or "").strip()
    if raw_dob:
        _, _, parsed_dob = parse_aadhaar_dob(raw_dob)
        adult_ok, age_years, age_reason = is_adult_from_dob(raw_dob, require_dob=True)
        if not adult_ok or age_years is None or parsed_dob is None:
            if age_reason in ("age_under_18", "age_unconfirmed_minor"):
                raise HTTPException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    detail="AGE_UNDER_18: You must be at least 18 years old to register as a Partner with Apna GaonBazaar.",
                )
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="INVALID_DOB: Please enter a valid full Date of Birth (DD-MM-YYYY).",
            )
        canonical_dob = parsed_dob
        age_verified_flag = True

    clean_last4: Optional[str] = None
    if payload.last_4_digits and payload.last_4_digits.strip():
        digits = re.sub(r"\s+", "", payload.last_4_digits.strip())
        if not re.fullmatch(r"\d{4}", digits):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Please enter only the last 4 numeric digits of your Aadhaar number.",
            )
        clean_last4 = digits
    masked_aadhaar = f"XXXX-XXXX-{clean_last4}" if clean_last4 else None

    def _decode_doc_b64(raw_val: str) -> bytes:
        text_val = (raw_val or "").strip()
        if not text_val:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="MISSING_REQUIRED_FIELDS: Please upload both Aadhaar Front and Back photos.",
            )
        if "," in text_val:
            text_val = text_val.split(",", 1)[1]
        if len(text_val) > 12 * 1024 * 1024:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="FILE_TOO_LARGE: Uploaded Aadhaar document exceeds maximum size (8 MB).",
            )
        try:
            decoded = base64.b64decode(text_val, validate=True)
        except Exception:
            try:
                decoded = base64.b64decode(text_val)
            except Exception as exc:
                raise HTTPException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    detail="UNSUPPORTED_FILE_TYPE: Invalid uploaded document encoding.",
                ) from exc
        if len(decoded) > 8 * 1024 * 1024:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="FILE_TOO_LARGE: Uploaded Aadhaar document exceeds maximum size (8 MB).",
            )
        return decoded

    def _detect_safe_mime(raw_bytes: bytes, file_name: Optional[str]) -> Optional[str]:
        if raw_bytes.startswith(b"\xff\xd8\xff"):
            return "image/jpeg"
        if raw_bytes.startswith(b"\x89PNG\r\n\x1a\n"):
            return "image/png"
        if raw_bytes.startswith(b"RIFF") and len(raw_bytes) >= 12 and raw_bytes[8:12] == b"WEBP":
            return "image/webp"
        if raw_bytes.startswith(b"%PDF"):
            return "application/pdf"
        fn = (file_name or "").lower()
        if fn.endswith((".jpg", ".jpeg", ".png", ".webp", ".pdf")) and len(raw_bytes) > 64:
            return None
        return None

    front_bytes = _decode_doc_b64(payload.aadhaar_front_base64)
    back_bytes = _decode_doc_b64(payload.aadhaar_back_base64)
    selfie_bytes = _decode_doc_b64(payload.selfie_base64) if (payload.selfie_base64 and payload.selfie_base64.strip()) else None

    front_mime = _detect_safe_mime(front_bytes, payload.aadhaar_front_file_name)
    back_mime = _detect_safe_mime(back_bytes, payload.aadhaar_back_file_name)
    if front_mime is None or back_mime is None:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="UNSUPPORTED_FILE_TYPE: Please upload valid JPG, PNG, WEBP images or PDF files for Aadhaar Front and Back.",
        )

    def _fallback_data_url(raw_bytes: bytes, mime: str) -> str:
        return f"data:{mime};base64,{base64.b64encode(raw_bytes).decode('ascii')}"

    # Save raw submission record FIRST so automated processing/verification errors can NEVER return HTTP 500.
    now_iso = datetime.now(timezone.utc).isoformat()
    front_data_url = _fallback_data_url(front_bytes, front_mime)
    back_data_url = _fallback_data_url(back_bytes, back_mime)
    selfie_mime = _detect_safe_mime(selfie_bytes, payload.selfie_file_name) if selfie_bytes else None
    selfie_data_url = _fallback_data_url(selfie_bytes, selfie_mime) if (selfie_bytes and selfie_mime) else None
    status_code_out = "DOCUMENTS_UPLOADED_PENDING_REVIEW"

    manual_metadata: Dict[str, Any] = {
        "name": clean_name,
        "dob": canonical_dob,
        "age_years": age_years,
        "age_verified_18_plus": age_verified_flag,
        "last_4_digits": clean_last4,
        "verification_method": "MANUAL_DOCUMENT_UPLOAD",
        "digital_signature_verified": False,
        "manual_review_submitted": True,
        "submitted_at": now_iso,
        "consent_timestamp": now_iso,
        "approval_status": "PENDING_ADMIN_APPROVAL",
        "auto_verification_status": "PENDING_MANUAL_REVIEW",
        "manual_documents": {
            "aadhaar_front_data_url": front_data_url,
            "aadhaar_back_data_url": back_data_url,
            "selfie_data_url": selfie_data_url,
        },
    }

    if local_user:
        local_user.kyc_status = "manual_review_pending"
        if masked_aadhaar:
            local_user.aadhaar_number = masked_aadhaar
        local_user.aadhaar_data = manual_metadata
        local_user.kyc_photo_url = None
        if not local_user.name or local_user.name.strip().lower() in ("vendor", "runner", "partner", "customer", "new partner"):
            local_user.name = clean_name
        await db.commit()

    # Run bounded image sanitization / normalization safely; never fail upload with HTTP 500.
    try:
        sanitized_front = await asyncio.wait_for(
            asyncio.to_thread(
                sanitize_kyc_document_to_jpeg_data_url,
                front_bytes,
                file_name=payload.aadhaar_front_file_name,
            ),
            timeout=8.0,
        )
        sanitized_back = await asyncio.wait_for(
            asyncio.to_thread(
                sanitize_kyc_document_to_jpeg_data_url,
                back_bytes,
                file_name=payload.aadhaar_back_file_name,
            ),
            timeout=8.0,
        )
        sanitized_selfie = (
            await asyncio.wait_for(
                asyncio.to_thread(
                    sanitize_kyc_document_to_jpeg_data_url,
                    selfie_bytes,
                    file_name=payload.selfie_file_name,
                ),
                timeout=8.0,
            )
            if selfie_bytes
            else None
        )
        front_data_url = sanitized_front
        back_data_url = sanitized_back
        selfie_data_url = sanitized_selfie
        manual_metadata = {
            **manual_metadata,
            "manual_documents": {
                "aadhaar_front_data_url": front_data_url,
                "aadhaar_back_data_url": back_data_url,
                "selfie_data_url": selfie_data_url,
            },
        }
    except asyncio.TimeoutError:
        logger.warning("Manual KYC auto-processing timed out for user=%s; kept pending manual review", user_id)
        status_code_out = "AUTO_VERIFY_TIMEOUT_PENDING_MANUAL"
        manual_metadata = {**manual_metadata, "auto_verification_status": "TIMEOUT_PENDING_MANUAL"}
    except Exception as exc:
        logger.warning("Manual KYC auto-processing fallback (%s) for user=%s; kept pending manual review", type(exc).__name__, user_id)
        status_code_out = "AUTO_VERIFY_ERROR_PENDING_MANUAL"
        manual_metadata = {**manual_metadata, "auto_verification_status": "ERROR_PENDING_MANUAL"}
    finally:
        del front_bytes, back_bytes
        if selfie_bytes is not None:
            del selfie_bytes

    if local_user:
        local_user.aadhaar_data = manual_metadata
        try:
            await db.commit()
        except Exception as exc:
            logger.warning("Manual KYC metadata update warning for user=%s: %s", user_id, type(exc).__name__)
            await db.rollback()

    supabase_meta = {k: v for k, v in manual_metadata.items() if k != "manual_documents"}
    supabase_updates: Dict[str, Any] = {
        "kyc_status": "manual_review_pending",
        "aadhaar_data": supabase_meta,
    }
    if masked_aadhaar:
        supabase_updates["aadhaar_number"] = masked_aadhaar
    if local_user and (not local_user.name or local_user.name.strip().lower() in ("vendor", "runner", "partner", "customer", "new partner")):
        supabase_updates["name"] = clean_name
    try:
        await update_supabase_user(user_id, supabase_updates)
    except Exception as exc:
        logger.warning("Supabase sync skipped during manual KYC submit: %s", type(exc).__name__)

    return AadhaarManualSubmitResponse(
        submitted=True,
        status="MANUAL_REVIEW_PENDING",
        status_code=status_code_out,
        kyc_status="manual_review_pending",
        verification_method="MANUAL_DOCUMENT_UPLOAD",
        digital_signature_verified=False,
        manual_review_submitted=True,
        name=clean_name,
        dob=canonical_dob,
        age_years=age_years,
        masked_aadhaar=masked_aadhaar,
        message="Documents uploaded! Verification is in progress.",
    )


@router.get("/aadhaar/certificates-status")
async def get_uidai_certificates_status():
    """
    Returns non-sensitive UIDAI public certificate store readiness diagnostics
    (subjects, validity windows, SHA-256 fingerprints, and expired/rejected counts).
    """
    store = UidaiCertificateStore.get_default()
    diag = store.get_diagnostics()
    is_deployed_runtime = bool(
        os.getenv("RENDER")
        or os.getenv("RENDER_SERVICE_ID")
        or (getattr(settings, "ENVIRONMENT", "") or "").strip().lower() in ("production", "staging")
    )
    return {
        "active_count": diag["active_count"],
        "rejected_count": diag["rejected_count"],
        "test_identity_enabled": bool(is_isolated_test_harness() and not is_deployed_runtime),
        "active_certificates": [
            {
                "source": c.get("source"),
                "subject_cn": c.get("subject_cn"),
                "issuer_cn": c.get("issuer_cn"),
                "not_valid_before": c.get("not_valid_before"),
                "not_valid_after": c.get("not_valid_after"),
                "sha256_fingerprint": c.get("sha256_fingerprint"),
                "status": c.get("status"),
            }
            for c in diag["active_certificates"]
        ],
        "rejected_certificates": [
            {
                "source": c.get("source"),
                "subject_cn": c.get("subject_cn"),
                "not_valid_after": c.get("not_valid_after"),
                "reason": c.get("reason"),
            }
            for c in diag["rejected_certificates"]
        ],
    }


@router.get("/status/{user_id}")
async def get_kyc_status(
    user_id: str,
    payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    caller_id = payload.get("sub")
    caller_role = (payload.get("role") or "").lower()
    if caller_id != user_id and caller_role not in ["admin", "super_admin", "hub_manager"]:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Forbidden: You cannot inspect another user's KYC status."
        )
    local_res = await db.execute(select(User).where((User.id == user_id) | (User.phone == user_id)))
    local_user = local_res.scalars().first()
    if local_user:
        kyc_info = evaluate_user_onboarding_kyc(local_user)
        return {
            "status": "success",
            "user": {
                "id": local_user.id,
                "name": local_user.name,
                "kyc_status": kyc_info["kyc_status"],
                "aadhaar_number": local_user.aadhaar_number,
                "kyc_photo_url": local_user.kyc_photo_url,
                "digital_signature_verified": kyc_info["aadhaar_verified"],
                "manual_kyc_submitted": kyc_info["manual_kyc_submitted"],
                "aadhaar_dob": kyc_info["dob"],
                "age_verified_18_plus": kyc_info["age_verified_18_plus"],
                "verified_identity_name": kyc_info["verified_identity_name"] or kyc_info["submitted_identity_name"] or local_user.name,
                "payout_account_verified": bool(local_user.payout_account_verified),
            },
        }
    url = f"{settings.SUPABASE_URL}/rest/v1/users"
    headers = {
        "apikey": settings.SUPABASE_ANON_KEY,
        "Authorization": f"Bearer {settings.SUPABASE_ANON_KEY}"
    }
    params = {"select": "id,name,phone,kyc_status,pan_number,pan_name,aadhaar_number,kyc_photo_url", "or": f"(id.eq.{user_id},firebase_uid.eq.{user_id})"}
    try:
        async with httpx.AsyncClient(timeout=8.0) as client:
            resp = await client.get(url, params=params, headers=headers)
            if resp.status_code == 200:
                data = resp.json()
                if data:
                    return {"status": "success", "user": data[0]}
    except Exception as exc:
        logger.error("KYC status probe exception: %s", exc)
    return {"status": "success", "user": {"id": user_id, "kyc_status": "unverified"}}
