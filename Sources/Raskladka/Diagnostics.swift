import AppKit
import RaskladkaCore

/// Отчёт о состоянии программы, чтобы понять, почему не исправляет. Набранного текста в нём нет.
extension AppController {
    func diagnostics() -> String {
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        let time = DateFormatter()
        time.dateFormat = "HH:mm:ss"
        var lines: [String] = []
        lines.append("Раскладка \(AppInfo.version) · macOS \(os)")
        lines.append("Разрешение «Универсальный доступ»: " + (hasPermission ? "есть" : "НЕТ"))

        var tap = !isMonitoring ? "НЕ ЗАПУЩЕН" : (monitor.isEnabled ? "работает" : "ВЫКЛЮЧЕН СИСТЕМОЙ")
        if monitor.disabledCount > 0, let at = monitor.lastDisabled {
            tap += "; система выключала его \(monitor.disabledCount) раз, последний — в \(time.string(from: at))"
        }
        lines.append("Перехватчик клавиш: " + tap)

        let uptime = Int(Date().timeIntervalSince(startedAt) / 60)
        var keys = "клавиш увидено за \(uptime) мин: \(keysSeen)"
        if let at = lastKeyAt { keys += ", последняя \(Int(Date().timeIntervalSince(at))) с назад" }
        lines.append(keys + "; исправлений: \(replacementsDone)")
        if let lastFix { lines.append("Последняя замена: " + lastFix) }

        lines.append("Защищённый ввод: " + (secureInputOn ? "ВКЛЮЧЁН — «\(secureInputOwner ?? "кем — неизвестно")»" : "нет"))

        let cur = sources.currentSourceID() ?? "?"
        let lang = sources.currentLang().map { $0 == .ru ? "русская" : "английская" } ?? "НЕ РУССКАЯ И НЕ АНГЛИЙСКАЯ"
        lines.append("Раскладка сейчас: \(cur) (\(lang))")
        for l in [Lang.ru, .en] {
            let title = l == .ru ? "Русская" : "Английская"
            if let s = sources.byLang[l] {
                lines.append("  \(title): «\(s.name)», \(s.id), таблица \(s.table.id)")
            } else {
                lines.append("  \(title): НЕ НАЙДЕНА")
            }
        }

        let s = settings
        if let id = frontmostBundleID {
            let here = !s.autocorrect ? "выключено везде" : (s.isExcluded(id) ? "ВЫКЛЮЧЕНО (в исключениях)" : "включено")
            lines.append("Программа: «\(frontmostName ?? AppInfo.name(for: id))» (\(id)) — автоисправление: \(here)")
        }
        lines.append("Автоисправление: \(s.autocorrect ? "включено" : "ВЫКЛЮЧЕНО"), раннее: \(yes(s.earlyCorrection)), "
                     + "одна буква: \(yes(s.singleLetters)), словари: \(dictionariesReady ? "загружены" : "НЕ ЗАГРУЖЕНЫ")")
        lines.append("Переключение: \(s.switchGesture.title); исправление слова: \(s.convertGesture.title); "
                     + "оба ⇧: \(yes(s.bothShiftsToggle))")
        lines.append("Исключения: " + (s.excludedApps.isEmpty ? "нет" : s.excludedApps.joined(separator: ", ")))
        lines.append("Выучено: не исправлять — \(learning.neverEntries.count), всегда исправлять — \(learning.alwaysEntries.count)")
        return lines.joined(separator: "\n")
    }

    private func yes(_ b: Bool) -> String { b ? "да" : "нет" }

    /// Скопировать отчёт и показать его.
    func copyDiagnostics() {
        let text = diagnostics()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Диагностика скопирована"
        alert.informativeText = text + "\n\nВставьте её в сообщение разработчику (⌘V). Набранного текста в ней нет."
        alert.addButton(withTitle: "Готово")
        alert.runModal()
    }

    /// Что делать, если клавиши закрыл «защищённый ввод».
    func explainSecureInput() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        let who = secureInputOwner.map { "«\($0)»" } ?? "Какая-то программа"
        alert.messageText = "\(who) закрывает клавиатуру от других программ"
        alert.informativeText = """
        Так macOS защищает пароли: пока открыто поле пароля или в Терминале/iTerm включён \
        «Безопасный ввод с клавиатуры», клавиши не видит никто, и Раскладка не может исправлять.

        Закройте поле пароля или выключите эту настройку в меню программы. Если не помогает — \
        перезапустите \(secureInputOwner.map { "«\($0)»" } ?? "эту программу"): иногда она забывает снять защиту.
        """
        alert.addButton(withTitle: "Понятно")
        alert.runModal()
    }
}
