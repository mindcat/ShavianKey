//
//  Keymap.swift
//  KeyBoard
//
//  All key data lives here: the pair dict, the base maps, and the rows each mode renders.
//  Views never hardcode keys, they just draw whatever rows(for:) hands back.
//

import Foundation

nonisolated enum KeyboardMode: String {
    case shavian1 = "s1"
    case shavian2 = "s2"
    case symbols1 = "n1"
    case symbols2 = "n2"
    case qwerty = "q"
}

// for holding switch
nonisolated enum PickerMode: String, CaseIterable {
    case shavian1 = "s1"
    case latin = "s1l"  // Shavian layout, finished words come out in Latin letters
    case symbols1 = "n1"
    case qwerty = "q"

    var displayName: String {
        switch self {
        case .shavian1: return "𐑖𐑷-1"
        case .latin: return "𐑖𐑷→abc"
        case .symbols1: return "123"
        case .qwerty: return "qwe"
        }
    }

    var toKeyboardMode: KeyboardMode {
        switch self {
        case .shavian1, .latin: return .shavian1
        case .symbols1: return .symbols1
        case .qwerty: return .qwerty
        }
    }
}

nonisolated struct KeySpec: Hashable {
    enum Kind: Hashable {
        case char(String, alt: String?)
        case switcher
        case shift
        case space
        case delete(cursorDrag: Bool)
    }

    enum Width {
        case single
        case double
    }

    let kind: Kind
    var width: Width = .single
    // long press brings up these (drag to pick, release to insert)
    var holdOptions: [String]? = nil
}

nonisolated enum Timing {
    static let doubleTap: TimeInterval = 0.3
    static let holdMenu: TimeInterval = 0.2  // how long a press before a hold menu pops up
}

nonisolated enum Keymap {

    // MARK: - Pair dict

    static let pairDict: BidiMap<String, String> = BidiMap( [
        // shavian pairs
        "𐑐":"𐑚", "𐑑":"𐑛", "𐑒":"𐑜", "𐑓":"𐑝", "𐑔":"𐑞", "𐑕":"𐑟", "𐑖":"𐑠", "𐑗":"𐑡", "𐑘":"𐑢", "𐑙":"𐑣",
        "𐑤":"𐑮", "𐑯":"𐑥", "𐑦":"𐑰", "𐑲":"𐑱", "𐑨":"𐑧", "𐑩":"𐑪", "𐑳":"𐑴", "𐑵":"𐑫", "𐑬":"𐑶", "𐑭":"𐑷",
        "𐑸":"𐑹", "𐑺":"𐑻", "𐑼":"𐑽", "𐑿":"𐑾", "·":"⸰",

        // symbols and numbers pairs
        "0":"°", "1":"!", "2":"@", "3":"#", "4":"$", "5":"%", "6":"^", "7":"&", "8":"*", "9":"|",
        "~":"☭", "=":"+", "/":"\\", "-":"_", ":":";", "{":"}", "[":"]", "(":")", "<":">", "«":"»",
        "'":"`",

        // qwerty
        "a":"A", "b":"B", "c":"C", "d":"D", "e":"E", "f":"F", "g":"G", "h":"H", "i":"I", "j":"J",
        "k":"K", "l":"L", "m":"M", "n":"N", "o":"O", "p":"P", "q":"Q", "r":"R", "s":"S", "t":"T",
        "u":"U", "v":"V", "w":"W", "x":"X", "y":"Y", "z":"Z"
    ] )!

    // MARK: - Base maps

    /*
     SW1a:
     𐑐    𐑑    𐑒    𐑓    𐑔    𐑕    𐑖    𐑗    𐑘    𐑙
     𐑤    𐑯    𐑦    𐑲    𐑨    𐑩    𐑳    𐑵    𐑬    𐑭
     􀣊    𐑸    𐑺       􁁺       􀆛        𐑼    𐑿    ·

     SW1b:
     𐑚    𐑛    𐑜    𐑝    𐑞    𐑟    𐑠    𐑡    𐑢    𐑣
     𐑮    𐑥    𐑰    𐑱    𐑧    𐑪    𐑴    𐑫    𐑶    𐑷
     􀣊    𐑹    𐑻       􁁺       􀆛        𐑽    𐑾    ⸰⁠⁠
     */
    static let shavianMap = [
        "𐑐", "𐑑", "𐑒", "𐑓", "𐑔", "𐑕", "𐑖", "𐑗", "𐑘", "𐑙",
        "𐑤", "𐑯", "𐑦", "𐑲", "𐑨", "𐑩", "𐑳", "𐑵", "𐑬", "𐑭",
        "𐑸", "𐑺", "𐑼", "𐑿", "·"
    ]

    /*
     yes starting with 0 was a purposeful choice
     SW2a:
     0    1    2    3    4    5    6    7    8    9
     ~    =    /    -    :    {    [    (    <    «
     􀣊    .    ,       􁁺       􀆛        !    ?    ‘

     SW2b:
     °    !    @    #    $    %    ^    &    *    |
     ☭    +    \    _    ;    }    ]    )    >    »
     􀣊    .    ,       􁁺       􀆛        !    ?    `
     */
    static let symbolsMap: [String] = [
        "0", "1", "2", "3", "4", "5", "6", "7", "8", "9",
        "~", "=", "/", "-", ":", "{", "[", "(", "<", "«",
        ".", ",", "!", "?", "'"
    ]

    static let qwertyMap: [String] = [
        "q", "w", "e", "r", "t", "y", "u", "i", "o", "p",
        "a", "s", "d", "f", "g", "h", "j", "k", "l",
        "z", "x", "c", "v", "b", "n", "m"
    ]

    // MARK: - Hold menus

    // first option is what you get if you release without dragging
    static let holdOptions: [String: [String]] = [
        "·": ["·", ",", ".", "!", "?", "«", "»", "⸰"],
        "⸰": ["⸰", ",", ".", "!", "?", "«", "»", "·"],
    ]

    // qwerty space: hold for quick punctuation
    static let qwertySpaceHoldOptions = [".", ",", "!", "?", "'", "\"", "-", ":"]

    // MARK: - Rows

    static func rows(for mode: KeyboardMode, leftDelete: Bool, shifted: Bool = false) -> [[KeySpec]] {
        switch mode {
        case .shavian1, .shavian2:
            return twentyFiveKeyRows(base: shavianMap, alternate: mode == .shavian2, leftDelete: leftDelete)
        case .symbols1, .symbols2:
            return twentyFiveKeyRows(base: symbolsMap, alternate: mode == .symbols2, leftDelete: leftDelete)
        case .qwerty:
            return qwertyRows(shifted: shifted)
        }
    }

    // shavian + symbols share the same shape: 10 / 10 / SW + 2 + [SPC DEL] + 3
    private static func twentyFiveKeyRows(base: [String], alternate: Bool, leftDelete: Bool) -> [[KeySpec]] {
        // the b submode is just the a map pushed through the pair dict
        let keys = alternate ? base.map { pairDict[from: $0] ?? $0 } : base
        let chars = keys.map { key in
            KeySpec(kind: .char(key, alt: alternate ? pairDict[to: key] : pairDict[from: key]),
                    holdOptions: holdOptions[key])
        }

        let space = KeySpec(kind: .space, width: .double)
        let delete = KeySpec(kind: .delete(cursorDrag: true), width: .double)
        let middle = leftDelete ? [delete, space] : [space, delete]

        return [
            Array(chars[0..<10]),
            Array(chars[10..<20]),
            [KeySpec(kind: .switcher)] + chars[20..<22] + middle + chars[22..<25]
        ]
    }

    // keeps the 3x10 grid: space is 1x, quick punctuation lives on its hold menu
    private static func qwertyRows(shifted: Bool) -> [[KeySpec]] {
        // shifted keys are the uppercase side of the pair dict, no double tap alt
        let chars = qwertyMap.map { key in
            shifted ? KeySpec(kind: .char(pairDict[from: key] ?? key, alt: nil))
                    : KeySpec(kind: .char(key, alt: pairDict[to: key]))
        }
        return [
            Array(chars[0..<10]),
            [KeySpec(kind: .switcher)] + chars[10..<19],
            [KeySpec(kind: .shift)] + chars[19..<26]
                + [KeySpec(kind: .space, holdOptions: qwertySpaceHoldOptions), KeySpec(kind: .delete(cursorDrag: false))]
        ]
    }
}
