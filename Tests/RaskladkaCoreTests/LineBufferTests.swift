import XCTest
@testable import RaskladkaCore

final class LineBufferTests: XCTestCase {
    private func buffer(_ s: String) -> LineBuffer {
        var b = LineBuffer()
        b.append(s)
        return b
    }

    func testFindsSelectionWithPrompt() {
        // ваш случай: в Claude Code выделили «❯ Gjghj,eq» — приглашение не трогаем
        let b = buffer("Gjghj,eq доделать")
        XCTAssertEqual(b.locate("❯ Gjghj,eq"), 0..<8)
        XCTAssertEqual(b.locate("Gjghj,eq"), 0..<8)
        XCTAssertEqual(b.locate("доделать\n"), 9..<17)
        XCTAssertEqual(b.locate("user@mac ~ % Gjghj"), 0..<5)
    }

    func testRejectsTextThatWasNotTyped() {
        let b = buffer("Gjghj,eq доделать")
        XCTAssertNil(b.locate("Попробуй"))
        XCTAssertNil(b.locate("xGjghj"), "половину слова перед набранным не берём")
        XCTAssertNil(LineBuffer().locate("abc"))
        XCTAssertNil(b.locate("\n"))
    }

    func testPrefersOccurrenceNearestToCursor() {
        let b = buffer("ok, ok")
        XCTAssertEqual(b.locate("ok"), 4..<6)
    }

    func testReplaceKeepsCursorText() {
        var b = buffer("Gjghj,eq доделать")
        b.replace(0..<8, with: "Попробуй")
        XCTAssertEqual(String(b.text), "Попробуй доделать")
    }

    func testBackspaceBeyondKnownText() {
        var b = buffer("ab")
        b.delete(5)
        XCTAssertTrue(b.text.isEmpty)
        b.append("cd")
        XCTAssertEqual(String(b.text), "cd")
    }

    /// Буфер, который ведёт приложение (символы клавиш + замены движка), совпадает с тем,
    /// что на экране.
    func testMirrorsFieldWithAutocorrect() {
        let engine = TypingEngine(tables: Shared.tables)
        engine.detector = Shared.detector()
        let field = FakeField(engine: engine, layout: .en)
        var line = LineBuffer()
        for s in strokes("ghbdtn vbh? z ljvf hello world ntcn ", Shared.tables[.en]!) {
            let produced = field.table.character(for: s).map(String.init)
            if let r = engine.type(s, layout: field.layout) {
                field.apply(r, triggerText: produced)
                line.apply(r, typed: produced)
            } else {
                field.text += produced ?? ""
                line.append(produced ?? "")
            }
        }
        XCTAssertEqual(field.text, "привет мир, я дома hello world тест ")
        XCTAssertEqual(String(line.text), field.text)
    }
}
