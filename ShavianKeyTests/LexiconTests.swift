//
//  LexiconTests.swift
//  ShavianKeyTests
//
//  Runs against the real compiled KeyBoard/Resources/*.bin (rebuild with SCRIPTS/build_lexicon.py).
//

import Foundation
import Testing

enum Fixtures {
    static let resources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("KeyBoard/Resources")

    static let lexicon = try! Lexicon(contentsOf: resources.appendingPathComponent("lexicon.bin"))
    static let transliterator = try! Transliterator(contentsOf: resources.appendingPathComponent("translit.bin"))
    static let ngrams = try! NGramModel(contentsOf: resources.appendingPathComponent("ngram.bin"))
    static let reverse = try! Transliterator(contentsOf: resources.appendingPathComponent("reverse.bin"))
    static let homophones = HomophoneTable(table: try! Transliterator(contentsOf: resources.appendingPathComponent("homophones.bin")))
}

@Suite struct LexiconTests {
    let lexicon = Fixtures.lexicon

    @Test func rejectsGarbage() {
        #expect(throws: Lexicon.LoadError.self) { try Lexicon(data: Data("nope".utf8)) }
    }

    @Test func commonWordsAndAbbreviations() {
        for word in ["𐑞", "𐑝", "𐑯", "𐑑", "𐑣𐑧𐑤𐑴", "𐑢𐑻𐑤𐑛", "𐑮𐑰𐑛", "𐑮𐑧𐑛"] {
            #expect(lexicon.contains(word), "\(word)")
        }
        #expect(lexicon.score(of: "𐑞")! > lexicon.score(of: "𐑣𐑧𐑤𐑴")!)
        #expect(!lexicon.contains("𐑣𐑧𐑤𐑴𐑴𐑴"))
        #expect(!lexicon.contains(""))
    }

    @Test func dotsAreCategories() {
        #expect(lexicon.contains("·𐑤𐑳𐑯𐑛𐑩𐑯"))
        #expect(!lexicon.contains("𐑤𐑳𐑯𐑛𐑩𐑯"))        // London needs its naming dot
        #expect(lexicon.contains("⸰𐑚𐑚𐑒"))
        #expect(lexicon.contains("⸰\u{2060}𐑚𐑚𐑒"))     // ReadLex's word joiner is ignored
        #expect(!lexicon.contains("𐑚𐑚𐑒"))
        #expect(Set(lexicon.words(withStem: "𐑚𐑭𐑔").map(\.word)) == ["𐑚𐑭𐑔", "·𐑚𐑭𐑔"])
    }

    @Test func completionsAreSortedAndPrefixed() {
        let results = lexicon.completions(of: "𐑣𐑧", limit: 5)
        #expect(results.count == 5)
        #expect(results.allSatisfy { ShavianText.split($0.word).stem.hasPrefix("𐑣𐑧") })
        #expect(results.map(\.score) == results.map(\.score).sorted(by: >))
    }

    @Test func dotLimitsCompletionsToItsCategory() {
        let proper = lexicon.completions(of: "·𐑤𐑳", limit: 5)
        #expect(!proper.isEmpty)
        #expect(proper.allSatisfy { $0.word.hasPrefix("·") })
        #expect(lexicon.completions(of: "𐑤𐑳𐑯𐑛", limit: 10).contains { $0.word == "·𐑤𐑳𐑯𐑛𐑩𐑯" })
    }

    @Test func fuzzyFindsOneEditAway() {
        let costs = lexicon.makeCosts { _, _ in EditCosts.fullEdit }
        let matches = lexicon.fuzzyMatches(of: "𐑣𐑧𐑤𐑵", costs: costs, maxCost: EditCosts.fullEdit)  // hellu
        #expect(matches.contains { $0.suggestion.word == "𐑣𐑧𐑤𐑴" && $0.cost == EditCosts.fullEdit })
        // transposition counts as one edit
        let swapped = lexicon.fuzzyMatches(of: "𐑣𐑤𐑧𐑴", costs: costs, maxCost: EditCosts.fullEdit)
        #expect(swapped.contains { $0.suggestion.word == "𐑣𐑧𐑤𐑴" })
    }

    @Test func distanceMatchesTrieWalk() {
        let costs = lexicon.makeCosts { _, _ in EditCosts.fullEdit }
        let e = lexicon.encode
        #expect(costs.distance(e("𐑣𐑧𐑤𐑴"), e("𐑣𐑧𐑤𐑴")) == 0)
        #expect(costs.distance(e("𐑣𐑧𐑤𐑵"), e("𐑣𐑧𐑤𐑴")) == 4)
        #expect(costs.distance(e("𐑣𐑤𐑧𐑴"), e("𐑣𐑧𐑤𐑴")) == 4)
        #expect(costs.distance(e("𐑣𐑧𐑤"), e("𐑣𐑧𐑤𐑴")) == 4)
    }

    @Test func dialectReordersVariants() {
        let gb = lexicon, us = lexicon.with(dialect: .american)
        #expect(gb.score(of: "𐑭𐑓𐑑𐑼")! > gb.score(of: "𐑨𐑓𐑑𐑼")!)    // after
        #expect(us.score(of: "𐑨𐑓𐑑𐑼")! > us.score(of: "𐑭𐑓𐑑𐑼")!)
        #expect(us.score(of: "𐑢𐑳𐑟")! > us.score(of: "𐑢𐑪𐑟")!)      // was
        #expect(gb.score(of: "𐑞")! == us.score(of: "𐑞")!)          // most words don't change
        #expect(us.score(of: "𐑕𐑒𐑧𐑡𐑵𐑤")! > us.score(of: "𐑖𐑧𐑡𐑵𐑤")!)  // schedule
        #expect(gb.score(of: "𐑖𐑧𐑡𐑵𐑤")! > gb.score(of: "𐑕𐑒𐑧𐑡𐑵𐑤")!)
    }

    @Test func noisyFrequenciesAreTamed() {
        // proper nouns and initialisms don't borrow enwiki's lowercase counts any more
        #expect(lexicon.score(of: "⸰𐑢𐑣𐑹")! < lexicon.score(of: "𐑣𐑵")! - 50)   // WHO vs who
        #expect(lexicon.score(of: "·𐑛𐑩")! < lexicon.score(of: "·𐑤𐑳𐑯𐑛𐑩𐑯")!)    // de vs London
        // wiki markup (&amp;) doesn't make "amp" a top word
        #expect(lexicon.score(of: "𐑨𐑥𐑐")! < 130)
    }

    @Test func shawSpellWords() {
        // words only shaw-spell has are in, below everyday words
        #expect(lexicon.contains("𐑛𐑦𐑕𐑒𐑪𐑜𐑮𐑩𐑓𐑦"))  // discography
        #expect(lexicon.score(of: "𐑛𐑦𐑕𐑒𐑪𐑜𐑮𐑩𐑓𐑦")! < lexicon.score(of: "𐑛𐑦𐑕𐑒𐑳𐑝𐑼")!)
        // names it tags as plain words get the naming dot
        #expect(lexicon.contains("·𐑜𐑮𐑧𐑾𐑥") && !lexicon.contains("𐑜𐑮𐑧𐑾𐑥"))  // Graham
        // and its per-word counts aren't used: no 15M-per-billion name "You"
        #expect((lexicon.score(of: "·𐑿") ?? 0) < 50)
    }
}

@Suite struct TransliteratorTests {
    let t = Fixtures.transliterator

    @Test func lookups() {
        #expect(t.options(for: "the") == ["𐑞"])
        #expect(t.options(for: "Hello").first == "𐑣𐑧𐑤𐑴")
        #expect(Set(t.options(for: "read")).isSuperset(of: ["𐑮𐑰𐑛", "𐑮𐑧𐑛"]))
        #expect(t.options(for: "london").contains("·𐑤𐑳𐑯𐑛𐑩𐑯"))
        #expect(t.options(for: "zzzzqx").isEmpty)
        #expect(t.options(for: "").isEmpty)
    }

    @Test func dialectOrder() {
        #expect(t.options(for: "after").first == "𐑭𐑓𐑑𐑼")
        #expect(t.with(dialect: .american).options(for: "after").first == "𐑨𐑓𐑑𐑼")
        #expect(Set(t.with(dialect: .american).options(for: "after")) == Set(t.options(for: "after")))
        #expect(t.with(dialect: .american).options(for: "the") == ["𐑞"])
    }
}

@Suite struct TransliterationTests {
    let plain = Transliteration(bundled: Fixtures.transliterator, user: UserDictionary())

    @Test func caseChoosesTheReading() {
        // mid-sentence capital: the town; lowercase: the tub; sentence start: most common
        #expect(plain.options(for: "Bath", sentenceStart: false).first == "·𐑚𐑭𐑔")
        #expect(plain.options(for: "bath", sentenceStart: false).first == "𐑚𐑭𐑔")
        #expect(plain.options(for: "Bath", sentenceStart: true).first == "𐑚𐑭𐑔")
        #expect(plain.options(for: "WHO", sentenceStart: true).first == "⸰𐑢𐑣𐑹")
        #expect(plain.options(for: "who", sentenceStart: false).first == "𐑣𐑵")
    }

    @Test func possessivesAndHyphens() {
        #expect(plain.options(for: "John's", sentenceStart: false).first == "·𐑡𐑪𐑯𐑟")
        #expect(Transliteration.possessive(after: "𐑒𐑨𐑑") == "𐑕")
        #expect(Transliteration.possessive(after: "𐑣𐑹𐑕") == "𐑩𐑟")
        #expect(plain.options(for: "well-known", sentenceStart: false).first?.contains("-") == true)
    }

    @Test func taughtSpellingsComeFirst() {
        var d = UserDictionary()
        d.teach("Koteczek", as: "·𐑒𐑴𐑑𐑧𐑗𐑧𐑒")
        d.teach("hello", as: "𐑣𐑩𐑤𐑴")
        let t = Transliteration(bundled: Fixtures.transliterator, user: d)
        #expect(t.options(for: "koteczek", sentenceStart: false) == ["·𐑒𐑴𐑑𐑧𐑗𐑧𐑒"])
        #expect(t.options(for: "hello", sentenceStart: false).prefix(2) == ["𐑣𐑩𐑤𐑴", "𐑣𐑧𐑤𐑴"])
        #expect(d.added["𐑣𐑩𐑤𐑴"] != nil)  // taught spellings are words too

        d.remove("𐑣𐑩𐑤𐑴")
        d.remove("𐑣𐑧𐑤𐑴")  // deleted words aren't offered
        let after = Transliteration(bundled: Fixtures.transliterator, user: d)
        #expect(!after.options(for: "hello", sentenceStart: false).contains("𐑣𐑩𐑤𐑴"))
        #expect(!after.options(for: "hello", sentenceStart: false).contains("𐑣𐑧𐑤𐑴"))
        #expect(d.transliterations["hello"] == nil)
    }
}

@Suite struct UserDictionaryTests {
    @Test func addRemoveRoundTrip() throws {
        var d = UserDictionary()
        d.add("·𐑒𐑴𐑑𐑧𐑗𐑧𐑒")
        d.remove("𐑣𐑧𐑤𐑴")
        let decoded = try JSONDecoder().decode(UserDictionary.self, from: JSONEncoder().encode(d))
        #expect(decoded == d)

        let v = Vocabulary(lexicon: Fixtures.lexicon, user: d)
        #expect(v.contains("·𐑒𐑴𐑑𐑧𐑗𐑧𐑒"))
        #expect(!v.contains("𐑣𐑧𐑤𐑴"))
        #expect(v.completions(of: "·𐑒𐑴𐑑", limit: 3).contains { $0.word == "·𐑒𐑴𐑑𐑧𐑗𐑧𐑒" })
        #expect(!v.completions(of: "𐑣𐑧𐑤", limit: 20).contains { $0.word == "𐑣𐑧𐑤𐑴" })

        d.add("𐑣𐑧𐑤𐑴")  // re-adding a deleted word brings it back
        #expect(Vocabulary(lexicon: Fixtures.lexicon, user: d).contains("𐑣𐑧𐑤𐑴"))
    }

    @Test func readsOlderFiles() throws {
        let old = #"{"version":1,"added":{"𐑕𐑑𐑳𐑓":10000},"removed":["𐑣𐑧𐑤𐑴"]}"#
        let d = try JSONDecoder().decode(UserDictionary.self, from: Data(old.utf8))
        #expect(d.added["𐑕𐑑𐑳𐑓"] == 10000)
        #expect(d.removed == ["𐑣𐑧𐑤𐑴"])
        #expect(d.transliterations.isEmpty)
    }

    @MainActor @Test func storeFallsBackToNextLocation() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let unwritable = URL(fileURLWithPath: "/dev/null/nope/userdict.json")
        let writable = dir.appendingPathComponent("userdict.json")

        let store = UserDictionaryStore(locations: [unwritable, writable])
        store.update { $0.add("𐑕𐑑𐑳𐑓") }
        #expect(UserDictionaryStore(locations: [unwritable, writable]).dictionary.added["𐑕𐑑𐑳𐑓"] != nil)
    }
}

@Suite struct ProoferTests {
    let proofer = Proofer(vocabulary: Vocabulary(lexicon: Fixtures.lexicon, user: UserDictionary()))

    @Test func validWordGetsCompletionsNoAutocorrect() {
        let r = proofer.proof("𐑣𐑧𐑤𐑴")
        #expect(r.wordExists)
        #expect(r.autocorrect == nil)
        #expect(r.slots[2] == .init(text: "𐑣𐑧𐑤𐑴", label: "«𐑣𐑧𐑤𐑴»"))
    }

    @Test func missedDoubleTapGetsAutocorrected() {
        // 𐑑𐑩𐑛𐑱 (today) typed as 𐑑𐑩𐑑𐑱: 𐑑/𐑛 share a key
        let r = proofer.proof("𐑑𐑩𐑑𐑱")
        #expect(!r.wordExists)
        #expect(r.autocorrect == "𐑑𐑩𐑛𐑱")
        #expect(r.slots[0].text == "𐑑𐑩𐑛𐑱")
    }

    @Test func forgottenNamingDot() {
        #expect(proofer.proof("𐑤𐑳𐑯𐑛𐑩𐑯").autocorrect == "·𐑤𐑳𐑯𐑛𐑩𐑯")
    }

    @Test func soundAlikeVowels() {
        #expect(proofer.proof("𐑕𐑩𐑥").autocorrect == "𐑕𐑳𐑥")      // some
        #expect(proofer.proof("𐑢𐑪𐑑𐑼").autocorrect == "𐑢𐑷𐑑𐑼")   // water
    }

    @Test func neverAutocorrectsToAShorterWord() {
        #expect(proofer.proof("𐑞𐑩").autocorrect == nil)
        #expect(proofer.proof("𐑩𐑯𐑛").autocorrect != "𐑩𐑯")
    }

    @Test func nonShavianIsIgnored() {
        #expect(proofer.proof("hello") == .empty)
        #expect(proofer.proof("123") == .empty)
        #expect(proofer.proof("") == .empty)
    }

    @Test func singleLettersAreLeftAlone() {
        #expect(proofer.proof("𐑞").autocorrect == nil)
    }

    @Test func fastEnoughForEveryKeystroke() {
        let words = ["𐑣𐑧𐑤𐑵", "𐑦𐑯𐑓𐑼𐑥𐑱𐑖𐑩𐑯", "𐑦𐑯𐑓𐑹𐑥𐑱𐑖𐑯", "𐑒𐑪𐑥𐑐𐑿𐑑𐑼", "𐑢𐑳𐑯𐑛𐑼𐑓𐑩𐑤𐑦", "·𐑤𐑳𐑯𐑛𐑦𐑯"]
        let clock = ContinuousClock()
        for word in words {
            // best of 3: the other suites run in parallel and steal the cpu now and then
            let elapsed = (0..<3).map { _ in clock.measure { _ = proofer.proof(word) } }.min()!
            print("proof(\(word)) took \(elapsed)")
            // ~45 ms worst case alone in the simulator; it runs off the main thread, and the other
            // suites share the cpu, so the bound is loose
            #expect(elapsed < .milliseconds(100), "\(word) took \(elapsed)")
        }
    }
}
