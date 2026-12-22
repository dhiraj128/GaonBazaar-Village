"""
Free ₹0 idempotent seeder for `global_catalog` using the Open Food Facts India open API.

Features:
- Prioritizes everyday Indian Kirana brands (Parle, Britannia, ITC, Lay's, Kurkure,
  PepsiCo, HUL, Nestle, Amul, Dabur, Tata, Colgate, Dettol, Cadbury, Haldiram's, Maggi).
- Respects rate limits with a configurable delay between brand/page requests.
- Resumable JSON checkpoint file so interrupted runs continue cleanly.
- Downloads & caches square 512x512 white-padded WebP images in Supabase Storage
  `global-catalog` bucket during `--apply`.
- Zero paid APIs. Zero marketplace scraping. Never runs automatically at startup.

Usage:
    python scripts/seed_global_catalog_off.py --dry-run --limit 25
    python scripts/seed_global_catalog_off.py --apply --limit 200 --checkpoint off_seed_state.json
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
from sqlalchemy import or_, select

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from app.db.session import AsyncSessionLocal  # noqa: E402
from app.models.base import GlobalCatalogItem  # noqa: E402
from app.services.barcode_service import (  # noqa: E402
    USER_AGENT,
    _extract_category_from_off_tags,
    clean_product_title,
    download_and_cache_catalog_image,
    format_pack_size,
    normalize_barcode,
)
from app.services.catalog_service import translate_product_name  # noqa: E402

DEFAULT_INDIAN_BRANDS = [
    "Parle",
    "Britannia",
    "Kurkure",
    "Lay's",
    "Maggi",
    "Amul",
    "Tata",
    "Dabur",
    "Colgate",
    "Dettol",
    "Cadbury",
    "Haldiram",
    "ITC",
    "Nestle",
    "PepsiCo",
    "Hindustan Unilever",
]


def _load_checkpoint(path: Optional[Path]) -> Dict[str, Any]:
    if not path or not path.exists():
        return {"seen_barcodes": [], "completed_brands": []}
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except Exception:
        return {"seen_barcodes": [], "completed_brands": []}


def _save_checkpoint(path: Optional[Path], state: Dict[str, Any]) -> None:
    if not path:
        return
    path.write_text(json.dumps(state, indent=2, ensure_ascii=False), encoding="utf-8")


async def run_seed(
    *,
    apply_changes: bool = False,
    limit: int = 50,
    brands: List[str] = DEFAULT_INDIAN_BRANDS,
    delay_sec: float = 1.0,
    checkpoint_path: Optional[Path] = None,
) -> Dict[str, Any]:
    ckpt = _load_checkpoint(checkpoint_path)
    seen = set(ckpt.get("seen_barcodes") or [])
    completed_brands = set(ckpt.get("completed_brands") or [])

    discovered: List[Dict[str, Any]] = []
    inserted = 0
    updated = 0
    skipped = 0
    cached_images = 0

    headers = {"User-Agent": USER_AGENT}
    async with httpx.AsyncClient(timeout=12.0, headers=headers) as client:
        for brand in brands:
            if len(discovered) >= limit:
                break
            if brand in completed_brands and apply_changes:
                continue
            try:
                resp = await client.get(
                    "https://in.openfoodfacts.org/cgi/search.pl",
                    params={
                        "search_simple": 1,
                        "action": "process",
                        "json": 1,
                        "page_size": 25,
                        "tagtype_0": "brands",
                        "tag_contains_0": "contains",
                        "tag_0": brand,
                        "fields": "code,product_name,product_name_en,brands,quantity,categories_tags,image_front_url,image_url",
                    },
                )
                if resp.status_code != 200:
                    await asyncio.sleep(delay_sec)
                    continue
                products = resp.json().get("products") or []
            except Exception:
                await asyncio.sleep(delay_sec)
                continue

            for prod in products:
                if len(discovered) >= limit:
                    break
                norm_bc = normalize_barcode(prod.get("code"))
                if not norm_bc or not (8 <= len(norm_bc) <= 14) or norm_bc in seen:
                    continue
                raw_name = (prod.get("product_name_en") or prod.get("product_name") or "").strip()
                if not raw_name:
                    continue
                raw_brand = (prod.get("brands") or brand).split(",")[0].strip()
                clean_b = clean_product_title(raw_brand)
                clean_n = clean_product_title(raw_name, brand=clean_b)
                pack = format_pack_size(prod.get("quantity"))
                cat = _extract_category_from_off_tags(prod.get("categories_tags"), "Grocery")
                img = (prod.get("image_front_url") or prod.get("image_url") or "").strip()
                if not img.startswith("https://"):
                    img = ""
                seen.add(norm_bc)
                discovered.append({
                    "barcode": norm_bc,
                    "name_en": clean_n,
                    "brand": clean_b,
                    "category_key": cat,
                    "pack_size": pack,
                    "source_image_url": img,
                })
            completed_brands.add(brand)
            await asyncio.sleep(delay_sec)

        if apply_changes and discovered:
            now_utc = datetime.now(timezone.utc)
            async with AsyncSessionLocal() as db:
                for item in discovered:
                    norm_bc = item["barcode"]
                    cached_url = ""
                    if item["source_image_url"]:
                        cached_url = await download_and_cache_catalog_image(
                            item["source_image_url"],
                            norm_bc,
                            http_client=client,
                            allow_in_testing=True,
                        ) or ""
                        if cached_url:
                            cached_images += 1
                    name_hi = translate_product_name(item["name_en"], source_lang="en").get("name_hi") or item["name_en"]
                    existing = (
                        await db.execute(
                            select(GlobalCatalogItem).where(
                                or_(
                                    GlobalCatalogItem.sku_barcode_normalized == norm_bc,
                                    GlobalCatalogItem.sku_barcode == norm_bc,
                                    GlobalCatalogItem.id == f"cat_bc_{norm_bc}",
                                )
                            )
                        )
                    ).scalars().first()
                    if existing is None:
                        db.add(GlobalCatalogItem(
                            id=f"cat_bc_{norm_bc}",
                            name_en=item["name_en"],
                            name_hi=name_hi,
                            category=item["category_key"],
                            brand=item["brand"],
                            variant=item["pack_size"],
                            pack_size=item["pack_size"],
                            permitted_variants=json.dumps([item["pack_size"]], ensure_ascii=False),
                            sku_barcode=norm_bc,
                            sku_barcode_normalized=norm_bc,
                            default_unit=item["pack_size"],
                            suggested_mrp=0.0,
                            image_url=cached_url,
                            tags=",".join(dict.fromkeys([item["category_key"].lower(), item["brand"].lower()]))[:200],
                            aliases=f"{item['name_en'].lower()},{name_hi},{norm_bc}",
                            image_verified=bool(cached_url),
                            is_catalog_verified=bool(cached_url),
                            image_source="global_catalog_cached" if cached_url else "openfoodfacts",
                            barcode_source="openfoodfacts_india",
                            image_cached_at=now_utc if cached_url else None,
                            is_active=True,
                        ))
                        inserted += 1
                    else:
                        if not existing.sku_barcode_normalized:
                            existing.sku_barcode_normalized = norm_bc
                        if not existing.is_catalog_verified:
                            existing.name_en = item["name_en"]
                            existing.name_hi = name_hi
                            existing.brand = item["brand"]
                            existing.pack_size = item["pack_size"]
                            existing.default_unit = item["pack_size"]
                            if cached_url:
                                existing.image_url = cached_url
                                existing.image_verified = True
                                existing.is_catalog_verified = True
                                existing.image_cached_at = now_utc
                            updated += 1
                        else:
                            skipped += 1
                await db.commit()

    if apply_changes and checkpoint_path:
        _save_checkpoint(checkpoint_path, {
            "seen_barcodes": sorted(seen),
            "completed_brands": sorted(completed_brands),
            "updated_at": datetime.now(timezone.utc).isoformat(),
        })

    return {
        "mode": "APPLY" if apply_changes else "DRY_RUN",
        "discovered_count": len(discovered),
        "inserted": inserted,
        "updated": updated,
        "skipped": skipped,
        "cached_images": cached_images,
        "samples": discovered[:15],
    }


def main() -> None:
    parser = argparse.ArgumentParser(description="Seed Indian FMCG barcodes from Open Food Facts India (Rs 0).")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--dry-run", action="store_true", help="Fetch & preview only (default).")
    mode.add_argument("--apply", action="store_true", help="Cache images & write rows into global_catalog.")
    parser.add_argument("--limit", type=int, default=40)
    parser.add_argument("--delay", type=float, default=1.0)
    parser.add_argument("--checkpoint", type=str, default="")
    args = parser.parse_args()

    ckpt_path = Path(args.checkpoint) if args.checkpoint else None
    summary = asyncio.run(
        run_seed(
            apply_changes=bool(args.apply),
            limit=max(1, args.limit),
            delay_sec=max(0.25, args.delay),
            checkpoint_path=ckpt_path,
        )
    )
    print(json.dumps(summary, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
