# Audit plan

Three focused passes, in this order. Each produces a short findings list (severity, file:line, fix) and fixes in small PRs. No audit has been run yet.

## 1. Security (privacy-critical: the app sees every keystroke)

- **Keystroke handling**: confirm the buffer never leaves memory — no logging of typed text outside `verboseLogging`, and that flag is off by default and its output is `privacy: .public` (switch to `.private` or redact).
- **Secure input / password fields**: verify behavior under `IsSecureEventInputEnabled()` and in password managers; skip buffering entirely when secure input is on.
- **Clipboard injection**: snapshot/restore completeness (non-string types, concealed/transient pasteboard flags, promised data), failure when the app crashes mid-injection, and exposure to clipboard managers (set `org.nspasteboard.ConcealedType`).
- **Injection marker / event spoofing**: other processes can forge `kInjectionMarker` to bypass the tap; assess impact.
- **Permissions & signing**: Accessibility only (no Input Monitoring needed?), hardened runtime + notarization story, self-signed cert in `build.sh`, no network entitlements, no outbound connections.
- **Persistence**: UserDefaults contents (per-app layouts reveal app usage), LaunchAgent plist path/ownership and `launchctl` invocation.
- **Supply chain**: vendored JSON provenance/licence, no dependencies.

## 2. Stability

- **Event tap lifecycle**: re-enable on `tapDisabledByTimeout`/user input (present), behavior after sleep/wake, fast-user-switching, permission revoked at runtime.
- **Buffer sync**: enumerate every path that moves the caret without a keyDown (mouse — now handled, drag-select, Cmd-based nav, IME/dead keys, autocorrect, text expansion, undo) and decide clear vs. tolerate.
- **Injection races**: user typing during injection, double Option tap (guarded by `switchesInFlight`), main-thread `sync` hops from `injectionQueue` (deadlock if main is blocked), pasteboard restore racing a user copy.
- **App matrix**: manual test grid — Notes, TextEdit, Safari, Chrome, Slack, VS Code, iTerm2, Terminal, Xcode, password fields — for both injection modes.
- **Input source switching**: TIS fragility (non-US QWERTY, Russian PC, Dvorak), per-app restore loops, layout-change notification handling.
- **Crash resilience**: force-unwraps (`userInfo!`, `as! AXUIElement`), failed resource loads, empty wordlists.

## 3. Performance

- **Tap latency**: the callback must return in well under a millisecond per key; time `handle()` (os_signpost) especially `translate(keycodes:)`, `TISCopyCurrentKeyboardInputSource` and `currentSourceID()` per keystroke, and blacklist lookup.
- **Startup & memory**: ~4.5 MB JSON parsed with `JSONDecoder` on first use — measure time and resident memory; consider lazy/async load before first terminator, or a compact binary format.
- **Detection cost**: trigram scoring allocates Strings per trigram; benchmark and switch to scalar/array lookups if measurable.
- **Injection speed**: per-char `Thread.sleep` (20 ms per backspace) dominates; make delays adaptive (per-app) and batch events.
- **Idle cost**: CPU wakeups, notification observers, AX calls; Activity Monitor/Instruments Energy check.

## Deliverable per audit
A markdown findings list in `docs/audits/<name>.md`, then fix PRs ordered by severity.
