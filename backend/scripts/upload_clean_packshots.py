"""
Bulk-uploads clean local packshots named by barcode (e.g., `8901491367219.jpg`, `.png`, `.webp`).

- Runs every image through studio_image_utils.py (`--no-rembg` optional if already on white).
- Default mode is STRICT `--dry-run` (generates offline Before/After HTML preview sheet).
- Explicit `--apply` uploads to Supabase Storage `global-catalog` bucket, sets
  `image_verified = true` and `is_catalog_verified = true` on matching `global_catalog` rows,
  and reports matched vs unmatched barcodes cleanly.

Usage:
    python backend/scripts/upload_clean_packshots.py --folder C:\\path\\to\\packshots --dry-run
    python backend/scripts/upload_clean_packshots.py --folder C:\\path\\to\\packshots --apply --no-rembg
"""
from __future__ import annotations

import argparse
import asyncio
import json
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Dict, List, Optional

import httpx

SCRIPT_DIR = Path(__file__).resolve().parent
BACKEND_DIR = SCRIPT_DIR.parent
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

from app.services.barcode_service import normalize_barcode  # noqa: E402
from studio_image_utils import (  # noqa: E402
    DEFAULT_PREVIEW_DIR,
    get_supabase_storage_config,
    process_to_studio_webp,
    write_before_after_html,
)

CATALOG_BUCKET = "global-catalog"
SUPPORTED_EXTS = {".jpg", ".jpeg", ".png", ".webp"}


def match_packshot_files_to_barcodes(folder: Path, known_barcodes: Optional[set[str]] = None) -> Dict[str, Any]:
    """
    Scans `folder` for image files named by barcode (e.g., `8901491367219.jpg`, `890-1491-367219.png`).
    Returns matched, unmatched, and skipped lists.
    """
    if not folder.exists() or not folder.is_dir():
        raise FileNotFoundError(f"Packshot folder not found: {folder}")
    matched: List[Dict[str, str]] = []
    unmatched: List[Dict[str, str]] = []
    skipped: List[Dict[str, str]] = []

    for f in sorted(folder.iterdir()):
        if not f.is_file():
            continue
        if f.suffix.lower() not in SUPPORTED_EXTS:
            skipped.append({"file": f.name, "reason": f"unsupported_ext_{f.suffix}"})
            continue
        norm_bc = normalize_barcode(f.stem)
        if not norm_bc or not (8 <= len(norm_bc) <= 14):
            skipped.append({"file": f.name, "reason": "filename_not_valid_barcode"})
            continue
        rec = {"file": f.name, "path": str(f.resolve()), "barcode": norm_bc}
        if known_barcodes is None or norm_bc in known_barcodes:
            matched.append(rec)
        else:
            unmatched.append(rec)

    return {"matched": matched, "unmatched": unmatched, "skipped": skipped}


async def run_upload(
    folder: Path,
    *,
    apply_changes: bool = False,
    use_rembg: bool = True,
    preview_out: Optional[Path] = None,
) -> Dict[str, Any]:
    supa_url, supa_key = get_supabase_storage_config()
    if apply_changes and (not supa_url or not supa_key):
        raise RuntimeError("SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are required for --apply")

    known_map: Dict[str, Dict[str, Any]] = {}
    if supa_url and supa_key:
        async with httpx.AsyncClient(timeout=15.0, headers={"apikey": supa_key, "Authorization": f"Bearer {supa_key}"}) as c:
            r = await c.get(f"{supa_url}/rest/v1/global_catalog?select=id,name_en,sku_barcode,sku_barcode_normalized")
            if r.status_code == 200 and isinstance(r.json(), list):
                for row in r.json():
                    bc = normalize_barcode(row.get("sku_barcode_normalized") or row.get("sku_barcode") or "")
                    if bc:
                        known_map[bc] = row

    scan = match_packshot_files_to_barcodes(folder, known_barcodes=set(known_map.keys()) if known_map else None)
    preview_entries: List[Dict[str, Any]] = []
    uploaded: List[Dict[str, str]] = []
    errors: List[Dict[str, str]] = []

    async with httpx.AsyncClient(timeout=15.0) as client:
        for rec in scan["matched"]:
            fpath = Path(rec["path"])
            norm_bc = rec["barcode"]
            raw = fpath.read_bytes()
            try:
                webp_bytes, meta = process_to_studio_webp(raw, use_rembg=use_rembg, size=512, padding_pct=0.10, quality=88)
            except Exception as exc:
                errors.append({"file": rec["file"], "barcode": norm_bc, "reason": str(exc)})
                continue

            row = known_map.get(norm_bc) or {}
            preview_entries.append({
                "name": row.get("name_en") or norm_bc,
                "subtitle": f"Barcode {norm_bc} · {rec['file']}",
                "source_url": rec["file"],
                "before_bytes": raw,
                "after_bytes": webp_bytes,
                "meta": meta,
            })

            if apply_changes:
                obj_name = f"{norm_bc}.webp"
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
                if up.status_code not in (200, 201):
                    errors.append({"file": rec["file"], "barcode": norm_bc, "reason": f"storage_{up.status_code}"})
                    continue
                pub_url = f"{supa_url}/storage/v1/object/public/{CATALOG_BUCKET}/{obj_name}"
                patch = await client.patch(
                    f"{supa_url}/rest/v1/global_catalog?id=eq.{row['id']}",
                    json={
                        "image_url": pub_url,
                        "image_verified": True,
                        "is_catalog_verified": True,
                        "image_source": "studio_packshot",
                        "image_cached_at": datetime.now(timezone.utc).isoformat(),
                    },
                    headers={
                        "apikey": supa_key,
                        "Authorization": f"Bearer {supa_key}",
                        "Content-Type": "application/json",
                    },
                )
                if patch.status_code in (200, 204):
                    uploaded.append({"barcode": norm_bc, "catalog_id": row["id"], "image_url": pub_url})
                else:
                    errors.append({"file": rec["file"], "barcode": norm_bc, "reason": f"db_{patch.status_code}"})

    out_html = preview_out or (DEFAULT_PREVIEW_DIR / "packshots_preview.html")
    write_before_after_html(preview_entries, out_html, title="Clean Packshots Upload — Before / After Preview")

    return {
        "mode": "APPLY" if apply_changes else "DRY_RUN",
        "matched_count": len(scan["matched"]),
        "unmatched": scan["unmatched"],
        "skipped": scan["skipped"],
        "uploaded": uploaded,
        "errors": errors,
        "preview_html": str(out_html.resolve()),
    }


def main() -> None:
    parser = argparse.ArgumentParser(description="Upload barcode-named clean packshots as 512x512 #FFFFFF WebP.")
    parser.add_argument("--folder", type=Path, required=True)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--dry-run", action="store_true")
    mode.add_argument("--apply", action="store_true")
    parser.add_argument("--no-rembg", action="store_true")
    parser.add_argument("--preview", type=Path, default=None)
    args = parser.parse_args()
    res = asyncio.run(
        run_upload(
            args.folder,
            apply_changes=bool(args.apply),
            use_rembg=not bool(args.no_rembg),
            preview_out=args.preview,
        )
    )
    print(json.dumps(res, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
