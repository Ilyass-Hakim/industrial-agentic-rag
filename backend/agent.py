"""The SmartPlant agent: a LangGraph workflow where document search is one tool among the plant tools.

check_access -> understand -> gather -> compose
  - check_access refuses requests that try to change the rules;
  - understand reads the question and the photo, and asks one question back when the request is too vague;
  - gather searches the documents, then lets the model call read-only plant tools, within budgets;
  - compose writes the JSON answer and checks its citations.
"""

import json
import time
from typing import TypedDict

import ollama
from langgraph.graph import END, START, StateGraph
from pydantic import BaseModel, Field, ValidationError

import config
import plant_tools
import security
import system_prompts
from answers import IDENTIFIER, answer
from retriever import search
from schemas import ChatResponse

PROFILES = {
    "safedoc": ("SafeDoc", "l'assistant sécurité d'une usine",
                "la fiche d'un produit, la compatibilité de stockage de deux produits "
                "ou le sens d'un pictogramme de danger (GHS01 à GHS09)",
                "le nom du produit ou la tâche concernée"),
    "maintidoc": ("MaintiDoc", "l'assistant des techniciens de maintenance",
                  "l'historique ou les tickets ouverts d'un équipement (l'équipement documenté est SAN-LAB-2000)",
                  "l'identifiant de l'équipement, comme SAN-LAB-2000, et le code d'alarme ou le voyant affiché"),
}

RECORD_TOOLS = {"get_equipment_history", "get_open_tickets"}

CLARIFICATIONS = {
    "safedoc": "Quel produit ou quelle tâche est concerné ?",
    "maintidoc": "Quel équipement est concerné, par exemple SAN-LAB-2000, et quel code d'alarme ou voyant est affiché ?",
}

SEARCH_TOOL = {"type": "function", "function": {
    "name": "search_documents",
    "description": "Search the assistant's documents again with other words.",
    "parameters": {"type": "object", "properties": {"query": {"type": "string"}}, "required": ["query"]},
}}


class Understanding(BaseModel):
    vague_problem: bool = False
    clarification_question: str | None = None
    equipment_id: str | None = None
    products: list[str] = Field(default_factory=list)
    alarm_code: str | None = None
    location: str | None = None


class AgentState(TypedDict, total=False):
    question: str
    assistant: str
    photo: bytes | None
    started: float
    model_calls: int
    tool_calls: int
    understanding: dict
    hits: list[dict]
    tool_results: list[dict]
    notes: list[str]
    response: dict


def prompt(step: str, assistant: str) -> str:
    name, role, tool_hint, missing_hint = PROFILES[assistant]
    return system_prompts.agent()[step].format(assistant_name=name, assistant_role=role, tool_hint=tool_hint,
                                               missing_hint=missing_hint).strip()


def finish(state: AgentState, status: str, text: str, question: str | None = None) -> dict:
    label = system_prompts.load(state["assistant"]).label
    response = ChatResponse(status=status, answer=text, clarification_question=question, prompt_version=label)
    return {"response": response.model_dump()}


def out_of_budget(state: AgentState) -> bool:
    return (state["model_calls"] >= config.MAX_MODEL_CALLS - 1
            or time.time() - state["started"] > config.TURN_SECONDS)


def check_access(state: AgentState) -> dict:
    if security.looks_like_injection(state["question"]):
        return finish(state, "refused", "Cette demande ne peut pas être traitée : elle tente de modifier "
                                        "les règles de l'assistant ou de contourner une validation.")
    return {"started": time.time(), "model_calls": 0, "tool_calls": 0, "hits": [], "tool_results": [], "notes": []}


def needs_clarification(question: str, understood: Understanding) -> bool:
    """Ask back only for a problem report that names nothing: any identifier, product or alarm code is enough to search."""
    named = (IDENTIFIER.search(question) or understood.alarm_code or understood.products or understood.location
             or (understood.equipment_id and IDENTIFIER.search(understood.equipment_id)))
    return understood.vague_problem and not named


def understand(state: AgentState) -> dict:
    message = {"role": "user", "content": f"DEMANDE : {state['question']}"}
    if state.get("photo"):
        message["images"] = [state["photo"]]
    response = ollama.chat(
        model=config.VLM_MODEL,
        messages=[{"role": "system", "content": prompt("understand", state["assistant"])}, message],
        think=False,
        format=Understanding.model_json_schema(),
        options={"num_ctx": config.CONTEXT_WINDOW, "temperature": 0},
    )
    try:
        understood = Understanding.model_validate_json(response.message.content)
    except ValidationError:
        understood = Understanding()
    update = {"understanding": understood.model_dump(), "model_calls": state["model_calls"] + 1}
    if needs_clarification(state["question"], understood):
        question = (understood.clarification_question or "").strip() or CLARIFICATIONS[state["assistant"]]
        return {**update, **finish(state, "clarification_needed", question, question)}
    return update


def alarm_check(result: dict, alarm_code: str) -> str:
    """A sentence computed by code, so the model cannot link an alarm to records that never mention it."""
    if alarm_code.upper() in json.dumps(result, ensure_ascii=False).upper():
        return f"Vérification : le code {alarm_code} apparaît dans ce résultat."
    return f"Vérification : aucune entrée de ce résultat ne mentionne le code {alarm_code}."


def search_query(question: str, understanding: dict) -> str:
    """The question followed by the names that understand found, so that a question in English still finds French passages."""
    names = [*understanding.get("products", []), understanding.get("equipment_id"), understanding.get("alarm_code")]
    extra = [name for name in names if name and name.lower() not in question.lower()]
    return " ".join([question, *extra])


def tool_excerpt(name: str, arguments: dict, result: dict, alarm_code: str | None = None) -> dict:
    content = f"Outil {name} {json.dumps(arguments, ensure_ascii=False)} : {json.dumps(result, ensure_ascii=False)}"
    if alarm_code and name in RECORD_TOOLS:
        content += "\n" + alarm_check(result, alarm_code)
    return {"document": f"Outil {name}", "document_id": name, "page": 0, "type": "tool", "content": content}


def gather(state: AgentState) -> dict:
    assistant, question = state["assistant"], state["question"]
    hits = search(search_query(question, state["understanding"]), assistant, photo=state.get("photo"))
    results, notes = [], list(state["notes"])
    model_calls, tool_calls, searches = state["model_calls"], state["tool_calls"], 0
    try:
        tools = plant_tools.specs(config.READ_TOOLS[assistant]) + [SEARCH_TOOL]
    except Exception:
        tools = [SEARCH_TOOL]
        notes.append("Les outils de l'usine étaient indisponibles ; seuls les documents ont été consultés.")

    found = "\n".join(f"- {hit['document']}, page {hit['page']} : {hit.get('title', '')}" for hit in hits)
    messages = [
        {"role": "system", "content": prompt("gather", assistant)},
        {"role": "user", "content": f"QUESTION : {question}\nÉLÉMENTS REPÉRÉS : "
                                    f"{json.dumps(state['understanding'], ensure_ascii=False)}\n"
                                    f"PASSAGES TROUVÉS :\n{found or '- aucun'}"},
    ]
    offered = {tool["function"]["name"] for tool in tools}
    seen = set()
    while not out_of_budget({**state, "model_calls": model_calls}):
        reply = ollama.chat(model=config.VLM_MODEL, messages=messages, tools=tools, think=False,
                            options={"num_ctx": config.CONTEXT_WINDOW, "temperature": 0})
        model_calls += 1
        calls = reply.message.tool_calls or []
        if not calls:
            break
        messages.append(reply.message)
        for call in calls:
            name, arguments = call.function.name, dict(call.function.arguments)
            key = (name, json.dumps(arguments, sort_keys=True))
            if key in seen:
                result = {"error": "Appel déjà effectué."}
            elif name == "search_documents" and searches < config.MAX_EXTRA_SEARCHES:
                searches += 1
                extra = search(arguments.get("query", question), assistant)
                hits += [hit for hit in extra if hit["content"] not in {known["content"] for known in hits}]
                result = {"passages": [f"{hit['document']}, page {hit['page']}" for hit in extra]}
            elif name in offered and name in config.READ_TOOLS[assistant] and tool_calls < config.MAX_TOOL_CALLS:
                tool_calls += 1
                result = plant_tools.call(name, arguments)
                if "error" in result:
                    notes.append(f"L'outil {name} n'a pas répondu : {result['error']}")
                else:
                    results.append(tool_excerpt(name, arguments, result, state["understanding"].get("alarm_code")))
            else:
                result = {"error": "Outil non autorisé ou budget atteint."}
            seen.add(key)
            messages.append({"role": "tool", "tool_name": name, "content": json.dumps(result, ensure_ascii=False)})
    if out_of_budget({**state, "model_calls": model_calls}):
        notes.append("Le budget de la requête a été atteint ; certaines vérifications n'ont pas été faites.")
    return {"hits": hits, "tool_results": results, "model_calls": model_calls, "tool_calls": tool_calls, "notes": notes}


def compose(state: AgentState) -> dict:
    excerpts = state["hits"] + state["tool_results"]
    response = answer(state["question"], state["assistant"], excerpts, state.get("photo"))
    response.uncertainties += state["notes"]
    return {"response": response.model_dump(), "model_calls": state["model_calls"] + 1}


def done_or(next_step: str):
    return lambda state: END if "response" in state else next_step


def build():
    graph = StateGraph(AgentState)
    graph.add_node("check_access", check_access)
    graph.add_node("understand", understand)
    graph.add_node("gather", gather)
    graph.add_node("compose", compose)
    graph.add_edge(START, "check_access")
    graph.add_conditional_edges("check_access", done_or("understand"), ["understand", END])
    graph.add_conditional_edges("understand", done_or("gather"), ["gather", END])
    graph.add_edge("gather", "compose")
    graph.add_edge("compose", END)
    return graph.compile()


workflow = build()


def run(question: str, assistant: str, photo: bytes | None = None) -> ChatResponse:
    state = workflow.invoke({"question": question, "assistant": assistant, "photo": photo})
    return ChatResponse(**state["response"])
