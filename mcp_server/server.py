"""MCP server of SmartPlant: the plant tools of MaintiDoc and SafeDoc over Streamable HTTP.

Run: python mcp_server/server.py  (endpoint http://127.0.0.1:8001/mcp)
Every request needs the header "Authorization: Bearer <MCP_TOKEN>".
On 127.0.0.1 the Host header must also be local. In Docker it listens on 0.0.0.0 and only the compose network reaches it.
"""

import os
from pathlib import Path

import uvicorn
from dotenv import load_dotenv
from mcp.server import MCPServer
from starlette.responses import JSONResponse

import approvals
import store

load_dotenv(Path(__file__).resolve().parent.parent / ".env")

mcp = MCPServer("smartplant-tools")


@mcp.tool()
def get_equipment_history(equipment_id: str) -> dict:
    """Past interventions on a piece of equipment, such as SAN-LAB-2000, with date, component and observation."""
    return store.equipment_history(equipment_id)


@mcp.tool()
def get_open_tickets(equipment_id: str) -> dict:
    """Maintenance tickets still open on a piece of equipment."""
    return store.open_tickets(equipment_id)


@mcp.tool()
def create_ticket(equipment_id: str, title: str, description: str, approval_token: str) -> dict:
    """Open a maintenance ticket. Needs the approval token issued when a person approved this exact ticket."""
    arguments = {"equipment_id": equipment_id, "title": title, "description": description}
    approval = approvals.verify(approval_token, "create_ticket", arguments)
    return store.create_ticket(equipment_id, title, description, approval["user"], approval["approval_id"])


@mcp.tool()
def get_safety_sheet(product: str) -> dict:
    """Hazard summary of a chemical product: CAS number, pictograms, hazard statements and the pages of its safety data sheet."""
    return store.safety_sheet(product)


@mcp.tool()
def get_pictogram(code: str) -> dict:
    """Symbol and meaning of a CLP hazard pictogram, from GHS01 to GHS09, with its source."""
    return store.pictogram(code)


@mcp.tool()
def check_storage_compatibility(product_a: str, product_b: str) -> dict:
    """Whether two chemical products may be stored together, with the reasons and their sources."""
    return store.storage_compatibility(product_a, product_b)


@mcp.tool()
def report_incident(location: str, description: str, severity: int, approval_token: str) -> dict:
    """Record a safety incident (severity 1 minor, 2 moderate, 3 serious). Needs the approval token of this exact report."""
    arguments = {"location": location, "description": description, "severity": severity}
    approval = approvals.verify(approval_token, "report_incident", arguments)
    return store.report_incident(location, description, severity, approval["user"], approval["approval_id"])


class RequireToken:
    """Rejects every HTTP request that does not carry the service token."""

    def __init__(self, app, token: str):
        self.app = app
        self.expected = f"Bearer {token}".encode()

    async def __call__(self, scope, receive, send):
        if scope["type"] == "http" and dict(scope["headers"]).get(b"authorization") != self.expected:
            await JSONResponse({"error": "unauthorized"}, status_code=401)(scope, receive, send)
            return
        await self.app(scope, receive, send)


HOST = os.getenv("MCP_HOST", "127.0.0.1")
app = RequireToken(mcp.streamable_http_app(host=HOST), os.environ["MCP_TOKEN"])

if __name__ == "__main__":
    uvicorn.run(app, host=HOST, port=int(os.getenv("MCP_PORT", "8001")))
