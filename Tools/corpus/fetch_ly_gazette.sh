#!/bin/bash
# Polite sequential fetch of picked Legislative Yuan gazette .doc files, converted to text with textutil.
cd "$1" || exit 1
mkdir -p doc txt
while read -r url; do
  [[ "$url" =~ ^https://[A-Za-z0-9.-]*ly\.gov\.tw/ ]] || continue
  name=$(basename "$url" .doc)
  [[ "$name" =~ ^[A-Za-z0-9_]+$ ]] || continue
  [ -s "txt/$name.txt" ] && continue
  curl -sS -f -m 120 --proto =https -A "Mozilla/5.0 (corpus research)" -o "doc/$name.doc" -- "$url" && \
    textutil -convert txt -output "txt/$name.txt" "doc/$name.doc" >/dev/null 2>&1
  rm -f "doc/$name.doc"
  sleep 1
done < pick.txt
echo "done: $(ls txt | wc -l) files"
