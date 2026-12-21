FROM python:3.13-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

WORKDIR /app/backend

# CPU build of PyTorch: the retrieval models run on CPU and Ollama keeps the GPU on the host.
COPY requirements.txt .
RUN pip install --index-url https://download.pytorch.org/whl/cpu "torch>=2.14,<2.15" \
 && pip install -r requirements.txt

RUN useradd --create-home --uid 1000 app \
 && mkdir -p /app/state /app/mlruns /home/app/.cache/huggingface \
 && chown -R app /app /home/app/.cache

COPY --chown=app . .

USER app
EXPOSE 8000
CMD ["uvicorn", "api:app", "--host", "0.0.0.0", "--port", "8000"]
