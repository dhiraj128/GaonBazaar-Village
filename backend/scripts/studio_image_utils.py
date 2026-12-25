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
import json
import os
import sys
import tempfile
import threading
from datetime import datetime, timezone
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


def _convex_hull_area(points: List[Tuple[int, int]]) -> float:
    """Computes exact 2D convex hull area via Andrew's monotone chain (pure Python, zero cv2/scipy)."""
    pts = sorted(set(points))
    if len(pts) <= 2:
        return 0.0

    def cross(o: Tuple[int, int], a: Tuple[int, int], b: Tuple[int, int]) -> int:
        return (a[0] - o[0]) * (b[1] - o[1]) - (a[1] - o[1]) * (b[0] - o[0])

    lower: List[Tuple[int, int]] = []
    for p in pts:
        while len(lower) >= 2 and cross(lower[-2], lower[-1], p) <= 0:
            lower.pop()
        lower.append(p)
    upper: List[Tuple[int, int]] = []
    for p in reversed(pts):
        while len(upper) >= 2 and cross(upper[-2], upper[-1], p) <= 0:
            upper.pop()
        upper.append(p)
    hull = lower[:-1] + upper[:-1]
    if len(hull) < 3:
        return 0.0
    area2 = 0
    n = len(hull)
    for i in range(n):
        x1, y1 = hull[i]
        x2, y2 = hull[(i + 1) % n]
        area2 += x1 * y2 - x2 * y1
    return abs(area2) / 2.0


def _binary_mask_solidity(binary_mask) -> float:
    """Returns foreground_area / convex_hull_area in [0.0, 1.0] on a downsampled binary mask."""
    import numpy as np

    h, w = binary_mask.shape
    scale = max(1, max(h, w) // 140)
    small = binary_mask[::scale, ::scale]
    fg_area = float(small.sum())
    if fg_area <= 4.0:
        return 0.0
    # Extreme points per row are mathematically guaranteed to contain the full convex hull.
    pts: List[Tuple[int, int]] = []
    ys = np.where(small.any(axis=1))[0]
    for y in ys:
        xs = np.where(small[y])[0]
        pts.append((int(xs[0]), int(y)))
        if xs[-1] != xs[0]:
            pts.append((int(xs[-1]), int(y)))
    hull_area = _convex_hull_area(pts)
    if hull_area <= 1.0:
        return 0.0
    return round(min(1.0, fg_area / hull_area), 3)


def evaluate_zero_chop_gate(rgba: Image.Image) -> Dict[str, Any]:
    """
    Strict Zero-Chop Integrity Gate before approving a Tier 1 transparent cutout (`TIER1_CUTOUT`).
    ONLY approves when the product is cleanly separated and 100% intact on all 4 sides.
    Computes:
      - fg_pct: foreground pixel coverage %
      - border_pct: perimeter touching % across all 4 sides combined
      - max_side_touch_pct: worst single-side border touching % (catches cropped packets & hands on one edge)
      - solidity: whole-mask foreground_area / convex_hull_area (catches half-erased concave bites)
      - min_component_solidity: lowest solidity among major kept components (supports 2-piece sets like box+tube)
    """
    import numpy as np

    arr = np.array(rgba)
    alpha = arr[..., 3]
    fg = alpha > 24
    h, w = fg.shape
    fg_pct = round(100.0 * float(fg.mean()), 1)

    top_pct = 100.0 * float(fg[0, :].mean())
    bot_pct = 100.0 * float(fg[h - 1, :].mean())
    left_pct = 100.0 * float(fg[:, 0].mean())
    right_pct = 100.0 * float(fg[:, w - 1].mean())
    border = np.concatenate([fg[0, :], fg[h - 1, :], fg[:, 0], fg[:, w - 1]])
    border_pct = round(100.0 * float(border.mean()), 1)
    max_side_touch_pct = round(max(top_pct, bot_pct, left_pct, right_pct), 1)
    side_touches = {
        "top": round(top_pct, 1),
        "bottom": round(bot_pct, 1),
        "left": round(left_pct, 1),
        "right": round(right_pct, 1),
    }

    solidity = _binary_mask_solidity(fg)

    # Check per-component solidity on major components (>= 15% of largest) so clean multi-piece
    # studio shots (e.g. Colgate box + tube side-by-side) pass while concave chewed packets fail.
    scale = max(1, max(h, w) // 140)
    small = fg[::scale, ::scale]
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

    min_comp_solidity = solidity
    major_components = 0
    if sizes:
        max_sz = max(sizes.values())
        comp_sols: List[float] = []
        for cid, csz in sizes.items():
            if csz >= max_sz * 0.15:
                major_components += 1
                comp_sols.append(_binary_mask_solidity(labels == cid))
        if comp_sols:
            min_comp_solidity = round(min(comp_sols), 3)

    fallback_reason: Optional[str] = None
    if fg_pct < 10.0:
        fallback_reason = "foreground_too_small_possible_erasure"
    elif fg_pct > 82.0:
        fallback_reason = "background_too_close_to_product"
    elif border_pct > 5.0:
        fallback_reason = "excessive_border_contact_possible_clip"
    elif max_side_touch_pct > 10.0:
        fallback_reason = "packet_or_hand_touching_frame_edge"
    elif major_components > 3:
        fallback_reason = "fragmented_mask_cluttered_scene"
    elif min_comp_solidity < 0.78:
        fallback_reason = "low_mask_solidity_possible_chop"

    return {
        "fg_pct": fg_pct,
        "border_pct": border_pct,
        "max_side_touch_pct": max_side_touch_pct,
        "side_touches": side_touches,
        "solidity": solidity,
        "min_component_solidity": min_comp_solidity,
        "major_components": major_components,
        "gate_passed": fallback_reason is None,
        "fallback_reason": fallback_reason,
        # Backward-compat alias for callers inspecting retake_reason
        "retake_reason": fallback_reason,
    }


def _evaluate_cutout_quality(rgba: Image.Image) -> Dict[str, Any]:
    """Backward-compatible wrapper around the strict Zero-Chop Integrity Gate."""
    return evaluate_zero_chop_gate(rgba)


def enhance_studio_safe_tier2(
    rgb: Image.Image,
    *,
    max_dim: int = 640,
    output_format: str = "WEBP",
    quality: int = 88,
) -> Tuple[bytes, str]:
    """
    Tier 2 — Zero-Chop Studio Safe Fallback (`TIER2_ENHANCED`).
    NEVER erases or crops a single product pixel:
      1. Gentle clamped gray-world auto white-balance (blended 45% so brand colors stay authentic).
      2. Subtle brightness/contrast/color normalization + mild unsharp-mask clarity.
      3. Gentle outer-edge softening & calm subtle vignette so cluttered backgrounds recede while
         the entire center product stays razor-sharp and 100% uncut.
    """
    import numpy as np
    from PIL import ImageDraw

    img = rgb.copy().convert("RGB")
    img.thumbnail((max_dim, max_dim), Image.Resampling.LANCZOS)
    w, h = img.size

    # 1. Gentle clamped auto white-balance (never shifts vivid red/orange snack packets off-brand)
    arr = np.asarray(img, dtype=np.float32)
    means = arr.mean(axis=(0, 1))
    gray = float(means.mean())
    if gray > 15.0:
        gains = np.clip(gray / np.maximum(means, 1.0), 0.92, 1.08)
        balanced = np.clip(arr * gains, 0, 255)
        arr = arr * 0.55 + balanced * 0.45
    img = Image.fromarray(arr.astype(np.uint8), "RGB")

    # 2. Gentle brightness/contrast/saturation + mild unsharp mask
    auto_c = ImageOps.autocontrast(img, cutoff=0.5)
    img = Image.blend(img, auto_c, alpha=0.30)
    img = ImageEnhance.Brightness(img).enhance(1.03)
    img = ImageEnhance.Contrast(img).enhance(1.06)
    img = ImageEnhance.Color(img).enhance(1.04)
    img = img.filter(ImageFilter.UnsharpMask(radius=0.9, percent=48, threshold=3))

    # 3. Subtle outer edge softening & gentle vignette (center 76% stays 100% sharp & unaltered)
    blur_r = max(4.0, min(w, h) * 0.018)
    blurred = img.filter(ImageFilter.GaussianBlur(radius=blur_r))
    # Build smooth rounded-rectangle focus mask (255 = sharp center, 0 = calm softened outer ring)
    mask = Image.new("L", (w, h), 0)
    mx, my = int(w * 0.07), int(h * 0.07)
    rad = max(12, int(min(w, h) * 0.14))
    ImageDraw.Draw(mask).rounded_rectangle([mx, my, max(mx + 2, w - mx), max(my + 2, h - my)], radius=rad, fill=255)
    mask = mask.filter(ImageFilter.GaussianBlur(radius=max(10.0, min(w, h) * 0.065)))

    # Keep outer ring slightly softer (50% blur blend) + calm ~7% edge softening vignette
    soft_edge = Image.blend(img, blurred, alpha=0.52)
    soft_edge = ImageEnhance.Brightness(soft_edge).enhance(0.94)
    final_img = Image.composite(img, soft_edge, mask)

    buf = io.BytesIO()
    fmt = output_format.upper()
    if fmt == "JPG" or fmt == "JPEG":
        final_img.save(buf, format="JPEG", quality=quality, optimize=True)
        return buf.getvalue(), "jpg"
    final_img.save(buf, format="WEBP", quality=quality, method=4)
    return buf.getvalue(), "webp"


_GEMINI_DAILY_LOCK = threading.Lock()
_DEFAULT_GEMINI_EDIT_MODEL = "gemini-3.1-flash-lite-image"
_GEMINI_REPAIR_PROMPT = (
    "Remove all human hands, fingers, shoes, feet, floors, shelves, tables, walls, and shop clutter completely. "
    "Place ONLY the exact original product packet centered on a pure solid flat #FFFFFF white studio background "
    "with generous white margin on all four sides. "
    "Keep the exact original product shape, colors, brand name, logo, printed text, weight label, and graphics "
    "100% unchanged and legible. Do not invent a different product, do not alter any text or logo, and do not crop any corner."
)


def _gemini_usage_state_path() -> Path:
    custom = (os.getenv("GEMINI_IMAGE_EDIT_STATE_FILE") or "").strip()
    if custom:
        return Path(custom)
    return Path(tempfile.gettempdir()) / "gb_gemini_image_edit_daily_cap.json"


def _get_gemini_daily_cap() -> int:
    raw = (os.getenv("MAX_GEMINI_IMAGE_EDITS_PER_DAY") or "20").strip()
    try:
        return max(0, int(raw))
    except ValueError:
        return 20


def _read_gemini_daily_count_unlocked(today_utc: str) -> int:
    path = _gemini_usage_state_path()
    try:
        if path.is_file():
            data = json.loads(path.read_text(encoding="utf-8"))
            if data.get("date_utc") == today_utc:
                return int(data.get("count") or 0)
    except Exception:
        pass
    return 0


def _try_reserve_gemini_edit_slot() -> Tuple[bool, int, int, Optional[str]]:
    """Atomically checks & reserves 1 daily Gemini image-edit slot under MAX_GEMINI_IMAGE_EDITS_PER_DAY."""
    cap = _get_gemini_daily_cap()
    today_utc = datetime.now(timezone.utc).strftime("%Y-%m-%d")
    with _GEMINI_DAILY_LOCK:
        cur = _read_gemini_daily_count_unlocked(today_utc)
        if cap <= 0 or cur >= cap:
            return False, cur, cap, "gemini_daily_cap_reached"
        next_count = cur + 1
        path = _gemini_usage_state_path()
        try:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(
                json.dumps({"date_utc": today_utc, "count": next_count, "cap": cap}),
                encoding="utf-8",
            )
        except Exception:
            # Never overspend if state file cannot be persisted cleanly.
            return False, cur, cap, "gemini_cap_state_write_failed"
        return True, next_count, cap, None


def _extract_gemini_image_bytes(resp_json: Dict[str, Any]) -> Optional[bytes]:
    """Extracts base64 image bytes from Gemini Interactions API response (steps[].content[] or outputs[])."""
    # Standard Interactions API schema: steps -> model_output -> content[] -> type="image"
    for step in resp_json.get("steps") or []:
        if not isinstance(step, dict):
            continue
        if step.get("type") not in ("model_output", None):
            continue
        for item in step.get("content") or []:
            if isinstance(item, dict) and item.get("type") == "image" and item.get("data"):
                return base64.b64decode(item["data"])
    # Alternate/legacy outputs[] shape
    for item in resp_json.get("outputs") or []:
        if isinstance(item, dict) and item.get("type") == "image" and item.get("data"):
            return base64.b64decode(item["data"])
    return None


def repair_messy_photo_with_gemini(
    rgb: Image.Image,
    *,
    timeout_s: float = 45.0,
) -> Tuple[Optional[Image.Image], Dict[str, Any]]:
    """
    Hybrid Tier 2a messy-photo repair via Gemini Image Editing REST API (`httpx`, no SDK bloat).
    STRICTLY reads dedicated `IMAGE_EDIT_GEMINI_API_KEY` — NEVER reads `GEMINI_API_KEY` or Bolo keys.
    Enforces hard daily safety cap `MAX_GEMINI_IMAGE_EDITS_PER_DAY` (default 20).
    Returns `(cleaned_white_bg_rgb | None, metadata)`.
    """
    api_key = (os.getenv("IMAGE_EDIT_GEMINI_API_KEY") or "").strip()
    model = (os.getenv("IMAGE_EDIT_GEMINI_MODEL") or _DEFAULT_GEMINI_EDIT_MODEL).strip() or _DEFAULT_GEMINI_EDIT_MODEL
    cap = _get_gemini_daily_cap()
    if not api_key:
        return None, {
            "gemini_used": False,
            "gemini_model": model,
            "gemini_daily_cap": cap,
            "gemini_reason": "image_edit_gemini_api_key_not_set",
        }

    ok_slot, used_today, cap, cap_err = _try_reserve_gemini_edit_slot()
    if not ok_slot:
        return None, {
            "gemini_used": False,
            "gemini_model": model,
            "gemini_edits_today": used_today,
            "gemini_daily_cap": cap,
            "gemini_reason": cap_err or "gemini_daily_cap_reached",
        }

    import httpx

    work_img = rgb.copy().convert("RGB")
    work_img.thumbnail((1024, 1024), Image.Resampling.LANCZOS)
    buf = io.BytesIO()
    work_img.save(buf, format="JPEG", quality=92)
    img_b64 = base64.b64encode(buf.getvalue()).decode("ascii")

    payload = {
        "model": model,
        "store": False,
        "input": [
            {"type": "text", "text": _GEMINI_REPAIR_PROMPT},
            {"type": "image", "mime_type": "image/jpeg", "data": img_b64},
        ],
        "response_modalities": ["image"],
        "response_format": {
            "type": "image",
            "aspect_ratio": "1:1",
            "image_size": "1K",
        },
    }

    try:
        with httpx.Client(timeout=timeout_s) as client:
            resp = client.post(
                "https://generativelanguage.googleapis.com/v1beta/interactions",
                headers={
                    "x-goog-api-key": api_key,
                    "Content-Type": "application/json",
                },
                json=payload,
            )
        if resp.status_code != 200:
            return None, {
                "gemini_used": True,
                "gemini_model": model,
                "gemini_edits_today": used_today,
                "gemini_daily_cap": cap,
                "gemini_reason": f"gemini_http_{resp.status_code}",
            }
        out_bytes = _extract_gemini_image_bytes(resp.json())
        if not out_bytes:
            return None, {
                "gemini_used": True,
                "gemini_model": model,
                "gemini_edits_today": used_today,
                "gemini_daily_cap": cap,
                "gemini_reason": "gemini_empty_image_response",
            }
        with Image.open(io.BytesIO(out_bytes)) as gem_im:
            cleaned = gem_im.convert("RGB")
        return cleaned, {
            "gemini_used": True,
            "gemini_model": model,
            "gemini_edits_today": used_today,
            "gemini_daily_cap": cap,
            "gemini_reason": None,
        }
    except Exception as exc:
        return None, {
            "gemini_used": True,
            "gemini_model": model,
            "gemini_edits_today": used_today,
            "gemini_daily_cap": cap,
            "gemini_reason": f"gemini_error:{exc.__class__.__name__}",
        }


def _render_cutout_bytes(
    cut_rgba: Image.Image,
    *,
    size: int,
    padding_pct: float,
    add_shadow: bool,
    tier1_format: str,
) -> Tuple[Optional[bytes], Optional[str], Optional[List[int]]]:
    alpha = cut_rgba.split()[-1]
    bbox = alpha.point(lambda a: 255 if a > 40 else 0).getbbox()
    if not bbox:
        return None, None, None
    cropped = cut_rgba.crop(bbox)
    cw, ch = cropped.size
    if cw <= 0 or ch <= 0:
        return None, None, None
    pad = max(0.05, min(0.18, float(padding_pct)))
    inner = max(64, int(round(size * (1.0 - 2.0 * pad))))
    # Scale BOTH up and down proportionally so small cutouts (e.g. padded vendor photos)
    # fill ~82% of the canvas with ~9% clean margin on all sides (never clipped).
    scale = inner / float(max(cw, ch))
    new_w = max(1, min(inner, int(round(cw * scale))))
    new_h = max(1, min(inner, int(round(ch * scale))))
    cropped = cropped.resize((new_w, new_h), Image.Resampling.LANCZOS)
    px = (size - new_w) // 2
    py = (size - new_h) // 2
    canvas = _add_subtle_contact_shadow(size, cropped, px, py) if add_shadow else Image.new("RGBA", (size, size), (0, 0, 0, 0))
    if not add_shadow:
        canvas.paste(cropped, (px, py), cropped)
    buf = io.BytesIO()
    fmt = tier1_format.upper()
    if fmt == "WEBP":
        canvas.save(buf, format="WEBP", quality=90, method=4)
        ext = "webp"
    else:
        canvas.save(buf, format="PNG", optimize=True)
        ext = "png"
    return buf.getvalue(), ext, list(bbox)


def _call_removebg_api(jpg_bytes: bytes, api_key: str, timeout_s: float = 20.0) -> Tuple[Optional[Image.Image], Optional[str]]:
    import httpx

    try:
        with httpx.Client(timeout=timeout_s) as client:
            resp = client.post(
                "https://api.remove.bg/v1.0/removebg",
                headers={"X-Api-Key": api_key},
                files={"image_file": ("product.jpg", jpg_bytes, "image/jpeg")},
                data={"size": "preview", "format": "png", "type": "product"},
            )
        if resp.status_code in (402, 403, 429):
            return None, f"remove_bg_quota_or_error:http_{resp.status_code}"
        if resp.status_code != 200 or not resp.content:
            return None, f"remove_bg_quota_or_error:http_{resp.status_code}"
        with Image.open(io.BytesIO(resp.content)) as im:
            return im.convert("RGBA"), None
    except Exception as exc:
        return None, f"remove_bg_quota_or_error:{exc.__class__.__name__}"


def _call_clipdrop_api(jpg_bytes: bytes, api_key: str, timeout_s: float = 20.0) -> Tuple[Optional[Image.Image], Optional[str]]:
    import httpx

    try:
        with httpx.Client(timeout=timeout_s) as client:
            resp = client.post(
                "https://clipdrop-api.co/remove-background/v1",
                headers={"x-api-key": api_key},
                files={"image_file": ("product.jpg", jpg_bytes, "image/jpeg")},
            )
        if resp.status_code in (402, 403, 429):
            return None, f"clipdrop_quota_or_error:http_{resp.status_code}"
        if resp.status_code != 200 or not resp.content:
            return None, f"clipdrop_quota_or_error:http_{resp.status_code}"
        with Image.open(io.BytesIO(resp.content)) as im:
            return im.convert("RGBA"), None
    except Exception as exc:
        return None, f"clipdrop_quota_or_error:{exc.__class__.__name__}"


def _call_photoroom_api(jpg_bytes: bytes, api_key: str, timeout_s: float = 20.0) -> Tuple[Optional[Image.Image], Optional[str]]:
    import httpx

    try:
        with httpx.Client(timeout=timeout_s) as client:
            resp = client.post(
                "https://sdk.photoroom.com/v1/segment",
                headers={"x-api-key": api_key},
                files={"image_file": ("product.jpg", jpg_bytes, "image/jpeg")},
                data={"format": "png"},
            )
        if resp.status_code in (402, 403, 429):
            return None, f"photoroom_quota_or_error:http_{resp.status_code}"
        if resp.status_code != 200 or not resp.content:
            return None, f"photoroom_quota_or_error:http_{resp.status_code}"
        with Image.open(io.BytesIO(resp.content)) as im:
            return im.convert("RGBA"), None
    except Exception as exc:
        return None, f"photoroom_quota_or_error:{exc.__class__.__name__}"


def _passes_api_cutout_gate(gate: Dict[str, Any], provider: str = "") -> bool:
    """Zero-Chop Gate for external API PNG masks.
    Commercial Photoroom cutouts are NOT rejected solely for touching frame borders
    (real vendor photos naturally touch 1-2 edges); only reject broken/erased masks."""
    if provider == "photoroom":
        return (
            8.0 <= float(gate.get("fg_pct") or 0.0) <= 92.0
            and float(gate.get("min_component_solidity") or 0.0) >= 0.70
        )
    if gate.get("gate_passed"):
        return True
    return (
        10.0 <= float(gate.get("fg_pct") or 0.0) <= 88.0
        and float(gate.get("border_pct") or 100.0) <= 8.0
        and float(gate.get("min_component_solidity") or 0.0) >= 0.80
        and int(gate.get("major_components") or 99) <= 3
    )


def _run_free_api_waterfall(
    rgb: Image.Image,
    *,
    timeout_s: float = 20.0,
) -> Tuple[Optional[Image.Image], Optional[str], Optional[Dict[str, Any]], Dict[str, Any], List[Dict[str, Any]]]:
    """
    Ordered Rs-0 free-tier API fallback waterfall (lightweight httpx REST only, zero new SDKs):
      1. Remove.bg (`REMOVE_BG_API_KEY`)
      2. ClipDrop (`CLIPDROP_API_KEY`)
      3. Photoroom (`PHOTOROOM_API_KEY`)
    Every returned PNG mask must pass the Zero-Chop Integrity Gate before acceptance.
    """
    providers = [
        ("removebg", "REMOVE_BG_API_KEY", _call_removebg_api),
        ("clipdrop", "CLIPDROP_API_KEY", _call_clipdrop_api),
        ("photoroom", "PHOTOROOM_API_KEY", _call_photoroom_api),
    ]
    buf = io.BytesIO()
    work = rgb.copy().convert("RGB")
    work.thumbnail((1024, 1024), Image.Resampling.LANCZOS)
    work.save(buf, format="JPEG", quality=90)
    jpg_bytes = buf.getvalue()

    attempts: List[Dict[str, Any]] = []
    for name, env_var, fn in providers:
        key = (os.getenv(env_var) or "").strip()
        if not key:
            attempts.append({"provider": name, "status": "skipped", "reason": f"{env_var.lower()}_not_set"})
            continue
        rgba, err = fn(jpg_bytes, key, timeout_s=timeout_s)
        if err is not None or rgba is None:
            attempts.append({"provider": name, "status": "failed", "reason": err or f"{name}_quota_or_error"})
            continue
        rgba, comp_meta = _cleanup_stray_alpha_blobs(rgba)
        api_gate = evaluate_zero_chop_gate(rgba)
        if _passes_api_cutout_gate(api_gate, provider=name):
            attempts.append({"provider": name, "status": "accepted", "reason": None})
            return rgba, name, api_gate, comp_meta, attempts
        attempts.append({
            "provider": name,
            "status": "gate_rejected",
            "reason": api_gate.get("fallback_reason") or "zero_chop_gate_failed",
        })
    return None, None, None, {}, attempts


def process_zero_chop_image(
    raw_bytes: bytes,
    *,
    primary_model: str = "u2net",
    size: int = 512,
    padding_pct: float = 0.09,
    add_shadow: bool = True,
    tier1_format: str = "PNG",
    tier2_format: str = "WEBP",
    enable_gemini_repair: bool = True,
) -> Tuple[Optional[bytes], Dict[str, Any]]:
    """
    Hybrid Zero-Chop Product Image Pipeline:
      - TIER1_CUTOUT (Rs 0): EXIF orient + letterbox-only white-bar trim + u2net + strict
        Zero-Chop Integrity Gate -> crisp transparent RGBA `_cutout.png`.
      - TIER2_GEMINI_REPAIR (messy photos ONLY, capped by MAX_GEMINI_IMAGE_EDITS_PER_DAY=20):
        Uses dedicated `IMAGE_EDIT_GEMINI_API_KEY` (never touches Bolo's `GEMINI_API_KEY`) to remove
        hands/shoes/floor/clutter onto pure white, then runs `u2net` -> transparent `_cutout.png`.
      - TIER2_ENHANCED (Rs 0 automatic safety net): Triggered when Gemini key is missing, daily cap
        is hit, API fails, or post-Gemini cutout check fails -> discards bad masks, enhances intact
        original as `_enhanced.webp` (0% packet damage, never blocks vendor uploads).
    """
    if not raw_bytes or len(raw_bytes) < 256:
        return None, {
            "bg_removal_status": "FAILED",
            "pipeline_tier": None,
            "retake_reason": "empty_or_tiny_image",
        }

    with Image.open(io.BytesIO(raw_bytes)) as src:
        orig_size = f"{src.size[0]}x{src.size[1]}"
        rgb = pretrim_white_canvas(ImageOps.exif_transpose(src).convert("RGB"))
        rgb.thumbnail((800, 800), Image.Resampling.LANCZOS)

    # Attempt Tier 1 (Rs 0 u2net) first for every upload.
    gate: Dict[str, Any] = {
        "gate_passed": False,
        "fallback_reason": "rembg_not_installed_in_worker",
    }
    chosen_tier1_cut: Optional[Image.Image] = None
    comp_meta: Dict[str, Any] = {}

    if is_rembg_available():
        try:
            remove_fn, sess = _get_rembg_session(primary_model)
            cut = remove_fn(rgb, session=sess, post_process_mask=True).convert("RGBA")
            cut, comp_meta = _cleanup_stray_alpha_blobs(cut)
            gate = evaluate_zero_chop_gate(cut)
            if gate["gate_passed"]:
                chosen_tier1_cut = cut
        except Exception as exc:
            gate = {
                "gate_passed": False,
                "fallback_reason": f"segmentation_error:{exc.__class__.__name__}",
            }

    # --- TIER 1 APPROVED: Clean Transparent Cutout (Rs 0) ---
    if chosen_tier1_cut is not None:
        out_bytes, ext, bbox = _render_cutout_bytes(
            chosen_tier1_cut, size=size, padding_pct=padding_pct, add_shadow=add_shadow, tier1_format=tier1_format
        )
        if out_bytes is not None and ext is not None:
            return out_bytes, {
                "bg_removal_status": "PROCESSED",
                "pipeline_tier": "TIER1_CUTOUT",
                "bg_removal_model": primary_model,
                "gemini_used": False,
                "output_ext": ext,
                "output_suffix": f"_cutout.{ext}",
                "transparent": True,
                "shadow_added": bool(add_shadow),
                "output_bytes": len(out_bytes),
                "original_size": orig_size,
                "trimmed_bbox": bbox,
                "integrity_gate": gate,
                **gate,
                **comp_meta,
            }
        gate = {"gate_passed": False, "fallback_reason": "empty_alpha_mask"}

    # --- TIER 2a: Multi-Provider Rs-0 Free API Waterfall (Remove.bg -> ClipDrop -> Photoroom) ---
    api_rgba, api_provider, api_gate, api_comp, provider_attempts = _run_free_api_waterfall(rgb)
    if api_rgba is not None and api_provider is not None:
        out_bytes, ext, bbox = _render_cutout_bytes(
            api_rgba, size=size, padding_pct=padding_pct, add_shadow=add_shadow, tier1_format=tier1_format
        )
        if out_bytes is not None and ext is not None:
            return out_bytes, {
                "bg_removal_status": "PROCESSED",
                "pipeline_tier": "TIER2_API_CUTOUT",
                "bg_removal_model": api_provider,
                "gemini_used": False,
                "output_ext": ext,
                "output_suffix": f"_cutout.{ext}",
                "transparent": True,
                "shadow_added": bool(add_shadow),
                "output_bytes": len(out_bytes),
                "original_size": orig_size,
                "trimmed_bbox": bbox,
                "integrity_gate": gate,
                "post_api_gate": api_gate,
                "provider_attempts": provider_attempts,
                "fallback_reason": gate.get("fallback_reason"),
                **(api_gate or {}),
                **api_comp,
            }

    # --- TIER 2b (Provider 4): Optional Gemini Messy-Photo Repair -> u2net Transparent Cutout ---
    gemini_meta: Dict[str, Any] = {"gemini_used": False, "gemini_reason": "disabled"}
    if enable_gemini_repair and is_rembg_available():
        gem_white_rgb, gemini_meta = repair_messy_photo_with_gemini(rgb)
        if gem_white_rgb is not None:
            try:
                remove_fn, sess = _get_rembg_session(primary_model)
                gem_cut = remove_fn(gem_white_rgb, session=sess, post_process_mask=True).convert("RGBA")
                gem_cut, gem_comp = _cleanup_stray_alpha_blobs(gem_cut)
                gem_gate = evaluate_zero_chop_gate(gem_cut)
                # After Gemini places the product cleanly on solid white, accept if intact (or very clean border).
                if gem_gate["gate_passed"] or (
                    10.0 <= gem_gate["fg_pct"] <= 88.0 and gem_gate["border_pct"] <= 8.0 and gem_gate["min_component_solidity"] >= 0.72
                ):
                    out_bytes, ext, bbox = _render_cutout_bytes(
                        gem_cut, size=size, padding_pct=padding_pct, add_shadow=add_shadow, tier1_format=tier1_format
                    )
                    if out_bytes is not None and ext is not None:
                        provider_attempts.append({"provider": "gemini", "status": "accepted", "reason": None})
                        return out_bytes, {
                            "bg_removal_status": "PROCESSED",
                            "pipeline_tier": "TIER2_GEMINI_REPAIR",
                            "bg_removal_model": f"gemini_edit:{gemini_meta.get('gemini_model')}+{primary_model}",
                            "output_ext": ext,
                            "output_suffix": f"_cutout.{ext}",
                            "transparent": True,
                            "shadow_added": bool(add_shadow),
                            "output_bytes": len(out_bytes),
                            "original_size": orig_size,
                            "trimmed_bbox": bbox,
                            "integrity_gate": gate,
                            "post_gemini_gate": gem_gate,
                            "provider_attempts": provider_attempts,
                            "fallback_reason": gate.get("fallback_reason"),
                            **gemini_meta,
                            **gem_comp,
                        }
                gemini_meta["gemini_reason"] = f"post_gemini_gate_failed:{gem_gate.get('fallback_reason')}"
            except Exception as exc:
                gemini_meta["gemini_reason"] = f"post_gemini_u2net_error:{exc.__class__.__name__}"
        provider_attempts.append({
            "provider": "gemini",
            "status": "skipped" if not gemini_meta.get("gemini_used") else "failed",
            "reason": gemini_meta.get("gemini_reason"),
        })

    # --- TIER 2c: Automatic Pillow Studio Safe Fallback (Rs 0 unlimited, 0% product loss) ---
    enh_bytes, enh_ext = enhance_studio_safe_tier2(rgb, max_dim=max(512, size), output_format=tier2_format)
    return enh_bytes, {
        "bg_removal_status": "PROCESSED",
        "pipeline_tier": "TIER2_ENHANCED",
        "bg_removal_model": "pillow_zero_chop_tier2",
        "output_ext": enh_ext,
        "output_suffix": f"_enhanced.{enh_ext}",
        "transparent": False,
        "shadow_added": False,
        "output_bytes": len(enh_bytes),
        "original_size": orig_size,
        "integrity_gate": gate,
        "provider_attempts": provider_attempts,
        "fallback_reason": gate.get("fallback_reason"),
        **gemini_meta,
        **{k: v for k, v in gate.items() if k not in ("retake_reason",)},
        **comp_meta,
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
    cw, ch = cropped.size
    if cw > 0 and ch > 0:
        scale = inner / float(max(cw, ch))
        cropped = cropped.resize(
            (max(1, min(inner, int(round(cw * scale)))), max(1, min(inner, int(round(ch * scale))))),
            Image.Resampling.LANCZOS,
        )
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
