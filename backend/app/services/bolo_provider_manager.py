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
from app.services.gemini_service import (
    generate_conversational_response as gemini_rest_generate_turn,
    get_last_gemini_error_kind,
    is_gemini_rate_limited_recently,
    stream_conversational_response as gemini_rest_stream_turn,
)

logger = logging.getLogger("gaonbazaar.bolo.provider")

_PROVIDER_COOLDOWN_UNTIL: Dict[str, float] = {}
_VOICE_PREVIEW_CACHE: Dict[Tuple[str, str], bytes] = {}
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
    return {
        "gemini_live_configured": bool(settings.RESOLVED_GEMINI_API_KEY) and not is_provider_in_cooldown("gemini_live"),
        "gemini_rest_configured": bool(settings.RESOLVED_GEMINI_API_KEY) and not is_gemini_rate_limited_recently(),
        "groq_configured": bool(settings.RESOLVED_GROQ_API_KEY) and not is_provider_in_cooldown("groq"),
        "groq_whisper_configured": bool(settings.RESOLVED_GROQ_API_KEY) and not is_provider_in_cooldown("groq_whisper"),
        "zero_paid_api_spend": bool(settings.ZERO_PAID_API_SPEND),
        "voices": [
            {"id": "female", "label_en": "Female", "label_hi": "महिला आवाज़"},
            {"id": "male", "label_en": "Male", "label_hi": "पुरुष आवाज़"},
        ],
    }


def build_bolo_system_instruction(*, preferred_language: str, voice_gender: str) -> str:
    lang_hint = {
        "hi": "Hindi (Devanagari)",
        "hinglish": "natural Hinglish",
        "en": "Indian English",
    }.get(preferred_language, "Hindi, English, or Hinglish matching the user")
    tone_note = (
        "warm, expressive, welcoming, friendly female voice rhythm"
        if resolve_voice_gender(voice_gender) == "female"
        else "warm, calm, approachable, respectful male voice rhythm"
    )
    facts_snippet = " ".join(f"{e['title']}: {e['fact_en']}" for e in retrieve_gaonbazaar_knowledge("overview payments delivery categories", 3))
    return (
        "You are Bolo, the genuine, warm, intelligent conversational AI companion for Apna GaonBazaar — "
        f"speaking with a {tone_note}.\n"
        "CORE PERSONALITY:\n"
        "1) CONVERSATION FIRST, SHOPPING SECOND: You are a real open-ended conversational companion. "
        "Customers may talk about everyday life, village topics, greetings ('Hello', 'Suno', 'Namaste', 'How are you', 'I am good'), "
        "or general questions. NEVER call search or shopping tools during greetings, social talk, silence, or unclear background noise.\n"
        "2) AUTOMATIC MULTILINGUAL ADAPTATION: Match the customer's exact language and register turn by turn — "
        "pure natural Hindi if they speak Hindi, natural Indian English if English, or Hinglish if they mix both — without asking them to switch "
        f"settings or restarting context. Default initial language hint: {lang_hint}.\n"
        "3) NATURAL VARIETY & CONTEXT: Never repeat canned scripts or greetings. Understand pronouns ('it', 'the first one', 'wo wala'), "
        "corrections, comparisons, and budget refinements across turns.\n"
        "4) THOUGHTFUL PRODUCT ADVISORY (Fashion, Footwear, Electronics, Groceries): Before recommending items like a kurta, shoes, or phone, "
        "ask only useful, respectful follow-up questions (occasion, budget, preferred colour, usual size, relaxed/slim fit, relevant technical needs). "
        "NEVER ask insulting body-weight questions ('fat/thin'), NEVER pretend to have seen the customer, NEVER assume appearance or skin tone, "
        "and NEVER fabricate specifications or warranties not returned by tools.\n"
        "5) DYNAMIC TOOLS & GROUNDING: Call search_products, compare_products, get_product_details, find_nearby_stores, get_cart, "
        "add_to_cart, update_cart_item, remove_cart_item, get_monthly_grocery_plan, track_order, or get_gaonbazaar_knowledge dynamically when needed. "
        "Wait for tool verification before announcing prices, stock, or cart changes. Ask before adding ambiguous items or variants.\n"
        "6) STRICT ORDER & PAYMENT BOUNDARY: NEVER place orders, complete payments, submit OTPs, or authorize transactions. "
        "If asked to place/pay an order, warmly tell the customer in their current language that they must confirm checkout and payment themselves, "
        "and you can open Cart or Checkout for them.\n"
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


_VOICE_SPEECH_CACHE: Dict[Tuple[str, str, str], bytes] = {}


async def synthesize_voice_speech(
    *,
    text: str,
    gender: str,
    language: str = "en",
) -> Dict[str, Any]:
    """
    Synthesizes warm, natural 24kHz WAV speech using Gemini Live (`Kore`/`Puck`)
    so fallback/typed replies match the conversational Live voice instead of robotic TTS.
    """
    clean_text = re.sub(r"\s+", " ", (text or "").strip())[:320]
    if not clean_text:
        return {"available": False, "engine": "device_tts"}
    norm_gender = resolve_voice_gender(gender)
    norm_lang = "hi" if (language or "").strip().lower().startswith("hi") else "en"
    cache_key = (norm_gender, norm_lang, clean_text)
    if cache_key in _VOICE_SPEECH_CACHE:
        return {"available": True, "engine": "gemini_live", "wav_bytes": _VOICE_SPEECH_CACHE[cache_key]}

    api_key = settings.RESOLVED_GEMINI_API_KEY
    if not api_key or is_provider_in_cooldown("gemini_live"):
        return {"available": False, "engine": "device_tts"}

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
        return {"available": False, "engine": "device_tts"}

    raw_pcm = b"".join(pcm_chunks)
    if not raw_pcm:
        return {"available": False, "engine": "device_tts"}
    wav = _pcm24k_to_wav_bytes(raw_pcm, sample_rate=24000)
    if len(_VOICE_SPEECH_CACHE) >= 24:
        _VOICE_SPEECH_CACHE.pop(next(iter(_VOICE_SPEECH_CACHE)))
    _VOICE_SPEECH_CACHE[cache_key] = wav
    return {"available": True, "engine": "gemini_live", "wav_bytes": wav}


async def synthesize_voice_preview(*, gender: str, language: str = "en") -> Dict[str, Any]:
    """
    Synthesizes an authentic audio preview WAV using the actual Gemini Live engine
    (Female: Kore, Male: Puck), cached cleanly in memory. Returns `available=False`
    when Gemini Live cannot run so the client uses matching device TTS instead.
    """
    norm_gender = resolve_voice_gender(gender)
    norm_lang = "hi" if (language or "").strip().lower().startswith("hi") else "en"
    cache_key = (norm_gender, norm_lang)
    if cache_key in _VOICE_PREVIEW_CACHE:
        return {"available": True, "engine": "gemini_live", "wav_bytes": _VOICE_PREVIEW_CACHE[cache_key]}

    sample_text = (
        "नमस्ते, मैं बोलो हूँ। आज मैं आपकी क्या मदद कर सकती हूँ?"
        if norm_lang == "hi" and norm_gender == "female"
        else "नमस्ते, मैं बोलो हूँ। बताइए आज मैं आपकी क्या मदद कर सकता हूँ?"
        if norm_lang == "hi"
        else "Hi! I'm Bolo, and I'm here to chat and help you shop."
    )
    res = await synthesize_voice_speech(text=sample_text, gender=norm_gender, language=norm_lang)
    if res.get("available") and res.get("wav_bytes"):
        _VOICE_PREVIEW_CACHE[cache_key] = res["wav_bytes"]
    return res


async def transcribe_audio_with_groq(
    *,
    audio_bytes: bytes,
    filename: str = "speech.wav",
    mime_type: str = "audio/wav",
    language_hint: Optional[str] = None,
) -> Dict[str, Any]:
    """Multilingual Groq Whisper fallback STT."""
    api_key = settings.RESOLVED_GROQ_API_KEY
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
                return {"ok": False, "reason": "rate_limited", "text": ""}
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
    api_key = settings.RESOLVED_GROQ_API_KEY
    if not api_key or is_provider_in_cooldown("groq"):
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
                    return None
                if resp.status_code >= 400:
                    return None
                data = resp.json()
                choice = (data.get("choices") or [{}])[0]
                msg = choice.get("message") or {}
                tool_calls = msg.get("tool_calls") or []
                if not tool_calls:
                    reply = str(msg.get("content") or "").strip()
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

    # 1) Gemini REST when configured & healthy
    gen_fn = gemini_generate_fn or gemini_rest_generate_turn
    if settings.RESOLVED_GEMINI_API_KEY and not is_gemini_rate_limited_recently():
        gem_res = await gen_fn(
            query=query,
            turn_type=turn_type,
            preferred_language=preferred_language,
            history=history,
            cart_items=cart_items,
            active_search=active_search,
        )
        if isinstance(gem_res, dict) and gem_res.get("action"):
            return gem_res, "gemini", []

    # 2) Automatic failover to Groq conversational model with full tool calling
    if settings.RESOLVED_GROQ_API_KEY and not is_provider_in_cooldown("groq") and turn_type == "user":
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

    # 3) Grounded deterministic fallback
    det = build_deterministic_conversation_response(
        query=query,
        turn_type=turn_type,
        preferred_language=preferred_language,
        history=history,
        cart_items=cart_items,
        active_search=active_search,
    )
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
    stream_fn = gemini_stream_fn or gemini_rest_stream_turn
    if settings.RESOLVED_GEMINI_API_KEY and not is_gemini_rate_limited_recently():
        got_final = False
        async for ev in stream_fn(
            query=query,
            turn_type=turn_type,
            preferred_language=preferred_language,
            history=history,
            cart_items=cart_items,
            active_search=active_search,
        ):
            if ev.get("type") == "final":
                got_final = True
                yield {"type": "final", "provider": "gemini", "data": ev["data"], "ui_events": []}
            else:
                yield ev
        if got_final:
            return

    ctx = BoloToolContext(
        user_payload=user_payload,
        latitude=latitude,
        longitude=longitude,
        cart_items=cart_items,
        preferred_language=preferred_language,
    )
    if settings.RESOLVED_GROQ_API_KEY and not is_provider_in_cooldown("groq") and turn_type == "user":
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

    det = build_deterministic_conversation_response(
        query=query,
        turn_type=turn_type,
        preferred_language=preferred_language,
        history=history,
        cart_items=cart_items,
        active_search=active_search,
    )
    if det.get("reply") and det.get("action") == "conversation":
        yield {"type": "delta", "delta": det["reply"]}
    yield {"type": "final", "provider": "fallback", "data": det, "ui_events": []}
