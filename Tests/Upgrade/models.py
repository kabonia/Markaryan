#!/usr/bin/env python3
"""Сохраняемые типы из файлов с экранами — без самих экранов: models.py <папка с исходниками> Тип [Владелец.Тип +ЦеликомТип …] > Models.swift.
Берутся поля, случаи, init, encode(to:) и вложенные типы — ровно то, чем приложение читает и пишет свои файлы. «+» — тип как есть.
models.py --cases <папка> — таблица значений перечислений."""
import os, re, sys

TYPE = re.compile(r'(?m)^([ \t]*)((?:@\w+(?:\([^)\n]*\))?\s+)*(?:(?:public|private|fileprivate|final|indirect|nonisolated)\s+)*)(struct|class|enum|extension)\s+([\w.]+)([^{\n]*)\{')
KEEP = re.compile(r'^((?:@\w+(?:\([^)\n]*\))?\s+)*(?:(?:public|private|fileprivate|private\(set\)|internal|nonisolated|nonisolated\(unsafe\))\s+)*)(.*)$', re.S)


def blank(s):
    """Тот же текст без строк и комментариев: длина и переводы строк прежние, скобки внутри кавычек не мешают."""
    out, i, n = [], 0, len(s)
    token = re.compile(r'//|/\*|#*"""|#*"')
    while i < n:
        m = token.search(s, i)
        if not m: out.append(s[i:]); break
        out.append(s[i:m.start()])
        i, mark = m.start(), m[0]
        if mark == '//': j = s.find('\n', i)
        elif mark == '/*': j = s.find('*/', i) + 2 or n
        elif mark.endswith('"""') or mark.startswith('#'):
            end = mark.lstrip('#') + '#' * mark.count('#')
            j = s.find(end, m.end()); j = n if j < 0 else j + len(end)
        else:
            j, depth = i + 1, 0
            while j < n and s[j] != '\n' and (depth or s[j] != '"'):
                if s[j] == '\\': depth += s[j + 1] == '('; j += 2; continue
                if depth: depth += (s[j] == '(') - (s[j] == ')')
                j += 1
            j += 1
        if j <= i: j = n
        out.append(re.sub(r'[^\n]', ' ', s[i:j])); i = j
    return ''.join(out)


def close(b, start):
    depth = 0
    for i in range(start, len(b)):
        if b[i] == '{': depth += 1
        elif b[i] == '}':
            depth -= 1
            if depth == 0: return i
    raise SystemExit('не закрыта скобка')


def members(raw, b):
    """Члены типа целиком: (как в файле, без строк и комментариев)."""
    out, depth, start = [], 0, 0
    for i, ch in enumerate(b + '\n'):
        if ch in '{([': depth += 1
        elif ch in '})]': depth -= 1
        if ch in '\n;' and depth == 0:
            text, bare = raw[start:i], b[start:i]
            if bare.strip():
                # «где условие» и продолжение через точку или оператор — тот же член
                if out and re.match(r'\s*(\.|\?|:|&&|\|\||\+|where\b)', bare): out[-1] = (out[-1][0] + '\n' + text, out[-1][1] + '\n' + bare)
                else: out.append((text, bare))
            start = i + 1
    return out


def stored(raw, b, kind, ind='    '):
    keep = []
    for text, bare in members(raw, b):
        head = KEEP.match(bare.strip())[2]
        clean = re.sub(r'(?m)^\s*//.*\n?', '', text).strip()
        if re.match(r'(indirect )?case\b', head): keep.append(clean)
        elif re.match(r'(convenience |required )?init\b|func encode\(to\b', head):
            if re.search(r'UIImage|CLLocation|simd|SIMD|\bUI[A-Z]', bare): continue
            keep.append(re.sub(r'^(private|fileprivate) ', '', clean))
        elif re.match(r'(struct|enum|class)\b', head):
            m = TYPE.match(bare.lstrip('\n')) or TYPE.search(bare)
            if m: keep.append(emit(text, bare, m, ind + '    '))
        elif re.match(r'static let\b', head) and re.search(r'=\s*("|-?\d|\[(?=\s*["\]:\d(])|true|false|\w+\(\)$)', text): keep.append(re.sub(r'^(private|fileprivate) ', '', clean))
        elif re.match(r'(var|let)\b', head):
            brace = bare.find('{')
            if brace >= 0 and '=' not in bare[:brace] and not re.search(r'\{\s*(didSet|willSet)', bare):      # вычисляемое: нужно только id
                if re.match(r'var id\b', head): keep.append(clean)
                continue
            if brace >= 0 and re.search(r'\{\s*(didSet|willSet)', bare): clean = clean[:clean.index('{')].rstrip()
            keep.append(re.sub(r'^(private\(set\)|private|fileprivate) ', '', clean))
    return ('\n' + ind).join(keep)


def emit(raw, b, m, ind='    '):
    start = m.end() - 1; end = close(b, start)
    kind, name, rest = m[3], m[4].split('.')[-1], raw[m.start(5):m.end(5)].strip()
    if kind == 'class': kind = 'final class'
    rest = re.sub(r',?\s*\b(ObservableObject|ActivityAttributes|LocalizedError|NSObject)\b', '', rest)
    body = stored(raw[start + 1:end], b[start + 1:end], kind, ind)
    return f'{kind} {name}{rest if rest.startswith((":", "<")) or not rest else " " + rest} {{\n{ind}{body}\n{ind[:-4]}}}'


def cases(root):
    """Перечисления с сырым значением: «Remark.Status» → [open, sent, …] — для заполнителя (Fill.swift)."""
    out = {}
    for folder, _, names in os.walk(root):
        for name in sorted(names):
            if not name.endswith('.swift'): continue
            text = open(os.path.join(folder, name), encoding='utf-8').read()
            b = blank(text)
            spans = [(m, m.start(), close(b, m.end() - 1)) for m in TYPE.finditer(b)]
            for m, start, end in spans:
                raw = re.match(r'\s*:\s*(String|Int)\b(?!.*CodingKey)', m[5])
                if m[3] != 'enum' or not raw: continue
                values, number = [], 0
                for member, bare in members(text[m.end():end], b[m.end():end]):
                    if not bare.strip().startswith('case '): continue
                    for part in re.split(r',(?=\s*`?\w+`?\s*(?:=|,|$))', re.sub(r'//.*', '', member.strip()[5:])):
                        one = re.match(r'\s*`?(\w+)`?\s*(?:=\s*(.+?))?\s*$', part, re.S)
                        if not one: continue
                        if raw[1] == 'String': values.append((one[2] or one[1]).strip().strip('"'))
                        else:
                            number = int(one[2]) if one[2] else number
                            values.append(str(number)); number += 1
                full = '.'.join([x[4] for x, a, z in spans if a < start and z > start] + [m[4]])
                if values and not any(c in v for v in values for c in '"\\'): out.setdefault(full, values)
    print('let enumCases: [String: [String]] = [')
    for name in sorted(out): print(f'    "{name}": [' + ', '.join(f'"{v}"' for v in out[name]) + '],')
    print(']')


def main(root, wanted):
    files = []
    for folder, _, names in os.walk(root):
        for name in sorted(names):
            if name.endswith('.swift'):
                text = open(os.path.join(folder, name), encoding='utf-8').read()
                if not any(re.search(r'\b' + w.lstrip('+').rpartition('.')[2] + r'\b', text) for w in wanted): continue
                b = blank(text)
                spans = [(m, m.start(), close(b, m.end() - 1)) for m in TYPE.finditer(b)]
                files.append((text, b, spans))
    out, found = [], set()
    for want in wanted:
        whole, want = want.startswith('+'), want.lstrip('+')
        owner, _, name = want.rpartition('.')
        for text, b, spans in files:
            for m, start, end in spans:
                if m[3] == 'extension':
                    if m[4] in (want, name) and (not owner or m[4] == want) and re.search(r'init\(from\b|func encode\(to\b', b[m.end():end]):
                        body = stored(text[m.end():end], b[m.end():end], 'extension')
                        out.append(f'extension {want} {{\n    {body}\n}}')
                    continue
                if m[4] != name: continue
                around = [x for x, a, z in spans if a < start and z > start]
                if (around[-1][4] if around else '') != owner: continue
                code = text[start:end + 1] if whole else emit(text, b, m)
                out.append(code if not owner else f'extension {owner} {{\n{code}\n}}')
                found.add(want)
    wanted = [w.lstrip('+') for w in wanted]
    missing = [w for w in wanted if w not in found]
    if missing: raise SystemExit('нет в исходниках: ' + ', '.join(missing))
    owners = sorted({w.rpartition('.')[0] for w in wanted if '.' in w} - set(wanted))
    print('import Foundation\n' + '\n'.join(f'enum {o} {{}}' for o in owners) + '\n' + '\n'.join(out))


if __name__ == '__main__': cases(sys.argv[2]) if sys.argv[1] == '--cases' else main(sys.argv[1], sys.argv[2:])
