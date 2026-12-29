# Traple

macOS menu-bar keyboard layout corrector. Detects words typed in the wrong
layout (RU↔EN primarily, ES heuristic), deletes them, and retypes them in
the correct one — the Punto Switcher / Caramba pattern, native, open source,
small.

- Auto-detect when a word ends (space, punctuation). On the English layout the
  `[ ] ; ' , .` keys may be Russian letters (х ъ ж э б ю), so they only end a
  word when no Russian word could continue with that letter
- Left-Option clean-tap = "smart convert": relayouts the current selection,
  undoes the last auto-switch, or manually switches the current word —
  whichever applies
- Per-app blacklist (terminals, password managers, IDEs default-disabled)
- Layout-source picker for users with non-canonical TIS sources (Dvorak,
  British, Russian – PC, etc.)
- Clipboard-paste injection (default) for reliability across most apps;
  unicode-event fallback toggleable
- Trigram + wordlist detection (no false positives on `myth`, `try`, `gym`,
  `cnhfyyjv` correctly converts to `странном`)
- Signed with the hardened runtime, so other programs can't load code into
  Traple and borrow its Accessibility permission
- Stable signing identity → Accessibility permission survives rebuilds

## Build

```bash
./build.sh
```

Universal binary (arm64 + x86_64), macOS 12+, no Xcode project, no SPM. Just
`swiftc Sources/*.swift`. Codesigning expects a self-signed `Traple Dev`
cert in your login keychain — see [Setup](#setup) below.

## Updating

The menu has **Check for Updates…** (and an automatic weekly check, on by
default, under Advanced). Traple looks for the newest `release-N` tag on GitHub
and compares it with the commit it was built from. If the release is newer, the
row turns into **Restart to Update**: one click clones the repo into a temp
folder, checks that the tag is signed with the release key built into the app
and is exactly the commit that was offered, runs `./build.sh` there (signs with that Mac's own certificate)
and relaunches. Nothing about your folders is stored in the app or sent
anywhere; the only commit hash it knows is the one it was built from. Log:
`~/Library/Logs/Traple-update.log`. Needs Xcode CLI tools and the `Traple Dev`
certificate (`tools/make-cert.sh`). Only clean builds of `main` self-update;
a build from a branch or with local changes is stamped `dev` and doesn't.

### Releasing

Merging to `main` ships nothing. An update goes out when you sign it:

```bash
tools/release.sh
```

It lists the changes since the last release, asks, then signs and pushes the
next `release-N` tag. The key is made once with `tools/make-release-key.sh`:
the private half stays in `~/.ssh/traple_release` on one Mac (back it up), the
public half is committed as `Resources/release_signers`. Someone who gets into
the GitHub account can change `main`, but installed copies refuse anything that
isn't signed with this key. `tests/updater.sh` tests the check.

To replace the key, commit the new `release_signers` and sign that release with
the old key. If the old key is lost, run `./build.sh` by hand once on each Mac.

Icons are [Lucide](https://lucide.dev) (ISC license): `keyboard-music` for the
app icon (`swift tools/make_appicon.swift`) and the status bar (with a slashed variant I drew for the off state) and `download` on
the update row. Sources live in `tools/icons/`;
`swift tools/make_icons.swift` renders them to the template PNGs in `Resources/`.

## Setup

One-time **per Mac**, to get a stable code-signing identity (so Accessibility
permission isn't revoked on every rebuild). Certificates don't sync between
Macs, not even through Dropbox. The quick way:

```bash
tools/make-cert.sh
```

It creates the self-signed `Traple Dev` certificate in your login keychain and
trusts it for code signing (macOS asks for your password). After the first
build, grant Accessibility to Traple once on that Mac. The same thing by hand:

1. Open **Keychain Access → Certificate Assistant → Create a Certificate…**
2. Name: `Traple Dev`
3. Identity Type: `Self Signed Root`
4. Certificate Type: `Code Signing`
5. Click **Create → Continue → Done**.

Trust it for code signing:

```bash
security find-certificate -c "Traple Dev" -p > /tmp/traple-dev.pem
security add-trusted-cert -r trustRoot -k ~/Library/Keychains/login.keychain-db \
  -p codeSign /tmp/traple-dev.pem
rm /tmp/traple-dev.pem
```

Verify:

```bash
security find-identity -v -p codesigning
# should list: 1) ... "Traple Dev"
```

Now `./build.sh` will sign with the `Traple Dev` identity. First run will
prompt for Accessibility — grant it once.

## Architecture

- `Sources/KeyboardMonitor.swift` — `CGEventTap` at `cgSessionEventTap`,
  buffers raw keycodes (translated under current TIS layout at terminator
  for screen-truth detection), orchestrates injection on a serial dispatch
  queue with delays.
- `Sources/LanguageDetector.swift` — wordlist short-circuit + trigram
  plausibility delta for RU↔EN; curated ñ-word list for Spanish.
- `Sources/LanguagePlausibility.swift` — lazy-loaded JSON resources,
  log-probability scoring.
- `Sources/ClipboardKeeper.swift` — borrows the clipboard for paste-based
  fixes and gives it back, also when fixes overlap.
- `Sources/InputSourceManager.swift` — TIS source selection, per-locale
  override, last-set-source-ID gating for own-vs-external switch detection.
- `Sources/SelectionService.swift` — AX read/write of selected text for
  selection-relayout via Option-tap.
- `Sources/StatusBarController.swift` — `NSStatusItem` menu, dynamic per-app
  blacklist toggle, `Input Sources` and `Advanced` submenus.
- `Sources/AppDelegate.swift`, `Sources/main.swift` — `.accessory` app,
  Accessibility-permission polling.

## Why not `keyboardSetUnicodeString`?

`event.keyboardGetUnicodeString` returns chars per layout-at-event-creation.
Most NSTextView-based apps re-translate keycodes via `UCKeyTranslate` under
the layout active at insertion time. When the system flips layouts mid-word
(per-app input source memory, auto-language detection in macOS 15+, Cmd+Space,
etc.), our buffer view of the typed word and the document's view diverge —
detection runs on stale chars and either skips or swaps the wrong direction.

Solution: Traple buffers raw `(keycode, shift)` pairs and translates them via
`UCKeyTranslate` under the **current** TIS layout at terminator time. That
matches what the document actually contains, regardless of mid-word flips.

## License

MIT. Trigrams and wordlists vendored from
[graninilya/keyswitcher](https://github.com/graninilya/keyswitcher) (MIT).
Injection pattern modelled on
[rshagiev/punto-switcher](https://github.com/rshagiev/punto-switcher) (MIT).
See [LICENSE](LICENSE).
