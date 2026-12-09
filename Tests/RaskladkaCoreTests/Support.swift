import Foundation
@testable import RaskladkaCore

/// Пути к ресурсам репозитория (тесты запускаются из исходников).
enum Repo {
    static let root: URL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let dictionaries = root.appendingPathComponent("Resources/Dictionaries")
    static let fixtures = root.appendingPathComponent("Tests/RaskladkaCoreTests/Fixtures")
}

/// Словари грузятся долго — один раз на весь прогон.
enum Shared {
    static let ru = try! LanguageModel.load(lang: .ru, url: Repo.dictionaries.appendingPathComponent("ru.tsv"))
    static let en = try! LanguageModel.load(lang: .en, url: Repo.dictionaries.appendingPathComponent("en.tsv"))
    static let tables: [Lang: LayoutTable] = [.en: .usANSI(), .ru: .russianPC()]

    static func detector() -> Detector { Detector(ru: ru, en: en) }
}

/// Нажатия для набора текста `text` в раскладке `table`.
func strokes(_ text: String, _ table: LayoutTable) -> [KeyStroke] {
    text.map { ch in
        guard let s = table.stroke(for: ch) else { fatalError("нет клавиши для «\(ch)» в \(table.id)") }
        return s
    }
}

/// Имитация текстового поля: применяет замены движка и показывает итоговый текст.
final class FakeField {
    var text = ""
    var layout: Lang
    let engine: TypingEngine
    var replacements: [Replacement] = []

    init(engine: TypingEngine, layout: Lang = .en) {
        self.engine = engine
        self.layout = layout
    }

    var table: LayoutTable { engine.tables[layout]! }

    func apply(_ r: Replacement, triggerText: String?) {
        replacements.append(r)
        text.removeLast(min(r.deleteCount, text.count))
        text += r.text
        switch r.trigger {
        case .none, .swallow: break
        case .repost: text += triggerText ?? ""
        case .replace(let s): text += s
        }
        if let l = r.switchTo { layout = l }
    }

    /// Печатает символы так, как будто пользователь нажимает клавиши в текущей раскладке.
    /// `keysOf` — текст, по которому определяются клавиши (в раскладке `keysLayout`).
    func type(keys: String, as keysLayout: Lang? = nil) {
        let t = engine.tables[keysLayout ?? layout]!
        for s in strokes(keys, t) {
            let produced = table.character(for: s).map(String.init) ?? ""
            if let r = engine.type(s, layout: layout) {
                apply(r, triggerText: produced)
            } else {
                text += produced
            }
        }
    }

    func enter() {
        let s = KeyStroke(36)
        if let r = engine.lineBreak(s) { apply(r, triggerText: "\n") } else { text += "\n" }
    }

    func backspace(_ n: Int = 1) {
        for _ in 0..<n {
            engine.backspace()
            if !text.isEmpty { text.removeLast() }
        }
    }

    @discardableResult
    func hotkey() -> Bool {
        guard let r = engine.toggleWord() else { return false }
        apply(r, triggerText: nil)
        return true
    }

    func switchLayout(_ l: Lang) { layout = l }
}
