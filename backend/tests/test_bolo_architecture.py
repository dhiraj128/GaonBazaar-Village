from datetime import timedelta
import json
import pytest
from httpx import ASGITransport, AsyncClient
from fastapi.testclient import TestClient

from app.main import app
from app.core.config import settings
from app.db.session import AsyncSessionLocal
from app.models.base import AIConversationUsage, GlobalCatalogItem, Store, StoreProduct, User
from app.services.bolo_knowledge import retrieve_gaonbazaar_knowledge
from app.services.bolo_provider_manager import _PROVIDER_COOLDOWN_UNTIL
from app.services.bolo_tools import BoloToolContext, execute_bolo_tool
from app.services.bolo_usage_service import (
    acquire_voice_session,
    commit_voice_seconds,
    current_ist_date,
    get_voice_usage_status,
    release_voice_session,
)
from tests.test_ai import issue_and_verify_test_token


def test_gaonbazaar_knowledge_retrieval_accurate():
    facts = retrieve_gaonbazaar_knowledge("How does cancellation and platform fee work?")
    joined = " ".join(f["fact_en"] for f in facts)
    assert "120-second" in joined
    assert "Rs 3" in joined

    partner_facts = retrieve_gaonbazaar_knowledge("How can a shopkeeper or delivery partner join Gaon Dukaan?")
    p_joined = " ".join(f["fact_en"] for f in partner_facts)
    assert "Gaon Dukaan" in p_joined
    assert "Gaon Mitra" in p_joined
    assert "Super Admin" in p_joined


@pytest.mark.asyncio
async def test_ist_daily_allowance_warning_reset_and_concurrency():
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        headers = await issue_and_verify_test_token(client, "9912340001", "customer")
        me = await client.get("/api/v1/auth/me", headers=headers)
        uid = me.json()["id"]

    async with AsyncSessionLocal() as db:
        # Simulate fresh IST day with prior day exhausted
        from sqlalchemy.future import select
        row = (await db.execute(select(AIConversationUsage).where(AIConversationUsage.user_id == uid))).scalars().first()
        if row:
            row.usage_date = current_ist_date() - timedelta(days=1)
            row.active_voice_seconds = 1800
            row.active_session_id = None
            await db.commit()

        # Midnight IST rolled over -> resets to full 1800s (30 min)
        st = await get_voice_usage_status(uid, db)
        assert st["used_seconds"] == 0
        assert st["remaining_seconds"] == 1800
        assert st["limit_reached"] is False

        # Acquire session s1 -> commit 0s costs nothing (failed connect guarantee)
        s1 = await acquire_voice_session(uid, db, requested_session_id="sess_1")
        assert s1["ok"] is True
        st_after_zero = await commit_voice_seconds(uid, "sess_1", 0, db)
        assert st_after_zero["used_seconds"] == 0

        # Concurrent session from second client on same user must be blocked while s1 is active
        s2 = await acquire_voice_session(uid, db, requested_session_id="sess_2")
        assert s2["ok"] is False
        assert s2["reason"] == "concurrent_session"

        # Advance usage into <=5 min window (1510s used -> 290s remaining)
        row = (await db.execute(select(AIConversationUsage).where(AIConversationUsage.user_id == uid))).scalars().first()
        row.active_voice_seconds = 1495
        await db.commit()
        warn_res = await commit_voice_seconds(uid, "sess_1", 15, db)
        assert warn_res["warning_5min"] is True
        assert warn_res["emit_5min_warning"] is True
        assert warn_res["remaining_seconds"] == 290

        # Exhaust remaining allowance
        row.active_voice_seconds = 1795
        await db.commit()
        end_res = await commit_voice_seconds(uid, "sess_1", 10, db)
        assert end_res["limit_reached"] is True
        assert end_res["remaining_seconds"] == 0
        await release_voice_session(uid, "sess_1", db)

        # Cannot acquire new voice session once daily limit is exhausted
        s3 = await acquire_voice_session(uid, db, requested_session_id="sess_3")
        assert s3["ok"] is False
        assert s3["reason"] == "limit_reached"


@pytest.mark.asyncio
async def test_bolo_tools_fashion_specs_cart_and_forbidden_order_guard():
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        headers = await issue_and_verify_test_token(client, "9912340002", "customer")
        me = await client.get("/api/v1/auth/me", headers=headers)
        uid = me.json()["id"]

    async with AsyncSessionLocal() as db:
        # Ensure vendor owner & store + cotton kurta + footwear in stock
        from sqlalchemy.future import select
        vendor = (await db.execute(select(User).where(User.id == "vnd_bolo_test"))).scalars().first()
        if not vendor:
            db.add(User(id="vnd_bolo_test", phone="9912340999", role="vendor", is_active=True))
        store = (await db.execute(select(Store).where(Store.id == "str_bolo_test"))).scalars().first()
        if not store:
            store = Store(
                id="str_bolo_test",
                owner_id="vnd_bolo_test",
                shop_name="Village Textile Hub",
                owner_name="Ramesh",
                category="Fashion",
                latitude=26.27,
                longitude=85.39,
                village="Minapur",
                delivery_radius_km=8.0,
                is_online=True,
                is_approved=True,
            )
            db.add(store)
        prod = (await db.execute(select(StoreProduct).where(StoreProduct.id == "prd_kurta_bolo"))).scalars().first()
        if not prod:
            prod = StoreProduct(
                id="prd_kurta_bolo",
                store_id="str_bolo_test",
                custom_name_en="Cotton Wedding Kurta",
                custom_name_hi="कॉटन वेडिंग कुर्ता",
                category="Fashion",
                subcategory="Kurtas",
                brand="DesiLoom",
                unit="1 pc",
                price=1499.0,
                mrp=1799.0,
                image_url="https://example.com/kurta.jpg",
                in_stock=True,
                stock_quantity=12,
                specifications_json=json.dumps({"Fabric": "100% Pure Cotton", "Fit": "Regular Fit"}),
                variants_json=json.dumps([{"id": "v_l_cream", "size": "L", "colour": "Cream", "price": 1499.0}]),
            )
            db.add(prod)
        await db.commit()

        ctx = BoloToolContext(
            user_payload={"sub": uid, "role": "customer"},
            latitude=26.271,
            longitude=85.391,
        )
        res = await execute_bolo_tool(
            name="search_products",
            args={"query": "cotton kurta", "max_budget": 2000},
            ctx=ctx,
            db=db,
        )
        assert res["count"] >= 1
        assert any(p["id"] == "prd_kurta_bolo" for p in res["products"])

        # Attempting add_to_cart without mandatory variant_id asks customer instead of guessing
        amb = await execute_bolo_tool(
            name="add_to_cart",
            args={"product_id_or_name": "prd_kurta_bolo", "quantity": 1},
            ctx=ctx,
            db=db,
        )
        assert amb["success"] is False
        assert amb["needs_variant_selection"] is True

        # Selecting variant succeeds and calculates real cart totals (delivery + Rs 3 platform fee)
        added = await execute_bolo_tool(
            name="add_to_cart",
            args={"product_id_or_name": "prd_kurta_bolo", "quantity": 2, "variant_id": "v_l_cream"},
            ctx=ctx,
            db=db,
        )
        assert added["success"] is True
        assert added["cart"]["subtotal"] == 2998.0
        assert added["cart"]["platform_fee"] == 3.0
        assert added["cart"]["total_amount"] > 2998.0

        # Strict backend order/payment block
        forbid = await execute_bolo_tool(
            name="place_order",
            args={},
            ctx=ctx,
            db=db,
        )
        assert forbid["allowed"] is False


@pytest.mark.asyncio
async def test_voice_preference_usage_preview_and_groq_failover(monkeypatch):
    _PROVIDER_COOLDOWN_UNTIL.clear()
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        headers = await issue_and_verify_test_token(client, "9912340003", "customer")

        # Save Male voice & verify persisted on /usage & /auth/me
        vp = await client.post("/api/v1/ai/voice-preference", json={"preferred_voice": "male"}, headers=headers)
        assert vp.status_code == 200
        assert vp.json()["preferred_voice"] == "male"

        usage = await client.get("/api/v1/ai/usage", headers=headers)
        assert usage.status_code == 200
        assert usage.json()["preferred_voice"] == "male"
        assert usage.json()["usage"]["daily_limit_seconds"] == 1800

        # When Gemini Live is unconfigured, voice-preview honestly reports device_tts instead of faking Gemini audio
        monkeypatch.setattr(settings, "GEMINI_API_KEY", "")
        monkeypatch.setattr(settings, "GOOGLE_API_KEY", "")
        monkeypatch.delenv("GEMINI_API_KEY", raising=False)
        monkeypatch.delenv("GOOGLE_API_KEY", raising=False)
        prev = await client.get("/api/v1/ai/voice-preview?voice=male&lang=en", headers=headers)
        assert prev.status_code == 200
        assert prev.json()["available"] is False
        assert prev.json()["engine"] == "device_tts"

        # Simulate Gemini unavailable + Groq configured -> verify automatic failover & context preservation
        monkeypatch.setattr(settings, "GROQ_API_KEY", "gsk_test_mock_key")

        import httpx as _httpx
        _orig_post = _httpx.AsyncClient.post

        async def mock_groq_post(self, url, **kwargs):
            if "groq.com" not in str(url):
                return await _orig_post(self, url, **kwargs)
            class FakeResp:
                status_code = 200
                headers = {}
                def json(self):
                    return {
                        "choices": [{
                            "message": {
                                "role": "assistant",
                                "content": "Bilkul, main aapki madad ke liye hoon! Kaunsa cotton kurta pasand hai?",
                            }
                        }]
                    }
            # Ensure conversation history survived the failover into Groq payload
            msgs = kwargs["json"]["messages"]
            assert any("wedding" in str(m.get("content", "")).lower() for m in msgs)
            return FakeResp()

        monkeypatch.setattr("httpx.AsyncClient.post", mock_groq_post)
        failover_resp = await client.post(
            "/api/v1/ai/conversation",
            json={
                "turn_type": "user",
                "query": "Budget 2000 ke andar batao",
                "preferred_language": "hinglish",
                "preferred_voice": "male",
                "history": [{"role": "user", "text": "I need a cotton kurta for a wedding"}],
            },
            headers=headers,
        )
        assert failover_resp.status_code == 200
        body = failover_resp.json()
        assert body["ai_provider"] == "groq"
        assert "cotton kurta" in body["reply"].lower()
        assert body["detected_language"] == "hinglish"

        # Live WS ticket endpoint returns short-lived ticket cleanly
        tk = await client.post("/api/v1/ai/live/ticket", headers=headers)
        assert tk.status_code == 200
        ticket = tk.json()["ticket"]
        assert len(ticket) > 10

    # When Gemini Live is unconfigured, WS cleanly emits mode_switch fallback (0 seconds deducted)
    with TestClient(app) as tc:
        with tc.websocket_connect(f"/api/v1/ai/live/ws?ticket={ticket}&voice=male") as ws:
            first_msg = ws.receive_json()
            assert first_msg["type"] == "mode_switch"
            assert first_msg["mode"] == "fallback"
