//
//  TypeView.swift
//  ShavianKey
//
//  Somewhere to just type: a big text area in the chosen Shavian font for practising with the
//  keyboard. The text is kept between launches.
//

import SwiftUI
import UIKit

struct TypeView: View {
    @Environment(\.style) private var style
    @AppStorage("practice_text") private var text = ""
    @AppStorage("practice_size") private var size: Double = 26
    @AppStorage("practice_italic") private var italic = false
    @FocusState private var focused: Bool

    var body: some View {
        TextEditor(text: $text)
            .font(style.shavianText(size, italic: italic && style.font.italicPostScriptName != nil))
            .focused($focused)
            .scrollContentBackground(.hidden)
            .padding(.horizontal)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(style("𐑑𐑲𐑐 𐑣𐑽 𐑑 𐑐𐑮𐑨𐑒𐑑𐑦𐑕", "Type here to practise"))
                        .font(style.body(size))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 21)
                        .padding(.top, 8)
                        .allowsHitTesting(false)
                }
            }
            .background(Color(.systemBackground))
            .navigationTitle(style("𐑑𐑲𐑐", "Type"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Menu {
                        Button(style("𐑒𐑪𐑐𐑦", "Copy"), systemImage: "doc.on.doc") {
                            UIPasteboard.general.string = text
                        }
                        .disabled(text.isEmpty)
                        Button(style("𐑒𐑤𐑽", "Clear"), systemImage: "trash", role: .destructive) {
                            text = ""
                        }
                        .disabled(text.isEmpty)
                        Divider()
                        if style.font.italicPostScriptName != nil {
                            Toggle(style("𐑦𐑑𐑨𐑤𐑦𐑒", "Italic"), systemImage: "italic", isOn: $italic)
                        }
                        Button(style("𐑚𐑦𐑜𐑼", "Bigger"), systemImage: "textformat.size.larger") {
                            size = min(size + 4, 60)
                        }
                        Button(style("𐑕𐑥𐑷𐑤𐑼", "Smaller"), systemImage: "textformat.size.smaller") {
                            size = max(size - 4, 14)
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .onAppear { focused = true }
    }
}
