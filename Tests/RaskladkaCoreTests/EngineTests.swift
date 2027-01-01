import XCTest
@testable import RaskladkaCore

final class EngineTests: XCTestCase {
    var learning: LearningStore!
    var engine: TypingEngine!
    var field: FakeField!
    var now = Date(timeIntervalSince1970: 1_000_000)

    override func setUp() {
        learning = LearningStore(url: nil, threshold: 2)
        let det = Shared.detector()
        det.learning = learning
        engine = TypingEngine(tables: Shared.tables)
        engine.detector = det
        engine.learning = learning
        engine.clock = { [unowned self] in self.now }
        field = FakeField(engine: engine, layout: .en)
    }

    func testFixesWordOnSpace() {
        field.type(keys: "ntcn ")   // «тест» — короче 5 букв, исправится по пробелу
        XCTAssertEqual(field.text, "тест ")
        XCTAssertEqual(field.layout, .ru)
        XCTAssertEqual(field.replacements.last?.reason, .auto)
    }

    func testFixesLongWordBeforeItEnds() {
        field.type(keys: "ghbdt")
        XCTAssertEqual(field.text, "приве")
        XCTAssertEqual(field.layout, .ru)
        field.type(keys: "т ")       // дальше уже в русской раскладке
        XCTAssertEqual(field.text, "привет ")
        XCTAssertEqual(field.replacements.count, 1)
    }

    func testPunctuationIsConvertedWithWord() {
        field.type(keys: "ntcn?")
        XCTAssertEqual(field.text, "тест,")
    }

    func testEnglishInRussianLayout() {
        field.switchLayout(.ru)
        field.type(keys: "руддщ ")
        XCTAssertEqual(field.text, "hello ")
        XCTAssertEqual(field.layout, .en)
    }

    func testNormalTextUntouched() {
        field.type(keys: "hello world, this is fine. ")
        XCTAssertEqual(field.text, "hello world, this is fine. ")
        XCTAssertTrue(field.replacements.isEmpty)
        field.switchLayout(.ru)
        field.type(keys: "привет, мир! всё хорошо. ")
        XCTAssertEqual(field.text, "hello world, this is fine. привет, мир! всё хорошо. ")
        XCTAssertTrue(field.replacements.isEmpty)
    }

    func testSentenceInWrongLayout() {
        field.type(keys: "z ljvf? rfr ltkf ")
        XCTAssertEqual(field.text, "я дома, как дела ")
    }

    func testEnterSendsCorrectedText() {
        field.type(keys: "ntcn")
        field.enter()
        XCTAssertEqual(field.text, "тест\n")
        XCTAssertFalse(field.hotkey())   // после Enter отменять нечего
    }

    func testHotkeyUndoesAutoCorrection() {
        field.type(keys: "ntcn ")
        XCTAssertEqual(field.text, "тест ")
        XCTAssertTrue(field.hotkey())
        XCTAssertEqual(field.text, "ntcn ")
        XCTAssertEqual(field.layout, .en)
        XCTAssertEqual(field.replacements.last?.reason, .undo)
    }

    func testLearnsAfterTwoUndos() {
        for i in 0..<2 {
            field.type(keys: "ntcn ")
            XCTAssertEqual(field.text.hasSuffix("тест "), true, "попытка \(i)")
            field.hotkey()
            field.type(keys: "ok ")      // следующее слово фиксирует отмену
            now += 300
        }
        XCTAssertTrue(learning.isNever("ntcn", .en))
        field.text = ""
        field.type(keys: "ntcn ")
        XCTAssertEqual(field.text, "ntcn ")
    }

    func testRetypingInOriginalLayoutRejectsCorrection() {
        field.type(keys: "ntcn ")
        XCTAssertEqual(field.text, "тест ")
        field.backspace(5)
        XCTAssertEqual(field.text, "")
        field.switchLayout(.en)
        field.type(keys: "ntcn ")
        XCTAssertEqual(field.text, "ntcn ", "перенабранное в той же раскладке не трогаем")
        XCTAssertEqual(learning.counter("ntcn", .en).rejected, 1)
    }

    func testManualConversionOfLastWordAndLearningAlways() {
        engine.autocorrect = false
        for _ in 0..<2 {
            field.text = ""
            field.switchLayout(.en)
            field.type(keys: "ntcn ")
            XCTAssertEqual(field.text, "ntcn ")
            XCTAssertTrue(field.hotkey())
            XCTAssertEqual(field.text, "тест ")
            XCTAssertEqual(field.layout, .ru)
            field.type(keys: "ок ")
        }
        XCTAssertTrue(learning.isAlways("ntcn", .en))
    }

    func testHotkeyOnCurrentWordTogglesBackAndForth() {
        engine.autocorrect = false
        field.type(keys: "ghbd")
        field.hotkey()
        XCTAssertEqual(field.text, "прив")
        field.hotkey()
        XCTAssertEqual(field.text, "ghbd")
    }

    func testSingleLetterAndContext() {
        field.type(keys: "z ")
        XCTAssertEqual(field.text, "я ")
        field.text = ""
        engine.reset()
        now += 600
        field.switchLayout(.en)
        field.type(keys: "plan b ")
        XCTAssertEqual(field.text, "plan b ")
    }

    func testWordsGluedToDigitsAreNotTouched() {
        field.type(keys: "b2b ")
        XCTAssertEqual(field.text, "b2b ")
        field.type(keys: "mp3 ")
        XCTAssertEqual(field.text, "b2b mp3 ")
    }

    func testBackspaceIntoWordThenSpaceKeepsIt() {
        field.type(keys: "hello ")
        field.backspace()
        field.type(keys: " ")
        XCTAssertEqual(field.text, "hello ")
        XCTAssertTrue(field.replacements.isEmpty)
    }

    func testHotkeyConvertsSymbolsWithoutLetters() {
        // «Русская» (Apple): ⇧4 — «%», в английской — «$»
        let apple = TypingEngine(tables: [.en: .usANSI(), .ru: .russianApple()])
        apple.detector = Shared.detector()
        let f = FakeField(engine: apple, layout: .ru)
        f.type(keys: "за 10%")
        XCTAssertEqual(f.text, "за 10%")
        XCTAssertTrue(f.hotkey())
        XCTAssertEqual(f.text, "за 10$")
        XCTAssertEqual(f.layout, .en)
        XCTAssertTrue(f.hotkey())
        XCTAssertEqual(f.text, "за 10%")
        XCTAssertEqual(f.layout, .ru)
    }

    func testHotkeyConvertsSymbolsWithTrailingSpace() {
        let apple = TypingEngine(tables: [.en: .usANSI(), .ru: .russianApple()])
        let f = FakeField(engine: apple, layout: .ru)
        f.type(keys: "10% ")
        XCTAssertTrue(f.hotkey())
        XCTAssertEqual(f.text, "10$ ")
    }

    func testHotkeyConvertsOnlyQuoteAfterWord() {
        field.switchLayout(.ru)
        field.type(keys: "за \"")  // ⇧2 в «Русской — ПК»
        XCTAssertTrue(field.hotkey())
        XCTAssertEqual(field.text, "за @", "переводится только кавычка, слово «за» не трогаем")
        XCTAssertEqual(field.layout, .en)
    }

    func testPunctuationGluedToWordStillConvertsWithWord() {
        engine.autocorrect = false
        field.type(keys: "ghbdtn?!")
        XCTAssertTrue(field.hotkey())
        XCTAssertEqual(field.text, "привет,!")
    }

    func testDigitsOnlyJustSwitchLayout() {
        field.type(keys: "2026")
        let r = engine.toggleWord()
        XCTAssertEqual(r?.deleteCount, 0)
        XCTAssertEqual(r?.switchTo, .ru)
    }

    func testBackspaceInsideSymbols() {
        field.switchLayout(.ru)
        field.type(keys: "10%")
        field.backspace(3)
        field.type(keys: "%")
        XCTAssertTrue(field.hotkey())
        XCTAssertEqual(field.text, "%", "в «Русской — ПК» ⇧5 — «%» и в английской тоже")
    }

    func testSingleLetterFixedWithNextRussianWord() {
        // перед «D» английский контекст — сама по себе буква не исправляется
        field.type(keys: "ok D ")
        XCTAssertEqual(field.text, "ok D ")
        // следующее слово исправилось на русское — буква исправляется вместе с ним
        field.type(keys: "xtv ")
        XCTAssertEqual(field.text, "ok В чем ")
        XCTAssertEqual(field.layout, .ru)
    }

    func testSingleLetterFixedWithEarlyCorrection() {
        field.type(keys: "ok D jnkbx")
        XCTAssertEqual(field.text, "ok В отлич")
        field.type(keys: "bt ", as: .en)   // те же клавиши, раскладка уже русская
        XCTAssertEqual(field.text, "ok В отличие ")
    }

    func testSingleLetterFixedAfterManualSwitch() {
        field.type(keys: "ok D ")
        field.switchLayout(.ru)        // раскладку переключили сами и набрали слово правильно
        field.type(keys: "чем ")
        XCTAssertEqual(field.text, "ok В чем ")
    }

    func testSingleLetterKeptWhenItIsAWord() {
        field.type(keys: "ok a ")
        field.switchLayout(.ru)
        field.type(keys: "чем ")
        XCTAssertEqual(field.text, "ok a чем ", "«a» — слово в английском, не трогаем")
        field.switchLayout(.en)
        field.type(keys: "plan b ")
        XCTAssertEqual(field.text, "ok a чем plan b ")
    }

    func testSingleLetterKeptBeforeEnglishWord() {
        field.type(keys: "ok D test ")
        XCTAssertEqual(field.text, "ok D test ")
    }

    func testCaseTransformOnLastWord() {
        field.switchLayout(.ru)
        engine.autocorrect = false
        field.type(keys: "пРИВЕТ ")
        let r = engine.transformWord(TextTransforms.invertCase)
        XCTAssertNotNil(r)
        field.apply(r!, triggerText: nil)
        XCTAssertEqual(field.text, "Привет ")
    }
}

final class ModifierGestureTests: XCTestCase {
    func testDoubleShift() {
        let d = ModifierTapDetector()
        XCTAssertEqual(d.flagsChanged(keyCode: 56, isDown: true, othersHeld: false, time: 0), [])
        XCTAssertEqual(d.flagsChanged(keyCode: 56, isDown: false, othersHeld: false, time: 0.1), [.tap(keyCode: 56)])
        XCTAssertEqual(d.flagsChanged(keyCode: 60, isDown: true, othersHeld: false, time: 0.3), [])
        XCTAssertEqual(d.flagsChanged(keyCode: 60, isDown: false, othersHeld: false, time: 0.4), [.tap(keyCode: 60), .doubleTap(.shift)])
    }

    func testSlowOrInterruptedTapsDoNotCount() {
        let d = ModifierTapDetector()
        _ = d.flagsChanged(keyCode: 56, isDown: true, othersHeld: false, time: 0)
        _ = d.flagsChanged(keyCode: 56, isDown: false, othersHeld: false, time: 0.1)
        d.interrupt() // нажали букву
        _ = d.flagsChanged(keyCode: 56, isDown: true, othersHeld: false, time: 0.2)
        XCTAssertEqual(d.flagsChanged(keyCode: 56, isDown: false, othersHeld: false, time: 0.3), [.tap(keyCode: 56)])
        // удержание дольше порога — не тап
        _ = d.flagsChanged(keyCode: 56, isDown: true, othersHeld: false, time: 1)
        XCTAssertEqual(d.flagsChanged(keyCode: 56, isDown: false, othersHeld: false, time: 2), [])
        // ⌘⇧ — аккорд, не тап
        _ = d.flagsChanged(keyCode: 56, isDown: true, othersHeld: true, time: 3)
        XCTAssertEqual(d.flagsChanged(keyCode: 56, isDown: false, othersHeld: true, time: 3.1), [])
    }

    func testBothShifts() {
        let d = ModifierTapDetector()
        _ = d.flagsChanged(keyCode: 56, isDown: true, othersHeld: false, time: 0)
        XCTAssertEqual(d.flagsChanged(keyCode: 60, isDown: true, othersHeld: false, time: 0.05), [.bothShifts])
        XCTAssertEqual(d.flagsChanged(keyCode: 60, isDown: false, othersHeld: false, time: 0.1), [])
        XCTAssertEqual(d.flagsChanged(keyCode: 56, isDown: false, othersHeld: false, time: 0.12), [])
    }

    func testGestureMatching() {
        XCTAssertTrue(ModifierTapDetector.matches(.doubleTap(.shift), .doubleShift))
        XCTAssertFalse(ModifierTapDetector.matches(.doubleTap(.shift), .doubleOption))
        XCTAssertTrue(ModifierTapDetector.matches(.tap(keyCode: 61), .rightOption))
        XCTAssertFalse(ModifierTapDetector.matches(.tap(keyCode: 58), .rightOption))
        XCTAssertTrue(ModifierTapDetector.matches(.tap(keyCode: 60), .singleShift))
    }

    func testCommandLayoutSwitch() {
        // любой ⌘ — переключить, левый/правый — только своей клавишей
        XCTAssertEqual(ModifierTapDetector.layoutSwitch(.tap(keyCode: 55), .anyCommand), .toggle)
        XCTAssertEqual(ModifierTapDetector.layoutSwitch(.tap(keyCode: 54), .anyCommand), .toggle)
        XCTAssertEqual(ModifierTapDetector.layoutSwitch(.tap(keyCode: 55), .leftCommand), .toggle)
        XCTAssertNil(ModifierTapDetector.layoutSwitch(.tap(keyCode: 54), .leftCommand))
        XCTAssertEqual(ModifierTapDetector.layoutSwitch(.tap(keyCode: 54), .rightCommand), .toggle)
        XCTAssertNil(ModifierTapDetector.layoutSwitch(.tap(keyCode: 55), .rightCommand))
        // левый ⌘ — английская, правый — русская
        XCTAssertEqual(ModifierTapDetector.layoutSwitch(.tap(keyCode: 55), .commandSides), .select(.en))
        XCTAssertEqual(ModifierTapDetector.layoutSwitch(.tap(keyCode: 54), .commandSides), .select(.ru))
        XCTAssertNil(ModifierTapDetector.layoutSwitch(.doubleTap(.command), .commandSides))
        // левый ⌥ (по умолчанию) — только левой клавишей
        XCTAssertEqual(ModifierTapDetector.layoutSwitch(.tap(keyCode: 58), .leftOption), .toggle)
        XCTAssertNil(ModifierTapDetector.layoutSwitch(.tap(keyCode: 61), .leftOption))
        XCTAssertNil(ModifierTapDetector.layoutSwitch(.tap(keyCode: 55), .leftOption))
        // ⇧ и выключенный жест ⌘ не трогают
        XCTAssertNil(ModifierTapDetector.layoutSwitch(.tap(keyCode: 56), .anyCommand))
        XCTAssertNil(ModifierTapDetector.layoutSwitch(.tap(keyCode: 55), .off))
    }

    func testCommandTapAndCommandShortcut() {
        let d = ModifierTapDetector()
        // ⌘ нажали и отпустили — тап
        _ = d.flagsChanged(keyCode: 55, isDown: true, othersHeld: false, time: 0)
        XCTAssertEqual(d.flagsChanged(keyCode: 55, isDown: false, othersHeld: false, time: 0.1), [.tap(keyCode: 55)])
        // ⌘C: между нажатием и отпусканием была буква — не тап
        _ = d.flagsChanged(keyCode: 55, isDown: true, othersHeld: false, time: 1)
        d.interrupt()
        XCTAssertEqual(d.flagsChanged(keyCode: 55, isDown: false, othersHeld: false, time: 1.1), [])
        // ⇧⌘ — аккорд, не тап
        _ = d.flagsChanged(keyCode: 56, isDown: true, othersHeld: false, time: 2)
        _ = d.flagsChanged(keyCode: 54, isDown: true, othersHeld: true, time: 2.05)
        XCTAssertEqual(d.flagsChanged(keyCode: 54, isDown: false, othersHeld: true, time: 2.1), [])
    }
}

// MARK: - Команды после «/» и сочетания клавиш

extension EngineTests {

    private func appleField(layout: Lang) -> FakeField {
        let apple = TypingEngine(tables: [.en: .usANSI(), .ru: .russianApple()])
        apple.detector = Shared.detector()
        return FakeField(engine: apple, layout: layout)
    }

    func testSlashCommandIsFixed() {
        // «Русская» (Apple): «/» на той же клавише, что и в английской
        let f = appleField(layout: .ru)
        f.type(keys: "/exit", as: .en)
        XCTAssertEqual(f.text, "/учше")
        f.enter()
        XCTAssertEqual(f.text, "/exit\n")
        XCTAssertEqual(f.layout, .en)
    }

    func testSlashCommandIsFixedWhereAutocorrectIsOff() {
        // терминал в исключениях: обычные слова не трогаем, а команду после «/» — исправляем
        let f = appleField(layout: .en)
        f.engine.autocorrect = false
        f.engine.slashCommands = true
        f.type(keys: "ghbdtn ")
        XCTAssertEqual(f.text, "ghbdtn ")
        f.switchLayout(.ru)
        f.type(keys: "/exit", as: .en)
        f.enter()
        XCTAssertEqual(f.text, "ghbdtn /exit\n")
    }

    func testSlashInsideTextIsNotACommand() {
        let f = appleField(layout: .en)
        f.engine.autocorrect = false
        f.engine.slashCommands = true
        f.type(keys: "and/ghbdtn ")
        XCTAssertEqual(f.text, "and/ghbdtn ", "«/» после слова — не начало команды")
        XCTAssertTrue(f.replacements.isEmpty)
    }

    func testWordAfterPastedImageIsFixed() {
        field.type(keys: "ok ")
        engine.reset(clean: false)  // ⌘V
        engine.cursorAtWordStart()  // вставили картинку
        field.type(keys: "Yt gthtrk.xftn ")
        XCTAssertEqual(field.text, "ok Не переключает ")
    }

    func testWordGluedToPastedTextIsLeftAlone() {
        engine.reset(clean: false)  // ⌘V текста без пробела в конце
        field.type(keys: "ntcn ")
        XCTAssertEqual(field.text, "ntcn ")
    }

    func testShortcutsThatLeaveCursorAtWordStart() {
        func clean(_ code: UInt16, cmd: Bool = false, ctrl: Bool = false, opt: Bool = false,
                   pasted: String? = nil) -> Bool {
            Shortcuts.leavesWordStart(keyCode: code, command: cmd, control: ctrl, option: opt) { pasted }
        }
        XCTAssertTrue(clean(9, cmd: true), "⌘V картинки")
        XCTAssertTrue(clean(9, cmd: true, pasted: "текст "))
        XCTAssertTrue(clean(9, cmd: true, pasted: "строка\n"))
        XCTAssertFalse(clean(9, cmd: true, pasted: "слово"), "к вставленному слову допечатывают")
        XCTAssertTrue(clean(0, cmd: true), "⌘A")
        XCTAssertTrue(clean(123, cmd: true), "⌘← — начало строки")
        XCTAssertFalse(clean(124, cmd: true), "⌘→ — конец строки, сразу после текста")
        XCTAssertFalse(clean(8, cmd: true), "⌘C")
        XCTAssertTrue(clean(51, opt: true), "⌥⌫")
        XCTAssertFalse(clean(123, opt: true), "⌥← — посреди текста")
        XCTAssertTrue(clean(0, ctrl: true), "⌃A")
        XCTAssertFalse(clean(9, cmd: true, opt: true, pasted: "x "), "⌘⌥V — не вставка")
    }

    func testWebAddressTypedInRussianLayout() {
        let f = appleField(layout: .ru)
        f.type(keys: "zima.spa/herbs", as: .en)
        f.enter()
        XCTAssertEqual(f.text, "zima.spa/herbs\n")
        let g = appleField(layout: .ru)
        g.type(keys: "google.com ", as: .en)
        XCTAssertEqual(g.text, "google.com ")
    }

    func testRussianWordsAreNotAddresses() {
        let f = appleField(layout: .ru)
        f.type(keys: "меню/бюро ")
        XCTAssertEqual(f.text, "меню/бюро ")
        XCTAssertTrue(f.replacements.isEmpty)
    }
}
