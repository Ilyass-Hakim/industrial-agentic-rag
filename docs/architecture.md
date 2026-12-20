# Backend architecture

This document proposes the backend of SmartPlant and justifies each technology choice. One backend serves both assistants:

- **SafeDoc**: chemical and workplace safety, from safety data sheets, PPE and lockout guides and site safety rules.
- **MaintiDoc**: equipment maintenance, from manuals, schematics and the intervention history.

Five principles shape the design:

1. **Grounded answers.** Every fact comes from a document passage or a tool result and carries its citation. When the sources do not answer, the assistant says so.
2. **The human decides actions.** The agent may draft a maintenance ticket or an incident report; nothing is written to a plant system before a person approves it.
3. **Local data.** Documents, embeddings, models and traces stay on the plant's machine. Only user accounts use a managed service (Supabase).
4. **Deterministic where it matters.** Access control, answer verification and approval are code paths in a graph, not choices left to the model.
5. **Measured.** Retrieval and agent behaviour are evaluated on a fixed scenario set and every run is tracked.

## 1. Overview

```mermaid
flowchart LR
    APP["Flutter app<br/>SafeDoc, MaintiDoc"] -->|sign-in| SB[Supabase Auth]
    APP -->|HTTPS, bearer JWT| API
    subgraph stack [Docker Compose]
        API["FastAPI<br/>auth, limits, JSON contract"] --> AG[LangGraph agent]
        AG --> RAG["RAG tool<br/>hybrid retrieval, reranker"]
        RAG --> QD[("Qdrant<br/>safedoc, maintidoc")]
        AG --> LLM["Ollama<br/>qwen3-vl:4b"]
        AG -->|MCP, streamable HTTP| MCP["MCP server<br/>plant tools"]
        MCP --> PDB[("SQLite<br/>equipment, tickets, incidents")]
        AG --> CK[("SQLite<br/>agent checkpoints")]
        AG -.->|traces| MLF[MLflow]
        ING["Ingestion<br/>CLI and Streamlit dashboard"] --> QD
        ING --> LLM
    end
```

| Component | Role | Status |
| --- | --- | --- |
| Flutter app | Two assistants, accounts, text, voice and photo questions, history, approval screens | Built, approval screens planned |
| FastAPI | Entry point: verifies the user, validates inputs, runs the agent, returns the JSON contract | `/chat` built, auth check and approvals planned |
| Ingestion | PDFs to sections, tables and figures, described by the vision model, embedded and indexed | Built for one collection |
| Hybrid retrieval | Dense, keyword and image search, fused with RRF, reranked | Built |
| LangGraph agent | Workflow with retrieval as a tool, plant tools, clarification, approval | Planned |
| MCP server | Plant tools for both assistants, read and approved write operations | Planned |
| MLflow | Traces of every turn, evaluation runs, reranker experiments | Planned |
| Docker Compose | The whole stack on one GPU machine | Qdrant only today |

## 2. API

| Endpoint | Input | Output |
| --- | --- | --- |
| `POST /chat` | `question`, optional `photo`, `assistant`, `conversation_id` (multipart) | Answer (section 5) |
| `POST /approvals/{approval_id}` | `decision`: `approve` or `reject`, optional `comment` | Answer, after the action ran or was cancelled |
| `GET /images/{name}` | | A figure cited by an answer |
| `GET /health` | | State of Qdrant, Ollama and the MCP server |

Every request except `/health` carries the Supabase access token as `Authorization: Bearer <jwt>`.

## 3. Life of a request

```mermaid
sequenceDiagram
    participant App as Flutter app
    participant API as FastAPI
    participant Agent as LangGraph agent
    participant Q as Qdrant
    participant M as MCP server
    participant L as qwen3-vl
    App->>API: POST /chat with JWT, question, photo, assistant
    API->>API: verify JWT, role, rate limit, photo type and size
    API->>Agent: run turn on thread = conversation_id
    Agent->>L: read the request and the photo
    Agent->>Q: search the assistant's collection
    Agent->>M: read-only plant tools, if needed
    Agent->>L: compose the answer as JSON
    Agent->>Agent: validate schema and citations
    Agent-->>API: answer, or a pending action
    API-->>App: JSON answer
```

## 4. Agent workflow

```mermaid
flowchart TD
    IN([question and photo]) --> ACC[check_access]
    ACC -->|denied or injection| REF([refused])
    ACC --> UND["understand<br/>read the photo, extract entities"]
    UND -->|ambiguous| CLA([clarification_needed])
    UND --> GAT["gather<br/>bounded tool loop"]
    GAT --> COM["compose<br/>schema-constrained JSON"]
    COM --> VER["verify<br/>schema and citations"]
    VER -->|invalid, one retry| COM
    VER -->|no action| ANS([answered or not_found])
    VER -->|action drafted| APR["await_approval<br/>interrupt"]
    APR -->|approved| EXE["execute<br/>MCP write tool"]
    APR -->|rejected| ANS
    EXE --> ANS
```

| Node | What it does |
| --- | --- |
| `check_access` | Checks that the user's role may use this assistant and screens the question for attempts to override the instructions. |
| `understand` | The vision model reads the photo (a product label and its GHS pictograms, a part, an alarm screen) and extracts entities such as a product name, an equipment id or an alarm code. If the request cannot be answered without more detail, the turn ends with one clarification question. |
| `gather` | The model calls tools in a short loop: `search_documents` (the RAG tool) and the assistant's read-only MCP tools. |
| `compose` | The model writes the answer in the JSON schema of section 5. Ollama constrains the output to that schema. |
| `verify` | Pydantic validation, then every citation must match a passage or a tool result retrieved during this turn. Unsupported statements move to `uncertainties`. One retry, then a safe fallback. |
| `await_approval` | When the answer proposes an action, the graph pauses with `interrupt()`. Its state is saved by the checkpointer, so the approval can arrive in a later HTTP request, even after a restart. |
| `execute` | Calls the MCP write tool with an approval token produced by code (section 6). The model never sees the token or its secret. |

**Budgets per turn:** at most 6 model calls, 3 MCP calls and 60 seconds. Counters live in the graph state. When a budget runs out, the graph skips to `compose` and states what it could not check in `uncertainties`.

**Why a graph and not a free agent loop:** a 4B model is good at reading, extracting and calling a few tools, but it can skip steps. The steps that protect users (access, verification, approval) are therefore edges of the graph. The model only chooses inside `gather`, which keeps the agentic behaviour where it helps.

## 5. Answer contract

Every response of `/chat` and `/approvals` follows one Pydantic model, also used as the JSON schema given to the model.

```json
{
  "status": "approval_required",
  "assistant": "maintidoc",
  "answer": "…",
  "citations": [
    { "document_id": "manuel-san-lab-2000", "page": 4, "element_id": "FIG-02" }
  ],
  "uncertainties": [],
  "clarification_question": null,
  "proposed_action": {
    "approval_id": "apr_7f3c9b",
    "tool": "create_ticket",
    "arguments": { "equipment_id": "…", "title": "…", "description": "…" },
    "summary": "…"
  },
  "action_result": null,
  "prompt_version": "maintidoc/v1",
  "trace_id": "…"
}
```

| Field | Meaning |
| --- | --- |
| `status` | `answered`, `not_found`, `clarification_needed`, `approval_required` or `refused` |
| `citations` | Document, page and element (section, table or figure) behind each fact |
| `uncertainties` | What the sources did not confirm, or what a budget prevented from checking |
| `clarification_question` | Set only with `clarification_needed` |
| `proposed_action` | Set only with `approval_required`: the tool, its exact arguments and a readable summary |
| `action_result` | After approval: the created ticket or incident and its id |
| `prompt_version` | The prompt file used, for traceability |

Prompts are versioned files in `backend/prompts/` (`safedoc.v1.yaml`, `maintidoc.v1.yaml`). A change of wording is a new version, and the version is recorded in each answer and trace.

## 6. Human approval

```mermaid
sequenceDiagram
    participant App as Flutter app
    participant API as FastAPI
    participant Agent as LangGraph agent
    participant M as MCP server
    API-->>App: status approval_required, proposed_action
    App->>App: show the exact arguments to the user
    App->>API: POST /approvals/{id} approve
    API->>API: same user, role allowed, not expired
    API->>Agent: resume thread with the decision
    Agent->>M: create_ticket(arguments, approval_token)
    M->>M: check token, store approval_id once
    M-->>Agent: ticket id
    Agent-->>API: status answered, action_result
    API-->>App: JSON answer
```

- **Approval token:** an HMAC-SHA256, computed by the API with a secret shared only with the MCP server, over the approval id, the tool name, the canonical JSON of the arguments, the user id and an expiry. The MCP server recomputes it, so any change to the arguments after approval is rejected.
- **Idempotency:** the approval id is a unique key in the MCP database. A retried call returns the ticket that already exists instead of creating a second one.
- **Expiry:** a pending action expires after 15 minutes and must be drafted again.

## 7. Ingestion and retrieval

**Collections.** One Qdrant collection per assistant: `safedoc` and `maintidoc`. An assistant can never retrieve the other's documents, and each corpus is rebuilt on its own (`python ingest.py --assistant maintidoc`).

**Point.** Each passage is one point with three named vectors and its payload:

| Part | Content |
| --- | --- |
| `text` | BGE-M3 dense vector, 1024 dimensions |
| `bm25` | Sparse vector with BM25 term weights; Qdrant applies the IDF |
| `image` | CLIP ViT-B/32 vector, for figures |
| Payload | `document_id`, `title`, `page`, `element_id`, `type` (section, table, figure, page description), `heading`, `image` |

**Ingestion.** PyMuPDF splits each page into sections that follow its headings and extracts tables and figures. The vision model writes a description of every page and figure; descriptions are cached by content hash, so re-indexing does not call the model again. Figures labelled in the document (for example `FIG-02`) keep their label as `element_id`; other elements get a generated id such as `p4-table1`.

**Retrieval.** Three searches run for each question: dense (meaning), BM25 (exact words: alarm codes, CAS numbers, hazard statements such as H314) and CLIP (figures), plus an image-to-image search when a photo is attached. Weighted Reciprocal Rank Fusion merges them, a cross-encoder reranker (`bge-reranker-v2-m3`) scores the candidates against the question, and passages under a relevance threshold are dropped.

## 8. MCP server

A separate service exposes the plant tools over MCP streamable HTTP at `http://mcp:8001/mcp`, reachable only inside the Docker network and protected by a service token.

| Assistant | Tool | Kind |
| --- | --- | --- |
| MaintiDoc | `get_equipment_history(equipment_id)` | read |
| MaintiDoc | `get_open_tickets(equipment_id)` | read |
| MaintiDoc | `create_ticket(equipment_id, title, description, approval_token)` | write, after approval |
| SafeDoc | `get_safety_sheet(product)` | read |
| SafeDoc | `check_storage_compatibility(product_a, product_b)` | read |
| SafeDoc | `report_incident(location, description, severity, approval_token)` | write, after approval |

The agent receives only the tools of the current assistant. Write tools are never bound to the model: only the `execute` node calls them. The data (intervention history of the course manual, a product register and a storage segregation matrix) is seeded into SQLite; connecting a real maintenance system later changes the server, not the agent.

## 9. Security

| Threat | Measure |
| --- | --- |
| Unknown or forged user | Supabase JWT verified on every request: signature against the project's JWKS (`/auth/v1/.well-known/jwks.json`), issuer, audience and expiry |
| User acting beyond their role | Role read from `app_metadata`, which users cannot edit. Roles map to assistants and to approval rights |
| Prompt injection in documents, photos or tool results | Treated as data: placed in delimited context blocks, with a system rule that instructions inside them are ignored. Tool allowlist per assistant. Write tools reachable only through approval |
| Prompt injection in the question | Screened in `check_access`; flagged requests end as `refused` |
| Invented facts | Schema-constrained output, citation check against retrieved passages, unsupported statements moved to `uncertainties` |
| Duplicate or altered actions | Approval token bound to the exact arguments, single-use approval id |
| Leaked secrets | Secrets in `.env`, never committed. The app ships only the Supabase publishable key |
| Exposed services | Only the API port is published. Qdrant, Ollama, the MCP server and MLflow stay on the internal network |
| Malicious uploads | JPEG and PNG only, 8 MB maximum, re-encoded before reaching the model |
| Abuse | Rate limit per user |

| Role | SafeDoc | MaintiDoc | May approve |
| --- | --- | --- | --- |
| `operator` | yes | no | no |
| `technician` | yes | yes | tickets |
| `safety_manager` | yes | yes | incidents and tickets |

## 10. Observability and evaluation

- **Traces.** MLflow traces every turn of the graph through its LangChain integration (`mlflow.langchain.autolog()`): nodes, model calls, tool calls, timings, prompt version and assistant.
- **Scenario set.** About 150 scenarios across both assistants: questions with expected pages and elements, photo questions, cases that must trigger a clarification, an approval or a refusal, and injection and access attempts.
- **Metrics.** Retrieval: Recall@5, nDCG@5 and MRR@10. Agent: valid JSON, citation precision, correct status, approval never bypassed.
- **Runs.** Each evaluation run is logged to MLflow with its settings and prompt versions, so two versions are compared on the same scenarios.
- **Reranker fine-tuning.** Question and passage pairs are built from the corpora (questions written by the model for each passage, hard negatives from the retriever). A small multilingual cross-encoder is fine-tuned and compared with `bge-reranker-v2-m3` on a held-out split; the reranker is a setting, so the better one is kept.

## 11. Deployment

| Service | Image or source | Port | Notes |
| --- | --- | --- | --- |
| `api` | `backend/` | 8000, published | FastAPI and the LangGraph agent |
| `mcp` | `mcp_server/` | 8001, internal | Plant tools and their SQLite database |
| `qdrant` | `qdrant/qdrant:v1.20.0` | 6333, internal | Vector collections |
| `ollama` | `ollama/ollama` | 11434, internal | GPU reserved, models in a volume |
| `mlflow` | `ghcr.io/mlflow/mlflow` | 5000, local only | Traces and experiments |
| `ingest` | `backend/` | 8501, tools profile | Streamlit dashboard, started on demand |

Volumes keep the Qdrant data, the Ollama models, the MLflow store and the two SQLite files across restarts. `docker compose up -d` starts the stack; secrets come from `.env`.

## 12. Technology choices

| Need | Choice | Why | Alternatives considered |
| --- | --- | --- | --- |
| API | **FastAPI** | Async, photo uploads, Pydantic models shared with the answer contract, OpenAPI documentation for the app and the evaluation | Flask: no built-in validation. Django REST: an ORM and admin the project does not need |
| Knowledge | **RAG** | Plant documents change and every fact must cite its page. Fine-tuning a model can neither cite nor follow a document update | Fine-tuning, long-context prompting: no citations, no updates without retraining |
| Vector store | **Qdrant** | One point holds dense, sparse and image vectors, so one index serves the three searches. Server-side IDF for BM25, payload filters, one container, snapshots | PGVector, the course reference: the right pick when Postgres already holds the data, but the app's data lives in Supabase, and hybrid search would be assembled by hand |
| Embeddings | **BGE-M3**, **BM25**, **CLIP ViT-B/32** | BGE-M3 is multilingual (French documents, French or English questions) with long inputs. BM25 finds exact codes that vectors blur. CLIP links questions and photos to figures | Cloud embeddings: the documents would leave the machine |
| Reranking | **bge-reranker-v2-m3** | A cross-encoder reads question and passage together and fixes the order of the top candidates | No reranker: lower precision on the first results |
| Model | **qwen3-vl:4b** on **Ollama** | Reads images, calls tools and fits an 8 GB GPU next to the embedding and reranking models. Ollama serves it locally with schema-constrained output | qwen3-vl:8b: better, but too large to share 8 GB with the other models. Groq or OpenAI: excluded by data locality, though the LangChain model interface keeps them one setting away |
| Orchestration | **LangGraph** | The workflow is an explicit graph: mandatory steps cannot be skipped, budgets live in the state, and `interrupt()` with a checkpointer gives a human approval that survives between requests | LangChain `create_agent`: a single loop where the model could skip verification. CrewAI, AutoGen: multi-agent frameworks this problem does not need |
| Tools | **MCP**, streamable HTTP | Plant systems sit behind one standard server with their own credentials. The agent discovers the tools, and any MCP client can reuse the same server | In-process Python tools: simpler, but they couple the agent to the plant data and cannot be reused |
| Accounts | **Supabase Auth** | Sign-up, password reset and sessions handled by the Flutter SDK. Tokens verified locally from the JWKS. Storage for profile photos | Keycloak: self-hosted and heavier to run. Custom authentication: a security risk for no gain |
| State | **SQLite** | Agent checkpoints and plant data, each owned by one service, with no server to run | Postgres: worth it with several API replicas; the checkpointer and the MCP database switch with a connection string |
| Tracing and experiments | **MLflow** | Self-hosted, traces LangGraph through its LangChain integration, and tracks evaluation runs and fine-tuning in the same place | LangSmith: the best LangGraph experience, but traces holding document content would go to a hosted service. It can still be turned on in development with environment variables |
| Deployment | **Docker Compose** | The whole stack on one GPU machine with one command | Kubernetes: built for clusters, not one workstation |
| Client | **Flutter** | One codebase for Android, iOS, web and desktop, with camera, gallery and speech plugins | Native apps: several codebases |

## 13. Limits and trade-offs

- **Small model.** A 4B model reasons less well than large hosted models. The graph, the small tool sets, the constrained output and the verification step compensate for it.
- **One GPU.** Ollama answers one request at a time on an 8 GB GPU, which suits a pilot. More users mean a larger GPU or a dedicated inference server.
- **Synthetic plant data.** The tool data comes from the course material and a synthetic product register. The MCP interface stays the same when it is connected to real systems.
- **One cloud dependency.** Accounts use Supabase. Documents, embeddings, models and traces never leave the machine.

## Proposed layout

```text
backend/
├── api.py               endpoints and auth
├── agent/               graph, nodes, state and budgets
├── rag/                 ingestion, retrieval, BM25, shared models
├── prompts/             versioned prompts
├── schemas.py           answer contract
└── security.py          JWT, roles, approval tokens
mcp_server/
├── server.py            MCP tools
└── seed/                plant data
eval/
├── scenarios/           evaluation scenarios
├── run_eval.py          metrics, logged to MLflow
└── train_reranker.py    reranker fine-tuning
```
