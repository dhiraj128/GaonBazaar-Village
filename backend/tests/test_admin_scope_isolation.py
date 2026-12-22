from datetime import datetime, timezone
import pytest
from httpx import ASGITransport, AsyncClient

from app.db.session import AsyncSessionLocal
from app.main import app
from app.models.base import (
    AuditLog,
    Order,
    PartnerLedgerAdjustment,
    PartnerPayout,
    Runner,
    Store,
    SupportTicket,
    User,
)
from tests.conftest import issue_and_verify_test_token


@pytest.mark.asyncio
async def test_admin_secondary_endpoints_isolate_production_pilot_and_reviewer():
    now = datetime.now(timezone.utc)
    async with AsyncSessionLocal() as db:
        db.add_all([
            User(id="u_prod_sc_v", phone="9100001001", name="Prod Vendor", role="vendor", is_active=True, is_pilot=False),
            User(id="u_prod_sc_r", phone="9100001002", name="Prod Runner", role="runner", is_active=True, is_pilot=False),
            User(id="u_prod_sc_c", phone="9100001003", name="Prod Customer", role="customer", is_active=True, is_pilot=False),
            User(id="PILOT_USR_SC_V", phone="9100001011", name="Pilot Vendor", role="vendor", is_active=True, is_pilot=True),
            User(id="PILOT_USR_SC_R", phone="9100001012", name="Pilot Runner", role="runner", is_active=True, is_pilot=True),
            User(id="rev_play_sc_v", phone="rev_sc_v_ph", name="Reviewer Vendor", role="vendor", is_active=True, is_pilot=False),
            User(id="rev_play_runner_user", phone="rev_sc_r_ph", name="Reviewer Runner", role="runner", is_active=True, is_pilot=False),
            User(id="rev_play_customer_user", phone="rev_sc_c_ph", name="Reviewer Customer", role="customer", is_active=True, is_pilot=False),
        ])
        db.add_all([
            Store(
                id="st_prod_sc_1", owner_id="u_prod_sc_v", owner_name="Prod Vendor", shop_name="Prod Kirana",
                category="Grocery", village="Chaturshi", district="Muzaffarpur", pin_code="843128",
                latitude=26.32, longitude=85.26, is_approved=True, is_online=True, is_pilot=False,
            ),
            Store(
                id="PILOT_STR_SC_1", owner_id="PILOT_USR_SC_V", owner_name="Pilot Vendor", shop_name="Pilot Kirana",
                category="Grocery", village="PilotHub", district="Muzaffarpur", pin_code="843128",
                latitude=26.33, longitude=85.27, is_approved=True, is_online=True, is_pilot=True,
            ),
            Store(
                id="rev_play_demo_store_01", owner_id="rev_play_sc_v", owner_name="Rev Vendor", shop_name="Rev Kirana",
                category="Grocery", village="SandboxHub", district="Muzaffarpur", pin_code="843128",
                latitude=26.34, longitude=85.28, is_approved=True, is_online=True, is_pilot=False,
            ),
        ])
        db.add_all([
            Runner(
                id="rn_prod_sc_1", user_id="u_prod_sc_r", full_name="Real Runner", vehicle_type="Motorcycle",
                vehicle_number="BR06REAL1", is_approved=True, is_online=True, is_pilot=False,
                current_latitude=26.32, current_longitude=85.26,
            ),
            Runner(
                id="PILOT_RUN_SC_1", user_id="PILOT_USR_SC_R", full_name="Pilot Runner", vehicle_type="Motorcycle",
                vehicle_number="BR06PLT1", is_approved=True, is_online=True, is_pilot=True,
                current_latitude=26.33, current_longitude=85.27,
            ),
            Runner(
                id="rev_play_demo_runner_01", user_id="rev_play_runner_user", full_name="Demo Runner", vehicle_type="Motorcycle",
                vehicle_number="BR06REV1", is_approved=True, is_online=True, is_pilot=False,
                current_latitude=26.34, current_longitude=85.28,
            ),
        ])
        db.add_all([
            Order(
                id="ord_prod_sc_1", customer_id="u_prod_sc_c", store_id="st_prod_sc_1", runner_id="rn_prod_sc_1",
                status="RUNNER_ASSIGNED", payment_method="COD", payment_status="PENDING", delivery_otp="1111", cancel_until=now,
                total_amount=100.0, subtotal=85.0, delivery_fee=15.0, is_pilot=False,
            ),
            Order(
                id="PILOT_ORD_SC_1", customer_id="PILOT_USR_SC_R", store_id="PILOT_STR_SC_1", runner_id="PILOT_RUN_SC_1",
                status="RUNNER_ASSIGNED", payment_method="COD", payment_status="PENDING", delivery_otp="2222", cancel_until=now,
                total_amount=200.0, subtotal=185.0, delivery_fee=15.0, is_pilot=True,
            ),
            Order(
                id="rev_ord_sc_1", customer_id="rev_play_customer_user", store_id="rev_play_demo_store_01",
                runner_id="rev_play_demo_runner_01", status="RUNNER_ASSIGNED", payment_method="COD",
                payment_status="PENDING", delivery_otp="3333", cancel_until=now, total_amount=300.0, subtotal=285.0, delivery_fee=15.0, is_pilot=False,
            ),
        ])
        db.add_all([
            SupportTicket(
                id="tk_prod_sc_1", user_id="u_prod_sc_c", order_id="ord_prod_sc_1",
                category="GENERAL_HELP", subject="Prod Help", message="Real issue", status="OPEN", created_at=now,
            ),
            SupportTicket(
                id="tk_pilot_sc_1", user_id="PILOT_USR_SC_R", order_id="PILOT_ORD_SC_1",
                category="GENERAL_HELP", subject="Pilot Help", message="Pilot issue", status="OPEN", created_at=now,
            ),
            SupportTicket(
                id="tk_rev_sc_1", user_id="rev_play_runner_user", order_id="rev_ord_sc_1",
                category="EMERGENCY_SOS", subject="Demo SOS", message="Sandbox issue", status="OPEN", created_at=now,
            ),
        ])
        db.add_all([
            AuditLog(
                id="al_prod_sc_1", actor_id="usr_admin_01", actor_role="admin", action="VENDOR_KYC_APPROVED",
                target_type="STORE", target_id="st_prod_sc_1", details="Approved real store", created_at=now,
            ),
            AuditLog(
                id="al_pilot_sc_1", actor_id="PILOT_USR_SC_V", actor_role="vendor", action="PILOT_TEST_EVENT",
                target_type="STORE", target_id="PILOT_STR_SC_1", details="Pilot event", created_at=now,
            ),
            AuditLog(
                id="al_rev_sc_1", actor_id="rev_play_customer_user", actor_role="customer", action="PRIVACY_DATA_EXPORT_REQUESTED",
                target_type="user", target_id="rev_play_customer_user", details="Sandbox export", created_at=now,
            ),
        ])
        db.add_all([
            PartnerPayout(
                id="pp_prod_sc_1", partner_type="vendor", partner_id="st_prod_sc_1", recipient_name="Prod Kirana",
                amount=50.0, payment_method="UPI", transaction_reference="TXN_PROD_SC", payment_date=now,
            ),
            PartnerPayout(
                id="pp_pilot_sc_1", partner_type="vendor", partner_id="PILOT_STR_SC_1", recipient_name="Pilot Kirana",
                amount=60.0, payment_method="UPI", transaction_reference="TXN_PILOT_SC", payment_date=now,
            ),
            PartnerPayout(
                id="pp_rev_sc_1", partner_type="vendor", partner_id="rev_play_demo_store_01", recipient_name="Rev Kirana",
                amount=70.0, payment_method="UPI", transaction_reference="TXN_REV_SC", payment_date=now,
            ),
        ])
        db.add_all([
            PartnerLedgerAdjustment(
                id="adj_prod_sc_1", partner_type="vendor", partner_id="st_prod_sc_1", user_id="u_prod_sc_v",
                order_id="ord_prod_sc_1", adjustment_type="MANUAL_CREDIT", amount=10.0, reason="Prod adj",
                actor_id="usr_admin_01", actor_role="admin", created_at=now,
            ),
            PartnerLedgerAdjustment(
                id="adj_pilot_sc_1", partner_type="vendor", partner_id="PILOT_STR_SC_1", user_id="PILOT_USR_SC_V",
                order_id="PILOT_ORD_SC_1", adjustment_type="MANUAL_CREDIT", amount=20.0, reason="Pilot adj",
                actor_id="usr_admin_01", actor_role="admin", created_at=now,
            ),
            PartnerLedgerAdjustment(
                id="adj_rev_sc_1", partner_type="vendor", partner_id="rev_play_demo_store_01", user_id="rev_play_sc_v",
                order_id="rev_ord_sc_1", adjustment_type="MANUAL_CREDIT", amount=30.0, reason="Rev adj",
                actor_id="usr_admin_01", actor_role="admin", created_at=now,
            ),
        ])
        await db.commit()

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        adm = await issue_and_verify_test_token(client, "9800000099", "admin")

        # 1. Default promos contain zero hardcoded fake entries
        promos = (await client.get("/api/v1/admin/pricing/promos", headers=adm)).json()
        assert promos == []

        # 2. Map riders scope isolation
        prod_riders = {r["runner_id"] for r in (await client.get("/api/v1/admin/map/riders", headers=adm)).json()}
        assert "rn_prod_sc_1" in prod_riders
        assert "PILOT_RUN_SC_1" not in prod_riders
        assert "rev_play_demo_runner_01" not in prod_riders

        pilot_riders = {r["runner_id"] for r in (await client.get("/api/v1/admin/map/riders?scope=pilot", headers=adm)).json()}
        assert pilot_riders == {"PILOT_RUN_SC_1"}

        sandbox_riders = {r["runner_id"] for r in (await client.get("/api/v1/admin/map/riders?scope=sandbox", headers=adm)).json()}
        assert sandbox_riders == {"rev_play_demo_runner_01"}

        # 3. Map heatmaps scope isolation
        prod_zones = {z["zone_id"] for z in (await client.get("/api/v1/admin/map/heatmaps", headers=adm)).json()}
        assert "zone_chaturshi" in prod_zones
        assert "zone_pilothub" not in prod_zones
        assert "zone_sandboxhub" not in prod_zones

        # 4. Tickets scope isolation
        prod_tickets = {t["id"] for t in (await client.get("/api/v1/admin/tickets", headers=adm)).json()}
        assert "tk_prod_sc_1" in prod_tickets
        assert "tk_pilot_sc_1" not in prod_tickets
        assert "tk_rev_sc_1" not in prod_tickets

        sandbox_tickets = {t["id"] for t in (await client.get("/api/v1/admin/tickets?scope=sandbox", headers=adm)).json()}
        assert sandbox_tickets == {"tk_rev_sc_1"}

        # 5. Audit logs scope isolation
        prod_logs = {l["id"] for l in (await client.get("/api/v1/admin/audit-logs", headers=adm)).json()}
        assert "al_prod_sc_1" in prod_logs
        assert "al_pilot_sc_1" not in prod_logs
        assert "al_rev_sc_1" not in prod_logs

        # 6. Payout history scope isolation
        prod_payouts = {p["id"] for p in (await client.get("/api/v1/admin/settlements/payout-history", headers=adm)).json()}
        assert "pp_prod_sc_1" in prod_payouts
        assert "pp_pilot_sc_1" not in prod_payouts
        assert "pp_rev_sc_1" not in prod_payouts

        # 7. Partner adjustments scope isolation
        prod_adj = {a["id"] for a in (await client.get("/api/v1/admin/partners/adjustments", headers=adm)).json()}
        assert "adj_prod_sc_1" in prod_adj
        assert "adj_pilot_sc_1" not in prod_adj
        assert "adj_rev_sc_1" not in prod_adj
