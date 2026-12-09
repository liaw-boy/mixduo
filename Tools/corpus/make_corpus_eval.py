#!/usr/bin/env python3
"""Build a corpus evaluation file (text<TAB>readings) for Tests/CorpusEvalTests.swift.

Usage: python3 -I Tools/corpus/make_corpus_eval.py --data MCBOPOMOFO_DIR --out FILE.tsv [--download DIR] [TEXT ...]

With --download DIR, the Common Voice zh-TW sentence lists (CC0) are fetched at the pinned commit below
into DIR and used as the text. Lines are split into clauses at non-Han characters; clauses of 4-20
characters get readings from Tools/make_eval_readings.py (McBopomofo data, not hand-reviewed: polyphones
add some noise, so compare runs against each other rather than reading absolute numbers).
"""
import argparse
import os
import random
import re
import sys
import urllib.request

sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
import make_eval_readings as readings  # noqa: E402

COMMON_VOICE_COMMIT = "dd431302324c3b8e11ffcfa99bcb1714a188eaab"
COMMON_VOICE_URL = "https://raw.githubusercontent.com/common-voice/common-voice/{commit}/server/data/zh-TW/{name}"
COMMON_VOICE_FILES = ["sentence-collector.txt", "setences.txt"]  # upstream spells the second one this way
HAN_RUN = re.compile(r"[一-鿿]+")


def download(directory):
    os.makedirs(directory, exist_ok=True)
    paths = []
    for name in COMMON_VOICE_FILES:
        path = os.path.join(directory, name)
        if not os.path.exists(path):
            url = COMMON_VOICE_URL.format(commit=COMMON_VOICE_COMMIT, name=name)
            with urllib.request.urlopen(url, timeout=120) as response, open(path + ".part", "wb") as f:
                f.write(response.read())
            os.replace(path + ".part", path)  # a failed download leaves no file that a later run would trust
        paths.append(path)
    return paths


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--data", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--download")
    parser.add_argument("texts", nargs="*")
    args = parser.parse_args()
    texts = list(args.texts) + (download(args.download) if args.download else [])
    occ, phrase_reading, char_reading = readings.load(args.data)
    clauses = set()
    for path in texts:
        with open(path, encoding="utf-8") as f:
            for line in f:
                clauses.update(c for c in HAN_RUN.findall(line) if 4 <= len(c) <= 20)
    rows = []
    for clause in sorted(clauses):
        try:
            rows.append((clause, " ".join(readings.readings_for(clause, occ, phrase_reading, char_reading))))
        except SystemExit:
            pass  # a character McBopomofo has no reading for
    random.Random(7).shuffle(rows)
    with open(args.out, "w", encoding="utf-8", newline="\n") as f:
        for clause, reading in rows:
            f.write(f"{clause}\t{reading}\n")
    print(f"{len(clauses)} clauses, {len(rows)} with readings → {args.out}")


if __name__ == "__main__":
    main()
