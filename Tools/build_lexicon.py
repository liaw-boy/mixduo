#!/usr/bin/env python3
"""Build Mixduo's Chinese lexicon from McBopomofo's MIT-licensed data.

Usage:
    python3 Tools/build_lexicon.py                 # download pinned McBopomofo data, write lexicon
    python3 Tools/build_lexicon.py --data DIR      # use already-downloaded files in DIR

Output: Sources/Engine/Resources/lexicon.tsv
    reading<TAB>word<TAB>score     (score = log10 probability; higher is more common)
Lines are sorted by the UTF-8 bytes of `reading` (then by score, descending) so the app can
memory-map the file and binary-search it without loading it into memory.

Scoring follows McBopomofo's own pipeline (Source/Data/Makefile, MIT) so composition matches upstream:
  1. curation/builders/frequency_builder.py: subtract excluded super-phrases (exclusion.txt), weight
     counts by 2.7 ** (length - 1), normalize, log10 (counts below 1 count as 0.5).
  2. curation/compilers/main_compiler.py: polyphonic characters keep the full score for their primary
     reading (heterophony1), lose ln 2 / 2 ln 2 for the secondary / tertiary ones (heterophony2/3) and
     get -6.8 otherwise; characters absent from phrase.occ get -99; phrases absent from it are dropped.
  3. curation/compilers/postprocess.py: apply Postprocess.txt promotions and check its assertions.
  4. Mixduo: phrases listed only with the tone-sandhi reading of 不 (ㄅㄨˊ) or 一 (ㄧˊ/ㄧˋ) also get the
     citation-tone reading people type (不易 ㄅㄨˋ ㄧˋ), at the same score.
  5. Mixduo's own Tools/data/supplement_phrases.txt: phrases upstream lacks (充電線), scored just above
     the best composition of their readings without them.

Data source: https://github.com/openvanilla/McBopomofo (MIT License, see THIRD_PARTY_NOTICES.md).
"""
import argparse
import math
import os
import sys
import urllib.request

MCBOPOMOFO_COMMIT = "2f50c20521db780729013a59bfbcbdc3e98a387e"
SOURCE_URL = "https://raw.githubusercontent.com/openvanilla/McBopomofo/{commit}/Source/Data/{name}"
FILES = ["BPMFBase.txt", "BPMFMappings.txt", "phrase.occ", "exclusion.txt", "Postprocess.txt",
         "heterophony1.list", "heterophony2.list", "heterophony3.list"]

# Constants from McBopomofo's frequency_builder.py / main_compiler.py.
LENGTH_SCALE = 2.7
UNK_LOG_FREQ = -99.0
H_DEFLT_FREQ = -6.8
LN2 = 0.69314718055994  # upstream subtracts natural-log halves from log10 scores; kept as-is
MAX_PHRASE_LENGTH = 8  # longer entries are rarely typed and only cost space
COMPOSE_MAX_SPAN = 6  # SentenceComposer's default maxPhraseLength, for checking Postprocess assertions

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUTPUT = os.path.join(ROOT, "Sources", "Engine", "Resources", "lexicon.tsv")
SUPPLEMENT = os.path.join(ROOT, "Tools", "data", "supplement_phrases.txt")
SUPPLEMENT_MARGIN = 0.01


def download(data_dir):
    os.makedirs(data_dir, exist_ok=True)
    for name in FILES:
        url = SOURCE_URL.format(commit=MCBOPOMOFO_COMMIT, name=name)
        with urllib.request.urlopen(url, timeout=60) as resp:
            data = resp.read()
        with open(os.path.join(data_dir, name), "wb") as f:
            f.write(data)


def read_lines(path):
    with open(path, encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if line and not line.startswith("#"):
                yield line


def load_reading_list(path):
    """heterophony lists: `char reading`, first occurrence wins (upstream lets the last win, which would
    demote 地 ㄉㄜ˙ in heterophony2 to the -6.8 default; the earlier line is the intended reading)."""
    result = {}
    for line in read_lines(path):
        parts = line.split()
        if len(parts) >= 2:
            result.setdefault(parts[0], parts[1])
    return result


def is_bopomofo_reading(reading):
    return all(("ㄅ" <= ch <= "ㄩ") or ch in "ˊˇˋ˙" for ch in reading)


def phrase_scores(data_dir):
    """frequency_builder.py: (word -> log10 length-weighted frequency, word -> raw count)."""
    occ = {}
    for line in read_lines(os.path.join(data_dir, "phrase.occ")):
        parts = line.split()
        if len(parts) == 2 and parts[1].lstrip("-").isdigit():
            occ[parts[0]] = int(parts[1])
    adjusted = dict(occ)
    for line in read_lines(os.path.join(data_dir, "exclusion.txt")):
        parts = line.split()
        if len(parts) == 2 and parts[0] in parts[1] and parts[0] in occ and parts[1] in occ:
            adjusted[parts[0]] -= occ[parts[1]]
    norm = sum(LENGTH_SCALE ** (len(w) - 1) * c for w, c in adjusted.items()) or 1.0
    scores = {w: math.log10(LENGTH_SCALE ** (len(w) - 1) * (c if c >= 1 else 0.5) / norm)
              for w, c in adjusted.items()}
    return scores, occ


def char_reading_score(char, reading, score, phon1, phon2, phon3):
    """main_compiler.py's heterophony rules for one (character, reading)."""
    if char not in phon1 or phon1[char] == reading:
        return score
    if char not in phon2:
        return H_DEFLT_FREQ
    if phon2[char] == reading:
        return max(score - LN2, H_DEFLT_FREQ)
    if char not in phon3:
        return H_DEFLT_FREQ
    if phon3[char] == reading:
        return max(score - 2 * LN2, H_DEFLT_FREQ)
    return H_DEFLT_FREQ


def best_walk(lm, readings):
    """Unigram Viterbi like SentenceComposer, for Postprocess.txt assertions. Returns segmented words."""
    n = len(readings)
    best = [-math.inf] * (n + 1)
    back = [None] * (n + 1)
    best[0] = 0.0
    for end in range(1, n + 1):
        for start in range(max(0, end - COMPOSE_MAX_SPAN), end):
            candidates = lm.get(" ".join(readings[start:end]))
            if not candidates or best[start] == -math.inf:
                continue
            word, score = max(candidates.items(), key=lambda kv: kv[1])
            if best[start] + score > best[end]:
                best[end], back[end] = best[start] + score, (start, word)
    words, end = [], n
    while end > 0 and back[end]:
        start, word = back[end]
        words.insert(0, word)
        end = start
    return words


SANDHI_TO_CITATION = {("不", "ㄅㄨˊ"): "ㄅㄨˋ", ("一", "ㄧˊ"): "ㄧ", ("一", "ㄧˋ"): "ㄧ"}


def add_citation_tone_readings(lm):
    """Typists key 不 and 一 in their citation tone; add that reading where only the sandhi one is listed."""
    additions = []
    for reading, words in lm.items():
        syllables = reading.split(" ")
        for word, score in words.items():
            if len(word) < 2 or len(word) != len(syllables):
                continue
            citation = " ".join(SANDHI_TO_CITATION.get((ch, r), r) for ch, r in zip(word, syllables))
            if citation != reading and word not in lm.get(citation, {}):
                additions.append((citation, word, score))
    for citation, word, score in additions:
        bucket = lm.setdefault(citation, {})
        bucket[word] = max(bucket.get(word, -math.inf), score)


def supplement(lm, path):
    """Adds Mixduo's phrases; each must be new, spelled with one valid reading per character, and composable."""
    failures = []
    for line in read_lines(path):
        word, *readings = line.split()
        key = " ".join(readings)
        if len(readings) < 2 or len(readings) != len(word) or not all(is_bopomofo_reading(r) for r in readings):
            failures.append(f"supplement_phrases.txt: bad entry {line!r}")
        elif not all(ch in lm.get(r, {}) for ch, r in zip(word, readings)):
            failures.append(f"supplement_phrases.txt: {word}: a character does not have its listed reading")
        elif word in lm.get(key, {}):
            failures.append(f"supplement_phrases.txt: {word} is already in the lexicon, remove it")
        else:
            total, i = 0.0, 0
            for part in best_walk(lm, readings):
                total += lm[" ".join(readings[i:i + len(part)])][part]
                i += len(part)
            if i != len(readings):
                failures.append(f"supplement_phrases.txt: {word} has a reading the lexicon lacks")
            else:
                lm.setdefault(key, {})[word] = total + SUPPLEMENT_MARGIN
    return failures


def recheck_assertions(lm, path):
    """Postprocess.txt assertions again, after the supplement may have changed a composition."""
    failures = []
    for lineno, line in enumerate(open(path, encoding="utf-8"), 1):
        parts = line.split()
        if len(parts) >= 3 and parts[0] == "assert":
            actual = "-".join(best_walk(lm, parts[1].split("-")))
            if actual != parts[2]:
                failures.append(f"Postprocess.txt:{lineno}: expected {parts[2]}, got {actual} after supplement_phrases.txt")
    return failures


def postprocess(lm, path):
    """postprocess.py: promote-over-single-syllables / promote-over-peers, then check assertions."""
    epsilon = 0.0001
    failures = []
    for lineno, line in enumerate(open(path, encoding="utf-8"), 1):
        parts = line.split()
        if not parts or parts[0].startswith("#"):
            continue
        command = parts[0]
        if command == "epsilon":
            epsilon = float(parts[1])
            continue
        if command in ("assert", "before"):
            actual = "-".join(best_walk(lm, parts[1].split("-")))
            if command == "assert" and actual != parts[2]:
                failures.append(f"Postprocess.txt:{lineno}: expected {parts[2]}, got {actual}")
            continue
        word, reading = parts[1], parts[2].replace("-", " ")
        if word not in lm.get(reading, {}):
            failures.append(f"Postprocess.txt:{lineno}: {word} {reading} not in lexicon")
        elif command == "promote-over-single-syllables":
            singles = [max(lm[r].values()) for r in reading.split() if r in lm]
            if len(singles) != len(reading.split()):
                failures.append(f"Postprocess.txt:{lineno}: missing single-syllable readings for {word}")
            elif sum(singles) <= lm[reading][word]:
                failures.append(f"Postprocess.txt:{lineno}: {word} needs no promotion (data changed?)")
            else:
                lm[reading][word] = sum(singles) + epsilon
        elif command == "promote-over-peers":
            top = max(lm[reading], key=lm[reading].get)
            if top == word:
                failures.append(f"Postprocess.txt:{lineno}: {word} is already top (data changed?)")
            else:
                lm[reading][word] = lm[reading][top] + epsilon
        else:
            failures.append(f"Postprocess.txt:{lineno}: unknown command {command}")
    return failures


def build(data_dir):
    scores, occ = phrase_scores(data_dir)
    phon1 = load_reading_list(os.path.join(data_dir, "heterophony1.list"))
    phon2 = load_reading_list(os.path.join(data_dir, "heterophony2.list"))
    phon3 = load_reading_list(os.path.join(data_dir, "heterophony3.list"))

    lm = {}  # reading (space-separated) -> {word: score}; dicts keep source order for tie-breaking

    def add(reading, word, score):
        bucket = lm.setdefault(reading, {})
        bucket[word] = max(bucket.get(word, -math.inf), score)

    # Single characters.
    for line in read_lines(os.path.join(data_dir, "BPMFBase.txt")):
        parts = line.split()
        if len(parts) < 2 or not is_bopomofo_reading(parts[1]):
            continue
        char = parts[0]
        # Rare non-Big5 characters never seen in the corpus only crowd out real candidates and
        # stop typo recovery from kicking in, so leave them out.
        if parts[-1] != "big5" and occ.get(char, 0) == 0:
            continue
        add(parts[1], char, char_reading_score(char, parts[1], scores.get(char, UNK_LOG_FREQ), phon1, phon2, phon3))

    # Multi-character phrases: `phrase r1 r2 ...`; upstream drops phrases without a frequency.
    for line in read_lines(os.path.join(data_dir, "BPMFMappings.txt")):
        parts = line.split()
        word, readings = parts[0], parts[1:]
        if word not in scores or len(readings) < 2 or len(readings) != len(word) or len(word) > MAX_PHRASE_LENGTH:
            continue
        if not all(is_bopomofo_reading(r) for r in readings):
            continue
        add(" ".join(readings), word, scores[word])

    add_citation_tone_readings(lm)
    failures = postprocess(lm, os.path.join(data_dir, "Postprocess.txt")) + supplement(lm, SUPPLEMENT)
    failures += recheck_assertions(lm, os.path.join(data_dir, "Postprocess.txt"))
    if failures:
        sys.exit("\n".join(failures))

    # Ties keep source order (BPMFBase, then BPMFMappings) like upstream's stable sort, not code-point order.
    rows = sorted((reading.encode("utf-8"), -score, order, word, reading, score)
                  for reading, words in lm.items() for order, (word, score) in enumerate(words.items()))
    os.makedirs(os.path.dirname(OUTPUT), exist_ok=True)
    with open(OUTPUT, "w", encoding="utf-8", newline="\n") as f:
        for _, _, _, word, reading, score in rows:
            f.write(f"{reading}\t{word}\t{score:.4f}\n")
    return len(rows)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--data", help="directory with McBopomofo data files (downloaded if omitted)")
    args = parser.parse_args()

    data_dir = args.data
    if not data_dir:
        data_dir = os.path.join(ROOT, ".build", "mcbopomofo-data")
        download(data_dir)
    missing = [n for n in FILES if not os.path.exists(os.path.join(data_dir, n))]
    if missing:
        sys.exit(f"missing data files: {', '.join(missing)}")

    count = build(data_dir)
    print(f"wrote {count} entries to {os.path.relpath(OUTPUT, ROOT)} (McBopomofo {MCBOPOMOFO_COMMIT[:12]})")


if __name__ == "__main__":
    main()
