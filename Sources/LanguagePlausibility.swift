import Foundation

// Trigram tables and wordlists vendored from
// https://github.com/graninilya/keyswitcher (MIT). Detection algorithm
// (wordlist short-circuit + trigram plausibility delta) follows the same
// design.

final class LanguagePlausibility {
    static let shared = LanguagePlausibility()

    private let trigramsEn: [String: Double]
    private let trigramsRu: [String: Double]
    private let wordsEn:    Set<String>
    private let wordsRu:    Set<String>

    private let missingPenalty: Double = -25.0

    private init() {
        self.trigramsEn = LanguagePlausibility.loadDict("trigrams_en")
        self.trigramsRu = LanguagePlausibility.loadDict("trigrams_ru")
        self.wordsEn    = LanguagePlausibility.loadSet("words_en")
        self.wordsRu    = LanguagePlausibility.loadSet("words_ru")
    }

    func contains(_ word: String, locale: String) -> Bool {
        switch locale {
        case "en": return wordsEn.contains(word)
        case "ru":
            // The list mostly spells ё as е.
            return wordsRu.contains(word) || (word.contains("ё")
                && wordsRu.contains(word.replacingOccurrences(of: "ё", with: "е")))
        default:   return false
        }
    }

    /// Linear scan (a few ms). Only called when punctuation follows a word that
    /// already looks mistyped.
    func hasRussianWord(withPrefix prefix: String) -> Bool {
        wordsRu.contains { $0.hasPrefix(prefix) }
    }

    /// Mean log-probability of " " + word + " " character trigrams under the
    /// given language's table. Higher = more native-looking.
    func score(_ word: String, locale: String) -> Double {
        let table = locale == "ru" ? trigramsRu : trigramsEn
        let padded = " " + word + " "
        let chars = Array(padded)
        guard chars.count >= 3 else { return -.infinity }
        var sum = 0.0
        for i in 0...(chars.count - 3) {
            let tg = String(chars[i..<(i + 3)])
            sum += table[tg] ?? missingPenalty
        }
        return sum / Double(chars.count - 2)
    }

    // MARK: - Loading

    private static func loadDict(_ name: String) -> [String: Double] {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let dict = try? JSONDecoder().decode([String: Double].self, from: data) else {
            NSLog("[Traple] failed to load \(name).json — detector will be inert")
            return [:]
        }
        return dict
    }

    private static func loadSet(_ name: String) -> Set<String> {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let arr = try? JSONDecoder().decode([String].self, from: data) else {
            NSLog("[Traple] failed to load \(name).json — wordlist empty")
            return []
        }
        return Set(arr)
    }
}
