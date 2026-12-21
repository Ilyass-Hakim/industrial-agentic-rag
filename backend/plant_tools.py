"""Client of the MCP server: the plant tools seen by the agent."""

import asyncio
import json
from functools import lru_cache

import httpx2
from mcp import Client
from mcp.client.streamable_http import streamable_http_client

import config
import tracking


async def _with_client(action):
    http = httpx2.AsyncClient(headers={"Authorization": f"Bearer {config.MCP_TOKEN}"}, timeout=30)
    async with http:
        async with Client(streamable_http_client(config.MCP_URL, http_client=http)) as client:
            return await action(client)


@lru_cache
def specs(names: tuple[str, ...]) -> list[dict]:
    """The named MCP tools as Ollama function specs."""
    async def action(client):
        listed = await client.list_tools()
        return [
            {"type": "function", "function": {
                "name": tool.name, "description": tool.description or "", "parameters": tool.input_schema,
            }}
            for tool in listed.tools if tool.name in names
        ]
    return asyncio.run(_with_client(action))


def call(name: str, arguments: dict) -> dict:
    """The result of one tool call, or {"error": message} when the tool refused or failed.

    The call is traced when tracing is on, without the approval token.
    """
    shown = {key: value for key, value in arguments.items() if key != "approval_token"}
    with tracking.span(name, "TOOL", **shown) as current:
        result = _call(name, arguments)
        if current:
            current.set_outputs(result)
        return result


def _call(name: str, arguments: dict) -> dict:
    async def action(client):
        result = await client.call_tool(name, arguments)
        text = "\n".join(part.text for part in result.content if getattr(part, "text", None))
        if result.is_error:
            return {"error": text.removeprefix(f"Error executing tool {name}: ")}
        try:
            return json.loads(text)
        except json.JSONDecodeError:
            return {"text": text}
    try:
        return asyncio.run(_with_client(action))
    except Exception as error:
        return {"error": f"Outil indisponible : {error.__class__.__name__}"}
