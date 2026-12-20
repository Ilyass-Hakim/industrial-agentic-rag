# SmartPlant

Two AI assistants for industrial plants, delivered in one Flutter app:

- **SafeDoc** answers chemical and workplace safety questions from safety data sheets, PPE and lockout guides, and site safety rules.
- **MaintiDoc** helps maintenance technicians with equipment manuals, schematics and intervention history.

Both share one backend: a multimodal RAG (Retrieval-Augmented Generation) system that reads text, tables, figures and photos, answers only from the documents and cites the page of every fact. Documents, embeddings and models run on local infrastructure; only user accounts go through Supabase.

## Architecture

```mermaid
flowchart LR
    subgraph ingestion [Ingestion]
        PDF[PDF documents] --> EXT[PyMuPDF<br/>sections, tables, images]
        EXT --> VLM[Page and figure descriptions<br/>qwen3-vl]
        VLM --> EMB[Embeddings<br/>BGE-M3, BM25, CLIP]
    end
    EMB --> QD[(Qdrant)]
    APP[Flutter app] <-->|REST| API[FastAPI]
    APP <-->|accounts| SB[Supabase]
    API --> RET[Hybrid retrieval<br/>RRF + reranker]
    RET --> QD
    API <--> LLM[Ollama<br/>qwen3-vl]
    API -.-> AG[LangGraph agent]
    AG -.->|MCP| MCP[Plant tools server]
```

Dashed parts are in progress (see [Roadmap](#roadmap)). The full design, the agent workflow, the answer contract and the reasons behind each technology are in [docs/architecture.md](docs/architecture.md).

- **Ingestion:** each page is split into sections that follow its headings. The vision-language model describes every page and figure, and the descriptions are cached so re-indexing is fast. Text gets a dense BGE-M3 vector and a sparse BM25 vector, images get a CLIP vector, and everything is stored in Qdrant with its document and page.
- **Retrieval:** a question runs a semantic, a keyword and an image search, plus a visual search when a photo is attached. Weighted Reciprocal Rank Fusion merges the results and a cross-encoder reranker keeps the passages that actually answer the question.
- **Generation:** qwen3-vl answers from the retained passages, can look at the best matching figure and at the user's photo, and cites the page of each fact. When the documents do not contain the answer, it says so.
- **Agent (in progress):** a LangGraph agent will use retrieval as one tool among others, call plant tools through an MCP server, ask a clarifying question when a request is ambiguous, and wait for human approval before any action, such as opening a maintenance ticket.

## The app

- Sign-in, sign-up and password reset with Supabase Auth, and a profile photo
- Questions by text, voice dictation or photo (camera or gallery)
- Answers with page citations
- Conversation history for each assistant
- Light and dark themes

## Tech stack

| Layer | Technology |
| --- | --- |
| App | Flutter |
| Accounts | Supabase Auth |
| API | FastAPI |
| Vector database | Qdrant |
| Document extraction | PyMuPDF |
| Embeddings | BGE-M3 (dense), BM25 (sparse), CLIP ViT-B/32 (images) |
| Reranking | BGE reranker v2 m3 |
| Language model | qwen3-vl (Ollama) |
| Agent and tools | LangGraph, Model Context Protocol (in progress) |

## Repository structure

```text
industrial-agentic-rag/
├── backend/
│   ├── ingest.py          PDF ingestion and indexing
│   ├── ingest_app.py      Streamlit dashboard: upload, re-index, test the search
│   ├── retriever.py       hybrid retrieval and reranking
│   ├── lexical.py         BM25 sparse vectors
│   ├── embeddings.py      shared models
│   ├── api.py             chat API
│   └── config.py          settings
├── mobile_app/            Flutter app (Android, iOS, web, desktop)
└── docker-compose.yml     Qdrant
```

## Getting started

### Prerequisites

- Flutter SDK 3.x
- Python 3.12 or later
- Docker Desktop
- Ollama 0.12.7 or later
- A Supabase project (the free plan is enough)
- An NVIDIA GPU with 8 GB of VRAM or more is recommended

### Services

```bash
docker compose up -d          # Qdrant on http://localhost:6333
ollama pull qwen3-vl:4b       # local vision-language model
```

### Backend

```bash
cd backend
python -m venv .venv
.venv\Scripts\activate            # on macOS/Linux: source .venv/bin/activate
pip install -r requirements.txt
```

Place the PDF documents in `backend/data/`, then build the index:

```bash
python ingest.py
```

Or use the dashboard to upload documents, rebuild the index and test the search:

```bash
streamlit run ingest_app.py
```

Start the API (interactive documentation at http://localhost:8000/docs):

```bash
uvicorn api:app --host 0.0.0.0 --port 8000
```

### App

The Supabase project settings are in `mobile_app/lib/services/supabase_config.dart`. In the Supabase dashboard, set the Site URL to `http://localhost:3000` and add `com.ilyasshakim.smartplant://reset-password` to the redirect URLs.

```bash
cd mobile_app
flutter pub get
flutter run -d chrome         # web version on http://localhost:3000
```


## Author

Ilyass Hakim, EMSI
