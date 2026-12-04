#!/usr/bin/env python3
"""Union the vendored wordlists with a frequency list.

Source: hermitdave/FrequencyWords (OpenSubtitles 2018, CC-BY-SA 4.0 data),
fetched to a local dir. Usage:
  curl -sLO https://raw.githubusercontent.com/hermitdave/FrequencyWords/master/content/2018/en/en_50k.txt
  curl -sLO https://raw.githubusercontent.com/hermitdave/FrequencyWords/master/content/2018/ru/ru_50k.txt
  python3 tools/build_wordlists.py <dir with en_50k.txt/ru_50k.txt>

Rewrites Resources/words_{en,ru}.json (union, sorted) and
tests/common_{en,ru}.txt (top-1000 clean words used by tests/run.sh).
Subtitle data is noisy, so only the top N rows with min count are taken.
"""
import json, re, sys, pathlib

root = pathlib.Path(__file__).resolve().parent.parent
src = pathlib.Path(sys.argv[1])
CFG = {
    "en": dict(pat=re.compile(r"^[a-z]{2,}$"), top=30000, minc=300),
    "ru": dict(pat=re.compile(r"^[а-яё]{2,}$"), top=30000, minc=300),
}
# subtitle tokenisation fragments (from "don't", "I'll", ...) — not typed words
EN_FRAGMENTS = {"ll", "ve", "re", "don", "didn", "doesn", "isn", "wasn", "aren",
                "weren", "won", "wouldn", "couldn", "shouldn", "hasn", "haven",
                "hadn", "ain", "gonna", "wanna", "gotta", "lemme", "gimme",
                "dunno", "cuz", "ya", "yeah", "yep", "nope", "uh", "um", "huh",
                "hmm", "ah", "oh", "ha", "hey", "ooh", "mm", "hm"}

for lang, c in CFG.items():
    rows = []
    for line in (src / f"{lang}_50k.txt").read_text(encoding="utf8").splitlines():
        w, _, n = line.partition(" ")
        rows.append((w, int(n)))
    clean = [w for w, n in rows[: c["top"]]
             if n >= c["minc"] and c["pat"].match(w)
             and not (lang == "en" and w in EN_FRAGMENTS)]
    path = root / "Resources" / f"words_{lang}.json"
    old = set(json.loads(path.read_text(encoding="utf8")))
    new = old | set(clean)
    path.write_text(json.dumps(sorted(new), ensure_ascii=False), encoding="utf8")
    print(f"{lang}: {len(old)} -> {len(new)} (+{len(new) - len(old)})")
    (root / "tests" / f"common_{lang}.txt").write_text(
        "\n".join(clean[:1000]) + "\n", encoding="utf8")
