"""
Comprehensive DB Fake/Mock/Pilot Data Auditor & FK-Safe Cleanup Script.

SAFETY RULES:
- Default mode is STRICT READ-ONLY `--dry-run`. Never deletes unless `--apply` is explicitly passed.
- NEVER prints full Aadhaar numbers or full phone numbers (phones masked to last 4 digits only).
- NEVER marks system tables/rows for deletion:
    * Admin & hub_manager accounts (`usr_admin_01`, `usr_hub_01`, role in admin/super_admin/hub_manager)
    * `category_markup_rules`, `categories`
    * Verified real `global_catalog` barcode rows (non-fake)
    * Real verified Vendor/Runner records and their linked products/payouts/addresses
- Separately classifies Google Play Reviewer accounts/records (`rev_play_*`, `rev_ord_*`) under
  `PLAY_REVIEWER` so the operator explicitly confirms KEEP vs DELETE before any cleanup.

Usage:
    python scripts/audit_and_clean_fake_data.py --dry-run
    python scripts/audit_and_clean_fake_data.py --apply [--include-play-reviewer]
"""
from __future__ import annotations

import argparse
import asyncio
import json
import sys
from pathlib import Path
from typing import Any, Dict, List, Set

from sqlalchemy import text

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from app.db.session import AsyncSessionLocal  # noqa: E402

# Strict FK-safe deletion order (children first, parents last)
FK_SAFE_DELETE_ORDER = [
    "order_timeline",
    "order_messages",
    "order_items",
    "order_idempotency_keys",
    "refunds",
    "replacements",
    "return_requests",
    "cancellation_abuse_logs",
    "orders",
    "monthly_ration_items",
    "monthly_ration_lists",
    "ticket_messages",
    "support_tickets",
    "notifications",
    "addresses",
    "payout_accounts",
    "partner_ledger_adjustments",
    "partner_payouts",
    "cod_cash_deposits",
    "saved_card_tokens",
    "privacy_grievances",
    "ai_conversation_usages",
    "revoked_tokens",
    "otp_challenges",
    "store_products",
    "stores",
    "runners",
    "users",
    "audit_logs",
]


def _mask_phone(phone: Any) -> str:
    s = str(phone or "").strip()
    if not s:
        return ""
    return f"***{s[-4:]}" if len(s) >= 4 else "***"


def _is_pilot_or_fake_id(val: Any) -> bool:
    s = str(val or "").strip().lower()
    return any(s.startswith(p) for p in ("pilot_", "demo_", "test_", "seed_", "mock_", "fake_"))


def _is_reviewer_id(val: Any) -> bool:
    s = str(val or "").strip().lower()
    return s.startswith(("rev_play_", "rev_ord_", "play_reviewer"))


def _classify_row(val: Any, is_pilot_flag: bool = False, name: str = "", is_system: bool = False) -> str:
    if is_system:
        return "KEEP"
    low_name = (name or "").lower()
    if _is_reviewer_id(val) or "demo" in low_name and _is_reviewer_id(val):
        return "PLAY_REVIEWER"
    if is_pilot_flag or _is_pilot_or_fake_id(val) or "(pilot)" in low_name or "pilot " in low_name:
        return "DELETE"
    return "KEEP"


async def run_audit(apply_changes: bool = False, include_play_reviewer: bool = False) -> Dict[str, Any]:
    async with AsyncSessionLocal() as db:
        tables = [
            r[0]
            for r in (
                await db.execute(
                    text(
                        "SELECT table_name FROM information_schema.tables "
                        "WHERE table_schema = 'public' ORDER BY table_name"
                    )
                )
            ).all()
        ]

        users = (
            await db.execute(text("SELECT id, name, role, phone, kyc_status, is_active, created_at FROM users"))
        ).mappings().all()
        stores = (
            await db.execute(text("SELECT id, shop_name, owner_name, owner_id, village, is_approved, is_pilot, status, created_at FROM stores"))
        ).mappings().all()
        runners = (
            await db.execute(text("SELECT id, full_name, user_id, is_approved, is_pilot, status, created_at FROM runners"))
        ).mappings().all()
        orders = (
            await db.execute(text("SELECT id, store_id, customer_id, runner_id, status, total_amount, placed_at FROM orders"))
        ).mappings().all()
        sps = (
            await db.execute(text("SELECT id, store_id, custom_name_en, sku_barcode, is_pilot, approval_status FROM store_products"))
        ).mappings().all()

        delete_user_ids: Set[str] = set()
        reviewer_user_ids: Set[str] = set()
        keep_users: List[Dict[str, Any]] = []
        reviewer_users: List[Dict[str, Any]] = []
        delete_users: List[Dict[str, Any]] = []

        for u in users:
            is_sys = str(u["role"] or "").lower() in ("admin", "super_admin", "hub_manager") or u["id"] in ("usr_admin_01", "usr_hub_01")
            bucket = _classify_row(u["id"], is_pilot_flag=_is_pilot_or_fake_id(u["id"]), name=u["name"] or "", is_system=is_sys)
            info = {
                "id": u["id"],
                "name": u["name"],
                "role": u["role"],
                "phone_masked": _mask_phone(u["phone"]),
                "kyc_status": u["kyc_status"],
                "created_at": str(u["created_at"]),
            }
            if bucket == "PLAY_REVIEWER":
                reviewer_user_ids.add(u["id"])
                reviewer_users.append(info)
            elif bucket == "DELETE":
                delete_user_ids.add(u["id"])
                delete_users.append(info)
            else:
                keep_users.append(info)

        delete_store_ids: Set[str] = set()
        reviewer_store_ids: Set[str] = set()
        keep_stores: List[Dict[str, Any]] = []
        reviewer_stores: List[Dict[str, Any]] = []
        delete_stores: List[Dict[str, Any]] = []

        for s in stores:
            bucket = _classify_row(s["id"], is_pilot_flag=bool(s["is_pilot"]) or s["owner_id"] in delete_user_ids, name=s["shop_name"] or "")
            if s["owner_id"] in reviewer_user_ids:
                bucket = "PLAY_REVIEWER"
            info = {
                "id": s["id"],
                "shop_name": s["shop_name"],
                "owner_name": s["owner_name"],
                "owner_id": s["owner_id"],
                "village": s["village"],
                "is_approved": s["is_approved"],
                "status": s["status"],
                "created_at": str(s["created_at"]),
            }
            if bucket == "PLAY_REVIEWER":
                reviewer_store_ids.add(s["id"])
                reviewer_stores.append(info)
            elif bucket == "DELETE":
                delete_store_ids.add(s["id"])
                delete_stores.append(info)
            else:
                keep_stores.append(info)

        delete_runner_ids: Set[str] = set()
        reviewer_runner_ids: Set[str] = set()
        keep_runners: List[Dict[str, Any]] = []
        reviewer_runners: List[Dict[str, Any]] = []
        delete_runners: List[Dict[str, Any]] = []

        for r in runners:
            bucket = _classify_row(r["id"], is_pilot_flag=bool(r["is_pilot"]) or r["user_id"] in delete_user_ids, name=r["full_name"] or "")
            if r["user_id"] in reviewer_user_ids:
                bucket = "PLAY_REVIEWER"
            info = {
                "id": r["id"],
                "full_name": r["full_name"],
                "user_id": r["user_id"],
                "is_approved": r["is_approved"],
                "status": r["status"],
                "created_at": str(r["created_at"]),
            }
            if bucket == "PLAY_REVIEWER":
                reviewer_runner_ids.add(r["id"])
                reviewer_runners.append(info)
            elif bucket == "DELETE":
                delete_runner_ids.add(r["id"])
                delete_runners.append(info)
            else:
                keep_runners.append(info)

        delete_order_ids = {o["id"] for o in orders if o["store_id"] in delete_store_ids or o["customer_id"] in delete_user_ids or _is_pilot_or_fake_id(o["id"])}
        reviewer_order_ids = {o["id"] for o in orders if o["store_id"] in reviewer_store_ids or o["customer_id"] in reviewer_user_ids or _is_reviewer_id(o["id"])}
        delete_sp_ids = {p["id"] for p in sps if bool(p["is_pilot"]) or p["store_id"] in delete_store_ids or _is_pilot_or_fake_id(p["id"])}
        reviewer_sp_ids = {p["id"] for p in sps if p["store_id"] in reviewer_store_ids or _is_reviewer_id(p["id"])}

        table_counts: List[Dict[str, Any]] = []
        for t in tables:
            cnt = int((await db.execute(text(f'SELECT COUNT(*) FROM "{t}"'))).scalar() or 0)
            row_info: Dict[str, Any] = {"table": t, "total": cnt}
            if t == "users":
                row_info.update({"keep": len(keep_users), "play_reviewer": len(reviewer_users), "delete": len(delete_users)})
            elif t == "stores":
                row_info.update({"keep": len(keep_stores), "play_reviewer": len(reviewer_stores), "delete": len(delete_stores)})
            elif t == "runners":
                row_info.update({"keep": len(keep_runners), "play_reviewer": len(reviewer_runners), "delete": len(delete_runners)})
            elif t == "orders":
                row_info.update({"keep": cnt - len(delete_order_ids) - len(reviewer_order_ids), "play_reviewer": len(reviewer_order_ids), "delete": len(delete_order_ids)})
            elif t == "store_products":
                row_info.update({"keep": cnt - len(delete_sp_ids) - len(reviewer_sp_ids), "play_reviewer": len(reviewer_sp_ids), "delete": len(delete_sp_ids)})
            elif t in ("categories", "category_markup_rules", "global_catalog"):
                row_info.update({"keep": cnt, "play_reviewer": 0, "delete": 0, "note": "system/catalog preserved"})
            table_counts.append(row_info)

        deleted_summary: Dict[str, int] = {}
        if apply_changes:
            target_users = delete_user_ids | (reviewer_user_ids if include_play_reviewer else set())
            target_stores = delete_store_ids | (reviewer_store_ids if include_play_reviewer else set())
            target_runners = delete_runner_ids | (reviewer_runner_ids if include_play_reviewer else set())
            target_orders = delete_order_ids | (reviewer_order_ids if include_play_reviewer else set())
            target_sps = delete_sp_ids | (reviewer_sp_ids if include_play_reviewer else set())

            async def _del(tbl: str, clause: str, params: Dict[str, Any]) -> None:
                if tbl not in tables:
                    return
                res = await db.execute(text(f'DELETE FROM "{tbl}" WHERE {clause}'), params)
                deleted_summary[tbl] = deleted_summary.get(tbl, 0) + int(res.rowcount or 0)

            if target_orders:
                ol = list(target_orders)
                for child in (
                    "order_timeline",
                    "order_messages",
                    "order_items",
                    "order_idempotency_keys",
                    "refunds",
                    "replacements",
                    "return_requests",
                    "cancellation_abuse_logs",
                ):
                    await _del(child, "order_id = ANY(:ids)", {"ids": ol})
                if "support_tickets" in tables:
                    if "ticket_messages" in tables:
                        await _del(
                            "ticket_messages",
                            "ticket_id IN (SELECT id FROM support_tickets WHERE order_id = ANY(:ids))",
                            {"ids": ol},
                        )
                    await _del("support_tickets", "order_id = ANY(:ids)", {"ids": ol})
                await _del("orders", "id = ANY(:ids)", {"ids": ol})
            if target_sps:
                await _del("store_products", "id = ANY(:ids)", {"ids": list(target_sps)})
            if target_users:
                ul = list(target_users)
                if "monthly_ration_lists" in tables:
                    if "monthly_ration_items" in tables:
                        await _del(
                            "monthly_ration_items",
                            "list_id IN (SELECT id FROM monthly_ration_lists WHERE user_id = ANY(:ids))",
                            {"ids": ul},
                        )
                    await _del("monthly_ration_lists", "user_id = ANY(:ids)", {"ids": ul})
                if "support_tickets" in tables:
                    if "ticket_messages" in tables:
                        await _del(
                            "ticket_messages",
                            "sender_id = ANY(:ids) OR ticket_id IN (SELECT id FROM support_tickets WHERE user_id = ANY(:ids))",
                            {"ids": ul},
                        )
                    await _del("support_tickets", "user_id = ANY(:ids)", {"ids": ul})
                for child in (
                    "notifications",
                    "addresses",
                    "payout_accounts",
                    "partner_ledger_adjustments",
                    "partner_payouts",
                    "cod_cash_deposits",
                    "saved_card_tokens",
                    "privacy_grievances",
                    "ai_conversation_usages",
                    "cancellation_abuse_logs",
                    "revoked_tokens",
                ):
                    await _del(child, "user_id = ANY(:ids)", {"ids": ul})
            if target_stores:
                await _del("stores", "id = ANY(:ids)", {"ids": list(target_stores)})
            if target_runners:
                await _del("runners", "id = ANY(:ids)", {"ids": list(target_runners)})
            if target_users:
                await _del("users", "id = ANY(:ids)", {"ids": list(target_users)})
            await db.commit()

        return {
            "mode": "APPLY" if apply_changes else "DRY_RUN",
            "include_play_reviewer": include_play_reviewer,
            "fk_safe_delete_order": FK_SAFE_DELETE_ORDER,
            "table_summary": table_counts,
            "keep": {"users": keep_users, "stores": keep_stores, "runners": keep_runners},
            "play_reviewer": {"users": reviewer_users, "stores": reviewer_stores, "runners": reviewer_runners, "orders_count": len(reviewer_order_ids), "store_products_count": len(reviewer_sp_ids)},
            "delete": {"users": delete_users, "stores": delete_stores, "runners": delete_runners, "orders_count": len(delete_order_ids), "store_products_count": len(delete_sp_ids)},
            "deleted_summary": deleted_summary,
        }


def main() -> None:
    parser = argparse.ArgumentParser(description="Audit & safely clean fake/pilot data (default --dry-run).")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--dry-run", action="store_true")
    mode.add_argument("--apply", action="store_true")
    parser.add_argument("--include-play-reviewer", action="store_true")
    args = parser.parse_args()
    print(json.dumps(asyncio.run(run_audit(apply_changes=bool(args.apply), include_play_reviewer=bool(args.include_play_reviewer))), indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
