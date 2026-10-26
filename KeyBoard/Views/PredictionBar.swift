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
            predictionButton(for: 0, highlighted: state.centerApplies)

            verticalDivider

            // Right suggestion (word2)
            predictionButton(for: 1)

            verticalDivider

            // Dictionary status button
            dictionaryButton.frame(width: 42)
        }
        .frame(height: 38)
        .padding(.horizontal, 4)
        .background(.clear)
    }

    @ViewBuilder
    private func predictionButton(for index: Int, highlighted: Bool = false) -> some View {
        let slot = state.proof.slots[index]

        Button(action: {
            state.pickSuggestion(slot)
        }) {
            Text(slot.label)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .font(ShavianText.containsShavian(slot.label) ? state.font.font(size: 17) : .system(size: 17))
                .foregroundColor(highlighted ? (colorScheme == .dark ? .black : .white) : (colorScheme == .dark ? .white : .black))
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(highlighted ? .blue : .clear)
                )
                .contentShape(Rectangle())  // the whole slot, not just the letters
        }
        .buttonStyle(.plain)
        .disabled(slot.text.isEmpty)
    }

    private var dictionaryButton: some View {
        Button(action: {
            state.handleDictButtonTap()
        }) {
            Image(dictButtonImageName)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Disable if no (shavian) word is typed
        .disabled(!ShavianText.isProofable(state.currentWord))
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
