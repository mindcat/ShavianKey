//
//  TeachBar.swift
//  KeyBoard
//
//  Replaces the prediction bar while the user types the Shavian spelling of an english word the
//  transliteration table didn't know (QWERTY bar "+"), or the english for a Shavian word in
//  ·𐑖𐑷 → abc ("+" there). ✓ or space saves it, × puts the word back.
//

import SwiftUI

struct TeachBar: View {
    let state: KeyboardState
    let word: String          // the word being given a spelling
    let toLatin: Bool         // the spelling being typed is english (word is Shavian)
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        HStack(spacing: 8) {
            Button(action: { toLatin ? state.cancelTeachingLatin() : state.cancelTeaching() }) {
                Image(colorScheme == .dark ? "dict.x.dark" : "dict.x")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(width: 42)

            Text("«\(word)»")
                .font(toLatin ? state.font.font(size: 18) : .system(size: 16, design: .monospaced))
                .foregroundColor(.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

            Image(systemName: "arrow.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.secondary.opacity(0.5))

            Text(state.currentWord)
                .font(toLatin ? .system(size: 17) : state.font.font(size: 18))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: { toLatin ? state.finishTeachingLatin() : state.finishTeaching() }) {
                Image(colorScheme == .dark ? "dict.check.dark" : "dict.check")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(width: 42)
            .disabled(toLatin ? state.currentWord.isEmpty : !ShavianText.isProofable(state.currentWord))
        }
        .frame(height: 38)
        .padding(.horizontal, 4)
    }
}
