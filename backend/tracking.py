"""MLflow in SmartPlant: evaluation runs, and a trace of every API request when MLFLOW_TRACING=true.

Runs and traces are stored in mlruns/ at the repository root, which git ignores. To browse them, from that root:
    mlflow ui --backend-store-uri sqlite:///mlruns/mlflow.db
The API imports MLflow only when tracing is on, so it runs without it.
"""

import functools
import os
from contextlib import contextmanager

import config


def start(experiment: str):
    """MLflow, pointed at the SmartPlant store and the given experiment, or None when it is not installed.

    MLflow's usage telemetry is turned off: nothing about the plant leaves the machine.
    """
    os.environ.setdefault("MLFLOW_DISABLE_TELEMETRY", "true")
    os.environ.setdefault("MLFLOW_DISABLE_AGENT_HINT", "1")
    try:
        import mlflow
    except ImportError:
        print("MLflow is not installed (pip install mlflow): nothing is logged.")
        return None
    config.MLFLOW_DIR.mkdir(exist_ok=True)
    mlflow.set_tracking_uri(f"sqlite:///{(config.MLFLOW_DIR / 'mlflow.db').as_posix()}")
    if mlflow.get_experiment_by_name(experiment) is None:
        mlflow.create_experiment(experiment, artifact_location=(config.MLFLOW_DIR / "artifacts").as_uri())
    mlflow.set_experiment(experiment)
    return mlflow


mlflow = start("smartplant-api") if config.MLFLOW_TRACING else None


@contextmanager
def span(name: str, kind: str, **inputs):
    """A span of the current request trace, or nothing when tracing is off."""
    if mlflow is None:
        yield None
        return
    with mlflow.start_span(name=name, span_type=kind) as current:
        current.set_inputs(inputs)
        yield current


def summary(update: dict) -> dict:
    """What a graph step changed, with passages reduced to their page and without the photo."""
    view = {}
    for key, value in update.items():
        if key in ("hits", "tool_results"):
            view[key] = [f"{hit['document']}, p. {hit['page']}" for hit in value]
        elif key == "response":
            view[key] = {name: value.get(name) for name in ("status", "answer", "citations", "proposed_action")}
        elif key != "photo":
            view[key] = value
    return view


def step(name: str, function):
    """A graph step that records a span with a short view of what it changed."""
    if mlflow is None:
        return function

    @functools.wraps(function)
    def traced(state):
        with span(name, "CHAIN") as current:
            update = function(state)
            current.set_outputs(summary(update))
            return update

    return traced
