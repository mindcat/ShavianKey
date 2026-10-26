//
//  SharedSettings.swift
//  ShavianKey + KeyBoard (member of both targets)
//
//  One place for the app group and the settings keys, so the app and the keyboard can't drift.
//

import Foundation

nonisolated enum SharedSettings {
    static let appGroupID = "group.com.koteczek.ShavianKey"
    static let defaults = UserDefaults(suiteName: appGroupID)!

    enum Key {
        static let proofing = "proofing"            // predictions & autocorrect
        static let transliteration = "transliteration"
        static let leftDelete = "left_delete"
        static let dialect = "dialect"              // Dialect.rawValue
        static let font = "font"                    // ShavianFont.rawValue
        static let learning = "learning"            // learn from the user's typing (learned.json)
    }

    // matches the @AppStorage defaults, UserDefaults.bool would say false for unset keys
    static func bool(_ key: String, default fallback: Bool = true) -> Bool {
        defaults.object(forKey: key) as? Bool ?? fallback
    }

    static var dialect: Dialect {
        defaults.string(forKey: Key.dialect).flatMap(Dialect.init(rawValue:)) ?? .british
    }
}

// which pronunciation's spellings rank first when ReadLex has more than one (𐑭𐑓𐑑𐑼 / 𐑨𐑓𐑑𐑼)
nonisolated enum Dialect: String, CaseIterable, Sendable {
    case british   // RRP
    case american  // GenAm, then trap-bath
}
