//
//  ContentView.swift
//  ShavianKey
//
//  Created by koteczek on 10/22/25.
//
//  Four tabs: Type (practice), Convert, Dictionary, Settings. The language toggle at the top
//  right of every tab switches the whole app between Shavian and English.
//

import SwiftUI

struct ContentView: View {
    @AppStorage("display_shavian") private var shavian = true  // app only, not shared with the keyboard
    @AppStorage(SharedSettings.Key.font, store: SharedSettings.defaults) private var font: ShavianFont = .default
    @AppStorage(SharedSettings.Key.dialect, store: SharedSettings.defaults) private var dialect: Dialect = .british
    @AppStorage("tab") private var selectedTab = 0  // reopen where the user left off
    @State private var dictionary = AppDictionary()
    @Environment(\.scenePhase) private var scenePhase

    private var style: AppStyle { AppStyle(shavian: shavian, font: font) }

    var body: some View {
        TabView(selection: $selectedTab) {
            Tab(value: 0) {
                tab { TypeView() }
            } label: {
                Label(style("𐑑𐑲𐑐", "Type"), systemImage: "keyboard")
            }

            Tab(value: 1) {
                tab { ConvertView(dictionary: dictionary) }
            } label: {
                Label { Text(style("𐑒𐑩𐑯𐑝𐑻𐑑", "Convert")) } icon: { AppIcon(name: "translate") }
            }

            Tab(value: 2) {
                tab { DictionaryView(dictionary: dictionary) }
            } label: {
                Label { Text(style("𐑛𐑦𐑒𐑖𐑩𐑯𐑼𐑦", "Dictionary")) } icon: { AppIcon(name: "dict.check") }
            }

            Tab(value: 3) {
                tab { SettingsView() }
            } label: {
                Label(style("𐑕𐑧𐑑𐑦𐑙𐑟", "Settings"), systemImage: "gearshape")
            }
        }
        .environment(\.style, style)
        .onAppear { style.applyNavigationBarFonts() }
        .onChange(of: shavian) { style.applyNavigationBarFonts() }
        .onChange(of: font) { style.applyNavigationBarFonts() }
        .onChange(of: dialect) { dictionary.setDialect(dialect) }
        .onChange(of: scenePhase) {
            if scenePhase == .active { dictionary.reload() }
        }
    }

    // every tab gets its own navigation stack, the shared font and the language toggle.
    // .id() rebuilds the stack when the font changes so the UIKit title picks it up
    private func tab<V: View>(@ViewBuilder _ content: () -> V) -> some View {
        NavigationStack {
            content()
                .toolbar { LanguageToggle(shavian: $shavian) }
        }
        .font(style.body())
        .id("\(shavian)-\(font.rawValue)")
    }
}

#Preview {
    ContentView()
}
