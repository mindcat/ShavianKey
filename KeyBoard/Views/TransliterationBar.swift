//
//  TransliterationBar.swift
//  KeyBoard
//
//  Shown above QWERTY: «english word» -> shavian options.
//

import SwiftUI

struct TransliterationBar: View {
    @Bindable var state: KeyboardState
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        HStack(spacing: 8) {
            // Autotranslate Icon Button
            Button(action: {
                state.autoTranslate.toggle()
                Haptics.play(.light)
            }) {
                Image(colorScheme == .dark ? "translate.dark" : "translate")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 22, height: 22)
                    .padding(6)
                    .background(
                        // "Liquid glass" glow effect
                        Circle()
                            .fill(Color.blue.opacity(state.autoTranslate ? 0.3 : 0.0))
                            .animation(.easeInOut, value: state.autoTranslate)
                    )
            }
            .buttonStyle(.plain)

            // Current Word Display
            Text("«\(state.currentWord)»")
                .font(.system(size: 16, design: .monospaced))
                .foregroundColor(.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

            // Arrow Separator
            Image(systemName: "arrow.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.secondary.opacity(0.5))

            // Scrollable Transliteration Buttons
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(state.transliterations, id: \.self) { shavianWord in
                        Button(action: {
                            state.replaceCurrentWord(with: shavianWord, addSpace: true)
                            Haptics.play(.light)
                        }) {
                            Text(shavianWord)
                                .font(.custom("InterAlia-Regular", size: 18))
                                .foregroundColor(colorScheme == .dark ? .white : .black)
                                .padding(.horizontal, 8)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .frame(height: 38)
        .padding(.horizontal, 4)
    }
}
