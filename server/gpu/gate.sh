#!/bin/bash
# Привратник: ключ сервера СметаПро может только это — задания сборки моделей. Никакой оболочки.
set -euo pipefail
read -r cmd id arg extra <<< "${SSH_ORIGINAL_COMMAND:-}"
[[ "${id:-}" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] || { echo "denied" >&2; exit 2; }
[ -z "${extra:-}" ] || { echo "denied" >&2; exit 2; }
JOB="$HOME/jobs/$id"
case "$cmd" in
  put)    [[ "${arg:-}" =~ ^[0-9]{4}\.jpg$ ]] || { echo "denied" >&2; exit 2; }
          mkdir -p "$JOB/images"; head -c 12000000 > "$JOB/images/$arg" ;;
  run)    [[ "${arg:-}" =~ ^[0-9]{1,3}(\.[0-9]{1,3})?$ ]] || { echo "denied" >&2; exit 2; }
          [ -d "$JOB/images" ] || { echo "no images" >&2; exit 3; }
          nohup "$HOME/pipeline/photo3d.sh" "$JOB" "$arg" > "$JOB/run.log" 2>&1 < /dev/null & ;;
  status) cat "$JOB/status.json" 2>/dev/null || echo '{"stage":"queued","progress":0}' ;;
  get)    [ -f "$JOB/model.usdz" ] || { echo "not ready" >&2; exit 3; }; cat "$JOB/model.usdz" ;;
  clean)  sudo rm -rf --one-file-system "$JOB" ;;
  *)      echo "denied" >&2; exit 2 ;;
esac
