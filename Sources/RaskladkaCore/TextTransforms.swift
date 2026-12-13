import Foundation

/// Преобразования выделенного текста: раскладка, регистр, транслит.
public enum TextTransforms {
    // MARK: - Раскладка

    /// Какой алфавит в тексте преобладает.
    public static func dominantScript(_ s: String) -> Lang? {
        var cyr = 0, lat = 0
        for ch in s.lowercased() {
            if ch == "ё" || ("а"..."я").contains(ch) { cyr += 1 } else if ("a"..."z").contains(ch) { lat += 1 }
        }
        if cyr == 0 && lat == 0 { return nil }
        return cyr > lat ? .ru : .en
    }

    /// В какой раскладке набран текст без букв («10$», «№5»): по знакам, которые есть
    /// только в одной из раскладок. nil — все знаки есть в обеих («10%», «"»).
    public static func symbolSource(_ s: String, tables: [Lang: LayoutTable]) -> Lang? {
        guard let ru = tables[.ru], let en = tables[.en] else { return nil }
        var onlyRu = 0, onlyEn = 0
        for ch in s {
            let inRu = ru.stroke(for: ch) != nil, inEn = en.stroke(for: ch) != nil
            if inRu && !inEn { onlyRu += 1 } else if inEn && !inRu { onlyEn += 1 }
        }
        if onlyRu == onlyEn { return nil }
        return onlyRu > onlyEn ? .ru : .en
    }

    /// Перевод текста в другую раскладку («ghbdtn» ↔ «привет»).
    /// Направление — по преобладающему алфавиту; в тексте без букв — по знакам, которые есть
    /// только в одной раскладке, иначе — `fallback` (обычно текущая раскладка).
    /// Возвращает текст и раскладку результата.
    public static func convertLayout(_ s: String, tables: [Lang: LayoutTable], from: Lang? = nil,
                                     fallback: Lang? = nil) -> (String, Lang)? {
        guard let src = from ?? dominantScript(s) ?? symbolSource(s, tables: tables) ?? fallback,
              let tFrom = tables[src], let tTo = tables[src.other] else { return nil }
        var out = ""
        for ch in s {
            if let st = tFrom.stroke(for: ch), let c = tTo.character(for: st) {
                out.append(c)
            } else {
                out.append(ch)
            }
        }
        return (out, src.other)
    }

    // MARK: - Регистр

    /// Инверсия регистра: «пРИВЕТ» → «Привет» (типичная ошибка с Caps Lock).
    public static func invertCase(_ s: String) -> String {
        String(s.map { ch -> String in
            let up = ch.uppercased(), low = ch.lowercased()
            if String(ch) == up && up != low { return low }
            if String(ch) == low && up != low { return up }
            return String(ch)
        }.joined())
    }

    // MARK: - Транслит

    static let cyrToLatMap: [Character: String] = [
        "а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "е": "e", "ё": "yo", "ж": "zh", "з": "z",
        "и": "i", "й": "y", "к": "k", "л": "l", "м": "m", "н": "n", "о": "o", "п": "p", "р": "r",
        "с": "s", "т": "t", "у": "u", "ф": "f", "х": "kh", "ц": "ts", "ч": "ch", "ш": "sh", "щ": "shch",
        "ъ": "", "ы": "y", "ь": "'", "э": "e", "ю": "yu", "я": "ya",
    ]

    /// Последовательности латиницы → кириллица, от длинных к коротким.
    static let latToCyrSeq: [(String, String)] = [
        ("shch", "щ"), ("sch", "щ"),
        ("yo", "ё"), ("jo", "ё"), ("yu", "ю"), ("ju", "ю"), ("ya", "я"), ("ja", "я"), ("ye", "е"),
        ("zh", "ж"), ("kh", "х"), ("ts", "ц"), ("ch", "ч"), ("sh", "ш"),
        ("a", "а"), ("b", "б"), ("v", "в"), ("g", "г"), ("d", "д"), ("e", "е"), ("z", "з"), ("i", "и"),
        ("j", "й"), ("k", "к"), ("l", "л"), ("m", "м"), ("n", "н"), ("o", "о"), ("p", "п"), ("r", "р"),
        ("s", "с"), ("t", "т"), ("u", "у"), ("f", "ф"), ("h", "х"), ("c", "ц"), ("w", "в"), ("x", "кс"),
        ("q", "к"), ("'", "ь"),
    ]

    static func lower(_ c: Character) -> Character {
        let s = c.lowercased()
        return s.count == 1 ? s.first! : c
    }

    static let cyrVowels: Set<Character> = ["а", "е", "ё", "и", "о", "у", "ы", "э", "ю", "я"]

    /// Транслит в сторону, противоположную преобладающему алфавиту.
    public static func translit(_ s: String) -> String {
        dominantScript(s) == .ru ? cyrToLat(s) : latToCyr(s)
    }

    public static func cyrToLat(_ s: String) -> String {
        let chars = Array(s)
        var out = ""
        for (i, ch) in chars.enumerated() {
            let low = lower(ch)
            guard let m = cyrToLatMap[low] else { out.append(ch); continue }
            if ch == low || m.isEmpty {
                out += m
            } else {
                // заглавная: «Щука» → «Shchuka», «ЩУКА» → «SHCHUKA»
                let neighbourUpper = (i + 1 < chars.count && chars[i + 1].isUppercase)
                    || (i > 0 && chars[i - 1].isUppercase && (i + 1 >= chars.count || !chars[i + 1].isLetter))
                out += neighbourUpper ? m.uppercased() : m.prefix(1).uppercased() + m.dropFirst()
            }
        }
        return out
    }

    public static func latToCyr(_ s: String) -> String {
        let chars = Array(s)
        var out = ""
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            let low = lower(ch)
            // «y», если это не «ya/yu/yo/ye»: после гласной — «й», иначе — «ы»
            if low == "y" {
                let next = i + 1 < chars.count ? lower(chars[i + 1]) : " "
                if !["a", "u", "o", "e"].contains(next) {
                    let prevVowel = out.last.map { cyrVowels.contains(lower($0)) } ?? false
                    let r = prevVowel ? "й" : "ы"
                    out += ch.isUppercase ? r.uppercased() : r
                    i += 1
                    continue
                }
            }
            var matched = false
            for (lat, cyr) in latToCyrSeq {
                let n = lat.count
                guard i + n <= chars.count else { continue }
                let chunk = String(chars[i..<(i + n)])
                guard chunk.lowercased() == lat else { continue }
                let allUpper = chunk.count > 1 && chunk == chunk.uppercased() && chunk != chunk.lowercased()
                let nextUpper = i + n < chars.count && chars[i + n].isUppercase
                if chars[i].isUppercase {
                    out += (allUpper || (nextUpper && n == 1)) ? cyr.uppercased() : cyr.prefix(1).uppercased() + cyr.dropFirst()
                } else {
                    out += cyr
                }
                i += n
                matched = true
                break
            }
            if !matched {
                out.append(ch)
                i += 1
            }
        }
        return out
    }
}
