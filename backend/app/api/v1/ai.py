from datetime import datetime, time, timedelta, timezone
import json
import logging
import re
import secrets
import time as _time
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, Depends, File, Form, Header, HTTPException, Query, UploadFile, WebSocket, status
from fastapi.responses import JSONResponse, Response, StreamingResponse
from sqlalchemy import case, or_
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.future import select
from sqlalchemy.orm import selectinload
from sqlalchemy.dialects.postgresql import insert as postgresql_insert
from sqlalchemy.dialects.sqlite import insert as sqlite_insert

from app.core.config import settings
from app.core.security import decode_access_token, get_current_user_payload, security_bearer, HTTPAuthorizationCredentials
from app.db.session import AsyncSessionLocal, get_db
from app.models.base import AIConversationUsage, Address, MonthlyRationList, Order, Store, StoreProduct, User
from app.schemas.ai import (
    AIConversationRequest,
    AIConversationResponse,
    AIQueryRequest,
    AIQueryResponse,
    MatchedProductInfo,
    VoicePreferenceRequest,
)
from app.services.ai_service import (
    OFF_TOPIC_REFUSAL_EN,
    OFF_TOPIC_REFUSAL_HI,
    build_deterministic_conversation_response,
    detect_turn_language,
    is_greeting_or_chat_only,
    is_noise_or_filler,
    is_off_topic_query,
    is_support_or_out_of_scope_query,
    is_voice_checkout_or_payment_attempt,
    parse_ai_shopping_query,
)
from app.services.bolo_live_relay import handle_bolo_live_websocket, issue_live_ws_ticket
from app.services.bolo_provider_manager import (
    get_provider_capabilities,
    resolve_voice_gender,
    run_conversational_with_failover,
    stream_conversational_with_failover,
    synthesize_static_clip,
    synthesize_voice_preview,
    synthesize_voice_speech,
    transcribe_audio_with_groq,
)
from app.services.bolo_usage_service import (
    build_limit_reached_payload,
    commit_voice_turn_seconds,
    current_ist_date,
    get_bolo_daily_telemetry_summary,
    get_global_daily_turns,
    get_sarvam_chars_used_today,
    get_voice_pause_reason,
    get_voice_usage_status,
    is_voice_paused_for_day,
    next_ist_midnight_utc,
    record_bolo_turn_telemetry,
)
from app.services.bolo_voice_providers import sanitize_spoken_reply
from app.services.catalog_service import is_legacy_bad_image_url
from app.services.gemini_service import (
    generate_conversational_response,
    generate_structured_shopping_response,
    get_gemini_diagnostic,
    get_last_gemini_error_kind,
    is_gemini_rate_limited_recently,
    stream_conversational_response,
)
from app.services.geo_service import has_valid_coordinates, is_within_service_radius, resolve_store_delivery_radius_km
from app.services.play_reviewer import is_reviewer_payload, is_reviewer_store_id
from app.services.pilot_isolation import can_viewer_access_cohort, is_pilot_payload, is_pilot_record

router = APIRouter(prefix="/ai", tags=["AI Voice Assistant"])
logger = logging.getLogger("gaonbazaar.bolo.api")


@router.get("/diagnostic")
async def gemini_ai_diagnostic(
    x_admin_key: Optional[str] = Header(None, alias="X-Admin-Key"),
    credentials: Optional[HTTPAuthorizationCredentials] = Depends(security_bearer),
):
    is_authorized = False
    if x_admin_key and secrets.compare_digest(x_admin_key.strip(), settings.ADMIN_API_KEY.strip()):
        is_authorized = True
    elif credentials and credentials.credentials:
        payload = decode_access_token(credentials.credentials)
        if payload and str(payload.get("role") or "").lower() in ("admin", "super_admin", "hub_manager"):
            is_authorized = True
    if not is_authorized:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Forbidden: Administrative access required",
        )
    diag = get_gemini_diagnostic()
    diag["bolo_providers"] = get_provider_capabilities()
    diag["daily_telemetry"] = get_bolo_daily_telemetry_summary()
    return diag


@router.get("/usage")
async def get_bolo_usage(
    user_payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    if str(user_payload.get("role") or "").lower() != "customer":
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Customer account required")
    user_id = str(user_payload.get("sub") or "")
    if not user_id:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Valid customer account required")
    usage = await get_voice_usage_status(user_id, db)
    u_row = (await db.execute(select(User.preferred_voice).where(User.id == user_id))).first()
    pref_voice = resolve_voice_gender(u_row[0] if u_row else "female")
    telem = get_bolo_daily_telemetry_summary()
    return {
        "usage": usage,
        "preferred_voice": pref_voice,
        "capabilities": get_provider_capabilities(),
        "daily_summary": {
            "ist_date": telem["ist_date"],
            "ist_day_sarvam_chars": telem["ist_day_sarvam_chars"],
            "sarvam_daily_char_cap": telem["sarvam_daily_char_cap"],
            "est_cost_inr": telem["est_cost_inr"],
        },
    }


@router.post("/voice-preference")
async def save_bolo_voice_preference(
    req: VoicePreferenceRequest,
    user_payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    if str(user_payload.get("role") or "").lower() != "customer":
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Customer account required")
    user_id = str(user_payload.get("sub") or "")
    res = await db.execute(select(User).where(User.id == user_id))
    user = res.scalars().first()
    if not user:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Customer account not found")
    voice_clean = resolve_voice_gender(req.preferred_voice)
    user.preferred_voice = voice_clean
    await db.commit()
    return {"preferred_voice": voice_clean}


@router.get("/clip")
async def get_bolo_static_clip(
    kind: str = Query("greeting"),
    voice: str = Query("female"),
    lang: str = Query("hi"),
    user_payload: dict = Depends(get_current_user_payload),
):
    """Serves permanently cached tiny Sarvam MP3 clips (greeting, platform_intro, refusals, search_filler)."""
    if str(user_payload.get("role") or "").lower() != "customer":
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Customer account required")
    clip = await synthesize_static_clip(kind=kind, gender=voice, language=lang)
    audio_b = clip.get("audio_bytes") or clip.get("wav_bytes")
    if clip.get("available") and audio_b:
        return Response(
            content=audio_b,
            media_type=str(clip.get("media_type") or "audio/mpeg"),
            headers={
                "Cache-Control": "private, max-age=86400",
                "X-Bolo-Clip-Kind": str(clip.get("kind") or kind),
                "X-Bolo-Voice-Engine": str(clip.get("engine") or "sarvam"),
                "X-Bolo-Voice-Name": str(clip.get("voice") or resolve_voice_gender(voice)),
                "X-Bolo-Voice-Lang": str(clip.get("lang_code") or ("hi-IN" if lang.lower().startswith("hi") else "en-IN")),
                "X-Bolo-TTS-Ms": str(int(clip.get("tts_ms") or 0)),
                "X-Bolo-TTS-Chars": str(int(clip.get("chars") or 0)),
                "X-Bolo-TTS-Cost-INR": f"{float(clip.get('cost_inr') or 0.0):.4f}",
                "X-Bolo-Voice-Fallback": str(clip.get("fallback_reason") or "")[:160],
            },
        )
    return JSONResponse(
        content={
            "available": False,
            "kind": str(clip.get("kind") or kind),
            "text": str(clip.get("text") or ""),
            "engine": "device_tts",
            "reason": str(clip.get("error_reason") or ""),
        },
    )


@router.get("/voice-preview")
async def get_bolo_voice_preview(
    voice: str = Query("female"),
    lang: str = Query("en"),
    user_payload: dict = Depends(get_current_user_payload),
):
    if str(user_payload.get("role") or "").lower() != "customer":
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Customer account required")
    preview = await synthesize_voice_preview(gender=voice, language=lang)
    audio_b = preview.get("audio_bytes") or preview.get("wav_bytes")
    media_type = str(preview.get("media_type") or ("audio/wav" if preview.get("wav_bytes") else "audio/mpeg"))
    engine = str(preview.get("engine") or "device_tts")
    voice_name = str(preview.get("voice") or resolve_voice_gender(voice))
    lang_code = str(preview.get("lang_code") or ("hi-IN" if lang.lower().startswith("hi") else "en-IN"))
    tts_ms = int(preview.get("tts_ms") or 0)
    tts_chars = int(preview.get("chars") or 0)
    cost_inr = float(preview.get("cost_inr") or 0.0)
    fallback_reason = str(preview.get("fallback_reason") or "")
    err_reason = str(preview.get("error_reason") or "")
    logger.info(
        "[Bolo TTS] endpoint=voice-preview gender=%s lang=%s available=%s tts_provider=%s tts_speaker=%s tts_chars=%d cost_inr=%.4f tts_ms=%d audio_bytes=%d fallback=%s err=%s",
        resolve_voice_gender(voice),
        lang_code,
        bool(preview.get("available") and audio_b),
        engine,
        voice_name,
        tts_chars,
        cost_inr,
        tts_ms,
        len(audio_b) if audio_b else 0,
        fallback_reason,
        err_reason,
    )
    if preview.get("available") and audio_b:
        return Response(
            content=audio_b,
            media_type=media_type,
            headers={
                "Cache-Control": "private, max-age=3600",
                "X-Bolo-Voice-Engine": engine,
                "X-Bolo-Voice-Name": voice_name,
                "X-Bolo-Voice-Lang": lang_code,
                "X-Bolo-TTS-Ms": str(tts_ms),
                "X-Bolo-TTS-Chars": str(tts_chars),
                "X-Bolo-TTS-Cost-INR": f"{cost_inr:.4f}",
                "X-Bolo-Voice-Fallback": fallback_reason[:160],
            },
        )
    return JSONResponse(
        content={
            "available": False,
            "engine": "device_tts",
            "voice": resolve_voice_gender(voice),
            "voice_name": voice_name,
            "lang_code": lang_code,
            "tts_ms": tts_ms,
            "tts_chars": tts_chars,
            "cost_inr": cost_inr,
            "fallback_reason": fallback_reason,
            "reason": err_reason,
        },
    )


@router.post("/speak")
async def synthesize_bolo_reply_speech(
    body: Dict[str, Any],
    user_payload: dict = Depends(get_current_user_payload),
):
    """Synthesizes natural Indian speech audio (Sarvam `bulbul:v4-flash` MP3 -> Edge TTS -> IN device TTS)."""
    if str(user_payload.get("role") or "").lower() != "customer":
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Customer account required")
    text = str(body.get("text") or "").strip()
    voice = str(body.get("voice") or "female")
    lang = str(body.get("language") or body.get("lang") or "hi")
    res = await synthesize_voice_speech(text=text, gender=voice, language=lang)
    audio_b = res.get("audio_bytes") or res.get("wav_bytes")
    media_type = str(res.get("media_type") or ("audio/wav" if res.get("wav_bytes") else "audio/mpeg"))
    engine = str(res.get("engine") or "device_tts")
    voice_name = str(res.get("voice") or resolve_voice_gender(voice))
    lang_code = str(res.get("lang_code") or ("hi-IN" if lang.lower().startswith("hi") else "en-IN"))
    tts_ms = int(res.get("tts_ms") or 0)
    tts_chars = int(res.get("chars") or len(text))
    cost_inr = float(res.get("cost_inr") or 0.0)
    fallback_reason = str(res.get("fallback_reason") or "")
    err_reason = str(res.get("error_reason") or "")
    telem_tts = record_bolo_turn_telemetry(
        is_error=not bool(res.get("available") and audio_b),
        fallback_reason=fallback_reason or err_reason,
        tts_ms=tts_ms,
        tts_chars=tts_chars,
        mp3_bytes=len(audio_b) if audio_b else 0,
    )
    logger.info(
        "[Bolo TTS] endpoint=speak gender=%s lang=%s available=%s tts_provider=%s tts_speaker=%s tts_chars=%d est_cost_inr=%.4f ist_day_sarvam_chars=%d/%d tts_ms=%d mp3_bytes=%d fallback=%s err=%s text=%r",
        resolve_voice_gender(voice),
        lang_code,
        bool(res.get("available") and audio_b),
        engine,
        voice_name,
        tts_chars,
        cost_inr,
        telem_tts["ist_day_sarvam_chars"],
        telem_tts["sarvam_daily_char_cap"],
        tts_ms,
        len(audio_b) if audio_b else 0,
        fallback_reason,
        err_reason,
        text[:80],
    )
    if res.get("available") and audio_b:
        return Response(
            content=audio_b,
            media_type=media_type,
            headers={
                "X-Bolo-Voice-Engine": engine,
                "X-Bolo-Voice-Name": voice_name,
                "X-Bolo-Voice-Lang": lang_code,
                "X-Bolo-TTS-Ms": str(tts_ms),
                "X-Bolo-TTS-Chars": str(tts_chars),
                "X-Bolo-TTS-Cost-INR": f"{cost_inr:.4f}",
                "X-Bolo-Voice-Fallback": fallback_reason[:160],
            },
        )
    return JSONResponse(
        content={
            "available": False,
            "engine": "device_tts",
            "voice": resolve_voice_gender(voice),
            "voice_name": voice_name,
            "lang_code": lang_code,
            "tts_ms": tts_ms,
            "tts_chars": tts_chars,
            "cost_inr": cost_inr,
            "fallback_reason": fallback_reason,
            "reason": err_reason,
        },
    )


@router.post("/transcribe")
async def transcribe_bolo_audio(
    file: UploadFile = File(...),
    language_hint: Optional[str] = Form(default=None),
    voice_seconds: Optional[int] = Form(default=None),
    user_payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    if str(user_payload.get("role") or "").lower() != "customer":
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Customer account required")
    user_id = str(user_payload.get("sub") or "")
    usage = await get_voice_usage_status(user_id, db)
    if usage.get("limit_reached") or is_voice_paused_for_day():
        reason = get_voice_pause_reason() or "daily_voice_limit"
        return JSONResponse(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            content=build_limit_reached_payload(reason=reason, usage=usage),
        )
    raw = await file.read(1024 * 1024 * 4)
    hint = None if (language_hint or "").strip().lower() in ("", "auto") else language_hint
    res = await transcribe_audio_with_groq(
        audio_bytes=raw,
        filename=file.filename or "speech.wav",
        mime_type=file.content_type or "audio/wav",
        language_hint=hint,
    )
    record_bolo_turn_telemetry(
        is_error=not bool(res.get("ok")),
        stt_ms=int(res.get("stt_ms") or 0),
        wav_bytes=len(raw),
    )
    logger.info(
        "[Bolo STT] wav_bytes=%d duration_sec=%s stt_ms=%d hint=%s ok=%s reason=%s lang=%s stt_transcript=%r",
        len(raw),
        voice_seconds,
        int(res.get("stt_ms") or 0),
        hint or "auto",
        bool(res.get("ok")),
        res.get("reason") or "",
        res.get("detected_language") or "",
        str(res.get("text") or "")[:120],
    )
    if not res.get("ok"):
        if res.get("limit_reached") or res.get("reason") in ("upstream_429", "rate_limited"):
            return JSONResponse(
                status_code=status.HTTP_429_TOO_MANY_REQUESTS,
                content=build_limit_reached_payload(reason="upstream_429", usage=usage),
            )
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Speech transcription fallback is unavailable.",
        )
    if voice_seconds and int(voice_seconds) > 0:
        usage = await commit_voice_turn_seconds(user_id, int(voice_seconds), db)
    return {**res, "usage": usage}


@router.post("/live/ticket")
async def create_bolo_live_ws_ticket(
    user_payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    if str(user_payload.get("role") or "").lower() != "customer":
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Customer account required")
    user_id = str(user_payload.get("sub") or "")
    usage = await get_voice_usage_status(user_id, db)
    if usage.get("limit_reached"):
        return JSONResponse(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            content=build_limit_reached_payload(
                reason=get_voice_pause_reason() or "daily_voice_limit",
                usage=usage,
            ),
        )
    ticket_info = issue_live_ws_ticket(user_payload)
    return {
        **ticket_info,
        "usage": usage,
        "capabilities": get_provider_capabilities(),
    }


@router.websocket("/live/ws")
async def bolo_live_websocket_endpoint(
    websocket: WebSocket,
    db: AsyncSession = Depends(get_db),
):
    await handle_bolo_live_websocket(websocket, db)


async def _reserve_ai_quota_and_validate_customer(
    user_payload: dict,
    db: AsyncSession,
    *,
    input_mode: str = "voice",
) -> str:
    if str(user_payload.get("role") or "").lower() != "customer":
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Customer account required",
        )
    user_id = user_payload.get("sub")
    if not user_id or not isinstance(user_id, str):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Valid customer account required",
        )

    global_turns = await get_global_daily_turns(db)
    if global_turns >= settings.RESOLVED_BOLO_GLOBAL_DAILY_TURNS:
        lim = build_limit_reached_payload(reason="global_daily_turns")
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail=lim["message_en"],
            headers={"X-Bolo-Limit-Reason": "global_daily_turns"},
        )

    now = datetime.now(timezone.utc)
    usage_date = current_ist_date()
    daily_limit = (
        min(settings.RESOLVED_BOLO_TEXT_DAILY_LIMIT, settings.AI_CONVERSATION_DAILY_LIMIT)
        if input_mode == "text"
        else settings.AI_CONVERSATION_DAILY_LIMIT
    )
    dialect = db.get_bind().dialect.name
    if dialect == "sqlite":
        usage_insert = sqlite_insert(AIConversationUsage)
    elif dialect == "postgresql":
        usage_insert = postgresql_insert(AIConversationUsage)
    else:
        raise RuntimeError(f"AI conversation quota accounting is unsupported for database dialect: {dialect}")

    usage_table = AIConversationUsage.__table__
    usage_statement = usage_insert.values(
        user_id=user_id,
        usage_date=usage_date,
        request_count=1,
        active_voice_seconds=0,
    ).on_conflict_do_update(
        index_elements=[usage_table.c.user_id],
        set_={
            "usage_date": usage_date,
            "request_count": case(
                (usage_table.c.usage_date == usage_date, usage_table.c.request_count + 1),
                else_=1,
            ),
            "active_voice_seconds": case(
                (usage_table.c.usage_date == usage_date, usage_table.c.active_voice_seconds),
                else_=0,
            ),
        },
        where=or_(
            usage_table.c.usage_date != usage_date,
            usage_table.c.request_count < daily_limit,
        ),
    ).returning(usage_table.c.request_count)
    reservation = await db.execute(usage_statement)
    reserved_count = reservation.scalar_one_or_none()
    await db.commit()
    if reserved_count is None:
        next_day_utc = next_ist_midnight_utc(usage_date)
        retry_after = max(1, int((next_day_utc - now).total_seconds()))
        reason = "text_daily_limit" if input_mode == "text" else "daily_voice_limit"
        lim = build_limit_reached_payload(reason=reason)
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail=lim["message_en"],
            headers={"Retry-After": str(retry_after), "X-Bolo-Limit-Reason": reason},
        )
    return user_id


def _sanitize_conversation_history(items: List[Dict[str, Any]]) -> List[Dict[str, str]]:
    history: List[Dict[str, str]] = []
    for item in items[-8:]:
        role = item.get("role")
        text = item.get("text")
        if role in ("user", "assistant") and isinstance(text, str):
            clean_text = text.strip()[:500]
            if clean_text:
                history.append({"role": role, "text": clean_text})
    return history


def _fast_path_conversation_shortcut(data: AIConversationRequest, detected_lang: str) -> Optional[AIConversationResponse]:
    if data.turn_type == "user" and is_voice_checkout_or_payment_attempt(data.query.lower()):
        if detected_lang in ("hi", "hinglish"):
            refusal = (
                "मैं सामान आपके cart में जोड़ सकता हूँ, लेकिन final order या payment मैं confirm नहीं कर सकता। "
                "कृपया नीचे Open Cart दबाकर अपना order review और confirm कर लें।"
            )
        else:
            refusal = (
                "I can add everything to your cart, but I can't confirm final orders or payments. "
                "Please tap Open Cart below to review and place your order."
            )
        return AIConversationResponse(
            action="open_cart",
            reply=refusal,
            detected_language=detected_lang,
            ai_provider="policy_guard",
            ui_events=[{"type": "open_cart"}],
        )

    if data.turn_type == "user" and is_off_topic_query(data.query):
        refusal = OFF_TOPIC_REFUSAL_HI if detected_lang in ("hi", "hinglish") else OFF_TOPIC_REFUSAL_EN
        return AIConversationResponse(
            action="conversation",
            reply=refusal,
            detected_language=detected_lang,
            ai_provider="scope_guard",
        )

    if data.turn_type == "user" and re.search(
        r"\b(track(?: my)? order|where is my order|order status|delivery status)\b|ऑर्डर कहाँ|ऑर्डर ट्रैक",
        data.query.lower(),
    ):
        track_reply = (
            "मैं आपका ऑर्डर ट्रैक खोल रहा हूँ।"
            if detected_lang == "hi"
            else "Main aapka order tracking khol raha hoon."
            if detected_lang == "hinglish"
            else "Checking your order tracking status."
        )
        return AIConversationResponse(action="track_order", reply=track_reply, detected_language=detected_lang)
    return None


def _finalize_conversation_response(
    *,
    result: Optional[Dict[str, Any]],
    used_provider: str,
    data: AIConversationRequest,
    detected_lang: str,
    history: List[Dict[str, str]],
    ui_events: Optional[List[Dict[str, Any]]] = None,
) -> AIConversationResponse:
    if not isinstance(result, dict):
        used_provider = "fallback"
        result = build_deterministic_conversation_response(
            query=data.query.strip(),
            turn_type=data.turn_type,
            preferred_language=detected_lang,
            history=history,
            cart_items=data.cart_items,
            active_search=data.active_search,
        )

    action = result.get("action")
    if action == "limit_reached":
        lim_info = result.get("limit_info") if isinstance(result.get("limit_info"), dict) else build_limit_reached_payload(reason="upstream_429")
        return AIConversationResponse(
            action="limit_reached",
            reply=str(result.get("reply") or lim_info["message_en"])[:600],
            detected_language=detected_lang,
            ai_provider=used_provider,
            limit_reached=True,
            limit_info=lim_info,
        )
    allowed_actions = (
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
        "open_cart",
    )
    if action not in allowed_actions:
        result = build_deterministic_conversation_response(
            query=data.query.strip(),
            turn_type=data.turn_type,
            preferred_language=detected_lang,
            history=history,
            cart_items=data.cart_items,
            active_search=data.active_search,
        )
        action = result.get("action", "conversation")
        used_provider = "fallback"
    if data.turn_type == "greeting" and action != "conversation":
        action = "conversation"

    raw_detected = result.get("detected_language")
    if data.preferred_language in ("hi", "en"):
        final_lang = data.preferred_language
    else:
        final_lang = raw_detected if raw_detected in ("en", "hi", "hinglish") else detected_lang
    raw_target = result.get("target_query")
    clean_target = raw_target.strip()[:300] if isinstance(raw_target, str) and raw_target.strip() else None
    raw_pack = result.get("pack_size")
    clean_pack = raw_pack.strip()[:40] if isinstance(raw_pack, str) and raw_pack.strip() else None
    raw_qty = result.get("quantity")
    clean_qty: Optional[int] = None
    if isinstance(raw_qty, int) and not isinstance(raw_qty, bool) and 1 <= raw_qty <= 99:
        clean_qty = raw_qty

    if action == "catalog_search":
        catalog_query = result.get("catalog_query")
        if not isinstance(catalog_query, str) or not catalog_query.strip():
            catalog_query = data.query.strip()[:300] or "groceries"
        return AIConversationResponse(
            action="catalog_search",
            catalog_query=catalog_query.strip()[:300],
            target_query=clean_target,
            quantity=clean_qty,
            pack_size=clean_pack,
            detected_language=final_lang,
            ai_provider=used_provider,
        )

    if action in (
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
        "open_cart",
    ):
        reply = result.get("reply")
        clean_reply = reply.strip()[:600] if isinstance(reply, str) and reply.strip() else ""
        llm_model = str(result.get("gemini_model") or result.get("groq_model") or "").strip() or None
        return AIConversationResponse(
            action=action,
            reply=clean_reply,
            catalog_query=(str(result.get("catalog_query") or "").strip()[:300]),
            target_query=clean_target,
            quantity=clean_qty,
            pack_size=clean_pack,
            detected_language=final_lang,
            ai_provider=used_provider,
            llm_model=llm_model,
            ui_events=ui_events or None,
        )

    reply = result.get("reply")
    if not isinstance(reply, str) or not reply.strip():
        reply = (
            "बताइए, मैं आपकी क्या मदद कर सकता हूँ?"
            if final_lang == "hi"
            else "Bataiye, main aapki kya madad kar sakta hoon?"
            if final_lang == "hinglish"
            else "Hello! How can I help you today?"
        )
    llm_model = str(result.get("gemini_model") or result.get("groq_model") or "").strip() or None
    return AIConversationResponse(
        action="conversation",
        reply=sanitize_spoken_reply(reply.strip())[:600],
        detected_language=final_lang,
        ai_provider=used_provider,
        llm_model=llm_model,
        gemini_r1_ms=result.get("gemini_r1_ms"),
        db_tool_ms=result.get("db_tool_ms"),
        gemini_r2_ms=result.get("gemini_r2_ms"),
        tool_names=result.get("tool_names") or None,
        ui_events=ui_events or None,
    )


@router.post(
    "/conversation",
    response_model=AIConversationResponse,
    response_model_exclude_none=True,
)
async def process_ai_conversation(
    data: AIConversationRequest,
    user_payload: dict = Depends(get_current_user_payload),
    db: AsyncSession = Depends(get_db),
):
    await _reserve_ai_quota_and_validate_customer(user_payload, db, input_mode=data.input_mode)

    if data.preferred_language == "hi":
        detected_lang = "hi"
    elif data.preferred_language == "en":
        detected_lang = "en"
    else:
        detected_lang = (
            "en"
            if data.turn_type == "greeting"
            else detect_turn_language(data.query, "en")
        )
    shortcut = _fast_path_conversation_shortcut(data, detected_lang)
    if shortcut is not None:
        return shortcut

    history = _sanitize_conversation_history(data.history)
    result: Optional[Dict[str, Any]] = None
    used_provider = "gemini"
    ui_events: List[Dict[str, Any]] = []
    raw_trimmed = data.query.strip()
    low_trimmed = raw_trimmed.lower()
    if (
        data.turn_type == "user"
        and is_noise_or_filler(low_trimmed)
        and not (isinstance(data.active_search, dict) and bool(data.active_search.get("shown_items")))
    ):
        used_provider = "fallback"
        result = build_deterministic_conversation_response(
            query=raw_trimmed,
            turn_type=data.turn_type,
            preferred_language=detected_lang,
            history=history,
            cart_items=data.cart_items,
            active_search=data.active_search,
        )
    else:
        result, used_provider, ui_events = await run_conversational_with_failover(
            query=raw_trimmed,
            turn_type=data.turn_type,
            preferred_language=detected_lang,
            voice_gender=data.preferred_voice,
            history=history,
            cart_items=data.cart_items,
            active_search=data.active_search,
            user_payload=user_payload,
            latitude=data.latitude,
            longitude=data.longitude,
            db=db,
            gemini_generate_fn=generate_conversational_response,
        )
    return _finalize_conversation_response(
        result=result,
        used_provider=used_provider,
        data=data,
        detected_lang=detected_lang,
        history=history,
        ui_events=ui_events,
    )


@router.post("/conversation/stream")
async def stream_ai_conversation(
    data: AIConversationRequest,
    user_payload: dict = Depends(get_current_user_payload),
):
    """Streaming SSE endpoint for low-latency Bolo two-way voice and chat replies.
    Uses explicit `AsyncSessionLocal()` context managers inside both quota check and
    generator `finally:` so SQLAlchemy asyncpg connections never leak to GC.
    """
    async with AsyncSessionLocal() as quota_db:
        try:
            await _reserve_ai_quota_and_validate_customer(user_payload, quota_db, input_mode=data.input_mode)
        finally:
            await quota_db.close()

    if data.preferred_language == "hi":
        detected_lang = "hi"
    elif data.preferred_language == "en":
        detected_lang = "en"
    else:
        detected_lang = (
            "en"
            if data.turn_type == "greeting"
            else detect_turn_language(data.query, "en")
        )
    history = _sanitize_conversation_history(data.history)
    raw_trimmed = data.query.strip()
    low_trimmed = raw_trimmed.lower()

    async def event_stream():
        def _sse(payload: Dict[str, Any]) -> str:
            return f"data: {json.dumps(payload, ensure_ascii=False)}\n\n"

        t_llm_start = _time.monotonic()
        # Fast-path opening call greeting in <5 ms so Bolo speaks immediately after 1 mic tap.
        if data.turn_type == "greeting":
            greet = build_deterministic_conversation_response(
                query="",
                turn_type="greeting",
                preferred_language=detected_lang,
                history=history,
                cart_items=data.cart_items,
                active_search=data.active_search,
            )
            final_resp = _finalize_conversation_response(
                result=greet,
                used_provider="fast_greeting",
                data=data,
                detected_lang=detected_lang,
                history=history,
            )
            if final_resp.reply:
                yield _sse({"type": "delta", "delta": final_resp.reply})
            yield _sse({"type": "final", **final_resp.model_dump(exclude_none=True)})
            return

        shortcut = _fast_path_conversation_shortcut(data, detected_lang)
        if shortcut is not None:
            if shortcut.reply:
                yield _sse({"type": "delta", "delta": shortcut.reply})
            yield _sse({"type": "final", **shortcut.model_dump(exclude_none=True)})
            return

        if (
            is_noise_or_filler(low_trimmed)
            and not (isinstance(data.active_search, dict) and bool(data.active_search.get("shown_items")))
        ):
            det = build_deterministic_conversation_response(
                query=raw_trimmed,
                turn_type=data.turn_type,
                preferred_language=detected_lang,
                history=history,
                cart_items=data.cart_items,
                active_search=data.active_search,
            )
            final_resp = _finalize_conversation_response(
                result=det,
                used_provider="fallback",
                data=data,
                detected_lang=detected_lang,
                history=history,
            )
            if final_resp.reply:
                yield _sse({"type": "delta", "delta": final_resp.reply})
            yield _sse({"type": "final", **final_resp.model_dump(exclude_none=True)})
            return

        result: Optional[Dict[str, Any]] = None
        used_provider = "gemini"
        ui_events: List[Dict[str, Any]] = []
        sent_deltas = False
        async with AsyncSessionLocal() as stream_db:
            try:
                async for ev in stream_conversational_with_failover(
                    query=raw_trimmed,
                    turn_type=data.turn_type,
                    preferred_language=detected_lang,
                    voice_gender=data.preferred_voice,
                    history=history,
                    cart_items=data.cart_items,
                    active_search=data.active_search,
                    user_payload=user_payload,
                    latitude=data.latitude,
                    longitude=data.longitude,
                    db=stream_db,
                    gemini_stream_fn=stream_conversational_response,
                ):
                    if ev.get("type") == "delta" and ev.get("delta"):
                        sent_deltas = True
                        yield _sse({"type": "delta", "delta": ev["delta"]})
                    elif ev.get("type") == "filler":
                        yield _sse({"type": "filler", "kind": ev.get("kind") or "search_filler", "tool": ev.get("tool") or ""})
                    elif ev.get("type") == "final":
                        result = ev.get("data")
                        used_provider = str(ev.get("provider") or "fallback")
                        ui_events = ev.get("ui_events") or []
            finally:
                if stream_db.in_transaction():
                    await stream_db.rollback()
                await stream_db.close()

        llm_ms = int((_time.monotonic() - t_llm_start) * 1000)
        if not isinstance(result, dict):
            used_provider = "fallback"
        final_resp = _finalize_conversation_response(
            result=result,
            used_provider=used_provider,
            data=data,
            detected_lang=detected_lang,
            history=history,
            ui_events=ui_events,
        )
        if not sent_deltas and final_resp.action == "conversation" and final_resp.reply:
            yield _sse({"type": "delta", "delta": final_resp.reply})
        telem_turn = record_bolo_turn_telemetry(
            is_turn=True,
            is_error=(final_resp.ai_provider or used_provider) == "fallback" and data.turn_type == "user",
            llm_ms=llm_ms,
        )
        logger.info(
            "[Bolo Turn] turn_type=%s llm_provider=%s llm_model=%s gemini_r1_ms=%s db_tool_ms=%s gemini_r2_ms=%s llm_ms=%d tools=%s action=%s lang=%s ui_events=%d error_count=%d est_cost_inr=%.4f ist_day_sarvam_chars=%d/%d query=%r reply=%r",
            data.turn_type,
            final_resp.ai_provider or used_provider,
            final_resp.llm_model or "",
            final_resp.gemini_r1_ms if final_resp.gemini_r1_ms is not None else 0,
            final_resp.db_tool_ms if final_resp.db_tool_ms is not None else 0,
            final_resp.gemini_r2_ms if final_resp.gemini_r2_ms is not None else 0,
            llm_ms,
            final_resp.tool_names or [],
            final_resp.action,
            final_resp.detected_language,
            len(ui_events),
            telem_turn["error_count"],
            telem_turn["est_cost_inr"],
            telem_turn["ist_day_sarvam_chars"],
            telem_turn["sarvam_daily_char_cap"],
            raw_trimmed[:120],
            (final_resp.reply or "")[:120],
        )
        yield _sse({"type": "final", **final_resp.model_dump(exclude_none=True)})

    return StreamingResponse(
        event_stream(),
        media_type="text/event-stream",
        headers={
            "Cache-Control": "no-cache",
            "X-Accel-Buffering": "no",
        },
    )


def _tokenize_product_keywords(p: StoreProduct) -> List[str]:
    parts: List[str] = []
    var_bits: List[Optional[str]] = []
    raw_vjson = getattr(p, "variants_json", None)
    if raw_vjson:
        try:
            parsed_v = json.loads(raw_vjson) if isinstance(raw_vjson, str) else raw_vjson
            if isinstance(parsed_v, list):
                for v in parsed_v:
                    if isinstance(v, dict):
                        var_bits.extend([
                            v.get("label"), v.get("colour"), v.get("size"),
                            v.get("ram"), v.get("storage"), v.get("portion"),
                        ])
        except Exception:
            pass
    for raw in [
        p.custom_name_en,
        p.custom_name_hi,
        getattr(p, "brand", None),
        getattr(p, "variant", None),
        p.global_item.name_en if p.global_item else None,
        p.global_item.name_hi if p.global_item else None,
        getattr(p.global_item, "brand", None) if p.global_item else None,
        getattr(p.global_item, "aliases", None) if p.global_item else None,
        p.global_item.tags if p.global_item else None,
        *var_bits,
    ]:
        if raw:
            low = str(raw).lower().strip()
            if len(low) >= 2:
                parts.append(low)
            parts.extend(tok for tok in re.split(r"[,;/|\s()]+", low) if len(tok) >= 3)
    return list(dict.fromkeys(parts))


def _serialize_store_product(
    p: StoreProduct,
    store_name_map: Dict[str, str],
    store_coords_map: Optional[Dict[str, Any]] = None,
) -> Dict[str, Any]:
    cust_price = float(p.customer_price if getattr(p, "customer_price", None) is not None else p.price)
    img = (p.image_url or "").strip()
    if is_legacy_bad_image_url(img) and p.global_item and (p.global_item.image_url or "").strip():
        if not is_legacy_bad_image_url(p.global_item.image_url):
            img = p.global_item.image_url.strip()
    if is_legacy_bad_image_url(img):
        img = ""
    coords = (store_coords_map or {}).get(p.store_id)
    return {
        "id": p.id,
        "global_product_id": p.global_product_id,
        "store_id": p.store_id,
        "store_name": store_name_map.get(p.store_id, ""),
        "store_latitude": coords[0] if coords else None,
        "store_longitude": coords[1] if coords else None,
        "name_en": p.custom_name_en or (p.global_item.name_en if p.global_item else "Product"),
        "name_hi": p.custom_name_hi or (p.global_item.name_hi if p.global_item else "उत्पाद"),
        "category": p.category or (p.global_item.category if p.global_item else "Grocery"),
        "subcategory": getattr(p, "subcategory", None) or (getattr(p.global_item, "subcategory", None) if p.global_item else None),
        "brand": getattr(p, "brand", None) or (getattr(p.global_item, "brand", None) if p.global_item else None),
        "unit": p.unit or (p.global_item.default_unit if p.global_item else "1 unit"),
        "price": cust_price,
        "mrp": float(p.mrp or cust_price),
        "image_url": img,
        "in_stock": bool(p.in_stock and (p.stock_quantity is None or p.stock_quantity > 0)),
        "stock_quantity": int(p.stock_quantity or 0),
        "keywords": _tokenize_product_keywords(p),
    }


def _to_matched_info(m: Dict[str, Any]) -> MatchedProductInfo:
    return MatchedProductInfo(
        id=str(m["id"]),
        name_en=str(m.get("name_en") or "Product"),
        name_hi=str(m.get("name_hi") or "उत्पाद"),
        unit=str(m.get("unit") or ""),
        price=float(m.get("price") or 0.0),
        image_url=str(m.get("image_url") or ""),
        category=m.get("category"),
        subcategory=m.get("subcategory"),
        brand=m.get("brand"),
        store_id=m.get("store_id"),
        store_name=m.get("store_name"),
        in_stock=bool(m.get("in_stock", True)),
        stock_quantity=int(m.get("stock_quantity") or 0),
    )


@router.post("/query", response_model=AIQueryResponse)
async def process_ai_query(
    data: AIQueryRequest,
    credentials: Optional[HTTPAuthorizationCredentials] = Depends(security_bearer),
    db: AsyncSession = Depends(get_db),
):
    raw_query = (data.query or "").strip()
    lowered = raw_query.lower()
    lang = (data.preferred_language or data.language_code or "hi").lower()
    if lang == "auto":
        lang = "hi" if any("\u0900" <= ch <= "\u097f" for ch in raw_query) else "en"
    is_hi = lang == "hi"

    user_id: Optional[str] = None
    viewer_payload: Optional[Dict[str, Any]] = None
    if credentials and credentials.credentials:
        payload = decode_access_token(credentials.credentials)
        if payload:
            viewer_payload = payload
            user_id = payload.get("sub")

    lat = data.latitude
    lng = data.longitude
    saved_addresses: List[Dict[str, Any]] = []
    recent_orders: List[Dict[str, Any]] = []
    ration_summary: List[Dict[str, Any]] = []

    if user_id:
        addr_res = await db.execute(
            select(Address)
            .where(Address.user_id == user_id, Address.is_deleted == False)
            .order_by(Address.is_default.desc(), Address.created_at.desc())
        )
        addrs = addr_res.scalars().all()
        for a in addrs:
            saved_addresses.append(
                {
                    "id": a.id,
                    "title": a.title,
                    "village": a.village,
                    "is_default": a.is_default,
                }
            )
            if (lat is None or lng is None) and a.is_default:
                lat = a.latitude
                lng = a.longitude
        if (lat is None or lng is None) and addrs:
            lat = addrs[0].latitude
            lng = addrs[0].longitude

        ord_res = await db.execute(
            select(Order)
            .options(selectinload(Order.store))
            .where(Order.customer_id == user_id)
            .order_by(Order.placed_at.desc())
            .limit(3)
        )
        now = datetime.now(timezone.utc)
        for o in ord_res.scalars().all():
            rem_sec = 0
            if o.cancel_until:
                cu = o.cancel_until if o.cancel_until.tzinfo else o.cancel_until.replace(tzinfo=timezone.utc)
                rem_sec = max(0, int((cu - now).total_seconds()))
            recent_orders.append(
                {
                    "order_id": o.order_id or o.id,
                    "id": o.id,
                    "status": o.status,
                    "payment_method": o.payment_method,
                    "payment_status": o.payment_status,
                    "total_amount": o.total_amount,
                    "store_name": o.store.shop_name if o.store else None,
                    "cancel_seconds_remaining": rem_sec,
                }
            )

        rl_res = await db.execute(
            select(MonthlyRationList)
            .options(selectinload(MonthlyRationList.items))
            .where(MonthlyRationList.user_id == user_id)
        )
        for rl in rl_res.scalars().all():
            ration_summary.append({"id": rl.id, "name": rl.name, "item_count": len(rl.items)})

    # Determine serviceable online stores strictly within store/platform delivery radius & cohort isolation
    viewer_rev = is_reviewer_payload(viewer_payload)
    viewer_pilot = is_pilot_payload(viewer_payload)
    store_query = select(Store).options(selectinload(Store.owner)).where(Store.is_approved == True)
    all_stores = [
        s for s in (await db.execute(store_query)).scalars().all()
        if (s.owner is None or s.owner.is_active)
        and can_viewer_access_cohort(
            viewer_is_rev=viewer_rev,
            viewer_is_pilot=viewer_pilot,
            target_is_rev=is_reviewer_store_id(s.id),
            target_is_pilot=is_pilot_record(s),
        )
    ]
    nearby_stores: List[Dict[str, Any]] = []
    store_name_map: Dict[str, str] = {s.id: s.shop_name for s in all_stores}
    store_coords_map: Dict[str, Any] = {s.id: (s.latitude, s.longitude) for s in all_stores}
    candidate_store_ids: List[str] = []

    if data.store_id:
        for s in all_stores:
            if s.id == data.store_id:
                candidate_store_ids = [s.id]
                dist = (
                    is_within_service_radius(s.latitude, s.longitude, lat, lng, max_radius_km=resolve_store_delivery_radius_km(s))[1]
                    if has_valid_coordinates(s.latitude, s.longitude) and has_valid_coordinates(lat, lng)
                    else None
                )
                nearby_stores.append({"id": s.id, "shop_name": s.shop_name, "is_online": s.is_online, "distance_km": dist})
    elif has_valid_coordinates(lat, lng):
        ranked = []
        for s in all_stores:
            if not s.is_online or not has_valid_coordinates(s.latitude, s.longitude):
                continue
            ok, dist = is_within_service_radius(
                s.latitude, s.longitude, lat, lng, max_radius_km=resolve_store_delivery_radius_km(s)
            )
            if ok:
                ranked.append((dist, s))
        ranked.sort(key=lambda pair: pair[0])
        for dist, s in ranked:
            candidate_store_ids.append(s.id)
            nearby_stores.append({"id": s.id, "shop_name": s.shop_name, "is_online": True, "distance_km": dist})
    else:
        for s in all_stores:
            if s.is_online:
                candidate_store_ids.append(s.id)
                nearby_stores.append({"id": s.id, "shop_name": s.shop_name, "is_online": True, "distance_km": None})

    serialized_products: List[Dict[str, Any]] = []
    product_by_id: Dict[str, Dict[str, Any]] = {}
    if candidate_store_ids:
        sp_res = await db.execute(
            select(StoreProduct)
            .options(selectinload(StoreProduct.global_item))
            .where(
                StoreProduct.store_id.in_(candidate_store_ids),
                or_(StoreProduct.approval_status == "APPROVED", StoreProduct.approval_status.is_(None)),
            )
        )
        for sp in sp_res.scalars().all():
            item_dict = _serialize_store_product(sp, store_name_map, store_coords_map)
            product_by_id[sp.id] = item_dict
            if item_dict["in_stock"]:
                serialized_products.append(item_dict)

    cart_snapshot = data.cart_items or []

    # Strict separation: Shopping Assistant handles ONLY product discovery and cart actions.
    if is_voice_checkout_or_payment_attempt(lowered):
        reply_en = "I can’t place an order."
        reply_hi = "मैं ऑर्डर नहीं दे सकता।"
        return AIQueryResponse(
            intent="CANNOT_PLACE_ORDER",
            query=raw_query,
            quantity=0,
            reply=reply_hi if is_hi else reply_en,
            reply_hi=reply_hi,
            reply_en=reply_en,
            confidence=0.99,
            items=[],
            action_payload={},
            follow_up_suggestions=[],
            ai_provider="deterministic",
        )

    # Order tracking, payment deductions, refunds, complaints, OTP/login belong in Support Chat.
    if is_support_or_out_of_scope_query(lowered):
        reply_en = (
            "I am your Smart Shopping Assistant and only help find products or manage your cart. "
            "For order tracking, payment issues, refunds, login/OTP, address, or placing orders, "
            "please open Account → Help & Support → Support Chat."
        )
        reply_hi = (
            "मैं आपका शॉपिंग साथी हूँ — सिर्फ़ सामान ढूँढने और कार्ट में डालने में मदद करता हूँ। "
            "ऑर्डर, पेमेंट, रिफंड, लॉगिन या किसी और मदद के लिए अकाउंट → मदद और सहायता → सपोर्ट चैट खोलें।"
        )
        return AIQueryResponse(
            intent="REDIRECT_SUPPORT",
            query=raw_query,
            quantity=0,
            reply=reply_hi if is_hi else reply_en,
            reply_hi=reply_hi,
            reply_en=reply_en,
            confidence=0.98,
            items=[],
            action_payload={"open_support_chat": True},
            follow_up_suggestions=[],
            ai_provider="deterministic",
        )

    # Pure greetings, general chat, Apna GaonBazaar questions, or noise get natural replies without searching products.
    if is_greeting_or_chat_only(lowered) or is_noise_or_filler(lowered) or re.search(
        r"\b(gaonbazaar|gaon bazaar|cancel|cancellation|refund|vendor|runner|gaon dukaan|gaon mitra|delivery fee|platform fee|how does it work|what is this app)\b",
        lowered,
    ):
        chat_lang = detect_turn_language(raw_query, "hi" if is_hi else "en")
        if is_noise_or_filler(lowered):
            det_chat = build_deterministic_conversation_response(
                query=raw_query,
                turn_type="user",
                preferred_language=chat_lang,
                history=data.history or [],
                cart_items=cart_snapshot,
            )
            chat_reply = str(det_chat.get("reply") or "Hello! How can I help you today?").strip()
            provider_used = "deterministic"
        else:
            conv_res, conv_provider, _ = await run_conversational_with_failover(
                query=raw_query,
                turn_type="user",
                preferred_language=chat_lang,
                voice_gender="female",
                history=_sanitize_conversation_history(data.history or []),
                cart_items=cart_snapshot,
                active_search=None,
                user_payload=viewer_payload or {"sub": "", "role": "customer"},
                latitude=lat,
                longitude=lng,
                db=db,
                gemini_generate_fn=generate_conversational_response,
            )
            chat_reply = str((conv_res or {}).get("reply") or "Hello! How can I help you today?").strip()
            provider_used = "deterministic" if conv_provider == "fallback" else conv_provider
        return AIQueryResponse(
            intent="GENERAL_HELP",
            query=raw_query,
            quantity=0,
            reply=chat_reply,
            reply_hi=chat_reply if chat_lang in ("hi", "hinglish") else "नमस्ते! बताइए मैं आपकी क्या मदद कर सकता हूँ?",
            reply_en=chat_reply if chat_lang == "en" else "Hello! How can I help you today?",
            confidence=0.98,
            items=[],
            candidate_products=[],
            action_payload={},
            follow_up_suggestions=[],
            ai_provider=provider_used,
        )

    # Try Gemini Interactions API when configured (skip if upstream quota was just exhausted to keep deterministic fallback responsive)
    if settings.RESOLVED_GEMINI_API_KEY and not is_gemini_rate_limited_recently():
        gem_res = await generate_structured_shopping_response(
            query=raw_query,
            preferred_language="hi" if is_hi else "en",
            history=data.history,
            context_payload={
                "location_known": lat is not None and lng is not None,
                "nearby_stores": nearby_stores[:8],
                "available_products": [
                    {
                        "product_id": p["id"],
                        "store_id": p["store_id"],
                        "store_name": p["store_name"],
                        "name_en": p["name_en"],
                        "name_hi": p["name_hi"],
                        "unit": p["unit"],
                        "price": p["price"],
                        "stock_quantity": p["stock_quantity"],
                    }
                    for p in serialized_products[:45]
                ],
                "cart_items": cart_snapshot,
            },
        )
        if gem_res:
            gem_intent = str(gem_res.get("intent") or "GENERAL_HELP").upper()
            if gem_intent in ("REDIRECT_SUPPORT", "CHECK_ORDER_STATUS", "CHECK_PAYMENT_STATUS"):
                reply_en = (
                    "I only assist with shopping search and cart management. "
                    "Please open Account → Help & Support → Support Chat for order or payment support."
                )
                reply_hi = (
                    "मैं सिर्फ़ सामान ढूँढने और कार्ट बनाने में मदद करता हूँ। "
                    "ऑर्डर या पेमेंट से जुड़ी मदद के लिए अकाउंट → मदद और सहायता → सपोर्ट चैट खोलें।"
                )
                return AIQueryResponse(
                    intent="REDIRECT_SUPPORT",
                    query=raw_query,
                    quantity=0,
                    reply=reply_hi if is_hi else reply_en,
                    reply_hi=reply_hi,
                    reply_en=reply_en,
                    confidence=0.96,
                    items=[],
                    action_payload={"open_support_chat": True},
                    follow_up_suggestions=["Add 1 litre milk", "Show my cart"],
                    ai_provider="gemini",
                )

            valid_items: List[Dict[str, Any]] = []
            first_matched: Optional[MatchedProductInfo] = None
            first_qty = 1
            for req_item in gem_res.get("items") or []:
                pid = str(req_item.get("product_id") or "")
                db_prod = product_by_id.get(pid)
                if not db_prod or not db_prod.get("in_stock"):
                    continue
                qty = max(1, min(int(req_item.get("quantity") or 1), max(1, int(db_prod.get("stock_quantity") or 20))))
                if first_matched is None:
                    first_matched = _to_matched_info(db_prod)
                    first_qty = qty
                valid_items.append(
                    {
                        "product": db_prod,
                        "quantity": qty,
                    }
                )

            if gem_intent in ("ADD_TO_CART", "UPDATE_QUANTITY") and not valid_items:
                reply_en = "Sorry, this product is currently unavailable."
                reply_hi = "माफ़ कीजिए, यह सामान अभी स्टॉक में नहीं है।"
                gem_intent = "UNAVAILABLE_ITEM"
            else:
                reply_en = str(gem_res.get("reply_en") or "").strip()
                reply_hi = str(gem_res.get("reply_hi") or reply_en).strip()

            return AIQueryResponse(
                intent=gem_intent,
                query=raw_query,
                quantity=first_qty,
                matched_product=first_matched,
                reply=reply_hi if is_hi else reply_en,
                reply_hi=reply_hi,
                reply_en=reply_en,
                confidence=0.96,
                items=valid_items,
                action_payload={"cart_count": len(cart_snapshot)},
                follow_up_suggestions=[str(s) for s in (gem_res.get("follow_up_suggestions") or [])[:4]],
                ai_provider="gemini",
            )

    # Grounded deterministic resolver fallback
    if lat is not None and lng is not None and not candidate_store_ids:
        reply_en = "No active stores are currently delivering to your selected address. Please choose another address."
        reply_hi = "आपके चुने पते पर अभी कोई खुली दुकान डिलीवरी के लिए नहीं मिली। कृपया दूसरा पता चुनें।"
        return AIQueryResponse(
            intent="UNAVAILABLE_ITEM",
            query=raw_query,
            quantity=0,
            matched_product=None,
            reply=reply_hi if is_hi else reply_en,
            reply_hi=reply_hi,
            reply_en=reply_en,
            confidence=0.90,
            follow_up_suggestions=[],
            ai_provider="deterministic",
        )

    result = parse_ai_shopping_query(
        raw_query,
        serialized_products,
        history=data.history,
        cart_items=cart_snapshot,
    )

    if result["intent"] == "SHOW_CART":
        if cart_snapshot:
            total_qty = sum(int(it.get("quantity") or 1) for it in cart_snapshot)
            total_val = sum(float(it.get("price") or 0.0) * int(it.get("quantity") or 1) for it in cart_snapshot)
            reply_en = f"You have {total_qty} item(s) in your cart worth Rs {total_val:.2f}."
            reply_hi = f"आपके कार्ट में {total_qty} सामान हैं जिनका कुल मूल्य ₹{total_val:.2f} है।"
        else:
            reply_en = "Your shopping cart is currently empty."
            reply_hi = "आपका शॉपिंग कार्ट अभी खाली है।"
        result["reply_en"] = reply_en
        result["reply_hi"] = reply_hi

    raw_items = list(result.get("items") or [])
    final_items: List[Dict[str, Any]] = []
    unavailable_items = list(result.get("unavailable_items") or [])

    if raw_items and result["intent"] in ("ADD_TO_CART", "UPDATE_QUANTITY", "REMOVE_FROM_CART", "SEARCH", "NEEDS_CLARIFICATION"):
        for entry in raw_items:
            prod = entry.get("product") or {}
            qty = int(entry.get("quantity") or 1)
            if result["intent"] == "ADD_TO_CART":
                store_id_val = str(prod.get("store_id") or "").strip()
                max_avail = int(prod.get("stock_quantity") or 0)
                if not store_id_val or not prod.get("in_stock", True) or max_avail <= 0:
                    unavailable_items.append(str(prod.get("name_en") or "Item"))
                    continue
                if qty > max_avail:
                    qty = max_avail
            final_items.append({"product": prod, "quantity": qty})

    if result["intent"] == "ADD_TO_CART" and raw_items and not final_items:
        result["intent"] = "UNAVAILABLE_ITEM"
        result["matched_product"] = None
        result["reply_en"] = "Sorry, this product is currently unavailable."
        result["reply_hi"] = "माफ़ कीजिए, यह सामान अभी स्टॉक में नहीं है।"
        result["quantity"] = 0
    elif final_items:
        result["matched_product"] = final_items[0]["product"]
        result["quantity"] = final_items[0]["quantity"]

    matched = _to_matched_info(result["matched_product"]) if result.get("matched_product") else None
    candidates = [
        _to_matched_info(cand)
        for cand in (result.get("candidate_products") or [])
        if isinstance(cand, dict) and cand.get("id")
    ]

    reply_text = result["reply_hi"] if is_hi else result["reply_en"]
    return AIQueryResponse(
        intent=result["intent"],
        query=result["query"],
        quantity=result["quantity"],
        matched_product=matched,
        reply=reply_text,
        reply_hi=result["reply_hi"],
        reply_en=result["reply_en"],
        confidence=result["confidence"],
        items=final_items if result["intent"] in ("ADD_TO_CART", "UPDATE_QUANTITY", "REMOVE_FROM_CART") else [],
        candidate_products=candidates,
        unavailable_items=unavailable_items,
        follow_up_suggestions=[],
        ai_provider="deterministic",
    )
