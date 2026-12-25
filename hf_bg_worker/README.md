---
title: Gaobazar Bg Worker
emoji: 🏆
colorFrom: indigo
colorTo: blue
sdk: docker
app_port: 7860
pinned: false
---

# Gaobazar Zero-Chop Background Worker

Isolated FastAPI + Docker worker for Apna GaonBazaar product images (runs outside the 512 MB Render Free API).

## Pipeline
1. **Tier 1 (`u2net`, ₹0 unlimited):** Default for clean uploads with full 4-sided separation.
2. **Tier 2a (`Photoroom` via `PHOTOROOM_API_KEY`):** Triggered only when `u2net` fails the Zero-Chop gate (optional waterfall supports `REMOVE_BG_API_KEY`, `CLIPDROP_API_KEY`, and dedicated `IMAGE_EDIT_GEMINI_API_KEY`).
3. **Tier 2b (`TIER2_ENHANCED`, ₹0 Pillow fallback):** Never chops or blocks vendor uploads if an API fails or runs out of quota.

## Endpoints
- `GET /health` — liveness & boolean provider status (`never leaks keys`).
- `POST /process` — authenticated with `X-Image-Worker-Secret` (`hmac.compare_digest`). Never overwrites `_orig.jpg`.
