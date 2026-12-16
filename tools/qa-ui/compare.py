"""Сравнение проходов на одной машине: «было» и «стало» (speed.txt из tour.sh) → compare.txt.

    python3 compare.py <было> <стало>                       — один круг
    python3 compare.py <было 1> <стало 1> <было 2> <стало 2>  — два круга (порядок во втором обратный)

Колонки: шаг; секунды было → стало (как есть, с накладными расходами XCUITest — их показывает «00-baseline-tap»,
касание без перехода; вычитать их нельзя, если сам этот шаг попал на зависание); зависание главного потока, макс.
С двумя кругами — итог по шагу: разница считается настоящей, только если она в одну сторону в обоих кругах
(в первом «стало» шло первым, во втором — «было»): так порядок и прогрев машины не выдают себя за разницу в коде.
Ниже — простой на главной, переходы изнутри приложения (работа главного потока) и первый кадр после запуска.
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


def seconds(p):
    try:
        return float(p[1]) if p and p[4] != 'TIMEOUT' else None
    except (ValueError, IndexError):
        return None


def verdict(pairs, floor):
    """pairs: [(было, стало)] по кругам. Разница засчитывается, если во всех кругах она в одну сторону и больше
    порога (floor или 20 % от «было»)."""
    diffs = []
    for b, a in pairs:
        if b is None or a is None:
            return 'нет данных'
        diffs.append((a - b, max(floor, 0.2 * b)))
    if all(d > lim for d, lim in diffs):
        return 'хуже' + (' в обоих кругах' if len(diffs) > 1 else '')
    if all(d < -lim for d, lim in diffs):
        return 'лучше' + (' в обоих кругах' if len(diffs) > 1 else '')
    return 'без устойчивой разницы' if len(diffs) > 1 else 'в пределах порога'


def single(before, after):
    b, bo, bt = load(before)
    a, ao, at = load(after)
    names = []
    for n in ao + bo:
        if n not in names:
            names.append(n)
    out = ['шаг\tбыло, с\tстало, с\tзависание гл. потока макс, было → стало\tитог «стало»']
    for n in names:
        pb, pa = b.get(n), a.get(n)

        def cell(p, i):
            return p[i] if p and len(p) > i else '—'

        def hang(p):
            return p[5].split('/')[0] if p and len(p) > 5 else '—'

        out.append(f"{n}\t{cell(pb, 1)}\t{cell(pa, 1)}\t{hang(pb)} → {hang(pa)}\t{cell(pa, 4)}")
    tb, ib = transitions(bt)
    ta, ia = transitions(at)
    out.append('\nпереход (работа главного потока, среднее)\tбыло, мс\tстало, мс')
    for k in sorted(set(tb) | set(ta)):
        out.append(f"{k}\t{tb.get(k, 0):.0f}\t{ta.get(k, 0):.0f}")
    out.append('\nпростой, было: ' + (ib or 'нет данных'))
    out.append('простой, стало: ' + (ia or 'нет данных'))
    for label, tail in (('было', bt), ('стало', at)):
        first = [line for line in tail if line.startswith('первый кадр')]
        out.append(f"\nпервый кадр после запуска, {label}: " + ('; '.join(first[:4]) if first else 'нет данных'))
    return out


args = sys.argv[1:]
rounds = [(args[i], args[i + 1]) for i in range(0, len(args) - 1, 2)]
if len(rounds) == 1:
    print('\n'.join(single(*rounds[0])))
    sys.exit(0)

data = [(load(b), load(a)) for b, a in rounds]
names = []
for (b, a) in data:
    for n in a[1] + b[1]:
        if n not in names:
            names.append(n)
head = '\t'.join(f'круг {i + 1}: было → стало, с' for i in range(len(rounds)))
print(f'шаг\t{head}\tитог')
for n in names:
    cells, pairs = [], []
    for (b, a) in data:
        pb, pa = b[0].get(n), a[0].get(n)
        sb, sa = seconds(pb), seconds(pa)
        fmt = lambda p, s: ('TIMEOUT' if p and len(p) > 4 and p[4] == 'TIMEOUT' else (f'{s:.2f}' if s is not None else '—'))
        cells.append(f'{fmt(pb, sb)} → {fmt(pa, sa)}')
        pairs.append((sb, sa))
    print(f"{n}\t" + '\t'.join(cells) + f"\t{verdict(pairs, 0.3)}")
print('\nпереход (работа главного потока)\t' + '\t'.join(f'круг {i + 1}: было → стало, мс' for i in range(len(rounds))) + '\tитог')
trans = [(transitions(b[2])[0], transitions(a[2])[0]) for (b, a) in data]
for k in sorted(set().union(*[set(tb) | set(ta) for tb, ta in trans])):
    pairs = [(tb.get(k), ta.get(k)) for tb, ta in trans]
    cells = [f"{'—' if x is None else f'{x:.0f}'} → {'—' if y is None else f'{y:.0f}'}" for x, y in pairs]
    print(f"{k}\t" + '\t'.join(cells) + f"\t{verdict(pairs, 150)}")
for i, (b, a) in enumerate(data):
    print(f'\nкруг {i + 1}, простой, было: ' + (transitions(b[2])[1] or 'нет данных'))
    print(f'круг {i + 1}, простой, стало: ' + (transitions(a[2])[1] or 'нет данных'))
for i, (bf, af) in enumerate(rounds):
    print(f'\n===== круг {i + 1}: подробно')
    print('\n'.join(single(bf, af)))
