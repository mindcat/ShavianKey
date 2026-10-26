//
//  PredictionTests.swift
//  ShavianKeyTests
//
//  Next-word prediction (ngram.bin + learning) and how context changes the bar.
//

import Foundation
import Testing

@Suite struct NGramTests {
    let ngrams = Fixtures.ngrams

    @Test func rejectsGarbage() {
        #expect(throws: NGramModel.LoadError.self) { try NGramModel(data: Data("nope".utf8)) }
    }

    @Test func followsContext() {
        #expect(ngrams.successors(after: ["𐑲", "𐑢𐑪𐑯𐑑"]).first?.word == "𐑑")   // I want -> to
        #expect(ngrams.successors(after: ["𐑔𐑨𐑙𐑒"]).first?.word == "𐑿")       // thank -> you
        let start = ngrams.successors(after: ["<s>"]).prefix(3).map(\.word)
        #expect(start.contains("𐑲"))
        #expect(!start.contains { $0.hasPrefix("·") })  // tatoeba's Tom doesn't start every sentence
    }

    @Test func backsOff() {
        // an unknown first word falls back to the last word alone, an unknown name to "a name"
        #expect(ngrams.successors(after: ["𐑟𐑟𐑟", "𐑔𐑨𐑙𐑒"]).first?.word == "𐑿")
        #expect(ngrams.successors(after: ["·𐑒𐑴𐑑𐑧𐑗𐑧𐑒"]).prefix(4).contains { $0.word == "𐑦𐑟" })
        #expect(!ngrams.successors(after: []).isEmpty)
    }

    @Test func dialect() {
        // after "the", british and american spell "after" their own way, when it shows up at all
        let gb = Set(ngrams.successors(after: ["<s>"]).map(\.word))
        let us = Set(ngrams.with(dialect: .american).successors(after: ["<s>"]).map(\.word))
        #expect(!(gb.contains("𐑨𐑓𐑑𐑼") && !us.contains("𐑨𐑓𐑑𐑼") && us.contains("𐑭𐑓𐑑𐑼")))
        #expect(gb.contains("𐑭𐑓𐑑𐑼") == us.contains("𐑨𐑓𐑑𐑼"))
    }

    @Test func contextFromText() {
        #expect(NGramModel.context(before: "") == ["<s>"])
        #expect(NGramModel.context(before: "𐑲 𐑢𐑪𐑯𐑑 𐑑 ") == ["𐑢𐑪𐑯𐑑", "𐑑"])
        #expect(NGramModel.context(before: "𐑲 ") == ["<s>", "𐑲"])
        #expect(NGramModel.context(before: "𐑣𐑧𐑤𐑴. ") == ["<s>"])
        #expect(NGramModel.context(before: "𐑞𐑧𐑯 𐑘𐑧𐑕, ") == ["𐑘𐑧𐑕", ","])
        #expect(NGramModel.context(before: "«𐑣𐑦 𐑕𐑧𐑛 ") == ["𐑣𐑦", "𐑕𐑧𐑛"])
        #expect(NGramModel.context(before: "𐑦𐑑𐑕 ·𐑑𐑪𐑥 ") == ["𐑦𐑑𐑕", "·𐑑𐑪𐑥"])
        #expect(NGramModel.context(before: "𐑞 𐑞 𐑞\n") == ["<s>"])
        #expect(NGramModel.context(before: "𐑞 𐑞 hello ") == [])  // english breaks the context
    }

    @Test func fastEnoughForEveryKeystroke() {
        let start = Date()
        for _ in 0..<1000 {
            _ = ngrams.successors(after: ["𐑲", "𐑢𐑪𐑯𐑑"])
        }
        #expect(Date().timeIntervalSince(start) < 1)  // < 1 ms each
    }
}

@Suite struct LearningTests {
    @Test func familiarWordsAndPairs() {
        var m = LearnedModel()
        m.learn("𐑒𐑴𐑑𐑧𐑗𐑧𐑒", after: ["<s>"])
        m.learn("𐑒𐑴𐑑𐑧𐑗𐑧𐑒", after: ["<s>"])
        #expect(!m.isFamiliar("𐑒𐑴𐑑𐑧𐑗𐑧𐑒"))
        m.learn("𐑒𐑴𐑑𐑧𐑗𐑧𐑒", after: ["<s>"])
        #expect(m.isFamiliar("𐑒𐑴𐑑𐑧𐑗𐑧𐑒"))
        #expect(m.successors(after: ["<s>"]).first?.word == "𐑒𐑴𐑑𐑧𐑗𐑧𐑒")
        m.unlearn("𐑒𐑴𐑑𐑧𐑗𐑧𐑒", after: ["<s>"])
        #expect(!m.isFamiliar("𐑒𐑴𐑑𐑧𐑗𐑧𐑒"))
        m.learn("hello", after: [])  // not Shavian
        #expect(m.words["hello"] == nil)
    }

    @Test func fadesWhenFull() {
        var m = LearnedModel()
        for _ in 0..<4 { m.learn("𐑞", after: ["<s>"]) }
        for i in 0..<LearnedModel.wordLimit {
            m.learn("𐑒" + String(repeating: "𐑩", count: i % 50 + 1) + String(repeating: "𐑑", count: i / 50 + 1), after: [])
        }
        #expect(m.words.count <= LearnedModel.wordLimit)
        #expect(m.uses(of: "𐑞") == 2)  // halved, not forgotten
    }

    @Test func rejectedAutocorrections() {
        var m = LearnedModel()
        m.reject("𐑞𐑩𐑤", correctedTo: "𐑞𐑱𐑤")
        #expect(!m.rejects("𐑞𐑩𐑤", correctedTo: "𐑞𐑱𐑤"))
        m.reject("𐑞𐑩𐑤", correctedTo: "𐑞𐑱𐑤")
        #expect(m.rejects("𐑞𐑩𐑤", correctedTo: "𐑞𐑱𐑤"))
    }

    @Test func picksPromoteTransliterations() {
        var m = LearnedModel()
        let first = Transliteration(bundled: Fixtures.transliterator, user: UserDictionary()).options(for: "read", sentenceStart: false)
        let other = first[1]
        m.pick(other, for: "read")
        #expect(Transliteration(bundled: Fixtures.transliterator, user: UserDictionary(), learned: m)
            .options(for: "read", sentenceStart: false).first == first[0])
        m.pick(other, for: "Read")
        #expect(Transliteration(bundled: Fixtures.transliterator, user: UserDictionary(), learned: m)
            .options(for: "read", sentenceStart: false).first == other)
        // a taught spelling still wins
        var d = UserDictionary()
        d.teach("read", as: first[0])
        #expect(Transliteration(bundled: Fixtures.transliterator, user: d, learned: m)
            .options(for: "read", sentenceStart: false).first == first[0])
    }

    @Test func readsOlderFiles() throws {
        let m = try JSONDecoder().decode(LearnedModel.self, from: Data(#"{"version":1,"words":{"𐑞":3}}"#.utf8))
        #expect(m.uses(of: "𐑞") == 3 && m.pairs.isEmpty)
        let round = try JSONDecoder().decode(LearnedModel.self, from: JSONEncoder().encode(m))
        #expect(round == m)
    }
}

@Suite struct PredictorTests {
    let vocabulary = Vocabulary(lexicon: Fixtures.lexicon, user: UserDictionary())

    @Test func predictsKnownWordsOnly() {
        var d = UserDictionary()
        d.remove("𐑑")
        let p = Predictor(ngrams: Fixtures.ngrams, vocabulary: Vocabulary(lexicon: Fixtures.lexicon, user: d), learned: LearnedModel())
        #expect(!p.predictions(after: ["𐑲", "𐑢𐑪𐑯𐑑"]).contains("𐑑"))  // deleted
        #expect(p.predictions(after: ["𐑲", "𐑢𐑪𐑯𐑑"]).count == 3)
    }

    @Test func habitsWin() {
        var m = LearnedModel()
        for _ in 0..<3 { m.learn("𐑒𐑴𐑑𐑧𐑗𐑧𐑒", after: ["𐑔𐑨𐑙𐑒𐑕"]) }
        let p = Predictor(ngrams: Fixtures.ngrams, vocabulary: vocabulary, learned: m)
        #expect(p.predictions(after: ["𐑔𐑨𐑙𐑒𐑕"]).first == "𐑒𐑴𐑑𐑧𐑗𐑧𐑒")  // familiar, though not a word
    }

    @Test func contextReordersCompletions() {
        let proofer = Proofer(vocabulary: vocabulary)
        let p = Predictor(ngrams: Fixtures.ngrams, vocabulary: vocabulary, learned: LearnedModel())
        let plain = proofer.proof("𐑜")
        let inContext = proofer.proof("𐑜", context: p.successors(after: ["𐑢𐑪𐑯𐑑", "𐑑"]))
        #expect(inContext.slots[0].text == "𐑜𐑴")  // want to -> go
        #expect(plain.autocorrect == inContext.autocorrect)
    }

    @Test func familiarWordsAreCompletedAndKept() {
        var m = LearnedModel()
        for _ in 0..<3 { m.learn("𐑒𐑴𐑑𐑧𐑗𐑧𐑒", after: []) }
        let proofer = Proofer(vocabulary: vocabulary, learned: m)
        #expect(proofer.proof("𐑒𐑴𐑑𐑧").slots[0...1].contains { $0.text == "𐑒𐑴𐑑𐑧𐑗𐑧𐑒" })
        let typed = proofer.proof("𐑒𐑴𐑑𐑧𐑗𐑧𐑒")
        #expect(!typed.wordExists && typed.autocorrect == nil)
    }

    @Test func undoneAutocorrectionsStop() {
        let before = Proofer(vocabulary: vocabulary).proof("𐑞𐑺𐑓𐑹𐑹")
        guard let correction = before.autocorrect else { return }
        var m = LearnedModel()
        m.reject("𐑞𐑺𐑓𐑹𐑹", correctedTo: correction)
        m.reject("𐑞𐑺𐑓𐑹𐑹", correctedTo: correction)
        #expect(Proofer(vocabulary: vocabulary, learned: m).proof("𐑞𐑺𐑓𐑹𐑹").autocorrect == nil)
    }
}
