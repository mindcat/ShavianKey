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
            CharKey(key: key, alternateKey: alt, state: state)
        case .switcher:
            SwitchKey(state: state)
        case .shift:
            ShiftKey()
        case .space:
            SpaceKey(state: state)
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
    let state: KeyboardState
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        Button(action: {
            state.handleKeyTap(key, altKey: alternateKey)
        }) {
            Text(key)
                .font(key.count == 1 && key.first?.isLetter == true ? .custom("InterAlia-Regular", size: 22) : .system(size: 20)) // not positive interalia is actually being used honestly
                .foregroundColor(colorScheme == .dark ? .white : .black)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxHeight: .infinity)
        .background(KeyBackground())
    }
}

// MARK: - Switch key

// DOESN"T WORK ON INIT SOMETIMES NEED TO DEBUG
struct SwitchKey: View {
    let state: KeyboardState
    @State private var gestureStarted = false
    @State private var longPressTimer: Timer? = nil

    var body: some View {
        KeyIcon(systemName: "mount", size: 16)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { value in
                        if !gestureStarted {
                            gestureStarted = true
                            longPressTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { _ in
                                MainActor.assumeIsolated { state.showModePicker() }
                            }
                        }
                        state.modePickerDragged(to: value.location)
                    }
                    .onEnded { value in
                        longPressTimer?.invalidate()
                        longPressTimer = nil
                        gestureStarted = false

                        let pickerWasOpen = state.dismissModePicker()
                        if !pickerWasOpen && hypot(value.translation.width, value.translation.height) < 10 {
                            state.handleSwitchTap()
                        }
                    }
            )
    }
}

// MARK: - Space key

struct SpaceKey: View {
    let state: KeyboardState

    var body: some View {
        KeyIcon(systemName: "space", size: 16)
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
    var body: some View {
        // does nothing yet (P2)
        KeyIcon(systemName: "shift")
    }
}
