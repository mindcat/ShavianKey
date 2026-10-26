//
//  ShavianText.swift
//  KeyBoard
//
//  Shared rules for what a Shavian "word" is. Must agree with SCRIPTS/build_lexicon.py.
//

import Foundation

nonisolated enum WordCategory: Int, CaseIterable, Sendable {
    case plain = 0
    case proper = 1      // ·naming dot
    case initialism = 2  // ⸰initialism dot

    var prefix: String {
        switch self {
        case .plain:      return ""
        case .proper:     return ShavianText.namingDot
        case .initialism: return ShavianText.initialismDot
        }
    }
}

nonisolated enum ShavianText {
    static let namingDot = "·"
    static let initialismDot = "⸰"
    static let wordJoiner: Character = "\u{2060}"
    static let variationSelector: Character = "\u{FE00}"

    // anything worth drawing in the Shavian font (letters or the two dots)
    static func containsShavian(_ text: String) -> Bool {
        text.unicodeScalars.contains { isShavianLetter($0) || $0 == "·" || $0 == "⸰" }
    }

    static func isShavianLetter(_ scalar: Unicode.Scalar) -> Bool {
        (0x10450...0x1047F).contains(scalar.value)
    }

    // word joiners / variation selectors are invisible and never part of the key
    static func normalize(_ word: String) -> String {
        word.filter { $0 != wordJoiner && $0 != variationSelector }
    }

    // "·𐑤𐑳𐑯𐑛𐑩𐑯" -> (.proper, "𐑤𐑳𐑯𐑛𐑩𐑯"); no dot -> (nil, word), meaning "category not chosen"
    static func split(_ word: String) -> (category: WordCategory?, stem: String) {
        let word = normalize(word)
        if word.hasPrefix(namingDot) { return (.proper, String(word.dropFirst())) }
        if word.hasPrefix(initialismDot) { return (.initialism, String(word.dropFirst())) }
        return (nil, word)
    }

    // only words made of Shavian letters (and inner hyphens) get proofed
    static func isProofable(_ word: String) -> Bool {
        let stem = split(word).stem
        guard let first = stem.unicodeScalars.first, isShavianLetter(first) else { return false }
        return stem.unicodeScalars.allSatisfy { isShavianLetter($0) || $0 == "-" }
    }
}
