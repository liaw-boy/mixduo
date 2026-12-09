#!/usr/bin/env python3
"""Split the Common Voice eval file (make_corpus_eval.py) by clause hash: half trains the bigram, half judges it.
A clause always lands on the same side, so the eval half never contains text the bigram was built from.
Usage: python3 -I Tools/corpus/split_cv.py CV.tsv TRAIN.txt EVAL.tsv
"""
import hashlib, sys
src, train, evaluation = sys.argv[1:4]
with open(train, 'w', encoding='utf-8') as tr, open(evaluation, 'w', encoding='utf-8') as ev:
    for line in open(src, encoding='utf-8'):
        clause = line.split('\t')[0]
        if hashlib.md5(clause.encode('utf-8')).digest()[0] % 2: ev.write(line)
        else: tr.write(clause + '\n')
