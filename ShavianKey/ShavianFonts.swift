//
//  ShavianFonts.swift
//  ShavianKey + KeyBoard (member of both targets)
//
//  The bundled Shavian fonts (ShavianKey/Fonts/, SIL OFL) and the shared choice between them.
//  Registered at runtime instead of through UIAppFonts so both targets use the same code and the
//  generated Info.plist doesn't need touching.
//

import CoreText
import Foundation
import SwiftUI

nonisolated enum ShavianFont: String, CaseIterable, Sendable {
    case interAlia
    case doolittle
    case ormin

    nonisolated static let `default` = ShavianFont.interAlia

    // the name SwiftUI's .custom() wants (PostScript name, not the file name)
    var postScriptName: String {
        switch self {
        case .interAlia: return "InterAlia-Regular"
        case .doolittle: return "DoolittleGaramond-Regular"
        case .ormin:     return "Ormin-Regular"
        }
    }

    var italicPostScriptName: String? {
        self == .doolittle ? "DoolittleGaramond-Italic" : nil
    }

    var englishName: String {
        switch self {
        case .interAlia: return "Inter Alia"
        case .doolittle: return "Doolittle Garamond"
        case .ormin:     return "Ormin"
        }
    }

    var shavianName: String {
        switch self {
        case .interAlia: return "·𐑦𐑯𐑑𐑼 ·𐑱𐑤𐑾"
        case .doolittle: return "·𐑛𐑵𐑤𐑦𐑑𐑩𐑤 ·𐑜𐑨𐑮𐑩𐑥𐑪𐑯𐑛"
        case .ormin:     return "·𐑹𐑥𐑦𐑯"
        }
    }

    // the same point size draws Shavian letters smaller in some fonts; these match Inter Alia's
    // median letter height (measured: Inter Alia 0.73 em, Doolittle 0.61, Ormin 0.63)
    var scale: CGFloat {
        switch self {
        case .interAlia: return 1.0
        case .doolittle: return 1.2
        case .ormin:     return 1.15
        }
    }

    func font(size: CGFloat, italic: Bool = false) -> Font {
        .custom(italic ? (italicPostScriptName ?? postScriptName) : postScriptName, size: size * scale)
    }

    // MARK: - Registration

    private static let files = [
        "InterAlia-Regular.otf",
        "DoolittleGaramond-Regular.ttf",
        "DoolittleGaramond-Italic.ttf",
        "Ormin-Regular.otf",
    ]

    // once per process. files a target doesn't bundle are skipped
    @MainActor static func registerAll() {
        guard !registered else { return }
        registered = true
        for file in files {
            let name = (file as NSString).deletingPathExtension, ext = (file as NSString).pathExtension
            guard let url = Bundle.main.url(forResource: name, withExtension: ext) else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }
    @MainActor private static var registered = false
}

nonisolated extension SharedSettings {
    static var font: ShavianFont {
        defaults.string(forKey: Key.font).flatMap(ShavianFont.init(rawValue:)) ?? .default
    }
}
