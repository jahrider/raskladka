import AppKit
import Carbon
import RaskladkaCore

/// Системные раскладки: какие включены, какая сейчас, переключение и
/// таблицы «клавиша → символ» через UCKeyTranslate.
final class InputSources {
    struct Source {
        let ref: TISInputSource
        let id: String
        let name: String
        let lang: Lang
        let table: LayoutTable
    }

    private(set) var byLang: [Lang: Source] = [:]
    /// Включённые раскладки изменились (добавили/убрали) или выбрана другая раскладка того же языка.
    var onTablesChanged: (() -> Void)?
    /// Пользователь или программа переключили раскладку.
    var onSelectionChanged: (() -> Void)?

    private var lastUsed: [Lang: String] = [:]
    private var observers: [NSObjectProtocol] = []

    init() {
        if let cur = currentSourceRef(), let id = string(cur, kTISPropertyInputSourceID), let lang = language(of: cur) {
            lastUsed[lang] = id
        }
        reload()
        let dnc = DistributedNotificationCenter.default()
        observers.append(dnc.addObserver(
            forName: NSNotification.Name(kTISNotifyEnabledKeyboardInputSourcesChanged as String),
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.reload()
            self?.onTablesChanged?()
        })
        observers.append(dnc.addObserver(
            forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil, queue: .main
        ) { [weak self] _ in
            _ = self?.currentLang()
            self?.onSelectionChanged?()
        })
    }

    var tables: [Lang: LayoutTable] { byLang.mapValues(\.table) }
    var isComplete: Bool { byLang[.ru] != nil && byLang[.en] != nil }

    /// Перечитать включённые раскладки. Для каждого языка берём текущую,
    /// затем последнюю использованную, затем первую в списке.
    func reload() {
        let filter = [kTISPropertyInputSourceCategory as String: kTISCategoryKeyboardInputSource as String] as CFDictionary
        guard let cf = TISCreateInputSourceList(filter, false)?.takeRetainedValue(),
              let list = cf as? [TISInputSource] else { return }
        var candidates = list
        if let cur = currentSourceRef() { candidates.insert(cur, at: 0) }
        var found: [Lang: Source] = [:]
        // сначала последние использованные
        for src in candidates {
            guard let id = string(src, kTISPropertyInputSourceID), let lang = language(of: src),
                  found[lang] == nil, lastUsed[lang] == id, let s = makeSource(src, lang: lang) else { continue }
            found[lang] = s
        }
        for src in candidates {
            guard let lang = language(of: src), found[lang] == nil, let s = makeSource(src, lang: lang) else { continue }
            found[lang] = s
        }
        byLang = found
    }

    /// Язык текущей раскладки (nil — сейчас не русская и не английская).
    @discardableResult
    func currentLang() -> Lang? {
        guard let cur = currentSourceRef(), let id = string(cur, kTISPropertyInputSourceID) else { return nil }
        for (lang, s) in byLang where s.id == id { return lang }
        // другая раскладка того же языка (например, вторая английская) — переходим на неё
        guard let lang = language(of: cur), let s = makeSource(cur, lang: lang) else { return nil }
        byLang[lang] = s
        lastUsed[lang] = id
        onTablesChanged?()
        return lang
    }

    func select(_ lang: Lang) {
        guard let s = byLang[lang] else { return }
        TISSelectInputSource(s.ref)
        lastUsed[lang] = s.id
    }

    func name(of lang: Lang) -> String? { byLang[lang]?.name }

    /// Идентификатор текущей раскладки (для диагностики).
    func currentSourceID() -> String? {
        currentSourceRef().flatMap { string($0, kTISPropertyInputSourceID) }
    }

    // MARK: - TIS

    private func currentSourceRef() -> TISInputSource? {
        TISCopyCurrentKeyboardInputSource()?.takeRetainedValue()
    }

    private func string(_ src: TISInputSource, _ key: CFString) -> String? {
        guard let p = TISGetInputSourceProperty(src, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(p).takeUnretainedValue() as String
    }

    private func bool(_ src: TISInputSource, _ key: CFString) -> Bool {
        guard let p = TISGetInputSourceProperty(src, key) else { return false }
        return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(p).takeUnretainedValue())
    }

    private func language(of src: TISInputSource) -> Lang? {
        guard string(src, kTISPropertyInputSourceType) == (kTISTypeKeyboardLayout as String),
              bool(src, kTISPropertyInputSourceIsSelectCapable),
              let p = TISGetInputSourceProperty(src, kTISPropertyInputSourceLanguages),
              let langs = Unmanaged<CFArray>.fromOpaque(p).takeUnretainedValue() as? [String],
              let first = langs.first else { return nil }
        if first.hasPrefix("ru") { return .ru }
        if first.hasPrefix("en") { return .en }
        return nil
    }

    private func makeSource(_ src: TISInputSource, lang: Lang) -> Source? {
        guard let id = string(src, kTISPropertyInputSourceID),
              let table = Self.layoutTable(of: src, id: id, lang: lang) else { return nil }
        let name = string(src, kTISPropertyLocalizedName) ?? id
        return Source(ref: src, id: id, name: name, lang: lang, table: table)
    }

    /// Таблица «клавиша → символ» раскладки, как её печатает система на этой клавиатуре.
    static func layoutTable(of src: TISInputSource, id: String, lang: Lang) -> LayoutTable? {
        guard let p = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(p).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return nil }
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        var plain: [UInt16: Character] = [:]
        var shifted: [UInt16: Character] = [:]
        // «Русская — ПК» на ⇧` печатает латинскую «Ë» (U+00CB) — в русском слове нужна кириллическая «Ё»
        func fix(_ c: Character) -> Character {
            guard lang == .ru else { return c }
            switch c {
            case "\u{00CB}": return "Ё"
            case "\u{00EB}": return "ё"
            default: return c
            }
        }
        for code in printableKeyCodes {
            if let c = translate(layout, code, shift: false) { plain[code] = fix(c) }
            if let c = translate(layout, code, shift: true) { shifted[code] = fix(c) }
        }
        return LayoutTable(id: id, lang: lang, plain: plain, shifted: shifted)
    }

    /// Печатные клавиши основного блока: буквы, цифры, знаки, пробел
    /// (без Return = 36 и Tab = 48).
    static let printableKeyCodes: [UInt16] = (0...50).map(UInt16.init).filter { $0 != 36 && $0 != 48 }

    private static func translate(_ layout: UnsafePointer<UCKeyboardLayout>, _ code: UInt16, shift: Bool) -> Character? {
        let mods = shift ? UInt32((shiftKey >> 8) & 0xFF) : 0
        let kbd = UInt32(LMGetKbdType())
        var chars = [UniChar](repeating: 0, count: 4)
        var len = 0
        var dead: UInt32 = 0
        // мёртвые клавиши (апостроф в «U.S. International» и т. п.) не печатают символ сразу — пропускаем их
        var status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), mods, kbd, 0, &dead, 4, &len, &chars)
        if status == noErr, len == 0, dead != 0 { return nil }
        dead = 0
        status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), mods, kbd,
                                OptionBits(1) /* kUCKeyTranslateNoDeadKeysMask */, &dead, 4, &len, &chars)
        guard status == noErr, len > 0 else { return nil }
        let s = String(utf16CodeUnits: chars, count: len)
        guard s.count == 1, let c = s.first, let scalar = c.unicodeScalars.first, scalar.value >= 0x20, scalar.value != 0x7F else {
            return nil
        }
        return c
    }
}
