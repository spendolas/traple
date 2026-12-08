# Stability audit (2026-12-04, code read; app matrix NOT tested)

| # | Sev | Finding | Status |
|---|-----|---------|--------|
| T1 | Med | User keystrokes arriving during an injection (~50 ms + 20 ms/char, longer in slow apps) interleave with backspaces/paste and corrupt text. Only smart-convert taps are guarded by `switchesInFlight`. | Fixed — real keyDowns are held while `switchesInFlight > 0` and replayed in order after the injection. Reproduced in Slack (typing `ghbdtn 123` at ~100 ms/key gave `gпривет 23`), clean after the fix (`привет 123`). |
| T2 | Med | Auto-switch restores the clipboard after 0.3 s; a slow app (Electron, see the 1.2 s used elsewhere) could paste the user's *old* clipboard. | Open — needs testing in Slack/VS Code before changing the delay |
| T3 | Low | `start()` was not idempotent (double observers/taps if called twice). | Fixed |
| T4 | Low | Accessibility revoked at runtime: tap dies silently, menu still shows enabled. | Open — poll `AXIsProcessTrusted()`, update icon |
| T5 | Low | Tap re-enable on timeout/user-input is handled. Behaviour after sleep/wake and fast-user-switching untested. | Open |
| T6 | Low | `wordBuffer` has no length cap (URLs, long tokens). Memory trivial; detection cost per terminator grows linearly. | Open |
| T7 | Low | `main.sync` hops from `injectionQueue` cannot deadlock (main never waits on that queue) but stall if main is blocked in a modal alert. | Accepted |
| T8 | Info | TIS matching is substring-based (`Russian`, `.ru`, `Spanish`, `-ES`); `.ru` could match unrelated IDs. | Open |
| T9 | Info | Empty wordlists → detector inert (safe). | OK |

Manual app matrix still to run: Notes, TextEdit, Safari, Chrome, Slack, VS Code, iTerm2, Terminal, Xcode, password fields, in both injection modes. (VS Code, iTerm2, Terminal, Xcode are blacklisted by default.)
