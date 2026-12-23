FROM python:3.13-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

# Repo layout inside the image matches the local repo so config.py resolves
# the repo root as /srv/garmin-vitals (data/, .garmin_tokens/, .env).
WORKDIR /srv/garmin-vitals/backend

COPY backend/requirements.txt ./requirements.txt
RUN pip install --no-cache-dir -r requirements.txt

COPY backend/ ./

RUN mkdir -p /srv/garmin-vitals/data /srv/garmin-vitals/.garmin_tokens

EXPOSE 8000

CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000"]
