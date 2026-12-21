"""Fine-tune the reranker on the questions of training/data/pairs.jsonl.

Usage, from the repository root with the backend environment active (pip install -r training/requirements.txt):
    python training/train_reranker.py [--epochs 1] [--batch-size 16]

The embeddings and the lower half of the BGE reranker stay frozen: only the upper layers learn, which fits in
8 GB of GPU memory and keeps what the model already knows. Each question is paired with its passage (label 1)
and with its hard negatives (label 0), with a binary cross-entropy. The held-out questions are reranked before
and after training. The model is saved to training/models/ and the run is logged to MLflow (smartplant-training).
To compare it with the base model on the evaluation questions:
    $env:RERANK_MODEL="training/models/bge-reranker-smartplant"; python evaluation/run_retrieval.py
"""

import argparse
import json
import sys
import time
from datetime import datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "backend"))

import torch
from datasets import Dataset
from sentence_transformers.cross_encoder import CrossEncoder, CrossEncoderTrainer, CrossEncoderTrainingArguments
from sentence_transformers.cross_encoder.evaluation import CrossEncoderRerankingEvaluator
from sentence_transformers.cross_encoder.losses import BinaryCrossEntropyLoss

import tracking

PAIRS = ROOT / "training" / "data" / "pairs.jsonl"
OUTPUT = ROOT / "training" / "models" / "bge-reranker-smartplant"
BASE_MODEL = "BAAI/bge-reranker-v2-m3"


def freeze_lower_half(model: CrossEncoder) -> tuple[int, int]:
    """Freeze the embeddings and the lower half of the encoder; the trainable and total parameter counts."""
    encoder = model.model.base_model
    frozen = [encoder.embeddings, *encoder.encoder.layer[: len(encoder.encoder.layer) // 2]]
    for module in frozen:
        module.requires_grad_(False)
    parameters = list(model.model.parameters())
    return sum(p.numel() for p in parameters if p.requires_grad), sum(p.numel() for p in parameters)


def labelled_pairs(rows: list[dict]) -> Dataset:
    pairs = {"query": [], "passage": [], "label": []}
    for row in rows:
        for passage, label in [(row["positive"], 1.0)] + [(negative, 0.0) for negative in row["negatives"]]:
            pairs["query"].append(row["query"])
            pairs["passage"].append(passage)
            pairs["label"].append(label)
    return Dataset.from_dict(pairs)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--base", default=BASE_MODEL)
    parser.add_argument("--epochs", type=float, default=1)
    parser.add_argument("--batch-size", type=int, default=16)
    parser.add_argument("--learning-rate", type=float, default=2e-5)
    parser.add_argument("--output", type=Path, default=OUTPUT)
    args = parser.parse_args()

    rows = [json.loads(line) for line in PAIRS.read_text(encoding="utf-8").splitlines()]
    train = [row for row in rows if row["split"] == "train"]
    validation = [row for row in rows if row["split"] == "validation"]
    negatives = sum(len(row["negatives"]) for row in train) / len(train)

    model = CrossEncoder(args.base, num_labels=1, max_length=512)
    trainable, total = freeze_lower_half(model)
    evaluator = CrossEncoderRerankingEvaluator(
        [{"query": row["query"], "positive": [row["positive"]], "negative": row["negatives"]} for row in validation],
        at_k=10, name="validation", batch_size=32, write_csv=False,
    )
    before = evaluator(model)
    print(f"Validation before training: {before}", flush=True)

    training = CrossEncoderTrainingArguments(
        output_dir=str(ROOT / "training" / "checkpoints"), num_train_epochs=args.epochs,
        per_device_train_batch_size=args.batch_size, learning_rate=args.learning_rate, warmup_steps=0.1,
        bf16=torch.cuda.is_available(), activation_checkpointing=True,
        activation_checkpointing_kwargs={"use_reentrant": False},
        logging_steps=20, save_strategy="no", report_to="none", seed=42,
    )
    trainer = CrossEncoderTrainer(
        model=model, args=training, train_dataset=labelled_pairs(train),
        loss=BinaryCrossEntropyLoss(model, pos_weight=torch.tensor(negatives)),
    )
    started = time.perf_counter()
    trainer.train()
    seconds = time.perf_counter() - started
    after = evaluator(model)
    print(f"Validation after training: {after}")
    model.save_pretrained(str(args.output))
    print(f"Saved to {args.output} after {seconds:.0f} s of training.")

    mlflow = tracking.start("smartplant-training")
    if mlflow:
        with mlflow.start_run(run_name=f"reranker {datetime.now():%Y-%m-%d %H:%M}"):
            mlflow.log_params({
                "base_model": args.base, "train_questions": len(train), "validation_questions": len(validation),
                "negatives_per_question": round(negatives, 2), "trainable_parameters": trainable,
                "total_parameters": total, "frozen": "embeddings + lower half of the encoder",
                "epochs": args.epochs, "batch_size": args.batch_size, "learning_rate": args.learning_rate,
                "loss": "binary cross-entropy", "output": str(args.output.relative_to(ROOT)),
            })
            for stage, values in (("before", before), ("after", after)):
                mlflow.log_metrics({f"{stage}/{key.removeprefix('validation_').replace('@', '_at_')}": value
                                    for key, value in values.items()})
            for entry in trainer.state.log_history:
                if "loss" in entry:
                    mlflow.log_metric("train/loss", entry["loss"], step=entry["step"])
            mlflow.log_metric("train/seconds", round(seconds))
        print("Logged to MLflow, experiment smartplant-training.")


if __name__ == "__main__":
    main()
