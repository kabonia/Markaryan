"""Тесты обработчика на образцах планов: python -m pytest cad-worker/tests (нужен Python FreeCAD 26.3)."""
import json
import pathlib
import subprocess
import sys

import pytest

HERE = pathlib.Path(__file__).parent
PLANS = sorted((HERE / "plans").glob("*.json"))


@pytest.mark.parametrize("plan", PLANS, ids=[p.stem for p in PLANS])
def test_plan_exports_ifc_and_step(plan, tmp_path):
    proc = subprocess.run([sys.executable, "-m", "cad.run", str(plan), str(tmp_path), "--formats", "ifc,step"],
                          cwd=HERE.parent, capture_output=True, text=True, timeout=300)
    assert proc.returncode == 0, proc.stderr[-2000:]
    result = json.loads((tmp_path / "result.json").read_text())
    src = json.loads(plan.read_text())
    level = src["levels"][0]
    assert result["walls"] == sum(len(l["walls"]) for l in src["levels"])
    assert result["spaces"] == sum(len(l["rooms"]) for l in src["levels"])
    assert result["windows"] + result["doors"] == sum(len(l.get("openings", [])) for l in src["levels"])
    ifc = (tmp_path / "model.ifc").read_text(errors="ignore")
    for entity in ("IFCWALL", "IFCSPACE", "IFCSLAB", "IFCBUILDINGSTOREY"):
        assert entity in ifc, entity
    assert ("IFCWINDOW" in ifc) == any(o["kind"] == "window" for o in level.get("openings", []))
    assert (tmp_path / "model.step").stat().st_size > 1000
    # Площади помещений — в Qto_SpaceBaseQuantities, по одной на помещение.
    assert ifc.count("'NetFloorArea'") == result["spaces"]


def test_rejects_unknown_version(tmp_path):
    bad = tmp_path / "plan.json"
    bad.write_text(json.dumps({"version": 99, "levels": []}))
    proc = subprocess.run([sys.executable, "-m", "cad.run", str(bad), str(tmp_path / "out")],
                          cwd=HERE.parent, capture_output=True, text=True, timeout=120)
    assert proc.returncode == 2
    assert "FAIL версия плана" in proc.stderr


def test_openings_sit_inside_their_walls_and_cut_holes():
    plan = HERE / "plans" / "two_rooms.json"
    proc = subprocess.run([sys.executable, "-I", str(HERE / "opening_probe.py"), str(plan)],
                          capture_output=True, text=True, timeout=300)
    if "No module named 'FreeCAD'" in proc.stderr:
        pytest.skip("нет FreeCAD")
    line = next(l for l in proc.stdout.splitlines() if l.startswith("PROBE "))
    parts = json.loads(line[6:])
    walls = [p for p in parts if p["kind"] == "Wall"]
    openings = [p for p in parts if p["kind"] != "Wall"]
    assert len(openings) == 4
    for o in openings:
        ox0, ox1, oy0, oy1, _, _ = o["box"]
        # Проём целиком в габарите какой-то стены (в пределах 1 мм).
        assert any(w["box"][0] - 1 <= ox0 and ox1 <= w["box"][1] + 1 and w["box"][2] - 1 <= oy0 and oy1 <= w["box"][3] + 1 for w in walls), o
    # Фасадная стена 8,5 × 0,2 × 2,7 м с двумя окнами 1,4 и 1,2 × 1,5 м: объём меньше на проёмы.
    facade = max(walls, key=lambda w: w["box"][1] - w["box"][0])
    assert abs(facade["volume"] / 1e9 - (8.5 * 0.2 * 2.7 - (1.4 + 1.2) * 1.5 * 0.2)) < 0.02
