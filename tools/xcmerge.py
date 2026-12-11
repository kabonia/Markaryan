#!/usr/bin/env python3
"""Слияние Localizable.xcstrings по ключам (драйвер слияния git: xcmerge.py %O %A %B).

Ключи обеих сторон объединяются. Если ключ изменён с двух сторон, каждое поле и каждый перевод
сливаются тем же трёхсторонним правилом. Конфликт — только когда один и тот же перевод изменён
по-разному с двух сторон: тогда файл не трогается, конфликты печатаются, выход 1.
Формат как в репозитории: indent=2, separators (',', ': '), без перевода строки в конце.

Подключение в своём клоне (один раз; .gitattributes уже указывает драйвер):
  git config merge.xcstrings.driver 'python3 "$(git rev-parse --show-toplevel)/tools/xcmerge.py" %O %A %B'
"""
import json
import sys

MISSING = object()


def load(path):
    try:
        with open(path, encoding="utf-8") as f:
            text = f.read()
        return json.loads(text) if text.strip() else {}
    except FileNotFoundError:
        return {}


def merge_value(base, ours, theirs, path, clashes):
    """Трёхстороннее правило: совпало — берём; изменила одна сторона — берём её; обе — вглубь или конфликт."""
    if ours == theirs:
        return ours
    if base == ours:
        return theirs
    if base == theirs:
        return ours
    if all(isinstance(v, dict) or v is MISSING for v in (base, ours, theirs)):
        b = {} if base is MISSING else base
        o = {} if ours is MISSING else ours
        t = {} if theirs is MISSING else theirs
        out = {}
        for k in list(o.keys()) + [k for k in t.keys() if k not in o]:
            v = merge_value(b.get(k, MISSING), o.get(k, MISSING), t.get(k, MISSING), path + [k], clashes)
            if v is not MISSING:
                out[k] = v
        return out
    clashes.append("/".join(path))
    return ours


def merge_strings(base, ours, theirs, clashes):
    """Порядок ключей — как у нашей стороны; новые ключи другой стороны встают после своего соседа сверху."""
    theirs_order = list(theirs.keys())
    insert_after = {}
    for i, k in enumerate(theirs_order):
        if k in ours or k in base:
            continue
        prev = next((p for p in reversed(theirs_order[:i]) if p in ours), None)
        insert_after.setdefault(prev, []).append(k)
    final = list(insert_after.get(None, []))
    for k in ours:
        final.append(k)
        final.extend(insert_after.get(k, []))
    out = {}
    for k in final:
        v = merge_value(base.get(k, MISSING), ours.get(k, MISSING), theirs.get(k, MISSING), [k], clashes)
        if v is not MISSING:
            out[k] = v
    return out


def main():
    base_p, ours_p, theirs_p = sys.argv[1:4]
    base, ours, theirs = load(base_p), load(ours_p), load(theirs_p)
    clashes = []
    merged = {}
    for k in list(ours.keys()) + [k for k in theirs.keys() if k not in ours]:
        if k == "strings":
            merged[k] = merge_strings(base.get(k, {}), ours.get(k, {}), theirs.get(k, {}), clashes)
        else:
            v = merge_value(base.get(k, MISSING), ours.get(k, MISSING), theirs.get(k, MISSING), [k], clashes)
            if v is not MISSING:
                merged[k] = v
    if clashes:
        sys.stderr.write("xcmerge: конфликтов %d (один перевод изменён по-разному с двух сторон):\n" % len(clashes))
        for c in clashes[:40]:
            sys.stderr.write("  " + c.replace("\n", "\\n")[:200] + "\n")
        return 1
    with open(ours_p, "w", encoding="utf-8") as f:
        f.write(json.dumps(merged, ensure_ascii=False, indent=2, separators=(",", ": ")))
    return 0


if __name__ == "__main__":
    sys.exit(main())
