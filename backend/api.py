"""Web API of EMSI ChatBot.

Endpoints:
    POST /chat      a question (and an optional photo) -> an answer with its sources
    GET  /health    liveness check
    GET  /images/*  images extracted from the documents
"""

from contextlib import asynccontextmanager

import ollama
from fastapi import FastAPI, File, Form, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel

import config
from embeddings import clip_text_model, reranker, text_model
from retriever import search

SYSTEM_PROMPT = """Tu es EMSI ChatBot, l'assistant de l'EMSI (École Marocaine des Sciences \
de l'Ingénieur). Tu réponds aux étudiants et aux futurs candidats avec les extraits de la \
brochure officielle donnés dans le CONTEXTE.

Règles :
- Utilise uniquement les informations du CONTEXTE. N'invente aucun chiffre, nom, date ni adresse.
- Après chaque information, indique sa page entre parenthèses, par exemple (page 5).
- Quand la question demande une liste (filières, options, débouchés, laboratoires, campus...), \
donne tous les éléments présents dans le CONTEXTE, sous forme de liste à puces.
- Si le CONTEXTE ne contient pas la réponse, dis que cette information ne figure pas dans la \
brochure et conseille de contacter l'EMSI.
- Si une image est jointe, sers-t'en seulement si elle aide à répondre.
- Réponds dans la langue de la question, directement, sans phrase d'introduction."""


class Source(BaseModel):
    page: int
    type: str
    image_url: str | None = None


class ChatResponse(BaseModel):
    answer: str
    sources: list[Source]


@asynccontextmanager
async def lifespan(_: FastAPI):
    text_model()
    reranker()
    clip_text_model()
    yield


app = FastAPI(title="EMSI ChatBot API", version="2.0.0", lifespan=lifespan)
app.add_middleware(
    CORSMiddleware, allow_origins=["*"], allow_methods=["*"], allow_headers=["*"],
)
config.IMAGES_DIR.mkdir(parents=True, exist_ok=True)
app.mount("/images", StaticFiles(directory=config.IMAGES_DIR), name="images")


def build_context(hits: list[dict]) -> str:
    """The retrieved passages as numbered excerpts, each starting with its page."""
    return "\n\n".join(f"[{i}] {hit['content']}" for i, hit in enumerate(hits, start=1))


@app.get("/health")
def health() -> dict:
    return {"status": "ok"}


@app.post("/chat", response_model=ChatResponse)
def chat(question: str = Form(...), photo: UploadFile | None = File(None)) -> ChatResponse:
    photo_bytes = photo.file.read() if photo else None
    hits = search(question, photo=photo_bytes)

    message = {
        "role": "user",
        "content": f"CONTEXTE :\n{build_context(hits)}\n\nQUESTION : {question}",
    }
    images = [str(config.IMAGES_DIR / hit["image"]) for hit in hits[:3] if hit["type"] == "image"]
    images = images[:config.MAX_CONTEXT_IMAGES]
    if photo_bytes:
        images.append(photo_bytes)
    if images:
        message["images"] = images

    response = ollama.chat(
        model=config.VLM_MODEL,
        messages=[{"role": "system", "content": SYSTEM_PROMPT}, message],
        think=False,
        options={"num_ctx": config.CONTEXT_WINDOW, "temperature": config.TEMPERATURE},
    )

    sources = [
        Source(
            page=hit["page"],
            type=hit["type"],
            image_url=f"/images/{hit['image']}" if hit["type"] == "image" else None,
        )
        for hit in hits
    ]
    return ChatResponse(answer=response.message.content.strip(), sources=sources)
