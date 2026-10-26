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
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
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

            if state.transliterations.isEmpty && !state.currentWord.isEmpty {
                // not in the dictionary: "+" lets the user type the Shavian spelling themselves
                Button(action: { state.startTeaching() }) {
                    Image(colorScheme == .dark ? "dict.plus.dark" : "dict.plus")
                        .frame(minWidth: 42, maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer(minLength: 0)
            } else {
                options
            }
        }
        .frame(height: 38)
        .padding(.horizontal, 4)
    }

    // Scrollable Transliteration Buttons. with auto-transliterate on, the first one is what space
    // will insert, so it's highlighted like the prediction bar's autocorrect
    private var options: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(Array(state.transliterations.enumerated()), id: \.element) { i, shavianWord in
                    let highlighted = i == 0 && state.autoTranslate
                    Button(action: {
                        state.pickTransliteration(shavianWord)
                        Haptics.play(.light)
                    }) {
                        Text(shavianWord)
                            .font(state.font.font(size: 18))
                            .foregroundColor(highlighted != (colorScheme == .dark) ? .white : .black)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(highlighted ? .blue : .clear)
                            )
                            .frame(maxHeight: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}
