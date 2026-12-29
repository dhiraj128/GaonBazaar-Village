import atexit
import hmac
import hashlib
import os
import secrets
import tempfile
import pytest
import pytest_asyncio

# Isolate EVERY pytest run onto a dedicated temporary SQLite file so developer
# gaonbazaar.db is never mutated or read during automated tests.
_TEST_DB_FILE = tempfile.NamedTemporaryFile(
    prefix="gaonbazaar_pytest_",
    suffix=".db",
    delete=False,
)
_TEST_DB_FILE.close()
_TEST_DB_PATH = _TEST_DB_FILE.name.replace("\\", "/")
_TEST_ASYNC_DB_URL = f"sqlite+aiosqlite:///{_TEST_DB_PATH}"
_TEST_SYNC_DB_URL = f"sqlite:///{_TEST_DB_PATH}"

os.environ["DATABASE_URL"] = _TEST_ASYNC_DB_URL
os.environ["SYNC_DATABASE_URL"] = _TEST_SYNC_DB_URL
# Keep isolated pilot seeding enabled in pytest's temp SQLite DB (remains disabled by default in production).
os.environ.setdefault("ENABLE_PILOT_SEED_ON_STARTUP", "true")

from app.core.config import settings

settings.DATABASE_URL = _TEST_ASYNC_DB_URL
settings.SYNC_DATABASE_URL = _TEST_SYNC_DB_URL

from app.db.session import async_engine, sync_engine
from app.models.base import Base
from app.main import app
from app.api.v1.auth import OTP_STORAGE


def _cleanup_temp_test_db():
    try:
        sync_engine.dispose()
    except Exception:
        pass
    for suffix in ("", "-wal", "-shm"):
        p = f"{_TEST_DB_FILE.name}{suffix}"
        if os.path.exists(p):
            try:
                os.remove(p)
            except OSError:
                pass


atexit.register(_cleanup_temp_test_db)

# Secure test-only credentials (distinct from default dev and never used in production)
TEST_ADMIN_API_KEY = "test-sec-admin-key-9999-secure-auth-token"
TEST_SECRET_KEY = "test-sec-jwt-signing-key-9999-secure-auth-token"
TEST_RAZORPAY_KEY_ID = "rzp_test_PytestHarness001"
TEST_RAZORPAY_KEY_SECRET = "pytest_rzp_secret_9876543210"
TEST_RAZORPAY_WEBHOOK_SECRET = "pytest_rzp_webhook_secret_123456"

settings.TESTING = True
settings.ENVIRONMENT = "test"
settings.ADMIN_API_KEY = TEST_ADMIN_API_KEY
settings.SECRET_KEY = TEST_SECRET_KEY
settings.RAZORPAY_KEY_ID = TEST_RAZORPAY_KEY_ID
settings.RAZORPAY_KEY_SECRET = TEST_RAZORPAY_KEY_SECRET
settings.RAZORPAY_WEBHOOK_SECRET = TEST_RAZORPAY_WEBHOOK_SECRET


class _FakeRazorpayOrderResource:
    def __init__(self, state):
        self._state = state

    def create(self, data):
        oid = f"order_test_{secrets.token_hex(6)}"
        ent = {
            "id": oid,
            "entity": "order",
            "amount": int(data["amount"]),
            "currency": data.get("currency", "INR"),
            "receipt": data.get("receipt"),
            "notes": data.get("notes", {}),
            "status": "created",
        }
        self._state["orders"][oid] = ent
        return ent

    def payments(self, order_id):
        items = [p for p in self._state["payments"].values() if p.get("order_id") == order_id]
        return {"entity": "collection", "count": len(items), "items": items}


class _FakeRazorpayPaymentResource:
    def __init__(self, state):
        self._state = state

    def fetch(self, payment_id):
        if payment_id in self._state["payments"]:
            return self._state["payments"][payment_id]
        # Default hermetic synthetic lookup if unit test supplied a valid HMAC-signed payment ID
        # using the most recent created order for amount matching
        last_order = next(reversed(list(self._state["orders"].values())), None)
        if last_order is not None:
            amt = int(last_order["amount"])
            oid = last_order["id"]
        else:
            amt = self._state.get("default_amount_paise")
            oid = self._state.get("default_order_id")
        return {
            "id": payment_id,
            "entity": "payment",
            "amount": amt,
            "currency": self._state.get("currency_override", "INR"),
            "status": self._state.get("status_override", "captured"),
            "order_id": oid,
            "method": "upi",
            "fee": self._state.get("fee_paise", 240),
            "tax": self._state.get("tax_paise", 37),
        }

    def capture(self, payment_id, amount, options=None):
        existing = self.fetch(payment_id)
        updated = dict(existing)
        updated["status"] = "captured"
        updated["amount"] = int(amount)
        self._state["payments"][payment_id] = updated
        return updated

    def refund(self, payment_id, data):
        return {
            "id": f"rfnd_test_{secrets.token_hex(6)}",
            "entity": "refund",
            "payment_id": payment_id,
            "amount": int(data.get("amount", 0)),
            "currency": "INR",
            "status": "processed",
        }


class _FakeRazorpayUtility:
    def __init__(self, key_secret):
        self._key_secret = key_secret

    def verify_payment_signature(self, params):
        msg = f"{params['razorpay_order_id']}|{params['razorpay_payment_id']}"
        expected = hmac.new(self._key_secret.encode("utf-8"), msg.encode("utf-8"), hashlib.sha256).hexdigest()
        if not hmac.compare_digest(expected, params["razorpay_signature"]):
            raise ValueError("Invalid payment signature")
        return True

    def verify_webhook_signature(self, body, sig, secret):
        expected = hmac.new(secret.encode("utf-8"), body.encode("utf-8"), hashlib.sha256).hexdigest()
        if not hmac.compare_digest(expected, sig):
            raise ValueError("Invalid webhook signature")
        return True


class FakeRazorpayClient:
    shared_state = {
        "orders": {},
        "payments": {},
        "fee_paise": 240,
        "tax_paise": 37,
        "status_override": "captured",
        "currency_override": "INR",
    }

    @classmethod
    def reset(cls):
        cls.shared_state = {
            "orders": {},
            "payments": {},
            "fee_paise": 240,
            "tax_paise": 37,
            "status_override": "captured",
            "currency_override": "INR",
        }

    def __init__(self, auth=None):
        secret = auth[1] if auth and len(auth) > 1 else settings.RESOLVED_RAZORPAY_KEY_SECRET
        self.order = _FakeRazorpayOrderResource(FakeRazorpayClient.shared_state)
        self.payment = _FakeRazorpayPaymentResource(FakeRazorpayClient.shared_state)
        self.utility = _FakeRazorpayUtility(secret)


@pytest.fixture
def fake_razorpay_state():
    return FakeRazorpayClient.shared_state


@pytest.fixture(autouse=True)
def mock_razorpay_sdk(monkeypatch):
    FakeRazorpayClient.reset()
    try:
        import razorpay
        monkeypatch.setattr(razorpay, "Client", FakeRazorpayClient)
    except ImportError:
        pass
    import app.api.v1.payments as payments_mod
    if getattr(payments_mod, "razorpay", None) is not None:
        monkeypatch.setattr(payments_mod.razorpay, "Client", FakeRazorpayClient)


@pytest_asyncio.fixture(scope="function", autouse=True)
async def init_test_db():
    settings.TESTING = True
    settings.ENVIRONMENT = "test"
    settings.ADMIN_API_KEY = TEST_ADMIN_API_KEY
    settings.SECRET_KEY = TEST_SECRET_KEY
    settings.RAZORPAY_KEY_ID = TEST_RAZORPAY_KEY_ID
    settings.RAZORPAY_KEY_SECRET = TEST_RAZORPAY_KEY_SECRET
    settings.RAZORPAY_WEBHOOK_SECRET = TEST_RAZORPAY_WEBHOOK_SECRET
    settings.PLATFORM_FEE = 5.0
    settings.MAX_DELIVERY_RADIUS_KM = 8.0
    settings.DEFAULT_VENDOR_COMMISSION_PCT = 0.0
    from app.services.pricing_service import ACTIVE_PRICING_POLICY
    ACTIVE_PRICING_POLICY["platform_fee"] = 5.0
    ACTIVE_PRICING_POLICY["platform_fee_paise"] = 500
    OTP_STORAGE.clear()
    from app.services.bolo_usage_service import (
        drain_bolo_background_tasks,
        reset_quota_cache,
        reset_sarvam_chars_usage,
    )
    from app.services.bolo_tools import reset_bolo_inventory_cache
    from app.core.security import reset_auth_caches
    from app.api.v1.stores import invalidate_global_catalog_cache, invalidate_store_products_cache
    reset_quota_cache()
    reset_sarvam_chars_usage()
    reset_bolo_inventory_cache()
    reset_auth_caches()
    invalidate_store_products_cache()
    invalidate_global_catalog_cache()
    async with async_engine.begin() as conn:
        await conn.run_sync(Base.metadata.drop_all)
        await conn.run_sync(Base.metadata.create_all)

    async with app.router.lifespan_context(app):
        from tests.test_data_seeder import seed_test_database
        await seed_test_database()
        yield

    await drain_bolo_background_tasks()
    reset_quota_cache()
    reset_bolo_inventory_cache()
    reset_auth_caches()
    invalidate_store_products_cache()
    invalidate_global_catalog_cache()
    await async_engine.dispose()

@pytest.fixture
def admin_headers():
    return {"X-Admin-Key": settings.ADMIN_API_KEY}

async def issue_and_verify_test_token(client, phone: str, role: str = "customer", name: str = None) -> dict:
    """Helper for tests to authenticate test accounts cleanly without bypass."""
    if role in ["admin", "super_admin", "hub_manager"]:
        res = await client.post("/api/v1/admin/auth/login", json={"phone": phone, "secret_key": settings.ADMIN_API_KEY})
        token = res.json()["access_token"]
        return {"Authorization": f"Bearer {token}"}

    await client.post("/api/v1/auth/otp/send", json={"phone": phone, "role": role})
    otp = OTP_STORAGE[phone]["otp"]
    data = {"phone": phone, "otp": otp, "role": role}
    if name:
        data["name"] = name
    res = await client.post("/api/v1/auth/otp/verify", json=data)
    token = res.json()["access_token"]
    return {"Authorization": f"Bearer {token}"}


async def verify_test_partner_aadhaar(
    client,
    headers: dict,
    name: str = "Ramesh Kumar Sharma",
    last_four_mobile: str = "9012",
) -> dict:
    """Completes real synthetic RSA-signed Aadhaar Secure QR verification for partner onboarding tests."""
    from app.services.aadhaar_secure_qr import create_synthetic_signed_qr

    qr_payload, _ = create_synthetic_signed_qr(name=name, last_four_mobile=last_four_mobile)
    res = await client.post(
        "/api/v1/kyc/aadhaar/verify-qr",
        headers=headers,
        json={"qr_data": qr_payload, "consent_accepted": True},
    )
    assert res.status_code == 200, res.text
    return res.json()

