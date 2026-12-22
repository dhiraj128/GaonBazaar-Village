"""
Audits all existing `global_catalog` rows (including the 81 blank `starter_seed` rows
and 28 relative `/product-images/...` rows) and real non-pilot `store_products` barcodes.

- Runs studio_image_utils.py locally on usable front-of-pack photos.
- Writes an offline HTML Before/After preview sheet (gitignored).
- Exports `catalog_missing_or_weak_photos.csv` (gitignored) listing every row/barcode
  still missing a clean verified studio photo.
- Default mode is STRICT `--dry-run`; explicit `--apply` uploads polished 512x512 WebP
  to Supabase Storage `global-catalog` bucket and updates `global_catalog`.

Usage:
    python backend/scripts/clean_catalog_images_batch.py --dry-run
    python backend/scripts/clean_catalog_images_batch.py --apply --limit 50
"""
from __future__ import annotations

import argparse
import asyncio
import csv
import json
import re
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Dict, List, Optional

import httpx

SCRIPT_DIR = Path(__file__).resolve().parent
BACKEND_DIR = SCRIPT_DIR.parent
REPO_ROOT = BACKEND_DIR.parent
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

from studio_image_utils import (  # noqa: E402
    DEFAULT_PREVIEW_DIR,
    get_supabase_storage_config,
    process_to_studio_webp,
    write_before_after_html,
)

CATALOG_BUCKET = "global-catalog"
DEFAULT_CSV_OUT = REPO_ROOT / "catalog_missing_or_weak_photos.csv"
USER_AGENT = "ApnaGaonBazaar-StudioBatch/1.0 (https://www.apnagaonbazaar.in)"


def _classify_image_url(url: str, verified: bool) -> str:
    u = (url or "").strip()
    if not u:
        return "missing_blank"
    if u.startswith("/product-images/"):
        return "relative_legacy_path"
    if "supabase.co/storage/v1/object/public/global-catalog/" in u and verified:
        return "verified_studio"
    if "supabase.co/storage/v1/object/public/product-images/vendor_" in u:
        return "vendor_upload_needs_studio"
    if u.startswith(("https://", "http://")):
        return "external_needs_polish" if not verified else "external_verified"
    return "weak_other"


def _find_local_asset(rel_url: str) -> Optional[Path]:
    clean = rel_url.lstrip("/")
    for base in (
        REPO_ROOT / "apps" / "admin" / "public",
        BACKEND_DIR / "static",
        REPO_ROOT / "public_web",
    ):
        cand = base / clean
        if cand.exists() and cand.is_file():
            return cand
    return None


async def _fetch_catalog_rows(supa_url: str, supa_key: str) -> tuple[List[Dict[str, Any]], List[Dict[str, Any]]]:
    if supa_url and supa_key:
        headers = {"apikey": supa_key, "Authorization": f"Bearer {supa_key}"}
        async with httpx.AsyncClient(timeout=20.0, headers=headers) as client:
            gc_r = await client.get(
                f"{supa_url}/rest/v1/global_catalog?select=id,name_en,category,brand,sku_barcode,image_url,image_verified,image_source&order=category,name_en"
            )
            sp_r = await client.get(
                f"{supa_url}/rest/v1/store_products?select=id,store_id,custom_name_en,sku_barcode,image_url,global_product_id&sku_barcode=not.is.null"
            )
            gc_rows = gc_r.json() if gc_r.status_code == 200 and isinstance(gc_r.json(), list) else []
            sp_rows = [
                r for r in (sp_r.json() if sp_r.status_code == 200 and isinstance(sp_r.json(), list) else [])
                if not str(r.get("id") or "").startswith(("PILOT_", "rev_play_"))
                and not str(r.get("store_id") or "").startswith(("PILOT_", "rev_play_"))
            ]
            return gc_rows, sp_rows

    # Offline fallback: read local AsyncSessionLocal (dev/test SQLite)
    from sqlalchemy import text
    from app.db.session import AsyncSessionLocal

    async with AsyncSessionLocal() as db:
        gc_res = await db.execute(
            text("SELECT id, name_en, category, brand, sku_barcode, image_url, image_verified, image_source FROM global_catalog ORDER BY category, name_en")
        )
        sp_res = await db.execute(
            text(
                "SELECT id, store_id, custom_name_en, sku_barcode, image_url, global_product_id "
                "FROM store_products WHERE sku_barcode IS NOT NULL "
                "AND id NOT LIKE 'PILOT_%' AND id NOT LIKE 'rev_play_%' "
                "AND store_id NOT LIKE 'PILOT_%' AND store_id NOT LIKE 'rev_play_%'"
            )
        )
        return [dict(r) for r in gc_res.mappings().all()], [dict(r) for r in sp_res.mappings().all()]


async def run_batch(
    *,
    apply_changes: bool = False,
    limit: int = 20,
    use_rembg: bool = True,
    csv_out: Path = DEFAULT_CSV_OUT,
    preview_out: Optional[Path] = None,
) -> Dict[str, Any]:
    supa_url, supa_key = get_supabase_storage_config()
    gc_rows, sp_rows = await _fetch_catalog_rows(supa_url, supa_key)

    if apply_changes and (not supa_url or not supa_key):
        raise RuntimeError("SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are required for --apply")

    status_counts: Dict[str, int] = {}
    csv_rows: List[Dict[str, Any]] = []
    preview_entries: List[Dict[str, Any]] = []
    updated = 0
    failed = 0

    async with httpx.AsyncClient(timeout=15.0, headers={"User-Agent": USER_AGENT}, follow_redirects=True) as client:
        for row in gc_rows:
            img_url = str(row.get("image_url") or "").strip()
            verified = bool(row.get("image_verified"))
            state = _classify_image_url(img_url, verified)
            status_counts[state] = status_counts.get(state, 0) + 1

            if state != "verified_studio":
                csv_rows.append({
                    "source_table": "global_catalog",
                    "id": row.get("id") or "",
                    "barcode": row.get("sku_barcode") or "",
                    "name_en": row.get("name_en") or "",
                    "category": row.get("category") or "",
                    "brand": row.get("brand") or "",
                    "status": state,
                    "current_image_url": img_url,
                })

            if state in ("missing_blank", "verified_studio") or len(preview_entries) >= limit:
                continue

            raw_bytes: Optional[bytes] = None
            if img_url.startswith("/product-images/"):
                local_f = _find_local_asset(img_url)
                if local_f:
                    raw_bytes = local_f.read_bytes()
            elif img_url.startswith(("https://", "http://")):
                try:
                    r = await client.get(img_url)
                    if r.status_code == 200 and "image/" in (r.headers.get("content-type") or "").lower():
                        raw_bytes = r.content
                except Exception:
                    raw_bytes = None
            if not raw_bytes:
                continue

            try:
                webp_bytes, meta = process_to_studio_webp(raw_bytes, use_rembg=use_rembg, size=512, padding_pct=0.10, quality=88)
            except Exception:
                failed += 1
                continue

            preview_entries.append({
                "name": str(row.get("name_en") or row.get("id")),
                "subtitle": f"{row.get('category') or ''} · {row.get('sku_barcode') or 'no barcode'} · {state}",
                "source_url": img_url,
                "before_bytes": raw_bytes,
                "after_bytes": webp_bytes,
                "meta": meta,
            })

            if apply_changes:
                safe_key = re.sub(r"[^a-zA-Z0-9_-]", "", str(row.get("sku_barcode") or row.get("id")))
                obj_name = f"{safe_key}.webp"
                up = await client.post(
                    f"{supa_url}/storage/v1/object/{CATALOG_BUCKET}/{obj_name}",
                    content=webp_bytes,
                    headers={
                        "apikey": supa_key,
                        "Authorization": f"Bearer {supa_key}",
                        "Content-Type": "image/webp",
                        "x-upsert": "true",
                    },
                )
                if up.status_code in (200, 201):
                    pub_url = f"{supa_url}/storage/v1/object/public/{CATALOG_BUCKET}/{obj_name}"
                    patch = await client.patch(
                        f"{supa_url}/rest/v1/global_catalog?id=eq.{row['id']}",
                        json={
                            "image_url": pub_url,
                            "image_verified": True,
                            "is_catalog_verified": True,
                            "image_source": "studio_batch_cleaned",
                            "image_cached_at": datetime.now(timezone.utc).isoformat(),
                        },
                        headers={
                            "apikey": supa_key,
                            "Authorization": f"Bearer {supa_key}",
                            "Content-Type": "application/json",
                        },
                    )
                    if patch.status_code in (200, 204):
                        updated += 1
                    else:
                        failed += 1
                else:
                    failed += 1

    for sp in sp_rows:
        sp_url = str(sp.get("image_url") or "").strip()
        sp_state = _classify_image_url(sp_url, False)
        if sp_state != "verified_studio":
            csv_rows.append({
                "source_table": "store_products",
                "id": sp.get("id") or "",
                "barcode": sp.get("sku_barcode") or "",
                "name_en": sp.get("custom_name_en") or "",
                "category": "",
                "brand": "",
                "status": sp_state,
                "current_image_url": sp_url,
            })

    # Export CSV checklist (gitignored)
    csv_out.parent.mkdir(parents=True, exist_ok=True)
    with csv_out.open("w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(
            f,
            fieldnames=["source_table", "id", "barcode", "name_en", "category", "brand", "status", "current_image_url"],
        )
        writer.writeheader()
        writer.writerows(csv_rows)

    out_html = preview_out or (DEFAULT_PREVIEW_DIR / "clean_catalog_preview.html")
    write_before_after_html(preview_entries, out_html, title="Existing Catalog Batch Polish — Before / After Preview")

    return {
        "mode": "APPLY" if apply_changes else "DRY_RUN",
        "global_catalog_total": len(gc_rows),
        "real_store_barcodes_total": len(sp_rows),
        "status_counts": status_counts,
        "preview_processed": len(preview_entries),
        "updated": updated,
        "failed": failed,
        "csv_checklist": str(csv_out.resolve()),
        "csv_rows": len(csv_rows),
        "preview_html": str(out_html.resolve()),
    }


def main() -> None:
    parser = argparse.ArgumentParser(description="Audit and batch-polish global_catalog images locally.")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--dry-run", action="store_true")
    mode.add_argument("--apply", action="store_true")
    parser.add_argument("--limit", type=int, default=20)
    parser.add_argument("--no-rembg", action="store_true")
    parser.add_argument("--csv", type=Path, default=DEFAULT_CSV_OUT)
    parser.add_argument("--preview", type=Path, default=None)
    args = parser.parse_args()
    res = asyncio.run(
        run_batch(
            apply_changes=bool(args.apply),
            limit=args.limit,
            use_rembg=not bool(args.no_rembg),
            csv_out=args.csv,
            preview_out=args.preview,
        )
    )
    print(json.dumps(res, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
