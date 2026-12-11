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
