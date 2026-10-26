//
//  HoldMenu.swift
//  KeyBoard
//
//  Popups shown while a key is held (mode picker on the switch key, punctuation on · and the
//  qwerty space). The finger never leaves the key's drag gesture, so the overlay only draws +
//  reports where its "buttons" are (textview plus drag gesture is nightmarish, hate that it works).
//

import SwiftUI

// MARK: - Gesture

// tap / hold-to-open-menu / (optional) horizontal swipe, all on one drag gesture
struct HoldMenuGesture: ViewModifier {
    let state: KeyboardState
    let open: (_ anchor: CGRect) -> Void
    let onTap: () -> Void
    var onSwipe: ((CGSize) -> Void)? = nil

    @State private var frame: CGRect = .zero
    @State private var started = false
    @State private var timer: Timer? = nil

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(KeyboardState.coordinateSpace)) } action: { frame = $0 }
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named(KeyboardState.coordinateSpace))
                    .onChanged { value in
                        if !started {
                            started = true
                            timer = Timer.scheduledTimer(withTimeInterval: Timing.holdMenu, repeats: false) { _ in
                                MainActor.assumeIsolated { open(frame) }
                            }
                        }

                        if state.holdMenu != nil {
                            state.holdMenuDragged(to: value.location)
                        } else if onSwipe != nil && abs(value.translation.width) > 20 {
                            // heading for a swipe, don't pop the menu
                            timer?.invalidate()
                        }
                    }
                    .onEnded { value in
                        timer?.invalidate()
                        timer = nil
                        started = false

                        if state.closeHoldMenu() { return }

                        let t = value.translation
                        if let onSwipe, abs(t.height) < 40 && abs(t.width) > 50 {
                            onSwipe(t)
                        } else if hypot(t.width, t.height) < 10 {
                            onTap()
                        }
                    }
            )
    }
}

// MARK: - Overlay

struct HoldMenuOverlay: View {
    let state: KeyboardState
    let menu: KeyboardState.HoldMenu
    @Environment(\.colorScheme) var colorScheme

    private let gap: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            let size = menuSize
            let origin = menuOrigin(size: size, in: geo.size)

            items
                .frame(width: size.width, height: size.height)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
                )
                .position(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
        }
        .transition(.scale.combined(with: .opacity))
    }

    // MARK: Items

    @ViewBuilder
    private var items: some View {
        switch menu.layout {
        case .column:
            VStack(spacing: 6) {
                ForEach(menu.labels.indices, id: \.self) { i in
                    item(i)
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: columnItem.width, height: columnItem.height)
                }
            }
        case .row:
            HStack(spacing: 2) {
                ForEach(menu.labels.indices, id: \.self) { i in
                    item(i)
                        .font(.custom("InterAlia-Regular", size: 22))
                        .frame(width: rowItem.width, height: rowItem.height)
                }
            }
        }
    }

    private func item(_ i: Int) -> some View {
        let highlighted = menu.highlighted == i
        return Text(menu.labels[i])
            .foregroundColor(highlighted ? .white : (colorScheme == .dark ? .white : .black))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                // current selection (is your finger on this "button")
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(highlighted ? Color.blue : Color.clear)
            )
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(KeyboardState.coordinateSpace)) } action: { frame in
                state.holdMenuItemFrames[i] = frame
            }
    }

    // MARK: Geometry

    private let columnItem = CGSize(width: 70, height: 32)
    private var rowItem: CGSize { CGSize(width: max(menu.anchor.width, 30), height: 40) }
    private let padding: CGFloat = 8

    private var menuSize: CGSize {
        let n = CGFloat(menu.labels.count)
        switch menu.layout {
        case .column:
            return CGSize(width: columnItem.width + padding * 2,
                          height: n * columnItem.height + (n - 1) * 6 + padding * 2)
        case .row:
            return CGSize(width: n * rowItem.width + (n - 1) * 2 + padding,
                          height: rowItem.height + padding)
        }
    }

    // above the key if it fits, otherwise beside it (qwerty's switch key is on row 2)
    private func menuOrigin(size: CGSize, in bounds: CGSize) -> CGPoint {
        let a = menu.anchor
        let above = a.minY - gap - size.height

        switch menu.layout {
        case .column:
            if above >= 0 {
                return CGPoint(x: clamp(a.minX, 0, bounds.width - size.width), y: above)
            }
            return CGPoint(x: clamp(a.maxX + gap, 0, bounds.width - size.width),
                           y: clamp(a.midY - size.height / 2, 0, bounds.height - size.height))
        case .row:
            return CGPoint(x: clamp(a.midX - size.width / 2, 4, bounds.width - size.width - 4),
                           y: max(above, 0))
        }
    }

    private func clamp(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat {
        min(max(v, lo), max(lo, hi))
    }
}
