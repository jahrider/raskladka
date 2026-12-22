import AppKit
import RaskladkaCore

/// Значок в строке меню и его меню.
final class StatusMenu: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private unowned let controller: AppController
    private let menu = NSMenu()

    init(controller: AppController) {
        self.controller = controller
        super.init()
        if let button = item.button {
            let image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: "Раскладка")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "Раскладка"
        }
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        update()
    }

    func update() {
        let active = controller.isMonitoring && controller.settings.autocorrect && !controller.secureInputOn
        item.button?.appearsDisabled = !active
        item.button?.toolTip = controller.secureInputOn
            ? "Раскладка: клавиши закрыты защищённым вводом" + (controller.secureInputOwner.map { " («\($0)»)" } ?? "")
            : "Раскладка"
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let s = controller.settings

        if !controller.hasPermission || !controller.isMonitoring {
            add("⚠︎ Нужно разрешение «Универсальный доступ»…", #selector(grantPermission))
            menu.addItem(.separator())
        }
        if controller.secureInputOn {
            let who = controller.secureInputOwner.map { "«\($0)»" } ?? "другая программа"
            add("⚠︎ Клавиши закрыл \(who) (защищённый ввод)…", #selector(explainSecureInput))
            menu.addItem(.separator())
        }
        if !controller.layoutsReady {
            add("⚠︎ Включите русскую и английскую раскладки…", #selector(openKeyboardSettings))
            menu.addItem(.separator())
        }

        let auto = add("Автоисправление раскладки", #selector(toggleAutocorrect))
        auto.state = s.autocorrect ? .on : .off
        if !controller.dictionariesReady { auto.title += " (загрузка словарей…)" }

        if let id = controller.frontmostBundleID {
            let name = controller.frontmostName ?? AppInfo.name(for: id)
            let ex = add("Исправлять в «\(name)»", #selector(toggleExclusion))
            ex.state = s.isExcluded(id) ? .off : .on
            ex.isEnabled = s.autocorrect
        }

        menu.addItem(.separator())
        info("\(s.convertGesture.title) — исправить последнее слово или отменить")
        if s.selectionHotkeys {
            info("⌃⌥R / ⌃⌥C / ⌃⌥T — раскладка / регистр / транслит выделенного")
        }
        switch s.switchGesture {
        case .off: break
        case .commandSides: info(s.switchGesture.title)
        default: info("\(s.switchGesture.title) — переключить раскладку")
        }
        if s.bothShiftsToggle { info("Оба ⇧ вместе — включить/выключить автоисправление") }

        if !controller.recentLearned.isEmpty {
            menu.addItem(.separator())
            info("Недавно запомнено:")
            for line in controller.recentLearned { info("   " + line) }
        }

        menu.addItem(.separator())
        add("Выученные слова…", #selector(openLearning))
        add("Скопировать диагностику", #selector(copyDiagnostics))
        add("Настройки…", #selector(openSettings), key: ",")
        menu.addItem(.separator())
        info("Раскладка \(AppInfo.version)")
        add("Выйти", #selector(quit), key: "q")
    }

    @discardableResult
    private func add(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let mi = NSMenuItem(title: title, action: action, keyEquivalent: key)
        mi.target = self
        menu.addItem(mi)
        return mi
    }

    private func info(_ title: String) {
        let mi = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        mi.isEnabled = false
        menu.addItem(mi)
    }

    @objc private func toggleAutocorrect() { controller.settings.autocorrect.toggle() }
    @objc private func toggleExclusion() { controller.toggleExclusionForFrontmost() }
    @objc private func grantPermission() { controller.requestPermissionAgain() }
    @objc private func openKeyboardSettings() { Permissions.openKeyboardSettings() }
    @objc private func explainSecureInput() { controller.explainSecureInput() }
    @objc private func copyDiagnostics() { controller.copyDiagnostics() }
    @objc private func openLearning() { controller.showSettings(tab: .learning) }
    @objc private func openSettings() { controller.showSettings(tab: .general) }
    @objc private func quit() { NSApp.terminate(nil) }
}
