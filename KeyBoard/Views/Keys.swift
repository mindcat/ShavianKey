//
//  Keys.swift
//  KeyBoard
//
//  One view per kind of key. KeyView just dispatches on KeySpec.Kind.
//

import SwiftUI

struct KeyView: View {
    let spec: KeySpec
    let state: KeyboardState

    var body: some View {
        switch spec.kind {
        case let .char(key, alt):
            CharKey(key: key, alternateKey: alt, holdOptions: spec.holdOptions, state: state)
        case .switcher:
            SwitchKey(state: state)
        case .shift:
            ShiftKey(state: state)
        case .space:
            SpaceKey(holdOptions: spec.holdOptions, state: state)
        case let .delete(cursorDrag):
            DeleteKey(cursorDrag: cursorDrag, state: state)
        }
    }
}

// MARK: - Button Styles

struct KeyBackground: View {
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(colorScheme == .dark ? Color.white.opacity(0.15) : Color.white)
            .shadow(color: colorScheme == .dark ? .clear : .black.opacity(0.08), radius: 0.5, y: 1)
    }
}

private struct KeyIcon: View {
    let systemName: String
    var size: CGFloat = 20
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size))
            .foregroundColor(colorScheme == .dark ? .white : .black)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .frame(height: 42)
            .background(KeyBackground())
    }
}

// MARK: - Character key

struct CharKey: View {
    let key: String
    let alternateKey: String?
    var holdOptions: [String]? = nil
    let state: KeyboardState
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        if let holdOptions {
            // inserts on release, holding pops the options instead
            label
                .background(KeyBackground())
                .contentShape(Rectangle())
                .modifier(HoldMenuGesture(
                    state: state,
                    open: { anchor in state.openCharacterMenu(holdOptions, anchor: anchor) },
                    onTap: { state.handleKeyTap(key, altKey: alternateKey) }
                ))
        } else {
            Button(action: {
                state.handleKeyTap(key, altKey: alternateKey)
            }) {
                label
            }
            .frame(maxHeight: .infinity)
            .background(KeyBackground())
        }
    }

    private var label: some View {
        Text(key)
            .font(ShavianText.containsShavian(key) ? state.font.font(size: 22) : .system(size: 20))
            .foregroundColor(colorScheme == .dark ? .white : .black)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Switch key

struct SwitchKey: View {
    let state: KeyboardState

    var body: some View {
        KeyIcon(systemName: "mount", size: 16)
            .modifier(HoldMenuGesture(
                state: state,
                open: { anchor in state.openModePicker(anchor: anchor) },
                onTap: { state.handleSwitchTap() }
            ))
    }
}

// MARK: - Space key

struct SpaceKey: View {
    var holdOptions: [String]? = nil  // qwerty: quick punctuation
    let state: KeyboardState
    @Environment(\.colorScheme) var colorScheme

    // ·𐑖𐑷 → abc says so on the space bar
    @ViewBuilder
    private var label: some View {
        if state.latinActive {
            Text("→ abc")
                .font(.system(size: 15))
                .foregroundColor(colorScheme == .dark ? .white.opacity(0.7) : .black.opacity(0.6))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .frame(height: 42)
                .background(KeyBackground())
        } else {
            KeyIcon(systemName: "space", size: 16)
        }
    }

    var body: some View {
        if let holdOptions {
            KeyIcon(systemName: "space", size: 16)
                .modifier(HoldMenuGesture(
                    state: state,
                    open: { anchor in state.openCharacterMenu(holdOptions, anchor: anchor) },
                    onTap: { state.spaceTapped() },
                    onSwipe: { state.handleSwipe($0) }
                ))
        } else {
            label
                .onTapGesture {
                    state.spaceTapped()
                }
                .gesture(
                    DragGesture(minimumDistance: 30)
                        .onEnded { value in
                            let translation = value.translation
                            if abs(translation.height) < 40 && abs(translation.width) > 50 {
                                state.handleSwipe(translation)
                            }
                        }
                )
        }
    }
}

// MARK: - Delete key

struct DeleteKey: View {
    let cursorDrag: Bool  // shavian/symbols delete slides the cursor, qwerty's doesn't (yet)
    let state: KeyboardState
    @State private var lastDragX: CGFloat? = nil

    var body: some View {
        KeyIcon(systemName: "delete.left")
            .onTapGesture {
                state.deleteTapped()
            }
            .onLongPressGesture(minimumDuration: 0.4, maximumDistance: 10, pressing: { isPressing in
                if !isPressing {
                    state.stopDeletingContinuously()
                    state.updateSuggestions()
                }
            }, perform: {
                state.startDeletingContinuously()
            })
            .gesture(cursorDrag ? cursorDragGesture : nil)
    }

    private var cursorDragGesture: some Gesture {
        DragGesture(minimumDistance: 15)
            .onChanged { value in
                let lastX = lastDragX ?? value.startLocation.x
                let xDiff = value.location.x - lastX
                let cursorMoveThreshold: CGFloat = 20

                // Move cursor left/right based on drag
                if abs(xDiff) > cursorMoveThreshold {
                    state.moveCursor(by: xDiff > 0 ? 1 : -1)
                    lastDragX = value.location.x
                } else if lastDragX == nil {
                    lastDragX = lastX
                }
            }
            .onEnded { _ in
                // reset state
                lastDragX = nil
            }
    }
}

// MARK: - Shift key

struct ShiftKey: View {
    let state: KeyboardState

    var body: some View {
        KeyIcon(systemName: iconName)
            .onTapGesture {
                state.shiftTapped()
            }
    }

    private var iconName: String {
        switch state.shift {
        case .off:    return "shift"
        case .once:   return "shift.fill"
        case .locked: return "capslock.fill"
        }
    }
}
