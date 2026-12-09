import XCTest
@testable import RaskladkaCore

final class DetectorTests: XCTestCase {
    let det = Shared.detector()
    let tables = Shared.tables

    func decide(_ typed: String, _ cur: Lang, _ ctx: Lang? = nil) -> Bool {
        let alt = tables[cur.other]!.render(strokes(typed, tables[cur]!))
        return det.decide(typed: typed, alt: alt, cur: cur, context: ctx).convert
    }

    func testDictionariesLoaded() {
        XCTAssertGreaterThan(Shared.ru.wordCount, 100_000)
        XCTAssertGreaterThan(Shared.en.wordCount, 50_000)
        XCTAssertTrue(Shared.ru.contains("ещё"))   // ё нормализуется в е
        XCTAssertTrue(Shared.en.hasPrefix("hel"))
        XCTAssertFalse(Shared.en.hasPrefix("ghbd"))
    }

    func testObviousWrongLayout() {
        XCTAssertTrue(decide("ghbdtn", .en))
        XCTAssertTrue(decide("Ghbdtn", .en))
        XCTAssertTrue(decide("GHBDTN", .en))
        XCTAssertTrue(decide("руддщ", .ru))
        XCTAssertTrue(decide("'nj", .en))      // это
        XCTAssertTrue(decide("to`", .en))      // ещё
        XCTAssertTrue(decide("ghbdtn?", .en))  // привет,
    }

    func testCorrectLayoutKept() {
        for w in ["hello", "world", "json", "ssh", "http", "ifconfig", "github", "ok"] {
            XCTAssertFalse(decide(w, .en), w)
        }
        for w in ["привет", "мир", "спасибо", "щас", "спс"] {
            XCTAssertFalse(decide(w, .ru), w)
        }
        XCTAssertFalse(decide("hello,", .en))
        XCTAssertFalse(decide("file.txt", .en))
    }

    func testTyposAreStillRecognised() {
        XCTAssertTrue(decide("ghbdtnb", .en))   // приветь? нет: «приветы» с опечаткой → near word
        XCTAssertTrue(decide("cgfcbjj", .en))   // спасиоо
    }

    func testSingleLettersFollowContext() {
        XCTAssertTrue(decide("z", .en))          // я — без контекста исправляем
        XCTAssertFalse(decide("b", .en, .en))    // plan b — английский контекст
        XCTAssertTrue(decide("b", .en, .ru))     // и
        XCTAssertFalse(decide("a", .en))         // английское «a»
    }

    func testLearningOverridesDetector() {
        let store = LearningStore(url: nil, threshold: 1)
        let d = Shared.detector()
        d.learning = store
        store.setNever("ghbdtn", .en, true)
        XCTAssertFalse(d.decide(typed: "ghbdtn", alt: "привет", cur: .en, context: nil).convert)
        store.setAlways("hello", .en, true)
        XCTAssertTrue(d.decide(typed: "hello", alt: "руддщ", cur: .en, context: nil).convert)
    }

    func testEarlyDetection() {
        XCTAssertTrue(det.decideEarly(typed: "ghbdt", alt: "приве", cur: .en, context: nil))
        XCTAssertFalse(det.decideEarly(typed: "ghbd", alt: "прив", cur: .en, context: nil)) // меньше 5 букв
        XCTAssertFalse(det.decideEarly(typed: "hello", alt: "руддщ", cur: .en, context: nil))
        XCTAssertFalse(det.decideEarly(typed: "githu", alt: "пшерг", cur: .en, context: nil))
    }

    /// Сверка с эталонной реализацией на Python (scripts/), на которой подбирались пороги.
    func testMatchesReferenceVectors() throws {
        let text = try String(contentsOf: Repo.fixtures.appendingPathComponent("detector-vectors.tsv"), encoding: .utf8)
        var total = 0, mismatches: [String] = []
        for line in text.split(separator: "\n") {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count == 5, let cur = Lang(rawValue: f[2]) else { continue }
            let ctx = Lang(rawValue: f[3])
            let expected = f[4] == "1"
            total += 1
            let got = det.decide(typed: f[0], alt: f[1], cur: cur, context: ctx).convert
            if got != expected { mismatches.append("\(f[0])/\(f[1]) \(f[2]) ctx=\(f[3]) ждали \(expected)") }
        }
        XCTAssertGreaterThan(total, 4000)
        XCTAssertLessThanOrEqual(mismatches.count, total / 500, mismatches.prefix(20).joined(separator: "\n"))
        if !mismatches.isEmpty { print("Расхождения с эталоном:", mismatches.prefix(20)) }
    }
}
