"""Общее для тестов: образец собирается через cad.run один раз за прогон (дом в три этажа — около 10 с CPU),
замеры во FreeCAD — отдельным процессом (fc_probe.py)."""
import json
import pathlib
import subprocess
import sys

import pytest

HERE = pathlib.Path(__file__).parent


@pytest.fixture(scope="session")
def exported(tmp_path_factory):
    """exported(план) → (процесс cad.run, папка с model.ifc / model.step / result.json)."""
    cache = {}

    def run(plan, formats="ifc,step"):
        key = (str(plan), formats)
        if key not in cache:
            out = tmp_path_factory.mktemp(pathlib.Path(plan).stem)
            proc = subprocess.run([sys.executable, "-m", "cad.run", str(plan), str(out), "--formats", formats],
                                  cwd=HERE.parent, capture_output=True, text=True, timeout=300)
            cache[key] = (proc, out)
        return cache[key]

    return run


@pytest.fixture(scope="session")
def probe():
    """probe(команда, файл, …) → JSON от fc_probe.py."""
    def run(*args):
        proc = subprocess.run([sys.executable, str(HERE / "fc_probe.py"), *map(str, args)],
                              cwd=HERE.parent, capture_output=True, text=True, timeout=300)
        lines = [line for line in proc.stdout.splitlines() if line.startswith("PROBE ")]
        assert lines, proc.stderr[-2000:]
        return json.loads(lines[-1][len("PROBE "):])

    return run
