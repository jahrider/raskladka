import AppKit
import Carbon
import OSLog
import RaskladkaCore

/// Журнал для разбора проблем (без набранного текста):
/// `log show --last 10m --predicate 'subsystem == "com.jahrider.raskladka"'`
enum Log {
    static let replace = Logger(subsystem: "com.jahrider.raskladka", category: "replace")
}

/// Связывает всё вместе: перехват клавиатуры → движок → печать исправлений.
final class AppController {
    let settings = SettingsStore()
    let sources: InputSources
    let poster = EventPoster()
    let monitor = KeyboardMonitor()
    let gestures = ModifierTapDetector()
    let learning: LearningStore
    let engine: TypingEngine
    lazy var selection = SelectionService(poster: poster)
    lazy var learningModel = LearningModel(store: learning)

    private(set) var detector: Detector?
    private(set) var frontmostBundleID: String?
    private(set) var frontmostName: String?
    private(set) var recentLearned: [String] = []
    private var statusMenu: StatusMenu?
    private var settingsWindow: SettingsWindowController?
    private var permissionTimer: Timer?
    private var pendingSwitch: (work: DispatchWorkItem, action: LayoutSwitch)?
    private var activityAtModifierDown: UInt64 = 0
    private var secureTimer: Timer?
    /// Что набрано прямо перед курсором — чтобы в терминале дойти до выделенного стрелками.
    private var line = LineBuffer()
    /// Кто держит «защищённый ввод» (nil — никто). Пока держит, клавиши не видны.
    private(set) var secureInputOwner: String?
    private(set) var secureInputOn = false
    /// Для диагностики: сколько клавиш увидели и сколько раз исправили.
    private(set) var keysSeen = 0
    private(set) var replacementsDone = 0
    private(set) var lastKeyAt: Date?
    private(set) var lastFix: String?
    let startedAt = Date()

    enum SelectionOp {
        case layout, invertCase, translit

        /// ⌃⌥R — раскладка, ⌃⌥C — регистр, ⌃⌥T — транслит.
        init?(keyCode: UInt16) {
            switch keyCode {
            case 15: self = .layout
            case 8: self = .invertCase
            case 17: self = .translit
            default: return nil
            }
        }
    }

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Raskladka", isDirectory: true)
        let sources = InputSources()
        let learning = LearningStore(url: support.appendingPathComponent("learning.json"))
        let engine = TypingEngine(tables: sources.tables)
        engine.learning = learning
        self.sources = sources
        self.learning = learning
        self.engine = engine
    }

    var hasPermission: Bool { Permissions.isTrusted }
    var isMonitoring: Bool { monitor.isRunning }
    var layoutsReady: Bool { sources.isComplete }
    var dictionariesReady: Bool { detector != nil }

    func start() {
        statusMenu = StatusMenu(controller: self)
        settings.onChange = { [weak self] in self?.applySettings() }
        engine.onLearn = { [weak self] event in self?.learned(event) }
        sources.onTablesChanged = { [weak self] in
            guard let self else { return }
            self.engine.tables = self.sources.tables
            self.statusMenu?.update()
        }
        monitor.handler = { [weak self] type, event in self?.handle(type, event) ?? true }

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            self?.frontmostChanged(app)
        }
        frontmostChanged(NSWorkspace.shared.frontmostApplication)

        loadDictionaries()
        ensurePermission()
        applySettings()
        watchSecureInput()
    }

    /// Раз в пару секунд: не включила ли какая-то программа «защищённый ввод».
    private func watchSecureInput() {
        secureTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            self?.checkSecureInput()
        }
        checkSecureInput()
    }

    private func checkSecureInput() {
        let on = SecureInput.isOn
        guard on != secureInputOn else { return }
        secureInputOn = on
        guard on else {
            secureInputOwner = nil
            Log.replace.notice("защищённый ввод выключен — клавиши снова видны")
            statusMenu?.update()
            return
        }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let owner = SecureInput.ownerName()
            DispatchQueue.main.async {
                guard let self, self.secureInputOn else { return }
                self.secureInputOwner = owner
                Log.replace.notice("защищённый ввод включил «\(owner ?? "?", privacy: .public)» — клавиши не видны")
                self.statusMenu?.update()
            }
        }
        statusMenu?.update()
    }

    // MARK: - Запуск

    private func ensurePermission() {
        if Permissions.isTrusted, startMonitor() { return }
        Permissions.prompt()
        permissionTimer?.invalidate()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            if Permissions.isTrusted, self.startMonitor() {
                timer.invalidate()
                self.permissionTimer = nil
            }
            self.statusMenu?.update()
        }
    }

    @discardableResult
    private func startMonitor() -> Bool {
        if monitor.start() {
            statusMenu?.update()
            return true
        }
        // на некоторых системах для чтения клавиатуры нужен ещё «Мониторинг ввода»
        if !CGPreflightListenEventAccess() { _ = CGRequestListenEventAccess() }
        return false
    }

    func requestPermissionAgain() {
        Permissions.prompt()
        Permissions.openAccessibilitySettings()
        ensurePermission()
    }

    private func loadDictionaries() {
        guard let dir = Self.dictionaryDirectory() else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let ru = try? LanguageModel.load(lang: .ru, url: dir.appendingPathComponent("ru.tsv"))
            let en = try? LanguageModel.load(lang: .en, url: dir.appendingPathComponent("en.tsv"))
            DispatchQueue.main.async {
                guard let self, let ru, let en else { return }
                let det = Detector(ru: ru, en: en)
                det.learning = self.learning
                self.detector = det
                self.applySettings()
            }
        }
    }

    static func dictionaryDirectory() -> URL? {
        let fm = FileManager.default
        if let r = Bundle.main.resourceURL?.appendingPathComponent("Dictionaries"), fm.fileExists(atPath: r.path) {
            return r
        }
        // запуск из исходников (swift run): ищем Resources/Dictionaries выше по дереву
        var url = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent()
        for _ in 0..<8 {
            let c = url.appendingPathComponent("Resources/Dictionaries")
            if fm.fileExists(atPath: c.path) { return c }
            url = url.deletingLastPathComponent()
        }
        return nil
    }

    func applySettings() {
        engine.detector = detector
        detector?.config.earlyEnabled = settings.earlyCorrection
        detector?.config.singleLetters = settings.singleLetters
        learning.threshold = settings.learningThreshold
        engine.autocorrect = settings.autocorrect && !settings.isExcluded(frontmostBundleID)
        engine.slashCommands = settings.autocorrect
        statusMenu?.update()
    }

    private func frontmostChanged(_ app: NSRunningApplication?) {
        guard let app, app.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
        frontmostBundleID = app.bundleIdentifier
        frontmostName = app.localizedName
        engine.reset(clean: true)
        line.clear()
        gestures.interrupt()
        applySettings()
    }

    private func learned(_ event: LearnEvent) {
        let text: String
        switch event {
        case .never(let w, _): text = "«\(w)» — больше не исправлять"
        case .always(let w, _): text = "«\(w)» — всегда исправлять"
        }
        recentLearned.insert(text, at: 0)
        if recentLearned.count > 5 { recentLearned.removeLast() }
        statusMenu?.update()
    }

    // MARK: - События клавиатуры

    /// true — пропустить событие, false — проглотить.
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if EventPoster.isSynthetic(event) { return true }
        switch type {
        case .keyDown:
            return keyDown(event)
        case .flagsChanged:
            flagsChanged(event)
            return true
        default: // клик мышью: курсор мог уйти куда угодно
            gestures.interrupt()
            flushPendingSwitch()
            engine.reset(clean: true)
            // в терминале щелчок только выделяет, текстовый курсор остаётся где был
            if !SelectionService.isTerminal(frontmostBundleID) { line.clear() }
            return true
        }
    }

    private func keyDown(_ e: CGEvent) -> Bool {
        keysSeen += 1
        lastKeyAt = Date()
        gestures.interrupt()
        flushPendingSwitch()
        let code = UInt16(e.getIntegerValueField(.keyboardEventKeycode))
        let flags = e.flags
        let cmd = flags.contains(.maskCommand), ctrl = flags.contains(.maskControl), opt = flags.contains(.maskAlternate)

        if settings.selectionHotkeys, ctrl, opt, !cmd, let op = SelectionOp(keyCode: code) {
            if e.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                DispatchQueue.main.async { [weak self] in self?.runSelectionOp(op) }
            }
            return false
        }
        if cmd || ctrl || opt {
            if !(cmd && !ctrl && !opt && code == 8) { line.clear() } // ⌘C текст не меняет
            shortcut(code, command: cmd, control: ctrl, option: opt)
            return true
        }
        switch code {
        case 51: // Backspace
            engine.backspace()
            line.delete(1)
            return true
        case 36, 76, 48: // Return, Enter на цифровом блоке, Tab
            defer { line.clear() } // новая строка или дополнение по Tab — что перед курсором, неизвестно
            if let r = engine.lineBreak(KeyStroke(code)) { return perform(r, trigger: e) }
            return true
        case 0...50:
            break
        default: // стрелки, Home/End, Esc, F-клавиши, цифровой блок
            engine.reset(clean: false)
            line.clear()
            return true
        }
        guard let lang = sources.currentLang() else {
            engine.reset(clean: false)
            line.clear()
            return true
        }
        let stroke = KeyStroke(code, shift: flags.contains(.maskShift), caps: flags.contains(.maskAlphaShift))
        let typed = sources.tables[lang]?.character(for: stroke).map(String.init)
        if let r = engine.type(stroke, layout: lang) { return perform(r, trigger: e, typed: typed) }
        if let typed { line.append(typed) } else { line.clear() }
        return true
    }

    /// Сочетание с ⌘/⌃/⌥: курсор мог уйти. Иногда известно, что он в начале нового слова
    /// (⌘A, ⌘←, ⌥⌫, вставка картинки) — тогда следующее слово проверяем как обычно.
    private func shortcut(_ code: UInt16, command: Bool, control: Bool, option: Bool) {
        let pb = NSPasteboard.general
        let pastesText = command && !control && !option && code == 9 && pb.availableType(from: [.string]) != nil
        guard pastesText else {
            // ⌘V картинки или файла: в буфере нет текста
            engine.reset(clean: Shortcuts.leavesWordStart(keyCode: code, command: command, control: control,
                                                          option: option) { nil })
            return
        }
        engine.reset(clean: false)
        // сам текст читаем после того, как отпустили событие: программа, из которой
        // копировали, может отдавать его не сразу, а перехватчик ждать не должен
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if Shortcuts.leavesWordStart(keyCode: 9, command: true, control: false, option: false,
                                         pasted: { pb.string(forType: .string) }) {
                self.engine.cursorAtWordStart()
            }
        }
    }

    /// Левый/правый модификатор — по «device»-битам флагов.
    private static let deviceBits: [UInt16: UInt64] = [
        56: 0x02, 60: 0x04, 59: 0x01, 62: 0x2000, 58: 0x20, 61: 0x40, 55: 0x08, 54: 0x10,
    ]
    private static let groupMasks: [ModifierGroup: CGEventFlags] = [
        .shift: .maskShift, .control: .maskControl, .option: .maskAlternate, .command: .maskCommand,
    ]

    private func flagsChanged(_ e: CGEvent) {
        let code = UInt16(e.getIntegerValueField(.keyboardEventKeycode))
        guard let group = ModifierGroup.of(keyCode: code), let bit = Self.deviceBits[code] else {
            gestures.interrupt() // Caps Lock, Fn
            return
        }
        let isDown = e.flags.rawValue & bit != 0
        // Между нажатием и отпусканием модификатора система видела клавишу или прокрутку,
        // которую перехватчику не показали (⌘Tab, ⌘Space и другие системные сочетания), —
        // это сочетание, а не одиночное нажатие.
        let activity = Self.inputActivity()
        if isDown {
            activityAtModifierDown = activity
        } else if activity != activityAtModifierDown {
            gestures.interrupt()
        }
        let others = Self.groupMasks.contains { $0.key != group && e.flags.contains($0.value) }
            || e.flags.contains(.maskSecondaryFn)
        let time = Double(e.timestamp) / 1_000_000_000
        for ev in gestures.flagsChanged(keyCode: code, isDown: isDown, othersHeld: others, time: time) {
            gesture(ev)
        }
    }

    /// Сколько нажатий клавиш и прокруток насчитала система с момента входа.
    private static func inputActivity() -> UInt64 {
        UInt64(CGEventSource.counterForEventType(.hidSystemState, eventType: .keyDown))
            + UInt64(CGEventSource.counterForEventType(.hidSystemState, eventType: .scrollWheel))
    }

    private func gesture(_ ev: ModifierEvent) {
        if ev == .bothShifts {
            guard settings.bothShiftsToggle else { return }
            cancelPendingSwitch()
            settings.autocorrect.toggle()
            NSSound(named: settings.autocorrect ? "Tink" : "Pop")?.play()
            return
        }
        if ModifierTapDetector.matches(ev, settings.convertGesture) {
            cancelPendingSwitch()
            DispatchQueue.main.async { [weak self] in self?.convertHotkey() }
            return
        }
        if let action = ModifierTapDetector.layoutSwitch(ev, settings.switchGesture) {
            // если тот же модификатор двойным нажатием исправляет слово — ждём, не будет ли второго нажатия
            if case .tap(let code) = ev, settings.convertGesture.doubleGroup == ModifierGroup.of(keyCode: code) {
                cancelPendingSwitch()
                let work = DispatchWorkItem { [weak self] in
                    self?.pendingSwitch = nil
                    self?.switchLayout(action)
                }
                pendingSwitch = (work, action)
                DispatchQueue.main.asyncAfter(deadline: .now() + gestures.doubleTapInterval, execute: work)
            } else {
                switchLayout(action)
            }
        }
    }

    /// Второго нажатия не будет (второй тап отменяет переключение сам).
    private func cancelPendingSwitch() {
        pendingSwitch?.work.cancel()
        pendingSwitch = nil
    }

    /// Пользователь уже печатает или кликает — переключить раскладку сразу, не дожидаясь паузы.
    private func flushPendingSwitch() {
        guard let p = pendingSwitch else { return }
        p.work.cancel()
        pendingSwitch = nil
        switchLayout(p.action)
    }

    // MARK: - Действия

    /// Выполнить замену. Возвращает, пропускать ли исходное событие.
    @discardableResult
    private func perform(_ r: Replacement, trigger: CGEvent?, typed: String? = nil) -> Bool {
        line.apply(r, typed: typed)
        // сначала раскладка: программы, которые смотрят на код клавиши, увидят уже новую
        if let l = r.switchTo { sources.select(l) }
        var deleteCount = r.deleteCount
        if deleteCount > 0 {
            // Spotlight, адресная строка и т. п. держат за курсором подсказку, и первый ⌫ достаётся
            // ей, а не букве. Поэтому сначала печатаем знак-заглушку: он заменяет подсказку (или
            // гасит её), и стираем на один символ больше. Без подсказки это ничего не меняет.
            let completion = selection.inlineCompletion()
            let spotlight = completion?.app.map(SelectionService.spotlightIDs.contains) ?? SelectionService.isSpotlightOpen()
            let guardSuggestion = spotlight || (completion?.length ?? 0) > 0
            if guardSuggestion {
                poster.type("§")
                deleteCount += 1
            }
            let hint = completion.map { String($0.length) } ?? "неизвестно"
            let app = completion?.app ?? "?"
            lastFix = "стереть \(r.deleteCount), подсказка за курсором: \(hint), программа: \(app), "
                + "Spotlight: \(spotlight ? "да" : "нет"), заглушка: \(guardSuggestion ? "да" : "нет")"
            Log.replace.notice("\(self.lastFix ?? "", privacy: .public)")
        }
        replacementsDone += 1
        poster.backspace(deleteCount)
        poster.type(r.text, keyCodes: r.keyCodes)
        switch r.trigger {
        case .none, .swallow:
            break
        case .repost:
            if let trigger { poster.repost(trigger) }
        case .replace(let s):
            let code = trigger.map { UInt16($0.getIntegerValueField(.keyboardEventKeycode)) } ?? 0
            poster.typeDown(s, keyCode: code)
        }
        return r.trigger == .none
    }

    /// Двойной ⇧ (или выбранный жест): исправить слово / отменить исправление /
    /// перевести выделенное; если нечего — просто переключить раскладку.
    func convertHotkey() {
        waitForModifiersReleased { [weak self] in
            guard let self else { return }
            if let r = self.engine.toggleWord() {
                self.perform(r, trigger: nil)
                return
            }
            self.withSelectionState { [weak self] hasSelection in
                guard let self else { return }
                switch hasSelection {
                case true?:
                    self.convertSelection(.layout) {}
                case false?:
                    self.switchLayout()
                case nil:
                    // программа не говорит, выделено ли что-то, — проверяем через буфер обмена:
                    // ничего не скопировалось — значит, выделения нет и надо просто переключить раскладку
                    if SelectionService.copiesLineWithoutSelection(self.frontmostBundleID) {
                        self.switchLayout()
                    } else {
                        self.convertSelection(.layout) { [weak self] in self?.switchLayout() }
                    }
                }
            }
        }
    }

    /// Есть ли выделенный текст в активном поле (nil — программа не сообщает).
    /// Electron-программам сначала включаем доступность и спрашиваем ещё раз.
    private func withSelectionState(_ body: @escaping (Bool?) -> Void) {
        if let state = selection.hasSelectedText() {
            body(state)
            return
        }
        guard let app = NSWorkspace.shared.frontmostApplication,
              selection.enableAccessibility(pid: app.processIdentifier) else {
            body(nil)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            body(self?.selection.hasSelectedText())
        }
    }

    func switchLayout(_ action: LayoutSwitch = .toggle) {
        switch action {
        case .toggle: sources.select((sources.currentLang() ?? .ru).other)
        case .select(let lang): sources.select(lang)
        }
    }

    func runSelectionOp(_ op: SelectionOp) {
        waitForModifiersReleased { [weak self] in
            self?.withSelectionState { [weak self] hasSelection in
                self?.runSelectionOp(op, hasSelection: hasSelection)
            }
        }
    }

    private func runSelectionOp(_ op: SelectionOp, hasSelection: Bool?) {
        // ничего не выделено — работаем с последним набранным словом
        if hasSelection != true, engine.hasWord {
            let r: Replacement?
            switch op {
            case .layout: r = engine.toggleWord()
            case .invertCase: r = engine.transformWord(TextTransforms.invertCase)
            case .translit: r = engine.transformWord(TextTransforms.translit)
            }
            if let r {
                perform(r, trigger: nil)
                return
            }
        }
        if hasSelection == false
            || (hasSelection == nil && SelectionService.copiesLineWithoutSelection(frontmostBundleID)) {
            NSSound.beep()
            return
        }
        convertSelection(op) { NSSound.beep() }
    }

    /// Заменить выделенный текст через буфер обмена. `ifNothingCopied` — выделения не оказалось.
    private func convertSelection(_ op: SelectionOp, ifNothingCopied: @escaping () -> Void) {
        if SelectionService.isTerminal(frontmostBundleID) {
            convertSelectionInTerminal(op, ifNothingCopied: ifNothingCopied)
            return
        }
        let tables = sources.tables
        let current = sources.currentLang()
        engine.reset(clean: false)
        line.clear()
        selection.replaceSelection({ text in
            Self.transform(op, text, tables: tables, current: current)
        }, completion: { [weak self] outcome in
            switch outcome {
            case .nothingCopied: ifNothingCopied()
            case .unchanged: break
            case .replaced(let lang): if let lang { self?.sources.select(lang) }
            }
        })
    }

    private static func transform(_ op: SelectionOp, _ text: String, tables: [Lang: LayoutTable],
                                  current: Lang?) -> (String, Lang?)? {
        switch op {
        case .layout:
            return TextTransforms.convertLayout(text, tables: tables, fallback: current).map { ($0.0, Optional($0.1)) }
        case .invertCase: return (TextTransforms.invertCase(text), nil)
        case .translit: return (TextTransforms.translit(text), nil)
        }
    }

    /// Стрелки с теми же флагами, что у настоящей клавиатуры.
    private static let arrowFlags: CGEventFlags = [.maskNumericPad, .maskSecondaryFn]

    /// Терминал: вставка ушла бы туда, где курсор, а не вместо выделенного. Ищем выделенное
    /// среди набранного перед курсором, доходим до него стрелками ←, стираем, печатаем
    /// исправленное и возвращаем курсор стрелками →.
    private func convertSelectionInTerminal(_ op: SelectionOp, ifNothingCopied: @escaping () -> Void) {
        let tables = sources.tables
        let current = sources.currentLang()
        engine.reset(clean: false)
        selection.copySelection { [weak self] copied in
            guard let self else { return }
            guard let copied else { ifNothingCopied(); return }
            guard let range = self.line.locate(copied) else {
                // выделено то, чего мы не видели набранным (вывод программы, история, вставка)
                Log.replace.notice("терминал: выделенного нет среди набранного перед курсором, заменить нельзя")
                NSSound.beep()
                return
            }
            let part = String(self.line.text[range])
            guard let (out, lang) = Self.transform(op, part, tables: tables, current: current), out != part else { return }
            let after = self.line.text.count - range.upperBound
            if let lang { self.sources.select(lang) }
            for _ in 0..<after { self.poster.press(123, flags: Self.arrowFlags) }
            self.poster.backspace(part.count)
            self.poster.type(out)
            for _ in 0..<after { self.poster.press(124, flags: Self.arrowFlags) }
            self.line.replace(range, with: out)
            Log.replace.notice("терминал: выделенное заменено, \(part.count, privacy: .public) симв., стрелок \(after, privacy: .public)")
        }
    }

    /// Дождаться, пока пользователь отпустит модификаторы (иначе ⌘C/⌘V и
    /// напечатанные буквы смешаются с зажатыми ⌃⌥).
    private func waitForModifiersReleased(_ body: @escaping () -> Void) {
        let deadline = Date().addingTimeInterval(1.0)
        func check() {
            let f = CGEventSource.flagsState(.combinedSessionState)
            if f.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]).isEmpty || Date() > deadline {
                body()
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { check() }
            }
        }
        check()
    }

    // MARK: - Меню и окна

    func toggleExclusionForFrontmost() {
        guard let id = frontmostBundleID else { return }
        settings.setExcluded(id, !settings.isExcluded(id))
    }

    func showSettings(tab: SettingsTab = .general) {
        if settingsWindow == nil { settingsWindow = SettingsWindowController(controller: self) }
        settingsWindow?.show(tab: tab)
    }
}
