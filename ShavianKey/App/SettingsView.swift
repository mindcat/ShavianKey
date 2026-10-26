//
//  SettingsView.swift
//  ShavianKey
//
//  Keyboard settings (shared with the keyboard through the app group), font and dialect,
//  how to set the keyboard up, the user's icons, and credits.
//

import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(\.style) private var style
    @AppStorage(SharedSettings.Key.proofing, store: SharedSettings.defaults) private var proofing = true
    @AppStorage(SharedSettings.Key.transliteration, store: SharedSettings.defaults) private var transliteration = true
    @AppStorage(SharedSettings.Key.leftDelete, store: SharedSettings.defaults) private var leftDelete = true
    @AppStorage(SharedSettings.Key.dialect, store: SharedSettings.defaults) private var dialect: Dialect = .british
    @AppStorage(SharedSettings.Key.font, store: SharedSettings.defaults) private var font: ShavianFont = .default
    @AppStorage(SharedSettings.Key.learning, store: SharedSettings.defaults) private var learning = true
    @State private var learned = LearnedModel()
    @State private var confirmForget = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Form {
            Section(style("𐑒𐑰𐑚𐑹𐑛 𐑕𐑧𐑑𐑦𐑙𐑟", "Keyboard Settings")) {
                Toggle(style("𐑐𐑮𐑵𐑓𐑦𐑙 (·𐑖𐑱𐑝𐑾𐑯)", "Proofing (Shavian)"), isOn: $proofing)
                Toggle(style("𐑑𐑮𐑨𐑯𐑟𐑤𐑦𐑑𐑼𐑱𐑖𐑩𐑯 (QWERTY)", "Transliteration (QWERTY)"), isOn: $transliteration)
                Toggle(style("𐑛𐑦𐑤𐑰𐑑 𐑑 𐑞 𐑤𐑧𐑓𐑑 𐑝 𐑕𐑐𐑱𐑕", "Delete to the left of space"), isOn: $leftDelete)
            }

            Section {
                ForEach(ShavianFont.allCases, id: \.self) { option in
                    Button {
                        font = option
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(style(option.shavianName, option.englishName))
                                    .font(style.shavian ? option.font(size: 15) : .system(size: 15))
                                    .foregroundStyle(.secondary)
                                Text("·𐑖𐑱𐑝𐑾𐑯 𐑦𐑟 𐑩 𐑓𐑩𐑯𐑧𐑑𐑦𐑒 𐑨𐑤𐑓𐑩𐑚𐑧𐑑 𐑓 𐑦𐑙𐑜𐑤𐑦𐑖")
                                    .font(option.font(size: 22))
                                    .foregroundStyle(.primary)
                            }
                            Spacer()
                            if option == font {
                                Image(systemName: "checkmark").foregroundStyle(.tint)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text(style("𐑓𐑪𐑯𐑑", "Font"))
            } footer: {
                Text(style("𐑖𐑺𐑛 𐑚𐑲 𐑞 𐑒𐑰𐑚𐑹𐑛 𐑯 𐑞𐑦𐑕 𐑨𐑐.", "Shared by the keyboard and this app."))
            }

            Section {
                Picker(style("𐑛𐑲𐑩𐑤𐑧𐑒𐑑", "Dialect"), selection: $dialect) {
                    Text(style("𐑚𐑮𐑦𐑑𐑦𐑖 (⸰𐑮𐑮𐑐)", "British (RRP)")).tag(Dialect.british)
                    Text(style("𐑩𐑥𐑧𐑮𐑦𐑒𐑩𐑯", "American")).tag(Dialect.american)
                }
                .pickerStyle(.segmented)
            } header: {
                Text(style("𐑛𐑲𐑩𐑤𐑧𐑒𐑑", "Dialect"))
            } footer: {
                Text(style("𐑢𐑦𐑗 𐑕𐑐𐑧𐑤𐑦𐑙 𐑒𐑳𐑥𐑟 𐑓𐑻𐑕𐑑 𐑢𐑧𐑯 𐑞𐑺 𐑸 𐑑𐑵: 𐑭𐑓𐑑𐑼 / 𐑨𐑓𐑑𐑼, 𐑢𐑪𐑟 / 𐑢𐑳𐑟. 𐑚𐑴𐑔 𐑸 𐑷𐑤𐑢𐑱𐑟 𐑩𐑒𐑕𐑧𐑐𐑑𐑩𐑛.",
                           "Which spelling comes first when there are two: 𐑭𐑓𐑑𐑼 / 𐑨𐑓𐑑𐑼, 𐑢𐑪𐑟 / 𐑢𐑳𐑟. Both are always accepted."))
            }

            learningSection

            setup

            Section(style("𐑘𐑹 𐑲𐑒𐑪𐑯𐑟", "Your icons")) {
                IconShowcase()
            }

            Section(style("𐑒𐑮𐑧𐑛𐑦𐑑𐑕 𐑯 𐑤𐑲𐑕𐑩𐑯𐑕𐑩𐑟", "Credits and licences")) {
                ForEach(Credit.all) { credit in
                    NavigationLink {
                        LicenceView(credit: credit)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(credit.name).font(.system(size: 17))
                            Text(style(credit.shavianRole, credit.role)).font(style.body(14)).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle(style("𐑕𐑧𐑑𐑦𐑙𐑟", "Settings"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { learned = LearnedStore().value }
        .onChange(of: scenePhase) {
            if scenePhase == .active { learned = LearnedStore().value }
        }
    }

    // MARK: - Learning

    private var learningSection: some View {
        Section {
            Toggle(style("𐑤𐑻𐑯 𐑓𐑮𐑪𐑥 𐑥𐑲 𐑑𐑲𐑐𐑦𐑙", "Learn from my typing"), isOn: $learning)
            Text(style("\(learned.words.count) 𐑢𐑻𐑛𐑟, \(learned.pairCount) 𐑢𐑻𐑛 𐑐𐑺𐑟",
                       "\(learned.words.count) words, \(learned.pairCount) word pairs"))
                .foregroundStyle(.secondary)
            Button(style("𐑓𐑼𐑜𐑧𐑑 𐑢𐑪𐑑𐑕 𐑤𐑻𐑯𐑑", "Forget what's learned"), role: .destructive) {
                confirmForget = true
            }
            .disabled(learned.isEmpty)
            .confirmationDialog(style("𐑓𐑼𐑜𐑧𐑑 𐑢𐑪𐑑𐑕 𐑤𐑻𐑯𐑑?", "Forget what's learned?"), isPresented: $confirmForget, titleVisibility: .visible) {
                Button(style("𐑓𐑼𐑜𐑧𐑑", "Forget"), role: .destructive) {
                    let store = LearnedStore()
                    store.update { $0 = LearnedModel() }
                    learned = store.value
                }
            }
        } header: {
            Text(style("𐑤𐑻𐑯𐑦𐑙", "Learning"))
        } footer: {
            Text(style("𐑞 𐑒𐑰𐑚𐑹𐑛 𐑮𐑦𐑥𐑧𐑥𐑚𐑼𐑟 𐑞 𐑢𐑻𐑛𐑟 𐑿 𐑿𐑟 𐑯 𐑢𐑦𐑗 𐑒𐑳𐑥 𐑑𐑩𐑜𐑧𐑞𐑼, 𐑪𐑯 𐑞𐑦𐑕 𐑓𐑴𐑯 𐑴𐑯𐑤𐑦. 𐑢𐑦𐑞𐑬𐑑 𐑓𐑫𐑤 𐑨𐑒𐑕𐑧𐑕 𐑞𐑦𐑕 𐑨𐑐 𐑒𐑭𐑯𐑑 𐑕𐑰 𐑹 𐑒𐑤𐑽 𐑦𐑑.",
                       "The keyboard remembers the words you use and which go together, on this phone only. Without Full Access this app can't see or clear it."))
        }
    }

    // MARK: - Setup

    private var setup: some View {
        Section {
            // iOS's own labels stay in English: that's what the Settings app shows
            step(1, style("𐑴𐑐𐑩𐑯 Settings → General → Keyboard → Keyboards", "Open Settings → General → Keyboard → Keyboards"))
            step(2, style("Add New Keyboard…, 𐑞𐑧𐑯 ·𐑖𐑱𐑝𐑾𐑯𐑒𐑰", "Add New Keyboard…, then ·𐑖𐑱𐑝𐑾𐑯𐑒𐑰"))
            step(3, style("𐑑𐑨𐑐 ·𐑖𐑱𐑝𐑾𐑯𐑒𐑰 𐑯 𐑑𐑻𐑯 𐑪𐑯 Allow Full Access", "Tap ·𐑖𐑱𐑝𐑾𐑯𐑒𐑰 and turn on Allow Full Access"))
            Button(style("𐑴𐑐𐑩𐑯 𐑕𐑧𐑑𐑦𐑙𐑟", "Open Settings")) {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
        } header: {
            Text(style("𐑕𐑧𐑑 𐑳𐑐 𐑞 𐑒𐑰𐑚𐑹𐑛", "Set up the keyboard"))
        } footer: {
            Text(style("𐑢𐑲 𐑓𐑫𐑤 𐑨𐑒𐑕𐑧𐑕? 𐑦𐑑 𐑤𐑧𐑑𐑕 𐑞 𐑒𐑰𐑚𐑹𐑛 𐑖𐑺 𐑘𐑹 𐑢𐑻𐑛𐑟 𐑯 𐑞𐑰𐑟 𐑕𐑧𐑑𐑦𐑙𐑟 𐑢𐑦𐑞 𐑞𐑦𐑕 𐑨𐑐, 𐑯 𐑐𐑤𐑱 𐑣𐑨𐑐𐑑𐑦𐑒𐑕. 𐑞 𐑒𐑰𐑚𐑹𐑛 𐑣𐑨𐑟 𐑯𐑴 𐑯𐑧𐑑𐑢𐑻𐑒 𐑒𐑴𐑛 𐑯 𐑯𐑧𐑝𐑼 𐑕𐑧𐑯𐑛𐑟 𐑧𐑯𐑦𐑔𐑦𐑙 𐑧𐑯𐑦𐑢𐑺.",
                       "Why Full Access? It lets the keyboard share your words and these settings with this app, and play haptics. The keyboard has no network code and never sends anything anywhere."))
        }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(n)").font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
            Text(text)
        }
    }
}

// MARK: - Icons

// every icon the user drew, in both appearances, whatever the phone's mode is
struct IconShowcase: View {
    private let names = ["translate", "dict.plus", "dict.check", "dict.x"]

    var body: some View {
        VStack(spacing: 8) {
            row(dark: false)
            row(dark: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }

    private func row(dark: Bool) -> some View {
        HStack(spacing: 28) {
            ForEach(names, id: \.self) { name in
                Image(dark ? "\(name).dark" : name)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 10).fill(dark ? Color.black : Color.white))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.quaternary))
    }
}

// MARK: - Credits

struct Credit: Identifiable {
    let name: String
    let role: String
    let shavianRole: String
    let licenceFile: String  // resource name in the app or keyboard bundle
    var id: String { name }

    static let all = [
        Credit(name: "ReadLex", role: "Shavian dictionary data (MIT)",
               shavianRole: "·𐑖𐑱𐑝𐑾𐑯 𐑛𐑦𐑒𐑖𐑩𐑯𐑼𐑦 𐑛𐑱𐑑𐑩", licenceFile: "ReadLex-LICENSE.txt"),
        Credit(name: "shaw-spell", role: "About 2,700 more words, used with the author's permission",
               shavianRole: "𐑩𐑚𐑬𐑑 2,700 𐑥𐑹 𐑢𐑻𐑛𐑟", licenceFile: "shaw-spell-NOTICE.txt"),
        Credit(name: "Tatoeba", role: "Sentences behind next-word predictions (CC BY 2.0 FR)",
               shavianRole: "𐑕𐑧𐑯𐑑𐑩𐑯𐑕𐑩𐑟 𐑚𐑦𐑣𐑲𐑯𐑛 𐑯𐑧𐑒𐑕𐑑-𐑢𐑻𐑛 𐑐𐑮𐑦𐑛𐑦𐑒𐑖𐑩𐑯𐑟", licenceFile: "Tatoeba-LICENSE.txt"),
        Credit(name: "wikipedia-word-frequency", role: "Word frequencies from Wikipedia (MIT)",
               shavianRole: "𐑢𐑻𐑛 𐑓𐑮𐑰𐑒𐑢𐑩𐑯𐑕𐑦𐑟 𐑓𐑮𐑪𐑥 ·𐑢𐑦𐑒𐑦𐑐𐑰𐑛𐑾", licenceFile: "enwiki-LICENSE.txt"),
        Credit(name: "Inter Alia", role: "Font (SIL OFL 1.1)", shavianRole: "𐑓𐑪𐑯𐑑", licenceFile: "InterAlia-OFL.txt"),
        Credit(name: "Doolittle Garamond", role: "Font (SIL OFL 1.1)", shavianRole: "𐑓𐑪𐑯𐑑", licenceFile: "DoolittleGaramond-OFL.txt"),
        Credit(name: "Ormin", role: "Font (SIL OFL 1.1)", shavianRole: "𐑓𐑪𐑯𐑑", licenceFile: "Ormin-OFL.txt"),
    ]

    var text: String {
        let name = (licenceFile as NSString).deletingPathExtension, ext = (licenceFile as NSString).pathExtension
        let url = Bundle.main.url(forResource: name, withExtension: ext)
            ?? Bundle.main.builtInPlugInsURL?.appendingPathComponent("KeyBoard.appex/\(licenceFile)")
        return url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? role
    }
}

struct LicenceView: View {
    let credit: Credit

    var body: some View {
        ScrollView {
            Text(credit.text)
                .font(.system(size: 13, design: .monospaced))
                .textSelection(.enabled)
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle(credit.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}
