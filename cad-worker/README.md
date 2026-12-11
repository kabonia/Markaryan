# cad-worker — Pro-экспорт IFC (BIM) и STEP

План из приложения (`plan.json`, контракт v1) → документ FreeCAD (BIM) → `model.ifc` / `model.step`.
Только CPU, без экрана, без ИИ. Очередь, лимиты и выдачу файла держит `server/src/cad.js`.

```
python -m cad.run plan.json out/ --formats ifc,step
```

stderr: `STAGE <0..1> <текст>` — прогресс, `FAIL <причина>` — ошибка (код выхода 2).
`out/result.json`: число стен, проёмов, помещений, перекрытий, мебели, площадь, `cpuSeconds`, `peakMemoryMB`, версия FreeCAD.

FreeCAD: **26.3** + IfcOpenShell **0.9.0post1** (conda-forge), версия зафиксирована в Dockerfile.

## Контракт plan.json, версия 1

Метры, x вправо, y вниз (как `PlanGeometry.swift`). Новая несовместимая версия → `version: 2`, сервер и обработчик
перечисляют поддерживаемые версии (`PLAN_VERSIONS`). Новые необязательные поля (например, `mep` для инженерных сетей)
добавляются без смены версии.

```
{ "version": 1, "name": "…",
  "levels": [{ "index": 0, "elevation": 0, "name": "Этаж 1", "slabThickness": 0.2,
    "rooms":     [{ "number": 1, "name": "Гостиная", "kind": "living", "ceilingHeight": 2.7, "polygon": [[x,y], …] }],
    "walls":     [{ "start": [x,y], "end": [x,y], "thickness": 0.2, "height": 2.7, "exterior": true }],
    "openings":  [{ "kind": "window|door|opening", "wall": 0, "offset": 1.5, "width": 1.4, "height": 1.5, "elevation": 0.85 }],
    "furniture": [{ "name": "Диван", "kind": "sofa", "center": [x,y], "width": 2.2, "depth": 0.9, "height": 0.85, "rotation": 0, "elevation": 0 }] }] }
```

`offset` — расстояние от начала стены до середины проёма. `rotation` — градусы по часовой.

## Установка на сервер

`sudo bash cad-worker/install.sh` из корня репозитория: FreeCAD ставится в `/opt/smetapro-cad/env`, код — в `/opt/smetapro-cad/cad`, затем проверка на образце.
Сервер (`server/src/cad.js`) запускает обработчик сам. Переменные: `CAD_WORKER=off`, `CAD_WORKER_PYTHON`, `CAD_WORKER_MEMORY` (1500M),
`CAD_WORKER_CPU_SEC` (120), `CAD_WORKER_TIMEOUT_SEC` (180), `CAD_KEEP_DAYS` (7).

## Тесты

`python -m pytest tests` (с Python из FreeCAD) — каждый план из `tests/plans/` собирается в IFC и STEP.
