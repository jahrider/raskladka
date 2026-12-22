import Carbon
import Foundation
import RaskladkaCore

/// `Raskladka --self-test` — проверка без прав доступа и без окон (запускается в CI
/// на собранном .app): словари из бандла, таблицы системных раскладок через
/// TIS/UCKeyTranslate и сквозное исправление набора на этих таблицах.
final class SelfTest {
    private var failures = 0

    static func run() -> Int32 { SelfTest().runAll() }

    private func check(_ ok: Bool, _ what: String) {
        print((ok ? "✓ " : "✗ ") + what)
        if !ok { failures += 1 }
    }

    private func runAll() -> Int32 {
        guard let dir = AppController.dictionaryDirectory(),
              let ru = try? LanguageModel.load(lang: .ru, url: dir.appendingPathComponent("ru.tsv")),
              let en = try? LanguageModel.load(lang: .en, url: dir.appendingPathComponent("en.tsv")) else {
            check(false, "словари не загрузились")
            return 1
        }
        check(true, "словари загружены из \(dir.path)")
        print("  тип клавиатуры: \(LMGetKbdType())")
        print("  защищённый ввод: " + (SecureInput.isOn ? "включён — \(SecureInput.ownerName() ?? "?")" : "нет"))
        let detector = Detector(ru: ru, en: en)

        guard let us = systemTable("com.apple.keylayout.US", .en) else { return finish() }
        compareLetters(us, LayoutTable.usANSI())

        // «Русская — ПК» совпадает со встроенной таблицей полностью, у «Русской» (Apple)
        // другие знаки препинания, поэтому для неё — только буквы.
        let russian: [(id: String, builtin: LayoutTable, punctuation: Bool)] = [
            ("com.apple.keylayout.RussianWin", .russianPC(), true),
            ("com.apple.keylayout.Russian", .russianApple(), false),
        ]
        for (id, builtin, punctuation) in russian {
            guard let r = systemTable(id, .ru) else { continue }
            compareLetters(r, builtin)
            let tables: [Lang: LayoutTable] = [.en: us, .ru: r]
            let name = "US + " + id.replacingOccurrences(of: "com.apple.keylayout.", with: "")
            expect(tables, detector, name, keys: "ghbdtn ", in: .en, gives: "привет ")
            expect(tables, detector, name, keys: "ntcn ", in: .en, gives: "тест ")
            expect(tables, detector, name, keys: "руддщ цщкдв ", in: .ru, gives: "hello world ")
            expect(tables, detector, name, keys: "hello world ", in: .en, gives: "hello world ")
            expect(tables, detector, name, keys: "привет мир ", in: .ru, gives: "привет мир ")
            expect(tables, detector, name, keys: "z ljvf rfr ltkf ", in: .en, gives: "я дома как дела ")
            expect(tables, detector, name, keys: "Yt gthtrk.xftn ", in: .en, gives: "Не переключает ")
            expect(tables, detector, name, keys: "/учше ", in: .ru, gives: "/exit ")
            if punctuation {
                expect(tables, detector, name, keys: "z ljvf? rfr ltkf ", in: .en, gives: "я дома, как дела ")
            }
            let conv = TextTransforms.convertLayout("ghbdtn vbh", tables: tables)
            check(conv?.0 == "привет мир" && conv?.1 == .ru,
                  "\(name): выделенное «ghbdtn vbh» → «\(conv?.0 ?? "—")»")
            // знаки без букв: «10» + ⇧4 в русской раскладке → те же клавиши в английской
            if let pct = r.character(for: KeyStroke(21, shift: true)) {
                let typed = "10" + String(pct)
                let sym = TextTransforms.convertLayout(typed, tables: tables, fallback: .ru)
                check(sym?.0 == "10$", "\(name): выделенное «\(typed)» → «\(sym?.0 ?? "—")»")
            }
        }
        return finish()
    }

    private func finish() -> Int32 {
        print(failures == 0 ? "Самопроверка пройдена" : "Самопроверка: ошибок — \(failures)")
        return failures == 0 ? 0 : 1
    }

    /// Таблица установленной в системе раскладки (даже если она не включена).
    private func systemTable(_ id: String, _ lang: Lang) -> LayoutTable? {
        let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
        guard let cf = TISCreateInputSourceList(filter, true)?.takeRetainedValue(),
              let list = cf as? [TISInputSource], let src = list.first,
              let table = InputSources.layoutTable(of: src, id: id, lang: lang) else {
            check(false, "раскладка \(id) не найдена")
            return nil
        }
        return table
    }

    /// Буквы системной раскладки должны стоять на тех же клавишах, что во встроенной
    /// таблице (по ней написаны тесты). Остальные расхождения — только для сведения.
    private func compareLetters(_ system: LayoutTable, _ builtin: LayoutTable) {
        var letters: [String] = []
        var other: [String] = []
        for code in InputSources.printableKeyCodes {
            for shift in [false, true] {
                let s = KeyStroke(code, shift: shift)
                guard let b = builtin.character(for: s) else { continue }
                let a = system.character(for: s)
                if a == b { continue }
                let line = "\(code)\(shift ? "⇧" : ""): «\(a.map(String.init) ?? "—")» вместо «\(b)»"
                if b.isLetter, b != "ё", b != "Ё" { letters.append(line) } else { other.append(line) }
            }
        }
        check(letters.isEmpty, "\(system.id): буквы на своих местах" +
              (letters.isEmpty ? "" : " — " + letters.joined(separator: ", ")))
        if !other.isEmpty { print("  отличия в знаках (не ошибка): " + other.joined(separator: ", ")) }
    }

    /// Набрать `keys` (символы раскладки `start`) так, как это сделал бы человек,
    /// применяя замены движка, и сравнить итоговый текст.
    private func expect(_ tables: [Lang: LayoutTable], _ detector: Detector, _ name: String,
                        keys: String, in start: Lang, gives expected: String) {
        let engine = TypingEngine(tables: tables)
        engine.detector = detector
        var layout = start
        var text = ""
        let keyTable = tables[start]!
        for ch in keys {
            guard let stroke = keyTable.stroke(for: ch) else {
                check(false, "\(name): нет клавиши для «\(ch)»")
                return
            }
            let produced = tables[layout]?.character(for: stroke).map(String.init) ?? ""
            guard let r = engine.type(stroke, layout: layout) else {
                text += produced
                continue
            }
            text.removeLast(min(r.deleteCount, text.count))
            text += r.text
            switch r.trigger {
            case .none, .swallow: break
            case .repost: text += produced
            case .replace(let s): text += s
            }
            if let l = r.switchTo { layout = l }
        }
        check(text == expected, "\(name): «\(keys)» → «\(text)»" + (text == expected ? "" : ", ждали «\(expected)»"))
    }
}
