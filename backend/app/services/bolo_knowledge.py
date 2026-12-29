"""Grounded JSON knowledge base loader and lookup for Apna GaonBazaar."""
from functools import lru_cache
import json
from pathlib import Path
import re
from typing import Any, Dict, List, Optional

_KB_PATH = Path(__file__).resolve().parent.parent / "data" / "apna_gaonbazaar_kb.json"


@lru_cache(maxsize=1)
def load_apna_gaonbazaar_kb() -> Dict[str, Any]:
    with _KB_PATH.open("r", encoding="utf-8") as fh:
        return json.load(fh)


def get_platform_categories() -> List[Dict[str, str]]:
    kb = load_apna_gaonbazaar_kb()
    return list(kb.get("live_supabase_categories") or [])


def get_missing_policy_notes() -> List[str]:
    kb = load_apna_gaonbazaar_kb()
    return list(kb.get("missing_policies_not_in_repo") or [])


def _pick_lang_bucket(bucket: Dict[str, Any], lang: str) -> Any:
    key = (lang or "en").strip().lower()
    if key in bucket:
        return bucket[key]
    if key == "bhojpuri":
        return bucket.get("bhojpuri") or bucket.get("hi") or bucket.get("en")
    if key == "hinglish":
        return bucket.get("hinglish") or bucket.get("hi") or bucket.get("en")
    if key.startswith("hi"):
        return bucket.get("hi") or bucket.get("en")
    return bucket.get("en") or bucket.get("hi")


def get_unclear_recovery_message(lang: str = "en", *, attempt: int = 1) -> str:
    """Polite unclear-query recovery prompt; escalates to Support Chat on attempt >= 2."""
    patterns = (load_apna_gaonbazaar_kb().get("support_patterns") or {}).get("unclear_recovery") or {}
    bucket = patterns.get("attempt_2_escalate" if attempt >= 2 else "attempt_1") or {}
    text = _pick_lang_bucket(bucket, lang)
    if isinstance(text, str) and text.strip():
        return text.strip()
    if attempt >= 2:
        return "Please open Account -> Help & Support -> Support Chat or email contact@apnagaonbazaar.in for direct help."
    return "Sorry, I didn't catch that clearly. Are you asking about an order, delivery charges, or looking for a product?"


def get_conversational_buffer(lang: str = "en", *, index: int = 0) -> str:
    """Short natural conversational buffer line while looking up details."""
    buffers = (load_apna_gaonbazaar_kb().get("support_patterns") or {}).get("conversational_buffers") or {}
    choices = _pick_lang_bucket(buffers, lang)
    if isinstance(choices, list) and choices:
        return str(choices[index % len(choices)])
    return "One moment, let me check that for you."


def get_missing_detail_fallback(lang: str = "en") -> str:
    bucket = (load_apna_gaonbazaar_kb().get("support_patterns") or {}).get("missing_detail_fallback") or {}
    text = _pick_lang_bucket(bucket, lang)
    if isinstance(text, str) and text.strip():
        return text.strip()
    return "I don't have the exact detail on this right now, let me connect you with our support team via Support Chat."


def get_platform_info(topic: str, *, max_items: int = 3) -> Dict[str, Any]:
    """Fast local exact-topic or keyword lookup from `apna_gaonbazaar_kb.json`."""
    raw = (topic or "").strip().lower()
    kb = load_apna_gaonbazaar_kb()
    topics = kb.get("topics") or []
    brand = kb.get("brand") or {}
    if not raw:
        return {
            "found": True,
            "topic": "overview",
            "brand": brand,
            "facts": [
                {
                    "id": topics[0]["id"],
                    "title": topics[0]["title"],
                    "en": topics[0]["fact_en"],
                    "hi": topics[0]["fact_hi"],
                }
            ] if topics else [],
        }

    missing_triggers = (
        "hour", "timing", "time", "open", "close", "phone", "whatsapp", "helpline",
        "promo", "coupon", "gift card", "loyalty", "international", "referral", "price match",
        "subscription", "wholesale", "paypal", "afterpay", "klarna", "min order", "minimum",
    )
    missing_note = (
        "Exact store operating hours, phone/WhatsApp helpline, gift cards, promo/coupon codes, "
        "loyalty points, price matching, international shipping, and a fixed Launch Offer end date "
        "are not configured in Apna GaonBazaar."
        if any(w in raw for w in missing_triggers)
        else None
    )

    norm_key = re.sub(r"[^a-z0-9_]+", "_", raw).strip("_")
    for entry in topics:
        aliases = {str(a).lower() for a in (entry.get("aliases") or [])}
        if raw == entry["id"] or norm_key == entry["id"] or raw in aliases or norm_key in aliases:
            return {
                "found": True,
                "topic": entry["id"],
                "brand": brand,
                "facts": [
                    {
                        "id": entry["id"],
                        "title": entry["title"],
                        "en": entry["fact_en"],
                        "hi": entry["fact_hi"],
                    }
                ],
                "missing_note": missing_note,
            }

    matches = retrieve_gaonbazaar_knowledge(raw, max_items=max_items)
    return {
        "found": bool(matches),
        "topic": matches[0]["id"] if matches else raw,
        "brand": brand,
        "facts": [
            {
                "id": m["id"],
                "title": m["title"],
                "en": m["fact_en"],
                "hi": m["fact_hi"],
            }
            for m in matches
        ],
        "missing_note": missing_note,
    }


def retrieve_gaonbazaar_knowledge(query: str, max_items: int = 3) -> List[Dict[str, Any]]:
    """Scores verified Apna GaonBazaar facts against an English, Hindi, Hinglish, or Bhojpuri query."""
    kb = load_apna_gaonbazaar_kb()
    entries = kb.get("topics") or []
    raw = (query or "").strip().lower()
    if not raw or not entries:
        return entries[:1]

    tokens = set(re.findall(r"[a-z0-9\u0900-\u097f]+", raw))
    scored: List[tuple[int, Dict[str, Any]]] = []
    for entry in entries:
        score = 0
        kws = [str(k).lower() for k in (entry.get("keywords") or [])]
        if raw == entry["id"] or raw in (entry.get("aliases") or []):
            score += 10
        for kw in kws:
            if " " in kw and kw in raw:
                score += 5
        kw_set = set(kws)
        for tok in tokens:
            if tok in kw_set:
                score += 3
            elif len(tok) >= 3 and any(tok in kw or kw in tok for kw in kw_set if len(kw) >= 3):
                score += 1
        title_low = str(entry.get("title") or "").lower()
        if any(len(tok) >= 3 and tok in title_low for tok in tokens):
            score += 2
        if score > 0:
            scored.append((score, entry))

    scored.sort(key=lambda pair: pair[0], reverse=True)
    if not scored:
        return [entries[0]]
    return [pair[1] for pair in scored[:max_items]]
