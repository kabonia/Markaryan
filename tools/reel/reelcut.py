#!/usr/bin/env python3
# reelcut.py запись.mov секунд ускорение готовый.mp4 — вырезать дубль между метками и ускорить; печатает сводку
import re, subprocess, sys
raw, sec, k, out = sys.argv[1], float(sys.argv[2]), float(sys.argv[3]), sys.argv[4]
# Время и цвет каждого кадра — одним проходом: список пакетов длиннее списка кадров, и метка съезжала бы на несколько кадров.
run = subprocess.run(['ffmpeg','-hide_banner','-nostats','-v','info','-i',raw,'-an','-fps_mode','passthrough','-vf','showinfo=checksum=0,scale=8:16:flags=area,format=rgb24','-f','rawvideo','-'],capture_output=True)
rgb = run.stdout
pts = [float(x) for x in re.findall(r'Parsed_showinfo.*? pts_time:\s*(-?[0-9.]+)', run.stderr.decode('utf-8','replace'))]
size = 8*16*3; n = min(len(pts), len(rgb)//size)
def mean(i):
    f = rgb[i*size:(i+1)*size]; return [sum(f[c::3])/(len(f)//3) for c in range(3)]
kind = []
for i in range(n):
    r,g,b = mean(i)
    kind.append('m' if r>170 and b>170 and g<110 else 'b' if b>170 and r<90 and g<90 else '.')
last = max((i for i,c in enumerate(kind) if c=='m'), default=-1)
start = last+1
stop = next((i for i in range(start,n) if kind[i]=='b'), n)
if start >= n: sys.exit('метки нет: '+''.join(kind)[:80])
t0 = pts[start]; t1 = pts[stop] if stop < n else pts[-1]
t1 = min(t1, t0+sec*k)
use = pts[start:stop]
gaps = sorted(b-a for a,b in zip(use,use[1:])) or [0]
print(f"{out}\tметка {'есть' if last>=0 else 'НЕТ'}\tкадров {len(use)}\tсекунд {(t1-t0)/k:.2f}\tсамая долгая пауза {gaps[-1]/k*1000:.0f} мс\tмедиана {gaps[len(gaps)//2]/k*1000:.1f} мс")
tail = t1-use[-1]
bad = last < 0 or (t1-t0)/k < sec-0.15 or gaps[-1]/k > 0.15 or tail/k > 0.1 or stop >= n
if bad: print(f'  ПЛОХО: хвост без кадров {tail/k*1000:.0f} мс, конец {"есть" if stop<n else "не виден"}')
sys.stdout.flush()
subprocess.run(['ffmpeg','-v','error','-y','-i',raw,'-vf',f'trim=start={t0-0.0005}:end={t1-0.0005},setpts=(PTS-STARTPTS)/{k},fps=30:start_time=0','-c:v','libx264','-crf','13','-preset','medium','-g','30','-pix_fmt','yuv420p','-an',out],check=True)
sys.exit(3 if bad else 0)
