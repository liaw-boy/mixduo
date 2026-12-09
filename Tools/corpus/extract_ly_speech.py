#!/usr/bin/env python3
"""Keep the spoken lines of Legislative Yuan gazette text files (fetch_ly_gazette.sh) for Tools/build_bigram.py.
Drops the speaker label (主席：…), attendee lists and short headers.
Usage: python3 -I Tools/corpus/extract_ly_speech.py LY_TXT_DIR OUTPUT.txt
"""
import os, re, sys
SPEAKER = re.compile(r'^\s*[^：:\s]{1,12}[：:](.+)$')
NOTE = re.compile(r'^[^，。？！]{0,30}（')  # 洪○○（赴…）: leave notes, not speech
src, dst = sys.argv[1], sys.argv[2]
lines = 0
with open(dst, 'w', encoding='utf-8') as out:
    for name in sorted(os.listdir(src)):
        if not name.endswith('.txt'): continue
        for line in open(os.path.join(src, name), encoding='utf-8', errors='ignore'):
            m = SPEAKER.match(line)
            if not m: continue
            text = m.group(1).strip()
            if '　　' in text or NOTE.match(text) or len(re.findall(r'[一-鿿]', text)) < 8: continue
            out.write(text + '\n'); lines += 1
print(lines, 'lines →', dst)
