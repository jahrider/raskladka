import Foundation

/// Символы, набранные с клавиатуры прямо перед курсором (с тех пор, как курсор последний раз
/// прыгал: стрелки, Enter, другая программа). В терминале выделение мышью нельзя заменить
/// вставкой — ⌘V печатает туда, где курсор. Зная, что стоит перед курсором, можно дойти до
/// выделенного стрелками, стереть его и напечатать исправленное.
public struct LineBuffer: Sendable {
    public private(set) var text: [Character] = []
    public var limit = 2000

    public init() {}

    public mutating func append(_ s: String) {
        text.append(contentsOf: s)
        if text.count > limit { text.removeFirst(text.count - limit) }
    }

    /// ⌫: если стёрли больше, чем знаем, оставшееся перед курсором неизвестно — но и в
    /// буфере ничего не останется, так что он по-прежнему верен.
    public mutating func delete(_ count: Int) {
        text.removeLast(min(count, text.count))
    }

    public mutating func clear() { text = [] }

    /// Выделенное заменили на `new` (курсор вернулся туда же, где был).
    public mutating func replace(_ range: Range<Int>, with new: String) {
        guard range.lowerBound >= 0, range.upperBound <= text.count else { clear(); return }
        text.replaceSubrange(range, with: Array(new))
    }

    /// Замена, которую напечатал движок; `typed` — символ клавиши, вызвавшей замену.
    public mutating func apply(_ r: Replacement, typed: String?) {
        delete(r.deleteCount)
        append(r.text)
        switch r.trigger {
        case .none, .swallow: break
        case .replace(let s): append(s)
        case .repost:
            if let typed { append(typed) } else { clear() }
        }
    }

    /// Где в набранном лежит выделенное `selection` (как его скопировал терминал).
    /// Выделение могло захватить начало строки перед набранным — приглашение «❯ », «$ » —
    /// и перевод строки в конце: их не трогаем. nil — выделенное не из набранного.
    public func locate(_ selection: String) -> Range<Int>? {
        var sel = Array(selection)
        while let c = sel.last, c.isNewline { sel.removeLast() }
        guard !sel.isEmpty, !text.isEmpty else { return nil }
        // целиком внутри набранного; если таких мест несколько — ближайшее к курсору
        if sel.count <= text.count {
            for start in stride(from: text.count - sel.count, through: 0, by: -1)
            where text[start..<(start + sel.count)].elementsEqual(sel) {
                return start..<(start + sel.count)
            }
        }
        // начато раньше набранного: хвост выделения — начало набранного, а перед ним
        // целые слова (приглашение), а не половина слова
        for m in stride(from: min(sel.count - 1, text.count), through: 2, by: -1)
        where sel.suffix(m).elementsEqual(text.prefix(m)) {
            let head = sel[sel.count - m - 1]
            guard head.isWhitespace, text.prefix(m).contains(where: \.isLetter) else { continue }
            return 0..<m
        }
        return nil
    }
}
