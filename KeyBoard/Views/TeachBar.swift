//
//  TeachBar.swift
//  KeyBoard
//
//  Replaces the prediction bar while the user types the Shavian spelling of an english word the
//  transliteration table didn't know (QWERTY bar "+"). ✓ or space saves it, × puts the english back.
//

import SwiftUI

struct TeachBar: View {
    let state: KeyboardState
    let english: String
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        HStack(spacing: 8) {
            Button(action: { state.cancelTeaching() }) {
                Image(colorScheme == .dark ? "dict.x.dark" : "dict.x")
                    .frame(maxHeight: .infinity)
            }
            .buttonStyle(.plain)
            .frame(minWidth: 42)

            Text("«\(english)»")
                .font(.system(size: 16, design: .monospaced))
                .foregroundColor(.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

            Image(systemName: "arrow.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.secondary.opacity(0.5))

            Text(state.currentWord)
                .font(state.font.font(size: 18))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: { state.finishTeaching() }) {
                Image(colorScheme == .dark ? "dict.check.dark" : "dict.check")
                    .frame(maxHeight: .infinity)
            }
            .buttonStyle(.plain)
            .frame(minWidth: 42)
            .disabled(!ShavianText.isProofable(state.currentWord))
        }
        .frame(height: 38)
        .padding(.horizontal, 4)
    }
}
