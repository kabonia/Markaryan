"""Проверка образцов чертежей: DXF — ezdxf audit (без ошибок и исправлений), IFC — ifcopenshell validate и геометрия.
Запуск: python3 tools/drawings/audit.py <папка с образцами>. Код выхода 1 — если хоть что‑то не так."""
import glob
import json
import os
import sys

import ezdxf

folder = sys.argv[1] if len(sys.argv) > 1 else "drawing-samples"
report = {"dxf": {}, "ifc": {}}
failed = False
for path in sorted(glob.glob(os.path.join(folder, "*.dxf"))):
    doc = ezdxf.readfile(path)
    auditor = doc.audit()
    msp = doc.modelspace()
    row = {
        "errors": [e.message for e in auditor.errors],
        "fixes": [e.message for e in auditor.fixes],
        "layouts": len(doc.layouts) - 1,
        "layers": len(doc.layers),
        "dimensions": len(msp.query("DIMENSION")),
        "hatches": len(msp.query("HATCH")),
        "inserts": len(msp.query("INSERT")),
        "blocks": len([b for b in doc.blocks if not b.name.startswith("*")]),
    }
    report["dxf"][os.path.basename(path)] = row
    failed |= bool(row["errors"] or row["fixes"])
    print(f"{os.path.basename(path)}: errors {len(row['errors'])}, fixes {len(row['fixes'])}, layouts {row['layouts']}, "
          f"dimensions {row['dimensions']}, hatches {row['hatches']}, inserts {row['inserts']}")
try:
    import ifcopenshell
    import ifcopenshell.geom
    import ifcopenshell.validate
    for path in sorted(glob.glob(os.path.join(folder, "*.ifc"))):
        model = ifcopenshell.open(path)
        logger = ifcopenshell.validate.json_logger()
        ifcopenshell.validate.validate(model, logger)
        settings = ifcopenshell.geom.settings()
        bad = 0
        for product in model.by_type("IfcProduct"):
            if product.Representation:
                try:
                    ifcopenshell.geom.create_shape(settings, product)
                except Exception:  # noqa: BLE001
                    bad += 1
        row = {"issues": len(logger.statements), "walls": len(model.by_type("IfcWall")), "doors": len(model.by_type("IfcDoor")),
               "windows": len(model.by_type("IfcWindow")), "spaces": len(model.by_type("IfcSpace")), "geometry_failed": bad}
        report["ifc"][os.path.basename(path)] = row
        failed |= bool(row["issues"] or bad)
        print(f"{os.path.basename(path)}: {row}")
except ImportError:
    print("ifcopenshell не установлен — IFC не проверен")
with open(os.path.join(folder, "audit.json"), "w", encoding="utf-8") as f:
    json.dump(report, f, ensure_ascii=False, indent=2)
sys.exit(1 if failed else 0)
