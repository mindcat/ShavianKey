//
//  Learning.swift
//  KeyBoard
//
//  What the keyboard picks up from the user's typing: the words they use, which word follows
//  which, autocorrections they keep undoing and QWERTY spellings they keep choosing. Kept in
//  learned.json beside userdict.json, never leaves the phone. Counts fade (halve) when a table
//  gets full, so old habits give way to new ones.
//

import Foundation

nonisolated struct LearnedModel: SharedFile {
    static let fileName = "learned.json"

    static let wordLimit = 5_000
    static let pairLimit = 20_000
    static let pickLimit = 2_000
    static let rejectionLimit = 500
    // an unknown word typed this many times is offered as a completion (and not autocorrected away)
    static let familiarUses = 3.0
    // a pair has to be seen this often before it's predicted
    static let pairUses = 2.0
    // undoing the same autocorrection this often stops it
    static let rejectionsToStop = 2
    // a QWERTY option picked this often comes first
    static let picksToPromote = 2.0
    // the user's own habits outrank the bundled data: p is doubled
    static let successorBonus = 16

    var version = 1
    var words: [String: Double] = [:]                 // shavian word -> uses
    var pairs: [String: [String: Double]] = [:]       // context token -> next word -> uses
    var rejected: [String: Int] = [:]                 // "typed\tcorrection" -> times undone
    var picks: [String: [String: Double]] = [:]       // lowercased english -> shavian -> times picked

    init() {}

    // older files don't have every field
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        words = try c.decodeIfPresent([String: Double].self, forKey: .words) ?? [:]
        pairs = try c.decodeIfPresent([String: [String: Double]].self, forKey: .pairs) ?? [:]
        rejected = try c.decodeIfPresent([String: Int].self, forKey: .rejected) ?? [:]
        picks = try c.decodeIfPresent([String: [String: Double]].self, forKey: .picks) ?? [:]
    }

    var isEmpty: Bool { words.isEmpty && pairs.isEmpty && rejected.isEmpty && picks.isEmpty }
    var pairCount: Int { pairs.values.reduce(0) { $0 + $1.count } }

    // MARK: - Words and pairs

    // a finished word; `context` is NGramModel.context(before:) for where it was typed
    mutating func learn(_ word: String, after context: [String]) {
        let word = ShavianText.normalize(word)
        guard ShavianText.isProofable(word) else { return }
        words[word, default: 0] += 1
        if let previous = context.last {
            pairs[previous, default: [:]][word, default: 0] += 1
        }
        if words.count > Self.wordLimit { Self.fade(&words) }
        if pairCount > Self.pairLimit { Self.fade(&pairs) }
    }

    // an autocorrection that was undone shouldn't count
    mutating func unlearn(_ word: String, after context: [String]) {
        let word = ShavianText.normalize(word)
        Self.decrement(&words, word)
        if let previous = context.last, var next = pairs[previous] {
            Self.decrement(&next, word)
            pairs[previous] = next.isEmpty ? nil : next
        }
    }

    func uses(of word: String) -> Double { words[ShavianText.normalize(word)] ?? 0 }

    // typed often enough to be offered even though it isn't in the dictionary
    func isFamiliar(_ word: String) -> Bool { uses(of: word) >= Self.familiarUses }

    // rank points for a word the user uses a lot, on the lexicon's 1-255 scale (log2 uses × 8, up to 30)
    func boost(for word: String) -> Int {
        let uses = uses(of: word)
        return uses > 0 ? min(30, Int(8 * log2(1 + uses))) : 0
    }

    // the user's own next words after the last context token, scored like ngram.bin
    func successors(after context: [String]) -> [Suggestion] {
        guard let previous = context.last, let next = pairs[previous] else { return [] }
        let total = next.values.reduce(0, +)
        return next.compactMap { word, uses -> Suggestion? in
            guard uses >= Self.pairUses else { return nil }
            let score = 255 + Int((16 * log2(uses / total)).rounded()) + Self.successorBonus
            return Suggestion(word: word, score: max(1, min(255, score)))
        }
    }

    // MARK: - Autocorrections the user undoes

    mutating func reject(_ typed: String, correctedTo correction: String) {
        rejected[Self.key(typed, correction), default: 0] += 1
        if rejected.count > Self.rejectionLimit {
            // forget the ones undone least
            let keep = rejected.sorted { $0.value > $1.value }.prefix(Self.rejectionLimit / 2)
            rejected = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
    }

    func rejects(_ typed: String, correctedTo correction: String) -> Bool {
        (rejected[Self.key(typed, correction)] ?? 0) >= Self.rejectionsToStop
    }

    private static func key(_ typed: String, _ correction: String) -> String {
        ShavianText.normalize(typed) + "\t" + ShavianText.normalize(correction)
    }

    // MARK: - QWERTY picks

    mutating func pick(_ shavian: String, for english: String) {
        picks[english.lowercased(), default: [:]][ShavianText.normalize(shavian), default: 0] += 1
        if picks.count > Self.pickLimit { Self.fade(&picks) }
    }

    // the option picked most, once it's been picked often enough
    func favourite(for english: String) -> String? {
        guard let counts = picks[english.lowercased()],
              let best = counts.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }),
              best.value >= Self.picksToPromote else { return nil }
        return best.key
    }

    // MARK: - Fading

    private static func fade(_ counts: inout [String: Double]) {
        counts = counts.compactMapValues { $0 / 2 >= 1 ? $0 / 2 : nil }  // one-offs go
    }

    private static func fade(_ table: inout [String: [String: Double]]) {
        table = table.compactMapValues { inner in
            var inner = inner
            fade(&inner)
            return inner.isEmpty ? nil : inner
        }
    }

    private static func decrement(_ counts: inout [String: Double], _ key: String) {
        guard let n = counts[key] else { return }
        counts[key] = n > 1 ? n - 1 : nil
    }
}

typealias LearnedStore = SharedFileStore<LearnedModel>

// MARK: - Next words: bundled n-grams + the user's habits

nonisolated struct Predictor: Sendable {
    let ngrams: NGramModel?
    let vocabulary: Vocabulary
    let learned: LearnedModel

    // every word that could come next, best first; deleted words never, unknown ones only once
    // they're familiar
    func successors(after context: [String]) -> [Suggestion] {
        var scores: [String: Int] = [:]
        for s in (ngrams?.successors(after: context) ?? []) + learned.successors(after: context) {
            scores[s.word] = max(scores[s.word] ?? 0, s.score)
        }
        return scores.compactMap { word, score -> Suggestion? in
            guard vocabulary.contains(word) || (learned.isFamiliar(word) && !vocabulary.user.removed.contains(word)) else { return nil }
            return Suggestion(word: word, score: min(255, score + learned.boost(for: word) / 2))
        }
        .sorted(by: Vocabulary.ranked)
    }

    // what the bar shows before a word is started
    func predictions(after context: [String], limit: Int = 3) -> [String] {
        successors(after: context).prefix(limit).map(\.word)
    }
}
