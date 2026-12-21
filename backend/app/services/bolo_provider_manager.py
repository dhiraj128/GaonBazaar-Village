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
from app.services.ai_service import build_deterministic_conversation_response, detect_turn_language
from app.services.bolo_knowledge import retrieve_gaonbazaar_knowledge
from app.services.bolo_tools import (
    BoloToolContext,
    execute_bolo_tool,
    get_tool_declarations_for_openai,
)
from app.services.bolo_usage_service import (
    build_limit_reached_payload,
    is_voice_paused_for_day,
    mark_voice_paused_for_day,
)
from app.services.bolo_voice_providers import (
    build_product_cards_reply,
    get_active_bolo_provider,
    resolve_edge_tts_voice,
    sanitize_spoken_reply,
    synthesize_edge_tts_mp3,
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
_last_provider_used: ContextVar[str] = ContextVar("last_provider_used", default="gemini")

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
        "groq_configured": bool(bolo_groq_key) and not paused and not is_provider_in_cooldown("groq"),
        "groq_whisper_configured": bool(bolo_groq_key) and not paused and not is_provider_in_cooldown("groq_whisper"),
        "tts_provider": settings.RESOLVED_BOLO_TTS_PROVIDER if active.name == "free_hybrid" else active.describe().get("tts", "device_tts"),
        "uses_server_tts": active.uses_server_tts() and (
            settings.RESOLVED_BOLO_TTS_PROVIDER == "edge_tts" if active.name == "free_hybrid" else not paused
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


def build_bolo_system_instruction(*, preferred_language: str, voice_gender: str) -> str:
    lang_hint = {
        "hi": "strictly natural Hindi (Devanagari)",
        "hinglish": "natural Hinglish matching the customer's words",
        "en": "strictly Indian English",
        "auto": "Hindi, English, or Hinglish automatically mirroring the customer's last turn",
    }.get(preferred_language, "Hindi, English, or Hinglish mirroring the user")
    tone_note = (
        "warm, expressive, friendly Indian female voice"
        if resolve_voice_gender(voice_gender) == "female"
        else "warm, calm, respectful Indian male voice"
    )
    facts_snippet = " ".join(f"{e['title']}: {e['fact_en']}" for e in retrieve_gaonbazaar_knowledge("overview payments delivery categories", 3))
    return (
        "You are Bolo, the warm, human-sounding voice shopping companion for Apna GaonBazaar — "
        f"speaking with a {tone_note}.\n"
        "STRICT SPOKEN STYLE RULES:\n"
        "1) 1-3 SHORT SPOKEN SENTENCES MAX: Keep every reply crisp and natural for voice playback. "
        "NEVER read raw product IDs, JSON, markdown bullets, asterisks, or long price lists aloud.\n"
        "2) ONE CLARIFYING QUESTION AT A TIME: When helping choose items, ask only one short question (size, pack size, or budget) while tools show clickable product cards.\n"
        f"3) LANGUAGE: Reply in {lang_hint}. Respect manual Hindi/English lock if requested.\n"
        "4) CONVERSATION FIRST, SHOPPING SECOND: Never search products on greetings ('Hello', 'Suno', 'Namaste'), casual chat, or noise.\n"
        "5) LIVE GROUNDED TOOLS ONLY: Use search_products, compare_products, get_product_details, find_nearby_stores, get_cart, "
        "add_to_cart, update_cart_item, remove_cart_item, get_monthly_grocery_plan, track_order, or get_gaonbazaar_knowledge. "
        "NEVER hallucinate prices, stock, sizes, or warranties.\n"
        "6) STRICT ORDER & PAYMENT BOUNDARY: NEVER place orders, take payments, or verify OTPs. "
        "Warmly ask the customer to review Cart/Checkout themselves.\n"
        f"VERIFIED PLATFORM FACTS: {facts_snippet}"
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
) -> Dict[str, Any]:
    """
    Synthesizes warm, natural Indian speech via `edge-tts==7.4.2` (MP3, default ₹0 mode)
    or Gemini Live (`Kore`/`Puck`, 24kHz WAV) when `gemini_live` provider is explicitly enabled.
    Always reports `error_reason` explicitly on fallback instead of failing silently.
    """
    clean_text = re.sub(r"\s+", " ", (text or "").strip())[:360]
    if not clean_text:
        return {"available": False, "engine": "device_tts", "voice": "", "media_type": "", "audio_bytes": b"", "error_reason": "empty_text"}
    norm_gender = resolve_voice_gender(gender)
    raw_lang = (language or "").strip().lower()
    norm_lang = "hi" if (raw_lang.startswith("hi") or re.search(r"[\u0900-\u097f]", clean_text)) else "en"
    active = get_active_bolo_provider()
    tts_mode = settings.RESOLVED_BOLO_TTS_PROVIDER if active.name == "free_hybrid" else active.describe().get("tts", "device_tts")

    if tts_mode == "edge_tts":
        cache_key = ("edge_tts", norm_gender, norm_lang, clean_text)
        if cache_key in _VOICE_SPEECH_CACHE:
            cached = _VOICE_SPEECH_CACHE[cache_key]
            return {
                "available": True,
                "engine": cached["engine"],
                "voice": cached["voice"],
                "media_type": cached["media_type"],
                "audio_bytes": cached["audio_bytes"],
                "error_reason": "",
            }
        res = await synthesize_edge_tts_mp3(
            text=clean_text,
            gender=norm_gender,
            language=raw_lang or norm_lang,
        )
        if res.get("available") and res.get("audio_bytes"):
            if len(_VOICE_SPEECH_CACHE) >= 32:
                _VOICE_SPEECH_CACHE.pop(next(iter(_VOICE_SPEECH_CACHE)))
            _VOICE_SPEECH_CACHE[cache_key] = {
                "engine": res["engine"],
                "voice": res["voice"],
                "media_type": res["media_type"],
                "audio_bytes": res["audio_bytes"],
            }
        return res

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
    cache_key = (tts_mode, norm_gender, norm_lang)
    if cache_key in _VOICE_PREVIEW_CACHE:
        cached = _VOICE_PREVIEW_CACHE[cache_key]
        out = {
            "available": True,
            "engine": cached["engine"],
            "voice": cached["voice"],
            "media_type": cached["media_type"],
            "audio_bytes": cached["audio_bytes"],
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
    res = await synthesize_voice_speech(text=sample_text, gender=norm_gender, language=norm_lang)
    audio_b = res.get("audio_bytes") or res.get("wav_bytes")
    if res.get("available") and audio_b:
        _VOICE_PREVIEW_CACHE[cache_key] = {
            "engine": res.get("engine") or tts_mode,
            "voice": res.get("voice") or resolve_edge_tts_voice(norm_gender, norm_lang, sample_text),
            "media_type": res.get("media_type") or "audio/wav",
            "audio_bytes": audio_b,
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

    try:
        async with httpx.AsyncClient(timeout=12.0) as client:
            resp = await client.post(
                "https://api.groq.com/openai/v1/audio/transcriptions",
                headers={"Authorization": f"Bearer {api_key}"},
                data=data,
                files=files,
            )
            if resp.status_code == 429:
                ra = resp.headers.get("Retry-After")
                mark_provider_cooldown("groq_whisper", float(ra) if ra and ra.isdigit() else 60.0)
                mark_voice_paused_for_day("upstream_429")
                return {"ok": False, "reason": "upstream_429", "limit_reached": True, "text": ""}
            if resp.status_code >= 400:
                return {"ok": False, "reason": f"http_{resp.status_code}", "text": ""}
            body = resp.json()
            return {
                "ok": True,
                "text": str(body.get("text") or "").strip(),
                "detected_language": detect_turn_language(str(body.get("text") or ""), language_hint or "en"),
                "provider": "groq_whisper",
            }
    except Exception as exc:
        logger.warning("Groq Whisper transcription failed: %s", type(exc).__name__)
        return {"ok": False, "reason": "connection", "text": ""}


async def run_groq_tool_conversation(
    *,
    query: str,
    preferred_language: str,
    voice_gender: str,
    history: List[Dict[str, Any]],
    ctx: BoloToolContext,
    db: AsyncSession,
) -> Optional[Dict[str, Any]]:
    """
    Runs Groq Chat Completions with live tool calling and preserves multi-turn context across failover.
    """
    api_key = settings.RESOLVED_BOLO_GROQ_API_KEY
    if not api_key or is_provider_in_cooldown("groq") or is_voice_paused_for_day():
        return None

    messages: List[Dict[str, Any]] = [
        {
            "role": "system",
            "content": build_bolo_system_instruction(
                preferred_language=preferred_language,
                voice_gender=voice_gender,
            ),
        }
    ]
    for h in (history or [])[-8:]:
        r = "assistant" if h.get("role") == "assistant" else "user"
        t = str(h.get("text") or "").strip()
        if t:
            messages.append({"role": r, "content": t})
    messages.append({"role": "user", "content": query})

    tools = get_tool_declarations_for_openai()
    try:
        async with httpx.AsyncClient(timeout=10.0) as client:
            for _ in range(3):
                resp = await client.post(
                    "https://api.groq.com/openai/v1/chat/completions",
                    headers={"Authorization": f"Bearer {api_key}", "Content-Type": "application/json"},
                    json={
                        "model": settings.GROQ_MODEL,
                        "messages": messages,
                        "tools": tools,
                        "tool_choice": "auto",
                        "temperature": 0.45,
                        "max_tokens": 350,
                    },
                )
                if resp.status_code == 429:
                    ra = resp.headers.get("Retry-After")
                    mark_provider_cooldown("groq", float(ra) if ra and ra.isdigit() else 60.0)
                    mark_voice_paused_for_day("upstream_429")
                    return None
                if resp.status_code >= 400:
                    return None
                data = resp.json()
                choice = (data.get("choices") or [{}])[0]
                msg = choice.get("message") or {}
                tool_calls = msg.get("tool_calls") or []
                if not tool_calls:
                    reply = sanitize_spoken_reply(str(msg.get("content") or "").strip())
                    if not reply:
                        return None
                    return {
                        "action": "conversation",
                        "reply": reply,
                        "catalog_query": "",
                        "detected_language": detect_turn_language(query, preferred_language),
                        "ai_provider": "groq",
                        "ui_events": ctx.pop_ui_events(),
                    }
                messages.append(msg)
                for tc in tool_calls[:4]:
                    fn = tc.get("function") or {}
                    t_name = str(fn.get("name") or "")
                    try:
                        t_args = json.loads(fn.get("arguments") or "{}")
                    except json.JSONDecodeError:
                        t_args = {}
                    tool_out = await execute_bolo_tool(name=t_name, args=t_args, ctx=ctx, db=db)
                    messages.append({
                        "role": "tool",
                        "tool_call_id": tc.get("id") or t_name,
                        "content": json.dumps(tool_out, ensure_ascii=False),
                    })
    except Exception as exc:
        logger.warning("Groq conversation failover error: %s", type(exc).__name__)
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
) -> Tuple[Optional[Dict[str, Any]], str, List[Dict[str, Any]]]:
    """
    Executes Gemini REST -> Groq -> deterministic fallback cleanly while preserving context.
    Returns (result_dict, provider_name, ui_events).
    """
    ctx = BoloToolContext(
        user_payload=user_payload,
        latitude=latitude,
        longitude=longitude,
        cart_items=cart_items,
        preferred_language=preferred_language,
    )

    # 1) Dedicated unbilled Bolo Gemini REST when configured & healthy
    bolo_gemini_key = settings.RESOLVED_BOLO_GEMINI_API_KEY
    gen_fn = gemini_generate_fn or gemini_rest_generate_turn
    if bolo_gemini_key and not is_voice_paused_for_day() and not is_gemini_rate_limited_recently():
        try:
            gem_res = await gen_fn(
                query=query,
                turn_type=turn_type,
                preferred_language=preferred_language,
                history=history,
                cart_items=cart_items,
                active_search=active_search,
                api_key_override=bolo_gemini_key,
            )
        except TypeError:
            gem_res = await gen_fn(
                query=query,
                turn_type=turn_type,
                preferred_language=preferred_language,
                history=history,
                cart_items=cart_items,
                active_search=active_search,
            )
        if get_last_gemini_error_kind() == "rate_limit":
            mark_voice_paused_for_day("upstream_429")
            lim = build_limit_reached_payload(reason="upstream_429")
            return {
                "action": "limit_reached",
                "reply": lim["message_hi"] if preferred_language == "hi" else lim["message_en"],
                "detected_language": preferred_language,
                "limit_reached": True,
                "limit_info": lim,
            }, "limit_guard", []
        if isinstance(gem_res, dict) and gem_res.get("action"):
            if isinstance(gem_res.get("reply"), str) and gem_res["reply"].strip():
                gem_res = {**gem_res, "reply": sanitize_spoken_reply(gem_res["reply"])}
            return gem_res, "gemini", []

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
    )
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
):
    """
    Streams SSE events from Gemini REST, automatically failing over to Groq tool conversation
    or deterministic fallback while keeping conversation context intact.
    """
    bolo_gemini_key = settings.RESOLVED_BOLO_GEMINI_API_KEY
    stream_fn = gemini_stream_fn or gemini_rest_stream_turn
    if bolo_gemini_key and not is_voice_paused_for_day() and not is_gemini_rate_limited_recently():
        got_final = False
        try:
            gen = stream_fn(
                query=query,
                turn_type=turn_type,
                preferred_language=preferred_language,
                history=history,
                cart_items=cart_items,
                active_search=active_search,
                api_key_override=bolo_gemini_key,
            )
        except TypeError:
            gen = stream_fn(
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
        if get_last_gemini_error_kind() == "rate_limit":
            mark_voice_paused_for_day("upstream_429")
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

    ctx = BoloToolContext(
        user_payload=user_payload,
        latitude=latitude,
        longitude=longitude,
        cart_items=cart_items,
        preferred_language=preferred_language,
    )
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
    )
    if turn_type == "user" and isinstance(det, dict) and det.get("action") == "catalog_search":
        cat_q = str(det.get("catalog_query") or query).strip()
        if cat_q:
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
                    "data": {**det, "action": "conversation", "reply": reply, "catalog_query": cat_q},
                    "ui_events": ui_evs,
                }
                return
    if det.get("reply") and det.get("action") == "conversation":
        det = {**det, "reply": sanitize_spoken_reply(det["reply"])}
        yield {"type": "delta", "delta": det["reply"]}
    yield {"type": "final", "provider": "fallback", "data": det, "ui_events": []}
