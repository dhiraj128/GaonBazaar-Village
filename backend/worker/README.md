# Apna GaonBazaar — Zero-Chop Image Worker (Rs 0 / month)

Isolated FastAPI wrapper around `backend/scripts/bg_removal_worker.py` running outside the 512 MB Render Free API (designed for a free **Hugging Face Space — Docker, 2 vCPU / 16 GB RAM, ₹0/month**).

## Endpoints
- `GET /health` — liveness check (`zero_chop_two_tier_v2`)
- `POST /process` — requires header `X-Image-Worker-Secret` matching `IMAGE_BG_WORKER_SECRET` (`hmac.compare_digest`). Downloads `source_url`, runs **Tier 1 (`u2net` + Zero-Chop Integrity Gate)** or **Tier 2 (Studio Safe Fallback `_enhanced.webp`)**, uploads output (never touching `_orig.jpg`), and posts result back to `POST /api/v1/internal/image-bg-result`.

## Required Space Secrets
- `IMAGE_BG_WORKER_SECRET` — strong random secret shared with Render API
- `SUPABASE_URL` — Supabase project URL
- `SUPABASE_SERVICE_ROLE_KEY` — service role key for `product-images` bucket
- `BACKEND_IMAGE_CALLBACK_URL` — `https://<your-render-service>.onrender.com/api/v1/internal/image-bg-result`

## Optional Multi-Provider ₹0 Fallback Waterfall (Messy Photos Only)
When Tier 1 (`u2net`) fails the Zero-Chop Integrity Gate, the worker tries any configured providers in order (skipping empty keys, quota errors 402/429/403, timeouts, or chopped masks):
1. `REMOVE_BG_API_KEY` — Remove.bg (`size=preview`, 50 free calls/month)
2. `CLIPDROP_API_KEY` — ClipDrop background removal API
3. `PHOTOROOM_API_KEY` — Photoroom `/v1/segment`
4. `IMAGE_EDIT_GEMINI_API_KEY` — **dedicated key exclusively for image editing** (never reuse Bolo's `GEMINI_API_KEY`), capped by `MAX_GEMINI_IMAGE_EDITS_PER_DAY` (default `20`), model `IMAGE_EDIT_GEMINI_MODEL` (default `gemini-3.1-flash-lite-image`)
5. Automatic Pillow `TIER2_ENHANCED` safety net (`_enhanced.webp`, ₹0 unlimited, 0% packet loss)

## Render API Env Vars
- `BG_WORKER_URL` — `https://<your-hf-space>.hf.space`
- `IMAGE_BG_WORKER_SECRET` — same shared secret
