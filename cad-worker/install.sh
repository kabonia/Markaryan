#!/usr/bin/env bash
# Установка cad-worker на сервер (без Docker, рядом с artstroy-ai): FreeCAD 26.3 + IfcOpenShell 0.9.0post1 из conda-forge
# в /opt/smetapro-cad/env (≈4 ГБ диска), код — в /opt/smetapro-cad/cad. Запускать от root из корня репозитория:
#   sudo bash cad-worker/install.sh
# Сервер находит обработчик по пути по умолчанию (CAD_WORKER_PYTHON=/opt/smetapro-cad/env/bin/python), выключается CAD_WORKER=off.
set -euo pipefail
FREECAD_VERSION=2026.09.16  # пакет conda-forge по дате; сам FreeCAD сообщает версию 26.3.0
IFCOPENSHELL_VERSION=0.9.0post1
DIR=/opt/smetapro-cad
MM=$DIR/micromamba
mkdir -p "$DIR"
if [ ! -x "$MM" ]; then
  curl -fsSL https://conda.anaconda.org/conda-forge/linux-64/micromamba-2.9.0-0.tar.bz2 | tar xj -C "$DIR" bin/micromamba
  mv "$DIR/bin/micromamba" "$MM" && rmdir "$DIR/bin"
fi
if [ ! -x "$DIR/env/bin/python" ]; then
  "$MM" create -y -q -r "$DIR/mamba" -p "$DIR/env" -c conda-forge \
    "freecad=$FREECAD_VERSION" "ifcopenshell=$IFCOPENSHELL_VERSION" "python=3.11" pytest
  "$MM" clean -a -y -r "$DIR/mamba" || true
fi
rm -rf "$DIR/cad" "$DIR/tests"
cp -r cad-worker/cad cad-worker/tests "$DIR/"
# Проверка: образец плана → IFC + STEP без экрана.
(cd "$DIR" && QT_QPA_PLATFORM=offscreen "$DIR/env/bin/python" -m pytest -q tests)
echo "cad-worker готов: $DIR (FreeCAD $FREECAD_VERSION). Перезапустите сервер: systemctl restart artstroy-ai"
