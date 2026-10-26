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
    var font: ShavianFont = SharedSettings.font
    var shift: ShiftState = .off

    // Prediction State
    var currentWord: String = ""
    var proof: ProofResult = .empty
    var dictButtonState: DictButtonState = .plus
    @ObservationIgnored private var proofedWord: String? = nil  // the word `proof` belongs to
    @ObservationIgnored private var proofedContext: [String] = []  // and the words before it
    @ObservationIgnored private var proofTask: Task<Void, Never>? = nil

    // dictionary: bundled lexicon + transliteration table (both mmapped) + the user's edits
    @ObservationIgnored private var dialect = SharedSettings.dialect
    @ObservationIgnored private var lexicon: Lexicon?
    @ObservationIgnored private var transliterator: Transliterator?
    @ObservationIgnored private let userDictionary = UserDictionaryStore()
    @ObservationIgnored private var proofer: Proofer
    @ObservationIgnored private var transliteration: Transliteration
    // next-word prediction: bundled n-grams + what's learned from typing
    @ObservationIgnored private var ngrams: NGramModel?
    @ObservationIgnored private let learnedStore = LearnedStore()
    @ObservationIgnored private var predictor: Predictor
    @ObservationIgnored private var lastLearned: (word: String, context: [String], at: String)? = nil
    @ObservationIgnored private var unsavedLearning = 0

    // backspace right after an autocorrect puts the typed word back (and space won't redo it)
    @ObservationIgnored private var lastAutocorrect: (original: String, replacement: String)? = nil
    @ObservationIgnored private var rejectedAutocorrect: String? = nil

    // auto-transliterate stays on until turned off. kept in the keyboard's own defaults so it
    // works without Full Access
    var autoTranslate: Bool = UserDefaults.standard.bool(forKey: KeyboardState.autoTranslateKey) {
        didSet { UserDefaults.standard.set(autoTranslate, forKey: Self.autoTranslateKey) }
    }
    nonisolated private static let autoTranslateKey = "auto_transliterate"
    var transliterations: [String] = []
    // english word being taught a spelling: QWERTY "+" switches to Shavian to type it
    var teaching: String? = nil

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
        let lexicon = Lexicon.bundled(dialect: dialect)
        let transliterator = Transliterator.bundled(dialect: dialect)
        let ngrams = NGramModel.bundled(dialect: dialect)
        self.lexicon = lexicon
        self.transliterator = transliterator
        self.ngrams = ngrams
        let vocabulary = Vocabulary(lexicon: lexicon, user: userDictionary.dictionary)
        let learned = learnedStore.value
        self.proofer = Proofer(vocabulary: vocabulary, learned: learned)
        self.transliteration = Transliteration(bundled: transliterator, user: userDictionary.dictionary, learned: learned)
        self.predictor = Predictor(ngrams: ngrams, vocabulary: vocabulary, learned: learned)
    }

    // read fresh every time, the app can flip these while the keyboard process is alive
    var proofing: Bool { SharedSettings.bool(SharedSettings.Key.proofing) }
    var transliterationOn: Bool { SharedSettings.bool(SharedSettings.Key.transliteration) }
    // not in fields where words aren't words
    private var learningOn: Bool {
        SharedSettings.bool(SharedSettings.Key.learning) && ![.URL, .emailAddress].contains(proxy.keyboardType ?? .default)
    }

    // the app may have changed the dialect since the keyboard was last shown
    // also picks up word list edits made in the app
    func reloadSettings() {
        font = SharedSettings.font
        let dialect = SharedSettings.dialect
        let dialectChanged = dialect != self.dialect
        if dialectChanged {
            self.dialect = dialect
            lexicon = lexicon?.with(dialect: dialect)
            transliterator = transliterator?.with(dialect: dialect)
            ngrams = ngrams?.with(dialect: dialect)
        }
        // the app may have cleared what's learned (unsaved learning was saved when the keyboard hid)
        let learnedChanged = learnedStore.reload()
        if userDictionary.reload() || dialectChanged || learnedChanged {
            rebuildDictionaries()
        }
    }

    // when the keyboard goes away; learning is otherwise saved every few words
    func saveLearning() {
        guard unsavedLearning > 0 else { return }
        learnedStore.save()
        unsavedLearning = 0
    }

    private func rebuildDictionaries() {
        let vocabulary = Vocabulary(lexicon: lexicon, user: userDictionary.dictionary)
        let learned = learnedStore.value
        proofer = Proofer(vocabulary: vocabulary, learned: learned)
        transliteration = Transliteration(bundled: transliterator, user: userDictionary.dictionary, learned: learned)
        predictor = Predictor(ngrams: ngrams, vocabulary: vocabulary, learned: learned)
        proofedWord = nil
    }

    // MARK: - Key actions

    func handleKeyTap(_ key: String, altKey: String?) {
        let now = Date()
        let timeSinceLastTap = now.timeIntervalSince(lastTapTime)

        if timeSinceLastTap < Timing.doubleTap && lastTapButton == key, let altKey {
            // double tap for character pair
            proxy.deleteBackward()
            insertText(altKey)
        } else {
            transliterateBeforeBoundary(key)
            insertText(key)
        }
        if shift == .once {
            shift = .off
        }
        lastAutocorrect = nil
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
        lastAutocorrect = nil
        transliterateBeforeBoundary(text)
        insertText(text)
        if shift == .once {
            shift = .off
        }
        Haptics.play(.light)
        updateSuggestions()
        lastTapButton = ""
    }

    func spaceTapped() {
        if teaching != nil && ShavianText.isProofable(currentWord) {
            finishTeaching()
            Haptics.play(.light)
            return
        }
        let autotranslateActive = autoTranslateActive
        // only if the proof is for what's actually typed (it's computed in the background)
        let word = currentWord
        let autocorrection = proofing && proofedWord == word && word != rejectedAutocorrect ? proof.autocorrect : nil

        if autotranslateActive {
            replaceCurrentWord(with: transliterations[0], addSpace: true)
        } else if let autocorrection {
            replaceCurrentWord(with: autocorrection, addSpace: true)
            lastAutocorrect = (word, autocorrection)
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
        let text = translation.width > 0 ? "\n" : "\t"
        transliterateBeforeBoundary(text)
        insertText(text)
        Haptics.play(.light)
        updateSuggestions()
    }

    func deleteTapped() {
        if undoAutocorrect() {
            Haptics.play(.medium)
            return
        }
        proxy.deleteBackward()
        updateSuggestions()
        Haptics.play(.medium)
    }

    private func undoAutocorrect() -> Bool {
        defer { lastAutocorrect = nil }
        guard let last = lastAutocorrect,
              let before = proxy.documentContextBeforeInput,
              before.hasSuffix(last.replacement + " ") else { return false }

        for _ in 0..<(last.replacement.count + 1) {
            proxy.deleteBackward()
        }
        if learningOn {
            learnedStore.modify { learned in
                if let learnt = lastLearned, learnt.word == last.replacement {
                    learned.unlearn(learnt.word, after: learnt.context)
                }
                learned.reject(last.original, correctedTo: last.replacement)
            }
            lastLearned = nil
            learningChanged()
            rebuildDictionaries()
        }
        insertText(last.original)
        rejectedAutocorrect = last.original
        updateSuggestions()
        return true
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

    // shift is manual only (no auto caps), and never carries over from qwerty.
    // going back to qwerty by hand also abandons teaching a spelling
    private func resetShiftOutsideQwerty() {
        if currentMode != .qwerty {
            shift = .off
        } else {
            teaching = nil
        }
    }

    // MARK: - Transliteration

    private var autoTranslateActive: Bool {
        currentMode == .qwerty && transliterationOn && autoTranslate && !transliterations.isEmpty
    }

    // with auto-transliterate on, punctuation or return ends the word just like space does
    private func transliterateBeforeBoundary(_ text: String) {
        guard autoTranslateActive, let c = text.first,
              c == "\n" || c == "\t" || (Self.isWordBoundaryPunctuation(c) && c != "'" && c != "-") else { return }
        replaceCurrentWord(with: transliterations[0], addSpace: false)
    }

    // "+" on the QWERTY bar: the english word isn't known, so swap it for its Shavian spelling,
    // typed on the Shavian layout. space (or ✓) saves it, × puts the english back.
    func startTeaching() {
        let english = currentWord
        guard !english.isEmpty else { return }
        for _ in 0..<english.count {
            proxy.deleteBackward()
        }
        teaching = english
        setMode(.shavian1)
        Haptics.play(.medium)
        updateSuggestions()
    }

    func finishTeaching() {
        guard let english = teaching else { return }
        let shavian = ShavianText.normalize(currentWord)
        guard ShavianText.isProofable(shavian) else { return }
        editDictionary { $0.teach(english, as: shavian) }
        replaceCurrentWord(with: shavian, addSpace: true)
        teaching = nil
        setMode(.qwerty)
    }

    func cancelTeaching() {
        guard let english = teaching else { return }
        for _ in 0..<currentWord.count {
            proxy.deleteBackward()
        }
        insertText(english)
        teaching = nil
        setMode(.qwerty)
        updateSuggestions()
    }

    // a capital letter only means something mid-sentence
    private var atSentenceStart: Bool {
        let before = (proxy.documentContextBeforeInput ?? "").dropLast(currentWord.count)
        guard let last = before.last(where: { !$0.isWhitespace && !"\"'«“‘(".contains($0) }) else { return true }
        return ".!?\n".contains(last) || before.last == "\n"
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
        lastAutocorrect = nil
        let wordToReplace = getCurrentWord()
        for _ in 0..<wordToReplace.count {
            proxy.deleteBackward()
        }
        insertText(addSpace ? replacement + " " : replacement)
        updateSuggestions() // Update all suggestion bars after replacement
    }

    func handleDictButtonTap() {
        let word = currentWord
        switch dictButtonState {
        case .plus:
            // didn't exist, adding it
            editDictionary { $0.add(word) }
            dictButtonState = .checked
            Haptics.play(.medium)
        case .checked:
            // exists, user is flagging for deletion
            dictButtonState = .pendingDelete
            Haptics.play(.light)
        case .pendingDelete:
            // confirmed deletion
            editDictionary { $0.remove(word) }
            dictButtonState = .plus
            Haptics.play(.medium)
        }
    }

    private func editDictionary(_ change: (inout UserDictionary) -> Void) {
        userDictionary.update(change)
        rebuildDictionaries()
        // re-proof the current word against the new dictionary, but keep the button where the user put it
        let button = dictButtonState
        updatePredictions(keepDictButton: button)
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

    // the words before the current one, as n-gram context
    private var context: [String] {
        NGramModel.context(before: (proxy.documentContextBeforeInput ?? "").dropLast(currentWord.count))
    }

    private func updatePredictions(keepDictButton: DictButtonState? = nil) {
        guard proofing else { return }
        let word = currentWord
        let context = self.context
        if word == proofedWord && context == proofedContext { return } // No change

        proofTask?.cancel()
        // nothing typed yet: what's likely next. a few binary searches, fine on the main thread
        if word.isEmpty {
            proof = .predictions(predictor.predictions(after: context))
            proofedWord = word
            proofedContext = context
            dictButtonState = keepDictButton ?? .plus
            return
        }
        guard ShavianText.isProofable(word) else {
            proof = .empty
            proofedWord = word
            proofedContext = context
            dictButtonState = keepDictButton ?? .plus
            return
        }

        // proofing walks the trie, keep it off the main thread so typing never stutters
        let proofer = self.proofer
        let predictor = self.predictor
        proofTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                proofer.proof(word, context: predictor.successors(after: context))
            }.value
            guard let self, !Task.isCancelled, self.currentWord == word else { return }
            self.proof = result
            self.proofedWord = word
            self.proofedContext = context
            self.dictButtonState = keepDictButton ?? (result.wordExists ? .checked : .plus)
        }
    }

    private func updateTransliterations() {
        guard transliterationOn, currentMode == .qwerty, !currentWord.isEmpty else {
            transliterations = []
            return
        }
        // a binary search over the mmapped table, cheap enough for the main thread
        transliterations = transliteration.options(for: currentWord, sentenceStart: atSentenceStart)
    }

    // QWERTY bar: the chosen spelling, remembered so a habitual choice comes first
    func pickTransliteration(_ shavian: String) {
        let english = currentWord
        if learningOn && !english.isEmpty {
            learnedStore.modify { $0.pick(shavian, for: english) }
            learningChanged()
            rebuildDictionaries()
        }
        replaceCurrentWord(with: shavian, addSpace: true)
    }

    // every insertion goes through here, so this is where finished words are learned:
    // the text ends the word being typed (space, punctuation, return), possibly with its last part
    // ("𐑣𐑧𐑤𐑴 " from a suggestion, after the typed letters were deleted)
    private func insertText(_ text: String) {
        if let end = text.firstIndex(where: { $0.isWhitespace || Self.isWordBoundaryPunctuation($0) }) {
            learnWord(endingWith: String(text[..<end]))
        }
        proxy.insertText(text)
    }

    private func learnWord(endingWith tail: String) {
        guard learningOn else { return }
        let before = proxy.documentContextBeforeInput ?? ""
        let typed = getCurrentWord()
        let word = ShavianText.normalize(typed + tail)
        // the same spot twice (a double tap swapping . for its pair) is one word
        guard ShavianText.isProofable(word), lastLearned?.at != before + tail else { return }
        let context = NGramModel.context(before: before.dropLast(typed.count))
        learnedStore.modify { $0.learn(word, after: context) }
        lastLearned = (word, context, before + tail)
        learningChanged()
        rebuildDictionaries()  // cheap: the model is copy-on-write, the proofer's cost table is 49×49
    }

    private func learningChanged() {
        unsavedLearning += 1
        if unsavedLearning >= 20 {
            saveLearning()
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
