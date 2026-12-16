"""Короткая сводка стеков `sample` (tour.sh): чем занят главный поток и где горячие функции, по потокам.

    python3 stacks.py <файл sample> [ещё файлы...]

Для каждого файла:
  - главный поток: сколько отсчётов, сколько из них ожидание событий (свободен), самые тяжёлые кадры приложения
    (включительно) и самые тяжёлые листья (собственное время);
  - горячие функции (поиск и освобождение строк, сборка путей URL, поиск соответствий протоколам Swift, блокировки
    dyld, создание Metal‑устройства, загрузка библиотек): сколько отсчётов на каком потоке и ближайшие вызывающие.
«Sort by top of stack» у `sample` складывает все потоки, поэтому по нему не видно, главный ли это поток и кто вызвал.
"""
import os
import re
import sys

HOT = [
    ('поиск строк', re.compile(r'CFStringFind')),
    ('освобождение строк', re.compile(r'__CFStringDeallocate')),
    ('пути URL', re.compile(r'_SwiftURL\.append|URLByAppending|appendingPathComponent')),
    ('строки Swift↔Foundation', re.compile(r'sharedUTF8')),
    ('соответствия протоколам', re.compile(r'swift_conformsToProtocol')),
    ('ожидание блокировки', re.compile(r'_os_unfair_lock_lock_slow|__ulock_wait')),
    ('Metal‑устройство', re.compile(r'MTLCreateSystemDefaultDevice')),
    ('загрузка библиотек', re.compile(r'dlopen_from|dlopen_internal')),
]
APP = re.compile(r'Markaryan')
SKIP_APP = re.compile(r'\$main|__debug_main_executable_dylib_entry_point|^main$')
LINE = re.compile(r'^(\s*[+!:| ]*?)(\d+) (.*)$')
FRAME = re.compile(r'^(.*?)\s+\(in ([^)]+)\)(.*)$')


class Node:
    __slots__ = ('col', 'count', 'fn', 'lib', 'src', 'parent', 'kids')

    def __init__(self, col, count, fn, lib, src, parent):
        self.col, self.count, self.fn, self.lib, self.src, self.parent = col, count, fn, lib, src, parent
        self.kids = []

    def self_count(self):
        return self.count - sum(k.count for k in self.kids)

    def label(self):
        src = f' {self.src}' if self.src else ''
        return f'{self.fn[:110]}{src}'


def parse(path):
    """Потоки: [(имя, корень)] из раздела «Call graph»."""
    with open(path, encoding='utf-8', errors='replace') as f:
        text = f.read().splitlines()
    try:
        start = next(i for i, l in enumerate(text) if l.startswith('Call graph:'))
    except StopIteration:
        return []
    threads, stack = [], []
    for line in text[start + 1:]:
        if not line.strip() or line.startswith('Total number in stack') or line.startswith('Sort by top'):
            break
        m = LINE.match(line)
        if not m:
            continue
        col, count, rest = len(m.group(1)), int(m.group(2)), m.group(3)
        if col <= 4 and 'Thread_' in rest:
            name = re.sub(r'\s+', ' ', rest).strip()
            root = Node(col, count, name, '', '', None)
            threads.append((name, root))
            stack = [root]
            continue
        if not stack:
            continue
        fm = FRAME.match(rest)
        fn, lib, tail = (fm.group(1), fm.group(2), fm.group(3)) if fm else (rest, '', '')
        src = ''
        sm = re.search(r'\]\s+(\S+\.swift:\d+)', tail)
        if sm:
            src = sm.group(1)
        while stack and stack[-1].col >= col:
            stack.pop()
        if not stack:
            continue
        node = Node(col, count, fn.strip(), lib, src, stack[-1])
        stack[-1].kids.append(node)
        stack.append(node)
    return threads


def walk(node):
    todo = [node]
    while todo:
        n = todo.pop()
        yield n
        todo.extend(n.kids)


def ancestors(node):
    p = node.parent
    while p is not None and p.parent is not None:
        yield p
        p = p.parent


def short_thread(name):
    if 'main-thread' in name or 'Main Thread' in name:
        return 'главный'
    m = re.search(r'DispatchQueue_\d+: ([^ ]+)', name)
    if m:
        return m.group(1)
    m = re.search(r'Thread_\d+: (.+)', name)
    return m.group(1)[:40] if m else name.split()[0]


def callers(node, limit=3):
    """Ближайшие осмысленные вызывающие: сначала кадры приложения, иначе ближайшие кадры не из libsystem/CF."""
    app = [a for a in ancestors(node) if APP.search(a.lib) and not SKIP_APP.search(a.fn)]
    if app:
        return [f'{a.label()} [приложение]' for a in app[:limit]]
    out = []
    for a in ancestors(node):
        if a.lib.startswith('libsystem') or a.lib in ('libdispatch.dylib', 'libobjc.A.dylib'):
            continue
        out.append(f'{a.fn[:90]} [{a.lib}]')
        if len(out) >= limit:
            break
    return out


def report(path):
    threads = parse(path)
    lines = [f'== {os.path.basename(path)}']
    if not threads:
        return lines + ['   (нет раздела Call graph)']
    main = next((r for n, r in threads if short_thread(n) == 'главный'), None)
    if main is not None:
        idle = sum(n.self_count() for n in walk(main)
                   if n.fn.startswith('mach_msg2_trap') and any('__CFRunLoopServiceMachPort' in a.fn for a in ancestors(n)))
        lines.append(f'   главный поток: {main.count} отсчётов, свободен (ждёт событий) {idle}, занят {main.count - idle}')
        best = {}
        for n in walk(main):
            if n is main or not APP.search(n.lib) or SKIP_APP.search(n.fn):
                continue
            key = n.label()
            best[key] = max(best.get(key, 0), n.count)
        top = sorted(best.items(), key=lambda x: -x[1])[:8]
        if top:
            lines.append('   приложение на главном (включительно):')
            lines += [f'     {c:6d}  {k}' for k, c in top if c >= 5]
        leaves = {}
        for n in walk(main):
            if n is main:
                continue
            s = n.self_count()
            if s <= 0 or n.fn.startswith('mach_msg2_trap'):
                continue
            key = f'{n.fn[:90]} [{n.lib}]'
            leaves[key] = leaves.get(key, 0) + s
        top = sorted(leaves.items(), key=lambda x: -x[1])[:6]
        if top:
            lines.append('   листья на главном (собственное время, без ожидания событий):')
            lines += [f'     {c:6d}  {k}' for k, c in top if c >= 5]
    for title, rx in HOT:
        per = {}
        heaviest = {}
        for name, root in threads:
            for n in walk(root):
                if n is root or not rx.search(n.fn):
                    continue
                if any(rx.search(a.fn) for a in ancestors(n)):
                    continue
                t = short_thread(name)
                per[t] = per.get(t, 0) + n.count
                if n.count > heaviest.get(t, (0, None))[0]:
                    heaviest[t] = (n.count, n)
        per = {t: c for t, c in per.items() if c >= 20}
        if not per:
            continue
        parts = ', '.join(f'{t} {c}' for t, c in sorted(per.items(), key=lambda x: -x[1])[:4])
        lines.append(f'   {title}: {parts}')
        for t, _ in sorted(per.items(), key=lambda x: -x[1])[:2]:
            c, n = heaviest[t]
            via = ' ← '.join(callers(n))
            if via:
                lines.append(f'     {t}: {via}')
    return lines


if __name__ == '__main__':
    for p in sys.argv[1:]:
        if os.path.exists(p):
            print('\n'.join(report(p)))
