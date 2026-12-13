FROM python:3.12-slim-bookworm

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    ENVIRONMENT=production \
    ALLOW_WATCH=false

WORKDIR /app
COPY backend/requirements-linux.lock /tmp/requirements.lock
RUN python -m pip install --no-cache-dir --only-binary=:all: --require-hashes -r /tmp/requirements.lock \
    && python -m pip check

COPY backend/*.py ./backend/
USER 10001:10001
CMD ["python", "-m", "backend.serve"]
