#!/usr/bin/env python3
"""Проверка типов приложения на Linux. Описание — README.md рядом."""
import argparse, collections, hashlib, os, re, shutil, subprocess, sys, tempfile, time
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
SWIFTC = os.environ.get('SWIFTC', 'swiftc')
KNOWN = os.path.join(HERE, 'known.txt')
BASE_IMPORTS = 'Swift _Concurrency _StringProcessing Foundation FoundationNetworking Dispatch'.split()
# Все они — пустые оболочки над одним модулем AppleKit.
FRAMEWORKS = '''SwiftUI UIKit SceneKit PhotosUI Combine AVFoundation CoreImage Photos ImageIO ARKit UniformTypeIdentifiers Metal
UserNotifications RealityKit QuickLook PDFKit ActivityKit StoreKit CryptoKit CoreLocation ModelIO WidgetKit MapKit AVKit os Speech
Security RoomPlan Network ContactsUI Contacts AppIntents Accelerate VisionKit Vision QuickLookThumbnailing QuartzCore MessageUI
ImagePlayground DeviceCheck CoreText CoreMotion CoreML CoreGraphics simd MetalKit CoreVideo CoreMedia SafariServices MediaPlayer'''.split()
SLOW = 'unable to type-check this expression in reasonable time'


# ---- Заглушки: короткая запись (stubs/*.txt) → .swiftinterface -------------------------------------------------------

TYPE = re.compile(r'^((?:@\S+(?:\([^)]*\))?\s+|final |indirect |nonisolated )*)(struct|class|enum|protocol|extension|actor)\s(?!(?:var|func|let|subscript)\b)')


class Stubs:
    def __init__(self):
        self.parent, self.inits = {}, {}

    @staticmethod
    def split(text):
        """Члены разделены «;» или переводом строки, скобки не режем."""
        out, depth, cur = [], 0, ''
        for ch in text:
            if ch in '([{': depth += 1
            elif ch in ')]}': depth -= 1
            if ch in ';\n' and depth == 0:
                out.append(cur); cur = ''
            else:
                cur += ch
        return [x.strip() for x in out + [cur] if x.strip()]

    @staticmethod
    def public(member):
        for word in ('override convenience ', 'override ', 'required '):
            if member.startswith(word): return word + 'public ' + member[len(word):]
        m = re.match(r'((?:@\w+(?:\([^)]*\))?\s+)*)(.*)', member, re.S)
        return m[1] + 'public ' + m[2]

    def ancestry(self, name):
        while name in self.parent:
            yield name
            name = self.parent[name]
        yield name

    def add_inits(self, head, members):
        """Унаследованные init в .swiftinterface надо перечислять явно — дописываем сами."""
        name = re.search(r'class (\w+)', head)[1]
        sup = (re.search(r'class [^:]*:\s*(\w+)', head) or [0, ''])[1]
        self.parent[name] = sup
        chain = list(self.ancestry(name))
        if chain[-1] != 'NSObject': return members
        inherited = ['init()'] if sup == 'NSObject' else self.inits.get(sup, [])
        own = [m for m in members if re.match(r'(@\w+ )*init[?(]', m)]
        needed = list(inherited) if not own else []
        if 'UIView' in chain[1:]:
            needed = [i for i in inherited if i not in own]
        members = members + [i for i in needed if i not in own]
        out = [('override ' + m) if m in inherited and 'coder' not in m else m for m in members]
        out = ['override ' + m if m.startswith('convenience ') and m[12:] in inherited else m for m in out]
        out = [m if 'init?(coder: NSCoder)' not in m or m.startswith('required') else 'required ' + m for m in out]
        self.inits[name] = [re.sub(r'^(override |required )', '', m) for m in out if re.match(r'(override |required )?init[?(]', m)]
        return out

    def member(self, m, kind, ind):
        pad = ' ' * ind
        t = TYPE.match(m)
        if m.startswith(('case ', 'indirect case', 'associatedtype')): return pad + m
        if t and '{' in m: return self.type(m, ind)
        return pad + (m if kind == 'protocol' else self.public(m))

    def type(self, text, ind=0):
        cut = text.index('{')
        head, inner, kind = text[:cut].rstrip(), text[cut + 1:text.rindex('}')], TYPE.match(text)[2]
        members = self.split(inner)
        is_open = kind == 'class' and 'final ' not in head
        if kind == 'class': members = self.add_inits(head, members)
        raw = re.search(r'enum \w+: (U?Int\d*)\b', head)
        if raw and 'rawValue' not in inner:
            members += [f'typealias RawValue = {raw[1]}', f'init?(rawValue: {raw[1]})', f'var rawValue: {raw[1]} {{ get }}']
        title = head if kind == 'extension' else re.sub(r'^((?:@\S+\s+)*)(.*)$', r'\1public \2', head, flags=re.S)
        if is_open: title = re.sub(r'public (nonisolated )?class', 'open class', title)
        body = '\n'.join(self.member(m, kind, ind + 2) for m in members)
        if is_open:
            body = re.sub(r'(?m)^(%s(?:@\w+ )*)public ((?:nonisolated )?(?:class )?(?:func|var))' % (' ' * (ind + 2)), r'\1open \2', body)
        return ' ' * ind + title + ' {\n' + body + '\n' + ' ' * ind + '}'

    def render(self, files):
        out = []
        for path in files:
            cur, depth = '', 0
            for line in open(path, encoding='utf-8').read().split('\n'):
                if not cur and (not line.strip() or line.startswith('//')): continue
                cur += line + '\n'
                depth += sum(line.count(c) for c in '({[') - sum(line.count(c) for c in ')}]')
                if depth == 0:
                    text = cur.strip()
                    out.append(self.type(text) if TYPE.match(text) and '{' in text else self.public(text))
                    cur = ''
            if cur: stop(f'{path}: не закрыта скобка в объявлении: {cur[:120]}')
        return '\n'.join(out)


def stop(message):
    """Проверка не состоялась — это не «чисто» и не «ошибки»."""
    print(message, file=sys.stderr); sys.exit(2)


def run(cmd, **kw):
    return subprocess.run(cmd, capture_output=True, text=True, errors='replace', **kw)


def compiler():
    try: info = run([SWIFTC, '--version'])
    except FileNotFoundError: stop(f'Нет компилятора «{SWIFTC}». Где взять — tools/typecheck/README.md; путь задаёт переменная SWIFTC.')
    version = next((l for l in info.stdout.split('\n') if 'Swift version' in l), '').strip()
    target = (re.search(r'Target: (\S+)', info.stdout + info.stderr) or [0, ''])[1]
    if 'linux' not in target: stop(f'Проверка рассчитана на Linux, а компилятор — для «{target}». На Mac собирайте в Xcode.')
    return version, target


def build_stubs(cache, version, target):
    files = sorted(os.path.join(HERE, 'stubs', f) for f in os.listdir(os.path.join(HERE, 'stubs')) if f.endswith('.txt'))
    digest = hashlib.sha256(version.encode() + b''.join(open(f, 'rb').read() for f in files + [os.path.abspath(__file__)])).hexdigest()[:16]
    ready = os.path.join(cache, 'stubs-' + digest)
    if os.path.isdir(ready): return ready
    tmp = tempfile.mkdtemp(prefix='stubs-', dir=cache)
    interface = os.path.join(tmp, 'AppleKit.swiftinterface')
    with open(interface, 'w', encoding='utf-8') as f:
        f.write(f'// swift-interface-format-version: 1.0\n// swift-compiler-version: {version}\n// swift-module-flags: -target {target} '
                '-enable-library-evolution -swift-version 5 -module-name AppleKit\n')
        f.write(''.join(f'@_exported import {i}\n' for i in BASE_IMPORTS) + Stubs().render(files) + '\n')
    r = run([SWIFTC, '-frontend', '-compile-module-from-interface', interface, '-o', os.path.join(tmp, 'AppleKit.swiftmodule'), '-module-name', 'AppleKit'])
    if r.returncode:
        text = open(interface, encoding='utf-8').read().split('\n')
        print('Заглушки не собрались (строка — в сгенерированном файле):')
        for n, message in re.findall(r'(?m)^\S+?swiftinterface:(\d+):\d+: error: (.*)$', r.stdout + r.stderr)[:20]:
            print(f'  {message}\n      {text[int(n) - 1].strip()[:160]}')
        shutil.rmtree(tmp); sys.exit(2)

    def shell(name):
        src = os.path.join(tmp, name + '.swift')
        with open(src, 'w') as f: f.write('@_exported import AppleKit\n')
        return run([SWIFTC, '-emit-module', '-parse-as-library', '-module-name', name, '-I', tmp, '-o', os.path.join(tmp, name + '.swiftmodule'), src])
    with ThreadPoolExecutor(os.cpu_count()) as pool:
        for r in pool.map(shell, FRAMEWORKS):
            if r.returncode: print(r.stderr[:500]); shutil.rmtree(tmp); sys.exit(2)
    try: os.rename(tmp, ready)
    except OSError: shutil.rmtree(tmp, ignore_errors=True)  # рядом успел другой запуск
    return ready


# ---- Код приложения --------------------------------------------------------------------------------------------------

def prepare(text):
    """То, чего нет в Swift для Linux (@objc, #selector, мост к NS/CF), убираем, номера строк не меняем."""
    text = re.sub(r'@objc(\([^)]*\))?[ \t]+', '', text)
    text = re.sub(r'#selector\(((?:[^()]|\([^()]*\))*)\)', 'Selector("x")', text)
    text = re.sub(r'\bdynamic (?=var|func)', '', text)
    text = re.sub(r'(?m)^(\s*#(?:if|elseif) .*)$', lambda m: m[1].replace('os(iOS)', 'true'), text)
    text = re.sub(r'@TaskLocal ', '', text)
    text = re.sub(r'(?m)^#Preview.*?^\}\n', lambda m: '\n' * m[0].count('\n'), text, flags=re.S)
    text = re.sub(r'(?m)^import (?:struct |class |func )?(\w+)\.\w+', r'import \1', text)
    text = re.sub(r'\bas (CF\w+|NS(?:String|Number|Array|Dictionary|Data|URL|Error|Date|Set|Value|AttributedString))\b', r'as! \1', text)
    text = re.sub(r'(?<=CFString\)) as String|(?<=\{ \$0) as String', ' as! String', text)
    if 'import StoreKit' in text: text = re.sub(r'(?<![\w.])(?:StoreKit\.)?Transaction\b(?!Id)', 'StoreKitTransaction', text)
    return 'import AppleKit; ' + text


def targets():
    """Файлы по целям — из проекта Xcode: виджеты берут часть файлов приложения."""
    project = open(os.path.join(ROOT, 'Markaryan.xcodeproj/project.pbxproj'), encoding='utf-8').read()
    phases = re.findall(r'isa = PBXSourcesBuildPhase;.*?files = \((.*?)\);', project, re.S)
    sets = [sorted(set(re.findall(r'/\* (\S+\.swift) in Sources', p))) for p in phases]
    app = max(sets, key=len)
    result = {'Markaryan': app}
    for files in sets:
        if files is not app and any(f.startswith('LiveActivity/') for f in files): result['LiveActivity'] = files
    listed = {f for files in sets for f in files}
    lost = [os.path.relpath(os.path.join(d, f), ROOT) for r in ('Markaryan', 'LiveActivity') for d, _, fs in os.walk(os.path.join(ROOT, r))
            for f in fs if f.endswith('.swift') and os.path.relpath(os.path.join(d, f), ROOT) not in listed]
    gone = [f for f in listed if not os.path.exists(os.path.join(ROOT, f))]
    return result, sorted(lost), sorted(gone)


def changed_files(base):
    git = lambda *a: run(['git', '-C', ROOT, '-c', 'core.quotepath=off', *a])
    fork = git('merge-base', 'HEAD', base)
    if fork.returncode: stop(f'Не нашёл «{base}» в git: {fork.stderr.strip()}')
    names = git('diff', '--name-only', fork.stdout.strip()).stdout + git('ls-files', '--others', '--exclude-standard').stdout
    changed = {f for f in names.split('\n') if f.endswith('.swift')}
    diff = git('diff', '-U0', fork.stdout.strip(), '--', '*.swift').stdout
    return changed, set(re.findall(r'(?m)^[+-].*?\b(?:func|var|let|case|struct|enum|class|protocol|typealias) +(\w{4,})', diff))


def check(target, files, primary, work, stubs, triple, jobs, debug, limit):
    order = sorted(primary, key=lambda f: -os.path.getsize(os.path.join(work, f)))
    parts = [[] for _ in range(min(jobs, len(order)))]
    weight = [0] * len(parts)
    for f in order:
        i = weight.index(min(weight)); parts[i].append(f); weight[i] += os.path.getsize(os.path.join(work, f))

    def one(part):
        chosen, args = set(part), []
        for f in files: args += ['-primary-file', f] if f in chosen else [f]
        cmd = [SWIFTC, '-frontend', '-typecheck', *args, '-parse-as-library', '-swift-version', '5', '-module-name', target, '-I', stubs,
               '-suppress-warnings', '-target', triple, f'-solver-expression-time-threshold={limit}'] + (['-D', 'DEBUG'] if debug else [])
        r = run(cmd, cwd=work)
        text = r.stdout + r.stderr
        found = set(re.findall(r'(?m)^((?:Markaryan|LiveActivity)/[^:\n]+):(\d+):(\d+): error: (.*)$', text))
        # Упал или остановлен без единой ошибки — это не «чисто».
        if r.returncode and (r.returncode < 0 or r.returncode > 1 or not found):
            raise RuntimeError(f'{target}: компилятор завершился с кодом {r.returncode}\n' + text[-1500:])
        return found
    with ThreadPoolExecutor(max(1, len(parts))) as pool:
        return set().union(*pool.map(one, parts))


def load_known():
    known = collections.Counter()
    if os.path.exists(KNOWN):
        for line in open(KNOWN, encoding='utf-8'):
            if line.strip() and not line.startswith('#'):
                n, target, path, message = line.rstrip('\n').split('\t', 3)
                known[target, path, message] = int(n)
    return known


def main():
    ap = argparse.ArgumentParser(prog='run.sh', description='Проверка типов приложения на Linux с заглушками Apple.')
    ap.add_argument('--changed', metavar='ВЕТКА', help='быстро: только файлы, изменённые против ветки, и те, что зовут изменённое')
    ap.add_argument('--release', action='store_true', help='без DEBUG, как в TestFlight')
    ap.add_argument('--all', action='store_true', help='показать и известные пробелы заглушек')
    ap.add_argument('--update-known', action='store_true', help='записать нынешние сообщения в known.txt (сначала прочитайте README)')
    ap.add_argument('--jobs', type=int, default=os.cpu_count(), help='сколько процессов (по умолчанию — по числу ядер)')
    opt = ap.parse_args()
    if opt.update_known and (opt.changed or opt.release): ap.error('--update-known — только с полным прогоном')
    started = time.time()
    version, triple = compiler()
    cache = os.path.join(os.environ.get('XDG_CACHE_HOME') or os.path.expanduser('~/.cache'), 'markaryan-typecheck')
    os.makedirs(cache, exist_ok=True)
    stubs = build_stubs(cache, version, triple)
    sets, lost, gone = targets()
    bad = [f'{f}: нет в проекте Xcode — в сборку не попадёт' for f in lost] + [f'{f}: есть в проекте Xcode, а файла нет' for f in gone]
    work = tempfile.mkdtemp(prefix='src-', dir=cache)
    found, checked = [], 0
    try:
        texts = {}
        for f in sorted({f for files in sets.values() for f in files} - set(gone)):
            texts[f] = open(os.path.join(ROOT, f), encoding='utf-8').read()
            os.makedirs(os.path.dirname(os.path.join(work, f)), exist_ok=True)
            with open(os.path.join(work, f), 'w', encoding='utf-8') as out: out.write(prepare(texts[f]))
        pick = None
        if opt.changed:
            changed, names = changed_files(opt.changed)
            word = re.compile(r'\w+')
            pick = {f for f, t in texts.items() if f in changed or names & set(word.findall(t))} if changed else set()
        for target, files in sets.items():
            files = [f for f in files if f in texts]
            primary = [f for f in files if pick is None or f in pick]
            checked += len(primary)
            if primary: found += [(target, *e) for e in check(target, files, primary, work, stubs, triple, opt.jobs, not opt.release, 15)]
    except RuntimeError as e:
        print(e); return 2
    finally:
        shutil.rmtree(work, ignore_errors=True)

    slow = [e for e in found if SLOW in e[4]]
    real = [e for e in found if SLOW not in e[4]]
    counts = collections.Counter((t, f, m) for t, f, _, _, m in found)
    if opt.update_known:
        with open(KNOWN, 'w', encoding='utf-8') as out:
            out.write('# Известные пробелы заглушек: сколько раз, цель, файл, сообщение. Пишет run.sh --update-known, руками не править.\n')
            out.writelines(f'{n}\t{t}\t{f}\t{m}\n' for (t, f, m), n in sorted(counts.items()))
        print(f'known.txt: {sum(counts.values())} сообщений'); return 0
    known = load_known()
    show = [e for e in real if opt.all or counts[e[0], e[1], e[4]] > known[e[0], e[1], e[4]]]
    for t, f, line, col, message in sorted(show, key=lambda e: (e[1], int(e[2]), int(e[3]), e[0])):
        if 'failed to produce diagnostic' in message: message += ' — ошибка внутри этого выражения или рядом, чаще всего опечатка в имени'
        print(f'{f}:{line}:{col}: {message}' + (' [виджеты]' if t == 'LiveActivity' else ''))
    for line in bad: print(line)
    # Зависит от машины, поэтому на код выхода не влияет.
    for f, line in sorted({(e[1], e[2]) for e in slow if opt.all or counts[e[0], e[1], e[4]] > known[e[0], e[1], e[4]]}):
        print(f'предупреждение: {f}:{line}: выражение разбирается слишком долго, Xcode может отказаться — разбейте его')
    new = [e for e in real if counts[e[0], e[1], e[4]] > known[e[0], e[1], e[4]]]
    print(f'{"Ошибки есть" if new or bad else "Чисто"}: файлов {checked}, {time.time() - started:.0f} с', file=sys.stderr)
    return 1 if new or bad else 0


if __name__ == '__main__':
    sys.exit(main())
