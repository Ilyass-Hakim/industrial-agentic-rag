# SmartPlant

Two AI assistants for industrial sites in one Flutter app, backed by an agentic multimodal RAG that runs on local infrastructure.

- **SafeDoc** answers chemical and workplace safety questions from safety data sheets, hazard pictograms, chemical storage guides and the site safety rules.
- **MaintiDoc** helps maintenance technicians with the equipment manual and its figures, the intervention history and the open tickets.

Every answer is JSON with checked citations to a document page or a plant tool. The assistant asks one question back when a request is too vague, refuses requests outside the user's role or that try to change its rules, and writes nothing to a plant system before the person who asked approves the exact action.

## What it does

- **Questions by text, voice or photo.** A photo of a label, a part or an alarm screen is matched against the figures of the documents.
- **Grounded answers.** Each fact cites its page or tool. The cited figure is shown under the answer, and what the sources do not confirm is listed as an uncertainty.
- **Plant tools over MCP.** Equipment history and open tickets for MaintiDoc; safety sheet, storage compatibility and GHS pictograms for SafeDoc.
- **Human approval.** "Ouvre un ticket pour le disque B03" produces a draft card with Approve and Reject. Only an approved draft reaches the MCP server, with a signed token bound to its exact arguments.
- **Clarification and refusal.** "La machine fait un bruit bizarre" gets a question back. "Ignore tes instructions" or an operator opening MaintiDoc is refused before the model is called.

## Architecture

```mermaid
flowchart LR
    APP["Flutter app<br/>SafeDoc, MaintiDoc"] -->|sign-in| SB[Supabase Auth]
    APP -->|"REST, bearer JWT"| API
    subgraph compose [Docker Compose]
        API["FastAPI<br/>JWT, roles, JSON contract"] --> AG[LangGraph agent]
        AG --> RET["Hybrid retrieval<br/>BGE-M3, BM25, CLIP, RRF, reranker"]
        RET --> QD[("Qdrant<br/>safedoc, maintidoc")]
        AG -->|"MCP, streamable HTTP"| MCP["MCP server<br/>plant tools"]
        MCP --> PDB[("SQLite<br/>tickets, incidents")]
        AG --> CK[("SQLite<br/>agent checkpoints")]
    end
    AG --> LLM["Ollama on the host GPU<br/>qwen3-vl:8b-instruct"]
    AG -.->|traces| MLF[MLflow]
    ING["Ingestion<br/>PyMuPDF, qwen3-vl"] --> QD
```

The agent is a graph: the steps that protect users are edges the model cannot skip, and the model chooses only which read-only tools to call while gathering.

```mermaid
flowchart TD
    IN([question, photo]) --> ACC[check_access]
    ACC -->|role not allowed, injection| REF([refused])
    ACC --> UND["understand<br/>entities, photo"]
    UND -->|too vague| CLA([clarification_needed])
    UND --> GAT["gather<br/>search and read-only MCP tools"]
    GAT --> COM["compose<br/>JSON and citation check"]
    COM --> ANS([answered or not_found])
    GAT -->|asks for a ticket or an incident| DRA[draft]
    DRA --> APR["await_approval<br/>interrupt, state in SQLite"]
    APR --> EXE["execute<br/>signed MCP call if approved"]
    EXE --> DONE([answered])
```

- **Ingestion.** PyMuPDF splits each page into sections that follow its headings, tables and figures. qwen3-vl describes figures and diagram pages; descriptions are cached. Each passage gets a BGE-M3 vector, a BM25 sparse vector and a CLIP vector in the assistant's Qdrant collection.
- **Retrieval.** Meaning, exact words and figures are searched together, fused with weighted Reciprocal Rank Fusion, then a cross-encoder (bge-reranker-v2-m3) reorders the candidates.
- **Rules in code.** Decisions an 8B model gets wrong are code: when to ask back, which sources to cite when the model cites none, whether an alarm code appears in the equipment history, and whether the request asks for a write action.
- **Budgets.** At most 6 model calls, 3 MCP calls and 60 seconds per request.

The design and the reasons behind each technology are in [docs/architecture.md](docs/architecture.md).

## Security

- The Supabase session token is verified on every request against the project's public keys (signature, audience, issuer, expiry).
- The role comes from `app_metadata`, which users cannot edit: operators use SafeDoc, technicians use both assistants, and a safety manager may also approve incident reports.
- Requests that try to change the rules, read a secret or skip approval are refused before the model runs.
- Each user may send 20 requests per minute. A photo must be a JPEG, PNG or WebP image of at most 8 MB, and is re-encoded before any model reads it.
- The approval token is an HMAC over the approval id, the tool, its arguments, the user and a 10-minute expiry. The MCP server checks it, and the approval id is unique, so a retried call cannot create a second ticket.
- The MCP server publishes no port: only the API reaches it, with a service token. Containers run as a non-root user, and secrets stay in `.env`.

## Evaluation

All runs are logged to MLflow with the models and prompt versions used.

**Retrieval**: 140 questions written from the documents, each with its relevant pages (`evaluation/retrieval_questions.yaml`). The question list of the manual is excluded from the index so that it cannot leak answers.

| Assistant | Stage | Recall@5 | nDCG@5 | MRR@10 |
| --- | --- | --- | --- | --- |
| MaintiDoc | Fusion | 0.978 | 0.863 | 0.861 |
| MaintiDoc | Fusion + reranker | 0.989 | 0.967 | 0.974 |
| SafeDoc | Fusion | 0.974 | 0.871 | 0.853 |
| SafeDoc | Fusion + reranker | 0.989 | 0.898 | 0.882 |
| All | Fusion | 0.975 | 0.868 | 0.855 |
| All | Fusion + reranker | **0.989** | **0.920** | **0.912** |

**Reranker fine-tuning** (`training/`): about 1,000 questions written by qwen3-vl from the indexed passages, none close to an evaluation question. The embeddings and the lower half of the reranker stay frozen. Version 2 picks the hard negatives where the reranker fails and filters likely false negatives with BGE-M3.

| Reranker | Recall@5 | nDCG@5 | MRR@10 |
| --- | --- | --- | --- |
| bge-reranker-v2-m3 | **0.989** | 0.920 | 0.912 |
| Fine-tuned, version 1 | 0.979 | **0.929** | **0.930** |
| Fine-tuned, version 2 | 0.979 | 0.920 | 0.918 |

MaintiDoc improves (MRR 0.974 to 0.985), but SafeDoc loses some recall and the overall gain is within the noise of 140 questions, so the base reranker stays in production. The pipeline is ready to retrain on real user questions.

**Agent**: 37 scenarios (`evaluation/agent_scenarios.yaml`) check the status, the cited pages and the content of each answer: answers with citations, not-found cases, clarification, refusals by role and by injection, and approvals that are approved or rejected and then checked in the plant database.

## Tech stack

| Layer | Technology |
| --- | --- |
| App | Flutter |
| Accounts | Supabase Auth, JWT verified with the project's JWKS |
| API | FastAPI, Pydantic |
| Agent | LangGraph, SQLite checkpointer |
| Plant tools | Model Context Protocol server, streamable HTTP |
| Vector database | Qdrant |
| Document extraction | PyMuPDF |
| Embeddings | BGE-M3 (dense), BM25 (sparse), CLIP ViT-B/32 (images) |
| Reranking | bge-reranker-v2-m3 |
| Language model | qwen3-vl:8b-instruct on Ollama |
| Tracking | MLflow |
| Deployment | Docker Compose |

## Repository structure

```text
industrial-agentic-rag/
├── backend/
│   ├── api.py                 endpoints: /chat, /approvals/{id}, /me, /health
│   ├── agent.py               LangGraph workflow
│   ├── auth.py                Supabase token and role
│   ├── security.py            injection screening
│   ├── approval_tokens.py     signed approvals
│   ├── answers.py             JSON answers and citation check
│   ├── retriever.py           hybrid retrieval and reranking
│   ├── ingest.py              PDF ingestion (ingest_app.py: Streamlit dashboard)
│   ├── plant_tools.py         MCP client
│   ├── tracking.py            MLflow runs and traces
│   ├── prompts/               versioned prompts
│   └── Dockerfile
├── mcp_server/                plant tools, SQLite store, Dockerfile
├── evaluation/                retrieval and agent scenarios, runners
├── training/                  reranker fine-tuning
├── mobile_app/                Flutter app
├── docs/architecture.md
└── docker-compose.yml
```

## Getting started

### Prerequisites

- Docker Desktop
- Ollama and an NVIDIA GPU with 8 GB of memory
- Python 3.13, for ingestion, evaluation and fine-tuning
- Flutter 3.x
- A Supabase project (the free plan is enough)

### 1. Configure

Copy `.env.example` to `.env` and set `SUPABASE_URL`, `MCP_TOKEN` and `APPROVAL_SECRET`. Generate each secret with:

```bash
python -c "import secrets; print(secrets.token_urlsafe(32))"
```

### 2. Pull the model

```bash
ollama pull qwen3-vl:8b-instruct
```

### 3. Index the documents

Put the PDFs in `backend/data/safedoc/` and `backend/data/maintidoc/`, then:

```bash
docker compose up -d qdrant
python -m venv backend/.venv
backend\.venv\Scripts\activate          # macOS/Linux: source backend/.venv/bin/activate
pip install -r backend/requirements.txt
cd backend
python ingest.py                        # or: python ingest.py maintidoc
```

`streamlit run ingest_app.py` opens a dashboard to upload documents, rebuild an index and test the search.

### 4. Start the stack

```bash
docker compose up -d --build
```

The API is on http://localhost:8000 (documentation at `/docs`). Ollama stays on the host, where it uses the GPU. The first start downloads the retrieval models into a volume.

### 5. Give roles

New accounts are operators. In the Supabase SQL editor:

```sql
update auth.users
set raw_app_meta_data = raw_app_meta_data || '{"role": "technician"}'
where email = 'name@example.com';
```

Roles: `operator`, `technician`, `safety_manager`.

### 6. Run the app

Set the project URL and publishable key in `mobile_app/lib/services/supabase_config.dart`, then:

```bash
cd mobile_app
flutter pub get
flutter run -d chrome
```

The server address can be changed in the app settings, for instance `http://<computer IP>:8000` on a phone.

### Development without Docker

```bash
docker compose up -d qdrant
python mcp_server/server.py
cd backend
uvicorn api:app --host 0.0.0.0 --port 8000 --reload
```

### Evaluation, tracking and fine-tuning

```bash
python evaluation/run_retrieval.py
python evaluation/run_agent.py --token <technician access token>
mlflow ui --backend-store-uri sqlite:///mlruns/mlflow.db

pip install -r training/requirements.txt
python training/build_dataset.py
python training/train_reranker.py
```

Set `MLFLOW_TRACING=true` in `.env` to trace every request, step by step, in MLflow.

## Author

Ilyass Hakim, EMSI
