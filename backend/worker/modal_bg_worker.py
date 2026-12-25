"""
Modal serverless FastAPI worker for Apna GaonBazaar Zero-Chop image pipeline.

Pipeline:
  1. Tier 1: u2net (Rs 0 unlimited, default for clean uploads with 4-sided separation)
  2. Tier 2a: Photoroom (PHOTOROOM_API_KEY, border-safe gate for messy vendor photos)
  3. Tier 2b: TIER2_ENHANCED (Rs 0 Pillow fallback — 0% packet loss, never blocks)

Deploy (after creating Modal secret `gaobazar-bg-secrets`):
    modal deploy backend/worker/modal_bg_worker.py

Note: This file runs exclusively on Modal. Never add rembg, onnxruntime, or modal
to Render's backend/requirements.txt.
"""
from __future__ import annotations

from pathlib import Path
import sys

import modal

_HERE = Path(__file__).resolve().parent
_SCRIPTS_DIR = _HERE.parent / "scripts"

app = modal.App("gaobazar-bg-worker")

image = (
    modal.Image.debian_slim(python_version="3.11")
    .apt_install("libgl1", "libglib2.0-0")
    .pip_install(
        "fastapi>=0.115.0",
        "httpx>=0.28.1",
        "pillow>=11.1.0",
        "numpy>=1.26.4",
        "rembg[cpu]>=2.0.59",
        "onnxruntime>=1.19.0",
    )
    .env(
        {
            "U2NET_HOME": "/root/.u2net",
            "NUMBA_CACHE_DIR": "/tmp/numba",
            "WORKER_APPLY_UPLOAD": "true",
            "PYTHONPATH": "/app",
        }
    )
    .run_commands(
        "mkdir -p /app/scripts /tmp/numba",
        "touch /app/scripts/__init__.py",
        'python -c "import rembg; rembg.new_session(\'u2net\', providers=[\'CPUExecutionProvider\'])"',
    )
    .add_local_file(_SCRIPTS_DIR / "studio_image_utils.py", "/app/scripts/studio_image_utils.py")
    .add_local_file(_SCRIPTS_DIR / "bg_removal_worker.py", "/app/scripts/bg_removal_worker.py")
)


@app.function(
    image=image,
    memory=2048,
    timeout=120,
    scaledown_window=60,
    secrets=[modal.Secret.from_name("custom-secret")],
)
@modal.asgi_app()
def fastapi_app():
    if "/app" not in sys.path:
        sys.path.insert(0, "/app")
    from scripts.bg_removal_worker import app as worker_fastapi_app

    return worker_fastapi_app
