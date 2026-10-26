//
//  Lexicon.swift
//  KeyBoard
//
//  Read-only view over lexicon.bin (built by SCRIPTS/build_lexicon.py, format documented there).
//  The file is memory mapped, so opening the keyboard costs ~nothing and the trie never lives
//  on the Swift heap: every node read goes straight to the mapped bytes.
//
//  Words are keyed WITHOUT their leading · or ⸰; each node says which categories end there.
//

import Foundation

nonisolated struct Suggestion: Hashable, Sendable {
    let word: String  // ready to insert, includes its · / ⸰
    let score: Int    // u8 log-frequency score, higher is more common
}

// weights for fuzzy matching, in quarter-edits so pair/adjacent-key slips can be cheaper than 1 edit
nonisolated struct EditCosts: Sendable {
    static let fullEdit = 4

    var insertion = fullEdit
    var deletion = fullEdit
    var transposition = fullEdit
    var categoryMismatch = 2  // typed (or forgot) a · / ⸰ the word doesn't (or does) have
    fileprivate var substitution: [UInt8]  // symbolCount × symbolCount
    fileprivate let symbolCount: Int

    fileprivate func substitute(_ a: UInt8, _ b: UInt8) -> Int {
        if a == b { return 0 }
        guard Int(a) < symbolCount, Int(b) < symbolCount else { return Self.fullEdit }
        return Int(substitution[Int(a) * symbolCount + Int(b)])
    }

    // same weighted distance as the trie walk, for one pair of encoded words (user dictionary)
    func distance(_ typed: [UInt8], _ candidate: [UInt8]) -> Int {
        let n = typed.count
        var beforePrevious: [Int]? = nil
        var previous = (0...n).map { $0 * deletion }
        for (i, symbol) in candidate.enumerated() {
            var row = [Int](repeating: 0, count: n + 1)
            row[0] = previous[0] + insertion
            for j in stride(from: 1, through: n, by: 1) {
                var best = min(previous[j] + insertion, row[j - 1] + deletion, previous[j - 1] + substitute(typed[j - 1], symbol))
                if let beforePrevious, j > 1, i > 0,
                   typed[j - 1] == candidate[i - 1], typed[j - 2] == symbol, candidate[i - 1] != symbol {
                    best = min(best, beforePrevious[j - 2] + transposition)
                }
                row[j] = best
            }
            beforePrevious = previous
            previous = row
        }
        return previous[n]
    }
}

nonisolated final class Lexicon: Sendable {

    enum LoadError: Error {
        case badHeader
        case truncated
    }

    struct Node {
        let firstChild: Int
        let childCount: Int
        let symbol: UInt8
        let best: Int
        let flags: UInt8
        let scores: (UInt8, UInt8, UInt8)

        func isWord(_ category: WordCategory) -> Bool { flags & (1 << category.rawValue) != 0 }

        func score(_ category: WordCategory) -> Int {
            switch category {
            case .plain:      return Int(scores.0)
            case .proper:     return Int(scores.1)
            case .initialism: return Int(scores.2)
            }
        }
    }

    static let version: UInt16 = 2
    private static let headerSize = 16
    private static let nodeSize = 16
    private static let unknownSymbol: UInt8 = 0xFE  // typed character the lexicon has never seen

    private let data: Data
    let dialect: Dialect
    private let nodeBase: Int
    let nodeCount: Int
    let symbols: [Unicode.Scalar]
    private let symbolIndex: [UInt32: UInt8]

    init(data: Data, dialect: Dialect = .british) throws {
        guard data.count >= Self.headerSize,
              data.prefix(4).elementsEqual("SHLX".utf8) else { throw LoadError.badHeader }

        let (version, alphabetCount, nodeCount) = data.withUnsafeBytes { raw in
            (raw.loadUnaligned(fromByteOffset: 4, as: UInt16.self).littleEndian,
             Int(raw.loadUnaligned(fromByteOffset: 6, as: UInt16.self).littleEndian),
             Int(raw.loadUnaligned(fromByteOffset: 8, as: UInt32.self).littleEndian))
        }
        guard version == Self.version else { throw LoadError.badHeader }

        let nodeBase = Self.headerSize + 4 * alphabetCount
        guard data.count >= nodeBase + nodeCount * Self.nodeSize else { throw LoadError.truncated }

        let symbols: [Unicode.Scalar] = data.withUnsafeBytes { raw in
            (0..<alphabetCount).compactMap { i in
                Unicode.Scalar(raw.loadUnaligned(fromByteOffset: Self.headerSize + 4 * i, as: UInt32.self).littleEndian)
            }
        }
        guard symbols.count == alphabetCount else { throw LoadError.badHeader }

        self.data = data
        self.dialect = dialect
        self.nodeBase = nodeBase
        self.nodeCount = nodeCount
        self.symbols = symbols
        self.symbolIndex = Dictionary(uniqueKeysWithValues: symbols.enumerated().map { ($1.value, UInt8($0)) })
    }

    convenience init(contentsOf url: URL, dialect: Dialect = .british) throws {
        try self.init(data: Data(contentsOf: url, options: .alwaysMapped), dialect: dialect)
    }

    // the copy inside the keyboard extension bundle
    static func bundled(dialect: Dialect = .british, in bundle: Bundle = .main) -> Lexicon? {
        guard let url = bundle.url(forResource: "lexicon", withExtension: "bin") else { return nil }
        return try? Lexicon(contentsOf: url, dialect: dialect)
    }

    // same mapped bytes, other dialect's scores
    func with(dialect: Dialect) -> Lexicon {
        dialect == self.dialect ? self : try! Lexicon(data: data, dialect: dialect)
    }

    // MARK: - Lookup

    // score of exactly this word, dot included: "𐑤𐑳𐑯𐑛𐑩𐑯" is not a word, "·𐑤𐑳𐑯𐑛𐑩𐑯" is
    func score(of word: String) -> Int? {
        let (typed, stem) = ShavianText.split(word)
        let category = typed ?? .plain
        return withNodes { nodes in
            guard let i = nodes.find(encode(stem)) else { return nil }
            let node = nodes[i]
            return node.isWord(category) ? node.score(category) : nil
        }
    }

    func contains(_ word: String) -> Bool { score(of: word) != nil }

    // every category this stem is a word in: "𐑚𐑭𐑔" -> [bath, ·Bath]
    func words(withStem stem: String) -> [Suggestion] {
        withNodes { nodes in
            guard let i = nodes.find(encode(stem)) else { return [] }
            let node = nodes[i]
            return WordCategory.allCases.filter(node.isWord).map { Suggestion(word: $0.prefix + stem, score: node.score($0)) }
        }
    }

    // MARK: - Completions

    // most common words starting with prefix (the prefix itself included if it's a word).
    // typing a · or ⸰ first limits to that category, otherwise every category competes.
    func completions(of prefix: String, limit: Int) -> [Suggestion] {
        let (category, stem) = ShavianText.split(prefix)
        let allowed = category.map { [$0] } ?? WordCategory.allCases

        return withNodes { nodes in
            guard limit > 0, let start = nodes.find(encode(stem)) else { return [] }

            // best-first: subtrees are queued by the best score anywhere below them, words by their
            // own score. a word popped off the top can't be beaten by anything still queued.
            enum Item { case subtree(Int, [UInt8]), word(WordCategory, Int, [UInt8]) }
            var queue = MaxHeap<Item>()
            queue.push(.subtree(start, []), priority: nodes[start].best)
            var results: [Suggestion] = []

            while results.count < limit, let item = queue.pop() {
                switch item {
                case let .word(cat, score, path):
                    results.append(Suggestion(word: cat.prefix + stem + decode(path), score: score))
                case let .subtree(i, path):
                    let node = nodes[i]
                    for cat in allowed where node.isWord(cat) {
                        queue.push(.word(cat, node.score(cat), path), priority: node.score(cat))
                    }
                    for c in node.firstChild..<(node.firstChild + node.childCount) {
                        let child = nodes[c]
                        queue.push(.subtree(c, path + [child.symbol]), priority: child.best)
                    }
                }
            }
            return results
        }
    }

    // MARK: - Fuzzy matching

    func makeCosts(substitution: (Unicode.Scalar, Unicode.Scalar) -> Int) -> EditCosts {
        let n = symbols.count
        var matrix = [UInt8](repeating: UInt8(EditCosts.fullEdit), count: n * n)
        for (i, a) in symbols.enumerated() {
            for (j, b) in symbols.enumerated() {
                matrix[i * n + j] = UInt8(clamping: i == j ? 0 : substitution(a, b))
            }
        }
        return EditCosts(substitution: matrix, symbolCount: n)
    }

    // every word within maxCost of `word` (weighted Damerau-Levenshtein, walked over the trie so
    // whole subtrees get skipped once they're already too far away). unsorted.
    func fuzzyMatches(of word: String, costs: EditCosts, maxCost: Int) -> [(suggestion: Suggestion, cost: Int)] {
        let (typedCategory, stem) = ShavianText.split(word)
        let target = encode(stem)
        let n = target.count

        return withNodes { nodes in
            var results: [(Suggestion, Int)] = []
            let firstRow = (0...n).map { $0 * costs.deletion }

            func visit(_ i: Int, path: [UInt8], previous: [Int], beforePrevious: [Int]?) {
                let node = nodes[i]
                for c in node.firstChild..<(node.firstChild + node.childCount) {
                    let symbol = nodes[c].symbol
                    var row = [Int](repeating: 0, count: n + 1)
                    row[0] = previous[0] + costs.insertion
                    for j in stride(from: 1, through: n, by: 1) {
                        var best = min(previous[j] + costs.insertion,
                                       row[j - 1] + costs.deletion,
                                       previous[j - 1] + costs.substitute(target[j - 1], symbol))
                        if let beforePrevious, j > 1, let last = path.last,
                           target[j - 1] == last, target[j - 2] == symbol, last != symbol {
                            best = min(best, beforePrevious[j - 2] + costs.transposition)
                        }
                        row[j] = best
                    }
                    guard row.min()! <= maxCost else { continue }

                    let childPath = path + [symbol]
                    let child = nodes[c]
                    for cat in WordCategory.allCases where child.isWord(cat) {
                        let mismatch = cat == (typedCategory ?? .plain) ? 0 : costs.categoryMismatch
                        let cost = row[n] + mismatch
                        if cost <= maxCost {
                            results.append((Suggestion(word: cat.prefix + decode(childPath), score: child.score(cat)), cost))
                        }
                    }
                    visit(c, path: childPath, previous: row, beforePrevious: previous)
                }
            }

            visit(0, path: [], previous: firstRow, beforePrevious: nil)
            return results
        }
    }

    // MARK: - Encoding

    func encode(_ stem: String) -> [UInt8] {
        stem.unicodeScalars.map { symbolIndex[$0.value] ?? Self.unknownSymbol }
    }

    private func decode(_ path: [UInt8]) -> String {
        var s = String.UnicodeScalarView()
        s.append(contentsOf: path.map { symbols[Int($0)] })
        return String(s)
    }

    // MARK: - Raw node access

    private struct Nodes {
        let raw: UnsafeRawBufferPointer
        let base: Int
        let count: Int
        let scoreOffset: Int  // gb scores at +8, us at +11

        subscript(i: Int) -> Node {
            let o = base + i * Lexicon.nodeSize
            return Node(firstChild: Int(raw.loadUnaligned(fromByteOffset: o, as: UInt32.self).littleEndian),
                        childCount: Int(raw[o + 4]),
                        symbol: raw[o + 5],
                        best: Int(raw[o + 6]),
                        flags: raw[o + 7],
                        scores: (raw[o + scoreOffset], raw[o + scoreOffset + 1], raw[o + scoreOffset + 2]))
        }

        // node at the end of this symbol path, if the path exists
        func find(_ symbols: [UInt8]) -> Int? {
            var i = 0
            for symbol in symbols {
                let node = self[i]
                guard let next = (node.firstChild..<(node.firstChild + node.childCount)).first(where: { self[$0].symbol == symbol }) else {
                    return nil
                }
                i = next
            }
            return i
        }
    }

    private func withNodes<R>(_ body: (Nodes) -> R) -> R {
        data.withUnsafeBytes { body(Nodes(raw: $0, base: nodeBase, count: nodeCount, scoreOffset: dialect == .american ? 11 : 8)) }
    }
}

// MARK: - Max heap (tiny, just for best-first search)

nonisolated struct MaxHeap<Element> {
    private var items: [(priority: Int, order: Int, element: Element)] = []
    private var counter = 0

    var isEmpty: Bool { items.isEmpty }

    // ties go to whichever was pushed first, so equal scores come out in a stable order
    private func higher(_ a: Int, _ b: Int) -> Bool {
        items[a].priority != items[b].priority ? items[a].priority > items[b].priority : items[a].order < items[b].order
    }

    mutating func push(_ element: Element, priority: Int) {
        items.append((priority, counter, element))
        counter += 1
        var i = items.count - 1
        while i > 0 {
            let parent = (i - 1) / 2
            guard higher(i, parent) else { break }
            items.swapAt(i, parent)
            i = parent
        }
    }

    mutating func pop() -> Element? {
        guard !items.isEmpty else { return nil }
        items.swapAt(0, items.count - 1)
        let top = items.removeLast().element
        var i = 0
        while true {
            let l = 2 * i + 1, r = l + 1
            var m = i
            if l < items.count && higher(l, m) { m = l }
            if r < items.count && higher(r, m) { m = r }
            if m == i { break }
            items.swapAt(i, m)
            i = m
        }
        return top
    }
}
