"""Clean swappable STT / LLM+Tools / TTS provider interface for Bolo.

Default `BOLO_VOICE_PROVIDER=free_hybrid` guarantees ₹0 spend on billed Google Cloud keys:
- STT: Groq free-tier `whisper-large-v3-turbo` (`GROQ_API_KEY` / `BOLO_GROQ_API_KEY`)
- LLM+Tools: Unbilled `BOLO_GEMINI_API_KEY` -> Groq (`qwen/qwen3.8-27b` -> `openai/gpt-oss-20b`) -> grounded `bolo_tools.py`
- TTS: Sarvam AI `bulbul:v4-flash` (`SARVAM_API_KEY`, guarded by `BOLO_SARVAM_DAILY_CHAR_CAP`)
  -> `edge-tts==7.4.2` neural Indian voices -> on-device `en-IN`/`hi-IN` (`device_tts`).

Future providers (`gemini_live`, `sarvam`) can be enabled via `BOLO_VOICE_PROVIDER`
without changing Customer UI code.
"""
from abc import ABC, abstractmethod
import base64
import logging
import os
import re
import time
from typing import Any, Dict, List, Optional, Tuple

import httpx

from app.core.config import settings
from app.services.ai_service import detect_turn_language
from app.services.bolo_usage_service import (
    can_spend_sarvam_chars,
    estimate_sarvam_cost_inr,
    record_sarvam_chars,
)

logger = logging.getLogger("gaonbazaar.bolo.tts")

_SHARED_POOLED_CLIENT: Optional[httpx.AsyncClient] = None


def get_shared_bolo_http_client() -> httpx.AsyncClient:
    """Reuses a single keep-alive pooled httpx.AsyncClient across Gemini, Groq, Whisper, and Sarvam."""
    global _SHARED_POOLED_CLIENT
    if _SHARED_POOLED_CLIENT is None or _SHARED_POOLED_CLIENT.is_closed:
        _SHARED_POOLED_CLIENT = httpx.AsyncClient(
            timeout=12.0,
            limits=httpx.Limits(max_keepalive_connections=12, max_connections=24, keepalive_expiry=60.0),
        )
    return _SHARED_POOLED_CLIENT


def resolve_sarvam_speaker(
    gender: str,
    language: str = "hi",
    text: str = "",
    *,
    force_language: bool = False,
) -> Tuple[str, str]:
    """Maps gender + detected language/script to a verified `bulbul:v4-flash` speaker & BCP-47 code."""
    norm_gender = "male" if (gender or "").strip().lower() == "male" else "female"
    lang_low = (language or "").strip().lower()
    if force_language:
        use_hi = lang_low.startswith("hi") or lang_low in ("hinglish", "bhojpuri")
    elif lang_low in ("hi", "hi-in", "hinglish", "bhojpuri") or lang_low.startswith("hi"):
        use_hi = True
    elif lang_low in ("en", "en-in") and not re.search(r"[\u0900-\u097f]", text or ""):
        use_hi = detect_turn_language(text or "", "en") in ("hi", "hinglish", "bhojpuri")
    else:
        use_hi = detect_turn_language(text or "", "hi" if lang_low != "en" else "en") in ("hi", "hinglish", "bhojpuri")

    if use_hi:
        if norm_gender == "male":
            spk = (os.getenv("BOLO_SARVAM_SPEAKER_HI_MALE") or settings.BOLO_SARVAM_SPEAKER_HI_MALE or "shubh_hi_ecomm").strip()
        else:
            spk = (os.getenv("BOLO_SARVAM_SPEAKER_HI_FEMALE") or settings.BOLO_SARVAM_SPEAKER_HI_FEMALE or "simran_hi_conversation").strip()
        return spk, "hi-IN"

    if norm_gender == "male":
        spk = (os.getenv("BOLO_SARVAM_SPEAKER_EN_MALE") or settings.BOLO_SARVAM_SPEAKER_EN_MALE or "shubh_enhi_ads").strip()
    else:
        spk = (os.getenv("BOLO_SARVAM_SPEAKER_EN_FEMALE") or settings.BOLO_SARVAM_SPEAKER_EN_FEMALE or "simran_en_customer").strip()
    return spk, "en-IN"


async def synthesize_sarvam_tts_mp3(
    *,
    text: str,
    gender: str,
    language: str = "hi",
    force_language: bool = False,
) -> Dict[str, Any]:
    """Synthesizes natural Indian MP3 speech via Sarvam `bulbul:v4-flash` with strict daily char cap."""
    clean_text = re.sub(r"\s+", " ", (text or "").strip())[:360]
    speaker, lang_code = resolve_sarvam_speaker(
        gender,
        language,
        clean_text,
        force_language=force_language,
    )
    model = settings.RESOLVED_BOLO_SARVAM_MODEL
    chars = len(clean_text)

    if not clean_text:
        return {
            "available": False,
            "engine": "device_tts",
            "voice": speaker,
            "model": model,
            "lang_code": lang_code,
            "chars": 0,
            "cost_inr": 0.0,
            "tts_ms": 0,
            "media_type": "",
            "audio_bytes": b"",
            "error_reason": "empty_text",
        }

    api_key = settings.RESOLVED_SARVAM_API_KEY
    if not api_key:
        logger.warning("[Bolo Sarvam TTS] skipped: SARVAM_API_KEY not configured")
        return {
            "available": False,
            "engine": "device_tts",
            "voice": speaker,
            "model": model,
            "lang_code": lang_code,
            "chars": chars,
            "cost_inr": 0.0,
            "tts_ms": 0,
            "media_type": "",
            "audio_bytes": b"",
            "error_reason": "sarvam_api_key_missing",
        }

    allowed, used, cap = can_spend_sarvam_chars(chars)
    if not allowed:
        reason = f"sarvam_daily_char_cap_exceeded:{used}+{chars}>{cap}"
        logger.warning("[Bolo Sarvam TTS] blocked by daily cap (%s)", reason)
        return {
            "available": False,
            "engine": "device_tts",
            "voice": speaker,
            "model": model,
            "lang_code": lang_code,
            "chars": chars,
            "cost_inr": 0.0,
            "tts_ms": 0,
            "media_type": "",
            "audio_bytes": b"",
            "error_reason": reason,
        }

    t0 = time.monotonic()
    sample_rate = settings.RESOLVED_BOLO_SARVAM_SAMPLE_RATE
    bitrate = settings.RESOLVED_BOLO_SARVAM_BITRATE
    pace = settings.RESOLVED_BOLO_SARVAM_PACE
    temperature = settings.RESOLVED_BOLO_SARVAM_TEMP
    payload: Dict[str, Any] = {
        "text": clean_text,
        "language_code": lang_code,
        "model": model,
        "speaker": speaker,
        "output_audio_codec": "mp3",
        "speech_sample_rate": sample_rate,
        "output_audio_bitrate": bitrate,
        "pace": pace,
        "temperature": temperature,
    }
    minimal_payload: Dict[str, Any] = {
        "text": clean_text,
        "language_code": lang_code,
        "model": model,
        "speaker": speaker,
        "output_audio_codec": "mp3",
    }
    headers = {
        "api-subscription-key": api_key,
        "Content-Type": "application/json",
    }
    try:
        client = get_shared_bolo_http_client()
        resp = await client.post(
            "https://api.sarvam.ai/text-to-speech",
            headers=headers,
            json=payload,
        )
        # If Sarvam rejects optional bitrate/sample_rate/pace/temperature on this endpoint, retry once with minimal payload.
        if resp.status_code == 400:
            err_preview = (getattr(resp, "text", "") or "").lower()
            if any(k in err_preview for k in ("bitrate", "sample_rate", "pace", "temperature", "extra", "unknown")):
                logger.info("[Bolo Sarvam TTS] retrying minimal payload after HTTP 400 (%s)", err_preview[:120])
                resp = await client.post(
                    "https://api.sarvam.ai/text-to-speech",
                    headers=headers,
                    json=minimal_payload,
                )
        tts_ms = int((time.monotonic() - t0) * 1000)
        if resp.status_code >= 400:
            err_body = (resp.text or "")[:280].replace("\n", " ")
            reason = f"sarvam_http_{resp.status_code}:{err_body[:160]}"
            logger.warning(
                "[Bolo Sarvam TTS] http_error status=%d model=%s speaker=%s lang=%s tts_ms=%d body=%s",
                resp.status_code,
                model,
                speaker,
                lang_code,
                tts_ms,
                err_body,
            )
            return {
                "available": False,
                "engine": "device_tts",
                "voice": speaker,
                "model": model,
                "lang_code": lang_code,
                "chars": chars,
                "cost_inr": 0.0,
                "tts_ms": tts_ms,
                "media_type": "",
                "audio_bytes": b"",
                "error_reason": reason,
            }
        data = resp.json()
        audios = data.get("audios") or []
        if not audios or not isinstance(audios[0], str):
            raise ValueError("Missing base64 audio in Sarvam response")
        mp3_bytes = base64.b64decode(audios[0])
        if not mp3_bytes:
            raise ValueError("Decoded Sarvam audio is empty")
        total_used = record_sarvam_chars(chars)
        cost_inr = estimate_sarvam_cost_inr(chars)
        logger.info(
            "[Bolo Sarvam TTS] ok model=%s sr=%d bitrate=%s speaker=%s lang=%s chars=%d used_today=%d/%d cost_inr=%.4f mp3_bytes=%d tts_ms=%d",
            model,
            sample_rate,
            bitrate,
            speaker,
            lang_code,
            chars,
            total_used,
            cap,
            cost_inr,
            len(mp3_bytes),
            tts_ms,
        )
        return {
            "available": True,
            "engine": "sarvam",
            "voice": speaker,
            "model": model,
            "lang_code": lang_code,
            "chars": chars,
            "cost_inr": cost_inr,
            "tts_ms": tts_ms,
            "media_type": "audio/mpeg",
            "audio_bytes": mp3_bytes,
            "error_reason": "",
        }
    except Exception as exc:
        tts_ms = int((time.monotonic() - t0) * 1000)
        reason = f"sarvam_error:{type(exc).__name__}:{str(exc)[:140]}"
        logger.warning(
            "[Bolo Sarvam TTS] exception model=%s speaker=%s lang=%s tts_ms=%d err=%s",
            model,
            speaker,
            lang_code,
            tts_ms,
            reason,
        )
        return {
            "available": False,
            "engine": "device_tts",
            "voice": speaker,
            "model": model,
            "lang_code": lang_code,
            "chars": chars,
            "cost_inr": 0.0,
            "tts_ms": tts_ms,
            "media_type": "",
            "audio_bytes": b"",
            "error_reason": reason,
        }

EDGE_TTS_VOICE_MAP: Dict[tuple[str, str], str] = {
    ("hi", "female"): "hi-IN-SwaraNeural",
    ("hi", "male"): "hi-IN-MadhurNeural",
    ("en", "female"): "en-IN-NeerjaNeural",
    ("en", "male"): "en-IN-PrabhatNeural",
}


def resolve_edge_tts_voice(gender: str, language: str = "en", text: str = "") -> str:
    """Maps gender + language/script to a neural Indian Edge TTS voice."""
    norm_gender = "male" if (gender or "").strip().lower() == "male" else "female"
    has_devanagari = bool(re.search(r"[\u0900-\u097f]", text or ""))
    lang_low = (language or "").strip().lower()
    norm_lang = "hi" if (has_devanagari or lang_low.startswith("hi") or lang_low in ("hinglish", "bhojpuri")) else "en"
    return EDGE_TTS_VOICE_MAP[(norm_lang, norm_gender)]


async def synthesize_edge_tts_mp3(
    *,
    text: str,
    gender: str,
    language: str = "en",
) -> Dict[str, Any]:
    """Synthesizes neural Indian MP3 speech via `edge-tts` with exactly one retry on transient empty/incomplete audio."""
    clean_text = re.sub(r"\s+", " ", (text or "").strip())[:360]
    voice_name = resolve_edge_tts_voice(gender, language, clean_text)
    if not clean_text:
        return {
            "available": False,
            "engine": "device_tts",
            "voice": voice_name,
            "media_type": "",
            "audio_bytes": b"",
            "error_reason": "empty_text",
        }

    try:
        import edge_tts
        from edge_tts.exceptions import (
            ConnectionClosedBeforeAudio,
            IncompleteAudio,
            NoAudioReceived,
        )
    except Exception as exc:
        reason = f"edge_tts_import_error:{type(exc).__name__}"
        logger.warning("Bolo edge-tts import failed: %s", reason)
        return {
            "available": False,
            "engine": "device_tts",
            "voice": voice_name,
            "media_type": "",
            "audio_bytes": b"",
            "error_reason": reason,
        }

    retryable = (NoAudioReceived, IncompleteAudio, ConnectionClosedBeforeAudio)
    last_reason = ""
    for attempt in (1, 2):
        chunks: List[bytes] = []
        try:
            comm = edge_tts.Communicate(
                clean_text,
                voice_name,
                rate="+0%",
                connect_timeout=6,
                receive_timeout=12,
                max_retries=1,
            )
            async for chunk in comm.stream():
                if chunk.get("type") == "audio" and chunk.get("data"):
                    chunks.append(bytes(chunk["data"]))
            mp3_bytes = b"".join(chunks)
            if not mp3_bytes:
                raise NoAudioReceived("Empty audio payload from edge-tts")
            logger.info(
                "[Bolo edge-tts] ok voice=%s attempt=%d bytes=%d text=%r",
                voice_name,
                attempt,
                len(mp3_bytes),
                clean_text[:80],
            )
            return {
                "available": True,
                "engine": "edge_tts",
                "voice": voice_name,
                "media_type": "audio/mpeg",
                "audio_bytes": mp3_bytes,
                "error_reason": "",
            }
        except retryable as exc:
            last_reason = f"{type(exc).__name__}: {str(exc)[:140]}"
            logger.warning(
                "[Bolo edge-tts] transient failure voice=%s attempt=%d err=%s",
                voice_name,
                attempt,
                last_reason,
            )
            if attempt == 1:
                continue
        except Exception as exc:
            last_reason = f"{type(exc).__name__}: {str(exc)[:180]}"
            logger.warning(
                "[Bolo edge-tts] failed voice=%s attempt=%d err=%s",
                voice_name,
                attempt,
                last_reason,
            )
            break

    return {
        "available": False,
        "engine": "device_tts",
        "voice": voice_name,
        "media_type": "",
        "audio_bytes": b"",
        "error_reason": last_reason or "unknown_edge_tts_error",
    }


def sanitize_spoken_reply(text: str, *, max_sentences: int = 2, max_chars: int = 200) -> str:
    """Strips markdown, JSON, raw product IDs, and caps spoken replies to 1-2 crisp sentences."""
    if not text:
        return ""
    clean = str(text)
    # Remove fenced code blocks or raw JSON object blobs
    clean = re.sub(r"```.*?```", " ", clean, flags=re.DOTALL)
    clean = re.sub(r"\{[^{}]*\}", " ", clean)
    # Remove raw internal IDs (prd_xxx, cat_xxx, str_xxx, UUIDs)
    clean = re.sub(
        r"\b(?:prd|cat|str|ord|rev|usr|vnd)_[A-Za-z0-9_-]{3,}\b",
        "",
        clean,
        flags=re.IGNORECASE,
    )
    clean = re.sub(
        r"\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b",
        "",
        clean,
        flags=re.IGNORECASE,
    )
    # Strip markdown bullets, headings, bold/italic markers
    clean = re.sub(r"(?m)^\s*[-*•#]+\s+", "", clean)
    clean = clean.replace("**", "").replace("__", "").replace("`", "")
    clean = re.sub(r"\s+", " ", clean).strip(" ,;:-")
    if not clean:
        return ""
    # Split into crisp sentences (supporting Devanagari danda `।`)
    parts = [p.strip() for p in re.split(r"(?<=[.!?।])\s+", clean) if p.strip()]
    if len(parts) > max_sentences:
        clean = " ".join(parts[:max_sentences]).strip()
    if len(clean) > max_chars:
        trimmed = clean[:max_chars].rsplit(" ", 1)[0].strip()
        clean = (trimmed or clean[:max_chars]).rstrip(",;:") + "."
    return clean


class BoloVoiceProvider(ABC):
    name: str = "base"

    @abstractmethod
    def describe(self) -> Dict[str, Any]:
        """Non-secret provider capability descriptor."""

    @abstractmethod
    def uses_server_tts(self) -> bool:
        """True only if provider intentionally synthesizes cloud TTS audio."""

    @abstractmethod
    def allows_gemini_live_ws(self) -> bool:
        """True only when paid/explicit Gemini Live WebSocket relay is active."""


class FreeHybridVoiceProvider(BoloVoiceProvider):
    """Default ₹0-Google-risk provider: Groq Whisper STT + Groq/Gemini LLM + Sarvam/Edge TTS (IN fallback)."""
    name = "free_hybrid"

    def describe(self) -> Dict[str, Any]:
        key, src = settings.RESOLVED_BOLO_GEMINI_KEY_WITH_SOURCE
        req_tts = settings.RESOLVED_BOLO_TTS_PROVIDER
        if req_tts == "sarvam":
            tts_mode = "sarvam" if settings.RESOLVED_SARVAM_API_KEY else "edge_tts"
        elif req_tts == "edge_tts":
            tts_mode = "edge_tts"
        else:
            tts_mode = "device_tts"
        return {
            "provider": self.name,
            "stt": "groq_whisper" if settings.RESOLVED_BOLO_GROQ_API_KEY else "none",
            "llm": "bolo_gemini" if key else ("groq" if settings.RESOLVED_BOLO_GROQ_API_KEY else "deterministic_tools"),
            "tts": tts_mode,
            "sarvam_key": bool(settings.RESOLVED_SARVAM_API_KEY),
            "sarvam_model": settings.RESOLVED_BOLO_SARVAM_MODEL,
            "groq_model": settings.RESOLVED_BOLO_GROQ_MODEL,
            "gemini_key_source": src,
            "allow_billed_key": settings.RESOLVED_BOLO_ALLOW_BILLED_KEY,
        }

    def uses_server_tts(self) -> bool:
        return settings.RESOLVED_BOLO_TTS_PROVIDER in ("sarvam", "edge_tts")

    def allows_gemini_live_ws(self) -> bool:
        return False


class GeminiLiveVoiceProvider(BoloVoiceProvider):
    """Optional future provider for full-duplex Gemini Live WebSocket sessions."""
    name = "gemini_live"

    def describe(self) -> Dict[str, Any]:
        key, src = settings.RESOLVED_BOLO_GEMINI_KEY_WITH_SOURCE
        return {
            "provider": self.name,
            "stt": "gemini_live" if key else "none",
            "llm": "gemini_live" if key else "none",
            "tts": "gemini_live" if key else "device_tts",
            "gemini_key_source": src,
            "allow_billed_key": settings.RESOLVED_BOLO_ALLOW_BILLED_KEY,
        }

    def uses_server_tts(self) -> bool:
        return bool(settings.RESOLVED_BOLO_GEMINI_API_KEY)

    def allows_gemini_live_ws(self) -> bool:
        return bool(settings.RESOLVED_BOLO_GEMINI_API_KEY)


class SarvamVoiceProvider(BoloVoiceProvider):
    """Sarvam AI `bulbul:v4-flash` Indian voice adapter (with Groq STT/LLM and Edge/IN device fallback)."""
    name = "sarvam"

    def describe(self) -> Dict[str, Any]:
        has_key = bool(settings.RESOLVED_SARVAM_API_KEY)
        return {
            "provider": self.name,
            "stt": "groq_whisper" if settings.RESOLVED_BOLO_GROQ_API_KEY else "none",
            "llm": "groq" if settings.RESOLVED_BOLO_GROQ_API_KEY else "deterministic_tools",
            "tts": "sarvam" if has_key else "edge_tts",
            "sarvam_key": has_key,
            "sarvam_model": settings.RESOLVED_BOLO_SARVAM_MODEL,
            "groq_model": settings.RESOLVED_BOLO_GROQ_MODEL,
            "gemini_key_source": settings.RESOLVED_BOLO_GEMINI_KEY_SOURCE,
            "allow_billed_key": settings.RESOLVED_BOLO_ALLOW_BILLED_KEY,
        }

    def uses_server_tts(self) -> bool:
        return True

    def allows_gemini_live_ws(self) -> bool:
        return False


def get_active_bolo_provider() -> BoloVoiceProvider:
    import os
    raw = (os.getenv("BOLO_VOICE_PROVIDER") or settings.BOLO_VOICE_PROVIDER or "free_hybrid").strip().lower()
    if raw == "gemini_live":
        return GeminiLiveVoiceProvider()
    if raw == "sarvam":
        return SarvamVoiceProvider()
    return FreeHybridVoiceProvider()


def build_product_cards_reply(
    products: List[Dict[str, Any]],
    *,
    query: str,
    lang: str,
) -> str:
    """Concise 1-2 sentence spoken response grounded strictly in real catalog cards."""
    if not products:
        if lang == "bhojpuri":
            return f"अभी लगे के दुकान में '{query}' उपलब्ध नइखे। कवनो आउर सामान देखे के हो त बताईं।"
        if lang == "hi":
            return f"अभी पास की दुकानों में '{query}' उपलब्ध नहीं मिला। कोई और चीज़ देखनी हो तो बताइए।"
        if lang == "hinglish":
            return f"Abhi paas ki dukaanon mein '{query}' nahi mila. Koi aur size ya item dekhna ho toh bataiye?"
        return f"I couldn't find '{query}' at nearby stores right now. Want to try another item?"

    top = products[0]
    name = str((top.get("name_hi") if lang in ("hi", "bhojpuri") else top.get("name_en")) or top.get("name_en") or "item").strip()
    unit = str(top.get("unit") or "").strip()
    price = top.get("price")
    price_txt = f"₹{float(price):.0f}" if price is not None else ""
    unit_price = f"{unit}, {price_txt}".strip(", ")
    if len(products) == 1:
        if lang == "bhojpuri":
            return sanitize_spoken_reply(f"{name} ({unit_price}) उपलब्ध बा। का एकरा के कार्ट में जोड़ दीं?")
        if lang == "hi":
            return sanitize_spoken_reply(f"{name} ({unit_price}) उपलब्ध है। क्या इसे कार्ट में जोड़ दूँ?")
        if lang == "hinglish":
            return sanitize_spoken_reply(f"{name} ({unit_price}) mil raha hai. Kya ise cart mein add kar doon?")
        return sanitize_spoken_reply(f"I found {name} ({unit_price}). Would you like me to add it to your cart?")

    if lang == "bhojpuri":
        return sanitize_spoken_reply(
            f"{len(products)} गो विकल्प मिलल बा, जइसे {name} ({unit_price})। कवन साइज या पैक चाहीं?"
        )
    if lang == "hi":
        return sanitize_spoken_reply(
            f"{len(products)} विकल्प मिले हैं, जैसे {name} ({unit_price})। कौन-सा साइज या पैक चाहिए?"
        )
    if lang == "hinglish":
        return sanitize_spoken_reply(
            f"{len(products)} options mile hain, jaise {name} ({unit_price}). Kaunsa size ya pack chahiye?"
        )
    return sanitize_spoken_reply(
        f"I found {len(products)} options, starting with {name} ({unit_price}). Which size or pack works for you?"
    )
