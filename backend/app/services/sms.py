import os
import re
import secrets
import time
import logging
import urllib.parse
from typing import Dict, Any, Optional, Tuple
import httpx
from fastapi import HTTPException, status
from app.core.config import settings

logger = logging.getLogger("gaonbazaar.sms")

_sms_http_client: Optional[httpx.AsyncClient] = None


def is_isolated_test_harness() -> bool:
    """True only inside local automated test execution (never production/staging/dev)."""
    env = (getattr(settings, "ENVIRONMENT", "") or "").strip().lower()
    return bool(getattr(settings, "TESTING", False) and env in ("test", "testing"))


def normalize_indian_phone(phone: str) -> str:
    """
    Normalizes any Indian mobile phone number representation cleanly to 10 digits
    before formatting for the 2Factor.in SMS OTP API (+91{ten_digit_phone}).
    """
    if not phone:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Phone number is required."
        )

    digits = re.sub(r"\D", "", str(phone).strip())

    if len(digits) == 12 and digits.startswith("91"):
        digits = digits[2:]
    elif len(digits) == 11 and digits.startswith("0"):
        digits = digits[1:]

    if len(digits) != 10 or digits[0] not in "6789":
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Please provide a valid 10-digit Indian mobile number starting with 6-9."
        )

    return digits


def mask_indian_phone(ten_digit_phone: str) -> str:
    """Returns redacted Indian phone format safe for logs and user status messages."""
    suffix = ten_digit_phone[-4:] if len(ten_digit_phone) >= 4 else "XXXX"
    return f"+91 XXXXX {suffix}"


def resolve_twofactor_credentials() -> Tuple[str, str, str, str]:
    """
    Resolves (api_key, source_var_name, raw_template, encoded_template).
    Uses explicit TWOFACTOR_API_KEY / TWO_FACTOR_API_KEY / TWO_FACTOR_AUTH_API_KEY only
    (never falls back to legacy Fast2SMS SMS_API_KEY) and preserves configured OTP template.
    """
    api_key, key_source = settings._resolve_twofactor_key_with_source()
    raw_template, _ = settings._resolve_twofactor_template_with_source()
    encoded_template = urllib.parse.quote(raw_template, safe="")
    return api_key, key_source, raw_template, encoded_template


def log_sanitized_sms_gateway_summary(context: str = "Startup") -> None:
    """Log non-secret SMS provider/key-presence/template diagnostics (never secret values)."""
    api_key, key_source, raw_template, _ = resolve_twofactor_credentials()
    _, template_source = settings._resolve_twofactor_template_with_source()
    legacy_sms_present = bool((os.getenv("SMS_API_KEY") or getattr(settings, "SMS_API_KEY", None) or "").strip())
    provider = (os.getenv("SMS_PROVIDER") or getattr(settings, "SMS_PROVIDER", None) or "2factor").strip()
    logger.info(
        "[SMS Gateway %s] environment=%s testing=%s sms_provider=%s key_configured=%s "
        "key_source=%s template_source=%s active_template=%s legacy_sms_api_key_ignored=%s",
        context,
        (getattr(settings, "ENVIRONMENT", "") or "").strip(),
        bool(getattr(settings, "TESTING", False)),
        provider,
        bool(api_key),
        key_source,
        template_source,
        raw_template,
        legacy_sms_present,
    )


def get_sms_http_client() -> httpx.AsyncClient:
    """Returns shared AsyncClient with granular connect/read timeouts for 2Factor.in gateway requests."""
    global _sms_http_client
    if _sms_http_client is None or _sms_http_client.is_closed:
        _sms_http_client = httpx.AsyncClient(
            timeout=httpx.Timeout(connect=3.0, read=7.0, write=3.0, pool=3.0),
            limits=httpx.Limits(max_connections=20, max_keepalive_connections=10),
            headers={
                "Accept": "application/json",
                "User-Agent": "ApnaGaonBazaar/1.0 (Transactional-SMS-Service; +https://www.apnagaonbazaar.in)",
            },
        )
    return _sms_http_client


async def close_sms_http_client() -> None:
    """Gracefully closes the pooled 2Factor.in AsyncClient during server shutdown."""
    global _sms_http_client
    if _sms_http_client is not None and not _sms_http_client.is_closed:
        try:
            await _sms_http_client.aclose()
        except Exception:
            pass
    _sms_http_client = None


def _sanitize_provider_error(raw_detail: Any, raw_text: str = "") -> Tuple[str, str]:
    """Classifies 2Factor.in error response safely without exposing credentials."""
    detail_str = str(raw_detail or raw_text or "").strip()
    lower = f"{detail_str} {raw_text}".lower()

    if "waf" in lower or "access denied" in lower:
        return "waf_blocked", "Blocked by gateway WAF: Access Denied"
    if "invalid api" in lower or "unauthorized" in lower or "invalid key" in lower:
        return "invalid_credentials", "Invalid SMS gateway credentials"
    if "balance" in lower or "credit" in lower or "insufficient" in lower:
        return "insufficient_balance", detail_str[:160] or "Insufficient SMS gateway credits"
    if "template" in lower:
        return "invalid_template", detail_str[:160] or "Invalid SMS OTP template"
    if "dnd" in lower or "block" in lower:
        return "sms_blocked", detail_str[:160] or "Recipient rejected or blocked by SMS carrier"

    cleaned = re.sub(r"https?://\S+", "[redacted-url]", detail_str)
    return "provider_rejected", cleaned[:180] or "Rejected by 2Factor.in gateway"


async def send_sms_otp(phone: str, otp: Optional[str] = None, role: str = "customer") -> Dict[str, Any]:
    """
    Requests transactional 6-digit SMS OTP via official 2Factor.in AUTOGEN endpoint:
    GET https://2factor.in/API/V1/{TWOFACTOR_API_KEY}/SMS/+91{ten_digit_phone}/AUTOGEN/{template_name}

    Distinguishes provider acceptance ('provider_accepted') from confirmed handset delivery.
    Raises actionable HTTP errors whenever credentials are missing or the gateway rejects/times out.
    """
    ten_digit_phone = normalize_indian_phone(phone)
    masked_phone = mask_indian_phone(ten_digit_phone)
    api_key, key_source, raw_template, template = resolve_twofactor_credentials()

    if not api_key:
        if not is_isolated_test_harness():
            logger.error("[SMS Gateway] CRITICAL: 2Factor API key is missing in non-test runtime.")
            raise HTTPException(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                detail="SMS OTP service is not configured. Missing TWOFACTOR_API_KEY.",
            )
        logger.info("[SMS Gateway] Isolated test harness active without API key for %s.", masked_phone)
        return {
            "status": "accepted_test_harness",
            "accepted": True,
            "handset_delivery_confirmed": False,
            "provider": "test_harness",
            "session_id": f"sess_test_{ten_digit_phone}_{secrets.token_hex(4)}",
            "message": "OTP accepted by local isolated test harness",
        }

    encoded_key = urllib.parse.quote(api_key, safe="-_")
    endpoint_url = f"https://2factor.in/API/V1/{encoded_key}/SMS/+91{ten_digit_phone}/AUTOGEN/{template}"

    logger.info(
        "[SMS 2Factor] Dispatching AUTOGEN/%s OTP request for %s (source=%s)",
        raw_template,
        masked_phone,
        key_source,
    )

    t0 = time.perf_counter()
    try:
        client = get_sms_http_client()
        resp = await client.get(endpoint_url)
    except httpx.TimeoutException as exc:
        elapsed_ms = int((time.perf_counter() - t0) * 1000)
        logger.error(
            "[SMS 2Factor] Gateway timeout (%s, elapsed_ms=%d) dispatching OTP to %s",
            type(exc).__name__,
            elapsed_ms,
            masked_phone,
        )
        raise HTTPException(
            status_code=status.HTTP_504_GATEWAY_TIMEOUT,
            detail="SMS gateway timed out while requesting OTP from 2Factor.in. Please try again.",
        )
    except httpx.RequestError as exc:
        elapsed_ms = int((time.perf_counter() - t0) * 1000)
        logger.error(
            "[SMS 2Factor] Network error (%s, elapsed_ms=%d) contacting 2Factor.in for %s",
            type(exc).__name__,
            elapsed_ms,
            masked_phone,
        )
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail="Unable to reach SMS gateway (2Factor.in). Please check network and retry.",
        )
    elapsed_ms = int((time.perf_counter() - t0) * 1000)

    try:
        res_data = resp.json()
    except Exception:
        res_data = {}

    provider_status = res_data.get("Status") if isinstance(res_data, dict) else None
    provider_details = res_data.get("Details") if isinstance(res_data, dict) else None

    if resp.status_code == 200 and provider_status == "Success":
        session_id = str(provider_details or "").strip()
        if not session_id:
            logger.error("[SMS 2Factor] Empty session ID returned by 2Factor.in for %s", masked_phone)
            raise HTTPException(
                status_code=status.HTTP_502_BAD_GATEWAY,
                detail="SMS gateway accepted request without returning a session ID. Please retry.",
            )
        logger.info(
            "[SMS 2Factor] Provider accepted OTP request for %s (HTTP 200, elapsed_ms=%d, session_prefix=%s...)",
            masked_phone,
            elapsed_ms,
            session_id[:8],
        )
        return {
            "status": "provider_accepted",
            "accepted": True,
            "handset_delivery_confirmed": False,
            "provider": "2factor",
            "session_id": session_id,
            "message": "OTP request accepted by 2Factor.in for SMS dispatch",
        }

    category, sanitized_err = _sanitize_provider_error(provider_details, resp.text or "")
    logger.error(
        "[SMS 2Factor] Gateway failure for %s: category=%s http_status=%s provider_status=%s detail=%s",
        masked_phone,
        category,
        resp.status_code,
        provider_status,
        sanitized_err,
    )
    err_status = (
        status.HTTP_400_BAD_REQUEST
        if resp.status_code in (400, 422)
        else status.HTTP_502_BAD_GATEWAY
    )
    raise HTTPException(
        status_code=err_status,
        detail=f"SMS OTP delivery failed via 2Factor.in ({resp.status_code}): {sanitized_err}",
    )


async def verify_sms_otp(session_id: str, otp: str) -> Dict[str, Any]:
    """
    Verifies a 6-digit SMS OTP against 2Factor.in verification API:
    GET https://2factor.in/API/V1/{TWOFACTOR_API_KEY}/SMS/VERIFY/{session_id}/{otp_code}
    """
    clean_session = (session_id or "").strip()
    clean_otp = (otp or "").strip()
    if not clean_session or not re.fullmatch(r"\d{6}", clean_otp):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Valid OTP session ID and 6-digit OTP code are required for verification.",
        )

    api_key, key_source, _, _ = resolve_twofactor_credentials()
    if not api_key:
        logger.error("[SMS Gateway] 2Factor API key is missing during OTP verification.")
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="SMS gateway verification service is not configured: missing TWOFACTOR_API_KEY.",
        )

    encoded_key = urllib.parse.quote(api_key, safe="-_")
    encoded_session = urllib.parse.quote(clean_session, safe="-_")
    verify_url = f"https://2factor.in/API/V1/{encoded_key}/SMS/VERIFY/{encoded_session}/{clean_otp}"
    logger.info("[SMS 2Factor] Verifying OTP against session %s... (source=%s)", clean_session[:8], key_source)

    try:
        client = get_sms_http_client()
        resp = await client.get(verify_url)
    except httpx.TimeoutException as exc:
        logger.error("[SMS 2Factor] Gateway timeout (%s) verifying session %s...", type(exc).__name__, clean_session[:8])
        raise HTTPException(
            status_code=status.HTTP_504_GATEWAY_TIMEOUT,
            detail="SMS verification gateway timed out. Please try again.",
        )
    except httpx.RequestError as exc:
        logger.error("[SMS 2Factor] Network error (%s) verifying session %s...", type(exc).__name__, clean_session[:8])
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail="Unable to reach SMS gateway verification service. Please retry.",
        )

    try:
        res_data = resp.json()
    except Exception:
        res_data = {}

    provider_status = res_data.get("Status") if isinstance(res_data, dict) else None
    provider_details = str(res_data.get("Details", "") if isinstance(res_data, dict) else resp.text or "").strip()
    lower_details = provider_details.lower()

    logger.info(
        "[SMS 2Factor] Verify response for session %s...: HTTP %s, Status=%s",
        clean_session[:8],
        resp.status_code,
        provider_status,
    )

    if resp.status_code == 200 and provider_status == "Success" and "matched" in lower_details:
        return {
            "status": "matched",
            "verified": True,
            "session_id": clean_session,
            "message": "OTP verified successfully via 2Factor.in",
        }

    if "expired" in lower_details:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Verification code has expired. Please request a new OTP.",
        )

    if "mismatch" in lower_details or (resp.status_code == 200 and provider_status == "Error" and "otp" in lower_details):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Incorrect verification code. Please check your SMS and try again.",
        )

    if resp.status_code >= 500 or "invalid api" in lower_details or "unauthorized" in lower_details or "waf" in lower_details:
        _, sanitized_err = _sanitize_provider_error(provider_details, resp.text or "")
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail=f"SMS gateway verification error ({resp.status_code}): {sanitized_err}",
        )

    raise HTTPException(
        status_code=status.HTTP_400_BAD_REQUEST,
        detail="Incorrect verification code. Please check your SMS and try again.",
    )


async def diagnose_twofactor_configuration() -> Dict[str, Any]:
    """
    Sanitized Admin-only SMS diagnostic helper.
    Reports variable presence (never values), active template, runtime flags,
    and performs a non-SMS-sending 2Factor BAL/SMS check when configured.
    """
    api_key, key_source, raw_template, _ = resolve_twofactor_credentials()
    _, template_source = settings._resolve_twofactor_template_with_source()
    legacy_sms_present = bool((os.getenv("SMS_API_KEY") or getattr(settings, "SMS_API_KEY", None) or "").strip())
    env_presence = {
        "TWOFACTOR_API_KEY": bool((os.getenv("TWOFACTOR_API_KEY") or "").strip()),
        "TWO_FACTOR_API_KEY": bool((os.getenv("TWO_FACTOR_API_KEY") or "").strip()),
        "TWO_FACTOR_AUTH_API_KEY": bool((os.getenv("TWO_FACTOR_AUTH_API_KEY") or "").strip()),
        "SMS_API_KEY": legacy_sms_present,
        "SMS_PROVIDER": (os.getenv("SMS_PROVIDER") or getattr(settings, "SMS_PROVIDER", None) or "").strip() or None,
        "TWOFACTOR_OTP_TEMPLATE": (os.getenv("TWOFACTOR_OTP_TEMPLATE") or getattr(settings, "TWOFACTOR_OTP_TEMPLATE", None) or "").strip() or None,
        "TWO_FACTOR_OTP_TEMPLATE": (os.getenv("TWO_FACTOR_OTP_TEMPLATE") or "").strip() or None,
        "SMS_TEMPLATE_ID": (os.getenv("SMS_TEMPLATE_ID") or getattr(settings, "SMS_TEMPLATE_ID", None) or "").strip() or None,
        "ENVIRONMENT": (getattr(settings, "ENVIRONMENT", "") or "").strip(),
        "TESTING": bool(getattr(settings, "TESTING", False)),
    }

    balance_check: Dict[str, Any] = {"status": "untested"}
    if api_key:
        encoded_key = urllib.parse.quote(api_key, safe="-_")
        bal_url = f"https://2factor.in/API/V1/{encoded_key}/BAL/SMS"
        try:
            client = get_sms_http_client()
            resp = await client.get(bal_url)
            try:
                data = resp.json()
            except Exception:
                data = {}
            balance_check = {
                "status": "checked",
                "http_status": resp.status_code,
                "provider_status": data.get("Status") if isinstance(data, dict) else None,
                "details": str(data.get("Details") or "")[:80] if isinstance(data, dict) else "non_json_response",
            }
        except httpx.TimeoutException:
            balance_check = {"status": "timeout"}
        except httpx.RequestError as exc:
            balance_check = {"status": "network_error", "error_type": type(exc).__name__}

    return {
        "provider": "2factor",
        "key_configured": bool(api_key),
        "key_source": key_source,
        "key_length": len(api_key) if api_key else 0,
        "legacy_sms_api_key_ignored": legacy_sms_present,
        "active_template": raw_template,
        "template_source": template_source,
        "test_harness_active": is_isolated_test_harness(),
        "env": env_presence,
        "gateway_balance_check": balance_check,
    }
