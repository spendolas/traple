# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

Traple — macOS menu bar app (Swift, no Xcode project, no SPM). Detects words typed in the wrong keyboard layout, deletes + retypes them in the correct layout, and switches the system input source. Inspired by Punto Switcher / Caramba Switcher. App is `LSUIElement=YES` (.accessory policy, no Dock icon). Bundle ID `com.traple.app`.

## Build / run

```bash
./build.sh
```

`build.sh` does: clean `build/`, compile `Sources/*.swift` twice (arm64 + x86_64, macOS 12.0 target), `lipo` into a universal binary, copy `Resources/Info.plist` (and `Resources/AppIcon.icns` if present), `rm -rf /Applications/Traple.app`, copy bundle, `open` it. No incremental builds — every run is a full clean rebuild. Requires Xcode CLI tools only; no SPM, no `xcodebuild`.

Icon (one-time, requires Pillow): `python3 make_icon.py` → `Resources/AppIcon.icns`. Build still works without it.

There are no tests, no lint, no CI.

## Repo state vs. TRAPLE_HANDOFF.md — IMPORTANT

`TRAPLE_HANDOFF.md` describes the intended design. Actual checked-in state is **incomplete** and will not compile as-is:

Present in `Sources/`:
- `KeyboardMonitor.swift` — `CGEventTap`, word buffer, switch orchestration
- `StatusBarController.swift` — `NSStatusItem` menu, launch-at-login (`SMAppService` on 13+, LaunchAgent plist fallback on 12)

Referenced but **missing** (must be created before `./build.sh` succeeds):
- `main.swift` — `NSApplication` entry point, `.accessory` policy
- `AppDelegate.swift` — lifecycle, polls Accessibility permission, owns `StatusBarController` + `KeyboardMonitor.shared`
- `LanguageDetector.swift` — must expose `static func detectRequiredMapping(for:currentLocale:) -> LayoutMapping?`
- `LayoutMappings.swift` — must expose `struct LayoutMapping` with `convert(_:) -> String` and `toLocale: String`, plus `static let qwertyToRussian` / `russianToQwerty` (and Spanish pair)
- `InputSourceManager.swift` — `shared.currentLocale() -> String` and `shared.switchTo(locale:)` via Carbon TIS
- `Resources/Info.plist` — `build.sh` line 30 hard-fails without it (`LSUIElement=YES`, bundle id `com.traple.app`)

When asked to "build" or "run", do not assume it currently compiles. First check what's actually in `Sources/` and `Resources/`.

## Architecture (the parts that exist)

Single-process, main-thread-only event loop. No threading, no async.

- `KeyboardMonitor.shared` owns a `CGEventTap` at `.cgSessionEventTap` / `.headInsertEventTap`, mask `keyDown` only. Tap callback runs synchronously on main runloop.
- The tap's userInfo is an unretained opaque `self` pointer; lifetime is fine because `KeyboardMonitor.shared` is a singleton.
- `wordBuffer: [Character]` accumulates typed chars. Mutated by: regular char append, backspace pop, navigation key clear, terminator flush.
- **Injection loop avoidance**: every event we post is stamped with `kInjectionMarker` (private `Int64 = 0x4C53574954_43485200`) via `.eventSourceUserData`. The first check in `handle(...)` short-circuits any event carrying that marker. Do not change the marker without updating both `postKey` and `postUnicode`.
- Switch flow (`performSwitch`): for each char in original, post `kVK_Delete` down/up via `injectionSource` (`.privateState`); then post each converted char as a unicode keyDown/keyUp pair via `keyboardSetUnicodeString`; replay the original terminator (copied + marker-stamped) so word-final punctuation isn't lost; then `TISSelectInputSource` via `InputSourceManager`. `wordBuffer` is reset to the converted chars so further backspaces stay in sync.
- Terminator set: `" \t\r\n.,!?;:()[]{}\""` plus `kVK_Return` / `kVK_Tab` / `kVK_Escape` keycodes.
- Manual switch (`switchCurrentWord`, called from menu) picks mapping based on current locale (`ru` → russian-to-qwerty, else qwerty-to-russian). Spanish has no manual-mode handling here.

Permissions: Accessibility is mandatory for the tap. The (missing) `AppDelegate` is supposed to poll for it every second on launch.

## Known gotchas (call out before "fixing")

- **Buffer desyncs on mouse click mid-word.** Tap doesn't see clicks; next terminator will rewrite the wrong text. Shared with Punto Switcher; no fix planned.
- **Inject timing in Electron / terminals / web inputs** (VS Code, Slack, iTerm2). Backspace+retype can misfire. If touching this, consider `usleep` between events or pasteboard swap — don't claim a fix without testing in those apps.
- **TIS source matching is fragile** — `InputSourceManager.switchTo(locale:)` is intended to substring-match `"Russian"` / `"Spanish"` / `"ES"` in the source ID. Variants like "Russian – PC" will silently miss.
- **Spanish auto-detect is narrow by design** — only triggers on `;`/`:` mid-word (mistyped ñ/Ñ). Don't widen it without thinking through false positives on English code/text.
- **Launch-at-login on macOS 12 path is untested.** Writes `~/Library/LaunchAgents/com.traple.app.plist` and `launchctl load`s it.
- **No preferences persistence.** `autoDetect` is in-memory; resets to `true` on relaunch. Don't add `UserDefaults` plumbing unless asked.

## Language detection

`LanguageDetector` uses **wordlist short-circuit + trigram-plausibility delta** for RU↔EN:

1. If token matches `wordsEn`/`wordsRu` for the source language → skip (real word, leave alone).
2. Else compute `score(orig, currentLocale)` and `score(swapped, otherLocale)` from char-trigram log-probability tables. Convert iff `swap > orig + 2.0` nat/trigram.

Resources at `Resources/{words_en,words_ru,trigrams_en,trigrams_ru}.json` are vendored verbatim from [graninilya/keyswitcher](https://github.com/graninilya/keyswitcher) (MIT). `LanguagePlausibility` (singleton) lazy-loads them at first access via `Bundle.main.url(forResource:withExtension:)`. If load fails the detector becomes inert (no false conversions).

Bundle weight: ~4.5 MB JSON. Spanish detection still uses the narrow `;`/`:` heuristic — separate codepath.
