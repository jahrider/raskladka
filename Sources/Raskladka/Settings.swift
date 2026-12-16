import AppKit
import ApplicationServices
import Combine
import ServiceManagement
import RaskladkaCore

/// Настройки (UserDefaults). Любое изменение сразу применяется через `onChange`.
final class SettingsStore: ObservableObject {
    private let d = UserDefaults.standard
    var onChange: (() -> Void)?

    static let defaultExcludedApps = [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "dev.warp.Warp-Stable",
        "com.microsoft.VSCode",
    ]

    @Published var autocorrect: Bool { didSet { save("autocorrect", autocorrect) } }
    @Published var earlyCorrection: Bool { didSet { save("earlyCorrection", earlyCorrection) } }
    @Published var singleLetters: Bool { didSet { save("singleLetters", singleLetters) } }
    @Published var convertGesture: ModifierGesture { didSet { save("convertGesture", convertGesture.rawValue) } }
    @Published var switchGesture: ModifierGesture { didSet { save("switchGesture", switchGesture.rawValue) } }
    @Published var bothShiftsToggle: Bool { didSet { save("bothShiftsToggle", bothShiftsToggle) } }
    @Published var selectionHotkeys: Bool { didSet { save("selectionHotkeys", selectionHotkeys) } }
    @Published var learningThreshold: Int { didSet { save("learningThreshold", learningThreshold) } }
    @Published var excludedApps: [String] { didSet { save("excludedApps", excludedApps) } }

    init() {
        let d = UserDefaults.standard
        d.register(defaults: [
            "autocorrect": true,
            "earlyCorrection": true,
            "singleLetters": true,
            "convertGesture": ModifierGesture.doubleShift.rawValue,
            "switchGesture": ModifierGesture.leftOption.rawValue,
            "bothShiftsToggle": true,
            "selectionHotkeys": true,
            "learningThreshold": 2,
            "excludedApps": Self.defaultExcludedApps,
        ])
        // 1.0.8: по просьбе владельца раскладка переключается коротким нажатием левого ⌥
        // (было: любой ⌘). Ставим один раз; дальше выбор в настройках сохраняется.
        if d.integer(forKey: "settingsVersion") < 2 {
            d.set(ModifierGesture.leftOption.rawValue, forKey: "switchGesture")
            d.set(2, forKey: "settingsVersion")
        }
        autocorrect = d.bool(forKey: "autocorrect")
        earlyCorrection = d.bool(forKey: "earlyCorrection")
        singleLetters = d.bool(forKey: "singleLetters")
        convertGesture = ModifierGesture(rawValue: d.string(forKey: "convertGesture") ?? "") ?? .doubleShift
        switchGesture = ModifierGesture(rawValue: d.string(forKey: "switchGesture") ?? "") ?? .leftOption
        bothShiftsToggle = d.bool(forKey: "bothShiftsToggle")
        selectionHotkeys = d.bool(forKey: "selectionHotkeys")
        learningThreshold = max(1, d.integer(forKey: "learningThreshold"))
        excludedApps = d.stringArray(forKey: "excludedApps") ?? Self.defaultExcludedApps
    }

    private func save(_ key: String, _ value: Any) {
        d.set(value, forKey: key)
        onChange?()
    }

    func isExcluded(_ bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return excludedApps.contains(bundleID)
    }

    func setExcluded(_ bundleID: String, _ on: Bool) {
        if on, !excludedApps.contains(bundleID) { excludedApps.append(bundleID) }
        if !on { excludedApps.removeAll { $0 == bundleID } }
    }
}

enum Permissions {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Показать системный запрос «Разрешить управление компьютером».
    static func prompt() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openKeyboardSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}

enum LaunchAtLogin {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    @discardableResult
    static func set(_ on: Bool) -> Bool {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return true
        } catch {
            return false
        }
    }
}

/// Название программы по её bundle id (для списков).
enum AppInfo {
    static func name(for bundleID: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return bundleID
    }

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }
}
