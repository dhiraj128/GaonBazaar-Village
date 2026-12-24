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


_REMBG_SESSIONS: Dict[str, Any] = {}


def _get_rembg_session(model_name: str = "isnet-general-use"):
    import rembg

    sess = _REMBG_SESSIONS.get(model_name)
    if sess is None and hasattr(rembg, "new_session"):
        sess = rembg.new_session(model_name, providers=["CPUExecutionProvider"])
        _REMBG_SESSIONS[model_name] = sess
    return rembg.remove, sess


def _get_rembg_remove():
    remove_fn, _sess = _get_rembg_session("u2net")
    return remove_fn


def pretrim_white_canvas(rgb: Image.Image, tolerance: int = 18) -> Image.Image:
    """Strips oversized flat-white letterbox bars around vertical/horizontal shop photos
    (e.g., phone screenshots or padded vendor photos) BEFORE AI segmentation.

    Crucially, this SKIPS clean studio product photos (like white Amul milk pouches or
    earphones on #FFFFFF) where the cropped inner bounding box still has white corners —
    preserving the white margin cue that prevents models from erasing white packaging."""
    w, h = rgb.size
    if w < 32 or h < 32:
        return rgb
    corners = [rgb.getpixel((0, 0)), rgb.getpixel((w - 1, 0)), rgb.getpixel((0, h - 1)), rgb.getpixel((w - 1, h - 1))]
    avg_c = tuple(int(sum(c[i] for c in corners) / 4) for i in range(3))
    if min(avg_c) < 225:
        return rgb
    diff = ImageChops.difference(rgb, Image.new("RGB", rgb.size, avg_c)).convert("L")
    bbox = diff.point(lambda p: 255 if p > tolerance else 0).getbbox()
    if not bbox:
        return rgb
    l, t, r, b = bbox
    bw, bh = r - l, b - t
    if bw < max(48, int(w * 0.12)) or bh < max(48, int(h * 0.12)):
        return rgb
    # Require noticeable letterbox padding on left/right OR top/bottom (>=16% total)
    if bw > int(w * 0.84) and bh > int(h * 0.84):
        return rgb
    # Check inner rectangle corners (inset 2px) — real letterboxed shop photos have dark/colored
    # inner background corners (floors/shelves/walls), whereas studio white cutouts have white corners.
    ix0, iy0 = min(r - 1, l + 2), min(b - 1, t + 2)
    ix1, iy1 = max(l, r - 3), max(t, b - 3)
    inner_corners = [rgb.getpixel((ix0, iy0)), rgb.getpixel((ix1, iy0)), rgb.getpixel((ix0, iy1)), rgb.getpixel((ix1, iy1))]
    non_white_corners = sum(1 for c in inner_corners if min(c) < 210)
    if non_white_corners < 3:
        return rgb
    return rgb.crop(bbox)


def _cleanup_stray_alpha_blobs(rgba: Image.Image, min_ratio_of_largest: float = 0.12) -> Tuple[Image.Image, Dict[str, Any]]:
    """Keeps the main product component(s) and strips tiny stray dust/shoe/clutter islands."""
    try:
        import numpy as np
    except ImportError:
        return rgba, {"components_kept": 1, "largest_component_ratio": 1.0}

    arr = np.array(rgba)
    alpha = arr[..., 3]
    binary = alpha > 24
    h, w = binary.shape
    total_fg = int(binary.sum())
    if total_fg == 0:
        return rgba, {"components_kept": 0, "largest_component_ratio": 0.0}

    # Lightweight pure-numpy BFS connected components on downsampled grid for speed.
    scale = max(1, max(h, w) // 160)
    small = binary[::scale, ::scale]
    sh, sw = small.shape
    labels = np.zeros((sh, sw), dtype=np.int32)
    sizes: Dict[int, int] = {}
    cur = 0
    for sy in range(sh):
        for sx in range(sw):
            if small[sy, sx] and labels[sy, sx] == 0:
                cur += 1
                stack = [(sy, sx)]
                labels[sy, sx] = cur
                cnt = 0
                while stack:
                    cy, cx = stack.pop()
                    cnt += 1
                    for ny, nx in ((cy - 1, cx), (cy + 1, cx), (cy, cx - 1), (cy, cx + 1)):
                        if 0 <= ny < sh and 0 <= nx < sw and small[ny, nx] and labels[ny, nx] == 0:
                            labels[ny, nx] = cur
                            stack.append((ny, nx))
                sizes[cur] = cnt

    if not sizes:
        return rgba, {"components_kept": 0, "largest_component_ratio": 0.0}
    max_sz = max(sizes.values())
    keep_ids = {k for k, v in sizes.items() if v >= max_sz * min_ratio_of_largest}
    small_keep = np.isin(labels, list(keep_ids))
    keep_full = Image.fromarray((small_keep.astype(np.uint8) * 255)).resize((w, h), Image.Resampling.NEAREST)
    keep_mask = np.array(keep_full) > 127
    # Preserve soft original alpha strictly inside kept components
    new_alpha = np.where(keep_mask, alpha, 0).astype(np.uint8)
    arr[..., 3] = new_alpha
    return Image.fromarray(arr, "RGBA"), {
        "components_kept": len(keep_ids),
        "components_total": len(sizes),
        "largest_component_ratio": round(float(max_sz) / max(1, sum(sizes.values())), 3),
    }


def _evaluate_cutout_quality(rgba: Image.Image) -> Dict[str, Any]:
    """Computes honest quantitative quality metrics to decide PROCESSED vs NEEDS_RETAKE."""
    import numpy as np

    arr = np.array(rgba)
    alpha = arr[..., 3]
    fg = alpha > 24
    h, w = fg.shape
    fg_pct = round(100.0 * float(fg.mean()), 1)
    border = np.concatenate([fg[0, :], fg[h - 1, :], fg[:, 0], fg[:, w - 1]])
    border_pct = round(100.0 * float(border.mean()), 1)

    retake_reason: Optional[str] = None
    if fg_pct < 6.0:
        retake_reason = "product_not_detected_or_too_small"
    elif fg_pct > 92.0:
        retake_reason = "background_not_separable_try_plain_surface"
    elif border_pct > 45.0:
        retake_reason = "clutter_or_product_touching_frame_edges"

    return {
        "fg_pct": fg_pct,
        "border_pct": border_pct,
        "retake_reason": retake_reason,
    }


def _add_subtle_contact_shadow(canvas_size: int, prod_rgba: Image.Image, px: int, py: int) -> Image.Image:
    """Adds a soft natural contact shadow beneath an isolated product without altering the product."""
    base = Image.new("RGBA", (canvas_size, canvas_size), (0, 0, 0, 0))
    sw = max(24, int(prod_rgba.width * 0.72))
    sh = max(8, int(canvas_size * 0.042))
    sx = px + (prod_rgba.width - sw) // 2
    sy = min(canvas_size - sh - 4, py + prod_rgba.height - int(sh * 0.45))
    shadow = Image.new("RGBA", (canvas_size, canvas_size), (0, 0, 0, 0))
    from PIL import ImageDraw

    ImageDraw.Draw(shadow).ellipse([sx, sy, sx + sw, sy + sh], fill=(17, 24, 39, 44))
    shadow = shadow.filter(ImageFilter.GaussianBlur(radius=max(3.0, canvas_size * 0.016)))
    base.alpha_composite(shadow)
    base.alpha_composite(prod_rgba, (px, py))
    return base


def process_product_cutout_rgba(
    raw_bytes: bytes,
    *,
    primary_model: str = "u2net",
    fallback_model: str = "isnet-general-use",
    size: int = 512,
    padding_pct: float = 0.08,
    add_shadow: bool = True,
    output_format: str = "PNG",
) -> Tuple[Optional[bytes], Dict[str, Any]]:
    """
    Production isolated-worker segmentation pipeline (Rs 0 open-source ONNX, zero generative editing):
      1. EXIF orient + letterbox-only white-bar trim (protects studio white packaging like milk pouches).
      2. Primary AI segmentation (`u2net`, 0.45s/img, keeps complete packaging & corners on real vendor photos).
      3. Secondary refinement fallback (`isnet-general-use`) when primary leaves excessive border clutter or tiny/huge mask.
      4. Connected-component cleanup removes tiny stray dust/clutter blobs while preserving complete packaging.
      5. Strict quality gate: returns `NEEDS_RETAKE` honestly instead of faking background removal.
      6. Tight alpha crop + optional subtle contact shadow on transparent RGBA canvas (PNG or WebP).
    """
    if not raw_bytes or len(raw_bytes) < 256:
        return None, {"bg_removal_status": "FAILED", "retake_reason": "empty_or_tiny_image"}
    if not is_rembg_available():
        return None, {"bg_removal_status": "FAILED", "retake_reason": "rembg_not_installed_in_worker"}

    with Image.open(io.BytesIO(raw_bytes)) as src:
        rgb = pretrim_white_canvas(ImageOps.exif_transpose(src).convert("RGB"))
        orig_size = f"{src.size[0]}x{src.size[1]}"
        rgb.thumbnail((800, 800), Image.Resampling.LANCZOS)

    # Reject completely blank / flat uniform frames immediately before running ONNX.
    import numpy as np  # local import keeps module load light
    rgb_arr = np.asarray(rgb, dtype=np.float32)
    if float(rgb_arr.std()) < 4.0:
        return None, {
            "bg_removal_status": "NEEDS_RETAKE",
            "bg_removal_model": None,
            "original_size": orig_size,
            "retake_reason": "blank_or_uniform_image",
        }

    chosen_model = primary_model
    remove_fn, sess = _get_rembg_session(primary_model)
    cut = remove_fn(rgb, session=sess, post_process_mask=True).convert("RGBA")
    quality = _evaluate_cutout_quality(cut)

    if fallback_model and fallback_model != primary_model and (
        quality["fg_pct"] < 10.0 or quality["fg_pct"] > 82.0 or quality["border_pct"] > 30.0
    ):
        fb_remove, fb_sess = _get_rembg_session(fallback_model)
        fb_cut = fb_remove(rgb, session=fb_sess, post_process_mask=True).convert("RGBA")
        fb_q = _evaluate_cutout_quality(fb_cut)
        if fb_q["retake_reason"] is None and (
            quality["retake_reason"] is not None
            or (fb_q["border_pct"] + 10.0 < quality["border_pct"] and fb_q["fg_pct"] >= 12.0)
        ):
            cut, quality, chosen_model = fb_cut, fb_q, fallback_model

    cut, comp_meta = _cleanup_stray_alpha_blobs(cut)
    quality = _evaluate_cutout_quality(cut)

    if quality["retake_reason"] is not None:
        return None, {
            "bg_removal_status": "NEEDS_RETAKE",
            "bg_removal_model": chosen_model,
            "original_size": orig_size,
            **quality,
            **comp_meta,
        }

    alpha = cut.split()[-1]
    bbox = alpha.point(lambda a: 255 if a > 20 else 0).getbbox()
    if not bbox:
        return None, {
            "bg_removal_status": "NEEDS_RETAKE",
            "bg_removal_model": chosen_model,
            "retake_reason": "empty_alpha_mask",
        }

    cropped = cut.crop(bbox)
    pad = max(0.04, min(0.18, float(padding_pct)))
    inner = max(64, int(round(size * (1.0 - 2.0 * pad))))
    cropped.thumbnail((inner, inner), Image.Resampling.LANCZOS)
    px = (size - cropped.width) // 2
    py = (size - cropped.height) // 2

    if add_shadow:
        canvas = _add_subtle_contact_shadow(size, cropped, px, py)
    else:
        canvas = Image.new("RGBA", (size, size), (0, 0, 0, 0))
        canvas.paste(cropped, (px, py), cropped)

    buf = io.BytesIO()
    fmt = output_format.upper()
    if fmt == "WEBP":
        canvas.save(buf, format="WEBP", quality=90, method=4)
    else:
        canvas.save(buf, format="PNG", optimize=True)
    out_bytes = buf.getvalue()
    return out_bytes, {
        "bg_removal_status": "PROCESSED",
        "bg_removal_model": chosen_model,
        "transparent": True,
        "shadow_added": bool(add_shadow),
        "output_format": fmt,
        "output_bytes": len(out_bytes),
        "original_size": orig_size,
        "trimmed_bbox": list(bbox),
        **quality,
        **comp_meta,
    }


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
    transparent: bool = False,
    size: int = 512,
    padding_pct: float = 0.10,
    quality: int = 88,
    min_dim: int = 120,
) -> Tuple[bytes, Dict[str, Any]]:
    """
    Runs the full local studio pipeline:
      1. Optional local `rembg` background removal -> alpha tight bbox trim.
      2. Fallback (if `rembg` missing or disabled): pure-Pillow near-white trim.
      3. Center onto 512x512 square (transparent RGBA if transparent=True and cutout succeeded,
         else pure #FFFFFF RGB) with exact padding.
      4. Subtle brightness/contrast/unsharp mask polish (preserving alpha channel when RGBA).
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
    is_transparent_out = False
    rgba_cut: Optional[Image.Image] = None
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
                    if transparent:
                        rgba_cut = rgba
                        is_transparent_out = True
                        rembg_used = True
                        mode_note = "rembg_u2net_rgba"
                    else:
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

    pad = max(0.0, min(0.25, float(padding_pct)))
    inner = max(64, int(round(size * (1.0 - 2.0 * pad))))

    if is_transparent_out and rgba_cut is not None:
        r_ch, g_ch, b_ch, a_ch = rgba_cut.split()
        fg = Image.merge("RGB", (r_ch, g_ch, b_ch))
        fg = ImageEnhance.Brightness(fg).enhance(1.02)
        fg = ImageEnhance.Contrast(fg).enhance(1.04)
        fg = fg.filter(ImageFilter.UnsharpMask(radius=0.8, percent=45, threshold=3))
        rgba_polished = Image.merge("RGBA", (*fg.split(), a_ch))
        rgba_polished.thumbnail((inner, inner), Image.Resampling.LANCZOS)
        canvas = Image.new("RGBA", (size, size), (0, 0, 0, 0))
        canvas.paste(rgba_polished, ((size - rgba_polished.width) // 2, (size - rgba_polished.height) // 2), rgba_polished)
    else:
        # Subtle safe studio polish on opaque #FFFFFF canvas
        rgb = ImageEnhance.Brightness(rgb).enhance(1.02)
        rgb = ImageEnhance.Contrast(rgb).enhance(1.05)
        rgb.thumbnail((inner, inner), Image.Resampling.LANCZOS)
        rgb = rgb.filter(ImageFilter.UnsharpMask(radius=0.8, percent=55, threshold=3))
        canvas = Image.new("RGB", (size, size), (255, 255, 255))
        canvas.paste(rgb, ((size - rgb.width) // 2, (size - rgb.height) // 2))

    out_buf = io.BytesIO()
    canvas.save(out_buf, format="WEBP", quality=max(70, min(95, int(quality))), method=4)
    webp_bytes = out_buf.getvalue()
    meta = {
        "rembg_used": rembg_used,
        "transparent": is_transparent_out,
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
        mode_badge = "rembg Cutout (RGBA)" if meta.get("transparent") else ("rembg Cutout" if meta.get("rembg_used") else "Pillow Trim")
        badge_cls = "badge-rembg" if meta.get("rembg_used") else "badge-pillow"
        preview_bg = html.escape(str(item.get("preview_bg") or "#F4F1EA"))
        before_html = '<div class="empty">No prior image</div>'
        if item.get("before_bytes"):
            try:
                b_thumb = _make_preview_thumb_jpeg(item["before_bytes"])
                before_html = f'<img src="{_to_data_uri(b_thumb, "image/jpeg")}" alt="before" />'
            except Exception:
                before_html = '<div class="empty">Preview unavailable</div>'
        after_html = '<div class="empty">Failed</div>'
        tinted_html = ''
        if item.get("after_bytes"):
            data_uri = _to_data_uri(item["after_bytes"], "image/webp")
            after_html = f'<img src="{data_uri}" alt="after" />'
            if meta.get("transparent"):
                tinted_html = f'<figure><div class="tile" style="background:{preview_bg};border-color:#a7d7b8;"><img src="{data_uri}" alt="tinted" /></div><figcaption>On App Tint ({preview_bg})</figcaption></figure>'
        src_link = (
            f'<a href="{html.escape(source_url)}" target="_blank" rel="noreferrer">Source</a>'
            if source_url.startswith(("https://", "http://"))
            else html.escape(source_url)
        )
        size_kb = round(int(meta.get("output_bytes") or len(item.get("after_bytes") or b"")) / 1024, 1)
        pair_cls = "pair pair-3" if tinted_html else "pair"
        after_caption = f"Cutout RGBA ({size_kb} KB)" if meta.get("transparent") else f"After 512×512 #FFF ({size_kb} KB)"
        after_tile_cls = "tile tile-checker" if meta.get("transparent") else "tile tile-after"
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
              <div class="{pair_cls}">
                <figure><div class="tile tile-before">{before_html}</div><figcaption>Before ({html.escape(str(meta.get("original_size") or ""))})</figcaption></figure>
                <figure><div class="{after_tile_cls}">{after_html}</div><figcaption>{after_caption}</figcaption></figure>
                {tinted_html}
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
  .grid {{ display: grid; grid-template-columns: repeat(auto-fill, minmax(460px, 1fr)); gap: 16px; }}
  .card {{ background: #fff; border: 1px solid #cce3d3; border-radius: 16px; padding: 14px; box-shadow: 0 1px 4px rgba(0,0,0,.04); }}
  header {{ display: flex; justify-content: space-between; align-items: start; gap: 8px; margin-bottom: 10px; }}
  h3 {{ margin: 0; font-size: 14px; }}
  .sub {{ margin: 2px 0 0; font-size: 11px; color: #547262; }}
  .badge {{ font-size: 10px; font-weight: 700; padding: 3px 8px; border-radius: 999px; white-space: nowrap; }}
  .badge-rembg {{ background: #d1fae5; color: #065f46; }}
  .badge-pillow {{ background: #fef3c7; color: #92400e; }}
  .pair {{ display: grid; grid-template-columns: 1fr 1fr; gap: 10px; }}
  .pair-3 {{ grid-template-columns: 1fr 1fr 1fr; }}
  figure {{ margin: 0; }}
  .tile {{ aspect-ratio: 1 / 1; border-radius: 12px; display: flex; align-items: center; justify-content: center; overflow: hidden; border: 1px solid #e2ece5; padding: 6px; box-sizing: border-box; }}
  .tile-before {{ background: #f3f6f4; padding: 0; }}
  .tile-after {{ background: #ffffff; border-color: #a7d7b8; }}
  .tile-checker {{ background-image: linear-gradient(45deg, #e5e7eb 25%, transparent 25%), linear-gradient(-45deg, #e5e7eb 25%, transparent 25%), linear-gradient(45deg, transparent 75%, #e5e7eb 75%), linear-gradient(-45deg, transparent 75%, #e5e7eb 75%); background-size: 16px 16px; background-position: 0 0, 0 8px, 8px -8px, -8px 0; background-color: #fff; border-color: #a7d7b8; }}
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
