"""Навесы и фермы: геометрия и раскрой (чистый Python) + сборка IFC/STEP во FreeCAD на образцах."""
import json
import math
import pathlib
import subprocess
import sys

import pytest

HERE = pathlib.Path(__file__).parent
sys.path.insert(0, str(HERE.parent))
from cad import structure  # noqa: E402

BASE = {"version": 1, "type": "canopy", "span": 6, "length": 9, "height": 2.5, "rise": 1.2, "frameSpacing": 3, "panels": 8, "stock": 6}


@pytest.mark.parametrize("shape", structure.SHAPES)
def test_cutting_list_adds_up(shape):
    cut = structure.cutting_list({**BASE, "shape": shape})
    assert cut["frames"] == 4  # 9 м с шагом 3 м — 4 рамы
    posts = [i for i in cut["items"] if i["role"] == "post"]
    assert sum(i["qty"] for i in posts) == 8
    purlins = [i for i in cut["items"] if i["role"] == "purlin"]
    assert all(i["lengthMm"] == 9000 for i in purlins)
    for total in cut["totals"]:
        need = sum(i["lengthMm"] * i["qty"] for i in cut["items"] if i["profile"] == total["profile"]) / 1000
        assert math.isclose(total["meters"], need, abs_tol=0.01)
        assert total["bars"] * total["stockM"] >= need - 1e-6
        assert total["kg"] > 0


def test_vault_chord_is_one_bent_piece_of_arc_length():
    cut = structure.cutting_list({**BASE, "shape": "vault", "panels": 40})
    top = max((i for i in cut["items"] if i["role"] == "chord"), key=lambda i: i["lengthMm"])
    assert top["bent"] and top["qty"] == 4
    r = (6 ** 2 / 4 + 1.2 ** 2) / (2 * 1.2)
    arc = 2 * r * math.asin(3 / r)
    assert abs(top["lengthMm"] / 1000 - arc) < 0.01  # ломаная из 40 звеньев ≈ дуга


def test_square_tube_mass():
    assert abs(structure.kg_per_m("40x40x2") - 2.39) < 0.02  # справочник: 40×40×2 — 2,39 кг/м
    with pytest.raises(structure.StructureError):
        structure.profile_size("40x40")


def test_rejects_bad_input():
    for bad in ({"shape": "dome"}, {"panels": 7}, {"span": 50}, {"shape": "vault", "rise": 4}):
        with pytest.raises(structure.StructureError):
            structure.cutting_list({**BASE, **bad})


def test_packing_respects_stock_and_kerf():
    bars = structure.pack([2.0, 2.0, 2.0, 3.5, 9.0], 6.0)
    for bar in bars:
        assert sum(bar) + (len(bar) - 1) * structure.SAW_KERF <= 6.0 + 1e-9
    assert sum(map(sum, bars)) == pytest.approx(18.5)




@pytest.mark.parametrize("spec", sorted((HERE / "structures").glob("*.json")), ids=lambda p: p.stem)
def test_structure_exports(spec, tmp_path):
    proc = subprocess.run([sys.executable, "-m", "cad.run", str(spec), str(tmp_path), "--formats", "ifc,step"],
                          cwd=HERE.parent, capture_output=True, text=True, timeout=300)
    if "No module named 'FreeCAD'" in proc.stderr:
        pytest.skip("нет FreeCAD")
    assert proc.returncode == 0, proc.stderr[-2000:]
    ifc = (tmp_path / "model.ifc").read_text(errors="ignore")
    for entity in ("IFCCOLUMN(", "IFCMEMBER(", "IFCBEAM("):
        assert entity in ifc
    cut = json.loads((tmp_path / "cutting.json").read_text())
    assert cut["items"] and cut["kg"] > 0
    assert (tmp_path / "cutting.csv").read_text(encoding="utf-8-sig").startswith("Марка;")


def test_bent_chord_is_cut_to_the_true_arc_even_with_few_panels():
    cut = structure.cutting_list({**BASE, "shape": "vault", "panels": 4})
    top = max((i for i in cut["items"] if i["role"] == "chord"), key=lambda i: i["lengthMm"])
    r = (6 ** 2 / 4 + 1.2 ** 2) / (2 * 1.2)
    assert abs(top["lengthMm"] / 1000 - 2 * r * math.asin(3 / r)) < 0.002


def test_far_eave_always_has_a_purlin_and_exact_multiples_waste_no_bar():
    cut = structure.cutting_list({**BASE, "shape": "gable", "panels": 6, "purlinEvery": 4})
    assert sum(i["qty"] for i in cut["items"] if i["role"] == "purlin") == 3  # узлы 0, 4 и свес 6
    assert structure.pack([6.0, 12.0], 6.0) == [[6.0], [6.0], [6.0]]


def test_wrong_types_are_a_clear_error():
    for bad in ({"panels": "8"}, {"span": None}, {"profiles": ["80x80x3"]}, {"purlinEvery": 1.5}):
        with pytest.raises(structure.StructureError):
            structure.cutting_list({**BASE, "shape": "gable", **bad})
