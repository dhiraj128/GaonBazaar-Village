"""Strict pilot cohort isolation helpers so pilot stores/products/orders never leak to public users or contaminate live accounting."""
from __future__ import annotations

import os
import re
from typing import Any, Dict, Optional, Set

from app.core.config import settings

PILOT_ID_PREFIX = "PILOT_"
_TEN_DIGIT_RE = re.compile(r"([6-9]\d{9})$")


def _normalize_phone_digits(raw: Optional[str]) -> Optional[str]:
    digits = "".join(ch for ch in str(raw or "") if ch.isdigit())
    m = _TEN_DIGIT_RE.search(digits)
    return m.group(1) if m else None


def _parse_phone_csv(raw: Optional[str]) -> Set[str]:
    out: Set[str] = set()
    for token in str(raw or "").replace(";", ",").split(","):
        norm = _normalize_phone_digits(token.strip())
        if norm:
            out.add(norm)
    return out


def get_pilot_allowlist_phones(role: Optional[str] = None) -> Set[str]:
    """Return configured 10-digit pilot participant phone numbers across env and settings."""
    combined = set()
    combined |= _parse_phone_csv(os.getenv("PILOT_ALLOWLIST_PHONES") or getattr(settings, "PILOT_ALLOWLIST_PHONES", ""))
    role_key = (role or "").strip().lower()
    if role_key in ("", "customer"):
        combined |= _parse_phone_csv(os.getenv("PILOT_CUSTOMER_PHONES") or getattr(settings, "PILOT_CUSTOMER_PHONES", ""))
    if role_key in ("", "vendor"):
        combined |= _parse_phone_csv(os.getenv("PILOT_VENDOR_PHONES") or getattr(settings, "PILOT_VENDOR_PHONES", ""))
    if role_key in ("", "runner"):
        combined |= _parse_phone_csv(os.getenv("PILOT_RUNNER_PHONES") or getattr(settings, "PILOT_RUNNER_PHONES", ""))
    return combined


def is_pilot_phone(phone: Optional[str], role: Optional[str] = None) -> bool:
    """True when phone is an allowlisted pilot participant (or synthetic PILOT_ storage phone)."""
    raw = str(phone or "").strip()
    if raw.upper().startswith(PILOT_ID_PREFIX):
        return True
    norm = _normalize_phone_digits(raw)
    if not norm:
        return False
    return norm in get_pilot_allowlist_phones(role=role)


def is_pilot_id(record_id: Optional[str]) -> bool:
    return str(record_id or "").strip().upper().startswith(PILOT_ID_PREFIX)


def is_pilot_record(obj: Any) -> bool:
    if obj is None:
        return False
    if bool(getattr(obj, "is_pilot", False)):
        return True
    return is_pilot_id(getattr(obj, "id", None))


def is_pilot_payload(payload: Optional[Dict[str, Any]]) -> bool:
    if not payload or not isinstance(payload, dict):
        return False
    return bool(payload.get("is_pilot"))


def can_viewer_access_cohort(
    *,
    viewer_is_rev: bool,
    viewer_is_pilot: bool,
    target_is_rev: bool,
    target_is_pilot: bool,
) -> bool:
    """Enforce mutually isolated cohorts across public production, Play Reviewer sandbox, and Pilot testers."""
    return bool(viewer_is_rev) == bool(target_is_rev) and bool(viewer_is_pilot) == bool(target_is_pilot)


def is_admin_scope_match(
    scope: Optional[str],
    *,
    target_is_rev: bool,
    target_is_pilot: bool,
) -> bool:
    """Filter records for Super Admin views: production (default), pilot, sandbox, or all."""
    mode = (scope or "production").strip().lower()
    if mode in ("all", "everything"):
        return True
    if mode in ("pilot", "pilot_only"):
        return bool(target_is_pilot) and not bool(target_is_rev)
    if mode in ("sandbox", "reviewer"):
        return bool(target_is_rev)
    # Default 'production' excludes both reviewer sandbox and temporary pilot data
    return (not bool(target_is_rev)) and (not bool(target_is_pilot))
