#!/usr/bin/env python3
"""Build Sources/Engine/Resources/bigram.tsv (previous<TAB>word<TAB>log10 lift) from plain text.

The lift is P(word | previous) / P(word): how much likelier the word is right after the previous one. It is
independent of the lexicon's own score scale, so composition can add a bounded bonus for it.

Usage: python3 Tools/build_bigram.py CORPUS.txt [CORPUS2.txt ...] [--min-count 3] [--max-pairs 200000]
       [--max-followers 200]

Each corpus line is split into clauses at anything that is not a Han character, every clause is segmented
into lexicon words by maximum probability (lexicon.tsv scores), and adjacent word pairs are counted. Only
pairs that help composition are kept: seen at least --min-count times and at least LIFT times likelier after
the previous word than in general. The output is sorted by the previous word's UTF-8 bytes so LexiconStore
can binary-search it. Corpora must be licensed for this use (see THIRD_PARTY_NOTICES.md).
"""
import argparse
import collections
import math
import os
import re

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LEXICON = os.path.join(ROOT, "Sources", "Engine", "Resources", "lexicon.tsv")
OUTPUT = os.path.join(ROOT, "Sources", "Engine", "Resources", "bigram.tsv")
MAX_LEN = 6
LIFT = 3.0
DISCOUNT = 0.5
HAN_RUN = re.compile(r"[一-鿿]+")


def load_word_scores(path):
    best = {}
    with open(path, encoding="utf-8") as f:
        for line in f:
            parts = line.rstrip("\n").split("\t")
            if len(parts) == 3:
                score = float(parts[2])
                if score > best.get(parts[1], -math.inf):
                    best[parts[1]] = score
    return best


def segment(clause, scores):
    """Maximum-probability segmentation; characters missing from the lexicon become single words."""
    n = len(clause)
    best = [-math.inf] * (n + 1)
    back = [0] * (n + 1)
    best[0] = 0.0
    for end in range(1, n + 1):
        for start in range(max(0, end - MAX_LEN), end):
            word = clause[start:end]
            score = scores.get(word)
            if score is None:
                if end - start > 1:
                    continue
                score = -20.0
            if best[start] + score > best[end]:
                best[end] = best[start] + score
                back[end] = start
    words, end = [], n
    while end > 0:
        words.append(clause[back[end]:end])
        end = back[end]
    return words[::-1]


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("corpora", nargs="+")
    parser.add_argument("--min-count", type=int, default=3)
    parser.add_argument("--max-pairs", type=int, default=200_000)
    # Composition reads every follower of the previous word; capping them bounds the cost of one keystroke.
    parser.add_argument("--max-followers", type=int, default=200)
    parser.add_argument("--output", default=OUTPUT)
    args = parser.parse_args()

    scores = load_word_scores(LEXICON)
    unigrams, bigrams, total = collections.Counter(), collections.Counter(), 0
    for path in args.corpora:
        with open(path, encoding="utf-8", errors="ignore") as f:
            for line in f:
                for clause in HAN_RUN.findall(line):
                    words = [w for w in segment(clause, scores)]
                    unigrams.update(words)
                    total += len(words)
                    for previous, word in zip(words, words[1:]):
                        if previous in scores and word in scores:
                            bigrams[(previous, word)] += 1

    kept = []
    for (previous, word), count in bigrams.items():
        if count < args.min_count:
            continue
        conditional = (count - DISCOUNT) / unigrams[previous]
        general = unigrams[word] / total
        if conditional >= LIFT * general:
            # Rank by how much evidence the pair adds (count × log lift), as libchewing prunes.
            kept.append((count * math.log(conditional / general), previous, word, math.log10(conditional / general)))
    kept.sort(reverse=True)
    per_previous = collections.Counter()
    capped = []
    for row in kept:
        if per_previous[row[1]] < args.max_followers:
            per_previous[row[1]] += 1
            capped.append(row)
    kept = sorted(capped[: args.max_pairs], key=lambda row: (row[1].encode("utf-8"), -row[3], row[2]))
    with open(args.output, "w", encoding="utf-8", newline="\n") as f:
        for _, previous, word, logp in kept:
            f.write(f"{previous}\t{word}\t{logp:.3f}\n")
    print(f"{total} words, {len(bigrams)} pairs, kept {len(kept)} → {os.path.relpath(args.output, ROOT)}")


if __name__ == "__main__":
    main()
