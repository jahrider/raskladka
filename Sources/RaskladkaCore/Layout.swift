import Foundation

/// Язык раскладки. Приложение работает с парой «русская ↔ английская».
public enum Lang: String, Codable, CaseIterable, Sendable {
    case ru, en

    public var other: Lang { self == .ru ? .en : .ru }
    public var title: String { self == .ru ? "RU" : "EN" }
}

/// Одно нажатие клавиши: физическая клавиша + состояние Shift и Caps Lock.
/// Хранится нажатие, а не символ, — поэтому одно и то же слово можно
/// «перепечатать» в любой раскладке.
public struct KeyStroke: Hashable, Codable, Sendable {
    public var keyCode: UInt16
    public var shift: Bool
    public var caps: Bool

    public init(_ keyCode: UInt16, shift: Bool = false, caps: Bool = false) {
        self.keyCode = keyCode
        self.shift = shift
        self.caps = caps
    }
}

/// Таблица раскладки: какая клавиша какой символ печатает (без Shift и с Shift),
/// и обратный поиск «символ → клавиша».
public final class LayoutTable: @unchecked Sendable {
    public let id: String
    public let lang: Lang
    private let plain: [UInt16: Character]
    private let shifted: [UInt16: Character]
    private var reverse: [Character: KeyStroke] = [:]

    public init(id: String, lang: Lang, plain: [UInt16: Character], shifted: [UInt16: Character]) {
        self.id = id
        self.lang = lang
        self.plain = plain
        self.shifted = shifted
        for code in plain.keys.sorted() {
            if let c = plain[code], reverse[c] == nil { reverse[c] = KeyStroke(code) }
        }
        for code in shifted.keys.sorted() {
            if let c = shifted[code], reverse[c] == nil { reverse[c] = KeyStroke(code, shift: true) }
        }
    }

    /// Символ, который напечатает нажатие в этой раскладке.
    /// На Mac Caps Lock даёт заглавные буквы и вместе с Shift тоже.
    public func character(for s: KeyStroke) -> Character? {
        guard let c = s.shift ? shifted[s.keyCode] : plain[s.keyCode] else { return nil }
        if s.caps, c.isLetter {
            let up = c.uppercased()
            return up.count == 1 ? Character(up) : c
        }
        return c
    }

    /// Какой клавишей набирается символ в этой раскладке.
    public func stroke(for c: Character) -> KeyStroke? { reverse[c] }

    /// Текст, который дадут нажатия в этой раскладке (непечатаемые пропускаются).
    public func render(_ strokes: [KeyStroke]) -> String {
        String(strokes.compactMap { character(for: $0) })
    }

    /// Текст ровно по одному символу на нажатие: если в этой раскладке у клавиши
    /// нет символа, берём символ из `fallback`.
    public func renderStrict(_ strokes: [KeyStroke], fallback: LayoutTable?) -> String {
        String(strokes.map { character(for: $0) ?? fallback?.character(for: $0) ?? " " })
    }

    // MARK: - Встроенные таблицы (для тестов и на случай, если системная недоступна)

    /// Коды клавиш (kVK_ANSI_*) в порядке: ` верхний ряд, средний, нижний, цифры, обратный слэш.
    static let keyOrder: [UInt16] = [
        50,
        12, 13, 14, 15, 17, 16, 32, 34, 31, 35, 33, 30,
        0, 1, 2, 3, 5, 4, 38, 40, 37, 41, 39,
        6, 7, 8, 9, 11, 45, 46, 43, 47, 44,
        18, 19, 20, 21, 23, 22, 26, 28, 25, 29, 27, 24,
        42,
    ]

    static func make(id: String, lang: Lang, plain: String, shifted: String) -> LayoutTable {
        precondition(plain.count == keyOrder.count && shifted.count == keyOrder.count)
        var p: [UInt16: Character] = [49: " "]
        var s: [UInt16: Character] = [49: " "]
        for (i, code) in keyOrder.enumerated() {
            p[code] = plain[plain.index(plain.startIndex, offsetBy: i)]
            s[code] = shifted[shifted.index(shifted.startIndex, offsetBy: i)]
        }
        return LayoutTable(id: id, lang: lang, plain: p, shifted: s)
    }

    /// Английская ABC / U.S.
    public static func usANSI() -> LayoutTable {
        make(id: "builtin.US", lang: .en,
             plain: "`qwertyuiop[]asdfghjkl;'zxcvbnm,./1234567890-=\\",
             shifted: "~QWERTYUIOP{}ASDFGHJKL:\"ZXCVBNM<>?!@#$%^&*()_+|")
    }

    /// «Русская — ПК» (ЙЦУКЕН как на Windows).
    public static func russianPC() -> LayoutTable {
        make(id: "builtin.RussianWin", lang: .ru,
             plain: "ёйцукенгшщзхъфывапролджэячсмитьбю.1234567890-=\\",
             shifted: "ЁЙЦУКЕНГШЩЗХЪФЫВАПРОЛДЖЭЯЧСМИТЬБЮ,!\"№;%:?*()_+/")
    }

    /// «Русская» (раскладка Apple по умолчанию): буквы как в «ПК», но знаки на цифрах другие
    /// (⇧4 — «%», ⇧5 — «:», ⇧6 — «,», ⇧7 — «.», ⇧8 — «;»), «ё» — справа, у Enter.
    public static func russianApple() -> LayoutTable {
        make(id: "builtin.Russian", lang: .ru,
             plain: "]йцукенгшщзхъфывапролджэячсмитьбю/1234567890-=ё",
             shifted: "[ЙЦУКЕНГШЩЗХЪФЫВАПРОЛДЖЭЯЧСМИТЬБЮ?!\"№%:,.;()_+Ё")
    }
}
