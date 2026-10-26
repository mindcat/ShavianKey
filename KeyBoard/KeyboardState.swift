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

    @ObservationIgnored let proxy: UITextDocumentProxy

    var currentMode: KeyboardMode = .shavian1

    // Prediction State
    var currentWord: String = ""
    var predictions: [String] = []
    var predictionFlags: [Bool] = [false, false]  // [highlight center (autocorrect), word exists]
    var dictButtonState: DictButtonState = .plus

    var autoTranslate: Bool = false
    var transliterations: [String] = []

    // Mode picker (held switch). Frames are global coords reported by the picker overlay.
    var showingModePicker = false
    var highlightedMode: PickerMode? = nil
    @ObservationIgnored var pickerButtonFrames: [PickerMode: CGRect] = [:]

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

        if timeSinceLastTap < 0.3 && lastTapButton == key, let altKey {
            // double tap for character pair
            proxy.deleteBackward()
            insertText(altKey)
        } else {
            insertText(key)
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
            if timeSinceLastTap < 0.3 && lastTapButton == "SW" {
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

    // MARK: - Mode picker

    func showModePicker() {
        pickerButtonFrames.removeAll()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
            showingModePicker = true
        }
    }

    func modePickerDragged(to location: CGPoint) {
        guard showingModePicker else { return }
        let hit = pickerButtonFrames.first { $0.value.contains(location) }?.key
        if highlightedMode != hit {
            highlightedMode = hit
            Haptics.selection()
        }
    }

    // returns true if the picker was open (so the gesture shouldn't count as a tap)
    func dismissModePicker() -> Bool {
        let wasShowing = showingModePicker
        if wasShowing {
            if let mode = highlightedMode {
                currentMode = mode.toKeyboardMode
                Haptics.play(.light)
            }
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                showingModePicker = false
            }
        }
        highlightedMode = nil
        pickerButtonFrames.removeAll()
        return wasShowing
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
    // also needs Full Access once that's on (P2)
    // ---
    @MainActor private static let light = UIImpactFeedbackGenerator(style: .light)
    @MainActor private static let medium = UIImpactFeedbackGenerator(style: .medium)
    @MainActor private static let selectionGenerator = UISelectionFeedbackGenerator()

    @MainActor static func play(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        let generator = style == .medium ? medium : light
        generator.impactOccurred()
    }

    @MainActor static func selection() {
        selectionGenerator.selectionChanged()
    }
}
