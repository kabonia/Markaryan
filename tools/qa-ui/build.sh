#!/bin/bash
# Сборка приложения для симулятора: build.sh <папка с Markaryan.xcodeproj> <DerivedData>. Нужны CONFIG и UDID.
# ONLY_ACTIVE_ARCH=YES: иначе Release для симулятора собирает и arm64, и x86_64. Без индекса и dSYM — только
# время сборки: код приложения тот же (символы для стеков остаются в бинарнике и .o).
set -o pipefail
start=$(date +%s)
xcodebuild -project "$1/Markaryan.xcodeproj" -scheme Markaryan -configuration "$CONFIG" \
  -destination "id=$UDID" -derivedDataPath "$2" CODE_SIGNING_ALLOWED=NO ONLY_ACTIVE_ARCH=YES \
  COMPILER_INDEX_STORE_ENABLE=NO DEBUG_INFORMATION_FORMAT=dwarf build > "$2.log" 2>&1 \
  || { grep -E "error:" "$2.log" | sort -u | head -40; tail -5 "$2.log"; exit 1; }
tail -2 "$2.log"
echo "сборка $1 ($CONFIG): $(( ($(date +%s) - start) / 60 )) мин"
