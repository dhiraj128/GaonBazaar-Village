# Apna GaonBazaar — Zero-Chop Two-Tier Image Worker (Hugging Face Space, Free 16 GB RAM, Rs 0/mo)
# Build from repository root:
#   docker build -f backend/worker/Dockerfile -t gaonbazaar-zero-chop-worker .
# Or copy backend/scripts/{bg_removal_worker.py,studio_image_utils.py} + backend/worker/{Dockerfile,requirements.txt}
# into a Docker Hugging Face Space (sdk: docker, app_port: 7860).

FROM python:3.11-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    U2NET_HOME=/home/user/.u2net \
    NUMBA_CACHE_DIR=/tmp/numba_cache \
    WORKER_APPLY_UPLOAD=true

RUN useradd -m -u 1000 user && apt-get update && apt-get install -y --no-install-recommends \
    libglib2.0-0 libgl1 \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

COPY backend/worker/requirements.txt /app/requirements.txt
RUN pip install --no-cache-dir -r /app/requirements.txt

COPY backend/scripts/studio_image_utils.py /app/scripts/studio_image_utils.py
COPY backend/scripts/bg_removal_worker.py /app/scripts/bg_removal_worker.py
RUN touch /app/scripts/__init__.py && chown -R user:user /app /home/user

USER user

# Pre-download u2net ONNX model during build so first live vendor upload runs in <1 second
RUN python -c "import rembg; rembg.new_session('u2net', providers=['CPUExecutionProvider'])"

EXPOSE 7860

CMD ["uvicorn", "scripts.bg_removal_worker:app", "--host", "0.0.0.0", "--port", "7860"]
