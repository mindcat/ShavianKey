//
//  AppDictionary.swift
//  ShavianKey
//
//  The app's view of the same dictionary the keyboard uses. The .bin files ship inside the
//  keyboard extension (KeyBoard.appex), so the app reads them from there instead of bundling a
//  second copy; reverse.bin (Shavian -> English) is the app's own.
//

import Foundation
import Observation

@MainActor
@Observable
final class AppDictionary {
    private(set) var lexicon: Lexicon?
    private(set) var transliterator: Transliterator?
    private(set) var reverse: Transliterator?  // same record format, keyed by Shavian
    private(set) var user: UserDictionary
    @ObservationIgnored private let store = UserDictionaryStore()

    init(dialect: Dialect = SharedSettings.dialect) {
        lexicon = Self.url("lexicon").flatMap { try? Lexicon(contentsOf: $0, dialect: dialect) }
        transliterator = Self.url("translit").flatMap { try? Transliterator(contentsOf: $0, dialect: dialect) }
        reverse = Bundle.main.url(forResource: "reverse", withExtension: "bin").flatMap { try? Transliterator(contentsOf: $0) }
        user = store.dictionary
    }

    private static func url(_ name: String) -> URL? {
        if let own = Bundle.main.url(forResource: name, withExtension: "bin") {
            return own
        }
        let inKeyboard = Bundle.main.builtInPlugInsURL?.appendingPathComponent("KeyBoard.appex/\(name).bin")
        return inKeyboard.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    }

    func setDialect(_ dialect: Dialect) {
        lexicon = lexicon?.with(dialect: dialect)
        transliterator = transliterator?.with(dialect: dialect)
    }

    // MARK: - Words

    var vocabulary: Vocabulary { Vocabulary(lexicon: lexicon, user: user) }
    var transliteration: Transliteration { Transliteration(bundled: transliterator, user: user) }

    func edit(_ change: (inout UserDictionary) -> Void) {
        store.update(change)
        user = store.dictionary
    }

    // the keyboard may have saved words while the app was in the background
    func reload() {
        if store.reload() {
            user = store.dictionary
        }
    }

    // english spellings of a Shavian word, most common first (taught ones before bundled)
    func english(for shavian: String) -> [String] {
        let word = ShavianText.normalize(shavian)
        let taught = user.transliterations.filter { $0.value.contains(word) }.map(\.key).sorted()
        var seen = Set<String>()
        return (taught + (reverse?.options(for: word) ?? [])).filter { seen.insert($0).inserted }
    }

    // MARK: - Converting running text

    struct Token: Identifiable {
        let id: Int
        let text: String      // original
        let options: [String] // conversions, best first; empty for spaces/punctuation/unknown words
        let isWord: Bool
    }

    // splits into words and everything between them, keeping every character
    static func tokenize(_ text: String) -> [(text: String, isWord: Bool)] {
        var out: [(String, Bool)] = []
        var current = ""
        var currentIsWord = false
        for c in text {
            let isWordChar = c.isLetter || c.isNumber || c == "'" || c == "’" || c == "-" || c == "·" || c == "⸰"
                || c.unicodeScalars.contains(where: ShavianText.isShavianLetter)
            if isWordChar != currentIsWord && !current.isEmpty {
                out.append((current, currentIsWord))
                current = ""
            }
            currentIsWord = isWordChar
            current.append(c)
        }
        if !current.isEmpty {
            out.append((current, currentIsWord))
        }
        return out
    }

    func toShavian(_ text: String) -> [Token] {
        var sentenceStart = true
        return Self.tokenize(text).enumerated().map { i, part in
            guard part.isWord else {
                if part.text.contains(where: { ".!?\n".contains($0) }) { sentenceStart = true }
                return Token(id: i, text: part.text, options: [], isWord: false)
            }
            let options = transliteration.options(for: part.text, sentenceStart: sentenceStart)
            sentenceStart = false
            return Token(id: i, text: part.text, options: options, isWord: true)
        }
    }

    func toEnglish(_ text: String) -> [Token] {
        var sentenceStart = true
        return Self.tokenize(text).enumerated().map { i, part in
            guard part.isWord else {
                if part.text.contains(where: { ".!?\n".contains($0) }) { sentenceStart = true }
                return Token(id: i, text: part.text, options: [], isWord: false)
            }
            let options = english(for: part.text).map { Self.cased($0, like: part.text, sentenceStart: sentenceStart) }
            sentenceStart = false
            return Token(id: i, text: part.text, options: options, isWord: true)
        }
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
}
