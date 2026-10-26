//
//  Latinizer.swift
//  KeyBoard
//
//  Shavian -> Latin english for the keyboard's "·𐑖𐑷 → abc" mode and the app's converter:
//  the english spellings of a Shavian word (reverse.bin, the user's taught spellings), which
//  homophone fits after the previous word (homophones.bin), capitals, and a rough respelling by
//  sound for words with no english at all.
//

import Foundation

// homophones.bin plus the words context must never pick, read once
nonisolated final class HomophoneTable: Sendable {
    private let table: Transliterator
    let fixed: Set<String>

    init(table: Transliterator) {
        self.table = table
        fixed = Set(table.options(for: Self.fixedKey))
    }

    static func bundled(in bundle: Bundle = .main) -> HomophoneTable? {
        guard let url = bundle.url(forResource: "homophones", withExtension: "bin") else { return nil }
        return (try? Transliterator(contentsOf: url)).map(HomophoneTable.init)
    }

    static let fixedKey = "#fixed"
    static let sentenceStart = "<s>"

    // how often each reading followed `previous` in tatoeba
    func counts(after previous: String) -> [String: Int] {
        var counts: [String: Int] = [:]
        for item in table.options(for: previous) {
            guard let colon = item.lastIndex(of: ":"), let n = Int(item[item.index(after: colon)...]) else { continue }
            counts[String(item[..<colon])] = n
        }
        return counts
    }
}

nonisolated struct Latinizer: Sendable {
    let reverse: Transliterator?
    let homophones: HomophoneTable?
    let user: UserDictionary

    // english for a Shavian word, best first for this spot, with capitals applied. `previous`: the
    // english word before it (nil at the start of a sentence). empty if nothing is known
    func options(for shavian: String, after previous: String?, sentenceStart: Bool) -> [String] {
        let word = ShavianText.normalize(shavian)
        var options = readings(of: word)
        if options.isEmpty {
            options = compound(word)
        }
        if user.transliterations.allSatisfy({ !$0.value.contains(word) }) {
            options = chosen(options, after: previous)
        }
        return options.map { Self.cased($0, like: word, sentenceStart: sentenceStart) }
    }

    // what space puts in: the best reading, or a guess from the sound
    func best(for shavian: String, after previous: String?, sentenceStart: Bool) -> String {
        options(for: shavian, after: previous, sentenceStart: sentenceStart).first
            ?? Self.cased(Self.respell(shavian), like: shavian, sentenceStart: sentenceStart)
    }

    // taught spellings first, then the bundled ones
    private func readings(of word: String) -> [String] {
        let taught = user.transliterations.filter { $0.value.contains(word) }.map(\.key).sorted()
        var seen = Set<String>()
        return (taught + (reverse?.options(for: word) ?? [])).filter { seen.insert($0).inserted }
    }

    // words the table doesn't have but whose parts it does: ·𐑡𐑪𐑯𐑟 (John's), 𐑢𐑧𐑤-𐑯𐑴𐑯
    private func compound(_ word: String) -> [String] {
        if word.hasPrefix(ShavianText.namingDot) {
            for suffix in ["𐑩𐑟", "𐑟", "𐑕"] where word.hasSuffix(suffix) {
                let stem = String(word.dropLast(suffix.count))
                if let name = readings(of: stem).first, Transliteration.possessive(after: stem) == suffix {
                    return [name + "'s"]
                }
            }
        }
        let parts = word.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard parts.count > 1, parts.allSatisfy({ !$0.isEmpty }) else { return [] }
        return [parts.map { readings(of: $0).first ?? Self.respell($0) }.joined(separator: "-")]
    }

    // a homophone that clearly fits better after `previous` goes first ("over there", "their car").
    // spellings of one word (colour/color) and same-part-of-speech readings never move
    private func chosen(_ options: [String], after previous: String?) -> [String] {
        guard options.count > 1, let homophones, let usual = options.first else { return options }
        let counts = homophones.counts(after: previous?.lowercased() ?? HomophoneTable.sentenceStart)
        let usualCount = counts[usual.lowercased()] ?? 0
        let better = options.dropFirst()
            .filter { !homophones.fixed.contains($0.lowercased()) }
            .max { (counts[$0.lowercased()] ?? 0) < (counts[$1.lowercased()] ?? 0) }
        guard let better, let n = counts[better.lowercased()], n >= 2, n > usualCount else { return options }
        return [better] + options.filter { $0 != better }
    }

    // ⸰ -> ALL CAPS, · or a sentence start -> Capitalised. "i" is always a capital
    static func cased(_ english: String, like shavian: String, sentenceStart: Bool) -> String {
        if shavian.hasPrefix(ShavianText.initialismDot) {
            return english.uppercased()
        }
        if shavian.hasPrefix(ShavianText.namingDot) || sentenceStart || english == "i" || english.hasPrefix("i'") {
            return english.prefix(1).uppercased() + english.dropFirst()
        }
        return english
    }

    // MARK: - Respelling by sound

    // one plain english spelling per letter; readable, not exact: ·𐑒𐑴𐑑𐑧𐑗𐑧𐑒 -> kotechek
    static let sounds: [Unicode.Scalar: String] = {
        let pairs: [(String, String)] = [
            ("𐑐", "p"), ("𐑚", "b"), ("𐑑", "t"), ("𐑛", "d"), ("𐑒", "k"), ("𐑜", "g"), ("𐑓", "f"), ("𐑝", "v"),
            ("𐑔", "th"), ("𐑞", "th"), ("𐑕", "s"), ("𐑟", "z"), ("𐑖", "sh"), ("𐑠", "zh"), ("𐑗", "ch"), ("𐑡", "j"),
            ("𐑘", "y"), ("𐑢", "w"), ("𐑙", "ng"), ("𐑣", "h"), ("𐑤", "l"), ("𐑮", "r"), ("𐑥", "m"), ("𐑯", "n"),
            ("𐑦", "i"), ("𐑰", "ee"), ("𐑧", "e"), ("𐑱", "ay"), ("𐑨", "a"), ("𐑲", "ai"), ("𐑩", "a"), ("𐑴", "o"),
            ("𐑪", "o"), ("𐑵", "oo"), ("𐑳", "u"), ("𐑶", "oy"), ("𐑫", "oo"), ("𐑬", "ow"), ("𐑭", "ah"), ("𐑷", "aw"),
            ("𐑸", "ar"), ("𐑹", "or"), ("𐑺", "air"), ("𐑻", "er"), ("𐑼", "er"), ("𐑽", "eer"), ("𐑾", "ia"), ("𐑿", "yoo"),
        ]
        return Dictionary(uniqueKeysWithValues: pairs.map { ($0.0.unicodeScalars.first!, $0.1) })
    }()

    static func respell(_ shavian: String) -> String {
        ShavianText.split(shavian).stem.unicodeScalars.map { sounds[$0] ?? String($0) }.joined()
    }
}
