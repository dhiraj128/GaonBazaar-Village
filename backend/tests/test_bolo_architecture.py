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
    clear_voice_daily_pause,
    commit_voice_seconds,
    current_ist_date,
    get_voice_usage_status,
    is_voice_paused_for_day,
    mark_voice_paused_for_day,
    release_voice_session,
)
from tests.test_ai import issue_and_verify_test_token


def test_gaonbazaar_knowledge_retrieval_accurate():
    facts = retrieve_gaonbazaar_knowledge("How does cancellation and platform fee work?")
    joined = " ".join(f["fact_en"] for f in facts)
    assert "120-second" in joined
    assert "₹5.00" in joined or "Rs 5" in joined

    partner_facts = retrieve_gaonbazaar_knowledge("How can a shopkeeper or delivery partner join Gaon Dukaan?")
    p_joined = " ".join(f["fact_en"] for f in partner_facts)
    assert "Gaon Dukaan" in p_joined
    assert "Gaon Mitra" in p_joined
    assert "Super Admin" in p_joined

    offer_facts = retrieve_gaonbazaar_knowledge("Grand Launch Offer free delivery 99 199 299")
    offer_text = " ".join(f["fact_en"] for f in offer_facts)
    assert "₹99+" in offer_text and "₹199+" in offer_text and "₹299+" in offer_text

    upi_facts = retrieve_gaonbazaar_knowledge("UPI payment debited order not confirmed")
    upi_text = " ".join(f["fact_en"] for f in upi_facts)
    assert "T+5" in upi_text and "contact@apnagaonbazaar.in" in upi_text

    unsupported_facts = retrieve_gaonbazaar_knowledge("Do you offer international shipping or PayPal gift cards?")
    unsupported_text = " ".join(f["fact_en"] for f in unsupported_facts)
    assert "does not currently support" in unsupported_text.lower()

    from app.services.ai_service import (
        OFF_TOPIC_REFUSAL_BHOJPURI,
        build_deterministic_conversation_response,
        detect_turn_language,
    )
    assert detect_turn_language("रउआ बता सकेनी डिलीवरी चार्ज केतना बा?", "auto") == "bhojpuri"
    assert detect_turn_language("Ka haal ba bhai, order kahan ba?", "auto") == "bhojpuri"
    u1 = build_deterministic_conversation_response(
        query="hmm",
        turn_type="user",
        preferred_language="bhojpuri",
        unclear_attempt=1,
    )
    u2 = build_deterministic_conversation_response(
        query="hmm",
        turn_type="user",
        preferred_language="bhojpuri",
        unclear_attempt=2,
    )
    assert u1["detected_language"] == "bhojpuri" and "रउआ" in u1["reply"]
    assert "Support Chat" in u2["reply"] and "contact@apnagaonbazaar.in" in u2["reply"]
    assert "Apna GaonBazaar" in OFF_TOPIC_REFUSAL_BHOJPURI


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

        # Midnight IST rolled over -> resets to full 600s (10 min default)
        clear_voice_daily_pause()
        st = await get_voice_usage_status(uid, db)
        assert st["used_seconds"] == 0
        assert st["remaining_seconds"] == 600
        assert st["daily_voice_minutes"] == 10
        assert st["silence_timeout_sec"] == 25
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

        # Advance usage into <=2 min warning window (510s used -> 90s remaining)
        row = (await db.execute(select(AIConversationUsage).where(AIConversationUsage.user_id == uid))).scalars().first()
        row.active_voice_seconds = 495
        await db.commit()
        warn_res = await commit_voice_seconds(uid, "sess_1", 15, db)
        assert warn_res["warning_5min"] is True
        assert warn_res["emit_5min_warning"] is True
        assert warn_res["remaining_seconds"] == 90

        # Exhaust remaining allowance
        row.active_voice_seconds = 595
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
        assert added["cart"]["platform_fee"] == 5.0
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
        assert usage.json()["usage"]["daily_limit_seconds"] == 600

        # When Gemini Live is unconfigured and device_tts is selected, voice-preview honestly reports device_tts
        monkeypatch.setenv("BOLO_TTS_PROVIDER", "device_tts")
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


@pytest.mark.asyncio
async def test_bolo_refuses_billed_key_and_handles_429_and_hinglish_tools(monkeypatch):
    from app.services.bolo_voice_providers import sanitize_spoken_reply

    clear_voice_daily_pause()
    _PROVIDER_COOLDOWN_UNTIL.clear()

    # 1) Bolo MUST refuse to fall back to billed GEMINI_API_KEY when BOLO_ALLOW_BILLED_KEY=false
    monkeypatch.setenv("GEMINI_API_KEY", "AIza_fake_billed_key_must_not_be_used")
    monkeypatch.delenv("BOLO_GEMINI_API_KEY", raising=False)
    monkeypatch.setenv("BOLO_ALLOW_BILLED_KEY", "false")
    monkeypatch.setattr(settings, "BOLO_GEMINI_API_KEY", "")
    monkeypatch.setattr(settings, "BOLO_GROQ_API_KEY", "")
    monkeypatch.setattr(settings, "GROQ_API_KEY", "")
    monkeypatch.setenv("BOLO_VOICE_PROVIDER", "free_hybrid")
    monkeypatch.setenv("BOLO_TTS_PROVIDER", "device_tts")

    assert settings.RESOLVED_BOLO_GEMINI_API_KEY == ""
    assert settings.RESOLVED_BOLO_GEMINI_KEY_SOURCE == "none"

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        headers = await issue_and_verify_test_token(client, "9912340009", "customer")
        usage = await client.get("/api/v1/ai/usage", headers=headers)
        assert usage.status_code == 200
        caps = usage.json()["capabilities"]
        assert caps["voice_provider"] == "free_hybrid"
        assert caps["tts_provider"] == "device_tts"
        assert caps["allow_billed_key"] is False
        assert caps["gemini_key_source"] == "none"
        assert caps["gemini_live_configured"] is False
        assert caps["gemini_rest_configured"] is False
        assert caps["uses_server_tts"] is False

        # Ensure single-turn Hinglish product query invokes bolo_tools.py and returns grounded real cards + short spoken text
        # Seed a real approved product near 26.27, 85.39
        async with AsyncSessionLocal() as db:
            from sqlalchemy.future import select
            if not (await db.execute(select(User).where(User.id == "vnd_bolo_hinglish"))).scalars().first():
                db.add(User(id="vnd_bolo_hinglish", phone="9912340988", role="vendor", is_active=True))
            if not (await db.execute(select(Store).where(Store.id == "str_bolo_hinglish"))).scalars().first():
                db.add(Store(
                    id="str_bolo_hinglish",
                    owner_id="vnd_bolo_hinglish",
                    shop_name="Gaon Kirana Store",
                    owner_name="Mahesh",
                    category="Grocery",
                    latitude=26.27,
                    longitude=85.39,
                    village="Minapur",
                    delivery_radius_km=8.0,
                    is_online=True,
                    is_approved=True,
                ))
            if not (await db.execute(select(StoreProduct).where(StoreProduct.id == "prd_rice_bolo_2kg"))).scalars().first():
                db.add(StoreProduct(
                    id="prd_rice_bolo_2kg",
                    store_id="str_bolo_hinglish",
                    custom_name_en="Sonam Rice",
                    custom_name_hi="सोनम चावल",
                    category="Grocery",
                    unit="2 kg",
                    price=110.0,
                    mrp=125.0,
                    image_url="",
                    in_stock=True,
                    stock_quantity=4,
                ))
            await db.commit()

        hinglish_resp = await client.post(
            "/api/v1/ai/conversation",
            json={
                "turn_type": "user",
                "query": "Mujhe rice dikhao",
                "preferred_language": "auto",
                "preferred_voice": "female",
                "latitude": 26.271,
                "longitude": 85.391,
            },
            headers=headers,
        )
        assert hinglish_resp.status_code == 200
        h_body = hinglish_resp.json()
        assert h_body["ai_provider"] == "bolo_tools"
        assert "prd_rice_bolo_2kg" not in (h_body.get("reply") or "")
        assert "{" not in (h_body.get("reply") or "")
        assert len((h_body.get("reply") or "").strip()) > 0
        assert isinstance(h_body.get("ui_events"), list) and len(h_body["ui_events"]) >= 1
        card_ev = next((e for e in h_body["ui_events"] if e.get("type") == "product_cards"), None)
        assert card_ev is not None
        assert any(p["id"] == "prd_rice_bolo_2kg" for p in card_ev["products"])

        # Spoken sanitizer strips markdown, JSON, and internal IDs cleanly
        cleaned = sanitize_spoken_reply(
            "**Result:** Check prd_rice_bolo_2kg {\"price\": 110}. - Available now! Second sentence. Third sentence. Fourth sentence."
        )
        assert "prd_rice_bolo_2kg" not in cleaned
        assert "{" not in cleaned
        assert "**" not in cleaned
        assert "Fourth sentence" not in cleaned

        # 2) Upstream 429 pauses voice for the day and returns structured EN/HI limit_reached payload
        monkeypatch.setenv("BOLO_GROQ_API_KEY", "gsk_fake_429_key")
        import httpx as _httpx
        _orig_post = _httpx.AsyncClient.post

        async def mock_groq_429(self, url, **kwargs):
            if "groq.com" not in str(url):
                return await _orig_post(self, url, **kwargs)
            class Resp429:
                status_code = 429
                headers = {"Retry-After": "120"}
                def json(self):
                    return {"error": {"code": "RESOURCE_EXHAUSTED", "message": "Rate limit reached"}}
            return Resp429()

        monkeypatch.setattr("httpx.AsyncClient.post", mock_groq_429)
        lim_resp = await client.post(
            "/api/v1/ai/conversation",
            json={
                "turn_type": "user",
                "query": "Hello Bolo",
                "preferred_language": "auto",
                "preferred_voice": "female",
            },
            headers=headers,
        )
        assert lim_resp.status_code == 200
        l_body = lim_resp.json()
        assert l_body["action"] == "limit_reached"
        assert l_body["limit_reached"] is True
        assert l_body["limit_info"]["code"] == "limit_reached"
        assert l_body["limit_info"]["text_fallback_active"] is True
        assert "resets tomorrow" in l_body["limit_info"]["message_en"].lower()
        assert "कल" in l_body["limit_info"]["message_hi"]
        assert is_voice_paused_for_day() is True

        # Subsequent /transcribe returns HTTP 429 with the same structured EN/HI payload
        tr = await client.post(
            "/api/v1/ai/transcribe",
            files={"file": ("speech.wav", b"RIFF0000WAVEfmt ", "audio/wav")},
            headers=headers,
        )
        assert tr.status_code == 429
        tr_body = tr.json()
        assert tr_body["code"] == "limit_reached"
        assert tr_body["limit_reached"] is True
        assert "resets tomorrow" in tr_body["message_en"].lower()
        assert "कल" in tr_body["message_hi"]

        clear_voice_daily_pause()


@pytest.mark.asyncio
async def test_edge_tts_retry_mp3_routes_and_explicit_403_fallback(monkeypatch):
    import edge_tts
    from edge_tts.exceptions import NoAudioReceived
    from app.services.bolo_provider_manager import _VOICE_PREVIEW_CACHE, _VOICE_SPEECH_CACHE
    from app.services.bolo_voice_providers import resolve_edge_tts_voice

    _VOICE_PREVIEW_CACHE.clear()
    _VOICE_SPEECH_CACHE.clear()
    monkeypatch.setenv("BOLO_VOICE_PROVIDER", "free_hybrid")
    monkeypatch.setenv("BOLO_TTS_PROVIDER", "edge_tts")
    monkeypatch.setenv("BOLO_ALLOW_BILLED_KEY", "false")

    assert resolve_edge_tts_voice("female", "hi", "नमस्ते") == "hi-IN-SwaraNeural"
    assert resolve_edge_tts_voice("male", "hi", "नमस्ते") == "hi-IN-MadhurNeural"
    assert resolve_edge_tts_voice("female", "en", "Hello") == "en-IN-NeerjaNeural"
    assert resolve_edge_tts_voice("male", "en", "Hello") == "en-IN-PrabhatNeural"

    attempts = []

    class FakeCommunicateRetryThenOk:
        def __init__(self, text, voice, **kwargs):
            attempts.append((voice, len(attempts) + 1))

        async def stream(self):
            if len(attempts) == 1:
                raise NoAudioReceived("transient empty stream")
            yield {"type": "audio", "data": b"ID3\x03\x00\x00\x00\x00\x00\x00" + b"\xff\xfb" * 32}

    monkeypatch.setattr(edge_tts, "Communicate", FakeCommunicateRetryThenOk)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        headers = await issue_and_verify_test_token(client, "9912340010", "customer")
        usage = await client.get("/api/v1/ai/usage", headers=headers)
        assert usage.status_code == 200
        assert usage.json()["capabilities"]["tts_provider"] == "edge_tts"
        assert usage.json()["capabilities"]["uses_server_tts"] is True

        speak = await client.post(
            "/api/v1/ai/speak",
            json={"text": "नमस्ते, मैं बोलो हूँ।", "voice": "female", "language": "hi"},
            headers=headers,
        )
        assert speak.status_code == 200
        assert speak.headers["content-type"].startswith("audio/mpeg")
        assert speak.headers["x-bolo-voice-engine"] == "edge_tts"
        assert speak.headers["x-bolo-voice-name"] == "hi-IN-SwaraNeural"
        assert len(attempts) == 2
        assert speak.content.startswith(b"ID3")

        prev = await client.get("/api/v1/ai/voice-preview?voice=male&lang=en", headers=headers)
        assert prev.status_code == 200
        assert prev.headers["content-type"].startswith("audio/mpeg")
        assert prev.headers["x-bolo-voice-engine"] == "edge_tts"
        assert prev.headers["x-bolo-voice-name"] == "en-IN-PrabhatNeural"

        class FakeCommunicate403:
            def __init__(self, text, voice, **kwargs):
                pass

            async def stream(self):
                raise RuntimeError("WSServerHandshakeError: 403 Invalid response status")
                yield  # pragma: no cover

        _VOICE_SPEECH_CACHE.clear()
        monkeypatch.setattr(edge_tts, "Communicate", FakeCommunicate403)
        fallback = await client.post(
            "/api/v1/ai/speak",
            json={"text": "Unique uncached check line", "voice": "male", "language": "en"},
            headers=headers,
        )
        assert fallback.status_code == 200
        f_body = fallback.json()
        assert f_body["available"] is False
        assert f_body["engine"] == "device_tts"
        assert "403" in f_body["reason"]


@pytest.mark.asyncio
async def test_sarvam_bulbul_v4_flash_cap_fallback_groq_models_and_hindi_mirroring(monkeypatch):
    import base64
    from app.services.ai_service import detect_turn_language
    from app.services.bolo_provider_manager import _VOICE_PREVIEW_CACHE, _VOICE_SPEECH_CACHE
    from app.services.bolo_usage_service import reset_sarvam_chars_usage
    from app.services.bolo_voice_providers import resolve_sarvam_speaker

    _VOICE_PREVIEW_CACHE.clear()
    _VOICE_SPEECH_CACHE.clear()
    _PROVIDER_COOLDOWN_UNTIL.clear()
    clear_voice_daily_pause()
    reset_sarvam_chars_usage()

    monkeypatch.setenv("BOLO_VOICE_PROVIDER", "free_hybrid")
    monkeypatch.setenv("BOLO_TTS_PROVIDER", "sarvam")
    monkeypatch.setenv("BOLO_ALLOW_BILLED_KEY", "false")
    monkeypatch.setenv("SARVAM_API_KEY", "sk_test_sarvam_mock_only")
    monkeypatch.setenv("BOLO_SARVAM_MODEL", "bulbul:v4-flash")
    monkeypatch.setenv("BOLO_SARVAM_DAILY_CHAR_CAP", "100")
    monkeypatch.setenv("BOLO_GROQ_MODEL", "qwen/qwen3.8-27b")
    monkeypatch.setenv("BOLO_GROQ_FALLBACK_MODEL", "openai/gpt-oss-20b")
    monkeypatch.setenv("BOLO_GROQ_API_KEY", "gsk_test_mock_key")

    # Language mirroring & speaker resolution
    assert detect_turn_language("mujhe pyaaz chahiye", "en") == "hinglish"
    assert detect_turn_language("kaise ho?", "en") == "hinglish"
    assert detect_turn_language("नमस्ते", "en") == "hi"
    # Clear English switches dynamically; manual `preferred_language="hi"` lock is enforced at the API route (tested below)
    assert detect_turn_language("Hello", "hi") == "en"
    assert detect_turn_language("100", "hi") == "hi"
    assert detect_turn_language("Hello", "en") == "en"
    assert resolve_sarvam_speaker("female", "hi", "नमस्ते") == ("simran_hi_conversation", "hi-IN")
    assert resolve_sarvam_speaker("male", "hi", "mujhe pyaaz chahiye") == ("shubh_hi_ecomm", "hi-IN")
    assert resolve_sarvam_speaker("female", "en", "Hello") == ("simran_en_customer", "en-IN")
    assert resolve_sarvam_speaker("male", "en", "Hello") == ("shubh_enhi_ads", "en-IN")

    import httpx as _httpx
    _orig_post = _httpx.AsyncClient.post
    fake_mp3 = b"ID3\x03\x00\x00\x00\x00\x00\x00" + b"\xff\xfb" * 40
    fake_b64 = base64.b64encode(fake_mp3).decode("ascii")
    sarvam_mode = {"status": 200}
    groq_models_called = []

    async def mock_post(self, url, **kwargs):
        url_s = str(url)
        if "api.sarvam.ai/text-to-speech" in url_s:
            body_in = kwargs["json"]
            assert body_in["model"] == "bulbul:v4-flash"
            assert body_in["output_audio_codec"] == "mp3"
            assert kwargs["headers"]["api-subscription-key"] == "sk_test_sarvam_mock_only"

            class SarvamResp:
                status_code = sarvam_mode["status"]
                text = '{"error":"insufficient credits"}' if sarvam_mode["status"] >= 400 else ""
                headers = {}

                def json(self):
                    return {"request_id": "req_1", "audios": [fake_b64]}

            return SarvamResp()

        if "api.groq.com/openai/v1/chat/completions" in url_s:
            req_json = kwargs["json"]
            model = req_json["model"]
            groq_models_called.append((model, req_json.get("reasoning_effort"), req_json.get("reasoning_format")))
            if model == "qwen/qwen3.8-27b":
                class Groq400:
                    status_code = 400
                    text = '{"error":{"message":"mock model rejected"}}'
                    headers = {}

                    def json(self):
                        return {"error": {"message": "mock model rejected"}}

                return Groq400()

            class GroqOk:
                status_code = 200
                text = ""
                headers = {}

                def json(self):
                    return {
                        "choices": [{
                            "message": {
                                "role": "assistant",
                                "content": "नमस्ते जी! मैं बिल्कुल ठीक हूँ, बताइए आज क्या चाहिए?",
                            }
                        }]
                    }

            return GroqOk()

        return await _orig_post(self, url, **kwargs)

    monkeypatch.setattr("httpx.AsyncClient.post", mock_post)

    # Mock edge_tts so fallback verification never calls live network in CI
    import edge_tts

    class FakeEdgeFallback:
        def __init__(self, text, voice, **kwargs):
            pass

        async def stream(self):
            yield {"type": "audio", "data": b"ID3\x03\x00\x00\x00\x00\x00\x00" + b"\xaa\xbb" * 30}

    monkeypatch.setattr(edge_tts, "Communicate", FakeEdgeFallback)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        headers = await issue_and_verify_test_token(client, "9912340011", "customer")
        usage = await client.get("/api/v1/ai/usage", headers=headers)
        assert usage.status_code == 200
        caps = usage.json()["capabilities"]
        assert caps["tts_provider"] == "sarvam"
        assert caps["sarvam_key"] is True
        assert caps["sarvam_model"] == "bulbul:v4-flash"
        assert caps["sarvam_daily_char_cap"] == 100
        assert caps["groq_model"] == "qwen/qwen3.8-27b"

        # 1) Sarvam HTTP 200 returns MP3 + exact headers + cost
        s_ok = await client.post(
            "/api/v1/ai/speak",
            json={"text": "नमस्ते, मैं बोलो हूँ।", "voice": "female", "language": "hi"},
            headers=headers,
        )
        assert s_ok.status_code == 200
        assert s_ok.headers["content-type"].startswith("audio/mpeg")
        assert s_ok.headers["x-bolo-voice-engine"] == "sarvam"
        assert s_ok.headers["x-bolo-voice-name"] == "simran_hi_conversation"
        assert s_ok.headers["x-bolo-voice-lang"] == "hi-IN"
        assert int(s_ok.headers["x-bolo-tts-chars"]) == len("नमस्ते, मैं बोलो हूँ।")
        assert float(s_ok.headers["x-bolo-tts-cost-inr"]) > 0
        assert s_ok.headers["x-bolo-voice-fallback"] == ""

        # 2) Sarvam HTTP 402 falls back explicitly (never pretends Sarvam worked)
        sarvam_mode["status"] = 402
        s_402 = await client.post(
            "/api/v1/ai/speak",
            json={"text": "दूसरा वाक्य परीक्षण", "voice": "male", "language": "hi"},
            headers=headers,
        )
        assert s_402.status_code == 200
        assert s_402.headers["x-bolo-voice-engine"] == "edge_tts"
        assert "sarvam_http_402" in s_402.headers["x-bolo-voice-fallback"]

        # 3) Daily char cap (100) blocks overspending & logs explicit fallback reason
        sarvam_mode["status"] = 200
        s_cap = await client.post(
            "/api/v1/ai/speak",
            json={"text": "अ" * 95, "voice": "female", "language": "hi"},
            headers=headers,
        )
        assert s_cap.status_code == 200
        assert s_cap.headers["x-bolo-voice-engine"] == "edge_tts"
        assert "sarvam_daily_char_cap_exceeded" in s_cap.headers["x-bolo-voice-fallback"]

        # 4) Groq primary qwen/qwen3.8-27b 400 fails over to openai/gpt-oss-20b with reasoning_format=hidden
        #    AND preferred_language=hi forces detected_language=hi even when query is "Hello"
        conv = await client.post(
            "/api/v1/ai/conversation",
            json={
                "turn_type": "user",
                "query": "Hello",
                "preferred_language": "hi",
                "preferred_voice": "female",
            },
            headers=headers,
        )
        assert conv.status_code == 200
        cb = conv.json()
        assert cb["ai_provider"] == "groq"
        assert cb["detected_language"] == "hi"
        assert groq_models_called == [
            ("qwen/qwen3.8-27b", "default", "hidden"),
            ("openai/gpt-oss-20b", "low", "hidden"),
        ]

    reset_sarvam_chars_usage()


@pytest.mark.asyncio
async def test_gemini_tool_primary_groq_fallback_hinglish_rule_and_open_cart_refusal(monkeypatch):
    from app.services.bolo_provider_manager import build_bolo_system_instruction
    from app.services.bolo_tools import get_tool_declarations_for_gemini, get_tool_declarations_for_openai

    _PROVIDER_COOLDOWN_UNTIL.clear()
    clear_voice_daily_pause()

    # 1) Hard-block check: ZERO place_order / confirm_order / checkout mutation tools exposed to any LLM
    gem_tool_names = {t["name"] for t in get_tool_declarations_for_gemini()}
    oai_tool_names = {t["function"]["name"] for t in get_tool_declarations_for_openai()}
    for forbidden in ("place_order", "confirm_order", "checkout", "submit_order", "complete_payment"):
        assert forbidden not in gem_tool_names
        assert forbidden not in oai_tool_names

    # 2) Devanagari+Latin Hinglish rule & factual Apna GaonBazaar overview in system prompt
    prompt_hi = build_bolo_system_instruction(preferred_language="hi", voice_gender="female")
    assert "Devanagari" in prompt_hi
    assert "Latin" in prompt_hi
    assert "apnagaonbazaar.in" in prompt_hi
    assert "Gaon Dukaan" in prompt_hi
    assert "Gaon Mitra" in prompt_hi

    # 3) BOLO_ALLOW_BILLED_KEY=false strictly isolates Bolo from global GEMINI_API_KEY
    monkeypatch.setenv("BOLO_ALLOW_BILLED_KEY", "false")
    monkeypatch.setenv("GEMINI_API_KEY", "AIza_global_billed_must_not_leak")
    monkeypatch.setenv("GOOGLE_API_KEY", "AIza_global_google_must_not_leak")
    monkeypatch.delenv("BOLO_GEMINI_API_KEY", raising=False)
    monkeypatch.setattr(settings, "BOLO_GEMINI_API_KEY", "")
    assert settings.RESOLVED_BOLO_GEMINI_API_KEY == ""

    # 4) Dedicated BOLO_GEMINI_API_KEY runs primary tool brain (`gemini-3.5-flash-lite`),
    #    and HTTP 429 fails over cleanly to Groq (`qwen/qwen3.8-27b`) instead of pausing voice!
    monkeypatch.setenv("BOLO_GEMINI_API_KEY", "AIza_unbilled_bolo_only_key")
    monkeypatch.setenv("BOLO_GEMINI_MODEL", "gemini-3.5-flash-lite")
    monkeypatch.setenv("BOLO_GROQ_API_KEY", "gsk_test_fallback_key")
    monkeypatch.setenv("BOLO_GROQ_MODEL", "qwen/qwen3.8-27b")

    import httpx as _httpx
    _orig_post = _httpx.AsyncClient.post
    gemini_status = {"code": 200}
    seen_calls = []

    async def mock_llm_post(self, url, **kwargs):
        url_s = str(url)
        if "generativelanguage.googleapis.com" in url_s:
            assert kwargs["headers"]["x-goog-api-key"] == "AIza_unbilled_bolo_only_key"
            assert "gemini-2.0-flash" not in url_s
            assert "gemini-2.5-pro" not in url_s
            seen_calls.append(("gemini", gemini_status["code"]))
            if gemini_status["code"] == 429:
                class G429:
                    status_code = 429
                    text = '{"error":{"code":429,"message":"quota exhausted"}}'
                    headers = {}
                return G429()
            class GOk:
                status_code = 200
                text = ""
                headers = {}
                def json(self):
                    return {
                        "candidates": [{
                            "content": {
                                "parts": [{
                                    "text": "अपना गाँवबाज़ार (apnagaonbazaar.in) आपके पास की Gaon Dukaan और Gaon Mitra को जोड़ता है।"
                                }]
                            }
                        }]
                    }
            return GOk()
        if "api.groq.com/openai/v1/chat/completions" in url_s:
            seen_calls.append(("groq", kwargs["json"]["model"]))
            class GroqOk:
                status_code = 200
                text = ""
                headers = {}
                def json(self):
                    return {
                        "choices": [{
                            "message": {
                                "role": "assistant",
                                "content": "जी बिल्कुल! अभी बताइए कौन-सी चीज़ चाहिए?",
                            }
                        }]
                    }
            return GroqOk()
        return await _orig_post(self, url, **kwargs)

    monkeypatch.setattr("httpx.AsyncClient.post", mock_llm_post)

    try:
        async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
            headers = await issue_and_verify_test_token(client, "9912340012", "customer")

            # Primary Gemini succeeds
            r1 = await client.post(
                "/api/v1/ai/conversation",
                json={"turn_type": "user", "query": "नमस्ते, अपना गांव बाज़ार क्या है?", "preferred_language": "auto"},
                headers=headers,
            )
            assert r1.status_code == 200
            b1 = r1.json()
            assert b1["ai_provider"] == "gemini"
            assert b1["llm_model"] == "gemini-3.5-flash-lite"
            assert "Gaon Dukaan" in b1["reply"]

            # Gemini 429 falls over cleanly to Groq (never pauses Groq!)
            gemini_status["code"] = 429
            r2 = await client.post(
                "/api/v1/ai/conversation",
                json={"turn_type": "user", "query": "नमस्ते", "preferred_language": "hi"},
                headers=headers,
            )
            assert r2.status_code == 200
            b2 = r2.json()
            assert b2["ai_provider"] == "groq"
            assert b2["llm_model"] == "qwen/qwen3.8-27b"
            assert b2["detected_language"] == "hi"
            assert ("groq", "qwen/qwen3.8-27b") in seen_calls

            # Hard-blocked order placement returns warm refusal + open_cart action (Hindi & English)
            for q, expected_lang in (
                ("अरे अभी ऑर्डर कर दो", "hi"),
                ("order place karo", "hinglish"),
                ("checkout", "en"),
            ):
                ro = await client.post(
                    "/api/v1/ai/conversation",
                    json={"turn_type": "user", "query": q, "preferred_language": "auto"},
                    headers=headers,
                )
                assert ro.status_code == 200
                ob = ro.json()
                assert ob["action"] == "open_cart"
                assert ob["ui_events"] == [{"type": "open_cart"}]
                assert "Open Cart" in ob["reply"]
                if expected_lang in ("hi", "hinglish"):
                    assert "cart" in ob["reply"].lower()
                    assert "confirm" in ob["reply"].lower()
                else:
                    assert "cart" in ob["reply"].lower()

            # 4-language fast-path parity & Bhojpuri schema/TTS/KB pricing checks
            from app.schemas.ai import AIConversationResponse
            from app.services.bolo_provider_manager import build_bolo_system_instruction
            from app.services.bolo_voice_providers import resolve_edge_tts_voice, resolve_sarvam_speaker
            from app.services.pricing_service import ACTIVE_PRICING_POLICY, DEFAULT_PRICING_TIERS

            bhoj_resp = AIConversationResponse(action="conversation", reply="प्रणाम", detected_language="bhojpuri")
            assert bhoj_resp.detected_language == "bhojpuri"
            assert resolve_sarvam_speaker("female", "bhojpuri", "रउआ बताईं")[1] == "hi-IN"
            assert resolve_edge_tts_voice("female", "bhojpuri", "raua batain") == "hi-IN-SwaraNeural"

            # Verify KB matches live 6-slab delivery pricing, ₹5 platform fee & Launch Offer defaults
            from app.services.bolo_knowledge import get_platform_info
            deliv_en = get_platform_info("delivery_area_fees")["facts"][0]["en"]
            deliv_hi = get_platform_info("delivery_area_fees")["facts"][0]["hi"]
            assert len(DEFAULT_PRICING_TIERS) == 6
            assert ACTIVE_PRICING_POLICY["platform_fee"] == 5.0
            for slab_text in ("0-500 m ₹5", "500 m-1 km ₹10", "1-2 km ₹15", "2-4 km ₹20", "4-6 km ₹25", "6-8 km ₹35", "₹5.00 platform fee"):
                assert slab_text in deliv_en
            assert "Grand Launch Offer" in deliv_hi
            assert "Electrical" in get_platform_info("returns_refunds")["facts"][0]["en"]
            login_en = get_platform_info("login_privacy_deletion")["facts"][0]["en"]
            assert "SMS OTP" in login_en and "2Factor" not in login_en

            # Prompt includes all 4 compact few-shot style examples
            sys_prompt = build_bolo_system_instruction(preferred_language="auto", voice_gender="female")
            for marker in ("STYLE EXAMPLES", "Clothing/size clarify:", "Direct grocery/FAQ", "Checkout boundary:", "Unclear voice (2-step):"):
                assert marker in sys_prompt

            # Bhojpuri checkout refusal & unsupported-feature parity via API
            rb = await client.post(
                "/api/v1/ai/conversation",
                json={"turn_type": "user", "query": "हमरा अभी ऑर्डर कर द", "preferred_language": "auto"},
                headers=headers,
            )
            assert rb.status_code == 200 and rb.json()["action"] == "open_cart" and rb.json()["detected_language"] == "bhojpuri"

            for q_u, exp_lang in (
                ("Do you accept PayPal or gift cards?", "en"),
                ("क्या आप पेपल या गिफ्ट कार्ड लेते हैं?", "hi"),
                ("promo code milega kya", "hinglish"),
                ("रउआ लगे गिफ्ट कार्ड बा?", "bhojpuri"),
            ):
                ru = await client.post(
                    "/api/v1/ai/conversation",
                    json={"turn_type": "user", "query": q_u, "preferred_language": "auto"},
                    headers=headers,
                )
                assert ru.status_code == 200
                ub = ru.json()
                assert ub["ai_provider"] == "kb_unsupported"
                assert ub["detected_language"] == exp_lang
    finally:
        _PROVIDER_COOLDOWN_UNTIL.clear()
        clear_voice_daily_pause()
