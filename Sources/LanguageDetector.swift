import Foundation

struct LanguageDetector {

    private static let trigramDeltaThreshold: Double = 2.0   // nat / trigram
    /// 4-letter tokens carry little trigram evidence — demand a wider margin.
    private static let shortTrigramDeltaThreshold: Double = 3.0
    /// Tokens up to this length are converted only when the swapped form is a
    /// real word in the target language (trigram stats are unreliable here).
    private static let wordlistOnlyMaxLength = 3

    /// English contraction suffixes after an apostrophe (he's, don't, we're…).
    private static let englishClitics: Set<String> = ["s", "t", "re", "ve", "ll", "d", "m"]

    /// Abbreviations / tech tokens that are legitimate on the EN layout but
    /// whose layout-swap happens to look like (or be) a Russian word.
    private static let englishAbbreviations: Set<String> = [
        "bg", "vs", "ok", "id", "pr", "ui", "ux", "os", "db", "ip", "pc", "tv",
        "ai", "ml", "js", "ts", "py", "sh", "cd", "ls", "rm", "mv", "cp", "gh",
        "git", "npm", "gui", "cli", "api", "sdk", "url", "css", "html", "http",
        "ios", "sql", "cpu", "gpu", "ram", "usb", "pdf", "png", "jpg", "gif",
        "json", "xml", "yaml", "src", "lib", "bin", "tmp", "dev", "env", "app",
        "cmd", "ctrl", "alt", "esc", "thx", "pls", "kbd", "fyi", "asap", "tbh",
        "imo", "wip", "repo", "func", "impl", "config",
    ]

    /// Common English function words missing from the vendored wordlist
    /// (`her` swaps to the Russian word `рук`). Treated as already-valid English.
    private static let englishStopwords: Set<String> = [
        "her", "hers", "his", "its", "is", "into", "per", "theirs", "yours",
        "ours", "ain", "lol", "omg", "wtf", "idk",
    ]

    /// Tokens that are valid words in BOTH layouts (`bg` ↔ `ип`). Never
    /// converted in either direction.
    private static let bilingualTokens: Set<String> = ["bg", "ип"]

    /// Units and abbreviations that are fine as typed on the Russian layout.
    /// Not in the wordlist, so an English token is never converted INTO one
    /// (`r,` must not become `кб`).
    private static let russianAbbreviations: Set<String> = [
        "кг", "км", "см", "мм", "мг", "мл", "кв", "кб", "мб", "гб", "тб", "дб",
        "гц", "рф", "тв", "тс", "шт", "др", "пр", "ул", "св", "гр", "ст", "сч",
        "мс", "вт", "нм", "лс", "ск", "дж",
    ]

    /// Keys that print punctuation on the English layout but a letter
    /// (х ъ ж э б ю) on the Russian one. While typing on the English layout
    /// they may belong to the word, so they don't end it by themselves.
    static let softPunctuation: Set<Character> = ["[", "]", "{", "}", ";", ":", ",", ".", "<", ">", "\""]
    /// Same, plus the apostrophe, for peeling punctuation off a finished token.
    private static let peelable: Set<Character> = softPunctuation.union(["'"])
    /// More leading/trailing marks than this are never part of a word.
    private static let maxPeel = 4

    struct Conversion: Equatable {
        let mapping: LayoutMapping
        let original: String
        /// `original` with its word part converted. Punctuation that isn't part
        /// of the word (`ghbdtn,` → `привет,`) is kept as typed.
        let converted: String

        static func == (a: Conversion, b: Conversion) -> Bool {
            a.mapping.id == b.mapping.id && a.original == b.original && a.converted == b.converted
        }
    }

    // MARK: - Keystroke decisions

    enum KeyAction: Equatable {
        case append                // part of the word so far
        case convert(Conversion)   // the word before this key is wrong: fix it
        case endWord               // the word is over and stays as typed
    }

    /// What typing `char` after `word` means. Pure, so tests can replay typing.
    static func action(word: String, char: Character, currentLocale: String) -> KeyAction {
        if currentLocale == "en", softPunctuation.contains(char) {
            if let c = detectEarly(word: word, next: char) { return .convert(c) }
            return .append
        }
        guard isTerminator(char) else { return .append }
        if let c = detect(word: word, currentLocale: currentLocale) { return .convert(c) }
        return .endWord
    }

    static func isTerminator(_ char: Character) -> Bool {
        " \t\r\n.,!?;:()[]{}\"\u{1B}".contains(char)
    }

    /// `ghbdtn` + `,`: "привет" is a word and no Russian word starts with
    /// "приветб", so the comma really is a comma. No need to wait for the space.
    private static func detectEarly(word: String, next: Character) -> Conversion? {
        guard word.count >= 2 else { return nil }
        let map = LayoutMappings.qwertyToRussian
        let lower = word.lowercased()
        if isBlockedEnglish(word) { return nil }
        let swapped = map.convert(lower).lowercased()
        guard swapped.allSatisfy(isCyrillic),
              LanguagePlausibility.shared.contains(swapped, locale: "ru") else { return nil }
        let longer = swapped + map.convert(String(next)).lowercased()
        if LanguagePlausibility.shared.hasRussianWord(withPrefix: longer) { return nil }
        return Conversion(mapping: map, original: word, converted: map.convert(word))
    }

    /// Decide whether a finished token was typed on the wrong layout.
    static func detect(word: String, currentLocale: String) -> Conversion? {
        guard word.count >= 2 else { return nil }
        let lower = word.lowercased()
        if bilingualTokens.contains(lower) { return nil }

        // Branch on the buffer's actual charset, not the system input source.
        // currentLocale is only used to disambiguate ASCII tokens (could be EN
        // text vs RU-on-QWERTY) and to gate Spanish.
        if lower.allSatisfy({ $0.isASCII }) {
            if let c = detectRussianOnQwerty(word, currentLocale: currentLocale) { return c }
            if currentLocale == "es", looksLikeEnglishOnSpanish(word) {
                return whole(word, LayoutMappings.spanishToQwerty)
            }
        } else if lower.allSatisfy(isCyrillic) {
            return detectEnglishOnRussian(word)
        }
        return nil
    }

    /// User explicitly asked to convert `word` (Left Option tap): always
    /// converts, only decides which outer punctuation belongs to the word.
    static func manualConversion(of word: String, currentLocale: String) -> Conversion {
        if word.contains(where: isCyrillic) { return whole(word, LayoutMappings.russianToQwerty) }
        if !word.contains(where: { $0.isLetter }), currentLocale == "ru" {
            return whole(word, LayoutMappings.russianToQwerty)
        }
        let cands = candidates(word)
        if let hit = cands.first(where: { LanguagePlausibility.shared.contains($0.swapped, locale: "ru") }) {
            return hit.conversion
        }
        let best = cands.filter { $0.swapped.count >= 2 }.max {
            LanguagePlausibility.shared.score($0.swapped, locale: "ru") <
                LanguagePlausibility.shared.score($1.swapped, locale: "ru")
        }
        return best?.conversion ?? whole(word, LayoutMappings.qwertyToRussian)
    }

    private static func whole(_ word: String, _ mapping: LayoutMapping) -> Conversion {
        Conversion(mapping: mapping, original: word, converted: mapping.convert(word))
    }

    // MARK: - RU/EN trigram-based detection

    private struct Candidate {
        let conversion: Conversion
        let swapped: String   // lowercased Russian reading of the word part
    }

    /// Russian readings of a QWERTY token, longest word part first: every way
    /// of treating outer punctuation as letters or as real punctuation.
    private static func candidates(_ word: String) -> [Candidate] {
        let chars = Array(word)
        let map = LayoutMappings.qwertyToRussian
        let lead = min(chars.prefix { peelable.contains($0) }.count, maxPeel)
        let trail = min(chars.reversed().prefix { peelable.contains($0) }.count, maxPeel)
        var out: [Candidate] = []
        for l in 0...lead {
            for t in 0...trail where l + t < chars.count {
                let core = String(chars[l..<(chars.count - t)])
                let conv = map.convert(core)
                let low = conv.lowercased()
                guard low.allSatisfy(isCyrillic) else { continue }
                out.append(Candidate(
                    conversion: Conversion(mapping: map, original: word,
                                           converted: String(chars[0..<l]) + conv + String(chars[(chars.count - t)...])),
                    swapped: low))
            }
        }
        return out.sorted { $0.swapped.count > $1.swapped.count }
    }

    private static func peel(_ word: String) -> String {
        let front = word.drop { peelable.contains($0) }
        return String(front.reversed().drop { peelable.contains($0) }.reversed())
    }

    /// English as typed, ignoring punctuation around it (`"hello",`).
    private static func isBlockedEnglish(_ word: String) -> Bool {
        let lower = word.lowercased()
        let core = peel(lower)
        if core.isEmpty { return true }
        if bilingualTokens.contains(core) || isLegitimateEnglish(lower) || isLegitimateEnglish(core) { return true }
        // An initial or list letter: "T." is not "ею".
        if core.count == 1, lower == core + "." { return true }
        // Two capitals are an abbreviation (NJ, CD), not a shouted "то".
        let letters = peel(word)
        if letters.count == 2, letters.allSatisfy({ $0.isUppercase }) { return true }
        return false
    }

    private static func detectRussianOnQwerty(_ word: String, currentLocale: String) -> Conversion? {
        // "Vs" opening a sentence is "Мы"; lowercase "vs" stays English.
        if peel(word) == "Vs", let c = candidates(word).first(where: { $0.swapped == "мы" }) { return c.conversion }
        if isBlockedEnglish(word) { return nil }
        let cands = candidates(word)
        if let hit = cands.first(where: { $0.swapped.count >= 2 && LanguagePlausibility.shared.contains($0.swapped, locale: "ru") }) {
            return hit.conversion
        }
        if currentLocale != "es", let es = detectSpanishOnQwerty(word) { return es }

        // No dictionary hit: fall back to trigram plausibility.
        let core = peel(word.lowercased())
        let segments = core.split { softPunctuation.contains($0) }.map(String.init)
        if segments.count > 1 {
            // Punctuation inside the token: "github.com", "a;b", "e.g".
            if segments.contains(where: { $0.count >= 2 && isLegitimateEnglish($0) }) { return nil }
            if core.count < 6 { return nil }
        }
        let orig = segments.map { LanguagePlausibility.shared.score($0, locale: "en") }.max() ?? 0
        var best: (score: Double, conversion: Conversion)?
        for c in cands where c.swapped.count > wordlistOnlyMaxLength {
            let s = LanguagePlausibility.shared.score(c.swapped, locale: "ru")
            let threshold = c.swapped.count == 4 ? shortTrigramDeltaThreshold : trigramDeltaThreshold
            if s > orig + threshold, s > (best?.score ?? -.infinity) { best = (s, c.conversion) }
        }
        return best?.conversion
    }

    private static func detectEnglishOnRussian(_ word: String) -> Conversion? {
        let lower = word.lowercased()
        if russianAbbreviations.contains(lower) { return nil }
        if LanguagePlausibility.shared.contains(lower, locale: "ru") { return nil }
        let map = LayoutMappings.russianToQwerty
        let swapped = map.convert(lower)
        guard swapped.allSatisfy({ $0.isASCII }) else { return nil }
        // Verifiably English (incl. contractions like "he's", which the plain
        // wordlist lacks), possibly with punctuation: "руддщб" is "hello,".
        if isLegitimateEnglish(swapped) { return whole(word, map) }
        let core = peel(swapped)
        if core.count >= 2, core.count < swapped.count, isLegitimateEnglish(core) { return whole(word, map) }
        if core.count <= wordlistOnlyMaxLength || core.contains(where: { softPunctuation.contains($0) }) { return nil }
        let orig = LanguagePlausibility.shared.score(lower, locale: "ru")
        let swap = LanguagePlausibility.shared.score(core, locale: "en")
        let threshold = core.count == 4 ? shortTrigramDeltaThreshold : trigramDeltaThreshold
        return swap > orig + threshold ? whole(word, map) : nil
    }

    /// True for tokens that are already valid English: wordlist hits,
    /// contractions / possessives ("he's", "don't"), trailing-apostrophe
    /// plurals ("dogs'"), and common abbreviations.
    private static func isLegitimateEnglish(_ lower: String) -> Bool {
        let plain = lower.replacingOccurrences(of: "\u{2019}", with: "'")
        if englishAbbreviations.contains(plain) || englishStopwords.contains(plain) { return true }
        if LanguagePlausibility.shared.contains(plain, locale: "en") { return true }
        guard plain.contains("'") else { return false }
        // Leading apostrophe is the Russian "э" key — don't strip it.
        let parts = plain.split(separator: "'", omittingEmptySubsequences: false).map(String.init)
        if parts.count == 2, !parts[0].isEmpty, parts[0].allSatisfy({ $0.isLetter }) {
            if englishClitics.contains(parts[1]) { return true }
            if parts[1].isEmpty, LanguagePlausibility.shared.contains(parts[0], locale: "en") { return true }
        }
        return false
    }

    // MARK: - Spanish detection
    //
    // Spanish ISO shares all letter keys with QWERTY — only punctuation
    // differs. Detection is intrinsically narrow: only fires when a
    // Spanish-specific char (ñ, ¡, ¿, ç) is present after layout swap AND
    // the swapped word is in a curated Spanish-ñ-words list. We don't have
    // a Spanish trigram table, so we trade coverage for low false-positive
    // rate.

    /// Common Spanish words containing ñ. Curated, ~120 entries. Covers the
    /// realistic case of typing one of these on EN layout (`;` substitutes for
    /// ñ, e.g. `se;or` → `señor`).
    private static let spanishÑWords: Set<String> = [
        "año","años","niño","niños","niña","niñas",
        "señor","señora","señores","señorita","señoritas",
        "mañana","mañanas",
        "español","española","españoles","españolas","españa",
        "compañía","compañías","compañero","compañera","compañeros","compañeras",
        "montaña","montañas","sueño","sueños","dueño","dueña","dueños","dueñas",
        "baño","baños","daño","daños","engaño","engaños",
        "otoño","otoños","extraño","extraña","extraños","extrañas",
        "pequeño","pequeña","pequeños","pequeñas",
        "peña","peñas","piña","piñas","caña","cañas","caño","cañón","cañones",
        "leña","puño","puños","uña","uñas","araña","arañas",
        "señal","señales","señalar","enseñar","enseñanza","enseñanzas",
        "muñeca","muñecas","muñeco","muñecos","moño","moños","paño","paños",
        "ceño","sueña","sueñan","soñar","soñador",
        "hazaña","hazañas","ñoño","ñoña","ñame","ñu",
        "acompañar","acompaña","acompañan","desempeñar","desempeño",
        "daño","reseña","reseñas","seña","señas",
        "doña","saña","cuño","cuñado","cuñada","cuñados","cuñadas",
        "ciñe","riñe","tiña","tañe",
    ]

    private static func detectSpanishOnQwerty(_ word: String) -> Conversion? {
        // Try the mapping: `;`→ñ, `:`→Ñ. Trailing marks may be real punctuation.
        let map = LayoutMappings.qwertyToSpanish
        let chars = Array(word)
        let trail = min(chars.reversed().prefix { softPunctuation.contains($0) }.count, maxPeel)
        for t in 0...trail where t < chars.count {
            let core = map.convert(String(chars[0..<(chars.count - t)]))
            if spanishÑWords.contains(core.lowercased()) {
                return Conversion(mapping: map, original: word,
                                  converted: core + String(chars[(chars.count - t)...]))
            }
        }
        return nil
    }

    private static func looksLikeEnglishOnSpanish(_ word: String) -> Bool {
        // User on Spanish layout typing English: letter keys produce same
        // letters as QWERTY, so the buffer is normally already-correct
        // English. Only fires if the user accidentally produced a
        // Spanish-specific char inside what was meant to be English (rare).
        guard containsSpanishChar(word) else { return false }
        let swapped = LayoutMappings.spanishToQwerty.convert(word).lowercased()
        guard swapped.allSatisfy({ $0.isASCII }) else { return false }
        if LanguagePlausibility.shared.contains(swapped, locale: "en") { return true }
        // Fallback: trigram score on the swapped form.
        let s = LanguagePlausibility.shared.score(swapped, locale: "en")
        return s > -10.0
    }

    // MARK: - Helpers

    private static func containsSpanishChar(_ word: String) -> Bool {
        word.contains(where: { "ñÑçÇáéíóúüÁÉÍÓÚÜ¡¿".contains($0) })
    }

    private static func isCyrillic(_ c: Character) -> Bool {
        guard let scalar = c.unicodeScalars.first else { return false }
        return scalar.value >= 0x0400 && scalar.value <= 0x04FF
    }
}
