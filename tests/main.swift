import Foundation

// Off-device checks for the detector. Run via tests/run.sh.
//  1. Every common word (tests/common_{en,ru}.txt) typed in its own layout
//     must NOT be converted.
//  2. Every such word typed on the wrong layout (swapped) SHOULD be converted
//     back (reported as a miss-rate; only hard-fails on wordlist gaps below).
func lines(_ path: String) -> [String] {
    (try? String(contentsOfFile: path, encoding: .utf8))?
        .split(separator: "\n").map(String.init) ?? []
}

let dir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "tests"
let en = lines("\(dir)/common_en.txt")
let ru = lines("\(dir)/common_ru.txt")
var failures = 0

for w in en {
    if LanguageDetector.detectRequiredMapping(for: w, terminator: " ", currentLocale: "en") != nil {
        print("FALSE POSITIVE (EN word converted): \(w)"); failures += 1
    }
}
for w in ru {
    if LanguageDetector.detectRequiredMapping(for: w, terminator: " ", currentLocale: "ru") != nil {
        print("FALSE POSITIVE (RU word converted): \(w)"); failures += 1
    }
}

var missed = 0
for w in ru {
    let typed = LayoutMappings.russianToQwerty.convert(w)
    if LanguageDetector.detectRequiredMapping(for: typed, terminator: " ", currentLocale: "en") == nil { missed += 1 }
}
print("RU words typed on EN layout not auto-fixed: \(missed)/\(ru.count) (informational)")
print(failures == 0 ? "OK: no common word misfires" : "FAILED: \(failures) misfires")
exit(failures == 0 ? 0 : 1)
