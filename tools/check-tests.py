#!/usr/bin/env python3
"""Тесты приложения (Tests/run.sh) частями рядом: check-tests.py [потоков] [имя…]. Итог — по строке на блок, красное — подробно."""
import os, queue, re, shutil, subprocess, sys, tempfile, threading, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


# Долго считают или меряют время: собираем с -O, как в Tests/run.sh, остальное — без него, так сборка быстрее.
HEAVY = {'Scan', 'EdgeSnap', 'RoomModel', 'NikaEar', 'StudioStand', 'SpeechPlayer', 'VoiceSession', 'Search', 'ParcelSun', 'ShopCompare', 'Upgrade', 'RoomDaylight'}


def parse():
    """Блоки run.sh: общее начало до первой сборки, сами блоки, присваивания и готовые файлы, которыми пользуются соседи."""
    head, blocks, cur, depth, started = [], [], [], 0, False

    def finish():
        nonlocal cur
        text = '\n'.join(cur)
        if re.search(r'swiftc|Tests/', text) and not re.fullmatch(r'(\s*#[^\n]*\n?|\s*\n?)*', text):
            dirs = re.findall(r'Tests/([\w/]+?)/(?:main\.swift|run\.sh|server-cases|check\.py)', text)
            blocks.append((dirs[-1] if dirs else ('main' if 'Tests/main.swift' in text else '?'), text))
        cur = []

    for line in open(f'{ROOT}/Tests/run.sh', encoding='utf-8').read().split('\n'):
        if not started:
            if line.startswith(('swiftc', 'sh ')): started = True
            else: head.append(line); continue
        cur.append(line)
        if re.match(r'\s*if\b', line): depth += 1
        if re.match(r'\s*fi\b', line):
            depth -= 1
            if depth == 0: finish(); continue
        if depth == 0 and (re.match(r'\s*"\$OUT/[\w.-]+"', line) or re.match(r'\s*sh Tests/', line)): finish()
    if any(x.strip() and not x.startswith('#') for x in cur): blocks.append(('хвост', '\n'.join(cur)))
    assign = [l for _, b in blocks for l in b.split('\n') if re.match(r'^(\w+=|\. |for \w+ in .*done$)', l)]
    # Файлы, которые один блок готовит, а берут и соседи: их делаем в каждой папке заранее.
    ready = [l for _, b in blocks for l in b.split('\n') if re.match(r'^(sed|awk|mkdir) .*"\$OUT/|^\{ .*\} > "\$OUT/', l)]
    return '\n'.join(l for l in head if not l.startswith('#!') and 'cd "$(dirname' not in l), blocks, assign, ready


def main():
    jobs = int(sys.argv[1]) if len(sys.argv) > 1 else os.cpu_count()
    head, blocks, assign, ready = parse()
    if sys.argv[2:]: blocks = [b for b in blocks if b[0] in sys.argv[2:]]
    # Опечатка в имени — красное, а не «всё хорошо».
    todo, red, lock = queue.Queue(), [f'{n} (нет такого)' for n in sys.argv[2:] if n not in {b[0] for b in blocks}], threading.Lock()
    for b in blocks: todo.put(b)

    def work():
        out = tempfile.mkdtemp(prefix='check-')
        env = dict(os.environ, TMPDIR=out)
        subprocess.run(['bash', '-c', f'cd "{ROOT}"\n{head}\nset +e\n' + '\n'.join(assign + ready)], cwd=ROOT, env=env, capture_output=True)
        while True:
            try: name, body = todo.get_nowait()
            except queue.Empty: break
            fast = body if name in HEAVY else re.sub(r'(swiftc -swift-version 5) -O\b', r'\1 -Onone', body)
            script = f'cd "{ROOT}"\n{head}\n' + '\n'.join(a for a in assign if a not in fast) + '\n' + fast
            start = time.time()
            r = subprocess.run(['bash', '-c', script], cwd=ROOT, env=env, capture_output=True, text=True, errors='replace')
            text = (r.stdout + r.stderr).strip().split('\n')
            with lock:
                if r.returncode:
                    red.append(name)
                    print(f'КРАСНЫЙ {name} ({time.time() - start:.0f} с)')
                    print('\n'.join('   ' + x[:300] for x in ([y for y in text if re.search(r'error|✗|FAIL|не |ОШИБ', y)] or text)[-12:]))
                else: print(f'ок {name} ({time.time() - start:.0f} с)')
                sys.stdout.flush()
        shutil.rmtree(out, ignore_errors=True)

    threads = [threading.Thread(target=work) for _ in range(jobs)]
    [t.start() for t in threads]; [t.join() for t in threads]
    print(f'ТЕСТЫ: блоков {len(blocks)}, красных {len(red)}: {" ".join(sorted(red)) or "нет"}')
    return 1 if red else 0


if __name__ == '__main__': sys.exit(main())
