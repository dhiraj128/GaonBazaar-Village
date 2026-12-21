import asyncio
import base64
from datetime import date, timedelta
import json
import pytest
from httpx import ASGITransport, AsyncClient

from app.core.config import settings
from app.db.session import AsyncSessionLocal
from app.main import app
from app.models.base import AIConversationUsage, GlobalCatalogItem, Store, StoreProduct, User
from app.services import bolo_provider_manager as bpm
from app.services import bolo_usage_service as bus
from app.services.bolo_tools import FORBIDDEN_PAYMENT_TOOLS, execute_bolo_tool, BoloToolContext, get_tool_declarations_for_gemini
from app.services.catalog_service import _expand_query_tokens
from tests.conftest import issue_and_verify_test_token


def _parse_sse(raw_text: str) -> list[dict]:
    events = []
    for line in raw_text.splitlines():
        if not line.startswith("data:"):
            continue
        payload = line[5:].strip()
        if not payload or payload == "[DONE]":
            continue
        events.append(json.loads(payload))
    return events


@pytest.mark.asyncio
async def test_transcribe_returns_before_background_seconds_commit(monkeypatch):
    monkeypatch.setenv("BOLO_GROQ_API_KEY", "test-groq-key")

    async def fake_stt(**_kw):
        return {"ok": True, "text": "hello", "detected_language": "en", "provider": "groq_whisper", "stt_ms": 120}

    bg_started = asyncio.Event()
    bg_release = asyncio.Event()
    bg_finished = False

    async def slow_bg(user_id: str, delta_seconds: int, db_factory):
        nonlocal bg_finished
        bg_started.set()
        await bg_release.wait()
        bg_finished = True

    monkeypatch.setattr("app.api.v1.ai.transcribe_audio_with_groq", fake_stt)
    monkeypatch.setattr(bus, "_commit_voice_turn_seconds_bg", slow_bg)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        headers = await issue_and_verify_test_token(client, "9912345701", "customer")
        resp = await client.post(
            "/api/v1/ai/transcribe",
            files={"file": ("speech.wav", b"RIFF1234WAVEfmt ", "audio/wav")},
            data={"language_hint": "auto", "voice_seconds": "4"},
            headers=headers,
        )
        assert resp.status_code == 200
        body = resp.json()
        assert body["text"] == "hello"
        assert body["usage"]["used_seconds"] == 4
        # Response returned cleanly before background task released!
        assert not bg_finished
        bg_release.set()
        await bus.drain_bolo_background_tasks()
        assert bg_finished


@pytest.mark.asyncio
async def test_in_memory_quota_enforces_300_global_5000_sarvam_and_ist_rollover(monkeypatch):
    monkeypatch.setenv("BOLO_GLOBAL_DAILY_TURNS", "300")
    monkeypatch.setenv("BOLO_SARVAM_DAILY_CHAR_CAP", "5000")
    monkeypatch.setattr(settings, "AI_CONVERSATION_DAILY_LIMIT", 400)

    # Pre-seed 299 global turns in DB so first call initializes from DB (simulating restart!)
    today = bus.current_ist_date()
    async with AsyncSessionLocal() as db:
        db.add(User(id="u_seed_q", phone="9912300001", name="Seed", role="customer", is_active=True))
        db.add(AIConversationUsage(user_id="u_seed_q", usage_date=today, request_count=299, active_voice_seconds=0))
        await db.commit()

    bus.reset_quota_cache()
    ok1, r1, _ = await bus.reserve_ai_quota_fast("u_seed_q", input_mode="voice", db_factory=AsyncSessionLocal)
    assert ok1 is True and r1 == ""
    ok2, r2, _ = await bus.reserve_ai_quota_fast("u_seed_q", input_mode="voice", db_factory=AsyncSessionLocal)
    assert ok2 is False and r2 == "global_daily_turns"

    # Sarvam 5000 daily char cap
    bus.reset_sarvam_chars_usage()
    assert bus.can_spend_sarvam_chars(4999) == (True, 0, 5000)
    bus.record_sarvam_chars(4950)
    assert bus.can_spend_sarvam_chars(100)[0] is False
    assert bus.can_spend_sarvam_chars(50)[0] is True

    # IST rollover clears counters cleanly
    tomorrow = today + timedelta(days=1)
    monkeypatch.setattr(bus, "current_ist_date", lambda: tomorrow)
    assert bus.get_sarvam_chars_used_today() == 0
    ok3, r3, _ = await bus.reserve_ai_quota_fast("u_seed_q", input_mode="voice", db_factory=AsyncSessionLocal)
    assert ok3 is True and r3 == ""
    await bus.drain_bolo_background_tasks()


@pytest.mark.asyncio
async def test_voice_turn_fast_lane_greeting_zero_llm_zero_filler(monkeypatch):
    llm_called = False

    async def fail_if_llm_called(**_kw):
        nonlocal llm_called
        llm_called = True
        raise AssertionError("LLM must NOT be called for pure fast-lane greetings!")

    async def fake_tts(*, text: str, gender: str, language: str = "hi", force_language: bool = False):
        return {
            "available": True,
            "engine": "sarvam",
            "voice": "simran_hi_conversation" if language.startswith("hi") else "simran_en_customer",
            "lang_code": "hi-IN" if language.startswith("hi") else "en-IN",
            "chars": len(text),
            "cost_inr": 0.0,
            "tts_ms": 0,
            "media_type": "audio/mpeg",
            "audio_bytes": b"ID3" + b"\x00" * 100,
            "cache_hit": True,
            "fallback_reason": "",
            "error_reason": "",
        }

    bpm._STATIC_CLIP_CACHE.clear()
    monkeypatch.setattr("app.api.v1.ai.stream_conversational_with_failover", fail_if_llm_called)
    monkeypatch.setattr(bpm, "synthesize_voice_speech", fake_tts)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        headers = await issue_and_verify_test_token(client, "9912345702", "customer")
        for spoken_text, pref_lang, exp_lang in [
            ("Hello", "auto", "en"),
            ("नमस्ते", "auto", "hi"),
            ("haan", "auto", "hi"),
            ("Hello", "hi", "hi"),   # Manual lock honored
            ("नमस्ते", "en", "en"),  # Manual lock honored
        ]:
            async def fake_stt(**_kw):
                return {"ok": True, "text": spoken_text, "detected_language": "en", "provider": "groq_whisper", "stt_ms": 95}

            monkeypatch.setattr("app.api.v1.ai.transcribe_audio_with_groq", fake_stt)
            resp = await client.post(
                "/api/v1/ai/voice-turn/stream",
                files={"file": ("s.wav", b"RIFF1234WAVE", "audio/wav")},
                data={"preferred_language": pref_lang, "preferred_voice": "female", "voice_seconds": "1"},
                headers=headers,
            )
            assert resp.status_code == 200
            assert "no-cache" in resp.headers.get("cache-control", "")
            assert resp.headers.get("x-accel-buffering") == "no"
            assert "keep-alive" in resp.headers.get("connection", "").lower()
            evs = _parse_sse(resp.text)
            assert not any(e.get("type") == "status" and e.get("status") == "searching" for e in evs)
            audio_evs = [e for e in evs if e.get("type") == "audio"]
            assert len(audio_evs) == 1 and audio_evs[0]["available"] is True
            assert len(base64.b64decode(audio_evs[0]["audio_b64"])) > 44
            final = [e for e in evs if e.get("type") == "final"][-1]
            assert final["fast_lane"] is True
            assert final["detected_language"] == exp_lang
            assert final["waterfall"]["filler_event_emitted"] is False
    assert not llm_called


@pytest.mark.asyncio
async def test_voice_turn_search_only_filler_and_non_search_zero_filler(monkeypatch):
    async def fake_tts(*, text: str, gender: str, language: str = "hi", force_language: bool = False):
        return {
            "available": True,
            "engine": "sarvam",
            "voice": "shubh_hi_ecomm" if language.startswith("hi") else "shubh_enhi_ads",
            "lang_code": "hi-IN" if language.startswith("hi") else "en-IN",
            "chars": len(text),
            "cost_inr": 0.05,
            "tts_ms": 180,
            "media_type": "audio/mpeg",
            "audio_bytes": b"ID3" + b"\x00" * 120,
            "cache_hit": False,
            "fallback_reason": "",
            "error_reason": "",
        }

    bpm._STATIC_CLIP_CACHE.clear()
    monkeypatch.setattr(bpm, "synthesize_voice_speech", fake_tts)

    # Mock Gemini/Groq tool stream for KB vs Search vs Order Refusal
    async def mock_stream_kb(**_kw):
        yield {"type": "delta", "delta": "अपना गाँवबाज़ार स्थानीय दुकानों से सामान पहुँचाता है।"}
        yield {
            "type": "final",
            "provider": "gemini",
            "data": {"action": "conversation", "reply": "अपना गाँवबाज़ार स्थानीय दुकानों से सामान पहुँचाता है।", "tool_names": ["get_platform_info"], "detected_language": "hi"},
            "ui_events": [],
        }

    async def mock_stream_search(**_kw):
        yield {"type": "status", "status": "searching", "kind": "search_filler", "tool": "search_products"}
        yield {"type": "delta", "delta": "चक्की आटा 1 kg ₹45 में उपलब्ध है।"}
        yield {
            "type": "final",
            "provider": "gemini",
            "data": {"action": "conversation", "reply": "चक्की आटा 1 kg ₹45 में उपलब्ध है।", "tool_names": ["search_products"], "detected_language": "hi"},
            "ui_events": [{"type": "product_cards", "products": [{"id": "p1", "name_en": "Chakki Atta"}]}],
        }

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        headers = await issue_and_verify_test_token(client, "9912345703", "customer")

        # 1) KB FAQ -> ZERO filler
        monkeypatch.setattr("app.api.v1.ai.transcribe_audio_with_groq", _const_stt("अपना गाँवबाज़ार क्या है?", "hi"))
        monkeypatch.setattr("app.api.v1.ai.stream_conversational_with_failover", mock_stream_kb)
        r_kb = await client.post("/api/v1/ai/voice-turn/stream", files={"file": ("s.wav", b"RIFF1234WAVE", "audio/wav")}, data={"preferred_language": "auto", "preferred_voice": "male"}, headers=headers)
        evs_kb = _parse_sse(r_kb.text)
        assert not any(e.get("type") == "status" and e.get("status") == "searching" for e in evs_kb)
        assert [e for e in evs_kb if e.get("type") == "final"][-1]["waterfall"]["filler_event_emitted"] is False

        # 2) Place-order refusal -> ZERO filler + open_cart
        monkeypatch.setattr("app.api.v1.ai.transcribe_audio_with_groq", _const_stt("अरे अभी ऑर्डर कर दो", "hi"))
        r_ord = await client.post("/api/v1/ai/voice-turn/stream", files={"file": ("s.wav", b"RIFF1234WAVE", "audio/wav")}, data={"preferred_language": "auto", "preferred_voice": "male"}, headers=headers)
        evs_ord = _parse_sse(r_ord.text)
        assert not any(e.get("type") == "status" and e.get("status") == "searching" for e in evs_ord)
        f_ord = [e for e in evs_ord if e.get("type") == "final"][-1]
        assert f_ord["action"] == "open_cart"
        assert f_ord["fast_lane"] is True

        # 3) Real DB search -> MUST emit status: searching
        monkeypatch.setattr("app.api.v1.ai.transcribe_audio_with_groq", _const_stt("1 kg atta", "en"))
        monkeypatch.setattr("app.api.v1.ai.stream_conversational_with_failover", mock_stream_search)
        r_srch = await client.post("/api/v1/ai/voice-turn/stream", files={"file": ("s.wav", b"RIFF1234WAVE", "audio/wav")}, data={"preferred_language": "auto", "preferred_voice": "male"}, headers=headers)
        evs_srch = _parse_sse(r_srch.text)
        assert any(e.get("type") == "status" and e.get("status") == "searching" and e.get("tool") == "search_products" for e in evs_srch)
        assert [e for e in evs_srch if e.get("type") == "final"][-1]["waterfall"]["filler_event_emitted"] is True

    # Confirm NO place_order/checkout tools exist
    tool_names = {t["name"] for t in get_tool_declarations_for_gemini()}
    assert tool_names.isdisjoint(FORBIDDEN_PAYMENT_TOOLS)
    assert "get_order_status" in bpm.REAL_SEARCH_FILLER_TOOLS
    assert "get_platform_info" not in bpm.REAL_SEARCH_FILLER_TOOLS
    assert "check_catalog_facets" not in bpm.REAL_SEARCH_FILLER_TOOLS


def _const_stt(text: str, lang: str):
    async def _fn(**_kw):
        return {"ok": True, "text": text, "detected_language": lang, "provider": "groq_whisper", "stt_ms": 110}
    return _fn


@pytest.mark.asyncio
async def test_atta_search_returns_zero_apparel_or_cabbage():
    expanded = set(_expand_query_tokens("1 kg atta"))
    assert "dupatta" not in expanded
    assert "kurta" not in expanded
    assert "fashion" not in expanded
    assert "cabbage" not in expanded

    async with AsyncSessionLocal() as db:
        db.add(User(id="vnd_atta_t", phone="9912300099", name="V", role="vendor", is_active=True))
        db.add(
            Store(
                id="st_atta_t",
                owner_id="vnd_atta_t",
                owner_name="Test Owner",
                shop_name="Test Kirana",
                category="Grocery",
                village="Minapur",
                latitude=26.32,
                longitude=85.26,
                is_approved=True,
                is_online=True,
            )
        )
        items = [
            ("gc_atta_1", "Chakki Atta", "चक्की आटा", "Grocery", "Atta & Flours", "1 kg", 45.0),
            ("gc_atta_2", "Shakti Bhog Makki Atta", "मक्की आटा", "Grocery", "Atta & Flours", "1 kg", 54.0),
            ("gc_atta_3", "Aashirvaad Chakki Atta", "आशीर्वाद चक्की आटा", "Grocery", "Atta & Flours", "5 kg", 232.0),
            ("gc_kurta_k", "Kids Kurta Pajama Set", "बच्चों का कुर्ता पैजामा", "Fashion", "Kids Wear", "1 set", 442.0),
            ("gc_cabb", "Patta Gobhi", "पत्ता गोभी", "Vegetables", "Fresh Vegetables", "1 kg", 30.0),
        ]
        for gid, ne, nh, cat, sub, unit, pr in items:
            db.add(
                GlobalCatalogItem(
                    id=gid,
                    name_en=ne,
                    name_hi=nh,
                    category=cat,
                    subcategory=sub,
                    default_unit=unit,
                    suggested_mrp=pr,
                    image_url=f"/product-images/{gid}.jpg",
                )
            )
            db.add(
                StoreProduct(
                    id=f"sp_{gid}",
                    store_id="st_atta_t",
                    global_product_id=gid,
                    custom_name_en=ne,
                    custom_name_hi=nh,
                    category=cat,
                    subcategory=sub,
                    unit=unit,
                    price=pr,
                    customer_price=pr,
                    mrp=pr,
                    stock_quantity=20,
                    in_stock=True,
                    approval_status="APPROVED",
                    image_url=f"/product-images/{gid}.jpg",
                )
            )
        await db.commit()

        ctx = BoloToolContext(user_payload={"sub": "u_test", "role": "customer"}, latitude=26.32, longitude=85.26)
        res = await execute_bolo_tool(name="search_products", args={"query": "1 kg atta"}, ctx=ctx, db=db)
        returned = res["products"]
        assert len(returned) == 3
        assert all(p["category"] == "Grocery" for p in returned)
        assert all("kurta" not in p["name_en"].lower() for p in returned)
        assert all("gobhi" not in p["name_en"].lower() for p in returned)


@pytest.mark.asyncio
async def test_voice_preview_honors_explicit_lang_for_all_4_personas(monkeypatch):
    monkeypatch.setenv("BOLO_TTS_PROVIDER", "sarvam")
    monkeypatch.setenv("SARVAM_API_KEY", "test-sarvam-key")
    bpm._VOICE_PREVIEW_CACHE.clear()
    bpm._VOICE_SPEECH_CACHE.clear()
    seen_payloads = []

    class _FakeResp:
        status_code = 200
        text = ""

        def json(self):
            return {"audios": [base64.b64encode(b"ID3" + b"\x11" * 160).decode("ascii")]}

    class _FakeClient:
        async def post(self, url, headers=None, json=None):
            seen_payloads.append(dict(json or {}))
            return _FakeResp()

    monkeypatch.setattr("app.services.bolo_voice_providers.get_shared_bolo_http_client", lambda: _FakeClient())

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        headers = await issue_and_verify_test_token(client, "9912345704", "customer")
        expected = [
            ("male", "en", "shubh_enhi_ads", "en-IN"),
            ("male", "hi", "shubh_hi_ecomm", "hi-IN"),
            ("female", "en", "simran_en_customer", "en-IN"),
            ("female", "hi", "simran_hi_conversation", "hi-IN"),
        ]
        for gender, lang, exp_speaker, exp_bcp47 in expected:
            r = await client.get(f"/api/v1/ai/voice-preview?voice={gender}&lang={lang}", headers=headers)
            assert r.status_code == 200
            assert r.headers.get("content-type", "").startswith("audio/mpeg")
            assert r.headers.get("x-bolo-voice-engine") == "sarvam"
            assert r.headers.get("x-bolo-voice-name") == exp_speaker
            assert r.headers.get("x-bolo-voice-lang") == exp_bcp47
            assert len(r.content) > 100

    assert [(p["speaker"], p["language_code"]) for p in seen_payloads] == [
        ("shubh_enhi_ads", "en-IN"),
        ("shubh_hi_ecomm", "hi-IN"),
        ("simran_en_customer", "en-IN"),
        ("simran_hi_conversation", "hi-IN"),
    ]
