"""Сводка одного прохода UI‑теста (tools/qa-ui/tour.sh): summary.txt (шаги, CPU, память, вылеты) и speed.txt
(секунды на шаг, CPU, зависания главного потока, переходы и первый кадр изнутри приложения, простой на главной).

    python3 summarize.py <папка итогов>
"""
import glob
import os
import sys

out = sys.argv[1]


def lines(name):
    path = os.path.join(out, name)
    if not os.path.exists(path):
        return []
    with open(path, encoding='utf-8', errors='replace') as f:
        return f.read().splitlines()


steps = []
for line in lines('steps.tsv'):
    p = line.split('\t')
    if len(p) >= 2:
        steps.append((float(p[0]), p[1], p[2] if len(p) > 2 else '', p[3] if len(p) > 3 else ''))

cpu = []
for line in lines('cpu.tsv'):
    p = line.split()
    if len(p) >= 3 and p[1] != '-':
        main = float(p[4]) if len(p) >= 5 and p[4].replace('.', '', 1).isdigit() else 0.0
        cpu.append((int(p[0]), float(p[1]), int(p[2]), main))

crashes = [(os.path.getmtime(f), os.path.basename(f)) for f in glob.glob(os.path.join(out, 'crash-*'))]
samples = [os.path.basename(f) for f in glob.glob(os.path.join(out, 'sample-*'))]
rows = ['шаг\tсостояние\tпримечание\tCPU ср/макс %\tпамять МБ\tвылеты']
for i, (t, name, st, note) in enumerate(steps):
    t2 = steps[i + 1][0] if i + 1 < len(steps) else t + 15
    w = [c for c in cpu if t <= c[0] < t2]
    avg = sum(c[1] for c in w) / len(w) if w else 0
    mx = max((c[1] for c in w), default=0)
    mem = max((c[2] for c in w), default=0) / 1024
    cr = [n for (m, n) in crashes if t - 2 <= m < t2 + 2]
    rows.append(f"{name}\t{st}\t{note}\t{avg:.0f}/{mx:.0f}\t{mem:.0f}\t{' '.join(cr)}")
summary = '\n'.join(rows) + f"\n\nотчётов о вылетах: {len(crashes)}\nстеки при загрузке >85%: {' '.join(samples) or 'нет'}\n"
with open(os.path.join(out, 'summary.txt'), 'w', encoding='utf-8') as f:
    f.write(summary)
print(summary)

# Скорость: шаг → секунды (и за вычетом накладных расходов теста) → CPU приложения за время шага.
tim = []
for line in lines('timings.tsv'):
    p = line.split('\t')
    if len(p) >= 5:
        tim.append((float(p[0]), float(p[1]), p[2], float(p[3]), p[4]))
base = next((t[3] for t in tim if t[2].startswith('00-baseline')), 0.0)

perf = []
for line in lines('qa-perf.log'):
    p = line.split()
    if len(p) >= 3:
        try:
            perf.append((float(p[0]), p[1], p[2:]))
        except ValueError:
            pass
hangs = [(t, float(a[0])) for (t, k, a) in perf if k == 'hang']

rows = [f'шаг\tсекунды\tбез накладных (−{base:.2f})\tCPU ср/макс %\tитог\tзависания гл. потока: макс/сумма с']
for (a, b, name, sec, st) in tim:
    w = [c for c in cpu if int(a) <= c[0] <= int(b) + 1]
    avg = sum(c[1] for c in w) / len(w) if w else 0
    mx = max((c[1] for c in w), default=0)
    net = max(sec - base, 0) if not name.startswith('00-') else sec
    limit = 2.0 if 'launch' in name else 0.5
    verdict = 'TIMEOUT' if st != 'ok' else ('медленно' if net > limit else 'ок')
    # Ответ главного потока приходит после зависания: окно шага + 1 с.
    hw = [h for (t, h) in hangs if a <= t <= b + 1.0]
    rows.append(f"{name}\t{sec:.2f}\t{net:.2f}\t{avg:.0f}/{mx:.0f}\t{verdict}\t{max(hw, default=0):.2f}/{sum(hw):.2f}")

tabs = {'0': 'Дом', '1': 'Деньги', '2': 'Студия', '3': 'Работы', '4': 'Профиль', '5': 'Объекты'}
extra = ['', 'изнутри приложения:']
for (t, k, a) in perf:
    if k == 'launch':
        extra.append(f"первый кадр «{a[0]}»: {float(a[1]):.2f} с от старта процесса")
    if k == 'mark':
        extra.append(f"  этап {a[0]}: {float(a[1]):.2f} с от старта процесса")
    if k == 'step':
        nm = a[0]
        if nm.startswith('tab_'):
            nm = 'вкладка ' + tabs.get(nm[4:], nm[4:])
        extra.append(f"переход {nm}: главный поток {float(a[1]) * 1000:.0f} мс")
    if k == 'idle':
        extra.append(f"до простоя {a[0]}: главный поток {float(a[1]) * 1000:.0f} мс")
extra.append(f"зависаний >100 мс: {len(hangs)}, сумма {sum(h for _, h in hangs):.2f} с, "
             f"макс {max((h for _, h in hangs), default=0):.2f} с")
# Простой на главной: CPU между отметками 13-idle-start и 13-idle-20s (20 с без касаний, через 40 с после запуска).
marks = {name: t for (t, name, st, note) in steps}
if '13-idle-start' in marks and '13-idle-20s' in marks:
    w = [c for c in cpu if marks['13-idle-start'] <= c[0] <= marks['13-idle-20s']]
    if w:
        tot = [c[1] for c in w]
        mn = [c[3] for c in w]
        extra.append(f"простой на главной 20 с (через 40 с после запуска): CPU приложения ср {sum(tot) / len(tot):.0f} %, "
                     f"макс {max(tot):.0f} %; главный поток ср {sum(mn) / len(mn):.0f} %, макс {max(mn):.0f} % ({len(w)} замеров)")
speed = '\n'.join(rows) + '\n' + '\n'.join(extra) + '\n'
with open(os.path.join(out, 'speed.txt'), 'w', encoding='utf-8') as f:
    f.write(speed)
print(speed)
