"""Backend settings. Each value can be overridden with an environment variable."""

import os
from pathlib import Path

from dotenv import load_dotenv

BASE_DIR = Path(__file__).resolve().parent
load_dotenv(BASE_DIR.parent / ".env")
DATA_DIR = BASE_DIR / "data"
IMAGES_DIR = DATA_DIR / "images"
VISION_CACHE = DATA_DIR / "vision_cache.json"
PROMPTS_DIR = BASE_DIR / "prompts"
MLFLOW_DIR = BASE_DIR.parent / "mlruns"
MLFLOW_TRACING = os.getenv("MLFLOW_TRACING", "").lower() in ("1", "true", "yes")

ASSISTANTS = ("safedoc", "maintidoc")
DESCRIBE_EVERY_PAGE = {"maintidoc"}
EXCLUDED_SECTIONS = ("Jeu de questions",)
PROMPT_FILES = {"safedoc": "safedoc.v3.yaml", "maintidoc": "maintidoc.v3.yaml"}
AGENT_PROMPT_FILE = "agent.v3.yaml"
CHECKPOINTS_DB = Path(os.getenv("CHECKPOINTS_DB", DATA_DIR / "checkpoints.db"))

QDRANT_URL = os.getenv("QDRANT_URL", "http://localhost:6333")
MCP_URL = os.getenv("MCP_URL", "http://127.0.0.1:8001/mcp")
MCP_TOKEN = os.getenv("MCP_TOKEN", "")
APPROVAL_SECRET = os.getenv("APPROVAL_SECRET", "")
APPROVAL_TTL_SECONDS = 600
SUPABASE_URL = os.getenv("SUPABASE_URL", "").rstrip("/")
AUTH_DISABLED = os.getenv("AUTH_DISABLED", "").lower() in ("1", "true", "yes")
LOCAL_ROLE = os.getenv("LOCAL_ROLE", "technician")
RATE_LIMIT = int(os.getenv("RATE_LIMIT", "20"))
PHOTO_MAX_BYTES = 8 * 1024 * 1024
PHOTO_MAX_SIDE = 2048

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
READ_TOOLS = {
    "safedoc": ("get_safety_sheet", "check_storage_compatibility", "get_pictogram"),
    "maintidoc": ("get_equipment_history", "get_open_tickets"),
}
WRITE_TOOLS = {"safedoc": "report_incident", "maintidoc": "create_ticket"}

ROLE_LABELS = {"operator": "opérateur", "technician": "technicien de maintenance",
               "safety_manager": "responsable sécurité"}
ASSISTANT_ROLES = {"safedoc": ("operator", "technician", "safety_manager"), "maintidoc": ("technician",)}
APPROVER_ROLES = {"create_ticket": (), "report_incident": ("safety_manager",)}
MAX_MODEL_CALLS = 6
MAX_TOOL_CALLS = 3
MAX_EXTRA_SEARCHES = 2
TURN_SECONDS = 60
MAX_CONTEXT_IMAGES = 1
CONTEXT_WINDOW = 8192
TEMPERATURE = 0.2
