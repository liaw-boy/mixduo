#!/usr/bin/env python3
"""Extract Han-text lines from open-data dumps (zip of JSON, JSON, CSV or text) for Tools/build_bigram.py.
Usage: python3 -I Tools/corpus/extract_text.py SOURCE OUTPUT.txt [KEEP_FRACTION]
"""
import sys, json, csv, zipfile, io, re, random
HAN = re.compile(r'[一-鿿]')
def strings(obj):
    if isinstance(obj, str):
        if len(HAN.findall(obj)) >= 4: yield obj
    elif isinstance(obj, dict):
        for v in obj.values(): yield from strings(v)
    elif isinstance(obj, list):
        for v in obj: yield from strings(v)
def emit(out, texts, keep=1.0, rng=random.Random(1)):
    n = 0
    for t in texts:
        if keep < 1 and rng.random() > keep: continue
        for line in t.splitlines():
            if HAN.search(line): out.write(line.strip() + '\n'); n += len(HAN.findall(line))
    return n
src, dst, keep = sys.argv[1], sys.argv[2], float(sys.argv[3]) if len(sys.argv) > 3 else 1.0
with open(dst, 'w', encoding='utf-8') as out:
    if src.endswith('.zip'):
        z = zipfile.ZipFile(src); n = 0
        for name in z.namelist():
            if name.endswith(('.json', '.JSON')) and z.getinfo(name).file_size < 2_000_000_000:
                data = json.loads(z.read(name).decode('utf-8-sig'))
                n += emit(out, strings(data), keep)
    elif src.endswith('.json'):
        n = emit(out, strings(json.load(open(src, encoding='utf-8-sig'))), keep)
    elif src.endswith('.csv'):
        raw = open(src, 'rb').read()
        for enc in ('utf-8-sig', 'big5', 'cp950'):
            try: text = raw.decode(enc); break
            except UnicodeDecodeError: pass
        n = emit(out, (c for row in csv.reader(io.StringIO(text)) for c in row), keep)
    else:
        n = emit(out, [open(src, encoding='utf-8', errors='ignore').read()], keep)
print(dst.split('/')[-1], n, 'Han chars')
