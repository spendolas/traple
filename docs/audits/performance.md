# Performance audit (2026-12-04, micro-benchmarks on this Mac, release build)

| Item | Measured | Verdict |
|------|----------|---------|
| Wordlist + trigram load (4.7 MB JSON) | ~230 ms, warmed off-main at launch | OK |
| Resident memory after load | ~43 MB | OK |
| `detectRequiredMapping`, English word | ~7 µs | OK |
| `detectRequiredMapping`, RU typed on EN layout | ~16 µs | OK |
| `TISCopyCurrentKeyboardInputSource` | ~118 µs per call, called once per plain keystroke (layout-shift check) and again at terminators | OK, but the largest per-key cost; cache via the input-source notification if ever needed |
| `frontmostApplication` (blacklist check) | ~0.3 µs | OK |
| `IsSecureEventInputEnabled` (new) | ~0 µs | OK |
| Injection speed | 20 ms per backspace dominates (10-char word ≈ 0.25 s) | Open: adaptive/per-app delay, batch events; needs app testing |
| Idle cost | Not measured (no Instruments run) | Open |
