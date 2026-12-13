"""Find the passages of the documents that answer a question.

Candidates come from three searches merged with Reciprocal Rank Fusion: the meaning
of the question (BGE-M3), its words (BM25) and the pictures (multilingual CLIP).
A cross-encoder then reads every candidate together with the question and keeps
the best ones. A photo sent by the user is matched against the pictures with CLIP.
"""

import io
import sys

from PIL import Image
from qdrant_client import QdrantClient, models

import config
import lexical
from embeddings import clip_image_model, clip_text_model, reranker, text_model

client = QdrantClient(url=config.QDRANT_URL)


def candidates(question: str) -> list[dict]:
    """The passages found by the meaning, the words and the pictures, fused with RRF."""
    prefetch = [
        models.Prefetch(
            query=text_model().encode(question, normalize_embeddings=True).tolist(),
            using="text", limit=config.CANDIDATES,
        ),
        models.Prefetch(
            query=clip_text_model().encode(question).tolist(),
            using="image", limit=config.IMAGE_CANDIDATES,
        ),
    ]
    weights = [1.0, config.IMAGE_SEARCH_WEIGHT]
    words = lexical.query_vector(question)
    if words["indices"]:
        prefetch.append(models.Prefetch(
            query=models.SparseVector(**words), using="bm25", limit=config.CANDIDATES,
        ))
        weights.append(1.0)

    response = client.query_points(
        collection_name=config.COLLECTION,
        prefetch=prefetch,
        query=models.RrfQuery(rrf=models.Rrf(k=config.RRF_K, weights=weights)),
        limit=config.CANDIDATES,
        with_payload=True,
    )
    return [point.payload for point in response.points]


def photo_matches(photo: bytes, limit: int) -> list[dict]:
    """The pictures of the documents that look most like a photo."""
    image = Image.open(io.BytesIO(photo)).convert("RGB")
    response = client.query_points(
        collection_name=config.COLLECTION,
        query=clip_image_model().encode(image).tolist(),
        using="image",
        limit=limit,
        with_payload=True,
    )
    return [{**point.payload, "score": point.score} for point in response.points]


def search(question: str, k: int = config.TOP_K, photo: bytes | None = None) -> list[dict]:
    """The k passages that best answer a question, best first, with their relevance score.

    Passages the cross-encoder finds irrelevant are left out; when none is relevant,
    the three best are still returned so that the model can say it does not know.
    """
    found = candidates(question)
    scores = reranker().predict([(question, hit["content"]) for hit in found], batch_size=16) if found else []
    ranked = sorted(
        ({**hit, "score": float(score)} for hit, score in zip(found, scores)),
        key=lambda hit: hit["score"], reverse=True,
    )
    hits = [hit for hit in ranked if hit["score"] >= config.MIN_RELEVANCE][:k] or ranked[:3]

    if photo:
        matches = photo_matches(photo, config.PHOTO_MATCHES)
        shown = {match["image"] for match in matches}
        hits = matches + [hit for hit in hits if hit.get("image") not in shown][: k - len(matches)]
    return hits


if __name__ == "__main__":
    question = " ".join(sys.argv[1:]) or "Quelles filières propose l'EMSI ?"
    print(f"Question: {question}\n")
    for rank, hit in enumerate(search(question), start=1):
        print(f"{rank}. page {hit['page']:>2} | {hit['type']:<5} | score {hit['score']:.3f}")
        print(f"   {' '.join(hit['content'].split())[:160]}\n")
