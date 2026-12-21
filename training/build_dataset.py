"""Build the training data of the reranker from the indexed passages.

Usage, from the repository root with the backend environment active, Qdrant and Ollama running:
    python training/build_dataset.py [--limit N]

1. Qwen writes three questions for each passage stored in Qdrant, as an operator or a technician would ask them.
   A question too close to one of evaluation/retrieval_questions.yaml is dropped, so the evaluation stays unseen.
2. For each question, the hybrid search (BGE-M3, BM25, CLIP) gives candidates from other pages. Those the current
   reranker ranks highest become hard negatives, even above the answer, so that it learns from its mistakes.
   A passage that BGE-M3 finds nearly as close to the question as the answer may answer it too: it is left out.
Questions are saved as they are written (training/data/questions.jsonl), so a stopped run resumes where it was.
The result is training/data/pairs.jsonl, with one passage in ten kept for validation.
"""

import argparse
import hashlib
import json
import os
import sys
import time
from pathlib import Path

os.environ.setdefault("RETRIEVAL_DEVICE", "cuda")
ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "backend"))

import ollama
import yaml
from pydantic import BaseModel, ValidationError
from qdrant_client import QdrantClient

import config
import lexical
import retriever
from embeddings import reranker, text_model

DATA = ROOT / "training" / "data"
QUESTIONS = DATA / "questions.jsonl"
PAIRS = DATA / "pairs.jsonl"
ASSISTANTS = ("maintidoc", "safedoc")
READERS = {
    "maintidoc": "un technicien de maintenance",
    "safedoc": "un opérateur ou un responsable sécurité d'un site industriel",
}
PROMPT = """Voici un passage d'un document consulté par {reader}.

{content}

Écris trois questions en français auxquelles ce passage répond :
1. une question courte, avec les mots-clés essentiels ;
2. une question naturelle, telle que {reader} la poserait sans connaître les mots exacts du document ;
3. une question précise sur un fait, un chiffre, un code ou une consigne du passage.
Chaque question doit se comprendre seule. Ne mentionne ni la page, ni « ce document », ni « ce passage »."""
MIN_CHARACTERS = 120
PROMPT_CHARACTERS = 2000
NEGATIVES = 7
MIN_NEGATIVES = 3
FALSE_NEGATIVE_RATIO = 0.95
TOO_CLOSE = 0.6


class Questions(BaseModel):
    questions: list[str]


def passage_key(content: str) -> str:
    return hashlib.sha1(content.encode("utf-8")).hexdigest()[:16]


def passages(client: QdrantClient, assistant: str) -> list[dict]:
    """The passages of a collection that are long enough to be asked about, each once."""
    found, offset = {}, None
    while True:
        points, offset = client.scroll(assistant, limit=256, offset=offset, with_payload=True, with_vectors=False)
        for point in points:
            content = point.payload["content"]
            if len(content) >= MIN_CHARACTERS:
                found[passage_key(content)] = {"key": passage_key(content), "assistant": assistant, **point.payload}
        if offset is None:
            return list(found.values())


def write_questions(passage: dict) -> list[str]:
    """Three questions answered by the passage, or none when the model twice gives no valid list.

    Only the start of a long passage is shown, about what the reranker reads of it.
    """
    content = passage["content"][:PROMPT_CHARACTERS]
    prompt = PROMPT.format(reader=READERS[passage["assistant"]], content=content)
    for _ in range(2):
        try:
            reply = ollama.chat(
                model=config.VLM_MODEL, messages=[{"role": "user", "content": prompt}],
                format=Questions.model_json_schema(), think=False,
                options={"temperature": 0.7, "num_ctx": config.CONTEXT_WINDOW}, keep_alive="10m",
            )
        except ollama.ResponseError as error:
            if error.status_code == 400:
                return []
            raise
        try:
            questions = Questions.model_validate_json(reply.message.content).questions
        except ValidationError:
            continue
        return [question.strip() for question in questions if len(question.strip()) > 10][:3]
    return []


def evaluation_words() -> list[set[str]]:
    data = yaml.safe_load((ROOT / "evaluation" / "retrieval_questions.yaml").read_text(encoding="utf-8"))
    return [set(lexical.words(question["question"])) for question in data["questions"]]


def too_close(question: str, evaluation: list[set[str]]) -> bool:
    """Whether the question shares most of its words with an evaluation question."""
    words = set(lexical.words(question))
    return any(words | other and len(words & other) / len(words | other) >= TOO_CLOSE for other in evaluation)


vectors: dict[str, list[float]] = {}


def closeness(question: str, contents: list[str]) -> list[float]:
    """Cosine similarity of the question with each passage according to BGE-M3, passages encoded once."""
    missing = [content for content in dict.fromkeys(contents) if content not in vectors]
    if missing:
        encoded = text_model().encode(missing, batch_size=16, normalize_embeddings=True).astype("float32")
        vectors.update(zip(missing, encoded))
    query = text_model().encode(question, normalize_embeddings=True).astype("float32")
    return [float(vectors[content] @ query) for content in contents]


def hard_negatives(question: str, positive: dict) -> tuple[list[str], bool]:
    """Passages of other pages that the reranker ranks highest, and whether it ranks one of them above the answer."""
    page = (positive["document_id"], positive["page"])
    contents = [positive["content"]] + [
        hit["content"] for hit in retriever.candidates(question, positive["assistant"])
        if (hit["document_id"], hit["page"]) != page and hit["content"] != positive["content"]
    ]
    close = closeness(question, contents)
    scores = reranker().predict([(question, content) for content in contents], batch_size=32)
    ranked = sorted(zip(contents[1:], close[1:], scores[1:]), key=lambda item: item[2], reverse=True)
    kept = [(content, score) for content, similarity, score in ranked
            if similarity < FALSE_NEGATIVE_RATIO * close[0]][:NEGATIVES]
    return [content for content, _ in kept], any(score > scores[0] for _, score in kept)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--limit", type=int, help="only the first N passages of each assistant, for a quick try")
    args = parser.parse_args()

    DATA.mkdir(parents=True, exist_ok=True)
    client = QdrantClient(url=config.QDRANT_URL)
    items = [passage for assistant in ASSISTANTS for passage in passages(client, assistant)[: args.limit]]
    written = {}
    if QUESTIONS.exists():
        for line in QUESTIONS.read_text(encoding="utf-8").splitlines():
            record = json.loads(line)
            written[record["key"]] = record["questions"]

    todo = [passage for passage in items if passage["key"] not in written]
    print(f"{len(items)} passages, {len(todo)} still without questions.", flush=True)
    started = time.perf_counter()
    with QUESTIONS.open("a", encoding="utf-8") as file:
        for index, passage in enumerate(todo, start=1):
            questions = write_questions(passage)
            if questions:
                written[passage["key"]] = questions
                file.write(json.dumps({"key": passage["key"], "questions": questions}, ensure_ascii=False) + "\n")
                file.flush()
            print(f"[{index:03d}/{len(todo)}] {passage['document']} p.{passage['page']}: "
                  f"{questions[0] if questions else 'no question'}", flush=True)
    if todo:
        print(f"Questions written in {time.perf_counter() - started:.0f} s.")
        ollama.generate(model=config.VLM_MODEL, keep_alive=0)

    evaluation = evaluation_words()
    seen, rows, dropped = set(), [], {"close to the evaluation": 0, "duplicate": 0, "too few negatives": 0}
    started = time.perf_counter()
    for index, passage in enumerate(items, start=1):
        for question in written.get(passage["key"], []):
            if question.lower() in seen:
                dropped["duplicate"] += 1
                continue
            seen.add(question.lower())
            if too_close(question, evaluation):
                dropped["close to the evaluation"] += 1
                continue
            negatives, mistaken = hard_negatives(question, passage)
            if len(negatives) < MIN_NEGATIVES:
                dropped["too few negatives"] += 1
                continue
            rows.append({
                "query": question, "positive": passage["content"], "negatives": negatives,
                "assistant": passage["assistant"], "document_id": passage["document_id"], "page": passage["page"],
                "split": "validation" if int(passage["key"], 16) % 10 == 0 else "train", "reranker_mistaken": mistaken,
            })
        if index % 25 == 0:
            print(f"Negatives: {index}/{len(items)} passages", flush=True)

    PAIRS.write_text("".join(json.dumps(row, ensure_ascii=False) + "\n" for row in rows), encoding="utf-8")
    splits = {split: sum(row["split"] == split for row in rows) for split in ("train", "validation")}
    print(f"\n{len(rows)} questions kept ({splits['train']} train, {splits['validation']} validation) "
          f"in {time.perf_counter() - started:.0f} s. Dropped: "
          + ", ".join(f"{count} {reason}" for reason, count in dropped.items()))
    mistaken = sum(row["reranker_mistaken"] for row in rows)
    print(f"The current reranker ranks a negative above the answer for {mistaken} of them.")
    print(f"Saved to {PAIRS}")


if __name__ == "__main__":
    main()
