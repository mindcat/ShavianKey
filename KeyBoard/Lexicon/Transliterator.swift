//
//  Transliterator.swift
//  KeyBoard
//
//  English -> Shavian lookup over translit.bin (sorted records, binary searched in place), plus
//  the ordering rules the QWERTY bar uses on top of it.
//

import Foundation

nonisolated final class Transliterator: Sendable {

    enum LoadError: Error {
        case badHeader
        case truncated
    }

    static let version: UInt16 = 2
    private static let headerSize = 16
    private static let tab = UInt8(ascii: "\t")
    private static let newline = UInt8(ascii: "\n")  // british order \n american order

    private let data: Data
    let dialect: Dialect
    let count: Int
    private let blobBase: Int

    init(data: Data, dialect: Dialect = .british) throws {
        guard data.count >= Self.headerSize, data.prefix(4).elementsEqual("SHTR".utf8) else { throw LoadError.badHeader }
        let (version, count) = data.withUnsafeBytes { raw in
            (raw.loadUnaligned(fromByteOffset: 4, as: UInt16.self).littleEndian,
             Int(raw.loadUnaligned(fromByteOffset: 8, as: UInt32.self).littleEndian))
        }
        guard version == Self.version else { throw LoadError.badHeader }
        let blobBase = Self.headerSize + 4 * (count + 1)
        guard data.count >= blobBase else { throw LoadError.truncated }

        self.data = data
        self.dialect = dialect
        self.count = count
        self.blobBase = blobBase
    }

    convenience init(contentsOf url: URL, dialect: Dialect = .british) throws {
        try self.init(data: Data(contentsOf: url, options: .alwaysMapped), dialect: dialect)
    }

    static func bundled(dialect: Dialect = .british, in bundle: Bundle = .main) -> Transliterator? {
        guard let url = bundle.url(forResource: "translit", withExtension: "bin") else { return nil }
        return try? Transliterator(contentsOf: url, dialect: dialect)
    }

    func with(dialect: Dialect) -> Transliterator {
        dialect == self.dialect ? self : try! Transliterator(data: data, dialect: dialect)
    }

    // Shavian spellings for an english word, most common first (for this dialect). Case-insensitive.
    func options(for english: String) -> [String] {
        let key = Array(english.lowercased().utf8)
        guard !key.isEmpty else { return [] }

        return data.withUnsafeBytes { raw in
            func offset(_ i: Int) -> Int {
                Int(raw.loadUnaligned(fromByteOffset: Self.headerSize + 4 * i, as: UInt32.self).littleEndian)
            }
            func record(_ i: Int) -> UnsafeRawBufferPointer.SubSequence {
                raw[(blobBase + offset(i))..<(blobBase + offset(i + 1))]
            }

            var lo = 0, hi = count
            while lo < hi {
                let mid = (lo + hi) / 2
                let rec = record(mid)
                let word = rec.prefix { $0 != Self.tab }
                if word.lexicographicallyPrecedes(key) {
                    lo = mid + 1
                } else if key.lexicographicallyPrecedes(word) {
                    hi = mid
                } else {
                    let orders = rec.split(separator: Self.newline, omittingEmptySubsequences: false)
                    let options = dialect == .american && orders.count > 1
                        ? orders[1][...]
                        : orders[0].drop { $0 != Self.tab }.dropFirst()
                    return options.split(separator: Self.tab).map { String(decoding: $0, as: UTF8.self) }
                }
            }
            return []
        }
    }
}

// MARK: - What the QWERTY bar offers (bundled + the user's own spellings)

nonisolated struct Transliteration: Sendable {
    let bundled: Transliterator?
    let user: UserDictionary
    var learned = LearnedModel()

    // `sentenceStart`: the word follows nothing or . ! ?, so its capital letter says nothing
    func options(for typed: String, sentenceStart: Bool) -> [String] {
        var options = lookup(typed)
        if options.isEmpty {
            options = compound(typed)
        }
        options = Self.ordered(options, typed: typed, sentenceStart: sentenceStart)
        // the option the user keeps picking comes first, unless they taught one outright
        if user.transliterations[typed.lowercased()] == nil, let favourite = learned.favourite(for: typed),
           let i = options.firstIndex(of: favourite) {
            options.insert(options.remove(at: i), at: 0)
        }
        return options
    }

    private func lookup(_ english: String) -> [String] {
        let key = english.lowercased()
        var seen = Set<String>()
        let all = (user.transliterations[key] ?? []) + (bundled?.options(for: key) ?? [])
        return all.filter { !user.removed.contains($0) && seen.insert($0).inserted }
    }

    // words the table doesn't have but whose parts it does: john's, well-known
    private func compound(_ english: String) -> [String] {
        let lower = english.lowercased()
        for apostrophe in ["'s", "’s"] where lower.hasSuffix(apostrophe) {
            let stem = String(english.dropLast(2))
            return lookup(stem).map { $0 + Self.possessive(after: $0) }
        }
        let parts = english.split(separator: "-", omittingEmptySubsequences: false)
        if parts.count > 1 {
            let firsts = parts.map { lookup(String($0)).first }
            if firsts.allSatisfy({ $0 != nil }) {
                return [firsts.map { $0! }.joined(separator: "-")]
            }
        }
        return []
    }

    // the 's sound depends on the sound before it: 𐑒𐑨𐑑𐑕 𐑛𐑪𐑜𐑟 𐑣𐑹𐑕𐑩𐑟
    static func possessive(after shaw: String) -> String {
        guard let last = shaw.unicodeScalars.last else { return "𐑟" }
        if "𐑕𐑟𐑖𐑠𐑗𐑡".unicodeScalars.contains(last) { return "𐑩𐑟" }
        if "𐑐𐑑𐑒𐑓𐑔".unicodeScalars.contains(last) { return "𐑕" }
        return "𐑟"
    }

    // case is a hint about which reading was meant: "BBC" is an initialism, "Bath" mid-sentence is
    // the town, "bath" is the tub. otherwise keep the frequency order.
    static func ordered(_ options: [String], typed: String, sentenceStart: Bool) -> [String] {
        let letters = typed.filter(\.isLetter)
        guard let first = letters.first else { return options }

        let preferred: [WordCategory]
        if letters.count > 1 && letters.allSatisfy(\.isUppercase) {
            preferred = [.initialism, .proper, .plain]
        } else if first.isUppercase {
            guard !sentenceStart else { return options }
            preferred = [.proper, .initialism, .plain]
        } else {
            preferred = [.plain, .proper, .initialism]
        }
        let rank = { (word: String) in preferred.firstIndex(of: ShavianText.split(word).category ?? .plain)! }
        return options.enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element)
    }
}
