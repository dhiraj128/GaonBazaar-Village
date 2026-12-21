import base64
import json
import pytest
from httpx import ASGITransport, AsyncClient

from app.db.session import AsyncSessionLocal, build_async_engine_kwargs
from app.main import app
from app.models.base import GlobalCatalogItem, Store, StoreProduct, User
from app.services import bolo_provider_manager as bpm
from app.services.bolo_tools import (
    BoloToolContext,
    execute_bolo_tool,
    has_explicit_add_command,
    normalize_whisper_shopping_text,
    reset_bolo_inventory_cache,
)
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


async def _seed_v3_store_and_items():
    reset_bolo_inventory_cache()
    async with AsyncSessionLocal() as db:
        db.add(User(id="vnd_v3", phone="9912300300", name="V3 Owner", role="vendor", is_active=True))
        db.add(
            Store(
                id="st_v3",
                owner_id="vnd_v3",
                owner_name="V3 Owner",
                shop_name="V3 Kirana",
                category="Grocery",
                village="Minapur",
                latitude=26.32,
                longitude=85.26,
                is_approved=True,
                is_online=True,
            )
        )
        items = [
            ("gc_v3_atta_1k", "Chakki Atta", "चक्की आटा", "Grocery", "Atta & Flours", "1 kg", 45.0, 20, True),
            ("gc_v3_atta_5k", "Aashirvaad Chakki Atta", "आशीर्वाद चक्की आटा", "Grocery", "Atta & Flours", "5 kg", 232.0, 15, True),
            ("gc_v3_tomato", "Tomato", "टमाटर", "Vegetables", "Fresh Vegetables", "1 kg", 30.0, 25, True),
            ("gc_v3_onion", "Onion", "प्याज", "Vegetables", "Fresh Vegetables", "1 kg", 36.0, 25, True),
            ("gc_v3_potato", "Potato", "आलू", "Vegetables", "Fresh Vegetables", "1 kg", 28.0, 25, True),
            ("gc_v3_rice", "Basmati Rice", "बासमती चावल", "Grocery", "Rice", "1 kg", 95.0, 20, True),
            ("gc_v3_sugar", "Sugar", "चीनी", "Grocery", "Sugar & Salt", "1 kg", 46.0, 20, True),
            ("gc_v3_salt", "Tata Salt", "टाटा नमक", "Grocery", "Sugar & Salt", "1 kg", 28.0, 20, True),
            ("gc_v3_milk", "Milk", "दूध", "Dairy", "Milk", "1 L", 60.0, 20, True),
            ("gc_v3_dal", "Toor Dal", "अरहर दाल", "Grocery", "Pulses", "1 kg", 140.0, 15, True),
            ("gc_v3_oil", "Mustard Oil", "सरसों तेल", "Grocery", "Cooking Oil", "1 L", 165.0, 15, True),
            ("gc_v3_tea", "Assam Tea", "चाय पत्ती", "Grocery", "Tea", "250 g", 110.0, 15, True),
            ("gc_v3_oos", "Rare Saffron", "केसर", "Grocery", "Spices", "1 g", 350.0, 0, False),
            ("gc_v3_sh_m", "Men Cotton Shirt", "पुरुष शर्ट", "Fashion", "Men Wear", "L", 599.0, 10, True),
            ("gc_v3_sh_w", "Women Kurti Shirt", "महिला कुर्ती", "Fashion", "Women Wear", "M", 699.0, 10, True),
            ("gc_v3_sh_k", "Kids Printed Shirt", "बच्चों की शर्ट", "Fashion", "Kids Wear", "S", 399.0, 10, True),
        ]
        for gid, ne, nh, cat, sub, unit, pr, stk, in_stk in items:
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
                    store_id="st_v3",
                    global_product_id=gid,
                    custom_name_en=ne,
                    custom_name_hi=nh,
                    category=cat,
                    subcategory=sub,
                    unit=unit,
                    price=pr,
                    customer_price=pr,
                    mrp=pr,
                    stock_quantity=stk,
                    in_stock=in_stk,
                    approval_status="APPROVED",
                    image_url=f"/product-images/{gid}.jpg",
                )
            )
        await db.commit()


def test_supavisor_pool_settings_disable_pre_ping_to_avoid_interface_error():
    kwargs = build_async_engine_kwargs(
        "postgresql+asyncpg://postgres.abc:pw@aws-0-ap-south-1.pooler.supabase.com:6543/postgres",
    )
    assert kwargs.get("pool_pre_ping") is False
    assert kwargs.get("pool_recycle") == 180
    assert kwargs.get("pool_reset_on_return") == "rollback"
    ca = kwargs.get("connect_args") or {}
    assert ca.get("statement_cache_size") == 0
    assert ca.get("prepared_statement_cache_size") == 0


@pytest.mark.asyncio
async def test_gemini_503_groq_failover_tool_call_zero_detached_error(monkeypatch):
    await _seed_v3_store_and_items()
    monkeypatch.setattr(bpm.settings, "BOLO_GEMINI_API_KEY", "test-gemini-key")
    monkeypatch.setattr(bpm.settings, "BOLO_GROQ_API_KEY", "test-groq-key")
    monkeypatch.setattr(bpm.settings, "BOLO_ALLOW_BILLED_KEY", False)
    monkeypatch.setattr(bpm, "is_provider_in_cooldown", lambda _name: False)

    class _FakeResp:
        def __init__(self, status_code: int, payload: dict):
            self.status_code = status_code
            self._payload = payload
            self.text = json.dumps(payload)

        def json(self):
            return self._payload

    groq_round = 0

    class _FakeHttpClient:
        async def post(self, url: str, headers=None, json=None, params=None):
            nonlocal groq_round
            if "generativelanguage.googleapis.com" in url:
                return _FakeResp(503, {"error": {"code": 503, "message": "Overloaded"}})
            if "api.groq.com" in url:
                groq_round += 1
                if groq_round == 1:
                    return _FakeResp(200, {
                        "choices": [{
                            "message": {
                                "role": "assistant",
                                "content": "",
                                "tool_calls": [{
                                    "id": "call_1",
                                    "type": "function",
                                    "function": {
                                        "name": "search_products",
                                        "arguments": '{"query":"atta","pack_size":"1 kg"}',
                                    },
                                }],
                            }
                        }]
                    })
                return _FakeResp(200, {
                    "choices": [{
                        "message": {
                            "role": "assistant",
                            "content": "Chakki Atta 1 kg ₹45 mein available hai. Kya add kar doon?",
                        }
                    }]
                })
            raise AssertionError(f"Unexpected URL: {url}")

    monkeypatch.setattr(bpm, "get_shared_bolo_http_client", lambda: _FakeHttpClient())

    async with AsyncSessionLocal() as db:
        events = []
        async for ev in bpm.stream_conversational_with_failover(
            query="1 kg atta chahiye",
            turn_type="user",
            preferred_language="auto",
            voice_gender="female",
            history=[],
            cart_items=[],
            active_search=None,
            user_payload={"sub": "u_failover", "role": "customer"},
            latitude=26.32,
            longitude=85.26,
            db=db,
            db_factory=AsyncSessionLocal,
        ):
            events.append(ev)

    final = [e for e in events if e.get("type") == "final"][-1]
    assert final["provider"] == "groq"
    assert "₹45" in final["data"]["reply"]
    assert any(u.get("type") == "product_cards" for u in final["ui_events"])
    assert isinstance(final["data"].get("session_state"), dict)
    assert len(final["data"]["session_state"].get("last_shown_products") or []) >= 1


@pytest.mark.asyncio
async def test_10_item_memory_selective_and_batch_add():
    await _seed_v3_store_and_items()
    ten_queries = [
        "Tomato", "Onion", "Potato", "Basmati Rice", "Sugar",
        "Tata Salt", "Milk", "Toor Dal", "Mustard Oil", "Assam Tea",
    ]
    saved_state = None
    async with AsyncSessionLocal() as db:
        for q in ten_queries:
            ctx = BoloToolContext(
                user_payload={"sub": "u_mem", "role": "customer"},
                latitude=26.32,
                longitude=85.26,
                session_state=saved_state,
                latest_user_query=f"{q} chahiye",
            )
            res = await execute_bolo_tool(name="search_products", args={"query": q}, ctx=ctx, db=db)
            assert res["count"] >= 1
            saved_state = ctx.export_session_state()

        assert len(saved_state["shopping_list"]) == 10

        # Selective add: "sirf pyaaz add karo"
        ctx_sel = BoloToolContext(
            user_payload={"sub": "u_mem", "role": "customer"},
            latitude=26.32,
            longitude=85.26,
            session_state=saved_state,
            latest_user_query="sirf pyaaz add karo",
        )
        r_sel = await execute_bolo_tool(
            name="add_multiple_to_cart",
            args={"items": ["Onion"]},
            ctx=ctx_sel,
            db=db,
        )
        assert r_sel["status"] == "added"
        assert r_sel["added_count"] == 1
        assert r_sel["added"][0]["name"] == "Onion"
        saved_state = ctx_sel.export_session_state()
        cart_after_sel = ctx_sel.cart_items

        # Batch add remaining 9: "sab cart mein daal do"
        ctx_all = BoloToolContext(
            user_payload={"sub": "u_mem", "role": "customer"},
            latitude=26.32,
            longitude=85.26,
            cart_items=cart_after_sel,
            session_state=saved_state,
            latest_user_query="sab cart mein daal do",
        )
        r_all = await execute_bolo_tool(
            name="add_multiple_to_cart",
            args={"items": ["all"]},
            ctx=ctx_all,
            db=db,
        )
        assert r_all["status"] == "added"
        assert r_all["added_count"] == 9
        assert len(ctx_all.cart_items) == 10
        assert any(ev.get("type") == "cart_updated" and ev.get("operation") == "batch_add" for ev in ctx_all.ui_events)


@pytest.mark.asyncio
async def test_whisper_atta_typo_show_only_no_auto_add_and_no_5kg_sub():
    await _seed_v3_store_and_items()
    norm = normalize_whisper_shopping_text("मेरेको एक केज़े, आटा चाई")
    assert "1 kg" in norm
    assert "chahiye" in norm
    assert has_explicit_add_command("मेरेको एक केज़े, आटा चाई", has_pending_context=False) is False

    async with AsyncSessionLocal() as db:
        ctx = BoloToolContext(
            user_payload={"sub": "u_atta", "role": "customer"},
            latitude=26.32,
            longitude=85.26,
            latest_user_query=norm,
        )
        sr = await execute_bolo_tool(name="search_products", args={"query": "आटा", "pack_size": "1 kg"}, ctx=ctx, db=db)
        assert sr["count"] >= 2
        assert sr["exact_pack_available"] is True
        assert sr["products"][0]["unit"] == "1 kg"
        assert sr["products"][0]["index"] == 1

        # Bare 'chahiye' turn must NEVER auto-add even if LLM calls add_to_cart!
        blocked = await execute_bolo_tool(
            name="add_to_cart",
            args={"product_id_or_name": "#1", "pack_size": "1 kg"},
            ctx=ctx,
            db=db,
        )
        assert blocked["status"] == "needs_confirmation"
        assert blocked["added"] is False
        assert len(ctx.cart_items) == 0

        # Explicit 1 kg add must NEVER silently substitute 5 kg pack!
        ctx_sub = BoloToolContext(
            user_payload={"sub": "u_atta", "role": "customer"},
            latitude=26.32,
            longitude=85.26,
            session_state=ctx.export_session_state(),
            latest_user_query="1 kg atta add karo",
        )
        mismatch = await execute_bolo_tool(
            name="add_to_cart",
            args={"product_id_or_name": "sp_gc_v3_atta_5k", "pack_size": "1 kg"},
            ctx=ctx_sub,
            db=db,
        )
        assert mismatch["status"] == "pack_mismatch"
        assert mismatch["added"] is False
        assert len(ctx_sub.cart_items) == 0

        # Explicit ordinal add adds ONLY 1 kg with strict cart payload + zero full-catalog reload!
        ctx_add = BoloToolContext(
            user_payload={"sub": "u_atta", "role": "customer"},
            latitude=26.32,
            longitude=85.26,
            session_state=ctx.export_session_state(),
            latest_user_query="पहला वाला जोड़ दो",
        )
        reset_bolo_inventory_cache()

        async def _forbid_full_reload(_db):
            raise AssertionError("add_to_cart must NOT trigger _load_serviceable_inventory!")

        ctx_add._load_serviceable_inventory = _forbid_full_reload  # type: ignore[method-assign]
        added = await execute_bolo_tool(
            name="add_to_cart",
            args={"product_id_or_name": "#1"},
            ctx=ctx_add,
            db=db,
        )
        assert added["status"] == "added"
        assert added["pack_size"] == "1 kg"
        assert added["unit_price"] == 45.0
        assert added["cart"]["subtotal"] == 45.0
        assert added["cart_total"] == added["cart"]["total_amount"]
        assert added["cart_total"] >= 45.0
        assert added["cart_item_id"].startswith("st_v3:sp_gc_v3_atta_1k:")
        assert any(ev.get("type") == "cart_updated" for ev in ctx_add.ui_events)


@pytest.mark.asyncio
async def test_failed_add_blocks_false_claim_and_oos_emits_no_cart_event():
    await _seed_v3_store_and_items()
    async with AsyncSessionLocal() as db:
        ctx = BoloToolContext(
            user_payload={"sub": "u_oos", "role": "customer"},
            latitude=26.32,
            longitude=85.26,
            latest_user_query="Rare Saffron add karo",
        )
        res = await execute_bolo_tool(
            name="add_to_cart",
            args={"product_id_or_name": "sp_gc_v3_oos"},
            ctx=ctx,
            db=db,
        )
        assert res["status"] == "out_of_stock"
        assert res["added"] is False
        assert not any(ev.get("type") in ("cart_mutation", "cart_updated") for ev in ctx.ui_events)

    guarded_hi = bpm._guard_false_cart_claim(
        "मैंने केसर cart में जोड़ दिया है।",
        add_succeeded=False,
        last_add_error="out of stock",
        lang="hi",
    )
    assert "जोड़ दिया" not in guarded_hi

    guarded_en = bpm._guard_false_cart_claim(
        "I have added Rare Saffron to your cart!",
        add_succeeded=False,
        last_add_error="out of stock",
        lang="en",
    )
    assert "added" not in guarded_en.lower() or "could not" in guarded_en.lower() or "couldn't" in guarded_en.lower() or "not" in guarded_en.lower()

    kept = bpm._guard_false_cart_claim(
        "Added Chakki Atta 1 kg to your cart.",
        add_succeeded=True,
        last_add_error="",
        lang="en",
    )
    assert kept == "Added Chakki Atta 1 kg to your cart."


@pytest.mark.asyncio
async def test_anti_loop_already_asked_slots_prevents_second_interrogation():
    await _seed_v3_store_and_items()
    async with AsyncSessionLocal() as db:
        ctx1 = BoloToolContext(
            user_payload={"sub": "u_loop", "role": "customer"},
            latitude=26.32,
            longitude=85.26,
            latest_user_query="shirt chahiye",
        )
        r1 = await execute_bolo_tool(name="search_products", args={"query": "shirt"}, ctx=ctx1, db=db)
        assert r1.get("needs_clarification") is True
        saved = ctx1.export_session_state()
        assert "fashion_audience" in saved["already_asked_slots"]

        ctx2 = BoloToolContext(
            user_payload={"sub": "u_loop", "role": "customer"},
            latitude=26.32,
            longitude=85.26,
            session_state=saved,
            latest_user_query="koi bhi shirt",
        )
        r2 = await execute_bolo_tool(name="search_products", args={"query": "shirt"}, ctx=ctx2, db=db)
        assert r2.get("needs_clarification") is not True
        assert r2["count"] >= 1


@pytest.mark.asyncio
async def test_halo_halo_fast_lane_zero_llm_zero_filler(monkeypatch):
    llm_called = False

    async def fail_llm(**_kw):
        nonlocal llm_called
        llm_called = True
        raise AssertionError("LLM must NOT run for 'Halo, halo'!")

    async def fake_tts(*, text: str, gender: str, language: str = "hi", force_language: bool = False):
        return {
            "available": True,
            "engine": "sarvam",
            "voice": "simran_en_customer",
            "lang_code": "en-IN",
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
    monkeypatch.setattr("app.api.v1.ai.stream_conversational_with_failover", fail_llm)
    monkeypatch.setattr(bpm, "synthesize_voice_speech", fake_tts)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        headers = await issue_and_verify_test_token(client, "9912345799", "customer")
        for spoken_text in ("Halo, halo", "helo", "हेल्लो"):
            async def fake_stt(**_kw):
                return {"ok": True, "text": spoken_text, "detected_language": "en", "provider": "groq_whisper", "stt_ms": 80}

            monkeypatch.setattr("app.api.v1.ai.transcribe_audio_with_groq", fake_stt)
            resp = await client.post(
                "/api/v1/ai/voice-turn/stream",
                files={"file": ("s.wav", b"RIFF1234WAVE", "audio/wav")},
                data={"preferred_language": "auto", "preferred_voice": "female", "voice_seconds": "1"},
                headers=headers,
            )
            assert resp.status_code == 200
            evs = _parse_sse(resp.text)
            assert not any(e.get("type") == "status" and e.get("status") == "searching" for e in evs)
            final = [e for e in evs if e.get("type") == "final"][-1]
            assert final["fast_lane"] is True
            assert final["waterfall"]["filler_event_emitted"] is False
            audio_evs = [e for e in evs if e.get("type") == "audio"]
            assert len(audio_evs) == 1 and len(base64.b64decode(audio_evs[0]["audio_b64"])) > 44
    assert not llm_called
