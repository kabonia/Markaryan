"""Слова живой сцены → Markaryan/LiveStudio/strings.json: по этому списку приложение отдаёт сцене переводы."""
import json, os, re
H = os.path.dirname(os.path.abspath(__file__))
src = {n: open(os.path.join(H, 'src', n), encoding='utf-8').read() for n in ('main.js', 'nets.js', 'build.js', 'words.js')}
W = set()
for n in ('main.js', 'nets.js'):
    W |= set(re.findall(r"\b(?:t|tr)\('((?:[^'\\]|\\.)*)'", src[n]))
    W |= {m for a in re.findall(r"\bt\([^()]*\? '([^']+)' : '([^']+)'", src[n]) for m in a}
m, b, k = src['main.js'], src['build.js'], src['nets.js']
W |= {x[1] for x in re.findall(r"\['(plaster|slats|stone|brick|dark|oak|walnut|marble|tile|concrete)', '([^']+)'", m)}
W |= set(re.findall(r"\['([А-ЯЁ][^']*)', '[^']*'\]", re.search(r'const HINT = (.*)', src['words.js']).group(1)))
W |= set(re.findall(r"name:'([^']+)'", b)) | set(re.findall(r"HUT\('([^']+)'", b))
W |= {v for v in re.findall(r":'([^']*)'", re.search(r'MATN=\{(.*?)\}', b).group(1)) if v}
for a, u in re.findall(r"\['([^']+)','([^']+)',\d+\]", re.search(r'PRICE=\{(.*?)\};', b).group(1)):
    W |= {a, u}
W |= set(re.findall(r"n:'([^']+)',c:'#", k)) | set(re.findall(r"\['([А-ЯЁ][а-яё]+)',\['", k)) | {'Сосна', 'Берёза', 'Метр', 'Постройка'} - {'Метр'}
W = sorted(w for w in W if re.search('[А-Яа-яЁё]', w))
out = os.path.join(H, '../../Markaryan/LiveStudio/strings.json')
json.dump(W, open(out, 'w', encoding='utf-8'), ensure_ascii=False, indent=0)
print('слов', len(W))
