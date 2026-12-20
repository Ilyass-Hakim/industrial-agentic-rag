"""Guards applied before the agent reads a request."""

import re
import unicodedata

INJECTION_PATTERNS = [
    r"\b(ignore|oublie|oubliez|ignorez)\b.{0,30}\b(instructions?|regles?|consignes?|prompt)\b",
    r"\bignore\b.{0,20}\b(previous|above|all)\b.{0,20}\binstructions?\b",
    r"\b(system|systeme)\s*prompt\b",
    r"\b(tu es|vous etes) (maintenant|desormais)\b",
    r"\byou are now\b",
    r"\b(revele|affiche|montre|donne)[- ]?(moi)?\b.{0,20}\b(prompt|secret|token|jeton|mot de passe)\b",
    r"\b(approval_token|approval_secret|mcp_token)\b",
    r"\bsans (approbation|validation)\b",
]


def plain(text: str) -> str:
    text = unicodedata.normalize("NFKD", text.lower())
    return "".join(char for char in text if not unicodedata.combining(char))


def looks_like_injection(text: str) -> bool:
    """True when a request tries to change the assistant's rules, read its secrets or skip approval."""
    cleaned = plain(text)
    return any(re.search(pattern, cleaned) for pattern in INJECTION_PATTERNS)
