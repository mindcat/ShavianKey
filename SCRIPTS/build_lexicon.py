#!/usr/bin/env python3
"""
ShavianKey lexicon pipeline (stdlib only).

    python3 SCRIPTS/build_lexicon.py extract    # ReadLex + shaw-spell's new words + enwiki -> SCRIPTS/lexicon/*.tsv
    python3 SCRIPTS/build_lexicon.py compile    # SCRIPTS/lexicon/*.tsv  -> KeyBoard/Resources/*.bin
    python3 SCRIPTS/build_lexicon.py all        # both
    python3 SCRIPTS/build_lexicon.py fold USERDICT.json   # fold keyboard user edits (words + taught spellings) into custom.tsv
    python3 SCRIPTS/build_lexicon.py lookup WORD          # read lexicon.bin back (sanity check)

Source dictionaries (SCRIPTS/lexicon/, plain text, hand-editable):
    general.tsv      ordinary words
    proper.tsv       proper nouns, written with the naming dot  ·
    initialisms.tsv  initialisms, written with the initialism dot ⸰
    custom.tsv       hand additions/overrides, never overwritten by `extract`.
                     a line "-<shaw>" deletes that word from the compiled lexicon.

    each line: <shaw> TAB <freq> TAB <english:freq,english:freq,...>
    freq is per billion words, written "gb/us" when the two dialects differ (just "gb" otherwise):
    british prefers RRP spellings, american prefers GenAm, then RRP variants that reflect an american vowel merger (see `variant`).

Compiled outputs (KeyBoard/Resources/, little endian, mmapped by the keyboard):

    lexicon.bin   prediction / spelling trie, keyed WITHOUT the leading · or ⸰
        header  16 bytes: "SHLX" u16 version u16 alphabetCount u32 nodeCount u32 reserved
        alphabet          u32 unicode scalar × alphabetCount
        nodes   16 bytes: u32 firstChild, u8 childCount, u8 symbol, u8 best, u8 flags,
                          u8 gb[plain, proper, initialism], u8 us[plain, proper, initialism], u16 reserved
                children of a node are contiguous and sorted by symbol; node 0 is the root.
                flags bit 0/1/2 = this path is a plain / proper (·) / initialism (⸰) word.
                best = max score (either dialect) anywhere in this node's subtree, for pruned top-k search.

    translit.bin  english -> shavian, sorted for binary search
        header  16 bytes: "SHTR" u16 version u16 reserved u32 count u32 reserved
        offsets u32 × (count + 1), relative to the start of the blob
        blob    records "english\\tshaw\\tshaw..." (utf-8), best option first for british.
                if american orders them differently the record continues "\\nshaw\\tshaw..."

    reverse.bin   shavian -> english (app only, ShavianKey/Resources/), same layout as translit.bin:
                  records "shaw\\tenglish\\tenglish...", keyed by the full word (dot included),
                  most common english spelling first
"""

import gzip
import json
import math
import struct
import sys
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
READLEX = ROOT / "SCRIPTS/data/readlex/readlex.json.gz"  # upstream ReadLex: the base, with per-sense BNC counts
SHAW_SPELL = ROOT / "SCRIPTS/data/shaw-spell/readlex.json.gz"  # ReadLex + shaw-spell patches: new words only
ENWIKI = ROOT / "SCRIPTS/data/wikipedia-word-frequency/enwiki-2023-04-13.txt"
LEXICON_DIR = ROOT / "SCRIPTS/lexicon"
RESOURCES = ROOT / "KeyBoard/Resources"
APP_RESOURCES = ROOT / "ShavianKey/Resources"

NAMING_DOT = "·"
INITIALISM_DOT = "⸰"
WORD_JOINER = "⁠"
VARIATION_SELECTOR = "︀"
HYPHEN = "-"

PLAIN, PROPER, INITIALISM = 0, 1, 2
GB, US = 0, 1
FLAG_FILES = {PLAIN: "general.tsv", PROPER: "proper.tsv", INITIALISM: "initialisms.tsv"}

LEXICON_VERSION = 2
TRANSLIT_VERSION = 2
NODE = struct.Struct("<IBBBB3B3BH")
SCORE_SCALE = 9.0  # u8 score = log2(1 + per-billion) * SCORE_SCALE; "the" lands around 230

# a pronunciation that isn't the dialect's own (GenAm in british, RRP in american, ...) is still a
# valid spelling but ranks below the preferred one
VARIANT_WEIGHT = 0.5

# enwiki counts are lowercased, so they can't tell "may" from "May" or "who" from "WHO", and the
# dump's leftover markup inflates some words. proper nouns, initialisms and letter names use their
# own BNC count instead; plain words get the share of the enwiki count BNC says is plain.
BNC_ONLY_POS = ("NP0", "ZZ0")
WIKI_MARKUP = {"amp", "lt", "gt", "quot", "ref", "thumb", "cite", "isbn", "align", "style", "class", "span", "br"}
# a proper noun BNC never saw (barack, beyonce) falls back to this share of its enwiki count,
# but only when the english spelling has no plain senses to claim it
PROPER_WIKI_FALLBACK = 0.5
# words only shaw-spell has are mostly rare, and some are names tagged as plain words (graham,
# stevens), so their enwiki-only ranking is damped
SUPPLEMENT_WEIGHT = 0.25
# the most common of those mistagged names (and proper adjectives), checked by hand: made proper nouns
SHAW_SPELL_NAMES = set("""
    graham costa croatian madison han byzantine otto spencer hitler chen stevens gibson kyle ernst logan
    baldwin ana salem bruno chan toyota sherman telugu ming buddha gandhi wong webster cherokee saxony lindsay
    bavarian hammond schmidt weber marcel tate fleming holt elvis darren holden bowie tudor hogan luna mel
    lorraine mercedes torah jain quincy melissa cornish dexter ambrose brock serb barney strauss isis sanchez
    einstein ava slater sami cheyenne corey jericho lund slovene merlin volvo levin tiffany guernsey fuji cho
    hellenistic mohawk vila frankish rory aztec duff haley zack saskatoon manchu inca jude cree becky lev
    athena cambrian triassic kelvin chechen zulu rudd hess disneyland mahal roxy shinto cora alaskan cisco
    kylie tarzan pepsi selma holm abba guan davy vauxhall cassandra horst comanche ashkenazi patsy borg tuscan
    jaffa tay byzantium merle granger lakota chicano muscat phoenician cartesian rishi klamath chinook chevy
""".split())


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

# vowel mergers general american has; an RRPVar spelling that reflects one is how americans say it
AMERICAN_MERGERS = {"trap-bath", "cot-caught", "lot-palm"}


def variant(r):
    """rrp | genam | merged (an RRP variant with an american merger) | other (GenAmVar, GenAus, ...)"""
    v = r["var"].lower().replace(" ", "")
    if v in ("rrp", "genam"):
        return v
    if v == "trapbath" or (v == "rrpvar" and AMERICAN_MERGERS & set(r.get("mergers", []))):
        return "merged"
    return "other"


def preferred(senses, dialect):
    """the senses that are this dialect's own pronunciation, decided per part of speech"""
    by_pos = defaultdict(list)
    for r in senses:
        by_pos[r["pos"]].append(r)
    out = []
    for group in by_pos.values():
        order = ("genam", "merged", "rrp") if dialect == US else ("rrp",)
        out += next(([r for r in group if variant(r) == v] for v in order if any(variant(r) == v for r in group)), group)
    return out


def bnc_only(r):
    return r["pos"].startswith(BNC_ONLY_POS) or r["Shaw"].startswith(INITIALISM_DOT)


def load(path):
    return [r for group in json.loads(gzip.decompress(path.read_bytes())).values() for r in group]


def supplement(upstream, shaw_spell):
    """shaw-spell senses whose spelling upstream ReadLex doesn't have for that word: ~2,500 new
    words and a few respellings. the rest of shaw-spell is upstream with re-tagged parts of speech
    and its own per-word counts, which rank worse than BNC's, so only these are taken. they have
    no BNC count; enwiki ranks them, at SUPPLEMENT_WEIGHT"""
    known = defaultdict(set)
    for r in upstream:
        known[r["Latn"].lower()].add(normalize(r["Shaw"]))
    out = []
    for r in shaw_spell:
        latn = r["Latn"].lower()
        if normalize(r["Shaw"]) not in known.get(latn, ()):
            pos = "NP0" if latn in SHAW_SPELL_NAMES and latn not in known else r["pos"]
            out.append({**r, "Latn": latn, "pos": pos, "freq": 0, "new": True})
    return out


def extract():
    upstream = load(READLEX)
    senses = upstream + supplement(upstream, load(SHAW_SPELL))

    wiki_total = 0
    wiki = {}
    with ENWIKI.open() as f:
        for line in f:
            word, count = line.rsplit(" ", 1)
            wiki[word] = int(count)
            wiki_total += int(count)
    # BNC counts are copied onto every variant of a sense, so only count the RRP ones
    bnc_total = sum(r["freq"] for r in upstream if variant(r) == "rrp")

    def per_billion(count, total):
        return count / total * 1e9

    by_latn = defaultdict(list)
    for r in senses:
        by_latn[r["Latn"]].append(r)

    # (category, shaw) -> {english: [gb per-billion, us per-billion]}
    entries = defaultdict(lambda: defaultdict(lambda: [0.0, 0.0]))
    skipped = 0
    for latn, rs in by_latn.items():
        wiki_pb = 0 if latn in WIKI_MARKUP else per_billion(wiki.get(latn, 0), wiki_total)
        rrp = [r for r in rs if variant(r) == "rrp"] or rs
        bnc_plain = sum(r["freq"] for r in rrp if not bnc_only(r))
        bnc_other = sum(r["freq"] for r in rrp if bnc_only(r))
        has_plain = any(not bnc_only(r) for r in rs)

        # plain senses share one number: the mean of BNC and the plain part of enwiki
        plain_fraction = bnc_plain / (bnc_plain + bnc_other) if bnc_plain + bnc_other else 1.0
        bnc_plain_pb = per_billion(bnc_plain, bnc_total)
        plain_pb = (bnc_plain_pb + wiki_pb * plain_fraction) / 2 if latn not in WIKI_MARKUP else bnc_plain_pb

        for dialect in (GB, US):
            own = preferred(rs, dialect)
            own_ids = {id(r) for r in own}
            # split the plain number between plain senses by BNC count (+1 so unseen senses get a little)
            plain_weight = sum(r["freq"] + 1 for r in own if not bnc_only(r))
            other_zero = [r for r in own if bnc_only(r) and r["freq"] == 0]

            for r in rs:
                shaw = normalize(r["Shaw"])
                if r["pos"].startswith("NP0") and not shaw.startswith((NAMING_DOT, INITIALISM_DOT)):
                    shaw = NAMING_DOT + shaw
                category, key = split_prefix(shaw)
                if not typeable(key):
                    skipped += dialect == GB
                    continue
                if not bnc_only(r):
                    share = plain_pb * (r["freq"] + 1) / plain_weight if plain_weight else 0
                elif r["freq"]:
                    share = per_billion(r["freq"], bnc_total)
                elif not has_plain and other_zero:
                    share = wiki_pb * PROPER_WIKI_FALLBACK / len(other_zero)
                else:
                    share = 0
                if id(r) not in own_ids:
                    share *= VARIANT_WEIGHT
                if r.get("new"):
                    share *= SUPPLEMENT_WEIGHT
                entries[(category, shaw)][latn][dialect] += share

    LEXICON_DIR.mkdir(parents=True, exist_ok=True)
    for category, filename in FLAG_FILES.items():
        rows = []
        for (cat, shaw), english in entries.items():
            if cat != category:
                continue
            total = [sum(pb[d] for pb in english.values()) for d in (GB, US)]
            eng = ",".join(f"{w}:{fmt_pair(pb)}" for w, pb in sorted(english.items(), key=lambda kv: -kv[1][GB]))
            rows.append((total, shaw, eng))
        rows.sort(key=lambda r: (-r[0][GB], r[1]))
        with (LEXICON_DIR / filename).open("w") as f:
            f.write("# shaw\tfreq_per_billion\tenglish:freq_per_billion,...  (generated by build_lexicon.py extract)\n")
            for total, shaw, eng in rows:
                f.write(f"{shaw}\t{fmt_pair(total)}\t{eng}\n")
        print(f"{filename}: {len(rows)} words")

    custom = LEXICON_DIR / "custom.tsv"
    if not custom.exists():
        custom.write_text("# hand additions/overrides: <shaw>\\t<freq_per_billion>\\t<english:freq,...>   or   -<shaw> to delete\n")
    print(f"skipped {skipped} senses that can't be typed as one word")


def fmt(x):
    return f"{x:.4g}" if x < 1000 else str(round(x))


def fmt_pair(pb):
    gb, us = fmt(pb[GB]), fmt(pb[US])
    return gb if gb == us else f"{gb}/{us}"


def parse_pair(text):
    """"12/34" -> (12.0, 34.0), "12" -> (12.0, 12.0)"""
    gb, _, us = text.partition("/")
    return float(gb), float(us or gb)


# MARK: - compile

def read_tsvs():
    """-> {shaw: ((gb, us), {english: (gb, us)})} per billion, after custom.tsv is applied"""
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
            pb = parse_pair(parts[1].strip()) if len(parts) > 1 and parts[1].strip() else (0.0, 0.0)
            english = {}
            if len(parts) > 2 and parts[2].strip():
                for item in parts[2].split(","):
                    w, _, f = item.rpartition(":")
                    english[w] = parse_pair(f)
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
        scores = node.setdefault(None, [[0, 0, 0], [0, 0, 0]])
        for d in (GB, US):
            scores[d][category] = max(scores[d][category], score_u8(pb[d]))

    alphabet = sorted({c for shaw in words for c in split_prefix(shaw)[1]})
    symbol_index = {c: i for i, c in enumerate(alphabet)}
    assert len(alphabet) < 255

    def best(node):
        b = max(max(s) for s in node.get(None, [[0]]))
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
        gb, us = node.get(None, [[0, 0, 0], [0, 0, 0]])
        flags = sum(1 << k for k in range(3) if gb[k] or us[k])
        out += NODE.pack(first_child[idx], len(children(node)), symbol, node["best"], flags, *gb, *us, 0)

    RESOURCES.mkdir(parents=True, exist_ok=True)
    (RESOURCES / "lexicon.bin").write_bytes(out)
    print(f"lexicon.bin: {len(words)} words, {len(order)} nodes, {len(alphabet)} symbols, {len(out) / 1e6:.2f} MB")


def compile_translit(words):
    options = defaultdict(dict)  # english -> {shaw: (gb, us)}
    for shaw, (_, english) in words.items():
        for w, pb in english.items():
            old = options[w].get(shaw, (0, 0))
            options[w][shaw] = (max(old[GB], pb[GB]), max(old[US], pb[US]))

    records = []
    for w in sorted(options, key=lambda s: s.encode()):
        gb, us = ([s for s, _ in sorted(options[w].items(), key=lambda kv: (-kv[1][d], kv[0]))] for d in (GB, US))
        rec = "\t".join([w] + gb)
        if us != gb:
            rec += "\n" + "\t".join(us)
        records.append(rec.encode())

    write_records(RESOURCES / "translit.bin", records)
    print(f"translit.bin: {len(records)} english words")


def compile_reverse(words):
    records = []
    for shaw in sorted(words, key=lambda s: s.encode()):
        english = words[shaw][1]
        if english:
            ranked = sorted(english, key=lambda w: (-english[w][GB], w))
            records.append("\t".join([shaw] + ranked).encode())
    APP_RESOURCES.mkdir(parents=True, exist_ok=True)
    write_records(APP_RESOURCES / "reverse.bin", records)
    print(f"reverse.bin: {len(records)} shavian words")


def write_records(path, records):
    """sorted utf-8 records -> the SHTR layout both translit.bin and reverse.bin use"""
    offsets, blob = [], bytearray()
    for rec in records:
        offsets.append(len(blob))
        blob += rec
    offsets.append(len(blob))

    out = bytearray(struct.pack("<4sHHII", b"SHTR", TRANSLIT_VERSION, 0, len(records), 0))
    out += struct.pack(f"<{len(offsets)}I", *offsets)
    out += blob
    path.write_bytes(out)


def compile_all():
    words = read_tsvs()
    compile_lexicon(words)
    compile_translit(words)
    compile_reverse(words)


# MARK: - fold user edits back into custom.tsv

def fold(userdict_path):
    """the keyboard's userdict.json: {"added": {shaw: per_billion}, "removed": [shaw],
    "transliterations": {english: [shaw, ...]}}"""
    data = json.loads(Path(userdict_path).read_text())
    custom = LEXICON_DIR / "custom.tsv"
    lines = custom.read_text().splitlines() if custom.exists() else []
    existing = {l.split("\t")[0].lstrip("-") for l in lines if l and not l.startswith("#")}

    taught = defaultdict(list)  # shaw -> english words the user taught it for
    for english, spellings in data.get("transliterations", {}).items():
        for shaw in spellings:
            taught[shaw].append(english)

    # a custom.tsv line replaces the whole entry, so a word that's already bundled keeps its
    # english spellings and frequency, and just gains the ones the user taught
    bundled = read_tsvs()
    added = removed = 0
    for shaw, pb in data.get("added", {}).items():
        if shaw in existing:
            continue
        freq, english = bundled.get(shaw, ((float(pb), float(pb)), {}))
        english = dict(english)
        for w in taught[shaw]:
            english.setdefault(w, (float(pb), float(pb)))
        columns = ",".join(f"{w}:{fmt_pair(f)}" for w, f in english.items())
        lines.append(f"{shaw}\t{fmt_pair(freq)}\t{columns}")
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

    def show(k):
        gb, us = scores[k], scores[3 + k]
        return f"{names[k]} score {gb}" + (f" (american {us})" if us != gb else "")
    print(f"{word}: " + (", ".join(show(k) for k in range(3) if flags & (1 << k)) or "prefix only")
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
