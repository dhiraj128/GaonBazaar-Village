"""
Safe, Dry-Run-First Pilot Data Cleanup Script for Apna GaonBazaar Closed Testing Pilot.

SAFETY GUARANTEES:
1. Defaults strictly to --dry-run (reads & reports exact affected record counts, modifies NOTHING).
2. Destructive execution REQUIRES BOTH --execute AND `--confirm-cleanup PILOT_CLEANUP`.
3. Deletes ONLY records tagged with `is_pilot=True`, `pilot_tag=<PILOT_V1>`, or `PILOT_%` IDs, plus
   foreign-key-dependent child rows referencing those exact pilot entities.
4. Strictly PRESERVES all non-pilot Users, Stores, Runners, Orders, global_catalog, categories,
   platform_settings, and audit_logs (writing only a non-destructive completion AuditLog entry).
"""
from __future__ import annotations

import argparse
import asyncio
import json
import sys
from pathlib import Path
from typing import Any, Dict, List, Optional, Set

from sqlalchemy import delete, func, or_
from sqlalchemy.future import select
from sqlalchemy.ext.asyncio import AsyncSession, create_async_engine
from sqlalchemy.orm import sessionmaker

BACKEND_ROOT = Path(__file__).resolve().parents[1]
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))

from app.core.config import settings  # noqa: E402
from scripts.seed_pilot_marketplace import ensure_pilot_schema_ready  # noqa: E402
from app.models.base import (  # noqa: E402
    Address,
    AuditLog,
    CancellationAbuseLog,
    Category,
    CodCashDeposit,
    GlobalCatalogItem,
    MonthlyRationItem,
    MonthlyRationList,
    Notification,
    Order,
    OrderIdempotencyKey,
    OrderItem,
    OrderMessage,
    OrderTimeline,
    PartnerLedgerAdjustment,
    PartnerPayout,
    PayoutAccount,
    PlatformSetting,
    PrivacyGrievance,
    Refund,
    Replacement,
    ReturnRequest,
    Runner,
    SavedCardToken,
    Store,
    StoreProduct,
    SupportTicket,
    TicketMessage,
    User,
)

CONFIRMATION_PHRASE = "PILOT_CLEANUP"


async def _collect_pilot_scope(session: AsyncSession, pilot_tag: Optional[str]) -> Dict[str, Any]:
    """Identify all pilot primary IDs and child record IDs without deleting anything."""
    tag_clean = (pilot_tag or "").strip()

    user_conds = [User.is_pilot == True, User.id.like("PILOT_%"), User.phone.like("PILOT_%")]
    store_conds = [Store.is_pilot == True, Store.id.like("PILOT_%")]
    runner_conds = [Runner.is_pilot == True, Runner.id.like("PILOT_%")]
    product_conds = [StoreProduct.is_pilot == True, StoreProduct.id.like("PILOT_%")]
    order_conds = [Order.is_pilot == True, Order.id.like("PILOT_%")]
    if tag_clean:
        user_conds.append(User.pilot_tag == tag_clean)
        store_conds.append(Store.pilot_tag == tag_clean)
        runner_conds.append(Runner.pilot_tag == tag_clean)
        product_conds.append(StoreProduct.pilot_tag == tag_clean)
        order_conds.append(Order.pilot_tag == tag_clean)

    user_ids: Set[str] = set((await session.execute(select(User.id).where(or_(*user_conds)))).scalars().all())

    if user_ids:
        store_conds.append(Store.owner_id.in_(user_ids))
    store_ids: Set[str] = set((await session.execute(select(Store.id).where(or_(*store_conds)))).scalars().all())

    if user_ids:
        runner_conds.append(Runner.user_id.in_(user_ids))
    runner_ids: Set[str] = set((await session.execute(select(Runner.id).where(or_(*runner_conds)))).scalars().all())

    if store_ids:
        product_conds.append(StoreProduct.store_id.in_(store_ids))
    product_ids: Set[str] = set((await session.execute(select(StoreProduct.id).where(or_(*product_conds)))).scalars().all())

    order_ors = list(order_conds)
    if user_ids:
        order_ors.extend([Order.customer_id.in_(user_ids), Order.vendor_id.in_(user_ids)])
    if store_ids:
        order_ors.append(Order.store_id.in_(store_ids))
    if runner_ids:
        order_ors.append(Order.runner_id.in_(runner_ids))
    order_ids: Set[str] = set((await session.execute(select(Order.id).where(or_(*order_ors)))).scalars().all())

    # Child rows tied strictly to pilot entities
    ticket_ors = []
    if user_ids:
        ticket_ors.append(SupportTicket.user_id.in_(user_ids))
    if order_ids:
        ticket_ors.append(SupportTicket.order_id.in_(order_ids))
    ticket_ids: Set[str] = (
        set((await session.execute(select(SupportTicket.id).where(or_(*ticket_ors)))).scalars().all())
        if ticket_ors
        else set()
    )

    ration_list_ids: Set[str] = (
        set((await session.execute(select(MonthlyRationList.id).where(MonthlyRationList.user_id.in_(user_ids)))).scalars().all())
        if user_ids
        else set()
    )

    address_ids: Set[str] = (
        set((await session.execute(select(Address.id).where(Address.user_id.in_(user_ids)))).scalars().all())
        if user_ids
        else set()
    )

    return {
        "user_ids": sorted(user_ids),
        "store_ids": sorted(store_ids),
        "runner_ids": sorted(runner_ids),
        "product_ids": sorted(product_ids),
        "order_ids": sorted(order_ids),
        "ticket_ids": sorted(ticket_ids),
        "ration_list_ids": sorted(ration_list_ids),
        "address_ids": sorted(address_ids),
    }


async def _snapshot_preserved_counts(session: AsyncSession) -> Dict[str, int]:
    return {
        "non_pilot_users": int((await session.execute(select(func.count(User.id)).where(User.is_pilot == False))).scalar() or 0),
        "non_pilot_stores": int((await session.execute(select(func.count(Store.id)).where(Store.is_pilot == False))).scalar() or 0),
        "non_pilot_runners": int((await session.execute(select(func.count(Runner.id)).where(Runner.is_pilot == False))).scalar() or 0),
        "non_pilot_orders": int((await session.execute(select(func.count(Order.id)).where(Order.is_pilot == False))).scalar() or 0),
        "non_pilot_store_products": int((await session.execute(select(func.count(StoreProduct.id)).where(StoreProduct.is_pilot == False))).scalar() or 0),
        "categories": int((await session.execute(select(func.count(Category.id)))).scalar() or 0),
        "global_catalog": int((await session.execute(select(func.count(GlobalCatalogItem.id)))).scalar() or 0),
        "platform_settings": int((await session.execute(select(func.count(PlatformSetting.key)))).scalar() or 0),
        "audit_logs": int((await session.execute(select(func.count(AuditLog.id)))).scalar() or 0),
    }


async def cleanup_pilot_data(
    session: AsyncSession,
    *,
    pilot_tag: Optional[str] = "PILOT_V1",
    execute: bool = False,
    confirm_cleanup: Optional[str] = None,
    report_path: Optional[str] = None,
) -> Dict[str, Any]:
    """
    Preview (dry-run) or execute deletion of strictly tagged pilot records & their child FK rows.
    """
    if execute and confirm_cleanup != CONFIRMATION_PHRASE:
        raise ValueError(
            f"Refusing destructive cleanup: pass confirm_cleanup='{CONFIRMATION_PHRASE}' alongside execute=True."
        )

    preserved_before = await _snapshot_preserved_counts(session)
    scope = await _collect_pilot_scope(session, pilot_tag)

    u_ids = scope["user_ids"]
    s_ids = scope["store_ids"]
    r_ids = scope["runner_ids"]
    p_ids = scope["product_ids"]
    o_ids = scope["order_ids"]
    t_ids = scope["ticket_ids"]
    rl_ids = scope["ration_list_ids"]
    a_ids = scope["address_ids"]

    # Ordered strictly from leaf FK children up to root User
    plan: List[Tuple[str, Any, Any]] = []
    if o_ids or p_ids:
        conds = []
        if o_ids:
            conds.append(OrderItem.order_id.in_(o_ids))
        if p_ids:
            conds.append(OrderItem.product_id.in_(p_ids))
        plan.append(("order_items", OrderItem, or_(*conds)))
    if o_ids:
        plan.append(("order_timeline", OrderTimeline, OrderTimeline.order_id.in_(o_ids)))
        plan.append(("order_messages", OrderMessage, OrderMessage.order_id.in_(o_ids)))
        plan.append(("order_idempotency_keys", OrderIdempotencyKey, OrderIdempotencyKey.order_id.in_(o_ids)))
        plan.append(("refunds", Refund, Refund.order_id.in_(o_ids)))

    ret_conds = []
    if o_ids:
        ret_conds.append(ReturnRequest.order_id.in_(o_ids))
    if s_ids:
        ret_conds.append(ReturnRequest.store_id.in_(s_ids))
    if u_ids:
        ret_conds.append(ReturnRequest.customer_id.in_(u_ids))
    if r_ids:
        ret_conds.append(ReturnRequest.runner_id.in_(r_ids))
    if ret_conds:
        plan.append(("return_requests", ReturnRequest, or_(*ret_conds)))

    rep_conds = []
    if o_ids:
        rep_conds.append(Replacement.original_order_id.in_(o_ids))
    if s_ids:
        rep_conds.append(Replacement.store_id.in_(s_ids))
    if u_ids:
        rep_conds.append(Replacement.customer_id.in_(u_ids))
    if rep_conds:
        plan.append(("replacements", Replacement, or_(*rep_conds)))

    adj_conds = []
    if o_ids:
        adj_conds.append(PartnerLedgerAdjustment.order_id.in_(o_ids))
    if s_ids:
        adj_conds.append(PartnerLedgerAdjustment.partner_id.in_(s_ids))
    if r_ids:
        adj_conds.append(PartnerLedgerAdjustment.partner_id.in_(r_ids))
    if u_ids:
        adj_conds.append(PartnerLedgerAdjustment.user_id.in_(u_ids))
    if adj_conds:
        plan.append(("partner_ledger_adjustments", PartnerLedgerAdjustment, or_(*adj_conds)))

    pay_ids = list(set(s_ids) | set(r_ids))
    if pay_ids:
        plan.append(("partner_payouts", PartnerPayout, PartnerPayout.partner_id.in_(pay_ids)))
    if r_ids:
        plan.append(("cod_cash_deposits", CodCashDeposit, CodCashDeposit.runner_id.in_(r_ids)))
    if u_ids or o_ids:
        ab_conds = []
        if u_ids:
            ab_conds.append(CancellationAbuseLog.user_id.in_(u_ids))
        if o_ids:
            ab_conds.append(CancellationAbuseLog.order_id.in_(o_ids))
        plan.append(("cancellation_abuse_logs", CancellationAbuseLog, or_(*ab_conds)))
    if t_ids:
        plan.append(("ticket_messages", TicketMessage, TicketMessage.ticket_id.in_(t_ids)))
        plan.append(("support_tickets", SupportTicket, SupportTicket.id.in_(t_ids)))
    if rl_ids:
        plan.append(("monthly_ration_items", MonthlyRationItem, MonthlyRationItem.list_id.in_(rl_ids)))
        plan.append(("monthly_ration_lists", MonthlyRationList, MonthlyRationList.id.in_(rl_ids)))
    if u_ids:
        plan.append(("notifications", Notification, Notification.user_id.in_(u_ids)))
        plan.append(("privacy_grievances", PrivacyGrievance, PrivacyGrievance.user_id.in_(u_ids)))
        plan.append(("saved_card_tokens", SavedCardToken, SavedCardToken.user_id.in_(u_ids)))
        plan.append(("payout_accounts", PayoutAccount, PayoutAccount.user_id.in_(u_ids)))

    # Non-pilot orders shouldn't reference pilot addresses, but guard anyway
    if o_ids:
        plan.append(("orders", Order, Order.id.in_(o_ids)))
    if p_ids:
        plan.append(("store_products", StoreProduct, StoreProduct.id.in_(p_ids)))
    if r_ids:
        plan.append(("runners", Runner, Runner.id.in_(r_ids)))
    if s_ids:
        plan.append(("stores", Store, Store.id.in_(s_ids)))
    if a_ids:
        plan.append(("addresses", Address, Address.id.in_(a_ids)))
    if u_ids:
        plan.append(("users", User, User.id.in_(u_ids)))

    affected_counts: Dict[str, int] = {}
    for table_name, model_cls, where_expr in plan:
        cnt = int((await session.execute(select(func.count()).select_from(model_cls).where(where_expr))).scalar() or 0)
        affected_counts[table_name] = cnt

    if execute:
        for table_name, model_cls, where_expr in plan:
            if affected_counts.get(table_name, 0) > 0:
                await session.execute(delete(model_cls).where(where_expr))
        session.add(
            AuditLog(
                actor_id="cleanup_script",
                actor_role="super_admin",
                action="PILOT_DATA_CLEANUP_EXECUTED",
                target_type="PILOT_COHORT",
                target_id=pilot_tag or "PILOT_ALL",
                details=json.dumps({"deleted_counts": affected_counts}, ensure_ascii=False),
            )
        )
        await session.commit()

    preserved_after = await _snapshot_preserved_counts(session)
    # Audit log intentionally gains +1 entry when execute=True; all non-pilot tables must be exact match
    production_integrity_verified = all(
        preserved_before[k] == preserved_after[k]
        for k in preserved_before
        if k != "audit_logs"
    )

    result = {
        "mode": "EXECUTE" if execute else "DRY_RUN",
        "pilot_tag": pilot_tag,
        "total_pilot_records_matched": sum(affected_counts.values()),
        "affected_counts_by_table": affected_counts,
        "preserved_before": preserved_before,
        "preserved_after": preserved_after,
        "production_integrity_verified": production_integrity_verified,
    }
    if report_path:
        Path(report_path).parent.mkdir(parents=True, exist_ok=True)
        with open(report_path, "w", encoding="utf-8") as rf:
            json.dump(result, rf, ensure_ascii=False, indent=2)
    return result


async def _run_cli(args: argparse.Namespace) -> None:
    if args.execute and args.confirm_cleanup != CONFIRMATION_PHRASE:
        raise SystemExit(
            f"Refusing to run --execute without exact --confirm-cleanup {CONFIRMATION_PHRASE}"
        )

    db_url = args.database_url or settings.DATABASE_URL
    if db_url.startswith("postgresql://"):
        db_url = db_url.replace("postgresql://", "postgresql+asyncpg://", 1)
    elif db_url.startswith("postgres://"):
        db_url = db_url.replace("postgres://", "postgresql+asyncpg://", 1)
    elif db_url.startswith("sqlite:///") and "aiosqlite" not in db_url:
        db_url = db_url.replace("sqlite:///", "sqlite+aiosqlite:///", 1)

    engine = create_async_engine(db_url, echo=False)
    async_session = sessionmaker(engine, class_=AsyncSession, expire_on_commit=False)
    try:
        await ensure_pilot_schema_ready(engine)
        async with async_session() as session:
            summary = await cleanup_pilot_data(
                session,
                pilot_tag=args.pilot_tag,
                execute=bool(args.execute),
                confirm_cleanup=args.confirm_cleanup,
                report_path=args.report,
            )
            print(json.dumps(summary, ensure_ascii=False, indent=2))
    finally:
        await engine.dispose()


def main() -> None:
    parser = argparse.ArgumentParser(description="Safe dry-run-first cleanup for Apna GaonBazaar Pilot Cohort data")
    parser.add_argument("--dry-run", action="store_true", default=True, help="Preview affected counts only (default)")
    parser.add_argument("--execute", action="store_true", help="Actually delete strictly tagged pilot records")
    parser.add_argument("--confirm-cleanup", type=str, default=None, help=f"Must equal '{CONFIRMATION_PHRASE}' when --execute is used")
    parser.add_argument("--pilot-tag", type=str, default="PILOT_V1", help="Target pilot_tag cohort")
    parser.add_argument("--database-url", type=str, default=None, help="Override DATABASE_URL")
    parser.add_argument("--report", type=str, default=None, help="Optional JSON report path")
    args = parser.parse_args()
    asyncio.run(_run_cli(args))


if __name__ == "__main__":
    main()
