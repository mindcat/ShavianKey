//
//  SharedSettings.swift
//  ShavianKey + KeyBoard (member of both targets)
//
//  One place for the app group and the settings keys, so the app and the keyboard can't drift.
//

import Foundation

enum SharedSettings {
    static let appGroupID = "group.com.koteczek.ShavianKey"
    static let defaults = UserDefaults(suiteName: appGroupID)!

    enum Key {
        static let proofing = "proofing"            // predictions & autocorrect
        static let transliteration = "transliteration"
        static let leftDelete = "left_delete"
    }

    // matches the @AppStorage defaults, UserDefaults.bool would say false for unset keys
    static func bool(_ key: String, default fallback: Bool = true) -> Bool {
        defaults.object(forKey: key) as? Bool ?? fallback
    }
}
