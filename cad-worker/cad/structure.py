"""Навесы и фермы: параметры → стержни (стойки, пояса, решётка, прогоны) → список раскроя с раскладкой по хлыстам.

Чистый Python без FreeCAD: геометрию и раскрой можно проверять отдельно. FreeCAD строит по стержням тела для IFC/STEP
(cad/run.py). Формы — по SurfaceShapes «Новых функций»: свод (vault: пролёт, подъём, длина), двускатный (gable), односкатный
(shed), плоский (flat). Метры на входе, миллиметры в раскрое. ИИ не используется.

structure.json, версия 1:
{ "version": 1, "type": "canopy", "name": "…",
  "shape": "vault|gable|shed|flat", "span": 6, "length": 9, "height": 2.5, "rise": 1.2,
  "frameSpacing": 3, "trussDepth": 0.3, "panels": 8, "purlinEvery": 1, "stock": 6.0,
  "profiles": { "post": "80x80x3", "chord": "40x40x2", "web": "25x25x2", "purlin": "40x20x2" } }
"""
import math

STRUCTURE_VERSIONS = (1,)
SHAPES = ("vault", "gable", "shed", "flat")
DEFAULT_PROFILES = {"post": "80x80x3", "chord": "40x40x2", "web": "25x25x2", "purlin": "40x20x2"}
STEEL_DENSITY = 7850.0  # кг/м³
SAW_KERF = 0.003        # м — пропил


class StructureError(ValueError):
    pass


def profile_size(text):
    """«80x80x3» → (ширина, высота, стенка) в метрах — профильная труба."""
    try:
        b, h, t = (float(v.replace(",", ".")) / 1000 for v in str(text).lower().replace("х", "x").split("x"))
    except ValueError:
        raise StructureError(f"Профиль «{text}» не читается: нужно «ширина x высота x стенка», мм")
    if not (0.01 <= b <= 0.5 and 0.01 <= h <= 0.5 and 0.0008 <= t < min(b, h) / 2):
        raise StructureError(f"Профиль «{text}» вне разумных размеров")
    return b, h, t


def kg_per_m(text):
    b, h, t = profile_size(text)
    return (b * h - (b - 2 * t) * (h - 2 * t)) * STEEL_DENSITY


def clean(spec):
    if spec.get("version") not in STRUCTURE_VERSIONS:
        raise StructureError("версия описания навеса не поддерживается")
    shape = spec.get("shape", "gable")
    if shape not in SHAPES:
        raise StructureError(f"форма «{shape}» пока не поддерживается")

    def num(key, default, low, high):
        try:
            value = float(spec.get(key, default))
        except (TypeError, ValueError):
            raise StructureError(f"{key}: нужно число")
        if not (low <= value <= high):
            raise StructureError(f"{key} = {value} вне пределов {low}–{high} м")
        return value

    def whole(key, default):
        value = spec.get(key, default)
        if isinstance(value, bool) or not isinstance(value, (int, float)) or int(value) != value:
            raise StructureError(f"{key}: нужно целое число")
        return int(value)

    if not isinstance(spec.get("profiles") or {}, dict):
        raise StructureError("профили не читаются")
    s = {
        "shape": shape,
        "span": num("span", 6, 1, 30),
        "length": num("length", 9, 1, 100),
        "height": num("height", 2.5, 1.8, 12),
        "rise": num("rise", 1.0, 0, 8),
        "frameSpacing": num("frameSpacing", 3, 0.5, 12),
        "trussDepth": num("trussDepth", 0.3, 0.1, 3),
        "panels": whole("panels", 8),
        "purlinEvery": whole("purlinEvery", 1),
        "stock": num("stock", 6.0, 1, 12.5),
        "profiles": {**DEFAULT_PROFILES, **(spec.get("profiles") or {})},
        "name": str(spec.get("name") or "Навес")[:120],
    }
    if s["shape"] == "flat":
        s["rise"] = 0.0
    if s["shape"] == "vault" and not (0.05 <= s["rise"] <= s["span"] / 2):
        raise StructureError("подъём свода должен быть от 5 см до половины пролёта")
    # Вырожденные навесы — правило общее с сервером (server/src/cad.js), проверки дословно те же.
    if s["shape"] in ("gable", "shed") and not (s["rise"] >= 0.1):
        raise StructureError("подъём ската — не меньше 10 см")
    if not (s["trussDepth"] <= s["height"] - 0.5):
        raise StructureError("высота фермы должна быть меньше высоты стоек хотя бы на 0,5 м")
    if not (2 <= s["panels"] <= 60) or s["panels"] % 2:
        raise StructureError("число панелей фермы — чётное, от 2 до 60")
    if not (1 <= s["purlinEvery"] <= s["panels"]):
        raise StructureError("шаг прогонов — от 1 до числа панелей")
    for role, text in s["profiles"].items():
        profile_size(text)
    return s


def top_z(s, y):
    """Отметка верхнего пояса над верхом стоек на расстоянии y от левого края пролёта."""
    span, rise = s["span"], s["rise"]
    if s["shape"] == "vault":
        r = (span ** 2 / 4 + rise ** 2) / (2 * rise)
        return math.sqrt(max(r * r - (y - span / 2) ** 2, 0)) - (r - rise)
    if s["shape"] == "gable":
        return rise * (1 - abs(2 * y / span - 1))
    if s["shape"] == "shed":
        return rise * y / span
    return 0.0


def bottom_z(s, y):
    """Нижний пояс: у свода — параллельно верхнему (арочная ферма), у остальных — по верху стоек (у плоской — ниже на высоту фермы)."""
    if s["shape"] == "vault":
        return top_z(s, y) - s["trussDepth"] * min(1.0, 4 * min(y, s["span"] - y) / s["span"] + 0.25)
    if s["shape"] == "flat":
        return -s["trussDepth"]
    return 0.0


def frames_x(s):
    n = max(1, math.ceil(s["length"] / s["frameSpacing"] - 1e-9))
    return [s["length"] * i / n for i in range(n + 1)]


def members(spec):
    """Стержни: dict(role, profile, a, b) — концы (x, y, z) в метрах; x вдоль навеса, y поперёк, z вверх от земли.
    У гнутых поясов свода — ещё bentRadius (длина по дуге = сумма звеньев)."""
    s = clean(spec)
    H, span, panels = s["height"], s["span"], s["panels"]
    out = []
    ys = [span * i / panels for i in range(panels + 1)]
    for x in frames_x(s):
        # Стойки по краям пролёта (у плоской фермы стойка доходит до нижнего пояса).
        for y in (0.0, span):
            out.append({"role": "post", "profile": s["profiles"]["post"], "a": (x, y, 0.0), "b": (x, y, H + min(0.0, bottom_z(s, y)))})
        top = [(x, y, H + top_z(s, y)) for y in ys]
        bot = [(x, y, H + bottom_z(s, y)) for y in ys]
        for chord, nodes in (("top", top), ("bottom", bot)):
            if s["shape"] == "vault" or chord == "top" and s["shape"] == "gable":
                # Свод — один гнутый пояс; двускатный верх — два ската.
                halves = [nodes] if s["shape"] == "vault" else [nodes[: panels // 2 + 1], nodes[panels // 2:]]
                for half, part in enumerate(halves):
                    for a, b in zip(part, part[1:]):
                        out.append({"role": "chord", "profile": s["profiles"]["chord"], "a": a, "b": b, "piece": f"{chord}-{half}-{x}",
                                    "curve": chord if s["shape"] == "vault" else None})
            else:
                out.append({"role": "chord", "profile": s["profiles"]["chord"], "a": nodes[0], "b": nodes[-1], "piece": f"{chord}-{x}"})
        # Решётка: стойки и раскосы между поясами (где пояса расходятся больше чем на 5 см).
        for i in range(panels + 1):
            if top[i][2] - bot[i][2] > 0.05:
                out.append({"role": "web", "profile": s["profiles"]["web"], "a": bot[i], "b": top[i]})
            if i < panels:
                a, b = (bot[i], top[i + 1]) if i < panels // 2 else (top[i], bot[i + 1])
                if math.dist(a, b) > 0.05 and abs(a[2] - b[2]) > 0.02:
                    out.append({"role": "web", "profile": s["profiles"]["web"], "a": a, "b": b})
    # Прогоны вдоль навеса по узлам верхнего пояса.
    xs = frames_x(s)
    rows = sorted(set(range(0, panels + 1, s["purlinEvery"])) | {panels})  # крайний свес — всегда с прогоном
    for i in rows:
        y = ys[i]
        z = H + top_z(s, y) + profile_size(s["profiles"]["chord"])[1]
        out.append({"role": "purlin", "profile": s["profiles"]["purlin"], "a": (xs[0], y, z), "b": (xs[-1], y, z)})
    return s, out


ROLE_TITLES = {"post": "Стойка", "chord": "Пояс фермы", "web": "Решётка фермы", "purlin": "Прогон"}
ROLE_MARKS = {"post": "Ст", "chord": "Пс", "web": "Р", "purlin": "Пр"}


def curve_length(s, chord, samples=2000):
    """Длина пояса свода по кривой от пяты до пяты."""
    f = top_z if chord == "top" else bottom_z
    ys = [s["span"] * i / samples for i in range(samples + 1)]
    return sum(math.hypot(b - a, f(s, b) - f(s, a)) for a, b in zip(ys, ys[1:]))


def cutting_list(spec):
    """Раскрой: позиции (марка, профиль, длина мм, штук, гнутый ли), раскладка по хлыстам, итоги по профилям (м, кг, отход)."""
    s, rods = members(spec)
    # Гнутый пояс свода и скат собираются в одну деталь: длина — сумма звеньев.
    # Гнутый пояс свода режут по длине дуги (плотная выборка кривой), а не по сумме хорд между узлами фермы.
    pieces = {}
    for rod in rods:
        key = rod.get("piece") or id(rod)
        p = pieces.setdefault(key, {"role": rod["role"], "profile": rod["profile"], "length": 0.0, "segments": 0, "curve": rod.get("curve")})
        p["length"] += math.dist(rod["a"], rod["b"])
        p["segments"] += 1
    for p in pieces.values():
        if p["curve"]:
            p["length"] = curve_length(s, p["curve"])
    bent = s["shape"] == "vault"
    groups = {}
    for p in pieces.values():
        mm = round(p["length"] * 1000)
        is_bent = bent and p["role"] == "chord" and p["segments"] > 1
        k = (p["role"], p["profile"], mm, is_bent)
        groups[k] = groups.get(k, 0) + 1
    items, counters = [], {}
    for (role, profile, mm, is_bent), qty in sorted(groups.items(), key=lambda g: (list(ROLE_TITLES).index(g[0][0]), -g[0][2])):
        counters[role] = counters.get(role, 0) + 1
        items.append({"mark": f"{ROLE_MARKS[role]}{counters[role]}", "title": ROLE_TITLES[role] + (" (гнутый)" if is_bent else ""),
                      "role": role, "profile": profile, "lengthMm": mm, "qty": qty, "bent": is_bent})
    totals = []
    for profile in sorted({i["profile"] for i in items}):
        need = [i["lengthMm"] / 1000 for i in items if i["profile"] == profile for _ in range(i["qty"])]
        bars = pack(need, s["stock"])
        meters = sum(need)
        totals.append({"profile": profile, "meters": round(meters, 2), "kg": round(meters * kg_per_m(profile), 1),
                       "bars": len(bars), "stockM": s["stock"], "wastePct": round(100 * (1 - meters / (len(bars) * s["stock"])), 1) if bars else 0,
                       "layout": [[round(v * 1000) for v in bar] for bar in bars]})
    return {"name": s["name"], "shape": s["shape"], "frames": len(frames_x(s)), "items": items, "totals": totals,
            "kg": round(sum(t["kg"] for t in totals), 1), "members": len(rods)}


def pack(lengths, stock):
    """Раскладка по хлыстам «первый подходящий по убыванию» с пропилом; деталь длиннее хлыста — на стыке (несколько хлыстов)."""
    bars = []
    for length in sorted(lengths, reverse=True):
        while length > stock + 1e-6:  # длинная деталь — целые хлысты + остаток (стык по месту)
            bars.append([stock])
            length -= stock
        if length < 1e-6:
            continue
        for bar in bars:
            if sum(bar) + len(bar) * SAW_KERF + length <= stock + 1e-9:
                bar.append(length)
                break
        else:
            bars.append([length])
    return bars


def cutting_csv(cut):
    rows = ["Марка;Деталь;Профиль, мм;Длина, мм;Кол-во, шт;Гнутая"]
    for i in cut["items"]:
        rows.append(f'{i["mark"]};{i["title"]};{i["profile"]};{i["lengthMm"]};{i["qty"]};{"да" if i["bent"] else ""}')
    rows.append("")
    rows.append("Профиль, мм;Всего, м;Масса, кг;Хлыстов;Длина хлыста, м;Отход, %")
    for t in cut["totals"]:
        rows.append(f'{t["profile"]};{t["meters"]};{t["kg"]};{t["bars"]};{t["stockM"]};{t["wastePct"]}')
    return "\n".join(rows) + "\n"
