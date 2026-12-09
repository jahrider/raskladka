import AppKit
import ApplicationServices
import RaskladkaCore

/// Работа с выделенным текстом в любой программе: ⌘C → преобразование → ⌘V,
/// после чего прежнее содержимое буфера обмена возвращается на место.
final class SelectionService {
    private let poster: EventPoster

    init(poster: EventPoster) {
        self.poster = poster
    }

    /// Есть ли выделенный текст в активном поле. nil — программа не сообщает
    /// (часть Electron-приложений), тогда узнать можно только через буфер обмена.
    func hasSelectedText() -> Bool? {
        let system = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let element = focused as! AXUIElement // тип проверен выше
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &value) == .success,
              let text = value as? String else { return nil }
        return !text.isEmpty
    }

    /// Заменить выделенный текст результатом `transform` (nil — оставить как есть).
    /// `completion` получает раскладку результата, если её надо включить.
    func replaceSelection(_ transform: @escaping (String) -> (String, Lang?)?, completion: @escaping (Lang?) -> Void) {
        let pb = NSPasteboard.general
        let saved = snapshot(pb)
        let before = pb.changeCount
        poster.press(8, flags: .maskCommand) // ⌘C
        waitFor({ pb.changeCount != before }, timeout: 0.6) { [weak self] copied in
            guard let self else { return }
            guard copied else { completion(nil); return }
            guard let text = pb.string(forType: .string), !text.isEmpty,
                  let (out, lang) = transform(text), out != text else {
                self.restore(saved, to: pb)
                completion(nil)
                return
            }
            pb.clearContents()
            pb.setString(out, forType: .string)
            let ours = pb.changeCount
            self.poster.press(9, flags: .maskCommand) // ⌘V
            completion(lang)
            // вернуть буфер обмена, когда программа уже вставила текст
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                if pb.changeCount == ours { self.restore(saved, to: pb) }
            }
        }
    }

    // MARK: - Буфер обмена

    private typealias Snapshot = [[(NSPasteboard.PasteboardType, Data)]]

    private func snapshot(_ pb: NSPasteboard) -> Snapshot {
        (pb.pasteboardItems ?? []).map { item in
            item.types.compactMap { t in item.data(forType: t).map { (t, $0) } }
        }
    }

    private func restore(_ snap: Snapshot, to pb: NSPasteboard) {
        pb.clearContents()
        guard !snap.isEmpty else { return }
        let items: [NSPasteboardItem] = snap.map { pairs in
            let item = NSPasteboardItem()
            for (t, d) in pairs { item.setData(d, forType: t) }
            return item
        }
        pb.writeObjects(items)
    }

    private func waitFor(_ condition: @escaping () -> Bool, timeout: TimeInterval, then: @escaping (Bool) -> Void) {
        let deadline = Date().addingTimeInterval(timeout)
        func check() {
            if condition() { then(true); return }
            if Date() > deadline { then(false); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { check() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { check() }
    }
}
