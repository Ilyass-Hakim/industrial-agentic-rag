FROM python:3.13-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    MCP_HOST=0.0.0.0

WORKDIR /app/mcp_server

COPY requirements.txt .
RUN pip install -r requirements.txt

RUN useradd --create-home --uid 1000 app \
 && mkdir -p data \
 && chown -R app /app

COPY --chown=app . .

USER app
EXPOSE 8001
CMD ["python", "server.py"]
