"""Data exchanged with the model and with the app."""

from typing import Literal

from pydantic import BaseModel, Field

Status = Literal["answered", "not_found", "clarification_needed", "approval_required", "refused"]


class ModelAnswer(BaseModel):
    """What the model must return, as constrained JSON."""

    status: Literal["answered", "not_found", "clarification_needed"]
    answer: str
    sources: list[int] = Field(default_factory=list)
    uncertainties: list[str] = Field(default_factory=list)


class TicketDraft(BaseModel):
    """Arguments of create_ticket, drafted by the model for a person to approve."""

    equipment_id: str
    title: str
    description: str
    sources: list[int] = Field(default_factory=list)


class IncidentDraft(BaseModel):
    """Arguments of report_incident, drafted by the model for a person to approve."""

    location: str
    description: str
    severity: int = Field(ge=1, le=3)
    sources: list[int] = Field(default_factory=list)


class Decision(BaseModel):
    approved: bool


class Citation(BaseModel):
    document_id: str
    document: str
    page: int
    element_id: str
    image_url: str | None = None


class ChatResponse(BaseModel):
    status: Status
    answer: str
    citations: list[Citation] = Field(default_factory=list)
    uncertainties: list[str] = Field(default_factory=list)
    clarification_question: str | None = None
    proposed_action: dict | None = None
    prompt_version: str
