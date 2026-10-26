//
//  KeyboardView.swift
//  KeyBoard
//

import SwiftUI

struct KeyboardView: View {
    let state: KeyboardState
    // the rows' natural height, for the controller's height constraint
    var onHeight: (CGFloat) -> Void = { _ in }

    // BIG UI DECISIONS CONTROLLED WITH SHARED SETTINGS
    @AppStorage(SharedSettings.Key.proofing, store: SharedSettings.defaults) var proofing: Bool = true
    @AppStorage(SharedSettings.Key.transliteration, store: SharedSettings.defaults) var transliteration: Bool = true
    @AppStorage(SharedSettings.Key.leftDelete, store: SharedSettings.defaults) var left_delete: Bool = true

    // key width
    @State private var hz_padding: CGFloat = 6
    @State private var top_padding: CGFloat = 4  // with the bar, ~48pt to the first row, like Apple's ~50
    @State private var spacing: CGFloat = 4
    @State private var keyWidth1x: CGFloat = 10
    @State private var keyWidth2x: CGFloat = 10

    var body: some View {
        ZStack {
            keyboardLayout
                .padding(.horizontal, hz_padding)
                .padding(.top, top_padding)
                .frame(maxWidth: .infinity)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeight($0) }
                .background(
                    GeometryReader { geo in
                        Color.clear
                            .onAppear {
                                updateKeyWidths(for: geo.size.width)
                            }
                            .onChange(of: geo.size.width) { _, newWidth in
                                updateKeyWidths(for: newWidth)
                            }
                    }
                )

            if let menu = state.holdMenu {
                HoldMenuOverlay(state: state, menu: menu)
                    .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .coordinateSpace(.named(KeyboardState.coordinateSpace))
    }

    private var keyboardLayout: some View {
        VStack(spacing: 6) {
            if state.currentMode == .qwerty {
                if let shavian = state.teachingLatin {
                    TeachBar(state: state, word: shavian, toLatin: true)
                } else if transliteration {
                    TransliterationBar(state: state)
                }
            } else if let english = state.teaching {
                TeachBar(state: state, word: english, toLatin: false)
            } else if proofing {
                PredictionBar(state: state)
            }

            ForEach(Array(Keymap.rows(for: state.currentMode, leftDelete: left_delete, shifted: state.shift != .off).enumerated()), id: \.offset) { _, row in
                HStack(spacing: spacing) {
                    ForEach(row, id: \.self) { spec in
                        KeyView(spec: spec, state: state)
                            .frame(width: spec.width == .double ? keyWidth2x : keyWidth1x)
                    }
                }
                .frame(height: 42)
            }
        }
    }

    private func updateKeyWidths(for width: CGFloat) {
        guard width > 0 else { return }

        let widthFrame = width - (hz_padding * 2) // 375 for 12mini, 402 for 17... ANNOYING
        let cellNumber = 10
        let spacers = spacing * CGFloat((cellNumber - 1))
        let keyTotalWidth = widthFrame - spacers

        let cellWidth: CGFloat = keyTotalWidth / CGFloat(cellNumber)
        self.keyWidth1x = cellWidth
        self.keyWidth2x = (cellWidth * 2) + spacing
    }
}
