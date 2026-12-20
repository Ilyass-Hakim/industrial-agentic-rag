"""Developer dashboard: add documents to an assistant, rebuild its collection and test the search."""

import streamlit as st
from qdrant_client import QdrantClient

import config
import ingest
from retriever import EXAMPLES, search

st.set_page_config(page_title="SmartPlant - Ingestion", layout="wide")
st.title("SmartPlant - Ingestion")
client = QdrantClient(url=config.QDRANT_URL)

assistant = st.selectbox("Assistant", config.ASSISTANTS, format_func=lambda name: name.capitalize())
folder = config.DATA_DIR / assistant
folder.mkdir(parents=True, exist_ok=True)

st.header("1. Documents")
uploaded = st.file_uploader("Add PDF documents", type="pdf", accept_multiple_files=True)
for file in uploaded or []:
    (folder / file.name).write_bytes(file.getvalue())
if uploaded:
    st.success(f"{len(uploaded)} document(s) added. Rebuild the collection to include them.")

pdfs = sorted(folder.glob("*.pdf"))
if pdfs:
    st.table([{"Document": pdf.name, "Size (MB)": round(pdf.stat().st_size / 1e6, 1)}
              for pdf in pdfs])
else:
    st.info("No document yet.")

st.header("2. Collection")
if st.button("Rebuild the collection", type="primary", disabled=not pdfs):
    with st.status("Rebuilding the collection...", expanded=True) as status:
        total = ingest.run(assistant, log=st.write)
        status.update(label=f"Collection rebuilt: {total} points", state="complete", expanded=False)

if client.collection_exists(assistant):
    st.metric("Points in Qdrant", client.count(assistant).count)
else:
    st.info("The collection has not been built yet.")

st.header("3. Search test")
question = st.text_input("Question", placeholder=EXAMPLES[assistant])
if question:
    for hit in search(question, assistant):
        with st.container(border=True):
            st.caption(f"{hit['document']}, page {hit['page']} - {hit['type']} - relevance {hit['score']:.3f}")
            if hit["type"] == "image":
                st.image(str(config.IMAGES_DIR / hit["image"]), width=240)
            st.text(hit["content"])
