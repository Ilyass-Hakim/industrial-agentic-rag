"""Versioned system prompts, one YAML file per assistant in prompts/."""

from dataclasses import dataclass
from functools import lru_cache

import yaml

import config


@dataclass(frozen=True)
class Prompt:
    assistant: str
    version: int
    system: str

    @property
    def label(self) -> str:
        return f"{self.assistant}/v{self.version}"


@lru_cache
def load(assistant: str) -> Prompt:
    """The prompt file chosen for an assistant in config.PROMPT_FILES."""
    path = config.PROMPTS_DIR / config.PROMPT_FILES[assistant]
    data = yaml.safe_load(path.read_text(encoding="utf-8"))
    return Prompt(assistant=data["assistant"], version=data["version"], system=data["system"].strip())


@lru_cache
def agent() -> dict:
    """The prompts of the agent steps (understand, gather) and their version."""
    path = config.PROMPTS_DIR / config.AGENT_PROMPT_FILE
    return yaml.safe_load(path.read_text(encoding="utf-8"))
