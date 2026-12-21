"""Web API of SmartPlant.

Endpoints:
    POST /chat                    a question for an assistant (and an optional photo) -> the agent's JSON answer
    POST /approvals/{approval_id} a person's decision on a proposed action -> the result of the action
    GET  /me                      the signed-in user, their role and the assistants they may use
    GET  /health                  liveness check
    GET  /images/*                images extracted from the documents

/chat, /approvals and /me need the Supabase session token of the app: "Authorization: Bearer <token>".
"""

import logging
from contextlib import asynccontextmanager
from dataclasses import asdict
from typing import Literal

from fastapi import Depends, FastAPI, File, Form, HTTPException, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from fastapi.staticfiles import StaticFiles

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


@app.get("/health")
def health() -> dict:
    return {"status": "ok"}


@app.post("/chat", response_model=ChatResponse)
def chat(
    question: str = Form(...),
    assistant: Literal["safedoc", "maintidoc"] = Form("safedoc"),
    photo: UploadFile | None = File(None),
    user: User = Depends(current_user),
) -> ChatResponse:
    photo_bytes = photo.file.read() if photo else None
    return agent.run(question, assistant, asdict(user), photo_bytes)


@app.post("/approvals/{approval_id}", response_model=ChatResponse)
def approve(approval_id: str, decision: Decision, user: User = Depends(current_user)) -> ChatResponse:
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
