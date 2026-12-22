#!/bin/sh
# Проверка типов приложения на Linux. Ключи: --changed ВЕТКА, --release, --all, --help. Описание — README.md.
exec python3 -I "$(dirname "$0")/typecheck.py" "$@"
