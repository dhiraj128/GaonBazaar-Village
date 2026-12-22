import base64
import os
import time
import pytest
from httpx import AsyncClient, ASGITransport

from app.main import app
from app.core.config import settings
from app.api.v1.auth import OTP_STORAGE
from app.api.v1.support import EVIDENCE_DIR
from tests.conftest import issue_and_verify_test_token, verify_test_partner_aadhaar


_TINY_PNG_B64 = base64.b64encode(
    b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x02\x00\x00\x00\x90wS\xde\x00\x00\x00\x0cIDATx\x9cc```\x00\x00\x00\x04\x00\x01\xf6\x178U\x00\x00\x00\x00IEND\xaeB`\x82"
).decode("ascii")


async def _create_approved_vendor(client: AsyncClient, phone: str, shop_name: str, owner_name: str) -> tuple[dict, str, str]:
    headers = await issue_and_verify_test_token(client, phone, "vendor")
    await verify_test_partner_aadhaar(client, headers, name=owner_name)
    res = await client.post(
        "/api/v1/stores/onboard",
        headers=headers,
        json={
            "shop_name": shop_name,
            "owner_name": owner_name,
            "category": "Grocery",
            "latitude": 26.2230,
            "longitude": 85.3520,
            "village": "Chaturshi",
            "landmark": "Main Chowk",
            "block": "Minapur",
            "district": "Muzaffarpur",
            "upi_id": f"{phone}@okaxis",
        },
    )
    assert res.status_code == 200, res.text
    store = res.json()
    store_id = store["id"]
    adm_headers = {"X-Admin-Key": settings.ADMIN_API_KEY}
    app_res = await client.post(f"/api/v1/admin/vendors/{store_id}/approve", headers=adm_headers)
    assert app_res.status_code == 200, app_res.text

    # Confirm user_id for ownership assertions
    me_res = await client.get("/api/v1/auth/me", headers=headers)
    assert me_res.status_code == 200
    return headers, store_id, me_res.json()["id"]


@pytest.mark.asyncio
async def test_store_status_reopen_clears_temporary_closed():
    ts = int(time.time() * 100) % 10000000
    phone = f"981{ts:07d}"
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        v_headers, _, _ = await _create_approved_vendor(client, phone, "Dukaan Status Store", "Manoj Thakur")

        close_res = await client.patch(
            "/api/v1/stores/me/profile",
            headers=v_headers,
            json={"temporary_closed": True, "temporary_closed_reason": "Lunch break"},
        )
        assert close_res.status_code == 200, close_res.text
        assert close_res.json()["temporary_closed"] is True
        assert close_res.json()["is_online"] is False

        reopen_res = await client.patch(
            "/api/v1/stores/status",
            headers=v_headers,
            json={"is_online": True},
        )
        assert reopen_res.status_code == 200, reopen_res.text
        assert reopen_res.json()["is_online"] is True

        me_res = await client.get("/api/v1/stores/me", headers=v_headers)
        assert me_res.status_code == 200
        assert me_res.json()["is_online"] is True
        assert me_res.json()["temporary_closed"] is False


@pytest.mark.asyncio
async def test_vendor_payout_update_bank_and_upi_requires_real_otp():
    ts = int(time.time() * 100) % 10000000
    phone = f"982{ts:07d}"
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        v_headers, _, _ = await _create_approved_vendor(client, phone, "Payout Dukaan", "Kiran Verma")

        # 1. Bad OTP rejected for UPI
        bad_upi = await client.post(
            "/api/v1/stores/update-bank",
            headers=v_headers,
            json={
                "payout_method": "upi",
                "account_holder_name": "Kiran Verma",
                "upi_id": f"kiran.{ts}@okhdfcbank",
                "otp": "000000",
            },
        )
        assert bad_upi.status_code == 400

        # 2. Send real OTP challenge and update UPI
        send_otp_1 = await client.post("/api/v1/auth/otp/send", json={"phone": phone, "role": "vendor"})
        assert send_otp_1.status_code == 200
        otp_1 = OTP_STORAGE[phone]["otp"]
        ok_upi = await client.post(
            "/api/v1/stores/update-bank",
            headers=v_headers,
            json={
                "payout_method": "upi",
                "account_holder_name": "Kiran Verma",
                "upi_id": f"kiran.{ts}@okhdfcbank",
                "otp": otp_1,
            },
        )
        assert ok_upi.status_code == 200, ok_upi.text
        assert ok_upi.json()["success"] is True
        assert ok_upi.json()["payout_method"] == "upi"
        assert ok_upi.json()["cooldown_hours"] == 48
        me_upi = await client.get("/api/v1/stores/me", headers=v_headers)
        assert me_upi.status_code == 200
        assert me_upi.json()["upi_id"] == f"kiran.{ts}@okhdfcbank"
        assert me_upi.json()["payout_method"] == "upi"
        assert me_upi.json()["payout_verification_status"] == "PENDING_VERIFICATION"

        # 3. Same consumed OTP cannot be reused for Bank update
        replay_bank = await client.post(
            "/api/v1/stores/update-bank",
            headers=v_headers,
            json={
                "payout_method": "bank",
                "account_holder_name": "Kiran Verma",
                "account_number": "123456789012",
                "ifsc_code": "SBIN0001234",
                "otp": otp_1,
            },
        )
        assert replay_bank.status_code == 400

        # 4. Fresh OTP updates Bank and masks account number in /stores/me
        send_otp_2 = await client.post("/api/v1/auth/otp/send", json={"phone": phone, "role": "vendor"})
        assert send_otp_2.status_code == 200
        otp_2 = OTP_STORAGE[phone]["otp"]
        ok_bank = await client.post(
            "/api/v1/stores/update-bank",
            headers=v_headers,
            json={
                "payout_method": "bank",
                "account_holder_name": "Kiran Verma",
                "account_number": "123456789012",
                "ifsc_code": "SBIN0001234",
                "otp": otp_2,
            },
        )
        assert ok_bank.status_code == 200, ok_bank.text
        assert ok_bank.json()["payout_method"] == "bank"
        me_bank = await client.get("/api/v1/stores/me", headers=v_headers)
        assert me_bank.status_code == 200
        assert me_bank.json()["payout_method"] == "bank"
        assert "9012" in (me_bank.json().get("payout_account_summary") or "")
        assert "123456789012" not in (me_bank.json().get("payout_account_summary") or "")


@pytest.mark.asyncio
async def test_vendor_support_evidence_ownership_and_multi_vendor_isolation():
    ts = int(time.time() * 100) % 10000000
    phone_a = f"983{ts:07d}"
    phone_b = f"984{ts:07d}"
    uploaded_file = None
    try:
        async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
            headers_a, _, _ = await _create_approved_vendor(client, phone_a, "Vendor Alpha", "Amit Jha")
            headers_b, _, _ = await _create_approved_vendor(client, phone_b, "Vendor Beta", "Suresh Yadav")

            # Vendor A creates a product
            p_res = await client.post(
                "/api/v1/vendor/products",
                headers=headers_a,
                json={
                    "custom_name_en": "Mustard Oil",
                    "custom_name_hi": "सरसों तेल",
                    "category": "Grocery",
                    "unit": "1 L",
                    "price": 155.0,
                    "mrp": 170.0,
                    "stock_quantity": 25,
                    "in_stock": True,
                },
            )
            assert p_res.status_code == 200, p_res.text
            prod_id = p_res.json()["id"]

            # Vendor B cannot mutate or delete Vendor A's product (IDOR isolation)
            idor_stock = await client.patch(
                f"/api/v1/stores/products/{prod_id}/stock",
                headers=headers_b,
                json={"stock_quantity": 0, "in_stock": False},
            )
            assert idor_stock.status_code in (403, 404)

            idor_del = await client.delete(f"/api/v1/stores/products/{prod_id}", headers=headers_b)
            assert idor_del.status_code in (403, 404)

            # Vendor A uploads support evidence & creates ticket
            ev_res = await client.post(
                "/api/v1/support/upload-evidence",
                headers=headers_a,
                json={"data_url": f"data:image/png;base64,{_TINY_PNG_B64}"},
            )
            assert ev_res.status_code == 200, ev_res.text
            file_name = ev_res.json()["file_name"]
            uploaded_file = os.path.join(EVIDENCE_DIR, file_name)
            attachment_url = ev_res.json()["attachment_url"]

            tk_res = await client.post(
                "/api/v1/support/tickets",
                headers=headers_a,
                json={
                    "category": "PAYOUT",
                    "subject": "Settlement clarification",
                    "message": "Please check ledger adjustment.",
                    "attachment_url": attachment_url,
                },
            )
            assert tk_res.status_code == 201, tk_res.text

            # Remove .owner sidecar to directly exercise SupportTicket.user_id DB check in get_support_evidence
            owner_sidecar = f"{uploaded_file}.owner"
            if os.path.exists(owner_sidecar):
                os.remove(owner_sidecar)

            own_ev = await client.get(attachment_url, headers=headers_a)
            assert own_ev.status_code == 200, own_ev.text

            other_ev = await client.get(attachment_url, headers=headers_b)
            assert other_ev.status_code == 403
    finally:
        if uploaded_file:
            for path in (uploaded_file, f"{uploaded_file}.owner"):
                if os.path.exists(path):
                    try:
                        os.remove(path)
                    except OSError:
                        pass
