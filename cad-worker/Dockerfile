# cad-worker: FreeCAD без экрана и без видеокарты (только CPU). Версия зафиксирована: FreeCAD 26.3 из conda-forge,
# та же, что в тестах и у «Новых функций» для эталонных тестов. Сервер запускает: python -m cad.run plan.json out/.
FROM mambaorg/micromamba:2.0.5-bookworm-slim
ARG FREECAD_VERSION=2026.09.16
RUN micromamba install -y -n base -c conda-forge "freecad=${FREECAD_VERSION}" "python=3.11" "ifcopenshell=0.9.0post1" pytest \
 && micromamba clean -a -y
ENV QT_QPA_PLATFORM=offscreen PYTHONUNBUFFERED=1 OMP_NUM_THREADS=1
WORKDIR /opt/smetapro-cad
COPY cad ./cad
COPY tests ./tests
# Проверка при сборке: образец плана → IFC + STEP.
RUN micromamba run -n base python -m pytest -q tests
ENTRYPOINT ["micromamba", "run", "-n", "base", "python", "-m", "cad.run"]
