"""Full-duplex WebSocket relay bridging Bolo clients <-> Gemini Live API with dynamic tools & IST allowance."""
import asyncio
import base64
from datetime import datetime, timezone
import json
import logging
import secrets
import time
from typing import Any, Dict, List, Optional

from fastapi import WebSocket, WebSocketDisconnect
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.future import select
import websockets

from app.core.config import settings
from app.core.security import decode_access_token
from app.models.base import User
from app.services.bolo_provider_manager import (
    build_bolo_system_instruction,
    get_provider_capabilities,
    is_provider_in_cooldown,
    mark_provider_cooldown,
    resolve_gemini_voice_name,
    resolve_voice_gender,
)
from app.services.bolo_tools import (
    BoloToolContext,
    execute_bolo_tool,
    get_tool_declarations_for_gemini,
)
from app.services.bolo_usage_service import (
    acquire_voice_session,
    commit_voice_seconds,
    release_voice_session,
)

logger = logging.getLogger("gaonbazaar.bolo.live")

_WS_TICKETS: Dict[str, Dict[str, Any]] = {}
_TICKET_TTL_SECONDS = 45.0


def _prune_tickets() -> None:
    now = time.monotonic()
    stale = [k for k, v in _WS_TICKETS.items() if now >= float(v.get("expires_at", 0.0))]
    for k in stale:
        _WS_TICKETS.pop(k, None)


def issue_live_ws_ticket(user_payload: Dict[str, Any]) -> Dict[str, Any]:
    """Issues a short-lived single-use opaque ticket for browser/mobile WebSocket setup."""
    _prune_tickets()
    ticket = secrets.token_urlsafe(24)
    _WS_TICKETS[ticket] = {
        "payload": dict(user_payload),
        "expires_at": time.monotonic() + _TICKET_TTL_SECONDS,
    }
    return {"ticket": ticket, "expires_in": int(_TICKET_TTL_SECONDS)}


def consume_live_ws_ticket(ticket: str) -> Optional[Dict[str, Any]]:
    _prune_tickets()
    entry = _WS_TICKETS.pop((ticket or "").strip(), None)
    if not entry:
        return None
    if time.monotonic() >= float(entry.get("expires_at", 0.0)):
        return None
    return entry.get("payload")


async def authenticate_live_ws(websocket: WebSocket) -> Optional[Dict[str, Any]]:
    auth_hdr = websocket.headers.get("authorization") or websocket.headers.get("Authorization")
    if auth_hdr and auth_hdr.lower().startswith("bearer "):
        tok = auth_hdr.split(" ", 1)[1].strip()
        payload = decode_access_token(tok)
        if payload and str(payload.get("role") or "").lower() == "customer":
            return payload
    ticket = websocket.query_params.get("ticket")
    if ticket:
        payload = consume_live_ws_ticket(ticket)
        if payload and str(payload.get("role") or "").lower() == "customer":
            return payload
    return None


async def handle_bolo_live_websocket(websocket: WebSocket, db: AsyncSession) -> None:
    user_payload = await authenticate_live_ws(websocket)
    if not user_payload:
        await websocket.close(code=1008, reason="Customer authentication required")
        return

    await websocket.accept()
    user_id = str(user_payload.get("sub") or "")
    q_params = websocket.query_params
    req_voice = q_params.get("voice")
    if not req_voice:
        res = await db.execute(select(User.preferred_voice, User.preferred_language).where(User.id == user_id))
        row = res.first()
        req_voice = row[0] if row else "female"
        default_lang = row[1] if row and row[1] in ("en", "hi") else "en"
    else:
        default_lang = "hi" if (q_params.get("lang") or "").lower().startswith("hi") else "en"

    voice_gender = resolve_voice_gender(req_voice)
    voice_name = resolve_gemini_voice_name(voice_gender)
    pref_lang = q_params.get("lang") or default_lang
    lat = float(q_params["lat"]) if q_params.get("lat") else None
    lng = float(q_params["lng"]) if q_params.get("lng") else None
    req_session_id = q_params.get("session_id") or secrets.token_hex(12)

    lease = await acquire_voice_session(
        user_id,
        db,
        requested_session_id=req_session_id,
        replace_stale_only=True,
    )
    if not lease.get("ok"):
        await websocket.send_json({
            "type": "error",
            "code": lease.get("reason", "limit_reached"),
            "usage": lease,
            "message": (
                "Today's Bolo voice limit is reached. It resets tomorrow — you can still browse, type, and shop normally."
                if lease.get("reason") in ("limit_reached", "upstream_429", "daily_voice_limit")
                else "Another voice call is already active on your account."
            ),
        })
        await websocket.close(code=1008)
        return

    api_key = settings.RESOLVED_BOLO_GEMINI_API_KEY
    caps = get_provider_capabilities()
    if not api_key or not caps.get("gemini_live_configured"):
        await release_voice_session(user_id, lease["session_id"], db)
        await websocket.send_json({
            "type": "mode_switch",
            "mode": "fallback",
            "provider": "groq" if caps.get("groq_configured") else "gemini_rest",
            "reason": "gemini_live_unavailable",
            "usage": lease,
            "history": [],
        })
        await websocket.close(code=1000)
        return

    session_id = str(lease["session_id"])
    tool_ctx = BoloToolContext(
        user_payload=user_payload,
        latitude=lat,
        longitude=lng,
        preferred_language=pref_lang,
    )
    history: List[Dict[str, str]] = []
    resumption_handle: Optional[str] = None
    active_exchange_seen = False
    last_committed_at = time.monotonic()
    stop_event = asyncio.Event()

    def _request_stop() -> None:
        stop_event.set()

    async def _close_gem_ws(gw: Any) -> None:
        _request_stop()
        try:
            await gw.close()
        except Exception:
            pass

    async def _send_client(payload: Dict[str, Any]) -> None:
        try:
            await websocket.send_json(payload)
        except Exception:
            _request_stop()

    gemini_url = (
        f"wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta."
        f"GenerativeService.BidiGenerateContent?key={api_key}"
    )

    try:
        async with websockets.connect(gemini_url, open_timeout=10, max_size=8 * 1024 * 1024) as gem_ws:
            setup_msg: Dict[str, Any] = {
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
                        "parts": [
                            {
                                "text": build_bolo_system_instruction(
                                    preferred_language=pref_lang,
                                    voice_gender=voice_gender,
                                )
                            }
                        ]
                    },
                    "inputAudioTranscription": {},
                    "outputAudioTranscription": {},
                    "contextWindowCompression": {"slidingWindow": {}},
                    "sessionResumption": ({"handle": resumption_handle} if resumption_handle else {}),
                    "tools": [{"functionDeclarations": get_tool_declarations_for_gemini()}],
                }
            }
            await gem_ws.send(json.dumps(setup_msg))
            raw_setup = await asyncio.wait_for(gem_ws.recv(), timeout=10.0)
            setup_ack = json.loads(raw_setup)
            if "setupComplete" not in setup_ack:
                raise RuntimeError("Unexpected Gemini Live setup response")

            await _send_client({
                "type": "session_ready",
                "session_id": session_id,
                "provider": "gemini_live",
                "voice": voice_gender,
                "voice_name": voice_name,
                "usage": lease,
            })

            # Trigger an organic opening greeting via Live API
            greet_cue = (
                "The customer just tapped Bolo to start a voice conversation. "
                "Greet them naturally in one brief warm sentence matching their language preference "
                f"({'Hindi' if pref_lang.startswith('hi') else 'Indian English'})."
            )
            await gem_ws.send(json.dumps({"realtimeInput": {"text": greet_cue}}))

            last_committed_at = time.monotonic()

            async def _client_to_gemini() -> None:
                nonlocal active_exchange_seen
                try:
                    while not stop_event.is_set():
                        msg = await websocket.receive()
                        if msg.get("type") == "websocket.disconnect":
                            await _close_gem_ws(gem_ws)
                            return
                        if msg.get("bytes"):
                            active_exchange_seen = True
                            b64 = base64.b64encode(msg["bytes"]).decode("ascii")
                            await gem_ws.send(json.dumps({
                                "realtimeInput": {
                                    "audio": {"data": b64, "mimeType": "audio/pcm;rate=16000"}
                                }
                            }))
                        elif msg.get("text"):
                            try:
                                data = json.loads(msg["text"])
                            except json.JSONDecodeError:
                                continue
                            mtype = str(data.get("type") or "")
                            if mtype == "audio" and data.get("data"):
                                active_exchange_seen = True
                                await gem_ws.send(json.dumps({
                                    "realtimeInput": {
                                        "audio": {"data": data["data"], "mimeType": "audio/pcm;rate=16000"}
                                    }
                                }))
                            elif mtype == "audio_end":
                                await gem_ws.send(json.dumps({"realtimeInput": {"audioStreamEnd": True}}))
                            elif mtype == "text" and str(data.get("text") or "").strip():
                                active_exchange_seen = True
                                txt = str(data["text"]).strip()[:700]
                                history.append({"role": "user", "text": txt})
                                await gem_ws.send(json.dumps({"realtimeInput": {"text": txt}}))
                            elif mtype == "context":
                                if isinstance(data.get("cart_items"), list):
                                    tool_ctx.cart_items = [dict(c) for c in data["cart_items"] if isinstance(c, dict)]
                                if data.get("latitude") is not None and data.get("longitude") is not None:
                                    tool_ctx.latitude = float(data["latitude"])
                                    tool_ctx.longitude = float(data["longitude"])
                            elif mtype == "end":
                                await _close_gem_ws(gem_ws)
                                return
                except WebSocketDisconnect:
                    await _close_gem_ws(gem_ws)
                except Exception:
                    await _close_gem_ws(gem_ws)

            async def _gemini_to_client() -> None:
                nonlocal active_exchange_seen, resumption_handle
                user_buf: List[str] = []
                model_buf: List[str] = []
                suppress_pretool_tc = False
                try:
                    async for raw in gem_ws:
                        if stop_event.is_set():
                            return
                        frame = json.loads(raw)

                        if frame.get("sessionResumptionUpdate"):
                            upd = frame["sessionResumptionUpdate"]
                            if upd.get("resumable") and upd.get("newHandle"):
                                resumption_handle = str(upd["newHandle"])

                        if frame.get("goAway"):
                            await _send_client({
                                "type": "mode_switch",
                                "mode": "reconnect_or_fallback",
                                "reason": "go_away",
                                "history": history[-8:],
                            })
                            _request_stop()
                            return

                        tool_call = frame.get("toolCall")
                        if tool_call and isinstance(tool_call.get("functionCalls"), list):
                            fn_responses = []
                            for fc in tool_call["functionCalls"]:
                                fn_name = str(fc.get("name") or "")
                                fn_id = str(fc.get("id") or fn_name)
                                fn_args = fc.get("args") if isinstance(fc.get("args"), dict) else {}
                                tool_res = await execute_bolo_tool(
                                    name=fn_name,
                                    args=fn_args,
                                    ctx=tool_ctx,
                                    db=db,
                                )
                                for ui_ev in tool_ctx.pop_ui_events():
                                    await _send_client({"type": "ui_event", "event": ui_ev})
                                fn_responses.append({
                                    "id": fn_id,
                                    "name": fn_name,
                                    "response": {"result": tool_res},
                                })
                            if fn_responses:
                                suppress_pretool_tc = True
                                await gem_ws.send(json.dumps({"toolResponse": {"functionResponses": fn_responses}}))

                        sc = frame.get("serverContent") or {}
                        if sc.get("interrupted") is True:
                            suppress_pretool_tc = False
                            model_buf.clear()
                            await _send_client({"type": "interrupted"})

                        it = sc.get("inputTranscription")
                        if it and it.get("text"):
                            t = str(it["text"])
                            user_buf.append(t)
                            await _send_client({"type": "transcript", "role": "user", "text": t, "is_final": False})

                        ot = sc.get("outputTranscription")
                        if ot and ot.get("text"):
                            suppress_pretool_tc = False
                            t = str(ot["text"])
                            model_buf.append(t)
                            await _send_client({"type": "transcript", "role": "assistant", "text": t, "is_final": False})

                        mt = sc.get("modelTurn") or {}
                        for part in mt.get("parts") or []:
                            inline = part.get("inlineData") or {}
                            b64_audio = inline.get("data")
                            if b64_audio:
                                suppress_pretool_tc = False
                                active_exchange_seen = True
                                await _send_client({
                                    "type": "audio",
                                    "data": b64_audio,
                                    "mime_type": inline.get("mimeType") or "audio/pcm;rate=24000",
                                })

                        if sc.get("turnComplete"):
                            if suppress_pretool_tc and not model_buf:
                                suppress_pretool_tc = False
                                continue
                            suppress_pretool_tc = False
                            u_joined = "".join(user_buf).strip()
                            a_joined = "".join(model_buf).strip()
                            if u_joined:
                                history.append({"role": "user", "text": u_joined})
                            if a_joined:
                                history.append({"role": "assistant", "text": a_joined})
                            user_buf.clear()
                            model_buf.clear()
                            await _send_client({"type": "turn_complete"})
                except Exception as exc:
                    logger.warning("Gemini Live upstream stream ended: %s", type(exc).__name__)
                    if "429" in str(exc) or "quota" in str(exc).lower() or "resource_exhausted" in str(exc).lower():
                        mark_provider_cooldown("gemini_live", 60.0)
                    if not stop_event.is_set():
                        await _send_client({
                            "type": "mode_switch",
                            "mode": "fallback",
                            "reason": "stream_interrupted",
                            "history": history[-8:],
                        })
                    _request_stop()

            async def _usage_ticker() -> None:
                nonlocal active_exchange_seen, last_committed_at
                try:
                    while not stop_event.is_set():
                        try:
                            await asyncio.wait_for(stop_event.wait(), timeout=10.0)
                            return
                        except asyncio.TimeoutError:
                            pass
                        delta = 10 if active_exchange_seen else 0
                        active_exchange_seen = False
                        last_committed_at = time.monotonic()
                        upd = await commit_voice_seconds(user_id, session_id, delta, db)
                        if upd.get("emit_5min_warning"):
                            await _send_client({
                                "type": "usage_warning",
                                "remaining_seconds": upd["remaining_seconds"],
                                "reset_at_ist": upd["reset_at_ist"],
                                "message": "5 minutes of your daily Bolo voice allowance remain today.",
                            })
                        if not upd.get("ok"):
                            await _send_client({
                                "type": "error",
                                "code": upd.get("reason", "limit_reached"),
                                "usage": upd,
                                "message": "Daily 30-minute voice allowance reached.",
                            })
                            await _close_gem_ws(gem_ws)
                            return
                except Exception:
                    _request_stop()

            await asyncio.gather(_client_to_gemini(), _gemini_to_client(), _usage_ticker())
    except Exception as exc:
        logger.warning("Gemini Live connection failover triggered (%s)", type(exc).__name__)
        if "429" in str(exc) or "quota" in str(exc).lower() or "resource_exhausted" in str(exc).lower():
            mark_provider_cooldown("gemini_live", 60.0)
        await _send_client({
            "type": "mode_switch",
            "mode": "fallback",
            "provider": "groq" if caps.get("groq_configured") else "gemini_rest",
            "reason": "connect_failed",
            "history": history[-8:],
        })
    finally:
        if active_exchange_seen:
            partial = max(1, min(10, int(round(time.monotonic() - last_committed_at))))
            try:
                await commit_voice_seconds(user_id, session_id, partial, db)
            except Exception:
                pass
        await release_voice_session(user_id, session_id, db)
        try:
            await websocket.close()
        except Exception:
            pass
