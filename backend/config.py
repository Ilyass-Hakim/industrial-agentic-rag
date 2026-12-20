"""Backend settings. Each value can be overridden with an environment variable."""

import os
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent
DATA_DIR = BASE_DIR / "data"
IMAGES_DIR = DATA_DIR / "images"
VISION_CACHE = DATA_DIR / "vision_cache.json"
PROMPTS_DIR = BASE_DIR / "prompts"

ASSISTANTS = ("safedoc", "maintidoc")
DESCRIBE_EVERY_PAGE = {"maintidoc"}
PROMPT_FILES = {"safedoc": "safedoc.v1.yaml", "maintidoc": "maintidoc.v1.yaml"}

QDRANT_URL = os.getenv("QDRANT_URL", "http://localhost:6333")

TEXT_MODEL = os.getenv("TEXT_MODEL", "BAAI/bge-m3")
TEXT_DIM = 1024
RERANK_MODEL = os.getenv("RERANK_MODEL", "BAAI/bge-reranker-v2-m3")
CLIP_IMAGE_MODEL = os.getenv("CLIP_IMAGE_MODEL", "clip-ViT-B-32")
CLIP_TEXT_MODEL = os.getenv(
    "CLIP_TEXT_MODEL", "sentence-transformers/clip-ViT-B-32-multilingual-v1"
)
IMAGE_DIM = 512
RETRIEVAL_DEVICE = os.getenv("RETRIEVAL_DEVICE", "cpu")
VLM_MODEL = os.getenv("VLM_MODEL", "qwen3-vl:8b-instruct")

PAGE_DPI = 120
CHUNK_TOKENS = 220
MIN_CHUNK_WORDS = 4
MIN_IMAGE_SIZE = 150
MIN_TEXT_WORDS = 80
MIN_DRAWN_CURVES = 15

CANDIDATES = 40
IMAGE_CANDIDATES = 10
RRF_K = 10
IMAGE_SEARCH_WEIGHT = 0.3
MIN_RELEVANCE = float(os.getenv("MIN_RELEVANCE", "0.02"))
PHOTO_MATCHES = 2

TOP_K = 6
MAX_CONTEXT_IMAGES = 1
CONTEXT_WINDOW = 8192
TEMPERATURE = 0.2
