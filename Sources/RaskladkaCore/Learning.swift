import Foundation

/// Самообучение. Слова хранятся так, как они печатались в исходной раскладке
/// («en:ifconfig», «ru:руддщ»).
///
/// * Отменил автоисправление (двойным ⇧ или стер и перенабрал в той же раскладке)
///   `threshold` раз — слово попадает в «Не исправлять».
/// * Сам исправил слово горячей клавишей `threshold` раз — в «Всегда исправлять».
public final class LearningStore: @unchecked Sendable {
    public struct Counter: Codable, Equatable {
        public var rejected = 0
        public var forced = 0
    }

    struct State: Codable {
        var counters: [String: Counter] = [:]
        var never: [String] = []
        var always: [String] = []
    }

    public struct Entry: Hashable, Comparable {
        public let lang: Lang
        public let text: String
        public var key: String { LearningStore.key(text, lang) }
        public static func < (a: Entry, b: Entry) -> Bool { (a.text, a.lang.rawValue) < (b.text, b.lang.rawValue) }
    }

    public var threshold: Int
    /// Вызывается после любого изменения (для интерфейса).
    public var onChange: (() -> Void)?

    private var counters: [String: Counter] = [:]
    private var never: Set<String> = []
    private var always: Set<String> = []
    private let url: URL?

    public init(url: URL?, threshold: Int = 2) {
        self.url = url
        self.threshold = threshold
        if let url, let data = try? Data(contentsOf: url),
           let state = try? JSONDecoder().decode(State.self, from: data) {
            counters = state.counters
            never = Set(state.never)
            always = Set(state.always)
        }
    }

    public static func key(_ text: String, _ lang: Lang) -> String {
        "\(lang.rawValue):\(text.lowercased())"
    }

    static func parse(_ key: String) -> Entry? {
        guard let colon = key.firstIndex(of: ":"), let lang = Lang(rawValue: String(key[..<colon])) else { return nil }
        return Entry(lang: lang, text: String(key[key.index(after: colon)...]))
    }

    // MARK: - Запросы

    public func isNever(_ text: String, _ lang: Lang) -> Bool { never.contains(Self.key(text, lang)) }
    public func isAlways(_ text: String, _ lang: Lang) -> Bool { always.contains(Self.key(text, lang)) }

    /// Есть ли в «Не исправлять» слово этой раскладки, начинающееся с `prefix`.
    public func hasNeverWord(startingWith prefix: String, _ lang: Lang) -> Bool {
        let p = Self.key(prefix, lang)
        return never.contains { $0.hasPrefix(p) }
    }

    public var neverEntries: [Entry] { never.compactMap(Self.parse).sorted() }
    public var alwaysEntries: [Entry] { always.compactMap(Self.parse).sorted() }

    public func counter(_ text: String, _ lang: Lang) -> Counter {
        counters[Self.key(text, lang)] ?? Counter()
    }

    // MARK: - Обучение

    /// Пользователь отменил автоисправление. Возвращает true, если слово только что
    /// попало в «Не исправлять».
    @discardableResult
    public func recordRejection(_ text: String, _ lang: Lang) -> Bool {
        let k = Self.key(text, lang)
        var c = counters[k] ?? Counter()
        c.rejected += 1
        c.forced = 0
        counters[k] = c
        var learned = false
        if c.rejected >= threshold, !never.contains(k) {
            never.insert(k)
            always.remove(k)
            learned = true
        }
        changed()
        return learned
    }

    /// Пользователь сам исправил слово горячей клавишей. Возвращает true, если слово
    /// только что попало в «Всегда исправлять».
    @discardableResult
    public func recordForced(_ text: String, _ lang: Lang) -> Bool {
        let k = Self.key(text, lang)
        var c = counters[k] ?? Counter()
        c.forced += 1
        c.rejected = 0
        counters[k] = c
        var learned = false
        if c.forced >= threshold, !always.contains(k) {
            always.insert(k)
            never.remove(k)
            learned = true
        }
        changed()
        return learned
    }

    // MARK: - Ручное редактирование списков

    public func setNever(_ text: String, _ lang: Lang, _ on: Bool) {
        let k = Self.key(text, lang)
        if on { never.insert(k); always.remove(k) } else { never.remove(k); counters[k] = nil }
        changed()
    }

    public func setAlways(_ text: String, _ lang: Lang, _ on: Bool) {
        let k = Self.key(text, lang)
        if on { always.insert(k); never.remove(k) } else { always.remove(k); counters[k] = nil }
        changed()
    }

    public func resetAll() {
        counters = [:]
        never = []
        always = []
        changed()
    }

    // MARK: - Хранение

    private func changed() {
        save()
        onChange?()
    }

    public func save() {
        guard let url else { return }
        let state = State(counters: counters, never: never.sorted(), always: always.sorted())
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
