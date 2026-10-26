//
//  Proofer.swift
//  KeyBoard
//
//  Turns the word being typed into the three prediction slots: completions while it's still a
//  good prefix, corrections when it isn't a word, and whether space should autocorrect it.
//  Pure logic, no UIKit, so it runs off the main thread and in unit tests.
//

import Foundation

// MARK: - Vocabulary (bundled lexicon + the user's edits)

nonisolated struct Vocabulary: Sendable {
    let lexicon: Lexicon?
    let user: UserDictionary

    func score(of word: String) -> Int? {
        let word = ShavianText.normalize(word)
        if let freq = user.added[word] {
            return max(UserDictionary.score(forFrequency: freq), lexicon?.score(of: word) ?? 0)
        }
        guard !user.removed.contains(word) else { return nil }
        return lexicon?.score(of: word)
    }

    func contains(_ word: String) -> Bool { score(of: word) != nil }

    func completions(of prefix: String, limit: Int) -> [Suggestion] {
        let (category, stem) = ShavianText.split(prefix)
        // over-fetch so deleted words can be dropped without coming up short
        let bundled = (lexicon?.completions(of: prefix, limit: limit + user.removed.count) ?? [])
            .filter { !user.removed.contains($0.word) && user.added[$0.word] == nil }
        let added = user.added.compactMap { word, freq -> Suggestion? in
            let (wordCategory, wordStem) = ShavianText.split(word)
            guard wordStem.hasPrefix(stem), category == nil || category == wordCategory else { return nil }
            return Suggestion(word: word, score: score(of: word) ?? UserDictionary.score(forFrequency: freq))
        }
        return Array((bundled + added).sorted(by: Self.ranked).prefix(limit))
    }

    func fuzzyMatches(of word: String, costs: EditCosts, maxCost: Int) -> [(suggestion: Suggestion, cost: Int)] {
        guard let lexicon else { return [] }
        let bundled = lexicon.fuzzyMatches(of: word, costs: costs, maxCost: maxCost)
            .filter { !user.removed.contains($0.suggestion.word) && user.added[$0.suggestion.word] == nil }

        let typed = ShavianText.split(word)
        let added = user.added.compactMap { candidate, _ -> (suggestion: Suggestion, cost: Int)? in
            let (category, stem) = ShavianText.split(candidate)
            let mismatch = category == (typed.category ?? .plain) ? 0 : costs.categoryMismatch
            let cost = costs.distance(lexicon.encode(typed.stem), lexicon.encode(stem)) + mismatch
            guard cost <= maxCost, let score = score(of: candidate) else { return nil }
            return (Suggestion(word: candidate, score: score), cost)
        }
        return bundled + added
    }

    static func ranked(_ a: Suggestion, _ b: Suggestion) -> Bool {
        a.score != b.score ? a.score > b.score : a.word < b.word
    }
}

// MARK: - Proof result

nonisolated struct ProofResult: Equatable, Sendable {
    struct Slot: Equatable, Sendable {
        let text: String   // what gets inserted
        let label: String  // what the bar shows
        var source: String? = nil  // ·𐑖𐑷 → abc: the Shavian word `text` is the english for

        static let empty = Slot(text: "", label: "")
    }

    // indices match the bar: 0 center, 1 right, 2 left
    var slots: [Slot] = [.empty, .empty, .empty]
    var autocorrect: String? = nil  // center slot is highlighted and space will apply it
    var wordExists = false

    static let empty = ProofResult()

    // before a word is started: the likely next words, best in the center
    static func predictions(_ words: [String]) -> ProofResult {
        var result = ProofResult()
        for (slot, word) in zip([0, 1, 2], words) {
            result.slots[slot] = Slot(text: word, label: word)
        }
        return result
    }
}

// MARK: - Proofer

nonisolated struct Proofer: Sendable {
    // score points one full edit is worth. ~log2(100) * 9: a typo is roughly 100x rarer than typing right
    static let pointsPerEdit = 60
    // a completion still being typed counts like this many points against it vs. an exact word
    static let completionPenalty = 20
    // how far ahead the top correction must be to autocorrect without asking
    static let autocorrectMargin = 10
    // rank points the most likely next word gets from context (scaled down for less likely ones)
    static let contextWeight = 40
    // where a familiar unknown word ranks before its boost, about a word like 𐑒𐑨𐑥𐑼𐑩
    static let familiarScore = 100

    let vocabulary: Vocabulary
    let learned: LearnedModel
    let costs: EditCosts?

    init(vocabulary: Vocabulary, learned: LearnedModel = LearnedModel()) {
        self.vocabulary = vocabulary
        self.learned = learned
        self.costs = vocabulary.lexicon.map { $0.makeCosts(substitution: ShavianTypos.substitutionCost) }
    }

    static func maxCost(forLength n: Int) -> Int {
        switch n {
        case ...1: return 0  // single letters are words on their own (𐑞 𐑝 𐑯 𐑑 ...)
        case 2...4: return EditCosts.fullEdit
        case 5...7: return EditCosts.fullEdit * 3 / 2
        default: return EditCosts.fullEdit * 2
        }
    }

    // `context`: what's likely to come next here (Predictor.successors). it and the user's habits
    // only reorder the bar; whether space autocorrects is decided without them
    func proof(_ word: String, context: [Suggestion] = []) -> ProofResult {
        let word = ShavianText.normalize(word)
        guard ShavianText.isProofable(word) else { return .empty }

        var result = ProofResult()
        result.wordExists = vocabulary.contains(word)
        result.slots[2] = ProofResult.Slot(text: word, label: "«\(word)»")  // keep exactly what was typed

        let likely = Dictionary(context.map { ($0.word, $0.score) }, uniquingKeysWith: max)
        func boost(_ candidate: String) -> Int {
            (likely[candidate] ?? 0) * Self.contextWeight / 255 + learned.boost(for: candidate)
        }

        struct Candidate {
            let word: String
            let rank: Int
            let cost: Int?  // nil for completions
        }
        var candidates: [String: Candidate] = [:]
        // a word can show up as both a completion and a correction: keep the better rank and the edit cost
        func offer(_ c: Candidate) {
            guard c.word != word else { return }
            guard let existing = candidates[c.word] else {
                candidates[c.word] = c
                return
            }
            let cost = [existing.cost, c.cost].compactMap { $0 }.min()
            candidates[c.word] = Candidate(word: c.word, rank: max(existing.rank, c.rank), cost: cost)
        }

        for s in vocabulary.completions(of: word, limit: 6) {
            offer(Candidate(word: s.word, rank: s.score - Self.completionPenalty, cost: nil))
        }
        // likely next words and words the user types a lot, even when they're too rare for the top 6
        let typed = ShavianText.split(word)
        func completes(_ candidate: String) -> Bool {
            let (category, stem) = ShavianText.split(candidate)
            return stem.hasPrefix(typed.stem) && (typed.category == nil || typed.category == category)
        }
        for s in context where completes(s.word) {
            if let score = vocabulary.score(of: s.word) {
                offer(Candidate(word: s.word, rank: score - Self.completionPenalty, cost: nil))
            }
        }
        for (candidate, _) in learned.words where completes(candidate) {
            if let score = vocabulary.score(of: candidate) {
                offer(Candidate(word: candidate, rank: score - Self.completionPenalty, cost: nil))
            } else if learned.isFamiliar(candidate) && !vocabulary.user.removed.contains(candidate) {
                offer(Candidate(word: candidate, rank: Self.familiarScore - Self.completionPenalty, cost: nil))
            }
        }

        let stemLength = ShavianText.split(word).stem.unicodeScalars.count
        if !result.wordExists, let costs {
            for (s, cost) in vocabulary.fuzzyMatches(of: word, costs: costs, maxCost: Self.maxCost(forLength: stemLength)) {
                offer(Candidate(word: s.word, rank: s.score - cost * Self.pointsPerEdit / EditCosts.fullEdit, cost: cost))
            }
        }

        let byRank: (Candidate, Candidate) -> Bool = { $0.rank != $1.rank ? $0.rank > $1.rank : $0.word < $1.word }
        let ranked = candidates.values.sorted(by: byRank)
        // what the bar shows: the same candidates, with context and habits
        let shown = candidates.values.map { Candidate(word: $0.word, rank: $0.rank + boost($0.word), cost: $0.cost) }
            .sorted(by: byRank)

        // autocorrect is only ever a small fix: one edit at most, never to a shorter word
        // (dropping letters is how 𐑞𐑩 would turn into 𐑞), never on 1-2 letter words.
        // and never away from a word the user keeps typing, or to one they keep undoing
        if !result.wordExists && stemLength >= 3 && !learned.isFamiliar(word) {
            let eligible = ranked.filter { c in
                guard let cost = c.cost, cost <= EditCosts.fullEdit else { return false }
                return ShavianText.split(c.word).stem.unicodeScalars.count >= stemLength
            }
            if let best = eligible.first, eligible.count < 2 || best.rank - eligible[1].rank >= Self.autocorrectMargin,
               !learned.rejects(word, correctedTo: best.word) {
                result.autocorrect = best.word
            }
        }

        let center = result.autocorrect ?? shown.first?.word
        if let center {
            result.slots[0] = ProofResult.Slot(text: center, label: center)
        }
        if let right = shown.first(where: { $0.word != center }) {
            result.slots[1] = ProofResult.Slot(text: right.word, label: right.word)
        }
        return result
    }
}

// MARK: - Likely slips on this keyboard

nonisolated enum ShavianTypos {
    // (row, column) of every Shavian letter; a and b submodes share positions
    static let positions: [Unicode.Scalar: (row: Int, column: Int, alternate: Bool)] = {
        // row 3 is SW, k20, k21, [DEL SPC take columns 3-6], k22, k23, k24
        let row3Columns = [1, 2, 7, 8, 9]
        var map: [Unicode.Scalar: (Int, Int, Bool)] = [:]
        for (i, key) in Keymap.shavianMap.enumerated() {
            let (row, column) = i < 20 ? (i / 10, i % 10) : (2, row3Columns[i - 20])
            for (letter, alternate) in [(key, false), (Keymap.pairDict[from: key] ?? key, true)] {
                if let scalar = letter.unicodeScalars.first, ShavianText.isShavianLetter(scalar) {
                    map[scalar] = (row, column, alternate)
                }
            }
        }
        return map
    }()

    // vowels people mix up when spelling by ear (unstressed vowels, accent differences)
    static let soundsAlike: Set<[Unicode.Scalar]> = {
        let pairs = ["𐑩𐑦", "𐑩𐑳", "𐑩𐑼", "𐑨𐑭", "𐑪𐑷", "𐑹𐑷", "𐑻𐑼", "𐑰𐑦", "𐑫𐑵", "𐑸𐑭"]
        return Set(pairs.flatMap { p -> [[Unicode.Scalar]] in
            let s = Array(p.unicodeScalars)
            return [[s[0], s[1]], [s[1], s[0]]]
        })
    }()

    static func substitutionCost(_ typed: Unicode.Scalar, _ intended: Unicode.Scalar) -> Int {
        guard let a = positions[typed], let b = positions[intended] else { return EditCosts.fullEdit }
        if a.row == b.row && a.column == b.column {
            return 2  // same key, missed or extra double tap
        }
        if soundsAlike.contains([typed, intended]) {
            return 3
        }
        if a.alternate == b.alternate && abs(a.row - b.row) <= 1 && abs(a.column - b.column) <= 1 {
            return 3  // neighbouring key
        }
        return EditCosts.fullEdit
    }
}
