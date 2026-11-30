# Сервер с видеокартой (RTX 4090)

Основной сервер СметаПро слабый: он только принимает файлы от приложения, ставит задания в очередь
(`src/photo3d.js`, `src/media.js`) и общается с видеокартой по SSH (`src/gpu.js`).
Ключ основного сервера на видеокарте может выполнять **только** команды привратника `gate.sh`
(forced command в `~/.ssh/authorized_keys`, без оболочки, переадресации портов и pty).

## Что умеет

| Задание | Скрипт | Что делает | Время |
|---|---|---|---|
| `run` (фото‑3D) | `photo3d.sh` | COLMAP + OpenMVS → USDZ с фототекстурой (`obj2usdz.py`) | 5–15 мин |
| `walk` | `cinewalk.py` | «Кино‑прогулка»: кадры → 4K‑видео с живым движением камеры | 1–3 мин |
| `enhance` | `enhance.py` | «Улучшить до 4K» | 5 с на картинку |
| `finish` | `finish.py` | «Примерка отделки»: стены, пол, потолок на фото комнаты | 10–20 с |

Медиа‑задания выполняются по одному (`flock ~/locks/media.lock`), фото‑3D — отдельно.
Статус — `JOB/status.json` (`stage`, `progress`, `error`).

## Привратник (`gate.sh`)

`put|frame <id> NNNN.jpg` (до 12 МБ), `plan <id> plan.json` (до 64 КБ), `run <id> <масштаб>`,
`walk|enhance|finish <id>`, `status <id>`, `get <id>`, `fetch <id> <файл из белого списка>`, `clean <id>`.
`id` — только UUID; всё остальное — `denied`.

## Нейросети и лицензии (всё допускает коммерческое использование)

| Модель | Для чего | Лицензия |
|---|---|---|
| Real‑ESRGAN x4plus | увеличение до 4K | BSD‑3‑Clause |
| Depth Anything V2 **Small** (относительная и Metric Indoor) | глубина сцены, плоскость пола | Apache‑2.0 (Base/Large — CC‑BY‑NC, **не использовать**) |
| LaMa (big‑lama) | фон за предметами в прогулке | Apache‑2.0 |
| OneFormer ADE20K Swin‑L (shi‑labs) | стены / пол / потолок / мебель | MIT (обучена на ADE20K — исследовательский датасет; при росте — проверить с юристом) |
| Текстуры полов ambientCG | «Примерка отделки» | CC0 |
| Шрифт Inter | подписи в видео | OFL |

## Установка (Ubuntu 22.04, драйвер NVIDIA, CUDA 12.4)

```bash
sudo apt install -y python3-venv ffmpeg libegl1 libgl1
python3 -m venv ~/ai
~/ai/bin/pip install torch torchvision --index-url https://download.pytorch.org/whl/cu124
~/ai/bin/pip install spandrel transformers accelerate pillow numpy moderngl opencv-contrib-python-headless scipy
# ~/models: RealESRGAN_x4plus.pth, big-lama.pt; ~/models/textures: *_Color.jpg с ambientCG; ~/fonts: Inter
```

Рендер прогулки — OpenGL без экрана (EGL, moderngl), видео — NVENC (HEVC, `-tag:v hvc1` для iPhone).
