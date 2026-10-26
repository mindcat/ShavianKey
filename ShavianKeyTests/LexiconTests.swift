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
            let elapsed = clock.measure { _ = proofer.proof(word) }
            print("proof(\(word)) took \(elapsed)")
            #expect(elapsed < .milliseconds(50), "\(word) took \(elapsed)")
        }
    }
}
