//
//  NGramModel.swift
//  KeyBoard
//
//  Next-word prediction over ngram.bin (mmapped, binary searched in place): which words follow
//  one or two words of context, from tatoeba's english sentences spelled in Shavian. See
//  build_lexicon.py for the layout.
//

import Foundation

nonisolated final class NGramModel: Sendable {

    enum LoadError: Error {
        case badHeader
        case truncated
    }

    // context tokens besides Shavian words
    static let anyContext = "*"       // nothing to go on: the most common words overall
    static let sentenceStart = "<s>"  // start of the text, or after . ! ? or a new line
    static let comma = ","            // after , ; :
    static let name = "·"             // any name the table doesn't know itself

    static let version: UInt16 = 1
    private static let headerSize = 32

    private let data: Data
    let dialect: Dialect
    private let wordCount: Int
    private let context1Count: Int
    private let context2Count: Int
    private let wordsAt: Int, context1At: Int, context2At: Int, successorsAt: Int, blobAt: Int

    init(data: Data, dialect: Dialect = .british) throws {
        guard data.count >= Self.headerSize, data.prefix(4).elementsEqual("SHNG".utf8) else { throw LoadError.badHeader }
        let header = data.withUnsafeBytes { raw in
            (raw.loadUnaligned(fromByteOffset: 4, as: UInt16.self).littleEndian,
             stride(from: 8, to: 28, by: 4).map { Int(raw.loadUnaligned(fromByteOffset: $0, as: UInt32.self).littleEndian) })
        }
        guard header.0 == Self.version else { throw LoadError.badHeader }
        let counts = header.1  // words, contexts1, contexts2, successors, blob
        wordCount = counts[0]
        context1Count = counts[1]
        context2Count = counts[2]
        wordsAt = Self.headerSize
        context1At = wordsAt + 4 * (wordCount + 1)
        context2At = context1At + 8 * (context1Count + 1)
        successorsAt = context2At + 8 * (context2Count + 1)
        blobAt = successorsAt + 4 * counts[3]
        guard data.count >= blobAt + counts[4] else { throw LoadError.truncated }
        self.data = data
        self.dialect = dialect
    }

    convenience init(contentsOf url: URL, dialect: Dialect = .british) throws {
        try self.init(data: Data(contentsOf: url, options: .alwaysMapped), dialect: dialect)
    }

    static func bundled(dialect: Dialect = .british, in bundle: Bundle = .main) -> NGramModel? {
        guard let url = bundle.url(forResource: "ngram", withExtension: "bin") else { return nil }
        return try? NGramModel(contentsOf: url, dialect: dialect)
    }

    func with(dialect: Dialect) -> NGramModel {
        dialect == self.dialect ? self : try! NGramModel(data: data, dialect: dialect)
    }

    // MARK: - Lookups

    func contains(_ word: String) -> Bool { id(of: word) != nil }

    // likely next words with scores (1-255, 255 + 16·log2 p), best first. `context` is what
    // `NGramModel.context(before:)` returns: up to two tokens, oldest first
    func successors(after context: [String]) -> [Suggestion] {
        var tokens = context.suffix(2).map { word -> String in
            // a name the table doesn't know still says "a name": "· 𐑦𐑟"
            word.hasPrefix(Self.name) && id(of: word) == nil ? Self.name : word
        }
        if tokens.isEmpty {
            tokens = [Self.anyContext]
        }
        var scores: [Int: Int] = [:]
        data.withUnsafeBytes { raw in
            func u16(_ at: Int) -> Int { Int(raw.loadUnaligned(fromByteOffset: at, as: UInt16.self).littleEndian) }
            func u32(_ at: Int) -> Int { Int(raw.loadUnaligned(fromByteOffset: at, as: UInt32.self).littleEndian) }
            let scoreOffset = dialect == .american ? 3 : 2

            func collect(_ recordAt: Int) {
                for k in u32(recordAt + 4)..<u32(recordAt + 8 + 4) {
                    let at = successorsAt + 4 * k
                    let score = Int(raw[at + scoreOffset])
                    if score > 0 {
                        let word = u16(at)
                        scores[word] = max(scores[word] ?? 0, score)
                    }
                }
            }

            // binary search over records sorted by (first, second) word id
            func find(_ key: (Int, Int), at base: Int, count: Int, pair: Bool) -> Int? {
                var lo = 0, hi = count
                while lo < hi {
                    let mid = (lo + hi) / 2
                    let at = base + 8 * mid
                    let rec = (u16(at), pair ? u16(at + 2) : 0)
                    if rec < key { lo = mid + 1 } else if key < rec { hi = mid } else { return at }
                }
                return nil
            }

            if tokens.count == 2, let a = id(of: tokens[0]), let b = id(of: tokens[1]),
               let at = find((a, b), at: context2At, count: context2Count, pair: true) {
                collect(at)
            }
            // the last word alone, or nothing at all if even that isn't known
            let last = id(of: tokens[tokens.count - 1]).flatMap { find(($0, 0), at: context1At, count: context1Count, pair: false) }
            if let at = last ?? id(of: Self.anyContext).flatMap({ find(($0, 0), at: context1At, count: context1Count, pair: false) }) {
                collect(at)
            }
        }
        return scores.map { Suggestion(word: word(at: $0.key), score: $0.value) }.sorted(by: Vocabulary.ranked)
    }

    private func word(at id: Int) -> String {
        data.withUnsafeBytes { raw in
            let start = Int(raw.loadUnaligned(fromByteOffset: wordsAt + 4 * id, as: UInt32.self).littleEndian)
            let end = Int(raw.loadUnaligned(fromByteOffset: wordsAt + 4 * (id + 1), as: UInt32.self).littleEndian)
            return String(decoding: raw[(blobAt + start)..<(blobAt + end)], as: UTF8.self)
        }
    }

    private func id(of word: String) -> Int? {
        let key = Array(word.utf8)
        return data.withUnsafeBytes { raw -> Int? in
            func offset(_ i: Int) -> Int {
                Int(raw.loadUnaligned(fromByteOffset: wordsAt + 4 * i, as: UInt32.self).littleEndian)
            }
            var lo = 0, hi = wordCount
            while lo < hi {
                let mid = (lo + hi) / 2
                let w = raw[(blobAt + offset(mid))..<(blobAt + offset(mid + 1))]
                if w.lexicographicallyPrecedes(key) { lo = mid + 1 } else if key.lexicographicallyPrecedes(w) { hi = mid } else { return mid }
            }
            return nil
        }
    }

    // MARK: - Context from the text

    // the last one or two finished words before the cursor, as context tokens. "𐑲 𐑢𐑪𐑯𐑑 𐑑" ->
    // ["𐑢𐑪𐑯𐑑", "𐑑"], "𐑣𐑧𐑤𐑴. " -> ["<s>"], "𐑘𐑧𐑕, " -> ["𐑘𐑧𐑕", ","]. anything that isn't Shavian
    // (english, numbers) breaks the context, which then comes back empty, unless `respell` gives
    // its Shavian (·𐑖𐑷 → abc mode: the text is english the user typed as Shavian)
    static func context(before text: some StringProtocol, respell: ((String) -> String?)? = nil) -> [String] {
        // only the tail matters; a line break starts a sentence
        let line = text.split(separator: "\n", omittingEmptySubsequences: false).last ?? ""
        let words = line.split(whereSeparator: \.isWhitespace).suffix(3)
        var tokens: [String] = words.count < 3 ? [sentenceStart] : []
        for raw in words {
            let core = raw.trimmingCharacters(in: Self.punctuation)
            let trailing = raw.reversed().prefix { Self.isPunctuation($0) }
            if ShavianText.isProofable(ShavianText.normalize(core)) {
                tokens.append(ShavianText.normalize(core))
            } else if let shavian = respell?(core), ShavianText.isProofable(shavian) {
                tokens.append(shavian)
            } else if !core.isEmpty {
                tokens = []  // not Shavian
            }
            if trailing.contains(where: { ".!?".contains($0) }) {
                tokens.append(sentenceStart)
            } else if trailing.contains(where: { ",;:".contains($0) }) {
                tokens.append(comma)
            }
        }
        // nothing before a sentence start helps
        if let start = tokens.lastIndex(of: sentenceStart) {
            tokens.removeFirst(start)
        }
        return Array(tokens.suffix(2))
    }

    private static let punctuation = CharacterSet.punctuationCharacters.union(.symbols)
        .subtracting(CharacterSet(charactersIn: "·⸰\u{2060}"))

    private static func isPunctuation(_ c: Character) -> Bool {
        c.unicodeScalars.allSatisfy { punctuation.contains($0) }
    }
}
