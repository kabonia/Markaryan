# cad-worker — Pro-экспорт IFC (BIM) и STEP

План из приложения (`plan.json`, контракт v1) → документ FreeCAD (BIM) → `model.ifc` / `model.step`.
Только CPU, без экрана, без ИИ. Очередь, лимиты и выдачу файла держит `server/src/cad.js`.

```
python -m cad.run plan.json out/ --formats ifc,step
```

stderr: `STAGE <0..1> <текст>` — прогресс, `FAIL <причина>` — ошибка (код выхода 2).
`out/result.json`: число стен, окон, дверей, проёмов без дверей (`openings`), помещений, перекрытий, мебели, площадь,
`cpuSeconds`, `peakMemoryMB`, версия FreeCAD.

FreeCAD **26.3.0** (пакет conda-forge `freecad=2026.09.16`) + IfcOpenShell **0.9.0post1** (conda-forge), версия зафиксирована в Dockerfile.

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

Что получается в IFC (IFC4, длины в метрах — так пишет FreeCAD) и STEP:

- Этаж — `IfcBuildingStorey` с `Elevation` = `levels[i].elevation`; геометрия — в абсолютных координатах (стены этажа
  на отметке 3 м стоят от 3 м).
- Стены стыкуются по общим концам: в углу — «на ус» (обе стены до общей диагонали угла), в Т-примыкании и в узле,
  через который проходит прямая стена, — торец по грани той стены, в которую упирается. Ни щели, ни двойного объёма;
  стена — выдавленный контур (`IfcArbitraryClosedProfileDef`) плюс ось `Axis` (`Curve2D`) по линии из плана.
- `window` → `IfcWindow`, `door` → `IfcDoor`: вырез в стене `IfcOpeningElement` (`IfcRelVoidsElement`) и окно в нём
  (`IfcRelFillsElement`). `opening` (проём без двери) — только вырез, без `IfcDoor` и без полотна.
- STEP: каждый физический элемент ровно один раз — стены, перекрытия, окна, двери, мебель. Помещения (не физические),
  этажи и здание (их форма — сборка тех же тел) не пишутся.

## Навесы и фермы: structure.json, версия 1

Тот же запуск (`python -m cad.run structure.json out/`), признак — `"type": "canopy"`. Формы — как в SurfaceShapes
(«Новые функции»): `vault` (свод: пролёт, подъём, длина), `gable` (двускатный), `shed` (односкатный), `flat` (плоский).

```
{ "version": 1, "type": "canopy", "name": "…", "shape": "vault",
  "span": 6, "length": 9, "height": 2.5, "rise": 1.2, "frameSpacing": 3, "trussDepth": 0.3, "panels": 8, "purlinEvery": 1, "stock": 6,
  "profiles": { "post": "80x80x3", "chord": "40x40x2", "web": "25x25x2", "purlin": "40x20x2" } }
```

Проверки (те же, дословно, на сервере в `server/src/cad.js`): свод — подъём от 5 см до половины пролёта; двускатный и
односкатный — подъём не меньше 0,1 м («подъём ската — не меньше 10 см»); у любой формы высота фермы `trussDepth` ≤
`height` − 0,5 м («высота фермы должна быть меньше высоты стоек хотя бы на 0,5 м»); у плоского подъём всегда 0.

Результат: `model.ifc` (IfcColumn / IfcMember / IfcBeam с параметрическим сечением IfcRectangleHollowProfileDef, длиной и массой
в Qto_ColumnBaseQuantities / Qto_MemberBaseQuantities / Qto_BeamBaseQuantities, миллиметры — пишется прямо через IfcOpenShell),
`model.step` (тела FreeCAD), `cutting.json` и `cutting.csv` (раскрой: марка, профиль, длина, штук, гнутые пояса свода;
итоги по профилям — метры, кг, хлысты, отход; пропил 3 мм). Геометрия и раскрой — `cad/structure.py`, чистый Python.

Замер (1 ядро): навесы 55–486 стержней — 0,9–2,5 с CPU, пик 160–235 МБ, файлы 0,8–7 МБ.

## Установка на сервер

`sudo bash cad-worker/install.sh` из корня репозитория: FreeCAD ставится в `/opt/smetapro-cad/env`, код — в `/opt/smetapro-cad/cad`, затем проверка на образце.
Сервер (`server/src/cad.js`) запускает обработчик сам. Переменные: `CAD_WORKER=off`, `CAD_WORKER_PYTHON`, `CAD_WORKER_MEMORY` (1500M),
`CAD_WORKER_CPU_SEC` (120), `CAD_WORKER_TIMEOUT_SEC` (180), `CAD_KEEP_DAYS` (7).

## Тесты

`python -m pytest tests` (с Python из FreeCAD) — каждый план из `tests/plans/` собирается в IFC и STEP (один раз за прогон,
`tests/conftest.py`); `tests/test_export.py` проверяет отметки этажей, проёмы и их заполнения, тела STEP и стыки стен
(замеры во FreeCAD — отдельным процессом, `tests/fc_probe.py`).
