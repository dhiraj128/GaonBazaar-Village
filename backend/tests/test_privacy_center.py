import secrets
import time
from datetime import datetime, timedelta, timezone
import pytest
from httpx import AsyncClient, ASGITransport
from sqlalchemy import delete, update
from sqlalchemy.future import select

from app.main import app
from app.api.v1.auth import OTP_STORAGE
from app.db.session import AsyncSessionLocal
from app.models.base import Address, Order, PrivacyGrievance, Store, User
from app.services.geo_service import reverse_geocode_location


async def _login_customer(client: AsyncClient, phone: str) -> tuple[dict, str]:
    await client.post("/api/v1/auth/otp/send", json={"phone": phone, "role": "customer"})
    otp_code = OTP_STORAGE[phone]["otp"]
    res = await client.post(
        "/api/v1/auth/otp/verify",
        json={"phone": phone, "otp": otp_code, "role": "customer"},
    )
    assert res.status_code == 200, res.text
    data = res.json()
    headers = {"Authorization": f"Bearer {data['access_token']}"}
    return headers, data["user"]["id"]


@pytest.mark.asyncio
async def test_privacy_center_data_export_consents_grievances_isolation():
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        phone_a = f"93{int(time.time() * 100) % 100000000:08d}"
        phone_b = f"94{int(time.time() * 100) % 100000000:08d}"
        headers_a, user_a_id = await _login_customer(client, phone_a)
        headers_b, user_b_id = await _login_customer(client, phone_b)

        # Save an address & bank/UPI ref for User A
        addr_res = await client.post(
            "/api/v1/addresses",
            headers=headers_a,
            json={
                "title": "Home",
                "recipient_name": "Sunita Devi",
                "phone": phone_a,
                "latitude": 26.2230,
                "longitude": 85.3520,
                "village": "Chaturshi",
                "block": "Minapur",
                "district": "Muzaffarpur",
                "state": "Bihar",
                "pin_code": "843129",
                "is_default": True,
            },
        )
        assert addr_res.status_code in (200, 201), addr_res.text

        # 1. Request My Data (User A sees A's data; User B never sees A's data)
        exp_a = await client.post("/api/v1/privacy/data-export", headers=headers_a)
        assert exp_a.status_code == 200, exp_a.text
        body_a = exp_a.json()
        assert body_a["status"] == "READY"
        assert body_a["request_id"].startswith("EXP-")
        assert body_a["profile"]["id"] == user_a_id
        assert len(body_a["addresses"]) >= 1
        assert body_a["addresses"][0]["village"] == "Chaturshi"

        exp_b = await client.get("/api/v1/privacy/data-export", headers=headers_b)
        assert exp_b.status_code == 200, exp_b.text
        body_b = exp_b.json()
        assert body_b["profile"]["id"] == user_b_id
        assert all(a.get("recipient_name") != "Sunita Devi" for a in body_b["addresses"])

        # 2. Consent Management persists optional flags and preserves mandatory processing
        c_get = await client.get("/api/v1/privacy/consents", headers=headers_a)
        assert c_get.status_code == 200
        assert len(c_get.json()["mandatory_processing"]) == 3
        assert all(m["required"] is True and m["editable"] is False for m in c_get.json()["mandatory_processing"])

        c_put = await client.put(
            "/api/v1/privacy/consents",
            headers=headers_a,
            json={
                "promotional_updates": True,
                "personalized_suggestions": False,
                "analytics_diagnostics": True,
            },
        )
        assert c_put.status_code == 200
        opts = c_put.json()["optional_consents"]
        assert opts["promotional_updates"] is True
        assert opts["personalized_suggestions"] is False
        assert opts["analytics_diagnostics"] is True

        # Confirm persisted cleanly on re-read & isolated from User B
        c_a2 = await client.get("/api/v1/privacy/consents", headers=headers_a)
        assert c_a2.json()["optional_consents"]["promotional_updates"] is True
        c_b = await client.get("/api/v1/privacy/consents", headers=headers_b)
        assert c_b.json()["optional_consents"]["promotional_updates"] is False

        # 3. Grievance Redressal generates real GRV ID and enforces user scoping
        g_post = await client.post(
            "/api/v1/privacy/grievances",
            headers=headers_a,
            json={
                "category": "DATA_CORRECTION",
                "subject": "Correct my delivery village metadata",
                "description": "Please ensure my old secondary label is removed from archive.",
                "contact_email": "sunita@example.com",
            },
        )
        assert g_post.status_code == 201, g_post.text
        g_data = g_post.json()["grievance"]
        assert g_data["reference_number"].startswith("GRV-")
        assert g_data["status"] == "SUBMITTED"

        g_list_a = await client.get("/api/v1/privacy/grievances", headers=headers_a)
        assert g_list_a.status_code == 200
        assert g_list_a.json()["grievance_officer"]["email"] == "contact@apnagaonbazaar.in"
        assert any(item["reference_number"] == g_data["reference_number"] for item in g_list_a.json()["grievances"])

        g_list_b = await client.get("/api/v1/privacy/grievances", headers=headers_b)
        assert g_list_b.status_code == 200
        assert all(item["reference_number"] != g_data["reference_number"] for item in g_list_b.json()["grievances"])


@pytest.mark.asyncio
async def test_privacy_deactivate_preserves_data_and_reactivates_on_otp_login():
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        phone = f"95{int(time.time() * 100) % 100000000:08d}"
        headers, user_id = await _login_customer(client, phone)

        # Save an address before deactivation
        addr_res = await client.post(
            "/api/v1/addresses",
            headers=headers,
            json={
                "title": "Home",
                "recipient_name": "Kiran Kumari",
                "phone": phone,
                "latitude": 26.2235,
                "longitude": 85.3525,
                "village": "Chaturshi",
                "block": "Minapur",
                "district": "Muzaffarpur",
                "state": "Bihar",
                "pin_code": "843129",
                "is_default": True,
            },
        )
        assert addr_res.status_code in (200, 201), addr_res.text
        saved_addr_id = addr_res.json()["id"]

        # Create a temporary active order -> deactivation must be blocked (HTTP 400)
        order_id = f"ord_deact_{secrets.token_hex(4)}"
        async with AsyncSessionLocal() as db:
            store = (await db.execute(select(Store).limit(1))).scalars().first()
            store_id = store.id if store else "store_deact_tmp"
            if not store:
                db.add(
                    Store(
                        id=store_id,
                        owner_id=user_id,
                        name_en="Test Kirana",
                        name_hi="टेस्ट किराना",
                        category="Kirana",
                        latitude=26.2230,
                        longitude=85.3520,
                        address="Chaturshi",
                        is_online=True,
                        is_approved=True,
                    )
                )
            db.add(
                Order(
                    id=order_id,
                    customer_id=user_id,
                    store_id=store_id,
                    delivery_address_id=saved_addr_id,
                    delivery_otp="1234",
                    status="PLACED",
                    payment_method="COD",
                    payment_status="PENDING",
                    subtotal=100.0,
                    delivery_fee=15.0,
                    platform_fee=3.0,
                    total_amount=128.0,
                    cancel_until=datetime.now(timezone.utc) + timedelta(seconds=180),
                )
            )
            await db.commit()

        blocked_res = await client.post(
            "/api/v1/privacy/deactivate",
            headers=headers,
            json={"reason": "Taking a break", "confirm": True},
        )
        assert blocked_res.status_code == 400
        assert "active" in blocked_res.json()["detail"].lower()

        # Mark order delivered -> deactivation now succeeds
        async with AsyncSessionLocal() as db:
            await db.execute(update(Order).where(Order.id == order_id).values(status="DELIVERED"))
            await db.commit()

        deact_res = await client.post(
            "/api/v1/privacy/deactivate",
            headers=headers,
            json={"reason": "Short vacation", "confirm": True},
        )
        assert deact_res.status_code == 200, deact_res.text
        assert deact_res.json()["status"] == "DEACTIVATED"

        # Old JWT session is immediately revoked
        me_after = await client.get("/api/v1/auth/me", headers=headers)
        assert me_after.status_code == 401

        # Re-login via SMS OTP automatically reactivates user and preserves addresses
        new_headers, restored_id = await _login_customer(client, phone)
        assert restored_id == user_id
        me_restored = await client.get("/api/v1/auth/me", headers=new_headers)
        assert me_restored.status_code == 200
        assert me_restored.json()["is_active"] is True

        addrs_after = await client.get("/api/v1/addresses", headers=new_headers)
        assert addrs_after.status_code == 200
        assert any(a["village"] == "Chaturshi" for a in addrs_after.json())


@pytest.mark.asyncio
async def test_payments_catalog_and_upi_validation_without_cards(monkeypatch):
    import app.api.v1.payments as payments_mod

    class _VpaResp:
        def __init__(self, status_code, payload):
            self.status_code = status_code
            self._payload = payload

        def json(self):
            return self._payload

    class _VpaHttpClient:
        def __init__(self, *args, **kwargs):
            pass

        async def __aenter__(self):
            return self

        async def __aexit__(self, *args):
            return False

        async def post(self, url, **kwargs):
            if url.endswith("/payments/validate/account"):
                vpa = (kwargs.get("json") or {}).get("value", "")
                if "verified@" in vpa:
                    return _VpaResp(200, {"success": True, "customer_name": "Ramesh Kumar", "vpa": vpa})
                return _VpaResp(400, {"error": {"description": "Invalid VPA address"}})
            return _VpaResp(404, {})

    monkeypatch.setattr(payments_mod.httpx, "AsyncClient", _VpaHttpClient)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        phone = f"92{int(time.time() * 100) % 100000000:08d}"
        headers, _ = await _login_customer(client, phone)

        prefs_res = await client.get("/api/v1/payments/customer-preferences", headers=headers)
        assert prefs_res.status_code == 200
        supported = set(prefs_res.json()["supported_methods"])
        assert "COD" in supported
        assert "UPI_GPAY" in supported
        assert "CARD" not in supported
        assert "NETBANKING" not in supported

        # Verified VPA marks verified=True cleanly
        v_ok = await client.post(
            "/api/v1/payments/customer-upi/validate",
            headers=headers,
            json={"vpa": "verified@okaxis", "label": "Main", "is_default": True},
        )
        assert v_ok.status_code == 200, v_ok.text
        v_body = v_ok.json()
        assert v_body["verified"] is True
        assert v_body["registered_name"] == "Ramesh Kumar"

        # Unverified / failed VPA returns verified=False honestly
        v_bad = await client.post(
            "/api/v1/payments/customer-upi/validate",
            headers=headers,
            json={"vpa": "unknown@okhdfcbank"},
        )
        assert v_bad.status_code == 200
        assert v_bad.json()["verified"] is False


@pytest.mark.asyncio
async def test_dynamic_indian_location_resolution_varies_by_coordinates(monkeypatch):
    """Confirms reverse_geocode returns true city/village per coordinates (Delhi/Patna/Chaturshi) with zero fixed Minapur lock."""
    import app.services.geo_service as geo_mod

    class _GeoResp:
        def __init__(self, payload):
            self._payload = payload
            self.status_code = 200

        def json(self):
            return self._payload

    class _GeoClient:
        def __init__(self, *args, **kwargs):
            pass

        async def __aenter__(self):
            return self

        async def __aexit__(self, *args):
            return False

        async def get(self, url, params=None, **kwargs):
            if "nominatim.openstreetmap.org/reverse" in url:
                lat = float((params or {}).get("lat", 0))
                if lat > 28.0:
                    return _GeoResp({
                        "lat": "28.6139",
                        "lon": "77.2090",
                        "display_name": "Connaught Place, New Delhi, Delhi, 110001",
                        "address": {
                            "suburb": "Connaught Place",
                            "city": "New Delhi",
                            "state": "Delhi",
                            "postcode": "110001",
                        },
                    })
                if 25.5 < lat < 25.8:
                    return _GeoResp({
                        "lat": "25.5941",
                        "lon": "85.1376",
                        "display_name": "Boring Road, Patna, Bihar, 800001",
                        "address": {
                            "neighbourhood": "Boring Road",
                            "city": "Patna",
                            "state_district": "Patna",
                            "state": "Bihar",
                            "postcode": "800001",
                        },
                    })
                return _GeoResp({
                    "lat": "26.2230",
                    "lon": "85.3520",
                    "name": "SubCentre, Chatursi",
                    "display_name": "SubCentre, Chatursi, NH527C, Minapur, Muzaffarpur, Bihar, 843129",
                    "address": {
                        "healthcare": "SubCentre, Chatursi",
                        "road": "NH527C",
                        "county": "Minapur",
                        "state_district": "Muzaffarpur",
                        "state": "Bihar",
                        "postcode": "843129",
                    },
                })
            return _GeoResp({})

    monkeypatch.setattr(geo_mod.httpx, "AsyncClient", _GeoClient)
    monkeypatch.setattr(geo_mod.settings, "GOOGLE_MAPS_API_KEY", "")

    delhi = await reverse_geocode_location(28.6139, 77.2090)
    assert delhi["village"] == "Connaught Place"
    assert delhi["pin_code"] == "110001"
    assert "minapur" not in delhi["village"].lower()

    patna = await reverse_geocode_location(25.5941, 85.1376)
    assert patna["village"] == "Boring Road"
    assert patna["district"] == "Patna"
    assert patna["pin_code"] == "800001"

    chaturshi = await reverse_geocode_location(26.2230, 85.3520)
    assert chaturshi["village"] == "Chaturshi"
    assert chaturshi["pin_code"] == "843129"
    assert chaturshi["block"] == "Minapur"
