"""Для теста: собирает образец и печатает JSON с габаритами стен и проёмов (FreeCAD импортируется первым — он чистит __main__)."""
import os
import sys

sys.path.append(os.path.join(sys.prefix, "lib"))
import FreeCAD  # noqa: E402,F401
import json  # noqa: E402

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from cad import run as cadrun  # noqa: E402

doc, site, stats = cadrun.build(json.load(open(sys.argv[1], encoding="utf-8")))
out = []
for o in doc.Objects:
    kind = getattr(o, "IfcType", "")
    if kind in ("Window", "Door", "Wall") and o.Shape.Solids:
        b = o.Shape.BoundBox
        out.append({"kind": kind, "box": [b.XMin, b.XMax, b.YMin, b.YMax, b.ZMin, b.ZMax], "volume": o.Shape.Volume})
print("PROBE " + json.dumps(out))
