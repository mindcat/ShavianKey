# Data sources

Raw inputs for the lexicon build (P3). Everything here is redistributable; licences sit beside each source.

| Path | Source | Pinned commit | Licence |
|---|---|---|---|
| `readlex/readlex.json` | [Shavian-info/readlex](https://github.com/Shavian-info/readlex) — Kingsley Read Lexicon: Latn, Shaw, C5 POS, IPA, BNC freq | `8343343090385938bf8a901748117dce94d9e570` | MIT, (c) 2024 Shavian-info |
| `wikipedia-word-frequency/enwiki-2023-04-13.txt` | [IlyaSemenov/wikipedia-word-frequency](https://github.com/IlyaSemenov/wikipedia-word-frequency) `results/` | `325f6696e2e4fc31aee7ebfccad7601e4ac70168` | MIT, (c) 2015 Ilya Semenov |

## Not included

- **google-10000-english** (first20hours): derived from the Google Web Trillion Word Corpus; its author
  advises against commercial use without an LDC licence. ReadLex + enwiki already cover its role.
- **shaw-spell-data `readlex.json`** (cozmic72): an enriched ReadLex (61k entries, editorial patches,
  affixes). Rechecked 2026-10-26 at `fa682ada`: still no LICENSE file; the README passes on ReadLex's
  MIT notice but says the patches are "this repository author's own work" with no licence grant
  (shaw-spell's own MIT LICENSE covers its code, not the data repo). Not vendored, and not used as a
  reference for edits either. Revisit if the author licenses the patches.

## Notes for the build

- Frequencies: plain words average BNC and enwiki; proper nouns, initialisms and letter names use
  their own BNC count (enwiki is lowercased, so it can't tell "who" from "WHO"), and a few enwiki
  markup leftovers (`amp`, `lt`, ...) use BNC only. See `extract` in `build_lexicon.py`.
- Dialects: every count is kept twice, british (RRP preferred) and american (GenAm, then TrapBath
  preferred); the non-preferred spelling gets half.
- Proper nouns are not dotted in ReadLex; they are `pos == "NP0"`. The build adds the naming dot `·`.
- Initialisms are already written `⸰` followed by U+2060 WORD JOINER(s), e.g. `⸰⁠𐑚𐑚𐑒` (BBC).
  The build must strip U+2060 when keying the trie.
