"""Сравнение двух проходов на одной машине: «было» и «стало» (speed.txt из tour.sh) → compare.txt.

    python3 compare.py <папка «было»> <папка «стало»> > compare.txt

Колонки: шаг; секунды было → стало (как есть, с накладными расходами XCUITest — их показывает «00-baseline-tap»,
касание без перехода; вычитать их нельзя, если сам этот шаг попал на зависание); зависание главного потока, макс,
было → стало; итог «стало». Ниже — простой на главной, переходы изнутри приложения (работа главного потока) и первый
кадр после запуска.
"""
import os
import sys


def load(folder):
    path = os.path.join(folder, 'speed.txt')
    rows, order, tail = {}, [], []
    if not os.path.exists(path):
        return rows, order, tail
    with open(path, encoding='utf-8') as f:
        text = f.read().split('\n')
    body = True
    for line in text[1:]:
        if body and not line.strip():
            body = False
            continue
        if body:
            p = line.split('\t')
            if len(p) >= 5:
                rows[p[0]] = p
                order.append(p[0])
        else:
            tail.append(line)
    return rows, order, tail


def transitions(tail):
    """Средняя работа главного потока на переход (по имени) и простой."""
    sums, counts, idle = {}, {}, ''
    for line in tail:
        if line.startswith('переход '):
            name, _, rest = line[len('переход '):].partition(': главный поток ')
            ms = float(rest.split()[0]) if rest else 0
            sums[name] = sums.get(name, 0) + ms
            counts[name] = counts.get(name, 0) + 1
        if line.startswith('простой на главной'):
            idle = line
    return {k: sums[k] / counts[k] for k in sums}, idle


b, bo, bt = load(sys.argv[1])
a, ao, at = load(sys.argv[2])
names = []
for n in ao + bo:
    if n not in names:
        names.append(n)
print('шаг\tбыло, с\tстало, с\tзависание гл. потока макс, было → стало\tитог «стало»')
for n in names:
    pb, pa = b.get(n), a.get(n)

    def cell(p, i):
        return p[i] if p and len(p) > i else '—'

    def hang(p):
        return p[5].split('/')[0] if p and len(p) > 5 else '—'

    print(f"{n}\t{cell(pb, 1)}\t{cell(pa, 1)}\t{hang(pb)} → {hang(pa)}\t{cell(pa, 4)}")
tb, ib = transitions(bt)
ta, ia = transitions(at)
print('\nпереход (работа главного потока, среднее)\tбыло, мс\tстало, мс')
for k in sorted(set(tb) | set(ta)):
    print(f"{k}\t{tb.get(k, 0):.0f}\t{ta.get(k, 0):.0f}")
print('\nпростой, было: ' + (ib or 'нет данных'))
print('простой, стало: ' + (ia or 'нет данных'))
for label, tail in (('было', bt), ('стало', at)):
    first = [line for line in tail if line.startswith('первый кадр')]
    print(f"\nпервый кадр после запуска, {label}: " + ('; '.join(first[:4]) if first else 'нет данных'))
