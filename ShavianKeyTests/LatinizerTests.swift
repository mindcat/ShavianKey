//
//  LatinizerTests.swift
//  ShavianKeyTests
//
//  Shavian -> Latin english (·𐑖𐑷 → abc and the app's converter).
//

import Foundation
import Testing

@Suite struct LatinizerTests {
    let latin = Latinizer(reverse: Fixtures.reverse, homophones: Fixtures.homophones, user: UserDictionary())

    func best(_ shavian: String, after previous: String? = "the", start: Bool = false) -> String {
        latin.best(for: shavian, after: previous, sentenceStart: start)
    }

    @Test func homophonesFollowTheWordBefore() {
        #expect(best("𐑞𐑺", after: "over") == "there")
        #expect(best("𐑞𐑺", after: "in") == "their")
        #expect(best("𐑯𐑴", after: "i") == "know")
        #expect(best("𐑯𐑴", after: "have") == "no")
        #expect(best("𐑦𐑑𐑕", after: "think") == "it's")
        #expect(best("𐑮𐑲𐑑", after: "to") == "write")
        #expect(best("𐑮𐑲𐑑", after: "the") == "right")  // rite shares a part of speech with right: never picked
        // sentence start reads like a capital
        #expect(best("𐑞𐑺", after: nil, start: true).first == "T")
    }

    @Test func spellingsFollowTheDialect() {
        #expect(best("𐑒𐑳𐑤𐑼") == "colour")
        let american = Latinizer(reverse: Fixtures.reverse.with(dialect: .american), homophones: Fixtures.homophones, user: UserDictionary())
        #expect(american.best(for: "𐑒𐑳𐑤𐑼", after: "the", sentenceStart: false) == "color")
        #expect(american.best(for: "𐑕𐑧𐑯𐑑𐑼", after: "the", sentenceStart: false) == "center")
        // context never swaps one spelling for the other
        for previous in ["the", "of", "a", "in", "favourite", "favorite"] {
            #expect(best("𐑒𐑳𐑤𐑼", after: previous) == "colour")
        }
    }

    @Test func capitals() {
        #expect(best("·𐑤𐑳𐑯𐑛𐑩𐑯") == "London")
        #expect(best("⸰𐑚𐑚𐑒") == "BBC")
        #expect(best("𐑲", after: "and") == "I")
        #expect(best("𐑲", after: "the") == "eye")  // context, then the capital rule only for "i"
        #expect(best("𐑣𐑧𐑤𐑴", after: nil, start: true) == "Hello")
    }

    @Test func unknownWordsAreSpelledBySound() {
        #expect(best("·𐑒𐑴𐑑𐑧𐑗𐑧𐑒") == "Kotechek")
        #expect(best("𐑚𐑤𐑦𐑥𐑐") == "blimp" || latin.options(for: "𐑚𐑤𐑦𐑥𐑐", after: nil, sentenceStart: false).isEmpty == false)
        #expect(latin.options(for: "𐑟𐑟𐑟", after: nil, sentenceStart: false).isEmpty)
        #expect(best("𐑟𐑟𐑟") == "zzz")
    }

    @Test func compounds() {
        #expect(best("·𐑥𐑺𐑦𐑟") == "Mary's")
        #expect(best("·𐑡𐑪𐑯𐑟") == "Johns")  // a name of its own wins over the possessive
        #expect(best("𐑢𐑧𐑤-𐑯𐑴𐑯") == "well-known")
    }

    @Test func taughtSpellingsWin() {
        var d = UserDictionary()
        d.teach("Koteczek", as: "·𐑒𐑴𐑑𐑧𐑗𐑧𐑒")
        let l = Latinizer(reverse: Fixtures.reverse, homophones: Fixtures.homophones, user: d)
        #expect(l.best(for: "·𐑒𐑴𐑑𐑧𐑗𐑧𐑒", after: nil, sentenceStart: false) == "Koteczek")
        d.teach("there", as: "𐑞𐑺")
        let t = Latinizer(reverse: Fixtures.reverse, homophones: Fixtures.homophones, user: d)
        #expect(t.best(for: "𐑞𐑺", after: "in", sentenceStart: false) == "there")  // taught beats context
    }

    @Test func contextReadsEnglishBack() {
        let plain = Transliteration(bundled: Fixtures.transliterator, user: UserDictionary())
        let context = NGramModel.context(before: "I want ") { plain.options(for: $0, sentenceStart: false).first }
        #expect(context == ["𐑲", "𐑢𐑪𐑯𐑑"])
        #expect(Fixtures.ngrams.successors(after: context).first?.word == "𐑑")
    }
}
