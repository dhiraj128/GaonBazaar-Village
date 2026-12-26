import re
from urllib.parse import quote, unquote
from typing import Optional
from pydantic_settings import BaseSettings

def clean_and_normalize_database_url(
    url: str,
    is_async: bool = True,
    default_ref: str = "vxewgvrjhjpntfvsmuez",
    default_region: str = "ap-south-1"
) -> str:
    """
    Normalizes PostgreSQL and SQLite database URLs:
    1. Direct Supabase IPv6 hosts (db.<ref>.supabase.co) are automatically
       routed to the IPv4-compatible AWS connection pooler (aws-0-<region>.pooler.supabase.com).
    2. Supabase connection poolers require username formatted as 'postgres.<ref>'.
    3. Safely URL-encodes special characters in passwords (e.g. #, @, !) to prevent URI parsing failure.
    4. Enforces the correct driver prefix (postgresql+asyncpg:// for async, postgresql:// for sync).
    5. Preserves SQLite local database paths intact.
    """
    if not url:
        return url

    # Handle SQLite
    if url.strip().lower().startswith("sqlite"):
        if is_async:
            if url.startswith("sqlite:///"):
                return url.replace("sqlite:///", "sqlite+aiosqlite:///", 1)
            return url
        else:
            if url.startswith("sqlite+aiosqlite:///"):
                return url.replace("sqlite+aiosqlite:///", "sqlite:///", 1)
            return url

    # Extract scheme
    if "://" in url:
        scheme_prefix, rest = url.split("://", 1)
    else:
        scheme_prefix = "postgresql"
        rest = url

    # Parse userinfo and host_part
    if "@" in rest:
        userinfo, host_part = rest.rsplit("@", 1)
    else:
        userinfo = ""
        host_part = rest

    # Parse user and password
    if ":" in userinfo:
        user, pwd = userinfo.split(":", 1)
    else:
        user = userinfo
        pwd = ""

    # Clean and re-quote password safely
    clean_pwd = quote(unquote(pwd), safe="") if pwd else ""

    # Parse query string if present
    query = ""
    if "?" in host_part:
        host_part, query = host_part.split("?", 1)

    # Parse path (database name)
    path = ""
    if "/" in host_part:
        host_port, path = host_part.split("/", 1)
    else:
        host_port = host_part

    # Parse host and port
    if ":" in host_port:
        host, port = host_port.split(":", 1)
    else:
        host = host_port
        port = "5432"

    ref = default_ref
    # Detect direct Supabase IPv6 host (e.g. db.vxewgvrjhjpntfvsmuez.supabase.co)
    match = re.match(r"^db\.([a-zA-Z0-9_-]+)\.supabase\.co$", host)
    if match:
        ref = match.group(1)
        # Direct Supabase host is IPv6-only; rewrite to AWS IPv4 connection pooler
        host = f"aws-0-{default_region}.pooler.supabase.com"
        port = "5432"
    elif "pooler.supabase.com" in host:
        if "." in user:
            ref = user.split(".", 1)[1]

    # Supabase pooler requires username in format: postgres.<project_ref>
    if "pooler.supabase.com" in host and user:
        if "." not in user:
            user = f"{user}.{ref}"

    # Reconstruct credentials and network location
    cred = f"{user}:{clean_pwd}" if clean_pwd else user
    endpoint = f"{host}:{port}" if port else host
    full_path = f"/{path}" if path else "/postgres"
    if query:
        full_path += f"?{query}"

    netloc = f"{cred}@{endpoint}" if cred else endpoint
    target_scheme = "postgresql+asyncpg" if is_async else "postgresql"
    return f"{target_scheme}://{netloc}{full_path}"

class Settings(BaseSettings):
    PROJECT_NAME: str = "GaonBazaar Rural Hyperlocal Delivery API"
    VERSION: str = "1.0.0"
    API_V1_STR: str = "/api/v1"
    
    # Security
    ENVIRONMENT: str = "development" # development, staging, production
    SECRET_KEY: str = "dev-insecure-secret-key-change-in-production"
    ALGORITHM: str = "HS256"
    ACCESS_TOKEN_EXPIRE_MINUTES: int = 60 * 24 * 7 # 7 days
    ADMIN_API_KEY: str = "dev-insecure-admin-key-change-in-production"
    TESTING: bool = False
    
    # SMS Gateway Configuration (2Factor.in Transactional OTP)
    SMS_PROVIDER: Optional[str] = "2factor" # Strictly 2Factor.in SMS OTP
    TWOFACTOR_API_KEY: Optional[str] = None
    TWOFACTOR_OTP_TEMPLATE: Optional[str] = None
    SMS_API_KEY: Optional[str] = None # Legacy Fast2SMS/MSG91 credential; never used for 2Factor.in
    SMS_SENDER_ID: str = "GAONBZ"
    SMS_TEMPLATE_ID: Optional[str] = None

    def _resolve_twofactor_key_with_source(self) -> tuple[str, str]:
        """Resolve only explicit 2Factor.in API key variables (never legacy SMS_API_KEY)."""
        import os
        candidates = [
            ("TWOFACTOR_API_KEY", os.getenv("TWOFACTOR_API_KEY")),
            ("TWO_FACTOR_API_KEY", os.getenv("TWO_FACTOR_API_KEY")),
            ("TWO_FACTOR_AUTH_API_KEY", os.getenv("TWO_FACTOR_AUTH_API_KEY")),
            ("settings.TWOFACTOR_API_KEY", self.TWOFACTOR_API_KEY),
        ]
        for src_name, val in candidates:
            cleaned = (val or "").strip()
            if cleaned:
                return cleaned, src_name
        return "", "none"

    def _resolve_twofactor_template_with_source(self) -> tuple[str, str]:
        """Preserve any configured 2Factor.in template verbatim, defaulting to OTP1 only if unset."""
        import os
        candidates = [
            ("TWOFACTOR_OTP_TEMPLATE", os.getenv("TWOFACTOR_OTP_TEMPLATE")),
            ("TWO_FACTOR_OTP_TEMPLATE", os.getenv("TWO_FACTOR_OTP_TEMPLATE")),
            ("TWOFACTOR_TEMPLATE", os.getenv("TWOFACTOR_TEMPLATE")),
            ("TWO_FACTOR_TEMPLATE", os.getenv("TWO_FACTOR_TEMPLATE")),
            ("settings.TWOFACTOR_OTP_TEMPLATE", self.TWOFACTOR_OTP_TEMPLATE),
        ]
        for src_name, val in candidates:
            cleaned = (val or "").strip()
            if cleaned:
                return cleaned, src_name
        return "OTP1", "default_OTP1"

    @property
    def RESOLVED_TWOFACTOR_API_KEY(self) -> str:
        key, _ = self._resolve_twofactor_key_with_source()
        return key

    @property
    def RESOLVED_TWOFACTOR_API_KEY_SOURCE(self) -> str:
        _, src = self._resolve_twofactor_key_with_source()
        return src

    @property
    def RESOLVED_TWOFACTOR_OTP_TEMPLATE(self) -> str:
        import urllib.parse
        raw, _ = self._resolve_twofactor_template_with_source()
        return urllib.parse.quote(raw, safe="")
    
    # Database (Default to SQLite file for robust local testing without external daemon)
    DATABASE_URL: str = "sqlite+aiosqlite:///./gaonbazaar.db"
    SYNC_DATABASE_URL: Optional[str] = None

    @property
    def ASYNC_DATABASE_URL(self) -> str:
        return clean_and_normalize_database_url(self.DATABASE_URL, is_async=True)

    @property
    def RESOLVED_SYNC_DATABASE_URL(self) -> str:
        explicit_sync = (self.SYNC_DATABASE_URL or "").strip()
        base_db = (self.DATABASE_URL or "").strip()
        if not explicit_sync or (
            explicit_sync.lower()
            in {"sqlite:///./gaonbazaar.db", "sqlite+aiosqlite:///./gaonbazaar.db"}
            and base_db
            and not base_db.lower().startswith("sqlite")
        ):
            url = base_db
        else:
            url = explicit_sync
        return clean_and_normalize_database_url(url, is_async=False)
    
    # Rural Hyperlocal Configuration
    DEFAULT_DELIVERY_RADIUS_KM: float = 8.0
    MAX_DELIVERY_RADIUS_KM: float = 8.0
    MAX_CONFIGURABLE_DELIVERY_RADIUS_KM: float = 50.0
    BASE_DELIVERY_FEE: float = 15.0
    PER_KM_DELIVERY_FEE: float = 5.0
    PLATFORM_FEE: float = 5.0 # Dynamic app_config platform fee (default ₹5)
    CUSTOMER_CANCEL_WINDOW_SECONDS: int = 120 # Strict 120-second (2-minute) cancellation
    SETTLEMENT_ELIGIBILITY_HOURS: int = 48 # Manual payouts eligible 2 days (48h) after delivery
    DEFAULT_VENDOR_COMMISSION_PCT: float = 0.0 # Strict 0% introductory rate

    # Gemini AI & Live Voice (Backend-only; never bundled into mobile APKs)
    GEMINI_API_KEY: str = ""
    GOOGLE_API_KEY: str = ""
    GEMINI_MODEL: str = "gemini-3.5-flash-lite"
    GEMINI_LIVE_MODEL: str = "models/gemini-3.8-live"
    GEMINI_LIVE_FEMALE_VOICE: str = "Kore"
    GEMINI_LIVE_MALE_VOICE: str = "Puck"
    AI_CONVERSATION_DAILY_LIMIT: int = 120
    # Dedicated ₹0-risk Bolo voice isolation & limits (never touches billed GEMINI_API_KEY by default)
    BOLO_VOICE_PROVIDER: str = "free_hybrid"  # free_hybrid | gemini_live | sarvam
    BOLO_TTS_PROVIDER: str = "sarvam"  # sarvam | edge_tts | device_tts
    SARVAM_API_KEY: str = ""
    BOLO_SARVAM_MODEL: str = "bulbul:v4-flash"
    BOLO_SARVAM_SAMPLE_RATE: int = 16000
    BOLO_SARVAM_BITRATE: str = "64k"
    BOLO_SARVAM_PACE: float = 0.97
    BOLO_SARVAM_TEMP: float = 0.65
    BOLO_SARVAM_DAILY_CHAR_CAP: int = 5000
    BOLO_SARVAM_SPEAKER_HI_FEMALE: str = "simran_hi_conversation"
    BOLO_SARVAM_SPEAKER_HI_MALE: str = "shubh_hi_ecomm"
    BOLO_SARVAM_SPEAKER_EN_FEMALE: str = "simran_en_customer"
    BOLO_SARVAM_SPEAKER_EN_MALE: str = "shubh_enhi_ads"
    BOLO_GEMINI_API_KEY: str = ""
    BOLO_GEMINI_MODEL: str = "gemini-3.5-flash-lite"
    BOLO_GEMINI_FALLBACK_MODEL: str = "gemini-3.8-flash"
    BOLO_GROQ_API_KEY: str = ""
    BOLO_ALLOW_BILLED_KEY: bool = False
    BOLO_DAILY_VOICE_MINUTES: int = 10
    BOLO_SILENCE_TIMEOUT_SEC: int = 25
    BOLO_GLOBAL_DAILY_TURNS: int = 1500
    BOLO_TEXT_DAILY_LIMIT: int = 60
    BOLO_DAILY_VOICE_SECONDS_LIMIT: int = 600  # 10 minutes default per customer per IST day
    BOLO_LOW_ALLOWANCE_WARNING_SECONDS: int = 120  # Warn when <= 2 minutes remain
    ZERO_PAID_API_SPEND: bool = True

    # Secondary Provider: Groq Conversational & Whisper Multilingual Fallback (Backend-only)
    GROQ_API_KEY: str = ""
    GROQ_MODEL: str = "qwen/qwen3.8-27b"
    BOLO_GROQ_MODEL: str = ""
    BOLO_GROQ_FALLBACK_MODEL: str = "openai/gpt-oss-20b"
    GROQ_WHISPER_MODEL: str = "whisper-large-v3-turbo"

    @property
    def RESOLVED_SARVAM_API_KEY(self) -> str:
        import os
        return (os.getenv("SARVAM_API_KEY") or self.SARVAM_API_KEY or "").strip()

    @property
    def RESOLVED_BOLO_SARVAM_MODEL(self) -> str:
        import os
        raw = (os.getenv("BOLO_SARVAM_MODEL") or self.BOLO_SARVAM_MODEL or "bulbul:v4-flash").strip()
        return raw or "bulbul:v4-flash"

    @property
    def RESOLVED_BOLO_SARVAM_DAILY_CHAR_CAP(self) -> int:
        import os
        raw = os.getenv("BOLO_SARVAM_DAILY_CHAR_CAP")
        if raw is not None and raw.strip().isdigit():
            return max(0, int(raw.strip()))
        return max(0, int(self.BOLO_SARVAM_DAILY_CHAR_CAP))

    @property
    def RESOLVED_BOLO_SARVAM_SAMPLE_RATE(self) -> int:
        import os
        raw = os.getenv("BOLO_SARVAM_SAMPLE_RATE")
        if raw is not None and raw.strip().isdigit():
            val = int(raw.strip())
            if val in (8000, 16000, 22050, 24000):
                return val
        return int(self.BOLO_SARVAM_SAMPLE_RATE) if self.BOLO_SARVAM_SAMPLE_RATE in (8000, 16000, 22050, 24000) else 16000

    @property
    def RESOLVED_BOLO_SARVAM_BITRATE(self) -> str:
        import os
        raw = (os.getenv("BOLO_SARVAM_BITRATE") or self.BOLO_SARVAM_BITRATE or "64k").strip().lower()
        return raw if raw in ("32k", "64k", "96k", "128k", "192k") else "64k"

    @property
    def RESOLVED_BOLO_SARVAM_PACE(self) -> float:
        import os
        raw = os.getenv("BOLO_SARVAM_PACE")
        try:
            val = float(raw) if raw is not None and raw.strip() else float(self.BOLO_SARVAM_PACE)
        except ValueError:
            val = 0.97
        return max(0.5, min(2.0, round(val, 2)))

    @property
    def RESOLVED_BOLO_SARVAM_TEMP(self) -> float:
        import os
        raw = os.getenv("BOLO_SARVAM_TEMP")
        try:
            val = float(raw) if raw is not None and raw.strip() else float(self.BOLO_SARVAM_TEMP)
        except ValueError:
            val = 0.65
        return max(0.01, min(1.0, round(val, 2)))

    @property
    def RESOLVED_BOLO_GROQ_MODEL(self) -> str:
        import os
        return (
            os.getenv("BOLO_GROQ_MODEL")
            or self.BOLO_GROQ_MODEL
            or os.getenv("GROQ_MODEL")
            or self.GROQ_MODEL
            or "qwen/qwen3.8-27b"
        ).strip()

    @property
    def RESOLVED_BOLO_GROQ_FALLBACK_MODEL(self) -> str:
        import os
        return (
            os.getenv("BOLO_GROQ_FALLBACK_MODEL")
            or self.BOLO_GROQ_FALLBACK_MODEL
            or "openai/gpt-oss-20b"
        ).strip()

    @property
    def RESOLVED_BOLO_TTS_PROVIDER(self) -> str:
        import os
        raw = (os.getenv("BOLO_TTS_PROVIDER") or self.BOLO_TTS_PROVIDER or "sarvam").strip().lower()
        if raw in ("sarvam", "device_tts", "edge_tts", "gemini_live"):
            return raw
        return "sarvam"

    @property
    def RESOLVED_BOLO_ALLOW_BILLED_KEY(self) -> bool:
        import os
        raw = os.getenv("BOLO_ALLOW_BILLED_KEY")
        if raw is not None:
            return raw.strip().lower() in ("1", "true", "yes", "on")
        return bool(self.BOLO_ALLOW_BILLED_KEY)

    @property
    def RESOLVED_BOLO_GEMINI_KEY_WITH_SOURCE(self) -> tuple[str, str]:
        """Dedicated unbilled Free-Tier key only; refuses billed GEMINI_API_KEY unless explicitly allowed."""
        import os
        dedicated = (
            os.getenv("BOLO_GEMINI_API_KEY")
            or self.BOLO_GEMINI_API_KEY
            or ""
        ).strip()
        if dedicated:
            return dedicated, "bolo_dedicated"
        if self.RESOLVED_BOLO_ALLOW_BILLED_KEY:
            billed = self.RESOLVED_GEMINI_API_KEY
            if billed:
                return billed, "billed_fallback"
        return "", "none"

    @property
    def RESOLVED_BOLO_GEMINI_MODEL(self) -> str:
        import os
        raw = (os.getenv("BOLO_GEMINI_MODEL") or self.BOLO_GEMINI_MODEL or "gemini-3.5-flash-lite").strip()
        return raw or "gemini-3.5-flash-lite"

    @property
    def RESOLVED_BOLO_GEMINI_FALLBACK_MODEL(self) -> str:
        import os
        raw = (os.getenv("BOLO_GEMINI_FALLBACK_MODEL") or self.BOLO_GEMINI_FALLBACK_MODEL or "gemini-3.8-flash").strip()
        return raw or "gemini-3.8-flash"

    @property
    def RESOLVED_BOLO_GEMINI_API_KEY(self) -> str:
        key, _ = self.RESOLVED_BOLO_GEMINI_KEY_WITH_SOURCE
        return key

    @property
    def RESOLVED_BOLO_GEMINI_KEY_SOURCE(self) -> str:
        _, src = self.RESOLVED_BOLO_GEMINI_KEY_WITH_SOURCE
        return src

    @property
    def RESOLVED_BOLO_GROQ_API_KEY(self) -> str:
        import os
        return (
            os.getenv("BOLO_GROQ_API_KEY")
            or self.BOLO_GROQ_API_KEY
            or os.getenv("GROQ_API_KEY")
            or self.GROQ_API_KEY
            or ""
        ).strip()

    @property
    def RESOLVED_BOLO_DAILY_VOICE_SECONDS(self) -> int:
        import os
        env_mins = os.getenv("BOLO_DAILY_VOICE_MINUTES")
        if env_mins is not None and env_mins.strip().isdigit():
            return max(60, int(env_mins.strip()) * 60)
        return max(60, int(self.BOLO_DAILY_VOICE_MINUTES or 10) * 60)

    @property
    def RESOLVED_BOLO_SILENCE_TIMEOUT_SEC(self) -> int:
        import os
        raw = os.getenv("BOLO_SILENCE_TIMEOUT_SEC")
        if raw is not None and raw.strip().isdigit():
            return max(10, int(raw.strip()))
        return max(10, int(self.BOLO_SILENCE_TIMEOUT_SEC or 25))

    @property
    def RESOLVED_BOLO_GLOBAL_DAILY_TURNS(self) -> int:
        import os
        raw = os.getenv("BOLO_GLOBAL_DAILY_TURNS")
        if raw is not None and raw.strip().isdigit():
            return max(1, int(raw.strip()))
        return max(1, int(self.BOLO_GLOBAL_DAILY_TURNS or 1500))

    @property
    def RESOLVED_BOLO_TEXT_DAILY_LIMIT(self) -> int:
        import os
        raw = os.getenv("BOLO_TEXT_DAILY_LIMIT")
        if raw is not None and raw.strip().isdigit():
            return max(1, int(raw.strip()))
        return max(1, int(self.BOLO_TEXT_DAILY_LIMIT or 60))

    @property
    def RESOLVED_GEMINI_API_KEY(self) -> str:
        import os
        return (
            os.getenv("GEMINI_API_KEY")
            or os.getenv("GOOGLE_API_KEY")
            or self.GEMINI_API_KEY
            or self.GOOGLE_API_KEY
            or ""
        ).strip()

    @property
    def RESOLVED_GROQ_API_KEY(self) -> str:
        import os
        return (os.getenv("GROQ_API_KEY") or self.GROQ_API_KEY or "").strip()
    
    # Razorpay Merchant Display Name (no hardcoded direct-UPI VPA bypass)
    MERCHANT_UPI_ID: Optional[str] = None
    MERCHANT_NAME: str = "Apna GaonBazaar"

    # Razorpay Payment Gateway Configuration (Must be supplied securely via environment variables)
    RAZORPAY_KEY_ID: Optional[str] = None
    RAZORPAY_KEY_SECRET: Optional[str] = None
    RAZORPAY_WEBHOOK_SECRET: Optional[str] = None
    RAZORPAY_CARDS_ENABLED: bool = True
    RAZORPAY_NETBANKING_ENABLED: bool = True
    RAZORPAY_EMI_ENABLED: bool = True
    RAZORPAY_CARDLESS_EMI_ENABLED: bool = False
    RAZORPAY_SAVED_CARDS_ENABLED: bool = False
    RAZORPAY_NO_COST_EMI_ENABLED: bool = False
    # Enable strictly after Razorpay Support activates S2S JSON V2 on the live merchant account
    # and GET /api/v1/payments/diagnostic?probe_s2s_v2=1 confirms supported=true.
    RAZORPAY_S2S_JSON_V2_ENABLED: bool = False
    # Optional isolated AI background-removal worker (NEVER runs ONNX inside the 512 MB API).
    BG_WORKER_URL: Optional[str] = None
    IMAGE_BG_WORKER_URL: Optional[str] = None
    IMAGE_BG_WORKER_SECRET: str = ""
    
    # Cashfree SecureID KYC Configuration (must be supplied securely via env vars)
    CASHFREE_CLIENT_ID: str = ""
    CASHFREE_CLIENT_SECRET: str = ""

    @property
    def RESOLVED_CASHFREE_CLIENT_SECRET(self) -> str:
        import os
        return (os.getenv("CASHFREE_CLIENT_SECRET") or self.CASHFREE_CLIENT_SECRET or "").strip()

    PLAY_STORE_REVIEW_ENABLED: bool = False
    PLAY_REVIEW_SHARED_PHONE: str = ""
    PLAY_REVIEW_SHARED_CODE: str = ""
    PLAY_REVIEW_SHARED_CODE_HASH: str = ""
    PLAY_REVIEW_CUSTOMER_PHONE: str = ""
    PLAY_REVIEW_CUSTOMER_CODE: str = ""
    PLAY_REVIEW_CUSTOMER_CODE_HASH: str = ""
    PLAY_REVIEW_VENDOR_PHONE: str = ""
    PLAY_REVIEW_VENDOR_CODE: str = ""
    PLAY_REVIEW_VENDOR_CODE_HASH: str = ""
    PLAY_REVIEW_RUNNER_PHONE: str = ""
    PLAY_REVIEW_RUNNER_CODE: str = ""
    PLAY_REVIEW_RUNNER_CODE_HASH: str = ""
    CASHFREE_BASE_URL: str = "https://api.cashfree.com/verification"
    SUPABASE_URL: str = "https://vxewgvrjhjpntfvsmuez.supabase.co"
    SUPABASE_SERVICE_ROLE_KEY: Optional[str] = None
    SUPABASE_CATALOG_BUCKET: str = "global-catalog"
    SUPABASE_ANON_KEY: str = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InZ4ZXdndnJqaGpwbnRmdnNtdWV6Iiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTM1NDkwMzcsImV4cCI6MjEwOTEyNTAzN30.3jUR0U9RGcgc2q-zeWX7OeWaFqugSHOFdDieYoGFIwQ"

    @property
    def RESOLVED_RAZORPAY_KEY_ID(self) -> str:
        import os
        return (
            os.getenv("RAZORPAY_KEY_ID")
            or os.getenv("RAZORPAY_KEY")
            or os.getenv("RAZORPAY_API_KEY")
            or os.getenv("VITE_RAZORPAY_KEY_ID")
            or self.RAZORPAY_KEY_ID
            or ""
        ).strip()

    @property
    def RESOLVED_RAZORPAY_KEY_SECRET(self) -> str:
        import os
        return (
            os.getenv("RAZORPAY_KEY_SECRET")
            or os.getenv("RAZORPAY_SECRET")
            or os.getenv("RAZORPAY_SECRET_KEY")
            or os.getenv("RAZORPAY_API_SECRET")
            or self.RAZORPAY_KEY_SECRET
            or ""
        ).strip()

    @property
    def RESOLVED_RAZORPAY_WEBHOOK_SECRET(self) -> str:
        import os
        return (
            os.getenv("RAZORPAY_WEBHOOK_SECRET")
            or os.getenv("RAZORPAY_WEBHOOK_KEY")
            or os.getenv("RAZORPAY_WEBHOOK")
            or self.RAZORPAY_WEBHOOK_SECRET
            or ""
        ).strip()

    @property
    def RAZORPAY_MODE(self) -> str:
        key_id = self.RESOLVED_RAZORPAY_KEY_ID
        if key_id.startswith("rzp_live_"):
            return "live"
        if key_id.startswith("rzp_test_"):
            return "test"
        return "unconfigured"
    
    # Maps / Geocoding Configuration (Managed via environment variable; never hardcode keys)
    GOOGLE_MAPS_API_KEY: Optional[str] = None
    GOOGLE_MAPS_SERVER_API_KEY: Optional[str] = None

    @property
    def RESOLVED_GOOGLE_MAPS_API_KEY_WITH_SOURCE(self) -> tuple[str, str]:
        import os
        candidates = [
            ("GOOGLE_MAPS_SERVER_API_KEY", os.getenv("GOOGLE_MAPS_SERVER_API_KEY")),
            ("GOOGLE_MAPS_API_KEY", os.getenv("GOOGLE_MAPS_API_KEY")),
            ("MAPS_API_KEY", os.getenv("MAPS_API_KEY")),
            ("settings.GOOGLE_MAPS_SERVER_API_KEY", self.GOOGLE_MAPS_SERVER_API_KEY),
            ("settings.GOOGLE_MAPS_API_KEY", self.GOOGLE_MAPS_API_KEY),
        ]
        blocked_placeholders = {
            "AIzaSyGaonBazaarVillageMapsKeyMinapurMuzaffarpur",
            "AIzaSyBqHZrBX7WMEw2vt5COVwfK7a4lZpGapMc",
        }
        for source_name, val in candidates:
            cleaned = (val or "").strip()
            if cleaned and cleaned not in blocked_placeholders:
                return cleaned, source_name
        return "", "none"

    @property
    def RESOLVED_GOOGLE_MAPS_API_KEY(self) -> str:
        key, _ = self.RESOLVED_GOOGLE_MAPS_API_KEY_WITH_SOURCE
        return key

    @property
    def GOOGLE_MAPS_KEY_ENV_SOURCE(self) -> str:
        _, source_name = self.RESOLVED_GOOGLE_MAPS_API_KEY_WITH_SOURCE
        return source_name

    # Pilot Geography & Cohort Isolation
    PILOT_BLOCK: str = "Minapur"
    PILOT_DISTRICT: str = "Muzaffarpur"
    PILOT_STATE: str = "Bihar"
    DEFAULT_CENTER_LAT: float = 26.2153
    DEFAULT_CENTER_LNG: float = 85.3456
    PILOT_ISOLATION_ENABLED: bool = False
    PILOT_ALLOWLIST_PHONES: str = ""
    PILOT_CUSTOMER_PHONES: str = ""
    PILOT_VENDOR_PHONES: str = ""
    PILOT_RUNNER_PHONES: str = ""
    PILOT_COHORT_TAG: str = "PILOT_V1"
    
    class Config:
        case_sensitive = True

settings = Settings()
