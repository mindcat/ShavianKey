//
//  AppStyle.swift
//  ShavianKey
//
//  The two things every screen needs: which language the UI is in (the toolbar toggle) and which
//  Shavian font to draw with. Passed down the environment from ContentView.
//

import SwiftUI
import UIKit

struct AppStyle {
    var shavian = true
    var font: ShavianFont = .default

    // pick the label for the current UI language
    func callAsFunction(_ shavian: String, _ english: String) -> String {
        self.shavian ? shavian : english
    }

    // body text: the Shavian font in Shavian mode, the system font in English
    func body(_ size: CGFloat = 17) -> Font {
        shavian ? font.font(size: size) : .system(size: size)
    }

    // for text that's Shavian whatever the UI language (words, conversions, samples)
    func shavianText(_ size: CGFloat = 17, italic: Bool = false) -> Font {
        font.font(size: size, italic: italic)
    }

    // navigation titles are UIKit, so they don't see SwiftUI's .font
    @MainActor func applyNavigationBarFonts() {
        let appearance = UINavigationBarAppearance()
        appearance.configureWithDefaultBackground()
        if shavian {
            let size = font.scale
            if let large = UIFont(name: font.postScriptName, size: 34 * size) {
                appearance.largeTitleTextAttributes = [.font: large]
            }
            if let inline = UIFont(name: font.postScriptName, size: 17 * size) {
                appearance.titleTextAttributes = [.font: inline]
            }
        }
        UINavigationBar.appearance().standardAppearance = appearance
        UINavigationBar.appearance().scrollEdgeAppearance = appearance
        UINavigationBar.appearance().compactAppearance = appearance
    }
}

private struct AppStyleKey: EnvironmentKey {
    static let defaultValue = AppStyle()
}

extension EnvironmentValues {
    var style: AppStyle {
        get { self[AppStyleKey.self] }
        set { self[AppStyleKey.self] = newValue }
    }
}

// the user's toolbar icon: flips every screen between Shavian and English
struct LanguageToggle: ToolbarContent {
    @Binding var shavian: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                shavian.toggle()
            } label: {
                Image(colorScheme == .dark ? "translate.dark" : "translate")
            }
            .accessibilityLabel(shavian ? "Switch to English" : "Switch to Shavian")
        }
    }
}

// the user's icons, light or dark to match
struct AppIcon: View {
    let name: String  // "dict.plus", "dict.check", "dict.x", "translate"
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Image(colorScheme == .dark ? "\(name).dark" : name)
    }
}
