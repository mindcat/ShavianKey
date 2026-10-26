//
//  KeyboardStateTests.swift
//  ShavianKeyTests
//
//  The keyboard's typing flow against a fake text field: next-word predictions, learning, and
//  ·𐑖𐑷 → abc (writing, homophones, undo, teaching an english spelling).
//

import Foundation
import Testing
import UIKit

final class FakeProxy: NSObject, UITextDocumentProxy {
    var text = ""
    var keyboardType: UIKeyboardType = .default

    var documentContextBeforeInput: String? { text }
    var documentContextAfterInput: String? { "" }
    var selectedText: String? { nil }
    var documentInputMode: UITextInputMode? { nil }
    var documentIdentifier: UUID { UUID() }
    var hasText: Bool { !text.isEmpty }
    func adjustTextPosition(byCharacterOffset offset: Int) {}
    func setMarkedText(_ markedText: String, selectedRange: NSRange) {}
    func unmarkText() {}
    func insertText(_ text: String) { self.text += text }
    func deleteBackward() { if !text.isEmpty { text.removeLast() } }
}

@MainActor
@Suite(.serialized) struct KeyboardStateTests {
    let proxy = FakeProxy()
    let storage = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let state: KeyboardState

    init() {
        state = KeyboardState(proxy: proxy, bundle: Bundle(url: Fixtures.resources)!, storage: storage)
        state.latinOutput = false
    }

    // letters then a space, the way a person types
    func type(_ words: String) async {
        for (i, word) in words.split(separator: " ").enumerated() {
            if i > 0 { state.spaceTapped() }
            for c in word {
                state.handleKeyTap(String(c), altKey: nil)
            }
            await state.settle()
        }
    }

    func typeWord(_ word: String) async {
        await type(word)
        state.spaceTapped()
        await state.settle()
    }

    @Test func predictsAfterASpace() async {
        await typeWord("𐑲 𐑢𐑪𐑯𐑑")
        #expect(state.proof.slots[0].text == "𐑑")
        state.pickSuggestion(state.proof.slots[0])
        #expect(proxy.text == "𐑲 𐑢𐑪𐑯𐑑 𐑑 ")
    }

    @Test func learnsWordsTypedOften() async {
        for _ in 0..<3 {
            await typeWord("𐑒𐑴𐑑𐑧𐑗𐑧𐑒")
        }
        state.saveLearning()
        let saved = LearnedStore(locations: [storage.appendingPathComponent(LearnedModel.fileName)]).value
        #expect(saved.isFamiliar("𐑒𐑴𐑑𐑧𐑗𐑧𐑒"))
        await type("𐑒𐑴𐑑𐑧")
        #expect(state.proof.slots[0...1].contains { $0.text == "𐑒𐑴𐑑𐑧𐑗𐑧𐑒" })
    }

    @Test func writesLatin() async {
        state.latinOutput = true
        await typeWord("𐑣𐑧𐑤𐑴")
        #expect(proxy.text == "Hello ")
        await typeWord("𐑦𐑑 𐑦𐑟 𐑴𐑝𐑼 𐑞𐑺")
        #expect(proxy.text == "Hello it is over there ")
        await type("𐑦𐑯 𐑞𐑺 𐑒𐑸")
        state.handleKeyTap(".", altKey: nil)
        #expect(proxy.text == "Hello it is over there in their car.")
        state.spaceTapped()
        await typeWord("·𐑤𐑳𐑯𐑛𐑩𐑯")
        #expect(proxy.text.hasSuffix(". London "))
    }

    @Test func latinBarShowsEnglish() async {
        state.latinOutput = true
        await typeWord("𐑲 𐑢𐑪𐑯𐑑")
        #expect(proxy.text == "I want ")
        #expect(state.proof.slots[0].text == "to" && state.proof.slots[0].source == "𐑑")
        await type("𐑞𐑺")
        #expect(state.centerApplies)
        #expect(Set([state.proof.slots[0].text, state.proof.slots[1].text]) == ["there", "their"])
        #expect(state.proof.slots[2].text == "𐑞𐑺")  // keep it in Shavian
    }

    @Test func backspaceBringsTheShavianBack() async {
        state.latinOutput = true
        await typeWord("𐑞𐑺")
        #expect(proxy.text == "There ")
        state.deleteTapped()
        #expect(proxy.text == "𐑞𐑺")
        state.spaceTapped()
        #expect(proxy.text == "𐑞𐑺 ")  // stays Shavian
        await typeWord("𐑞𐑺")
        #expect(proxy.text == "𐑞𐑺 there ")  // only that once (and mid-sentence now)
    }

    @Test func unknownWordsAreSpelledBySoundOrTaught() async {
        state.latinOutput = true
        await typeWord("·𐑒𐑴𐑑𐑧𐑗𐑧𐑒")
        #expect(proxy.text == "Kotechek ")
        await type("·𐑒𐑴𐑑𐑧𐑗𐑧𐑒")
        #expect(state.dictButtonState == .plus)
        state.handleDictButtonTap()  // "+": type the english on QWERTY
        #expect(state.teachingLatin == "·𐑒𐑴𐑑𐑧𐑗𐑧𐑒" && state.currentMode == .qwerty)
        for c in "Koteczek" {
            state.handleKeyTap(String(c), altKey: nil)
        }
        state.spaceTapped()
        #expect(proxy.text == "Kotechek Koteczek ")
        #expect(state.currentMode == .shavian1 && state.teachingLatin == nil)
        await typeWord("·𐑒𐑴𐑑𐑧𐑗𐑧𐑒")
        #expect(proxy.text == "Kotechek Koteczek Koteczek ")
    }
}
