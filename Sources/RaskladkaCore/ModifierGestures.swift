import Foundation

/// Группа модификаторов (левый и правый считаются одной группой).
public enum ModifierGroup: String, Codable, Sendable {
    case shift, control, option, command

    /// kVK_Shift/RightShift, Control/RightControl, Option/RightOption, Command/RightCommand.
    public static func of(keyCode: UInt16) -> ModifierGroup? {
        switch keyCode {
        case 56, 60: return .shift
        case 59, 62: return .control
        case 58, 61: return .option
        case 55, 54: return .command
        default: return nil
        }
    }
}

/// Жест модификатором, который пользователь выбирает в настройках.
public enum ModifierGesture: String, CaseIterable, Codable, Sendable {
    case off
    case doubleShift, doubleOption, doubleControl, doubleCommand
    case singleShift, rightOption, rightCommand
    case anyCommand, leftCommand, leftOption
    /// Левый ⌘ — английская, правый ⌘ — русская (только для переключения раскладки).
    case commandSides

    public var title: String {
        switch self {
        case .off: return "Выключено"
        case .doubleShift: return "Двойной ⇧ Shift"
        case .doubleOption: return "Двойной ⌥ Option"
        case .doubleControl: return "Двойной ⌃ Control"
        case .doubleCommand: return "Двойной ⌘ Command"
        case .singleShift: return "Одиночный ⇧ Shift"
        case .rightOption: return "Правый ⌥ Option"
        case .rightCommand: return "Правый ⌘ Command"
        case .anyCommand: return "⌘ Command (левый или правый)"
        case .leftCommand: return "Левый ⌘ Command"
        case .leftOption: return "Левый ⌥ Option"
        case .commandSides: return "Левый ⌘ — английская, правый ⌘ — русская"
        }
    }

    public var doubleGroup: ModifierGroup? {
        switch self {
        case .doubleShift: return .shift
        case .doubleOption: return .option
        case .doubleControl: return .control
        case .doubleCommand: return .command
        default: return nil
        }
    }
}

/// Что делает жест переключения раскладки.
public enum LayoutSwitch: Equatable, Sendable {
    /// Переключить на другую (русская ↔ английская).
    case toggle
    /// Включить именно эту.
    case select(Lang)
}

/// Что распознал детектор.
public enum ModifierEvent: Equatable, Sendable {
    /// Нажали и отпустили модификатор, ничего больше не нажимая.
    case tap(keyCode: UInt16)
    /// Два таких нажатия подряд.
    case doubleTap(ModifierGroup)
    /// Зажали левый и правый Shift одновременно.
    case bothShifts
}

/// Распознаёт «тапы» модификаторов: одиночные, двойные и оба Shift вместе.
public final class ModifierTapDetector {
    /// Модификатор держали дольше — это не тап, а удержание.
    public var tapMaxDuration: TimeInterval = 0.35
    /// Максимальная пауза между тапами двойного нажатия.
    public var doubleTapInterval: TimeInterval = 0.4

    private var held: Set<UInt16> = []
    private var candidate: (code: UInt16, at: TimeInterval)?
    private var lastTap: (group: ModifierGroup, at: TimeInterval)?

    public init() {}

    /// - Parameters:
    ///   - keyCode: код клавиши-модификатора из события flagsChanged;
    ///   - isDown: нажата ли она теперь;
    ///   - othersHeld: зажаты ли модификаторы других групп;
    ///   - time: время события в секундах.
    public func flagsChanged(keyCode: UInt16, isDown: Bool, othersHeld: Bool, time: TimeInterval) -> [ModifierEvent] {
        guard let group = ModifierGroup.of(keyCode: keyCode) else {
            interrupt()
            return []
        }
        if isDown {
            held.insert(keyCode)
            if group == .shift, held.contains(56), held.contains(60) {
                candidate = nil
                lastTap = nil
                return [.bothShifts]
            }
            if held.count > 1 || othersHeld {
                candidate = nil
                lastTap = nil
                return []
            }
            candidate = (keyCode, time)
            return []
        }
        held.remove(keyCode)
        guard let c = candidate, c.code == keyCode else { return [] }
        candidate = nil
        guard time - c.at <= tapMaxDuration else {
            lastTap = nil
            return []
        }
        var out: [ModifierEvent] = [.tap(keyCode: keyCode)]
        if let lt = lastTap, lt.group == group, c.at - lt.at <= doubleTapInterval {
            out.append(.doubleTap(group))
            lastTap = nil
        } else {
            lastTap = (group, time)
        }
        return out
    }

    /// Нажата обычная клавиша или кнопка мыши — серия тапов прерывается.
    public func interrupt() {
        candidate = nil
        lastTap = nil
    }

    /// Совпадает ли событие с выбранным жестом.
    public static func matches(_ event: ModifierEvent, _ gesture: ModifierGesture) -> Bool {
        switch (event, gesture) {
        case (.doubleTap(let g), _): return gesture.doubleGroup == g
        case (.tap(let code), .singleShift): return code == 56 || code == 60
        case (.tap(let code), .rightOption): return code == 61
        case (.tap(let code), .rightCommand): return code == 54
        case (.tap(let code), .leftCommand): return code == 55
        case (.tap(let code), .leftOption): return code == 58
        case (.tap(let code), .anyCommand), (.tap(let code), .commandSides): return code == 54 || code == 55
        default: return false
        }
    }

    /// Какое переключение раскладки вызывает событие при выбранном жесте (nil — никакого).
    public static func layoutSwitch(_ event: ModifierEvent, _ gesture: ModifierGesture) -> LayoutSwitch? {
        if gesture == .commandSides {
            guard case .tap(let code) = event else { return nil }
            switch code {
            case 55: return .select(.en)
            case 54: return .select(.ru)
            default: return nil
            }
        }
        return matches(event, gesture) ? .toggle : nil
    }
}
