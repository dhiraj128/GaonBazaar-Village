"""
Isolated asynchronous AI product background-removal worker for Apna GaonBazaar.
Runs strictly OUTSIDE the 512 MB Render Free API (e.g., on GitHub Actions, a dedicated
worker container, or the developer's Windows laptop) so checkout/payments stay fast.

Cost: Rs 0 / image using open-source ONNX (`u2net` primary + `isnet-general-use` fallback).
Never runs on KYC, Aadhaar, PAN, profile avatars, store banners, or delivery-proof images.

Usage (dry-run by default — never overwrites live Supabase data unless --apply is passed):
    python backend/scripts/bg_removal_worker.py --source-url <IMAGE_URL> --out-dir studio_preview/worker_out
    python backend/scripts/bg_removal_worker.py --file path/to/product.jpg --out-dir studio_preview/worker_out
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

from scripts.studio_image_utils import process_product_cutout_rgba  # noqa: E402


def _upload_cutout_to_supabase(cutout_bytes: bytes, object_path: str, content_type: str = "image/png") -> Optional[str]:
    sb_url = (os.getenv("SUPABASE_URL") or "").strip().rstrip("/")
    sb_key = (os.getenv("SUPABASE_SERVICE_ROLE_KEY") or "").strip()
    if not sb_url or not sb_key:
        return None
    upload_url = f"{sb_url}/storage/v1/object/product-images/{object_path}"
    headers = {
        "apikey": sb_key,
        "Authorization": f"Bearer {sb_key}",
        "Content-Type": content_type,
        "x-upsert": "true",
    }
    resp = httpx.post(upload_url, content=cutout_bytes, headers=headers, timeout=25.0)
    if resp.status_code in (200, 201):
        return f"{sb_url}/storage/v1/object/public/product-images/{object_path}"
    raise RuntimeError(f"Supabase upload failed: HTTP {resp.status_code}")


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
    fallback_model: str = "isnet-general-use",
    output_format: str = "PNG",
    out_dir: Optional[Path] = None,
    apply_upload: bool = False,
    callback_url: Optional[str] = None,
    worker_secret: str = "",
) -> Dict[str, Any]:
    cut_bytes, meta = process_product_cutout_rgba(
        raw_bytes,
        primary_model=primary_model,
        fallback_model=fallback_model,
        output_format=output_format,
    )
    ext = "webp" if output_format.upper() == "WEBP" else "png"
    mime = "image/webp" if ext == "webp" else "image/png"
    result: Dict[str, Any] = {
        "original_image_url": original_image_url,
        "processed_image_url": None,
        **meta,
    }

    if cut_bytes is not None:
        fname = f"{uuid.uuid4().hex}_cutout.{ext}"
        if out_dir is not None:
            out_dir.mkdir(parents=True, exist_ok=True)
            out_path = out_dir / fname
            out_path.write_bytes(cut_bytes)
            result["local_output_path"] = str(out_path)
        if apply_upload:
            safe_folder = "".join(ch for ch in folder if ch.isalnum() or ch in ("_", "-")) or "processed"
            pub_url = _upload_cutout_to_supabase(cut_bytes, f"{safe_folder}/{fname}", content_type=mime)
            result["processed_image_url"] = pub_url

    if callback_url and worker_secret:
        _notify_backend_callback(callback_url, worker_secret, result)
    return result


def main() -> None:
    parser = argparse.ArgumentParser(description="Apna GaonBazaar Isolated AI Background-Removal Worker")
    parser.add_argument("--file", help="Local product photo path")
    parser.add_argument("--source-url", help="Public image URL to download and process")
    parser.add_argument("--folder", default="processed", help="Target Supabase Storage folder")
    parser.add_argument("--model", default="u2net", help="Primary ONNX model")
    parser.add_argument("--fallback-model", default="isnet-general-use", help="Fallback ONNX model")
    parser.add_argument("--format", default="PNG", choices=["PNG", "WEBP"], help="Output transparent format")
    parser.add_argument("--out-dir", default="studio_preview/worker_out", help="Local output folder")
    parser.add_argument("--apply", action="store_true", help="Upload cutout to Supabase Storage (off by default)")
    parser.add_argument("--callback-url", default="", help="Optional backend /internal/image-bg-result URL")
    args = parser.parse_args()

    if not args.file and not args.source_url:
        parser.error("Provide --file or --source-url")

    if args.file:
        raw = Path(args.file).read_bytes()
        orig_ref = args.file
    else:
        resp = httpx.get(args.source_url, follow_redirects=True, timeout=25.0)
        resp.raise_for_status()
        raw = resp.content
        orig_ref = args.source_url

    res = process_single_product_image(
        raw_bytes=raw,
        original_image_url=orig_ref,
        folder=args.folder,
        primary_model=args.model,
        fallback_model=args.fallback_model,
        output_format=args.format,
        out_dir=Path(args.out_dir),
        apply_upload=args.apply,
        callback_url=args.callback_url or None,
        worker_secret=os.getenv("IMAGE_BG_WORKER_SECRET") or "",
    )
    print(json.dumps(res, indent=2))


if __name__ == "__main__":
    main()
