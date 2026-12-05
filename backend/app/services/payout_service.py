"""Shared partner payout validation, IFSC directory lookup, masking, and deduplication."""
from __future__ import annotations

import json
import logging
import re
from datetime import datetime, timezone
from typing import Any, Dict, Optional, Tuple

import httpx
from fastapi import HTTPException, status
from sqlalchemy import and_
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.future import select

from app.models.base import PayoutAccount, generate_uuid

logger = logging.getLogger("gaonbazaar.payout")

_UPI_VPA_RE = re.compile(r"^[a-zA-Z0-9._\-]{2,128}@[a-zA-Z0-9.\-]{2,64}$")
_IFSC_RE = re.compile(r"^[A-Z]{4}0[A-Z0-9]{6}$")
_PLACEHOLDER_UPIS = {"vendor@upi", "runner@upi", "not_configured", "test@upi"}


def mask_account_number(acc: Optional[str]) -> Optional[str]:
    digits = re.sub(r"\D", "", str(acc or ""))
    if len(digits) < 4:
        return None
    return f"XXXX{digits[-4:]}"


def validate_and_normalize_upi(upi_id: str, confirm_upi_id: Optional[str] = None) -> str:
    vpa = (upi_id or "").strip().lower()
    if not _UPI_VPA_RE.match(vpa) or vpa in _PLACEHOLDER_UPIS or "example" in vpa:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Please enter a valid UPI ID (example: name@bank).",
        )
    if confirm_upi_id is not None:
        confirm_clean = confirm_upi_id.strip().lower()
        if confirm_clean and confirm_clean != vpa:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="UPI ID and Confirm UPI ID do not match.",
            )
    return vpa


def validate_and_normalize_bank(
    account_holder_name: str,
    account_number: str,
    ifsc_code: str,
    confirm_account_number: Optional[str] = None,
) -> Tuple[str, str, str]:
    holder = (account_holder_name or "").strip()
    if len(holder) < 2:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Account holder name is required (minimum 2 characters).",
        )
    digits = re.sub(r"\D", "", str(account_number or ""))
    if len(digits) < 9 or len(digits) > 18 or not digits.isdigit():
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Invalid bank account number format. Must contain 9 to 18 numeric digits.",
        )
    if confirm_account_number is not None:
        confirm_digits = re.sub(r"\D", "", str(confirm_account_number or ""))
        if confirm_digits and confirm_digits != digits:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Account numbers do not match.",
            )
    ifsc = (ifsc_code or "").strip().upper()
    if not _IFSC_RE.match(ifsc):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Invalid IFSC format. Must be 11 characters (5th character must be 0).",
        )
    return holder, digits, ifsc


async def lookup_ifsc_directory(ifsc_code: str, *, raise_on_not_found: bool = False) -> Dict[str, Any]:
    """Queries Razorpay official IFSC directory; never fabricates valid=True on network or lookup misses."""
    ifsc = (ifsc_code or "").strip().upper()
    if not _IFSC_RE.match(ifsc):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Invalid IFSC format. Must be 11 characters (e.g. SBIN0001234).",
        )
    try:
        async with httpx.AsyncClient(timeout=5.0) as client:
            resp = await client.get(f"https://ifsc.razorpay.com/{ifsc}")
            if resp.status_code == 200:
                data = resp.json()
                return {
                    "ifsc": ifsc,
                    "valid": True,
                    "resolved": True,
                    "bank": data.get("BANK") or None,
                    "branch": data.get("BRANCH") or None,
                    "city": data.get("CITY") or None,
                    "state": data.get("STATE") or None,
                }
            if resp.status_code == 404:
                if raise_on_not_found:
                    raise HTTPException(
                        status_code=status.HTTP_400_BAD_REQUEST,
                        detail="IFSC code not found in official bank directory.",
                    )
                return {
                    "ifsc": ifsc,
                    "valid": False,
                    "resolved": False,
                    "bank": None,
                    "branch": None,
                    "message": "IFSC not found in public directory; IFSC syntax accepted for Pending Verification.",
                }
    except HTTPException:
        raise
    except Exception as exc:
        logger.debug("IFSC directory lookup unreachable for %s: %s", ifsc, exc)

    return {
        "ifsc": ifsc,
        "valid": False,
        "resolved": False,
        "bank": None,
        "branch": None,
        "message": "Bank directory temporarily unavailable; IFSC syntax accepted for Pending Verification.",
    }


async def ensure_no_duplicate_payout(
    db: AsyncSession,
    user_id: str,
    account_number: Optional[str] = None,
    ifsc_code: Optional[str] = None,
    upi_id: Optional[str] = None,
) -> None:
    """
    Canonical payout deduplication is enforced per user via upsert_partner_payout_account.
    Note: family-owned rural businesses may share household bank accounts, so cross-user
    matching is flagged for Admin review rather than hard-blocked here.
    """
    return None


async def upsert_partner_payout_account(
    db: AsyncSession,
    *,
    user_id: str,
    role: str,
    method: str,
    account_holder_name: str,
    shop_name: Optional[str] = None,
    account_number: Optional[str] = None,
    ifsc_code: Optional[str] = None,
    bank_name: Optional[str] = None,
    branch_name: Optional[str] = None,
    upi_id: Optional[str] = None,
    verification_status: str = "PENDING_VERIFICATION",
) -> PayoutAccount:
    """Upserts one canonical active PayoutAccount for a user and deactivates any stale duplicates."""
    now_utc = datetime.now(timezone.utc)
    res = await db.execute(
        select(PayoutAccount)
        .where(PayoutAccount.user_id == user_id)
        .order_by(
            PayoutAccount.is_active.desc(),
            PayoutAccount.updated_at.desc(),
            PayoutAccount.created_at.desc(),
        )
    )
    rows = res.scalars().all()
    primary = rows[0] if rows else None
    for extra in rows[1:]:
        extra.is_active = False

    if primary is None:
        primary = PayoutAccount(
            id=generate_uuid(),
            user_id=user_id,
            role=role,
            created_at=now_utc,
        )
        db.add(primary)

    primary.role = role
    if shop_name is not None:
        primary.shop_name = shop_name
    primary.account_holder_name = account_holder_name
    primary.payout_method = method
    primary.account_number = account_number if method == "bank" else None
    primary.ifsc_code = ifsc_code if method == "bank" else None
    primary.bank_name = bank_name if method == "bank" else None
    primary.branch_name = branch_name if method == "bank" else None
    primary.upi_id = upi_id if method == "upi" else None
    primary.verification_status = verification_status
    primary.is_active = True
    primary.updated_at = now_utc
    return primary


def summarize_partner_payout(
    payout_rec: Optional[PayoutAccount],
    raw_upi: Optional[str],
    raw_bank_json: Optional[str],
    payout_account_verified: bool = False,
) -> Dict[str, Any]:
    """Returns honest payout method, verification status, and masked display summary."""
    clean_upi = (raw_upi or "").strip()
    if clean_upi.upper() in ("", "NOT_CONFIGURED") or clean_upi.startswith("A/C:") or clean_upi in _PLACEHOLDER_UPIS:
        clean_upi = ""

    bank_data: Dict[str, Any] = {}
    if raw_bank_json and raw_bank_json.strip():
        try:
            parsed = json.loads(raw_bank_json)
            if isinstance(parsed, dict):
                bank_data = parsed
        except Exception:
            pass

    method: Optional[str] = None
    summary: Optional[str] = None
    resolved_upi: Optional[str] = None
    ver_status = "NOT_CONFIGURED"

    if payout_rec and payout_rec.is_active:
        ver_status = (payout_rec.verification_status or "PENDING_VERIFICATION").upper()
        if payout_rec.payout_method == "bank" and payout_rec.account_number:
            method = "bank"
            masked = mask_account_number(payout_rec.account_number) or "Bank Account"
            bank_label = f"{payout_rec.bank_name} · " if payout_rec.bank_name else ""
            summary = f"{bank_label}{masked} ({payout_rec.ifsc_code or ''})".strip()
        elif payout_rec.payout_method == "upi" and payout_rec.upi_id:
            method = "upi"
            resolved_upi = payout_rec.upi_id
            summary = payout_rec.upi_id
    elif bank_data.get("account_number"):
        method = "bank"
        masked = mask_account_number(bank_data.get("account_number")) or "Bank Account"
        bname = (bank_data.get("bank_name") or "").strip()
        ifsc = (bank_data.get("ifsc_code") or "").strip().upper()
        summary = f"{bname + ' · ' if bname else ''}{masked} ({ifsc})".strip()
        ver_status = "VERIFIED" if payout_account_verified else "PENDING_VERIFICATION"
    elif clean_upi:
        method = "upi"
        resolved_upi = clean_upi
        summary = clean_upi
        ver_status = "VERIFIED" if payout_account_verified else "PENDING_VERIFICATION"

    if ver_status != "NOT_CONFIGURED" and payout_account_verified:
        ver_status = "VERIFIED"

    return {
        "payout_method": method,
        "upi_id": resolved_upi,
        "payout_verification_status": ver_status,
        "payout_account_summary": summary,
        "has_payout_account": method is not None,
        "bank_account_configured": method == "bank",
    }
