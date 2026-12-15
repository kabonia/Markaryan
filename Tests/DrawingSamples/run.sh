#!/bin/sh
# Образцы комплекта чертежей (PDF, DXF, IFC) демо‑объектов по стандартам РФ, ISO, США, КНР: sh Tests/DrawingSamples/run.sh <папка>.
set -e
cd "$(dirname "$0")/../.."
. Tests/DrawingSamples/files.sh
OUT="${1:-drawing-samples}"
# shellcheck disable=SC2086
swiftc -swift-version 5 -O $DRAWING_FILES Tests/DrawingSamples/main.swift -o "${TMPDIR:-/tmp}/markaryan-drawing-samples"
"${TMPDIR:-/tmp}/markaryan-drawing-samples" "$OUT" "$2"
