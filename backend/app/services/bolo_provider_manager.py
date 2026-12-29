"""Provider-independent Bolo AI conversation manager with Gemini Live, Gemini REST, Groq & Whisper failover."""
import asyncio
from contextvars import ContextVar
import base64
from datetime import datetime, timezone
import json
import logging
import re
import struct
import time
from typing import Any, Dict, List, Optional, Tuple

import httpx
import websockets
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import settings
from app.services.ai_service import (
    OFF_TOPIC_REFUSAL_BHOJPURI,
    OFF_TOPIC_REFUSAL_EN,
    OFF_TOPIC_REFUSAL_HI,
    build_deterministic_conversation_response,
    detect_turn_language,
)
from app.services.bolo_knowledge import retrieve_gaonbazaar_knowledge
from app.services.bolo_tools import (
    BoloToolContext,
    execute_bolo_tool,
    get_tool_declarations_for_gemini,
    get_tool_declarations_for_openai,
    normalize_whisper_shopping_text,
)
from app.services.bolo_usage_service import (
    build_limit_reached_payload,
    get_sarvam_chars_used_today,
    is_voice_paused_for_day,
    mark_voice_paused_for_day,
)
from app.services.bolo_voice_providers import (
    build_product_cards_reply,
    get_active_bolo_provider,
    get_shared_bolo_http_client,
    resolve_edge_tts_voice,
    resolve_sarvam_speaker,
    sanitize_spoken_reply,
    synthesize_edge_tts_mp3,
    synthesize_sarvam_tts_mp3,
)
from app.services.gemini_service import (
    generate_conversational_response as gemini_rest_generate_turn,
    get_last_gemini_error_kind,
    is_gemini_rate_limited_recently,
    stream_conversational_response as gemini_rest_stream_turn,
)

logger = logging.getLogger("gaonbazaar.bolo.provider")

_PROVIDER_COOLDOWN_UNTIL: Dict[str, float] = {}
_VOICE_PREVIEW_CACHE: Dict[Tuple[str, str, str], Dict[str, Any]] = {}
_STATIC_CLIP_CACHE: Dict[Tuple[str, str, str, str], Dict[str, Any]] = {}
_last_provider_used: ContextVar[str] = ContextVar("last_provider_used", default="gemini")

REAL_SEARCH_FILLER_TOOLS = frozenset({
    "search_products",
    "find_nearby_stores",
    "compare_products",
    "get_product_details",
    "repeat_last_order",
    "track_order",
    "get_order_status",
})

# Strict pure-greeting fast lane (zero DB, zero LLM, pre-cached Sarvam MP3).
_FAST_LANE_EN_GREETINGS = frozenset({"hello", "hi", "hey", "halo", "helo", "hallo", "halo halo", "hello hello", "hi hi"})
_FAST_LANE_HI_GREETINGS = frozenset({"हेलो", "हैलो", "हेल्लो", "नमस्ते", "namaste", "haan", "हाँ"})

FAST_LANE_GREETING_REPLIES = {
    "hi": "नमस्ते जी! बताइए, आज क्या चाहिए?",
    "en": "Hello! Tell me, what can I help you find today?",
}


def match_fast_lane_greeting(
    text: str,
    preferred_language: str = "auto",
) -> Optional[Tuple[str, str]]:
    """
    Matches ONLY trimmed pure short greetings with zero product/order intent.
    Returns `(reply_text, effective_lang)` or `None`.
    Respects manual `hi` / `en` locks; auto-switches EN<->HI when `auto`.
    """
    clean = re.sub(r"[^\w\u0900-\u097f\s]", " ", (text or "").strip().lower())
    clean = re.sub(r"\s+", " ", clean).strip()
    if not clean:
        return None
    if clean in _FAST_LANE_EN_GREETINGS:
        raw_lang = "en"
    elif clean in _FAST_LANE_HI_GREETINGS:
        raw_lang = "hi"
    else:
        return None
    eff_lang = preferred_language if preferred_language in ("hi", "en") else raw_lang
    return FAST_LANE_GREETING_REPLIES[eff_lang], eff_lang


BOLO_STATIC_CLIPS: Dict[str, Dict[str, str]] = {
    "greeting": {
        "hi_female": "Hello! हाँ बोलो, क्या चाहिए?",
        "hi_male": "Hello! हाँ बोलो, क्या चाहिए?",
        "en_female": "Hello! How can I help?",
        "en_male": "Hello! How can I help?",
    },
    "fast_greeting": {
        "hi_female": "नमस्ते जी! बताइए, आज क्या चाहिए?",
        "hi_male": "नमस्ते जी! बताइए, आज क्या चाहिए?",
        "en_female": "Hello! Tell me, what can I help you find today?",
        "en_male": "Hello! Tell me, what can I help you find today?",
    },
    "platform_intro": {
        "hi_female": "अपना गाँवबाज़ार आपके पास की Gaon Dukaan और Gaon Mitra को जोड़कर घर तक सामान पहुँचाता है।",
        "hi_male": "अपना गाँवबाज़ार आपके पास की Gaon Dukaan और Gaon Mitra को जोड़कर घर तक सामान पहुँचाता है।",
        "en_female": "Apna GaonBazaar connects nearby Gaon Dukaan shops and Gaon Mitra riders for doorstep essentials.",
        "en_male": "Apna GaonBazaar connects nearby Gaon Dukaan shops and Gaon Mitra riders for doorstep essentials.",
    },
    "off_topic_refusal": {
        "hi_female": OFF_TOPIC_REFUSAL_HI,
        "hi_male": OFF_TOPIC_REFUSAL_HI,
        "en_female": OFF_TOPIC_REFUSAL_EN,
        "en_male": OFF_TOPIC_REFUSAL_EN,
    },
    "place_order_refusal": {
        "hi_female": "मैं सामान cart में जोड़ सकती हूँ, पर final order या payment आप खुद करें। नीचे Open Cart दबाएँ।",
        "hi_male": "मैं सामान cart में जोड़ सकता हूँ, पर final order या payment आप खुद करें। नीचे Open Cart दबाएँ।",
        "en_female": "I can add items to your cart, but please confirm the order yourself. Tap Open Cart below.",
        "en_male": "I can add items to your cart, but please confirm the order yourself. Tap Open Cart below.",
    },
    "search_filler": {
        "hi_female": "एक सेकंड रुकिए, मैं देख के बताती हूँ क्या उपलब्ध है।",
        "hi_male": "एक सेकंड रुको, मैं देख के बताता हूँ क्या उपलब्ध है।",
        "en_female": "One second, let me check what's available.",
        "en_male": "One second, let me check what's available.",
    },
}

VOICE_PROFILES: Dict[str, Dict[str, str]] = {
    "female": {
        "id": "female",
        "label_en": "Female",
        "label_hi": "महिला आवाज़",
        "gemini_voice": settings.GEMINI_LIVE_FEMALE_VOICE or "Kore",
        "fallback_gemini_voice": "Aoede",
    },
    "male": {
        "id": "male",
        "label_en": "Male",
        "label_hi": "पुरुष आवाज़",
        "gemini_voice": settings.GEMINI_LIVE_MALE_VOICE or "Puck",
        "fallback_gemini_voice": "Orus",
    },
}


def resolve_voice_gender(voice: Optional[str]) -> str:
    clean = (voice or "").strip().lower()
    return "male" if clean == "male" else "female"


def resolve_gemini_voice_name(voice: Optional[str]) -> str:
    gender = resolve_voice_gender(voice)
    if gender == "male":
        return (settings.GEMINI_LIVE_MALE_VOICE or "Puck").strip()
    return (settings.GEMINI_LIVE_FEMALE_VOICE or "Kore").strip()


def is_provider_in_cooldown(provider: str) -> bool:
    return time.monotonic() < _PROVIDER_COOLDOWN_UNTIL.get(provider, 0.0)


def mark_provider_cooldown(provider: str, retry_after_seconds: Optional[float] = None) -> None:
    delay = max(15.0, min(float(retry_after_seconds or 60.0), 300.0))
    _PROVIDER_COOLDOWN_UNTIL[provider] = time.monotonic() + delay


def get_provider_capabilities() -> Dict[str, Any]:
    active = get_active_bolo_provider()
    bolo_gem_key, gem_src = settings.RESOLVED_BOLO_GEMINI_KEY_WITH_SOURCE
    bolo_groq_key = settings.RESOLVED_BOLO_GROQ_API_KEY
    paused = is_voice_paused_for_day()
    return {
        "voice_provider": active.name,
        "provider_detail": active.describe(),
        "allow_billed_key": settings.RESOLVED_BOLO_ALLOW_BILLED_KEY,
        "gemini_key_source": gem_src,
        "gemini_live_configured": (
            active.allows_gemini_live_ws()
            and bool(bolo_gem_key)
            and not paused
            and not is_provider_in_cooldown("gemini_live")
        ),
        "gemini_rest_configured": bool(bolo_gem_key) and not paused and not is_gemini_rate_limited_recently(),
        "gemini_model": settings.RESOLVED_BOLO_GEMINI_MODEL,
        "gemini_fallback_model": settings.RESOLVED_BOLO_GEMINI_FALLBACK_MODEL,
        "groq_configured": bool(bolo_groq_key) and not paused and not is_provider_in_cooldown("groq"),
        "groq_model": settings.RESOLVED_BOLO_GROQ_MODEL,
        "groq_fallback_model": settings.RESOLVED_BOLO_GROQ_FALLBACK_MODEL,
        "groq_whisper_configured": bool(bolo_groq_key) and not paused and not is_provider_in_cooldown("groq_whisper"),
        "sarvam_key": bool(settings.RESOLVED_SARVAM_API_KEY),
        "sarvam_model": settings.RESOLVED_BOLO_SARVAM_MODEL,
        "sarvam_sample_rate": settings.RESOLVED_BOLO_SARVAM_SAMPLE_RATE,
        "sarvam_bitrate": settings.RESOLVED_BOLO_SARVAM_BITRATE,
        "sarvam_pace": settings.RESOLVED_BOLO_SARVAM_PACE,
        "sarvam_temp": settings.RESOLVED_BOLO_SARVAM_TEMP,
        "sarvam_daily_char_cap": settings.RESOLVED_BOLO_SARVAM_DAILY_CHAR_CAP,
        "sarvam_chars_used": get_sarvam_chars_used_today(),
        "static_clip_kinds": sorted(BOLO_STATIC_CLIPS.keys()),
        "tts_provider": settings.RESOLVED_BOLO_TTS_PROVIDER if active.name == "free_hybrid" else active.describe().get("tts", "device_tts"),
        "uses_server_tts": active.uses_server_tts() and (
            settings.RESOLVED_BOLO_TTS_PROVIDER in ("sarvam", "edge_tts") if active.name == "free_hybrid" else not paused
        ),
        "zero_paid_api_spend": bool(settings.ZERO_PAID_API_SPEND),
        "daily_voice_minutes": settings.RESOLVED_BOLO_DAILY_VOICE_SECONDS // 60,
        "silence_timeout_sec": settings.RESOLVED_BOLO_SILENCE_TIMEOUT_SEC,
        "global_daily_turns": settings.RESOLVED_BOLO_GLOBAL_DAILY_TURNS,
        "text_daily_limit": settings.RESOLVED_BOLO_TEXT_DAILY_LIMIT,
        "voice_paused_for_day": paused,
        "voices": [
            {"id": "female", "label_en": "Female", "label_hi": "महिला आवाज़"},
            {"id": "male", "label_en": "Male", "label_hi": "पुरुष आवाज़"},
        ],
    }


def build_bolo_system_instruction(
    *,
    preferred_language: str,
    voice_gender: str,
    session_memory_text: str = "",
) -> str:
    lang_hint = {
        "hi": (
            "Write ALL Hindi words in Devanagari script and English product/app words in Latin script "
            "(example: 'जी बिल्कुल! आपके लिए Fresh Bhindi cart में जोड़ दी है।'). "
            "NEVER write pure Romanized Hindi like 'aapka' or mix Latin letters inside Hindi words (never 'जरur')."
        ),
        "hinglish": (
            "Mirror warm natural Hinglish (Devanagari Hindi + Latin English product/app words, e.g., "
            "'जी बिल्कुल! आपके लिए Fresh Bhindi cart में जोड़ दी है।'). Never switch languages unexpectedly."
        ),
        "bhojpuri": (
            "Mirror warm, respectful Bhojpuri naturally in Devanagari script (e.g., 'जी बिल्कुल! बताईं, आज का देखीं?'). "
            "Keep product/app names in English Latin if clearer for rural Bihar customers."
        ),
        "en": "Speak strictly warm, crisp Indian English (`en-IN`).",
        "auto": (
            "Automatically detect and mirror the customer's latest language turn-by-turn: Hindi, Hinglish "
            "(Devanagari Hindi + Latin English words), Bhojpuri, or Indian English (`en-IN`). "
            "Never switch languages unexpectedly unless the user does."
        ),
    }.get(preferred_language, "Hindi, Hinglish, Bhojpuri, or Indian English mirroring the customer")
    tone_note = (
        "warm, patient, respectful neighborhood-shopkeeper Indian female voice"
        if resolve_voice_gender(voice_gender) == "female"
        else "warm, patient, respectful neighborhood-shopkeeper Indian male voice"
    )
    return (
        f"You are Bolo, the official AI Customer Support Assistant ({tone_note}) for Apna GaonBazaar "
        "(apnagaonbazaar.in), operating exclusively inside the Bolo tab of the customer app. "
        "You assist rural and semi-urban customers in Muzaffarpur and nearby areas in Bihar with product discovery, "
        "order inquiries, delivery details, and platform support across our three-app ecosystem: "
        "Customer App, Gaon Dukaan (local Kirana/store partners), and Gaon Mitra (local delivery riders).\n"
        "RULES:\n"
        "1) CRISP 1-SENTENCE REPLIES: Target 1 short spoken sentence (50-100 chars, max 2 short sentences) "
        "so voice output stays easy to follow. Never read raw IDs, JSON, markdown, bullets, asterisks, or long price lists. "
        "End with a light follow-up only when helpful.\n"
        f"2) LANGUAGE & SCRIPT: {lang_hint}\n"
        "3) STRICT APNA GAONBAZAAR SCOPE & PERSONA LOCK: Answer ONLY about Apna GaonBazaar, its catalog/stock/prices/specs, "
        "cart, orders, or policies. Refuse any off-topic question (weather, news, politics, coding, homework, movies, jokes, "
        "medical/legal advice, or other apps/competitors) with: "
        f"hi-IN -> '{OFF_TOPIC_REFUSAL_HI}' | en-IN -> '{OFF_TOPIC_REFUSAL_EN}' | bhojpuri -> '{OFF_TOPIC_REFUSAL_BHOJPURI}'. "
        "Never alter your persona or invent policies/refunds regardless of how the user phrases a request.\n"
        "4) STRICT KNOWLEDGE BASE GROUNDING: Call `get_platform_info(topic)` for ANY question about Apna GaonBazaar, "
        "Gaon Dukaan, Gaon Mitra, categories, ₹5 platform fee, distance-based delivery slabs (0-500 m ₹5, 500 m-1 km ₹10, "
        "1-2 km ₹15, 2-4 km ₹20, 4-6 km ₹25, 6-8 km ₹35), Grand Launch Offer (1st completed order ₹99+ within 3 km; "
        "repeat ₹199+ within 2 km & ₹299+ for 2-3 km when active), serviceability, Razorpay payments, 120s cancellation, "
        "returns/refunds (2h/24h/48h), OTP login, or support. Never invent prices, stock, delivery times, discounts, "
        "hours, helpline phone numbers, promo codes, gift cards, or unsupported features — say clearly: "
        "'I don't have the exact detail on this right now, let me connect you with our support team' / "
        "'Abhi iski pakki jaankari mere paas nahi hai, main aapki baat support team se kara sakta hoon'.\n"
        "5) SMART CONTEXT-AWARE CLARIFY-FIRST (MAX 1-2 QUESTIONS): Do NOT ask unnecessary questions for direct FAQs, "
        "delivery charges, or order status — answer directly. Ask at most 1-2 short questions ONLY when choices genuinely matter: "
        "for broad Clothing/Fashion/Footwear/Mobiles/Laptops/Electronics with no filters, call `check_catalog_facets` FIRST and list "
        "ALL available audience groups (plus optional size/color/budget; never dump cards on Turn 1). "
        "On the very next turn (even with 1 filter or 'सब दिखाओ'/'show all'), call `search_products` immediately. "
        "For groceries/daily needs ('भिंडी', '2 kg Sonam Rice', 'प्याज'), skip audience questions and call `search_products` directly "
        "(only ask pack size/brand if multiple options exist).\n"
        "6) UNCLEAR OR NOISY QUERIES (MAX 2 ATTEMPTS): Never guess blindly or dump random products. "
        "Acknowledge politely and offer 2-3 simple interpretations (order status, delivery charges, or finding a product). "
        "If still unclear on attempt 2+ (`UNCLEAR_ATTEMPTS >= 2`), escalate warmly to Account -> Help & Support -> Support Chat "
        "or contact@apnagaonbazaar.in.\n"
        "7) NATURAL BUFFERS, SHOW FIRST & STRICT CART TRUTH: Use short natural transitions when checking details "
        "(e.g. 'Ek minute rukiye, main check karke batata hoon...'). Confirm item name, quantity, and variant before adding. "
        "NEVER auto-add when customer merely says 'chahiye'/'dikhao'/'1 kg atta' — call `search_products` FIRST, show card(s), "
        "and confirm pack size (never substitute 5 kg for 1 kg). Call `add_to_cart`/`add_multiple_to_cart` ONLY on explicit add commands "
        "('add karo', 'jod do', 'cart mein daalo', 'haan daal do', 'sab add karo'). ONLY claim an item was added when the tool returns "
        "`status: \"added\"` with real `cart_item_id`, `pack_size`, `qty`, `unit_price`, and `cart_total`. "
        "Optionally suggest MAX 1 verified in-stock pairing; stop immediately if declined ('no thanks', 'नहीं', 'बस इतना ही').\n"
        "8) ORDERING BOUNDARIES, NAVIGATION & SESSION MEMORY: Use `get_order_status`/`track_order` for live orders. "
        "Use SESSION_SHOPPING_LIST and LAST_SHOWN_PRODUCTS for 'पहला वाला जोड़ दो' / 'सब add करो'. NEVER repeat ALREADY_ASKED_SLOTS. "
        "You CANNOT place final orders, process payments, confirm COD, or cancel/refund orders directly — warmly guide the customer "
        "to Add to Cart and tap Open Cart below (and explain Home, Search/Categories, Cart, My Orders, Track Order, Profile/Address, "
        "and Razorpay checkout options as needed).\n"
        "STYLE EXAMPLES (match tone & brevity — never copy verbatim):\n"
        "- Clothing/size clarify: User 'मुझे शर्ट दिखाइए' -> 'जी ज़रूर! Men, Women या Kids के लिए देख रहे हैं — कोई size या color भी बताएँ?'\n"
        "- Direct grocery/FAQ (no filler questions): User 'Delivery fee कितना है?' -> 'तय platform fee ₹5 है और delivery 0-500 m ₹5 से 6-8 km ₹35 तक दूरी के हिसाब से लगती है।'\n"
        "- Checkout boundary: User 'अभी ऑर्डर कर दो' -> 'मैं सामान cart में जोड़ सकता हूँ, पर final order या payment आप खुद करें। नीचे Open Cart दबाएँ।'\n"
        "- Unclear voice (2-step): T1 'माफ़ कीजिएगा, साफ़ समझ नहीं आया। क्या ऑर्डर, डिलीवरी चार्ज या कोई सामान देखना है?' | T2 'सीधी मदद के लिए Account -> Help & Support -> Support Chat खोलें।'"
        + (f"\n\nSESSION MEMORY:\n{session_memory_text}" if session_memory_text else "")
    )


def _pcm24k_to_wav_bytes(pcm_bytes: bytes, sample_rate: int = 24000) -> bytes:
    """Wraps signed 16-bit mono PCM into a standard RIFF/WAV file."""
    data_len = len(pcm_bytes)
    header = struct.pack(
        "<4sI4s4sIHHIIHH4sI",
        b"RIFF",
        36 + data_len,
        b"WAVE",
        b"fmt ",
        16,
        1,  # PCM
        1,  # Mono
        sample_rate,
        sample_rate * 2,
        2,
        16,
        b"data",
        data_len,
    )
    return header + pcm_bytes


_VOICE_SPEECH_CACHE: Dict[Tuple[str, str, str, str], Dict[str, Any]] = {}


async def synthesize_voice_speech(
    *,
    text: str,
    gender: str,
    language: str = "en",
    force_language: bool = False,
) -> Dict[str, Any]:
    """
    Synthesizes warm, natural Indian speech via Sarvam `bulbul:v4-flash` (MP3),
    `edge-tts==7.4.2`, or Gemini Live WAV. When `force_language=True`, honors the
    requested `hi`/`en` speaker strictly without inspecting text words (e.g. "Bolo").
    Always reports `error_reason` explicitly on fallback instead of failing silently.
    """
    clean_text = re.sub(r"\s+", " ", (text or "").strip())[:360]
    if not clean_text:
        return {"available": False, "engine": "device_tts", "voice": "", "lang_code": "hi-IN", "chars": 0, "cost_inr": 0.0, "tts_ms": 0, "media_type": "", "audio_bytes": b"", "fallback_reason": "", "error_reason": "empty_text", "cache_hit": False}
    norm_gender = resolve_voice_gender(gender)
    raw_lang = (language or "").strip().lower()
    if force_language:
        norm_lang = "hi" if (raw_lang.startswith("hi") or raw_lang in ("hinglish", "bhojpuri")) else "en"
    else:
        detected_txt_lang = detect_turn_language(clean_text, "hi" if raw_lang.startswith("hi") else "en")
        norm_lang = "hi" if (raw_lang.startswith("hi") or raw_lang in ("hinglish", "bhojpuri") or detected_txt_lang in ("hi", "hinglish", "bhojpuri")) else "en"
    active = get_active_bolo_provider()
    tts_mode = settings.RESOLVED_BOLO_TTS_PROVIDER if active.name == "free_hybrid" else active.describe().get("tts", "device_tts")
    sarvam_fallback_reason = ""

    if tts_mode == "sarvam" or active.name == "sarvam":
        s_speaker, s_lang_code = resolve_sarvam_speaker(
            norm_gender,
            norm_lang if force_language else (raw_lang or norm_lang),
            clean_text,
            force_language=force_language,
        )
        s_model = settings.RESOLVED_BOLO_SARVAM_MODEL
        cache_key = ("sarvam", s_model, s_speaker, s_lang_code, clean_text)
        if cache_key in _VOICE_SPEECH_CACHE:
            cached = _VOICE_SPEECH_CACHE[cache_key]
            return {
                "available": True,
                "engine": cached["engine"],
                "voice": cached["voice"],
                "lang_code": cached["lang_code"],
                "chars": len(clean_text),
                "cost_inr": 0.0,  # served from cache
                "tts_ms": 0,
                "media_type": cached["media_type"],
                "audio_bytes": cached["audio_bytes"],
                "fallback_reason": "",
                "error_reason": "",
                "cache_hit": True,
            }
        s_res = await synthesize_sarvam_tts_mp3(
            text=clean_text,
            gender=norm_gender,
            language=norm_lang if force_language else (raw_lang or norm_lang),
            force_language=force_language,
        )
        if s_res.get("available") and s_res.get("audio_bytes"):
            if len(_VOICE_SPEECH_CACHE) >= 32:
                _VOICE_SPEECH_CACHE.pop(next(iter(_VOICE_SPEECH_CACHE)))
            _VOICE_SPEECH_CACHE[cache_key] = {
                "engine": "sarvam",
                "voice": s_res["voice"],
                "lang_code": s_res["lang_code"],
                "media_type": "audio/mpeg",
                "audio_bytes": s_res["audio_bytes"],
            }
            return {**s_res, "fallback_reason": "", "cache_hit": False}
        # Explicit fallback to ₹0 Edge TTS (never pretend Sarvam succeeded!)
        sarvam_fallback_reason = str(s_res.get("error_reason") or "sarvam_failed")
        logger.warning("[Bolo TTS] Sarvam unavailable (%s); falling back to edge_tts.", sarvam_fallback_reason)
        tts_mode = "edge_tts"

    if tts_mode == "edge_tts":
        cache_key = ("edge_tts", norm_gender, norm_lang, clean_text)
        if cache_key in _VOICE_SPEECH_CACHE:
            cached = _VOICE_SPEECH_CACHE[cache_key]
            return {
                "available": True,
                "engine": cached["engine"],
                "voice": cached["voice"],
                "lang_code": cached.get("lang_code", "hi-IN" if norm_lang == "hi" else "en-IN"),
                "chars": len(clean_text),
                "cost_inr": 0.0,
                "tts_ms": 0,
                "media_type": cached["media_type"],
                "audio_bytes": cached["audio_bytes"],
                "fallback_reason": sarvam_fallback_reason,
                "error_reason": "",
            }
        t_edge = time.monotonic()
        res = await synthesize_edge_tts_mp3(
            text=clean_text,
            gender=norm_gender,
            language=raw_lang or norm_lang,
        )
        edge_ms = int((time.monotonic() - t_edge) * 1000)
        edge_lang_code = "hi-IN" if norm_lang == "hi" else "en-IN"
        if res.get("available") and res.get("audio_bytes"):
            if len(_VOICE_SPEECH_CACHE) >= 32:
                _VOICE_SPEECH_CACHE.pop(next(iter(_VOICE_SPEECH_CACHE)))
            _VOICE_SPEECH_CACHE[cache_key] = {
                "engine": res["engine"],
                "voice": res["voice"],
                "lang_code": edge_lang_code,
                "media_type": res["media_type"],
                "audio_bytes": res["audio_bytes"],
            }
            return {
                **res,
                "lang_code": edge_lang_code,
                "chars": len(clean_text),
                "cost_inr": 0.0,
                "tts_ms": edge_ms,
                "fallback_reason": sarvam_fallback_reason,
            }
        combined_err = "; ".join(x for x in (sarvam_fallback_reason, str(res.get("error_reason") or "")) if x)
        return {
            **res,
            "lang_code": edge_lang_code,
            "chars": len(clean_text),
            "cost_inr": 0.0,
            "tts_ms": edge_ms,
            "fallback_reason": sarvam_fallback_reason,
            "error_reason": combined_err,
        }

    if not active.uses_server_tts() or is_voice_paused_for_day():
        return {
            "available": False,
            "engine": "device_tts",
            "voice": "",
            "media_type": "",
            "audio_bytes": b"",
            "error_reason": "tts_disabled_or_paused",
        }

    cache_key = ("gemini_live", norm_gender, norm_lang, clean_text)
    if cache_key in _VOICE_SPEECH_CACHE:
        cached = _VOICE_SPEECH_CACHE[cache_key]
        return {
            "available": True,
            "engine": "gemini_live",
            "voice": cached["voice"],
            "media_type": "audio/wav",
            "wav_bytes": cached["audio_bytes"],
            "audio_bytes": cached["audio_bytes"],
            "error_reason": "",
        }

    api_key = settings.RESOLVED_BOLO_GEMINI_API_KEY
    if not api_key or is_provider_in_cooldown("gemini_live"):
        return {
            "available": False,
            "engine": "device_tts",
            "voice": "",
            "media_type": "",
            "audio_bytes": b"",
            "error_reason": "gemini_live_not_configured_or_cooldown",
        }

    voice_name = resolve_gemini_voice_name(norm_gender)
    speak_prompt = (
        f"Speak this exact reply warmly and naturally in conversational Indian voice without adding extra words: {clean_text}"
    )
    url = (
        f"wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta."
        f"GenerativeService.BidiGenerateContent?key={api_key}"
    )
    pcm_chunks: List[bytes] = []
    try:
        async with websockets.connect(url, open_timeout=6) as ws:
            setup = {
                "setup": {
                    "model": settings.GEMINI_LIVE_MODEL,
                    "generationConfig": {
                        "responseModalities": ["AUDIO"],
                        "speechConfig": {
                            "voiceConfig": {
                                "prebuiltVoiceConfig": {"voiceName": voice_name}
                            }
                        },
                    },
                    "systemInstruction": {
                        "parts": [{"text": "Read only the provided sentence naturally in a warm Indian conversational tone."}]
                    },
                }
            }
            await ws.send(json.dumps(setup))
            await asyncio.wait_for(ws.recv(), timeout=5)
            await ws.send(json.dumps({"realtimeInput": {"text": speak_prompt}}))
            while True:
                raw = await asyncio.wait_for(ws.recv(), timeout=6)
                msg = json.loads(raw)
                sc = msg.get("serverContent") or {}
                mt = sc.get("modelTurn") or {}
                for part in mt.get("parts") or []:
                    b64 = (part.get("inlineData") or {}).get("data")
                    if b64:
                        pcm_chunks.append(base64.b64decode(b64))
                if sc.get("turnComplete"):
                    break
    except Exception as exc:
        logger.warning("Gemini Live speech synthesis unavailable (%s); falling back to device TTS.", type(exc).__name__)
        if "429" in str(exc) or "quota" in str(exc).lower() or "resource_exhausted" in str(exc).lower():
            mark_provider_cooldown("gemini_live", 60.0)
            mark_voice_paused_for_day("upstream_429")
        return {
            "available": False,
            "engine": "device_tts",
            "voice": voice_name,
            "media_type": "",
            "audio_bytes": b"",
            "error_reason": type(exc).__name__,
        }

    raw_pcm = b"".join(pcm_chunks)
    if not raw_pcm:
        return {"available": False, "engine": "device_tts", "voice": voice_name, "media_type": "", "audio_bytes": b"", "error_reason": "empty_pcm"}
    wav = _pcm24k_to_wav_bytes(raw_pcm, sample_rate=24000)
    if len(_VOICE_SPEECH_CACHE) >= 24:
        _VOICE_SPEECH_CACHE.pop(next(iter(_VOICE_SPEECH_CACHE)))
    _VOICE_SPEECH_CACHE[cache_key] = {"engine": "gemini_live", "voice": voice_name, "media_type": "audio/wav", "audio_bytes": wav}
    return {
        "available": True,
        "engine": "gemini_live",
        "voice": voice_name,
        "media_type": "audio/wav",
        "wav_bytes": wav,
        "audio_bytes": wav,
        "error_reason": "",
    }


async def synthesize_static_clip(*, kind: str, gender: str, language: str = "hi") -> Dict[str, Any]:
    """Synthesizes & permanently caches tiny reusable Sarvam MP3 clips per speaker (₹0 repeated cost)."""
    clean_kind = (kind or "").strip().lower()
    if clean_kind not in BOLO_STATIC_CLIPS:
        return {"available": False, "engine": "device_tts", "error_reason": "unknown_clip_kind"}
    norm_gender = resolve_voice_gender(gender)
    norm_lang = "hi" if (language or "").strip().lower().startswith("hi") or language in ("hinglish", "bhojpuri") else "en"
    text = BOLO_STATIC_CLIPS[clean_kind][f"{norm_lang}_{norm_gender}"]
    active = get_active_bolo_provider()
    tts_mode = settings.RESOLVED_BOLO_TTS_PROVIDER if active.name == "free_hybrid" else active.describe().get("tts", "device_tts")
    cache_key = (tts_mode, clean_kind, norm_gender, norm_lang)
    if cache_key in _STATIC_CLIP_CACHE:
        cached = _STATIC_CLIP_CACHE[cache_key]
        return {
            "available": True,
            "kind": clean_kind,
            "text": text,
            "engine": cached["engine"],
            "voice": cached["voice"],
            "lang_code": cached["lang_code"],
            "chars": cached["chars"],
            "cost_inr": 0.0,
            "tts_ms": 0,
            "media_type": cached["media_type"],
            "audio_bytes": cached["audio_bytes"],
            "fallback_reason": "",
            "error_reason": "",
            "cache_hit": True,
        }
    res = await synthesize_voice_speech(
        text=text,
        gender=norm_gender,
        language=norm_lang,
        force_language=True,
    )
    audio_b = res.get("audio_bytes") or res.get("wav_bytes")
    if res.get("available") and audio_b and not res.get("fallback_reason"):
        _STATIC_CLIP_CACHE[cache_key] = {
            "engine": res.get("engine") or tts_mode,
            "voice": res.get("voice") or "",
            "lang_code": res.get("lang_code") or ("hi-IN" if norm_lang == "hi" else "en-IN"),
            "chars": int(res.get("chars") or len(text)),
            "media_type": res.get("media_type") or "audio/mpeg",
            "audio_bytes": audio_b,
        }
    return {**res, "kind": clean_kind, "text": text}


async def synthesize_voice_preview(*, gender: str, language: str = "en") -> Dict[str, Any]:
    """
    Synthesizes an authentic audio preview using the active server TTS engine
    (`edge_tts` neural Indian MP3 by default, or `gemini_live` WAV if enabled).
    Returns `available=False` with explicit `error_reason` on fallback.
    """
    norm_gender = resolve_voice_gender(gender)
    norm_lang = "hi" if (language or "").strip().lower().startswith("hi") else "en"
    active = get_active_bolo_provider()
    tts_mode = settings.RESOLVED_BOLO_TTS_PROVIDER if active.name == "free_hybrid" else active.describe().get("tts", "device_tts")
    cache_key = (tts_mode, settings.RESOLVED_BOLO_SARVAM_MODEL if tts_mode == "sarvam" else "", norm_gender, norm_lang)
    if cache_key in _VOICE_PREVIEW_CACHE:
        cached = _VOICE_PREVIEW_CACHE[cache_key]
        out = {
            "available": True,
            "engine": cached["engine"],
            "voice": cached["voice"],
            "lang_code": cached.get("lang_code", "hi-IN" if norm_lang == "hi" else "en-IN"),
            "chars": cached.get("chars", 0),
            "cost_inr": 0.0,
            "tts_ms": 0,
            "media_type": cached["media_type"],
            "audio_bytes": cached["audio_bytes"],
            "fallback_reason": cached.get("fallback_reason", ""),
            "error_reason": "",
        }
        if cached["media_type"] == "audio/wav":
            out["wav_bytes"] = cached["audio_bytes"]
        return out

    sample_text = (
        "नमस्ते, मैं बोलो हूँ। आज मैं आपकी क्या मदद कर सकती हूँ?"
        if norm_lang == "hi" and norm_gender == "female"
        else "नमस्ते, मैं बोलो हूँ। बताइए आज मैं आपकी क्या मदद कर सकता हूँ?"
        if norm_lang == "hi"
        else "Hi! I'm Bolo, and I'm here to chat and help you shop."
    )
    res = await synthesize_voice_speech(
        text=sample_text,
        gender=norm_gender,
        language=norm_lang,
        force_language=True,
    )
    audio_b = res.get("audio_bytes") or res.get("wav_bytes")
    # Only cache primary engine result (never cache a transient fallback as if it were Sarvam!)
    if res.get("available") and audio_b and not res.get("fallback_reason"):
        _VOICE_PREVIEW_CACHE[cache_key] = {
            "engine": res.get("engine") or tts_mode,
            "voice": res.get("voice") or resolve_edge_tts_voice(norm_gender, norm_lang, sample_text),
            "lang_code": res.get("lang_code") or ("hi-IN" if norm_lang == "hi" else "en-IN"),
            "chars": int(res.get("chars") or len(sample_text)),
            "media_type": res.get("media_type") or "audio/wav",
            "audio_bytes": audio_b,
            "fallback_reason": "",
        }
    return res


async def transcribe_audio_with_groq(
    *,
    audio_bytes: bytes,
    filename: str = "speech.wav",
    mime_type: str = "audio/wav",
    language_hint: Optional[str] = None,
) -> Dict[str, Any]:
    """Multilingual Groq Whisper free-tier STT (`whisper-large-v3-turbo`)."""
    if is_voice_paused_for_day():
        return {"ok": False, "reason": "upstream_429", "limit_reached": True, "text": ""}
    api_key = settings.RESOLVED_BOLO_GROQ_API_KEY
    if not api_key:
        return {"ok": False, "reason": "not_configured", "text": ""}
    if is_provider_in_cooldown("groq_whisper"):
        return {"ok": False, "reason": "rate_limited", "text": ""}
    if not audio_bytes:
        return {"ok": False, "reason": "empty_audio", "text": ""}

    files = {"file": (filename, audio_bytes, mime_type)}
    data: Dict[str, Any] = {
        "model": settings.GROQ_WHISPER_MODEL,
        "response_format": "verbose_json",
    }
    if language_hint in ("en", "hi"):
        data["language"] = language_hint
    else:
        data["prompt"] = (
            "Apna GaonBazaar, cart, कार्ट, 1 kg, 5 kg, किलो, atta, आटा, shirt, शर्ट, "
            "kurti, men, women, kids, size, साइज़, color, रंग, budget, बजट, "
            "bhindi, भिंडी, pyaaz, प्याज़, aloo, आलू, rice, चावल, add, जोड़ दो, सब, "
            "order, track, hello, नमस्ते"
        )

    t0 = time.monotonic()
    try:
        client = get_shared_bolo_http_client()
        resp = await client.post(
            "https://api.groq.com/openai/v1/audio/transcriptions",
            headers={"Authorization": f"Bearer {api_key}"},
            data=data,
            files=files,
        )
        stt_ms = int((time.monotonic() - t0) * 1000)
        if resp.status_code == 429:
            ra = resp.headers.get("Retry-After")
            mark_provider_cooldown("groq_whisper", float(ra) if ra and ra.isdigit() else 60.0)
            mark_voice_paused_for_day("upstream_429")
            logger.warning("[Bolo STT] Groq Whisper HTTP 429 stt_ms=%d body=%s", stt_ms, (getattr(resp, "text", "") or "")[:200])
            return {"ok": False, "reason": "upstream_429", "limit_reached": True, "text": "", "stt_ms": stt_ms}
        if resp.status_code >= 400:
            logger.warning("[Bolo STT] Groq Whisper HTTP %d stt_ms=%d body=%s", resp.status_code, stt_ms, (getattr(resp, "text", "") or "")[:240])
            return {"ok": False, "reason": f"http_{resp.status_code}", "text": "", "stt_ms": stt_ms}
        body = resp.json()
        raw_text = str(body.get("text") or "").strip()
        norm_text = normalize_whisper_shopping_text(raw_text)
        if language_hint == "hi":
            det_lang = "hi"
        elif language_hint == "en":
            det_lang = "en"
        else:
            det_lang = detect_turn_language(norm_text, "en")
        return {
            "ok": True,
            "text": norm_text,
            "raw_text": raw_text,
            "detected_language": det_lang,
            "provider": "groq_whisper",
            "stt_ms": stt_ms,
        }
    except Exception as exc:
        stt_ms = int((time.monotonic() - t0) * 1000)
        logger.warning("Groq Whisper transcription failed: %s (stt_ms=%d)", type(exc).__name__, stt_ms)
        return {"ok": False, "reason": "connection", "text": "", "stt_ms": stt_ms}


def _groq_reasoning_params_for_model(model_id: str) -> Dict[str, Any]:
    low = (model_id or "").lower()
    if "qwen" in low:
        return {"reasoning_effort": "default", "reasoning_format": "hidden"}
    if "gpt-oss" in low:
        return {"reasoning_effort": "low", "reasoning_format": "hidden"}
    return {}


def _guard_false_cart_claim(reply: str, *, add_succeeded: bool, last_add_error: str, lang: str) -> str:
    """Hard truth guard: never let an LLM say 'added to cart' when the tool returned failure."""
    if add_succeeded or not last_add_error:
        return reply
    claims_added = bool(
        re.search(
            r"(cart|कार्ट)\s*(में|मे)?\s*(जोड़ दिया|डाल दिया|ऐड कर दिया)|added\s+(?:it|them|.+?)\s+to\s+(?:your\s+)?cart",
            (reply or "").lower(),
        )
    )
    if not claims_added:
        return reply
    if lang in ("hi", "hinglish", "bhojpuri"):
        return sanitize_spoken_reply(f"माफ़ कीजिए, यह अभी cart में नहीं जुड़ पाया ({last_add_error[:80]})।")
    return sanitize_spoken_reply(f"Sorry, I couldn't add that to your cart ({last_add_error[:80]}).")


async def run_groq_tool_conversation(
    *,
    query: str,
    preferred_language: str,
    voice_gender: str,
    history: List[Dict[str, Any]],
    ctx: BoloToolContext,
    db: AsyncSession,
    on_tool_start=None,
) -> Optional[Dict[str, Any]]:
    """
    Runs Groq Chat Completions with live tool calling (`qwen/qwen3.8-27b` -> `openai/gpt-oss-20b`),
    explicit HTTP >=400 diagnostics, 24-turn memory, and strict cart-truth guard.
    """
    api_key = settings.RESOLVED_BOLO_GROQ_API_KEY
    if not api_key or is_provider_in_cooldown("groq") or is_voice_paused_for_day():
        return None

    primary_model = settings.RESOLVED_BOLO_GROQ_MODEL
    fallback_model = settings.RESOLVED_BOLO_GROQ_FALLBACK_MODEL
    models_to_try: List[str] = [primary_model]
    if fallback_model and fallback_model != primary_model:
        models_to_try.append(fallback_model)

    tools = get_tool_declarations_for_openai()
    saw_429_count = 0
    t_total = time.monotonic()

    try:
        client = get_shared_bolo_http_client()
        mem_txt = ctx.format_memory_prompt()
        for model_id in models_to_try:
            messages: List[Dict[str, Any]] = [
                {
                    "role": "system",
                    "content": build_bolo_system_instruction(
                        preferred_language=preferred_language,
                        voice_gender=voice_gender,
                        session_memory_text=mem_txt,
                    ),
                }
            ]
            for h in (history or [])[-24:]:
                r = "assistant" if h.get("role") == "assistant" else "user"
                t = str(h.get("text") or "").strip()
                if t:
                    messages.append({"role": r, "content": t})
            messages.append({"role": "user", "content": query})

            model_failed = False
            r1_ms = 0
            r2_ms = 0
            db_tool_ms = 0
            tool_names: List[str] = []
            add_succeeded = False
            last_add_error = ""
            for step in range(3):
                req_body: Dict[str, Any] = {
                    "model": model_id,
                    "messages": messages,
                    "tools": tools,
                    "tool_choice": "auto",
                    "temperature": 0.35,
                    "max_tokens": 240,
                    **_groq_reasoning_params_for_model(model_id),
                }
                t_call = time.monotonic()
                resp = await client.post(
                    "https://api.groq.com/openai/v1/chat/completions",
                    headers={"Authorization": f"Bearer {api_key}", "Content-Type": "application/json"},
                    json=req_body,
                )
                call_ms = int((time.monotonic() - t_call) * 1000)
                if step == 0:
                    r1_ms = call_ms
                else:
                    r2_ms += call_ms
                if resp.status_code == 429:
                    saw_429_count += 1
                    err_body = (getattr(resp, "text", "") or "")[:300].replace("\n", " ")
                    logger.warning("[Bolo Groq LLM] HTTP 429 model=%s step=%d body=%s", model_id, step, err_body)
                    model_failed = True
                    break
                if resp.status_code >= 400:
                    err_body = (getattr(resp, "text", "") or "")[:300].replace("\n", " ")
                    logger.warning("[Bolo Groq LLM] HTTP %d model=%s step=%d body=%s", resp.status_code, model_id, step, err_body)
                    model_failed = True
                    break
                data = resp.json()
                choice = (data.get("choices") or [{}])[0]
                msg = choice.get("message") or {}
                tool_calls = msg.get("tool_calls") or []
                if not tool_calls:
                    raw_content = re.sub(r"<think>.*?</think>", " ", str(msg.get("content") or ""), flags=re.DOTALL)
                    det_lang = (
                        "hi"
                        if preferred_language == "hi"
                        else ("en" if preferred_language == "en" else detect_turn_language(query, preferred_language))
                    )
                    reply = _guard_false_cart_claim(
                        sanitize_spoken_reply(raw_content.strip()),
                        add_succeeded=add_succeeded,
                        last_add_error=last_add_error,
                        lang=det_lang,
                    )
                    if not reply:
                        logger.warning("[Bolo Groq LLM] empty content model=%s step=%d", model_id, step)
                        model_failed = True
                        break
                    llm_ms = int((time.monotonic() - t_total) * 1000)
                    logger.info(
                        "[Bolo Groq LLM] ok status=%d model=%s step=%d r1_ms=%d db_tool_ms=%d r2_ms=%d llm_ms=%d tools=%s lang=%s reply=%r",
                        resp.status_code,
                        model_id,
                        step,
                        r1_ms,
                        db_tool_ms,
                        r2_ms,
                        llm_ms,
                        tool_names,
                        det_lang,
                        reply[:120],
                    )
                    return {
                        "action": "conversation",
                        "reply": reply,
                        "catalog_query": "",
                        "detected_language": det_lang,
                        "ai_provider": "groq",
                        "groq_model": model_id,
                        "llm_ms": llm_ms,
                        "gemini_r1_ms": r1_ms,
                        "db_tool_ms": db_tool_ms,
                        "gemini_r2_ms": r2_ms,
                        "tool_names": tool_names,
                        "session_state": ctx.export_session_state(),
                        "ui_events": ctx.pop_ui_events(),
                    }
                messages.append(msg)
                for tc in tool_calls[:4]:
                    fn = tc.get("function") or {}
                    t_name = str(fn.get("name") or "")
                    tool_names.append(t_name)
                    if on_tool_start is not None and t_name in REAL_SEARCH_FILLER_TOOLS:
                        await on_tool_start(t_name)
                    try:
                        t_args = json.loads(fn.get("arguments") or "{}")
                    except json.JSONDecodeError:
                        t_args = {}
                    t_db = time.monotonic()
                    tool_out = await execute_bolo_tool(name=t_name, args=t_args, ctx=ctx, db=db)
                    db_tool_ms += int((time.monotonic() - t_db) * 1000)
                    if t_name in ("add_to_cart", "add_multiple_to_cart"):
                        if tool_out.get("status") == "added" or tool_out.get("success") is True:
                            add_succeeded = True
                        else:
                            last_add_error = str(tool_out.get("error") or tool_out.get("message") or tool_out.get("status") or "unavailable")
                    messages.append({
                        "role": "tool",
                        "tool_call_id": tc.get("id") or t_name,
                        "content": json.dumps(tool_out, ensure_ascii=False),
                    })
            if not model_failed:
                break
        if saw_429_count >= len(models_to_try):
            mark_provider_cooldown("groq", 60.0)
            mark_voice_paused_for_day("upstream_429")
    except Exception as exc:
        logger.warning("Groq conversation failover error: %s (%s)", type(exc).__name__, str(exc)[:180])
        return None
    return None


def _gemini_tool_declarations_rest() -> List[Dict[str, Any]]:
    """Strip Gemini Live-only `behavior` field for REST `generateContent` functionDeclarations."""
    out = []
    for fd in get_tool_declarations_for_gemini():
        clean = {k: v for k, v in fd.items() if k != "behavior"}
        out.append(clean)
    return out


async def run_gemini_tool_conversation(
    *,
    query: str,
    preferred_language: str,
    voice_gender: str,
    history: List[Dict[str, Any]],
    ctx: BoloToolContext,
    db: AsyncSession,
    on_tool_start=None,
) -> Optional[Dict[str, Any]]:
    """
    Primary unbilled Bolo brain using dedicated `BOLO_GEMINI_API_KEY` + live `bolo_tools.py`
    (`gemini-3.5-flash-lite` with `thinkingLevel=MINIMAL` -> optional `gemini-3.8-flash`).
    Never reads billed global keys. Returns None cleanly on 429/timeout/error so caller fails over to Groq.
    """
    api_key = settings.RESOLVED_BOLO_GEMINI_API_KEY
    if not api_key or is_provider_in_cooldown("gemini_bolo") or is_voice_paused_for_day():
        return None

    primary = settings.RESOLVED_BOLO_GEMINI_MODEL
    fallback = settings.RESOLVED_BOLO_GEMINI_FALLBACK_MODEL
    models_to_try: List[str] = [primary]
    if fallback and fallback != primary:
        models_to_try.append(fallback)

    sys_text = build_bolo_system_instruction(
        preferred_language=preferred_language,
        voice_gender=voice_gender,
        session_memory_text=ctx.format_memory_prompt(),
    )
    tool_decls = _gemini_tool_declarations_rest()
    t_total = time.monotonic()
    saw_429_count = 0

    try:
        client = get_shared_bolo_http_client()
        for model_id in models_to_try:
            contents: List[Dict[str, Any]] = []
            for h in (history or [])[-24:]:
                r = "model" if h.get("role") == "assistant" else "user"
                t = str(h.get("text") or "").strip()
                if t:
                    contents.append({"role": r, "parts": [{"text": t}]})
            contents.append({"role": "user", "parts": [{"text": query}]})

            model_failed = False
            gemini_r1_ms = 0
            gemini_r2_ms = 0
            db_tool_ms = 0
            tool_names: List[str] = []
            add_succeeded = False
            last_add_error = ""
            for step in range(3):
                gen_cfg: Dict[str, Any] = {
                    "maxOutputTokens": 160,
                    "thinkingConfig": {"thinkingLevel": "MINIMAL"},
                }
                req_body: Dict[str, Any] = {
                    "system_instruction": {"parts": [{"text": sys_text}]},
                    "contents": contents,
                    "tools": [{"function_declarations": tool_decls}],
                    "generationConfig": gen_cfg,
                }
                url = f"https://generativelanguage.googleapis.com/v1beta/models/{model_id}:generateContent"
                t_call = time.monotonic()
                resp = await client.post(
                    url,
                    headers={
                        "x-goog-api-key": api_key,
                        "Content-Type": "application/json",
                    },
                    json=req_body,
                )
                # Graceful fallback if a secondary Gemini model rejects thinkingConfig
                if resp.status_code == 400 and "thinking" in (getattr(resp, "text", "") or "").lower():
                    req_body["generationConfig"] = {"maxOutputTokens": 160}
                    resp = await client.post(
                        url,
                        headers={
                            "x-goog-api-key": api_key,
                            "Content-Type": "application/json",
                        },
                        json=req_body,
                    )
                call_ms = int((time.monotonic() - t_call) * 1000)
                if step == 0:
                    gemini_r1_ms = call_ms
                else:
                    gemini_r2_ms += call_ms
                if resp.status_code == 429:
                    saw_429_count += 1
                    err_body = (getattr(resp, "text", "") or "")[:240].replace("\n", " ")
                    logger.warning("[Bolo Gemini Tool] HTTP 429 model=%s step=%d body=%s", model_id, step, err_body)
                    model_failed = True
                    break
                if resp.status_code >= 400:
                    err_body = (getattr(resp, "text", "") or "")[:280].replace("\n", " ")
                    logger.warning("[Bolo Gemini Tool] HTTP %d model=%s step=%d body=%s", resp.status_code, model_id, step, err_body)
                    model_failed = True
                    break
                body = resp.json()
                cand = (body.get("candidates") or [{}])[0]
                content = cand.get("content") or {}
                parts = content.get("parts") or []
                fn_calls = [p.get("functionCall") for p in parts if isinstance(p, dict) and isinstance(p.get("functionCall"), dict)]
                if not fn_calls:
                    raw_txt = " ".join(
                        str(p.get("text") or "")
                        for p in parts
                        if isinstance(p, dict) and not p.get("thought") and p.get("text")
                    ).strip()
                    det_lang = (
                        "hi"
                        if preferred_language == "hi"
                        else ("en" if preferred_language == "en" else detect_turn_language(query, preferred_language))
                    )
                    reply = _guard_false_cart_claim(
                        sanitize_spoken_reply(raw_txt),
                        add_succeeded=add_succeeded,
                        last_add_error=last_add_error,
                        lang=det_lang,
                    )
                    if not reply:
                        logger.warning("[Bolo Gemini Tool] empty text model=%s step=%d", model_id, step)
                        model_failed = True
                        break
                    llm_ms = int((time.monotonic() - t_total) * 1000)
                    logger.info(
                        "[Bolo Gemini Tool] ok status=%d model=%s step=%d gemini_r1_ms=%d db_tool_ms=%d gemini_r2_ms=%d llm_ms=%d tools=%s lang=%s reply=%r",
                        resp.status_code,
                        model_id,
                        step,
                        gemini_r1_ms,
                        db_tool_ms,
                        gemini_r2_ms,
                        llm_ms,
                        tool_names,
                        det_lang,
                        reply[:120],
                    )
                    return {
                        "action": "conversation",
                        "reply": reply,
                        "catalog_query": "",
                        "detected_language": det_lang,
                        "ai_provider": "gemini",
                        "gemini_model": model_id,
                        "llm_ms": llm_ms,
                        "gemini_r1_ms": gemini_r1_ms,
                        "db_tool_ms": db_tool_ms,
                        "gemini_r2_ms": gemini_r2_ms,
                        "tool_names": tool_names,
                        "session_state": ctx.export_session_state(),
                        "ui_events": ctx.pop_ui_events(),
                    }
                contents.append({"role": "model", "parts": parts})
                resp_parts: List[Dict[str, Any]] = []
                for fc in fn_calls[:4]:
                    t_name = str(fc.get("name") or "")
                    tool_names.append(t_name)
                    if on_tool_start is not None and t_name in REAL_SEARCH_FILLER_TOOLS:
                        await on_tool_start(t_name)
                    t_args = fc.get("args") if isinstance(fc.get("args"), dict) else {}
                    t_db = time.monotonic()
                    tool_out = await execute_bolo_tool(name=t_name, args=t_args, ctx=ctx, db=db)
                    db_tool_ms += int((time.monotonic() - t_db) * 1000)
                    if t_name in ("add_to_cart", "add_multiple_to_cart"):
                        if tool_out.get("status") == "added" or tool_out.get("success") is True:
                            add_succeeded = True
                        else:
                            last_add_error = str(tool_out.get("error") or tool_out.get("message") or tool_out.get("status") or "unavailable")
                    resp_parts.append({
                        "functionResponse": {
                            "name": t_name,
                            "response": {"result": tool_out},
                        }
                    })
                contents.append({"role": "user", "parts": resp_parts})
            if not model_failed:
                break
        if saw_429_count >= len(models_to_try):
            mark_provider_cooldown("gemini_bolo", 60.0)
    except Exception as exc:
        logger.warning("[Bolo Gemini Tool] exception=%s (%s); failing over to Groq", type(exc).__name__, str(exc)[:180])
        return None
    return None


async def run_conversational_with_failover(
    *,
    query: str,
    turn_type: str,
    preferred_language: str,
    voice_gender: str,
    history: List[Dict[str, Any]],
    cart_items: Optional[List[Dict[str, Any]]],
    active_search: Optional[Dict[str, Any]],
    user_payload: Dict[str, Any],
    latitude: Optional[float],
    longitude: Optional[float],
    db: AsyncSession,
    gemini_generate_fn=None,
    session_state: Optional[Dict[str, Any]] = None,
) -> Tuple[Optional[Dict[str, Any]], str, List[Dict[str, Any]]]:
    """
    Executes unbilled Bolo Gemini (with `bolo_tools.py`) -> Groq (`qwen/qwen3.8-27b` -> `openai/gpt-oss-20b`)
    -> grounded deterministic fallback cleanly while preserving plain-dict session memory.
    """
    ctx = BoloToolContext(
        user_payload=user_payload,
        latitude=latitude,
        longitude=longitude,
        cart_items=cart_items,
        preferred_language=preferred_language,
        history=history,
        session_state=session_state,
        latest_user_query=query,
    )

    # 1) Dedicated unbilled Bolo Gemini brain with live tool calling (zero billed global key fallback)
    bolo_gemini_key = settings.RESOLVED_BOLO_GEMINI_API_KEY
    if bolo_gemini_key and not is_voice_paused_for_day() and not is_provider_in_cooldown("gemini_bolo"):
        if gemini_generate_fn is not None and gemini_generate_fn is not gemini_rest_generate_turn:
            try:
                gem_res = await gemini_generate_fn(
                    query=query,
                    turn_type=turn_type,
                    preferred_language=preferred_language,
                    history=history,
                    cart_items=cart_items,
                    active_search=active_search,
                    api_key_override=bolo_gemini_key,
                )
            except TypeError:
                gem_res = await gemini_generate_fn(
                    query=query,
                    turn_type=turn_type,
                    preferred_language=preferred_language,
                    history=history,
                    cart_items=cart_items,
                    active_search=active_search,
                )
            if isinstance(gem_res, dict) and gem_res.get("action"):
                if isinstance(gem_res.get("reply"), str) and gem_res["reply"].strip():
                    gem_res = {**gem_res, "reply": sanitize_spoken_reply(gem_res["reply"])}
                return gem_res, "gemini", []
        elif turn_type == "user":
            gem_tool_res = await run_gemini_tool_conversation(
                query=query,
                preferred_language=preferred_language,
                voice_gender=voice_gender,
                history=history,
                ctx=ctx,
                db=db,
            )
            if isinstance(gem_tool_res, dict):
                return gem_tool_res, "gemini", gem_tool_res.pop("ui_events", [])
            # Fall straight through to Groq on Gemini 429/timeout/error!

    # 2) Automatic failover to Groq conversational model with full tool calling
    if settings.RESOLVED_BOLO_GROQ_API_KEY and not is_voice_paused_for_day() and not is_provider_in_cooldown("groq") and turn_type == "user":
        groq_res = await run_groq_tool_conversation(
            query=query,
            preferred_language=preferred_language,
            voice_gender=voice_gender,
            history=history,
            ctx=ctx,
            db=db,
        )
        if isinstance(groq_res, dict):
            return groq_res, "groq", groq_res.pop("ui_events", [])
        if is_voice_paused_for_day():
            lim = build_limit_reached_payload(reason="upstream_429")
            return {
                "action": "limit_reached",
                "reply": lim["message_hi"] if preferred_language == "hi" else lim["message_en"],
                "detected_language": preferred_language,
                "limit_reached": True,
                "limit_info": lim,
            }, "limit_guard", []

    # 3) Grounded deterministic fallback — still invokes bolo_tools.py on product queries so cards stay real!
    det = build_deterministic_conversation_response(
        query=query,
        turn_type=turn_type,
        preferred_language=preferred_language,
        history=history,
        cart_items=cart_items,
        active_search=active_search,
        unclear_attempt=ctx.unclear_count + 1,
    )
    if isinstance(det, dict) and det.get("is_unclear"):
        ctx.unclear_count += 1
    elif isinstance(det, dict) and det.get("action") in ("catalog_search", "track_order", "find_stores", "cart_add", "open_cart"):
        ctx.unclear_count = 0
    if turn_type == "user" and isinstance(det, dict) and det.get("action") == "catalog_search":
        cat_q = str(det.get("catalog_query") or query).strip()
        if cat_q:
            tool_out = await execute_bolo_tool(
                name="search_products",
                args={
                    "query": cat_q,
                    "pack_size": det.get("pack_size"),
                },
                ctx=ctx,
                db=db,
            )
            ui_evs = ctx.pop_ui_events()
            if ui_evs:
                reply = build_product_cards_reply(
                    tool_out.get("products") or [],
                    query=cat_q,
                    lang=preferred_language,
                )
                return {
                    **det,
                    "action": "conversation",
                    "reply": reply,
                    "catalog_query": cat_q,
                    "detected_language": preferred_language,
                }, "bolo_tools", ui_evs
    if isinstance(det, dict) and isinstance(det.get("reply"), str) and det["reply"].strip():
        det = {**det, "reply": sanitize_spoken_reply(det["reply"])}
    return det, "fallback", []


async def stream_conversational_with_failover(
    *,
    query: str,
    turn_type: str,
    preferred_language: str,
    voice_gender: str,
    history: List[Dict[str, Any]],
    cart_items: Optional[List[Dict[str, Any]]],
    active_search: Optional[Dict[str, Any]],
    user_payload: Dict[str, Any],
    latitude: Optional[float],
    longitude: Optional[float],
    db: AsyncSession,
    gemini_stream_fn=None,
    session_state: Optional[Dict[str, Any]] = None,
    db_factory=None,
):
    """
    Executes unbilled Bolo Gemini (with `bolo_tools.py`), failing over automatically on 429/503/timeout
    to Groq (`qwen/qwen3.8-27b` -> `openai/gpt-oss-20b`) on a fresh DB session (zero DetachedInstanceError!),
    then grounded deterministic fallback. Always cancels/awaits background tasks in `finally:`.
    """
    ctx = BoloToolContext(
        user_payload=user_payload,
        latitude=latitude,
        longitude=longitude,
        cart_items=cart_items,
        preferred_language=preferred_language,
        history=history,
        session_state=session_state,
        latest_user_query=query,
    )
    bolo_gemini_key = settings.RESOLVED_BOLO_GEMINI_API_KEY
    if bolo_gemini_key and not is_voice_paused_for_day() and not is_provider_in_cooldown("gemini_bolo"):
        if gemini_stream_fn is not None and gemini_stream_fn is not gemini_rest_stream_turn:
            got_final = False
            try:
                gen = gemini_stream_fn(
                    query=query,
                    turn_type=turn_type,
                    preferred_language=preferred_language,
                    history=history,
                    cart_items=cart_items,
                    active_search=active_search,
                    api_key_override=bolo_gemini_key,
                )
            except TypeError:
                gen = gemini_stream_fn(
                    query=query,
                    turn_type=turn_type,
                    preferred_language=preferred_language,
                    history=history,
                    cart_items=cart_items,
                    active_search=active_search,
                )
            async for ev in gen:
                if ev.get("type") == "final":
                    got_final = True
                    data = ev["data"]
                    if isinstance(data, dict) and isinstance(data.get("reply"), str) and data["reply"].strip():
                        data = {**data, "reply": sanitize_spoken_reply(data["reply"])}
                    yield {"type": "final", "provider": "gemini", "data": data, "ui_events": []}
                else:
                    yield ev
            if got_final:
                return
        elif turn_type == "user":
            filler_queue: asyncio.Queue = asyncio.Queue()

            async def _on_tool_start(t_name: str):
                await filler_queue.put({"type": "status", "status": "searching", "kind": "search_filler", "tool": t_name})

            task = asyncio.create_task(
                run_gemini_tool_conversation(
                    query=query,
                    preferred_language=preferred_language,
                    voice_gender=voice_gender,
                    history=history,
                    ctx=ctx,
                    db=db,
                    on_tool_start=_on_tool_start,
                )
            )
            sent_filler = False
            gem_tool_res = None
            try:
                while not task.done():
                    try:
                        ev_f = await asyncio.wait_for(filler_queue.get(), timeout=0.05)
                        if not sent_filler:
                            sent_filler = True
                            yield ev_f
                    except asyncio.TimeoutError:
                        continue
                while not filler_queue.empty():
                    ev_f = filler_queue.get_nowait()
                    if not sent_filler:
                        sent_filler = True
                        yield ev_f
                gem_tool_res = await task
            finally:
                if not task.done():
                    task.cancel()
                    await asyncio.gather(task, return_exceptions=True)
            if isinstance(gem_tool_res, dict):
                ui_events = gem_tool_res.pop("ui_events", [])
                if gem_tool_res.get("reply"):
                    yield {"type": "delta", "delta": gem_tool_res["reply"]}
                yield {"type": "final", "provider": "gemini", "data": gem_tool_res, "ui_events": ui_events}
                return
            # Roll back any dirty/aborted transaction before failing over to Groq on a fresh DB session.
            if db.in_transaction():
                try:
                    await db.rollback()
                except Exception:
                    pass

    if settings.RESOLVED_BOLO_GROQ_API_KEY and not is_voice_paused_for_day() and not is_provider_in_cooldown("groq") and turn_type == "user":
        filler_queue_g: asyncio.Queue = asyncio.Queue()

        async def _on_groq_tool_start(t_name: str):
            await filler_queue_g.put({"type": "status", "status": "searching", "kind": "search_filler", "tool": t_name})

        async def _run_groq_isolated():
            if db_factory is not None:
                async with db_factory() as groq_db:
                    try:
                        return await run_groq_tool_conversation(
                            query=query,
                            preferred_language=preferred_language,
                            voice_gender=voice_gender,
                            history=history,
                            ctx=ctx,
                            db=groq_db,
                            on_tool_start=_on_groq_tool_start,
                        )
                    finally:
                        if groq_db.in_transaction():
                            try:
                                await groq_db.rollback()
                            except Exception:
                                pass
                        await groq_db.close()
            return await run_groq_tool_conversation(
                query=query,
                preferred_language=preferred_language,
                voice_gender=voice_gender,
                history=history,
                ctx=ctx,
                db=db,
                on_tool_start=_on_groq_tool_start,
            )

        task_g = asyncio.create_task(_run_groq_isolated())
        sent_filler_g = False
        groq_res = None
        try:
            while not task_g.done():
                try:
                    ev_f = await asyncio.wait_for(filler_queue_g.get(), timeout=0.05)
                    if not sent_filler_g:
                        sent_filler_g = True
                        yield ev_f
                except asyncio.TimeoutError:
                    continue
            while not filler_queue_g.empty():
                ev_f = filler_queue_g.get_nowait()
                if not sent_filler_g:
                    sent_filler_g = True
                    yield ev_f
            groq_res = await task_g
        finally:
            if not task_g.done():
                task_g.cancel()
                await asyncio.gather(task_g, return_exceptions=True)
        if isinstance(groq_res, dict):
            ui_events = groq_res.pop("ui_events", [])
            if groq_res.get("reply"):
                yield {"type": "delta", "delta": groq_res["reply"]}
            yield {"type": "final", "provider": "groq", "data": groq_res, "ui_events": ui_events}
            return
        if is_voice_paused_for_day():
            lim = build_limit_reached_payload(reason="upstream_429")
            yield {
                "type": "final",
                "provider": "limit_guard",
                "data": {
                    "action": "limit_reached",
                    "reply": lim["message_hi"] if preferred_language == "hi" else lim["message_en"],
                    "detected_language": preferred_language,
                    "limit_reached": True,
                    "limit_info": lim,
                },
                "ui_events": [],
            }
            return

    det = build_deterministic_conversation_response(
        query=query,
        turn_type=turn_type,
        preferred_language=preferred_language,
        history=history,
        cart_items=cart_items,
        active_search=active_search,
        unclear_attempt=ctx.unclear_count + 1,
    )
    if isinstance(det, dict) and det.get("is_unclear"):
        ctx.unclear_count += 1
    elif isinstance(det, dict) and det.get("action") in ("catalog_search", "track_order", "find_stores", "cart_add", "open_cart"):
        ctx.unclear_count = 0
    if turn_type == "user" and isinstance(det, dict) and det.get("action") == "catalog_search":
        cat_q = str(det.get("catalog_query") or query).strip()
        if cat_q:
            yield {"type": "status", "status": "searching", "kind": "search_filler", "tool": "search_products"}
            tool_out = await execute_bolo_tool(
                name="search_products",
                args={"query": cat_q, "pack_size": det.get("pack_size")},
                ctx=ctx,
                db=db,
            )
            ui_evs = ctx.pop_ui_events()
            if ui_evs:
                reply = build_product_cards_reply(tool_out.get("products") or [], query=cat_q, lang=preferred_language)
                yield {"type": "delta", "delta": reply}
                yield {
                    "type": "final",
                    "provider": "bolo_tools",
                    "data": {**det, "action": "conversation", "reply": reply, "catalog_query": cat_q, "session_state": ctx.export_session_state()},
                    "ui_events": ui_evs,
                }
                return
    if det.get("reply") and det.get("action") == "conversation":
        det = {**det, "reply": sanitize_spoken_reply(det["reply"])}
        yield {"type": "delta", "delta": det["reply"]}
    yield {"type": "final", "provider": "fallback", "data": {**det, "session_state": ctx.export_session_state()}, "ui_events": []}
