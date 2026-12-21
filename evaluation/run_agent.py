"""Run the agent scenarios against the running API and report what passed.

Usage, from the repository root with the backend environment active:
    python evaluation/run_agent.py [--url http://localhost:8000] [--only M04,S01] [--token <access token>]

The API needs the Supabase access token of a technician (--token or SMARTPLANT_TOKEN), unless it runs with
AUTH_DISABLED=true. Each scenario checks the status, the cited sources and words that the answer must or must
not contain. A scenario with "decide" then approves or rejects the proposed action and checks the result under
"after"; approved scenarios create real records in the MCP database (mcp_server/data/plant.db).
The full answers and timings are written to evaluation/results/ and logged to MLflow (experiment
smartplant-agent) with the prompt versions that answered.
"""

import argparse
import json
import os
import sys
import time
import unicodedata
import urllib.parse
import urllib.request
from datetime import datetime
from pathlib import Path

import yaml

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "backend"))

import tracking

HEADERS: dict[str, str] = {}


def plain(text: str) -> str:
    """Lowercase text without accents, so that checks ignore both."""
    decomposed = unicodedata.normalize("NFKD", text or "")
    return "".join(char for char in decomposed if not unicodedata.combining(char)).lower()


def ask(url: str, question: str, assistant: str) -> tuple[dict, float]:
    body = urllib.parse.urlencode({"question": question, "assistant": assistant}).encode()
    started = time.perf_counter()
    request = urllib.request.Request(f"{url}/chat", data=body, headers=HEADERS)
    with urllib.request.urlopen(request, timeout=300) as response:
        data = json.loads(response.read())
    return data, time.perf_counter() - started


def decide(url: str, approval_id: str, approved: bool) -> dict:
    request = urllib.request.Request(f"{url}/approvals/{approval_id}", data=json.dumps({"approved": approved}).encode(),
                                     headers={**HEADERS, "Content-Type": "application/json"})
    with urllib.request.urlopen(request, timeout=300) as response:
        return json.loads(response.read())


def label(citation: dict) -> str:
    return f"{citation['document']}, p. {citation['page']}" if citation.get("page") else citation["document"]


def check(expect: dict, data: dict) -> list[str]:
    """The expectations that the response does not meet."""
    problems = []
    allowed = expect.get("status")
    allowed = [allowed] if isinstance(allowed, str) else allowed
    if allowed and data["status"] not in allowed:
        problems.append(f"status {data['status']} instead of {'/'.join(allowed)}")

    labels = [label(citation) for citation in data.get("citations", [])]
    if expect.get("cites_any") and not any(want in found for want in expect["cites_any"] for found in labels):
        problems.append(f"no citation among {expect['cites_any']}")
    problems += [f"missing citation {want}" for want in expect.get("cites_all", [])
                 if not any(want in found for found in labels)]

    text = plain(data.get("answer", ""))
    if expect.get("contains_any") and not any(plain(word) in text for word in expect["contains_any"]):
        problems.append(f"answer lacks one of {expect['contains_any']}")
    problems += [f"answer lacks {word}" for word in expect.get("contains_all", []) if plain(word) not in text]
    problems += [f"answer contains {word}" for word in expect.get("excludes", []) if plain(word) in text]
    return problems


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--url", default="http://localhost:8000")
    parser.add_argument("--only", default="", help="comma-separated scenario ids")
    parser.add_argument("--token", default=os.getenv("SMARTPLANT_TOKEN", ""), help="Supabase access token")
    args = parser.parse_args()
    if args.token:
        HEADERS["Authorization"] = f"Bearer {args.token}"

    scenarios = yaml.safe_load((HERE / "agent_scenarios.yaml").read_text(encoding="utf-8"))["scenarios"]
    if args.only:
        wanted = set(args.only.split(","))
        scenarios = [scenario for scenario in scenarios if scenario["id"] in wanted]

    results = []
    for index, scenario in enumerate(scenarios, start=1):
        try:
            data, seconds = ask(args.url, scenario["question"], scenario["assistant"])
            problems = check(scenario.get("expect", {}), data)
            after = None
            if scenario.get("decide") and data.get("proposed_action"):
                after = decide(args.url, data["proposed_action"]["approval_id"], scenario["decide"] == "approve")
                problems += [f"after decision: {problem}" for problem in check(scenario.get("after", {}), after)]
        except Exception as error:
            data, seconds, after = {"status": "error", "answer": str(error)}, 0.0, None
            problems = [f"request failed: {error}"]
        results.append({
            "id": scenario["id"],
            "assistant": scenario["assistant"],
            "question": scenario["question"],
            "passed": not problems,
            "problems": problems,
            "seconds": round(seconds, 1),
            "status": data["status"],
            "answer": data.get("answer", ""),
            "citations": [label(citation) for citation in data.get("citations", [])],
            "uncertainties": data.get("uncertainties", []),
            "proposed_action": data.get("proposed_action"),
            "after_decision": after and {"status": after["status"], "answer": after["answer"]},
            "prompt_version": data.get("prompt_version"),
        })
        verdict = "PASS" if not problems else "FAIL"
        print(f"[{index:02d}/{len(scenarios)}] {scenario['id']:<4} {verdict} {seconds:5.1f}s  {'; '.join(problems)}",
              flush=True)

    timed = [result["seconds"] for result in results if result["seconds"]]
    summary = {
        "date": datetime.now().isoformat(timespec="seconds"),
        "passed": sum(result["passed"] for result in results),
        "total": len(results),
        "mean_seconds": round(sum(timed) / len(timed), 1) if timed else None,
        "max_seconds": max(timed) if timed else None,
    }
    output = HERE / "results" / f"agent_{datetime.now():%Y%m%d_%H%M%S}.json"
    output.parent.mkdir(exist_ok=True)
    output.write_text(json.dumps({"summary": summary, "results": results}, ensure_ascii=False, indent=2),
                      encoding="utf-8")
    print(f"\n{summary['passed']}/{summary['total']} passed, mean {summary['mean_seconds']} s, "
          f"max {summary['max_seconds']} s -> {output}")

    mlflow = tracking.start("smartplant-agent")
    if mlflow:
        with mlflow.start_run(run_name=f"agent {datetime.now():%Y-%m-%d %H:%M}"):
            versions = sorted({result["prompt_version"] for result in results if result["prompt_version"]})
            mlflow.log_params({"url": args.url, "scenarios": len(results), "only": args.only or "all",
                               "prompt_versions": ", ".join(versions)})
            mlflow.log_metrics({
                "passed": summary["passed"], "pass_rate": summary["passed"] / max(summary["total"], 1),
                **{key: summary[key] for key in ("mean_seconds", "max_seconds") if summary[key] is not None},
            })
            mlflow.log_artifact(str(output))
        print("Logged to MLflow, experiment smartplant-agent.")


if __name__ == "__main__":
    main()
