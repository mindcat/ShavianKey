//
//  AppDictionary.swift
//  ShavianKey
//
//  The app's view of the same dictionary the keyboard uses. The .bin files ship inside the
//  keyboard extension (KeyBoard.appex), so the app reads them from there instead of bundling a
//  second copy.
//

import Foundation
import Observation

@MainActor
@Observable
final class AppDictionary {
    private(set) var lexicon: Lexicon?
    private(set) var transliterator: Transliterator?
    private(set) var reverse: Transliterator?  // same record format, keyed by Shavian
    @ObservationIgnored private let homophones: HomophoneTable?
    private(set) var user: UserDictionary
    @ObservationIgnored private let store = UserDictionaryStore()

    init(dialect: Dialect = SharedSettings.dialect) {
        lexicon = Self.url("lexicon").flatMap { try? Lexicon(contentsOf: $0, dialect: dialect) }
        transliterator = Self.url("translit").flatMap { try? Transliterator(contentsOf: $0, dialect: dialect) }
        reverse = Self.url("reverse").flatMap { try? Transliterator(contentsOf: $0, dialect: dialect) }
        homophones = Self.url("homophones").flatMap { try? Transliterator(contentsOf: $0) }.map(HomophoneTable.init)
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
        reverse = reverse?.with(dialect: dialect)
    }

    // MARK: - Words

    var vocabulary: Vocabulary { Vocabulary(lexicon: lexicon, user: user) }
    var transliteration: Transliteration { Transliteration(bundled: transliterator, user: user) }
    var latinizer: Latinizer { Latinizer(reverse: reverse, homophones: homophones, user: user) }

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
        latinizer.options(for: shavian, after: nil, sentenceStart: false)
    }

    // MARK: - Converting running text

    struct Token: Identifiable {
        let id: Int
        let text: String      // original
        let options: [String] // conversions, best first; empty for spaces/punctuation/unknown words
        let isWord: Bool
        var isGuess = false   // no english known: respelled by sound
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

    // same choices the keyboard's ·𐑖𐑷 → abc makes: homophones by the word before, capitals,
    // and a respelling by sound for words with no english
    func toEnglish(_ text: String) -> [Token] {
        let latinizer = self.latinizer
        var sentenceStart = true
        var previous: String? = nil
        return Self.tokenize(text).enumerated().map { i, part in
            guard part.isWord else {
                if part.text.contains(where: { ".!?\n".contains($0) }) { sentenceStart = true }
                return Token(id: i, text: part.text, options: [], isWord: false)
            }
            guard ShavianText.isProofable(part.text) else {
                sentenceStart = false
                previous = part.text
                return Token(id: i, text: part.text, options: [], isWord: true)
            }
            var options = latinizer.options(for: part.text, after: sentenceStart ? nil : previous, sentenceStart: sentenceStart)
            let guess = options.isEmpty
            if guess {
                options = [latinizer.best(for: part.text, after: nil, sentenceStart: sentenceStart)]
            }
            sentenceStart = false
            previous = options.first
            return Token(id: i, text: part.text, options: options, isWord: true, isGuess: guess)
        }
    }
}
