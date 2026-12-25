"""
Isolated asynchronous Two-Tier "Zero-Chop" product image worker for Apna GaonBazaar.
Runs strictly OUTSIDE the 512 MB Render Free API (e.g., free Hugging Face Space with
16 GB RAM, GitHub Actions, or local laptop) so checkout/payments stay lightning fast.

Pipeline (Rs 0 / image):
  - TIER1_CUTOUT: EXIF orient + letterbox-only trim + u2net + strict Zero-Chop Integrity Gate
    -> transparent RGBA `_cutout.png` with subtle contact shadow (ONLY when 100% intact).
  - TIER2_ENHANCED: Automatic zero-chop fallback when Tier 1 fails any gate check
    -> discards mask completely, enhances intact original as `_enhanced.webp` (0% product loss).

Never overwrites `_orig.jpg` backup. Never runs on KYC, Aadhaar, PAN, avatars, banners, or delivery proofs.

Usage:
    CLI dry-run (default):
        python backend/scripts/bg_removal_worker.py --file path/to/product.jpg --out-dir studio_preview/zero_chop
    FastAPI server (for Hugging Face Space / Docker):
        uvicorn backend.scripts.bg_removal_worker:app --host 0.0.0.0 --port 7860
"""
from __future__ import annotations

import argparse
import hashlib
import hmac
import json
import os
import sys
import uuid
from pathlib import Path
from typing import Any, Dict, Optional

import httpx

SCRIPT_DIR = Path(__file__).resolve().parent
BACKEND_DIR = SCRIPT_DIR.parent
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

from scripts.studio_image_utils import process_zero_chop_image  # noqa: E402


def _normalize_supabase_origin(raw_url: str) -> str:
    """Strips accidental quotes, whitespace, or trailing paths like /rest/v1 or /storage/v1."""
    from urllib.parse import urlparse

    cleaned = (raw_url or "").strip().strip('"').strip("'").rstrip("/")
    if not cleaned:
        return ""
    parsed = urlparse(cleaned)
    if parsed.scheme in ("http", "https") and parsed.netloc:
        return f"{parsed.scheme}://{parsed.netloc}"
    return cleaned


def _upload_asset_to_supabase(img_bytes: bytes, object_path: str, content_type: str) -> Optional[str]:
    # Safety guarantee: never overwrite an `_orig.jpg` backup object.
    if object_path.endswith("_orig.jpg"):
        raise ValueError("Refusing to overwrite immutable _orig.jpg backup")
    sb_url = _normalize_supabase_origin(os.getenv("SUPABASE_URL") or "")
    sb_key = (os.getenv("SUPABASE_SERVICE_ROLE_KEY") or "").strip().strip('"').strip("'")
    if not sb_url or not sb_key:
        return None
    upload_url = f"{sb_url}/storage/v1/object/product-images/{object_path}"
    headers = {
        "apikey": sb_key,
        "Authorization": f"Bearer {sb_key}",
        "Content-Type": content_type,
        "x-upsert": "true",
    }
    resp = httpx.post(upload_url, content=img_bytes, headers=headers, timeout=25.0)
    if resp.status_code in (200, 201):
        return f"{sb_url}/storage/v1/object/public/product-images/{object_path}"
    body_snippet = (resp.text or "").replace("\n", " ")[:240]
    raise RuntimeError(f"Supabase upload failed: HTTP {resp.status_code} url={upload_url} body={body_snippet}")


def _notify_backend_callback(callback_url: str, worker_secret: str, payload: Dict[str, Any]) -> None:
    if not callback_url or not worker_secret:
        return
    body = json.dumps(payload).encode("utf-8")
    sig = hmac.new(worker_secret.encode("utf-8"), body, hashlib.sha256).hexdigest()
    resp = httpx.post(
        callback_url,
        content=body,
        headers={
            "Content-Type": "application/json",
            "X-Image-Worker-Secret": worker_secret,
            "X-Image-Worker-Signature": sig,
        },
        timeout=20.0,
    )
    resp.raise_for_status()


def process_single_product_image(
    *,
    raw_bytes: bytes,
    original_image_url: str = "",
    folder: str = "processed",
    primary_model: str = "u2net",
    tier1_format: str = "PNG",
    tier2_format: str = "WEBP",
    out_dir: Optional[Path] = None,
    apply_upload: bool = False,
    callback_url: Optional[str] = None,
    worker_secret: str = "",
) -> Dict[str, Any]:
    out_bytes, meta = process_zero_chop_image(
        raw_bytes,
        primary_model=primary_model,
        tier1_format=tier1_format,
        tier2_format=tier2_format,
    )
    result: Dict[str, Any] = {
        "original_image_url": original_image_url,
        "processed_image_url": None,
        **meta,
    }

    if out_bytes is not None:
        suffix = str(meta.get("output_suffix") or "_enhanced.webp")
        ext = str(meta.get("output_ext") or "webp").lower()
        mime_map = {"png": "image/png", "webp": "image/webp", "jpg": "image/jpeg"}
        mime = mime_map.get(ext, "image/webp")
        fname = f"{uuid.uuid4().hex}{suffix}"
        if out_dir is not None:
            out_dir.mkdir(parents=True, exist_ok=True)
            out_path = out_dir / fname
            out_path.write_bytes(out_bytes)
            result["local_output_path"] = str(out_path)
        if apply_upload:
            safe_folder = "".join(ch for ch in folder if ch.isalnum() or ch in ("_", "-")) or "processed"
            pub_url = _upload_asset_to_supabase(out_bytes, f"{safe_folder}/{fname}", content_type=mime)
            result["processed_image_url"] = pub_url

    if callback_url and worker_secret:
        _notify_backend_callback(callback_url, worker_secret, result)
    return result


# Optional FastAPI wrapper for Rs 0 Hugging Face Space (16 GB RAM Docker deployment).
try:
    from fastapi import FastAPI, Header, HTTPException, Request

    app = FastAPI(title="Apna GaonBazaar Zero-Chop Image Worker", version="2.0.0")

    @app.get("/health")
    def worker_health() -> Dict[str, Any]:
        providers_cfg = {
            "removebg": bool((os.getenv("REMOVE_BG_API_KEY") or "").strip()),
            "clipdrop": bool((os.getenv("CLIPDROP_API_KEY") or "").strip()),
            "photoroom": bool((os.getenv("PHOTOROOM_API_KEY") or "").strip()),
            "gemini": bool((os.getenv("IMAGE_EDIT_GEMINI_API_KEY") or "").strip()),
        }
        return {
            "status": "ok",
            "pipeline": "zero_chop_waterfall_v4",
            "model": "u2net",
            "providers_configured": providers_cfg,
            "gemini_edit_configured": providers_cfg["gemini"],
            "gemini_daily_cap": int((os.getenv("MAX_GEMINI_IMAGE_EDITS_PER_DAY") or "20").strip() or "20"),
        }

    @app.post("/process")
    async def process_endpoint(
        request: Request,
        x_image_worker_secret: Optional[str] = Header(None, alias="X-Image-Worker-Secret"),
    ) -> Dict[str, Any]:
        expected = (os.getenv("IMAGE_BG_WORKER_SECRET") or "").strip()
        if not expected or not x_image_worker_secret or not hmac.compare_digest(expected, x_image_worker_secret.strip()):
            raise HTTPException(status_code=403, detail="Forbidden: invalid worker credentials")

        body = await request.json()
        source_url = str(body.get("source_url") or body.get("original_image_url") or "").strip()
        orig_url = str(body.get("original_image_url") or source_url).strip()
        folder = str(body.get("folder") or "processed").strip()
        callback_url = str(body.get("callback_url") or os.getenv("BACKEND_IMAGE_CALLBACK_URL") or "").strip() or None
        if not source_url or not source_url.startswith(("http://", "https://")):
            raise HTTPException(status_code=400, detail="Valid http(s) source_url required")

        async with httpx.AsyncClient(timeout=25.0, follow_redirects=True) as client:
            resp = await client.get(source_url)
            resp.raise_for_status()
            raw = resp.content

        apply_upload = os.getenv("WORKER_APPLY_UPLOAD", "true").strip().lower() in ("1", "true", "yes")
        return process_single_product_image(
            raw_bytes=raw,
            original_image_url=orig_url,
            folder=folder,
            primary_model=str(body.get("model") or "u2net"),
            tier1_format=str(body.get("tier1_format") or "PNG"),
            tier2_format=str(body.get("tier2_format") or "WEBP"),
            apply_upload=apply_upload,
            callback_url=callback_url,
            worker_secret=expected,
        )

except ImportError:
    app = None  # Pure CLI environment without FastAPI installed


def _render_preview_sheet(items: list[tuple[str, Path, Dict[str, Any]]], out_path: Path) -> None:
    """Writes a clean side-by-side Before/After preview PNG for CLI --dry-run inspections."""
    from PIL import Image, ImageDraw, ImageFont

    try:
        font_b = ImageFont.truetype(r"C:\Windows\Fonts\segoeuib.ttf", 17)
        font_s = ImageFont.truetype(r"C:\Windows\Fonts\segoeui.ttf", 13)
    except Exception:
        font_b = font_s = ImageFont.load_default()

    row_h, w = 250, 960
    h = 80 + len(items) * row_h + 20
    canvas = Image.new("RGB", (w, h), (247, 250, 247))
    d = ImageDraw.Draw(canvas)
    d.rectangle([0, 0, w, 66], fill=(12, 131, 70))
    d.text((22, 12), "Apna GaonBazaar — Hybrid Zero-Chop Dry-Run Preview", fill=(255, 255, 255), font=font_b)
    d.text((22, 38), "LEFT: Original Photo   |   CENTER: Processed Output on Category Card   |   RIGHT: Tier & Safety Metrics", fill=(220, 245, 228), font=font_s)

    for idx, (label, src_path, res) in enumerate(items):
        y0 = 80 + idx * row_h
        d.rounded_rectangle([18, y0, w - 18, y0 + row_h - 14], radius=12, fill=(255, 255, 255), outline=(222, 229, 223), width=2)
        orig = Image.open(src_path).convert("RGB")
        orig.thumbnail((196, 196), Image.Resampling.LANCZOS)
        ob = Image.new("RGB", (212, 212), (255, 255, 255))
        ob.paste(orig, ((212 - orig.width) // 2, (212 - orig.height) // 2))
        canvas.paste(ob, (32, y0 + 12))
        d.rounded_rectangle([32, y0 + 12, 244, y0 + 224], radius=10, outline=(215, 220, 215), width=1)

        card = Image.new("RGBA", (212, 212), (255, 243, 224, 255) if "parle" in label.lower() else (248, 240, 225, 255))
        local_out = res.get("local_output_path")
        if local_out and Path(local_out).is_file():
            out_im = Image.open(local_out).convert("RGBA")
            out_im.thumbnail((188, 188), Image.Resampling.LANCZOS)
            card.alpha_composite(out_im, ((212 - out_im.width) // 2, (212 - out_im.height) // 2))
        canvas.paste(card.convert("RGB"), (264, y0 + 12))
        d.rounded_rectangle([264, y0 + 12, 476, y0 + 224], radius=12, outline=(220, 200, 170), width=2)

        tier = str(res.get("pipeline_tier") or "NONE")
        gate = res.get("integrity_gate") or {}
        tx = 500
        d.text((tx, y0 + 14), label, fill=(17, 24, 39), font=font_b)
        b_bg = (209, 250, 229) if "CUTOUT" in tier or "GEMINI" in tier else (224, 242, 254)
        b_fg = (6, 95, 70) if "CUTOUT" in tier or "GEMINI" in tier else (7, 89, 133)
        d.rounded_rectangle([tx, y0 + 42, tx + 290, y0 + 68], radius=8, fill=b_bg)
        d.text((tx + 10, y0 + 47), f"{tier}  •  {res.get('bg_removal_status')}", fill=b_fg, font=font_s)

        attempts = res.get("provider_attempts") or []
        att_str = " -> ".join(f"{a.get('provider')}:{a.get('status')}" for a in attempts) if attempts else "tier1_u2net_only"
        lines = [
            f"Model: {res.get('bg_removal_model')}",
            f"Output: {res.get('output_suffix')} ({res.get('output_bytes', 0):,} B)",
            f"Tier 1 gate: fg={gate.get('fg_pct')}%  border={gate.get('border_pct')}%  max_side={gate.get('max_side_touch_pct')}%",
            f"Tier 1 fallback reason: {gate.get('fallback_reason') or 'None'}",
            f"Waterfall: {att_str[:70]}",
            f"Gemini daily cap: {res.get('gemini_edits_today', 0)} / {res.get('gemini_daily_cap', os.getenv('MAX_GEMINI_IMAGE_EDITS_PER_DAY', '20'))}",
        ]
        for li, ln in enumerate(lines):
            d.text((tx, y0 + 80 + li * 22), ln, fill=(55, 65, 81), font=font_s)

    out_path.parent.mkdir(parents=True, exist_ok=True)
    canvas.save(out_path)


def main() -> None:
    parser = argparse.ArgumentParser(description="Apna GaonBazaar Hybrid Zero-Chop Image Worker")
    parser.add_argument("--file", action="append", default=[], help="Local product photo path (repeatable)")
    parser.add_argument("--source-url", help="Public image URL to download and process")
    parser.add_argument("--folder", default="processed", help="Target Supabase Storage folder")
    parser.add_argument("--model", default="u2net", help="Primary ONNX model for Tier 1 cutout")
    parser.add_argument("--tier1-format", default="PNG", choices=["PNG", "WEBP"], help="Tier 1 transparent format")
    parser.add_argument("--tier2-format", default="WEBP", choices=["WEBP", "JPG"], help="Tier 2 enhanced format")
    parser.add_argument("--out-dir", default="studio_preview/zero_chop", help="Local output folder")
    parser.add_argument("--preview-png", default="", help="Optional side-by-side Before/After PNG path")
    parser.add_argument("--dry-run", action="store_true", help="Explicit dry-run (default behavior unless --apply is set)")
    parser.add_argument("--apply", action="store_true", help="Upload output to Supabase Storage (off by default)")
    parser.add_argument("--callback-url", default="", help="Optional backend /internal/image-bg-result URL")
    args = parser.parse_args()

    if not args.file and not args.source_url:
        parser.error("Provide --file or --source-url")

    results = []
    preview_items = []
    apply_upload = bool(args.apply and not args.dry_run)
    for fpath in args.file:
        p = Path(fpath)
        raw = p.read_bytes()
        res = process_single_product_image(
            raw_bytes=raw,
            original_image_url=str(p),
            folder=args.folder,
            primary_model=args.model,
            tier1_format=args.tier1_format,
            tier2_format=args.tier2_format,
            out_dir=Path(args.out_dir),
            apply_upload=apply_upload,
            callback_url=args.callback_url or None,
            worker_secret=os.getenv("IMAGE_BG_WORKER_SECRET") or "",
        )
        results.append(res)
        preview_items.append((p.name, p, res))

    if args.source_url:
        resp = httpx.get(args.source_url, follow_redirects=True, timeout=25.0)
        resp.raise_for_status()
        res = process_single_product_image(
            raw_bytes=resp.content,
            original_image_url=args.source_url,
            folder=args.folder,
            primary_model=args.model,
            tier1_format=args.tier1_format,
            tier2_format=args.tier2_format,
            out_dir=Path(args.out_dir),
            apply_upload=apply_upload,
            callback_url=args.callback_url or None,
            worker_secret=os.getenv("IMAGE_BG_WORKER_SECRET") or "",
        )
        results.append(res)

    if args.preview_png and preview_items:
        _render_preview_sheet(preview_items, Path(args.preview_png))

    print(json.dumps(results[0] if len(results) == 1 else results, indent=2))


if __name__ == "__main__":
    main()
