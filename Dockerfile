# Google Cloud Run image: the web app and the API in one service (your live
# link, and the voice/AI server that keyless copies borrow via CLOUD_AI_URL).
# Local/judge use does NOT need this file: run `docker compose up --build`.
# Deploy steps: docs/DEPLOY_CLOUD_RUN.md

FROM ghcr.io/cirruslabs/flutter:3.44.0 AS web
WORKDIR /app
COPY flutter_app/pubspec.yaml flutter_app/pubspec.lock ./
RUN flutter pub get
COPY flutter_app/ .
RUN flutter build web --release --no-wasm-dry-run

FROM python:3.12-slim
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 WEB_DIR=/srv/web
WORKDIR /srv
COPY backend/requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY backend/app ./app
COPY --from=web /app/build/web ./web
# Cloud Run sets PORT.
CMD ["sh", "-c", "uvicorn app.main:app --host 0.0.0.0 --port ${PORT:-8080}"]
