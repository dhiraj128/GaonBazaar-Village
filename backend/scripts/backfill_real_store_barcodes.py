"""
Backfills REAL `store_products` rows carrying barcodes (skipping PILOT_* and rev_play_* rows)
by resolving canonical name, pack size, and cached 512x512 white WebP image via the Rs 0
3-tier barcode service.

Usage:
    python scripts/backfill_real_store_barcodes.py --dry-run   # default (read-only preview)
    python scripts/backfill_real_store_barcodes.py --apply     # writes global_catalog & Storage
"""
from __future__ import annotations

import argparse
import asyncio
import json
import sys
from pathlib import Path
from typing import Any, Dict, List

from sqlalchemy import text

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from app.db.session import AsyncSessionLocal  # noqa: E402
from app.services.barcode_service import (  # noqa: E402
    lookup_open_barcode_databases,
    normalize_barcode,
    resolve_barcode_3tier,
)


async def run_backfill(apply_changes: bool = False) -> Dict[str, Any]:
    results: List[Dict[str, Any]] = []
    async with AsyncSessionLocal() as db:
        rows = (
            await db.execute(
                text(
                    "SELECT id, sku_barcode, custom_name_en, category, store_id, global_product_id, image_url "
                    "FROM store_products "
                    "WHERE sku_barcode IS NOT NULL "
                    "AND id NOT LIKE 'PILOT_%' AND id NOT LIKE 'rev_play_%' "
                    "AND store_id NOT LIKE 'PILOT_%' AND store_id NOT LIKE 'rev_play_%' "
                    "ORDER BY sku_barcode"
                )
            )
        ).mappings().all()

        for r in rows:
            norm_bc = normalize_barcode(r["sku_barcode"])
            if not norm_bc or not (8 <= len(norm_bc) <= 14):
                continue
            if apply_changes:
                match, tier_hit = await resolve_barcode_3tier(
                    db, norm_bc, allow_external_in_testing=True
                )
                results.append({
                    "store_product_id": r["id"],
                    "barcode": norm_bc,
                    "old_name": r["custom_name_en"],
                    "old_image": r["image_url"],
                    "tier_hit": tier_hit,
                    "new_name": match.get("name_en") if match else None,
                    "new_pack_size": match.get("pack_size") if match else None,
                    "new_image": match.get("image_url") if match else None,
                })
            else:
                ext = await lookup_open_barcode_databases(norm_bc, allow_in_testing=True)
                results.append({
                    "store_product_id": r["id"],
                    "barcode": norm_bc,
                    "old_name": r["custom_name_en"],
                    "old_image": r["image_url"],
                    "open_db_match": ext,
                })
    return {
        "mode": "APPLY" if apply_changes else "DRY_RUN",
        "real_barcode_rows": len(results),
        "results": results,
    }


def main() -> None:
    parser = argparse.ArgumentParser(description="Backfill real store_products barcode rows into global_catalog.")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--dry-run", action="store_true")
    mode.add_argument("--apply", action="store_true")
    args = parser.parse_args()
    print(json.dumps(asyncio.run(run_backfill(apply_changes=bool(args.apply))), indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
