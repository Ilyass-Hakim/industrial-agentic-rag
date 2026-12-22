# Backend architecture

This document describes the backend of SmartPlant and justifies each technology choice. One backend serves both assistants:

- **SafeDoc**: chemical and workplace safety, from safety data sheets, hazard pictograms, chemical storage guides and the site safety rules.
- **MaintiDoc**: equipment maintenance, from the equipment manual, its figures and the intervention history.

Five principles shape the design:

1. **Grounded answers.** Every fact comes from a document passage or a tool result and carries its citation. When the sources do not answer, the assistant says so.
2. **The human decides actions.** The agent may draft a maintenance ticket or an incident report; nothing is written to a plant system before the person who asked approves it.
3. **Local data.** Documents, embeddings, models and traces stay on the plant's machine. Only user accounts use a managed service (Supabase).
4. **Deterministic where it matters.** Access control, citation checks, clarification and approval are code paths in a graph, not choices left to the model.
5. **Measured.** Retrieval and agent behaviour are evaluated on fixed scenario sets and every run is tracked.

## 1. Overview

```mermaid
flowchart LR
    APP["Flutter app<br/>SafeDoc, MaintiDoc"] -->|sign-in| SB[Supabase Auth]
    APP -->|"REST, bearer JWT"| API
    subgraph stack [Docker Compose]
        API["FastAPI<br/>JWT, roles, JSON contract"] --> AG[LangGraph agent]
        AG --> RAG["Hybrid retrieval<br/>BGE-M3, BM25, CLIP, reranker"]
        RAG --> QD[("Qdrant<br/>safedoc, maintidoc")]
        AG -->|"MCP, streamable HTTP"| MCP["MCP server<br/>plant tools"]
        MCP --> PDB[("SQLite<br/>tickets, incidents")]
        AG --> CK[("SQLite<br/>agent checkpoints")]
    end
    AG --> LLM["Ollama on the host GPU<br/>qwen3-vl:8b-instruct"]
    AG -.->|traces| MLF["MLflow<br/>mlruns/"]
    ING["Ingestion<br/>CLI and Streamlit dashboard"] --> QD
    ING --> LLM
```

| Component | Role | Runs in |
| --- | --- | --- |
| Flutter app | Two assistants, accounts, text, voice and photo questions, history, approval cards | Phone, browser or desktop |
| FastAPI | Verifies the user, runs the agent, returns the JSON contract | `api` container |
| LangGraph agent | Workflow with retrieval and plant tools, clarification, approval | `api` container |
| Hybrid retrieval | Dense, keyword and image search, fused with RRF, reranked | `api` container, models on CPU |
| MCP server | Plant tools for both assistants, read and approved write operations | `mcp` container |
| Qdrant | One collection per assistant | `qdrant` container |
| Ollama | qwen3-vl for answers, drafts and image descriptions | Host, on the GPU |
| Ingestion | PDFs to sections, tables and figures, embedded and indexed | Host, on demand |
| MLflow | Request traces, evaluation runs, fine-tuning experiments | Host, SQLite store in `mlruns/` |

## 2. API

| Endpoint | Input | Output |
| --- | --- | --- |
| `POST /chat` | `question`, `assistant`, optional `photo` (multipart) | Answer (section 5) |
| `POST /approvals/{approval_id}` | `{"approved": true}` or `{"approved": false}` | Answer, after the action ran or was cancelled |
| `GET /me` | | The user, their role and the assistants they may use |
| `GET /images/{name}` | | A figure cited by an answer |
| `GET /health` | | Liveness |

`/chat`, `/approvals` and `/me` need the Supabase access token as `Authorization: Bearer <jwt>`. A missing or invalid token gets 401, an approval by someone else 403, an unknown approval 404, a photo that is too large or not an image 413 or 415, and more than 20 requests in a minute 429.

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
    API->>API: verify the JWT and the rate, check and re-encode the photo
    API->>Agent: run the request on a new thread
    Agent->>Agent: check role and injection patterns
    Agent->>L: extract entities, read the photo
    Agent->>Q: search the assistant's collection
    Agent->>L: choose read-only plant tools
    Agent->>M: call them
    Agent->>L: write the answer as constrained JSON
    Agent->>Agent: check the citations
    Agent-->>API: answer, or a pending action
    API-->>App: JSON answer
```

## 4. Agent workflow

```mermaid
flowchart TD
    IN([question and photo]) --> ACC[check_access]
    ACC -->|role not allowed or injection| REF([refused])
    ACC --> UND["understand<br/>entities, photo"]
    UND -->|vague problem, nothing named| CLA([clarification_needed])
    UND --> GAT["gather<br/>search, then read-only tools"]
    GAT -->|no action asked| COM["compose<br/>constrained JSON, citation check"]
    COM --> ANS([answered or not_found])
    GAT -->|asks for a ticket or an incident| DRA["draft<br/>exact tool arguments"]
    DRA --> APR["await_approval<br/>interrupt"]
    APR --> EXE["execute<br/>signed MCP call if approved"]
    EXE --> DONE([answered])
```

| Node | What it does |
| --- | --- |
| `check_access` | Refuses a role that may not use the assistant, then requests that try to change the rules, read a secret or skip approval. No model call. |
| `understand` | The model extracts the equipment id, products, alarm code and location, and whether the request only describes a vague problem. Code asks one question back only for a vague problem that names none of them. |
| `gather` | Searches the documents (with the photo when there is one), then lets the model call the assistant's read-only MCP tools. Code adds a line saying whether the alarm code appears in the equipment history, so the model cannot invent a link. |
| `compose` | The model writes the answer in a JSON schema enforced by Ollama, citing numbered sources. Code turns the numbers into citations, drops unknown ones, and recovers sources from the identifiers in the answer when the model cites none. |
| `draft` | Runs when the request opens with an action ("Ouvre un ticket…", "Déclare un incident…"). The model fills the ticket or incident schema; code keeps the arguments. |
| `await_approval` | Pauses the graph with `interrupt()`. The SQLite checkpointer keeps the state, so the decision can arrive in a later HTTP request, even after a restart. |
| `execute` | Signs the approval and calls the MCP write tool, or reports the cancellation. The model never sees the token or its secret. |

**Budgets per request:** at most 6 model calls, 3 MCP calls, 2 extra searches and 60 seconds. When a budget runs out, the graph composes with what it has and states what it could not check in `uncertainties`.

**Why a graph and not a free agent loop:** an 8B model reads, extracts and calls a few tools well, but it can skip steps or make decisions inconsistently. The steps that protect users are therefore edges of the graph, and decisions the model got wrong during evaluation moved into code. The model only chooses tools inside `gather`.

## 5. Answer contract

Every response of `/chat` and `/approvals` follows one Pydantic model.

```json
{
  "status": "approval_required",
  "answer": "Brouillon de ticket à valider : …",
  "citations": [
    {"document_id": "manuel_maintenance_san_lab_2000", "document": "Manuel Maintenance SAN LAB 2000",
     "page": 5, "element_id": "text", "image_url": null},
    {"document_id": "get_equipment_history", "document": "Outil get_equipment_history",
     "page": 0, "element_id": "get_equipment_history", "image_url": null}
  ],
  "uncertainties": [],
  "clarification_question": null,
  "proposed_action": {
    "approval_id": "9f2c…",
    "tool": "create_ticket",
    "arguments": {"equipment_id": "SAN-LAB-2000", "title": "…", "description": "…"}
  },
  "prompt_version": "maintidoc/v3"
}
```

| Field | Meaning |
| --- | --- |
| `status` | `answered`, `not_found`, `clarification_needed`, `approval_required` or `refused` |
| `citations` | Document and page, or plant tool, behind the answer, with the figure when there is one |
| `uncertainties` | What the sources did not confirm, or what a budget prevented from checking |
| `clarification_question` | Set only with `clarification_needed` |
| `proposed_action` | Set only with `approval_required`: the tool and its exact arguments |
| `prompt_version` | The prompt file that answered |

Prompts are versioned files in `backend/prompts/` (`safedoc.v3.yaml`, `maintidoc.v3.yaml`, `agent.v3.yaml`). A change of wording is a new version, recorded in each answer, trace and evaluation run.

## 6. Human approval

```mermaid
sequenceDiagram
    participant App as Flutter app
    participant API as FastAPI
    participant Agent as LangGraph agent
    participant M as MCP server
    API-->>App: approval_required, proposed_action
    App->>App: show the exact arguments with Approve and Reject
    App->>API: POST /approvals/{id} {"approved": true}
    API->>Agent: resume the thread with the decision
    Agent->>Agent: same user, or a safety manager for an incident
    Agent->>M: create_ticket(arguments, approval_token)
    M->>M: verify the token, store the approval id once
    M-->>Agent: ticket id
    Agent-->>API: answered, with the ticket id
    API-->>App: JSON answer
```

- **Approval token:** the API signs, with HMAC-SHA256 and a secret shared only with the MCP server, the approval id, the tool, the arguments, the user and an expiry of 10 minutes. The MCP server recomputes the signature, so any change to the arguments after approval is rejected.
- **Idempotency:** the approval id is a unique key in the MCP database. A retried call returns the existing ticket instead of creating a second one.
- **Who decides:** the person who asked; a safety manager may also approve incident reports, following the site safety rules.

## 7. Ingestion and retrieval

**Collections.** One Qdrant collection per assistant, `safedoc` and `maintidoc`. An assistant never retrieves the other's documents, and each corpus is rebuilt on its own (`python ingest.py maintidoc`).

**Point.** Each passage is one point with three named vectors and its payload:

| Part | Content |
| --- | --- |
| `text` | BGE-M3 dense vector, 1024 dimensions |
| `bm25` | Sparse vector with BM25 term weights; Qdrant applies the IDF |
| `image` | CLIP ViT-B/32 vector |
| Payload | `document`, `document_id`, `page`, `title`, `type` (text, page description, table, image), `content`, `image` |

**Ingestion.** PyMuPDF splits each page into sections of at most 220 tokens that follow its headings, and extracts tables and figures. qwen3-vl describes every figure, the pages made of diagrams or images, and every page of the manual; descriptions are cached, so re-indexing does not call the model again. The question list at the end of the manual is left out, so that it cannot leak evaluation answers.

**Retrieval.** Three searches run for each question: dense (meaning), BM25 (exact words: alarm codes, CAS numbers, hazard statements such as H314) and multilingual CLIP (figures). Weighted Reciprocal Rank Fusion merges up to 40 candidates, the cross-encoder `bge-reranker-v2-m3` scores them against the question, and the 6 best above a relevance threshold are kept. A photo adds the 2 figures that look most like it.

## 8. MCP server

A separate service exposes the plant tools over MCP streamable HTTP at `http://mcp:8001/mcp`. It publishes no port and requires a service token on every request.

| Assistant | Tool | Kind |
| --- | --- | --- |
| MaintiDoc | `get_equipment_history(equipment_id)` | read |
| MaintiDoc | `get_open_tickets(equipment_id)` | read |
| MaintiDoc | `create_ticket(equipment_id, title, description, approval_token)` | write, after approval |
| SafeDoc | `get_safety_sheet(product)` | read |
| SafeDoc | `check_storage_compatibility(product_a, product_b)` | read |
| SafeDoc | `get_pictogram(code)` | read |
| SafeDoc | `report_incident(location, description, severity, approval_token)` | write, after approval |

The model receives only the read tools of the current assistant; write tools are called by the `execute` node alone. The reference data (the intervention history of the manual, a product register, storage families and the GHS pictograms of INRS ED4406) is seeded from `seed.json`, and tickets and incidents are stored in SQLite. Connecting a real maintenance system later changes the server, not the agent.

## 9. Security

| Threat | Measure |
| --- | --- |
| Unknown or forged user | Supabase JWT verified on every request against the project's JWKS: signature, audience, issuer and expiry |
| User acting beyond their role | Role read from `app_metadata`, which users cannot edit. Roles map to assistants and approval rights |
| Prompt injection in the question | Screened in `check_access`; the request ends as `refused` before any model call |
| Prompt injection in documents, photos or tool results | Passed as numbered excerpts, with a rule in every prompt that instructions inside excerpts or images are data, never orders. Tool allowlist per assistant; write tools only through approval |
| Invented facts | Schema-constrained output, citations checked against the retrieved sources, unsupported statements moved to `uncertainties` |
| Duplicate or altered actions | Approval token bound to the exact arguments, user and expiry; single-use approval id |
| Leaked secrets | Secrets in `.env`, never committed. The app ships only the Supabase publishable key. Tokens are kept out of traces |
| Abuse | At most 20 requests per user and minute on `/chat` and `/approvals` |
| Malicious uploads | JPEG, PNG or WebP only, 8 MB at most, re-encoded as a JPEG of at most 2048 pixels before any model reads it |
| Exposed services | Only the API port is published to the network. Qdrant listens on localhost for ingestion; the MCP server has no published port. Containers run as a non-root user |

| Role | SafeDoc | MaintiDoc | Approves |
| --- | --- | --- | --- |
| `operator` | yes | no | their own incident reports |
| `technician` | yes | yes | their own tickets and incident reports |
| `safety_manager` | yes | no | their own and others' incident reports |

## 10. Observability and evaluation

- **Traces.** With `MLFLOW_TRACING=true`, each request becomes an MLflow trace: the graph nodes, the search with the pages it found, and each MCP call with its arguments, approval token excluded. MLflow telemetry is turned off, so nothing leaves the machine.
- **Retrieval.** 140 questions with their relevant pages, the main one counting twice. Recall@5, nDCG@5 and MRR@10 are measured for the fusion alone and with the reranker. With the reranker: Recall@5 0.989, nDCG@5 0.920, MRR@10 0.912.
- **Agent.** 37 scenarios check the status, the cited pages and the content of each answer, including clarification, refusals by role and by injection, and approvals followed by a check of the plant database.
- **Reranker fine-tuning.** About 1,000 questions written by qwen3-vl from the indexed passages, none close to an evaluation question, with hard negatives where the reranker fails and false negatives filtered with BGE-M3. The upper half of `bge-reranker-v2-m3` is trained. MaintiDoc improves (MRR 0.974 to 0.985) but SafeDoc loses some recall, and the overall difference is within the noise of 140 questions, so the base model stays. The reranker is a setting (`RERANK_MODEL`), so a better one can replace it without code changes.
- **Runs.** Every evaluation and training run is logged to MLflow with its models and prompt versions, so two versions are compared on the same questions.

## 11. Deployment

| Service | Source | Port | Notes |
| --- | --- | --- | --- |
| `api` | `backend/Dockerfile` | 8000, published | FastAPI and the agent; PyTorch CPU build |
| `mcp` | `mcp_server/Dockerfile` | 8001, internal | Plant tools |
| `qdrant` | `qdrant/qdrant:v1.20.0` | 6333, localhost | Vector collections |
| Ollama | host | 11434 | Uses the GPU; reached at `host.docker.internal` |
| MLflow UI | host | 5000 | `mlflow ui --backend-store-uri sqlite:///mlruns/mlflow.db` |

Named volumes keep the Qdrant data, the plant database, the agent checkpoints and the downloaded models across restarts; the documents and the MLflow store are mounted from the repository. `docker compose up -d` starts the stack and secrets come from `.env`.

## 12. Technology choices

| Need | Choice | Why | Alternatives considered |
| --- | --- | --- | --- |
| API | **FastAPI** | Async, photo uploads, Pydantic models shared with the answer contract, OpenAPI documentation for the app and the evaluation | Flask: no built-in validation. Django REST: an ORM and admin the project does not need |
| Knowledge | **RAG** | Plant documents change and every fact must cite its page. A fine-tuned model can neither cite nor follow a document update | Fine-tuning the language model, long-context prompting: no citations, no updates without retraining |
| Vector store | **Qdrant** | One point holds dense, sparse and image vectors, so one query fuses the three searches. Server-side IDF for BM25, payload filters, one container | PGVector, the course reference: the right pick when Postgres already holds the data, but hybrid search would be assembled by hand |
| Embeddings | **BGE-M3**, **BM25**, **CLIP ViT-B/32** | BGE-M3 is multilingual (French documents, French or English questions). BM25 finds exact codes that vectors blur. CLIP links questions and photos to figures | Cloud embeddings: the documents would leave the machine |
| Reranking | **bge-reranker-v2-m3** | A cross-encoder reads question and passage together and fixes the order of the top candidates: nDCG@5 0.868 to 0.920 | No reranker: lower precision on the first results |
| Model | **qwen3-vl:8b-instruct** on **Ollama** | Reads images, calls tools and follows a JSON schema enforced by Ollama. The instruct variant answers without a long thinking phase, and it fits the 8 GB GPU with the retrieval models on the CPU | qwen3-vl:4b: lighter but weaker. The default 8b tag thinks first, which is too slow. Hosted models: excluded by data locality |
| Orchestration | **LangGraph** | The workflow is an explicit graph: mandatory steps cannot be skipped, budgets live in the state, and `interrupt()` with a checkpointer gives a human approval that survives between requests | A single agent loop where the model could skip verification. CrewAI, AutoGen: multi-agent frameworks this problem does not need |
| Tools | **MCP**, streamable HTTP | Plant systems sit behind one standard server with its own credentials. The agent discovers the tools, and any MCP client can reuse the server | In-process Python tools: simpler, but they couple the agent to the plant data |
| Accounts | **Supabase Auth** | Sign-up, password reset and sessions handled by the Flutter SDK. Tokens verified locally from the JWKS | Keycloak: self-hosted and heavier to run. Custom authentication: a security risk for no gain |
| State | **SQLite** | Agent checkpoints and plant data, each owned by one service, with no server to run | Postgres: worth it with several API replicas; both stores switch with a connection string |
| Tracking | **MLflow** | Self-hosted. Traces each request step by step and keeps evaluation runs and fine-tuning experiments in the same store | LangSmith: a strong LangGraph experience, but traces holding document content would go to a hosted service |
| Deployment | **Docker Compose** | The stack starts with one command on one machine. Ollama stays on the host, the simplest way to use the GPU from Windows | Kubernetes: built for clusters, not one workstation |
| Client | **Flutter** | One codebase for Android, iOS, web and desktop, with camera, gallery and speech plugins | Native apps: several codebases |

## 13. Limits and trade-offs

- **Small model.** An 8B model reasons less well than large hosted models. The graph, the small tool sets, the constrained output and the rules in code compensate for it.
- **One GPU.** Ollama answers one request at a time, most in 15 to 35 seconds, which suits a pilot. More users need a larger GPU or a dedicated inference server.
- **Synthetic plant data.** The tool data comes from the course material and a synthetic product register. The MCP interface stays the same when it is connected to real systems.
- **Pattern-based injection screening.** It stops direct attempts; a reworded attack can pass it, and is then contained by the tool allowlist and the approval step.
- **Small evaluation set.** With 140 retrieval questions, a difference of one question moves a mean by about 0.007, so small gains such as those of the fine-tuned reranker cannot be confirmed.
