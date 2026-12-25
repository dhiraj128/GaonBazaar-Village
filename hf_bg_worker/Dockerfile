FROM python:3.11-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    U2NET_HOME=/tmp/.u2net \
    NUMBA_CACHE_DIR=/tmp/numba \
    WORKER_APPLY_UPLOAD=true

RUN apt-get update && apt-get install -y --no-install-recommends \
    libgl1 \
    libglib2.0-0 \
    && rm -rf /var/lib/apt/lists/* \
    && useradd -m -u 1000 user \
    && mkdir -p /tmp/.u2net /tmp/numba /app/scripts \
    && chown -R user:user /tmp/.u2net /tmp/numba /app

WORKDIR /app

COPY requirements.txt /app/requirements.txt
RUN pip install --no-cache-dir -r /app/requirements.txt

COPY --chown=user:user scripts/ /app/scripts/

USER user

# Pre-download u2net ONNX weights during build as non-root UID 1000 so first live upload is fast.
RUN python -c "import rembg; rembg.new_session('u2net', providers=['CPUExecutionProvider'])"

EXPOSE 7860

CMD ["uvicorn", "scripts.bg_removal_worker:app", "--host", "0.0.0.0", "--port", "7860"]
