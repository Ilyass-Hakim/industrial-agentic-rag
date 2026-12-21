"""The SmartPlant agent: a LangGraph workflow where document search is one tool among the plant tools.

check_access -> understand -> gather -> compose
                                     -> draft -> await_approval -> execute
  - check_access refuses a role that may not use the assistant, and requests that try to change the rules;
  - understand reads the question and the photo, and asks one question back when the request is too vague;
  - gather searches the documents, then lets the model call read-only plant tools, within budgets;
  - compose writes the JSON answer and checks its citations;
  - draft prepares a ticket or an incident report when the request asks for one;
  - await_approval pauses the graph until a person decides, with the state kept in SQLite;
  - execute signs the approval and calls the MCP tool, which checks the signature.

Access rules follow the site rules (Reglement de securite du site, p. 1): MaintiDoc is for maintenance technicians;
an action is approved by the person who asked for it, and a safety manager may also approve incident reports.
"""

import json
import re
import sqlite3
import time
import uuid
from typing import TypedDict

import ollama
from langgraph.checkpoint.sqlite import SqliteSaver
from langgraph.graph import END, START, StateGraph
from langgraph.types import Command, interrupt
from pydantic import BaseModel, Field, ValidationError

import approval_tokens
import config
import plant_tools
import security
import system_prompts
import tracking
from answers import IDENTIFIER, answer, build_context, group_sources, to_citation
from retriever import search
from schemas import ChatResponse, Citation, IncidentDraft, TicketDraft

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

POLITE = r"\s*(?:(?:peux|pouvez|pourrais|pourriez)[- ](?:tu|vous)\s+|merci de\s+|je (?:veux|voudrais|souhaite)\s+|please\s+|can you\s+)?"
ACTION_REQUESTS = {
    "create_ticket": re.compile(
        rf"^{POLITE}(?:(?:cr[ée]|ouvr|pr[ée]par|r[ée]dig)(?:e|es|ez|er|ir)\s+(?:un|le|une)\s+(?:nouveau\s+)?ticket"
        rf"|(?:create|open)\s+(?:a|the)\s+ticket)", re.IGNORECASE),
    "report_incident": re.compile(
        rf"^{POLITE}(?:(?:d[ée]clar|signal|enregistr)(?:e|es|ez|er)\s+(?:un|une|l')\s*incident"
        rf"|report\s+(?:an|the)\s+incident)", re.IGNORECASE),
}

DRAFTS = {
    "create_ticket": (TicketDraft, "draft_ticket", "Brouillon de ticket de maintenance :",
                      "Le ticket sera créé seulement après votre approbation."),
    "report_incident": (IncidentDraft, "draft_incident", "Brouillon de déclaration d'incident :",
                        "La déclaration sera enregistrée seulement après votre approbation."),
}

FIELD_LABELS = {"equipment_id": "Équipement", "title": "Titre", "location": "Lieu", "severity": "Gravité",
                "description": "Description"}

DONE = {
    "create_ticket": ("ticket_id", "Ticket {id} créé pour {equipment_id} : {title}."),
    "report_incident": ("incident_id", "Incident {id} déclaré ({location}, gravité {severity})."),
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
    request_id: str
    user: dict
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
    proposed_action: dict
    decision: dict
    response: dict


def prompt(step: str, assistant: str) -> str:
    name, role, tool_hint, missing_hint = PROFILES[assistant]
    return system_prompts.agent()[step].format(assistant_name=name, assistant_role=role, tool_hint=tool_hint,
                                               missing_hint=missing_hint).strip()


def finish(state: AgentState, status: str, text: str, **fields) -> dict:
    label = system_prompts.load(state["assistant"]).label
    return {"response": ChatResponse(status=status, answer=text, prompt_version=label, **fields).model_dump()}


def out_of_budget(state: AgentState) -> bool:
    return (state["model_calls"] >= config.MAX_MODEL_CALLS - 1
            or time.time() - state["started"] > config.TURN_SECONDS)


def check_access(state: AgentState) -> dict:
    role, assistant = state["user"]["role"], state["assistant"]
    if role not in config.ASSISTANT_ROLES[assistant]:
        return finish(state, "refused", f"Votre rôle ({config.ROLE_LABELS[role]}) ne donne pas accès à "
                                        f"{PROFILES[assistant][0]}. Demandez l'accès à un administrateur.")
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
        return {**update, **finish(state, "clarification_needed", question, clarification_question=question)}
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
    query = search_query(question, state["understanding"])
    with tracking.span("search", "RETRIEVER", query=query, assistant=assistant) as current:
        hits = search(query, assistant, photo=state.get("photo"))
        if current:
            current.set_outputs([f"{hit['document']}, p. {hit['page']}" for hit in hits])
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


def requested_action(state: AgentState) -> str | None:
    """The write action of this assistant, when the request opens by asking for it, as in "Crée un ticket"."""
    tool = config.WRITE_TOOLS[state["assistant"]]
    return tool if ACTION_REQUESTS[tool].match(state["question"]) else None


def draft_text(tool: str, arguments: dict) -> str:
    _, _, intro, outro = DRAFTS[tool]
    lines = "\n".join(f"- {FIELD_LABELS[key]} : {value}" for key, value in arguments.items())
    return f"{intro}\n{lines}\n\n{outro}"


def draft(state: AgentState) -> dict:
    tool = requested_action(state)
    schema, step, _, _ = DRAFTS[tool]
    sources = group_sources(state["hits"] + state["tool_results"])
    reply = ollama.chat(
        model=config.VLM_MODEL,
        messages=[{"role": "system", "content": prompt(step, state["assistant"])},
                  {"role": "user", "content": f"CONTEXTE :\n{build_context(sources)}\n\nDEMANDE : {state['question']}"}],
        think=False,
        format=schema.model_json_schema(),
        options={"num_ctx": config.CONTEXT_WINDOW, "temperature": 0},
    )
    try:
        drafted = schema.model_validate_json(reply.message.content)
    except ValidationError:
        return finish(state, "not_found", "Je n'ai pas pu préparer le brouillon. Reformulez la demande "
                                          "en citant l'équipement ou le lieu concerné.")
    arguments = drafted.model_dump(exclude={"sources"})
    cited = [number for number in dict.fromkeys(drafted.sources) if 1 <= number <= len(sources)]
    action = {"approval_id": state["request_id"], "tool": tool, "arguments": arguments}
    response = finish(state, "approval_required", draft_text(tool, arguments),
                      citations=[to_citation(sources[number - 1]) for number in cited],
                      uncertainties=state["notes"], proposed_action=action)
    return {**response, "proposed_action": action, "model_calls": state["model_calls"] + 1}


def await_approval(state: AgentState) -> dict:
    return {"decision": interrupt(state["proposed_action"])}


def execute(state: AgentState) -> dict:
    action, decision = state["proposed_action"], state["decision"]
    if not decision.get("approved"):
        return finish(state, "answered", "Action annulée : rien n'a été enregistré.")
    token = approval_tokens.sign(action["approval_id"], action["tool"], action["arguments"], decision["user"])
    result = plant_tools.call(action["tool"], {**action["arguments"], "approval_token": token})
    if "error" in result:
        return finish(state, "refused", f"L'action n'a pas été exécutée : {result['error']}")
    key, template = DONE[action["tool"]]
    text = template.format(id=result[key], **action["arguments"])
    if result.get("already_created"):
        text += " Elle avait déjà été enregistrée pour cette approbation."
    citation = Citation(document_id=action["tool"], document=f"Outil {action['tool']}", page=0,
                        element_id=action["tool"])
    return finish(state, "answered", text, citations=[citation])


def done_or(next_step: str):
    return lambda state: END if "response" in state else next_step


def build():
    graph = StateGraph(AgentState)
    for name, function in (("check_access", check_access), ("understand", understand), ("gather", gather),
                           ("compose", compose), ("draft", draft), ("execute", execute)):
        graph.add_node(name, tracking.step(name, function))
    graph.add_node("await_approval", await_approval)
    graph.add_edge(START, "check_access")
    graph.add_conditional_edges("check_access", done_or("understand"), ["understand", END])
    graph.add_conditional_edges("understand", done_or("gather"), ["gather", END])
    graph.add_conditional_edges("gather", lambda state: "draft" if requested_action(state) else "compose",
                                ["draft", "compose"])
    graph.add_edge("compose", END)
    graph.add_conditional_edges("draft", lambda state: "await_approval" if "proposed_action" in state else END,
                                ["await_approval", END])
    graph.add_edge("await_approval", "execute")
    graph.add_edge("execute", END)
    config.CHECKPOINTS_DB.parent.mkdir(parents=True, exist_ok=True)
    connection = sqlite3.connect(config.CHECKPOINTS_DB, check_same_thread=False)
    return graph.compile(checkpointer=SqliteSaver(connection))


workflow = build()


def thread(request_id: str) -> dict:
    return {"configurable": {"thread_id": request_id}}


def traced_response(current, state: dict) -> ChatResponse:
    response = ChatResponse(**state["response"])
    if current:
        current.set_outputs(response.model_dump(include={"status", "answer", "citations", "proposed_action"}))
    return response


def run(question: str, assistant: str, user: dict, photo: bytes | None = None) -> ChatResponse:
    request_id = uuid.uuid4().hex
    with tracking.span("request", "AGENT", question=question, assistant=assistant, role=user["role"],
                       photo=photo is not None, request_id=request_id) as current:
        state = workflow.invoke(
            {"request_id": request_id, "user": user, "question": question, "assistant": assistant, "photo": photo},
            thread(request_id),
        )
        return traced_response(current, state)


def decide(approval_id: str, approved: bool, user: dict) -> ChatResponse:
    """Resume a paused request with a person's decision.

    Raises LookupError when nothing waits under this id, and PermissionError when this user may not decide.
    """
    snapshot = workflow.get_state(thread(approval_id))
    if not snapshot.interrupts:
        raise LookupError(approval_id)
    tool = snapshot.values["proposed_action"]["tool"]
    if user["id"] != snapshot.values["user"]["id"] and user["role"] not in config.APPROVER_ROLES[tool]:
        raise PermissionError(tool)
    decision = {"approved": approved, "user": user["email"] or user["id"]}
    with tracking.span("decision", "AGENT", approval_id=approval_id, tool=tool, approved=approved) as current:
        state = workflow.invoke(Command(resume=decision), thread(approval_id))
        return traced_response(current, state)
