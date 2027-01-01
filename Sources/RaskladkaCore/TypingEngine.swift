import Foundation

/// Что сделать с клавишей, которая вызвала замену.
public enum TriggerHandling: Equatable, Sendable {
    /// Замена вызвана не клавишей (горячая клавиша-модификатор) — событие пропускаем.
    case none
    /// Клавиша уже учтена в тексте замены — событие проглатываем.
    case swallow
    /// Проглатываем и отправляем ту же клавишу заново после текста замены (пробел, Enter).
    case repost
    /// Проглатываем и вместо неё печатаем этот символ (знак в новой раскладке: «?» → «,»).
    case replace(String)
}

/// Замена текста перед курсором.
public struct Replacement: Equatable, Sendable {
    public enum Reason: Equatable, Sendable { case auto, early, revertEarly, undo, manual, transform }

    /// Сколько символов стереть перед курсором.
    public var deleteCount: Int
    /// Что напечатать вместо них.
    public var text: String
    /// Коды клавиш для символов `text` (если известны) — для программ, которые смотрят на код.
    public var keyCodes: [UInt16]
    /// На какую раскладку переключиться.
    public var switchTo: Lang?
    public var trigger: TriggerHandling
    public var reason: Reason
}

/// Чему научился движок (для уведомлений).
public enum LearnEvent: Equatable, Sendable {
    case never(String, Lang)
    case always(String, Lang)
}

/// Отслеживает набираемый текст по нажатиям и решает, когда и что заменить.
/// Ничего не знает про macOS: получает нажатия, возвращает замены.
public final class TypingEngine {
    public var tables: [Lang: LayoutTable] { didSet { reset() } }
    public var detector: Detector?
    public var learning: LearningStore?
    public var autocorrect = true
    /// Исправлять слово сразу после «/» в начале («/учше» → «/exit»), даже где автоисправление
    /// выключено (терминалы): это команда, а не текст и не пароль.
    public var slashCommands = false
    public var clock: () -> Date = Date.init
    public var onLearn: ((LearnEvent) -> Void)?
    /// Сколько секунд помнить язык предыдущих слов.
    public var contextLifetime: TimeInterval = 60
    /// Сколько секунд помнить автоисправление, чтобы узнать «стер и набрал заново».
    public var retypeWindow: TimeInterval = 120

    static let softPunctuation: Set<Character> = [".", ",", "!", "?", ":", ";", ")", "\"", "»", "…", "'"]
    static let openers: Set<Character> = ["(", "«", "\"", "'"]

    // Текущее слово
    private(set) var word: [KeyStroke] = []
    private var wordOrig: Lang = .en      // в какой раскладке слово начали набирать
    private var wordLayout: Lang = .en    // в какой раскладке оно сейчас на экране
    private var wordClean = true          // начато после пробела/знака/с начала
    private var wordMixed = false         // раскладку сменили посреди слова
    private var wordAuto = false          // исправлено автоматически до конца слова
    private var wordManual = false        // исправлено горячей клавишей
    private var wordSlash = false         // начато сразу после «/» в начале: команда
    private var nextClean = true
    private var nextSlash = false

    struct LastWord {
        var strokes: [KeyStroke]
        var orig: Lang
        var layout: Lang
        var trailing: [KeyStroke]
        var auto: Bool
    }
    private(set) var last: LastWord?

    // «Слово» без букв после пробела: «10%», кавычки, скобки. Его тоже можно перевести
    // двойным ⇧ («10%» ↔ «10$» в раскладке «Русская»), автоисправление его не трогает.
    private var symbols: [KeyStroke] = []
    private var symbolsTrailing: [KeyStroke] = []   // пробелы после него
    private var symbolsLayout: Lang = .en
    private var atTokenStart = true                 // курсор после пробела / в начале

    /// Однобуквенное слово прямо перед текущим (через один пробел), оставленное как есть:
    /// «D» в «D xtv». Если текущее слово окажется словом другого языка, букву переведём
    /// вместе с ним («В чем»): сама по себе одна буква — слишком слабая улика.
    private struct SingleBefore { let stroke: KeyStroke; let layout: Lang }
    private var singleBefore: SingleBefore?
    private var context: (lang: Lang, at: Date)?
    private var recentAuto: [(codes: [UInt16], from: Lang, at: Date)] = []

    public init(tables: [Lang: LayoutTable]) {
        self.tables = tables
    }

    /// Есть ли слово, которое можно исправить горячей клавишей.
    public var hasWord: Bool { !word.isEmpty || last != nil || !symbols.isEmpty }

    // MARK: - Входные события

    /// Печатная клавиша (буква, цифра, знак, пробел) в раскладке `layout`.
    public func type(_ stroke: KeyStroke, layout: Lang) -> Replacement? {
        guard let tL = tables[layout], let tA = tables[layout.other] else { reset(); return nil }
        let cL = tL.character(for: stroke), cA = tA.character(for: stroke)
        let letterish = (cL?.isLetter ?? false) || (cA?.isLetter ?? false)
        let inToken = atTokenStart || !symbols.isEmpty  // знак будет началом «слова» без букв
        trackSymbols(stroke, layout: layout, letterish: letterish)

        if letterish {
            if word.isEmpty {
                singleBefore = nil
                if let l = last, l.strokes.count == 1, l.trailing.count == 1, l.trailing[0].keyCode == 49,
                   !l.auto, l.layout == l.orig {
                    singleBefore = SingleBefore(stroke: l.strokes[0], layout: l.layout)
                }
                commitLast()
                wordOrig = layout; wordLayout = layout
                wordClean = nextClean; wordMixed = false; wordAuto = false; wordManual = false
                wordSlash = nextSlash
            } else if layout != wordLayout {
                wordMixed = true
                wordLayout = layout
            }
            word.append(stroke)
            nextClean = true; nextSlash = false
            return earlyCheck(layout: layout, tL: tL, tA: tA)
        }

        let soft = stroke.keyCode == 49
            || cL.map { Self.softPunctuation.contains($0) } == true
            || cA.map { Self.softPunctuation.contains($0) } == true
        if word.isEmpty {
            if soft, var l = last, l.trailing.count < 3 {
                l.trailing.append(stroke)
                last = l
            } else {
                commitLast()
            }
            // «/» в начале — команда («/exit», «/usr»): слово за ним проверяем
            let slash = inToken && cL == "/" && symbolsTrailing.isEmpty
            nextClean = soft || slash || cL.map { Self.openers.contains($0) } == true
            nextSlash = slash
            return nil
        }
        return finishWord(boundary: stroke, soft: soft, final: false)
    }

    /// Enter или Tab: слово заканчивается, отменить исправление после этого уже нельзя.
    public func lineBreak(_ stroke: KeyStroke) -> Replacement? {
        clearSymbols(atStart: true)
        if word.isEmpty {
            commitLast()
            nextClean = true; nextSlash = false
            return nil
        }
        return finishWord(boundary: stroke, soft: true, final: true)
    }

    public func backspace() {
        if !word.isEmpty {
            word.removeLast()
            return
        }
        singleBefore = nil // стирают уже не текущее слово — что перед курсором, неизвестно
        if !symbolsTrailing.isEmpty {
            symbolsTrailing.removeLast()
        } else if !symbols.isEmpty {
            symbols.removeLast()
            if symbols.isEmpty { atTokenStart = true } // стерли до места, где «слово» началось
        }
        guard var l = last else { return }
        if !l.trailing.isEmpty { l.trailing.removeLast() }
        if l.trailing.isEmpty {
            // курсор снова сразу после слова — продолжаем его редактировать
            word = l.strokes
            wordOrig = l.orig; wordLayout = l.layout
            wordClean = true; wordMixed = false; wordAuto = l.auto; wordManual = false
            wordSlash = false
            last = nil
        } else {
            last = l
        }
    }

    /// Курсор ушёл неизвестно куда (стрелки, клик, сочетание с ⌘, другое приложение).
    /// `clean` — можно ли считать следующее слово началом нового.
    public func reset(clean: Bool = true) {
        clearSymbols(atStart: clean)
        singleBefore = nil
        if !word.isEmpty {
            last = LastWord(strokes: word, orig: wordOrig, layout: wordLayout, trailing: [], auto: wordAuto)
            word = []
        }
        commitLast()
        nextClean = clean; nextSlash = false
    }

    /// Уже после `reset(clean: false)` выяснилось, что курсор в начале нового слова
    /// (вставили текст, кончающийся пробелом). Если ничего не набрали — следующее слово проверяем.
    public func cursorAtWordStart() {
        guard word.isEmpty, last == nil, symbols.isEmpty else { return }
        nextClean = true
        atTokenStart = true
    }

    // MARK: - Горячие клавиши

    /// Двойной ⇧: перевести текущее/последнее слово в другую раскладку
    /// (это же отменяет автоисправление). nil — исправлять нечего.
    public func toggleWord() -> Replacement? {
        if !word.isEmpty {
            let newL = wordLayout.other
            guard let tNew = tables[newL], let tOld = tables[wordLayout] else { return nil }
            let reason: Replacement.Reason = (wordAuto && newL == wordOrig) ? .undo : .manual
            let rep = Replacement(deleteCount: word.count, text: tNew.renderStrict(word, fallback: tOld),
                                  keyCodes: word.map(\.keyCode), switchTo: newL, trigger: .none, reason: reason)
            if reason == .undo { forgetAuto(word, from: wordOrig) }
            wordLayout = newL
            wordManual = true
            context = (newL, clock())
            return rep
        }
        if !symbols.isEmpty { return toggleSymbols() }
        guard var l = last, let tNew = tables[l.layout.other], let tOld = tables[l.layout] else { return nil }
        let newL = l.layout.other
        let all = l.strokes + l.trailing
        let reason: Replacement.Reason = (l.auto && newL == l.orig) ? .undo : .manual
        let rep = Replacement(deleteCount: all.count, text: tNew.renderStrict(all, fallback: tOld),
                              keyCodes: all.map(\.keyCode), switchTo: newL, trigger: .none, reason: reason)
        if reason == .undo { forgetAuto(l.strokes, from: l.orig) }
        l.layout = newL
        last = l
        context = (newL, clock())
        return rep
    }

    /// Применить преобразование (регистр, транслит) к текущему/последнему слову.
    public func transformWord(_ f: (String) -> String) -> Replacement? {
        if !word.isEmpty, let t = tables[wordLayout] {
            let text = t.renderStrict(word, fallback: tables[wordLayout.other])
            let new = f(text)
            guard new != text else { return nil }
            let rep = Replacement(deleteCount: word.count, text: new, keyCodes: [], switchTo: nil, trigger: .none, reason: .transform)
            word = []; last = nil; nextClean = false
            return rep
        }
        guard let l = last, let t = tables[l.layout] else { return nil }
        let other = tables[l.layout.other]
        let text = t.renderStrict(l.strokes, fallback: other)
        let tail = t.renderStrict(l.trailing, fallback: other)
        let new = f(text)
        guard new != text else { return nil }
        last = nil; nextClean = false
        return Replacement(deleteCount: l.strokes.count + l.trailing.count, text: new + tail, keyCodes: [],
                           switchTo: nil, trigger: .none, reason: .transform)
    }

    // MARK: - Внутреннее

    private func clearSymbols(atStart: Bool) {
        symbols = []
        symbolsTrailing = []
        atTokenStart = atStart
    }

    /// Учёт «слова» без букв. Начинается только после пробела (или с начала строки), чтобы
    /// «ghbdtn?!» по-прежнему переводилось вместе со знаками.
    private func trackSymbols(_ stroke: KeyStroke, layout: Lang, letterish: Bool) {
        if letterish {
            clearSymbols(atStart: false)
        } else if stroke.keyCode == 49 { // пробел
            if !symbols.isEmpty, symbolsTrailing.count < 3 {
                symbolsTrailing.append(stroke)
            } else {
                symbols = []
                symbolsTrailing = []
            }
            atTokenStart = true
        } else if !word.isEmpty {
            clearSymbols(atStart: false) // знак сразу после слова — часть слова
        } else {
            if !symbolsTrailing.isEmpty {
                symbols = [] // после пробела — новое «слово»
                symbolsTrailing = []
            }
            if atTokenStart || !symbols.isEmpty {
                symbols.append(stroke)
                symbolsLayout = layout
            }
            atTokenStart = false
        }
    }

    /// Двойной ⇧ на «слове» без букв: те же клавиши в другой раскладке.
    private func toggleSymbols() -> Replacement? {
        let newL = symbolsLayout.other
        guard let tNew = tables[newL], let tOld = tables[symbolsLayout] else { return nil }
        let all = symbols + symbolsTrailing
        let old = tOld.renderStrict(all, fallback: tNew)
        let text = tNew.renderStrict(all, fallback: tOld)
        symbolsLayout = newL
        context = (newL, clock())
        // цифры одинаковы в обеих раскладках — просто переключаем раскладку
        if text == old {
            return Replacement(deleteCount: 0, text: "", keyCodes: [], switchTo: newL, trigger: .none, reason: .manual)
        }
        return Replacement(deleteCount: all.count, text: text, keyCodes: all.map(\.keyCode),
                           switchTo: newL, trigger: .none, reason: .manual)
    }

    private var currentContext: Lang? {
        guard let c = context, clock().timeIntervalSince(c.at) < contextLifetime else { return nil }
        return c.lang
    }

    /// Было ли недавно автоисправление этих же клавиш из раскладки `from`
    /// (`prefix` — текущие нажатия могут быть началом того слова).
    private func recentlyAutoConverted(_ strokes: [KeyStroke], from: Lang, prefix: Bool) -> Int? {
        let now = clock()
        recentAuto.removeAll { now.timeIntervalSince($0.at) > retypeWindow }
        let codes = strokes.map(\.keyCode)
        return recentAuto.lastIndex { e in
            e.from == from && (prefix ? e.codes.starts(with: codes) : e.codes == codes)
        }
    }

    private func forgetAuto(_ strokes: [KeyStroke], from: Lang) {
        if let i = recentlyAutoConverted(strokes, from: from, prefix: false) { recentAuto.remove(at: i) }
    }

    /// Можно ли исправлять текущее слово само.
    private var autocorrectWord: Bool { autocorrect || (slashCommands && wordSlash) }

    private func earlyCheck(layout: Lang, tL: LayoutTable, tA: LayoutTable) -> Replacement? {
        guard autocorrectWord, wordClean, !wordMixed, !wordAuto, !wordManual,
              let det = detector, det.config.earlyEnabled, word.count >= det.config.earlyMinLength else { return nil }
        let typed = tL.render(word), alt = tA.render(word)
        guard typed.count == word.count, alt.count == word.count else { return nil }
        if recentlyAutoConverted(word, from: layout, prefix: true) != nil { return nil }
        guard det.decideEarly(typed: typed, alt: alt, cur: layout, context: currentContext) else { return nil }
        wordAuto = true
        wordLayout = layout.other
        context = (layout.other, clock())
        // текущая клавиша ещё не на экране: стираем всё, кроме неё, и печатаем слово целиком
        var rep = Replacement(deleteCount: word.count - 1, text: alt, keyCodes: word.map(\.keyCode),
                              switchTo: layout.other, trigger: .swallow, reason: .early)
        prependSingleFix(to: &rep, target: layout.other)
        return rep
    }

    /// «D» перед словом языка `target`, набранная в другой раскладке, — это «В».
    /// Только если в своей раскладке буква словом не бывает («a», «I» не трогаем),
    /// а в `target` бывает («в», «с», «я», «a»…), и её не запрещали исправлять.
    private func singleFix(target: Lang) -> (char: Character, stroke: KeyStroke)? {
        guard let s = singleBefore, s.layout == target.other, autocorrect,
              let det = detector, det.config.singleLetters,
              let own = tables[s.layout]?.character(for: s.stroke),
              let alt = tables[target]?.character(for: s.stroke),
              det.models[target]?.contains(String(alt)) == true,
              det.models[s.layout]?.contains(String(own)) != true else { return nil }
        if let learning, learning.isNever(String(own), s.layout) { return nil }
        return (alt, s.stroke)
    }

    /// Добавить к замене текущего слова перевод однобуквенного слова перед ним.
    private func prependSingleFix(to rep: inout Replacement, target: Lang) {
        defer { singleBefore = nil }
        guard let fix = singleFix(target: target) else { return }
        rep.deleteCount += 2 // буква и пробел
        rep.text = String(fix.char) + " " + rep.text
        rep.keyCodes = [fix.stroke.keyCode, 49] + rep.keyCodes
    }

    private func finishWord(boundary: KeyStroke, soft: Bool, final: Bool) -> Replacement? {
        var rep: Replacement?
        var autoApplied = wordAuto
        let L = wordLayout
        // «/» после адреса сайта: «яшьфюызф/» → «zima.spa/»
        let slash = tables.values.contains { $0.character(for: boundary) == "/" }
        var address = false

        if wordAuto, !wordManual, !wordMixed, let det = detector {
            // Слово исправили на лету. Если целиком в исходной раскладке это обычное
            // слово, которое детектор оставил бы как есть, — вернём как было.
            let orig = wordOrig
            if let tO = tables[orig], let tA = tables[orig.other] {
                let typed = tO.render(word), alt = tA.render(word)
                let d = det.decide(typed: typed, alt: alt, cur: orig, context: nil)
                if !d.convert, det.models[orig]?.contains(det.splitCore(typed, lang: orig).core) == true {
                    rep = makeReplacement(to: orig, boundary: boundary, reason: .revertEarly)
                    autoApplied = false
                    context = (orig, clock())
                }
            }
        } else if !wordAuto, !wordManual, autocorrectWord, soft || slash, wordClean, !wordMixed,
                  L == .ru, isAddress(typedAs: L) {
            rep = makeReplacement(to: .en, boundary: boundary, reason: .auto)
            autoApplied = rep != nil
            address = rep != nil
            context = (.en, clock())
        } else if !wordAuto, !wordManual, autocorrectWord, soft, wordClean, !wordMixed, let det = detector,
                  let tL = tables[L], let tA = tables[L.other] {
            let typed = tL.render(word), alt = tA.render(word)
            if typed.count == word.count, alt.count == word.count {
                if let i = recentlyAutoConverted(word, from: L, prefix: false) {
                    // Это слово недавно исправили, а его стерли и набрали заново
                    // в той же раскладке — значит, исправление было лишним.
                    recentAuto.remove(at: i)
                    learnRejection(typed, L)
                    context = (L, clock())
                } else {
                    let d = det.decide(typed: typed, alt: alt, cur: L, context: currentContext)
                    if let lang = d.language { context = (lang, clock()) }
                    if d.convert {
                        rep = makeReplacement(to: L.other, boundary: boundary, reason: .auto)
                        if rep != nil { prependSingleFix(to: &rep!, target: L.other) }
                        autoApplied = true
                    } else if d.language == L, singleFix(target: L) != nil {
                        // слово набрано правильно (раскладку переключили вручную), а буква перед ним — нет
                        var r = Replacement(deleteCount: word.count, text: tL.renderStrict(word, fallback: tA),
                                            keyCodes: word.map(\.keyCode), switchTo: nil, trigger: .repost,
                                            reason: .auto)
                        prependSingleFix(to: &r, target: L)
                        rep = r
                    }
                }
            }
        }

        if let rep, let to = rep.switchTo { wordLayout = to }
        if autoApplied, wordLayout != wordOrig {
            recentAuto.append((word.map(\.keyCode), wordOrig, clock()))
            if recentAuto.count > 20 { recentAuto.removeFirst() }
        }

        singleBefore = nil
        let finished = LastWord(strokes: word, orig: wordOrig, layout: wordLayout,
                                trailing: [boundary], auto: autoApplied)
        word = []
        last = finished
        if final || !soft {
            commitLast()
            nextClean = final || (address && slash) // дальше путь: «…/herbs»
        } else {
            nextClean = true
        }
        nextSlash = false
        return rep
    }

    private static let domainZones: Set<String> = [
        "com", "ru", "net", "org", "spa", "io", "ai", "app", "dev", "info", "me", "co", "su", "th",
        "uk", "de", "kz", "by", "ua", "xyz", "online", "site", "store", "shop", "pro", "biz",
    ]

    /// Набранное в другой раскладке — адрес вида «имя.зона», а в своей — не слово.
    private func isAddress(typedAs L: Lang) -> Bool {
        guard let det = detector, let tL = tables[L], let tA = tables[L.other] else { return false }
        let typed = tL.render(word), alt = tA.render(word).lowercased()
        let parts = alt.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2, let zone = parts.last, Self.domainZones.contains(String(zone)),
              parts.allSatisfy({ p in !p.isEmpty && p.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") } }),
              parts.dropLast().contains(where: { $0.count >= 2 }) else { return false }
        if det.models[L]?.contains(typed.lowercased()) == true { return false }
        return learning?.isNever(typed, L) != true
    }

    private func makeReplacement(to newL: Lang, boundary: KeyStroke, reason: Replacement.Reason) -> Replacement? {
        guard let tNew = tables[newL], let tOld = tables[wordLayout] else { return nil }
        var trigger = TriggerHandling.repost
        if let b = tNew.character(for: boundary), let o = tOld.character(for: boundary), b != o {
            trigger = .replace(String(b))
        }
        return Replacement(deleteCount: word.count, text: tNew.renderStrict(word, fallback: tOld),
                           keyCodes: word.map(\.keyCode), switchTo: newL, trigger: trigger, reason: reason)
    }

    /// Слово окончательно ушло: учимся на том, что с ним сделал пользователь.
    private func commitLast() {
        guard let l = last else { return }
        last = nil
        guard let t = tables[l.orig] else { return }
        let text = t.render(l.strokes)
        guard !text.isEmpty else { return }
        if l.auto, l.layout == l.orig {
            learnRejection(text, l.orig)
        } else if !l.auto, l.layout != l.orig, let learning {
            if learning.recordForced(text, l.orig) { onLearn?(.always(text.lowercased(), l.orig)) }
        }
    }

    private func learnRejection(_ text: String, _ lang: Lang) {
        guard let learning else { return }
        if learning.recordRejection(text, lang) { onLearn?(.never(text.lowercased(), lang)) }
    }
}
