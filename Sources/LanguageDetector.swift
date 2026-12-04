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

    static func detectRequiredMapping(for word: String, terminator: Character?, currentLocale: String) -> LayoutMapping? {
        guard word.count >= 2 else { return nil }
        let lower = word.lowercased()
        if bilingualTokens.contains(lower) { return nil }

        // Branch on the buffer's actual charset, not the system input source.
        // currentLocale is only used to disambiguate ASCII tokens (could be EN
        // text vs RU-on-QWERTY) and to gate Spanish.
        if lower.allSatisfy({ $0.isASCII }) {
            if let m = detectRussianOnQwerty(lower) { return m }
            if currentLocale != "es",
               looksLikeSpanishOnQwerty(word, terminator: terminator) {
                return LayoutMappings.qwertyToSpanish
            }
            if currentLocale == "es", looksLikeEnglishOnSpanish(word) {
                return LayoutMappings.spanishToQwerty
            }
        } else if lower.allSatisfy(isCyrillic) {
            if let m = detectEnglishOnRussian(lower) { return m }
        }
        return nil
    }

    // MARK: - RU/EN trigram-based detection

    private static func detectRussianOnQwerty(_ lower: String) -> LayoutMapping? {
        guard lower.allSatisfy({ $0.isASCII }) else { return nil }
        if isLegitimateEnglish(lower) { return nil }
        let swapped = LayoutMappings.qwertyToRussian.convert(lower)
        guard swapped.allSatisfy(isCyrillic) else { return nil }
        return shouldConvert(original: lower, swapped: swapped, from: "en", to: "ru")
            ? LayoutMappings.qwertyToRussian : nil
    }

    private static func detectEnglishOnRussian(_ lower: String) -> LayoutMapping? {
        guard lower.allSatisfy(isCyrillic) else { return nil }
        if LanguagePlausibility.shared.contains(lower, locale: "ru") { return nil }
        let swapped = LayoutMappings.russianToQwerty.convert(lower)
        guard swapped.allSatisfy({ $0.isASCII }) else { return nil }
        return shouldConvert(original: lower, swapped: swapped, from: "ru", to: "en")
            ? LayoutMappings.russianToQwerty : nil
    }

    /// Decision shared by both directions: very short tokens need a wordlist
    /// hit on the swapped side, 4-letter tokens a wider trigram margin.
    private static func shouldConvert(original: String, swapped: String, from: String, to: String) -> Bool {
        // Swapped form is verifiably English (incl. contractions like "he's",
        // which the plain wordlist lacks) → convert.
        if to == "en", isLegitimateEnglish(swapped) { return true }
        let n = swapped.filter { $0 != "'" }.count
        if n <= wordlistOnlyMaxLength {
            return LanguagePlausibility.shared.contains(swapped, locale: to)
        }
        let orig = LanguagePlausibility.shared.score(original, locale: from)
        let swap = LanguagePlausibility.shared.score(swapped,  locale: to)
        let threshold = n == 4 ? shortTrigramDeltaThreshold : trigramDeltaThreshold
        return swap > orig + threshold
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

    private static func looksLikeSpanishOnQwerty(_ word: String, terminator: Character?) -> Bool {
        guard word.allSatisfy({ $0.isASCII }) else { return false }
        // Try the mapping: `;`→ñ, `:`→Ñ, `\\`→ç, `=`→¡, `+`→¿, etc.
        let swapped = LayoutMappings.qwertyToSpanish.convert(word).lowercased()
        guard containsSpanishChar(swapped) else { return false }
        if spanishÑWords.contains(swapped) { return true }
        // Also accept terminator-as-tell: trailing `;` or `:` after a 3+ char
        // word, where appending ñ/Ñ produces a known word.
        if let t = terminator, spanishTells.contains(t), word.count >= 3 {
            let mappedTerm: Character = (t == ";") ? "ñ" : "Ñ"
            let candidate = (word + String(mappedTerm)).lowercased()
            if spanishÑWords.contains(candidate) { return true }
        }
        return false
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

    private static let spanishTells: Set<Character> = [";", ":"]

    // MARK: - Helpers

    private static func containsSpanishChar(_ word: String) -> Bool {
        word.contains(where: { "ñÑçÇáéíóúüÁÉÍÓÚÜ¡¿".contains($0) })
    }

    private static func isCyrillic(_ c: Character) -> Bool {
        guard let scalar = c.unicodeScalars.first else { return false }
        return scalar.value >= 0x0400 && scalar.value <= 0x04FF
    }
}
