"""Find the passages of an assistant's documents that answer a question.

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


def candidates(question: str, assistant: str) -> list[dict]:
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
        collection_name=assistant,
        prefetch=prefetch,
        query=models.RrfQuery(rrf=models.Rrf(k=config.RRF_K, weights=weights)),
        limit=config.CANDIDATES,
        with_payload=True,
    )
    return [point.payload for point in response.points]


def photo_matches(photo: bytes, assistant: str, limit: int) -> list[dict]:
    """The pictures of the documents that look most like a photo."""
    image = Image.open(io.BytesIO(photo)).convert("RGB")
    response = client.query_points(
        collection_name=assistant,
        query=clip_image_model().encode(image).tolist(),
        using="image",
        limit=limit,
        with_payload=True,
    )
    return [{**point.payload, "score": point.score} for point in response.points]


def rerank(question: str, found: list[dict]) -> list[dict]:
    """The passages ordered by the cross-encoder, which reads each one with the question, with its score."""
    scores = reranker().predict([(question, hit["content"]) for hit in found], batch_size=16) if found else []
    return sorted(
        ({**hit, "score": float(score)} for hit, score in zip(found, scores)),
        key=lambda hit: hit["score"], reverse=True,
    )


def search(question: str, assistant: str, k: int = config.TOP_K, photo: bytes | None = None) -> list[dict]:
    """The k passages that best answer a question, best first, with their relevance score.

    Passages the cross-encoder finds irrelevant are left out; when none is relevant,
    the three best are still returned so that the model can say it does not know.
    """
    ranked = rerank(question, candidates(question, assistant))
    hits = [hit for hit in ranked if hit["score"] >= config.MIN_RELEVANCE][:k] or ranked[:3]

    if photo:
        matches = photo_matches(photo, assistant, config.PHOTO_MATCHES)
        shown = {match["image"] for match in matches}
        hits = matches + [hit for hit in hits if hit.get("image") not in shown][: k - len(matches)]
    return hits


EXAMPLES = {
    "safedoc": "Peut-on stocker l'eau de Javel avec l'acétone ?",
    "maintidoc": "Que faire en cas d'alarme AL-03 ?",
}

if __name__ == "__main__":
    assistant = sys.argv[1] if len(sys.argv) > 1 else "maintidoc"
    question = " ".join(sys.argv[2:]) or EXAMPLES[assistant]
    print(f"{assistant} | {question}\n")
    for rank, hit in enumerate(search(question, assistant), start=1):
        print(f"{rank}. {hit['document']}, page {hit['page']} | {hit['type']:<5} | score {hit['score']:.3f}")
        print(f"   {' '.join(hit['content'].split())[:160]}\n")
