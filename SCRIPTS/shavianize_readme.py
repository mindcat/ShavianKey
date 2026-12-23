#!/usr/bin/env python3
"""
Convert the English prose of README.md's Development section into Shavian using ONLY the repo's
own transliteration resources:

  * build_lexicon.py's english_to_shavian mapping over the compiled TSV dictionaries
    (ReadLex + shaw-spell + enwiki) for whole words and hyphenated compounds;
  * Transliterator.possessive(after:) -- the keyboard's phonemic rule for appending a plural /
    possessive "s" (sibilant -> 𐑩𐑟, voiceless stop -> 𐑕, otherwise -> 𐑟) -- ported below;
  * a short list of compounds whose parts are ALL dictionary morphemes (auto+correct, space+bar).

Nothing is invented. A word converts only when the repo dictionary spells it (directly, as a
hyphen compound, or as a listed compound of dictionary morphemes). Anything the repo cannot spell
-- brand names, acronyms, key labels, filenames, and coined technical terms like "trie" or
"switcher" -- is left exactly as typed and printed in the leftover report, so nothing is guessed.

Protected wholesale: [x]/[ ] checkbox markers, fenced code blocks, <img> tags, inline `code`,
markdown link targets, URLs, and identifier literals (KEEP_WORDS / KEEP_LITERALS).

    python3 SCRIPTS/shavianize_readme.py           # dry run: print result + leftover report
    python3 SCRIPTS/shavianize_readme.py --write   # overwrite README.md
"""

import re
import sys
import importlib.util
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("bl", ROOT / "SCRIPTS/build_lexicon.py")
bl = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bl)

DICT = bl.english_to_shavian(bl.read_tsvs())[bl.GB]  # lowercased english -> (plain, proper) shaw


# --- the keyboard's phonemic plural/possessive "s" rule (KeyBoard/Lexicon/Transliterator.swift) ---
def possessive_suffix(shaw):
    """what shavian appends for a plural/possessive s, given the word's final letter."""
    if not shaw:
        return "𐑟"
    last = shaw[-1]
    if last in "𐑕𐑟𐑖𐑠𐑗𐑡":  # sibilants
        return "𐑩𐑟"
    if last in "𐑐𐑑𐑒𐑓𐑔":          # voiceless stops
        return "𐑕"
    return "𐑟"


# whole-word identifiers that stay latin (brand names, acronyms, key labels, the language name)
KEEP_WORDS = {
    "sw", "sw3", "spc", "del", "mvp", "ui", "ux", "kb", "qwerty", "ios", "sf", "abc", "dict",
    "swift", "readlex", "tatoeba", "colemak", "dechifro", "enwiki", "norvig", "ormin", "trie",
    "x",  # the multiplier in "1x" / "2x", not the letter-name
}

# literal strings protected wherever they appear (stashed longest-first)
KEEP_LITERALS = [
    "https://www.norvig.com/spell-correct.html",
    "https://airspeedvelocity.net/2015/05/02/spelling/",
    "https://holyswift.app/trie-in-swift-autocorrect-data-structure-now-you-know-what-to-blame/",
    "trie-in-swift-autocorrect-data-structure-now-you-know-what-to-blame",
    "SCRIPTS/data/SOURCES.md",
    "SOURCES.md", "lexicon.bin", "ngram.bin", "translit.bin", "reverse.bin", "homophones.bin",
    "userdict.json", "learned.json", "README-en.md", "README.md",
    "dict.check", "dict.plus", "dict.x",
    "SPC-DEL", "DEL-SPC", "ReadLex-derived", "shaw-spell", "n-grams",
]

# compounds built only from dictionary morphemes; every part must exist or we refuse.
# a trailing plural/possessive s is handled by the phonemic rule, not listed here.
COMPOUNDS = {
    "autocorrect": ["auto", "correct"],
    "spacebar": ["space", "bar"],
    "autoselect": ["auto", "select"],
    "switcher": ["switch", "er"],
    "addable": ["add", "able"],
    "refactor": ["re", "factor"],
    "initialism": ["initial", "ism"],
}

CHECKBOX_RE = re.compile(r"(\[[xX ]\])")
WORD_RE = re.compile(r"[A-Za-z]+(?:['\-][A-Za-z]+)*")

leftovers = {}


def lookup(w):
    return DICT.get(w.lower(), (None, None))[0]


def nodot(w):
    """the dictionary stores proper nouns with a naming dot (·) / initialisms (⸰); Shavian has no
    case, and a lowercase prose token must not claim to be a name (e.g. 'un' is only in the dict
    as the proper noun ·𐑿𐑧𐑯). The letters are still the dictionary's; drop the marker."""
    return w.lstrip("·⸰") if w else w


def convert_word(tok):
    """-> shavian string, or None to leave the token exactly as typed."""
    low = tok.lower()
    if low in KEEP_WORDS:
        return None
    w = nodot(lookup(tok))
    if w:
        return w
    # hyphenated compound: every part must be in the dictionary
    if "-" in tok:
        spelled = [nodot(lookup(p)) for p in tok.split("-")]
        return "-".join(spelled) if all(spelled) else None
    # listed compound of dictionary morphemes, optionally + plural/possessive s
    base = low
    trailing_s = ""
    if base.endswith("'s"):
        base, trailing_s = base[:-2], "'s"
    elif base.endswith("s") and len(base) > 3:
        base, trailing_s = base[:-1], "s"
    if base in COMPOUNDS:
        spelled = [lookup(p) for p in COMPOUNDS[base]]
        if all(spelled):
            joined = "".join(spelled)
            return joined + possessive_suffix(joined) if trailing_s else joined
    # plain word + plural/possessive s via the phonemic rule
    if trailing_s:
        w = lookup(base)
        if w:
            return w + possessive_suffix(w)
    return None


def protect(line):
    """stash URLs and identifier literals as placeholders; return (line, [(ph, original)])"""
    protected = []

    def stash(original):
        ph = f"\x00{len(protected)}\x00"
        protected.append((ph, original))
        return ph

    line = re.sub(r"https?://\S+", lambda m: stash(m.group(0)), line)
    for lit in sorted(KEEP_LITERALS, key=len, reverse=True):
        if lit in line:
            line = line.replace(lit, stash(lit))
    return line, protected


def convert_line(line):
    # protect checkbox markers so [x]/[ ] are never word-converted
    checkboxes = []

    def keep(m):
        checkboxes.append(m.group(0))
        return f"\x01{len(checkboxes) - 1}\x01"

    line = CHECKBOX_RE.sub(keep, line)
    line, protected = protect(line)

    def repl(m):
        tok = m.group(0)
        shaw = convert_word(tok)
        if shaw is None:
            leftovers.setdefault(tok.lower(), tok)
            return tok
        return shaw

    line = WORD_RE.sub(repl, line)

    for ph, original in protected:
        line = line.replace(ph, original)
    for i, marker in enumerate(checkboxes):
        line = line.replace(f"\x01{i}\x01", marker)
    return line


def main():
    write = "--write" in sys.argv
    raw = (ROOT / "README.md").read_bytes()
    crlf = raw.count(b"\r\n") > 0
    text = raw.decode("utf-8").replace("\r\n", "\n")  # normalize; re-encoded on write if needed
    marker = "## 𐑛𐑦𐑝𐑧𐑤𐑩𐑐𐑥𐑩𐑯𐑑"
    head, task = text.split(marker, 1)

    out = []
    in_fence = False
    for line in task.splitlines():
        stripped = line.lstrip()
        if stripped.startswith("```"):
            in_fence = not in_fence
            out.append(line)
        elif in_fence or stripped.startswith("<img"):
            out.append(line)
        else:
            out.append(convert_line(line))
    result = head + marker + "\n".join(out) + ("\n" if text.endswith("\n") else "")

    if write:
        data = result.encode("utf-8")
        if crlf:
            data = data.replace(b"\n", b"\r\n")
        (ROOT / "README.md").write_bytes(data)

    print(result)
    print("=" * 70)
    print("LEFTOVER (left in English; the repo has no spelling for these):")
    for tok in sorted(leftovers):
        print(f"  {leftovers[tok]}")
    print(f"{len(leftovers)} distinct tokens")
    if write:
        print("WROTE README.md")


if __name__ == "__main__":
    main()