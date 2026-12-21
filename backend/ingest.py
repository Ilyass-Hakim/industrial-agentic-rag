"""Build the Qdrant collection of an assistant from its PDF documents in data/<assistant>/.

For every page, the pipeline:
  1. reads its text line by line and follows its headings to cut it into sections;
  2. shows the pages that hold pictures, drawn symbols or little text to the
     vision-language model, which gives them a title and describes what the layout hides;
  3. describes each picture of the page;
  4. embeds every passage three ways: meaning (BGE-M3), words (BM25) and, for
     pictures, the image itself (CLIP).
Answers of the vision-language model are kept in data/, so unchanged pages and
pictures are not described again.
Sections named in config.EXCLUDED_SECTIONS, such as the evaluation questions of a manual,
are left out: their text, tables and pictures are skipped and the model never sees them.

Usage: python ingest.py [safedoc] [maintidoc]
"""

import hashlib
import io
import json
import re
import sys
import uuid
from collections import Counter
from collections.abc import Callable
from pathlib import Path

import ollama
import pymupdf
from PIL import Image
from qdrant_client import QdrantClient, models
from transformers import AutoTokenizer

import config
import lexical
from embeddings import clip_image_model, text_model

PAGE_PROMPT = """Voici une page d'un document technique (fiche de données de sécurité, \
guide de prévention ou manuel de maintenance), avec le texte extrait de cette page \
(il peut être dans le désordre ou incomplet).
1. Sur la première ligne, écris seulement un titre précis pour cette page.
2. Ensuite, décris en phrases courtes ou en listes ce que montrent les figures, schémas, \
tableaux, pictogrammes et photos de la page, avec leurs repères (numéro de figure, code \
d'alarme, mention de danger). Si le texte extrait est vide ou incomplet, recopie aussi \
le texte visible.
N'ajoute rien qui ne soit pas sur la page et ne fais aucun commentaire.

TEXTE EXTRAIT :
{text}"""

CAPTION_PROMPT = (
    "Décris cette image extraite d'un document technique en 2 ou 3 phrases. "
    "Recopie le texte visible et les repères (numéro de figure, code, pictogramme) s'il y en a."
)

BULLETS = ("•", "▪", "●", "–", "-")
HEADING_MAX_CHARS = 90

TokenCounter = Callable[[str], int]


class VisionModel:
    """The vision-language model of Ollama, with its answers saved on disk."""

    def __init__(self, cache: Path):
        self.cache = cache
        self.answers = json.loads(cache.read_text(encoding="utf-8")) if cache.exists() else {}
        self.used = False

    def ask(self, prompt: str, image: bytes, attempts: int = 3) -> str:
        key = hashlib.sha256(prompt.encode() + image).hexdigest()
        if key in self.answers:
            return self.answers[key]
        self.used = True
        for _ in range(attempts):
            response = ollama.chat(
                model=config.VLM_MODEL,
                messages=[{"role": "user", "content": prompt, "images": [image]}],
                think=False,
                options={"num_ctx": config.CONTEXT_WINDOW, "temperature": 0},
            )
            answer = response.message.content.strip()
            if answer:
                self.answers[key] = answer
                self.cache.write_text(
                    json.dumps(self.answers, ensure_ascii=False, indent=1), encoding="utf-8"
                )
                return answer
        return ""

    def unload(self) -> None:
        if self.used:
            ollama.generate(model=config.VLM_MODEL, keep_alive=0)


def is_banner(text: str) -> bool:
    """Letter-spaced decorative lines such as "M A I N T E N A N C E"."""
    words = text.split()
    return len(words) >= 5 and sum(len(word) == 1 for word in words) >= 0.8 * len(words)


def acronyms(doc: pymupdf.Document) -> set[str]:
    """Words such as CLP, EPI or FDS: written in capitals inside normal sentences more
    often than in lowercase anywhere in the document."""
    text = "\n".join(page.get_text() for page in doc)
    words = Counter(re.findall(r"[^\W\d_]+", text))
    in_sentences = Counter()
    for line in text.splitlines():
        if not line.isupper():
            in_sentences.update(re.findall(r"\b[A-ZÀ-ÖØ-Þ]{2,6}\b", line))
    return {
        word for word, count in in_sentences.items()
        if count > words[word.lower()] + words[word.capitalize()]
    }


def sentence_case(text: str, keep: set[str]) -> str:
    """Rewrite a line written in capitals as a normal sentence, keeping acronyms and codes.

    Models read "Porter des gants en nitrile" much better than the same words in capitals.
    """
    if not text.isupper() or len(text.split()) < 3:
        return text
    line = re.sub(
        r"[^\W_]+",
        lambda match: match.group() if match.group() in keep or any(c.isdigit() for c in match.group())
        else match.group().lower(),
        text,
    )
    return line[:1].upper() + line[1:]


def page_lines(page: pymupdf.Page, skip: list[pymupdf.Rect]) -> list[dict]:
    """The text lines of a page in reading order, with their font size and weight."""
    lines = []
    for number, block in enumerate(page.get_text("dict")["blocks"]):
        if block["type"] != 0 or any(pymupdf.Rect(block["bbox"]).intersects(box) for box in skip):
            continue
        for line in block["lines"]:
            spans = [span for span in line["spans"] if span["text"].strip()]
            if not spans:
                continue
            text = " ".join("".join(span["text"] for span in spans).split())
            main = max(spans, key=lambda span: len(span["text"].strip()))
            if is_banner(text) or (text.isdigit() and main["size"] < 8):
                continue
            bold = bool(main["flags"] & 16) or any(
                weight in main["font"] for weight in ("Bold", "Black", "Heavy")
            )
            lines.append({"text": text, "size": round(main["size"], 1), "bold": bold, "block": number})
    return lines


def page_units(lines: list[dict]) -> list[dict]:
    """Merge the lines of a page into headings, list items and paragraphs.

    A heading is a short line written larger than the body text, or in bold capitals.
    Level 1 headings are the largest, level 2 are in capitals, level 3 are the others.
    """
    if not lines:
        return []
    weights = Counter()
    for line in lines:
        weights[line["size"]] += len(line["text"])
    body = weights.most_common(1)[0][0]

    units = []
    for line in lines:
        text = line["text"]
        heading = (
            not text.startswith(BULLETS)
            and len(text) <= HEADING_MAX_CHARS
            and sum(char.isalpha() for char in text) >= 3
            and (line["size"] >= body + 1.5 or (line["bold"] and text.isupper()))
        )
        previous = units[-1] if units else None
        same_block = previous is not None and previous["block"] == line["block"]
        if heading and same_block and previous["heading"] and previous["size"] == line["size"]:
            previous["text"] += " " + text
        elif not heading and same_block and not previous["heading"] and not text.startswith(BULLETS):
            previous["text"] += " " + text
        else:
            if text.startswith(BULLETS):
                text = "- " + text.lstrip("".join(BULLETS)).strip()
            units.append({**line, "text": text, "heading": heading})

    for unit in units:
        if unit["heading"] and len(unit["text"]) > HEADING_MAX_CHARS:
            unit["heading"] = False
        if unit["heading"]:
            unit["level"] = 1 if unit["size"] >= body + 3 else 2 if unit["text"].isupper() else 3
    return units


def chunk_units(units: list[dict], count_tokens: TokenCounter) -> list[dict]:
    """Group units into chunks of at most CHUNK_TOKENS tokens that follow the sections.

    A chunk starts at a main heading, or at any heading once it is well filled. Each
    chunk keeps the path of headings it belongs to, and never ends with a heading.
    """
    chunks, current, path, size = [], [], {}, 0

    def close() -> list[dict]:
        trailing = []
        while current and current[-1].get("heading"):
            trailing.insert(0, current.pop())
        if current:
            chunks.append({"section": current[0]["path"], "lines": [unit["text"] for unit in current]})
        return trailing

    for unit in units:
        if unit.get("heading"):
            for level in [level for level in path if level >= unit["level"]]:
                del path[level]
            path[unit["level"]] = unit["text"]
        tokens = count_tokens(unit["text"])
        new_section = unit.get("heading") and size >= config.CHUNK_TOKENS * (0.25 if unit["level"] == 1 else 0.6)
        if current and (new_section or size + tokens > config.CHUNK_TOKENS):
            current[:] = close()
            size = sum(count_tokens(kept["text"]) for kept in current)
        current.append({**unit, "path": " > ".join(path[level] for level in sorted(path))})
        size += tokens
    close()
    return chunks


def split_description(description: str, fallback: str) -> tuple[str, list[dict]]:
    """Split the model's page description into its title and its content lines."""
    lines = [line.strip() for line in description.splitlines() if line.strip()]
    title = fallback
    if lines:
        first = re.sub(r"^[#*_\s]*(\d+[.)]\s*)?[*_\s]*(titre\s*:\s*)?", "", lines.pop(0), flags=re.IGNORECASE)
        title = first.strip("*_#: ") or fallback
    return title, [{"text": line, "heading": False} for line in lines]


def new_pictures(page: pymupdf.Page, seen_images: set[int]) -> list[int]:
    """The pictures of a page large enough to matter and not shown on an earlier page."""
    return [
        image[0] for image in page.get_images(full=True)
        if image[0] not in seen_images and min(image[2], image[3]) >= config.MIN_IMAGE_SIZE
    ]


def table_markdown(page: pymupdf.Page, table) -> str:
    """A table as Markdown, each cell rebuilt from its words so that spaces are kept."""
    rows = [
        [" ".join(word[4] for word in page.get_text("words", clip=box, sort=True)) if box else ""
         for box in row.cells]
        for row in table.rows
    ]
    header, *body = rows
    lines = ["|" + "|".join(header) + "|", "|" + "|".join("---" for _ in header) + "|"]
    return "\n".join(lines + ["|" + "|".join(cells) + "|" for cells in body])


def drawn_curves(page: pymupdf.Page) -> int:
    """Curved vector shapes of a page, which reveal pictograms, symbols and diagrams."""
    return sum(any(item[0] == "c" for item in path["items"]) for path in page.get_drawings())


def excluded_area(page: pymupdf.Page) -> pymupdf.Rect | None:
    """The part of a page from an excluded section heading down, such as the evaluation questions of a manual.

    An excluded section is taken to run to the end of its page.
    """
    tops = [rect.y0 for phrase in config.EXCLUDED_SECTIONS for rect in page.search_for(phrase)]
    return pymupdf.Rect(0, min(tops) - 2, page.rect.width, page.rect.height) if tops else None


def page_records(
    doc: pymupdf.Document, page: pymupdf.Page, source: str, vision: VisionModel,
    count_tokens: TokenCounter, seen_images: set[int], keep: set[str], describe_all: bool,
) -> list[dict]:
    """Every passage of one page: text sections, description, tables and pictures."""
    number = page.number + 1
    excluded = excluded_area(page)
    tables = [table for table in page.find_tables().tables
              if not (excluded and pymupdf.Rect(table.bbox).intersects(excluded))]
    skip = [pymupdf.Rect(table.bbox) for table in tables] + ([excluded] if excluded else [])
    units = page_units(page_lines(page, skip))
    pictures = [xref for xref in new_pictures(page, seen_images)
                if not (excluded and any(rect.intersects(excluded) for rect in page.get_image_rects(xref)))]
    words = sum(len(unit["text"].split()) for unit in units)
    described = (
        describe_all or bool(pictures) or words < config.MIN_TEXT_WORDS
        or drawn_curves(page) >= config.MIN_DRAWN_CURVES
    )

    text = "\n".join(unit["text"] for unit in units) or "(aucun texte)"
    for unit in units:
        unit["text"] = sentence_case(unit["text"], keep)
    fallback = next((unit["text"] for unit in units if unit.get("level") == 1), f"page {number}")
    title, description = fallback, []
    if described:
        clip = pymupdf.Rect(0, 0, page.rect.width, excluded.y0) if excluded else None
        picture = page.get_pixmap(dpi=config.PAGE_DPI, clip=clip).tobytes("png")
        title, description = split_description(vision.ask(PAGE_PROMPT.format(text=text), picture), fallback)
        for line in description:
            line["text"] = sentence_case(line["text"], keep)

    stem = Path(source).stem
    document = stem.replace("-", " ").replace("_", " ")
    context = f"{document}, page {number} : {title}"
    base = {"page": number, "source": source, "document": document, "document_id": stem.lower(), "title": title}
    records = []

    for kind, lines in (("text", units), ("page", description)):
        for chunk in chunk_units(lines, count_tokens):
            if sum(len(line.split()) for line in chunk["lines"]) < config.MIN_CHUNK_WORDS:
                continue
            header = context + (f"\nSection : {chunk['section']}" if chunk["section"] else "")
            records.append({**base, "type": kind, "content": header + "\n" + "\n".join(chunk["lines"])})

    for table in tables:
        records.append({**base, "type": "table", "content": context + "\n" + table_markdown(page, table)})

    for xref in pictures:
        seen_images.add(xref)
        path = config.IMAGES_DIR / f"{stem}_p{number}_{xref}.jpg"
        save_image(doc, xref, path)
        caption = vision.ask(CAPTION_PROMPT, path.read_bytes()) or "Image du document."
        records.append({**base, "type": "image", "image": path.name,
                        "content": f"{context}\nImage : {caption}"})
    return records


def save_image(doc: pymupdf.Document, xref: int, path: Path, max_side: int = 1024) -> None:
    """Save an embedded image as an RGB JPEG no larger than max_side pixels."""
    pix = pymupdf.Pixmap(doc, xref)
    if pix.n - pix.alpha >= 4:
        pix = pymupdf.Pixmap(pymupdf.csRGB, pix)
    image = Image.open(io.BytesIO(pix.tobytes("png"))).convert("RGB")
    image.thumbnail((max_side, max_side))
    image.save(path, "JPEG", quality=90)


def create_collection(client: QdrantClient, name: str) -> None:
    """(Re)create a collection: a dense vector for meaning, a sparse one for words,
    and an image vector for pictures."""
    if client.collection_exists(name):
        client.delete_collection(name)
    client.create_collection(
        collection_name=name,
        vectors_config={
            "text": models.VectorParams(size=config.TEXT_DIM, distance=models.Distance.COSINE),
            "image": models.VectorParams(size=config.IMAGE_DIM, distance=models.Distance.COSINE),
        },
        sparse_vectors_config={"bm25": models.SparseVectorParams(modifier=models.Modifier.IDF)},
    )
    client.create_payload_index(name, field_name="page", field_schema=models.PayloadSchemaType.INTEGER)


def run(assistant: str, log: Callable[[str], object] = print) -> int:
    """Rebuild the collection of an assistant from its PDFs and return the number of points."""
    folder = config.DATA_DIR / assistant
    pdfs = sorted(folder.glob("*.pdf"))
    if not pdfs:
        raise FileNotFoundError(f"No PDF found in {folder}")
    config.IMAGES_DIR.mkdir(parents=True, exist_ok=True)

    tokenizer = AutoTokenizer.from_pretrained(config.TEXT_MODEL)

    def count_tokens(text: str) -> int:
        return len(tokenizer.encode(text, add_special_tokens=False))

    vision = VisionModel(config.VISION_CACHE)
    describe_all = assistant in config.DESCRIBE_EVERY_PAGE
    records = []
    for pdf in pdfs:
        doc = pymupdf.open(pdf)
        keep = acronyms(doc)
        seen_images: set[int] = set()
        for page in doc:
            found = page_records(doc, page, pdf.name, vision, count_tokens, seen_images, keep, describe_all)
            records.extend(found)
            log(f"{pdf.name}, page {page.number + 1}/{len(doc)}: {found[0]['title'] if found else '-'}")
    vision.unload()
    log(f"{len(records)} passages to embed")

    contents = [record["content"] for record in records]
    dense = text_model().encode(contents, batch_size=16, normalize_embeddings=True, show_progress_bar=True)
    sparse = lexical.document_vectors(contents)
    pictures = [record for record in records if record["type"] == "image"]
    image_vectors = clip_image_model().encode(
        [Image.open(config.IMAGES_DIR / record["image"]) for record in pictures],
        batch_size=16, show_progress_bar=True,
    ) if pictures else []
    by_image = {record["image"]: vector for record, vector in zip(pictures, image_vectors)}

    points = []
    for record, dense_vector, sparse_vector in zip(records, dense, sparse):
        vector = {"text": dense_vector.tolist(), "bm25": models.SparseVector(**sparse_vector)}
        if record["type"] == "image":
            vector["image"] = by_image[record["image"]].tolist()
        points.append(models.PointStruct(id=str(uuid.uuid4()), vector=vector, payload=record))

    client = QdrantClient(url=config.QDRANT_URL)
    create_collection(client, assistant)
    client.upload_points(assistant, points=points, batch_size=64)
    log(f"Stored {len(points)} points in collection '{assistant}'")
    return len(points)


if __name__ == "__main__":
    for name in sys.argv[1:] or config.ASSISTANTS:
        run(name)
