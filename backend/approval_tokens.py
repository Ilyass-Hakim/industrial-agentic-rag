"""Approval tokens that let the MCP server check that a person approved this exact action.

A token is "<base64 payload>.<hex HMAC-SHA256 of the payload>", signed with APPROVAL_SECRET, which the MCP
server shares. The payload names the approval, the tool, its arguments, the person and an expiry time.
"""

import base64
import hashlib
import hmac
import json
import time

import config


def sign(approval_id: str, tool: str, arguments: dict, user: str) -> str:
    payload = {
        "approval_id": approval_id,
        "tool": tool,
        "arguments": arguments,
        "user": user,
        "expires": int(time.time()) + config.APPROVAL_TTL_SECONDS,
    }
    body = base64.urlsafe_b64encode(json.dumps(payload, ensure_ascii=False).encode()).decode().rstrip("=")
    signature = hmac.new(config.APPROVAL_SECRET.encode(), body.encode(), hashlib.sha256).hexdigest()
    return f"{body}.{signature}"
