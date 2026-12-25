import Cocoa

// Off-device checks for the detector. Run via tests/run.sh.
// Words are "typed" key by key through the same decision function the app uses
// (LanguageDetector.action), so word-ending rules are covered too.

func lines(_ path: String) -> [String] {
    (try? String(contentsOfFile: path, encoding: .utf8))?
        .split(separator: "\n").map(String.init) ?? []
}

let dir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "tests"
let en = lines("\(dir)/common_en.txt")
let ru = lines("\(dir)/common_ru.txt")
let toKeys = LayoutMappings.russianToQwerty   // Russian text → the same keys on QWERTY
var failures = 0

func fail(_ msg: String) { print("FAIL: \(msg)"); failures += 1 }
func check(_ ok: Bool, _ msg: String) { if !ok { fail(msg) } }

/// The document after typing `text` with the `locale` layout active. A fix
/// switches the layout, as in the app, so later keys print on the new one.
func type(_ text: String, on locale: String) -> String {
    var doc = "", word = "", layout = locale
    for key in text {
        let ch: Character
        switch (locale, layout) {
        case ("en", "ru"): ch = LayoutMappings.qwertyToRussian.charMap[key] ?? key
        case ("ru", "en"): ch = LayoutMappings.russianToQwerty.charMap[key] ?? key
        default: ch = key
        }
        switch LanguageDetector.action(word: word, char: ch, currentLocale: layout) {
        case .append:
            word.append(ch)
        case .endWord:
            doc += word + String(ch); word = ""
        case .convert(let c):
            check(c.original == word, "conversion of '\(c.original)' while the word is '\(word)'")
            doc += c.converted + String(ch); word = ""
            layout = c.mapping.toLocale
        }
    }
    return doc + word
}

func expect(_ keys: String, on locale: String, _ want: String) {
    let got = type(keys, on: locale)
    check(got == want, "typed '\(keys)' on \(locale): got '\(got)', want '\(want)'")
}

check(en.count == 1000 && ru.count == 1000, "word files missing")

// 1. Common words in their own layout stay as typed, with any punctuation.
for w in en {
    for t in ["\(w) ", "\(w), ", "\(w). ", "\(w); ", "\(w): ", "\"\(w)\" ", "[\(w)] ", "{\(w)} ", "\(w)... "] {
        expect(t, on: "en", t)
    }
    let cap = w.prefix(1).uppercased() + w.dropFirst() + ", "
    expect(cap, on: "en", cap)
}
for w in ru { for t in ["\(w) ", "\(w), ", "\(w). "] { expect(t, on: "ru", t) } }

// 2. Common Russian words typed on the English layout. Never left half
//    converted, and nearly all fixed.
var missed: [String] = [], special = 0
for w in ru {
    let keys = toKeys.convert(w)
    if keys.contains(where: { !$0.isLetter }) { special += 1 }
    let got = type(keys + " ", on: "en")
    if got == keys + " " { missed.append(w) }
    else { check(got == w + " ", "'\(w)' became '\(got)'") }
}
print("RU typed on EN, not fixed: \(missed.count)/\(ru.count) (\(special) use х ъ ж э б ю): \(missed.joined(separator: " "))")
check(missed.count <= 15, "too many Russian words missed")

// 3. Common English words typed on the Russian layout, alone and followed by
//    the comma/period key.
for suffix in ["", ",", "."] {
    var miss: [String] = []
    for w in en where w.count > 1 {
        let keys = LayoutMappings.qwertyToRussian.convert(w + suffix)
        let got = type(keys + " ", on: "ru")
        if got == keys + " " { miss.append(w) }
        else { check(got == w + suffix + " ", "'\(w + suffix)' became '\(got)'") }
    }
    print("EN typed on RU with '\(suffix)', not fixed: \(miss.count)/\(en.count): \(miss.prefix(40).joined(separator: " "))")
    check(miss.count <= 30, "too many English words missed")
}

// 4. Hand-picked cases.
expect("[jhjij ", on: "en", "хорошо ")
expect("[jhjij, ", on: "en", "хорошо, ")
expect("k.,k. ", on: "en", "люблю ")
expect("j,]tv ", on: "en", "объем ")
expect("'nj ", on: "en", "это ")
expect(";bpym ", on: "en", "жизнь ")
expect("nj;t ", on: "en", "тоже ")
expect("Cgfcb,j ", on: "en", "Спасибо ")
expect("ghbdtn, ", on: "en", "привет, ")
expect("ghbdtn. ", on: "en", "привет. ")
expect("\"ghbdtn\" ", on: "en", "\"привет\" ")
expect("ghbdtn! ", on: "en", "привет! ")
expect("ghbdtn(", on: "en", "привет(")
expect("cnhfyyjv ", on: "en", "странном ")
for (k, w) in [("yt", "не"), ("ns", "ты"), ("ds", "вы"), ("lf", "да"), ("yf", "на"), ("pf", "за"),
               ("bp", "из"), ("ye", "ну"), ("nj", "то"), ("tot", "еще"), ("ult", "где"), ("ghb", "при"), ("Vs", "Мы")] {
    expect("\(k) ", on: "en", "\(w) ")
}
// Punctuation still ends an obviously mistyped word at once (chat: no space before Return).
check(type("ghbdtn,", on: "en") == "привет,", "early fix at a comma")
for s in ["vs ", "kb ", "NJ ", "e.g. ", "i.e. ", "U.S. ", "github.com ", "file.txt ", "README.md ", "main.swift ",
          "a;b ", "foo.bar(", "it's, ", "don't. ", "dogs', ", "T. ", "J. K. ", "x, y ", ":) ", "... ", "[] ", "{} ", ".env ",
          "let x = [a, b]; ", "for (i = 0; i < n; i++) { ", "1,000 ", "bg, ", "http://example.com/a.b ", "me@mail.com "] {
    expect(s, on: "en", s)
}
expect("руддщб ", on: "ru", "hello, ")
expect("еруб ", on: "ru", "the, ")
expect("вщтэе ", on: "ru", "don't ")
for s in ["ип ", "кг ", "кб ", "см ", "тв ", "шт. "] { expect(s, on: "ru", s) }
expect("se;or ", on: "en", "señor ")
expect("ma;ana, ", on: "en", "mañana, ")

// 5. Manual conversion always converts and keeps real punctuation.
func manual(_ s: String, _ want: String) {
    let got = LanguageDetector.manualConversion(of: s, currentLocale: "en").converted
    check(got == want, "manual '\(s)': got '\(got)', want '\(want)'")
}
manual("ghbdtn,", "привет,")
manual("[jhjij.", "хорошо.")
manual("vs", "мы")
manual("привет", "ghbdtn")
manual("bg", "ип")
manual(",", "б")

// 6. Clipboard borrowing, on a private pasteboard (never the real one).
let pb = NSPasteboard.withUniqueName()
func copy(_ s: String) { pb.clearContents(); pb.setString(s, forType: .string) }
func wait(_ t: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(t)) }
var clip: String? { pb.string(forType: .string) }

copy("mine")
var keeper = ClipboardKeeper(pasteboard: pb)
keeper.begin(); keeper.write("fix 1"); keeper.restore(after: 0.1)
keeper.begin(); keeper.write("fix 2")             // second tap before the restore
wait(0.2)
check(clip == "fix 2", "an earlier restore must not interrupt a later fix")
keeper.restore(after: 0.05); wait(0.15)
check(clip == "mine", "overlapping fixes lost the clipboard: \(clip ?? "nil")")

keeper.begin(); keeper.write("fix"); keeper.restore(after: 0.05)
copy("newer"); wait(0.15)
check(clip == "newer", "restore overwrote something copied meanwhile")
keeper.begin(); keeper.write("fix"); keeper.restoreNow()
check(clip == "newer", "newer copy not restored")

_ = { keeper.begin(); return keeper.clear() }()
copy("whole line\n"); keeper.adoptCurrent(); keeper.restoreNow()   // ignored Cmd+C answer
check(clip == "newer", "clipboard not restored after an ignored line copy")
pb.releaseGlobally()

check(ClipboardKeeper.looksLikeWholeLine("let a = 1\n") && ClipboardKeeper.looksLikeWholeLine("x\r\n"), "line copy")
check(!ClipboardKeeper.looksLikeWholeLine("ghbdtn") && !ClipboardKeeper.looksLikeWholeLine("a\nb\n"), "real selections")

print(failures == 0 ? "OK" : "FAILED: \(failures)")
exit(failures == 0 ? 0 : 1)
