#!/usr/bin/env python3
"""
ShavianKey lexicon pipeline (stdlib only).

    python3 SCRIPTS/build_lexicon.py extract    # readlex.json + enwiki  -> SCRIPTS/lexicon/*.tsv
    python3 SCRIPTS/build_lexicon.py compile    # SCRIPTS/lexicon/*.tsv  -> KeyBoard/Resources/*.bin
    python3 SCRIPTS/build_lexicon.py all        # both
    python3 SCRIPTS/build_lexicon.py fold USERDICT.json   # fold keyboard user edits back into custom.tsv
    python3 SCRIPTS/build_lexicon.py lookup WORD          # read lexicon.bin back (sanity check)

Source dictionaries (SCRIPTS/lexicon/, plain text, hand-editable):
    general.tsv      ordinary words
    proper.tsv       proper nouns, written with the naming dot  ·
    initialisms.tsv  initialisms, written with the initialism dot ⸰
    custom.tsv       hand additions/overrides, never overwritten by `extract`.
                     a line "-<shaw>" deletes that word from the compiled lexicon.

    each line: <shaw> TAB <freq per billion words> TAB <english:freq,english:freq,...>

Compiled outputs (KeyBoard/Resources/, little endian, mmapped by the keyboard):

    lexicon.bin   prediction / spelling trie, keyed WITHOUT the leading · or ⸰
        header  16 bytes: "SHLX" u16 version u16 alphabetCount u32 nodeCount u32 reserved
        alphabet          u32 unicode scalar × alphabetCount
        nodes   12 bytes: u32 firstChild, u8 childCount, u8 symbol, u8 best, u8 flags,
                          u8 score[plain], u8 score[proper], u8 score[initialism], u8 reserved
                children of a node are contiguous and sorted by symbol; node 0 is the root.
                flags bit 0/1/2 = this path is a plain / proper (·) / initialism (⸰) word.
                best = max score anywhere in this node's subtree (for pruned top-k search).

    translit.bin  english -> shavian, sorted for binary search
        header  16 bytes: "SHTR" u16 version u16 reserved u32 count u32 reserved
        offsets u32 × (count + 1), relative to the start of the blob
        blob    records "english\\tshaw\\tshaw..." (utf-8), best option first
"""

import json
import math
import struct
import sys
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
READLEX = ROOT / "SCRIPTS/data/readlex/readlex.json"
ENWIKI = ROOT / "SCRIPTS/data/wikipedia-word-frequency/enwiki-2023-04-13.txt"
LEXICON_DIR = ROOT / "SCRIPTS/lexicon"
RESOURCES = ROOT / "KeyBoard/Resources"

NAMING_DOT = "·"
INITIALISM_DOT = "⸰"
WORD_JOINER = "⁠"
VARIATION_SELECTOR = "︀"
HYPHEN = "-"

PLAIN, PROPER, INITIALISM = 0, 1, 2
FLAG_FILES = {PLAIN: "general.tsv", PROPER: "proper.tsv", INITIALISM: "initialisms.tsv"}

LEXICON_VERSION = 1
TRANSLIT_VERSION = 1
NODE = struct.Struct("<IBBBBBBBB")
SCORE_SCALE = 9.0  # u8 score = log2(1 + per-billion) * SCORE_SCALE; "the" lands around 230

# non-RRP pronunciations (GenAm, TrapBath, ...) are valid spellings but rank below the RRP one
VARIANT_WEIGHT = 0.5


def is_shavian_letter(c):
    return 0x10450 <= ord(c) <= 0x1047F


def split_prefix(shaw):
    """'·𐑤𐑳𐑯𐑛𐑩𐑯' -> (PROPER, '𐑤𐑳𐑯𐑛𐑩𐑯')"""
    if shaw.startswith(NAMING_DOT):
        return PROPER, shaw[1:]
    if shaw.startswith(INITIALISM_DOT):
        return INITIALISM, shaw[1:]
    return PLAIN, shaw


def normalize(shaw):
    return shaw.replace(WORD_JOINER, "").replace(VARIATION_SELECTOR, "")


def typeable(key):
    return key and all(is_shavian_letter(c) or c == HYPHEN for c in key) and not key.startswith(HYPHEN)


def score_u8(per_billion):
    return max(1, min(255, round(math.log2(1 + per_billion) * SCORE_SCALE)))


# MARK: - extract

def extract():
    readlex = json.loads(READLEX.read_text())
    senses = [r for group in readlex.values() for r in group]

    wiki_total = 0
    wiki = {}
    with ENWIKI.open() as f:
        for line in f:
            word, count = line.rsplit(" ", 1)
            wiki[word] = int(count)
            wiki_total += int(count)
    bnc_total = sum(r["freq"] for r in senses)

    by_latn = defaultdict(list)
    for r in senses:
        by_latn[r["Latn"]].append(r)

    # (category, shaw) -> {english: per-billion}
    entries = defaultdict(lambda: defaultdict(float))
    skipped = 0
    for latn, rs in by_latn.items():
        # how common is this english spelling: mean of the two corpora, per billion words
        bnc_pb = sum(r["freq"] for r in rs if r["var"].lower().startswith("rrp")) / bnc_total * 1e9
        wiki_pb = wiki.get(latn, 0) / wiki_total * 1e9
        latn_pb = (bnc_pb + wiki_pb) / 2

        # share it between senses by their BNC counts (+1 so unseen senses still get a little)
        rrp = [r for r in rs if r["var"].lower().startswith("rrp")] or rs
        weight_total = sum(r["freq"] + 1 for r in rrp)

        for r in rs:
            shaw = normalize(r["Shaw"])
            if r["pos"].startswith("NP0") and not shaw.startswith((NAMING_DOT, INITIALISM_DOT)):
                shaw = NAMING_DOT + shaw
            category, key = split_prefix(shaw)
            if not typeable(key):
                skipped += 1
                continue
            share = latn_pb * (r["freq"] + 1) / weight_total
            if r not in rrp:
                share *= VARIANT_WEIGHT
            entries[(category, shaw)][latn] += share

    LEXICON_DIR.mkdir(parents=True, exist_ok=True)
    for category, filename in FLAG_FILES.items():
        rows = []
        for (cat, shaw), english in entries.items():
            if cat != category:
                continue
            total = sum(english.values())
            eng = ",".join(f"{w}:{fmt(pb)}" for w, pb in sorted(english.items(), key=lambda kv: -kv[1]))
            rows.append((total, shaw, eng))
        rows.sort(key=lambda r: (-r[0], r[1]))
        with (LEXICON_DIR / filename).open("w") as f:
            f.write("# shaw\tfreq_per_billion\tenglish:freq_per_billion,...  (generated by build_lexicon.py extract)\n")
            for total, shaw, eng in rows:
                f.write(f"{shaw}\t{fmt(total)}\t{eng}\n")
        print(f"{filename}: {len(rows)} words")

    custom = LEXICON_DIR / "custom.tsv"
    if not custom.exists():
        custom.write_text("# hand additions/overrides: <shaw>\\t<freq_per_billion>\\t<english:freq,...>   or   -<shaw> to delete\n")
    print(f"skipped {skipped} senses that can't be typed as one word")


def fmt(x):
    return f"{x:.4g}" if x < 1000 else str(round(x))


# MARK: - compile

def read_tsvs():
    """-> {shaw: (per_billion, {english: per_billion})}, after custom.tsv is applied"""
    words = {}
    for filename in [*FLAG_FILES.values(), "custom.tsv"]:
        path = LEXICON_DIR / filename
        if not path.exists():
            continue
        for n, line in enumerate(path.read_text().splitlines(), 1):
            if not line.strip() or line.startswith("#"):
                continue
            if line.startswith("-"):
                words.pop(normalize(line[1:].strip()), None)
                continue
            parts = line.split("\t")
            shaw = normalize(parts[0].strip())
            pb = float(parts[1]) if len(parts) > 1 and parts[1].strip() else 0.0
            english = {}
            if len(parts) > 2 and parts[2].strip():
                for item in parts[2].split(","):
                    w, _, f = item.rpartition(":")
                    english[w] = float(f)
            category, key = split_prefix(shaw)
            if not typeable(key):
                raise SystemExit(f"{filename}:{n}: can't type {shaw!r} on the keyboard")
            words[shaw] = (pb, english)
    return words


def compile_lexicon(words):
    # nested dict trie: {symbol: child, ...} with terminal scores under key None
    root = {}
    for shaw, (pb, _) in words.items():
        category, key = split_prefix(shaw)
        node = root
        for c in key:
            node = node.setdefault(c, {})
        scores = node.setdefault(None, [0, 0, 0])
        scores[category] = max(scores[category], score_u8(pb))

    alphabet = sorted({c for shaw in words for c in split_prefix(shaw)[1]})
    symbol_index = {c: i for i, c in enumerate(alphabet)}
    assert len(alphabet) < 255

    def best(node):
        b = max(node.get(None, [0]))
        for c, child in node.items():
            if c is not None:
                b = max(b, best(child))
        node["best"] = b
        return b

    # best() stores under a str key that can't collide with single chars
    def children(node):
        return sorted(((c, n) for c, n in node.items() if c is not None and c != "best"), key=lambda kv: symbol_index[kv[0]])

    best(root)

    # breadth first so every node's children are contiguous
    order = [(0xFF, root)]
    first_child = []
    i = 0
    while i < len(order):
        _, node = order[i]
        kids = children(node)
        first_child.append(len(order) if kids else 0)
        order.extend((symbol_index[c], n) for c, n in kids)
        i += 1

    out = bytearray()
    out += struct.pack("<4sHHII", b"SHLX", LEXICON_VERSION, len(alphabet), len(order), 0)
    out += b"".join(struct.pack("<I", ord(c)) for c in alphabet)
    for idx, (symbol, node) in enumerate(order):
        scores = node.get(None, [0, 0, 0])
        flags = sum(1 << k for k in range(3) if scores[k] > 0)
        out += NODE.pack(first_child[idx], len(children(node)), symbol, node["best"], flags, *scores, 0)

    RESOURCES.mkdir(parents=True, exist_ok=True)
    (RESOURCES / "lexicon.bin").write_bytes(out)
    print(f"lexicon.bin: {len(words)} words, {len(order)} nodes, {len(alphabet)} symbols, {len(out) / 1e6:.2f} MB")


def compile_translit(words):
    options = defaultdict(dict)  # english -> {shaw: per_billion}
    for shaw, (_, english) in words.items():
        for w, pb in english.items():
            options[w][shaw] = max(options[w].get(shaw, 0), pb)

    records = []
    for w in sorted(options, key=lambda s: s.encode()):
        ranked = sorted(options[w].items(), key=lambda kv: (-kv[1], kv[0]))
        records.append("\t".join([w] + [s for s, _ in ranked]).encode())

    offsets, blob = [], bytearray()
    for rec in records:
        offsets.append(len(blob))
        blob += rec
    offsets.append(len(blob))

    out = bytearray(struct.pack("<4sHHII", b"SHTR", TRANSLIT_VERSION, 0, len(records), 0))
    out += struct.pack(f"<{len(offsets)}I", *offsets)
    out += blob
    (RESOURCES / "translit.bin").write_bytes(out)
    print(f"translit.bin: {len(records)} english words, {len(out) / 1e6:.2f} MB")


def compile_all():
    words = read_tsvs()
    compile_lexicon(words)
    compile_translit(words)


# MARK: - fold user edits back into custom.tsv

def fold(userdict_path):
    """the keyboard's userdict.json: {"version": 1, "added": {shaw: per_billion}, "removed": [shaw]}"""
    data = json.loads(Path(userdict_path).read_text())
    custom = LEXICON_DIR / "custom.tsv"
    lines = custom.read_text().splitlines() if custom.exists() else []
    existing = {l.split("\t")[0].lstrip("-") for l in lines if l and not l.startswith("#")}
    added = removed = 0
    for shaw, pb in data.get("added", {}).items():
        if shaw not in existing:
            lines.append(f"{shaw}\t{fmt(float(pb))}\t")
            added += 1
    for shaw in data.get("removed", []):
        if shaw not in existing:
            lines.append(f"-{shaw}")
            removed += 1
    custom.write_text("\n".join(lines) + "\n")
    print(f"custom.tsv: +{added} words, -{removed} words. run `compile` to rebuild")


# MARK: - lookup (reads lexicon.bin back, same algorithm as the Swift reader)

def lookup(word):
    data = (RESOURCES / "lexicon.bin").read_bytes()
    magic, version, alpha_count, node_count, _ = struct.unpack_from("<4sHHII", data, 0)
    assert magic == b"SHLX" and version == LEXICON_VERSION
    alphabet = [chr(x) for x in struct.unpack_from(f"<{alpha_count}I", data, 16)]
    nodes_at = 16 + 4 * alpha_count

    def node(i):
        return NODE.unpack_from(data, nodes_at + i * NODE.size)

    category, key = split_prefix(normalize(word))
    i = 0
    for c in key:
        first, count, *_ = node(i)
        sym = alphabet.index(c) if c in alphabet else -1
        i = next((first + k for k in range(count) if node(first + k)[2] == sym), None)
        if i is None:
            print(f"{word}: not in lexicon")
            return
    _, count, _, best, flags, *scores, _ = node(i)
    names = ["plain", "proper ·", "initialism ⸰"]
    print(f"{word}: " + (", ".join(f"{names[k]} score {scores[k]}" for k in range(3) if flags & (1 << k)) or "prefix only")
          + f"; best below {best}, {count} children")


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "all"
    if cmd == "extract":
        extract()
    elif cmd == "compile":
        compile_all()
    elif cmd == "all":
        extract()
        compile_all()
    elif cmd == "fold":
        fold(sys.argv[2])
    elif cmd == "lookup":
        for w in sys.argv[2:]:
            lookup(w)
    else:
        raise SystemExit(__doc__)
