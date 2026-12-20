"""Web API of SmartPlant.

Endpoints:
    POST /chat                    a question for an assistant (and an optional photo) -> the agent's JSON answer
    POST /approvals/{approval_id} a person's decision on a proposed action -> the result of the action
    GET  /health                  liveness check
    GET  /images/*                images extracted from the documents
"""

from contextlib import asynccontextmanager
from typing import Literal

from fastapi import FastAPI, File, Form, HTTPException, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from fastapi.staticfiles import StaticFiles

import agent
import config
from embeddings import clip_text_model, reranker, text_model
from schemas import ChatResponse, Decision


@asynccontextmanager
async def lifespan(_: FastAPI):
    text_model()
    reranker()
    clip_text_model()
    yield


app = FastAPI(title="SmartPlant API", version="3.3.0", lifespan=lifespan)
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
) -> ChatResponse:
    photo_bytes = photo.file.read() if photo else None
    return agent.run(question, assistant, photo_bytes)


@app.post("/approvals/{approval_id}", response_model=ChatResponse)
def approve(approval_id: str, decision: Decision) -> ChatResponse:
    try:
        return agent.decide(approval_id, decision.approved, config.LOCAL_USER)
    except LookupError:
        raise HTTPException(status_code=404, detail="Aucune action en attente pour cet identifiant.") from None
