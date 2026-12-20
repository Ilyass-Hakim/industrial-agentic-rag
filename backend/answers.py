"""Ask the model for a JSON answer and keep only the citations that point to real excerpts."""

import re

import ollama
from pydantic import ValidationError

import config
import system_prompts
from schemas import ChatResponse, Citation, ModelAnswer

MARKERS = re.compile(r"(?:\s*\[\d+(?:\s*,\s*\d+)*\])+")
NUMBER = re.compile(r"\d+")
FIGURE = re.compile(r"\bFIG-\d+\b")
IDENTIFIER = re.compile(r"\b[A-Z]{1,5}(?:-[A-Z]+)*-?\d+\b", re.IGNORECASE)
FALLBACK = ("Je n'ai pas pu produire une réponse fiable à partir des documents. "
            "Reformulez la question ou contactez le responsable du site.")


def group_sources(hits: list[dict]) -> list[list[dict]]:
    """The passages grouped by source, so that one page or one tool gets one number, in ranking order."""
    groups: dict[str, list[dict]] = {}
    for hit in hits:
        groups.setdefault(source_label(hit), []).append(hit)
    return list(groups.values())


def build_context(sources: list[list[dict]]) -> str:
    """The sources as numbered excerpts, each passage starting with its document and page."""
    return "\n\n".join(f"[{i}] " + "\n".join(hit["content"] for hit in group)
                       for i, group in enumerate(sources, start=1))


def element_id(hit: dict) -> str:
    """The tool name of a tool result, the figure label of a picture or page description, or the kind."""
    if hit["type"] == "tool":
        return hit["document_id"]
    found = FIGURE.search(hit["content"]) if hit["type"] in ("image", "page") else None
    return found.group() if found else hit["type"]


def source_label(hit: dict) -> str:
    """"FDS Acetone, p. 4" for a passage, or the tool name alone for a tool result."""
    return f"{hit['document']}, p. {hit['page']}" if hit["page"] else hit["document"]


def to_citation(group: list[dict]) -> Citation:
    """One citation per source: its figure label when it has one, and its picture when it has one."""
    first = group[0]
    labels = [element_id(hit) for hit in group]
    image = next((hit for hit in group if hit["type"] == "image"), None)
    return Citation(
        document_id=first["document_id"],
        document=first["document"],
        page=first["page"],
        element_id=next((label for label in labels if FIGURE.fullmatch(label)), labels[0]),
        image_url=f"/images/{image['image']}" if image else None,
    )


def ask_model(prompt: system_prompts.Prompt, question: str, sources: list[list[dict]], images: list) -> ModelAnswer | None:
    """The model's answer as validated JSON, with one retry, or None."""
    message = {"role": "user", "content": f"CONTEXTE :\n{build_context(sources)}\n\nQUESTION : {question}"}
    if images:
        message["images"] = images
    for _ in range(2):
        response = ollama.chat(
            model=config.VLM_MODEL,
            messages=[{"role": "system", "content": prompt.system}, message],
            think=False,
            format=ModelAnswer.model_json_schema(),
            options={"num_ctx": config.CONTEXT_WINDOW, "temperature": config.TEMPERATURE},
        )
        try:
            return ModelAnswer.model_validate_json(response.message.content)
        except ValidationError:
            continue
    return None


def recover_sources(text: str, question: str, sources: list[list[dict]]) -> list[int]:
    """The sources that contain the identifiers the answer adds to the question, such as INC-117 or FIG-03."""
    asked = {token.upper() for token in IDENTIFIER.findall(question)}
    found = {token.upper() for token in IDENTIFIER.findall(text)}
    tokens = (found - asked) or found
    return [number for number, group in enumerate(sources, start=1)
            if any(token in hit["content"].upper() for hit in group for token in tokens)]


def verify(raw: ModelAnswer, sources: list[list[dict]], question: str = "") -> tuple[str, list[int], list[str]]:
    """Turn the [n] markers into readable sources and keep only numbers that match an excerpt.

    Returns the answer text, the cited excerpt numbers and the uncertainties.
    """
    valid = range(1, len(sources) + 1)
    cited, unknown = [], []

    def replace(match: re.Match) -> str:
        numbers = [int(number) for number in NUMBER.findall(match.group())]
        unknown.extend(number for number in numbers if number not in valid)
        good = [number for number in numbers if number in valid]
        cited.extend(number for number in good if number not in cited)
        labels = dict.fromkeys(source_label(sources[n - 1][0]) for n in good)
        return f" ({' ; '.join(labels)})" if labels and raw.status == "answered" else ""

    text = MARKERS.sub(replace, raw.answer).strip()
    cited.extend(number for number in raw.sources if number in valid and number not in cited)
    uncertainties = list(raw.uncertainties)
    if unknown or any(number not in valid for number in raw.sources):
        uncertainties.append("Des références qui ne correspondaient à aucun extrait ont été retirées.")
    if raw.status == "answered" and not cited:
        cited = recover_sources(text, question, sources)
        uncertainties.append("Les sources ont été retrouvées à partir des références de la réponse."
                             if cited else "Aucune source vérifiée ne soutient cette réponse.")
    return text, cited, uncertainties


def answer(question: str, assistant: str, hits: list[dict], photo: bytes | None = None) -> ChatResponse:
    """The full answer of an assistant: JSON from the model, then citation checks."""
    prompt = system_prompts.load(assistant)
    images = [str(config.IMAGES_DIR / hit["image"]) for hit in hits[:3] if hit["type"] == "image"]
    images = images[:config.MAX_CONTEXT_IMAGES]
    if photo:
        images.append(photo)

    sources = group_sources(hits)
    raw = ask_model(prompt, question, sources, images)
    if raw is None:
        return ChatResponse(status="not_found", answer=FALLBACK, prompt_version=prompt.label,
                            uncertainties=["La réponse du modèle n'était pas un JSON valide."])

    text, cited, uncertainties = verify(raw, sources, question)
    if raw.status == "clarification_needed":
        return ChatResponse(status="clarification_needed", answer=text, clarification_question=text,
                            uncertainties=list(raw.uncertainties), prompt_version=prompt.label)
    citations = [to_citation(sources[number - 1]) for number in cited] if raw.status == "answered" else []
    return ChatResponse(
        status=raw.status,
        answer=text,
        citations=citations,
        uncertainties=uncertainties,
        prompt_version=prompt.label,
    )
