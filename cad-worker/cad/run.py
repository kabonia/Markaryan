"""cad-worker: plan.json (контракт v1, метры, y вниз) → документ FreeCAD (BIM) → IFC и/или STEP.

Запуск: python -m cad.run plan.json out/ --formats ifc,step
Протокол с сервером (server/src/cad.js), как у house-worker: строки «STAGE 0.4 Текст» и «FAIL причина» в stderr,
результат — out/model.ifc, out/model.step, out/result.json (сводка и замер CPU). ИИ не используется.
"""
import argparse
import json
import math
import os
import resource
import sys
import time

PLAN_VERSIONS = (1,)

# FreeCAD из conda-forge кладёт модуль FreeCAD.so в <prefix>/lib, а не в site-packages.
for _lib in (os.environ.get("FREECAD_LIB"), os.path.join(sys.prefix, "lib")):
    if _lib and os.path.exists(os.path.join(_lib, "FreeCAD.so")) and _lib not in sys.path:
        sys.path.append(_lib)
MM = 1000.0
VOID_MARGIN = 50.0  # мм: вырез проёма выходит за грани стены, чтобы резал насквозь
PHYSICAL = ("Wall", "Structure", "Window", "Equipment")  # тела в STEP: стены, перекрытия, окна и двери, мебель


def stage(progress, text):
    print(f"STAGE {progress:.2f} {text}", file=sys.stderr, flush=True)


def fail(text):
    print(f"FAIL {text}", file=sys.stderr, flush=True)
    sys.exit(2)


def wall_frame(w):
    sx, sy = w["start"]
    ex, ey = w["end"]
    length = math.hypot(ex - sx, ey - sy)
    if length < 0.05:
        return None
    return sx, sy, (ex - sx) / length, (ey - sy) / length, length


JOIN_TOL = 0.01                               # м: концы стен ближе 1 см — общий узел
PARALLEL_SIN = math.sin(math.radians(5))      # стены почти параллельны — не стыкуем
MITRE_LIMIT = 4.0                             # «ус» дальше 4 толщин от узла (очень острый угол) — торец прямой


def _cross(a, b):
    return a[0] * b[1] - a[1] * b[0]


def _meet(p, d, q, e):
    """Точка пересечения прямых p + s·d и q + r·e (None — параллельны)."""
    den = _cross(d, e)
    if abs(den) < 1e-12:
        return None
    s = _cross((q[0] - p[0], q[1] - p[1]), e) / den
    return p[0] + s * d[0], p[1] + s * d[1]


def wall_footprints(walls):
    """Контуры стен этажа в плане (метры, y вниз) с примыканиями, чтобы стены сходились без щели и без двойного объёма:
    угол (у двух стен общий конец) — стык «на ус», обе стены доходят до общей диагонали угла; Т-примыкание (конец стены
    внутри тела другой) и узел, через который проходит прямая стена, — торец обрезается по грани той стены, в которую
    упирается. Для каждой стены — 4 точки [начало слева, конец слева, конец справа, начало справа] или None
    (стена короче 5 см)."""
    frames = [wall_frame(w) for w in walls]
    half = [float(w["thickness"]) / 2 for w in walls]

    def end(i, k):
        """Узел k-го конца стены i и направление из узла внутрь стены."""
        sx, sy, ux, uy, length = frames[i]
        return ((sx, sy), (ux, uy)) if k == 0 else ((sx + ux * length, sy + uy * length), (-ux, -uy))

    def side(i, sign):
        """Грань стены i: точка и направление (sign = +1 — слева от оси, −1 — справа)."""
        sx, sy, ux, uy, _ = frames[i]
        return (sx - uy * half[i] * sign, sy + ux * half[i] * sign), (ux, uy)

    def normal(i):
        return -frames[i][3], frames[i][2]

    def towards(i, a):
        """С какой стороны от оси стены i лежит направление a: +1 / −1."""
        n = normal(i)
        return 1 if n[0] * a[0] + n[1] * a[1] >= 0 else -1

    def butt(i, a, j):
        """Торец стены i (направление внутрь a) по грани стены j, обращённой к стене i."""
        q, e = side(j, towards(j, a))
        corners = {}
        for sign in (1, -1):
            p, d = side(i, sign)
            corners[sign] = _meet(p, d, q, e)
        return corners

    ends = [(i, k) + end(i, k) for i, f in enumerate(frames) if f for k in (0, 1)]
    out = []
    for i, f in enumerate(frames):
        if not f:
            out.append(None)
            continue
        _, _, ux, uy, length = f
        corners = {}
        for k in (0, 1):
            point, a = end(i, k)
            cut = None
            others = [(j, b) for j, _, q, b in ends if j != i and math.dist(q, point) < JOIN_TOL]
            if len(others) == 1 and abs(_cross(a, others[0][1])) > PARALLEL_SIN:
                # Угол: обе стены режутся по одной диагонали (внутренний и наружный углы граней).
                j, b = others[0]
                si, sj = towards(i, b), towards(j, a)
                p_in, p_out = side(i, si), side(i, -si)
                q_in, q_out = side(j, sj), side(j, -sj)
                inner, outer = _meet(*p_in, *q_in), _meet(*p_out, *q_out)
                if inner and outer and math.dist(outer, point) <= MITRE_LIMIT * 2 * max(half[i], half[j]):
                    cut = {si: inner, -si: outer}
            elif len(others) >= 2:
                # Узел трёх и более стен: прямая «сквозная» пара (самая толстая) идёт как есть, остальные упираются в неё.
                node = [(i, a)] + others
                pairs = [(half[m] + half[n], m, n) for x, (m, am) in enumerate(node) for n, an in node[x + 1:]
                         if am[0] * an[0] + am[1] * an[1] < -math.cos(math.radians(5))]
                if pairs:
                    _, m, n = max(pairs)
                    if i not in (m, n) and abs(_cross(a, frames[m][2:4])) > PARALLEL_SIN:
                        cut = butt(i, a, m)
                    else:
                        cut = {}
            if cut is None:
                # Т-примыкание: конец стены внутри тела другой стены (не у её концов).
                for j, g in enumerate(frames):
                    if j == i or not g or abs(_cross(a, g[2:4])) <= PARALLEL_SIN:
                        continue
                    rel = (point[0] - g[0], point[1] - g[1])
                    along = rel[0] * g[2] + rel[1] * g[3]
                    if JOIN_TOL < along < g[4] - JOIN_TOL and abs(_cross(g[2:4], rel)) < half[j] + JOIN_TOL:
                        cut = butt(i, a, j)
                        break
            for sign in (1, -1):
                p, d = side(i, sign)
                corner = (cut or {}).get(sign)
                corners[(k, sign)] = corner or (p[0] + d[0] * length * k, p[1] + d[1] * length * k)
        poly = [corners[(0, 1)], corners[(1, 1)], corners[(1, -1)], corners[(0, -1)]]
        # Торцы не должны перехлестнуться (очень короткая толстая стена) — иначе простой прямоугольник по оси.
        if any((poly[q][0] - poly[p][0]) * ux + (poly[q][1] - poly[p][1]) * uy < 1e-3 for p, q in ((0, 1), (3, 2))):
            poly = [side(i, 1)[0], (side(i, 1)[0][0] + ux * length, side(i, 1)[0][1] + uy * length),
                    (side(i, -1)[0][0] + ux * length, side(i, -1)[0][1] + uy * length), side(i, -1)[0]]
        out.append(poly)
    return out


def pin_guid(obj):
    """GlobalId объекта задаём сами (экспорт FreeCAD берёт его из IfcData): по нему доводка находит стену и окно в IFC."""
    import ifcopenshell.guid
    data = obj.IfcData
    data["IfcUID"] = ifcopenshell.guid.new()
    obj.IfcData = data


def build(plan):
    import FreeCAD as App
    import Part
    import Arch
    import Draft

    def v(p, z=0.0):
        # План: x вправо, y вниз. IFC/FreeCAD: y вверх — переворачиваем y.
        return App.Vector(p[0] * MM, -p[1] * MM, z * MM)

    doc = App.newDocument("plan")
    site = Arch.makeSite([], name="Участок")
    building = Arch.makeBuilding([], name=plan.get("name") or "Здание")
    site.Group = [building]
    stats = {"walls": 0, "windows": 0, "doors": 0, "openings": 0, "spaces": 0, "slabs": 0, "furniture": 0, "area": 0.0}
    levels = plan["levels"]
    for li, level in enumerate(levels):
        stage(0.1 + 0.6 * li / len(levels), f"Этаж {li + 1}: стены и проёмы")
        z0 = float(level.get("elevation", 0))
        storey = Arch.makeFloor([], name=level.get("name") or f"Этаж {li + 1}")
        # Отметка этажа — его размещение (из него экспорт берёт Elevation). Ставим, пока этаж пуст: при смене размещения
        # BuildingPart сдвигает своих детей, а их координаты уже абсолютные.
        storey.Placement = App.Placement(App.Vector(0, 0, z0 * MM), App.Rotation())
        members, walls = [], []
        for w, outline in zip(level["walls"], wall_footprints(level["walls"])):
            name = "Наружная стена" if w.get("exterior") else "Перегородка"
            if outline:
                # Стена — выдавленный контур с примыканиями (см. wall_footprints); ось — в Proxy_axis для IFC.
                pts = [v(p, z0) for p in outline]
                if sum(a.x * b.y - b.x * a.y for a, b in zip(pts, pts[1:] + pts[:1])) < 0:
                    pts.reverse()
                foot = doc.addObject("Part::Feature", "WallFootprint")
                foot.Shape = Part.Face(Part.makePolygon(pts + [pts[0]]))
                wall = Arch.makeWall(foot, width=w["thickness"] * MM, height=w["height"] * MM, name=name)
                wall.Normal = App.Vector(0, 0, 1)
                wall.addProperty("App::PropertyPythonObject", "Proxy_axis")
                wall.Proxy_axis = [tuple(v(w["start"], z0)), tuple(v(w["end"], z0))]
            else:
                line = Draft.makeWire([v(w["start"], z0), v(w["end"], z0)])
                wall = Arch.makeWall(line, width=w["thickness"] * MM, height=w["height"] * MM, align="Center", name=name)
            pin_guid(wall)
            walls.append(wall)
            members.append(wall)
            stats["walls"] += 1
        doc.recompute()
        for o in level.get("openings", []):
            w = level["walls"][o["wall"]]
            frame = wall_frame(w)
            if not frame:
                continue
            sx, sy, ux, uy, length = frame
            offset = min(max(o["offset"], o["width"] / 2), length - o["width"] / 2)
            a = (sx + ux * (offset - o["width"] / 2), sy + uy * (offset - o["width"] / 2))
            angle = math.degrees(math.atan2(-uy, ux))
            along = App.Rotation(App.Vector(0, 0, 1), angle)
            t = w["thickness"] * MM
            host = walls[o["wall"]]
            if o["kind"] == "opening":
                # Проём без двери — только вырез в стене (в IFC — IfcOpeningElement без заполнения), насквозь с запасом.
                box = Part.makeBox(o["width"] * MM, t + 2 * VOID_MARGIN, o["height"] * MM,
                                   App.Vector(0, -t / 2 - VOID_MARGIN, 0))
                box.Placement = App.Placement(v(a, z0 + o.get("elevation", 0)), along)
                void = doc.addObject("Part::Feature", "Void")
                void.Label = "Проём"
                void.Shape = box
                host.Subtractions = host.Subtractions + [void]
                stats["openings"] += 1
                continue
            # Профиль окна строится в плоскости XZ и выдавливается на толщину стены (w1 = t) в +y своей системы:
            # основа — на внешней грани (−t/2 от оси), тогда тело окна ровно заполняет толщину стены.
            rot = along.multiply(App.Rotation(App.Vector(1, 0, 0), 90))
            base = v(a, z0 + o.get("elevation", 0)) + along.multVec(App.Vector(0, -t / 2, 0))
            door = o["kind"] == "door"
            win = Arch.makeWindowPreset("Simple door" if door else "Fixed", width=o["width"] * MM, height=o["height"] * MM,
                                        h1=50, h2=50, h3=50, w1=t, w2=40, o1=0, o2=t / 2 - 20,
                                        placement=App.Placement(base, rot))
            win.Hosts = [host]
            win.Label = "Дверь" if door else "Окно"
            win.IfcType = "Door" if door else "Window"
            pin_guid(win)
            stats["doors" if door else "windows"] += 1
            members.append(win)
        stage(0.1 + 0.6 * (li + 0.5) / len(levels), f"Этаж {li + 1}: помещения и мебель")
        for r in level.get("rooms", []):
            pts = [v(p, z0) for p in r["polygon"]]
            face = Part.Face(Part.makePolygon(pts + [pts[0]]))
            stats["area"] += face.Area / 1e6
            slab_src = doc.addObject("Part::Feature", "SlabShape")
            slab_src.Shape = face.extrude(App.Vector(0, 0, -float(level.get("slabThickness", 0.2)) * MM))
            slab = Arch.makeStructure(slab_src, name=f'Перекрытие — {r.get("name", "")}')
            slab.IfcType = "Slab"
            members.append(slab)
            stats["slabs"] += 1
            body = doc.addObject("Part::Feature", "SpaceShape")
            body.Shape = face.extrude(App.Vector(0, 0, float(r.get("ceilingHeight", 2.7)) * MM))
            space = Arch.makeSpace(body, name=f'{r.get("number", "")}. {r.get("name", "Помещение")}'.strip(". "))
            outline = r["polygon"] + [r["polygon"][0]]
            space.addProperty("App::PropertyPythonObject", "Proxy_room")
            space.Proxy_room = {"name": r.get("name", ""), "area": round(face.Area / 1e6, 2),
                                "height": float(r.get("ceilingHeight", 2.7)),
                                "perimeter": round(sum(math.dist(a, b) for a, b in zip(outline, outline[1:])), 2)}
            members.append(space)
            stats["spaces"] += 1
        for f in level.get("furniture", []):
            h = float(f.get("height") or 0.8)
            box = Part.makeBox(f["width"] * MM, f["depth"] * MM, h * MM)
            box.translate(App.Vector(-f["width"] * MM / 2, -f["depth"] * MM / 2, 0))
            box.rotate(App.Vector(0, 0, 0), App.Vector(0, 0, 1), -float(f.get("rotation", 0)))
            box.translate(v(f["center"], z0 + float(f.get("elevation") or 0)))
            src = doc.addObject("Part::Feature", "EquipmentShape")
            src.Shape = box
            eq = Arch.makeEquipment(src, name=f.get("name") or "Предмет")
            eq.IfcType = "Sanitary Terminal" if f.get("kind") in ("toilet", "sink", "bath", "bathtub", "shower", "bidet") else "Furniture"
            members.append(eq)
            stats["furniture"] += 1
        storey.Group = members
        building.Group = building.Group + [storey]
    doc.recompute()
    stats["area"] = round(stats["area"], 2)
    return doc, site, stats


def finish_ifc(path, doc):
    """Доводка IFC после экспорта FreeCAD — одним проходом IfcOpenShell: количества помещений, оси стен и заполнения
    проёмов (окно/дверь ↔ IfcOpeningElement). Сам FreeCAD их не пишет."""
    import ifcopenshell
    model = ifcopenshell.open(path)
    add_space_quantities(model, doc)
    add_wall_axes(model, doc)
    add_fillings(model, doc)
    model.write(path)


def ifc_entity(model, obj):
    """Элемент IFC объекта FreeCAD — по GlobalId, заданному в pin_guid."""
    uid = getattr(obj, "IfcData", {}).get("IfcUID")
    try:
        return model.by_guid(uid) if uid else None
    except RuntimeError:
        return None


def add_space_quantities(model, doc):
    """Площадь, периметр и высота помещений (Qto_SpaceBaseQuantities) — FreeCAD сам их в IfcSpace не пишет."""
    import ifcopenshell.api
    rooms = {o.Label: o.Proxy_room for o in doc.Objects if hasattr(o, "Proxy_room")}
    for space in model.by_type("IfcSpace"):
        room = rooms.get(space.Name)
        if not room:
            continue
        qto = ifcopenshell.api.run("pset.add_qto", model, product=space, name="Qto_SpaceBaseQuantities")
        ifcopenshell.api.run("pset.edit_qto", model, qto=qto, properties={
            "NetFloorArea": room["area"], "GrossFloorArea": room["area"],
            "FinishCeilingHeight": room["height"], "Height": room["height"], "NetPerimeter": room["perimeter"],
        })
        space.LongName = room["name"]


def add_wall_axes(model, doc):
    """Ось стены (Axis, Curve2D) — отрезок по оси из плана: стена выдавлена из контура с примыканиями, и FreeCAD
    оси не пишет. Точки — в системе координат стены, в единицах файла."""
    import numpy as np
    import ifcopenshell.util.placement
    import ifcopenshell.util.unit
    walls = [(o, ifc_entity(model, o)) for o in doc.Objects if hasattr(o, "Proxy_axis")]
    walls = [(o, w) for o, w in walls if w and w.Representation]
    if not walls:
        return
    k = 0.001 / ifcopenshell.util.unit.calculate_unit_scale(model)  # мм FreeCAD → единицы файла
    context = next((c for c in model.by_type("IfcGeometricRepresentationSubContext") if c.ContextIdentifier == "Axis"), None)
    if context is None:
        parent = next(c for c in model.by_type("IfcGeometricRepresentationContext", include_subtypes=False)
                      if c.ContextType == "Model")
        context = model.createIfcGeometricRepresentationSubContext("Axis", "Model", None, None, None, None, parent,
                                                                   None, "GRAPH_VIEW", None)
    for o, wall in walls:
        to_local = np.linalg.inv(ifcopenshell.util.placement.get_local_placement(wall.ObjectPlacement)
                                 if wall.ObjectPlacement else np.eye(4))
        points = [to_local @ np.array([p[0] * k, p[1] * k, p[2] * k, 1.0]) for p in o.Proxy_axis]
        curve = model.createIfcPolyline([model.createIfcCartesianPoint((float(p[0]), float(p[1]))) for p in points])
        axis = model.createIfcShapeRepresentation(context, "Axis", "Curve2D", [curve])
        wall.Representation.Representations = list(wall.Representation.Representations) + [axis]


def add_fillings(model, doc):
    """IfcRelFillsElement: каждое окно и дверь — в свой проём. Кандидаты — проёмы (IfcOpeningElement) стены-хозяина,
    выбирается ближайший к окну по центру габаритов; проём без двери остаётся без заполнения."""
    import numpy as np
    import ifcopenshell.geom
    import ifcopenshell.guid
    settings = ifcopenshell.geom.settings()
    settings.set("use-world-coords", True)
    history = (model.by_type("IfcOwnerHistory") or [None])[0]
    centres, used = {}, set()

    def centre(opening):  # метры, мировые координаты
        if opening.id() not in centres:
            verts = np.array(ifcopenshell.geom.create_shape(settings, opening).geometry.verts).reshape(-1, 3)
            centres[opening.id()] = (verts.min(axis=0) + verts.max(axis=0)) / 2
        return centres[opening.id()]

    for o in doc.Objects:
        if getattr(o, "IfcType", "") not in ("Window", "Door") or not getattr(o, "Hosts", None):
            continue
        element, host = ifc_entity(model, o), ifc_entity(model, o.Hosts[0])
        if element is None or host is None or element.FillsVoids:
            continue
        openings = [rel.RelatedOpeningElement for rel in host.HasOpenings if rel.RelatedOpeningElement.id() not in used]
        if not openings:
            continue
        box = o.Shape.BoundBox
        here = np.array([box.Center.x, box.Center.y, box.Center.z]) / MM
        opening = min(openings, key=lambda op: float(np.linalg.norm(centre(op) - here)))
        used.add(opening.id())
        model.createIfcRelFillsElement(ifcopenshell.guid.new(), history, None, None, opening, element)


def build_structure(spec):
    """Навес/ферма: стержни из cad.structure → тела FreeCAD (труба: сечение с отверстием, выдавленное вдоль стержня) для STEP.
    IFC для навеса пишет cad.ifc_members (параметрические профили) — см. export()."""
    import FreeCAD as App
    import Part
    from cad import structure

    s, rods = structure.members(spec)
    doc = App.newDocument("structure")
    names = {"post": "Стойка", "chord": "Пояс", "web": "Решётка", "purlin": "Прогон"}
    sections = {}

    def section(b, h, t):
        key = (b, h, t)
        if key not in sections:
            def rect(w, d):
                return Part.makePolygon([App.Vector(0, y * MM, z * MM) for y, z in
                                         ((-w / 2, -d / 2), (w / 2, -d / 2), (w / 2, d / 2), (-w / 2, d / 2), (-w / 2, -d / 2))])
            sections[key] = Part.makeFace([rect(b, h), rect(b - 2 * t, h - 2 * t)], "Part::FaceMakerCheese")
        return sections[key]

    stage(0.2, "Строим стержни")
    count = 0
    for rod in rods:
        b, h, t = structure.profile_size(rod["profile"])
        a, z = App.Vector(*[c * MM for c in rod["a"]]), App.Vector(*[c * MM for c in rod["b"]])
        length = (z - a).Length
        if length < 1:
            continue
        shape = section(b, h, t).extrude(App.Vector(length, 0, 0))
        shape.Placement = App.Placement(a, App.Rotation(App.Vector(1, 0, 0), z - a))
        obj = doc.addObject("Part::Feature", "Rod")
        obj.Label = f'{names[rod["role"]]} {rod["profile"]}'
        obj.Shape = shape
        count += 1
    return doc, {"spec": spec, "name": s["name"]}, {"members": count, "shape": s["shape"]}


def export(doc, site, out, formats):
    files = {}
    if "ifc" in formats and isinstance(site, dict):
        stage(0.75, "Записываем IFC")
        from cad import ifc_members
        path = os.path.join(out, "model.ifc")
        ifc_members.write(path, site["spec"], site["name"])
        files["ifc"] = os.path.getsize(path)
    elif "ifc" in formats:
        stage(0.75, "Записываем IFC")
        from importers import exportIFC
        path = os.path.join(out, "model.ifc")
        exportIFC.export([site], path)
        finish_ifc(path, doc)
        files["ifc"] = os.path.getsize(path)
    if "step" in formats:
        stage(0.9, "Записываем STEP")
        import Draft
        import Import
        # Каждый физический элемент — ровно один раз: стены, перекрытия, окна и двери, мебель. Участок, здание и этажи
        # (их форма — сборка детей) дублировали бы тела, помещения — не физические, исходные формы — не элементы.
        solids = [o for o in doc.Objects if Draft.getType(o) in PHYSICAL and not o.Shape.isNull() and o.Shape.Solids]
        if isinstance(site, dict):  # навес: все стержни — обычные тела Part
            solids = [o for o in doc.Objects if o.TypeId == "Part::Feature" and o.Shape.Solids]
        path = os.path.join(out, "model.step")
        Import.export(solids, path)
        files["step"] = os.path.getsize(path)
    return files


def main(argv=None):
    parser = argparse.ArgumentParser()
    parser.add_argument("plan")
    parser.add_argument("out")
    parser.add_argument("--formats", default="ifc")
    args = parser.parse_args(argv)
    formats = [f for f in args.formats.split(",") if f in ("ifc", "step")]
    os.makedirs(args.out, exist_ok=True)
    started = time.time()
    try:
        plan = json.load(open(args.plan, encoding="utf-8"))
    except Exception:
        fail("план не читается")
    canopy = plan.get("type") == "canopy"
    if not canopy and plan.get("version") not in PLAN_VERSIONS:
        fail("версия плана не поддерживается")
    cut = None
    if canopy:
        from cad import structure
        try:
            cut = structure.cutting_list(plan)
        except structure.StructureError as error:
            fail(str(error))
    stage(0.05, "Запускаем FreeCAD")
    try:
        doc, site, stats = build_structure(plan) if canopy else build(plan)
        stats["files"] = export(doc, site, args.out, formats)
        if cut:
            with open(os.path.join(args.out, "cutting.json"), "w", encoding="utf-8") as fh:
                json.dump(cut, fh, ensure_ascii=False)
            with open(os.path.join(args.out, "cutting.csv"), "w", encoding="utf-8-sig") as fh:
                fh.write(structure.cutting_csv(cut))
            stats["kg"] = cut["kg"]
    except SystemExit:
        raise
    except Exception as error:  # noqa: BLE001 — причина уходит в журнал сервера
        print(repr(error), file=sys.stderr)
        fail("модель не собралась")
    usage = resource.getrusage(resource.RUSAGE_SELF)
    stats["cpuSeconds"] = round(usage.ru_utime + usage.ru_stime, 2)
    stats["peakMemoryMB"] = round(usage.ru_maxrss / 1024)
    stats["wallSeconds"] = round(time.time() - started, 2)
    import FreeCAD
    stats["freecad"] = ".".join(FreeCAD.Version()[:3])
    with open(os.path.join(args.out, "result.json"), "w", encoding="utf-8") as fh:
        json.dump(stats, fh, ensure_ascii=False)
    stage(1.0, "Готово")


if __name__ == "__main__":
    # FreeCAD при запуске выполняет свой код в пространстве __main__ и затирает его глобальные имена,
    # поэтому main берём из обычного импорта модуля, а не из __main__.
    from cad.run import main as _main
    _main()
