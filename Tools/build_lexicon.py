#!/usr/bin/env python3
"""Build Mixduo's Chinese lexicon from McBopomofo's MIT-licensed data.

Usage:
    python3 Tools/build_lexicon.py                 # download pinned McBopomofo data, write lexicon
    python3 Tools/build_lexicon.py --data DIR      # use already-downloaded files in DIR

Output: Sources/Engine/Resources/lexicon.tsv
    reading<TAB>word<TAB>score     (score = log10 probability; higher is more common)
Lines are sorted by the UTF-8 bytes of `reading` (then by score, descending) so the app can
memory-map the file and binary-search it without loading it into memory.

Data source: https://github.com/openvanilla/McBopomofo (MIT License, see THIRD_PARTY_NOTICES.md).
"""
import argparse
import math
import os
import sys
import urllib.request

MCBOPOMOFO_COMMIT = "2f50c20521db780729013a59bfbcbdc3e98a387e"
SOURCE_URL = "https://raw.githubusercontent.com/openvanilla/McBopomofo/{commit}/Source/Data/{name}"
FILES = ["BPMFBase.txt", "BPMFMappings.txt", "phrase.occ", "heterophony1.list", "heterophony2.list"]

# Share of a polyphonic character's frequency given to each reading.
PRIMARY_WEIGHT = 1.0
SECONDARY_WEIGHT = 0.3
OTHER_WEIGHT = 0.05
MAX_PHRASE_LENGTH = 8  # longer entries are rarely typed and only cost space

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUTPUT = os.path.join(ROOT, "Sources", "Engine", "Resources", "lexicon.tsv")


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
    """heterophony lists: `char reading`, first occurrence wins."""
    result = {}
    for line in read_lines(path):
        parts = line.split()
        if len(parts) >= 2:
            result.setdefault(parts[0], parts[1])
    return result


def is_bopomofo_reading(reading):
    return all(("ㄅ" <= ch <= "ㄩ") or ch in "ˊˇˋ˙" for ch in reading)


def build(data_dir):
    occ = {}
    for line in read_lines(os.path.join(data_dir, "phrase.occ")):
        parts = line.split()
        if len(parts) == 2 and parts[1].isdigit():
            occ[parts[0]] = int(parts[1])

    primary = load_reading_list(os.path.join(data_dir, "heterophony1.list"))
    secondary = load_reading_list(os.path.join(data_dir, "heterophony2.list"))

    entries = {}  # (reading, word) -> weighted count

    def add(reading, word, count):
        key = (reading, word)
        entries[key] = max(entries.get(key, 0.0), count)

    # Single characters, with frequency split across readings of polyphonic characters.
    readings_by_char = {}
    for line in read_lines(os.path.join(data_dir, "BPMFBase.txt")):
        parts = line.split()
        if len(parts) < 2 or not is_bopomofo_reading(parts[1]):
            continue
        # Rare non-Big5 characters never seen in the corpus only crowd out real candidates and
        # stop typo recovery from kicking in, so leave them out.
        if parts[-1] != "big5" and occ.get(parts[0], 0) == 0:
            continue
        readings_by_char.setdefault(parts[0], [])
        if parts[1] not in readings_by_char[parts[0]]:
            readings_by_char[parts[0]].append(parts[1])

    for char, readings in readings_by_char.items():
        count = occ.get(char, 0)
        for reading in readings:
            if len(readings) == 1 or char not in primary:
                weight = PRIMARY_WEIGHT
            elif reading == primary[char]:
                weight = PRIMARY_WEIGHT
            elif reading == secondary.get(char):
                weight = SECONDARY_WEIGHT
            else:
                weight = OTHER_WEIGHT
            add(reading, char, count * weight)

    # Multi-character phrases: `phrase r1 r2 ...`
    for line in read_lines(os.path.join(data_dir, "BPMFMappings.txt")):
        parts = line.split()
        word, readings = parts[0], parts[1:]
        if len(readings) < 2 or len(readings) != len(word) or len(word) > MAX_PHRASE_LENGTH:
            continue
        if not all(is_bopomofo_reading(r) for r in readings):
            continue
        add(" ".join(readings), word, occ.get(word, 0))

    total = sum(entries.values()) or 1.0
    rows = []
    for (reading, word), count in entries.items():
        score = math.log10((count + 0.5) / total)  # +0.5 keeps unseen words typeable but last
        rows.append((reading.encode("utf-8"), -score, word, reading, score))
    rows.sort()

    os.makedirs(os.path.dirname(OUTPUT), exist_ok=True)
    with open(OUTPUT, "w", encoding="utf-8", newline="\n") as f:
        for _, _, word, reading, score in rows:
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
