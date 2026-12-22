"""
Idempotent backfill script for single-source-of-truth pricing (store_products).

Usage:
    python scripts/backfill_category_pricing.py --dry-run   # default (read-only)
    python scripts/backfill_category_pricing.py --apply     # applies updates in DB

Never deletes products and NEVER blindly overwrites conflicting rows
(e.g., vendor_price > mrp, or mrp_mode == 'required' with missing MRP).
"""

import argparse
import asyncio
import json
import sys
from collections import defaultdict
from decimal import Decimal
from pathlib import Path
from typing import Any, Dict, List, Optional

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from sqlalchemy import select, text  # noqa: E402
from app.db.session import AsyncSessionLocal  # noqa: E402
from app.models.base import CategoryMarkupRule, StoreProduct  # noqa: E402
from app.services.pricing_service import (  # noqa: E402
    DEFAULT_CATEGORY_MARKUP_RULES,
    PricingValidationError,
    _canon_category_key,
    calculate_item_pricing,
    set_category_markup_rule,
)


async def _load_rules_into_cache(session) -> str:
    try:
        rows = (await session.execute(select(CategoryMarkupRule))).scalars().all()
    except Exception:
        # Table may not exist yet during pre-migration dry-run; fall back to seed defaults.
        for key, mdata in DEFAULT_CATEGORY_MARKUP_RULES.items():
            set_category_markup_rule(
                key,
                category_id=mdata["category_id"],
                display_name=mdata["display_name"],
                mrp_mode=mdata["mrp_mode"],
                allow_below_mrp_markup=bool(mdata["allow_below_mrp_markup"]),
                min_mrp_gap=mdata["min_mrp_gap"],
                slabs_json=mdata["slabs_json"],
                review_mode=mdata.get("review_mode", "flagged"),
                review_price_threshold=mdata.get("review_price_threshold"),
                is_active=bool(mdata["is_active"]),
            )
        return "seed_defaults (table not created yet)"

    if not rows:
        for key, mdata in DEFAULT_CATEGORY_MARKUP_RULES.items():
            set_category_markup_rule(
                key,
                category_id=mdata["category_id"],
                display_name=mdata["display_name"],
                mrp_mode=mdata["mrp_mode"],
                allow_below_mrp_markup=bool(mdata["allow_below_mrp_markup"]),
                min_mrp_gap=mdata["min_mrp_gap"],
                slabs_json=mdata["slabs_json"],
                review_mode=mdata.get("review_mode", "flagged"),
                review_price_threshold=mdata.get("review_price_threshold"),
                is_active=bool(mdata["is_active"]),
            )
        return "seed_defaults (table empty)"

    for r in rows:
        set_category_markup_rule(
            r.category_key,
            category_id=r.category_id,
            display_name=r.display_name,
            mrp_mode=r.mrp_mode,
            allow_below_mrp_markup=bool(r.allow_below_mrp_markup),
            min_mrp_gap=r.min_mrp_gap,
            slabs_json=r.slabs_json,
            review_mode=getattr(r, "review_mode", "flagged") or "flagged",
            review_price_threshold=getattr(r, "review_price_threshold", None),
            is_active=bool(r.is_active),
        )
    return f"database ({len(rows)} rules)"


def _find_rule_for_category(category: Optional[str]) -> Dict[str, Any]:
    from app.services.pricing_service import get_category_markup_rule
    return get_category_markup_rule(category)


async def run_backfill(apply_changes: bool = False) -> Dict[str, Any]:
    async with AsyncSessionLocal() as session:
        rule_source = await _load_rules_into_cache(session)
        # Use raw column select so --dry-run works even BEFORE platform_markup / display_price DDL runs
        rows = (
            await session.execute(
                text(
                    "SELECT id, custom_name_en, category, vendor_price, price, customer_price, "
                    "item_margin, mrp, variants_json FROM store_products ORDER BY category, custom_name_en"
                )
            )
        ).mappings().all()

        total = len(rows)
        changed: List[Dict[str, Any]] = []
        unchanged = 0
        conflicts: List[Dict[str, Any]] = []
        by_category_changed: Dict[str, int] = defaultdict(int)
        updates: List[Dict[str, Any]] = []

        for r in rows:
            cat = r["category"]
            rule = _find_rule_for_category(cat)
            vp_raw = r["vendor_price"] if r["vendor_price"] is not None else r["price"]
            mrp_raw = r["mrp"]
            old_disp = float(r["customer_price"] if r["customer_price"] is not None else r["price"])
            old_mk = float(r["item_margin"] or 0.0)
            name = r["custom_name_en"] or r["id"]

            # Conflict checks (never overwrite invalid rows blindly)
            try:
                new_plat_dec, new_eff_dec, new_disp_dec = calculate_item_pricing(vp_raw, mrp_raw, rule)
            except PricingValidationError as exc:
                conflicts.append({
                    "id": r["id"],
                    "name": name,
                    "category": cat,
                    "vendor_price": vp_raw,
                    "mrp": mrp_raw,
                    "old_display": old_disp,
                    "reason": str(exc),
                })
                continue

            new_plat = float(new_plat_dec)
            new_eff = float(new_eff_dec)
            new_disp = float(new_disp_dec)
            if abs(new_disp - old_disp) > 0.001 or abs(new_eff - old_mk) > 0.001:
                diff = {
                    "id": r["id"],
                    "name": name,
                    "category": cat,
                    "vendor_price": float(vp_raw),
                    "mrp": float(mrp_raw) if mrp_raw is not None else None,
                    "old_markup": old_mk,
                    "old_display": old_disp,
                    "new_markup": new_eff,
                    "new_display": new_disp,
                }
                changed.append(diff)
                by_category_changed[cat] += 1
                updates.append({
                    "id": r["id"],
                    "vendor_price": float(Decimal(str(vp_raw))),
                    "platform_markup": new_plat,
                    "effective_markup": new_eff,
                    "display_price": new_disp,
                })
            else:
                unchanged += 1

        if apply_changes and updates:
            for u in updates:
                # Preserve existing live approval_status during migration (normalize APPROVED -> approved only)
                await session.execute(
                    text(
                        "UPDATE store_products SET "
                        "vendor_price = :vp, platform_markup = :pm, effective_markup = :em, "
                        "display_price = :dp, customer_price = :dp, item_margin = :em, price = :dp, "
                        "approval_status = CASE WHEN LOWER(COALESCE(approval_status, 'approved')) = 'approved' THEN 'approved' ELSE approval_status END "
                        "WHERE id = :id"
                    ),
                    {
                        "id": u["id"],
                        "vp": u["vendor_price"],
                        "pm": u["platform_markup"],
                        "em": u["effective_markup"],
                        "dp": u["display_price"],
                    },
                )
            await session.commit()

        summary = {
            "mode": "APPLY" if apply_changes else "DRY_RUN",
            "rule_source": rule_source,
            "total_products": total,
            "changed_count": len(changed),
            "unchanged_count": unchanged,
            "conflict_count": len(conflicts),
            "changed_by_category": dict(sorted(by_category_changed.items())),
            "sample_diffs": changed[:30],
            "conflicts": conflicts,
        }
        return summary


def main() -> None:
    parser = argparse.ArgumentParser(description="Backfill store_products pricing from category_markup_rules.")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--dry-run", action="store_true", help="Preview changes without modifying database (default).")
    mode.add_argument("--apply", action="store_true", help="Persist recalculated pricing to database.")
    args = parser.parse_args()

    summary = asyncio.run(run_backfill(apply_changes=bool(args.apply)))
    print(json.dumps(summary, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
