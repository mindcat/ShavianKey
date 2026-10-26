//
//  DictionaryView.swift
//  ShavianKey
//
//  Look words up (Shavian or English), and manage the user's own edits: words they added,
//  bundled words they deleted, and spellings they taught on the QWERTY bar. Same userdict.json
//  the keyboard writes; they only meet when the keyboard has Full Access.
//

import SwiftUI

struct DictionaryView: View {
    let dictionary: AppDictionary
    @Environment(\.style) private var style
    @State private var query = ""
    @State private var newWord = ""

    var body: some View {
        List {
            if query.isEmpty {
                ownWords
            } else {
                results
            }
        }
        .searchable(text: $query, prompt: style("𐑕𐑻𐑗 𐑦𐑯 ·𐑖𐑱𐑝𐑾𐑯 𐑹 𐑦𐑙𐑜𐑤𐑦𐑖", "Search in Shavian or English"))
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .navigationTitle(style("𐑛𐑦𐑒𐑖𐑩𐑯𐑼𐑦", "Dictionary"))
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Search

    private struct Result: Identifiable {
        let word: String
        let english: [String]
        let score: Int?  // nil: not a word (deleted or unknown)
        var id: String { word }
    }

    private var searchResults: [Result] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let words: [String]
        if ShavianText.containsShavian(q) {
            words = dictionary.vocabulary.completions(of: q, limit: 40).map(\.word)
        } else {
            words = dictionary.transliteration.options(for: q, sentenceStart: true)
        }
        return words.map { Result(word: $0, english: dictionary.english(for: $0), score: dictionary.vocabulary.score(of: $0)) }
    }

    @ViewBuilder
    private var results: some View {
        let results = searchResults
        Section(style("𐑮𐑦𐑟𐑳𐑤𐑑𐑕", "Results")) {
            if results.isEmpty {
                Text(style("𐑯𐑪𐑑 𐑓𐑬𐑯𐑛", "Not found")).foregroundStyle(.secondary)
            }
            ForEach(results) { r in
                row(r.word, detail: r.english.prefix(4).joined(separator: ", "), score: r.score)
                    .swipeActions {
                        if r.score != nil {
                            Button(style("𐑛𐑦𐑤𐑰𐑑", "Delete"), role: .destructive) {
                                dictionary.edit { $0.remove(r.word) }
                            }
                        }
                    }
            }
        }
        // a Shavian query that isn't a word yet can be added straight from here
        let q = ShavianText.normalize(query.trimmingCharacters(in: .whitespaces))
        if ShavianText.isProofable(q) && !dictionary.vocabulary.contains(q) {
            Section {
                Button {
                    dictionary.edit { $0.add(q) }
                } label: {
                    HStack {
                        AppIcon(name: "dict.plus")
                        Text(q).font(style.shavianText(20))
                    }
                }
            }
        }
    }

    // MARK: - The user's edits

    @ViewBuilder
    private var ownWords: some View {
        Section {
            HStack {
                TextField(style("𐑨𐑛 𐑩 𐑢𐑻𐑛", "Add a word"), text: $newWord)
                    .font(style.shavianText(20))
                    .onSubmit(addNewWord)
                Button(action: addNewWord) {
                    AppIcon(name: "dict.plus")
                }
                .buttonStyle(.plain)
                .disabled(!ShavianText.isProofable(ShavianText.normalize(newWord)))
            }
        } footer: {
            Text(style("𐑢𐑦𐑞𐑬𐑑 𐑓𐑫𐑤 𐑨𐑒𐑕𐑧𐑕 𐑞 𐑒𐑰𐑚𐑹𐑛 𐑒𐑰𐑐𐑕 𐑦𐑑𐑕 𐑴𐑯 𐑢𐑻𐑛 𐑤𐑦𐑕𐑑, 𐑕𐑴 𐑗𐑱𐑯𐑡𐑩𐑟 𐑥𐑱𐑛 𐑣𐑽 𐑢𐑴𐑯𐑑 𐑮𐑰𐑗 𐑦𐑑.",
                       "Without Full Access the keyboard keeps its own word list, so changes made here won't reach it."))
        }

        Section(style("𐑢𐑻𐑛𐑟 𐑿 𐑨𐑛𐑩𐑛", "Words you added")) {
            let added = dictionary.user.added.keys.sorted()
            if added.isEmpty {
                Text(style("𐑯𐑴 𐑢𐑻𐑛𐑟 𐑘𐑧𐑑", "No words yet")).foregroundStyle(.secondary)
            }
            ForEach(added, id: \.self) { word in
                row(word, detail: dictionary.english(for: word).joined(separator: ", "), score: nil, icon: "dict.check")
                    .swipeActions {
                        Button(style("𐑛𐑦𐑤𐑰𐑑", "Delete"), role: .destructive) {
                            dictionary.edit { $0.remove(word) }
                        }
                    }
            }
        }

        let taught = dictionary.user.transliterations.sorted { $0.key < $1.key }
        if !taught.isEmpty {
            Section(style("𐑕𐑐𐑧𐑤𐑦𐑙𐑟 𐑿 𐑑𐑷𐑑", "Spellings you taught")) {
                ForEach(taught, id: \.key) { english, spellings in
                    HStack {
                        Text(english)
                        Spacer()
                        Text(spellings.joined(separator: ", ")).font(style.shavianText(20))
                    }
                    .swipeActions {
                        Button(style("𐑛𐑦𐑤𐑰𐑑", "Delete"), role: .destructive) {
                            dictionary.edit { $0.transliterations[english] = nil }
                        }
                    }
                }
            }
        }

        let removed = dictionary.user.removed.sorted()
        if !removed.isEmpty {
            Section(style("𐑢𐑻𐑛𐑟 𐑿 𐑛𐑦𐑤𐑰𐑑𐑩𐑛", "Words you deleted")) {
                ForEach(removed, id: \.self) { word in
                    row(word, detail: dictionary.english(for: word).prefix(3).joined(separator: ", "), score: nil, icon: "dict.x")
                        .swipeActions {
                            Button(style("𐑮𐑦𐑕𐑑𐑹", "Restore")) {
                                dictionary.edit { $0.add(word) }
                            }
                            .tint(.blue)
                        }
                }
            }
        }
    }

    private func addNewWord() {
        let word = ShavianText.normalize(newWord.trimmingCharacters(in: .whitespaces))
        guard ShavianText.isProofable(word) else { return }
        dictionary.edit { $0.add(word) }
        newWord = ""
    }

    private func row(_ word: String, detail: String, score: Int?, icon: String? = nil) -> some View {
        HStack(spacing: 10) {
            if let icon {
                AppIcon(name: icon)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(word).font(style.shavianText(22))
                if !detail.isEmpty {
                    Text(detail).font(.system(size: 14)).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let score {
                // how common: a short bar instead of the raw 1-255 score
                Capsule()
                    .fill(.tint.opacity(0.6))
                    .frame(width: CGFloat(score) / 255 * 40, height: 4)
                    .accessibilityLabel("\(score)")
            }
        }
    }
}
