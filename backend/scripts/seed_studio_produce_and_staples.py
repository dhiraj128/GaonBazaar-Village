"""
Curated Rs 0 Auto-Studio seeder for ~65 everyday Indian village essentials
(Vegetables, Fruits, Loose Kirana & Dairy staples).

Sources (ZERO paid APIs, ZERO marketplace scraping):
- Primary: Wikimedia Commons API (open-license high-res photos)
- Fallback: Openverse API (CC-licensed studio/clean photos)
- Optional future hooks if env vars are supplied by user: PIXABAY_API_KEY / PEXELS_API_KEY

Default mode is STRICT `--dry-run`: downloads locally, runs studio_image_utils.py,
and writes an offline Before/After HTML preview sheet (`studio_preview/produce_and_staples_preview.html`).
Explicit `--apply` uploads 512x512 #FFFFFF WebP images to Supabase Storage `global-catalog`
and upserts/locks them in `global_catalog` (`image_verified = true`).

Usage:
    python backend/scripts/seed_studio_produce_and_staples.py --dry-run --limit 10
    python backend/scripts/seed_studio_produce_and_staples.py --apply --checkpoint produce_studio_state.json
"""
from __future__ import annotations

import argparse
import asyncio
import json
import os
import re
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

from studio_image_utils import (  # noqa: E402
    DEFAULT_PREVIEW_DIR,
    get_supabase_storage_config,
    process_to_studio_webp,
    write_before_after_html,
)

USER_AGENT = "ApnaGaonBazaar-StudioSeeder/1.0 (https://www.apnagaonbazaar.in)"
CATALOG_BUCKET = "global-catalog"

# 64 everyday Indian village essentials (short rural-friendly English names + Hindi)
CURATED_ESSENTIALS: List[Dict[str, str]] = [
    # Vegetables (22)
    {"id": "cat_potato", "name_en": "Potato", "name_hi": "आलू", "category": "Vegetables", "unit": "1 kg", "query": "potato white background isolated"},
    {"id": "cat_onion", "name_en": "Onion", "name_hi": "प्याज़", "category": "Vegetables", "unit": "1 kg", "query": "red onion white background"},
    {"id": "cat_tomato", "name_en": "Tomato", "name_hi": "टमाटर", "category": "Vegetables", "unit": "1 kg", "query": "fresh red tomato white background"},
    {"id": "cat_brinjal", "name_en": "Baingan", "name_hi": "बैंगन", "category": "Vegetables", "unit": "500 g", "query": "eggplant aubergine white background"},
    {"id": "cat_cauliflower", "name_en": "Phool Gobhi", "name_hi": "फूल गोभी", "category": "Vegetables", "unit": "1 pc", "query": "cauliflower vegetable"},
    {"id": "cat_cabbage", "name_en": "Patta Gobhi", "name_hi": "पत्ता गोभी", "category": "Vegetables", "unit": "1 pc", "query": "green cabbage vegetable"},
    {"id": "cat_bhindi", "name_en": "Bhindi", "name_hi": "भिंडी", "category": "Vegetables", "unit": "500 g", "query": "okra ladyfinger vegetable"},
    {"id": "cat_green_chilli", "name_en": "Green Chilli", "name_hi": "हरी मिर्च", "category": "Vegetables", "unit": "250 g", "query": "green chili peppers"},
    {"id": "cat_ginger", "name_en": "Ginger", "name_hi": "अदरक", "category": "Vegetables", "unit": "250 g", "query": "fresh ginger root white background"},
    {"id": "cat_garlic", "name_en": "Garlic", "name_hi": "लहसुन", "category": "Vegetables", "unit": "250 g", "query": "garlic bulb white background"},
    {"id": "cat_dhania", "name_en": "Dhania", "name_hi": "हरा धनिया", "category": "Vegetables", "unit": "1 bunch", "query": "fresh coriander cilantro bunch"},
    {"id": "cat_lemon", "name_en": "Lemon", "name_hi": "नींबू", "category": "Vegetables", "unit": "4 pcs", "query": "yellow lemon white background"},
    {"id": "cat_carrot", "name_en": "Carrot", "name_hi": "गाजर", "category": "Vegetables", "unit": "500 g", "query": "fresh carrot white background"},
    {"id": "cat_peas", "name_en": "Green Peas", "name_hi": "हरी मटर", "category": "Vegetables", "unit": "500 g", "query": "green peas pods"},
    {"id": "cat_bottle_gourd", "name_en": "Lauki", "name_hi": "लौकी", "category": "Vegetables", "unit": "1 pc", "query": "bottle gourd calabash vegetable"},
    {"id": "cat_bitter_gourd", "name_en": "Karela", "name_hi": "करेला", "category": "Vegetables", "unit": "500 g", "query": "bitter melon gourd momordica"},
    {"id": "cat_spinach", "name_en": "Palak", "name_hi": "पालक", "category": "Vegetables", "unit": "1 bunch", "query": "fresh spinach leaves bunch"},
    {"id": "cat_cucumber", "name_en": "Cucumber", "name_hi": "खीरा", "category": "Vegetables", "unit": "500 g", "query": "green cucumber vegetable"},
    {"id": "cat_radish", "name_en": "Radish", "name_hi": "मूली", "category": "Vegetables", "unit": "500 g", "query": "white radish daikon"},
    {"id": "cat_capsicum", "name_en": "Capsicum", "name_hi": "शिमला मिर्च", "category": "Vegetables", "unit": "500 g", "query": "green bell pepper white background"},
    {"id": "cat_beetroot", "name_en": "Beetroot", "name_hi": "चुकंदर", "category": "Vegetables", "unit": "500 g", "query": "beetroot vegetable"},
    {"id": "cat_pumpkin", "name_en": "Pumpkin", "name_hi": "कद्दू", "category": "Vegetables", "unit": "1 kg", "query": "pumpkin vegetable"},
    # Fruits (14)
    {"id": "cat_banana", "name_en": "Banana", "name_hi": "केला", "category": "Fruits", "unit": "6 pcs", "query": "yellow bananas bunch white background"},
    {"id": "cat_apple", "name_en": "Apple", "name_hi": "सेब", "category": "Fruits", "unit": "1 kg", "query": "red apple fruit white background"},
    {"id": "cat_mango", "name_en": "Mango", "name_hi": "आम", "category": "Fruits", "unit": "1 kg", "query": "ripe mango fruit"},
    {"id": "cat_pomegranate", "name_en": "Pomegranate", "name_hi": "अनार", "category": "Fruits", "unit": "500 g", "query": "pomegranate fruit"},
    {"id": "cat_orange", "name_en": "Orange", "name_hi": "संतरा", "category": "Fruits", "unit": "1 kg", "query": "orange citrus fruit"},
    {"id": "cat_papaya", "name_en": "Papaya", "name_hi": "पपीता", "category": "Fruits", "unit": "1 pc", "query": "papaya fruit"},
    {"id": "cat_grapes", "name_en": "Grapes", "name_hi": "अंगूर", "category": "Fruits", "unit": "500 g", "query": "green grapes bunch"},
    {"id": "cat_guava", "name_en": "Guava", "name_hi": "अमरूद", "category": "Fruits", "unit": "500 g", "query": "guava fruit"},
    {"id": "cat_watermelon", "name_en": "Watermelon", "name_hi": "तरबूज़", "category": "Fruits", "unit": "1 pc", "query": "watermelon fruit"},
    {"id": "cat_sweet_lime", "name_en": "Mosambi", "name_hi": "मौसंबी", "category": "Fruits", "unit": "1 kg", "query": "sweet lime citrus limetta"},
    {"id": "cat_pineapple", "name_en": "Pineapple", "name_hi": "अनानास", "category": "Fruits", "unit": "1 pc", "query": "pineapple fruit"},
    {"id": "cat_coconut", "name_en": "Coconut", "name_hi": "नारियल", "category": "Fruits", "unit": "1 pc", "query": "coconut fruit"},
    {"id": "cat_pear", "name_en": "Pear", "name_hi": "नाशपाती", "category": "Fruits", "unit": "500 g", "query": "green pear fruit"},
    {"id": "cat_sapota", "name_en": "Chikoo", "name_hi": "चीकू", "category": "Fruits", "unit": "500 g", "query": "sapodilla chikoo fruit"},
    # Loose Kirana & Staples (19)
    {"id": "cat_toor_dal", "name_en": "Toor Dal", "name_hi": "अरहर दाल", "category": "Grocery", "unit": "1 kg", "query": "toor dal pigeon pea lentils"},
    {"id": "cat_moong_dal", "name_en": "Moong Dal", "name_hi": "मूंग दाल", "category": "Grocery", "unit": "1 kg", "query": "yellow moong dal split"},
    {"id": "cat_chana_dal", "name_en": "Chana Dal", "name_hi": "चना दाल", "category": "Grocery", "unit": "1 kg", "query": "chana dal split chickpea"},
    {"id": "cat_masoor_dal", "name_en": "Masoor Dal", "name_hi": "मसूर दाल", "category": "Grocery", "unit": "1 kg", "query": "red lentils masoor dal"},
    {"id": "cat_urad_dal", "name_en": "Urad Dal", "name_hi": "उड़द दाल", "category": "Grocery", "unit": "1 kg", "query": "black gram urad dal"},
    {"id": "cat_kabuli_chana", "name_en": "Kabuli Chana", "name_hi": "काबुली चना", "category": "Grocery", "unit": "500 g", "query": "chickpeas bowl"},
    {"id": "cat_rajma", "name_en": "Rajma", "name_hi": "राजमा", "category": "Grocery", "unit": "500 g", "query": "red kidney beans rajma"},
    {"id": "cat_basmati_rice", "name_en": "Basmati Rice", "name_hi": "बासमती चावल", "category": "Grocery", "unit": "1 kg", "query": "basmati rice grains bowl"},
    {"id": "cat_sona_rice", "name_en": "Sona Masoori Rice", "name_hi": "सोना मसूरी चावल", "category": "Grocery", "unit": "1 kg", "query": "white rice grains bowl"},
    {"id": "cat_atta", "name_en": "Chakki Atta", "name_hi": "चक्की आटा", "category": "Grocery", "unit": "5 kg", "query": "whole wheat flour bowl"},
    {"id": "cat_besan", "name_en": "Besan", "name_hi": "बेसन", "category": "Grocery", "unit": "500 g", "query": "chickpea flour besan bowl"},
    {"id": "cat_sooji", "name_en": "Suji", "name_hi": "सूजी", "category": "Grocery", "unit": "500 g", "query": "semolina flour bowl"},
    {"id": "cat_poha", "name_en": "Poha", "name_hi": "पोहा", "category": "Grocery", "unit": "500 g", "query": "flattened rice poha"},
    {"id": "cat_sugar", "name_en": "Sugar", "name_hi": "चीनी", "category": "Grocery", "unit": "1 kg", "query": "white sugar crystals bowl"},
    {"id": "cat_jaggery", "name_en": "Jaggery", "name_hi": "गुड़", "category": "Grocery", "unit": "500 g", "query": "jaggery gur blocks"},
    {"id": "cat_salt", "name_en": "Salt", "name_hi": "नमक", "category": "Grocery", "unit": "1 kg", "query": "table salt bowl"},
    {"id": "cat_mustard_oil", "name_en": "Mustard Oil", "name_hi": "सरसों तेल", "category": "Grocery", "unit": "1 L", "query": "mustard oil bottle"},
    {"id": "cat_haldi_powder", "name_en": "Haldi Powder", "name_hi": "हल्दी पाउडर", "category": "Grocery", "unit": "200 g", "query": "turmeric powder bowl"},
    {"id": "cat_jeera", "name_en": "Jeera", "name_hi": "जीरा", "category": "Grocery", "unit": "100 g", "query": "cumin seeds bowl"},
    # Dairy & Daily Basics (9)
    {"id": "cat_milk", "name_en": "Milk", "name_hi": "दूध", "category": "Dairy", "unit": "1 L", "query": "glass of milk white"},
    {"id": "cat_cow_milk", "name_en": "Cow Milk", "name_hi": "गाय का दूध", "category": "Dairy", "unit": "1 L", "query": "fresh milk bottle glass"},
    {"id": "cat_curd", "name_en": "Curd", "name_hi": "दही", "category": "Dairy", "unit": "400 g", "query": "plain yogurt curd bowl"},
    {"id": "cat_paneer", "name_en": "Paneer", "name_hi": "पनीर", "category": "Dairy", "unit": "200 g", "query": "paneer cottage cheese cubes"},
    {"id": "cat_ghee", "name_en": "Desi Ghee", "name_hi": "देसी घी", "category": "Dairy", "unit": "500 ml", "query": "ghee clarified butter jar"},
    {"id": "cat_butter", "name_en": "Butter", "name_hi": "मक्खन", "category": "Dairy", "unit": "100 g", "query": "butter block dish"},
    {"id": "cat_eggs", "name_en": "Eggs", "name_hi": "अंडे", "category": "Food", "unit": "6 pcs", "query": "brown chicken eggs"},
    {"id": "cat_bread", "name_en": "Bread", "name_hi": "ब्रेड", "category": "Food", "unit": "1 pack", "query": "sliced white bread loaf"},
    {"id": "cat_tea_leaves", "name_en": "Tea Powder", "name_hi": "चाय पत्ती", "category": "Grocery", "unit": "250 g", "query": "black tea leaves bowl"},
]


async def _search_wikimedia_commons(client: httpx.AsyncClient, query: str) -> Optional[str]:
    try:
        resp = await client.get(
            "https://commons.wikimedia.org/w/api.php",
            params={
                "action": "query",
                "format": "json",
                "generator": "search",
                "gsrnamespace": 6,
                "gsrlimit": 6,
                "gsrsearch": f"{query} filetype:bitmap",
                "prop": "imageinfo",
                "iiprop": "url|size|mime",
                "iiurlwidth": 800,
            },
        )
        if resp.status_code != 200:
            return None
        pages = (resp.json().get("query") or {}).get("pages") or {}
        candidates = []
        for pg in pages.values():
            infos = pg.get("imageinfo") or []
            if not infos:
                continue
            ii = infos[0]
            mime = str(ii.get("mime") or "").lower()
            if mime not in ("image/jpeg", "image/png", "image/webp"):
                continue
            w = int(ii.get("width") or 0)
            h = int(ii.get("height") or 0)
            if w < 400 or h < 400:
                continue
            ratio = w / h if h else 99.0
            if ratio > 2.5 or ratio < 0.4:
                continue
            title = str(pg.get("title") or "").lower()
            if any(bad in title for bad in ("chart", "diagram", "map", "logo", "icon", "poster", "stamp", "coin")):
                continue
            url = str(ii.get("thumburl") or ii.get("url") or "").strip()
            if url.startswith("https://"):
                score = (2 if "white" in title or "isolated" in title or mime == "image/png" else 0) + (1 if 0.7 <= ratio <= 1.4 else 0)
                candidates.append((score, url))
        if not candidates:
            return None
        candidates.sort(key=lambda x: x[0], reverse=True)
        return candidates[0][1]
    except Exception:
        return None


async def _search_openverse(client: httpx.AsyncClient, query: str) -> Optional[str]:
    try:
        resp = await client.get(
            "https://api.openverse.org/v1/images/",
            params={"q": query, "page_size": 5, "license_type": "commercial"},
        )
        if resp.status_code != 200:
            return None
        for r in resp.json().get("results") or []:
            u = str(r.get("url") or "").strip()
            w = int(r.get("width") or 0)
            h = int(r.get("height") or 0)
            if u.startswith("https://") and w >= 400 and h >= 400:
                ratio = w / h if h else 99.0
                if 0.4 <= ratio <= 2.5:
                    return u
        return None
    except Exception:
        return None


async def _search_optional_pixabay(client: httpx.AsyncClient, query: str) -> Optional[str]:
    key = (os.getenv("PIXABAY_API_KEY") or "").strip()
    if not key:
        return None
    try:
        resp = await client.get(
            "https://pixabay.com/api/",
            params={"key": key, "q": query, "image_type": "photo", "safesearch": "true", "per_page": 5},
        )
        if resp.status_code != 200:
            return None
        for hit in resp.json().get("hits") or []:
            u = str(hit.get("largeImageURL") or hit.get("webformatURL") or "").strip()
            if u.startswith("https://"):
                return u
    except Exception:
        pass
    return None


async def _search_optional_pexels(client: httpx.AsyncClient, query: str) -> Optional[str]:
    key = (os.getenv("PEXELS_API_KEY") or "").strip()
    if not key:
        return None
    try:
        resp = await client.get(
            "https://api.pexels.com/v1/search",
            params={"query": query, "per_page": 5},
            headers={"Authorization": key},
        )
        if resp.status_code != 200:
            return None
        for ph in resp.json().get("photos") or []:
            src = ph.get("src") or {}
            u = str(src.get("large") or src.get("medium") or "").strip()
            if u.startswith("https://"):
                return u
    except Exception:
        pass
    return None


async def _find_open_photo_url(client: httpx.AsyncClient, query: str, fallback_query: str = "") -> Optional[tuple[str, str]]:
    queries = [query]
    simplified = re.sub(r"\b(white|background|isolated)\b", "", query, flags=re.I)
    simplified = re.sub(r"\s+", " ", simplified).strip()
    if simplified and simplified.lower() != query.lower():
        queries.append(simplified)
    if fallback_query and fallback_query.lower() not in {q.lower() for q in queries}:
        queries.append(fallback_query)
    for q in queries:
        for source_name, fn in (
            ("pixabay", _search_optional_pixabay),
            ("pexels", _search_optional_pexels),
            ("wikimedia_commons", _search_wikimedia_commons),
            ("openverse", _search_openverse),
        ):
            u = await fn(client, q)
            if u:
                return u, source_name
    return None


def _load_checkpoint(path: Optional[Path]) -> set[str]:
    if not path or not path.exists():
        return set()
    try:
        return set(json.loads(path.read_text(encoding="utf-8")).get("completed_ids") or [])
    except Exception:
        return set()


def _save_checkpoint(path: Optional[Path], done_ids: set[str]) -> None:
    if path:
        path.write_text(json.dumps({"completed_ids": sorted(done_ids)}, indent=2), encoding="utf-8")


async def run_seeder(
    *,
    apply_changes: bool = False,
    limit: int = 15,
    use_rembg: bool = True,
    delay_sec: float = 0.6,
    checkpoint_path: Optional[Path] = None,
    preview_path: Optional[Path] = None,
) -> Dict[str, Any]:
    done_ids = _load_checkpoint(checkpoint_path) if apply_changes else set()
    targets = [it for it in CURATED_ESSENTIALS if it["id"] not in done_ids][: max(1, int(limit))]
    preview_entries: List[Dict[str, Any]] = []
    uploaded = 0
    failed: List[Dict[str, str]] = []

    supa_url, supa_key = ("", "")
    if apply_changes:
        supa_url, supa_key = get_supabase_storage_config()
        if not supa_url or not supa_key:
            raise RuntimeError("SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are required for --apply")

    async with httpx.AsyncClient(timeout=15.0, headers={"User-Agent": USER_AGENT}, follow_redirects=True) as client:
        for item in targets:
            found = await _find_open_photo_url(client, item["query"], fallback_query=item["name_en"])
            if not found:
                failed.append({"id": item["id"], "reason": "no_open_photo_found"})
                continue
            photo_url, source_name = found
            try:
                img_resp = await client.get(photo_url)
                if img_resp.status_code != 200:
                    failed.append({"id": item["id"], "reason": f"http_{img_resp.status_code}"})
                    continue
                raw_bytes = img_resp.content
                webp_bytes, meta = process_to_studio_webp(raw_bytes, use_rembg=use_rembg, size=512, padding_pct=0.10, quality=88)
            except Exception as exc:
                failed.append({"id": item["id"], "reason": str(exc)})
                continue

            preview_entries.append({
                "name": f"{item['name_en']} ({item['name_hi']})",
                "subtitle": f"{item['category']} · {item['unit']} · {source_name}",
                "source_url": photo_url,
                "before_bytes": raw_bytes,
                "after_bytes": webp_bytes,
                "meta": meta,
            })

            if apply_changes:
                obj_name = f"{re.sub(r'[^a-zA-Z0-9_-]', '', item['id'])}.webp"
                up_resp = await client.post(
                    f"{supa_url}/storage/v1/object/{CATALOG_BUCKET}/{obj_name}",
                    content=webp_bytes,
                    headers={
                        "apikey": supa_key,
                        "Authorization": f"Bearer {supa_key}",
                        "Content-Type": "image/webp",
                        "x-upsert": "true",
                    },
                )
                if up_resp.status_code not in (200, 201):
                    failed.append({"id": item["id"], "reason": f"storage_{up_resp.status_code}"})
                    continue
                pub_url = f"{supa_url}/storage/v1/object/public/{CATALOG_BUCKET}/{obj_name}"
                # Upsert/lock in global_catalog with image_verified=True via Supabase REST
                row = {
                    "id": item["id"],
                    "name_en": item["name_en"],
                    "name_hi": item["name_hi"],
                    "category": item["category"],
                    "default_unit": item["unit"],
                    "pack_size": item["unit"],
                    "image_url": pub_url,
                    "image_verified": True,
                    "is_catalog_verified": True,
                    "image_source": f"studio_{source_name}",
                    "image_cached_at": datetime.now(timezone.utc).isoformat(),
                    "is_active": True,
                }
                db_resp = await client.post(
                    f"{supa_url}/rest/v1/global_catalog",
                    json=row,
                    headers={
                        "apikey": supa_key,
                        "Authorization": f"Bearer {supa_key}",
                        "Content-Type": "application/json",
                        "Prefer": "resolution=merge-duplicates",
                    },
                )
                if db_resp.status_code not in (200, 201, 204):
                    failed.append({"id": item["id"], "reason": f"db_{db_resp.status_code}"})
                    continue
                uploaded += 1
                done_ids.add(item["id"])
                _save_checkpoint(checkpoint_path, done_ids)

            if delay_sec > 0:
                await asyncio.sleep(delay_sec)

    out_html = preview_path or (DEFAULT_PREVIEW_DIR / "produce_and_staples_preview.html")
    write_before_after_html(
        preview_entries,
        out_html,
        title="Studio Produce & Staples — Before / After Preview",
    )
    return {
        "mode": "APPLY" if apply_changes else "DRY_RUN",
        "catalog_pool": len(CURATED_ESSENTIALS),
        "processed": len(preview_entries),
        "uploaded": uploaded,
        "failed": failed,
        "preview_html": str(out_html.resolve()),
    }


def main() -> None:
    parser = argparse.ArgumentParser(description="Seed uniform 512x512 #FFFFFF studio photos for Indian produce & staples.")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--dry-run", action="store_true")
    mode.add_argument("--apply", action="store_true")
    parser.add_argument("--limit", type=int, default=15)
    parser.add_argument("--no-rembg", action="store_true")
    parser.add_argument("--delay", type=float, default=0.6)
    parser.add_argument("--checkpoint", type=Path, default=None)
    parser.add_argument("--preview", type=Path, default=None)
    args = parser.parse_args()
    res = asyncio.run(
        run_seeder(
            apply_changes=bool(args.apply),
            limit=args.limit,
            use_rembg=not bool(args.no_rembg),
            delay_sec=args.delay,
            checkpoint_path=args.checkpoint,
            preview_path=args.preview,
        )
    )
    print(json.dumps(res, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
