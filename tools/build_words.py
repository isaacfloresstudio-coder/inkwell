"""Builds InkWell's word data from public sources (stdlib only).

  data/words.txt   word, syllables, perfect-rhyme key, near key "VOWELS|kind", alt syllable counts, SCOWL level
                   (CMUdict pronunciations of SCOWL <= 70 words, most common first)
  data/spell.txt   spellcheck list: SCOWL <= 70 words + contractions + song slang, one per line

Sources (downloaded into tools/src/ if missing, git-ignored):
  CMUdict  https://github.com/cmusphinx/cmudict  (BSD-style, data/LICENSE.cmudict.txt)
  SCOWL    http://wordlist.aspell.net             (permissive, data/LICENSE.scowl.txt)

Run: python tools/build_words.py
"""
import glob, os, re, tarfile, urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
SRC = os.path.join(HERE, "src")
CMU_URL = "https://raw.githubusercontent.com/cmusphinx/cmudict/master/cmudict.dict"
SCOWL_URL = "https://downloads.sourceforge.net/project/wordlist/SCOWL/2020.12.07/scowl-2020.12.07.tar.gz"
MAX_LEVEL = 70

VOWELS = {"AA", "AE", "AH", "AO", "AW", "AY", "EH", "ER", "EY", "IH", "IY", "OW", "OY", "UH", "UW"}
MANNER = {**{c: "stop" for c in "P B T D K G".split()}, **{c: "fric" for c in "F V TH DH S Z SH ZH HH CH JH".split()},
          **{c: "nas" for c in "M N NG".split()}, **{c: "liq" for c in "L R W Y".split()}}
SLANG = """gonna wanna gotta ain't y'all 'cause cuz 'til till outta kinda sorta lemme gimme dunno ya yeah yea nah
ooh oooh oh ohh whoa woah la na hey mm mmm uh uh-huh huh babe baby yo ayy alright tryna finna lotta"""


def fetch():
    os.makedirs(SRC, exist_ok=True)
    cmu = os.path.join(SRC, "cmudict.dict")
    if not os.path.exists(cmu):
        urllib.request.urlretrieve(CMU_URL, cmu)
    scowl = glob.glob(os.path.join(SRC, "scowl-*", "final"))
    if not scowl:
        tgz = os.path.join(SRC, "scowl.tar.gz")
        urllib.request.urlretrieve(SCOWL_URL, tgz)
        with tarfile.open(tgz) as t:
            t.extractall(SRC)
        scowl = glob.glob(os.path.join(SRC, "scowl-*", "final"))
    return cmu, scowl[0]


def scowl_levels(final_dir):
    level = {}
    for f in glob.glob(os.path.join(final_dir, "*")):
        cat, lv = os.path.basename(f).rsplit(".", 1)
        if not lv.isdigit() or int(lv) > MAX_LEVEL:
            continue
        if not cat.startswith(("english-words", "american-words", "english-contractions", "american-contractions")):
            continue
        for w in open(f, encoding="latin-1").read().split():
            w = w.lower()
            if w not in level or int(lv) < level[w]:
                level[w] = int(lv)
    return level


def keys(phones):
    vow = [i for i, p in enumerate(phones) if p[:2] in VOWELS]
    if not vow:
        return 0, "", ""
    # Primary stress: secondary stress would make radio/potato "rhyme" with slow.
    prim = [i for i in vow if phones[i].endswith("1")] or [i for i in vow if phones[i][-1] in "12"] or vow
    tail = [re.sub(r"\d", "", p) for p in phones[prim[-1]:]]
    vowels = " ".join(p for p in tail if p in VOWELS)
    kind = MANNER.get(tail[-1], "") if tail[-1] not in VOWELS else "open"
    return len(vow), " ".join(tail), vowels + "|" + kind


def main():
    cmu, final_dir = fetch()
    level = scowl_levels(final_dir)
    prons = {}
    for line in open(cmu, encoding="utf-8"):
        line = line.split("#")[0].strip()
        if not line:
            continue
        w, *ph = line.split()
        w = re.sub(r"\(\d+\)$", "", w)
        if re.fullmatch(r"[a-z][a-z']*", w) and w in level:
            prons.setdefault(w, []).append(ph)
    rows = []
    for w, ps in prons.items():
        syl, perfect, near = keys(ps[0])
        alt = sorted({keys(p)[0] for p in ps[1:]} - {syl})
        rows.append((level[w], w, syl, perfect, near, alt))
    rows.sort()
    data = os.path.join(ROOT, "data")
    with open(os.path.join(data, "words.txt"), "w", encoding="utf-8", newline="\n") as f:
        for lv, w, syl, perfect, near, alt in rows:
            f.write(f"{w}\t{syl}\t{perfect}\t{near}\t{','.join(map(str, alt))}\t{lv}\n")
    spell = sorted(set(level) | set(SLANG.split()))
    with open(os.path.join(data, "spell.txt"), "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(spell) + "\n")
    print(f"words.txt: {len(rows)} words; spell.txt: {len(spell)} words")


if __name__ == "__main__":
    main()
