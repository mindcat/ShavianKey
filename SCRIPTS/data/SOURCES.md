# Data sources

Raw inputs for the lexicon build (P3). Everything here is redistributable; licences sit beside each source.

| Path | Source | Pinned commit | Licence |
|---|---|---|---|
| `readlex/readlex.json.gz` | [Shavian-info/readlex](https://github.com/Shavian-info/readlex) — Kingsley Read Lexicon: Latn, Shaw, C5 POS, IPA, BNC freq. The base of the build | `8343343090385938bf8a901748117dce94d9e570` (gzipped, `gzip -9 -n`) | MIT, (c) 2024 Shavian-info |
| `shaw-spell/readlex.json.gz` | [cozmic72/shaw-spell-data](https://github.com/cozmic72/shaw-spell-data) — ReadLex (Kingsley Read Lexicon: Latn, Shaw, C5 POS, IPA, BNC freq) with shaw-spell's editorial patches | `fa682ada633eb4c526c94e01f1ef7e4ad4bc3c0a` | ReadLex MIT, (c) 2024 Shavian-info; patches used with the author's express permission. See `shaw-spell/NOTICE.md` |
| `tatoeba/eng-ngrams.tsv.gz` | [Tatoeba](https://tatoeba.org/en/downloads) `per_language/eng/eng_sentences.tsv.bz2`, export of 2026-10-24 (2,039,572 sentences), reduced to english 1–3-gram counts by `build_lexicon.py count` | export date | CC BY 2.0 FR, see `tatoeba/LICENSE.txt` |
| `wikipedia-word-frequency/enwiki-2023-04-13.txt` | [IlyaSemenov/wikipedia-word-frequency](https://github.com/IlyaSemenov/wikipedia-word-frequency) `results/` | `325f6696e2e4fc31aee7ebfccad7601e4ac70168` | MIT, (c) 2015 Ilya Semenov |

## Not included

- **google-10000-english** (first20hours): derived from the Google Web Trillion Word Corpus; its author
  advises against commercial use without an LDC licence. ReadLex + enwiki already cover its role.
- **shaw-spell's frequencies and part-of-speech re-tags**: its `freq` is one per-word count from a
  larger, subtitle-like corpus, copied onto every sense (so `don` as a name gets 2.57M, `you` gets a
  proper-noun sense at 15M), and some senses are re-tagged (`I` as CRD, `you` as VVI) or dropped
  (`circumstances`, british `chances`). Ranking needs BNC's per-sense counts, so only the senses whose
  spelling upstream doesn't have are taken from it (see `supplement` in `build_lexicon.py`).

## Notes for the build

- Next words (`ngram.bin`): tatoeba's english, respelled with each dialect's most common spelling.
  Words mostly capitalised mid-sentence are names; tatoeba is full of Tom and Mary, so names rank
  8x lower as predictions, and any name also counts as a generic `·` context.

- shaw-spell adds ~2,700 words. They have no BNC count, so enwiki ranks them at a quarter weight;
  the most common names it tags as plain words (graham, croatian, ...) are listed by hand in
  `SHAW_SPELL_NAMES` and made proper nouns.
- Frequencies: plain words average BNC and enwiki; proper nouns, initialisms and letter names use
  their own BNC count (enwiki is lowercased, so it can't tell "who" from "WHO"), and a few enwiki
  markup leftovers (`amp`, `lt`, ...) use BNC only. See `extract` in `build_lexicon.py`.
- Dialects: every count is kept twice, british (RRP preferred) and american (GenAm, then RRPVar spellings
  with an american merger: trap-bath, cot-caught, lot-palm); the non-preferred spelling gets half.
- Proper nouns are not dotted in the data; they are `pos == "NP0"`. The build adds the naming dot `·`.
- Initialisms are already written `⸰` followed by U+2060 WORD JOINER(s), e.g. `⸰⁠𐑚𐑚𐑒` (BBC).
  The build must strip U+2060 when keying the trie.
