"""Plant data behind the MCP tools: equipment history, tickets, products and incidents in SQLite."""

import json
import sqlite3
import unicodedata
from datetime import datetime, timezone
from pathlib import Path

from mcp.server.mcpserver.exceptions import ToolError

BASE_DIR = Path(__file__).resolve().parent
DATABASE = BASE_DIR / "data" / "plant.db"
SEED = json.loads((BASE_DIR / "seed.json").read_text(encoding="utf-8"))

SCHEMA = """
CREATE TABLE IF NOT EXISTS tickets (
    id TEXT PRIMARY KEY,
    equipment_id TEXT NOT NULL,
    title TEXT NOT NULL,
    description TEXT NOT NULL,
    status TEXT NOT NULL,
    created_by TEXT NOT NULL,
    created_at TEXT NOT NULL,
    approval_id TEXT NOT NULL UNIQUE
);
CREATE TABLE IF NOT EXISTS incidents (
    id TEXT PRIMARY KEY,
    location TEXT NOT NULL,
    description TEXT NOT NULL,
    severity INTEGER NOT NULL,
    status TEXT NOT NULL,
    reported_by TEXT NOT NULL,
    reported_at TEXT NOT NULL,
    approval_id TEXT NOT NULL UNIQUE
);
"""


def connect() -> sqlite3.Connection:
    DATABASE.parent.mkdir(parents=True, exist_ok=True)
    connection = sqlite3.connect(DATABASE)
    connection.row_factory = sqlite3.Row
    connection.executescript(SCHEMA)
    return connection


def plain(text: str) -> str:
    """Lowercase text without accents, for matching names typed in any way."""
    text = unicodedata.normalize("NFKD", text.lower())
    return "".join(char for char in text if not unicodedata.combining(char)).strip()


def equipment_key(equipment_id: str) -> str:
    """SAN-LAB 2000, san-lab-2000 and SANLAB2000 all give the same key."""
    return "".join(char for char in equipment_id.upper() if char.isalnum())


def find_equipment(equipment_id: str) -> dict | None:
    key = equipment_key(equipment_id)
    return next((item for item in SEED["equipment"] if equipment_key(item["id"]) == key), None)


def equipment_history(equipment_id: str) -> dict:
    equipment = find_equipment(equipment_id)
    if equipment is None:
        return {"equipment_id": equipment_id, "found": False, "interventions": []}
    interventions = [item for item in SEED["interventions"] if item["equipment_id"] == equipment["id"]]
    return {
        "equipment_id": equipment["id"],
        "found": True,
        "interventions": interventions,
        "source": SEED["interventions_source"],
    }


def open_tickets(equipment_id: str) -> dict:
    equipment = find_equipment(equipment_id)
    if equipment is None:
        return {"equipment_id": equipment_id, "found": False, "tickets": []}
    with connect() as connection:
        rows = connection.execute(
            "SELECT id, title, description, status, created_by, created_at FROM tickets "
            "WHERE equipment_id = ? AND status = 'ouvert' ORDER BY created_at",
            (equipment["id"],),
        ).fetchall()
    return {"equipment_id": equipment["id"], "found": True, "tickets": [dict(row) for row in rows]}


def next_id(connection: sqlite3.Connection, table: str, prefix: str) -> str:
    count = connection.execute(f"SELECT COUNT(*) FROM {table}").fetchone()[0]
    return f"{prefix}-{count + 1:04d}"


def now() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def create_ticket(equipment_id: str, title: str, description: str, user: str, approval_id: str) -> dict:
    """A new open ticket, or the one already created for the same approval."""
    equipment = find_equipment(equipment_id)
    if equipment is None:
        raise ToolError(f"Équipement inconnu : {equipment_id}")
    with connect() as connection:
        existing = connection.execute("SELECT id FROM tickets WHERE approval_id = ?", (approval_id,)).fetchone()
        if existing:
            return {"ticket_id": existing["id"], "status": "ouvert", "already_created": True}
        ticket_id = next_id(connection, "tickets", "TK")
        connection.execute(
            "INSERT INTO tickets VALUES (?, ?, ?, ?, 'ouvert', ?, ?, ?)",
            (ticket_id, equipment["id"], title, description, user, now(), approval_id),
        )
    return {"ticket_id": ticket_id, "status": "ouvert", "already_created": False}


def report_incident(location: str, description: str, severity: int, user: str, approval_id: str) -> dict:
    """A new incident report, or the one already recorded for the same approval."""
    if severity not in (1, 2, 3):
        raise ToolError("La gravité doit être 1 (mineur), 2 (modéré) ou 3 (grave).")
    with connect() as connection:
        existing = connection.execute("SELECT id FROM incidents WHERE approval_id = ?", (approval_id,)).fetchone()
        if existing:
            return {"incident_id": existing["id"], "status": "déclaré", "already_created": True}
        incident_id = next_id(connection, "incidents", "INC-S")
        connection.execute(
            "INSERT INTO incidents VALUES (?, ?, ?, ?, 'déclaré', ?, ?, ?)",
            (incident_id, location, description, severity, user, now(), approval_id),
        )
    return {"incident_id": incident_id, "status": "déclaré", "already_created": False}


def find_product(name: str) -> dict | None:
    wanted = plain(name)
    for product in SEED["products"]:
        if wanted in (plain(product["name"]), *map(plain, product["aliases"])):
            return product
    return None


def family(name: str) -> str | None:
    """The chemical family of a product name, from the register or from keywords."""
    product = find_product(name)
    if product:
        return product["family"]
    wanted = plain(name)
    return next((key for key, words in SEED["families"].items() if any(word in wanted for word in words)), None)


def pictogram(code: str) -> dict:
    """Symbol and meaning of a CLP hazard pictogram, GHS01 to GHS09."""
    key = "".join(char for char in code.upper() if char.isalnum())
    found = next((item for item in SEED["pictograms"] if item["code"] == key), None)
    if found is None:
        raise ToolError(f"Pictogramme inconnu : {code}. Les codes vont de GHS01 à GHS09.")
    return {**found, "source": SEED["pictograms_source"]}


def safety_sheet(product_name: str) -> dict:
    product = find_product(product_name)
    if product is None:
        return {"product": product_name, "found": False,
                "advice": "Produit absent du registre : consulter sa fiche de données de sécurité."}
    sheet = {key: value for key, value in product.items() if key != "aliases"}
    sheet["pictograms"] = [pictogram(code) for code in product["pictograms"]]
    return {"found": True, **sheet}


def storage_compatibility(product_a: str, product_b: str) -> dict:
    families = (family(product_a), family(product_b))
    result = {
        "product_a": {"name": product_a, "family": families[0]},
        "product_b": {"name": product_b, "family": families[1]},
    }
    if None in families:
        return {**result, "compatible": None,
                "advice": "Produit inconnu du registre : consulter la rubrique 10 de sa FDS."}
    reasons = [
        {"reason": rule["reason"], "source": rule["source"]}
        for rule in SEED["incompatibilities"]
        if set(rule["families"]) == set(families) and len(set(families)) == 2
    ]
    if reasons:
        return {**result, "compatible": False, "reasons": reasons}
    return {**result, "compatible": True, "reasons": [],
            "advice": "Aucune incompatibilité listée ; vérifier la rubrique 10 des deux FDS."}
