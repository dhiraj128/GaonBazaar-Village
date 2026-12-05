import re
from pydantic import BaseModel, Field, field_validator
from typing import Optional, Any, List, Dict

class SendOTPRequest(BaseModel):
    phone: str = Field(..., min_length=10, max_length=10, description="10-digit Indian mobile number", pattern=r"^[6-9]\d{9}$")
    role: str = Field("customer", max_length=16, pattern=r"^(customer|vendor|runner)$", description="customer, vendor, runner")

    @field_validator("phone", mode="before")
    @classmethod
    def clean_phone(cls, v: Any) -> str:
        if isinstance(v, str):
            if len(v) > 32:
                raise ValueError("Phone input exceeds maximum length")
            digits = re.sub(r"\D", "", v.strip())
            if len(digits) == 12 and digits.startswith("91"):
                return digits[2:]
            if len(digits) == 11 and digits.startswith("0"):
                return digits[1:]
            return digits
        return str(v)

class SendOTPResponse(BaseModel):
    status: Optional[str] = "sent"
    message: str
    session_id: str
    expires_in: int = 300
    delivery_status: Optional[str] = "dispatched"
    delivery_channel: Optional[str] = "sms"
    mock_otp: Optional[str] = None # For dev/testing environments

class VerifyOTPRequest(BaseModel):
    phone: str = Field(..., min_length=10, max_length=10, pattern=r"^[6-9]\d{9}$")
    otp: str = Field(..., min_length=6, max_length=6, pattern=r"^\d{6}$")
    session_id: Optional[str] = Field(default=None, max_length=128)
    role: Optional[str] = Field(default="customer", max_length=16, pattern=r"^(customer|vendor|runner)$")
    name: Optional[str] = Field(default=None, max_length=120)
    preferred_language: Optional[str] = Field(default=None, pattern=r"^(hi|en)$")

    @field_validator("phone", mode="before")
    @classmethod
    def clean_phone(cls, v: Any) -> str:
        if isinstance(v, str):
            if len(v) > 32:
                raise ValueError("Phone input exceeds maximum length")
            digits = re.sub(r"\D", "", v.strip())
            if len(digits) == 12 and digits.startswith("91"):
                return digits[2:]
            if len(digits) == 11 and digits.startswith("0"):
                return digits[1:]
            return digits
        return str(v)

class SavedUpiEntry(BaseModel):
    id: str
    masked_vpa: str
    label: Optional[str] = None
    verified: bool = False
    is_default: bool = False


class UserInfo(BaseModel):
    id: str
    phone: str
    name: Optional[str]
    email: Optional[str] = None
    role: str
    preferred_language: str
    avatar_url: Optional[str] = None
    primary_village: Optional[str] = None
    primary_panchayat: Optional[str] = None
    preferred_payment_method: Optional[str] = None
    saved_upi_id: Optional[str] = None
    saved_upi_ids: List[Dict[str, Any]] = Field(default_factory=list)
    is_active: bool
    kyc_status: str = "unverified"
    aadhaar_verified: bool = False
    manual_kyc_submitted: bool = False
    aadhaar_dob: Optional[str] = None
    verified_identity_name: Optional[str] = None
    payout_account_verified: bool = False

class UpdateProfileRequest(BaseModel):
    name: Optional[str] = Field(default=None, max_length=120)
    email: Optional[str] = None
    preferred_language: Optional[str] = None
    avatar_url: Optional[str] = None
    primary_village: Optional[str] = None
    primary_panchayat: Optional[str] = None
    preferred_payment_method: Optional[str] = None
    saved_upi_id: Optional[str] = None

class UploadAvatarRequest(BaseModel):
    avatar_data: str

class TokenResponse(BaseModel):
    access_token: str
    refresh_token: Optional[str] = None
    token_type: str = "bearer"
    user: UserInfo


class RefreshTokenRequest(BaseModel):
    refresh_token: str = Field(..., min_length=10, max_length=4096)


class LogoutRequest(BaseModel):
    refresh_token: Optional[str] = Field(default=None, max_length=4096)
