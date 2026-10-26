//
//  ConvertView.swift
//  ShavianKey
//
//  English <-> Shavian for running text. Every word in the result is tappable when it has more
//  than one spelling (read -> 𐑮𐑰𐑛 / 𐑮𐑧𐑛, 𐑞𐑺 -> their / there); words the dictionary doesn't
//  know are dimmed: left as typed into Shavian, spelled by sound into English.
//

import SwiftUI
import UIKit

struct ConvertView: View {
    let dictionary: AppDictionary
    @Environment(\.style) private var style
    @AppStorage("convert_input") private var input = ""
    @AppStorage("convert_to_shavian") private var toShavian = true
    @State private var choices: [Int: Int] = [:]  // token id -> picked option

    private var tokens: [AppDictionary.Token] {
        toShavian ? dictionary.toShavian(input) : dictionary.toEnglish(input)
    }

    private var output: String {
        tokens.map { token in
            token.options.isEmpty ? token.text : token.options[min(choices[token.id] ?? 0, token.options.count - 1)]
        }.joined()
    }

    var body: some View {
        Form {
            Section {
                Picker("", selection: $toShavian) {
                    Text(style("𐑦𐑙𐑜𐑤𐑦𐑖 → ·𐑖𐑱𐑝𐑾𐑯", "English → Shavian")).tag(true)
                    Text(style("·𐑖𐑱𐑝𐑾𐑯 → 𐑦𐑙𐑜𐑤𐑦𐑖", "Shavian → English")).tag(false)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }

            Section {
                TextEditor(text: $input)
                    .font(toShavian ? .system(size: 18) : style.shavianText(20))
                    .frame(minHeight: 120)
                    .overlay(alignment: .topLeading) {
                        if input.isEmpty {
                            Text(style("𐑐𐑱𐑕𐑑 𐑹 𐑑𐑲𐑐 𐑑𐑧𐑒𐑕𐑑 𐑑 𐑒𐑩𐑯𐑝𐑻𐑑", "Paste or type text to convert"))
                                .foregroundStyle(.tertiary)
                                .padding(.top, 8)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                    }
            }

            Section {
                if input.isEmpty {
                    Text(style("𐑯𐑳𐑔𐑦𐑙 𐑑 𐑒𐑩𐑯𐑝𐑻𐑑 𐑘𐑧𐑑", "Nothing to convert yet"))
                        .foregroundStyle(.secondary)
                } else {
                    result
                }
            } header: {
                HStack {
                    Spacer()
                    Button {
                        UIPasteboard.general.string = output
                    } label: {
                        Label(style("𐑒𐑪𐑐𐑦", "Copy"), systemImage: "doc.on.doc")
                    }
                    .disabled(input.isEmpty)
                    Button {
                        // the result becomes the new input, in the other direction
                        let converted = output
                        toShavian.toggle()
                        input = converted
                    } label: {
                        Label(style("𐑕𐑢𐑪𐑐", "Swap"), systemImage: "arrow.up.arrow.down")
                    }
                    .disabled(input.isEmpty)
                }
                .labelStyle(.iconOnly)
                .font(.body)
            } footer: {
                Text(style("𐑑𐑨𐑐 𐑩 𐑢𐑻𐑛 𐑑 𐑗𐑵𐑟 𐑩𐑯𐑳𐑞𐑼 𐑕𐑐𐑧𐑤𐑦𐑙", "Tap a word to choose another spelling"))
            }
        }
        .navigationTitle(style("𐑒𐑩𐑯𐑝𐑻𐑑", "Convert"))
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: input) { choices = [:] }
        .onChange(of: toShavian) { choices = [:] }
    }

    private var result: some View {
        FlowLayout {
            ForEach(tokens) { token in
                word(token)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func word(_ token: AppDictionary.Token) -> some View {
        let font = toShavian ? style.shavianText(22) : Font.system(size: 19)
        if token.options.count > 1 {
            let picked = min(choices[token.id] ?? 0, token.options.count - 1)
            Menu {
                ForEach(token.options.indices, id: \.self) { i in
                    Button {
                        choices[token.id] = i
                    } label: {
                        if i == picked {
                            Label(token.options[i], systemImage: "checkmark")
                        } else {
                            Text(token.options[i])
                        }
                    }
                }
            } label: {
                Text(token.options[picked])
                    .font(font)
                    .underline(pattern: .dot, color: .accentColor)
            }
            .tint(.primary)
        } else if let only = token.options.first {
            Text(only).font(font)
                .foregroundStyle(token.isGuess ? .secondary : .primary)  // spelled by sound
        } else {
            // spaces and punctuation as typed; unknown words dimmed
            Text(token.text.replacingOccurrences(of: "\n", with: " "))
                .font(font)
                .foregroundStyle(token.isWord ? .secondary : .primary)
        }
    }
}

// lays words out left to right, wrapping like text
struct FlowLayout: Layout {
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0,
                      height: rows.last.map { $0.y + $0.height } ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for i in row.items {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: bounds.minY + row.y + (row.height - size.height) / 2),
                                  proposal: ProposedViewSize(size))
                x += size.width
            }
        }
    }

    private struct Row {
        var items: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
        var y: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows = [Row()]
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            if rows[rows.count - 1].width + size.width > width && !rows[rows.count - 1].items.isEmpty {
                let last = rows[rows.count - 1]
                rows.append(Row(y: last.y + last.height + lineSpacing))
            }
            rows[rows.count - 1].items.append(i)
            rows[rows.count - 1].width += size.width
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
        }
        return rows
    }
}
