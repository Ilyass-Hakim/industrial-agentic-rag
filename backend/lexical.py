"""BM25 sparse vectors, so that exact words such as acronyms, names and phone numbers
are found even when the meaning of the question is close to other passages."""

import re
import unicodedata
import zlib
from collections import Counter

K1 = 1.2
B = 0.75

STOPWORDS = frozenset("""
a au aux avec ce ces cet cette comme comment combien d dans de des du elle elles en est et
etait ete etre fait faire il ils je l la le les leur leurs lui ma mais me mes moi mon ne nos
notre nous on ont ou par pas peut peuvent plus pour pourquoi qu quand que quel quelle quelles
quels qui quoi sa sans se ses si son sont sur ta te tes toi ton tous tout toute toutes tres
tu un une vos votre vous y
""".split())


def words(text: str) -> list[str]:
    """Lowercase words without accents, stopwords or plural s."""
    plain = unicodedata.normalize("NFKD", text.lower())
    plain = "".join(char for char in plain if not unicodedata.combining(char))
    tokens = []
    for word in re.findall(r"[a-z0-9]+", plain):
        if word in STOPWORDS or (len(word) < 2 and not word.isdigit()):
            continue
        if len(word) > 3 and word.endswith("s"):
            word = word[:-1]
        tokens.append(word)
    return tokens


def _index(word: str) -> int:
    return zlib.crc32(word.encode()) & 0x7FFFFFFF


def document_vectors(texts: list[str]) -> list[dict]:
    """One sparse vector per text, with BM25 term weights. Qdrant adds the IDF part."""
    tokenized = [words(text) for text in texts]
    average = sum(len(tokens) for tokens in tokenized) / max(len(tokenized), 1) or 1
    vectors = []
    for tokens in tokenized:
        counts = Counter(_index(word) for word in tokens)
        norm = K1 * (1 - B + B * len(tokens) / average)
        vectors.append({
            "indices": list(counts),
            "values": [count * (K1 + 1) / (count + norm) for count in counts.values()],
        })
    return vectors


def query_vector(text: str) -> dict:
    """The sparse vector of a question: each of its words counts once."""
    indices = sorted({_index(word) for word in words(text)})
    return {"indices": indices, "values": [1.0] * len(indices)}
