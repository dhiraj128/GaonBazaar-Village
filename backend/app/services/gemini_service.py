import asyncio
from contextvars import ContextVar
import importlib.util
import json
import logging
import re
import time
from typing import Any, Dict, List, Optional

import httpx

from app.core.config import settings

logger = logging.getLogger("gaonbazaar.gemini")

_last_gemini_error_kind: ContextVar[Optional[str]] = ContextVar("last_gemini_error_kind", default=None)
_MODEL_RATE_LIMITED_UNTIL: Dict[str, float] = {}
_GEMINI_FALLBACK_MODELS = (
    "gemini-3.5-flash-lite",
    "gemini-3.1-flash-lite",
    "gemini-3.6-flash",
)
_GEMINI_CONVERSATION_MODELS = (
    "gemini-3.5-flash-lite",
    "gemini-3.1-flash-lite",
    "gemini-3.6-flash",
)
_ORIGINAL_ASYNC_CLIENT = httpx.AsyncClient
_SHARED_HTTP_CLIENT: Optional[httpx.AsyncClient] = None
_CACHED_GENAI_CLIENTS: Dict[str, Any] = {}


def _get_shared_http_client() -> httpx.AsyncClient:
    global _SHARED_HTTP_CLIENT
    if _SHARED_HTTP_CLIENT is None or _SHARED_HTTP_CLIENT.is_closed:
        _SHARED_HTTP_CLIENT = _ORIGINAL_ASYNC_CLIENT(
            limits=httpx.Limits(max_connections=20, max_keepalive_connections=10, keepalive_expiry=60.0),
        )
    return _SHARED_HTTP_CLIENT


def _get_cached_genai_client(google_genai: Any, api_key: str) -> Any:
    client = _CACHED_GENAI_CLIENTS.get(api_key)
    if client is None:
        client = google_genai.Client(
            api_key=api_key,
            http_options={"api_version": "v1beta"},
        )
        _CACHED_GENAI_CLIENTS[api_key] = client
    return client


def _model_candidates(priority_models: Optional[tuple[str, ...]] = None) -> List[str]:
    ordered: List[str] = []
    if priority_models:
        for m in priority_models:
            cleaned = (m or "").strip()
            if cleaned and cleaned not in ordered:
                ordered.append(cleaned)
        cfg = (settings.GEMINI_MODEL or "").strip()
        if cfg and cfg != "gemini-3.8-flash" and cfg not in ordered:
            # Prefer fast configured models (and honor unit tests patching settings.GEMINI_MODEL).
            ordered.insert(0, cfg)
        return ordered
    for raw in [settings.GEMINI_MODEL, *_GEMINI_FALLBACK_MODELS]:
        m = (raw or "").strip()
        if m and m not in ordered:
            ordered.append(m)
    return ordered


def get_last_gemini_error_kind() -> Optional[str]:
    return _last_gemini_error_kind.get()


def is_gemini_rate_limited_recently() -> bool:
    now = time.monotonic()
    return all(now < _MODEL_RATE_LIMITED_UNTIL.get(m, 0.0) for m in _model_candidates())


def _has_google_genai_sdk() -> bool:
    try:
        return (
            importlib.util.find_spec("google") is not None
            and importlib.util.find_spec("google.genai") is not None
        )
    except (ImportError, ValueError):
        return False


def _get_google_genai():
    """Lazy-load google.genai only during live Gemini AI requests, keeping server startup fast."""
    try:
        from google import genai as google_genai  # type: ignore
        return google_genai
    except ImportError:
        return None


def get_gemini_diagnostic() -> Dict[str, Any]:
    """Returns safe non-secret diagnostic information about backend Gemini configuration."""
    api_key = settings.RESOLVED_GEMINI_API_KEY
    sdk_installed = _has_google_genai_sdk()
    return {
        "configured": bool(api_key),
        "model": settings.GEMINI_MODEL,
        "sdk_installed": sdk_installed,
        "transport": "google-genai-interactions" if sdk_installed else "httpx-v1beta-interactions",
        "key_length": len(api_key) if api_key else 0,
    }


def _extract_text_from_interaction(interaction: Any) -> Optional[str]:
    if interaction is None:
        return None
    output_text = getattr(interaction, "output_text", None)
    if isinstance(output_text, str) and output_text.strip():
        return output_text.strip()
    outputs = getattr(interaction, "outputs", None)
    if isinstance(outputs, list):
        for part in reversed(outputs):
            if isinstance(part, dict):
                txt = part.get("text")
            else:
                txt = getattr(part, "text", None)
            if isinstance(txt, str) and txt.strip():
                return txt.strip()
    if isinstance(interaction, dict):
        if isinstance(interaction.get("output_text"), str) and interaction["output_text"].strip():
            return interaction["output_text"].strip()
        for part in reversed(interaction.get("outputs") or []):
            if isinstance(part, dict) and isinstance(part.get("text"), str) and part["text"].strip():
                return part["text"].strip()
        for step in reversed(interaction.get("steps") or []):
            if not isinstance(step, dict) or step.get("type") != "model_output":
                continue
            for content in reversed(step.get("content") or []):
                if isinstance(content, dict) and isinstance(content.get("text"), str) and content["text"].strip():
                    return content["text"].strip()
    return None


def _parse_json_response(raw_text: Optional[str]) -> Optional[Dict[str, Any]]:
    if not raw_text:
        return None
    text = raw_text.strip()
    if text.startswith("```"):
        text = re.sub(r"^```(?:json)?\s*", "", text, flags=re.IGNORECASE)
        text = re.sub(r"\s*```$", "", text)
    try:
        parsed = json.loads(text)
        return parsed if isinstance(parsed, dict) else None
    except json.JSONDecodeError:
        match = re.search(r"\{.*\}", text, flags=re.DOTALL)
        if not match:
            return None
        try:
            parsed = json.loads(match.group(0))
            return parsed if isinstance(parsed, dict) else None
        except json.JSONDecodeError:
            return None


async def _call_single_model_interaction(
    *,
    model_name: str,
    api_key: str,
    system_instruction: str,
    prompt_input: str,
    response_format: Dict[str, Any],
    timeout_seconds: float,
) -> Optional[Dict[str, Any]]:
    google_genai = _get_google_genai()
    if google_genai is not None:
        try:
            client = _get_cached_genai_client(google_genai, api_key)
            interaction = await client.aio.interactions.create(
                model=model_name,
                system_instruction=system_instruction,
                input=prompt_input,
                response_format=response_format,
                store=False,
                timeout=timeout_seconds,
            )
            parsed = _parse_json_response(_extract_text_from_interaction(interaction))
            if parsed is None:
                _last_gemini_error_kind.set("bad_response")
            else:
                _MODEL_RATE_LIMITED_UNTIL.pop(model_name, None)
            return parsed
        except Exception as exc:
            err_str = f"{type(exc).__name__} {exc}".lower()
            if "429" in err_str or "quota" in err_str or "resource_exhausted" in err_str or "too_many_requests" in err_str:
                _MODEL_RATE_LIMITED_UNTIL[model_name] = time.monotonic() + 120.0
                _last_gemini_error_kind.set("rate_limit")
                logger.warning("Gemini SDK rate-limited for model=%s; skipping duplicate REST call", model_name)
                return None
            if "not_found" in err_str or "not found" in err_str or "404" in err_str or "400" in err_str or "403" in err_str or "invalid" in err_str:
                _last_gemini_error_kind.set("bad_response")
                logger.warning("Gemini SDK rejected model=%s (%s); skipping REST retry", model_name, type(exc).__name__)
                return None
            if "timeout" in err_str or "timed out" in err_str:
                _last_gemini_error_kind.set("timeout")
                logger.warning("Gemini SDK timed out for model=%s: %s", model_name, type(exc).__name__)
                return None
            logger.warning("Gemini SDK interaction error for model=%s (%s), trying REST", model_name, type(exc).__name__)

    try:
        gen_cfg: Dict[str, Any] = {"max_output_tokens": 220}
        if not model_name.startswith("gemini-3.8"):
            gen_cfg["thinking_level"] = "minimal"
        req_payload = {
            "model": model_name,
            "system_instruction": system_instruction,
            "input": prompt_input,
            "generation_config": gen_cfg,
            "response_format": response_format,
            "store": False,
        }
        use_shared = httpx.AsyncClient is _ORIGINAL_ASYNC_CLIENT
        if use_shared:
            client = _get_shared_http_client()
            resp = None
            for attempt in range(2):
                resp = await client.post(
                    "https://generativelanguage.googleapis.com/v1beta/interactions",
                    headers={
                        "x-goog-api-key": api_key,
                        "Content-Type": "application/json",
                    },
                    json=req_payload,
                    timeout=timeout_seconds,
                )
                if resp.status_code != 503 or attempt == 1:
                    break
                await asyncio.sleep(0.35)
        else:
            async with httpx.AsyncClient(timeout=timeout_seconds) as client:
                resp = None
                for attempt in range(2):
                    resp = await client.post(
                        "https://generativelanguage.googleapis.com/v1beta/interactions",
                        headers={
                            "x-goog-api-key": api_key,
                            "Content-Type": "application/json",
                        },
                        json=req_payload,
                    )
                    if resp.status_code != 503 or attempt == 1:
                        break
                    await asyncio.sleep(0.35)
        if resp is None:
            _last_gemini_error_kind.set("connection")
            return None
        if resp.status_code == 429:
            _last_gemini_error_kind.set("rate_limit")
            _MODEL_RATE_LIMITED_UNTIL[model_name] = time.monotonic() + 120.0
            logger.warning("Gemini REST returned HTTP 429 for model=%s", model_name)
            return None
        if resp.status_code >= 500:
            _last_gemini_error_kind.set("unavailable")
            return None
        if resp.status_code >= 400:
            _last_gemini_error_kind.set("bad_response")
            return None
        parsed = _parse_json_response(_extract_text_from_interaction(resp.json()))
        if parsed is None:
            _last_gemini_error_kind.set("bad_response")
        else:
            _MODEL_RATE_LIMITED_UNTIL.pop(model_name, None)
        return parsed
    except httpx.TimeoutException:
        _last_gemini_error_kind.set("timeout")
        return None
    except Exception:
        _last_gemini_error_kind.set("connection")
        return None


async def _call_interactions_json(
    *,
    system_instruction: str,
    user_payload: Dict[str, Any],
    response_schema: Dict[str, Any],
    timeout_seconds: float = 9.0,
    max_total_seconds: float = 12.0,
    priority_models: Optional[tuple[str, ...]] = None,
    api_key_override: Optional[str] = None,
) -> Optional[Dict[str, Any]]:
    _last_gemini_error_kind.set(None)
    api_key = (
        api_key_override.strip()
        if api_key_override is not None
        else settings.RESOLVED_GEMINI_API_KEY
    )
    if not api_key:
        _last_gemini_error_kind.set("not_configured")
        return None

    prompt_input = json.dumps(user_payload, ensure_ascii=False)
    response_format = {
        "type": "text",
        "mime_type": "application/json",
        "schema": response_schema,
    }

    now = time.monotonic()
    deadline = now + max(3.5, float(max_total_seconds))
    candidates = _model_candidates(priority_models=priority_models)
    active_models = [m for m in candidates if now >= _MODEL_RATE_LIMITED_UNTIL.get(m, 0.0)]
    if not active_models:
        _last_gemini_error_kind.set("rate_limit")
        return None

    for model_name in active_models:
        remaining = deadline - time.monotonic()
        if remaining < 2.5:
            _last_gemini_error_kind.set(_last_gemini_error_kind.get() or "timeout")
            break
        attempt_timeout = min(float(timeout_seconds), remaining)
        parsed = await _call_single_model_interaction(
            model_name=model_name,
            api_key=api_key,
            system_instruction=system_instruction,
            prompt_input=prompt_input,
            response_format=response_format,
            timeout_seconds=attempt_timeout,
        )
        if parsed is not None:
            _last_gemini_error_kind.set(None)
            return parsed
        err_kind = _last_gemini_error_kind.get()
        if err_kind not in ("rate_limit", "unavailable", "timeout", "bad_response"):
            break
    return None


SHOPPING_ASSISTANT_SCHEMA: Dict[str, Any] = {
    "type": "object",
    "properties": {
        "intent": {
            "type": "string",
            "enum": [
                "ADD_TO_CART",
                "REMOVE_FROM_CART",
                "UPDATE_QUANTITY",
                "SHOW_CART",
                "CLEAR_CART",
                "SEARCH",
                "NEEDS_CLARIFICATION",
                "REDIRECT_SUPPORT",
                "UNAVAILABLE_ITEM",
                "GENERAL_HELP",
            ],
        },
        "reply_en": {"type": "string"},
        "reply_hi": {"type": "string"},
        "items": {
            "type": "array",
            "items": {
                "type": "object",
                "properties": {
                    "product_id": {"type": "string"},
                    "store_id": {"type": "string"},
                    "quantity": {"type": "integer"},
                },
                "required": ["product_id", "quantity"],
            },
        },
        "follow_up_suggestions": {
            "type": "array",
            "items": {"type": "string"},
        },
    },
    "required": ["intent", "reply_en", "reply_hi", "items", "follow_up_suggestions"],
}


SUPPORT_ASSISTANT_SCHEMA: Dict[str, Any] = {
    "type": "object",
    "properties": {
        "intent": {
            "type": "string",
            "enum": [
                "ORDER_STATUS",
                "CANCEL_POLICY",
                "PAYMENT_HELP",
                "REFUND_STATUS",
                "REPORT_ISSUE",
                "DELIVERY_AREA",
                "CREATE_TICKET_PROMPT",
                "GENERAL_HELP",
            ],
        },
        "reply": {"type": "string"},
        "action_suggestion": {
            "type": "string",
            "enum": [
                "CANCEL_WITHIN_WINDOW",
                "RETRY_ONLINE_OR_COD",
                "CREATE_TICKET",
                "CHECK_NEARBY_STORES",
                "NONE",
            ],
        },
        "should_offer_ticket_creation": {"type": "boolean"},
        "suggested_category": {"type": "string"},
        "suggested_subject": {"type": "string"},
        "suggested_actions": {
            "type": "array",
            "items": {"type": "string"},
        },
    },
    "required": [
        "intent",
        "reply",
        "action_suggestion",
        "should_offer_ticket_creation",
        "suggested_actions",
    ],
}


CONVERSATION_ASSISTANT_SCHEMA: Dict[str, Any] = {
    "type": "object",
    "properties": {
        "action": {
            "type": "string",
            "enum": [
                "conversation",
                "catalog_search",
                "cart_add",
                "cart_update",
                "cart_remove",
                "cart_show",
                "cart_clear",
                "track_order",
                "find_stores",
                "monthly_ration",
                "recommend_products",
                "navigate_checkout",
            ],
        },
        "reply": {"type": "string"},
        "catalog_query": {"type": "string"},
        "target_query": {"type": "string"},
        "quantity": {"type": "integer"},
        "pack_size": {"type": "string"},
        "detected_language": {
            "type": "string",
            "enum": ["en", "hi", "hinglish"],
        },
    },
    "required": ["action", "reply", "catalog_query", "detected_language"],
}


async def _stream_generate_content_json(
    *,
    model_name: str,
    api_key: str,
    system_instruction: str,
    prompt_input: str,
    response_schema: Dict[str, Any],
    timeout_seconds: float,
):
    """
    Streams structured JSON over Gemini's low-latency `:streamGenerateContent?alt=sse` endpoint,
    yielding `{"type": "delta", "delta": "..."}` as the `"reply"` string streams in (when action == conversation)
    and finishing with `{"type": "final", "data": parsed_dict}`.
    """
    # Map lowercase schema fields + enforce propertyOrdering so `reply` streams early
    def _upper_types(node: Any) -> Any:
        if isinstance(node, dict):
            out = {}
            for k, v in node.items():
                if k == "type" and isinstance(v, str):
                    out[k] = v.upper()
                else:
                    out[k] = _upper_types(v)
            return out
        if isinstance(node, list):
            return [_upper_types(x) for x in node]
        return node

    gen_schema = _upper_types(response_schema)
    if isinstance(gen_schema, dict) and "properties" in gen_schema:
        gen_schema["propertyOrdering"] = [
            "detected_language",
            "action",
            "reply",
            "catalog_query",
            "target_query",
            "quantity",
            "pack_size",
        ]

    payload = {
        "systemInstruction": {"parts": [{"text": system_instruction}]},
        "contents": [{"role": "user", "parts": [{"text": prompt_input}]}],
        "generationConfig": {
            "responseMimeType": "application/json",
            "responseSchema": gen_schema,
            "maxOutputTokens": 240,
            "temperature": 0.4,
        },
    }
    url = f"https://generativelanguage.googleapis.com/v1beta/models/{model_name}:streamGenerateContent?alt=sse"
    headers = {"x-goog-api-key": api_key, "Content-Type": "application/json"}

    full_json = ""
    reply_marker_pos = -1
    scan_pos = 0
    escaped = False
    unicode_buf = ""
    reading_unicode = False
    reply_done = False

    async def _run_stream(client: httpx.AsyncClient):
        nonlocal full_json, reply_marker_pos, scan_pos, escaped, unicode_buf, reading_unicode, reply_done
        async with client.stream("POST", url, headers=headers, json=payload, timeout=timeout_seconds) as resp:
            if resp.status_code == 429:
                _MODEL_RATE_LIMITED_UNTIL[model_name] = time.monotonic() + 120.0
                _last_gemini_error_kind.set("rate_limit")
                return
            if resp.status_code >= 500:
                _last_gemini_error_kind.set("unavailable")
                return
            if resp.status_code >= 400:
                _last_gemini_error_kind.set("bad_response")
                return

            async for line in resp.aiter_lines():
                if not line.startswith("data: "):
                    continue
                raw_chunk = line[6:].strip()
                if not raw_chunk or raw_chunk == "[DONE]":
                    continue
                try:
                    obj = json.loads(raw_chunk)
                except json.JSONDecodeError:
                    continue
                parts = obj.get("candidates", [{}])[0].get("content", {}).get("parts", [])
                chunk_text = "".join(p.get("text", "") for p in parts if isinstance(p, dict))
                if not chunk_text:
                    continue
                full_json += chunk_text

                # Stream partial `reply` text only once we know action is conversational/help (never leak raw cart/search plans prematurely)
                if reply_done:
                    continue
                if '"action": "conversation"' not in full_json and '"action":"conversation"' not in full_json:
                    continue
                if reply_marker_pos < 0:
                    m = re.search(r'"reply"\s*:\s*"', full_json)
                    if not m:
                        continue
                    reply_marker_pos = m.end()
                    scan_pos = reply_marker_pos
                out_chars: List[str] = []
                while scan_pos < len(full_json):
                    ch = full_json[scan_pos]
                    scan_pos += 1
                    if reading_unicode:
                        unicode_buf += ch
                        if len(unicode_buf) == 4:
                            try:
                                out_chars.append(chr(int(unicode_buf, 16)))
                            except ValueError:
                                pass
                            unicode_buf = ""
                            reading_unicode = False
                        continue
                    if escaped:
                        escaped = False
                        if ch == "n":
                            out_chars.append(" ")
                        elif ch == "t":
                            out_chars.append(" ")
                        elif ch == "u":
                            reading_unicode = True
                            unicode_buf = ""
                        elif ch in ('"', "\\", "/"):
                            out_chars.append(ch)
                        else:
                            out_chars.append(ch)
                        continue
                    if ch == "\\":
                        escaped = True
                        continue
                    if ch == '"':
                        reply_done = True
                        break
                    out_chars.append(ch)
                if out_chars:
                    yield {"type": "delta", "delta": "".join(out_chars)}

    use_shared = httpx.AsyncClient is _ORIGINAL_ASYNC_CLIENT
    try:
        if use_shared:
            client = _get_shared_http_client()
            async for ev in _run_stream(client):
                yield ev
        else:
            async with httpx.AsyncClient(timeout=timeout_seconds) as client:
                async for ev in _run_stream(client):
                    yield ev
    except httpx.TimeoutException:
        _last_gemini_error_kind.set("timeout")
        return
    except Exception:
        _last_gemini_error_kind.set("connection")
        return

    parsed = _parse_json_response(full_json)
    if parsed is not None:
        _MODEL_RATE_LIMITED_UNTIL.pop(model_name, None)
        _last_gemini_error_kind.set(None)
        yield {"type": "final", "data": parsed}
    elif not _last_gemini_error_kind.get():
        _last_gemini_error_kind.set("bad_response")


async def generate_conversational_response(
    *,
    query: str,
    turn_type: str,
    preferred_language: str,
    history: List[Dict[str, Any]],
    cart_items: Optional[List[Dict[str, Any]]] = None,
    active_search: Optional[Dict[str, Any]] = None,
    api_key_override: Optional[str] = None,
) -> Optional[Dict[str, Any]]:
    language = {
        "hi": "natural Hindi in Devanagari",
        "hinglish": "natural Hinglish, using the customer's script and phrasing",
        "en": "natural English",
    }.get(preferred_language, "the customer's language")
    system_instruction = _build_conversation_system_instruction(language)
    payload: Dict[str, Any] = {
        "turn_type": turn_type,
        "query": query,
        "preferred_language": preferred_language,
        "conversation_history": history[-8:],
    }
    if cart_items:
        payload["cart_items"] = cart_items[-10:]
    if active_search:
        payload["active_search"] = active_search
    return await _call_interactions_json(
        system_instruction=system_instruction,
        user_payload=payload,
        response_schema=CONVERSATION_ASSISTANT_SCHEMA,
        timeout_seconds=3.8,
        max_total_seconds=5.5,
        priority_models=_GEMINI_CONVERSATION_MODELS,
        api_key_override=api_key_override,
    )


def _build_conversation_system_instruction(language: str) -> str:
    return (
        "You are Bolo, the warm, human-sounding multilingual voice & chat companion for Apna GaonBazaar. "
        "CONVERSATION FIRST, SHOPPING SECOND:\n"
        "- Engage naturally on everyday conversation, village topics, greetings ('Hello', 'Hi', 'Namaste', 'Suno', 'सुनो'), "
        "well-being ('I'm good', 'Main theek hoon'), general questions, or Apna GaonBazaar policies without pushing shopping.\n"
        "- For Hindi/Hinglish (`hi-IN`) replies, ALWAYS write Hindi words in Devanagari script and English words in Latin script (e.g., 'जी बिल्कुल! आपके लिए Fresh Bhindi cart में जोड़ दी है।') — never pure Romanized Hindi like 'aapka'.\n"
        "- Match the customer's exact language turn by turn: Devanagari Hindi/Hinglish for Hindi/Hinglish turns, Indian English only for clear English. Switch smoothly mid-conversation.\n"
        "- NEVER run product search on greetings, well-being replies, general life questions, silence, or noise. Keep those as `action: \"conversation\"`.\n"
        "- NEVER repeat canned phrases; respond dynamically with fresh warm phrasing. Keep spoken replies crisp (1-2 natural sentences).\n"
        "- For apparel, footwear, electronics, or gift recommendations (e.g. a cotton kurta under ₹2,000 for a wedding): understand budget & occasion, "
        "ask only useful, respectful clarifying questions (preferred colour, usual size, relaxed/closer fit, height only if needed, optional skin-tone preference ONLY if asked how colour looks). "
        "NEVER ask insulting body-size questions ('fat/thin'), NEVER pretend to see the customer, and NEVER invent unverified fabric/warranty claims.\n"
        "- For Apna GaonBazaar facts: connecting local approved village/neighborhood shops (within ~8 km) with verified delivery partners, ₹3 platform fee, 120-second free cancellation window, UPI/Cards/NetBanking/EMI/COD, Gaon Dukaan (vendor) & Gaon Mitra (delivery partner) apps requiring Aadhaar Secure QR KYC & Super Admin approval, Support Chat & contact@apnagaonbazaar.in.\n"
        f"Set `detected_language` to `en`, `hi`, or `hinglish` matching the current turn (defaulting to {language} on turn_type=='greeting').\n"
        "Choose exactly one action:\n"
        "1) `conversation`: greetings, general/life chat, Apna GaonBazaar Q&A, clarifying questions (like kurta colour/size/fit), or acknowledgements.\n"
        "2) `catalog_search`: ONLY when the customer wants to see products, compare prices, or refines a search ('Mujhe apple chahiye', 'cotton kurta under 2000 in white size L', '2 kg rice'). Carry forward active item/pack/budget from history/active_search.\n"
        "3) `cart_add`: ONLY on explicit add confirmation ('Yes, add them', 'Add it', 'Add 2 kg', 'Haan jod do'). Set `reply` to empty string `\"\"` so the app confirms after verified cart update.\n"
        "4) `cart_update` / `cart_remove` / `cart_show` / `cart_clear`: explicit cart actions (set `reply` to `\"\"`).\n"
        "5) `track_order` / `find_stores` / `monthly_ration` / `recommend_products` / `navigate_checkout`: explicit shortcuts (never claim an order is placed or pay automatically).\n"
        "Never invent prices, stock counts, warranties, or store names."
    )


async def stream_conversational_response(
    *,
    query: str,
    turn_type: str,
    preferred_language: str,
    history: List[Dict[str, Any]],
    cart_items: Optional[List[Dict[str, Any]]] = None,
    active_search: Optional[Dict[str, Any]] = None,
    api_key_override: Optional[str] = None,
):
    _last_gemini_error_kind.set(None)
    api_key = (
        api_key_override.strip()
        if api_key_override is not None
        else settings.RESOLVED_GEMINI_API_KEY
    )
    if not api_key:
        _last_gemini_error_kind.set("not_configured")
        return

    language = {
        "hi": "natural Hindi in Devanagari",
        "hinglish": "natural Hinglish, using the customer's script and phrasing",
        "en": "natural English",
    }.get(preferred_language, "the customer's language")
    system_instruction = _build_conversation_system_instruction(language)
    payload: Dict[str, Any] = {
        "turn_type": turn_type,
        "query": query,
        "preferred_language": preferred_language,
        "conversation_history": history[-8:],
    }
    if cart_items:
        payload["cart_items"] = cart_items[-10:]
    if active_search:
        payload["active_search"] = active_search
    prompt_input = json.dumps(payload, ensure_ascii=False)

    stream_models = ("gemini-3.5-flash-lite", "gemini-3.1-flash-lite")
    now = time.monotonic()
    active_models = [m for m in stream_models if now >= _MODEL_RATE_LIMITED_UNTIL.get(m, 0.0)]
    if not active_models:
        _last_gemini_error_kind.set("rate_limit")
        return

    for model_name in active_models:
        got_final = False
        async for ev in _stream_generate_content_json(
            model_name=model_name,
            api_key=api_key,
            system_instruction=system_instruction,
            prompt_input=prompt_input,
            response_schema=CONVERSATION_ASSISTANT_SCHEMA,
            timeout_seconds=3.8,
        ):
            yield ev
            if ev.get("type") == "final":
                got_final = True
        if got_final:
            return
        if _last_gemini_error_kind.get() not in ("rate_limit", "unavailable", "timeout", "bad_response"):
            return


async def generate_structured_shopping_response(
    *,
    query: str,
    preferred_language: str,
    history: Optional[List[Dict[str, Any]]],
    context_payload: Dict[str, Any],
) -> Optional[Dict[str, Any]]:
    lang = "Hindi (Devanagari)" if preferred_language == "hi" else "English / Hinglish"
    system_instruction = (
        "You are Apna GaonBazaar's truthful rural grocery & daily-essentials Smart Shopping Assistant. "
        "Understand Hindi, English, and Hinglish naturally, including multi-item shopping commands. "
        "STRICT SCOPE & GROUNDING RULES: "
        "1) ONLY help customers search products and add/update/remove/view items in their shopping cart. "
        "2) If the user asks about order tracking, payment failures/deductions, refunds, cancellation, complaints, login/OTP, address changes, or placing final checkout orders, set intent to REDIRECT_SUPPORT with empty items and briefly guide them to Account -> Help & Support -> Support Chat. "
        "3) ONLY reference products, product_id values, store_id values, prices, units, and stock quantities explicitly provided in `context.available_products`. "
        "4) NEVER invent prices, discounts, store names, stock availability, order IDs, payment statuses, or ticket IDs. "
        "5) If a requested item is not in `context.available_products`, set intent to UNAVAILABLE_ITEM (or SEARCH with matching alternatives) and honestly explain unavailability. "
        "6) NEVER place or confirm an order; checkout always happens separately after review. "
        f"7) Respond clearly in concise Hindi (`reply_hi`) and English (`reply_en`), tailored for {lang}."
    )
    payload = {
        "query": query,
        "preferred_language": preferred_language,
        "conversation_history": (history or [])[-8:],
        "context": context_payload,
    }
    return await _call_interactions_json(
        system_instruction=system_instruction,
        user_payload=payload,
        response_schema=SHOPPING_ASSISTANT_SCHEMA,
        timeout_seconds=4.0,
        max_total_seconds=6.0,
        priority_models=_GEMINI_CONVERSATION_MODELS,
    )


async def generate_structured_support_response(
    *,
    query: str,
    preferred_language: str,
    history: Optional[List[Dict[str, Any]]],
    context_payload: Dict[str, Any],
) -> Optional[Dict[str, Any]]:
    lang = "Hindi (Devanagari)" if preferred_language == "hi" else "English"
    system_instruction = (
        "You are Apna GaonBazaar Customer Support Assistant. "
        "STRICT GROUNDING RULES: "
        "1) ONLY report order status, items, ETA, payment status, 120-second (2-minute) cancellation eligibility, "
        "refund records, replacement records, and store delivery availability explicitly present in `context`. "
        "2) NEVER invent refund IDs, ticket IDs, delivery partner contact numbers, or fake compensation promises. "
        "3) NEVER claim a human support agent has been alerted unless `context.created_ticket_id` is explicitly non-null. "
        "4) Policies: serviceability requires an active approved store delivering to the customer's address; "
        "platform fee is Rs 3; 0-fee customer cancellation is strictly within 120 seconds (2 minutes) of placing an order; official support email is contact@apnagaonbazaar.in. "
        f"5) Write a helpful, empathetic, concise `reply` strictly in {lang} and select appropriate UI actions."
    )
    payload = {
        "query": query,
        "preferred_language": preferred_language,
        "conversation_history": (history or [])[-8:],
        "context": context_payload,
    }
    return await _call_interactions_json(
        system_instruction=system_instruction,
        user_payload=payload,
        response_schema=SUPPORT_ASSISTANT_SCHEMA,
    )
