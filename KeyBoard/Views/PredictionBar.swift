//
//  PredictionBar.swift
//  KeyBoard
//
//  3 part bar like the native autocorrect row, plus the dictionary status button on the right.
//

import SwiftUI

struct PredictionBar: View {
    let state: KeyboardState
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        HStack(spacing: 0) {
            // Left suggestion (word3)
            predictionButton(for: 2)

            verticalDivider

            // Center suggestion (word1 - autocorrect)
            predictionButton(for: 0, highlighted: state.predictionFlags.first ?? false)

            verticalDivider

            // Right suggestion (word2)
            predictionButton(for: 1)

            verticalDivider

            // Dictionary status button
            dictionaryButton.frame(minWidth: 42)
        }
        .frame(height: 38)
        .padding(.horizontal, 4)
        .background(.clear)
    }

    @ViewBuilder
    private func predictionButton(for index: Int, highlighted: Bool = false) -> some View {
        let text = (state.predictions.count > index) ? state.predictions[index] : ""

        Button(action: {
            guard !text.isEmpty else { return }
            state.replaceCurrentWord(with: text, addSpace: true)
        }) {
            Text(text)
                .font(.system(size: 16))
                .foregroundColor(highlighted ? (colorScheme == .dark ? .black : .white) : (colorScheme == .dark ? .white : .black))
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(highlighted ? .blue : .clear)
                )
        }
        .buttonStyle(.plain)
        .disabled(text.isEmpty)
    }

    private var dictionaryButton: some View {
        Button(action: {
            state.handleDictButtonTap()
        }) {
            Image(dictButtonImageName)
                .frame(maxHeight: .infinity)
        }
        .buttonStyle(.plain)
        // Disable if no word is typed
        .disabled(state.currentWord.isEmpty)
    }

    private var dictButtonImageName: String {
        switch state.dictButtonState {
        case .plus:
            return colorScheme == .dark ? "dict.plus.dark" : "dict.plus"
        case .checked:
            return colorScheme == .dark ? "dict.check.dark" : "dict.check"
        case .pendingDelete:
            return colorScheme == .dark ? "dict.x.dark" : "dict.x"
        }
    }

    private var verticalDivider: some View {
        Divider()
            .frame(width: 1, height: 20)
            .background(colorScheme == .dark ? .white.opacity(0.2) : .black.opacity(0.2))
    }
}
