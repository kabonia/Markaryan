#!/usr/bin/env python3
"""pbxcheck.py <project.pbxproj> [--fix] — читает файл проекта так же строго, как Xcode (старый формат plist), и проверяет ссылки.
Код 0 — читается. Печатает строку и причину первой ошибки разбора, повторы номеров, ссылки в никуда. --fix — берёт в кавычки имена со знаками вроде «+»."""
import re,sys,collections
p=sys.argv[1]; s=open(p,encoding='utf-8').read()
if '--fix' in sys.argv:
    fixed=re.sub(r'(\b(?:path|name|productName) = )([^";{}()\n]*[^A-Za-z0-9_$/:.\-";{}()\n][^";{}()\n]*);',lambda m:m.group(1)+'"'+m.group(2).strip()+'";',s)
    if fixed!=s: open(p,'w',encoding='utf-8').write(fixed); print('взято в кавычки:',sum(a!=b for a,b in zip(s.split('\n'),fixed.split('\n'))),'строк'); s=fixed
i=0; n=len(s)
OK=re.compile(r'[A-Za-z0-9_$/:.\-]+'); dup=[]
def fail(m): print(f'{p}:{s.count(chr(10),0,i)+1}: {m}: {s[max(0,s.rfind(chr(10),0,i)+1):s.find(chr(10),i)][:160].strip()!r}'); sys.exit(1)
def ws():
    global i
    while i<n:
        c=s[i]
        if c in ' \t\r\n': i+=1
        elif s.startswith('/*',i):
            j=s.find('*/',i+2)
            if j<0: fail('не закрыт комментарий')
            i=j+2
        elif s.startswith('//',i): i=s.find('\n',i); i=n if i<0 else i
        else: return
def text():
    global i
    if s[i]=='"':
        j=i+1
        while j<n and s[j]!='"': j+=2 if s[j]=='\\' else 1
        if j>=n: fail('не закрыта кавычка')
        v=s[i+1:j]; i=j+1; return v
    m=OK.match(s,i)
    if not m: fail(f'недопустимый знак {s[i]!r} без кавычек')
    i=m.end(); return m.group()
def value():
    global i
    ws()
    if i>=n: fail('неожиданный конец')
    if s[i]=='{':
        i+=1; d={}
        while True:
            ws()
            if i>=n: fail('не закрыта {')
            if s[i]=='}': i+=1; return d
            k=text(); ws()
            if s[i:i+1]!='=': fail(f'после «{k}» нет «=»')
            i+=1; v=value(); ws()
            if s[i:i+1]!=';': fail(f'после значения «{k}» нет «;»')
            i+=1
            if k in d: dup.append((s.count('\n',0,i),k))
            d[k]=v
    if s[i]=='(':
        i+=1; a=[]
        while True:
            ws()
            if i>=n: fail('не закрыта (')
            if s[i]==')': i+=1; return a
            a.append(value()); ws()
            if s[i:i+1]==',': i+=1
            elif s[i:i+1]!=')': fail('в списке нет запятой')
    if s[i]=='<': fail('двоичные данные')
    return text()
root=value(); ws()
if i<n: fail('лишнее после конца')
O=root['objects']; bad=[f'повтор ключа {k} (строка {l})' for l,k in dup]
ids=set(O); names=collections.Counter()
for k,o in O.items():
    t=o.get('isa')
    if not re.fullmatch(r'[0-9A-Za-z]{20,24}',k): bad.append(f'странный номер: {k} ({t})')
    if t=='PBXBuildFile':
        r=o.get('fileRef') or o.get('productRef')
        if r not in ids: bad.append(f'PBXBuildFile {k} → нет {r}')
    for f in ('children','files','buildPhases','targets','buildConfigurations'):
        for r in o.get(f,[]) if isinstance(o.get(f),list) else []:
            if r not in ids: bad.append(f'{t} {k}.{f} → нет {r}')
        L=o.get(f) if isinstance(o.get(f),list) else []
        bad+= [f'{t} {k}.{f}: дважды {r}' for r,c in collections.Counter(L).items() if c>1]
print('\n'.join(bad[:40]) if bad else f'проект читается: объектов {len(O)}'); sys.exit(1 if bad else 0)
