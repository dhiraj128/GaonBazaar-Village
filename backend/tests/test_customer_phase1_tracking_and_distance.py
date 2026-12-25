import hashlib
import hmac
import json
from datetime import datetime, timedelta, timezone

import pytest
from httpx import ASGITransport, AsyncClient
from sqlalchemy.future import select

from app.core.config import settings
from app.db.session import AsyncSessionLocal
from app.main import app
from app.models.base import Order, Runner, Store
from tests.conftest import issue_and_verify_test_token


@pytest.mark.asyncio
async def test_cart_sync_removes_fake_distance_and_preserves_zero_km():
    """
    Task 2: /api/v1/cart/sync must never fall back to fake 2.5 km when coordinates are missing,
    and must preserve legitimate 0.0 km when store and delivery coordinates coincide.
    """
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        store_res = await client.get("/api/v1/stores/str_01")
        assert store_res.status_code == 200
        store = store_res.json()
        prods = (await client.get("/api/v1/stores/str_01/products")).json()
        prod_id = prods[0]["id"]

        # Missing delivery coordinates -> no fake 2.5 km or delivery fee
        no_coords = await client.post("/api/v1/cart/sync", json={
            "store_id": "str_01",
            "items": [{"product_id": prod_id, "quantity": 1}],
        })
        assert no_coords.status_code == 200
        nc_data = no_coords.json()
        assert nc_data["distance_km"] is None
        assert nc_data["delivery_fee"] is None
        assert nc_data["is_serviceable"] is False
        assert nc_data["estimated_arrival_minutes"] is None
        assert nc_data["warning"] is not None

        # Exact store coordinates -> genuine 0.0 km preserved and Tier 1 (0-500m, ₹5) fee applied
        same_coords = await client.post("/api/v1/cart/sync", json={
            "store_id": "str_01",
            "delivery_latitude": store["latitude"],
            "delivery_longitude": store["longitude"],
            "items": [{"product_id": prod_id, "quantity": 1}],
        })
        assert same_coords.status_code == 200
        sc_data = same_coords.json()
        assert sc_data["distance_km"] == 0.0
        assert sc_data["delivery_fee"] == 5.0
        assert sc_data["is_serviceable"] is True
        assert sc_data["distance_type"] == "approximate_straight_line"
        assert isinstance(sc_data["estimated_arrival_minutes"], int) and sc_data["estimated_arrival_minutes"] >= 10


@pytest.mark.asyncio
async def test_dynamic_live_tracking_states_stale_unavailable_and_stop_on_delivery():
    """
    Task 1 & 4: /orders/{id}/tracking computes dynamic remaining distance & ETA from live Runner GPS,
    marks STALE when > 5 mins old, UNAVAILABLE when Runner coords missing, enforces strict ownership auth,
    stops live GPS sharing when DELIVERED, and allows 120s cancel on CONFIRMED paid online orders.
    """
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        c_headers = await issue_and_verify_test_token(client, "9800000000", "customer")
        other_c_headers = await issue_and_verify_test_token(client, "9876543211", "customer", "Other Buyer")
        v_headers = await issue_and_verify_test_token(client, "9800000001", "vendor")
        r_headers = await issue_and_verify_test_token(client, "9800000003", "runner")

        store = (await client.get("/api/v1/stores/str_01")).json()
        dest_lat = round(float(store["latitude"]) + 0.015, 6)
        dest_lng = round(float(store["longitude"]) + 0.015, 6)

        addr_res = await client.post("/api/v1/addresses", headers=c_headers, json={
            "recipient_name": "Chaturshi Buyer",
            "phone": "9800000000",
            "village": "Chaturshi",
            "landmark": "Near Temple Chowk",
            "latitude": dest_lat,
            "longitude": dest_lng,
            "is_default": True,
        })
        assert addr_res.status_code in (200, 201)
        addr_id = addr_res.json()["id"]
        prod_id = (await client.get("/api/v1/stores/str_01/products")).json()[0]["id"]

        # Unactivated Cardless EMI rejected cleanly on order creation; supported methods proceed
        cardless_block = await client.post("/api/v1/orders", headers=c_headers, json={
            "store_id": "str_01",
            "delivery_address_id": addr_id,
            "payment_method": "CARDLESS_EMI",
            "items": [{"product_id": prod_id, "quantity": 1}],
        })
        assert cardless_block.status_code == 400

        # Place ONLINE order & confirm via HMAC verification -> status becomes CONFIRMED
        ord_res = await client.post("/api/v1/orders", headers=c_headers, json={
            "store_id": "str_01",
            "delivery_address_id": addr_id,
            "payment_method": "ONLINE",
            "items": [{"product_id": prod_id, "quantity": 1}],
        })
        assert ord_res.status_code == 201
        order_id = ord_res.json()["id"]

        rzp_order = (await client.post("/api/v1/payments/create-order", headers=c_headers, json={"order_id": order_id})).json()
        rzp_oid = rzp_order["razorpay_order_id"]
        rzp_pid = f"pay_track_{order_id[:8]}"
        sig = hmac.new(
            settings.RESOLVED_RAZORPAY_KEY_SECRET.encode("utf-8"),
            f"{rzp_oid}|{rzp_pid}".encode("utf-8"),
            hashlib.sha256,
        ).hexdigest()
        ver_res = await client.post("/api/v1/payments/razorpay/verify", headers=c_headers, json={
            "order_id": order_id,
            "razorpay_order_id": rzp_oid,
            "razorpay_payment_id": rzp_pid,
            "razorpay_signature": sig,
        })
        assert ver_res.status_code == 200

        # Confirmed paid online order MUST retain 120s cancel eligibility while CONFIRMED
        confirmed_detail = (await client.get(f"/api/v1/orders/{order_id}", headers=c_headers)).json()
        assert confirmed_detail["status"] == "CONFIRMED"
        assert confirmed_detail["can_cancel"] is True

        # IDOR protection on /tracking
        assert (await client.get(f"/api/v1/orders/{order_id}/tracking", headers=other_c_headers)).status_code == 403
        assert (await client.get(f"/api/v1/orders/{order_id}/tracking", headers=v_headers)).status_code == 403
        assert (await client.get(f"/api/v1/orders/{order_id}/tracking", headers=r_headers)).status_code == 403

        # Progress through Vendor -> Runner Accept -> Pickup -> Out For Delivery
        assert (await client.post(f"/api/v1/vendor/orders/{order_id}/action", headers=v_headers, json={"action": "ACCEPT"})).status_code == 200
        assert (await client.post(f"/api/v1/vendor/orders/{order_id}/action", headers=v_headers, json={"action": "PACK"})).status_code == 200

        # Ensure Runner is near store before ACCEPT
        await client.put("/api/v1/runner/location", headers=r_headers, json={
            "latitude": store["latitude"],
            "longitude": store["longitude"],
        })
        assert (await client.post(f"/api/v1/runner/jobs/{order_id}/action", headers=r_headers, json={"action": "ACCEPT"})).status_code == 200

        pre_pickup = (await client.get(f"/api/v1/orders/{order_id}/tracking", headers=c_headers)).json()
        assert pre_pickup["is_live_tracking_active"] is False
        assert pre_pickup["gps_status"] == "AWAITING_PICKUP"

        assert (await client.post(f"/api/v1/runner/jobs/{order_id}/action", headers=r_headers, json={"action": "PICKUP"})).status_code == 200
        assert (await client.post(f"/api/v1/runner/jobs/{order_id}/action", headers=r_headers, json={"action": "OUT_FOR_DELIVERY"})).status_code == 200

        # Runner far point vs closer point -> remaining distance & ETA strictly decrease dynamically
        far_lat = round(float(store["latitude"]), 6)
        far_lng = round(float(store["longitude"]), 6)
        await client.put("/api/v1/runner/location", headers=r_headers, json={"latitude": far_lat, "longitude": far_lng})
        t_far = (await client.get(f"/api/v1/orders/{order_id}/tracking", headers=c_headers)).json()
        assert t_far["is_live_tracking_active"] is True
        assert t_far["gps_status"] == "LIVE"
        assert t_far["distance_type"] == "approximate_straight_line"
        assert t_far["distance_is_approximate"] is True
        assert t_far["remaining_distance_km"] > 1.0
        assert t_far["estimated_arrival_minutes"] >= 4

        near_lat = round(dest_lat - 0.001, 6)
        near_lng = round(dest_lng - 0.001, 6)
        await client.put("/api/v1/runner/location", headers=r_headers, json={"latitude": near_lat, "longitude": near_lng})
        t_near = (await client.get(f"/api/v1/orders/{order_id}/tracking", headers=c_headers)).json()
        assert t_near["remaining_distance_km"] < t_far["remaining_distance_km"]
        assert t_near["estimated_arrival_minutes"] < t_far["estimated_arrival_minutes"]

        # Simulate stale Runner GPS (> 5 minutes old) -> gps_status == STALE
        async with AsyncSessionLocal() as db:
            ord_obj = (await db.execute(select(Order).where(Order.id == order_id))).scalars().first()
            runner_obj = (await db.execute(select(Runner).where(Runner.id == ord_obj.runner_id))).scalars().first()
            orig_ts = runner_obj.last_location_updated_at
            runner_obj.last_location_updated_at = datetime.now(timezone.utc) - timedelta(minutes=8)
            await db.commit()

        t_stale = (await client.get(f"/api/v1/orders/{order_id}/tracking", headers=c_headers)).json()
        assert t_stale["gps_status"] == "STALE"
        assert t_stale["gps_age_seconds"] >= 420
        assert t_stale["remaining_distance_km"] is not None

        # Simulate missing Runner GPS coordinates -> gps_status == UNAVAILABLE, no fake remaining_distance
        async with AsyncSessionLocal() as db:
            runner_obj = (await db.execute(select(Runner).where(Runner.id == ord_obj.runner_id))).scalars().first()
            runner_obj.current_latitude = None
            runner_obj.current_longitude = None
            runner_obj.last_location_updated_at = None
            await db.commit()

        t_unavail = (await client.get(f"/api/v1/orders/{order_id}/tracking", headers=c_headers)).json()
        assert t_unavail["gps_status"] == "UNAVAILABLE"
        assert t_unavail["remaining_distance_km"] is None
        assert t_unavail["estimated_arrival_minutes"] is None

        # Deliver order -> live runner tracking stops & completed state returned
        otp = (await client.get(f"/api/v1/orders/{order_id}/delivery-otp", headers=c_headers)).json()["delivery_otp"]
        async with AsyncSessionLocal() as db:
            runner_obj = (await db.execute(select(Runner).where(Runner.id == ord_obj.runner_id))).scalars().first()
            runner_obj.current_latitude = near_lat
            runner_obj.current_longitude = near_lng
            runner_obj.last_location_updated_at = orig_ts
            await db.commit()

        deliv_res = await client.post(
            f"/api/v1/runner/jobs/{order_id}/action",
            headers=r_headers,
            json={"action": "DELIVER", "delivery_otp": otp, "cash_collected": False},
        )
        assert deliv_res.status_code == 200

        t_done = (await client.get(f"/api/v1/orders/{order_id}/tracking", headers=c_headers)).json()
        assert t_done["is_live_tracking_active"] is False
        assert t_done["gps_status"] == "COMPLETED"
        assert t_done["runner_latitude"] is None
        assert t_done["runner_longitude"] is None
        assert t_done["remaining_distance_km"] == 0.0
        assert t_done["estimated_arrival_minutes"] == 0


@pytest.mark.asyncio
async def test_late_webhook_on_abandoned_cancelled_order_flags_manual_review():
    """
    Task 3: If customer abandons an online order (abandon=True restores stock and cancels order),
    a delayed payment.captured webhook must NOT revive the cancelled order into active delivery,
    must flag refund_status='MANUAL_REVIEW_REQUIRED', and saved-banks note omits Debit/Credit Cards.
    """
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        c_headers = await issue_and_verify_test_token(client, "9800000000", "customer")

        banks_res = await client.get("/api/v1/payments/saved-banks", headers=c_headers)
        assert banks_res.status_code == 200
        assert "Debit/Credit" not in banks_res.json().get("note", "")

        addr_id = (await client.get("/api/v1/addresses", headers=c_headers)).json()[0]["id"]
        prod_id = (await client.get("/api/v1/stores/str_01/products")).json()[0]["id"]

        ord_res = await client.post("/api/v1/orders", headers=c_headers, json={
            "store_id": "str_01",
            "delivery_address_id": addr_id,
            "payment_method": "ONLINE",
            "items": [{"product_id": prod_id, "quantity": 1}],
        })
        assert ord_res.status_code == 201
        order = ord_res.json()
        order_id = order["id"]

        rzp_order = (await client.post("/api/v1/payments/create-order", headers=c_headers, json={"order_id": order_id})).json()
        rzp_oid = rzp_order["razorpay_order_id"]
        amount_paise = rzp_order["amount"]

        # Customer exits / abandons before webhook arrives
        ab_res = await client.post("/api/v1/payments/razorpay/mark-failed", headers=c_headers, json={
            "order_id": order_id,
            "reason": "Exited checkout before capture",
            "abandon": True,
        })
        assert ab_res.status_code == 200
        assert ab_res.json()["status"] == "CANCELLED"

        # Delayed capture webhook arrives for cancelled order
        late_payload = {
            "event": "payment.captured",
            "payload": {
                "payment": {
                    "entity": {
                        "id": f"pay_late_{order_id[:8]}",
                        "order_id": rzp_oid,
                        "amount": amount_paise,
                        "currency": "INR",
                        "notes": {"order_id": order_id},
                    }
                }
            },
        }
        body_bytes = json.dumps(late_payload).encode("utf-8")
        sig = hmac.new(
            settings.RESOLVED_RAZORPAY_WEBHOOK_SECRET.encode("utf-8"),
            body_bytes,
            hashlib.sha256,
        ).hexdigest()
        hook_res = await client.post(
            "/api/v1/payments/razorpay/webhook",
            content=body_bytes,
            headers={"X-Razorpay-Signature": sig, "Content-Type": "application/json"},
        )
        assert hook_res.status_code == 200
        assert hook_res.json()["status"] == "late_capture_flagged_for_refund"

        async with AsyncSessionLocal() as db:
            refreshed = (await db.execute(select(Order).where(Order.id == order_id))).scalars().first()
            assert refreshed.status == "CANCELLED"
            assert refreshed.refund_status == "MANUAL_REVIEW_REQUIRED"
            assert refreshed.transaction_id == f"pay_late_{order_id[:8]}"
