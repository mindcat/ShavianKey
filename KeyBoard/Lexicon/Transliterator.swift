//
//  Transliterator.swift
//  KeyBoard
//
//  English -> Shavian lookup over translit.bin (sorted records, binary searched in place).
//

import Foundation

final class Transliterator: Sendable {

    enum LoadError: Error {
        case badHeader
        case truncated
    }

    static let version: UInt16 = 1
    private static let headerSize = 16
    private static let tab = UInt8(ascii: "\t")

    private let data: Data
    let count: Int
    private let blobBase: Int

    init(data: Data) throws {
        guard data.count >= Self.headerSize, data.prefix(4).elementsEqual("SHTR".utf8) else { throw LoadError.badHeader }
        let (version, count) = data.withUnsafeBytes { raw in
            (raw.loadUnaligned(fromByteOffset: 4, as: UInt16.self).littleEndian,
             Int(raw.loadUnaligned(fromByteOffset: 8, as: UInt32.self).littleEndian))
        }
        guard version == Self.version else { throw LoadError.badHeader }
        let blobBase = Self.headerSize + 4 * (count + 1)
        guard data.count >= blobBase else { throw LoadError.truncated }

        self.data = data
        self.count = count
        self.blobBase = blobBase
    }

    convenience init(contentsOf url: URL) throws {
        try self.init(data: Data(contentsOf: url, options: .alwaysMapped))
    }

    static func bundled() -> Transliterator? {
        guard let url = Bundle.main.url(forResource: "translit", withExtension: "bin") else { return nil }
        return try? Transliterator(contentsOf: url)
    }

    // Shavian spellings for an english word, most common first. Case-insensitive.
    func options(for english: String) -> [String] {
        let key = Array(english.lowercased().utf8)
        guard !key.isEmpty else { return [] }

        return data.withUnsafeBytes { raw in
            func offset(_ i: Int) -> Int {
                Int(raw.loadUnaligned(fromByteOffset: Self.headerSize + 4 * i, as: UInt32.self).littleEndian)
            }
            func record(_ i: Int) -> UnsafeRawBufferPointer.SubSequence {
                raw[(blobBase + offset(i))..<(blobBase + offset(i + 1))]
            }

            var lo = 0, hi = count
            while lo < hi {
                let mid = (lo + hi) / 2
                let rec = record(mid)
                let word = rec.prefix { $0 != Self.tab }
                if word.lexicographicallyPrecedes(key) {
                    lo = mid + 1
                } else if key.lexicographicallyPrecedes(word) {
                    hi = mid
                } else {
                    return rec.split(separator: Self.tab).dropFirst().map { String(decoding: $0, as: UTF8.self) }
                }
            }
            return []
        }
    }
}
