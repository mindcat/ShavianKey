//
//  UserDictionary.swift
//  KeyBoard
//
//  The user's edits on top of the bundled lexicon: words they added, and bundled words they
//  deleted. Kept as a small JSON file instead of rewriting lexicon.bin, and the same JSON can be
//  folded back into the source dictionaries with `build_lexicon.py fold`.
//

import Foundation

nonisolated struct UserDictionary: Codable, Equatable, Sendable {
    // new words start fairly common so they actually show up in predictions (score ~120)
    static let defaultFrequency: Double = 10_000

    var version = 1
    var added: [String: Double] = [:]  // word (with its · / ⸰) -> freq per billion
    var removed: Set<String> = []      // bundled words the user deleted
    var transliterations: [String: [String]] = [:]  // lowercased english -> shavian spellings taught on QWERTY

    init() {}

    // older files don't have every field
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        added = try c.decodeIfPresent([String: Double].self, forKey: .added) ?? [:]
        removed = try c.decodeIfPresent(Set<String>.self, forKey: .removed) ?? []
        transliterations = try c.decodeIfPresent([String: [String]].self, forKey: .transliterations) ?? [:]
    }

    mutating func add(_ word: String) {
        let word = ShavianText.normalize(word)
        removed.remove(word)
        if added[word] == nil {
            added[word] = Self.defaultFrequency
        }
    }

    mutating func remove(_ word: String) {
        let word = ShavianText.normalize(word)
        added[word] = nil
        removed.insert(word)
        for (english, spellings) in transliterations where spellings.contains(word) {
            let rest = spellings.filter { $0 != word }
            transliterations[english] = rest.isEmpty ? nil : rest
        }
    }

    // `shavian` becomes the first option for `english`, and a word if it wasn't one
    mutating func teach(_ english: String, as shavian: String) {
        let shavian = ShavianText.normalize(shavian)
        let key = english.lowercased()
        add(shavian)
        transliterations[key] = [shavian] + (transliterations[key] ?? []).filter { $0 != shavian }
    }

    // u8 score on the same scale as lexicon.bin (see SCORE_SCALE in build_lexicon.py)
    static func score(forFrequency perBillion: Double) -> Int {
        max(1, min(255, Int((log2(1 + perBillion) * 9).rounded())))
    }
}

// loads/saves the JSON. Prefers the app group (shared with the app, needs Full Access) and falls
// back to the keyboard's own container, so adding words still works without Full Access.
@MainActor
final class UserDictionaryStore {
    nonisolated static let fileName = "userdict.json"

    private(set) var dictionary: UserDictionary
    private let locations: [URL]

    init(locations: [URL] = UserDictionaryStore.defaultLocations()) {
        self.locations = locations
        self.dictionary = locations.lazy.compactMap(Self.load).first ?? UserDictionary()
    }

    // pick up edits the other process (app <-> keyboard) saved. true if anything changed
    @discardableResult
    func reload() -> Bool {
        let fresh = locations.lazy.compactMap(Self.load).first ?? UserDictionary()
        guard fresh != dictionary else { return false }
        dictionary = fresh
        return true
    }

    func update(_ change: (inout UserDictionary) -> Void) {
        change(&dictionary)
        save()
    }

    private func save() {
        guard let json = try? JSONEncoder().encode(dictionary) else { return }
        for url in locations {
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try json.write(to: url, options: .atomic)
                return
            } catch {
                continue  // no Full Access -> app group isn't writable, try the next one
            }
        }
    }

    private static func load(_ url: URL) -> UserDictionary? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(UserDictionary.self, from: data)
    }

    nonisolated static func defaultLocations() -> [URL] {
        var urls: [URL] = []
        if let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SharedSettings.appGroupID) {
            urls.append(group.appendingPathComponent("Dictionary").appendingPathComponent(fileName))
        }
        if let local = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            urls.append(local.appendingPathComponent(fileName))
        }
        return urls
    }
}
