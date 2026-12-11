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
    stats = {"walls": 0, "windows": 0, "doors": 0, "spaces": 0, "slabs": 0, "furniture": 0, "area": 0.0}
    levels = plan["levels"]
    for li, level in enumerate(levels):
        stage(0.1 + 0.6 * li / len(levels), f"Этаж {li + 1}: стены и проёмы")
        z0 = float(level.get("elevation", 0))
        storey = Arch.makeFloor([], name=level.get("name") or f"Этаж {li + 1}")
        members, walls = [], []
        for w in level["walls"]:
            line = Draft.makeWire([v(w["start"], z0), v(w["end"], z0)])
            wall = Arch.makeWall(line, width=w["thickness"] * MM, height=w["height"] * MM, align="Center",
                                 name="Наружная стена" if w.get("exterior") else "Перегородка")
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
            t = w["thickness"] * MM
            # Профиль окна строится в плоскости XZ и выдавливается на толщину стены (w1 = t) в +y своей системы:
            # основа — на внешней грани (−t/2 от оси), тогда тело окна ровно заполняет толщину стены.
            rot = App.Rotation(App.Vector(0, 0, 1), angle).multiply(App.Rotation(App.Vector(1, 0, 0), 90))
            base = v(a, z0 + o.get("elevation", 0)) + App.Rotation(App.Vector(0, 0, 1), angle).multVec(App.Vector(0, -t / 2, 0))
            door = o["kind"] in ("door", "opening")
            win = Arch.makeWindowPreset("Simple door" if door else "Fixed", width=o["width"] * MM, height=o["height"] * MM,
                                        h1=50, h2=50, h3=50, w1=t, w2=40, o1=0, o2=t / 2 - 20,
                                        placement=App.Placement(base, rot))
            win.Hosts = [walls[o["wall"]]]
            win.Label = "Дверь" if o["kind"] == "door" else "Проём" if o["kind"] == "opening" else "Окно"
            win.IfcType = "Door" if door else "Window"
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
        storey.Placement.Base.z = 0  # высоты уже в координатах
        building.Group = building.Group + [storey]
    doc.recompute()
    stats["area"] = round(stats["area"], 2)
    return doc, site, stats


def add_space_quantities(path, doc):
    """Площадь, периметр и высота помещений (Qto_SpaceBaseQuantities) — FreeCAD сам их в IfcSpace не пишет."""
    import ifcopenshell
    import ifcopenshell.api
    import ifcopenshell.util.element
    rooms = {o.Label: o.Proxy_room for o in doc.Objects if hasattr(o, "Proxy_room")}
    model = ifcopenshell.open(path)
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
    model.write(path)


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
        if any(hasattr(o, "Proxy_room") for o in doc.Objects):
            add_space_quantities(path, doc)
        files["ifc"] = os.path.getsize(path)
    if "step" in formats:
        stage(0.9, "Записываем STEP")
        import Import
        # Только BIM-объекты (у них есть IfcType): исходные формы перекрытий/мебели не дублируются.
        solids = [o for o in doc.Objects if hasattr(o, "IfcType") and hasattr(o, "Shape") and not o.Shape.isNull() and o.Shape.Solids]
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
