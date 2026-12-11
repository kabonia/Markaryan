"""Регрессии экспорта IFC/STEP: отметки этажей, проём без двери, заполнения проёмов, тела STEP без повторов, стыки стен."""
import json
import math
import pathlib

import pytest

ifcopenshell = pytest.importorskip("ifcopenshell")
import ifcopenshell.geom  # noqa: E402
import ifcopenshell.util.shape  # noqa: E402
import ifcopenshell.util.unit  # noqa: E402

HERE = pathlib.Path(__file__).parent
TWO_ROOMS = HERE / "plans" / "two_rooms.json"
HOUSE = HERE / "plans" / "house_3_levels.json"
SAMPLES = [TWO_ROOMS, HOUSE]


def world():
    settings = ifcopenshell.geom.settings()
    settings.set("use-world-coords", True)
    return settings


def box(settings, element):
    """Габарит элемента в мировых координатах, метры: (min xyz, max xyz)."""
    verts = ifcopenshell.geom.create_shape(settings, element).geometry.verts
    xyz = [verts[i::3] for i in range(3)]
    return [min(c) for c in xyz], [max(c) for c in xyz]


def built(exported, plan):
    proc, out = exported(plan)
    assert proc.returncode == 0, proc.stderr[-2000:]
    return out, ifcopenshell.open(str(out / "model.ifc"))


def single_wall_plan(tmp_path, openings):
    plan = {"version": 1, "name": "Стена", "levels": [{"index": 0, "elevation": 0, "name": "Этаж 1", "rooms": [],
            "walls": [{"start": [0, 0], "end": [4, 0], "thickness": 0.2, "height": 2.7, "exterior": True}],
            "openings": openings}]}
    path = tmp_path / f"wall_{len(openings)}.json"
    path.write_text(json.dumps(plan, ensure_ascii=False), encoding="utf-8")
    return path


def test_storeys_carry_level_elevation(exported):
    """Каждый IfcBuildingStorey — на отметке своего этажа, а геометрия этажа — на своей абсолютной высоте."""
    plan = json.loads(HOUSE.read_text(encoding="utf-8"))
    _, model = built(exported, HOUSE)
    mm = ifcopenshell.util.unit.calculate_unit_scale(model) * 1000  # единица файла → мм
    storeys = sorted(model.by_type("IfcBuildingStorey"), key=lambda s: s.Elevation)
    expected = [round(level["elevation"] * 1000) for level in plan["levels"]]
    assert expected == [0, 3000, 6000]
    assert [round(s.Elevation * mm) for s in storeys] == expected
    settings = world()
    for storey, level in zip(storeys, plan["levels"]):
        walls = [e for rel in storey.ContainsElements for e in rel.RelatedElements if e.is_a("IfcWall")]
        assert len(walls) == len(level["walls"])
        for wall in walls:
            low, high = box(settings, wall)
            assert low[2] == pytest.approx(level["elevation"], abs=0.001)
            assert high[2] == pytest.approx(level["elevation"] + 2.7, abs=0.001)


def test_passage_is_plain_void(exported, tmp_path):
    """Проём без двери — вырез в стене (IfcOpeningElement, IfcRelVoidsElement) без IfcDoor/IfcWindow и без заполнения."""
    passage = {"kind": "opening", "wall": 0, "offset": 2.0, "width": 0.9, "height": 2.1, "elevation": 0}
    volumes = []
    for plan in (single_wall_plan(tmp_path, []), single_wall_plan(tmp_path, [passage])):
        out, model = built(exported, plan)
        (wall,) = model.by_type("IfcWall")
        volumes.append(ifcopenshell.util.shape.get_volume(ifcopenshell.geom.create_shape(world(), wall).geometry))
    result = json.loads((out / "result.json").read_text(encoding="utf-8"))
    assert (result["openings"], result["doors"], result["windows"]) == (1, 0, 0)
    assert not model.by_type("IfcDoor") and not model.by_type("IfcWindow")
    assert not model.by_type("IfcRelFillsElement")
    (opening,) = model.by_type("IfcOpeningElement")
    assert [rel.RelatingBuildingElement for rel in opening.VoidsElements] == [wall]
    assert volumes[0] == pytest.approx(4 * 0.2 * 2.7, rel=1e-6)
    assert volumes[0] - volumes[1] == pytest.approx(0.9 * 2.1 * 0.2, rel=1e-6)


@pytest.mark.parametrize("plan", SAMPLES, ids=lambda p: p.stem)
def test_windows_and_doors_fill_their_openings(exported, plan):
    """У каждого окна и двери — ровно одно IfcRelFillsElement, и проём этот вырезан в стене, где стоит окно."""
    _, model = built(exported, plan)
    settings = world()
    elements = model.by_type("IfcWindow") + model.by_type("IfcDoor")
    src = json.loads(plan.read_text(encoding="utf-8"))
    assert len(elements) == sum(len(level.get("openings", [])) for level in src["levels"])
    filled = []
    for element in elements:
        assert len(element.FillsVoids) == 1, element
        opening = element.FillsVoids[0].RelatingOpeningElement
        assert len(opening.VoidsElements) == 1 and opening.VoidsElements[0].RelatingBuildingElement.is_a("IfcWall")
        low, high = box(settings, opening)
        here = [(a + b) / 2 for a, b in zip(*box(settings, element))]
        assert all(lo - 1e-6 <= c <= hi + 1e-6 for lo, c, hi in zip(low, here, high)), element
        filled.append(opening.id())
    assert len(set(filled)) == len(filled)


@pytest.mark.parametrize("plan", SAMPLES, ids=lambda p: p.stem)
def test_step_has_each_element_once(exported, probe, plan):
    """В STEP — каждый физический элемент ровно один раз (стены, перекрытия, окна, двери, мебель); без этажей и здания
    (их форма — сборка тех же тел) и без помещений. Окно — одно тело верхнего уровня (рама со стеклом)."""
    out, _ = built(exported, plan)
    result = json.loads((out / "result.json").read_text(encoding="utf-8"))
    step = probe("step", out / "model.step")
    elements = sum(result[k] for k in ("walls", "windows", "doors", "slabs", "furniture"))
    assert len(step["top"]) == elements
    assert len({(tuple(s["box"]), round(s["volume"], 6)) for s in step["top"]}) == elements
    assert step["volume"] == pytest.approx(sum(s["volume"] for s in step["top"]), rel=1e-6)


def test_exterior_walls_meet_without_gap_or_overlap(probe):
    """Наружные стены сходятся в углах: объём = периметр по оси × t × h − проёмы, нет двойного объёма и щелей в углах."""
    plan = json.loads(TWO_ROOMS.read_text(encoding="utf-8"))
    level = plan["levels"][0]
    exterior = [w for w in level["walls"] if w["exterior"]]
    t, h = exterior[0]["thickness"], exterior[0]["height"]
    perimeter = sum(math.dist(w["start"], w["end"]) for w in exterior)
    holes = sum(o["width"] * o["height"] * level["walls"][o["wall"]]["thickness"]
                for o in level["openings"] if level["walls"][o["wall"]]["exterior"])
    # Точки у наружных углов (в 2 см от угла по диагонали внутрь) — раньше там были вырезы t/2 × t/2.
    xs, ys = (-t / 2, 8.5 + t / 2), (-t / 2, 4 + t / 2)
    corners = [f"{x - math.copysign(0.02, x - 4)},{y - math.copysign(0.02, y - 2)},1.0" for x in xs for y in ys]
    data = probe("walls", TWO_ROOMS, *corners)
    total = sum(w["volume"] for w in data["walls"] if w["exterior"])
    assert total == pytest.approx(perimeter * t * h - holes, rel=0.01)
    assert sum(w["volume"] for w in data["walls"]) == pytest.approx(data["union"], rel=1e-4)
    assert data["inside"] == [True] * 4


def test_wall_footprints_share_mitre_edge():
    """Стык «на ус» под непрямым углом: концы двух стен лежат на одной диагонали, перегородка в Т — по грани."""
    from cad.run import wall_footprints
    a = {"start": [0, 0], "end": [4, 0], "thickness": 0.2}
    b = {"start": [4, 0], "end": [4 - 1, math.sqrt(3)], "thickness": 0.3}  # 60° к первой
    t = {"start": [2, 0], "end": [2, 1.5], "thickness": 0.1}
    pa, pb, pt = wall_footprints([a, b, t])
    assert {tuple(round(c, 9) for c in p) for p in pa[1:3]} == {tuple(round(c, 9) for c in p) for p in (pb[0], pb[3])}
    assert [round(p[1], 9) for p in (pt[0], pt[3])] == [0.1, 0.1]  # торец перегородки — по грани стены a
