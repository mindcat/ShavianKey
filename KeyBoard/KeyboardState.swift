//
//  KeyboardState.swift
//  KeyBoard
//
//  Everything the keyboard knows and does, minus drawing. The views read from here and
//  call into here; this is the only place that touches textDocumentProxy.
//

import UIKit
import SwiftUI
import Observation

@MainActor
@Observable
final class KeyboardState {

    enum DictButtonState {
        case plus           // Word not in dict
        case checked        // Word in dict
        case pendingDelete  // user tapped checked, show 'x' as confirmation
    }

    enum ShiftState {
        case off
        case once    // next letter only
        case locked  // caps lock (double tap shift)
    }

    // a popup opened by holding a key: the finger never lifts, it drags onto an item and releases
    struct HoldMenu {
        enum Layout {
            case column  // mode picker
            case row     // character alternates
        }

        let labels: [String]
        let anchor: CGRect  // frame of the key that opened it, in the keyboard coordinate space
        let layout: Layout
        var highlighted: Int?
        let onCommit: @MainActor (Int) -> Void
    }

    nonisolated static let coordinateSpace = "keyboard"

    @ObservationIgnored let proxy: UITextDocumentProxy

    var currentMode: KeyboardMode = .shavian1
    var shift: ShiftState = .off

    // Prediction State
    var currentWord: String = ""
    var predictions: [String] = []
    var predictionFlags: [Bool] = [false, false]  // [highlight center (autocorrect), word exists]
    var dictButtonState: DictButtonState = .plus

    var autoTranslate: Bool = false
    var transliterations: [String] = []

    var holdMenu: HoldMenu? = nil
    // item frames reported by the overlay, same coordinate space as the anchor
    @ObservationIgnored var holdMenuItemFrames: [Int: CGRect] = [:]

    // tap timing for double taps
    @ObservationIgnored private var lastTapTime: Date = Date.distantPast
    @ObservationIgnored private var lastTapButton: String = ""

    @ObservationIgnored private var isDeleting = false
    @ObservationIgnored private var deleteTimer: Timer?

    init(proxy: UITextDocumentProxy) {
        self.proxy = proxy
    }

    // read fresh every time, the app can flip these while the keyboard process is alive
    var proofing: Bool { SharedSettings.bool(SharedSettings.Key.proofing) }
    var transliteration: Bool { SharedSettings.bool(SharedSettings.Key.transliteration) }

    // MARK: - Key actions

    func handleKeyTap(_ key: String, altKey: String?) {
        let now = Date()
        let timeSinceLastTap = now.timeIntervalSince(lastTapTime)

        if timeSinceLastTap < Timing.doubleTap && lastTapButton == key, let altKey {
            // double tap for character pair
            proxy.deleteBackward()
            insertText(altKey)
        } else {
            insertText(key)
        }
        if shift == .once {
            shift = .off
        }
        Haptics.play(.light)
        updateSuggestions()
        lastTapTime = now
        lastTapButton = key
    }

    func handleSwitchTap() {
        Haptics.play(.light)
        let now = Date()
        let timeSinceLastTap = now.timeIntervalSince(lastTapTime)

        withAnimation(.spring(response: 0.2, dampingFraction: 0.8)) {
            if timeSinceLastTap < Timing.doubleTap && lastTapButton == "SW" {
                // double tap to switch between shavian and symbols
                switch currentMode {
                case .shavian1, .shavian2: currentMode = .symbols1
                case .symbols1, .symbols2: currentMode = .shavian1
                case .qwerty:              currentMode = .shavian1
                }
            } else {
                // switch between a and b submodes
                switch currentMode {
                case .shavian1: currentMode = .shavian2
                case .shavian2: currentMode = .shavian1
                case .symbols1: currentMode = .symbols2
                case .symbols2: currentMode = .symbols1
                case .qwerty:   currentMode = .shavian1
                }
            }
        }

        lastTapTime = now
        lastTapButton = "SW"
        resetShiftOutsideQwerty()
    }

    func shiftTapped() {
        let now = Date()
        let doubleTap = now.timeIntervalSince(lastTapTime) < Timing.doubleTap && lastTapButton == "SHIFT"

        switch shift {
        case .off:    shift = .once
        case .once:   shift = doubleTap ? .locked : .off
        case .locked: shift = .off
        }
        Haptics.play(.light)

        lastTapTime = now
        lastTapButton = "SHIFT"
    }

    // insert a character picked from a hold menu (no double tap pairing afterwards)
    func insertPicked(_ text: String) {
        insertText(text)
        if shift == .once {
            shift = .off
        }
        Haptics.play(.light)
        updateSuggestions()
        lastTapButton = ""
    }

    func spaceTapped() {
        let autotranslateActive = transliteration && autoTranslate && !transliterations.isEmpty
        let autocorrectActive = proofing && (predictionFlags.first ?? false) && !predictions.isEmpty

        if autotranslateActive {
            replaceCurrentWord(with: transliterations[0], addSpace: true)
        } else if autocorrectActive {
            replaceCurrentWord(with: predictions[0], addSpace: true)
        } else {
            insertText(" ")
            updateSuggestions()
        }

        Haptics.play(.light)
    }

    func handleSwipe(_ translation: CGSize) {
        // Swipe right = Enter, Swipe left = Tab
        // threshold needs works
        guard abs(translation.width) > 50 else { return }
        insertText(translation.width > 0 ? "\n" : "\t")
        Haptics.play(.light)
        updateSuggestions()
    }

    func deleteTapped() {
        proxy.deleteBackward()
        updateSuggestions()
        Haptics.play(.medium)
    }

    func moveCursor(by offset: Int) {
        proxy.adjustTextPosition(byCharacterOffset: offset)
        Haptics.selection()
    }

    func startDeletingContinuously() {
        guard !isDeleting else { return }
        isDeleting = true

        proxy.deleteBackward()
        Haptics.play(.light)

        // repeated deletes
        deleteTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.isDeleting {
                    self.proxy.deleteBackward()
                    self.updateSuggestions()
                    Haptics.play(.light)
                } else {
                    self.stopDeletingContinuously()
                }
            }
        }
    }

    func stopDeletingContinuously() {
        isDeleting = false
        deleteTimer?.invalidate()
        deleteTimer = nil
    }

    // MARK: - Hold menus

    func openModePicker(anchor: CGRect) {
        let modes = PickerMode.allCases
        openHoldMenu(HoldMenu(labels: modes.map(\.displayName), anchor: anchor, layout: .column, highlighted: nil) { [weak self] i in
            self?.setMode(modes[i].toKeyboardMode)
            Haptics.play(.light)
        })
    }

    func openCharacterMenu(_ options: [String], anchor: CGRect) {
        // starts on the key's own character, like the native keyboard
        openHoldMenu(HoldMenu(labels: options, anchor: anchor, layout: .row, highlighted: 0) { [weak self] i in
            self?.insertPicked(options[i])
        })
    }

    private func openHoldMenu(_ menu: HoldMenu) {
        holdMenuItemFrames.removeAll()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
            holdMenu = menu
        }
        Haptics.selection()
    }

    func holdMenuDragged(to location: CGPoint) {
        guard let menu = holdMenu else { return }
        let hit: Int?
        switch menu.layout {
        case .column:
            hit = holdMenuItemFrames.first { $0.value.contains(location) }?.key
        case .row:
            // only x matters, so the finger can wander up/down a bit
            hit = holdMenuItemFrames.first { $0.value.minX <= location.x && location.x < $0.value.maxX }?.key
        }
        if menu.highlighted != hit {
            holdMenu?.highlighted = hit
            Haptics.selection()
        }
    }

    // commits the highlighted item. returns true if a menu was open (so the gesture shouldn't count as a tap)
    @discardableResult
    func closeHoldMenu() -> Bool {
        guard let menu = holdMenu else { return false }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
            holdMenu = nil
        }
        holdMenuItemFrames.removeAll()
        if let i = menu.highlighted {
            menu.onCommit(i)
        }
        return true
    }

    private func setMode(_ mode: KeyboardMode) {
        currentMode = mode
        resetShiftOutsideQwerty()
    }

    // shift is manual only (no auto caps), and never carries over from qwerty
    private func resetShiftOutsideQwerty() {
        if currentMode != .qwerty {
            shift = .off
        }
    }


    // MARK: - Suggestions

    // called by the controller on textDidChange (cursor moved, field changed, paste, etc.)
    func refresh() {
        updateSuggestions()
    }

    func updateSuggestions() {
        currentWord = getCurrentWord()
        updatePredictions()
        updateTransliterations()
    }

    func replaceCurrentWord(with replacement: String, addSpace: Bool = true) {
        let wordToReplace = getCurrentWord()
        for _ in 0..<wordToReplace.count {
            proxy.deleteBackward()
        }
        insertText(addSpace ? replacement + " " : replacement)
        updateSuggestions() // Update all suggestion bars after replacement
    }

    func handleDictButtonTap() {
        switch dictButtonState {
        case .plus:
            // didn't exist, adding it
            add_word(word: currentWord)
            dictButtonState = .checked
            Haptics.play(.medium)
        case .checked:
            // exists, user is flagging for deletion
            dictButtonState = .pendingDelete
            Haptics.play(.light)
        case .pendingDelete:
            // confirmed deletion
            del_word(word: currentWord)
            dictButtonState = .plus
            Haptics.play(.medium)
        }
    }

    // the word the cursor is currently inside/at the end of.
    // empty if the cursor is after whitespace or after closing punctuation (the word is finished).
    // leading punctuation like « is skipped, but the naming dot · and initialism dot ⸰ belong to the word.
    func getCurrentWord() -> String {
        guard let context = proxy.documentContextBeforeInput,
              let last = context.last, !last.isWhitespace else { return "" }
        guard let token = context.split(whereSeparator: { $0.isWhitespace }).last else { return "" }

        if let end = token.last, Self.isWordBoundaryPunctuation(end) { return "" }
        return String(token.drop(while: Self.isWordBoundaryPunctuation))
    }

    private static let wordDots: Set<Character> = ["·", "⸰", "\u{2060}"]

    private static func isWordBoundaryPunctuation(_ c: Character) -> Bool {
        !wordDots.contains(c) && (c.isPunctuation || c.isSymbol)
    }

    @ObservationIgnored private var lastProofedWord: String? = nil

    private func updatePredictions() {
        guard proofing else { return }
        let word = currentWord

        if word == lastProofedWord { return } // No change
        lastProofedWord = word

        if word.isEmpty {
            predictions = ["", "", ""]
            predictionFlags = [false, false]
            dictButtonState = .plus
            return
        }

        let (preds, flags) = proof(word: word)

        var displayPreds = preds
        while displayPreds.count < 3 {
            displayPreds.append("")
        }

        predictions = displayPreds
        predictionFlags = flags

        // dict button state based on proof() result
        let wordExists = flags.count > 1 ? flags[1] : false
        dictButtonState = wordExists ? .checked : .plus
    }

    private func updateTransliterations() {
        guard transliteration else { return }
        transliterations = currentWord.isEmpty ? [] : transliterate(word: currentWord)
    }

    private func insertText(_ text: String) {
        proxy.insertText(text)
    }

    // MARK: - Placeholders (P5/P6 replace these)

    private func proof(word: String) -> ([String], [Bool]) {
        // --- THIS IS A PLACEHOLDER ---
        if word == "𐑐" {
            return (["𐑐𐑰𐑐𐑩𐑤", "𐑐𐑸𐑑", "𐑐𐑱"], [true, false])
        }
        if word == "𐑖" {
            return (["𐑖𐑱", "𐑖𐑷", "𐑖𐑰"], [false, true])
        }

        return (["", "", "«\(word)»"], [false, false])
    }

    private func add_word(word: String) {
        print("Adding to dict: \(word)")
    }

    private func del_word(word: String) {
        print("Deleting from dict: \(word)")
    }

    private func transliterate(word: String) -> [String] {
        // --- THIS IS A PLACEHOLDER ---
        switch word.lowercased() {
        case "hello":   return ["𐑣𐑧𐑤𐑴"]
        case "world":   return ["𐑢𐑻𐑤𐑛", "𐑢𐑻𐑤𐑛"]
        case "shavian": return ["·𐑖𐑱𐑝𐑾𐑯", "𐑖𐑱𐑝𐑾𐑯"]
        case "elijah":  return ["·𐑦𐑤𐑲𐑡𐑩"]
        case "nailea":  return ["·𐑯𐑲𐑤𐑱𐑩"]
        default:        return []
        }
    }
}

// MARK: - Haptics

enum Haptics {
    // --- HAPTICS NOTE ---
    // Won't work in sandbox (if ur using xcode to target ur phone for dev builds)
    // also needs Full Access, the controller sets `enabled` from hasFullAccess
    // ---
    @MainActor static var enabled = false
    @MainActor private static let light = UIImpactFeedbackGenerator(style: .light)
    @MainActor private static let medium = UIImpactFeedbackGenerator(style: .medium)
    @MainActor private static let selectionGenerator = UISelectionFeedbackGenerator()

    @MainActor static func play(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        guard enabled else { return }
        let generator = style == .medium ? medium : light
        generator.impactOccurred()
    }

    @MainActor static func selection() {
        guard enabled else { return }
        selectionGenerator.selectionChanged()
    }
}
