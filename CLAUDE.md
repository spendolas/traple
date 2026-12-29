# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

Traple — macOS menu bar app (Swift, no Xcode project, no SPM). Detects words typed in the wrong keyboard layout, deletes + retypes them in the correct layout, and switches the system input source. Inspired by Punto Switcher / Caramba Switcher. App is `LSUIElement=YES` (.accessory policy, no Dock icon). Bundle ID `com.traple.app`.

## Build / run

```bash
./build.sh
```

`build.sh`: clean `build/`, compile `Sources/*.swift` twice (arm64 + x86_64, macOS 12.0 target), `lipo` into a universal binary, copy `Resources/Info.plist`, optional `AppIcon.icns`, and all `Resources/*.json`, codesign with the self-signed `Traple Dev` identity and the hardened runtime, no entitlements (see README Setup — keeps the Accessibility grant stable), kill the running instance, replace `/Applications/Traple.app`, open it. Full clean rebuild every time. Needs Xcode CLI tools only.

Self-update (`SourceUpdater.swift`): `build.sh` stamps `TrapleBuildCommit` (HEAD sha if on a clean `main`, otherwise `dev`) into the built Info.plist; no folder path is stored. The app finds the newest `release-N` tag via the GitHub API and compares it with that commit; if it is ahead, the menu row "Check for Updates…" becomes a one-click "Restart to Update" that runs the bundled `tools/verified-checkout.sh` (clone, verify the tag's SSH signature against the bundled `Resources/release_signers`, exact offered commit, newer than installed) and then `./build.sh` in the temp clone (output to `~/Library/Logs/Traple-update.log` because build.sh kills the app mid-run; the temp clone is removed on exit). `dev` builds and commits not on GitHub don't self-update. Releases are signed by the maintainer with `tools/release.sh`; never run it or handle the release key yourself. `tests/updater.sh` tests the verification with throwaway keys. `INSTALL_DIR=<dir> ./build.sh` installs elsewhere (used for testing the update flow).

Menu icons: Lucide SVGs in `tools/icons/`, rendered by `swift tools/make_icons.swift` to `Resources/{statusicon,menu_download}.png` (template images; build.sh copies `Resources/*.png`). Status icon falls back to the SF Symbol `keyboard` if the PNG is missing.

App icon: `swift tools/make_appicon.swift` → `Resources/AppIcon.icns` (Lucide keyboard-music, black on white, from `tools/icons/`; build.sh copies it, Info.plist already points at `AppIcon`).

No lint, no CI. It only builds on macOS (Cocoa/Carbon).

Detector check (off-device, no app bundle): `./tests/run.sh` compiles `LanguageDetector`, `LanguagePlausibility`, `LayoutMappings` and `ClipboardKeeper` with `tests/main.swift`. It types the top-1000 EN/RU words (`tests/common_{en,ru}.txt`) key by key through `LanguageDetector.action`: right layout must never convert, wrong layout must convert to exactly the right word. It also tests the clipboard on a private pasteboard.

Wordlists: `Resources/words_{en,ru}.json` = vendored keyswitcher lists unioned with hermitdave/FrequencyWords top-30k via `tools/build_wordlists.py` (usage in its docstring; also regenerates `tests/common_*.txt`). Two-letter words are an allowlist there (junk entries block fixes); with no argument the script only re-applies that cleanup. Re-run after changing it and run `tests/run.sh`.

## Layout of `Sources/`

- `main.swift` / `AppDelegate.swift` — entry point (.accessory policy), Accessibility polling, owns `StatusBarController` + `KeyboardMonitor.shared`.
- `KeyboardMonitor.swift` — `CGEventTap` (keyDown, flagsChanged, mouse-down), word buffer, switch/undo orchestration, Left-Option smart convert, per-app blacklist and layout memory.
- `LanguageDetector.swift` — RU↔EN detection + narrow Spanish heuristic.
- `LanguagePlausibility.swift` — lazy-loads trigram/wordlist JSON from the bundle.
- `LayoutMappings.swift` — `LayoutMapping` char maps (QWERTY↔ЙЦУКЕН, QWERTY↔Spanish ISO).
- `ClipboardKeeper.swift` — saves/restores the user's clipboard around paste-based fixes; the original is kept until the last overlapping fix ends.
- `InputSourceManager.swift` — Carbon TIS switching, layout-source overrides, per-app layout storage.
- `SelectionService.swift` — AX read/replace of the selected text (used by smart convert).
- `SourceUpdater.swift` — self-update from signed GitHub releases (find, verify, rebuild).
- `StatusBarController.swift` — menu bar menu, toggles, launch-at-login (`SMAppService` on 13+, LaunchAgent plist on 12).

`TRAPLE_HANDOFF.md` (gitignored, local only) is the older design doc; trust the code over it.

## Event handling

Single-process; tap callback runs on the main runloop. Text injection runs on `injectionQueue` (serial, background) and hops to main for pasteboard/TIS calls.

- Every injected event is stamped with `kInjectionMarker` via `.eventSourceUserData`; `handle(...)` short-circuits on it. Keep `postKey` and `postUnicode` in sync if you change it.
- `wordBuffer` + `wordKeycodes` accumulate typed chars. Cleared on: word end, navigation key, any Cmd/Option/Control+key, secure input, mouse click, app switch, external input-source change, layout shift mid-word.
- `LanguageDetector.action(word:char:currentLocale:)` decides what each key does: append, convert, or end the word. Hard terminators (space, `!?()`, Esc, …) end it. On the English layout `[ ] { } ; : , . < > "` are soft: they may be х ъ ж э б ю, so they are appended, unless the word so far is mistyped Russian and no Russian word continues with that letter (`ghbdtn,` converts at the comma). Return/Tab end the word but never convert. The apostrophe is never a terminator.
- The tap callback returns events with `passUnretained`; `passRetained` leaks every keystroke into memory.
- Injection: pre-delay → backspaces → paste (default, clipboard snapshot restored after 0.3 s) or unicode events → switch input source → replay terminator. `lastSwitch` is stored for undo.
- `switchesInFlight` counts running injections; Left-Option taps are ignored while > 0.
- Left-Option clean tap (<0.5 s, no other key/click in between) = smart convert: selection via AX → undo last auto-switch → manual convert of the buffer.

## Language detection

`LanguageDetector` (RU↔EN):

1. Tokens < 2 chars are ignored. Outer punctuation is tried both as letters and as punctuation, longest word first (`k.,k.` → `люблю`, `ghbdtn,` → `привет,`); punctuation that isn't part of the word is kept.
2. EN-side skips: wordlist hit, English contractions/possessives (`he's`, `don't`, `dogs'`), and a curated abbreviation set (`bg`, `vs`, `ok`, `gh`, …). A leading apostrophe is treated as the Russian `э` key. Two capitals (`NJ`) are an abbreviation. `vs` stays, `Vs` becomes `Мы`.
3. Tokens of ≤3 letters convert only if the swapped form is in the target-language wordlist (trigrams are unreliable that short). 4-letter tokens need a trigram margin of 3.0 nat, longer ones 2.0.
4. RU→EN additionally converts when the swapped form is a verified English contraction.

Resources `Resources/{words_en,words_ru,trigrams_en,trigrams_ru}.json` are vendored from [graninilya/keyswitcher](https://github.com/graninilya/keyswitcher) (MIT). If loading fails the detector is inert. Spanish detection is a separate, intentionally narrow `;`/`:` (ñ) heuristic — don't widen it without thinking about English code/text.

## Known gotchas

- Inject timing in Electron / terminals / web inputs (VS Code, Slack, iTerm2) can misfire; don't claim a fix without testing there.
- TIS source matching is fragile (substring match on `Russian` / `Spanish`); variants like "Russian – PC" are why the layout-source picker exists.
- Launch-at-login on macOS 12 is untested.
- Settings persist in `UserDefaults` (enabled, autoDetect, blacklist, clipboard injection, verbose log, per-app layouts).
- Smart convert selection: AX first; if AX can't read it (`probe() == .unknown`, e.g. Electron) and there's no typing state, or AX refuses the write, it falls back to Cmd+C → convert → Cmd+V (clipboard restored). Undoing an auto-switch keeps the word as `lastWord`, so repeated taps toggle.
- Smart convert right after a printable terminator (space, `.`, …) with no selection re-converts the previous word (`lastWord`, dropped on any further key/click/app or layout change). With nothing typed it tries Cmd+C; an answer that is one whole line (what editors copy when nothing is selected) is ignored.

Audits: `docs/AUDIT_PLAN.md` (plan) and `docs/audits/{security,stability,performance}.md` (first-pass findings, 2026-12-04; open items listed there).
