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
UserNotifications RealityKit QuickLook PDFKit ActivityKit StoreKit CryptoKit CoreLocation ModelIO WidgetKit MapKit AVKit AudioToolbox os Speech
Security RoomPlan Network ContactsUI Contacts AppIntents Accelerate VisionKit Vision QuickLookThumbnailing QuartzCore MessageUI
ImagePlayground DeviceCheck CoreText CoreMotion CoreML CoreGraphics simd MetalKit CoreVideo CoreMedia SafariServices MediaPlayer BackgroundTasks WebKit AuthenticationServices'''.split()
SLOW = 'unable to type-check this expression in reasonable time'
SLOW_LIMIT = 15          # секунд на выражение у нового компилятора
FRESH = (6, 4)           # с этой версии типы в длинных выражениях подбираются быстрее, чем в Xcode 26 (Swift 6.2)
RARE = 40                # имя встречается не больше чем в стольких файлах — значит, говорит само за себя
DEEP_GROUP = 1_000_000   # байт кода на один процесс при --deep: больше — дольше ждать повтора, если в группе ошибка типов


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
        optional = [m[9:] for m in members if m.startswith('optional ')] if kind == 'protocol' else []
        members = [m[9:] if m.startswith('optional ') else m for m in members]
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
        text = ' ' * ind + title + ' {\n' + body + '\n' + ' ' * ind + '}'
        if optional:  # как у Apple: метод делегата можно не писать — даём готовую реализацию
            text += '\nextension ' + re.search(r'protocol (\w+)', head)[1] + ' {\n' + '\n'.join('  ' + self.public(m) for m in optional) + '\n}'
        return text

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


def plugins():
    """Макросы Swift (@TaskLocal, @Observable) — библиотеки рядом с компилятором; сам frontend их не ищет."""
    host = os.path.join(os.path.dirname(os.path.dirname(os.path.realpath(shutil.which(SWIFTC) or SWIFTC))), 'lib/swift/host')
    return ['-in-process-plugin-server-path', os.path.join(host, 'libSwiftInProcPluginServer.so'), '-plugin-path', os.path.join(host, 'plugins')]


def compiler():
    try: info = run([SWIFTC, '--version'])
    except OSError: stop(f'Нет компилятора «{SWIFTC}». Где взять — tools/typecheck/README.md; путь задают переменные SWIFTC и, для --heavy, SWIFTC_OLD.')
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

def optional_call():
    """Вызов необязательного метода делегата: `d.renderer?(r, updateAtTime: t)`. У замыканий подписей аргументов не бывает —
    по подписи и узнаём; методы с одним параметром без подписи берём по именам из заглушек."""
    names = set()
    for f in os.listdir(os.path.join(HERE, 'stubs')):
        names.update(re.findall(r'optional func (\w+)\(_ \w+: [^,()]*\)', open(os.path.join(HERE, 'stubs', f), encoding='utf-8').read()))
    labelled = r'\?\((?:[^()\[\]\n]|\([^()\n]*\)|\[[^\[\]\n]*\])*?,\s*\w+:'
    return re.compile(rf'(\.\w+(?={labelled})|\.(?:{"|".join(sorted(names))})(?=\?\())\?')


OPTIONAL_CALL = optional_call()


def prepare(text):
    """То, чего нет в Swift для Linux (@objc, #selector, мост к NS/CF), убираем, номера строк не меняем."""
    text = re.sub(r'@objc(\([^)]*\))?[ \t]+', '', text)
    text = re.sub(r'#selector\([gs]etter:[^()]*\)', 'Selector("x")', text)
    text = re.sub(r'#selector\(((?:[^()]|\([^()]*\))*)\)', r'Selector(checking: \1)', text)
    text = re.sub(r'\bdynamic (?=var|func)', '', text)
    text = re.sub(r'(?m)^(\s*#(?:if|elseif) .*)$', lambda m: m[1].replace('os(iOS)', 'true'), text)
    text = OPTIONAL_CALL.sub(r'\1', text)
    # Предпросмотр — обычное построение вида: ошибка внутри него ломает и сборку в Xcode.
    text = text.replace('@Previewable ', '')
    text = re.sub(r'(?m)^#Preview(?:\([^\n]*\))? *\{', lambda m: f'@MainActor @ViewBuilder private func _preview{m.start()}() -> some View {{', text)
    text = re.sub(r'(?m)^import (?:struct |class |func )?(\w+)\.\w+', r'import \1', text)
    text = re.sub(r'\bas (CF\w+|CI\w+Option|NS(?:String|Number|Array|Dictionary|Data|URL|Error|Date|Set|Value|AttributedString))\b', r'as! \1', text)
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


def outer_names(rows, numbers):
    """Пары (имя, его тип): что изменили эти строки и видят другие файлы — без private и без переменных внутри тел.
    Поле структуры, init и case — это ещё и имя типа: у него стал другим init или полный switch."""
    names, above, open_ = set(), [], []  # above — строка, внутри которой стоит эта: ближайшая сверху с меньшим отступом
    for i, row in enumerate(rows):
        depth, plain = len(row) - len(row.lstrip()), row.strip() and not row.lstrip().startswith(('//', '#'))
        while plain and open_ and open_[-1][0] >= depth: open_.pop()
        above.append(next((j for d, j in reversed(open_) if d < depth), None))
        if plain: open_.append((depth, i))
    for n in numbers:
        while n + 1 < len(rows) and re.match(r'\s*@\w+(\([^)]*\))?\s*$', rows[n]): n += 1  # пометка с новой строки — к следующему объявлению
        while (up := above[n]) is not None and rows[up].count('(') > rows[up].count(')'): n = up  # параметр с новой строки — это всё ещё func
        row = rows[n].split('//')[0]
        owner = re.search(r'\b(?:struct|class|enum|extension|protocol|actor) +(?!(?:func|var|let|subscript)\b)([\w.]+)', rows[up]) if up is not None else None
        if up is not None and not owner: continue
        hidden, holder = re.search(r'\b(?:file)?private\b(?!\()', row), owner and owner[0].split()[0]
        owner = owner[1].split('.')[-1] if owner else ''
        inline = re.match(r'[^{]*\b(?:func|init|var|let)\b[^{]*\{', row)  # тело в той же строке — дальше имена местные
        for word, name in re.findall(r'\b(func|var|let|case|struct|enum|class(?! +(?:func|var)\b)|protocol|typealias|init)\b *(\w*)', row[:inline and inline.end()]):
            stored = holder == 'struct' and word in ('var', 'let') and 'static' not in row and not re.match(r'[^=]*\{', row)
            if owner and (stored or word in ('init', 'case')): names.add((owner, ''))
            if word == 'case': names.update((n, owner) for n in re.findall(r'(?:\bcase\b|,) *([a-z]\w*)', row))
            elif not hidden and (len(name) > 2 or word == 'func'): names.add((name, owner))
            if word in ('struct', 'enum', 'class', 'protocol'): holder, owner = word, name  # тип в одну строку — дальше его члены
    return {(n, o) for n, o in names if n not in ('', 'body', 'makeBody', 'makeUIView', 'updateUIView', 'makeCoordinator')}  # их зовёт только SwiftUI


def changed_files(base, exact=False):
    git = lambda *a: run(['git', '-C', ROOT, '-c', 'core.quotepath=off', '-c', 'diff.mnemonicPrefix=false', '-c', 'diff.noprefix=false', *a])
    fork = git('merge-base', 'HEAD', base)
    if fork.returncode: stop(f'Не нашёл «{base}» в git: {fork.stderr.strip()}')
    fork = fork.stdout.strip()
    names = git('diff', '--name-only', fork).stdout + git('ls-files', '--others', '--exclude-standard').stdout
    changed = {f for f in names.split('\n') if f.endswith('.swift')}
    diff = git('diff', '-U0', *(['--no-renames'] if exact else []), fork, '--', '*.swift').stdout
    if not exact:
        return changed, {(n, '') for n in re.findall(r'(?m)^[+-].*?\b(?:func|var|let|case|struct|enum|class|protocol|typealias) +(\w{4,})', diff)}
    names = set()
    for part in re.split(r'(?m)^diff --git ', diff)[1:]:
        path = (re.search(r'(?m)^(?:\+\+\+ b|--- a)/((?:Markaryan|LiveActivity)/.*)$', part) or [0, ''])[1]
        if not path: continue  # проверки на Python и Swift вне приложения
        here = os.path.join(ROOT, path)
        for sign, text in (('-', git('show', f'{fork}:{path}').stdout), ('+', open(here, encoding='utf-8').read() if os.path.exists(here) else '')):
            spans = re.findall(r'(?m)^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@', part)
            spans = [(int(s[0]), int(s[1] or 1)) if sign == '-' else (int(s[2]), int(s[3] or 1)) for s in spans]
            names |= outer_names(text.split('\n'), [n - 1 for start, count in spans for n in range(start, start + count)])
    return changed, names


def touched(texts, names):
    """Файлы, где встречаются эти имена. Частое имя (title, kind) само ничего не значит — в файле должен быть назван и его тип."""
    words = {f: set(re.findall(r'\w+', t)) for f, t in texts.items()}
    often = collections.Counter(w for s in words.values() for w in s)
    return {f for f, s in words.items() if any(n in s and (not owner or owner in s or often[n] <= RARE) for n, owner in names)}


def merge(results):
    """Пары (ошибки, файлы не до конца) — в одну."""
    results = list(results)
    return set().union(*(r[0] for r in results)), set().union(*(r[1] for r in results))


class Compiler:
    """Проверка группы файлов одним процессом: только типы или до SIL — стадии, где Xcode находит ошибки уже после типов
    (замыкание параметра сохранили, переменная не заполнена, нет return, наложение доступа)."""

    def __init__(self, work, stubs, triple, debug, old, heavy):
        # Предел старого компилятора — число попыток, а не время: от машины не зависит, отказ будет и в Xcode.
        limit = '-solver-scope-threshold=1000000' if old else f'-solver-expression-time-threshold={SLOW_LIMIT}'
        slow = '-suppress-warnings' if heavy is None else f'-warn-long-expression-type-checking={round(heavy * 1000)}'
        self.work, self.long = work, collections.Counter()  # (файл, строка) → миллисекунды
        self.tail = ['-parse-as-library', '-swift-version', '5', '-I', stubs, '-target', triple, limit, slow, *plugins()] + (['-D', 'DEBUG'] if debug else [])

    def size(self, f): return os.path.getsize(os.path.join(self.work, f))

    def split(self, primary, count):
        """Группы, равные по объёму кода."""
        parts = [[] for _ in range(max(1, min(count, len(primary))))]
        weight = [0] * len(parts)
        for f in sorted(primary, key=lambda f: -self.size(f)):
            i = weight.index(min(weight)); parts[i].append(f); weight[i] += self.size(f)
        return parts

    def run(self, target, files, part, deep=False):
        chosen, args = set(part), []
        for f in files: args += ['-primary-file', f] if f in chosen else [f]
        stage = ['-emit-sil', '-Onone'] + ['-o', '/dev/null'] * len(chosen) if deep else ['-typecheck']
        r = run([SWIFTC, '-frontend', *stage, *args, '-module-name', target, *self.tail], cwd=self.work)
        text = r.stdout + r.stderr
        found = set(re.findall(r'(?m)^((?:Markaryan|LiveActivity)/[^:\n]+):(\d+):(\d+): error: (.*)$', text))
        for f, line, ms in re.findall(r'(?m)^((?:Markaryan|LiveActivity)/[^:\n]+):(\d+):\d+: warning: expression took (\d+)ms', text):
            self.long[f, int(line)] = max(self.long[f, int(line)], int(ms))
        # Упал или остановлен без единой ошибки — это не «чисто».
        if r.returncode and (r.returncode < 0 or r.returncode > 1 or not found):
            raise RuntimeError(f'{target}: компилятор завершился с кодом {r.returncode}\n' + text[-1500:])
        return found

    def deep(self, target, files, part):
        """Ошибка типов хотя бы в одном файле группы — и SIL не наступает для всех. Такие файлы откладываем, остальные
        собираем заново. Возвращает ошибки и файлы, не дошедшие до конца."""
        try: found = self.run(target, files, part, deep=True)
        except RuntimeError:
            if len(part) == 1: raise
            return merge(self.deep(target, files, half) for half in self.split(part, 2))  # ищем файл, на котором он падает
        if not found: return found, set()
        suspects = sorted({f for f, *_ in found})
        types = self.run(target, files, suspects)
        broken = {f for f, *_ in types}
        if not broken: return found, set()
        rest = [f for f in part if f not in broken]
        if not rest or len(rest) == len(part): return types, set(part)  # ошибка в чужом файле, от которого зависит вся группа
        more, short = self.deep(target, files, rest)
        return types | more, short | (broken & set(part))


def check(compiler, target, files, primary, jobs, deep):
    count = max(jobs, sum(map(compiler.size, primary)) // DEEP_GROUP + 1) if deep else jobs
    with ThreadPoolExecutor(jobs) as pool:
        return merge(pool.map(lambda part: compiler.deep(target, files, part) if deep else (compiler.run(target, files, part), set()),
                              compiler.split(primary, count)))


def load_known():
    known = collections.Counter()
    if os.path.exists(KNOWN):
        for line in open(KNOWN, encoding='utf-8'):
            if line.strip() and not line.startswith('#'):
                n, target, path, message = line.rstrip('\n').split('\t', 3)
                known[target, path, message] = int(n)
    return known


def main():
    global ROOT, SWIFTC
    ap = argparse.ArgumentParser(prog='run.sh', description='Проверка типов приложения на Linux с заглушками Apple.')
    ap.add_argument('--changed', metavar='ВЕТКА', help='быстро: только файлы, изменённые против ветки, и те, что зовут изменённое')
    ap.add_argument('--deep', action='store_true', help='до SIL: и те ошибки, которые Xcode находит уже после типов (дольше обычной проверки)')
    ap.add_argument('--heavy', metavar='СЕКУНД', type=float, nargs='?', const=2.0,
                    help='старым компилятором, как в Xcode 26: выражение ему не по силам — ошибка, дольше СЕКУНД (по умолчанию 2) — предупреждение')
    ap.add_argument('--old', metavar='ПУТЬ', default=os.environ.get('SWIFTC_OLD'), help='старый swiftc для --heavy; иначе — переменная SWIFTC_OLD')
    ap.add_argument('--release', action='store_true', help='без DEBUG, как в TestFlight')
    ap.add_argument('--root', metavar='ПАПКА', default=ROOT, help='проверить другую копию репозитория (заглушки и known.txt — отсюда)')
    ap.add_argument('--all', action='store_true', help='показать и известные пробелы заглушек')
    ap.add_argument('--update-known', action='store_true', help='записать нынешние сообщения в known.txt (сначала прочитайте README)')
    ap.add_argument('--jobs', type=int, default=os.cpu_count(), help='сколько процессов (по умолчанию — по числу ядер)')
    opt = ap.parse_args()
    ROOT, heavy = os.path.abspath(opt.root), opt.heavy is not None
    if opt.update_known and (opt.changed or opt.release or opt.deep or heavy): ap.error('--update-known — только с полным обычным прогоном')
    if heavy:
        SWIFTC = opt.old or stop('Для --heavy нужен старый компилятор: переменная SWIFTC_OLD или ключ --old. Где взять — tools/typecheck/README.md.')
    started = time.time()
    version, triple = compiler()
    number = (re.search(r'Swift version (\d+(?:\.\d+)+)', version) or [0, '0'])[1]
    old = tuple(map(int, number.split('.'))) < FRESH
    if heavy and not old: stop(f'Для --heavy нужен компилятор старше {FRESH[0]}.{FRESH[1]}, а это Swift {number}: ему эти выражения по силам.')
    cache = os.path.join(os.environ.get('XDG_CACHE_HOME') or os.path.expanduser('~/.cache'), 'markaryan-typecheck')
    os.makedirs(cache, exist_ok=True)
    stubs = build_stubs(cache, version, triple)
    sets, lost, gone = targets()
    bad = [f'{f}: нет в проекте Xcode — в сборку не попадёт' for f in lost] + [f'{f}: есть в проекте Xcode, а файла нет' for f in gone]
    work = tempfile.mkdtemp(prefix='src-', dir=cache)
    found, short, checked = [], set(), 0
    try:
        texts = {}
        for f in sorted({f for files in sets.values() for f in files} - set(gone)):
            texts[f] = open(os.path.join(ROOT, f), encoding='utf-8').read()
            os.makedirs(os.path.dirname(os.path.join(work, f)), exist_ok=True)
            with open(os.path.join(work, f), 'w', encoding='utf-8') as out: out.write(prepare(texts[f]))
        pick = None
        if opt.changed:
            changed, names = changed_files(opt.changed, exact=opt.deep or heavy)  # долгим проверкам лишние файлы дороги
            pick = changed | touched(texts, names) if changed else set()
        swift = Compiler(work, stubs, triple, not opt.release, old, opt.heavy)
        for target, files in sets.items():
            files = [f for f in files if f in texts]
            primary = [f for f in files if pick is None or f in pick]
            checked += len(primary)
            if not primary: continue
            errors, unfinished = check(swift, target, files, primary, opt.jobs, opt.deep)
            found += [(target, *e) for e in errors]
            short |= unfinished
    except RuntimeError as e:
        print(e); return 2
    finally:
        shutil.rmtree(work, ignore_errors=True)

    slow = [e for e in found if SLOW in e[4] and not old]
    real = [e for e in found if e not in slow]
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
    for (f, line), ms in swift.long.most_common():
        print(f'предупреждение: {f}:{line}: выражение разбирается {ms / 1000:.1f} с, Xcode может отказаться — разбейте его')
    if short: print(f'до конца не проверены ({len(short)}), сначала — ошибки типов: ' + ', '.join(sorted(short)))
    new = [e for e in real if counts[e[0], e[1], e[4]] > known[e[0], e[1], e[4]]]
    how = (', до SIL' if opt.deep else '') + (f', Swift {number}' if heavy else '')
    print(f'{"Ошибки есть" if new or bad else "Чисто"}: файлов {checked}{how}, {time.time() - started:.0f} с', file=sys.stderr)
    return 1 if new or bad else 0


if __name__ == '__main__':
    sys.exit(main())
