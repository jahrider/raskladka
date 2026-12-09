import CoreGraphics
import Foundation

/// Печать синтетических нажатий. Свои события помечаем, чтобы перехватчик их пропускал.
final class EventPoster {
    static let marker: Int64 = 0x5241_534B // «RASK»

    private let source = CGEventSource(stateID: .privateState)

    static func isSynthetic(_ e: CGEvent) -> Bool {
        e.getIntegerValueField(.eventSourceUserData) == marker
    }

    private func post(_ e: CGEvent?) {
        guard let e else { return }
        e.setIntegerValueField(.eventSourceUserData, value: Self.marker)
        e.post(tap: .cghidEventTap)
    }

    func key(_ code: UInt16, flags: CGEventFlags = [], down: Bool) {
        let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
        e?.flags = flags
        post(e)
    }

    /// Нажать и отпустить клавишу.
    func press(_ code: UInt16, flags: CGEventFlags = []) {
        key(code, flags: flags, down: true)
        key(code, flags: flags, down: false)
    }

    func backspace(_ count: Int) {
        for _ in 0..<max(0, count) { press(51) }
    }

    /// Напечатать текст. Каждому символу передаём код его клавиши (если известен),
    /// чтобы программы, которые смотрят на код, тоже получили правильную клавишу.
    func type(_ text: String, keyCodes: [UInt16] = []) {
        for (i, ch) in text.enumerated() {
            let code = i < keyCodes.count ? keyCodes[i] : 0
            for down in [true, false] {
                post(unicodeEvent(String(ch), keyCode: code, down: down))
            }
        }
    }

    /// Только нажатие (отпускание придёт от физической клавиши).
    func typeDown(_ text: String, keyCode: UInt16) {
        post(unicodeEvent(text, keyCode: keyCode, down: true))
    }

    /// Отправить копию события (проглоченный пробел/Enter) после замены.
    func repost(_ event: CGEvent) {
        post(event.copy())
    }

    private func unicodeEvent(_ s: String, keyCode: UInt16, down: Bool) -> CGEvent? {
        guard let e = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: down) else { return nil }
        let units = Array(s.utf16)
        e.flags = []
        units.withUnsafeBufferPointer { buf in
            e.keyboardSetUnicodeString(stringLength: buf.count, unicodeString: buf.baseAddress)
        }
        return e
    }
}
