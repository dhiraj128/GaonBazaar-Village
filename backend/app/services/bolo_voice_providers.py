"""Clean swappable STT / LLM+Tools / TTS provider interface for Bolo.

Default `BOLO_VOICE_PROVIDER=free_hybrid` guarantees ₹0 spend on billed Google Cloud keys:
- STT: Groq free-tier `whisper-large-v3-turbo` (`BOLO_GROQ_API_KEY`)
- LLM+Tools: Unbilled `BOLO_GEMINI_API_KEY` -> Groq fallback -> grounded `bolo_tools.py`
- TTS: Microsoft Edge neural Indian voices (`edge-tts==7.4.2`) when `BOLO_TTS_PROVIDER=edge_tts`,
  falling back explicitly to on-device Indian `en-IN`/`hi-IN` voices (`device_tts`).

Future providers (`gemini_live`, `sarvam`) can be enabled via `BOLO_VOICE_PROVIDER`
without changing Customer UI code.
"""
from abc import ABC, abstractmethod
import logging
import re
from typing import Any, Dict, List, Optional

from app.core.config import settings

logger = logging.getLogger("gaonbazaar.bolo.tts")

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
    norm_lang = "hi" if (has_devanagari or lang_low.startswith("hi")) else "en"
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


def sanitize_spoken_reply(text: str, *, max_sentences: int = 3, max_chars: int = 360) -> str:
    """Strips markdown, JSON, raw product IDs, and caps spoken replies to 1-3 short sentences."""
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
    """Default ₹0-risk provider: Groq Whisper STT + Bolo Free-Tier LLM + Edge TTS (with IN device fallback)."""
    name = "free_hybrid"

    def describe(self) -> Dict[str, Any]:
        key, src = settings.RESOLVED_BOLO_GEMINI_KEY_WITH_SOURCE
        tts_mode = "edge_tts" if settings.RESOLVED_BOLO_TTS_PROVIDER == "edge_tts" else "device_tts"
        return {
            "provider": self.name,
            "stt": "groq_whisper" if settings.RESOLVED_BOLO_GROQ_API_KEY else "none",
            "llm": "bolo_gemini" if key else ("groq" if settings.RESOLVED_BOLO_GROQ_API_KEY else "deterministic_tools"),
            "tts": tts_mode,
            "gemini_key_source": src,
            "allow_billed_key": settings.RESOLVED_BOLO_ALLOW_BILLED_KEY,
        }

    def uses_server_tts(self) -> bool:
        return settings.RESOLVED_BOLO_TTS_PROVIDER == "edge_tts"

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
    """Placeholder adapter for future Sarvam AI Indian-voice integration."""
    name = "sarvam"

    def describe(self) -> Dict[str, Any]:
        return {
            "provider": self.name,
            "stt": "sarvam_pending",
            "llm": "bolo_hybrid",
            "tts": "device_tts",
            "gemini_key_source": settings.RESOLVED_BOLO_GEMINI_KEY_SOURCE,
            "allow_billed_key": settings.RESOLVED_BOLO_ALLOW_BILLED_KEY,
        }

    def uses_server_tts(self) -> bool:
        return False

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
        if lang == "hi":
            return f"अभी पास की दुकानों में '{query}' उपलब्ध नहीं मिला। कोई और चीज़ देखनी हो तो बताइए।"
        if lang == "hinglish":
            return f"Abhi paas ki dukaanon mein '{query}' nahi mila. Koi aur size ya item dekhna ho toh bataiye?"
        return f"I couldn't find '{query}' at nearby stores right now. Want to try another item?"

    top = products[0]
    name = str((top.get("name_hi") if lang == "hi" else top.get("name_en")) or top.get("name_en") or "item").strip()
    unit = str(top.get("unit") or "").strip()
    price = top.get("price")
    price_txt = f"₹{float(price):.0f}" if price is not None else ""
    unit_price = f"{unit}, {price_txt}".strip(", ")
    if len(products) == 1:
        if lang == "hi":
            return sanitize_spoken_reply(f"{name} ({unit_price}) उपलब्ध है। क्या इसे कार्ट में जोड़ दूँ?")
        if lang == "hinglish":
            return sanitize_spoken_reply(f"{name} ({unit_price}) mil raha hai. Kya ise cart mein add kar doon?")
        return sanitize_spoken_reply(f"I found {name} ({unit_price}). Would you like me to add it to your cart?")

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
