import XCTest
@testable import RaskladkaCore

final class LayoutAndTransformTests: XCTestCase {
    let tables = Shared.tables

    func testRenderSameKeysInBothLayouts() {
        let s = strokes("ghbdtn", tables[.en]!)
        XCTAssertEqual(tables[.ru]!.render(s), "привет")
        XCTAssertEqual(tables[.en]!.render(strokes("руддщ", tables[.ru]!)), "hello")
    }

    func testCapsLockGivesUppercase() {
        let s = KeyStroke(5, shift: false, caps: true) // G
        XCTAssertEqual(tables[.en]!.character(for: s), "G")
        XCTAssertEqual(tables[.ru]!.character(for: s), "П")
        // цифры от Caps Lock не меняются
        XCTAssertEqual(tables[.en]!.character(for: KeyStroke(18, caps: true)), "1")
    }

    func testConvertSelectionBothDirections() {
        XCTAssertEqual(TextTransforms.convertLayout("Ghbdtn? rfr ltkf&", tables: tables)?.0, "Привет, как дела?")
        XCTAssertEqual(TextTransforms.convertLayout("Руддщб цщкдв!", tables: tables)?.0, "Hello, world!")
        XCTAssertEqual(TextTransforms.convertLayout("ghbdtn", tables: tables)?.1, .ru)
        XCTAssertNil(TextTransforms.convertLayout("123 !!", tables: tables))
    }

    func testInvertCase() {
        XCTAssertEqual(TextTransforms.invertCase("пРИВЕТ"), "Привет")
        XCTAssertEqual(TextTransforms.invertCase("hELLO wORLD 42"), "Hello World 42")
    }

    func testTranslitCyrToLat() {
        XCTAssertEqual(TextTransforms.translit("привет, как дела?"), "privet, kak dela?")
        XCTAssertEqual(TextTransforms.translit("Щука"), "Shchuka")
        XCTAssertEqual(TextTransforms.translit("ЖУК"), "ZHUK")
        XCTAssertEqual(TextTransforms.translit("съешь"), "sesh'")
    }

    func testTranslitLatToCyr() {
        XCTAssertEqual(TextTransforms.translit("privet, kak dela?"), "привет, как дела?")
        XCTAssertEqual(TextTransforms.translit("moy dom"), "мой дом")
        XCTAssertEqual(TextTransforms.translit("my"), "мы")
        XCTAssertEqual(TextTransforms.translit("Yandex"), "Яндекс")
        XCTAssertEqual(TextTransforms.translit("shchuka i zhuk"), "щука и жук")
        XCTAssertEqual(TextTransforms.translit("Khorosho"), "Хорошо")
    }
}
