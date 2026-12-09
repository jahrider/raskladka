import Foundation

/// Модель языка: частотный словарь + символьная триграммная модель.
/// Нужна, чтобы оценить, насколько строка похожа на слово этого языка.
public final class LanguageModel: @unchecked Sendable {
    public let lang: Lang
    private var counts: [String: Double] = [:]
    private var total: Double = 0
    /// Отсортированные слова — для проверки префикса (исправление до конца слова).
    private var sortedWords: [String] = []

    // Триграммная модель на индексах символов. 0 = «^» (начало), 1 = «$» (конец).
    private let charIndex: [Character: Int]
    private let k: Int
    private var c1: [Double]
    private var c2: [Double]
    private var c3: [Double]
    private var c1Total: Double = 0

    /// Буквы алфавита для поиска «почти слов» (одна опечатка).
    private let editAlphabet: [Character]

    public static let ruLetters = Array("абвгдежзийклмнопрстуфхцчшщъыьэюя")
    public static let enLetters = Array("abcdefghijklmnopqrstuvwxyz")

    public init(lang: Lang, entries: [(String, Double)]) {
        self.lang = lang
        let letters = lang == .ru ? Self.ruLetters : Self.enLetters + ["'"]
        var idx: [Character: Int] = ["^": 0, "$": 1]
        for (i, ch) in letters.enumerated() { idx[ch] = i + 2 }
        charIndex = idx
        k = letters.count + 2
        c1 = Array(repeating: 0, count: k)
        c2 = Array(repeating: 0, count: k * k)
        c3 = Array(repeating: 0, count: k * k * k)
        editAlphabet = lang == .ru ? Self.ruLetters : Self.enLetters

        counts.reserveCapacity(entries.count)
        for (w, c) in entries {
            let n = normalize(w)
            guard counts[n] == nil else { continue }
            counts[n] = c
            total += c
            train(n, weight: c.squareRoot())
        }
        sortedWords = counts.keys.sorted()
        c1Total = c1.reduce(0, +)
    }

    /// Загружает словарь из файла «слово<TAB>частота» по строке на слово.
    public static func load(lang: Lang, url: URL) throws -> LanguageModel {
        let text = try String(contentsOf: url, encoding: .utf8)
        var entries: [(String, Double)] = []
        entries.reserveCapacity(130_000)
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let tab = line.firstIndex(of: "\t") else { continue }
            let word = String(line[..<tab])
            let count = Double(line[line.index(after: tab)...]) ?? 1
            entries.append((word, count))
        }
        return LanguageModel(lang: lang, entries: entries)
    }

    public var wordCount: Int { counts.count }

    // MARK: - Нормализация и форма слова

    public func normalize(_ w: String) -> String {
        let l = w.lowercased()
        return lang == .ru ? l.replacingOccurrences(of: "ё", with: "е") : l
    }

    /// Буква ли это для языка (без учёта регистра).
    public func isLetter(_ c: Character) -> Bool {
        let s = String(c).lowercased()
        guard s.count == 1, let l = s.first else { return false }
        if lang == .ru { return l == "ё" || ("а"..."я").contains(l) }
        return ("a"..."z").contains(l)
    }

    /// Похоже ли на слово по форме: только буквы (у английского — один апостроф внутри).
    public func hasValidShape(_ w: String) -> Bool {
        let n = normalize(w)
        guard !n.isEmpty else { return false }
        if lang == .ru {
            return n.allSatisfy { ("а"..."я").contains($0) }
        }
        let parts = n.split(separator: "'", omittingEmptySubsequences: false)
        guard parts.count <= 2, parts.allSatisfy({ !$0.isEmpty }) else { return false }
        return parts.allSatisfy { $0.allSatisfy { ("a"..."z").contains($0) } }
    }

    // MARK: - Словарь

    public func contains(_ w: String) -> Bool { counts[normalize(w)] != nil }

    /// log10 относительной частоты слова или nil, если слова нет в словаре.
    public func logFrequency(_ w: String) -> Double? {
        guard let c = counts[normalize(w)], total > 0 else { return nil }
        return log10(c / total)
    }

    /// Есть ли в словаре хотя бы одно слово, начинающееся с `prefix`.
    public func hasPrefix(_ prefix: String) -> Bool {
        let p = normalize(prefix)
        guard !p.isEmpty else { return true }
        var lo = 0, hi = sortedWords.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if sortedWords[mid] < p { lo = mid + 1 } else { hi = mid }
        }
        return lo < sortedWords.count && sortedWords[lo].hasPrefix(p)
    }

    /// Есть ли в словаре слово на расстоянии одной правки
    /// (удаление, замена, перестановка соседних, вставка буквы).
    public func isNearWord(_ w: String) -> Bool {
        let s = Array(normalize(w))
        let n = s.count
        func has(_ chars: [Character]) -> Bool { counts[String(chars)] != nil }
        for i in 0..<n {
            var del = s; del.remove(at: i)
            if has(del) { return true }
            var rep = s
            for a in editAlphabet where a != s[i] {
                rep[i] = a
                if has(rep) { return true }
            }
            if i < n - 1 {
                var tr = s; tr.swapAt(i, i + 1)
                if has(tr) { return true }
            }
        }
        for i in 0...n {
            var ins = s; ins.insert(" ", at: i)
            for a in editAlphabet {
                ins[i] = a
                if has(ins) { return true }
            }
        }
        return false
    }

    // MARK: - Триграммы

    private func indices(_ w: String) -> [Int]? {
        var out: [Int] = [0, 0]
        for ch in w {
            guard let i = charIndex[ch] else { return nil }
            out.append(i)
        }
        out.append(1)
        return out
    }

    private func train(_ w: String, weight: Double) {
        guard let s = indices(w) else { return }
        for i in 0..<s.count {
            c1[s[i]] += weight
            if i >= 1 { c2[s[i - 1] * k + s[i]] += weight }
            if i >= 2 { c3[(s[i - 2] * k + s[i - 1]) * k + s[i]] += weight }
        }
    }

    /// Средний натуральный логарифм вероятности символа (чем ближе к нулю, тем «роднее»).
    /// Для строк с чужими символами возвращает -9.
    public func ngramScore(_ w: String) -> Double {
        guard let s = indices(normalize(w)) else { return -9 }
        var sum = 0.0
        for i in 2..<s.count {
            let ch = s[i]
            var p = (c1[ch] + 0.5) / (c1Total + 0.5 * 60)
            // биграмма: история из одного символа
            let h1 = s[i - 1]
            let hc1 = c1[h1]
            if hc1 > 0 {
                let lam = hc1 / (hc1 + 5)
                p = lam * c2[h1 * k + ch] / hc1 + (1 - lam) * p
            }
            // триграмма: история из двух символов
            let h2 = s[i - 2] * k + s[i - 1]
            let hc2 = c2[h2]
            if hc2 > 0 {
                let lam = hc2 / (hc2 + 5)
                p = lam * c3[h2 * k + ch] / hc2 + (1 - lam) * p
            }
            sum += log(p)
        }
        return sum / Double(s.count - 2)
    }
}
