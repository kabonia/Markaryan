# Эталоны FreeCAD для «Поверхностей любой формы»

Только для тестов: приложение FreeCAD не использует. Серверный обработчик FreeCAD (IFC, STEP) — в `cad-worker/`.

`surfaces_golden.py` строит в FreeCAD (Part, OpenCascade) точные поверхности и тела для каждой формы `SurfaceShapeKind`
и раскрой листов арочного навеса, записывает `Tests/Fixtures/surfaces-golden.json`. Тест `Tests/SurfaceGolden` сверяет
с ним `SurfaceGeometry.measure` и калькулятор `archRoof` (допуск 0,5 % или 1 см²). CI FreeCAD не нужен.

Пересобрать эталон (та же версия, что в `cad-worker/Dockerfile`):

```bash
mamba create -p /opt/fc -c conda-forge freecad=26.3 python=3.11
PYTHONPATH=/opt/fc/lib /opt/fc/bin/python tools/freecad/surfaces_golden.py
```
