#!/usr/bin/env python3
"""
ShavianKey lexicon pipeline (stdlib only).

    python3 SCRIPTS/build_lexicon.py extract    # ReadLex + shaw-spell's new words + enwiki -> SCRIPTS/lexicon/*.tsv
    python3 SCRIPTS/build_lexicon.py compile    # SCRIPTS/lexicon/*.tsv  -> KeyBoard/Resources/*.bin
    python3 SCRIPTS/build_lexicon.py all        # both
    python3 SCRIPTS/build_lexicon.py fold USERDICT.json   # fold keyboard user edits (words + taught spellings) into custom.tsv
    python3 SCRIPTS/build_lexicon.py lookup WORD          # read lexicon.bin back (sanity check)
    python3 SCRIPTS/build_lexicon.py predict WORD WORD    # next words after a context, from ngram.bin
    python3 SCRIPTS/build_lexicon.py count eng_sentences.tsv.bz2   # tatoeba export -> SCRIPTS/data/tatoeba/eng-ngrams.tsv.gz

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

    ngram.bin   next-word prediction, from tatoeba's english sentences mapped to shavian:
        header  "SHNG", u16 version, u16 0, u32 words, u32 contexts1, u32 contexts2, u32 successors, u32 blob, u32 0
        words   u32 offsets × (words + 1) into the blob; word ids are in utf-8 byte order. besides
                shavian words: "*" (no context: overall most common), "," (after , ; :),
                "<s>" (sentence start), "·" (any name)
        ctx1    (u16 word, u16 0, u32 first successor) × (contexts1 + 1), sorted by word
        ctx2    (u16 word, u16 word, u32 first successor) × (contexts2 + 1), sorted
        succ    (u16 word, u8 british score, u8 american score) × successors; score 0 = not in that
                dialect, else 255 + 16·log2(p(next | context))
        blob    the words, utf-8

    reverse.bin   shavian -> english, same layout as translit.bin: records "shaw\\tenglish\\tenglish...",
                  keyed by the full word (dot included), most common english spelling first; american
                  order (color before colour) after "\\n" when it differs

    homophones.bin  which english reading of a shavian word fits after the previous english word
                  (𐑞𐑺: "over there", "their car"). same layout, records "prev\\tword:count\\tword:count...",
                  counts from tatoeba. the record "#fixed" lists words context must never pick
                  over the usual reading (colour/color, right/rite: same part of speech)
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
TATOEBA = ROOT / "SCRIPTS/data/tatoeba/eng-ngrams.tsv.gz"
ENWIKI = ROOT / "SCRIPTS/data/wikipedia-word-frequency/enwiki-2023-04-13.txt"
LEXICON_DIR = ROOT / "SCRIPTS/lexicon"
RESOURCES = ROOT / "KeyBoard/Resources"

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
NGRAM_VERSION = 1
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


# MARK: - count (tatoeba sentences -> english n-gram counts)

SENTENCE, COMMA, NAME, ANY = "<s>", ",", "·", "*"
TOKEN = None  # compiled on first use


def tokens(sentence):
    """"Tom's here, I think." -> [<s>, Tom's, here, ",", I, think, <s>]; None marks a break (numbers,
    symbols) that no n-gram may span"""
    import re
    global TOKEN
    TOKEN = TOKEN or re.compile(r"[A-Za-z]+(?:'[A-Za-z]+)*|[.!?]+|[,;:]|\S")
    out = [SENTENCE]
    for m in TOKEN.finditer(sentence.replace("’", "'")):
        tok = m.group()
        if tok[0].isalpha():
            out.append(tok)
        elif tok[0] in ".!?":
            out.append(SENTENCE)
        elif tok in ",;:":
            out.append(COMMA)
        elif tok not in "\"'()-–—":
            out.append(None)
    return out


def count(export_path):
    """english uni/bi/trigram counts. a word that's mostly capitalised mid-sentence is a name and
    written Capitalised (Tom, Boston, English); everything else is lowercased."""
    import bz2
    sentences = [line.split("\t", 2)[2] for line in bz2.open(export_path, "rt") if line.count("\t") >= 2]
    capital, lower = defaultdict(int), defaultdict(int)
    for s in sentences:
        toks = tokens(s)
        for prev, tok in zip(toks, toks[1:]):
            if tok and tok[0].isalpha() and prev not in (SENTENCE, None):
                (capital if tok[0].isupper() else lower)[tok.lower()] += 1
    names = {w for w, c in capital.items() if w != "i" and c >= 4 * lower.get(w, 0)}

    grams = [defaultdict(int) for _ in range(3)]
    for s in sentences:
        seq = [t if t in (SENTENCE, COMMA, None) else t.lower().capitalize() if t.lower() in names else t.lower()
               for t in tokens(s)]
        if seq[-1] != SENTENCE:
            seq.append(SENTENCE)
        for n in range(3):
            for i in range(len(seq) - n):
                g = seq[i:i + n + 1]
                if None not in g and g[-1] != SENTENCE and not (n and SENTENCE in g[1:]):
                    grams[n][tuple(g)] += 1

    TATOEBA.parent.mkdir(parents=True, exist_ok=True)
    lines = [f"# english n-grams from tatoeba ({len(sentences)} sentences): words TAB count. counts below 2 dropped"]
    for n in range(3):
        lines += [f"{' '.join(g)}\t{c}" for g, c in sorted(grams[n].items(), key=lambda kv: (-kv[1], kv[0])) if c >= 2]
    TATOEBA.write_bytes(gzip.compress(("\n".join(lines) + "\n").encode(), mtime=0))
    print(f"{TATOEBA.name}: {len(lines) - 1} n-grams from {len(sentences)} sentences, {len(names)} names")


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


# british -> american spelling changes; two readings of one shavian word that differ by one of
# these (and share a part of speech) are the same word spelled two ways
AMERICAN_SPELLINGS = [("our", "or"), ("isation", "ization"), ("ise", "ize"), ("ising", "izing"), ("ised", "ized"),
                      ("yse", "yze"), ("tre", "ter"), ("ogue", "og"), ("ence", "ense"), ("lled", "led"),
                      ("lling", "ling"), ("ller", "ler"), ("ae", "e"), ("oe", "e"), ("mme", "m"), ("grey", "gray"),
                      ("tyre", "tire"), ("cheque", "check"), ("mould", "mold"), ("plough", "plow"), ("kerb", "curb")]


def parts_of_speech():
    """english -> its main parts of speech (BNC count at least 5% of its top one; all, if BNC never saw it)"""
    counts = defaultdict(dict)
    for r in load(READLEX):
        tags = counts[r["Latn"].lower()]
        pos = r["pos"].split("-")[0]
        tags[pos] = max(tags.get(pos, 0), r["freq"])
    pos = defaultdict(set)
    for w, tags in counts.items():
        top = max(tags.values())
        pos[w] = {p for p, c in tags.items() if c >= top * 0.05}
    return pos


def american_of(british, candidates):
    for gb, us in AMERICAN_SPELLINGS:
        start = british.find(gb)
        while start >= 0:
            alt = british[:start] + us + british[start + len(gb):]
            if alt in candidates:
                return alt
            start = british.find(gb, start + 1)
    return None


def compile_reverse(words, pos):
    records = []
    for shaw in sorted(words, key=lambda s: s.encode()):
        english = words[shaw][1]
        if not english:
            continue
        gb = sorted(english, key=lambda w: (-english[w][GB], w))
        # american puts its own spelling right where the british one was
        us = list(gb)
        for w in gb:
            alt = american_of(w, english)
            if alt and pos[w] & pos[alt] and us.index(alt) > us.index(w):
                us.remove(alt)
                us.insert(us.index(w), alt)
        rec = "\t".join([shaw] + gb)
        if us != gb:
            rec += "\n" + "\t".join(us)
        records.append(rec.encode())
    write_records(RESOURCES / "reverse.bin", records)
    print(f"reverse.bin: {len(records)} shavian words")


def compile_homophones(words, pos):
    # shavian words with several english readings, and which readings context may choose
    groups = [list(english) for _, (_, english) in words.items() if len(english) > 1]
    choosable, members = set(), set()
    for group in groups:
        group = [w.lower() for w in group]
        members.update(group)
        for w in group:
            others = [o for o in group if o != w]
            if pos[w] and all(pos[o] and not (pos[w] & pos[o]) for o in others):
                choosable.add(w)
    fixed = members - choosable

    after = defaultdict(dict)  # prev english -> {word: count}
    for line in gzip.decompress(TATOEBA.read_bytes()).decode().splitlines():
        if line.startswith("#"):
            continue
        gram, c = line.rsplit("\t", 1)
        gram = gram.split(" ")
        if len(gram) == 2 and gram[1].lower() in members and int(c) >= 2 and gram[0] not in (COMMA,):
            after[gram[0].lower()][gram[1].lower()] = int(c)
    # only contexts where a choosable word shows up are any use
    after = {prev: counts for prev, counts in after.items() if any(w in choosable for w in counts)}

    records = [("#fixed\t" + "\t".join(sorted(fixed))).encode()]
    for prev in sorted(after, key=lambda s: s.encode()):
        items = sorted(after[prev].items(), key=lambda kv: -kv[1])
        records.append(("\t".join([prev] + [f"{w}:{c}" for w, c in items])).encode())
    records.sort()
    write_records(RESOURCES / "homophones.bin", records)
    print(f"homophones.bin: {len(after)} contexts, {len(choosable)} choosable words")


# a context needs this many sightings, and keeps its most likely successors
NGRAM_LIMITS = {1: (3, 12), 2: (10, 6)}
NGRAM_TRIGRAM_GAIN = 16  # p at least doubles vs the last word alone
NGRAM_NAME_PENALTY = 48  # tatoeba is mostly about Tom and Mary: names rank 8x lower as predictions


def ngram_score(p):
    return max(1, min(255, round(255 + 16 * math.log2(p))))


def english_to_shavian(words):
    """english -> (best plain-or-any spelling, best proper spelling) per dialect, from the tsvs"""
    options = defaultdict(dict)
    for shaw, (_, english) in words.items():
        for w, pb in english.items():
            options[w.lower()][shaw] = pb
    mapping = [{}, {}]
    for w, opts in options.items():
        for d in (GB, US):
            ranked = sorted(opts, key=lambda s: (-opts[s][d], s))
            plain = [s for s in ranked if split_prefix(s)[0] == PLAIN] or ranked
            proper = [s for s in ranked if split_prefix(s)[0] == PROPER] or ranked
            mapping[d][w] = (plain[0], proper[0])
    return mapping


def compile_ngrams(words):
    mapping = english_to_shavian(words)
    specials = {SENTENCE: SENTENCE, COMMA: COMMA}
    # dialect -> context tuple -> next -> count
    counts = [defaultdict(lambda: defaultdict(int)), defaultdict(lambda: defaultdict(int))]
    for line in gzip.decompress(TATOEBA.read_bytes()).decode().splitlines():
        if line.startswith("#"):
            continue
        gram, c = line.rsplit("\t", 1)
        gram, c = gram.split(" "), int(c)
        for d in (GB, US):
            shaw = []
            for tok in gram:
                if tok in specials:
                    shaw.append(specials[tok])
                elif (m := mapping[d].get(tok.lower())):
                    shaw.append(m[1] if tok[0].isupper() else m[0])
                else:
                    break
            else:
                *ctx, nxt = shaw
                ctxs = [tuple(ctx) or (ANY,)]
                generic = tuple(NAME if s.startswith(NAMING_DOT) else s for s in ctx)
                if generic != tuple(ctx):
                    ctxs.append(generic)  # any name works as context: "· 𐑦𐑟" for "Tom is", "Ann is"
                for k in ctxs:
                    counts[d][k][nxt] += c

    tables = {1: {}, 2: {}}  # order -> context -> {next: [gb score, us score]}
    for d in (GB, US):
        for ctx, nexts in counts[d].items():
            min_total, keep = NGRAM_LIMITS[len(ctx)]
            total = sum(nexts.values())
            if total < min_total:
                continue
            candidates = [(n, c) for n, c in nexts.items() if c >= 2 and n not in (COMMA, SENTENCE)]
            scored = []
            for n, c in candidates:
                s = ngram_score(c / total) - (NGRAM_NAME_PENALTY if n.startswith(NAMING_DOT) else 0)
                scored.append((max(1, s), n))
            scored.sort(key=lambda x: (-x[0], x[1]))
            for s, n in scored[:keep]:
                tables[len(ctx)].setdefault(ctx, {}).setdefault(n, [0, 0])[d] = s

    # a two-word context only earns its bytes where it says more than its last word alone
    for ctx in list(tables[2]):
        backoff = tables[1].get(ctx[1:], {})
        kept = {n: s for n, s in tables[2][ctx].items()
                if any(s[d] and s[d] >= backoff.get(n, [0, 0])[d] + NGRAM_TRIGRAM_GAIN for d in (GB, US))}
        if kept:
            tables[2][ctx] = kept
        else:
            del tables[2][ctx]

    vocab = sorted({w for order in tables.values() for ctx, nexts in order.items() for w in (*ctx, *nexts)},
                   key=lambda s: s.encode())
    assert len(vocab) < 65536
    ids = {w: i for i, w in enumerate(vocab)}

    succ = bytearray()
    def successors(nexts):
        start = len(succ) // 4
        for n, (gb, us) in sorted(nexts.items(), key=lambda kv: (-max(kv[1]), kv[0])):
            succ.extend(struct.pack("<HBB", ids[n], gb, us))
        return start

    ctx1, ctx2 = bytearray(), bytearray()
    for ctx in sorted(tables[1], key=lambda k: ids[k[0]]):
        ctx1 += struct.pack("<HHI", ids[ctx[0]], 0, successors(tables[1][ctx]))
    ctx1 += struct.pack("<HHI", 0xFFFF, 0, len(succ) // 4)
    for ctx in sorted(tables[2], key=lambda k: (ids[k[0]], ids[k[1]])):
        ctx2 += struct.pack("<HHI", ids[ctx[0]], ids[ctx[1]], successors(tables[2][ctx]))
    ctx2 += struct.pack("<HHI", 0xFFFF, 0xFFFF, len(succ) // 4)

    offsets, blob = [], bytearray()
    for w in vocab:
        offsets.append(len(blob))
        blob += w.encode()
    offsets.append(len(blob))

    out = bytearray(struct.pack("<4sHHIIIIII", b"SHNG", NGRAM_VERSION, 0, len(vocab), len(tables[1]), len(tables[2]),
                                len(succ) // 4, len(blob), 0))
    out += struct.pack(f"<{len(offsets)}I", *offsets) + ctx1 + ctx2 + succ + blob
    (RESOURCES / "ngram.bin").write_bytes(out)
    print(f"ngram.bin: {len(vocab)} words, {len(tables[1])} + {len(tables[2])} contexts, "
          f"{len(succ) // 4} successors, {len(out) / 1e6:.2f} MB")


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
    pos = parts_of_speech()
    compile_reverse(words, pos)
    compile_homophones(words, pos)
    compile_ngrams(words)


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


# MARK: - predict (reads ngram.bin back, same backoff as the Swift reader)

def predict(context, dialect=GB, limit=6):
    data = (RESOURCES / "ngram.bin").read_bytes()
    magic, version, _, nwords, n1, n2, nsucc, nblob, _ = struct.unpack_from("<4sHHIIIIII", data, 0)
    assert magic == b"SHNG" and version == NGRAM_VERSION
    offsets = struct.unpack_from(f"<{nwords + 1}I", data, 32)
    at1 = 32 + 4 * (nwords + 1)
    at2 = at1 + 8 * (n1 + 1)
    at_succ = at2 + 8 * (n2 + 1)
    at_blob = at_succ + 4 * nsucc
    vocab = [data[at_blob + offsets[i]:at_blob + offsets[i + 1]].decode() for i in range(nwords)]
    ids = {w: i for i, w in enumerate(vocab)}
    rec1 = {struct.unpack_from("<H", data, at1 + 8 * i)[0]: i for i in range(n1)}
    rec2 = {struct.unpack_from("<HH", data, at2 + 8 * i): i for i in range(n2)}

    def successors(at, i):
        first, end = struct.unpack_from("<I", data, at + 8 * i + 4)[0], struct.unpack_from("<I", data, at + 8 * i + 12)[0]
        out = {}
        for k in range(first, end):
            w, *s = struct.unpack_from("<HBB", data, at_succ + 4 * k)
            if s[dialect]:
                out[vocab[w]] = s[dialect]
        return out

    ctx = [NAME if c.startswith(NAMING_DOT) and c not in ids else c for c in context][-2:]
    scores = {}
    if len(ctx) == 2 and (ids.get(ctx[0]), ids.get(ctx[1])) in rec2:
        scores = successors(at2, rec2[(ids[ctx[0]], ids[ctx[1]])])
    last = ids.get(ctx[-1]) if ctx else ids[ANY]
    for w, s in successors(at1, rec1.get(last, rec1[ids[ANY]])).items():
        scores[w] = max(scores.get(w, 0), s)
    return sorted(scores.items(), key=lambda kv: -kv[1])[:limit]


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "all"
    if cmd == "extract":
        extract()
    elif cmd == "compile":
        compile_all()
    elif cmd == "all":
        extract()
        compile_all()
    elif cmd == "predict":
        print(predict(sys.argv[2:]))
    elif cmd == "count":
        count(sys.argv[2])
    elif cmd == "fold":
        fold(sys.argv[2])
    elif cmd == "lookup":
        for w in sys.argv[2:]:
            lookup(w)
    else:
        raise SystemExit(__doc__)
