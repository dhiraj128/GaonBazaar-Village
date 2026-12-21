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
                "missing_note": (
                    "Exact store operating hours, phone/WhatsApp helpline, fixed min order value, "
                    "and promo/coupon rules are not configured in the repository."
                    if any(w in raw for w in ("hour", "timing", "time", "open", "close", "phone", "whatsapp", "promo", "coupon", "min order", "minimum"))
                    else None
                ),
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
    }


def retrieve_gaonbazaar_knowledge(query: str, max_items: int = 3) -> List[Dict[str, Any]]:
    """Scores verified Apna GaonBazaar facts against an English, Hindi, or Hinglish query."""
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
