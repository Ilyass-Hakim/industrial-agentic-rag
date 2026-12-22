"""Web API of SmartPlant.

Endpoints:
    POST /chat                    a question for an assistant (and an optional photo) -> the agent's JSON answer
    POST /approvals/{approval_id} a person's decision on a proposed action -> the result of the action
    GET  /me                      the signed-in user, their role and the assistants they may use
    GET  /health                  liveness check
    GET  /images/*                images extracted from the documents

/chat, /approvals and /me need the Supabase session token of the app: "Authorization: Bearer <token>".
/chat and /approvals accept RATE_LIMIT requests per user and minute; a photo must be a JPEG, PNG or WebP image
of at most 8 MB, and is re-encoded as a JPEG before any model reads it.
"""

import io
import logging
import time
from collections import defaultdict, deque
from contextlib import asynccontextmanager
from dataclasses import asdict
from typing import Literal

from fastapi import Depends, FastAPI, File, Form, HTTPException, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from fastapi.staticfiles import StaticFiles
from PIL import Image

import agent
import config
from auth import User, current_user
from embeddings import clip_text_model, reranker, text_model
from schemas import ChatResponse, Decision


@asynccontextmanager
async def lifespan(_: FastAPI):
    if config.AUTH_DISABLED:
        logging.getLogger("uvicorn.error").warning("AUTH_DISABLED: every request runs as a local %s.", config.LOCAL_ROLE)
    text_model()
    reranker()
    clip_text_model()
    yield


app = FastAPI(title="SmartPlant API", version="3.4.0", lifespan=lifespan)
app.add_middleware(
    CORSMiddleware, allow_origins=["*"], allow_methods=["*"], allow_headers=["*"],
)
config.IMAGES_DIR.mkdir(parents=True, exist_ok=True)
app.mount("/images", StaticFiles(directory=config.IMAGES_DIR), name="images")


recent_requests: dict[str, deque] = defaultdict(deque)


def within_rate(user: User = Depends(current_user)) -> User:
    """The signed-in user, unless they already sent RATE_LIMIT requests in the last minute."""
    now = time.monotonic()
    requests = recent_requests[user.id]
    while requests and now - requests[0] > 60:
        requests.popleft()
    if len(requests) >= config.RATE_LIMIT:
        raise HTTPException(status_code=429, detail="Trop de demandes : réessayez dans une minute.")
    requests.append(now)
    return user


def read_photo(photo: UploadFile | None) -> bytes | None:
    """The photo re-encoded as a JPEG of at most PHOTO_MAX_SIDE pixels, after checking its size and format."""
    data = photo.file.read(config.PHOTO_MAX_BYTES + 1) if photo else b""
    if not data:
        return None
    if len(data) > config.PHOTO_MAX_BYTES:
        raise HTTPException(status_code=413, detail="Photo trop lourde : 8 Mo au maximum.")
    try:
        with Image.open(io.BytesIO(data)) as image:
            if image.format not in ("JPEG", "PNG", "WEBP"):
                raise ValueError(image.format)
            image.thumbnail((config.PHOTO_MAX_SIDE, config.PHOTO_MAX_SIDE))
            output = io.BytesIO()
            image.convert("RGB").save(output, "JPEG", quality=90)
    except (OSError, ValueError, Image.DecompressionBombError):
        raise HTTPException(status_code=415, detail="La photo doit être une image JPEG, PNG ou WebP.") from None
    return output.getvalue()


@app.get("/health")
def health() -> dict:
    return {"status": "ok"}


@app.post("/chat", response_model=ChatResponse)
def chat(
    question: str = Form(...),
    assistant: Literal["safedoc", "maintidoc"] = Form("safedoc"),
    photo: UploadFile | None = File(None),
    user: User = Depends(within_rate),
) -> ChatResponse:
    return agent.run(question, assistant, asdict(user), read_photo(photo))


@app.post("/approvals/{approval_id}", response_model=ChatResponse)
def approve(approval_id: str, decision: Decision, user: User = Depends(within_rate)) -> ChatResponse:
    try:
        return agent.decide(approval_id, decision.approved, asdict(user))
    except LookupError:
        raise HTTPException(status_code=404, detail="Aucune action en attente pour cet identifiant.") from None
    except PermissionError:
        raise HTTPException(status_code=403, detail="Seule la personne qui a demandé cette action peut la valider.") from None


@app.get("/me")
def me(user: User = Depends(current_user)) -> dict:
    allowed = [assistant for assistant, roles in config.ASSISTANT_ROLES.items() if user.role in roles]
    return {**asdict(user), "role_label": config.ROLE_LABELS[user.role], "assistants": allowed}
