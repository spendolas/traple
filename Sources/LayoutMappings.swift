import Foundation

struct LayoutMapping {
    let id: String
    let fromLocale: String
    let toLocale: String
    let charMap: [Character: Character]

    func convert(_ text: String) -> String {
        String(text.map { charMap[$0] ?? $0 })
    }
}

enum LayoutMappings {

    // MARK: - Russian ЙЦУКЕН ↔ US QWERTY

    static let qwertyToRussian: LayoutMapping = {
        let pairs: [(Character, Character)] = [
            ("q","й"), ("w","ц"), ("e","у"), ("r","к"), ("t","е"),
            ("y","н"), ("u","г"), ("i","ш"), ("o","щ"), ("p","з"),
            ("[","х"), ("]","ъ"), ("\\","ё"),
            ("a","ф"), ("s","ы"), ("d","в"), ("f","а"), ("g","п"),
            ("h","р"), ("j","о"), ("k","л"), ("l","д"), (";","ж"),
            ("'","э"),
            ("z","я"), ("x","ч"), ("c","с"), ("v","м"), ("b","и"),
            ("n","т"), ("m","ь"), (",","б"), (".","ю"),
            // Uppercase
            ("Q","Й"), ("W","Ц"), ("E","У"), ("R","К"), ("T","Е"),
            ("Y","Н"), ("U","Г"), ("I","Ш"), ("O","Щ"), ("P","З"),
            ("{","Х"), ("}","Ъ"), ("|","Ё"),
            ("A","Ф"), ("S","Ы"), ("D","В"), ("F","А"), ("G","П"),
            ("H","Р"), ("J","О"), ("K","Л"), ("L","Д"), (":","Ж"),
            ("\"","Э"),
            ("Z","Я"), ("X","Ч"), ("C","С"), ("V","М"), ("B","И"),
            ("N","Т"), ("M","Ь"), ("<","Б"), (">","Ю"),
        ]
        return LayoutMapping(
            id: "qwerty→ru",
            fromLocale: "en",
            toLocale: "ru",
            charMap: Dictionary(uniqueKeysWithValues: pairs)
        )
    }()

    static let russianToQwerty: LayoutMapping = {
        let reversed = Dictionary(uniqueKeysWithValues: qwertyToRussian.charMap.map { ($1, $0) })
        return LayoutMapping(id: "ru→qwerty", fromLocale: "ru", toLocale: "en", charMap: reversed)
    }()

    // MARK: - Spanish ISO ↔ US QWERTY
    //
    // Spanish ISO (Spain) differs from QWERTY only on punctuation positions.
    // Letter keys are identical, so auto-detection is narrow (see LanguageDetector).
    //
    //   US  → ES
    //   ;   → ñ      (most common mismatch)
    //   :   → Ñ
    //   '   → ´      (dead acute)
    //   "   → ¨      (dead diaeresis)
    //   [   → `
    //   {   → ^
    //   ]   → +
    //   }   → *
    //   \   → ç
    //   |   → Ç
    //   =   → ¡
    //   +   → ¿
    //   -   → '
    //   _   → ?

    static let qwertyToSpanish: LayoutMapping = {
        let pairs: [(Character, Character)] = [
            (";", "ñ"), (":", "Ñ"),
            ("'", "´"), ("\"", "¨"),
            ("[", "`"), ("{", "^"),
            ("]", "+"), ("}", "*"),
            ("\\", "ç"), ("|", "Ç"),
            ("=", "¡"), ("+", "¿"),
            ("-", "'"), ("_", "?"),
        ]
        return LayoutMapping(
            id: "qwerty→es",
            fromLocale: "en",
            toLocale: "es",
            charMap: Dictionary(uniqueKeysWithValues: pairs)
        )
    }()

    static let spanishToQwerty: LayoutMapping = {
        let reversed = Dictionary(uniqueKeysWithValues: qwertyToSpanish.charMap.map { ($1, $0) })
        return LayoutMapping(id: "es→qwerty", fromLocale: "es", toLocale: "en", charMap: reversed)
    }()
}
