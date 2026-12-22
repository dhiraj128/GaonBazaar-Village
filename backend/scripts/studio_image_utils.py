"""
Shared local-only Auto-Studio image pipeline for Apna GaonBazaar.
Designed for the developer's Windows laptop (Rs 0 stack).

- Optionally removes messy backgrounds using local `rembg` (NEVER installed on Render).
- Gracefully falls back to pure-Pillow uniform near-white trimming when `rembg` is not
  installed, printing clear install instructions for `requirements_local_studio.txt`.
- Outputs crisp 512x512 pure #FFFFFF square WebP images with exact ~10% padding.
- Generates self-contained offline HTML Before/After preview sheets (gitignored).
"""
from __future__ import annotations

import base64
import html
import io
import os
import sys
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

from PIL import Image, ImageChops, ImageEnhance, ImageFilter, ImageOps, UnidentifiedImageError

SCRIPT_DIR = Path(__file__).resolve().parent
BACKEND_DIR = SCRIPT_DIR.parent
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

LOCAL_STUDIO_REQS = SCRIPT_DIR / "requirements_local_studio.txt"
DEFAULT_PREVIEW_DIR = BACKEND_DIR.parent / "studio_preview"

_REMBG_AVAILABLE: Optional[bool] = None
_REMBG_SESSION: Any = None
_WARNED_NO_REMBG = False


def is_rembg_available() -> bool:
    global _REMBG_AVAILABLE
    if _REMBG_AVAILABLE is None:
        try:
            import rembg  # noqa: F401

            _REMBG_AVAILABLE = True
        except Exception:
            _REMBG_AVAILABLE = False
    return bool(_REMBG_AVAILABLE)


def _get_rembg_remove():
    global _REMBG_SESSION
    import rembg

    if _REMBG_SESSION is None and hasattr(rembg, "new_session"):
        _REMBG_SESSION = rembg.new_session("u2net")
    return rembg.remove


def trim_uniform_white_rgb(rgb: Image.Image, tolerance: int = 18, safety_px: int = 2) -> Tuple[Image.Image, Tuple[int, int, int, int]]:
    w, h = rgb.size
    if w < 16 or h < 16:
        return rgb, (0, 0, w, h)
    corners = [rgb.getpixel((0, 0)), rgb.getpixel((w - 1, 0)), rgb.getpixel((0, h - 1)), rgb.getpixel((w - 1, h - 1))]
    avg_c = tuple(int(sum(c[i] for c in corners) / 4) for i in range(3))
    if min(avg_c) < 215:
        return rgb, (0, 0, w, h)
    bg = Image.new("RGB", rgb.size, avg_c)
    diff = ImageChops.difference(rgb, bg).convert("L")
    mask = diff.point(lambda p: 255 if p > tolerance else 0)
    bbox = mask.getbbox()
    if not bbox:
        return rgb, (0, 0, w, h)
    l, t, r, b = bbox
    l = max(0, l - safety_px)
    t = max(0, t - safety_px)
    r = min(w, r + safety_px)
    b = min(h, b + safety_px)
    if (r - l) < max(24, int(w * 0.12)) or (b - t) < max(24, int(h * 0.12)):
        return rgb, (0, 0, w, h)
    return rgb.crop((l, t, r, b)), (l, t, r, b)


def process_to_studio_webp(
    raw_bytes: bytes,
    *,
    use_rembg: bool = True,
    size: int = 512,
    padding_pct: float = 0.10,
    quality: int = 88,
    min_dim: int = 200,
) -> Tuple[bytes, Dict[str, Any]]:
    """
    Runs the full local studio pipeline:
      1. Optional local `rembg` background removal -> alpha tight bbox trim.
      2. Fallback (if `rembg` missing or disabled): pure-Pillow near-white trim.
      3. Center onto 512x512 pure #FFFFFF square with exact ~10% padding.
      4. Subtle brightness/contrast/unsharp mask polish.
      5. Crisp WebP output.
    """
    global _WARNED_NO_REMBG
    if not raw_bytes or len(raw_bytes) < 256:
        raise ValueError("Image bytes empty or too small")

    try:
        with Image.open(io.BytesIO(raw_bytes)) as src:
            src = ImageOps.exif_transpose(src)
            orig_w, orig_h = src.size
            if orig_w < min_dim or orig_h < min_dim:
                raise ValueError(f"Source image too small ({orig_w}x{orig_h}; min {min_dim}px)")
            src_copy = src.copy()
    except (UnidentifiedImageError, OSError) as exc:
        raise ValueError(f"Invalid image: {exc}") from exc

    rembg_used = False
    trimmed_bbox = (0, 0, orig_w, orig_h)
    mode_note = "pillow_white_trim"

    if use_rembg:
        if is_rembg_available():
            try:
                remove_fn = _get_rembg_remove()
                png_buf = io.BytesIO()
                src_copy.convert("RGBA").save(png_buf, format="PNG")
                cut_bytes = remove_fn(png_buf.getvalue(), session=_REMBG_SESSION)
                with Image.open(io.BytesIO(cut_bytes)) as cut_img:
                    rgba = cut_img.convert("RGBA")
                    alpha = rgba.split()[-1]
                    bbox = alpha.point(lambda a: 255 if a > 12 else 0).getbbox()
                    if bbox:
                        trimmed_bbox = bbox
                        rgba = rgba.crop(bbox)
                    bg = Image.new("RGB", rgba.size, (255, 255, 255))
                    bg.paste(rgba, mask=rgba.split()[-1])
                    rgb = bg
                    rembg_used = True
                    mode_note = "rembg_u2net"
            except Exception as exc:
                mode_note = f"pillow_fallback_after_rembg_err:{exc.__class__.__name__}"
                rgb = _composite_white(src_copy)
                rgb, trimmed_bbox = trim_uniform_white_rgb(rgb)
        else:
            if not _WARNED_NO_REMBG:
                print(
                    f"[Auto-Studio] Note: `rembg` is not installed locally — using pure-Pillow white-margin trim.\n"
                    f"  To enable AI background removal locally (Rs 0, laptop only), run:\n"
                    f"    pip install -r {LOCAL_STUDIO_REQS}\n",
                    file=sys.stderr,
                )
                _WARNED_NO_REMBG = True
            rgb = _composite_white(src_copy)
            rgb, trimmed_bbox = trim_uniform_white_rgb(rgb)
    else:
        rgb = _composite_white(src_copy)
        rgb, trimmed_bbox = trim_uniform_white_rgb(rgb)

    # Subtle safe studio polish
    rgb = ImageEnhance.Brightness(rgb).enhance(1.02)
    rgb = ImageEnhance.Contrast(rgb).enhance(1.05)
    pad = max(0.0, min(0.25, float(padding_pct)))
    inner = max(64, int(round(size * (1.0 - 2.0 * pad))))
    rgb.thumbnail((inner, inner), Image.Resampling.LANCZOS)
    rgb = rgb.filter(ImageFilter.UnsharpMask(radius=0.8, percent=55, threshold=3))

    canvas = Image.new("RGB", (size, size), (255, 255, 255))
    canvas.paste(rgb, ((size - rgb.width) // 2, (size - rgb.height) // 2))

    out_buf = io.BytesIO()
    canvas.save(out_buf, format="WEBP", quality=max(70, min(95, int(quality))), method=4)
    webp_bytes = out_buf.getvalue()
    meta = {
        "rembg_used": rembg_used,
        "mode": mode_note,
        "original_size": f"{orig_w}x{orig_h}",
        "output_size": f"{size}x{size}",
        "trimmed_bbox": list(trimmed_bbox),
        "output_bytes": len(webp_bytes),
    }
    return webp_bytes, meta


def _composite_white(img: Image.Image) -> Image.Image:
    if img.mode in ("RGBA", "LA") or (img.mode == "P" and "transparency" in img.info):
        rgba = img.convert("RGBA")
        bg = Image.new("RGB", rgba.size, (255, 255, 255))
        bg.paste(rgba, mask=rgba.split()[-1])
        return bg
    return img.convert("RGB")


def _to_data_uri(img_bytes: bytes, mime: str) -> str:
    b64 = base64.b64encode(img_bytes).decode("ascii")
    return f"data:{mime};base64,{b64}"


def _make_preview_thumb_jpeg(raw_bytes: bytes, max_dim: int = 240) -> bytes:
    with Image.open(io.BytesIO(raw_bytes)) as im:
        rgb = _composite_white(ImageOps.exif_transpose(im))
        rgb.thumbnail((max_dim, max_dim), Image.Resampling.LANCZOS)
        buf = io.BytesIO()
        rgb.save(buf, format="JPEG", quality=82)
        return buf.getvalue()


def write_before_after_html(
    entries: List[Dict[str, Any]],
    out_path: Path,
    *,
    title: str = "Apna GaonBazaar — Auto-Studio Before / After Preview",
) -> Path:
    """
    Writes a standalone offline HTML gallery comparing Before vs After studio 512x512 WebP tiles.
    Each entry dict expects: name, subtitle, source_url, before_bytes (optional), after_bytes, meta.
    """
    out_path.parent.mkdir(parents=True, exist_ok=True)
    cards: List[str] = []
    for item in entries:
        name = html.escape(str(item.get("name") or "Item"))
        subtitle = html.escape(str(item.get("subtitle") or ""))
        source_url = str(item.get("source_url") or "")
        meta = item.get("meta") or {}
        mode_badge = "rembg Cutout" if meta.get("rembg_used") else "Pillow Trim"
        badge_cls = "badge-rembg" if meta.get("rembg_used") else "badge-pillow"
        before_html = '<div class="empty">No prior image</div>'
        if item.get("before_bytes"):
            try:
                b_thumb = _make_preview_thumb_jpeg(item["before_bytes"])
                before_html = f'<img src="{_to_data_uri(b_thumb, "image/jpeg")}" alt="before" />'
            except Exception:
                before_html = '<div class="empty">Preview unavailable</div>'
        after_html = '<div class="empty">Failed</div>'
        if item.get("after_bytes"):
            after_html = f'<img src="{_to_data_uri(item["after_bytes"], "image/webp")}" alt="after" />'
        src_link = (
            f'<a href="{html.escape(source_url)}" target="_blank" rel="noreferrer">Source</a>'
            if source_url.startswith(("https://", "http://"))
            else html.escape(source_url)
        )
        size_kb = round(int(meta.get("output_bytes") or len(item.get("after_bytes") or b"")) / 1024, 1)
        cards.append(
            f"""
            <article class="card">
              <header>
                <div>
                  <h3>{name}</h3>
                  <p class="sub">{subtitle}</p>
                </div>
                <span class="badge {badge_cls}">{mode_badge}</span>
              </header>
              <div class="pair">
                <figure><div class="tile tile-before">{before_html}</div><figcaption>Before ({html.escape(str(meta.get("original_size") or ""))})</figcaption></figure>
                <figure><div class="tile tile-after">{after_html}</div><figcaption>After 512×512 #FFF ({size_kb} KB)</figcaption></figure>
              </div>
              <footer>{src_link}</footer>
            </article>"""
        )

    doc = f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width,initial-scale=1" />
<title>{html.escape(title)}</title>
<style>
  body {{ font-family: system-ui, -apple-system, Segoe UI, sans-serif; margin: 0; padding: 24px; background: #edf7f0; color: #132a1e; }}
  h1 {{ margin: 0 0 6px; font-size: 22px; }}
  .note {{ margin: 0 0 20px; font-size: 13px; color: #365947; }}
  .grid {{ display: grid; grid-template-columns: repeat(auto-fill, minmax(380px, 1fr)); gap: 16px; }}
  .card {{ background: #fff; border: 1px solid #cce3d3; border-radius: 16px; padding: 14px; box-shadow: 0 1px 4px rgba(0,0,0,.04); }}
  header {{ display: flex; justify-content: space-between; align-items: start; gap: 8px; margin-bottom: 10px; }}
  h3 {{ margin: 0; font-size: 14px; }}
  .sub {{ margin: 2px 0 0; font-size: 11px; color: #547262; }}
  .badge {{ font-size: 10px; font-weight: 700; padding: 3px 8px; border-radius: 999px; white-space: nowrap; }}
  .badge-rembg {{ background: #d1fae5; color: #065f46; }}
  .badge-pillow {{ background: #fef3c7; color: #92400e; }}
  .pair {{ display: grid; grid-template-columns: 1fr 1fr; gap: 10px; }}
  figure {{ margin: 0; }}
  .tile {{ aspect-ratio: 1 / 1; border-radius: 12px; display: flex; align-items: center; justify-content: center; overflow: hidden; border: 1px solid #e2ece5; }}
  .tile-before {{ background: #f3f6f4; }}
  .tile-after {{ background: #ffffff; border-color: #a7d7b8; }}
  .tile img {{ width: 100%; height: 100%; object-fit: contain; }}
  figcaption {{ font-size: 10px; text-align: center; color: #476353; margin-top: 5px; font-weight: 600; }}
  .empty {{ font-size: 11px; color: #7b9386; text-align: center; padding: 8px; }}
  footer {{ margin-top: 10px; font-size: 11px; color: #547262; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }}
  footer a {{ color: #0b6b3a; text-decoration: none; font-weight: 600; }}
</style>
</head>
<body>
  <h1>{html.escape(title)}</h1>
  <p class="note">Processed items: <strong>{len(entries)}</strong> · Install <code>pip install -r backend/scripts/requirements_local_studio.txt</code> locally if you want AI background cutout (<code>rembg</code>) before running <code>--apply</code>.</p>
  <section class="grid">{''.join(cards)}</section>
</body>
</html>
"""
    out_path.write_text(doc, encoding="utf-8")
    return out_path


def get_supabase_storage_config() -> Tuple[str, str]:
    """Reads SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY strictly from env (never prints values)."""
    supa_url = (os.getenv("SUPABASE_URL") or "").rstrip("/")
    supa_key = (os.getenv("SUPABASE_SERVICE_ROLE_KEY") or "").strip()
    if not supa_url or not supa_key:
        try:
            from app.core.config import settings

            supa_url = supa_url or (getattr(settings, "SUPABASE_URL", None) or "").rstrip("/")
            supa_key = supa_key or (getattr(settings, "SUPABASE_SERVICE_ROLE_KEY", None) or "").strip()
        except Exception:
            pass
    return supa_url, supa_key
