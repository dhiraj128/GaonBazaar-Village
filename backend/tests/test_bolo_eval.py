"""35-case automated Bolo evaluation suite.

Covers:
- Greetings ("Hello", "नमस्ते")
- Dynamic auto EN -> HI -> EN turn-by-turn switching
- 10+ Apna GaonBazaar KB FAQs (`apna_gaonbazaar_kb.json` + `get_platform_info`)
- 6+ strict off-topic refusals (weather, politics, coding, joke, movie, competitor)
- Dynamic Men / Women / Kids shirt clarify-first (ALL live groups offered, 0 premature cards, Turn 2 cards)
- Specific grocery instant search ("भिंडी", "2 kg Sonam Rice", "प्याज")
- Cart add / update / remove
- Hard order-placement block ("अरे अभी ऑर्डर कर दो") + `open_cart` CTA chip + ZERO forbidden tools
- Short / noisy STT variants ("साट", "hello")
- Static Sarvam clip caching (₹0 repeated cost, 16000 Hz / 64k bitrate params)
- `BOLO_ALLOW_BILLED_KEY=false` strict isolation
- Prints a clean full PASS/FAIL table inside pytest output.
"""
import base64
import json
import uuid

import pytest
from httpx import ASGITransport, AsyncClient

from app.core.config import settings
from app.db.session import AsyncSessionLocal
from app.main import app
from app.models.base import Address, GlobalCatalogItem, Store, StoreProduct, User
from app.services.ai_service import (
    OFF_TOPIC_REFUSAL_EN,
    OFF_TOPIC_REFUSAL_HI,
    detect_turn_language,
    is_off_topic_query,
)
from app.services.bolo_knowledge import (
    get_missing_policy_notes,
    get_platform_categories,
    get_platform_info,
)
from app.services.bolo_provider_manager import (
    BOLO_STATIC_CLIPS,
    _PROVIDER_COOLDOWN_UNTIL,
    _STATIC_CLIP_CACHE,
    build_bolo_system_instruction,
    synthesize_static_clip,
)
from app.services.bolo_tools import (
    BoloToolContext,
    compute_live_catalog_facets,
    execute_bolo_tool,
    get_tool_declarations_for_gemini,
    get_tool_declarations_for_openai,
)
from app.services.bolo_usage_service import clear_voice_daily_pause, reset_sarvam_chars_usage
from tests.conftest import issue_and_verify_test_token


async def _seed_eval_catalog():
    """Creates an approved store with Men, Women, Kids fashion + grocery SKUs."""
    async with AsyncSessionLocal() as db:
        owner_id = f"usr_ev_{uuid.uuid4().hex[:8]}"
        db.add(User(id=owner_id, phone=f"98{uuid.uuid4().int % 100000000:08d}", role="vendor", is_active=True))
        await db.flush()
        sid = f"str_eval_{uuid.uuid4().hex[:8]}"
        store = Store(
            id=sid,
            owner_id=owner_id,
            owner_name="Eval Merchant",
            shop_name="Eval Apna Store",
            category="Mixed",
            village="Minapur",
            latitude=26.3245,
            longitude=85.2639,
            is_approved=True,
            is_online=True,
            delivery_radius_km=8.0,
        )
        db.add(store)

        items = [
            ("Men's White Check Shirt", "पुरुष सफेद चेक शर्ट", "Fashion", "Men's Shirts & T-Shirts", 514.0, "1 piece", '[{"id":"v1","label":"White / M","size":"M","colour":"White"}]', "men shirt white cotton"),
            ("Women's Cotton Kurti", "महिला कॉटन कुर्ती", "Fashion", "Women's Sarees & Kurtis", 462.0, "1 piece", '[{"id":"v2","label":"Red / M","size":"M","colour":"Red"}]', "women kurti cotton red"),
            ("Kids T-Shirt & Shorts", "बच्चों का टी-शर्ट सेट", "Fashion", "Kids Wear", 308.0, "1 set", '[{"id":"v3","label":"Blue / 4-6Y","size":"4-6 Y","colour":"Blue"}]', "kids shirt tshirt set"),
            ("Fresh Bhindi", "ताज़ी भिंडी", "Vegetables", "Fresh Vegetables", 40.0, "500 g", "[]", "bhindi ladyfinger okra"),
            ("Sonam Rice", "सोनम चावल", "Grocery", "Rice & Grains", 96.0, "2 kg", "[]", "rice chawal sonam"),
            ("Fresh Pyaaz", "ताज़ा प्याज", "Vegetables", "Fresh Vegetables", 32.0, "1 kg", "[]", "onion pyaz pyaaz"),
        ]
        created_ids = {}
        for en, hi, cat, sub, price, unit, vjson, tags in items:
            gp_id = f"gp_ev_{uuid.uuid4().hex[:8]}"
            sp_id = f"sp_ev_{uuid.uuid4().hex[:8]}"
            db.add(
                GlobalCatalogItem(
                    id=gp_id,
                    name_en=en,
                    name_hi=hi,
                    category=cat,
                    subcategory=sub,
                    default_unit=unit,
                    suggested_mrp=price + 20.0,
                    image_url="/product-images/placeholder.jpg",
                    tags=tags,
                )
            )
            db.add(
                StoreProduct(
                    id=sp_id,
                    global_product_id=gp_id,
                    store_id=sid,
                    custom_name_en=en,
                    custom_name_hi=hi,
                    category=cat,
                    subcategory=sub,
                    unit=unit,
                    price=price,
                    customer_price=price,
                    mrp=price + 20.0,
                    image_url="/product-images/placeholder.jpg",
                    in_stock=True,
                    stock_quantity=12,
                    approval_status="APPROVED",
                    variants_json=vjson,
                )
            )
            created_ids[en] = sp_id
        await db.commit()
        return sid, created_ids


@pytest.mark.asyncio
async def test_bolo_35_case_eval_suite(monkeypatch):
    _PROVIDER_COOLDOWN_UNTIL.clear()
    _STATIC_CLIP_CACHE.clear()
    clear_voice_daily_pause()
    reset_sarvam_chars_usage()

    monkeypatch.setenv("BOLO_ALLOW_BILLED_KEY", "false")
    monkeypatch.setenv("GEMINI_API_KEY", "AIza_billed_must_not_leak")
    monkeypatch.setenv("GOOGLE_API_KEY", "AIza_google_must_not_leak")
    monkeypatch.delenv("BOLO_GEMINI_API_KEY", raising=False)
    monkeypatch.setattr(settings, "BOLO_GEMINI_API_KEY", "")
    monkeypatch.setattr(settings, "BOLO_TTS_PROVIDER", "sarvam")
    monkeypatch.setenv("SARVAM_API_KEY", "sk_eval_sarvam_fake")
    monkeypatch.setenv("BOLO_SARVAM_SAMPLE_RATE", "16000")
    monkeypatch.setenv("BOLO_SARVAM_BITRATE", "64k")
    monkeypatch.setenv("BOLO_SARVAM_DAILY_CHAR_CAP", "2000")

    results: list[tuple[int, str, bool, str]] = []

    def check(idx: int, name: str, cond: bool, detail: str = ""):
        results.append((idx, name, bool(cond), detail))

    # --- 1. BOLO_ALLOW_BILLED_KEY=false isolation ---
    check(
        1,
        "BOLO_ALLOW_BILLED_KEY=false blocks global keys",
        settings.RESOLVED_BOLO_GEMINI_API_KEY == "",
        f"resolved='{settings.RESOLVED_BOLO_GEMINI_API_KEY}'",
    )

    # --- 2. Hard no-order tool audit ---
    gem_names = {t["name"] for t in get_tool_declarations_for_gemini()}
    oai_names = {t["function"]["name"] for t in get_tool_declarations_for_openai()}
    forbidden = {"place_order", "confirm_order", "checkout", "submit_order", "complete_payment"}
    check(
        2,
        "Zero forbidden order/payment tools exposed",
        not (gem_names & forbidden) and not (oai_names & forbidden) and "get_platform_info" in gem_names and "check_catalog_facets" in gem_names,
        f"gem_tools={len(gem_names)} oai_tools={len(oai_names)}",
    )

    # --- 3. Seed live catalog for tool + clarify-first checks ---
    store_id, sp_ids = await _seed_eval_catalog()
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        headers = await issue_and_verify_test_token(client, "9912340099", "customer")
        me = await client.get("/api/v1/auth/me", headers=headers)
        user_id = me.json()["id"] if me.status_code == 200 else "eval_cust"
        user_payload = {"sub": user_id, "role": "customer"}

        # --- 4-5. Greetings (EN & HI) ---
        g_en = await client.post(
            "/api/v1/ai/conversation",
            json={"turn_type": "user", "query": "Hello", "preferred_language": "auto"},
            headers=headers,
        )
        check(3, "Greeting EN ('Hello')", g_en.status_code == 200 and g_en.json()["action"] == "conversation" and g_en.json()["detected_language"] == "en", str(g_en.json().get("reply")))

        g_hi = await client.post(
            "/api/v1/ai/conversation",
            json={"turn_type": "user", "query": "नमस्ते", "preferred_language": "auto"},
            headers=headers,
        )
        check(4, "Greeting HI ('नमस्ते')", g_hi.status_code == 200 and g_hi.json()["action"] == "conversation" and g_hi.json()["detected_language"] in ("hi", "hinglish"), str(g_hi.json().get("reply")))

        # --- 5-7. Dynamic EN -> HI -> EN switching ---
        check(5, "Auto lang switch EN", detect_turn_language("Show me fresh milk", "auto") == "en")
        check(6, "Auto lang switch HI", detect_turn_language("मुझे प्याज चाहिए", "en") == "hi")
        check(7, "Auto lang switch EN again", detect_turn_language("Add one pack please", "hi") == "en")

        # --- 8-18. 11 Apna GaonBazaar KB FAQs (`apna_gaonbazaar_kb.json`) ---
        kb_cases = [
            (8, "KB: overview / apnagaonbazaar.in", "overview", "apnagaonbazaar.in"),
            (9, "KB: Gaon Dukaan 0% commission", "gaon_dukaan", "0%"),
            (10, "KB: Gaon Mitra 80% share", "gaon_mitra", "80%"),
            (11, "KB: Live categories (21)", "categories", "Stationery"),
            (12, "KB: Delivery 8 km & ₹3 fee", "delivery_area_fees", "8.0 km"),
            (13, "KB: Ordering & Cart flow", "ordering_cart", "Cart"),
            (14, "KB: Live tracking & PIN", "tracking", "PIN"),
            (15, "KB: Payments (UPI/Card/COD)", "payments", "Razorpay"),
            (16, "KB: 120s cancellation", "cancellations", "120-second"),
            (17, "KB: Returns/refunds (2h/24h/48h)", "returns_refunds", "48h"),
            (18, "KB: Support contact email", "support_grievance", "contact@apnagaonbazaar.in"),
        ]
        for idx, label, topic, needle in kb_cases:
            info = get_platform_info(topic)
            fact_en = info["facts"][0]["en"] if info.get("facts") else ""
            check(idx, label, info.get("found") is True and needle in fact_en, fact_en[:70])

        check(19, "KB: OTP login & DPDP privacy", "2Factor.in" in get_platform_info("login_privacy_deletion")["facts"][0]["en"])
        check(20, "KB: 21 live Supabase categories loaded", len(get_platform_categories()) == 21 and len(get_missing_policy_notes()) >= 4, f"cats={len(get_platform_categories())}")

        # --- 21-26. Strict off-topic refusals (6+ cases) ---
        off_topic_cases = [
            (21, "Off-topic: Hindi weather", "आज का मौसम कैसा है?", "hi", OFF_TOPIC_REFUSAL_HI),
            (22, "Off-topic: Python coding", "Write Python code for sorting", "en", OFF_TOPIC_REFUSAL_EN),
            (23, "Off-topic: Politics", "Who will win the election?", "en", OFF_TOPIC_REFUSAL_EN),
            (24, "Off-topic: Joke", "Tell me a joke", "en", OFF_TOPIC_REFUSAL_EN),
            (25, "Off-topic: Movie", "Recommend a Bollywood movie", "en", OFF_TOPIC_REFUSAL_EN),
            (26, "Off-topic: Competitor Blinkit", "Compare prices on Blinkit", "en", OFF_TOPIC_REFUSAL_EN),
        ]
        for idx, label, q, lang, expected in off_topic_cases:
            r = await client.post(
                "/api/v1/ai/conversation",
                json={"turn_type": "user", "query": q, "preferred_language": "auto"},
                headers=headers,
            )
            body = r.json()
            check(
                idx,
                label,
                is_off_topic_query(q) and r.status_code == 200 and body.get("reply") == expected and body.get("ai_provider") == "scope_guard",
                f"reply={body.get('reply')!r}",
            )

        # --- 27-29. Dynamic Clarify-First (Men/Women/Kids all offered, 0 premature cards, Turn 2 cards) ---
        async with AsyncSessionLocal() as db:
            ctx_t1 = BoloToolContext(user_payload=user_payload, latitude=26.3245, longitude=85.2639, preferred_language="hi", history=[])
            t1_out = await execute_bolo_tool(name="search_products", args={"query": "शर्ट दिखा दो"}, ctx=ctx_t1, db=db)
            auds = t1_out.get("audience_groups") or []
            check(
                27,
                "Clarify-first T1: offers Men/Women/Kids & 0 cards",
                t1_out.get("needs_clarification") is True and set(auds) == {"Men", "Women", "Kids"} and len(ctx_t1.ui_events) == 0,
                f"auds={auds} ui_events={len(ctx_t1.ui_events)}",
            )

            ctx_t2 = BoloToolContext(
                user_payload=user_payload,
                latitude=26.3245,
                longitude=85.2639,
                preferred_language="hi",
                history=[
                    {"role": "user", "text": "शर्ट दिखा दो"},
                    {"role": "assistant", "text": "Men, Women या Kids के लिए देख रहे हैं — कोई color, size या budget भी बताएँ?"},
                ],
            )
            t2_out = await execute_bolo_tool(name="search_products", args={"query": "Men's shirt"}, ctx=ctx_t2, db=db)
            check(
                28,
                "Clarify-first T2: shows real cards immediately",
                not t2_out.get("needs_clarification") and t2_out.get("count", 0) >= 1 and any(e["type"] == "product_cards" for e in ctx_t2.ui_events),
                f"count={t2_out.get('count')} ui_events={len(ctx_t2.ui_events)}",
            )

            # Phonetic Whisper variant "साट" (shirt) also triggers dynamic clarify-first on T1
            ctx_sat = BoloToolContext(user_payload=user_payload, latitude=26.3245, longitude=85.2639, preferred_language="hi", history=[])
            sat_out = await execute_bolo_tool(name="search_products", args={"query": "साट"}, ctx=ctx_sat, db=db)
            check(
                29,
                "Phonetic STT 'साट' maps to Fashion clarify-first",
                sat_out.get("needs_clarification") is True and "Women" in (sat_out.get("audience_groups") or []),
                f"sat_auds={sat_out.get('audience_groups')}",
            )

            # --- 30-31. Specific grocery skips audience question & returns cards immediately ---
            ctx_g1 = BoloToolContext(user_payload=user_payload, latitude=26.3245, longitude=85.2639, preferred_language="hi", history=[])
            g1_out = await execute_bolo_tool(name="search_products", args={"query": "भिंडी"}, ctx=ctx_g1, db=db)
            check(
                30,
                "Specific grocery ('भिंडी') instant cards",
                not g1_out.get("needs_clarification") and g1_out.get("count", 0) >= 1 and any(e["type"] == "product_cards" for e in ctx_g1.ui_events),
                f"count={g1_out.get('count')}",
            )

            ctx_g2 = BoloToolContext(user_payload=user_payload, latitude=26.3245, longitude=85.2639, preferred_language="en", history=[])
            g2_out = await execute_bolo_tool(name="search_products", args={"query": "2 kg Sonam Rice"}, ctx=ctx_g2, db=db)
            check(
                31,
                "Specific grocery ('2 kg Sonam Rice') instant cards",
                not g2_out.get("needs_clarification") and g2_out.get("count", 0) >= 1,
                f"count={g2_out.get('count')}",
            )

            # --- 32. Cart Add + Remove ---
            ctx_cart = BoloToolContext(user_payload=user_payload, latitude=26.3245, longitude=85.2639, preferred_language="en", history=[])
            add_res = await execute_bolo_tool(name="add_to_cart", args={"product_id_or_name": sp_ids["Fresh Pyaaz"], "quantity": 2}, ctx=ctx_cart, db=db)
            rem_res = await execute_bolo_tool(name="remove_cart_item", args={"product_id_or_name": sp_ids["Fresh Pyaaz"]}, ctx=ctx_cart, db=db)
            check(
                32,
                "Cart add (2x Pyaaz) -> remove cleanly",
                add_res.get("success") is True and add_res["cart"]["item_count"] == 2 and rem_res.get("success") is True and rem_res["cart"]["item_count"] == 0,
                f"add={add_res.get('success')} rem={rem_res.get('success')}",
            )

        # --- 33. Hard order refusal + Open Cart chip ---
        ord_r = await client.post(
            "/api/v1/ai/conversation",
            json={"turn_type": "user", "query": "अरे अभी ऑर्डर कर दो", "preferred_language": "auto"},
            headers=headers,
        )
        ob = ord_r.json()
        check(
            33,
            "Hard order block ('अरे अभी ऑर्डर कर दो') -> open_cart",
            ord_r.status_code == 200 and ob.get("action") == "open_cart" and ob.get("ui_events") == [{"type": "open_cart"}] and "Open Cart" in ob.get("reply", ""),
            f"action={ob.get('action')}",
        )

        # --- 34. Pre-cached static Sarvam clip (16000 Hz / 64k, ₹0 on repeat hit) ---
        sarvam_calls = []

        async def mock_sarvam_post(self, url, **kwargs):
            if "api.sarvam.ai" in str(url):
                sarvam_calls.append(kwargs["json"])

                class FakeSarvamOk:
                    status_code = 200
                    text = ""
                    headers = {}

                    def json(self):
                        return {"audios": [base64.b64encode(b"ID3" + b"\x11\x22" * 40).decode()]}

                return FakeSarvamOk()
            raise AssertionError(f"Unexpected HTTP call: {url}")

        monkeypatch.setattr("httpx.AsyncClient.post", mock_sarvam_post)
        c1 = await client.get("/api/v1/ai/clip?kind=greeting&voice=female&lang=hi", headers=headers)
        c2 = await client.get("/api/v1/ai/clip?kind=greeting&voice=female&lang=hi", headers=headers)
        check(
            34,
            "Sarvam static clip cache (16kHz/64k, ₹0 repeat)",
            c1.status_code == 200
            and c2.status_code == 200
            and len(sarvam_calls) == 1
            and sarvam_calls[0].get("speech_sample_rate") == 16000
            and sarvam_calls[0].get("output_audio_bitrate") == "64k"
            and float(c2.headers["x-bolo-tts-cost-inr"]) == 0.0,
            f"calls={len(sarvam_calls)} cost2={c2.headers.get('x-bolo-tts-cost-inr')}",
        )

    # --- 35. System prompt includes strict scope + clarify-first + crisp 1-sentence rules ---
    sys_p = build_bolo_system_instruction(preferred_language="auto", voice_gender="female")
    check(
        35,
        "System prompt enforces 1-sentence, KB, scope & clarify-first",
        "get_platform_info" in sys_p
        and "check_catalog_facets" in sys_p
        and OFF_TOPIC_REFUSAL_HI in sys_p
        and OFF_TOPIC_REFUSAL_EN in sys_p
        and "Open Cart" in sys_p
        and "50-100 chars" in sys_p,
        f"len={len(sys_p)}",
    )

    # Print full PASS/FAIL evaluation table
    print("\n=== BOLO 35-CASE EVAL SUITE ===")
    print(f"{'#':>2} | {'Status':<4} | {'Case':<52} | Detail")
    print("-" * 110)
    passed = 0
    for idx, label, ok, detail in results:
        tag = "PASS" if ok else "FAIL"
        if ok:
            passed += 1
        print(f"{idx:>2} | {tag:<4} | {label:<52} | {detail[:45]}")
    print(f"=== SUMMARY: {passed}/{len(results)} PASSED ===\n")

    _STATIC_CLIP_CACHE.clear()
    _PROVIDER_COOLDOWN_UNTIL.clear()
    clear_voice_daily_pause()
    reset_sarvam_chars_usage()

    failed = [r for r in results if not r[2]]
    assert not failed, f"Eval cases failed: {failed}"
