import Foundation

/// Где оказывается курсор после сочетания с ⌘/⌃/⌥: в начале нового слова или неизвестно где.
/// От этого зависит, проверять ли следующее набранное слово.
public enum Shortcuts {
    /// `pasted` — что вставит ⌘V (nil — в буфере не текст: картинка, файл).
    public static func leavesWordStart(keyCode: UInt16, command: Bool, control: Bool, option: Bool,
                                       pasted: () -> String?) -> Bool {
        switch (command, control, option) {
        case (true, false, false):
            switch keyCode {
            case 9: // ⌘V: после картинки или текста, кончающегося пробелом/строкой, — новое слово
                guard let text = pasted() else { return true }
                return text.last.map { $0.isWhitespace || $0.isNewline } ?? true
            case 0, 123, 126, 51, 36: // ⌘A, ⌘← (начало строки), ⌘↑ (начало текста), ⌘⌫, ⌘↩ (отправить)
                return true
            default:
                return false
            }
        case (false, false, true):
            return keyCode == 51 // ⌥⌫ стирает слово целиком
        case (false, true, false):
            // ⌃A — начало строки, ⌃U / ⌃W — стереть строку / слово, ⌃C — новая строка в терминале
            return [0, 32, 13, 8].contains(keyCode)
        default:
            return false
        }
    }
}
