//
//  ModePicker.swift
//  KeyBoard
//
//  Popup shown while the switch key is held. The finger never leaves the switch key's drag
//  gesture, so this view only draws + reports where its "buttons" are (textview plus drag gesture
//  is nightmarish, hate that it works).
//

import SwiftUI

struct ModePickerOverlay: View {
    let state: KeyboardState
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        GeometryReader { _ in
            VStack(spacing: 6) {
                ForEach(PickerMode.allCases, id: \.self) { mode in
                    Text(mode.displayName)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(colorScheme == .dark ? .white : .black)
                        .frame(width: 70, height: 32)
                        .background(
                            // current selection (is your finger on this "button")
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(state.highlightedMode == mode ? Color.blue : Color.clear)
                                .background(.ultraThinMaterial)
                        )
                        .cornerRadius(5)
                        .background(
                            GeometryReader { btnGeo in
                                Color.clear
                                    .onAppear {
                                        state.pickerButtonFrames[mode] = btnGeo.frame(in: .global)
                                    }
                                    .onChange(of: btnGeo.frame(in: .global)) { _, newFrame in
                                        state.pickerButtonFrames[mode] = newFrame
                                    }
                            }
                        )
                }
            }
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
            )
            .position(x: 55, y: 75)
        }
        .transition(.scale.combined(with: .opacity))
    }
}
