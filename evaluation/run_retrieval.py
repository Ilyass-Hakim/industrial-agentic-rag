"""Measure how well the search finds the pages that answer a question.

Usage, from the repository root with the backend environment active and Qdrant running:
    python evaluation/run_retrieval.py [--only maintidoc|safedoc]

Each question of evaluation/retrieval_questions.yaml lists its relevant pages, the main one first. The passages
returned by the search are reduced to a ranking of pages, each page taking the rank of its best passage.
    Recall@5  share of the relevant pages found among the first five pages
    nDCG@5    quality of that order, the main page counting 2 and the other relevant pages 1
    MRR@10    inverse rank of the first relevant page among the first ten
The search is measured twice: the hybrid fusion alone (BGE-M3, BM25 and CLIP fused with RRF), then with the
cross-encoder that reorders its candidates. RERANK_MODEL selects the cross-encoder, for instance the fine-tuned
one of training/, and RETRIEVAL_DEVICE=cuda runs the models on the GPU. Results are written to
evaluation/results/ and logged to MLflow (experiment smartplant-retrieval) with the models used.
"""

import argparse
import json
import math
import sys
import time
from datetime import datetime
from pathlib import Path

import yaml

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "backend"))

import config
import retriever
import tracking
from embeddings import DEVICE

VARIANTS = ("fusion", "rerank")
METRICS = ("recall@5", "ndcg@5", "mrr@10")


def page_ranking(hits: list[dict]) -> list[tuple[str, int]]:
    """The pages of the hits, in order, each page counted once at the rank of its best passage."""
    ranking = []
    for hit in hits:
        key = (hit["document_id"], hit["page"])
        if key not in ranking:
            ranking.append(key)
    return ranking


def scores(ranking: list[tuple[str, int]], relevant: dict[tuple[str, int], int]) -> dict[str, float]:
    found = [key for key in ranking[:5] if key in relevant]
    gains = sum(relevant.get(key, 0) / math.log2(rank + 2) for rank, key in enumerate(ranking[:5]))
    ideal = sum(grade / math.log2(rank + 2) for rank, grade in enumerate(sorted(relevant.values(), reverse=True)[:5]))
    first = next((rank for rank, key in enumerate(ranking[:10], start=1) if key in relevant), None)
    return {"recall@5": len(found) / len(relevant), "ndcg@5": gains / ideal, "mrr@10": 1 / first if first else 0.0}


def mean(values: list[float]) -> float:
    return round(sum(values) / len(values), 3) if values else 0.0


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--only", choices=("maintidoc", "safedoc"))
    args = parser.parse_args()

    data = yaml.safe_load((HERE / "retrieval_questions.yaml").read_text(encoding="utf-8"))
    documents = data["documents"]
    questions = [question for question in data["questions"] if args.only in (None, question["assistant"])]

    results = []
    started = time.perf_counter()
    for index, question in enumerate(questions, start=1):
        relevant = {}
        for position, reference in enumerate(question["relevant"]):
            alias, page = reference.split(":")
            relevant[(documents[alias], int(page))] = 2 if position == 0 else 1
        found = retriever.candidates(question["question"], question["assistant"])
        reranked = retriever.rerank(question["question"], found)
        rankings = {"fusion": page_ranking(found), "rerank": page_ranking(reranked)}
        row = {"id": question["id"], "assistant": question["assistant"], "question": question["question"],
               "relevant": [f"{document} p.{page}" for document, page in relevant]}
        for variant, ranking in rankings.items():
            row[variant] = scores(ranking, relevant)
            row[f"{variant}_top5"] = [f"{document} p.{page}" for document, page in ranking[:5]]
        results.append(row)
        print(f"[{index:03d}/{len(questions)}] {question['id']}  MRR fusion {row['fusion']['mrr@10']:.2f}  "
              f"rerank {row['rerank']['mrr@10']:.2f}", flush=True)

    summary = {}
    for assistant in sorted({row["assistant"] for row in results}) + ["all"]:
        rows = [row for row in results if assistant in ("all", row["assistant"])]
        summary[assistant] = {variant: {metric: mean([row[variant][metric] for row in rows]) for metric in METRICS}
                              for variant in VARIANTS}
        summary[assistant]["questions"] = len(rows)

    print(f"\n{'':22}{'Recall@5':>10}{'nDCG@5':>10}{'MRR@10':>10}")
    for assistant, values in summary.items():
        for variant in VARIANTS:
            line = "".join(f"{values[variant][metric]:>10.3f}" for metric in METRICS)
            print(f"{assistant + ' ' + variant:22}{line}")
    missed = [row["id"] for row in results if row["rerank"]["recall@5"] == 0]
    print(f"\n{len(questions)} questions in {time.perf_counter() - started:.0f} s. "
          f"No relevant page in the first five after reranking: {', '.join(missed) or 'none'}")

    output = HERE / "results" / f"retrieval_{datetime.now():%Y%m%d_%H%M%S}.json"
    output.parent.mkdir(exist_ok=True)
    output.write_text(json.dumps({"summary": summary, "results": results}, ensure_ascii=False, indent=2),
                      encoding="utf-8")
    print(f"Details: {output}")

    mlflow = tracking.start("smartplant-retrieval")
    if mlflow:
        with mlflow.start_run(run_name=f"retrieval {Path(config.RERANK_MODEL).name} {datetime.now():%Y-%m-%d %H:%M}"):
            mlflow.log_params({
                "questions": len(questions), "assistants": args.only or "all", "text_model": config.TEXT_MODEL,
                "reranker": config.RERANK_MODEL, "clip_text_model": config.CLIP_TEXT_MODEL, "rrf_k": config.RRF_K,
                "device": DEVICE,
                "excluded_sections": ", ".join(config.EXCLUDED_SECTIONS),
            })
            mlflow.log_metrics({
                f"{assistant}/{variant}/{metric.replace('@', '_at_')}": values[variant][metric]
                for assistant, values in summary.items() for variant in VARIANTS for metric in METRICS
            })
            mlflow.log_artifact(str(output))
        print("Logged to MLflow, experiment smartplant-retrieval.")


if __name__ == "__main__":
    main()
