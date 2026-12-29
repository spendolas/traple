#!/usr/bin/env python3
"""Union the vendored wordlists with a frequency list.

Source: hermitdave/FrequencyWords (OpenSubtitles 2018, CC-BY-SA 4.0 data),
fetched to a local dir. Usage:
  curl -sLO https://raw.githubusercontent.com/hermitdave/FrequencyWords/master/content/2018/en/en_50k.txt
  curl -sLO https://raw.githubusercontent.com/hermitdave/FrequencyWords/master/content/2018/ru/ru_50k.txt
  python3 tools/build_wordlists.py <dir with en_50k.txt/ru_50k.txt>
Without an argument it only re-applies the cleanup below to the current lists.

Rewrites Resources/words_{en,ru}.json (union, sorted) and
tests/common_{en,ru}.txt (top-1000 clean words used by tests/run.sh).
Subtitle data is noisy, so only the top N rows with min count are taken.
"""
import json, re, sys, pathlib

root = pathlib.Path(__file__).resolve().parent.parent
src = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else None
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

# The sources list almost every two-letter pair as a "word". A junk entry blocks
# a fix ("yt" kept "не" from converting), so two-letter words are an allowlist.
# English includes common abbreviations and short Spanish words.
TWO_LETTER = {
    "en": set("""ab ad ah ai am an as at aw ax be bi bo by do ed eh em ex go ha
        he hi hm ho id if in is it la lo lt ma me mm mr ms mu my no of oh ok on or
        ow ox pa pi re sh so st to uh um un up us we ya yo
        bs cd co cv db dj dr eu fm ft gb gp hq hr hz io ip jr kb kg km ko lb mb
        mi ml mp nd oz pc pm pr ps px qa rd ru rv sf sq sr tb th tv tx uk un ut uv
        vs xl
        al da de el en es et ir le les mi ni os se si su te tu va ve""".split()),
    "ru": set("""ад аж аз ай ам ар ас ау ах ба би бы во вы га гм да де до ее её
        еж ёж ей ел ем ею же за из ил им их йо ка ки ко ла ле ли ль ля ма ми мы
        на не ни но ну ню об ой ок ом он ор от ох па пи по ре се си со су та те
        то ту ты тю уж ум ус ух уч фа фи фу ха хе хи хм хо ча че чё чо чу ша ши
        ща щи эй эл эм эн эр эс эх юг юз юн юс яд як ял ян яр""".split()),
}
# English-list noise (or very rare words) that is a common Russian word on the
# other layout: где, при, еще.
JUNK = {"en": {"ult", "ghb", "tot"}, "ru": set()}


def cleanup(lang, words):
    return {w for w in words if w not in JUNK[lang]
            and (len(w) > 2 or w in TWO_LETTER[lang])}


for lang, c in CFG.items():
    if src is None:
        path = root / "Resources" / f"words_{lang}.json"
        old = set(json.loads(path.read_text(encoding="utf8")))
        new = cleanup(lang, old)
        path.write_text(json.dumps(sorted(new), ensure_ascii=False), encoding="utf8")
        print(f"{lang}: {len(old)} -> {len(new)}")
        continue
    rows = []
    for line in (src / f"{lang}_50k.txt").read_text(encoding="utf8").splitlines():
        w, _, n = line.partition(" ")
        rows.append((w, int(n)))
    clean = [w for w, n in rows[: c["top"]]
             if n >= c["minc"] and c["pat"].match(w)
             and not (lang == "en" and w in EN_FRAGMENTS)]
    path = root / "Resources" / f"words_{lang}.json"
    old = set(json.loads(path.read_text(encoding="utf8")))
    new = cleanup(lang, old | set(clean))
    path.write_text(json.dumps(sorted(new), ensure_ascii=False), encoding="utf8")
    print(f"{lang}: {len(old)} -> {len(new)} (+{len(new) - len(old)})")
    (root / "tests" / f"common_{lang}.txt").write_text(
        "\n".join(clean[:1000]) + "\n", encoding="utf8")
