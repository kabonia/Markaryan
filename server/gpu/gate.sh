#!/bin/bash
# Привратник: ключ сервера СтройПлан 3D может только это — задания на видеокарте. Никакой оболочки.
#   put     <id> NNNN.jpg   кадр фото‑3D скана (stdin, до 12 МБ)
#   frame   <id> NNNN.jpg   кадр для прогулки или улучшения (stdin, до 12 МБ)
#   plan    <id> plan.json  план задания (stdin, до 64 КБ)
#   run     <id> <масштаб>  фото‑3D скан: COLMAP + OpenMVS → USDZ
#   walk    <id>            «Кино‑прогулка» (по одному на видеокарте)
#   enhance <id>            «Улучшить до 4K» (по одному на видеокарте)
#   finish  <id>            «Примерка отделки» на фото комнаты
#   status  <id> | get <id> | fetch <id> <файл> | clean <id>
set -euo pipefail
deny() { echo "denied" >&2; exit 2; }
read -r cmd id arg extra <<< "${SSH_ORIGINAL_COMMAND:-}"
[[ "${id:-}" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] || deny
[ -z "${extra:-}" ] || deny
JOB="$HOME/jobs/$id"
PY="$HOME/ai/bin/python"
mkdir -p "$HOME/locks"
case "$cmd" in
  put)     [[ "${arg:-}" =~ ^[0-9]{4}\.jpg$ ]] || deny
           mkdir -p "$JOB/images"; head -c 12000000 > "$JOB/images/$arg" ;;
  frame)   [[ "${arg:-}" =~ ^[0-9]{4}\.jpg$ ]] || deny
           mkdir -p "$JOB/frames"; head -c 12000000 > "$JOB/frames/$arg" ;;
  plan)    [ "${arg:-}" = "plan.json" ] || deny
           mkdir -p "$JOB"; head -c 65536 > "$JOB/plan.json" ;;
  run)     [[ "${arg:-}" =~ ^[0-9]{1,3}(\.[0-9]{1,3})?$ ]] || deny
           [ -d "$JOB/images" ] || { echo "no images" >&2; exit 3; }
           nohup "$HOME/pipeline/photo3d.sh" "$JOB" "$arg" > "$JOB/run.log" 2>&1 < /dev/null & ;;
  walk|enhance|finish)
           [ -z "${arg:-}" ] || deny
           [ -d "$JOB/frames" ] || { echo "no frames" >&2; exit 3; }
           script="$HOME/pipeline/cinewalk.py"; [ "$cmd" = enhance ] && script="$HOME/pipeline/enhance.py"; [ "$cmd" = finish ] && script="$HOME/pipeline/finish.py"
           nohup flock -w 3600 "$HOME/locks/media.lock" "$PY" "$script" "$JOB" > "$JOB/run.log" 2>&1 < /dev/null & ;;
  status)  cat "$JOB/status.json" 2>/dev/null || echo '{"stage":"queued","progress":0}' ;;
  get)     [ -f "$JOB/model.usdz" ] || { echo "not ready" >&2; exit 3; }; cat "$JOB/model.usdz" ;;
  fetch)   [[ "${arg:-}" =~ ^(walk\.mp4|walk-4k\.mp4|track\.json|stills/[0-9]{4}\.jpg|out/[0-9]{4}\.jpg)$ ]] || deny
           [ -f "$JOB/$arg" ] || { echo "not ready" >&2; exit 3; }; cat "$JOB/$arg" ;;
  clean)   sudo rm -rf --one-file-system "$JOB" ;;
  *)       deny ;;
esac
