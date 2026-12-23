# ShavianKey
## A native SwiftUI based Shavian (the phonemic English alphabet) keyboard.

## Usage

### KEYMAP
Tap SW (⇕) to switch between a and b submodes, or double tap it to switch between 1 and 2 modes (shavian/symbols). Press and hold to bring up all modes and submodes (this is the only way to reach SW3). [SW] should be the same size as the other keys, and is the SF symbol mount.

Any button in modes 1 or 2 can be double tapped for its other submode value (e.g. when in default 1a, double tapping will result in the 1b value in the same position: 𐑐 -> 𐑚 or 𐑨 -> 𐑧, same in 2a and 2b).

[SPC - DEL] ( ␠ - ␈ ) are two separate buttons, each 2x the size of a normal button. You can press and hold on SPC to move around the cursor like the native keyboard, and press and hold on DEL to select text (starting from where the cursor currently is). [SPC - DEL]  should be in the center of the horizontal stack. Swiping right quickly on [SPC - DEL] is ENTER, while swiping left is TAB. SPC is space, DEL is delete.left.

```
SW1a:
𐑐	𐑑	𐑒	𐑓	𐑔	𐑕	𐑖	𐑗	𐑘	𐑙
𐑤	𐑯	𐑦	𐑲	𐑨	𐑩	𐑳	𐑵	𐑬	𐑭
⇕	𐑸	𐑺     ␠       ␈     𐑼  𐑿   ·

SW1b:
𐑚	𐑛	𐑜	𐑝	𐑞	𐑟	𐑠	𐑡	𐑢	𐑣
𐑮	𐑥	𐑰	𐑱	𐑧	𐑪	𐑴	𐑫	𐑶	𐑷
⇕   𐑹  𐑻     ␠       ␈     𐑽	𐑾	⸰⁠⁠

SW2a:
0	1	2	3	4	5	6	7	8	9
~	=	/	-	:	{	[	(	<	«
⇕	.	,     ␠       ␈     !	?	‘

SW2b:
°	!	@	#	$	%	^	&	*	|
☭	+	\	_	;	}	]	)	>	»
⇕	.	,     ␠       ␈     !	?	`
```

<img width="563" height="1218" alt="‏لقطة شاشة ٢٠٢٥-١١-٠٤ في ٠٢ ١٢ ٣٧" src="https://github.com/user-attachments/assets/dbc03f01-db11-4a50-b20e-4e6f1d47e96a" />

## Development
- [x] MVP
  - [x] Double tap Shavian keys for their paired character (e.g. 𐑑 -> 𐑛)
  - [x] Swipe space to the right for enter & to the left for tab
  - [x] Drag on delete to slide cursor back and forth (mixed feelings about this UX)
  - [x] Key alignment math (bottom row)
    - [x] Usable, but 1x keys slightly small and unaligned
    - [x] Fix that
    - [x] Works on form factors that aren't my iPhone 12 mini
    - [x] Fixed that, now dealing with not enough vertical space?.. (fixed, needed to adjust padding post-refactor)
    - [x] I was so wrong and had to do a horrific amount of refactoring because just getting an accurate frame width at init is apparently too much
  - [x] Liquid Glass icon with icon composer
  - [x] REFACTOR from the keymaps being held in individual arrays for each submode to SINGLE dictionary that encodes the character pair relationships
    - e.g.  for QWERTY (a -> A), Shavian (𐑐 -> 𐑚), Nums (1 -> !). This will make altering the keymap infinitely easier
  - [x] Mode switcher
    - [x] Tapping switches to alternate keys (submode)
    - [x] Double tapping (<0.3s) switches between Shavian and Nums/Syms (and back to Shavian if in QWERTY)
    - [x] When held brings up small mode picker for Shavian/Numbers & Symbols/QWERTY boards
      - [x] Refactor switcher so it works as a drag gesture when held that autoselects 'button'
            where you 'un-tap' like how diacretics and punctuation works in the native ios KB
      - [x] SOMETIMES (always at start-up, not ideal) tapping and double tapping does not work UNTIL you use the mode picker
    - [x] The mode switcher placement needs to behave smartly across different displays (optimized for 12 mini)
  - [x] App UX UI
    - [x] settings toggles with state change for altering keyboard behavior?
       - [x] switch backspace and space
       - [x] translit toggle
       - [x] proofing toggle
    - [x] text playground
    - [x] shavian localization (press a button to flip between shavian and english settings page)
  - [x] QWERTY mode
    - [x] You can type in CAPS, and use backspace
    - [x] Add spacebar
    - [x] Make it so shift works (use pair dictionary, maybe?)
  - [x] '·' key, when held, should bring up some basic punctuation options (, . ! ? « »)?
- [x] Intelligence
  - [x] UI
    - [x] Design UI icons for displaying that the currently typed word is within the dictionary (dict.check), not in the dictionary (so, addable: dict.plus), or ready to be deleted (dict.x)
    - [x] Make row as close to native ios autocorrect as possible (3 part bar with small button on the right)
    - [x] Intelligently put corrections vs predictions in the 3 options, highlight either prediction or correction based if likelihood crosses a threshold WHILE the current word is NOT in the dictionary
  - [x] Autocorrect
    - [x] Native swift simple edit steps (deletion, transposition, replacement, insertion) based error checking
      - [x] READ [this great description of a spell checker](https://www.norvig.com/spell-correct.html) and [this implementation in swift](https://airspeedvelocity.net/2015/05/02/spelling/)
      - [x] now make it, native to swift. NEED RELIABLE DICT FIRST
    - [x] keyboard-aware typo costs (neighbouring keys, double-tap misses, vowel pairs that sound alike), one-edit autocorrect with a confidence margin, undo by backspace, repeated undos teach it to stop
  - [x] Predictive text
    - [x] Trie's for shavian words with frequency attached to any leaves [helpful blog post?](https://holyswift.app/trie-in-swift-autocorrect-data-structure-now-you-know-what-to-blame/)
      - [x] memory-mapped, no trie on the Swift heap (lexicon.bin)
    - [x] next-word prediction from 1-2 word context (ngram.bin), plus on-device learning from the user's own typing
  - [x] Dictionary (used by both predictions & autocorrect)
    - [x] Text corpus in Shavian for word frequency? (ReadLex + shaw-spell + enwiki, tatoeba n-grams; see SCRIPTS/data/SOURCES.md)
    - [x] Organized by relevance
      - [x] general dict
      - [x] proper nouns
        - [x] names
        - [ ] place names (proper nouns are one bucket, not split)
      - [x] initialisms
      - [x] user dict (for added words)
- [ ] Extras
  - [x] Use the top 'predictions' row in QWERTY for in-keyboard English -> Shavian transliteration
    - [x] built from the bundled ReadLex-derived table (translit.bin) with british/american ranking, not dechifro/ormin
    - [x] UI for this
      - [x] translate icon
      - [x] pretty and usable selection method
      - [x] auto transliterate button
  - [x] ·𐑖𐑷 → abc: write finished Shavian words out in english while typing (homophones picked from context, undo with backspace, teach english spellings for unknown words)
  - [x] Some settings options in main app window
    - [x] Figure out swift containers, figure out how setting file should be managed, figure out what settings are realistic to give user control over
    - [x] Let user choose whether to have SPC-DEL or DEL-SPC
    - [ ] Maybe let user turn off QWERTY mode? or switch it to colemak
