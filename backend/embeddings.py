"""Models shared by the whole backend, each loaded once on first use."""

from functools import lru_cache

import torch
from sentence_transformers import CrossEncoder, SentenceTransformer

import config

DEVICE = config.RETRIEVAL_DEVICE if torch.cuda.is_available() else "cpu"


@lru_cache
def text_model() -> SentenceTransformer:
    """BGE-M3: a text to a 1024-d vector, in half precision when it runs on the GPU."""
    model = SentenceTransformer(config.TEXT_MODEL, device=DEVICE)
    return model.half() if DEVICE == "cuda" else model


@lru_cache
def reranker() -> CrossEncoder:
    """BGE reranker: reads a question and a passage together and scores how well they match."""
    model = CrossEncoder(config.RERANK_MODEL, device=DEVICE, max_length=512)
    if DEVICE == "cuda":
        model.model.half()
    return model


@lru_cache
def clip_text_model() -> SentenceTransformer:
    """Multilingual CLIP text encoder: a question to a 512-d vector in image space."""
    return SentenceTransformer(config.CLIP_TEXT_MODEL, device="cpu")


@lru_cache
def clip_image_model() -> SentenceTransformer:
    """CLIP image encoder: an image to a 512-d vector."""
    return SentenceTransformer(config.CLIP_IMAGE_MODEL, device="cpu")
