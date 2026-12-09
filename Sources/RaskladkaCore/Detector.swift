import Foundation

/// Пороги детектора. Подобраны на частотных словарях и словах с опечатками
/// (см. scripts/ и тесты): ошибочных исправлений на частых словах < 0,05 %.
public struct DetectorConfig: Sendable {
    /// Оба варианта — словарные слова: насколько (в log10) другой вариант
    /// должен быть частотнее, чтобы исправить. Без контекста / контекст «другой» / контекст «текущий».
    public var dictMargin = 2.0
    public var dictMarginContextAlt = 0.3
    public var dictMarginContextCur = 3.5
    /// Слова нет в словарях: насколько триграммная оценка другого языка должна быть лучше.
    public var ngramMargin = 1.5
    /// Минимальная триграммная оценка, чтобы вариант вообще считался словом.
    public var ngramFloor = -3.8
    /// С какой длины искать «почти слово» (одна опечатка).
    public var nearMinLength = 4
    /// Исправлять однобуквенные слова (z → я, f → а), если контекст не против.
    public var singleLetters = true
    /// Исправление до конца слова: со скольких букв (на 4 буквах слишком много ложных).
    public var earlyMinLength = 5
    /// Исправлять до конца слова (как Caramba), не дожидаясь пробела.
    public var earlyEnabled = true

    public init() {}
}

/// Итог проверки слова.
public struct Decision: Equatable, Sendable {
    public var convert: Bool
    /// Язык, на котором, по мнению детектора, набрано слово (для контекста следующих слов).
    public var language: Lang?
}

/// Решает, набрано ли слово в неправильной раскладке.
public final class Detector: @unchecked Sendable {
    public let models: [Lang: LanguageModel]
    public var config: DetectorConfig
    public var learning: LearningStore?

    static let trailingOK: Set<Character> = [",", ".", "!", "?", ":", ";", ")", "]", "}", "\"", "'", "»", "…"]
    static let leadingOK: Set<Character> = ["(", "[", "\"", "'", "«"]

    public init(ru: LanguageModel, en: LanguageModel, config: DetectorConfig = DetectorConfig()) {
        models = [.ru: ru, .en: en]
        self.config = config
    }

    /// Отделяет буквы от знаков по краям. `edgesOK` — знаки по краям обычные
    /// (запятая после слова, скобка перед ним), а не случайные.
    func splitCore(_ text: String, lang: Lang) -> (core: String, edgesOK: Bool) {
        let m = models[lang]!
        let chars = Array(text)
        var i = 0, j = chars.count
        while i < j, !m.isLetter(chars[i]) { i += 1 }
        while j > i, !m.isLetter(chars[j - 1]) { j -= 1 }
        let lead = chars[0..<i], trail = chars[j..<chars.count]
        let ok = lead.allSatisfy { Self.leadingOK.contains($0) } && trail.allSatisfy { Self.trailingOK.contains($0) }
        return (String(chars[i..<j]), ok)
    }

    private func analyze(_ text: String, lang: Lang) -> (core: String, ok: Bool) {
        let (core, edgesOK) = splitCore(text, lang: lang)
        return (core, !core.isEmpty && edgesOK && models[lang]!.hasValidShape(core))
    }

    /// - Parameters:
    ///   - typed: слово, как оно напечаталось в текущей раскладке;
    ///   - alt: те же нажатия в другой раскладке;
    ///   - cur: текущая раскладка;
    ///   - context: язык предыдущих слов, если известен.
    public func decide(typed: String, alt: String, cur: Lang, context: Lang?) -> Decision {
        let altLang = cur.other
        if let learning {
            if learning.isNever(typed, cur) { return Decision(convert: false, language: cur) }
            if learning.isAlways(typed, cur) { return Decision(convert: true, language: altLang) }
        }
        let mc = models[cur]!, ma = models[altLang]!
        let (cCore, cOK) = analyze(typed, lang: cur)
        let (aCore, aOK) = analyze(alt, lang: altLang)
        let keep = Decision(convert: false, language: nil)
        guard aOK else { return Decision(convert: false, language: cOK && mc.contains(cCore) ? cur : nil) }

        let lc = cOK ? mc.logFrequency(cCore) : nil
        let la = ma.logFrequency(aCore)
        let n = aCore.count
        let yes = Decision(convert: true, language: altLang)
        let no = Decision(convert: false, language: lc != nil ? cur : nil)

        if n == 1 {
            guard config.singleLetters else { return no }
            return (la != nil && lc == nil && context != cur) ? yes : no
        }
        if la != nil, lc == nil { return yes }
        if let la, let lc {
            let d = la - lc
            let margin: Double
            if context == altLang { margin = config.dictMarginContextAlt }
            else if context == cur { margin = config.dictMarginContextCur }
            else { margin = config.dictMargin }
            return d > margin ? yes : no
        }
        if lc != nil { return no }

        // Ни один вариант не словарный: опечатки, редкие слова, имена.
        if n >= config.nearMinLength {
            let an = ma.isNearWord(aCore)
            let cn = cOK && mc.isNearWord(cCore)
            if an && !cn { return yes }
            if cn && !an { return Decision(convert: false, language: cur) }
        }
        if n < 3 { return keep }
        let ga = ma.ngramScore(aCore)
        if ga < config.ngramFloor { return keep }
        let gc = cOK ? mc.ngramScore(cCore) : -9
        return ga - gc > config.ngramMargin ? yes : keep
    }

    /// Исправление до конца слова: начало слова невозможно в текущем языке
    /// и при этом является началом слов в другом.
    public func decideEarly(typed: String, alt: String, cur: Lang, context: Lang?) -> Bool {
        let altLang = cur.other
        let mc = models[cur]!, ma = models[altLang]!
        guard alt.count >= config.earlyMinLength else { return false }
        if let learning, learning.hasNeverWord(startingWith: typed, cur) { return false }
        // начало слова в другом языке должно быть «чистым» и встречаться в словаре
        guard ma.hasValidShape(alt), ma.hasPrefix(alt) else { return false }
        if mc.hasValidShape(typed) {
            guard !mc.hasPrefix(typed) else { return false }
            if context == cur, mc.ngramScore(typed) > config.ngramFloor { return false }
        } else {
            // в текущей раскладке внутри «слова» оказались знаки препинания
            let (core, edgesOK) = splitCore(typed, lang: cur)
            if edgesOK, !core.isEmpty, mc.hasValidShape(core) { return false }
        }
        return true
    }
}
