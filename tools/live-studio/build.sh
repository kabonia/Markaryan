#!/bin/bash
# Живая студия: исходники src/ → Markaryan/LiveStudio/ (index.html, live.js). Нужны three@0.170 и esbuild (npm i в этой папке).
cd "$(dirname "$0")"
OUT=../../Markaryan/LiveStudio
mkdir -p $OUT/t
./node_modules/.bin/esbuild src/main.js --bundle --minify --format=iife --outfile=$OUT/live.js --legal-comments=none --log-level=warning || exit 1
cp index.html $OUT/index.html
ls -la $OUT/live.js | awk '{print int($5/1024)" КБ"}'
python3 strings.py
