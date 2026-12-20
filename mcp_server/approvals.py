"""Check the approval tokens that the backend signs when a person approves an action."""

import base64
import hashlib
import hmac
import json
import os
import time

from mcp.server.mcpserver.exceptions import ToolError


class ApprovalError(ToolError):
    pass


def verify(token: str, tool: str, arguments: dict) -> dict:
    """The approval behind a token, when its signature, tool, arguments and expiry all match.

    A token is "<base64 payload>.<hex HMAC-SHA256 of the payload>", signed with APPROVAL_SECRET.
    """
    secret = os.environ["APPROVAL_SECRET"].encode()
    try:
        body, signature = token.rsplit(".", 1)
        payload = json.loads(base64.urlsafe_b64decode(body + "=" * (-len(body) % 4)))
    except (ValueError, json.JSONDecodeError) as error:
        raise ApprovalError("Jeton d'approbation illisible.") from error
    expected = hmac.new(secret, body.encode(), hashlib.sha256).hexdigest()
    if not hmac.compare_digest(expected, signature):
        raise ApprovalError("Signature du jeton d'approbation invalide.")
    if payload.get("tool") != tool or payload.get("arguments") != arguments:
        raise ApprovalError("L'action ne correspond pas à celle qui a été approuvée.")
    if payload.get("expires", 0) < time.time():
        raise ApprovalError("L'approbation a expiré.")
    return payload
