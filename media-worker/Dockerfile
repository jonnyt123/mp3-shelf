FROM python:3.13-slim
RUN apt-get update && apt-get install -y --no-install-recommends ffmpeg \
    && rm -rf /var/lib/apt/lists/* \
    && groupadd -g 10001 shelf && useradd -u 10001 -g 10001 --no-create-home shelf \
    && mkdir -p /data /assets /app && chown 10001:10001 /data
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY media_worker.py service.py stage_asset.py worker_policy.py download_auth.py manager_support.py benchmark_worker.py test_media_worker.py test_service.py test_stage_asset.py test_worker_policy.py test_download_auth.py test_manager_support.py ./
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 SHELF_WORKER_DATA=/data SHELF_WORKER_ASSETS=/assets SHELF_WORKER_BIND=0.0.0.0 SHELF_WORKER_PORT=8765
USER 10001:10001
EXPOSE 8765
CMD ["python", "service.py"]
