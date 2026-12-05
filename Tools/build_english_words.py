#!/usr/bin/env python3
"""Build Mixduo's English word list from SCOWL (permissive license, see THIRD_PARTY_NOTICES.md).

Usage:
    python3 Tools/build_english_words.py               # download pinned SCOWL release, write word list
    python3 Tools/build_english_words.py --data DIR    # use an extracted scowl-2020.12.07/final in DIR

Output: Sources/Engine/Resources/english.tsv
    word<TAB>level     (SCOWL size level: 10 = most common ... MAX_LEVEL)
Sorted by word (byte order) so the app can binary-search prefix ranges.
"""
import argparse
import glob
import hashlib
import io
import os
import re
import tarfile
import urllib.request

SCOWL_URL = "https://downloads.sourceforge.net/wordlist/scowl-2020.12.07.tar.gz"
SCOWL_SHA256 = "5587667caa20c4891390c2d42dbb4d5c4c3f41bee77af1457ece3ba23fb859cc"
MAX_LEVEL = 50  # higher levels add obscure words that collide with bopomofo key runs
LISTS = ("english-words", "american-words", "special-hacker")
WORD = re.compile(r"[a-z]{2,}")

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUTPUT = os.path.join(ROOT, "Sources", "Engine", "Resources", "english.tsv")


def read_lists(files):
    """files: iterable of (name, bytes). Returns {word: lowest level}."""
    levels = {}
    for name, data in files:
        base, _, level = os.path.basename(name).rpartition(".")
        if base not in LISTS or not level.isdigit() or int(level) > MAX_LEVEL:
            continue
        for line in data.decode("latin-1").splitlines():
            word = line.strip()
            if WORD.fullmatch(word):
                levels[word] = min(int(level), levels.get(word, 99))
    return levels


def download():
    with urllib.request.urlopen(SCOWL_URL, timeout=120) as resp:
        blob = resp.read()
    digest = hashlib.sha256(blob).hexdigest()
    if digest != SCOWL_SHA256:
        raise SystemExit(f"SCOWL checksum mismatch: {digest}")
    with tarfile.open(fileobj=io.BytesIO(blob)) as tar:
        for member in tar.getmembers():
            if member.isfile() and "/final/" in member.name:
                yield member.name, tar.extractfile(member).read()


def from_dir(path):
    for name in glob.glob(os.path.join(path, "*")):
        with open(name, "rb") as f:
            yield name, f.read()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--data", help="extracted SCOWL final/ directory")
    args = parser.parse_args()
    levels = read_lists(from_dir(args.data) if args.data else download())
    assert levels.get("hello") == 10 and "python" in levels, "unexpected SCOWL contents"
    with open(OUTPUT, "w", encoding="utf-8", newline="\n") as f:
        for word in sorted(levels):
            f.write(f"{word}\t{levels[word]}\n")
    print(f"wrote {len(levels)} words to {OUTPUT}")


if __name__ == "__main__":
    main()
