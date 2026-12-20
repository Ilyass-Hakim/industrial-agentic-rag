"""Web API of SmartPlant.

Endpoints:
    POST /chat      a question for an assistant (and an optional photo) -> a JSON answer with checked citations
    GET  /health    liveness check
    GET  /images/*  images extracted from the documents
"""

from contextlib import asynccontextmanager
from typing import Literal

from fastapi import FastAPI, File, Form, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from fastapi.staticfiles import StaticFiles

import config
from answers import answer
from embeddings import clip_text_model, reranker, text_model
from retriever import search
from schemas import ChatResponse


@asynccontextmanager
async def lifespan(_: FastAPI):
    text_model()
    reranker()
    clip_text_model()
    yield


app = FastAPI(title="SmartPlant API", version="3.1.0", lifespan=lifespan)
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
    hits = search(question, assistant, photo=photo_bytes)
    return answer(question, assistant, hits, photo_bytes)
