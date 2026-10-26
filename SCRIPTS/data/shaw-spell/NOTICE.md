# shaw-spell data

`readlex.json.gz` is `readlex.json` from [cozmic72/shaw-spell-data](https://github.com/cozmic72/shaw-spell-data)
at commit `fa682ada633eb4c526c94e01f1ef7e4ad4bc3c0a` (2026-10-15), gzipped (`gzip -9 -n`), otherwise unmodified.

It is upstream [ReadLex](https://github.com/Shavian-info/readlex) (MIT, (c) 2024 Shavian-info; full text in
`ReadLex-LICENSE`) with shaw-spell's editorial patches applied. The data repository has no LICENSE file;
its author (cozmic72 / joro.io) gave ShavianKey express permission to use and redistribute it
(2026-10-26), and considers it open source for anyone.

Schema notes (see `docs/dictionary.md` upstream): same records as ReadLex, plus `lemma`, `mergers`
(`trap-bath`, `cot-caught`, `lot-palm`) and `supplement`. Variant accents carry a `Var` suffix
(`RRPVar`, `GenAmVar`); ReadLex's old `TrapBath` label is now `RRPVar` + the `trap-bath` merger.
Bound forms (`semi-`, `-ness`) moved to a separate `readlex-affixes.json`, not vendored.
