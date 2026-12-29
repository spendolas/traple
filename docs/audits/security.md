# Security audit (2026-12-04, code read; nothing run on a live system)

No network code (no URLSession/sockets), no entitlements, no dependencies, only Accessibility permission. Typed text lives in memory only.

| # | Sev | Where | Finding | Status |
|---|-----|-------|---------|--------|
| S1 | Med | KeyboardMonitor inject paths | Converted words were put on the general pasteboard unflagged, so clipboard managers recorded them. | Fixed: written with `org.nspasteboard.ConcealedType` + `TransientType` |
| S2 | Med | `restorePasteboard` | Restore after 0.3 s overwrote anything the user copied in the meantime. | Fixed: restore skipped if `changeCount` moved |
| S3 | Low | verbose log | Typed/converted words logged `privacy: .public` (flag off by default). | Fixed: `.private` |
| S4 | Low | `handle()` | No `IsSecureEventInputEnabled()` check; password fields normally hide keys from the tap, but a stale buffer + inject would be bad. | Fixed: buffer cleared, pass-through |
| S5 | Low | SelectionService | `as! AXUIElement` traps on unexpected type. | Fixed: type-ID guard |
| S6 | Low | LaunchAgent plist | Exec path not XML-escaped (macOS 12 path only). | Fixed |
| S7 | Info | `kInjectionMarker` | Any process can stamp it; effect is only that Traple ignores that event. Another process can also inject keys, but so can any Accessibility app. | Accepted |
| S8 | Info | Signing | Self-signed `Traple Dev`, no hardened runtime, not notarized. Without the runtime, local malware could inject code and use the Accessibility grant. | Fixed: `--options runtime`, no entitlements. Not notarized (only needed for distribution) |
| S9 | Info | UserDefaults | `perAppLayouts` / blacklist reveal which apps are used. Local only. | Accepted |
| S10 | Info | Clipboard snapshot | Copies data of every type; lazily-promised data gets forced to materialise, and snapshot is held in memory ≤1.2 s. | Accepted |
| S12 | Med | `handle()` | Every event was returned with `passRetained`, leaking it: typed keys stayed in memory until quit. | Fixed: `passUnretained` |
| S13 | Low | Left Option tap | Skipped the secure-input check that typing gets. | Fixed: checked first, plus password fields detected via AX |
| S14 | Low | Clipboard | Converted words could sync to other devices through Universal Clipboard. | Fixed: `currentHostOnly` |
| S15 | Low | Default blacklist | Apple Passwords, KeePassXC, Warp, Ghostty missing. | Fixed, merged once into saved lists |
| S11 | Info | Supply chain | Wordlists: vendored keyswitcher (MIT) + hermitdave/FrequencyWords (CC-BY-SA 4.0, attribution needed in README if distributed). | Note |
| S16 | Med | `SourceUpdater` | Updates built and ran whatever was on `main`; access to the GitHub account meant code on every Mac. | Fixed: only `release-N` tags signed with an offline SSH key, pinned to the offered commit, no downgrades |
