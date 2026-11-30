#!/bin/bash
# photo3d.sh JOB [SCALE_TO] — фото из JOB/images → JOB/model.usdz (фототекстура, Y вверх) и JOB/status.json.
# Видеокарта: COLMAP (точки, совпадения, восстановление съёмки на CUDA), OpenMVS (плотное облако, сетка, фототекстура).
# SCALE_TO — наибольший размер модели в метрах (из облегчённой модели iPhone): фото не знают масштаб, лидар знает.
set -euo pipefail
JOB=$(realpath "$1"); SCALE_TO=${2:-0}
IMG=$JOB/images; W=$JOB/work
mkdir -p "$W"
status() { printf '{"stage":"%s","progress":%s}\n' "$1" "$2" > "$JOB/status.json"; }
fail() { printf '{"stage":"failed","progress":0,"error":"%s"}\n' "$1" > "$JOB/status.json"; exit 1; }
trap 'fail "сбой на шаге $(jq -r .stage "$JOB/status.json" 2>/dev/null || echo ?)"' ERR
C="sudo docker run --rm --gpus all -v $JOB:$JOB colmap/colmap:latest colmap"
M="sudo docker run --rm --gpus all -v $JOB:$JOB -w $W/dense openmvs/openmvs-ubuntu:latest /usr/local/bin/OpenMVS"
# Что нужно, а что нет: смазанные кадры — в сторону, небо, люди и машины — в маски (не дают «призраков»).
status prepare 0.02
"$HOME/ai/bin/python" "$(dirname "$0")/prepare.py" "$JOB" > "$JOB/prepare.log" 2>&1 || rm -rf "$JOB/masks"
N=$(find "$IMG" -maxdepth 1 -type f | wc -l)
[ "$N" -ge 8 ] || fail "мало кадров: $N"
MASKS=(); [ -d "$JOB/masks" ] && MASKS=(--ImageReader.mask_path "$JOB/masks")
status features 0.05
$C feature_extractor --database_path "$W/db.db" --image_path "$IMG" --ImageReader.single_camera 1 --ImageReader.camera_model OPENCV \
  --FeatureExtraction.use_gpu 1 --FeatureExtraction.max_image_size 3200 "${MASKS[@]}"
status matching 0.15
if [ "$N" -le 400 ]; then $C exhaustive_matcher --database_path "$W/db.db" --FeatureMatching.use_gpu 1
else $C sequential_matcher --database_path "$W/db.db" --FeatureMatching.use_gpu 1; fi
status mapping 0.3
mkdir -p "$W/sparse" "$W/aligned"
$C mapper --database_path "$W/db.db" --image_path "$IMG" --output_path "$W/sparse"
[ -d "$W/sparse/0" ] || fail "съёмка не сошлась — нужно больше перекрытия между кадрами"
# Вертикаль модели — по кадрам (люди держат телефон ровно).
$C model_orientation_aligner --image_path "$IMG" --input_path "$W/sparse/0" --output_path "$W/aligned" --max_image_size 1600
status undistort 0.4
$C image_undistorter --image_path "$IMG" --input_path "$W/aligned" --output_path "$W/dense" --output_type COLMAP --max_image_size 2400
status densify 0.5
# OpenMVS читает описание камер текстом.
$C model_converter --input_path "$W/dense/sparse" --output_path "$W/dense/sparse" --output_type TXT
$M/InterfaceCOLMAP -i "$W/dense" -o "$W/dense/scene.mvs" --image-folder "$W/dense/images"
$M/DensifyPointCloud "$W/dense/scene.mvs" --resolution-level 1 --max-threads 16
status mesh 0.7
$M/ReconstructMesh "$W/dense/scene_dense.mvs" --max-threads 16
status texture 0.85
$M/TextureMesh "$W/dense/scene_dense_mesh.mvs" --export-type obj --max-threads 16
status package 0.95
python3 "$(dirname "$0")/obj2usdz.py" "$W/dense/scene_dense_mesh_texture.obj" "$JOB/model.usdz" --scale-to "$SCALE_TO"
status done 1
