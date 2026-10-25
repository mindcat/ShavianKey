# reasoning
now that I need to make some actual engineering decisions while building
the data structures and algorithms for encoding both possible shavian words
and (separately?) their transliteration. I have some experience building
a sharded database in Rust (like redis), but I think I can be a little more
memory efficient and speedy with a well constructed node Trie as opposed to
a hashmap for the entire vocabulary.

importantly, i want to support ADDING and DELETING entries from the database.
I do not want to be building the trie map from the dictionaries every time the
keyboard is opened- so I need to SERIALIZE the prediction Trie and the transliteration
trie whenever entries are altered.
I need to support both the NAMING DOT and INITIALISM OPEN DOT for prediction and trans.
The trie MUST be inter-compatible with freq dictionaries for prediction and translit dict.
for trans. This means we can build from separate dictionaries for 95% of words, proper
nouns, and initialisms (DNA, SMBH, etc) AND the trie can be read back into those dicts,
preserving changes.
