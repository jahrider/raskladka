import AppKit
import ApplicationServices
import RaskladkaCore

/// Чем закончилась попытка заменить выделенный текст.
enum SelectionOutcome {
    /// ⌘C ничего не скопировал — выделения не было.
    case nothingCopied
    /// Скопировал, но менять нечего.
    case unchanged
    /// Заменили; раскладка результата, если её надо включить.
    case replaced(Lang?)
}

/// Работа с выделенным текстом в любой программе: ⌘C → преобразование → ⌘V,
/// после чего прежнее содержимое буфера обмена возвращается на место.
final class SelectionService {
    private let poster: EventPoster
    private var accessibilityEnabled: Set<pid_t> = []

    /// Редакторы кода, которые по ⌘C без выделения копируют всю строку: в них проверять
    /// выделение через буфер обмена нельзя.
    static func copiesLineWithoutSelection(_ bundleID: String?) -> Bool {
        guard let id = bundleID else { return false }
        let editors: Set<String> = [
            "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders", "com.todesktop.230313mzl4w4u92",
            "com.exafunction.windsurf", "dev.zed.Zed", "com.sublimetext.3", "com.sublimetext.4",
            "com.google.android.studio",
        ]
        return editors.contains(id) || id.hasPrefix("com.jetbrains.")
    }

    /// Терминалы: выделение мышью в них — не текстовый курсор, ⌘V печатает туда, где курсор,
    /// а не вместо выделенного. Warp сюда не входит: его строка ввода — обычный редактор.
    static func isTerminal(_ bundleID: String?) -> Bool {
        guard let id = bundleID else { return false }
        let terminals: Set<String> = [
            "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "org.alacritty",
            "io.alacritty", "net.kovidgoyal.kitty", "com.github.wez.wezterm", "co.zeit.hyper", "org.tabby",
        ]
        return terminals.contains(id)
    }

    /// Spotlight: на новых macOS это процесс com.apple.campo, на прежних — com.apple.Spotlight.
    static let spotlightIDs: Set<String> = ["com.apple.campo", "com.apple.Spotlight"]

    /// Открыта ли панель Spotlight — на случай, когда поле не отвечает на запросы доступности.
    /// Панель не делает программу «передней», поэтому смотрим, чьи окна на экране.
    static func isSpotlightOpen() -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        return list.contains { w in
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t,
                  let b = w[kCGWindowBounds as String] as? [String: Any],
                  let width = b["Width"] as? Double, let height = b["Height"] as? Double,
                  width > 300, height > 40, // не значок в строке меню
                  let id = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier else { return false }
            return spotlightIDs.contains(id)
        }
    }

    /// Программы на Electron (Claude, Slack, Discord, Notion…) отдают дерево доступности —
    /// а с ним и выделенный текст — только если их об этом попросить. Возвращает true, если
    /// попросили сейчас впервые (ответ появится через долю секунды).
    func enableAccessibility(pid: pid_t) -> Bool {
        guard !accessibilityEnabled.contains(pid) else { return false }
        accessibilityEnabled.insert(pid)
        let app = AXUIElementCreateApplication(pid)
        return AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue) == .success
    }

    init(poster: EventPoster) {
        self.poster = poster
    }

    private let system: AXUIElement = {
        let s = AXUIElementCreateSystemWide()
        // запросы идут из перехватчика клавиатуры — зависшая программа не должна его тормозить
        AXUIElementSetMessagingTimeout(s, 0.1)
        return s
    }()

    /// Поле ввода, в котором сейчас курсор (в любой программе).
    private func focusedElement() -> AXUIElement? {
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        return (focused as! AXUIElement) // тип проверен выше
    }

    /// Есть ли выделенный текст в активном поле. nil — программа не сообщает
    /// (часть Electron-приложений), тогда узнать можно только через буфер обмена.
    func hasSelectedText() -> Bool? {
        guard let element = focusedElement() else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &value) == .success,
              let text = value as? String else { return nil }
        return !text.isEmpty
    }

    /// Подсказка-автодополнение за курсором (Spotlight, адресная строка браузера, адрес в Почте):
    /// программа дописывает вариант после набранного и выделяет его до конца поля. Первый ⌫
    /// стирает подсказку, а не букву, — его надо нажать на один раз больше.
    /// Возвращает выделенную длину до конца поля (0 — подсказки нет) и программу; nil — поле не сообщает.
    func inlineCompletion() -> (length: Int, app: String?)? {
        guard let element = focusedElement() else { return nil }
        var pid: pid_t = 0
        let app = AXUIElementGetPid(element, &pid) == .success
            ? NSRunningApplication(processIdentifier: pid)?.bundleIdentifier : nil
        var rangeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
              let rangeRef, CFGetTypeID(rangeRef) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(rangeRef as! AXValue, .cfRange, &range) else { return nil } // тип проверен выше
        guard range.length > 0 else { return (0, app) }
        // только выделение, которое доходит до конца текста, — так выглядит подсказка
        var total: Int?
        var countRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXNumberOfCharactersAttribute as CFString, &countRef) == .success,
           let n = countRef as? Int {
            total = n
        } else {
            var valueRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &valueRef) == .success,
               let text = valueRef as? String {
                total = (text as NSString).length
            }
        }
        guard let total else { return nil }
        return (range.location + range.length == total ? range.length : 0, app)
    }

    /// Заменить выделенный текст результатом `transform` (nil — оставить как есть).
    func replaceSelection(_ transform: @escaping (String) -> (String, Lang?)?,
                          completion: @escaping (SelectionOutcome) -> Void) {
        let pb = NSPasteboard.general
        let saved = snapshot(pb)
        let before = pb.changeCount
        poster.press(8, flags: .maskCommand) // ⌘C
        waitFor({ pb.changeCount != before }, timeout: 0.6) { [weak self] copied in
            guard let self else { return }
            guard copied else { completion(.nothingCopied); return }
            guard let text = pb.string(forType: .string), !text.isEmpty,
                  let (out, lang) = transform(text), out != text else {
                self.restore(saved, to: pb)
                completion(.unchanged)
                return
            }
            pb.clearContents()
            pb.setString(out, forType: .string)
            let ours = pb.changeCount
            self.poster.press(9, flags: .maskCommand) // ⌘V
            completion(.replaced(lang))
            // вернуть буфер обмена, когда программа уже вставила текст
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                if pb.changeCount == ours { self.restore(saved, to: pb) }
            }
        }
    }

    /// Скопировать выделенное (⌘C) и сразу вернуть буфер обмена как было.
    /// nil — ничего не скопировалось или скопировалась пустота.
    func copySelection(completion: @escaping (String?) -> Void) {
        let pb = NSPasteboard.general
        let saved = snapshot(pb)
        let before = pb.changeCount
        poster.press(8, flags: .maskCommand) // ⌘C
        waitFor({ pb.changeCount != before }, timeout: 0.6) { [weak self] copied in
            guard let self else { return }
            guard copied else { completion(nil); return }
            let text = pb.string(forType: .string)
            self.restore(saved, to: pb)
            completion(text?.isEmpty == false ? text : nil)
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
