#!/usr/bin/env python3
"""Кино‑прогулка: фотореалистичные кадры → живое движение камеры (2,5D‑параллакс) в 4K на видеокарте.

  cinewalk.py JOB
    JOB/frames/0000.jpg …   фотореалистичные кадры
    JOB/plan.json           необязательно (см. ниже)
  → JOB/walk-4k.mp4         4K HEVC с мини‑картой и подписями — поделиться
    JOB/walk.mp4            1080p HEVC без надписей — смотреть в приложении (мини‑карту рисует приложение по track.json)
    JOB/track.json          положение камеры на плане 10 раз в секунду
    JOB/stills/0000.jpg …   те же кадры, улучшенные до 4K
    JOB/status.json

plan.json: {"scene": "interior"|"exterior", "vfov": 74, "fps": 30, "seconds": 5, "fade": 1,
            "title": "…", "brand": "СтройПлан 3D", "overlay": true, "stills": true,
            "shots": [{"caption": "Гостиная · 24 м²", "pose": [x, y, yaw]}, …],
            "map": {"rooms": [[[x, y], …]], "walls": [[x1, y1, x2, y2], …], "windows": [[x1, y1, x2, y2], …]}}

Как это устроено: глубина кадра (Depth Anything V2) → рельеф из двух слоёв: передний (режется по краям предметов)
и задний (фон «дорисован» за предметами), — камера едет по рельефу, кадр рендерится OpenGL на видеокарте,
края предметов не тянутся «резиной». Текстура — кадр, увеличенный Real‑ESRGAN.
"""
import json, math, os, subprocess, sys, time
import numpy as np
import cv2
import torch
import torch.nn.functional as F
import moderngl
from PIL import Image, ImageDraw, ImageFont, ImageOps

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from ai_common import dev, disparity, enhance

JOB = sys.argv[1]
plan_path = os.path.join(JOB, "plan.json")
plan = json.load(open(plan_path)) if os.path.exists(plan_path) else {}
SCENE = plan.get("scene", "interior")
FPS = int(plan.get("fps", 30))
SEC = float(plan.get("seconds", 5.0))
FADE = float(plan.get("fade", 1.0))
VFOV = math.radians(float(plan.get("vfov", 74 if SCENE == "interior" else 48)))
OVERLAY = bool(plan.get("overlay", True))
W4, H4 = 3840, 2160
W1, H1 = 1920, 1080
ZOOM = 1.07                      # запас по краям кадра под движение камеры
NEAR, FAR = (1.0, 8.0) if SCENE == "interior" else (6.0, 90.0)
TAU = 0.03                       # скачок глубины (доля диапазона) — край предмета
FONTS = "/home/ubuntu/fonts"


def status(stage, progress, **extra):
    tmp = os.path.join(JOB, "status.json.tmp")
    with open(tmp, "w") as f:
        json.dump({"stage": stage, "progress": round(progress, 3), **extra}, f)
    os.replace(tmp, os.path.join(JOB, "status.json"))


# MARK: Глубина → два слоя

def guided(I, p, r, eps):
    box = lambda a: cv2.boxFilter(a, -1, (2 * r + 1, 2 * r + 1))
    mI, mp = box(I), box(p)
    a = (box(I * p) - mI * mp) / (box(I * I) - mI * mI + eps)
    b = mp - a * mI
    return box(a) * I + box(b)


def shift(t, dy, dx):
    """Сдвиг на пиксель с повтором края (без заворота)."""
    p = F.pad(t[None] if t.dim() == 3 else t[None, None], (1, 1, 1, 1), mode="replicate")
    out = p[..., 1 + dy:1 + dy + t.shape[-2], 1 + dx:1 + dx + t.shape[-1]]
    return out[0] if t.dim() == 3 else out[0, 0]


_lama = None


def inpaint(color, mask):
    """LaMa (Apache‑2.0): дорисовать фон за предметами. color 3×H×W 0…1, mask H×W bool."""
    global _lama
    if _lama is None:
        _lama = torch.jit.load("/home/ubuntu/models/big-lama.pt", map_location="cuda").eval()
    _, H, W = color.shape
    ph, pw = (8 - H % 8) % 8, (8 - W % 8) % 8
    x = F.pad(color[None], (0, pw, 0, ph), mode="replicate")
    m = F.pad(mask[None, None].float(), (0, pw, 0, ph))
    with torch.no_grad():
        y = _lama(x, m)[0, :, :H, :W]
    return torch.where(mask[None], y, color)


def layers(img):
    """Передний слой — глубина в полном разрешении кадра (края — по краям на картинке);
    фон за предметами (полкадра): глубина дальнего плана и цвет, дорисованный нейросетью."""
    W, H = img.size
    gw, gh = W // 2, H // 2
    raw = disparity(img, short=924)
    lo, hi = np.percentile(raw, 1.5), np.percentile(raw, 99.5)
    full = np.clip((raw - lo) / max(1e-6, hi - lo), 0, 1).astype(np.float32)
    guide = np.ascontiguousarray(np.asarray(img), dtype=np.float32) / 255
    full = np.clip(cv2.ximgproc.guidedFilter(guide, full, 5, 2e-4), 0, 1).astype(np.float32)

    n = cv2.resize(full, (gw, gh), interpolation=cv2.INTER_AREA)
    small = np.ascontiguousarray(np.asarray(img.resize((gw, gh), Image.LANCZOS)))
    t = torch.from_numpy(n).to(dev)
    color = torch.from_numpy(small).to(dev).permute(2, 0, 1).float() / 255
    near_edge = torch.zeros_like(t, dtype=torch.bool)
    for dy, dx in ((0, 1), (0, -1), (1, 0), (-1, 0), (1, 1), (1, -1), (-1, 1), (-1, -1)):
        near_edge |= (t - shift(t, dy, dx)) > 1.5 * TAU
    r = max(8, round(0.04 * gw))
    disk = cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (2 * r + 1, 2 * r + 1))
    zone = torch.from_numpy(cv2.dilate(near_edge.cpu().numpy().astype(np.uint8), disk) > 0).to(dev)
    far = torch.from_numpy(cv2.GaussianBlur(cv2.erode(n, disk), (0, 0), r / 3)).to(dev)
    band = zone & (t > far + TAU)                                 # передний план у краёв: за ним — фон
    band = torch.from_numpy(cv2.dilate(band.cpu().numpy().astype(np.uint8), np.ones((5, 5), np.uint8)) > 0).to(dev)
    bg_n = torch.where(band, torch.minimum(far, t), t)
    bg_color = inpaint(color, band)
    bg_color = (bg_color.clamp(0, 1).permute(1, 2, 0) * 255).byte().cpu().numpy()
    to_disp = lambda a: (1 / FAR + a * (1 / NEAR - 1 / FAR)).astype(np.float32)
    depth = 1 / to_disp(n)
    view = depth[round(gh * 0.16):round(gh * 0.84), round(gw * 0.04):round(gw * 0.96)]
    near_depth, median_depth = float(np.percentile(view, 4)), float(np.median(view))
    stats = {"band": round(float(band.float().mean()), 3), "near": round(near_depth, 2), "median": round(median_depth, 2)}
    return to_disp(full), to_disp(bg_n.cpu().numpy()), bg_color, (near_depth, median_depth), stats


# MARK: Рендер (OpenGL на видеокарте, без экрана)

ctx = moderngl.create_standalone_context(backend="egl")
VS = """#version 330
uniform sampler2D disp; uniform mat4 mvp; uniform vec2 grid; uniform vec2 tanh; uniform float push;
in vec2 g; out vec2 vs_uv; out float vs_d;
vec2 mirror(vec2 u) { return 1.0 - abs(1.0 - abs(u)); }
void main() {
    vec2 uv = (g + 0.5) / grid;
    vec2 m = mirror(uv);
    float d = texture(disp, m).r;
    float z = push / d;
    vec3 p = vec3((uv.x * 2.0 - 1.0) * tanh.x * z, -(uv.y * 2.0 - 1.0) * tanh.y * z, -z);
    gl_Position = mvp * vec4(p, 1.0);
    vs_uv = m; vs_d = d;
}"""
# Передний слой: треугольник на краю предмета, растянутый движением камеры, тает (alpha‑to‑coverage),
# открывая дорисованный фон. В исходной точке ничего не растянуто — кадр совпадает с рендером.
GS = """#version 330
layout(triangles) in; layout(triangle_strip, max_vertices = 3) out;
uniform vec2 viewport; uniform float tau; in vec2 vs_uv[]; in float vs_d[]; out vec2 v_uv; flat out float v_a;
void main() {
    float a = 1.0;
    float range = max(vs_d[0], max(vs_d[1], vs_d[2])) - min(vs_d[0], min(vs_d[1], vs_d[2]));
    if (range > tau) {
        vec2 p0 = gl_in[0].gl_Position.xy / gl_in[0].gl_Position.w * viewport;
        vec2 p1 = gl_in[1].gl_Position.xy / gl_in[1].gl_Position.w * viewport;
        vec2 p2 = gl_in[2].gl_Position.xy / gl_in[2].gl_Position.w * viewport;
        float l0 = length(p1 - p0), l1 = length(p2 - p1), l2 = length(p0 - p2);
        float ratio = max(l0, max(l1, l2)) / max(1e-4, min(l0, min(l1, l2)));
        a = 1.0 - smoothstep(2.0, 3.6, ratio);
    }
    if (a <= 0.01) return;
    for (int i = 0; i < 3; i++) { gl_Position = gl_in[i].gl_Position; v_uv = vs_uv[i]; v_a = a; EmitVertex(); }
    EndPrimitive();
}"""
FS = """#version 330
uniform sampler2D tex; in vec2 v_uv; flat in float v_a; out vec4 color;
void main() { color = vec4(texture(tex, v_uv).rgb, v_a); }"""
BG_FS = """#version 330
uniform sampler2D tex; in vec2 vs_uv; out vec4 color;
void main() { color = vec4(texture(tex, vs_uv).rgb, 1.0); }"""
fg_prog = ctx.program(vertex_shader=VS, geometry_shader=GS, fragment_shader=FS)
bg_prog = ctx.program(vertex_shader=VS, fragment_shader=BG_FS)
ALPHA_TO_COVERAGE = 0x809E

COMPOSE_VS = """#version 330
in vec2 p; out vec2 uv; uniform float flip;
void main() { uv = vec2(p.x * 0.5 + 0.5, (flip * p.y) * 0.5 + 0.5); gl_Position = vec4(p, 0.0, 1.0); }"""
COMPOSE_FS = """#version 330
uniform sampler2D a; uniform sampler2D b; uniform float mixv; uniform float dark; in vec2 uv; out vec4 color;
void main() {
    vec3 c = mix(texture(a, uv).rgb, texture(b, uv).rgb, mixv);
    float r = length((uv - 0.5) * vec2(1.0, 0.72));
    c *= mix(1.0, 0.86, smoothstep(0.32, 0.82, r));
    color = vec4(c * (1.0 - dark), 1.0);
}"""
compose = ctx.program(vertex_shader=COMPOSE_VS, fragment_shader=COMPOSE_FS)
quad = ctx.vertex_array(compose, [(ctx.buffer(np.array([-1, -1, 3, -1, -1, 3], "f4").tobytes()), "2f", "p")])

msaa = ctx.framebuffer(color_attachments=[ctx.renderbuffer((W4, H4), samples=4)], depth_attachment=ctx.depth_renderbuffer((W4, H4), samples=4))
shot_tex = [ctx.texture((W4, H4), 3) for _ in range(2)]
for t in shot_tex:
    t.filter = (moderngl.LINEAR, moderngl.LINEAR)
shot_fbo = [ctx.framebuffer(color_attachments=[t]) for t in shot_tex]
out4 = ctx.framebuffer(color_attachments=[ctx.renderbuffer((W4, H4))])
out1 = ctx.framebuffer(color_attachments=[ctx.renderbuffer((W1, H1))])

_grids = {}


def grid(w, h, apron=0.06):
    """Сетка вершин (по одной на пиксель глубины) с «полями» за краем кадра — общая для всех кадров одного размера."""
    if (w, h) not in _grids:
        ax, ay = round(apron * w), round(apron * h)
        gx, gy = np.meshgrid(np.arange(-ax, w + ax, dtype=np.float32), np.arange(-ay, h + ay, dtype=np.float32))
        rows, cols = gx.shape
        idx = np.arange(cols * rows, dtype=np.int32).reshape(rows, cols)
        a, b, c, d = idx[:-1, :-1].ravel(), idx[:-1, 1:].ravel(), idx[1:, :-1].ravel(), idx[1:, 1:].ravel()
        tris = np.concatenate([np.stack([a, c, b], 1), np.stack([b, c, d], 1)]).astype(np.int32)
        _grids[(w, h)] = (ctx.buffer(np.stack([gx.ravel(), gy.ravel()], 1).astype("f4").tobytes()), ctx.buffer(tris.tobytes()))
    return _grids[(w, h)]


class Shot:
    def __init__(self, img, enhanced):
        W, H = img.size
        self.size, self.half = (W, H), (W // 2, H // 2)
        fg, bg, bg_color, self.depth, self.stats = layers(img)
        self.tex = ctx.texture(enhanced.size, 3, enhanced.tobytes())
        self.tex.build_mipmaps(); self.tex.anisotropy = 16.0
        self.fg = ctx.texture(self.size, 1, fg.tobytes(), dtype="f4")
        self.bg = ctx.texture(self.half, 1, bg.tobytes(), dtype="f4")
        self.bg_tex = ctx.texture(self.half, 3, np.ascontiguousarray(bg_color).tobytes())
        self.fg.filter = (moderngl.NEAREST, moderngl.NEAREST)
        self.bg.filter = (moderngl.LINEAR, moderngl.LINEAR)
        for t in (self.tex, self.fg, self.bg, self.bg_tex):
            t.repeat_x = t.repeat_y = False
        tan_v = math.tan(VFOV / 2)
        self.tan = (tan_v * W / H, tan_v)
        vbo, ibo = grid(*self.size)
        self.fg_vao = ctx.vertex_array(fg_prog, [(vbo, "2f", "g")], ibo)
        vbo, ibo = grid(*self.half)
        self.bg_vao = ctx.vertex_array(bg_prog, [(vbo, "2f", "g")], ibo)

    def render(self, mvp, target):
        msaa.use(); msaa.clear(0.0, 0.0, 0.0, 1.0)
        ctx.enable(moderngl.DEPTH_TEST); ctx.disable(moderngl.CULL_FACE)
        m = mvp.T.astype("f4").tobytes()
        # Фон — сплошной, чуть дальше; передний слой — поверх, края предметов «тают» при раскрытии.
        for prog, vao, disp, tex, size, push in ((bg_prog, self.bg_vao, self.bg, self.bg_tex, self.half, 1.015),
                                                 (fg_prog, self.fg_vao, self.fg, self.tex, self.size, 1.0)):
            prog["mvp"].write(m)
            prog["grid"].value = size
            prog["tanh"].value = self.tan
            prog["push"].value = push
            disp.use(0); tex.use(1)
            prog["disp"].value = 0; prog["tex"].value = 1
            if prog is fg_prog:
                prog["viewport"].value = (W4 / 2, H4 / 2)
                prog["tau"].value = 0.012 * (1 / NEAR - 1 / FAR)
                ctx.enable_direct(ALPHA_TO_COVERAGE)
            vao.render(moderngl.TRIANGLES)
            if prog is fg_prog:
                ctx.disable_direct(ALPHA_TO_COVERAGE)
        ctx.copy_framebuffer(target, msaa)


def perspective(hfov, aspect, near=0.05, far=500.0):
    fx = 1 / math.tan(hfov / 2)
    fy = fx * aspect
    return np.array([[fx, 0, 0, 0], [0, fy, 0, 0], [0, 0, (far + near) / (near - far), 2 * far * near / (near - far)], [0, 0, -1, 0]], dtype=np.float64)


def look_at(eye, target):
    eye, target = np.asarray(eye, float), np.asarray(target, float)
    f = target - eye; f /= np.linalg.norm(f)
    s = np.cross(f, [0, 1, 0]); s /= np.linalg.norm(s)
    u = np.cross(s, f)
    m = np.eye(4)
    m[0, :3], m[1, :3], m[2, :3] = s, u, -f
    m[:3, 3] = -m[:3, :3] @ eye
    return m


def camera(k, u, depth):
    """Движение камеры в кадре k (u = 0…1): (eye, target) в системе исходной камеры, метры.
    Размах — от ближайших предметов в кадре (Dn): параллакс заметный, но рельеф не «рвётся»."""
    side = 1 if k % 2 == 0 else -1
    Dn, Dm = depth
    if SCENE == "exterior":     # облёт дома: вбок с доворотом на дом и лёгким подъёмом
        eye = np.array([side * 0.08 * Dn * (u - 0.5) * 2, 0.02 * Dn * u, -0.03 * Dn * u])
        return eye, np.array([0.0, 0.0, -Dm])
    if k % 2 == 0:              # проход вперёд с лёгким доворотом
        eye = np.array([0.0, 0.0, -0.2 * Dn * u])
        turn = math.radians(1.6) * side * (u - 0.5) * 2
        return eye, eye + np.array([math.sin(turn), 0.0, -math.cos(turn)]) * Dm
    eye = np.array([side * 0.06 * Dn * (u - 0.5) * 2, 0.0, -0.05 * Dn * u])   # проплыв вбок вокруг центра комнаты
    return eye, np.array([0.0, 0.0, -Dm])


def map_pose(pose, eye, target):
    """Поза на плане: исходная + смещение камеры (вправо/вперёд) и доворот."""
    if not pose:
        return None
    x, y, yaw = pose[:3]
    f = np.asarray(target) - np.asarray(eye)
    turn = math.atan2(f[0], -f[2])
    fwd, right = (math.cos(yaw), math.sin(yaw)), (-math.sin(yaw), math.cos(yaw))
    return [x + right[0] * eye[0] + fwd[0] * -eye[2], y + right[1] * eye[0] + fwd[1] * -eye[2], yaw + turn]


# MARK: Надписи и мини‑карта (только в версии «поделиться»)

def font(name, size):
    path = os.path.join(FONTS, f"Inter-{name}.ttf")
    return ImageFont.truetype(path if os.path.exists(path) else "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", size)


def blend(frame, layer, x, y, alpha=1.0):
    h, w = layer.shape[:2]
    x0, y0, x1, y1 = max(0, x), max(0, y), min(frame.shape[1], x + w), min(frame.shape[0], y + h)
    if x1 <= x0 or y1 <= y0 or alpha <= 0.004:
        return
    part = layer[y0 - y:y1 - y, x0 - x:x1 - x]
    a = (part[..., 3:4].astype(np.uint16) * int(alpha * 256)) >> 8
    region = frame[y0:y1, x0:x1].astype(np.uint16)
    frame[y0:y1, x0:x1] = ((region * (255 - a) + part[..., :3].astype(np.uint16) * a + 127) // 255).astype(np.uint8)


S = W4 / 1920   # дизайн в точках 1080p


def caption_layer(title, line):
    h = int(330 * S)
    alpha = (np.linspace(0, 1, h) ** 1.6 * 150).astype(np.uint8)
    arr = np.zeros((h, W4, 4), np.uint8)
    arr[..., 3] = alpha[:, None]
    base = Image.fromarray(arr, "RGBA")
    d = ImageDraw.Draw(base)
    y = h - int(74 * S)
    if line:
        f = font("SemiBold", int(40 * S))
        y -= int(40 * S)
        d.text((int(64 * S), y), line, font=f, fill=(255, 255, 255, 255))
    if title:
        f = font("Bold", int(66 * S))
        y -= int(86 * S)
        d.text((int(62 * S), y), title, font=f, fill=(255, 255, 255, 255))
    return np.asarray(base)


def brand_layer(text):
    f = font("SemiBold", int(24 * S))
    w = int(ImageDraw.Draw(Image.new("RGBA", (1, 1))).textlength(text, font=f)) + 4
    img = Image.new("RGBA", (w, int(36 * S)), (0, 0, 0, 0))
    ImageDraw.Draw(img).text((0, 0), text, font=f, fill=(255, 255, 255, 205))
    return np.asarray(img)


class MiniMap:
    def __init__(self, m):
        pts = [p for room in m.get("rooms", []) for p in room]
        for w in m.get("walls", []):
            pts += [w[:2], w[2:]]
        xs, ys = [p[0] for p in pts], [p[1] for p in pts]
        self.x0, self.y0 = min(xs), min(ys)
        bw, bh = max(0.5, max(xs) - self.x0), max(0.5, max(ys) - self.y0)
        self.w = int(380 * S)
        self.h = int(min(self.w * 1.15, max(self.w * 0.55, self.w * bh / bw)))
        pad = 26 * S
        self.sc = min((self.w - 2 * pad) / bw, (self.h - 2 * pad) / bh)
        self.ox = (self.w - bw * self.sc) / 2
        self.oy = (self.h - bh * self.sc) / 2
        img = Image.new("RGBA", (self.w, self.h), (0, 0, 0, 0))
        d = ImageDraw.Draw(img)
        d.rounded_rectangle([0, 0, self.w - 1, self.h - 1], radius=int(18 * S), fill=(18, 38, 77, 222), outline=(255, 255, 255, 60), width=max(1, int(S)))
        for room in m.get("rooms", []):
            d.polygon([self.P(q) for q in room], fill=(255, 255, 255, 20))
        for w in m.get("walls", []):
            d.line([self.P(w[:2]), self.P(w[2:])], fill=(255, 255, 255, 235), width=max(2, int(2.4 * S)))
        for w in m.get("windows", []):
            d.line([self.P(w[:2]), self.P(w[2:])], fill=(140, 216, 255, 255), width=max(3, int(4 * S)))
        self.base = img

    def P(self, q):
        return (self.ox + (q[0] - self.x0) * self.sc, self.oy + (q[1] - self.y0) * self.sc)

    def layer(self, pose):
        img = self.base.copy()
        if pose:
            d = ImageDraw.Draw(img)
            cx, cy = self.P(pose[:2])
            yaw, reach = pose[2], 2.3 * self.sc
            cone = [(cx, cy)] + [(cx + math.cos(yaw - 0.6 + i * 0.1) * reach, cy + math.sin(yaw - 0.6 + i * 0.1) * reach) for i in range(13)]
            d.polygon(cone, fill=(255, 199, 77, 105))
            r = 7 * S
            d.ellipse([cx - 2 * r, cy - 2 * r, cx + 2 * r, cy + 2 * r], fill=(255, 158, 51, 80))
            d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=(255, 168, 56, 255), outline=(255, 255, 255, 255), width=max(2, int(1.6 * S)))
        return np.asarray(img)


# MARK: Сборка

def encoder(path, w, h, bitrate):
    return subprocess.Popen(["ffmpeg", "-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{w}x{h}", "-r", str(FPS), "-i", "-",
                             "-vf", "scale=out_color_matrix=bt709:out_range=tv,format=yuv420p",
                             "-c:v", "hevc_nvenc", "-preset", "p6", "-tune", "hq", "-rc", "vbr", "-b:v", bitrate, "-maxrate", bitrate, "-bufsize", bitrate,
                             "-tag:v", "hvc1", "-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709",
                             "-movflags", "+faststart", path], stdin=subprocess.PIPE)


def main():
    started = time.time()
    names = sorted(f for f in os.listdir(os.path.join(JOB, "frames")) if f.lower().endswith((".jpg", ".jpeg", ".png")))
    if not names:
        raise RuntimeError("нет кадров")
    meta = plan.get("shots") or []
    meta = [meta[i] if i < len(meta) else {} for i in range(len(names))]
    os.makedirs(os.path.join(JOB, "stills"), exist_ok=True)
    shots = []
    for i, name in enumerate(names):
        img = ImageOps.exif_transpose(Image.open(os.path.join(JOB, "frames", name))).convert("RGB")
        if img.width > 2400:
            img = img.resize((2400, round(img.height * 2400 / img.width)), Image.LANCZOS)
        status("enhance", 0.02 + 0.3 * i / len(names))
        big = enhance(img, 5120)
        if plan.get("stills", True):
            big.resize((3840, round(big.height * 3840 / big.width)), Image.LANCZOS).save(os.path.join(JOB, "stills", f"{i:04d}.jpg"), quality=92)
        shots.append(Shot(img, big))
        print(f"кадр {i}: {shots[-1].stats}", flush=True)
        del big
        torch.cuda.empty_cache()
    status("render", 0.32)
    proj = perspective(2 * math.atan(shots[0].tan[0] / ZOOM), W4 / H4)
    per, fade = round(SEC * FPS), round(FADE * FPS)
    hop = per - fade
    total = per * len(shots) - fade * (len(shots) - 1)
    m = plan.get("map")
    minimap = MiniMap(m) if (OVERLAY and m and m.get("rooms")) else None
    captions = [caption_layer(plan.get("title") if i == 0 else None, s.get("caption")) if OVERLAY else None for i, s in enumerate(meta)]
    brand = brand_layer(plan.get("brand", "СтройПлан 3D")) if OVERLAY else None
    enc4 = encoder(os.path.join(JOB, "walk-4k.mp4"), W4, H4, "34M")
    enc1 = encoder(os.path.join(JOB, "walk.mp4"), W1, H1, str(plan.get("bitrate", "7M")))
    track = []

    def frame_of(k, local):
        eye, target = camera(k, min(1.0, local / per), shots[k].depth)
        f = np.asarray(target) - np.asarray(eye)
        offset = [round(float(eye[0]), 3), round(float(-eye[2]), 3), round(math.atan2(f[0], -f[2]), 4)]   # вправо, вперёд (м), доворот
        return look_at(eye, target), map_pose(meta[k].get("pose"), eye, target), offset

    for n in range(total):
        k = min(len(shots) - 1, n // hop)
        local = n - k * hop
        view, pose, offset = frame_of(k, local)
        shots[k].render(proj @ view, shot_fbo[0])
        mix, offset2 = 0.0, None
        if k + 1 < len(shots) and local >= hop:
            mix = (local - hop) / fade
            mix = mix * mix * (3 - 2 * mix)
            view2, pose2, offset2 = frame_of(k + 1, local - hop)
            shots[k + 1].render(proj @ view2, shot_fbo[1])
            if pose and pose2:
                turn = math.remainder(pose2[2] - pose[2], 2 * math.pi)
                pose = [pose[0] + (pose2[0] - pose[0]) * mix, pose[1] + (pose2[1] - pose[1]) * mix, pose[2] + turn * mix]
            elif mix > 0.5:
                pose = pose2
        dark = min(1.0, max(0.0, 1 - n / (0.7 * FPS)) + max(0.0, 1 - (total - 1 - n) / (0.9 * FPS)))
        shot_tex[0].use(0); shot_tex[1].use(1)
        compose["a"].value = 0; compose["b"].value = 1
        compose["mixv"].value = mix
        compose["dark"].value = dark
        compose["flip"].value = -1.0      # строки сверху вниз — читаем без переворота
        ctx.disable(moderngl.DEPTH_TEST)
        out1.use(); quad.render(moderngl.TRIANGLES)
        enc1.stdin.write(out1.read(components=3))
        out4.use(); quad.render(moderngl.TRIANGLES)
        frame = np.frombuffer(bytearray(out4.read(components=3)), np.uint8).reshape(H4, W4, 3)
        if OVERLAY:
            show = 1 - dark
            cap_alpha = min(1.0, max(0.0, (local - 0.35 * FPS) / (0.5 * FPS))) * (1 - mix) * show
            if captions[k] is not None:
                blend(frame, captions[k], 0, H4 - captions[k].shape[0], cap_alpha)
            if minimap is not None:
                blend(frame, minimap.layer(pose), int(40 * S), int(40 * S), show)
            if brand is not None:
                blend(frame, brand, W4 - brand.shape[1] - int(44 * S), H4 - int(64 * S), 0.9 * show)
        enc4.stdin.write(frame.tobytes())
        if n % 3 == 0:
            sample = {"t": round(n / FPS, 3), "shot": k, "mix": round(mix, 3), "a": offset}
            if offset2 is not None:
                sample["b"] = offset2
            if pose:
                sample.update({"x": round(pose[0], 3), "y": round(pose[1], 3), "yaw": round(pose[2], 4)})
            track.append(sample)
        if n % 30 == 0:
            status("render", 0.32 + 0.64 * n / total)
    enc1.stdin.close(); enc4.stdin.close()
    if enc1.wait() or enc4.wait():
        raise RuntimeError("видеокодер завершился с ошибкой")
    with open(os.path.join(JOB, "track.json"), "w") as f:
        json.dump({"fps": FPS, "duration": round(total / FPS, 3), "shotStarts": [round(i * hop / FPS, 3) for i in range(len(shots))],
                   "shotLength": round(per / FPS, 3), "fade": round(fade / FPS, 3), "samples": track}, f)
    status("done", 1, seconds=round(time.time() - started, 1), duration=round(total / FPS, 2))


if __name__ == "__main__":
    try:
        main()
    except Exception as e:
        status("failed", 0, error=str(e)[:300])
        raise
